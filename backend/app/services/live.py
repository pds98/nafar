"""Live background jobs."""

import logging
from datetime import timedelta

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app import live_counters
from app.config import get_settings
from app.models import (
    LightCount,
    LiveSession,
    LiveStatus,
    Recital,
    RecitalStatus,
    RoomLive,
    RoomLiveStatus,
    utcnow,
)
from app.providers.stream import PROVIDER, StreamError, viewer_tag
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


def disconnect(provider: str, ref: str | None) -> None:
    """After a live ends: cut whoever still sends to it (best effort, after the commit). MediaMTX
    already refuses any new publish once the live is closed in the database."""
    if provider != PROVIDER or not ref or get_settings().streaming_simulated:
        return
    try:
        live_stream().stop(ref)
    except StreamError as e:
        log.warning("could not disconnect the sender of %s (%s)", ref, e)


def cut_viewer(provider: str, live_id, user_id) -> None:
    """Someone taken out of a live stops seeing and hearing it at once, whatever their app does:
    their links are refused and their WebRTC sessions closed (best effort, after the commit)."""
    tag = viewer_tag(live_id, user_id)
    live_counters.cut(tag)
    if provider != PROVIDER or get_settings().streaming_simulated:
        return
    try:
        live_stream().cut_viewer(tag)
    except StreamError as e:
        log.warning("could not close the sessions of a viewer of %s (%s)", live_id, e)


def purge_live_inputs(db: Session, limit: int = 20) -> int:
    """Delete provider inputs and recordings of lives ended more than stream_retention_days ago.
    Provider calls run outside any row lock; nothing leaves the platform while streaming is simulated."""
    s = get_settings()
    if s.streaming_simulated:
        return 0
    cutoff = utcnow() - timedelta(days=s.stream_retention_days)
    due = db.execute(select(LiveSession.id, LiveSession.provider_ref).where(
        LiveSession.provider == PROVIDER, LiveSession.status == LiveStatus.ENDED,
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


def purge_room_live_inputs(db: Session, limit: int = 20) -> int:
    """Room lives (Nafar Connect) are not recorded and leave nothing behind: their provider input is
    deleted as soon as the live has ended or was stopped by a moderator."""
    if get_settings().streaming_simulated:
        return 0
    due = db.execute(select(RoomLive.id, RoomLive.provider_ref).where(
        RoomLive.provider == PROVIDER, RoomLive.status.in_((RoomLiveStatus.ENDED, RoomLiveStatus.REJECTED)),
        RoomLive.provider_purged_at.is_(None)).limit(limit)).all()
    db.rollback()
    n = 0
    for live_id, ref in due:
        try:
            live_stream().purge(ref)
        except StreamError:
            log.warning("could not purge live input of room live %s; will retry", live_id)
            continue
        db.execute(update(RoomLive).where(RoomLive.id == live_id).values(provider_purged_at=utcnow()))
        db.commit()
        n += 1
    return n


def purge_recital_inputs(db: Session, limit: int = 20) -> int:
    """Community recitals (Nafar Watch): the provider input (and any recording) is deleted once the
    recital has ended or was cancelled, and its replay, if kept, has been imported (or given up)."""
    if get_settings().streaming_simulated:
        return 0
    due = db.execute(select(Recital.id, Recital.provider_ref).where(
        Recital.provider == PROVIDER, Recital.status.in_((RecitalStatus.ENDED, RecitalStatus.CANCELLED)),
        Recital.provider_purged_at.is_(None),
        (Recital.keep_replay.is_(False)) | (Recital.status == RecitalStatus.CANCELLED)
        | (Recital.replay_state.in_(("imported", "none", "failed")))).limit(limit)).all()
    db.rollback()
    n = 0
    for recital_id, ref in due:
        try:
            live_stream().purge(ref)
        except StreamError:
            log.warning("could not purge live input of recital %s; will retry", recital_id)
            continue
        db.execute(update(Recital).where(Recital.id == recital_id).values(provider_purged_at=utcnow()))
        db.commit()
        n += 1
    return n
