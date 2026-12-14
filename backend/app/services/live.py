"""Live background jobs."""

import logging
from datetime import timedelta

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app import live_counters
from app.config import get_settings
from app.models import LightCount, LiveSession, LiveStatus, utcnow
from app.providers.stream import StreamError
from app.providers.stream import stream as live_stream

log = logging.getLogger("nafar.live")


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


def purge_live_inputs(db: Session, limit: int = 20) -> int:
    """Delete provider inputs and recordings of lives ended more than stream_retention_days ago.
    Provider calls run outside any row lock; nothing leaves the platform while streaming is simulated."""
    s = get_settings()
    if s.streaming_simulated:
        return 0
    cutoff = utcnow() - timedelta(days=s.stream_retention_days)
    due = db.execute(select(LiveSession.id, LiveSession.provider_ref).where(
        LiveSession.provider == "cloudflare", LiveSession.status == LiveStatus.ENDED,
        LiveSession.ended_at < cutoff, LiveSession.provider_purged_at.is_(None)).limit(limit)).all()
    db.rollback()
    n = 0
    for session_id, ref in due:
        try:
            live_stream().purge(ref)
        except StreamError:
            log.warning("could not purge live input of session %s; will retry", session_id)
            continue
        db.execute(update(LiveSession).where(LiveSession.id == session_id).values(provider_purged_at=utcnow()))
        db.commit()
        n += 1
    return n
