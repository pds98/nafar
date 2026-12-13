"""Seat holding with hard guarantees.

hold_seats() uses conditional atomic UPDATEs: in PostgreSQL (READ COMMITTED) a concurrent
UPDATE on the same row waits for the row lock and re-evaluates the WHERE clause on the
latest committed version, so two transactions can never both take the last seat.
The CHECK constraints on event_venues / allocation_categories are a second, independent guard.

Lock order is always event_venue row first, then category row, to avoid deadlocks.
"""

import uuid

from sqlalchemy import update
from sqlalchemy.orm import Session

from app.models import AllocationCategory, EventVenue


def hold_seats(db: Session, event_venue_id: uuid.UUID, category_id: uuid.UUID, n: int) -> bool:
    if n <= 0:
        raise ValueError("n must be positive")
    venue_ok = db.execute(
        update(EventVenue)
        .where(EventVenue.id == event_venue_id, EventVenue.held_seats + n <= EventVenue.approved_capacity)
        .values(held_seats=EventVenue.held_seats + n)
        .returning(EventVenue.id)
    ).first()
    if venue_ok is None:
        return False
    cat_ok = db.execute(
        update(AllocationCategory)
        .where(AllocationCategory.id == category_id, AllocationCategory.held_seats + n <= AllocationCategory.quota_seats)
        .values(held_seats=AllocationCategory.held_seats + n)
        .returning(AllocationCategory.id)
    ).first()
    if cat_ok is None:
        # compensate within the same transaction (we still hold the venue row lock)
        db.execute(
            update(EventVenue).where(EventVenue.id == event_venue_id).values(held_seats=EventVenue.held_seats - n)
        )
        return False
    return True


def release_seats(db: Session, event_venue_id: uuid.UUID, category_id: uuid.UUID, n: int) -> None:
    db.execute(update(EventVenue).where(EventVenue.id == event_venue_id).values(held_seats=EventVenue.held_seats - n))
    db.execute(
        update(AllocationCategory)
        .where(AllocationCategory.id == category_id)
        .values(held_seats=AllocationCategory.held_seats - n)
    )
