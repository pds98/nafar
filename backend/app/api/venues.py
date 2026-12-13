import math
import uuid

from fastapi import APIRouter, Depends, Request
from sqlalchemy import select, text
from sqlalchemy.orm import Session

from app import ratelimit
from app.api.auth import client_ip
from app.api.deps import Principal, current_principal, current_principal_optional
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, not_found
from app.models import Venue, VenueChecklistItem, VenueStatus, utcnow
from app.rbac import P, Target
from app.schemas import ChecklistItemIn, ChecklistItemOut, NearbyIn, NearbyVenueOut, VenueIn, VenueOut
from app.services.phone_identity import keyed_hash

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


_HAS_GEOG: bool | None = None


def _has_geog(db: Session) -> bool:
    """True when migration 0002 could add the PostGIS geography column (postgis image)."""
    global _HAS_GEOG
    if _HAS_GEOG is None:
        _HAS_GEOG = bool(db.scalar(text(
            "SELECT EXISTS (SELECT 1 FROM information_schema.columns"
            " WHERE table_name = 'venues' AND column_name = 'geog')")))
    return _HAS_GEOG


_NEARBY_POSTGIS = text("""
    SELECT id, ST_Distance(geog, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography) / 1000.0 AS km
    FROM venues
    WHERE status = 'approved' AND geog IS NOT NULL
      AND ST_DWithin(geog, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
    ORDER BY km
    LIMIT :limit
""")

# Fallback without PostGIS: great-circle distance (haversine) on plain latitude/longitude.
_NEARBY_PLAIN = text("""
    SELECT id, km FROM (
        SELECT id, 6371.0 * 2 * asin(least(1.0, sqrt(
            power(sin(radians(latitude - :lat) / 2), 2)
            + cos(radians(:lat)) * cos(radians(latitude)) * power(sin(radians(longitude - :lon) / 2), 2)
        ))) AS km
        FROM venues
        WHERE status = 'approved' AND latitude IS NOT NULL AND longitude IS NOT NULL
          -- bounding box first (1 degree of latitude is ~111 km), so only nearby rows are measured
          AND latitude BETWEEN :lat - :dlat AND :lat + :dlat
          AND (:dlon >= 180 OR longitude BETWEEN :lon - :dlon AND :lon + :dlon)
    ) d
    WHERE km <= :radius_km
    ORDER BY km
    LIMIT :limit
""")


@router.post("/venues/nearby", response_model=list[NearbyVenueOut])
def nearby_venues(data: NearbyIn, request: Request, db: Session = Depends(get_db)):
    """Approved venues around a point, nearest first.

    The client sends a position only after the person agreed to share it. It travels in the
    request body (POST), so it never lands in access logs or URLs, and the API does not store it.
    Coordinates are rounded to 2 decimals (about 1 km) here and in the app.
    """
    ratelimit.hit("venues_nearby_ip", keyed_hash(client_ip(request)), limit=60, window_s=60)
    # ~1 km precision whatever the client sent: the exact position is never used.
    params = {"lat": round(data.lat, 2), "lon": round(data.lon, 2), "limit": data.limit}
    if _has_geog(db):
        rows = db.execute(_NEARBY_POSTGIS, {**params, "radius_m": data.radius_km * 1000}).all()
    else:
        dlat = data.radius_km / 111.0
        cos_lat = math.cos(math.radians(min(abs(params["lat"]) + dlat, 89.9)))
        dlon = min(data.radius_km / (111.0 * cos_lat), 180.0)
        rows = db.execute(_NEARBY_PLAIN, {**params, "radius_km": data.radius_km, "dlat": dlat, "dlon": dlon}).all()
    venues = {v.id: v for v in db.scalars(select(Venue).where(Venue.id.in_([r.id for r in rows]))).all()}
    return [NearbyVenueOut(**VenueOut.model_validate(venues[r.id]).model_dump(), distance_km=round(r.km, 2))
            for r in rows]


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
    # Row lock: a checklist item unticked at the same moment cannot slip past this check.
    venue = db.scalars(select(Venue).where(Venue.id == venue_id).with_for_update()).first()
    if venue is None:
        raise not_found("venue")
    p.require(P.VENUE_APPROVE, Target(region=venue.region, venue_id=str(venue.id)))
    if venue.manager_user_id == p.id:
        raise conflict("self_approval", "A venue cannot be approved by its own manager")
    missing = [i for i, done in _checklist_state(db, venue.id).items() if not done]
    if missing:
        raise conflict("checklist_incomplete", "Readiness checklist incomplete: " + ", ".join(missing))
    venue.status = VenueStatus.APPROVED
    venue.approved_by = p.id
    audit(db, p.id, "venue.approved", "venue", venue.id)
    db.commit()
    return venue


