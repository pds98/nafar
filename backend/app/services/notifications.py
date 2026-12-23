"""Notification outbox. Simulated while NAFAR_SMS_SIMULATED is true; otherwise each SMS goes to
the provider routed for its number (app.providers.sms: Twilio, Orange Senegal). E-mails go through
the SMTP server (app.providers.email).

The outbox row is written in the same transaction as the business change, so a message
is never lost or sent for a change that was rolled back.
"""

import logging
import uuid
from datetime import datetime, timedelta

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from app import email_templates
from app.models import NotificationChannel, NotificationOutbox, User, utcnow
from app.providers import email as email_provider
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


def redact_code(row: NotificationOutbox) -> None:
    if "code" in row.payload:  # one-time codes must not outlive delivery
        row.payload = {k: ("[redacted]" if k == "code" else v) for k, v in row.payload.items()}


MAX_ATTEMPTS = 3
RETRY_DELAYS = (timedelta(minutes=1), timedelta(minutes=5))  # after the 1st and 2nd failed attempts
BATCH = 25
# A claimed row is released after this. A batch sends BATCH messages one after the other, each
# bounded by the provider timeout (8 s by default), so a live worker always finishes well within it.
SEND_LEASE = timedelta(minutes=5)


def _claim(db: Session, limit: int) -> tuple[list[tuple[uuid.UUID, str, str, str | None]], int, datetime]:
    """Mark due rows `sending` and render their text, in one short transaction.
    Returns ([(row id, address, text, e-mail subject or None)], rows processed, claim time). Rows that cannot be rendered or
    addressed, or were already tried MAX_ATTEMPTS times (worker crashes included), fail here."""
    now = utcnow()
    rows = db.scalars(
        select(NotificationOutbox)
        .where(or_((NotificationOutbox.status == "queued")
                   & or_(NotificationOutbox.next_attempt_at.is_(None), NotificationOutbox.next_attempt_at <= now),
                   (NotificationOutbox.status == "sending") & (NotificationOutbox.claimed_at < now - SEND_LEASE)))
        .order_by((NotificationOutbox.priority == "emergency").desc(), NotificationOutbox.created_at)
        .limit(limit)
        .with_for_update(skip_locked=True)
    ).all()
    out = []
    for row in rows:
        if row.attempts >= MAX_ATTEMPTS:
            row.status, row.last_error = "failed", row.last_error or "max_attempts"
            redact_code(row)
            continue
        user = db.get(User, row.user_id) if row.user_id else None
        by_email = row.channel == NotificationChannel.EMAIL
        if by_email:
            to = user.email if user else None
        else:
            to = row.phone or (user.phone if user else None)
        lang = row.payload.get("lang") or (user.preferred_language if user else None)
        try:
            subject = None
            if by_email:
                subject, text = email_templates.render(row.template, lang, row.payload)
            else:
                text = render(row.template, lang, row.payload)
        except (KeyError, IndexError, ValueError):
            # One broken row must not block every later SMS (sign-in codes included).
            log.exception("Message template %s could not be rendered; row %s marked failed", row.template, row.id)
            row.status, row.last_error = "failed", "template"
            redact_code(row)
            continue
        if not to:
            row.status, row.last_error = "failed", "no_email" if by_email else "no_phone"
            redact_code(row)
            continue
        row.status, row.claimed_at, row.attempts = "sending", now, row.attempts + 1
        out.append((row.id, to, text, subject))
    db.commit()
    return out, len(rows), now


def _record(db: Session, row_id: uuid.UUID, claimed_at: datetime, status: str, ref: str | None,
            error: str | None) -> None:
    """Write one result at once (a crash later in the batch cannot make this SMS go out again).
    Only the claim that sent it may write: a row reclaimed by another worker is left alone."""
    row = db.get(NotificationOutbox, row_id, with_for_update=True, populate_existing=True)
    if row is None or row.status != "sending" or row.claimed_at != claimed_at:
        db.rollback()
        return
    if status == "retry":
        if row.attempts < MAX_ATTEMPTS:  # wait before trying again: outages rarely last seconds
            status = "queued"
            row.next_attempt_at = utcnow() + RETRY_DELAYS[min(row.attempts, len(RETRY_DELAYS)) - 1]
        else:
            status = "failed"
    row.status, row.last_error = status, error
    if ref:
        row.provider_ref = ref[:80]
    if status != "queued":
        redact_code(row)
    if status in ("sent", "simulated_sent"):
        row.sent_at = utcnow()
    db.commit()


def cancel_queued(db: Session, phone: str, template: str) -> None:
    """Drop messages not sent yet (e.g. a sign-in code replaced by a newer one)."""
    for row in db.scalars(select(NotificationOutbox).where(
            NotificationOutbox.phone == phone, NotificationOutbox.template == template,
            NotificationOutbox.status == "queued").with_for_update(skip_locked=True)).all():
        row.status, row.last_error = "cancelled", "superseded"
        redact_code(row)


def _send_one(r, to: str, text: str) -> tuple[str, str | None, str | None]:
    masked = f"{to[:4]}…{to[-2:]}"
    try:
        provider = r.provider_for(to)
        ref = provider.send(to, text)
    except PermanentSmsError as e:
        log.warning("SMS refused to=%s: %s", masked, e)
        return "failed", None, str(e)[:200]
    except TransientSmsError as e:
        log.warning("SMS deferred to=%s: %s", masked, e)
        return "retry", None, str(e)[:200]
    except Exception as e:  # noqa: BLE001 - an unexpected provider reply must not stop the batch
        log.exception("SMS provider error to=%s", masked)
        return "retry", None, f"unexpected {type(e).__name__}"
    log.info("SMS sent via %s to=%s", provider.name, masked)
    return ("simulated_sent" if provider.name == "simulated" else "sent"), ref, None


def _send_email(to: str, subject: str, text: str) -> tuple[str, str | None, str | None]:
    try:
        ref = email_provider.send(to, subject, text)
    except email_provider.PermanentEmailError as e:
        log.warning("E-mail refused: %s", e)
        return "failed", None, str(e)[:200]
    except email_provider.TransientEmailError as e:
        log.warning("E-mail deferred: %s", e)
        return "retry", None, str(e)[:200]
    except Exception as e:  # noqa: BLE001 - one bad address must not stop the batch
        log.exception("E-mail error")
        return "retry", None, f"unexpected {type(e).__name__}"
    return "sent", ref, None


def dispatch_outbox(db: Session, limit: int = 500) -> int:
    """Send queued messages, emergency first, in batches of BATCH. Returns the number processed.

    Provider calls happen outside any transaction (claim, send, record), so a slow provider never
    holds database locks. Each result is written as soon as it is known. A network error or provider
    outage puts the row back in the queue, up to MAX_ATTEMPTS; a refused number fails at once.
    Codes are redacted once the row is final.
    """
    r = sms_router()
    processed = 0
    while processed < limit:
        claimed, n, claimed_at = _claim(db, min(BATCH, limit - processed))
        processed += n
        for row_id, to, text, subject in claimed:
            result = _send_one(r, to, text) if subject is None else _send_email(to, subject, text)
            _record(db, row_id, claimed_at, *result)
        if n < BATCH:
            break
    return processed
