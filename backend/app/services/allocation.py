"""Fair, auditable, randomised seat allocation (commit-reveal lottery).

Protocol (ALGORITHM_VERSION = "nafar-lottery-v2"; v1 froze entries without their category)
1. While registration is OPEN, an organizer commits: the server draws a 256-bit secret
   `seed` and publishes only `seed_hash = sha256(seed)`. Nobody can choose the seed after
   seeing who applied.
2. Registration closes: entries_digest = sha256 of the sorted lines
   "sha256(application_id):category_code:party_size" is frozen and published. The organizer draws, optionally mixing in `public_entropy`
   announced at commit time in `entropy_source` (e.g. a public lottery result on a given date).
   The draw must be performed by a different person than the committer (four-eyes).
   KNOWN LIMIT (Phase 1): the seed is stored in the database until the draw; production should
   keep it in a KMS/HSM so that database readers cannot precompute outcomes.
   final_seed = sha256(seed + ":" + (public_entropy or ""))
3. For each category (ascending priority, then code), applications in status `applied`
   are ordered by  key = sha256(final_seed + ":" + sha256(application_id))  ascending.
4. Walking that order, each application is SELECTED if its whole party fits both the
   category quota and the venue capacity, otherwise WAITLISTED (first-fit: later, smaller
   parties may still be selected). Rank is the global position in the walk.
5. seed, public_entropy, the category order (draw_category_order), the free seats per category
   (draw_quotas) and for the venue (draw_capacity) at the draw, the ordered results and
   results_digest are published. Anyone can recompute steps 2-4; each applicant can find their
   own line with sha256 of their application id.
"""

import secrets
import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit import audit
from app.errors import conflict, not_found
from app.models import (
    AllocationCategory,
    AllocationOutcome,
    AllocationResult,
    AllocationRun,
    AllocationRunStatus,
    Application,
    ApplicationStatus,
    Event,
    EventStatus,
    EventVenue,
    utcnow,
)
from app.schemas import AllocationResultOut, AllocationRunOut
from app.security import sha256_hex
from app.services import capacity
from app.services.notifications import notify_user
from app.services.reservations import as_utc, offer, venue_starts_at

ALGORITHM_VERSION = "nafar-lottery-v2"

VERIFICATION_TEXT = (
    "entries_digest = sha256 of the sorted lines 'application_id_hash:category_code:party_size' "
    "frozen when registration closed. "
    "final_seed = sha256(seed + ':' + (public_entropy or '')). For each category in draw_category_order, sort "
    "applications by sha256(final_seed + ':' + application_id_hash) ascending; select while the whole "
    "party fits the seats left in its category (draw_quotas) and in the venue (draw_capacity), both "
    "recorded when the draw started, otherwise waitlist (first-fit: later, smaller parties may still fit). "
    "results_digest = sha256 of the lines 'rank:application_id_hash:category_code:party_size:outcome'. "
    "backend/tools/verify_lottery.py replays all of this from the public run page alone. "
    "Your application_id_hash is sha256 of your application id."
)


def order_key(final_seed: str, application_id: uuid.UUID) -> str:
    return sha256_hex(f"{final_seed}:{sha256_hex(str(application_id))}")


def entries_digest(db: Session, event_venue_id: uuid.UUID, algorithm_version: str = ALGORITHM_VERSION) -> str:
    rows = db.execute(
        select(Application.id, Application.party_size, AllocationCategory.code)
        .join(AllocationCategory, (AllocationCategory.id == Application.category_id)
              & (AllocationCategory.event_venue_id == event_venue_id))
        .where(Application.event_venue_id == event_venue_id, Application.status == ApplicationStatus.APPLIED)
    ).all()
    if algorithm_version == "nafar-lottery-v1":
        lines = sorted(f"{sha256_hex(str(a))}:{size}" for a, size, _ in rows)
    else:  # v2: the category is frozen too, so nobody can be moved to another pool after closing
        lines = sorted(f"{sha256_hex(str(a))}:{code}:{size}" for a, size, code in rows)
    return sha256_hex("\n".join(lines))


def freeze_entries(db: Session, event_id: uuid.UUID) -> None:
    """Called when registration closes: publish a digest of the entries for each venue."""
    runs = db.scalars(
        select(AllocationRun).join(EventVenue, EventVenue.id == AllocationRun.event_venue_id)
        .where(EventVenue.event_id == event_id, AllocationRun.status == AllocationRunStatus.COMMITTED)
        .with_for_update()
    ).all()
    for run in runs:
        run.entries_digest = entries_digest(db, run.event_venue_id, run.algorithm_version)


def commit(db: Session, event_venue_id: uuid.UUID, actor_id: uuid.UUID, entropy_source: str | None = None
           ) -> AllocationRun:
    ev = db.scalars(select(EventVenue).where(EventVenue.id == event_venue_id).with_for_update()).first()
    if ev is None:
        raise not_found("event_venue")
    event = db.get(Event, ev.event_id)
    if event.status != EventStatus.REGISTRATION_OPEN:
        raise conflict("commit_requires_open_registration", "The seed must be committed while registration is open")
    if event.registration_closes_at is not None and as_utc(event.registration_closes_at) <= utcnow():
        # Entries are final once the window has closed: committing now could be done knowing them.
        raise conflict("commit_after_window", "The seed must be committed before the application window closes")
    existing = db.scalars(select(AllocationRun).where(AllocationRun.event_venue_id == ev.id)).first()
    if existing is not None:
        raise conflict("already_committed", "A lottery seed is already committed for this venue")
    seed = secrets.token_hex(32)
    run = AllocationRun(
        event_venue_id=ev.id,
        algorithm_version=ALGORITHM_VERSION,
        seed=seed,
        seed_hash=sha256_hex(seed),
        committed_by=actor_id,
        entropy_source=entropy_source,
    )
    db.add(run)
    db.flush()
    audit(db, actor_id, "lottery.committed", "allocation_run", run.id, seed_hash=run.seed_hash)
    return run