# ------------------------------------------------------------------ readiness checklist (increment 5)
# Every venue and broadcast centre is approved only once its manager has ticked each item.
CHECKLIST: dict[str, str] = {
    "capacity_certified": "Capacité validée par les autorités ou le propriétaire",
    "safety_exits": "Issues de secours dégagées et signalées",
    "first_aid": "Poste de premiers secours et contact des secours",
    "screen_sound_tested": "Écran et son testés avec le flux de test NAFAR",
    "accessibility": "Accès et places pour personnes à mobilité réduite",
    "responsible_team": "Équipe responsable nommée (responsable et suppléant joignables)",
}


def _checklist_state(db: Session, venue_id: uuid.UUID) -> dict[str, bool]:
    done = {r.item: r.done for r in db.scalars(select(VenueChecklistItem).where(
        VenueChecklistItem.venue_id == venue_id)).all()}
    return {item: bool(done.get(item)) for item in CHECKLIST}


def _venue_for_checklist(db: Session, venue_id: uuid.UUID, p: Principal) -> Venue:
    venue = db.get(Venue, venue_id)
    if venue is None:
        raise not_found("venue")
    target = Target(region=venue.region, venue_id=str(venue.id))
    if not (p.can(P.VENUE_APPLY, target) or p.can(P.VENUE_APPROVE, target)):
        raise DomainError(403, "forbidden", "Not allowed")
    return venue


@router.get("/venues/{venue_id}/checklist", response_model=list[ChecklistItemOut])
def get_checklist(venue_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _venue_for_checklist(db, venue_id, p)
    rows = {r.item: r for r in db.scalars(select(VenueChecklistItem).where(
        VenueChecklistItem.venue_id == venue_id)).all()}
    return [ChecklistItemOut(item=i, label=label, done=bool(rows[i].done) if i in rows else False,
                             note=rows[i].note if i in rows else None,
                             checked_at=rows[i].checked_at if i in rows else None)
            for i, label in CHECKLIST.items()]


@router.put("/venues/{venue_id}/checklist/{item}", response_model=list[ChecklistItemOut])
def set_checklist_item(venue_id: uuid.UUID, item: str, data: ChecklistItemIn, p: Principal = Depends(current_principal),
                       db: Session = Depends(get_db)):
    venue = db.scalars(select(Venue).where(Venue.id == venue_id).with_for_update()).first()
    if venue is None:
        raise not_found("venue")
    if item not in CHECKLIST:
        raise not_found("checklist_item")
    # Ticked by the venue's own manager only; the approver checks, they do not tick for them.
    p.require(P.VENUE_APPLY, Target(region=venue.region, venue_id=str(venue.id)))
    if venue.manager_user_id != p.id:
        raise DomainError(403, "not_venue_manager", "Only the venue's own manager ticks its checklist")
    row = db.get(VenueChecklistItem, (venue.id, item)) or VenueChecklistItem(venue_id=venue.id, item=item)
    row.done, row.note, row.checked_by, row.checked_at = data.done, data.note, p.id, utcnow()
    db.add(row)
    if not data.done and venue.status == VenueStatus.APPROVED:
        venue.status = VenueStatus.PENDING  # readiness lost: approval must be given again
        audit(db, p.id, "venue.approval_withdrawn", "venue", venue.id, item=item)
    audit(db, p.id, "venue.checklist_updated", "venue", venue.id, item=item, done=data.done)
    db.commit()
    return get_checklist(venue_id, p, db)
