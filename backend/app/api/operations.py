"""Venue operations: scanning, offline manifest, occupancy dashboards, admin jobs."""

import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.api.events import ev_target
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    Application,
    ApplicationMode,
    ApplicationStatus,
    AuditLog,
    EventVenue,
    Role,
    RoleAssignment,
    User,
)
from app.rbac import P, ROLES_NEEDING_COMMITTEE_APPROVAL, Target
from app.schemas import (
    EstimateIn,
    ManifestOut,
    OccupancyOut,
    RoleAssignIn,
    RoleOut,
    ScanBatchIn,
    ScanIn,
    ScanOut,
)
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
    return {"processed": dispatch_outbox(db), "simulated": True}
