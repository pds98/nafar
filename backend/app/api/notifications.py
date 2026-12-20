"""The bell: my notifications, what I want to hear about, and my reminders."""

import uuid

from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.db import get_db
from app.errors import conflict, not_found
from app.models import (
    Event,
    EventStatus,
    Notification,
    NotificationPrefs,
    RecitalStatus,
    Reminder,
    utcnow,
)
from app.schemas import NotificationOut, NotificationPageOut, NotificationPrefsIO, NotificationReadIn, ReminderOut
from app.services.notify import remind_at

router = APIRouter(tags=["notifications"])

PREF_FIELDS = ("lives", "clips", "reminders", "invitations")


@router.get("/notifications", response_model=NotificationPageOut)
def notifications(limit: int = Query(default=50, ge=1, le=100), p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    rows = db.scalars(select(Notification).where(Notification.user_id == p.id)
                      .order_by(Notification.created_at.desc()).limit(limit)).all()
    unread = db.scalar(select(func.count()).select_from(Notification).where(
        Notification.user_id == p.id, Notification.read_at.is_(None))) or 0
    return NotificationPageOut(unread=unread, items=[
        NotificationOut(id=n.id, kind=n.kind.value, params=n.params or {}, read=n.read_at is not None,
                        created_at=n.created_at) for n in rows])


@router.post("/notifications/read", status_code=204)
def mark_read(data: NotificationReadIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    q = update(Notification).where(Notification.user_id == p.id, Notification.read_at.is_(None))
    if data.ids is not None:
        q = q.where(Notification.id.in_(data.ids))
    db.execute(q.values(read_at=utcnow()))
    db.commit()
    return Response(status_code=204)


@router.get("/notifications/prefs", response_model=NotificationPrefsIO)
def get_prefs(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    row = db.get(NotificationPrefs, p.id)
    return NotificationPrefsIO() if row is None else NotificationPrefsIO(**{f: getattr(row, f) for f in PREF_FIELDS})


@router.put("/notifications/prefs", response_model=NotificationPrefsIO)
def put_prefs(data: NotificationPrefsIO, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    row = db.get(NotificationPrefs, p.id) or NotificationPrefs(user_id=p.id)
    for f in PREF_FIELDS:
        setattr(row, f, getattr(data, f))
    row.updated_at = utcnow()
    db.add(row)
    db.commit()
    return data


# ------------------------------------------------------------------ reminders
def _start_of(db: Session, kind: str, target_id: uuid.UUID, p: Principal):
    if kind == "recital":
        from app.api.recitals import _load  # noqa: PLC0415 - same visibility rules as the recital page
        r = _load(db, target_id, p)
        if r.status not in (RecitalStatus.SCHEDULED, RecitalStatus.LIVE):
            raise conflict("bad_status", f"The recital is {r.status.value}")
        return r.scheduled_at
    ev = db.get(Event, target_id)
    if ev is None or ev.status == EventStatus.DRAFT:
        raise not_found("event")
    if ev.status in (EventStatus.CANCELLED, EventStatus.COMPLETED):
        raise conflict("bad_status", f"The event is {ev.status.value}")
    return ev.starts_at


def _reminder_out(r: Reminder) -> ReminderOut:
    return ReminderOut(target_kind=r.target_kind, target_id=r.target_id, remind_at=r.remind_at,
                       sent=r.sent_at is not None)


@router.get("/reminders", response_model=list[ReminderOut])
def reminders(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(select(Reminder).where(Reminder.user_id == p.id, Reminder.sent_at.is_(None))
                      .order_by(Reminder.remind_at).limit(200)).all()
    return [_reminder_out(r) for r in rows]


@router.put("/reminders/{kind}/{target_id}", response_model=ReminderOut)
def set_reminder(kind: str, target_id: uuid.UUID, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    if kind not in ("recital", "event"):
        raise not_found("reminder")
    starts = _start_of(db, kind, target_id, p)
    row = db.get(Reminder, (p.id, kind, target_id)) or Reminder(user_id=p.id, target_kind=kind, target_id=target_id)
    row.remind_at, row.sent_at = remind_at(kind, starts), None
    db.add(row)
    db.commit()
    return _reminder_out(row)


@router.delete("/reminders/{kind}/{target_id}", status_code=204)
def delete_reminder(kind: str, target_id: uuid.UUID, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    row = db.get(Reminder, (p.id, kind, target_id))
    if row is not None:
        db.delete(row)
        db.commit()
    return Response(status_code=204)
