"""Applications, confirmations, waiting lists, expiries and tickets.

Services never commit: the API layer (or run_idempotent) commits once per request so the
business change, its audit rows and its outbox notifications land atomically.
"""

import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.audit import audit
from app.errors import DomainError, conflict, not_found
from app.models import (
    SEAT_HOLDING_STATUSES,
    AllocationCategory,
    Application,
    ApplicationMode,
    ApplicationStatus,
    ArrivalWave,
    CapacityStatus,
    Event,
    EventSession,
    EventStatus,
    EventVenue,
    Ticket,
    TicketStatus,
    VenueStatus,
    utcnow,
)
from app.schemas import ApplicationIn, ApplicationOut, TicketOut
from app.security import backup_code, code_lookup_hash, code_offline_hash, format_code, ticket_qr_payload_v2
from app.services import capacity, night
from app.services.notifications import notify_user


# ------------------------------------------------------------------ helpers
def lock_application(db: Session, application_id: uuid.UUID) -> Application:
    app = db.scalars(select(Application).where(Application.id == application_id).with_for_update()).first()
    if app is None:
        raise not_found("application")
    return app


def waitlist_position(db: Session, app: Application) -> int | None:
    if app.status != ApplicationStatus.WAITLISTED or app.lottery_rank is None:
        return None
    ahead = db.scalar(
        select(func.count())
        .select_from(Application)
        .where(
            Application.category_id == app.category_id,
            Application.status == ApplicationStatus.WAITLISTED,
            Application.lottery_rank < app.lottery_rank,
        )
    )
    return int(ahead or 0) + 1


def to_out(db: Session, app: Application) -> ApplicationOut:
    out = ApplicationOut.model_validate(app)
    if app.category_id:
        out.category_code = db.scalar(select(AllocationCategory.code).where(AllocationCategory.id == app.category_id))
    out.waitlist_position = waitlist_position(db, app)
    return out


def tickets_out(db: Session, app: Application) -> list[TicketOut]:
    tickets = db.scalars(select(Ticket).where(Ticket.application_id == app.id).order_by(Ticket.seat_index)).all()
    shown = app.backup_code_lookup and app.status == ApplicationStatus.CONFIRMED
    code = format_code(backup_code(app.id)) if shown else None
    wave_ids = {t.wave_id for t in tickets if t.wave_id}
    waves = {w.id: w for w in db.scalars(select(ArrivalWave).where(ArrivalWave.id.in_(wave_ids))).all()} if wave_ids else {}
    return [
        TicketOut(
            id=t.id,
            application_id=app.id,
            event_id=app.event_id,
            event_venue_id=t.event_venue_id,
            seat_index=t.seat_index,
            status=t.status,
            qr_payload=ticket_qr_payload_v2(t.id, t.event_venue_id),
            backup_code=code,
            arrival_gate=waves[t.wave_id].gate if t.wave_id in waves else None,
            arrival_from=waves[t.wave_id].starts_at if t.wave_id in waves else None,
            arrival_until=waves[t.wave_id].ends_at if t.wave_id in waves else None,
        )
        for t in tickets
    ]


# ------------------------------------------------------------------ apply
def create_application(
    db: Session, event_id: uuid.UUID, user_id: uuid.UUID, data: ApplicationIn, assisted_by: uuid.UUID | None = None
) -> Application:
    # FOR KEY SHARE: concurrent applications do not block each other, but closing registration
    # (FOR UPDATE on the event) waits for in-flight applications, so the entries it freezes are final.
    event = db.scalars(select(Event).where(Event.id == event_id).with_for_update(read=True, key_share=True)).first()
    if event is None:
        raise not_found("event")
    if event.status != EventStatus.REGISTRATION_OPEN:
        raise conflict("registration_not_open", "Registration is not open for this event")
    if event.registration_closes_at is not None and as_utc(event.registration_closes_at) <= utcnow():
        raise conflict("registration_window_closed", "The application window for this event has closed")
    if data.party_size > event.max_party_size:
        raise DomainError(422, "party_too_large", f"Maximum party size is {event.max_party_size}")

    category_id = None
    if data.mode == ApplicationMode.PHYSICAL:
        ev = db.get(EventVenue, data.event_venue_id)
        if ev is None or ev.event_id != event.id:
            raise not_found("event_venue")
        if ev.capacity_status != CapacityStatus.APPROVED or ev.venue.status != VenueStatus.APPROVED:
            raise conflict("venue_not_approved", "This venue's capacity is not approved yet")
        cats = {c.code: c for c in ev.categories}
        code = data.category_code or "general"
        if code not in cats:
            raise DomainError(422, "unknown_category", f"Unknown category '{code}'")
        category_id = cats[code].id
    elif not event.remote_participation_enabled:
        raise conflict("remote_disabled", "Remote participation is not enabled for this event")

    app = Application(
        event_id=event.id,
        user_id=user_id,
        mode=data.mode,
        event_venue_id=data.event_venue_id if data.mode == ApplicationMode.PHYSICAL else None,
        category_id=category_id,
        party_size=data.party_size if data.mode == ApplicationMode.PHYSICAL else 1,
        accessibility_needs=data.accessibility_needs,
        status=ApplicationStatus.APPLIED,
        assisted_by=assisted_by,
    )
    try:
        with db.begin_nested():
            db.add(app)
            db.flush()
    except IntegrityError:
        raise conflict("already_applied", "You already have an application for this event") from None
    audit(db, assisted_by or user_id, "application.created", "application", app.id,
          mode=data.mode.value, party_size=app.party_size, assisted=assisted_by is not None)
    notify_user(db, user_id, "application_received", event=event.title)
    return app


