from html import escape

from fastapi import APIRouter, Depends, Query, Request, Response
from sqlalchemy import or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app import ratelimit
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict
from app.models import Role, RoleAssignment, ScopeType, User, utcnow
from app.phone import looks_like_phone, normalize_phone
from app.providers import captcha
from app.schemas import (
    LoginIn,
    OtpRequestIn,
    OtpRequestOut,
    OtpVerifyIn,
    PublicConfigOut,
    RegisterIn,
    TokenOut,
    UserOut,
)
from app.security import create_access_token, hash_password, verify_password
from app.services import phone_identity
from app.services.phone_identity import keyed_hash

router = APIRouter(tags=["auth"])


@router.post("/auth/register", response_model=UserOut, status_code=201)
def register(data: RegisterIn, db: Session = Depends(get_db)):
    user = User(
        full_name=data.full_name,
        phone=data.phone,
        email=data.email.lower() if data.email else None,
        password_hash=hash_password(data.password),
        preferred_language=data.preferred_language,
    )
    user.roles.append(RoleAssignment(role=Role.LISTENER, scope_type=ScopeType.PLATFORM))
    db.add(user)
    if user.phone:
        phone_identity.phone_lock(db, user.phone)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("account_exists", "An account already exists for this phone or email") from None
    audit(db, user.id, "user.registered", "user", user.id)
    db.commit()
    return user


def client_ip(request: Request) -> str:
    hops = get_settings().trusted_proxy_hops
    if hops > 0:
        chain = [p.strip() for p in request.headers.get("x-forwarded-for", "").split(",") if p.strip()]
        if len(chain) >= hops:
            return chain[-hops]
    return request.client.host if request.client else "unknown"


@router.post("/auth/login", response_model=TokenOut)
def login(data: LoginIn, request: Request, db: Session = Depends(get_db)):
    ident = data.identifier.strip()
    if looks_like_phone(ident):
        try:
            ident = normalize_phone(ident)
        except ValueError:
            pass
    else:
        ident = ident.lower()
    ip = client_ip(request)
    rl_id = keyed_hash(f"{ident}|{ip}")
    ratelimit.hit("login", rl_id, limit=10, window_s=900)  # per (account, IP): no remote lockout
    ratelimit.hit("login_ip", keyed_hash(ip), limit=50, window_s=900)
    ratelimit.hit("login_account", keyed_hash(ident), limit=100, window_s=3600)  # distributed guessing
    user = db.scalars(select(User).where(or_(User.phone == ident, User.email == ident))).first()
    if user is None or not user.is_active or not verify_password(data.password, user.password_hash):
        raise DomainError(401, "invalid_credentials", "Invalid credentials")
    ratelimit.reset("login", rl_id, 900)
    return TokenOut(access_token=create_access_token(user.id, user.token_version))


@router.post("/auth/otp/request", response_model=OtpRequestOut, status_code=202)
def otp_request(data: OtpRequestIn, request: Request, db: Session = Depends(get_db)):
    """Send a 6-digit sign-in code by SMS. Same answer whether or not an account exists.

    When a bot check is configured, `captcha_token` must be a fresh Turnstile token.

    Limits: per phone (3 / 10 min, 5 / hour), per client IP (20 / hour) and platform-wide
    (20000 / hour, a cost circuit-breaker for SMS pumping once a real provider is connected).
    Per-phone limits are keyed with the client IP so a stranger can't lock a victim out;
    the database still caps codes at 5 per phone per hour.
    """
    # The bot check comes first, with its own bucket: failed checks from a shared address (a mosque's
    # Wi-Fi, a carrier NAT) must not use up the SMS allowance of the people behind it.
    if captcha.enabled():
        ratelimit.hit("otp_captcha_ip", keyed_hash(client_ip(request)), limit=60, window_s=600)
        if not captcha.verify(data.captcha_token, client_ip(request)):
            raise DomainError(422, "captcha_failed", "Bot check failed, please try again")
    # narrowest limits first, so requests already refused don't eat the shared budget
    ratelimit.hit("otp_request", keyed_hash(f"{data.phone}|{client_ip(request)}"), limit=3, window_s=600)
    ratelimit.hit("otp_request_ip", keyed_hash(client_ip(request)), limit=20, window_s=3600)
    ratelimit.hit("otp_request_global", "all", limit=20000, window_s=3600)
    otp, code = phone_identity.issue_code(db, data.phone, data.language)
    db.commit()
    s = get_settings()
    echo = s.sms_simulated and s.env == "dev"
    return OtpRequestOut(expires_at=otp.expires_at, simulated=s.sms_simulated, simulated_code=code if echo else None)


