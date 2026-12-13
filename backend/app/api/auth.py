from fastapi import APIRouter, Depends
from sqlalchemy import or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app import ratelimit
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict
from app.models import Role, RoleAssignment, ScopeType, User
from app.schemas import LoginIn, OtpRequestIn, OtpRequestOut, OtpVerifyIn, RegisterIn, TokenOut, UserOut
from app.security import create_access_token, hash_password, sha256_hex, verify_password
from app.services import phone_identity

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
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("account_exists", "An account already exists for this phone or email") from None
    audit(db, user.id, "user.registered", "user", user.id)
    db.commit()
    return user


@router.post("/auth/login", response_model=TokenOut)
def login(data: LoginIn, db: Session = Depends(get_db)):
    ident = data.identifier.strip()
    rl_id = sha256_hex(ident.lower())
    ratelimit.hit("login", rl_id, limit=10, window_s=900)
    user = db.scalars(select(User).where(or_(User.phone == ident, User.email == ident.lower()))).first()
    if user is None or not user.is_active or not verify_password(data.password, user.password_hash):
        raise DomainError(401, "invalid_credentials", "Invalid credentials")
    ratelimit.reset("login", rl_id, 900)
    return TokenOut(access_token=create_access_token(user.id, user.token_version))


@router.post("/auth/otp/request", response_model=OtpRequestOut, status_code=202)
def otp_request(data: OtpRequestIn, db: Session = Depends(get_db)):
    """Send a 6-digit sign-in code by SMS (SIMULATED). Same answer whether or not an account exists."""
    ratelimit.hit("otp_request", sha256_hex(data.phone), limit=3, window_s=600)
    otp, code = phone_identity.issue_code(db, data.phone)
    db.commit()
    s = get_settings()
    echo = s.sms_simulated and s.env == "dev"
    return OtpRequestOut(expires_at=otp.expires_at, simulated=s.sms_simulated, simulated_code=code if echo else None)


@router.post("/auth/otp/verify", response_model=TokenOut)
def otp_verify(data: OtpVerifyIn, db: Session = Depends(get_db)):
    """Sign in (or sign up, with full_name) by proving the phone receives SMS."""
    ratelimit.hit("otp_verify", sha256_hex(data.phone), limit=10, window_s=600)
    exists = db.scalar(select(User.id).where(User.phone == data.phone)) is not None
    if not exists and not data.full_name:
        raise DomainError(422, "full_name_required", "full_name is required to create an account")
    if not phone_identity.consume_code(db, data.phone, data.code):
        raise DomainError(422, "otp_invalid", "Invalid or expired code")
    user, created = phone_identity.claim_or_create(db, data.phone, data.full_name, None, data.preferred_language)
    if not user.is_active:
        db.rollback()
        raise DomainError(403, "account_disabled", "This account is disabled")
    db.commit()
    return TokenOut(access_token=create_access_token(user.id, user.token_version), is_new_user=created)


@router.get("/me", response_model=UserOut)
def me(p: Principal = Depends(current_principal)):
    return p.user