# ------------------------------------------------------------------ offer / promote
def as_utc(dt: datetime) -> datetime:
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def venue_starts_at(db: Session, ev: EventVenue, event: Event) -> datetime | None:
    """When the seats of this venue are used: its session's start, else the event's start."""
    if ev.session_id is not None:
        session = db.get(EventSession, ev.session_id)
        if session is not None and session.starts_at is not None:
            return as_utc(session.starts_at)
    return as_utc(event.starts_at) if event.starts_at else None


def offer_deadline(db: Session, app: Application, event: Event) -> datetime:
    """Confirmation window, but never later than the start of the seat's session."""
    deadline = utcnow() + timedelta(hours=event.confirmation_window_hours)
    starts = venue_starts_at(db, db.get(EventVenue, app.event_venue_id), event)
    return min(deadline, starts) if starts else deadline


def offer(db: Session, app: Application, event: Event) -> None:
    app.status = ApplicationStatus.SELECTED
    app.confirm_deadline = offer_deadline(db, app, event)
    notify_user(db, app.user_id, "seat_offered", event=event.title, deadline=app.confirm_deadline.isoformat())


def promote_waitlist(db: Session, category_id: uuid.UUID, actor_id: uuid.UUID | None = None) -> int:
    """Offer freed seats to waitlisted applicants of the same category, in lottery order.

    First-fit: a family that does not fit is skipped (keeps its position) and a smaller
    party behind it may be offered the seats. Returns number of applications promoted.
    """
    cat = db.get(AllocationCategory, category_id)
    ev = db.get(EventVenue, cat.event_venue_id)
    event = db.get(Event, ev.event_id)
    if event.status not in (EventStatus.ALLOCATED, EventStatus.REGISTRATION_CLOSED, EventStatus.POSTPONED):
        return 0
    starts = venue_starts_at(db, ev, event)
    if starts is not None and starts <= utcnow():
        return 0  # nobody can confirm a seat for a session that has already started
    # One promotion at a time per category (row lock), and no SKIP LOCKED: a locked candidate
    # must not be overtaken by someone ranked after them.
    db.execute(select(AllocationCategory.id).where(AllocationCategory.id == category_id).with_for_update())
    promoted = 0
    candidates = db.scalars(
        select(Application)
        .where(Application.category_id == category_id, Application.status == ApplicationStatus.WAITLISTED)
        .order_by(Application.lottery_rank)
        .with_for_update()
    ).all()
    for app in candidates:
        if capacity.hold_seats(db, ev.id, category_id, app.party_size):
            offer(db, app, event)
            audit(db, actor_id, "application.promoted", "application", app.id, rank=app.lottery_rank)
            promoted += 1
        db.refresh(cat)
        if cat.held_seats >= cat.quota_seats:
            break
    return promoted


def _release(db: Session, app: Application, new_status: ApplicationStatus) -> None:
    held = app.status in SEAT_HOLDING_STATUSES
    if app.status == ApplicationStatus.CONFIRMED:
        # Same lock order as gate scans (seat order), so a decline and a code scan cannot deadlock.
        for t in db.scalars(select(Ticket).where(Ticket.application_id == app.id)
                            .order_by(Ticket.seat_index).with_for_update()).all():
            t.status = TicketStatus.REVOKED
        night.release_wave(db, app)
    if held:
        capacity.release_seats(db, app.event_venue_id, app.category_id, app.party_size)
    app.status = new_status
    app.confirm_deadline = None


