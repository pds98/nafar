"""Bot check (Cloudflare Turnstile) before a sign-in SMS is sent: every SMS costs money and
SMS pumping fraud targets exactly this kind of endpoint."""

import logging

import httpx

from app.config import get_settings

log = logging.getLogger("nafar.captcha")
VERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"
ACTION = "nafar-otp"  # set by our page; a token made for another action is refused
_client: httpx.Client | None = None


def _http() -> httpx.Client:
    global _client
    if _client is None:
        _client = httpx.Client(timeout=5.0)
    return _client


def enabled() -> bool:
    return bool(get_settings().turnstile_secret)


def verify(token: str | None, remote_ip: str | None, client: httpx.Client | None = None) -> bool:
    """True when the check passed, or when no check is configured (dev). Fails closed on errors."""
    s = get_settings()
    if not s.turnstile_secret:
        return True
    if not token or len(token) > 2048:
        return False
    data = {"secret": s.turnstile_secret, "response": token}
    if remote_ip and remote_ip != "unknown":
        data["remoteip"] = remote_ip
    try:
        resp = (client or _http()).post(VERIFY_URL, data=data)
        body = resp.json()
        return resp.status_code == 200 and body.get("success") is True and body.get("action") == ACTION
    except (httpx.HTTPError, ValueError, AttributeError):
        log.warning("Turnstile verification unavailable; refusing the request")
        return False
