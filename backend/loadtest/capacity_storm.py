"""Capacity storm: a burst of seat holds against one venue, never one seat too many.

Exit criterion of Phase 2 increment 2: 10,000 concurrent confirmations without overshoot.
What this measures exactly: 10,000 seat-hold requests fired as fast as possible through 64
parallel database connections (the pool a production API replica would use), so at any moment
64 transactions race for the same rows; it is not 10,000 open sockets at once.
A confirmation never takes a seat by itself: every seat a person can confirm is first held
through app.services.capacity.hold_seats (lottery, waitlist promotion, assisted registration),
which is the only place capacity can be exceeded. This drives that function directly (not the
HTTP endpoints), each attempt in its own transaction, from many parallel workers.

Mix: 10,000 requests of 1 to 6 seats against a smaller capacity; 10% of the winners then
give their seats back (decline / expiry), which reopens seats while the storm is running.

Usage (against a throwaway database, never production; it writes fictional rows):
    NAFAR_LOADTEST_THROWAWAY_DB=1 \\
    NAFAR_DATABASE_URL=postgresql+psycopg://nafar:nafar@localhost:5432/nafar_test \\
        python -m loadtest.capacity_storm --requests 10000 --capacity 3000 --workers 64
"""

import argparse
import os
import random
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker

from app.config import get_settings
from app.models import (
    AllocationCategory,
    CapacityStatus,
    Event,
    EventVenue,
    User,
    Venue,
    VenueKind,
    VenueStatus,
)
from app.services import capacity


def setup(Session, cap: int) -> tuple[uuid.UUID, uuid.UUID]:
    with Session() as db:
        owner = User(full_name="Organisateur fictif (charge)", email=f"load-{uuid.uuid4().hex[:8]}@example.com",
                     password_hash="x")
        db.add(owner)
        db.flush()
        venue = Venue(name="Arène fictive (test de charge)", kind=VenueKind.ARENA, city="Dakar", region="Dakar",
                      max_capacity=cap, status=VenueStatus.APPROVED)
        event = Event(title="Test de charge (fictif)", starts_at=datetime(2027, 1, 1, tzinfo=timezone.utc),
                      created_by=owner.id)
        db.add_all([venue, event])
        db.flush()
        ev = EventVenue(event_id=event.id, venue_id=venue.id, approved_capacity=cap,
                        capacity_status=CapacityStatus.APPROVED)
        cat = AllocationCategory(code="general", name="Général", quota_seats=cap)
        ev.categories = [cat]
        db.add(ev)
        db.commit()
        return ev.id, cat.id


def run(requests: int, cap: int, workers: int, release_ratio: float = 0.10, seed: int = 42) -> dict:
    settings = get_settings()
    if settings.env != "dev" or os.environ.get("NAFAR_LOADTEST_THROWAWAY_DB") != "1":
        raise SystemExit("Set NAFAR_LOADTEST_THROWAWAY_DB=1 (dev only): this writes rows to the database")
    url = settings.database_url
    engine = create_engine(url, pool_size=workers, max_overflow=0)
    Session = sessionmaker(bind=engine, expire_on_commit=False)
    ev_id, cat_id = setup(Session, cap)
    rng = random.Random(seed)
    sizes = [rng.randint(1, 6) for _ in range(requests)]
    releases = {i for i in range(requests) if rng.random() < release_ratio}

    def attempt(i: int) -> int:
        """Seats this request still holds at the end (0 if refused or given back)."""
        n = sizes[i]
        with Session() as db:
            ok = capacity.hold_seats(db, ev_id, cat_id, n)
            db.commit()
        if ok and i in releases:
            with Session() as db:
                capacity.release_seats(db, ev_id, cat_id, n)
                db.commit()
            return 0
        return n if ok else 0

    t0 = time.perf_counter()
    with ThreadPoolExecutor(max_workers=workers) as pool:
        kept = list(pool.map(attempt, range(requests)))
    elapsed = time.perf_counter() - t0
    with Session() as db:
        held = db.get(EventVenue, ev_id).held_seats
        cat_held = db.scalars(select(AllocationCategory).where(AllocationCategory.id == cat_id)).one().held_seats
    engine.dispose()
    return {"elapsed": elapsed, "held": held, "category_held": cat_held, "expected": sum(kept),
            "winners": sum(1 for k in kept if k)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--requests", type=int, default=10_000)
    ap.add_argument("--capacity", type=int, default=3_000)
    ap.add_argument("--workers", type=int, default=64)
    ap.add_argument("--release-ratio", type=float, default=0.10)
    args = ap.parse_args()
    r = run(args.requests, args.capacity, args.workers, args.release_ratio)
    print(f"requests={args.requests} workers={args.workers} capacity={args.capacity}")
    print(f"elapsed={r['elapsed']:.1f}s throughput={args.requests / r['elapsed']:.0f} req/s")
    print(f"granted_and_kept={r['winners']} seats_held={r['held']} category_held={r['category_held']} "
          f"expected={r['expected']}")
    assert r["held"] == r["category_held"] == r["expected"], "counter drift"
    assert r["held"] <= args.capacity, "OVERSHOOT"
    print("OK: never above capacity, counters consistent")


if __name__ == "__main__":
    main()
