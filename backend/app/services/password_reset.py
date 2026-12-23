"""Forgotten password: a one-time code by e-mail or SMS, or given by an admin.

Rules
- The answer to a request never tells whether an account exists.
- A code by SMS only opens an account whose number is proven, or that could only ever be reached
  through that number (same ownership rules as `phone_identity`).
- An admin code ("support") helps people whose e-mail or SMS cannot be reached. It lasts longer,
  and a request made by anyone else never cancels it.
- A new password ends every open session.
"""

import hmac
import uuid
from datetime import timedelta

from sqlalchemy import func, or_, select, update
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.db import SessionLocal
from app.models import NotificationChannel, NotificationOutbox, PasswordReset, Role, User, utcnow
from app.security import hash_password, sha256_hex
from app.services.notifications import redact_code
from app.services.phone_identity import new_code

CODE_TTL = timedelta(minutes=15)
SUPPORT_TTL = timedelta(hours=24)
MAX_PER_HOUR = 5
MAX_ATTEMPTS = 5
TEMPLATE = "password_reset_code"


def _hash(user_id: uuid.UUID, code: str) -> str:
    return sha256_hex(f"{get_settings().otp_secret}:password-reset:{user_id}:{code}")


def find_user(db: Session, identifier: str, lock: bool = False) -> User | None:
    q = select(User).where(or_(User.phone == identifier, User.email == identifier))
    return db.scalars(q.with_for_update() if lock else q).first()


def _phone_may_reset(user: User) -> bool:
    if user.phone_verified_at is not None:
        return True
    return not user.email and all(r.role == Role.LISTENER for r in user.roles)


def _retire(db: Session, user_id: uuid.UUID, *channels: str) -> None:
    now = utcnow()
    db.execute(update(PasswordReset).where(
        PasswordReset.user_id == user_id, PasswordReset.channel.in_(channels),
        PasswordReset.used_at.is_(None), PasswordReset.expires_at > now).values(expires_at=now))
    # a message still waiting would carry a dead code
    for row in db.scalars(select(NotificationOutbox).where(
            NotificationOutbox.user_id == user_id, NotificationOutbox.template == TEMPLATE,
            NotificationOutbox.status == "queued").with_for_update(skip_locked=True)):
        row.status, row.last_error = "cancelled", "superseded"
        redact_code(row)


def retire_all(db: Session, user_id: uuid.UUID) -> None:
    _retire(db, user_id, "email", "sms", "support")


def request_code(db: Session, identifier: str) -> str | None:
    """Queue a code for the account behind `identifier`; None when nothing is sent."""
    user = find_user(db, identifier, lock=True)
    if user is None or not user.is_active:
        return None
    channel = NotificationChannel.EMAIL if "@" in identifier else NotificationChannel.SMS
    if channel == NotificationChannel.SMS and not _phone_may_reset(user):
        return None
    recent = db.scalar(select(func.count()).select_from(PasswordReset).where(
        PasswordReset.user_id == user.id, PasswordReset.channel != "support",
        PasswordReset.created_at > utcnow() - timedelta(hours=1)))
    if (recent or 0) >= MAX_PER_HOUR:
        return None
    _retire(db, user.id, "email", "sms")
    code = new_code()
    db.add(PasswordReset(user_id=user.id, channel=channel.value, code_hash=_hash(user.id, code),
                         expires_at=utcnow() + CODE_TTL))
    db.add(NotificationOutbox(user_id=user.id, channel=channel, template=TEMPLATE, payload={"code": code}))
    audit(db, None, "user.password_reset_requested", "user", user.id, channel=channel.value)
    return code


def issue_support_code(db: Session, user: User, admin_id: uuid.UUID) -> tuple[PasswordReset, str]:
    _retire(db, user.id, "support")
    code = new_code()
    row = PasswordReset(user_id=user.id, channel="support", code_hash=_hash(user.id, code),
                        expires_at=utcnow() + SUPPORT_TTL, created_by=admin_id)
    db.add(row)
    audit(db, admin_id, "user.reset_code_issued", "user", user.id)
    return row, code


def _spend_attempts(user_id: uuid.UUID) -> list[uuid.UUID]:
    """Count one attempt on every live code before comparing (own transaction, so the count survives
    the refused request, and concurrent guesses cannot exceed the limit)."""
    with SessionLocal() as s:
        ids = s.scalars(update(PasswordReset).where(
            PasswordReset.user_id == user_id, PasswordReset.used_at.is_(None),
            PasswordReset.expires_at > utcnow(), PasswordReset.attempts < MAX_ATTEMPTS,
        ).values(attempts=PasswordReset.attempts + 1).returning(PasswordReset.id)).all()
        s.commit()
        return list(ids)


def reset(db: Session, identifier: str, code: str, new_password: str) -> User | None:
    """Set the new password when the code is right; None otherwise."""
    found = find_user(db, identifier)
    if found is None:
        return None
    ids = _spend_attempts(found.id)
    if not ids:
        return None
    user = db.scalars(select(User).where(User.id == found.id).with_for_update()
                      .execution_options(populate_existing=True)).one()
    if identifier not in (user.phone, user.email):  # number detached meanwhile
        return None
    wanted = _hash(user.id, code)
    rows = db.scalars(select(PasswordReset).where(
        PasswordReset.id.in_(ids), PasswordReset.used_at.is_(None),
        PasswordReset.expires_at > utcnow()).with_for_update()).all()
    row = next((r for r in rows if hmac.compare_digest(r.code_hash, wanted)), None)
    if row is None or not user.is_active:
        return None
    row.used_at = utcnow()
    db.flush()
    retire_all(db, user.id)
    user.password_hash = hash_password(new_password)
    user.token_version += 1
    if row.channel == "sms" and user.phone_verified_at is None:
        user.phone_verified_at = utcnow()  # the SMS proved it
    audit(db, user.id, "user.password_reset", "user", user.id, channel=row.channel)
    return user
