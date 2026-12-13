import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal, current_principal_optional
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, not_found
from app.models import Venue, VenueStatus
from app.rbac import P, Target
from app.schemas import VenueIn, VenueOut

router = APIRouter(tags=["venues"])


@router.get("/venues", response_model=list[VenueOut])
def list_venues(status: VenueStatus = VenueStatus.APPROVED, region: str | None = None,
                p: Principal | None = Depends(current_principal_optional), db: Session = Depends(get_db)):
    """Approved venues are public. Others are visible to approvers in scope and to their own manager."""
    q = select(Venue).where(Venue.status == status).order_by(Venue.region, Venue.name)
    if region:
        q = q.where(Venue.region == region)
    venues = db.scalars(q).all()
    if status == VenueStatus.APPROVED:
        return venues
    if p is None:
        raise DomainError(401, "not_authenticated", "Authentication required")
    return [v for v in venues
            if v.manager_user_id == p.id or p.can(P.VENUE_APPROVE, Target(region=v.region, venue_id=str(v.id)))]


@router.post("/venues", response_model=VenueOut, status_code=201)
def apply_venue(data: VenueIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.VENUE_APPLY, Target(region=data.region))
    venue = Venue(**data.model_dump(), status=VenueStatus.PENDING, manager_user_id=p.id)
    db.add(venue)
    db.flush()
    audit(db, p.id, "venue.applied", "venue", venue.id, region=data.region)
    db.commit()
    return venue


@router.post("/venues/{venue_id}/approve", response_model=VenueOut)
def approve_venue(venue_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    venue = db.get(Venue, venue_id)
    if venue is None:
        raise not_found("venue")
    p.require(P.VENUE_APPROVE, Target(region=venue.region, venue_id=str(venue.id)))
    if venue.manager_user_id == p.id:
        raise conflict("self_approval", "A venue cannot be approved by its own manager")
    venue.status = VenueStatus.APPROVED
    venue.approved_by = p.id
    audit(db, p.id, "venue.approved", "venue", venue.id)
    db.commit()
    return venue
