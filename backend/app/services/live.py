"""Live background jobs."""

import logging
from datetime import timedelta

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app import live_counters
from app.config import get_settings
from app.models import (
    OPEN_SPEAK,
    LightCount,
    LiveSession,
    LiveStatus,
    Recital,
    RecitalAudience,
    RecitalModerator,
    RecitalSeat,
    RecitalStatus,
    RoomLive,
    RoomLiveStatus,
    SeatState,
    SpeakRequest,
    SpeakStatus,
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


OPEN = (RecitalStatus.SCHEDULED, RecitalStatus.LIVE)


def promote(db: Session, r: Recital) -> int:
    """Give free places to the waiting list, first come first served (recital row locked)."""
    free = r.capacity - r.seats_taken
    if free <= 0 or r.status not in OPEN:
        return 0
    nxt = db.scalars(select(RecitalSeat).where(RecitalSeat.recital_id == r.id, RecitalSeat.state == SeatState.WAITING)
                     .order_by(RecitalSeat.joined_at).limit(free).with_for_update()).all()
    for s in nxt:
        s.state = SeatState.SEATED
    r.seats_taken += len(nxt)
    return len(nxt)


def leave_stage(db: Session, r: Recital, user_id) -> list[str]:
    """Ends their request or their time on stage; returns the paths they were sending to."""
    now, sending = utcnow(), []
    for req in db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == user_id,
                                                     SpeakRequest.status.in_(OPEN_SPEAK))).all():
        if req.status == SpeakStatus.ON_STAGE and req.media_ref:
            sending.append(req.media_ref)
        req.status = SpeakStatus.DONE if req.status == SpeakStatus.ON_STAGE else SpeakStatus.CANCELLED
        req.decided_at = now
    return sending


def free_place(db: Session, r: Recital, user_id) -> list[str]:
    """Someone leaves (or is blocked), recital row locked: their place goes to the next in line and
    their stage request ends. Returns the paths they were sending to (to disconnect after the commit)."""
    seat = db.get(RecitalSeat, (r.id, user_id))
    if seat is not None:
        was_seated = seat.state == SeatState.SEATED
        db.delete(seat)
        db.flush()
        if was_seated:
            r.seats_taken -= 1
            promote(db, r)
    return leave_stage(db, r, user_id)


ABSENT_S = 180  # three minutes without any sign: they have left


def release_absent(db: Session) -> int:
    """Someone who closed the app without leaving the live does not stay in it for ever: three minutes
    after the last sign, their place and their spot on stage are free again (they come back by opening
    the live). Someone who listens or speaks with the app behind another one is still connected to
    the live server: they are never taken out. On any doubt (server unreachable), nobody is."""
    lives = list(db.scalars(select(Recital.id).where(Recital.status == RecitalStatus.LIVE)).all())
    db.rollback()
    if not lives:
        return 0
    tags: set[str] = set()
    paths: set[str] = set()
    if not get_settings().streaming_simulated:
        try:
            tags, paths = live_stream().connected()
        except StreamError as e:
            log.warning("who is connected is unknown (%s): nobody is taken out", e)
            return 0
    n = 0
    for live_id in lives:
        try:
            n += _release_absent(db, live_id, tags, paths)
        except Exception:
            db.rollback()
            log.exception("release_absent failed for %s", live_id)
    return n


def _release_absent(db: Session, live_id, tags: set[str], paths: set[str]) -> int:
    seen = live_counters.last_seen(live_id)
    r = db.get(Recital, live_id)
    if not seen or r is None or r.started_at is None:
        db.rollback()
        return 0
    now, started = utcnow().timestamp(), r.started_at.timestamp()
    sending = dict(db.execute(select(SpeakRequest.user_id, SpeakRequest.media_ref).where(
        SpeakRequest.recital_id == live_id, SpeakRequest.status == SpeakStatus.ON_STAGE)).all())
    seated = set(db.scalars(select(RecitalSeat.user_id).where(
        RecitalSeat.recital_id == live_id, RecitalSeat.state == SeatState.SEATED)).all())
    # By invitation, or once the entries are closed, the place is also their key to come back, and
    # moderators keep theirs: they only leave the stage.
    keep = seated if r.audience == RecitalAudience.INVITE or r.entries_closed else set(db.scalars(
        select(RecitalModerator.user_id).where(RecitalModerator.recital_id == live_id)).all())
    db.rollback()
    absent = []
    for user_id in seated | set(sending):
        at = seen.get(user_id)
        # Never seen since the start: a place kept for later, not someone who left.
        if at is None or at < started or now - at < live_counters.HERE_S:
            continue
        tag = viewer_tag(live_id, user_id)
        if tag in tags or sending.get(user_id) in paths or live_counters.is_watching(tag):
            live_counters.seen(live_id, user_id, hold_s=live_counters.STILL_WATCHING_S)
        elif now - at >= ABSENT_S and (user_id not in keep or user_id in sending):
            absent.append(user_id)
    if not absent:
        return 0
    r = db.scalars(select(Recital).where(Recital.id == live_id).with_for_update()
                   .execution_options(populate_existing=True)).one()
    if r.status != RecitalStatus.LIVE:
        db.rollback()
        return 0
    cut: list[str] = []
    n = 0
    back = live_counters.here(live_id)
    for user_id in absent:
        if user_id in back:  # opened the live again meanwhile
            continue
        cut += (leave_stage if user_id in keep else free_place)(db, r, user_id)
        n += 1
    db.commit()
    for ref in cut:
        disconnect(r.provider, ref)
    return n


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
