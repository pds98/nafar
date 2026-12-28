"""Notifications in the app: written once per person and subject, honouring each person's choices.

- `notify` for one person (an invitation, a reminder);
- `fanout` to tell the followers of someone: queued, then sent by the worker (`send_fanouts`) in
  batches ordered by follower id, so a talent followed by millions never slows a request down;
- `send_reminders` when a reminder is due; `purge_old` after RETENTION.
Only titles and display names go in `params`: never a phone number, never anything about a child.
"""

import uuid
from datetime import timedelta

from sqlalchemy import delete, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import (
    Event,
    EventStatus,
    Follow,
    Notification,
    NotificationFanout,
    NotificationKind,
    NotificationPrefs,
    Recital,
    RecitalStatus,
    Reminder,
    utcnow,
)

BATCH = 5000
RETENTION = timedelta(days=60)
RECITAL_LEAD = timedelta(minutes=10)
EVENT_LEAD = timedelta(minutes=30)

_PREF = {
    NotificationKind.LIVE_FOLLOWED: NotificationPrefs.lives,
    NotificationKind.CLIP_FOLLOWED: NotificationPrefs.clips,
    NotificationKind.REMINDER_RECITAL: NotificationPrefs.reminders,
    NotificationKind.REMINDER_EVENT: NotificationPrefs.reminders,
    NotificationKind.INVITATION: NotificationPrefs.invitations,
}


def _muted(db: Session, user_ids: list[uuid.UUID], kind: NotificationKind) -> set[uuid.UUID]:
    if not user_ids:
        return set()
    return set(db.scalars(select(NotificationPrefs.user_id).where(
        NotificationPrefs.user_id.in_(user_ids), _PREF[kind].is_(False))).all())


def _insert(db: Session, user_ids: list[uuid.UUID], kind: NotificationKind, ref: str, params: dict) -> int:
    muted = _muted(db, user_ids, kind)
    rows = [{"id": uuid.uuid4(), "user_id": u, "kind": kind, "ref": ref[:80], "params": params,
             "created_at": utcnow()} for u in user_ids if u not in muted]
    if not rows:
        return 0
    db.execute(insert(Notification).values(rows).on_conflict_do_nothing(
        index_elements=["user_id", "kind", "ref"]))
    return len(rows)


def notify(db: Session, user_id: uuid.UUID, kind: NotificationKind, ref: str, params: dict) -> None:
    """In the caller's transaction."""
    _insert(db, [user_id], kind, ref, params)


def notify_many(db: Session, user_ids: list[uuid.UUID], kind: NotificationKind, ref: str, params: dict) -> None:
    """The same line for a small, known list of people, in the caller's transaction."""
    _insert(db, user_ids, kind, ref, params)


def fanout(db: Session, followers_of: uuid.UUID, kind: NotificationKind, ref: str, params: dict) -> None:
    """Queue 'tell my followers' (in the caller's transaction); the worker sends it."""
    db.add(NotificationFanout(followers_of=followers_of, kind=kind, ref=ref[:80], params=params))


def send_fanouts(db: Session, limit: int = 20) -> int:
    """One batch per pending fanout and pass. Commits each batch."""
    sent = 0
    jobs = db.scalars(select(NotificationFanout).where(NotificationFanout.done_at.is_(None))
                      .order_by(NotificationFanout.created_at).limit(limit).with_for_update(skip_locked=True)).all()
    for job in jobs:
        q = select(Follow.follower_id).where(Follow.creator_id == job.followers_of)
        if job.cursor is not None:
            q = q.where(Follow.follower_id > job.cursor)
        ids = list(db.scalars(q.order_by(Follow.follower_id).limit(BATCH)).all())
        sent += _insert(db, ids, job.kind, job.ref, job.params)
        job.sent += len(ids)
        if ids:
            job.cursor = ids[-1]
        if len(ids) < BATCH:
            job.done_at = utcnow()
    db.commit()
    return sent


def remind_at(kind: str, starts_at):
    lead = RECITAL_LEAD if kind == "recital" else EVENT_LEAD
    return max(starts_at - lead, utcnow())


def send_reminders(db: Session, limit: int = 1000) -> int:
    due = db.scalars(select(Reminder).where(Reminder.sent_at.is_(None), Reminder.remind_at <= utcnow())
                     .order_by(Reminder.remind_at).limit(limit).with_for_update(skip_locked=True)).all()
    sent = 0
    for rem in due:
        rem.sent_at = utcnow()
        if rem.target_kind == "recital":
            r = db.get(Recital, rem.target_id)
            if r is None or r.status not in (RecitalStatus.SCHEDULED, RecitalStatus.LIVE):
                continue
            notify(db, rem.user_id, NotificationKind.REMINDER_RECITAL, f"recital:{r.id}",
                   {"recital_id": str(r.id), "title": r.title, "starts_at": r.scheduled_at.isoformat(),
                    "live": r.status == RecitalStatus.LIVE})
        else:
            ev = db.get(Event, rem.target_id)
            if ev is None or ev.status in (EventStatus.DRAFT, EventStatus.CANCELLED, EventStatus.POSTPONED):
                continue
            notify(db, rem.user_id, NotificationKind.REMINDER_EVENT, f"event:{ev.id}",
                   {"event_id": str(ev.id), "title": ev.title, "starts_at": ev.starts_at.isoformat()})
        sent += 1
    db.commit()
    return sent


_last_purge = None


def purge_old(db: Session, force: bool = False) -> int:
    """At most once an hour per worker."""
    global _last_purge  # noqa: PLW0603
    now = utcnow()
    if not force and _last_purge is not None and now - _last_purge < timedelta(hours=1):
        return 0
    _last_purge = now
    n = db.execute(delete(Notification).where(Notification.created_at < utcnow() - RETENTION)).rowcount or 0
    db.execute(delete(NotificationFanout).where(NotificationFanout.done_at < utcnow() - RETENTION))
    db.execute(delete(Reminder).where(Reminder.sent_at < utcnow() - RETENTION))
    db.commit()
    return n
