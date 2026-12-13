"""Phone ownership: OTP codes, verification, and claiming accounts that squat a number.

Rule: a phone number belongs to whoever proves they receive SMS on it. If an account
was created with that number without proof (password sign-up), the proven owner takes
the account over: its password is removed and every token issued so far is revoked.
"""

import hmac
import secrets
import uuid
from datetime import timedelta

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.errors import DomainError
from app.models import PhoneOtp, Role, RoleAssignment, ScopeType, User, utcnow
from app.security import sha256_hex
from app.services.notifications import notify_phone

OTP_TTL = timedelta(minutes=10)
OTP_MAX_PER_PHONE_PER_HOUR = 5
OTP_MAX_ATTEMPTS = 5


def otp_hash(phone: str, code: str) -> str:
    return sha256_hex(f"{get_settings().otp_secret}:{phone}:{code}")


def new_code() -> str:
    return f"{secrets.randbelow(10**6):06d}"


def issue_code(db: Session, phone: str) -> tuple[PhoneOtp, str]:
    recent = db.scalar(select(func.count()).select_from(PhoneOtp).where(
        PhoneOtp.phone == phone, PhoneOtp.created_at > utcnow() - timedelta(hours=1)))
    if (recent or 0) >= OTP_MAX_PER_PHONE_PER_HOUR:
        raise DomainError(429, "otp_rate_limited", "Too many codes requested for this phone; try later")
    code = new_code()
    otp = PhoneOtp(phone=phone, code_hash=otp_hash(phone, code), expires_at=utcnow() + OTP_TTL)
    db.add(otp)
    notify_phone(db, phone, "sign_in_code", code=code)
    return otp, code


def consume_code(db: Session, phone: str, code: str) -> bool:
    """Check the latest live code for `phone`. Wrong attempts are counted in their own
    transaction so they survive the rollback of the failed request."""
    otp = db.scalars(
        select(PhoneOtp)
        .where(PhoneOtp.phone == phone, PhoneOtp.used_at.is_(None), PhoneOtp.expires_at > utcnow())
        .order_by(PhoneOtp.created_at.desc())
        .with_for_update()
    ).first()
    if otp is None or otp.attempts >= OTP_MAX_ATTEMPTS:
        return False
    if not hmac.compare_digest(otp.code_hash, otp_hash(phone, code)):
        otp.attempts += 1
        db.commit()
        return False
    otp.used_at = utcnow()
    return True


def claim_or_create(db: Session, phone: str, full_name: str | None, actor_id: uuid.UUID | None,
                    language: str = "fr", assisted: bool = False) -> tuple[User, bool]:
    """Return the verified owner of `phone`, creating or claiming the account. -> (user, created)"""
    inserted = db.execute(
        pg_insert(User).values(
            id=uuid.uuid4(), full_name=full_name or phone, phone=phone, created_via_assisted=assisted,
            phone_verified_at=utcnow(), preferred_language=language, is_active=True, created_at=utcnow(),
            token_version=0,
        ).on_conflict_do_nothing(index_elements=[User.phone]).returning(User.id)
    ).first()
    user = db.scalars(select(User).where(User.phone == phone).with_for_update()).one()
    if inserted is not None:
        db.add(RoleAssignment(user_id=user.id, role=Role.LISTENER, scope_type=ScopeType.PLATFORM))
        audit(db, actor_id or user.id, "user.registered_by_phone", "user", user.id, assisted=assisted)
        return user, True
    if user.phone_verified_at is None:
        # Proven owner takes the number back from an unverified account.
        user.phone_verified_at = utcnow()
        if user.password_hash is not None:
            user.password_hash = None
            user.token_version += 1
            if user.email:
                user.email = None  # the squatter's email must not stay a way into this account
        audit(db, actor_id or user.id, "user.phone_claimed", "user", user.id, assisted=assisted)
    return user, False
