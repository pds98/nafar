"""Venue operations: scanning, offline manifest, occupancy dashboards, admin jobs."""

import uuid
from datetime import timedelta

from fastapi import APIRouter, Depends, Query
from sqlalchemy import and_, func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload, selectinload

from app.api.deps import Principal, current_principal
from app.api.events import ev_target
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    DELETED_EMAIL_DOMAIN,
    Application,
    ApplicationMode,
    ApplicationStatus,
    AuditLog,
    ConnectProfile,
    Event,
    EventStatus,
    EventVenue,
    RoleAssignment,
    Scan,
    User,
    utcnow,
)
from app.rbac import ROLES_NEEDING_COMMITTEE_APPROVAL, P
from app.schemas import (
    AdminUserOut,
    AdminUsersOut,
    EstimateIn,
    GateOut,
    ManifestOut,
    OccupancyOut,
    RoleAssignIn,
    RoleOut,
    ScanBatchIn,
    ScanConflictOut,
    ScanIn,
    ScanOut,
    ScanReviewIn,
    SigningKeyOut,
)
from app.security import b64u, ticket_key_id, ticket_public_key_raw
from app.services import reservations, scans
from app.services.notifications import dispatch_outbox

router = APIRouter(tags=["operations"])


def _ev(db: Session, event_venue_id: uuid.UUID) -> EventVenue:
    ev = db.get(EventVenue, event_venue_id)
    if ev is None:
        raise not_found("event_venue")
    return ev


@router.post("/event-venues/{event_venue_id}/scans", response_model=ScanOut)
def scan(event_venue_id: uuid.UUID, data: ScanIn, p: Principal = Depends(current_principal),
         db: Session = Depends(get_db)):
    p.require(P.TICKET_SCAN, ev_target(_ev(db, event_venue_id)))
    out = scans.apply_scan(db, event_venue_id, data, p.id, offline=False)
    db.commit()
    return out


