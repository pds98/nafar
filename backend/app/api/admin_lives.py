"""Every live of the platform on one page, for the people who moderate it.

Three kinds: recitals hosted by members, lives in community rooms, and the main stage of events.
Reading only: a live is ended or cancelled with its own address (`/recitals/{id}/end`,
`/connect/lives/{id}/end`, `/live-sessions/{id}/end`), where the reason goes to the audit log.
"""

import uuid
from datetime import datetime, timedelta
from typing import Literal

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app import live_counters
from app.api.connect import _names
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.db import get_db
from app.models import (
    AuditLog,
    Event,
    LiveSession,
    LiveStatus,
    Recital,
    RecitalStatus,
    Room,
    RoomLive,
    RoomLiveStatus,
    utcnow,
)
from app.rbac import P, Target

router = APIRouter(tags=["admin-console"])

State = Literal["on_air", "upcoming", "past"]
STALE_AFTER = timedelta(hours=12)  # planned, never started: listed last

STATUSES = {
    "recital": (Recital, {"on_air": (RecitalStatus.LIVE,), "upcoming": (RecitalStatus.SCHEDULED,),
                          "past": (RecitalStatus.ENDED, RecitalStatus.CANCELLED)}),
    "room": (RoomLive, {"on_air": (RoomLiveStatus.LIVE,),
                        "upcoming": (RoomLiveStatus.SCHEDULED, RoomLiveStatus.PENDING_REVIEW),
                        "past": (RoomLiveStatus.ENDED, RoomLiveStatus.REJECTED)}),
    "event": (LiveSession, {"on_air": (LiveStatus.LIVE,), "upcoming": (LiveStatus.SCHEDULED,),
                            "past": (LiveStatus.ENDED,)}),
}


class AdminLiveOut(BaseModel):
    kind: Literal["recital", "room", "event"]
    id: uuid.UUID
    title: str
    host_name: str  # community name; empty for the main stage of an event
    place: str  # the room or the event; empty for a recital
    event_id: uuid.UUID | None = None
    private: bool = False  # by invitation, or in a private room
    state: State
    cancelled: bool = False  # closed without ever going on air
    late: bool = False  # planned for a time long gone, never started
    ended_by_moderator: bool = False
    scheduled_at: datetime
    started_at: datetime | None
    ended_at: datetime | None
    created_at: datetime
    seats_taken: int | None = None  # recitals only
    capacity: int | None = None
    here: int | None = None  # people there right now, while on air
    can_end: bool
    simulated: bool


class AdminLivesOut(BaseModel):
    counts: dict[State, int]
    items: list[AdminLiveOut]


def _order(model, state: State):
    if state == "on_air":
        return (model.started_at.desc(), model.id)
    if state == "upcoming":  # soonest first, then those that never started
        return (model.scheduled_at < utcnow() - STALE_AFTER, model.scheduled_at, model.id)
    return (func.coalesce(model.ended_at, model.scheduled_at).desc(), model.id)


def _key(x: AdminLiveOut):
    if x.state == "on_air":
        return (0, -(x.started_at or x.scheduled_at).timestamp())
    if x.state == "upcoming":
        return (int(x.late), x.scheduled_at.timestamp())
    return (0, -(x.ended_at or x.scheduled_at).timestamp())


@router.get("/admin/lives", response_model=AdminLivesOut)
def list_lives(state: State = "on_air", limit: int = Query(default=50, ge=1, le=100),
               offset: int = Query(default=0, ge=0, le=5000),
               p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Every live ever created: on air now, coming up, or over (ended or cancelled)."""
    p.require(P.CONNECT_MODERATE)
    counts: dict[str, int] = {}
    for st in ("on_air", "upcoming", "past"):
        counts[st] = sum(db.scalar(select(func.count()).select_from(m).where(m.status.in_(by[st]))) or 0
                         for m, by in STATUSES.values())

    def rows(kind: str, *extra):
        m, by = STATUSES[kind]
        q = select(m, *extra)
        if kind == "room":
            q = q.join(Room, Room.id == RoomLive.room_id)
        elif kind == "event":
            q = q.join(Event, Event.id == LiveSession.event_id)
        return db.execute(q.where(m.status.in_(by[state])).order_by(*_order(m, state)).limit(offset + limit)).all()

    recitals = [r for (r,) in rows("recital")]
    rooms = rows("room", Room.name, Room.is_private)
    events = rows("event", Event.title)
    names = _names(db, {r.host_id for r in recitals} | {lv.host_id for lv, _, _ in rooms})
    old = utcnow() - STALE_AFTER

    def common(x) -> dict:
        return {"id": x.id, "title": x.title, "state": state, "scheduled_at": x.scheduled_at,
                "started_at": x.started_at, "ended_at": x.ended_at, "created_at": x.created_at,
                "cancelled": state == "past" and x.started_at is None,
                "late": state == "upcoming" and x.scheduled_at < old,
                "simulated": x.provider in ("simulated", "pending")}

    items = [AdminLiveOut(kind="recital", host_name=names.get(r.host_id, ""), place="",
                          private=r.audience.value == "invite", ended_by_moderator=r.ended_by_moderator,
                          seats_taken=r.seats_taken, capacity=r.capacity, can_end=state != "past", **common(r))
             for r in recitals]
    items += [AdminLiveOut(kind="room", host_name=names.get(lv.host_id, ""), place=room, private=private,
                           ended_by_moderator=lv.ended_by_moderator, can_end=state != "past", **common(lv))
              for lv, room, private in rooms]
    items += [AdminLiveOut(kind="event", host_name="", place=event, event_id=s.event_id,
                           can_end=state != "past" and p.can(P.STREAM_MANAGE, Target(event_id=str(s.event_id))),
                           **common(s))
              for s, event in events]
    items = sorted(items, key=_key)[offset:offset + limit]
    if state == "on_air":
        for x in items:
            x.here = len(live_counters.here(x.id)) if x.kind == "recital" else live_counters.audience(x.id)

    # The page refreshes itself: note the read once per 10 minutes per person, not every refresh.
    if db.scalar(select(AuditLog.id).where(AuditLog.actor_id == p.id, AuditLog.action == "admin.lives_viewed",
                                           AuditLog.at >= utcnow() - timedelta(minutes=10)).limit(1)) is None:
        audit(db, p.id, "admin.lives_viewed", "platform", "all")
        db.commit()
    return AdminLivesOut(counts=counts, items=items)
