import hashlib
import hmac
import uuid
from datetime import datetime, timedelta, timezone

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerificationError

from app.config import get_settings

_ph = PasswordHasher()


def hash_password(password: str) -> str:
    return _ph.hash(password)


def verify_password(password: str, password_hash: str | None) -> bool:
    if not password_hash:
        return False
    try:
        return _ph.verify(password_hash, password)
    except VerificationError:
        return False


def create_access_token(user_id: uuid.UUID, token_version: int = 0) -> str:
    s = get_settings()
    now = datetime.now(timezone.utc)
    payload = {"sub": str(user_id), "ver": token_version, "iat": now,
               "exp": now + timedelta(minutes=s.jwt_ttl_minutes), "typ": "access"}
    return jwt.encode(payload, s.jwt_secret, algorithm="HS256")


def decode_access_token(token: str) -> tuple[uuid.UUID, int] | None:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
        if payload.get("typ") != "access":
            return None
        return uuid.UUID(payload["sub"]), int(payload.get("ver", 0))
    except (jwt.PyJWTError, KeyError, ValueError, TypeError):
        return None


def sha256_hex(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


# ---- tickets: QR payload = "NAFAR1.<ticket_uuid>.<mac>" ; mac binds ticket id + venue
def ticket_mac(ticket_id: uuid.UUID, event_venue_id: uuid.UUID) -> str:
    msg = f"{ticket_id}:{event_venue_id}".encode()
    return hmac.new(get_settings().ticket_secret.encode(), msg, hashlib.sha256).hexdigest()[:24]


def ticket_qr_payload(ticket_id: uuid.UUID, event_venue_id: uuid.UUID) -> str:
    return f"NAFAR1.{ticket_id}.{ticket_mac(ticket_id, event_venue_id)}"


def parse_qr_payload(payload: str) -> tuple[uuid.UUID, str] | None:
    parts = payload.strip().split(".")
    if len(parts) != 3 or parts[0] != "NAFAR1":
        return None
    try:
        return uuid.UUID(parts[1]), parts[2]
    except ValueError:
        return None
