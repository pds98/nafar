"""The big night: arrival waves, door status for everyone, partner screenings, watch from here."""

import uuid

from fastapi import APIRouter, Depends, Response
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from app.api.deps import Principal, current_principal
from app.api.events import ev_target, load_event
from app.audit import audit
from app.db import get_db
from app.errors import conflict, not_found
from app.models import ArrivalWave, EventStatus, EventVenue, LiveSession, LiveStatus, utcnow
from app.rbac import P
from app.schemas import DoorIn, ScreeningIn, TonightOut, TonightVenueOut, WaveIn, WaveOut
from app.services import night

router = APIRouter(tags=["night"])

MAX_WAVES = 48


def _ev(db: Session, event_venue_id: uuid.UUID) -> EventVenue:
    ev = db.scalars(select(EventVenue).where(EventVenue.id == event_venue_id)
                    .options(selectinload(EventVenue.venue))).first()
    if ev is None:
        raise not_found("event_venue")
    return ev


def _venue_out(db: Session, ev: EventVenue) -> TonightVenueOut:
    state, sold_out, fill = night.door(ev, night.inside_count(db, ev.id))
    return TonightVenueOut(
        event_venue_id=ev.id, session_id=ev.session_id, name=ev.venue.name, city=ev.venue.city,
        region=ev.venue.region, kind=ev.venue.kind.value, latitude=ev.venue.latitude, longitude=ev.venue.longitude,
        screening=ev.screening, door=state, door_setting=ev.door_override or "auto", sold_out=sold_out,
        fill_percent=fill, message=ev.door_message, updated_at=ev.door_updated_at)


@router.get("/events/{event_id}/tonight", response_model=TonightOut)
def tonight(event_id: uuid.UUID, response: Response, db: Session = Depends(get_db)):
    """Public and without personal data: is there room, should I come, where else can I watch."""
    event = load_event(db, event_id)
    if event.status == EventStatus.DRAFT:
        raise not_found("event")
    venues = [_venue_out(db, ev) for ev in sorted(event.venues, key=lambda v: (v.screening, v.venue.name))]
    live = db.scalars(select(LiveSession).where(LiveSession.event_id == event.id,
                                                LiveSession.status != LiveStatus.ENDED)
                      .order_by(LiveSession.scheduled_at).limit(1)).first()
    response.headers["Cache-Control"] = "public, max-age=15"
    return TonightOut(event_id=event.id, title=event.title, starts_at=event.starts_at, venues=venues,
                      remote_enabled=event.remote_participation_enabled,
                      live_session_id=live.id if live else None,
                      live_on_air=bool(live and live.status == LiveStatus.LIVE))


@router.get("/event-venues/{event_venue_id}/waves", response_model=list[WaveOut])
def list_waves(event_venue_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    ev = _ev(db, event_venue_id)
    p.require(P.OCCUPANCY_DASHBOARD, ev_target(ev))
    return db.scalars(select(ArrivalWave).where(ArrivalWave.event_venue_id == ev.id)
                      .order_by(ArrivalWave.starts_at, ArrivalWave.gate)).all()


@router.post("/event-venues/{event_venue_id}/waves", response_model=WaveOut, status_code=201)
def add_wave(event_venue_id: uuid.UUID, data: WaveIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    ev = _ev(db, event_venue_id)
    p.require(P.EVENT_WRITE, ev_target(ev))
    if data.ends_at <= data.starts_at:
        raise conflict("bad_wave", "A wave ends after it starts")
    n = len(db.scalars(select(ArrivalWave.id).where(ArrivalWave.event_venue_id == ev.id)).all())
    if n >= MAX_WAVES:
        raise conflict("too_many_waves", f"At most {MAX_WAVES} waves per venue")
    w = ArrivalWave(event_venue_id=ev.id, gate=data.gate.strip(), starts_at=data.starts_at, ends_at=data.ends_at,
                    capacity=data.capacity)
    db.add(w)
    db.flush()
    audit(db, p.id, "arrival_wave.created", "event_venue", ev.id, gate=w.gate, capacity=w.capacity)
    db.commit()
    return w


@router.delete("/event-venues/{event_venue_id}/waves/{wave_id}", status_code=204)
def delete_wave(event_venue_id: uuid.UUID, wave_id: uuid.UUID, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    ev = _ev(db, event_venue_id)
    p.require(P.EVENT_WRITE, ev_target(ev))
    w = db.scalars(select(ArrivalWave).where(ArrivalWave.id == wave_id, ArrivalWave.event_venue_id == ev.id)
                   .with_for_update()).first()
    if w is None:
        raise not_found("wave")
    if w.assigned:
        raise conflict("wave_in_use", "People were already given this wave")
    db.delete(w)
    audit(db, p.id, "arrival_wave.deleted", "event_venue", ev.id, gate=w.gate)
    db.commit()
    return Response(status_code=204)


@router.put("/event-venues/{event_venue_id}/door", response_model=TonightVenueOut)
def set_door(event_venue_id: uuid.UUID, data: DoorIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    """The venue team says "full" or "closed" (or goes back to automatic), with a short message."""
    ev = _ev(db, event_venue_id)
    p.require(P.VENUE_REPORT, ev_target(ev))
    ev.door_override = None if data.status == "auto" else data.status
    ev.door_message = data.message.strip()
    ev.door_updated_at = utcnow()
    audit(db, p.id, "event_venue.door_set", "event_venue", ev.id, status=data.status)
    db.commit()
    return _venue_out(db, ev)


@router.get("/event-venues/{event_venue_id}/door", response_model=TonightVenueOut)
def get_door(event_venue_id: uuid.UUID, db: Session = Depends(get_db)):
    """What everyone sees for this venue (public aggregates, like /events/{id}/tonight)."""
    return _venue_out(db, _ev(db, event_venue_id))


@router.put("/event-venues/{event_venue_id}/screening", response_model=ScreeningIn)
def set_screening(event_venue_id: uuid.UUID, data: ScreeningIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    ev = _ev(db, event_venue_id)
    p.require(P.EVENT_WRITE, ev_target(ev))
    ev.screening = data.screening
    audit(db, p.id, "event_venue.screening_set", "event_venue", ev.id, screening=data.screening)
    db.commit()
    return ScreeningIn(screening=ev.screening)
