import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from app.api.deps import Principal, current_principal, idempotency_key
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.idempotency import run_idempotent
from app.models import (
    AllocationCategory,
    AllocationRun,
    AllocationRunStatus,
    Application,
    ApplicationStatus,
    CapacityStatus,
    Event,
    EventSession,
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
    EventSessionIn,
    EventSessionOut,
    EventVenueIn,
    EventVenueOut,
    PostponeIn,
    QuotaTransferIn,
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
        q = q.options(selectinload(Event.venues).selectinload(EventVenue.categories),
                      selectinload(Event.sessions))
    event = db.scalars(q).first()
    if event is None:
        raise not_found("event")
    return event


def ev_out(ev: EventVenue) -> EventVenueOut:
    return EventVenueOut(
        event_venue_id=ev.id,
        session_id=ev.session_id,
        venue=ev.venue,
        approved_capacity=ev.approved_capacity,
        capacity_status=ev.capacity_status,
        held_seats=ev.held_seats,
        categories=ev.categories,
    )


def event_out(event: Event) -> EventOut:
    fields = {f: getattr(event, f) for f in EventOut.model_fields if f not in ("venues", "sessions")}
    return EventOut(**fields, sessions=[EventSessionOut.model_validate(s) for s in event.sessions],
                    venues=[ev_out(ev) for ev in event.venues])


@router.get("/events", response_model=list[EventOut])
def list_events(db: Session = Depends(get_db)):
    events = db.scalars(
        select(Event)
        .where(Event.status != EventStatus.DRAFT)
        .options(selectinload(Event.venues).selectinload(EventVenue.categories), selectinload(Event.sessions))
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
    # The announced close time is part of the rules too: moving it after opening would let someone
    # reopen the window (or commit the lottery seed) after seeing who applied.
    frozen = {"max_party_size", "confirmation_window_hours", "registration_closes_at"}
    if event.status != EventStatus.DRAFT and frozen & changes.keys():
        raise conflict("rules_frozen", "Allocation rules are frozen once registration has opened")
    for k, v in changes.items():
        setattr(event, k, v)
    audit(db, p.id, "event.updated", "event", event.id, **{k: str(v) for k, v in changes.items()})
    db.commit()
    return event_out(load_event(db, event_id))


@router.post("/events/{event_id}/sessions", response_model=EventOut, status_code=201)
def add_session(event_id: uuid.UUID, data: EventSessionIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Add a dated session. Venues are then attached per session, each with its own capacity."""
    p.require(P.EVENT_WRITE, Target(event_id=str(event_id)))
    event = load_event(db, event_id, lock=True)
    if event.status not in (EventStatus.DRAFT, EventStatus.REGISTRATION_OPEN):
        raise conflict("event_locked", "Sessions can only be added before registration closes")
    session = EventSession(event_id=event_id, **data.model_dump())
    db.add(session)
    db.flush()
    audit(db, p.id, "event_session.created", "event", event.id, session_id=session.id, label=session.label,
          starts_at=session.starts_at.isoformat())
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
    if data.session_id is not None:
        session = db.get(EventSession, data.session_id)
        if session is None or session.event_id != event_id:
            raise not_found("event_session")
    same_slot = EventVenue.session_id.is_(None) if data.session_id is None else EventVenue.session_id == data.session_id
    if db.scalars(select(EventVenue).where(EventVenue.event_id == event_id, EventVenue.venue_id == venue.id,
                                           same_slot)).first():
        raise conflict("venue_already_added", "This venue is already part of this session of the event")
    ev = EventVenue(event_id=event_id, venue_id=venue.id, session_id=data.session_id,
                    approved_capacity=data.approved_capacity, capacity_status=CapacityStatus.PROPOSED)
    ev.categories = [AllocationCategory(**c.model_dump()) for c in data.categories]
    db.add(ev)
    db.flush()
    audit(db, p.id, "event_venue.capacity_proposed", "event_venue", ev.id, capacity=data.approved_capacity,
          session_id=data.session_id, quotas={c.code: c.quota_seats for c in data.categories})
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
    return ev_out(ev)


@router.post("/event-venues/{event_venue_id}/quota-transfer", response_model=EventVenueOut)
def transfer_quota(event_venue_id: uuid.UUID, data: QuotaTransferIn, p: Principal = Depends(current_principal),
                   key: str | None = Depends(idempotency_key), db: Session = Depends(get_db)):
    """Move unused seats from one category to another (e.g. unclaimed accessibility seats to families).

    Only seats not currently held can move: the source keeps quota >= held (checked here and by the
    database), and the venue's approved capacity is unchanged. Freed seats are offered at once to the
    target category's waiting list, in lottery order. Audited with the reason given. Send an
    Idempotency-Key: a retried request then returns the first result instead of moving seats twice.
    """
    if data.from_code == data.to_code:
        raise DomainError(422, "same_category", "Source and target categories must differ")
    found = db.get(EventVenue, event_venue_id)
    if found is None:
        raise not_found("event_venue")
    p.require(P.QUOTA_CONFIGURE, ev_target(found))
    event_id = found.event_id

    def work() -> EventVenueOut:
        # Global lock order: event, allocation run(s), event_venue, categories. allocation.draw and
        # cancellation take them in the same order, so they serialise instead of deadlocking.
        event = load_event(db, event_id, lock=True)
        if event.status in (EventStatus.CANCELLED, EventStatus.COMPLETED):
            raise conflict("event_closed", "This event is already closed")
        runs = db.scalars(select(AllocationRun).where(AllocationRun.event_venue_id == event_venue_id)
                          .order_by(AllocationRun.id).with_for_update()).all()
        # Between commit and draw the quotas are part of the published lottery: they cannot move.
        # After the draw they may, and the draw keeps the quotas it used (AllocationRun.draw_quotas).
        if any(r.status == AllocationRunStatus.COMMITTED for r in runs):
            raise conflict("lottery_committed", "Quotas are frozen between the lottery commit and the draw")
        ev = db.scalars(select(EventVenue).where(EventVenue.id == event_venue_id).with_for_update()).one()
        cats = {c.code: c for c in db.scalars(
            select(AllocationCategory).where(AllocationCategory.event_venue_id == ev.id)
            .order_by(AllocationCategory.id).with_for_update()).all()}
        src, dst = cats.get(data.from_code), cats.get(data.to_code)
        if src is None or dst is None:
            raise not_found("category")
        free = src.quota_seats - src.held_seats
        if data.seats > free:
            raise conflict("quota_in_use", f"Only {free} unheld seats can leave '{src.code}'")
        src.quota_seats -= data.seats
        dst.quota_seats += data.seats
        db.flush()
        audit(db, p.id, "category.quota_transferred", "event_venue", ev.id, from_code=src.code,
              to_code=dst.code, seats=data.seats, reason=data.reason)
        promoted = reservations.promote_waitlist(db, dst.id, p.id)
        if promoted:
            audit(db, p.id, "category.waitlist_promoted", "event_venue", ev.id, category=dst.code,
                  promoted=promoted)
        db.flush()
        db.refresh(ev)
        return ev_out(ev)

    return run_idempotent(db, user_id=p.id, key=key, route=f"quota-transfer:{event_venue_id}",
                          body=data.model_dump(mode="json"), fn=work)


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
        from datetime import datetime, timedelta, timezone

        # Only the date moves: the registration / allocation lifecycle continues where it was,
        # and reservations stay valid. (EventStatus.POSTPONED is kept for imported legacy data.)
        new_start = datetime.fromisoformat(action.payload["new_starts_at"])
        if new_start.tzinfo is None:  # requests stored before dates had to carry a time zone
            new_start = new_start.replace(tzinfo=timezone.utc)
        shift = new_start - event.starts_at
        event.starts_at = new_start
        if event.ends_at is not None:
            event.ends_at += shift
        for session in event.sessions:  # every session moves by the same offset
            session.starts_at += shift
            if session.ends_at is not None:
                session.ends_at += shift
        holders = db.execute(
            select(Application.user_id, EventSession.starts_at)
            .outerjoin(EventVenue, EventVenue.id == Application.event_venue_id)
            .outerjoin(EventSession, EventSession.id == EventVenue.session_id)
            .where(Application.event_id == event.id,
                   Application.status.in_([ApplicationStatus.CONFIRMED, ApplicationStatus.SELECTED,
                                           ApplicationStatus.WAITLISTED, ApplicationStatus.APPLIED]))).all()
        # The query read session starts from the database, i.e. before the shift is flushed:
        # map each old start to the session's new one.
        new_session_start = {s.starts_at - shift: s.starts_at for s in event.sessions}
        for uid, session_start in holders:
            # Each person gets the new date of THEIR session (or of the event if it has none).
            when = new_session_start.get(session_start, event.starts_at) if session_start else event.starts_at
            notify_user(db, uid, "event_postponed", event=event.title, new_starts_at=when.isoformat(),
                        reason=action.reason)
        if shift > timedelta(0):
            # Offers capped at the old start would expire too early: give them the normal window
            # again, capped at the new start (never shorter than what they had).
            db.flush()
            pending = db.scalars(select(Application).where(
                Application.event_id == event.id, Application.status == ApplicationStatus.SELECTED,
                Application.confirm_deadline.is_not(None)).with_for_update()).all()
            for app in pending:
                app.confirm_deadline = max(reservations.as_utc(app.confirm_deadline),
                                           reservations.offer_deadline(db, app, event))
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
    return {"recipients": len(users), "simulated": get_settings().sms_simulated}