@router.post("/auth/otp/verify", response_model=TokenOut)
def otp_verify(data: OtpVerifyIn, request: Request, db: Session = Depends(get_db)):
    """Sign in (or sign up, with full_name) by proving the phone receives SMS.

    The code is checked BEFORE anything about the account is revealed. `full_name_required`
    is only ever returned to someone holding a valid code, and that code stays usable so the
    client can resubmit it with the name.
    """
    ip = keyed_hash(client_ip(request))
    ratelimit.hit("otp_verify_ip", ip, limit=60, window_s=600)
    ratelimit.hit("otp_verify", keyed_hash(f"{data.phone}|{ip}"), limit=10, window_s=600)
    otp = phone_identity.check_code(db, data.phone, data.code)
    if otp is None:
        raise DomainError(422, "otp_invalid", "Invalid or expired code")
    user, created = phone_identity.resolve_owner(db, data.phone, data.full_name, None, data.preferred_language)
    otp.used_at = utcnow()
    if not user.is_active:
        db.commit()  # the code is spent either way
        raise DomainError(403, "account_disabled", "This account is disabled")
    db.commit()
    return TokenOut(access_token=create_access_token(user.id, user.token_version), is_new_user=created)


@router.get("/me", response_model=UserOut)
def me(p: Principal = Depends(current_principal)):
    return p.user


@router.get("/config/public", response_model=PublicConfigOut, tags=["config"])
def public_config():
    """What the apps need before signing in (no secret here)."""
    s = get_settings()
    return PublicConfigOut(captcha_required=captcha.enabled(), captcha_site_key=s.turnstile_site_key or None,
                           simulated={"sms": s.sms_simulated, "streaming": s.streaming_simulated,
                                      "payments": s.payments_simulated})


_CAPTCHA_LANGS = {"fr", "en", "ar", "wo"}
_CAPTCHA_PAGE = """<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>NAFAR</title>
<style>html,body{{margin:0;height:100%;background:#FAF8F1;display:flex;align-items:center;justify-content:center}}</style>
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer></script>
</head><body>
<div class="cf-turnstile" data-sitekey="{site_key}" data-language="{tlang}" data-action="{action}" data-callback="nafarDone"
 data-error-callback="nafarError" data-expired-callback="nafarError"></div>
<script>
function send(msg) {{
  if (window.NafarCaptcha) {{ window.NafarCaptcha.postMessage(msg); }}  // the app's web view only
}}
function nafarDone(token) {{ send("ok:" + token); }}
function nafarError() {{ send("error"); }}
</script>
</body></html>
"""


@router.get("/captcha", include_in_schema=False, tags=["config"])
def captcha_page(lang: str = Query("fr", max_length=5)):
    """Turnstile widget for the mobile app's web view; the token comes back through the
    `NafarCaptcha` JavaScript channel. 404 when no bot check is configured."""
    s = get_settings()
    if not s.turnstile_site_key:
        raise DomainError(404, "not_found", "No bot check configured")
    lang = lang if lang in _CAPTCHA_LANGS else "fr"
    tlang = "fr" if lang == "wo" else lang  # Turnstile has no Wolof: French is the closest for Senegal
    html = _CAPTCHA_PAGE.format(lang=lang, tlang=tlang, site_key=escape(s.turnstile_site_key),
                                action=captcha.ACTION)
    return Response(html, media_type="text/html", headers={
        "Cache-Control": "no-store",
        "X-Frame-Options": "DENY",  # no other site may embed it to harvest tokens
        "Content-Security-Policy": "default-src 'none'; script-src 'unsafe-inline' https://challenges.cloudflare.com; "
                                   "frame-src https://challenges.cloudflare.com; style-src 'unsafe-inline'; "
                                   "connect-src https://challenges.cloudflare.com; frame-ancestors 'none'"})