@router.post("/scans/batch", response_model=list[ScanOut])
def scan_batch(data: ScanBatchIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Sync scans recorded offline. Applied in device-time order; safe to resend."""
    p.require(P.TICKET_SCAN, ev_target(_ev(db, data.event_venue_id)))
    results = []
    for s in sorted(data.scans, key=lambda s: (s.scanned_at is None, s.scanned_at)):
        results.append(scans.apply_scan(db, data.event_venue_id, s, p.id, offline=True))
        db.commit()
    return results


@router.get("/event-venues/{event_venue_id}/offline-manifest", response_model=ManifestOut)
def offline_manifest(event_venue_id: uuid.UUID, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    p.require(P.TICKET_SCAN, ev_target(_ev(db, event_venue_id)))
    return scans.manifest(db, event_venue_id)


@router.get("/me/gates", response_model=list[GateOut])
def my_gates(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Entrances (event x venue) this person may scan for, for events that are not over."""
    rows = db.execute(
        select(EventVenue, Event).join(Event, Event.id == EventVenue.event_id)
        .options(joinedload(EventVenue.venue))
        .where(Event.status.in_([EventStatus.REGISTRATION_CLOSED, EventStatus.ALLOCATED,
                                 EventStatus.POSTPONED, EventStatus.REGISTRATION_OPEN]))
        .order_by(Event.starts_at)).all()
    out = []
    for ev, event in rows:
        if p.can(P.TICKET_SCAN, ev_target(ev)):
            starts = reservations.venue_starts_at(db, ev, event) or event.starts_at
            out.append(GateOut(event_venue_id=ev.id, event_title=event.title, venue_name=ev.venue.name,
                               city=ev.venue.city, starts_at=starts))
    return out


@router.get("/tickets/signing-key", response_model=SigningKeyOut)
def signing_key():
    """Public: the Ed25519 key that signs tickets and staff lists. Devices keep it to work offline."""
    return SigningKeyOut(key_id=ticket_key_id(), public_key=b64u(ticket_public_key_raw()))


@router.get("/event-venues/{event_venue_id}/scan-conflicts", response_model=list[ScanConflictOut])
def scan_conflicts(event_venue_id: uuid.UUID, include_reviewed: bool = False,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Offline scans accepted at a gate but refused at sync (e.g. one ticket admitted by two devices)."""
    target = ev_target(_ev(db, event_venue_id))
    can_review = p.can(P.SCAN_REVIEW, target)
    if not (can_review or p.can(P.TICKET_SCAN, target)):
        raise forbidden()
    q = select(Scan).where(Scan.event_venue_id == event_venue_id, Scan.flagged).order_by(Scan.scanned_at)
    if not include_reviewed:
        q = q.where(Scan.reviewed_by.is_(None))
    return [ScanConflictOut(scan_id=s.id, ticket_id=s.ticket_id, direction=s.direction, result=s.result,
                            method=s.method, device_id=s.device_id, scanned_at=s.scanned_at,
                            received_at=s.received_at, reviewed=s.reviewed_by is not None,
                            review_note=s.review_note, can_review=can_review) for s in db.scalars(q).all()]


@router.post("/scans/{scan_id}/review", response_model=ScanConflictOut)
def review_scan_conflict(scan_id: uuid.UUID, data: ScanReviewIn, p: Principal = Depends(current_principal),
                         db: Session = Depends(get_db)):
    s = db.scalars(select(Scan).where(Scan.id == scan_id).with_for_update()).first()
    if s is None or not s.flagged:
        raise not_found("scan_conflict")
    # Closed by a supervisor, never by the gate staff whose device raised it.
    p.require(P.SCAN_REVIEW, ev_target(_ev(db, s.event_venue_id)))
    if s.reviewed_by is not None:
        raise conflict("already_reviewed", "This conflict was already reviewed")
    s.reviewed_by = p.id
    s.review_note = data.note
    audit(db, p.id, "scan.conflict_reviewed", "scan", s.id, note=data.note)
    db.commit()
    return ScanConflictOut(scan_id=s.id, ticket_id=s.ticket_id, direction=s.direction, result=s.result,
                           method=s.method, device_id=s.device_id, scanned_at=s.scanned_at,
                           received_at=s.received_at, reviewed=True, review_note=s.review_note,
                           can_review=True)


@router.get("/event-venues/{event_venue_id}/occupancy", response_model=OccupancyOut)
def occupancy(event_venue_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Aggregates only (no personal data), so sponsors may read it too (matrix note 7)."""
    ev = _ev(db, event_venue_id)
    p.require(P.OCCUPANCY_DASHBOARD, ev_target(ev))
    seats = dict(db.execute(
        select(Application.status, func.coalesce(func.sum(Application.party_size), 0))
        .where(Application.event_venue_id == ev.id).group_by(Application.status)).all())
    n_apps = db.scalar(select(func.count()).select_from(Application).where(Application.event_venue_id == ev.id))
    remote = db.scalar(select(func.count()).select_from(Application).where(
        Application.event_id == ev.event_id, Application.mode == ApplicationMode.REMOTE,
        Application.status != ApplicationStatus.CANCELLED))
    inside, entries, exits = scans.counts(db, ev.id)
    return OccupancyOut(
        event_venue_id=ev.id,
        approved_capacity=ev.approved_capacity,
        applications=int(n_apps or 0),
        applied_seats=int(seats.get(ApplicationStatus.APPLIED, 0)),
        selected_pending_seats=int(seats.get(ApplicationStatus.SELECTED, 0)),
        confirmed_seats=int(seats.get(ApplicationStatus.CONFIRMED, 0)),
        waitlisted_seats=int(seats.get(ApplicationStatus.WAITLISTED, 0)),
        checked_in_present=inside,
        entries=entries,
        exits=exits,
        estimated_attendance=ev.estimated_attendance,
        remote_registrations=int(remote or 0),
    )


@router.put("/event-venues/{event_venue_id}/estimated-attendance", response_model=EstimateIn)
def set_estimate(event_venue_id: uuid.UUID, data: EstimateIn, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    ev = _ev(db, event_venue_id)
    p.require(P.VENUE_REPORT, ev_target(ev))
    ev.estimated_attendance = data.estimated_attendance
    audit(db, p.id, "event_venue.estimate_reported", "event_venue", ev.id, estimate=data.estimated_attendance)
    db.commit()
    return EstimateIn(estimated_attendance=ev.estimated_attendance)


# ------------------------------------------------------------------ admin
DEMO_EMAIL_DOMAIN = "@demo.nafar.test"


@router.get("/admin/users", response_model=AdminUsersOut)
def list_users(q: str = "", include_demo: bool = False, limit: int = Query(100, ge=1, le=500),
               offset: int = Query(0, ge=0), p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    """Everyone who signed up, newest first (platform admin only). Each read is written to the audit log."""
    p.require(P.USER_MANAGE)
    kept = or_(User.email.is_(None), ~User.email.like(f"%{DELETED_EMAIL_DOMAIN}"))  # not deleted by its owner
    real = and_(kept, or_(User.email.is_(None), ~User.email.like(f"%{DEMO_EMAIL_DOMAIN}")))
    now = utcnow()

    def count(*where) -> int:
        return db.scalar(select(func.count()).select_from(User).where(real, *where)) or 0

    base = select(User).where(kept) if include_demo else select(User).where(real)
    term = q.strip()
    if term:
        like = f"%{term.replace('%', '').replace('_', '')}%"
        base = base.where(or_(User.full_name.ilike(like), User.email.ilike(like), User.phone.ilike(like)))
    matching = db.scalar(select(func.count()).select_from(base.subquery())) or 0
    users = db.scalars(base.options(selectinload(User.roles)).order_by(User.created_at.desc(), User.id)
                       .offset(offset).limit(limit)).all()
    places = {c.user_id: c for c in db.scalars(select(ConnectProfile)
                                                .where(ConnectProfile.user_id.in_([u.id for u in users])))}
    items = [AdminUserOut(
        id=u.id, full_name=u.full_name, phone=u.phone, email=u.email, preferred_language=u.preferred_language,
        created_at=u.created_at, is_active=u.is_active, phone_verified=u.phone_verified_at is not None,
        created_via_assisted=u.created_via_assisted, demo=bool(u.email and u.email.endswith(DEMO_EMAIL_DOMAIN)),
        region=places[u.id].region if u.id in places else "",
        country=places[u.id].country if u.id in places else None,
        roles=[RoleOut.model_validate(r) for r in u.roles],
    ) for u in users]
    audit(db, p.id, "users.listed", "user", "all", search=bool(term), count=len(items))
    db.commit()
    return AdminUsersOut(total=count(), last_24h=count(User.created_at >= now - timedelta(days=1)),
                         last_7d=count(User.created_at >= now - timedelta(days=7)), matching=matching, items=items)


@router.post("/admin/roles", response_model=RoleOut, status_code=201)
def assign_role(data: RoleAssignIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.USER_MANAGE)
    if data.role in ROLES_NEEDING_COMMITTEE_APPROVAL:
        raise conflict("committee_approval_required",
                       "Committee and juror roles require committee approval (workflow in a later increment)")
    if data.user_id == p.id:
        raise forbidden("You cannot change your own roles")
    if db.get(User, data.user_id) is None:
        raise not_found("user")
    if data.scope_type.value != "platform" and not data.scope_id:
        raise DomainError(422, "scope_id_required", "scope_id is required for a scoped role")
    ra = RoleAssignment(user_id=data.user_id, role=data.role, scope_type=data.scope_type,
                        scope_id=data.scope_id, granted_by=p.id)
    try:
        with db.begin_nested():
            db.add(ra)
            db.flush()
    except IntegrityError:
        raise conflict("role_already_assigned", "This role is already assigned with this scope") from None
    audit(db, p.id, "role.assigned", "user", data.user_id, role=data.role.value,
          scope=f"{data.scope_type.value}:{data.scope_id}")
    db.commit()
    return ra


@router.get("/admin/audit-log")
def read_audit(entity_id: str | None = None, limit: int = 100, p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    p.require(P.AUDIT_READ)
    q = select(AuditLog).order_by(AuditLog.id.desc()).limit(min(limit, 500))
    if entity_id:
        q = q.where(AuditLog.entity_id == entity_id)
    return [{"id": a.id, "at": a.at, "actor_id": a.actor_id, "action": a.action, "entity_type": a.entity_type,
             "entity_id": a.entity_id, "data": a.data} for a in db.scalars(q).all()]


@router.post("/admin/jobs/release-expired")
def job_release_expired(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if not (p.can(P.EVENT_WRITE) or p.can(P.USER_MANAGE)):
        raise forbidden()
    n = reservations.release_expired(db)
    db.commit()
    return {"expired": n}


@router.post("/admin/jobs/dispatch-notifications")
def job_dispatch(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if not (p.can(P.EVENT_WRITE) or p.can(P.USER_MANAGE)):
        raise forbidden()
    return {"processed": dispatch_outbox(db), "simulated": get_settings().sms_simulated}
