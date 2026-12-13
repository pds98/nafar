import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from app.api.deps import Principal, current_principal
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    AllocationCategory,
    AllocationRun,
    Application,
    ApplicationStatus,
    CapacityStatus,
    Event,
    EventStatus,
    EventVenue,
    SensitiveAction,
    SensitiveActionKind,
    SensitiveActionStatus,
    Venue,
    VenueStatus,
    utcnow,
)
from app.rbac import P, Target
from app.schemas import (
    AlertIn,
    EventIn,
    EventOut,
    EventPatch,
    EventVenueIn,
    EventVenueOut,
    PostponeIn,
    ReasonIn,
    SensitiveActionOut,
)
from app.services import allocation, reservations
from app.services.notifications import notify_user

router = APIRouter(tags=["events"])


def ev_target(ev: EventVenue) -> Target:
    return Target(event_id=str(ev.event_id), venue_id=str(ev.venue_id), region=ev.venue.region)


def load_event(db: Session, event_id: uuid.UUID, lock: bool = False) -> Event:
    q = select(Event).where(Event.id == event_id)
    if lock:
        q = q.with_for_update()
    else:
        q = q.options(selectinload(Event.venues).selectinload(EventVenue.categories))
    event = db.scalars(q).first()
    if event is None:
        raise not_found("event")
    return event


def event_out(event: Event) -> EventOut:
    fields = {f: getattr(event, f) for f in EventOut.model_fields if f != "venues"}
    return EventOut(**fields, venues=[
        EventVenueOut(
            event_venue_id=ev.id,
            venue=ev.venue,
            approved_capacity=ev.approved_capacity,
            capacity_status=ev.capacity_status,
            held_seats=ev.held_seats,
            categories=ev.categories,
        )
        for ev in event.venues
    ])


@router.get("/events", response_model=list[EventOut])
def list_events(db: Session = Depends(get_db)):
    events = db.scalars(
        select(Event)
        .where(Event.status != EventStatus.DRAFT)
        .options(selectinload(Event.venues).selectinload(EventVenue.categories))
        .order_by(Event.starts_at)
    ).all()
    return [event_out(e) for e in events]


@router.get("/events/{event_id}", response_model=EventOut)
def get_event(event_id: uuid.UUID, db: Session = Depends(get_db)):
    return event_out(load_event(db, event_id))


@router.post("/events", response_model=EventOut, status_code=201)
def create_event(data: EventIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.EVENT_WRITE)
    event = Event(**data.model_dump(), created_by=p.id)
    db.add(event)
    db.flush()
    audit(db, p.id, "event.created", "event", event.id, title=event.title)
    db.commit()
    return event_out(load_event(db, event.id))


