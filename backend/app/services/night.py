"""The big night without chaos (lessons of Dakar Arena, 13 December 2026).

- Arrival waves: each confirmed party gets the earliest wave (time slot at a gate) with room for
  all of it, so a full venue does not arrive at 4 am. Seats stay the hard limit; waves only spread
  arrivals.
- Door status, for everyone, without personal data: computed from the people inside (tickets
  scanned in) unless the venue team sets it. When every seat is taken, the message is clear:
  without a ticket, do not come; watch from here or go to a partner centre with a giant screen.
"""

import uuid

from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.models import Application, ArrivalWave, CapacityStatus, EventVenue, Ticket, TicketStatus

FILLING_AT = 0.70
FULL_AT = 0.95
DOOR_STATES = ("open", "filling", "full", "closed")


def assign_wave(db: Session, app: Application) -> uuid.UUID | None:
    """Earliest wave with room for the whole party (conditional UPDATE: never over a wave's size)."""
    n = app.party_size
    for wave_id in db.scalars(select(ArrivalWave.id).where(ArrivalWave.event_venue_id == app.event_venue_id)
                              .order_by(ArrivalWave.starts_at, ArrivalWave.gate)).all():
        got = db.execute(update(ArrivalWave).where(ArrivalWave.id == wave_id, ArrivalWave.assigned + n
                                                   <= ArrivalWave.capacity)
                         .values(assigned=ArrivalWave.assigned + n)).rowcount
        if got:
            db.execute(update(Ticket).where(Ticket.application_id == app.id).values(wave_id=wave_id))
            return wave_id
    return None  # no wave defined (or all full): come at the opening


def release_wave(db: Session, app: Application) -> None:
    wave_id = db.scalar(select(Ticket.wave_id).where(Ticket.application_id == app.id,
                                                     Ticket.wave_id.is_not(None)).limit(1))
    if wave_id is None:
        return
    n = db.scalar(select(func.count()).select_from(Ticket).where(Ticket.application_id == app.id,
                                                                 Ticket.wave_id == wave_id))
    db.execute(update(ArrivalWave).where(ArrivalWave.id == wave_id)
               .values(assigned=func.greatest(ArrivalWave.assigned - int(n or 0), 0)))
    db.execute(update(Ticket).where(Ticket.application_id == app.id).values(wave_id=None))


def inside_count(db: Session, ev_id: uuid.UUID) -> int:
    return int(db.scalar(select(func.count()).select_from(Ticket).where(
        Ticket.event_venue_id == ev_id, Ticket.is_inside, Ticket.status == TicketStatus.VALID)) or 0)


def door(ev: EventVenue, inside: int) -> tuple[str, bool, int]:
    """(door state, every seat taken, fill in steps of 5 %) for one venue."""
    cap = ev.approved_capacity if ev.capacity_status == CapacityStatus.APPROVED else 0
    fill = 0 if cap <= 0 else min(100, round(inside * 100 / cap / 5) * 5)
    sold_out = cap > 0 and ev.held_seats >= cap
    if ev.door_override in DOOR_STATES:
        return ev.door_override, sold_out, fill
    if cap <= 0:
        return "closed", sold_out, fill
    ratio = inside / cap
    state = "full" if ratio >= FULL_AT else "filling" if ratio >= FILLING_AT else "open"
    return state, sold_out, fill
