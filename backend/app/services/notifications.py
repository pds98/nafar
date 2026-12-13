"""Notification outbox. SIMULATED in Phase 1: no SMS/push/email leaves the platform.

A real provider (e.g. a Senegalese SMS aggregator) plugs into `dispatch_outbox` later;
the outbox row is written in the same transaction as the business change, so a message
is never lost or sent for a change that was rolled back.
"""

import logging
import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import NotificationChannel, NotificationOutbox, User, utcnow
from app.sms_templates import language_or_default, render

log = logging.getLogger("nafar.notifications")


def notify_user(db: Session, user_id: uuid.UUID, template: str, priority: str = "normal", **payload) -> None:
    db.add(
        NotificationOutbox(
            user_id=user_id,
            channel=NotificationChannel.SMS,
            template=template,
            payload={k: str(v) for k, v in payload.items()},
            priority=priority,
        )
    )


def notify_phone(db: Session, phone: str, template: str, lang: str | None = None, **payload) -> None:
    """Message to a number that may have no account: `lang` picks the SMS language."""
    payload["lang"] = language_or_default(lang)
    db.add(
        NotificationOutbox(
            phone=phone,
            channel=NotificationChannel.SMS,
            template=template,
            payload={k: str(v) for k, v in payload.items()},
        )
    )


def _redact_code(row: NotificationOutbox) -> None:
    if "code" in row.payload:  # one-time codes must not outlive delivery
        row.payload = {k: ("[redacted]" if k == "code" else v) for k, v in row.payload.items()}


def dispatch_outbox(db: Session, limit: int = 500) -> int:
    """Send queued messages, emergency first. Returns the number processed."""
    rows = db.scalars(
        select(NotificationOutbox)
        .where(NotificationOutbox.status == "queued")
        .order_by((NotificationOutbox.priority == "emergency").desc(), NotificationOutbox.created_at)
        .limit(limit)
        .with_for_update(skip_locked=True)
    ).all()
    simulated = get_settings().sms_simulated
    for row in rows:
        if not simulated:  # pragma: no cover - no real provider in Phase 1
            raise RuntimeError("No SMS provider configured; keep NAFAR_SMS_SIMULATED=true")
        user = db.get(User, row.user_id) if row.user_id else None
        to = row.phone or (user.phone if user else None)
        lang = row.payload.get("lang") or (user.preferred_language if user else None)
        masked = f"{to[:4]}…{to[-2:]}" if to else None
        try:
            text = render(row.template, lang, row.payload)  # what a real provider would send
        except (KeyError, IndexError, ValueError):
            # One broken row must not block every later SMS (sign-in codes included).
            log.exception("SMS template %s could not be rendered; row %s marked failed", row.template, row.id)
            row.status = "failed"
            _redact_code(row)
            continue
        log.info("[SIMULATED %s] to=%s template=%s lang=%s chars=%d", row.channel.value, masked,
                 row.template, language_or_default(lang), len(text))
        row.status = "simulated_sent"
        _redact_code(row)
        row.sent_at = utcnow()
    db.commit()
    return len(rows)
