"""Tours: the team travels through towns and daaras to discover voices. Shown as a map.

Each stop counts every voice heard there (`talents_found`, children included) but names only
verified adult talents, each linked to their page. Drafts are seen by the team only. No ranking.
Managed by the team that verifies talents (`clip:review`).
"""

import uuid

from fastapi import APIRouter, Depends, Response
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.audit import audit
from app.db import get_db
from app.errors import conflict, forbidden, not_found
from app.models import ConnectProfile, CreatorProfile, Event, Tour, TourStatus, TourStop, TourStopTalent, utcnow
from app.rbac import P
from app.schemas import TourIn, TourOut, TourStopIn, TourStopOut, TourStopTalentOut, TourStopTalentsIn

router = APIRouter(prefix="/tours", tags=["tours"])

MAX_STOPS = 60


def _team(p: Principal) -> bool:
    return p.can(P.CLIP_REVIEW)


def _out(db: Session, t: Tour, p: Principal) -> TourOut:
    stop_ids = [s.id for s in t.stops]
    links = db.execute(select(TourStopTalent.stop_id, ConnectProfile.user_id, ConnectProfile.display_name,
                              ConnectProfile.region)
                       .join(ConnectProfile, ConnectProfile.user_id == TourStopTalent.user_id)
                       .join(CreatorProfile, CreatorProfile.user_id == TourStopTalent.user_id)
                       .where(TourStopTalent.stop_id.in_(stop_ids), CreatorProfile.verified_at.is_not(None))
                       .order_by(ConnectProfile.display_name)).all() if stop_ids else []
    by_stop: dict[uuid.UUID, list[TourStopTalentOut]] = {}
    for stop_id, uid, name, region in links:
        by_stop.setdefault(stop_id, []).append(TourStopTalentOut(user_id=uid, display_name=name, region=region))
    return TourOut(id=t.id, title=t.title, description=t.description, status=t.status.value,
                   published_at=t.published_at, can_manage=_team(p), stops=[
                       TourStopOut(id=s.id, position=s.position, city=s.city, region=s.region, country=s.country,
                                   latitude=s.latitude, longitude=s.longitude, visited_on=s.visited_on,
                                   summary=s.summary, talents_found=s.talents_found,
                                   talents=by_stop.get(s.id, []), event_id=s.event_id) for s in t.stops])


def _load(db: Session, tour_id: uuid.UUID, p: Principal) -> Tour:
    t = db.get(Tour, tour_id)
    if t is None or (t.status != TourStatus.PUBLISHED and not _team(p)):
        raise not_found("tour")
    return t


def _manage(db: Session, tour_id: uuid.UUID, p: Principal) -> Tour:
    if not _team(p):
        raise forbidden("Only the team manages tours")
    t = db.scalars(select(Tour).where(Tour.id == tour_id).with_for_update()).first()
    if t is None:
        raise not_found("tour")
    return t


@router.get("", response_model=list[TourOut])
def tours(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Newest first. Drafts for the team only."""
    q = select(Tour)
    if not _team(p):
        q = q.where(Tour.status == TourStatus.PUBLISHED)
    rows = db.scalars(q.order_by(Tour.published_at.desc().nulls_first(), Tour.created_at.desc()).limit(50)).all()
    return [_out(db, t, p) for t in rows]


@router.get("/{tour_id}", response_model=TourOut)
def tour(tour_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _out(db, _load(db, tour_id, p), p)


@router.post("", response_model=TourOut, status_code=201)
def create_tour(data: TourIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if not _team(p):
        raise forbidden("Only the team manages tours")
    t = Tour(title=data.title.strip(), description=data.description.strip(), created_by=p.id)
    db.add(t)
    db.flush()
    audit(db, p.id, "tour.created", "tour", t.id)
    db.commit()
    return _out(db, t, p)


@router.put("/{tour_id}", response_model=TourOut)
def update_tour(tour_id: uuid.UUID, data: TourIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    t = _manage(db, tour_id, p)
    t.title, t.description = data.title.strip(), data.description.strip()
    db.commit()
    return _out(db, t, p)


@router.post("/{tour_id}/publish", response_model=TourOut)
def publish(tour_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    t = _manage(db, tour_id, p)
    if not t.stops:
        raise conflict("no_stops", "Add at least one stop first")
    t.status, t.published_at = TourStatus.PUBLISHED, t.published_at or utcnow()
    audit(db, p.id, "tour.published", "tour", t.id)
    db.commit()
    return _out(db, t, p)


@router.post("/{tour_id}/unpublish", response_model=TourOut)
def unpublish(tour_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    t = _manage(db, tour_id, p)
    t.status = TourStatus.DRAFT
    audit(db, p.id, "tour.unpublished", "tour", t.id)
    db.commit()
    return _out(db, t, p)


def _check_event(db: Session, event_id: uuid.UUID | None) -> None:
    if event_id is not None and db.get(Event, event_id) is None:
        raise not_found("event")


@router.post("/{tour_id}/stops", response_model=TourOut, status_code=201)
def add_stop(tour_id: uuid.UUID, data: TourStopIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    t = _manage(db, tour_id, p)
    if len(t.stops) >= MAX_STOPS:
        raise conflict("too_many_stops", f"At most {MAX_STOPS} stops")
    _check_event(db, data.event_id)
    pos = (db.scalar(select(func.max(TourStop.position)).where(TourStop.tour_id == t.id)) or 0) + 1
    t.stops.append(TourStop(position=pos, **data.model_dump()))
    db.commit()
    db.refresh(t)
    return _out(db, t, p)


def _stop(db: Session, tour_id: uuid.UUID, stop_id: uuid.UUID, p: Principal) -> tuple[Tour, TourStop]:
    t = _manage(db, tour_id, p)
    s = db.get(TourStop, stop_id)
    if s is None or s.tour_id != t.id:
        raise not_found("tour_stop")
    return t, s


@router.put("/{tour_id}/stops/{stop_id}", response_model=TourOut)
def update_stop(tour_id: uuid.UUID, stop_id: uuid.UUID, data: TourStopIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    t, s = _stop(db, tour_id, stop_id, p)
    _check_event(db, data.event_id)
    for k, v in data.model_dump().items():
        setattr(s, k, v)
    db.commit()
    db.refresh(t)
    return _out(db, t, p)


@router.delete("/{tour_id}/stops/{stop_id}", status_code=204)
def delete_stop(tour_id: uuid.UUID, stop_id: uuid.UUID, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    _t, s = _stop(db, tour_id, stop_id, p)
    db.delete(s)
    db.commit()
    return Response(status_code=204)


@router.put("/{tour_id}/stops/{stop_id}/talents", response_model=TourOut)
def set_talents(tour_id: uuid.UUID, stop_id: uuid.UUID, data: TourStopTalentsIn,
                p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Name the verified talents discovered at this stop (adults with a verified profile only)."""
    t, s = _stop(db, tour_id, stop_id, p)
    ids = set(data.user_ids)
    ok = set(db.scalars(select(CreatorProfile.user_id).where(
        CreatorProfile.user_id.in_(ids), CreatorProfile.verified_at.is_not(None))).all()) if ids else set()
    if ids - ok:
        raise conflict("not_verified", "Only verified talents can be named on a tour")
    db.execute(delete(TourStopTalent).where(TourStopTalent.stop_id == s.id))
    for uid in ok:
        db.add(TourStopTalent(stop_id=s.id, user_id=uid))
    audit(db, p.id, "tour.talents_set", "tour", t.id, stop_id=str(s.id), count=len(ok))
    db.commit()
    db.refresh(t)
    return _out(db, t, p)