# ------------------------------------------------------------------ confirm / decline / expire
def confirm(db: Session, app: Application, actor_id: uuid.UUID) -> Application:
    if app.status == ApplicationStatus.CONFIRMED:
        return app  # naturally idempotent
    if app.mode == ApplicationMode.REMOTE:
        raise conflict("nothing_to_confirm", "Remote participation needs no confirmation")
    if app.status != ApplicationStatus.SELECTED:
        raise conflict("not_selected", f"Application is {app.status.value}, not selected")
    if app.confirm_deadline is None or app.confirm_deadline <= utcnow():
        raise conflict("deadline_passed", "The confirmation deadline has passed")
    app.status = ApplicationStatus.CONFIRMED
    for i in range(app.party_size):
        db.add(Ticket(application_id=app.id, event_venue_id=app.event_venue_id, seat_index=i + 1))
    code = backup_code(app.id)
    db.flush()
    night.assign_wave(db, app)
    try:
        with db.begin_nested():
            app.backup_code_lookup = code_lookup_hash(code)
            app.backup_code_offline = code_offline_hash(code, app.event_venue_id)
            db.flush()
    except IntegrityError:
        # Two reservations of this venue got the same 50-bit code (vanishingly rare): this one keeps
        # its QR tickets but no SMS code, rather than failing the confirmation.
        app.backup_code_lookup = None
        app.backup_code_offline = None
        code = None
        audit(db, actor_id, "application.backup_code_collision", "application", app.id)
    audit(db, actor_id, "application.confirmed", "application", app.id, seats=app.party_size)
    # The SMS carries the backup code (redacted from the outbox once sent): enough to get in
    # without a smartphone.
    notify_user(db, app.user_id, "reservation_confirmed", seats=app.party_size,
                code=format_code(code) if code else "-")
    return app


def decline(db: Session, app: Application, actor_id: uuid.UUID) -> Application:
    if app.status in (ApplicationStatus.DECLINED, ApplicationStatus.EXPIRED, ApplicationStatus.CANCELLED):
        return app
    inside = db.scalar(select(func.count()).select_from(Ticket).where(
        Ticket.application_id == app.id, Ticket.is_inside))
    if inside:
        raise conflict("holder_inside", "Some members of this party are inside the venue; scan them out first")
    if app.status == ApplicationStatus.APPLIED and app.mode == ApplicationMode.PHYSICAL:
        # Same lock as create_application: closing registration waits for this withdrawal.
        event = db.scalars(select(Event).where(Event.id == app.event_id)
                           .with_for_update(read=True, key_share=True)).first()
        if event.status != EventStatus.REGISTRATION_OPEN:
            # The entries are frozen for the lottery; a withdrawal now would block the draw.
            raise conflict("entries_frozen", "Registration is closed: you can decline once the draw is done")
    freed = app.status in SEAT_HOLDING_STATUSES
    _release(db, app, ApplicationStatus.DECLINED)
    audit(db, actor_id, "application.declined", "application", app.id, freed_seats=app.party_size if freed else 0)
    if freed:
        promote_waitlist(db, app.category_id, actor_id)
    return app


def release_expired(db: Session) -> int:
    """Expire offers past their confirmation deadline and promote the waiting list. Cron-safe."""
    expired = db.scalars(
        select(Application)
        .where(Application.status == ApplicationStatus.SELECTED, Application.confirm_deadline <= utcnow())
        .with_for_update(skip_locked=True)
    ).all()
    categories = set()
    for app in expired:
        _release(db, app, ApplicationStatus.EXPIRED)
        audit(db, None, "application.expired", "application", app.id)
        notify_user(db, app.user_id, "offer_expired")
        categories.add(app.category_id)
    for cat_id in categories:
        promote_waitlist(db, cat_id)
    return len(expired)


def cancel_all_for_event(db: Session, event: Event, actor_id: uuid.UUID, reason: str) -> int:
    apps = db.scalars(
        select(Application)
        .where(
            Application.event_id == event.id,
            Application.status.in_(
                [ApplicationStatus.APPLIED, ApplicationStatus.SELECTED,
                 ApplicationStatus.WAITLISTED, ApplicationStatus.CONFIRMED]
            ),
        )
        .with_for_update()
    ).all()
    for app in apps:
        _release(db, app, ApplicationStatus.CANCELLED)
        notify_user(db, app.user_id, "event_cancelled", priority="emergency", event=event.title, reason=reason)
    return len(apps)