@router.patch("/events/{event_id}", response_model=EventOut)
def patch_event(event_id: uuid.UUID, data: EventPatch, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    p.require(P.EVENT_WRITE, Target(event_id=str(event_id)))
    event = load_event(db, event_id, lock=True)
    if event.status in (EventStatus.CANCELLED, EventStatus.COMPLETED):
        raise conflict("event_closed", "This event can no longer be edited")
    changes = data.model_dump(exclude_unset=True)
    if event.status != EventStatus.DRAFT and {"max_party_size", "confirmation_window_hours"} & changes.keys():
        raise conflict("rules_frozen", "Allocation rules are frozen once registration has opened")
    for k, v in changes.items():
        setattr(event, k, v)
    audit(db, p.id, "event.updated", "event", event.id, **{k: str(v) for k, v in changes.items()})
    db.commit()
    return event_out(load_event(db, event_id))


@router.post("/events/{event_id}/venues", response_model=EventOut, status_code=201)
def add_event_venue(event_id: uuid.UUID, data: EventVenueIn, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    event = load_event(db, event_id, lock=True)
    venue = db.get(Venue, data.venue_id)
    if venue is None:
        raise not_found("venue")
    target = Target(event_id=str(event_id), venue_id=str(venue.id), region=venue.region)
    p.require(P.CAPACITY_PROPOSE, target)
    p.require(P.QUOTA_CONFIGURE, target)
    if event.status not in (EventStatus.DRAFT, EventStatus.REGISTRATION_OPEN):
        raise conflict("event_locked", "Venues can only be added before registration closes")
    if venue.status != VenueStatus.APPROVED:
        raise conflict("venue_not_approved", "The venue must be approved first")
    if data.approved_capacity > venue.max_capacity:
        raise DomainError(422, "capacity_above_venue_max",
                          f"Capacity exceeds the venue's declared safety maximum ({venue.max_capacity})")
    codes = [c.code for c in data.categories]
    if len(set(codes)) != len(codes):
        raise DomainError(422, "duplicate_category", "Category codes must be unique")
    if sum(c.quota_seats for c in data.categories) > data.approved_capacity:
        raise DomainError(422, "quotas_exceed_capacity", "Sum of category quotas exceeds approved capacity")
    if db.scalars(select(EventVenue).where(EventVenue.event_id == event_id, EventVenue.venue_id == venue.id)).first():
        raise conflict("venue_already_added", "This venue is already part of the event")
    ev = EventVenue(event_id=event_id, venue_id=venue.id, approved_capacity=data.approved_capacity,
                    capacity_status=CapacityStatus.PROPOSED)
    ev.categories = [AllocationCategory(**c.model_dump()) for c in data.categories]
    db.add(ev)
    db.flush()
    audit(db, p.id, "event_venue.capacity_proposed", "event_venue", ev.id, capacity=data.approved_capacity,
          quotas={c.code: c.quota_seats for c in data.categories})
    db.commit()
    return event_out(load_event(db, event_id))


@router.post("/event-venues/{event_venue_id}/approve-capacity", response_model=EventVenueOut)
def approve_capacity(event_venue_id: uuid.UUID, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    """Capacity is approved by the venue manager (responsible local team), never by the organizer alone."""
    ev = db.scalars(select(EventVenue).where(EventVenue.id == event_venue_id).with_for_update()).first()
    if ev is None:
        raise not_found("event_venue")
    p.require(P.CAPACITY_APPROVE, ev_target(ev))
    ev.capacity_status = CapacityStatus.APPROVED
    ev.capacity_approved_by = p.id
    audit(db, p.id, "event_venue.capacity_approved", "event_venue", ev.id, capacity=ev.approved_capacity)
    db.commit()
    return EventVenueOut(event_venue_id=ev.id, venue=ev.venue, approved_capacity=ev.approved_capacity,
                         capacity_status=ev.capacity_status, held_seats=ev.held_seats, categories=ev.categories)


@router.post("/events/{event_id}/open-registration", response_model=EventOut)
def open_registration(event_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.EVENT_WRITE, Target(event_id=str(event_id)))
    event = load_event(db, event_id, lock=True)
    if event.status != EventStatus.DRAFT:
        raise conflict("bad_transition", f"Cannot open registration from {event.status.value}")
    event.status = EventStatus.REGISTRATION_OPEN
    audit(db, p.id, "event.registration_opened", "event", event.id)
    db.commit()
    return event_out(load_event(db, event_id))


@router.post("/events/{event_id}/close-registration", response_model=EventOut)
def close_registration(event_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.EVENT_WRITE, Target(event_id=str(event_id)))
    event = load_event(db, event_id, lock=True)
    if event.status != EventStatus.REGISTRATION_OPEN:
        raise conflict("bad_transition", f"Cannot close registration from {event.status.value}")
    evs = db.scalars(select(EventVenue).where(EventVenue.event_id == event_id)).all()
    committed = set(db.scalars(select(AllocationRun.event_venue_id).where(
        AllocationRun.event_venue_id.in_([e.id for e in evs]))).all())
    missing = [str(e.id) for e in evs if e.id not in committed]
    if missing:
        raise conflict("lottery_not_committed",
                       "Commit the lottery seed for every venue before closing registration: " + ", ".join(missing))
    event.status = EventStatus.REGISTRATION_CLOSED
    allocation.freeze_entries(db, event.id)
    audit(db, p.id, "event.registration_closed", "event", event.id)
    db.commit()
    return event_out(load_event(db, event_id))


# ------------------------------------------------------------------ four-eyes: cancel / postpone
def _request(db: Session, p: Principal, event_id: uuid.UUID, kind: SensitiveActionKind, reason: str,
             payload: dict) -> SensitiveAction:
    p.require(P.EVENT_CANCEL, Target(event_id=str(event_id)))
    event = load_event(db, event_id, lock=True)
    if event.status in (EventStatus.CANCELLED, EventStatus.COMPLETED):
        raise conflict("event_closed", "This event is already closed")
    pending = db.scalars(select(SensitiveAction).where(
        SensitiveAction.event_id == event_id, SensitiveAction.status == SensitiveActionStatus.PENDING)).first()
    if pending is not None:
        raise conflict("action_pending", "Another sensitive action is already pending for this event")
    action = SensitiveAction(kind=kind, event_id=event_id, reason=reason, payload=payload, requested_by=p.id)
    db.add(action)
    db.flush()
    audit(db, p.id, f"event.{kind.value}_requested", "event", event_id, action_id=action.id, reason=reason)
    db.commit()
    return action


@router.post("/events/{event_id}/cancel", response_model=SensitiveActionOut, status_code=202)
def request_cancel(event_id: uuid.UUID, data: ReasonIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    return _request(db, p, event_id, SensitiveActionKind.CANCEL_EVENT, data.reason, {})


@router.post("/events/{event_id}/postpone", response_model=SensitiveActionOut, status_code=202)
def request_postpone(event_id: uuid.UUID, data: PostponeIn, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    return _request(db, p, event_id, SensitiveActionKind.POSTPONE_EVENT, data.reason,
                    {"new_starts_at": data.new_starts_at.isoformat()})


@router.get("/events/{event_id}/sensitive-actions", response_model=list[SensitiveActionOut])
def list_actions(event_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.EVENT_CANCEL, Target(event_id=str(event_id)))
    return db.scalars(select(SensitiveAction).where(SensitiveAction.event_id == event_id)
                      .order_by(SensitiveAction.created_at.desc())).all()


@router.post("/sensitive-actions/{action_id}/approve", response_model=SensitiveActionOut)
def approve_action(action_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    action = db.scalars(select(SensitiveAction).where(SensitiveAction.id == action_id).with_for_update()).first()
    if action is None:
        raise not_found("sensitive_action")
    p.require(P.EVENT_CANCEL, Target(event_id=str(action.event_id)))
    if action.requested_by == p.id:
        raise forbidden("A second, different person must approve this action")
    if action.status != SensitiveActionStatus.PENDING:
        raise conflict("already_decided", "This action was already decided")
    event = load_event(db, action.event_id, lock=True)
    if event.status in (EventStatus.CANCELLED, EventStatus.COMPLETED):
        raise conflict("event_closed", "This event is already closed")
    if action.kind == SensitiveActionKind.CANCEL_EVENT:
        n = reservations.cancel_all_for_event(db, event, p.id, action.reason)
        event.status = EventStatus.CANCELLED
        audit(db, p.id, "event.cancelled", "event", event.id, action_id=action.id, applications_cancelled=n)
    else:
        from datetime import datetime

        # Only the date moves: the registration / allocation lifecycle continues where it was,
        # and reservations stay valid. (EventStatus.POSTPONED is kept for imported legacy data.)
        event.starts_at = datetime.fromisoformat(action.payload["new_starts_at"])
        holders = db.scalars(select(Application.user_id).where(
            Application.event_id == event.id,
            Application.status.in_([ApplicationStatus.CONFIRMED, ApplicationStatus.SELECTED,
                                    ApplicationStatus.WAITLISTED, ApplicationStatus.APPLIED]))).all()
        for uid in holders:
            notify_user(db, uid, "event_postponed", event=event.title, new_starts_at=event.starts_at.isoformat(),
                        reason=action.reason)
        audit(db, p.id, "event.postponed", "event", event.id, action_id=action.id, new_starts_at=str(event.starts_at))
    event.status_reason = f"{action.kind.value}: {action.reason}"
    action.status = SensitiveActionStatus.EXECUTED
    action.decided_by = p.id
    action.decided_at = utcnow()
    db.commit()
    return action


@router.post("/sensitive-actions/{action_id}/reject", response_model=SensitiveActionOut)
def reject_action(action_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    action = db.scalars(select(SensitiveAction).where(SensitiveAction.id == action_id).with_for_update()).first()
    if action is None:
        raise not_found("sensitive_action")
    p.require(P.EVENT_CANCEL, Target(event_id=str(action.event_id)))
    if action.status != SensitiveActionStatus.PENDING:
        raise conflict("already_decided", "This action was already decided")
    action.status = SensitiveActionStatus.REJECTED
    action.decided_by = p.id
    action.decided_at = utcnow()
    audit(db, p.id, "sensitive_action.rejected", "sensitive_action", action.id)
    db.commit()
    return action


# ------------------------------------------------------------------ emergency communication
@router.post("/events/{event_id}/alerts", status_code=202)
def emergency_alert(event_id: uuid.UUID, data: AlertIn, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    """Emergency broadcast to confirmed / selected attendees (SIMULATED SMS in Phase 1).

    Not gated by four-eyes on purpose: safety messages must not wait. Every send is audited
    and reviewed afterwards. (Open question for the design lane, matrix note 2.)
    """
    event = load_event(db, event_id)
    evs = [ev for ev in event.venues if data.event_venue_id in (None, ev.id)]
    if not evs:
        raise not_found("event_venue")
    for ev in evs:
        p.require(P.ALERT_EMERGENCY, ev_target(ev))
    users = set(db.scalars(select(Application.user_id).where(
        Application.event_venue_id.in_([ev.id for ev in evs]),
        Application.status.in_([ApplicationStatus.CONFIRMED, ApplicationStatus.SELECTED]))).all())
    for uid in users:
        notify_user(db, uid, "emergency_alert", priority="emergency", event=event.title, message=data.message)
    audit(db, p.id, "event.emergency_alert", "event", event_id, recipients=len(users), message=data.message,
          event_venue_id=data.event_venue_id)
    db.commit()
    return {"recipients": len(users), "simulated": True}
