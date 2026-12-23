"""Phone ownership: OTP codes, verification, and numbers held by unverified accounts.

Rules
- A phone number belongs to whoever proves they receive SMS on it (OTP).
- Proving the number never merges into an account someone else may have created:
  * unverified account with an email  -> the number is detached from it (it keeps its
    email/password, its sessions are revoked) and a fresh account is created for the owner;
  * unverified phone-only listener    -> the owner takes it over (it could only ever be
    reached through this number), password removed, sessions revoked;
  * unverified account holding any role beyond listener -> refused, routed to staff review,
    so an SMS can never confer staff or admin rights.
"""

import hmac
import secrets
import uuid
from datetime import timedelta

from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.db import SessionLocal
from app.errors import DomainError
from app.models import PasswordReset, PhoneOtp, Role, RoleAssignment, ScopeType, User, utcnow
from app.security import sha256_hex
from app.services.notifications import cancel_queued, notify_phone

OTP_TTL = timedelta(minutes=10)
OTP_MAX_PER_PHONE_PER_HOUR = 5
OTP_MAX_ATTEMPTS = 5


def keyed_hash(value: str) -> str:
    """Non-reversible identifier for phones in rate-limit keys and audit rows."""
    return hmac.new(get_settings().otp_secret.encode(), value.encode(), "sha256").hexdigest()


def otp_hash(phone: str, code: str) -> str:
    return sha256_hex(f"{get_settings().otp_secret}:{phone}:{code}")


def new_code() -> str:
    return f"{secrets.randbelow(10**6):06d}"


def phone_lock(db: Session, phone: str) -> None:
    """Serialise everything that reads-then-writes one phone's codes or account."""
    db.execute(select(func.pg_advisory_xact_lock(func.hashtext(phone))))


def issue_code(db: Session, phone: str, lang: str | None = None) -> tuple[PhoneOtp, str]:
    phone_lock(db, phone)
    recent = db.scalar(select(func.count()).select_from(PhoneOtp).where(
        PhoneOtp.phone == phone, PhoneOtp.created_at > utcnow() - timedelta(hours=1)))
    if (recent or 0) >= OTP_MAX_PER_PHONE_PER_HOUR:
        raise DomainError(429, "otp_rate_limited", "Too many codes requested for this phone; try later")
    # Only the newest code is ever valid: retire any earlier unused one.
    db.execute(update(PhoneOtp).where(PhoneOtp.phone == phone, PhoneOtp.used_at.is_(None),
                                      PhoneOtp.expires_at > utcnow()).values(expires_at=utcnow()))
    cancel_queued(db, phone, "sign_in_code")  # an SMS still waiting would carry a dead code
    code = new_code()
    otp = PhoneOtp(phone=phone, code_hash=otp_hash(phone, code), expires_at=utcnow() + OTP_TTL)
    db.add(otp)
    # The SMS goes in the verified owner's language when there is one, else the app's language.
    owner = find_by_phone(db, phone)
    notify_phone(db, phone, "sign_in_code", lang=owner.preferred_language if owner and owner.phone_verified_at else lang, code=code)
    return otp, code


def _spend_attempt(otp_id: uuid.UUID) -> bool:
    """Atomically count one attempt (right or wrong) before comparing; False once 5 are used.
    Runs in its own transaction so the count survives the failed request's rollback, and the
    conditional UPDATE makes concurrent guesses unable to exceed the limit."""
    with SessionLocal() as s:
        ok = s.execute(
            update(PhoneOtp)
            .where(PhoneOtp.id == otp_id, PhoneOtp.attempts < OTP_MAX_ATTEMPTS)
            .values(attempts=PhoneOtp.attempts + 1)
            .returning(PhoneOtp.id)
        ).first()
        s.commit()
        return ok is not None


def check_code(db: Session, phone: str, code: str) -> PhoneOtp | None:
    """Return the live, matching code row (locked) WITHOUT consuming it; None if wrong/expired/locked."""
    live = select(PhoneOtp).where(PhoneOtp.phone == phone, PhoneOtp.used_at.is_(None),
                                  PhoneOtp.expires_at > utcnow()).order_by(PhoneOtp.created_at.desc())
    candidate = db.scalars(live).first()
    if candidate is None or not _spend_attempt(candidate.id):
        return None
    if not hmac.compare_digest(candidate.code_hash, otp_hash(phone, code)):
        return None
    otp = db.scalars(live.where(PhoneOtp.id == candidate.id).with_for_update()).first()
    return otp  # None if a concurrent request consumed it meanwhile


def find_by_phone(db: Session, phone: str, lock: bool = False) -> User | None:
    q = select(User).where(User.phone == phone)
    return db.scalars(q.with_for_update() if lock else q).first()


def _create(db: Session, phone: str, full_name: str, language: str, assisted: bool) -> User:
    user = User(full_name=full_name, phone=phone, created_via_assisted=assisted, phone_verified_at=utcnow(),
                preferred_language=language)
    user.roles.append(RoleAssignment(role=Role.LISTENER, scope_type=ScopeType.PLATFORM))
    db.add(user)
    db.flush()
    return user


def resolve_owner(db: Session, phone: str, full_name: str | None, actor_id: uuid.UUID | None,
                  language: str = "fr", assisted: bool = False) -> tuple[User, bool]:
    """Called only after the phone was proven by OTP. -> (account of the proven owner, created)."""
    phone_lock(db, phone)  # also taken by password sign-up, so the two can't race
    user = find_by_phone(db, phone, lock=True)
    if user is None:
        if not full_name:
            raise DomainError(422, "full_name_required", "full_name is required to create an account")
        user = _create(db, phone, full_name, language, assisted)
        audit(db, actor_id or user.id, "user.registered_by_phone", "user", user.id, assisted=assisted)
        return user, True
    if user.phone_verified_at is not None:
        return user, False

    elevated = [r for r in user.roles if r.role != Role.LISTENER]
    if elevated:
        with SessionLocal() as s:  # survives the rollback of the refused request
            audit(s, actor_id, "user.phone_claim_refused", "user", user.id, phone=keyed_hash(phone),
                  roles=[r.role.value for r in elevated])
            s.commit()
        raise DomainError(409, "account_needs_staff_review",
                          "This number is attached to a staff account that was never verified; contact support")
    if user.email:
        user.phone = None
        user.token_version += 1
        db.flush()
        audit(db, actor_id, "user.phone_detached", "user", user.id, phone=keyed_hash(phone),
              reason="proven owner signed in")
        if not full_name:
            raise DomainError(422, "full_name_required", "full_name is required to create an account")
        new = _create(db, phone, full_name, language, assisted)
        audit(db, actor_id or new.id, "user.registered_by_phone", "user", new.id, assisted=assisted,
              detached_from=str(user.id))
        return new, True

    # Whoever asked for a reset code before the owner came forward must not use it now.
    db.execute(update(PasswordReset).where(PasswordReset.user_id == user.id, PasswordReset.used_at.is_(None),
                                           PasswordReset.expires_at > utcnow()).values(expires_at=utcnow()))
    had_password = user.password_hash is not None
    user.phone_verified_at = utcnow()
    user.password_hash = None
    user.token_version += 1
    audit(db, actor_id or user.id, "user.phone_claimed", "user", user.id, password_removed=had_password,
          assisted=assisted)
    return user, False
