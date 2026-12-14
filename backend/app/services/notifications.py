"""Notification outbox. Simulated while NAFAR_SMS_SIMULATED is true; otherwise each SMS goes to
the provider routed for its number (app.providers.sms: Twilio, Orange Senegal).

The outbox row is written in the same transaction as the business change, so a message
is never lost or sent for a change that was rolled back.
"""

import logging
import uuid
from datetime import timedelta

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from app.models import NotificationChannel, NotificationOutbox, User, utcnow
from app.providers.sms import PermanentSmsError, TransientSmsError
from app.providers.sms import router as sms_router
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


MAX_ATTEMPTS = 3
SEND_LEASE = timedelta(minutes=2)  # a worker that died mid-send releases its rows after this


def _claim(db: Session, limit: int) -> tuple[list[tuple[uuid.UUID, str, str]], int]:
    """Mark due rows `sending` and render their text, in one short transaction.
    Returns ([(row id, phone, text)], rows processed). Rows that cannot be rendered or addressed
    fail here."""
    now = utcnow()
    rows = db.scalars(
        select(NotificationOutbox)
        .where(or_(NotificationOutbox.status == "queued",
                   (NotificationOutbox.status == "sending") & (NotificationOutbox.claimed_at < now - SEND_LEASE)))
        .order_by((NotificationOutbox.priority == "emergency").desc(), NotificationOutbox.created_at)
        .limit(limit)
        .with_for_update(skip_locked=True)
    ).all()
    out = []
    for row in rows:
        user = db.get(User, row.user_id) if row.user_id else None
        to = row.phone or (user.phone if user else None)
        lang = row.payload.get("lang") or (user.preferred_language if user else None)
        try:
            text = render(row.template, lang, row.payload)
        except (KeyError, IndexError, ValueError):
            # One broken row must not block every later SMS (sign-in codes included).
            log.exception("SMS template %s could not be rendered; row %s marked failed", row.template, row.id)
            row.status, row.last_error = "failed", "template"
            _redact_code(row)
            continue
        if not to:
            row.status, row.last_error = "failed", "no_phone"
            _redact_code(row)
            continue
        row.status, row.claimed_at, row.attempts = "sending", now, row.attempts + 1
        out.append((row.id, to, text))
    db.commit()
    return out, len(rows)


def dispatch_outbox(db: Session, limit: int = 500) -> int:
    """Send queued messages, emergency first. Returns the number processed.

    Provider calls happen outside any transaction (claim, send, record), so a slow provider never
    holds database locks. A network error or provider outage puts the row back in the queue, up to
    MAX_ATTEMPTS; a refused number fails at once. Codes are redacted once the row is final.
    """
    claimed, processed = _claim(db, limit)
    r = sms_router()
    results: dict[uuid.UUID, tuple[str, str | None, str | None]] = {}
    for row_id, to, text in claimed:
        masked = f"{to[:4]}…{to[-2:]}"
        try:
            provider = r.provider_for(to)
            ref = provider.send(to, text)
            results[row_id] = ("simulated_sent" if provider.name == "simulated" else "sent", ref, None)
            log.info("SMS sent via %s to=%s", provider.name, masked)
        except PermanentSmsError as e:
            log.warning("SMS refused to=%s: %s", masked, e)
            results[row_id] = ("failed", None, str(e)[:200])
        except TransientSmsError as e:
            log.warning("SMS deferred to=%s: %s", masked, e)
            results[row_id] = ("retry", None, str(e)[:200])
    for row_id, (status, ref, error) in results.items():
        row = db.get(NotificationOutbox, row_id, with_for_update=True)
        if row is None or row.status != "sending":
            continue
        if status == "retry":
            status = "queued" if row.attempts < MAX_ATTEMPTS else "failed"
        row.status, row.last_error = status, error
        if ref:
            row.provider_ref = ref[:80]
        if status != "queued":
            _redact_code(row)
        if status in ("sent", "simulated_sent"):
            row.sent_at = utcnow()
    db.commit()
    return processed
