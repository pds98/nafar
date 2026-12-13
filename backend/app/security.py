import base64
import hashlib
import hmac
import uuid
from datetime import datetime, timedelta, timezone
from functools import lru_cache

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerificationError
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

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


# ---- tickets v2: Ed25519, verifiable offline with the public key only -------------------------
# QR payload = "NAFAR2.<ticket id>.<event_venue id>.<signature>" (ids and signature base64url, no
# padding). The signature covers b"NAFAR2:<ticket uuid>:<event_venue uuid>".
QR_V2_PREFIX = "NAFAR2"


def b64u(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _unb64u(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


@lru_cache
def _signing_key() -> Ed25519PrivateKey:
    s = get_settings()
    seed = base64.b64decode(s.ticket_signing_key) if s.ticket_signing_key else \
        hashlib.sha256(f"nafar-dev-ticket-key:{s.ticket_secret}".encode()).digest()
    if len(seed) != 32:
        raise RuntimeError("NAFAR_TICKET_SIGNING_KEY must be the base64 of a 32-byte Ed25519 seed")
    return Ed25519PrivateKey.from_private_bytes(seed)


def ticket_public_key_raw() -> bytes:
    return _signing_key().public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)


def ticket_key_id() -> str:
    return hashlib.sha256(ticket_public_key_raw()).hexdigest()[:16]


def sign_bytes(message: bytes) -> str:
    return b64u(_signing_key().sign(message))


def verify_signature(message: bytes, signature_b64u: str) -> bool:
    try:
        Ed25519PublicKey.from_public_bytes(ticket_public_key_raw()).verify(_unb64u(signature_b64u), message)
        return True
    except (InvalidSignature, ValueError):
        return False


def _ticket_message(ticket_id: uuid.UUID, event_venue_id: uuid.UUID) -> bytes:
    return f"{QR_V2_PREFIX}:{ticket_id}:{event_venue_id}".encode()


def ticket_qr_payload_v2(ticket_id: uuid.UUID, event_venue_id: uuid.UUID) -> str:
    sig = sign_bytes(_ticket_message(ticket_id, event_venue_id))
    return f"{QR_V2_PREFIX}.{b64u(ticket_id.bytes)}.{b64u(event_venue_id.bytes)}.{sig}"


def parse_qr_v2(payload: str) -> tuple[uuid.UUID, uuid.UUID] | None:
    """Return (ticket id, event_venue id) when the signature is valid, else None."""
    parts = payload.strip().split(".")
    if len(parts) != 4 or parts[0] != QR_V2_PREFIX:
        return None
    try:
        ticket_id, ev_id = uuid.UUID(bytes=_unb64u(parts[1])), uuid.UUID(bytes=_unb64u(parts[2]))
    except ValueError:
        return None
    if not verify_signature(_ticket_message(ticket_id, ev_id), parts[3]):
        return None
    return ticket_id, ev_id


# ---- SMS backup code: 10 characters (50 bits), for people without a smartphone ---------------------------
# Derived from the application id with the ticket secret (nothing to store or leak in clear);
# the database keeps only a keyed lookup hash, and staff lists a slow salted hash.
CODE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"  # Crockford base32: no I, L, O, U
CODE_LENGTH = 10
OFFLINE_CODE_ITERATIONS = 20_000


def backup_code(application_id: uuid.UUID) -> str:
    digest = hmac.new(get_settings().ticket_secret.encode(), f"backup-code:{application_id}".encode(),
                      hashlib.sha256).digest()
    n = int.from_bytes(digest[:7], "big") >> 6  # 50 bits = 10 base32 characters
    return "".join(CODE_ALPHABET[(n >> (5 * i)) & 31] for i in reversed(range(CODE_LENGTH)))


def normalize_code(text: str) -> str | None:
    # ASCII letters and digits only (same rule as the app); anything else is ignored.
    cleaned = "".join(ch for ch in text.upper() if ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    cleaned = cleaned.translate(str.maketrans({"O": "0", "I": "1", "L": "1"}))
    if len(cleaned) != CODE_LENGTH or any(ch not in CODE_ALPHABET for ch in cleaned):
        return None
    return cleaned


def format_code(code: str) -> str:
    return f"{code[:5]}-{code[5:]}"


def code_lookup_hash(code: str) -> str:
    return hmac.new(get_settings().ticket_secret.encode(), f"backup-lookup:{code}".encode(),
                    hashlib.sha256).hexdigest()


def code_offline_hash(code: str, event_venue_id: uuid.UUID) -> str:
    """PBKDF2 so that a lost staff list does not reveal the codes.

    One salt per venue (the device must find a code without knowing whose it is), so an attacker
    tests each guess against every entry: 2^50 guesses x 20 000 iterations / number of parties.
    For 2 000 parties that is about two weeks on a high-end GPU, longer than a list stays useful.
    """
    return hashlib.pbkdf2_hmac("sha256", code.encode(), f"nafar-code:{event_venue_id}".encode(),
                               OFFLINE_CODE_ITERATIONS).hex()


# --- Playback tokens (live) ------------------------------------------------------------------
# Signed by the API, checked by the streaming provider (here the simulated one), valid for one
# event's evening rather than forever, so a shared link stops working. They carry a random viewer
# id, never a user id: audience is estimated without knowing who listens. A player renews with its
# previous token (same viewer) when it reconnects after expiry.
PLAYBACK_TTL_SECONDS = 3 * 3600


def _playback_key() -> bytes:
    return hashlib.sha256(f"nafar-playback:{get_settings().jwt_secret}".encode()).digest()


PLAYBACK_RENEW_GRACE_SECONDS = 10 * 60  # a sleeping phone may renew shortly after expiry
PLAYBACK_MAX_LIFETIME_SECONDS = 12 * 3600  # after that the viewer gets a brand-new (rate-limited) token


def playback_token(session_id: uuid.UUID, viewer_id: uuid.UUID, now: datetime | None = None,
                   first_issued: int | None = None) -> tuple[str, datetime]:
    now = now or datetime.now(timezone.utc)
    exp = now + timedelta(seconds=PLAYBACK_TTL_SECONDS)
    first = first_issued if first_issued is not None else int(now.timestamp())
    body = f"{session_id}:{viewer_id}:{int(exp.timestamp())}:{first}"
    mac = hmac.new(_playback_key(), body.encode(), hashlib.sha256).digest()[:16]
    return f"{b64u(body.encode())}.{b64u(mac)}", exp


def _playback_claims(token: str, session_id: uuid.UUID) -> tuple[uuid.UUID, int, int] | None:
    try:
        body_b64, mac_b64 = token.split(".")
        body = _unb64u(body_b64).decode()
        mac = _unb64u(mac_b64)
        sid, vid, exp, first = body.split(":")
        expected = hmac.new(_playback_key(), body.encode(), hashlib.sha256).digest()[:16]
        if not hmac.compare_digest(mac, expected) or sid != str(session_id):
            return None
        return uuid.UUID(vid), int(exp), int(first)
    except (ValueError, UnicodeDecodeError):
        return None


def parse_playback_token(token: str, session_id: uuid.UUID) -> uuid.UUID | None:
    """Return the viewer id when the token is genuine, unexpired and for this session."""
    claims = _playback_claims(token, session_id)
    if claims is None or claims[1] < datetime.now(timezone.utc).timestamp():
        return None
    return claims[0]


def parse_playback_renewal(token: str, session_id: uuid.UUID) -> tuple[uuid.UUID, int] | None:
    """(viewer id, first issue time) when the token may be renewed: genuine, for this session,
    expired for less than the grace period and younger than the maximum lifetime."""
    claims = _playback_claims(token, session_id)
    if claims is None:
        return None
    vid, exp, first = claims
    now = datetime.now(timezone.utc).timestamp()
    if exp + PLAYBACK_RENEW_GRACE_SECONDS < now or first + PLAYBACK_MAX_LIFETIME_SECONDS < now:
        return None
    return vid, first