def draw(db: Session, run_id: uuid.UUID, actor_id: uuid.UUID, public_entropy: str | None) -> AllocationRun:
    found = db.get(AllocationRun, run_id)
    if found is None:
        raise not_found("allocation_run")
    event_id = db.get(EventVenue, found.event_venue_id).event_id
    # Global lock order: event, allocation run, event_venue, categories (as quota transfers and
    # cancellation), so concurrent operations on the same event serialise instead of deadlocking.
    event = db.scalars(select(Event).where(Event.id == event_id).with_for_update()).first()
    run = db.scalars(select(AllocationRun).where(AllocationRun.id == run_id).with_for_update()).first()
    if run.status == AllocationRunStatus.DRAWN:
        raise conflict("already_drawn", "This lottery has already been drawn")
    ev = db.scalars(select(EventVenue).where(EventVenue.id == run.event_venue_id).with_for_update()).first()
    if event.status != EventStatus.REGISTRATION_CLOSED:
        raise conflict("draw_requires_closed_registration", "Close registration before drawing")
    if run.committed_by == actor_id:
        raise conflict("four_eyes_required", "The draw must be performed by a different person than the committer")
    starts = venue_starts_at(db, ev, event)
    if starts is not None and starts <= utcnow():
        raise conflict("session_started", "This session has already started: offers could not be confirmed")
    if run.entropy_source and not public_entropy:
        raise conflict("entropy_required", f"Public entropy announced at commit is required: {run.entropy_source}")
    if run.entries_digest and entries_digest(db, ev.id, run.algorithm_version) != run.entries_digest:
        raise conflict("entries_changed", "Entries changed since registration closed")

    final_seed = sha256_hex(f"{run.seed}:{public_entropy or ''}")
    run.draw_quotas = {c.code: c.quota_seats - c.held_seats for c in ev.categories}
    run.draw_capacity = ev.approved_capacity - ev.held_seats
    ordered = sorted(ev.categories, key=lambda c: (c.priority, c.code))
    run.draw_category_order = [c.code for c in ordered]
    rank = 0
    digest_lines: list[str] = []
    for cat in ordered:
        apps = db.scalars(
            select(Application)
            .where(Application.category_id == cat.id, Application.event_venue_id == ev.id,
                   Application.status == ApplicationStatus.APPLIED)
            .with_for_update()
        ).all()
        for app in sorted(apps, key=lambda a: order_key(final_seed, a.id)):
            rank += 1
            app.lottery_rank = rank
            if capacity.hold_seats(db, ev.id, cat.id, app.party_size):
                offer(db, app, event)
                outcome = AllocationOutcome.SELECTED
            else:
                app.status = ApplicationStatus.WAITLISTED
                notify_user(db, app.user_id, "waitlisted", event=event.title)
                outcome = AllocationOutcome.WAITLISTED
            db.add(AllocationResult(run_id=run.id, application_id=app.id, category_code=cat.code,
                                    rank=rank, party_size=app.party_size, outcome=outcome))
            digest_lines.append(f"{rank}:{sha256_hex(str(app.id))}:{cat.code}:{app.party_size}:{outcome.value}")

    run.status = AllocationRunStatus.DRAWN
    run.public_entropy = public_entropy
    run.drawn_by = actor_id
    run.drawn_at = utcnow()
    run.results_digest = sha256_hex("\n".join(digest_lines))
    db.flush()

    # Event is ALLOCATED once every approved venue has been drawn.
    pending = db.scalars(
        select(EventVenue.id)
        .where(EventVenue.event_id == event.id)
        .where(~EventVenue.id.in_(
            select(AllocationRun.event_venue_id).where(AllocationRun.status == AllocationRunStatus.DRAWN)
        ))
    ).first()
    if pending is None:
        event.status = EventStatus.ALLOCATED
    audit(db, actor_id, "lottery.drawn", "allocation_run", run.id, seed=run.seed,
          public_entropy=public_entropy, results_digest=run.results_digest, entries=rank,
          draw_quotas=run.draw_quotas, draw_capacity=run.draw_capacity,
          draw_category_order=run.draw_category_order)
    return run


def run_out(db: Session, run: AllocationRun) -> AllocationRunOut:
    drawn = run.status == AllocationRunStatus.DRAWN
    results = []
    if drawn:
        rows = db.scalars(
            select(AllocationResult).where(AllocationResult.run_id == run.id).order_by(AllocationResult.rank)
        ).all()
        results = [
            AllocationResultOut(rank=r.rank, application_id_hash=sha256_hex(str(r.application_id)),
                                category_code=r.category_code, party_size=r.party_size, outcome=r.outcome)
            for r in rows
        ]
    return AllocationRunOut(
        id=run.id,
        event_venue_id=run.event_venue_id,
        status=run.status,
        algorithm_version=run.algorithm_version,
        seed_hash=run.seed_hash,
        seed=run.seed if drawn else None,  # never reveal before the draw
        public_entropy=run.public_entropy,
        entropy_source=run.entropy_source,
        entries_digest=run.entries_digest,
        committed_by_differs_from_drawer=(run.drawn_by is not None and run.drawn_by != run.committed_by),
        results_digest=run.results_digest,
        draw_quotas=run.draw_quotas,
        draw_capacity=run.draw_capacity,
        draw_category_order=run.draw_category_order,
        committed_at=run.committed_at,
        drawn_at=run.drawn_at,
        results=results,
        verification=VERIFICATION_TEXT,
    )
