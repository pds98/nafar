import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.api.events import ev_target
from app.db import get_db
from app.errors import not_found
from app.models import AllocationRun, EventVenue
from app.rbac import P
from app.schemas import AllocationRunOut, CommitIn, CommitOut, DrawIn
from app.services import allocation

router = APIRouter(tags=["allocation"])


@router.post("/event-venues/{event_venue_id}/allocation/commit", response_model=CommitOut, status_code=201)
def commit(event_venue_id: uuid.UUID, data: CommitIn | None = None, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    ev = db.get(EventVenue, event_venue_id)
    if ev is None:
        raise not_found("event_venue")
    p.require(P.LOTTERY_RUN, ev_target(ev))
    run = allocation.commit(db, event_venue_id, p.id, data.entropy_source if data else None)
    db.commit()
    return CommitOut(run_id=run.id, seed_hash=run.seed_hash, algorithm_version=run.algorithm_version,
                     entropy_source=run.entropy_source)


@router.post("/allocation-runs/{run_id}/draw", response_model=AllocationRunOut)
def draw(run_id: uuid.UUID, data: DrawIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    run = db.get(AllocationRun, run_id)
    if run is None:
        raise not_found("allocation_run")
    p.require(P.LOTTERY_RUN, ev_target(db.get(EventVenue, run.event_venue_id)))
    run = allocation.draw(db, run_id, p.id, data.public_entropy)
    db.commit()
    return allocation.run_out(db, run)


@router.get("/event-venues/{event_venue_id}/allocation-runs", response_model=list[AllocationRunOut])
def list_runs(event_venue_id: uuid.UUID, db: Session = Depends(get_db)):
    runs = db.scalars(select(AllocationRun).where(AllocationRun.event_venue_id == event_venue_id)).all()
    return [allocation.run_out(db, r) for r in runs]


@router.get("/allocation-runs/{run_id}", response_model=AllocationRunOut)
def get_run(run_id: uuid.UUID, db: Session = Depends(get_db)):
    """Public audit page: no personal data, only hashed application ids."""
    run = db.get(AllocationRun, run_id)
    if run is None:
        raise not_found("allocation_run")
    return allocation.run_out(db, run)
