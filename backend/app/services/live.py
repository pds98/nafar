"""Live background jobs."""

from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app import live_counters
from app.models import LightCount, LiveSession, LiveStatus, utcnow


def snapshot_lights(db: Session) -> int:
    """Store the per-minute Light total of each event on air (aggregate only, no user ids)."""
    minute = utcnow().replace(second=0, microsecond=0)
    recent = utcnow() - timedelta(minutes=5)
    event_ids = set(db.scalars(select(LiveSession.event_id).where(
        (LiveSession.status == LiveStatus.LIVE) | (LiveSession.ended_at >= recent))).all())
    n = 0
    for event_id in event_ids:
        lights = live_counters.lights(event_id)
        if lights is None:
            continue
        db.execute(insert(LightCount).values(event_id=event_id, minute=minute, lights=lights)
                   .on_conflict_do_update(index_elements=["event_id", "minute"], set_={"lights": lights}))
        n += 1
    return n
