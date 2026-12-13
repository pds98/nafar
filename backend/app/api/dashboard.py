"""Organiser board (increment 5): requests, confirmed seats, people present, online audience.

Aggregates only, computed fresh on each call (a few grouped queries per event), so the board
polled every 5 s is never more than one poll behind the gates. Each venue appears only for
people allowed to see its occupancy.
"""

import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session, joinedload

from app import live_counters
from app.api.deps import Principal, current_principal
from app.api.events import ev_target
from app.db import get_db
from app.errors import forbidden, not_found
from app.models import (
    Application,
    ApplicationMode,
    ApplicationStatus,
    Event,
    EventVenue,
    LiveSession,
    LiveStatus,
    Ticket,
    utcnow,
)
from app.rbac import P, Target
from app.schemas import DashboardLiveOut, DashboardOut, DashboardVenueOut

router = APIRouter(tags=["dashboard"])


@router.get("/events/{event_id}/dashboard", response_model=DashboardOut)
def dashboard(event_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if db.get(Event, event_id) is None:
        raise not_found("event")
    evs = [ev for ev in db.scalars(select(EventVenue).options(joinedload(EventVenue.venue))
                                   .where(EventVenue.event_id == event_id)).all()
           if p.can(P.OCCUPANCY_DASHBOARD, ev_target(ev))]
    if not evs:
        raise forbidden("Missing permission occupancy:dashboard")
    ids = [ev.id for ev in evs]
    apps = dict(db.execute(select(Application.event_venue_id, func.count()).where(
        Application.event_venue_id.in_(ids)).group_by(Application.event_venue_id)).all())
    confirmed = dict(db.execute(select(Application.event_venue_id, func.sum(Application.party_size)).where(
        Application.event_venue_id.in_(ids), Application.status == ApplicationStatus.CONFIRMED)
        .group_by(Application.event_venue_id)).all())
    present = dict(db.execute(select(Ticket.event_venue_id, func.count()).where(
        Ticket.event_venue_id.in_(ids), Ticket.is_inside).group_by(Ticket.event_venue_id)).all())
    # Event-wide figures only for people who see the whole event, not a single venue's manager.
    event_wide = p.can(P.OCCUPANCY_DASHBOARD, Target(event_id=str(event_id)))
    remote = None if not event_wide else db.scalar(select(func.count()).select_from(Application).where(
        Application.event_id == event_id, Application.mode == ApplicationMode.REMOTE,
        Application.status != ApplicationStatus.CANCELLED))
    rows = [DashboardVenueOut(
        event_venue_id=ev.id, venue_name=ev.venue.name, city=ev.venue.city, kind=ev.venue.kind,
        approved_capacity=ev.approved_capacity, applications=int(apps.get(ev.id, 0)),
        confirmed_seats=int(confirmed.get(ev.id) or 0), checked_in_present=int(present.get(ev.id, 0)),
        estimated_attendance=ev.estimated_attendance) for ev in sorted(evs, key=lambda e: e.venue.name)]
    sessions = [] if not event_wide else db.scalars(select(LiveSession).where(LiveSession.event_id == event_id,
                                                    LiveSession.status != LiveStatus.ENDED)
                          .order_by(LiveSession.scheduled_at)).all()
    live = [DashboardLiveOut(session_id=s.id, title=s.title, status=s.status, recitation_active=s.recitation_active,
                             audience=live_counters.audience(s.id) if s.status == LiveStatus.LIVE else 0,
                             audience_by_country=live_counters.audience_by_country(s.id))
            for s in sessions]
    return DashboardOut(
        event_id=event_id, generated_at=utcnow(),
        applications=sum(r.applications for r in rows), confirmed_seats=sum(r.confirmed_seats for r in rows),
        checked_in_present=sum(r.checked_in_present for r in rows),
        remote_registrations=int(remote or 0) if event_wide else None,
        lights=live_counters.lights(event_id) if event_wide else None, venues=rows, live=live, event_wide=event_wide)
