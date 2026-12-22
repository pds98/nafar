"""Live (increment 5): main stage, simulated provider, playback tokens, NAFAR Light and Relay.

The stream itself is never served by this API in production: a managed provider ingests
RTMP/SRT and serves HLS through its CDN, checking the short-lived token issued here. While
streaming is simulated, `/sim-stream/...` plays the provider's part with a test tone (never a
voice), in audio-only renditions of 48, 96 and 160 kb/s, so the full path can be tested on 3G.
"""

import logging
import time
import uuid
from importlib import resources

from fastapi import APIRouter, Depends, Query, Request, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from app import live_counters, ratelimit
from app.api.auth import client_ip
from app.api.deps import Principal, current_principal, current_principal_optional
from app.api.events import load_event
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, not_found
from app.models import (
    Event,
    EventStatus,
    LiveSession,
    LiveStatus,
    Recital,
    RecitalStatus,
    RelaySegment,
    RelayStatus,
    RoomLive,
    RoomLiveStatus,
    utcnow,
)
from app.providers.stream import PROVIDER, StreamError
from app.providers.stream import stream as live_stream
from app.rbac import P, Target
from app.schemas import (
    HeartbeatIn,
    IngestOut,
    LightOut,
    LiveSessionIn,
    LiveSessionOut,
    LiveStateOut,
    PlaybackIn,
    PlaybackOut,
    RecitationIn,
    RelaySegmentIn,
    RelaySegmentOut,
    RenditionOut,
)
from app.security import parse_playback_renewal, parse_playback_token, playback_token
from app.services.live import disconnect

router = APIRouter(tags=["live"])

# Audio-only renditions (name, kb/s). Video renditions come from the real provider.
log = logging.getLogger("nafar.live")
AUDIO_RENDITIONS = (("audio_48", 48), ("audio_96", 96), ("audio_160", 160))
SEGMENT_SECONDS = 6
SEGMENT_DURATION = "5.968"  # exact length of the bundled test segments
WINDOW = 3  # segments listed in a live playlist


def _segment_out(s: RelaySegment) -> RelaySegmentOut:
    return RelaySegmentOut(id=s.id, position=s.position, city=s.city, country=s.country,
                           reciter_name=s.reciter_name, scheduled_at=s.scheduled_at, status=s.status,
                           approved=s.approved_by is not None, started_at=s.started_at, ended_at=s.ended_at)


def _session_out(s: LiveSession, p: Principal | None = None) -> LiveSessionOut:
    manage = _can_manage(p, s)
    approve = p is not None and p.can(P.RELAY_APPROVE, _target(s))
    relay = [_segment_out(x) for x in s.segments if manage or approve or x.approved_by is not None]
    return LiveSessionOut(id=s.id, event_id=s.event_id, title=s.title, status=s.status, scheduled_at=s.scheduled_at,
                          started_at=s.started_at, ended_at=s.ended_at, recitation_active=s.recitation_active,
                          provider=s.provider, relay=relay, can_manage=manage, can_approve_relay=approve)


# Sessions of these events are not public: a draft is not announced yet, a cancelled event is off.
HIDDEN_EVENT_STATUSES = (EventStatus.DRAFT, EventStatus.CANCELLED)
CLOSED_EVENT_STATUSES = (EventStatus.CANCELLED, EventStatus.COMPLETED)


def _load(db: Session, session_id: uuid.UUID, lock: bool = False) -> LiveSession:
    q = select(LiveSession).where(LiveSession.id == session_id)
    q = q.with_for_update(of=LiveSession) if lock else q.options(selectinload(LiveSession.segments),
                                                                   selectinload(LiveSession.event))
    s = db.scalars(q).first()
    if s is None:
        raise not_found("live_session")
    return s


def _load_public(db: Session, session_id: uuid.UUID, p: Principal | None = None) -> LiveSession:
    """Sessions of draft or cancelled events only exist for the people who manage them."""
    s = _load(db, session_id)
    if s.event.status in HIDDEN_EVENT_STATUSES and not _can_manage(p, s):
        raise not_found("live_session")
    return s


def _target(s: LiveSession) -> Target:
    return Target(event_id=str(s.event_id))


def _can_manage(p: Principal | None, s: LiveSession) -> bool:
    return p is not None and p.can(P.STREAM_MANAGE, _target(s))


# ------------------------------------------------------------------ public
@router.get("/live-sessions", response_model=list[LiveSessionOut])
def list_sessions(event_id: uuid.UUID | None = None, status: LiveStatus | None = None, db: Session = Depends(get_db)):
    q = (select(LiveSession).join(Event, Event.id == LiveSession.event_id)
         .where(Event.status.not_in(HIDDEN_EVENT_STATUSES))
         .options(selectinload(LiveSession.segments)).order_by(LiveSession.scheduled_at))
    if event_id is not None:
        q = q.where(LiveSession.event_id == event_id)
    if status is not None:
        q = q.where(LiveSession.status == status)
    else:
        q = q.where(LiveSession.status != LiveStatus.ENDED)
    return [_session_out(s) for s in db.scalars(q.limit(100)).all()]


@router.get("/live-sessions/{session_id}", response_model=LiveSessionOut)
def get_session(session_id: uuid.UUID, p: Principal | None = Depends(current_principal_optional),
                db: Session = Depends(get_db)):
    s = _load_public(db, session_id, p)
    return _session_out(s, p)


@router.get("/live-sessions/{session_id}/state", response_model=LiveStateOut)
def state(session_id: uuid.UUID, response: Response, db: Session = Depends(get_db)):
    s = _load_public(db, session_id)
    approved = [x for x in s.segments if x.approved_by is not None]
    on_air = next((x for x in approved if x.status == RelayStatus.ON_AIR), None)
    upcoming = next((x for x in approved if x.status == RelayStatus.PLANNED), None)
    audience = None if s.recitation_active else live_counters.public_count(live_counters.audience(s.id))
    response.headers["Cache-Control"] = "public, max-age=2"
    return LiveStateOut(session_id=s.id, status=s.status, recitation_active=s.recitation_active,
                        on_air=_segment_out(on_air) if on_air else None,
                        next=_segment_out(upcoming) if upcoming else None,
                        lights=live_counters.public_count(live_counters.lights(s.event_id)),
                        audience=audience if s.status == LiveStatus.LIVE else None, generated_at=utcnow())


@router.post("/live-sessions/{session_id}/playback", response_model=PlaybackOut)
def playback(session_id: uuid.UUID, request: Request, data: PlaybackIn | None = None,
             db: Session = Depends(get_db)):
    """Free public access: no account needed to listen. Rate-limited per client address."""
    s = _load_public(db, session_id)
    if s.status != LiveStatus.LIVE:
        raise conflict("not_live", "This live session is not on air")
    renewal = parse_playback_renewal(data.renew, s.id) if data and data.renew else None
    if renewal is not None:
        # Renewals have their own, wider bucket: many listeners can share one carrier-grade NAT address.
        ratelimit.hit("playback_renew", client_ip(request), limit=120, window_s=60)
        token, exp = playback_token(s.id, renewal[0], first_issued=renewal[1])
    else:
        ratelimit.hit("playback", client_ip(request), limit=30, window_s=60)
        token, exp = playback_token(s.id, uuid.uuid4())
    if s.provider == PROVIDER:
        if get_settings().streaming_simulated:  # provider switched off by an operator
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        try:
            url = live_stream().signed_manifest(s.provider_ref, int(exp.timestamp()))
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
        # One adaptive manifest: the provider's renditions are listed inside it.
        return PlaybackOut(token=token, expires_at=exp, master_url=url,
                           renditions=[RenditionOut(name="auto", kind="audio", kbps=0, url=url)], simulated=False)
    base = str(request.base_url).rstrip("/")
    renditions = [RenditionOut(name=n, kind="audio", kbps=k, url=f"{base}/sim-stream/{s.id}/{n}/live.m3u8?token={token}")
                  for n, k in AUDIO_RENDITIONS]
    return PlaybackOut(token=token, expires_at=exp, master_url=f"{base}/sim-stream/{s.id}/master.m3u8?token={token}",
                       renditions=renditions, simulated=get_settings().streaming_simulated)


@router.post("/live-sessions/{session_id}/heartbeat", status_code=204)
def heartbeat(session_id: uuid.UUID, data: HeartbeatIn) -> Response:
    """Players send one every ~30 s; counted once per viewer per minute (HyperLogLog)."""
    viewer = parse_playback_token(data.token, session_id)
    if viewer is None:
        raise DomainError(401, "invalid_playback_token", "Playback token invalid or expired")
    live_counters.record_heartbeat(session_id, viewer, data.country)
    return Response(status_code=204)


@router.post("/live-sessions/{session_id}/light", response_model=LightOut)
def light(session_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """NAFAR Light: one silent light per person and per event (idempotent)."""
    s = _load_public(db, session_id)
    if s.status != LiveStatus.LIVE:
        raise conflict("not_live", "Lights can be lit while the session is on air")
    live_counters.light(s.event_id, p.id)
    return LightOut(lit=True, lights=live_counters.public_count(live_counters.lights(s.event_id)))


@router.get("/live-sessions/{session_id}/light", response_model=LightOut)
def my_light(session_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    s = _load_public(db, session_id)
    return LightOut(lit=live_counters.has_lit(s.event_id, p.id),
                    lights=live_counters.public_count(live_counters.lights(s.event_id)))


# ------------------------------------------------------------------ control room (stream:manage)
@router.post("/events/{event_id}/live-sessions", response_model=LiveSessionOut, status_code=201)
def create_session(event_id: uuid.UUID, data: LiveSessionIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    event = load_event(db, event_id)
    p.require(P.STREAM_MANAGE, Target(event_id=str(event.id)))
    if event.status in CLOSED_EVENT_STATUSES:
        raise conflict("event_closed", f"Cannot add a live session to a {event.status.value} event")
    if get_settings().streaming_simulated:
        provider, ref = "simulated", f"sim-{uuid.uuid4().hex[:12]}"
    else:
        try:  # one live input per session; its publish key is derived, never stored (see /ingest)
            provider, ref = PROVIDER, live_stream().create_live_input(f"NAFAR {event.id} {data.title}")
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
    s = LiveSession(event_id=event.id, title=data.title, scheduled_at=data.scheduled_at, created_by=p.id,
                    provider=provider, provider_ref=ref)
    try:
        # The provider call took time: lock the event and check again that it was not cancelled meanwhile.
        status_now = db.scalar(select(Event.status).where(Event.id == event.id).with_for_update())
        if status_now in CLOSED_EVENT_STATUSES:
            raise conflict("event_closed", f"Cannot add a live session to a {status_now.value} event")
        db.add(s)
        db.flush()
        audit(db, p.id, "live.created", "live_session", s.id, event_id=str(event.id))
        db.commit()
    except Exception:
        db.rollback()
        if provider == PROVIDER:  # do not leave an orphan input at the provider
            try:
                live_stream().delete_live_input(ref)
            except StreamError:
                log.warning("could not stop live path %s", ref)
        raise
    return _session_out(_load(db, s.id), p)


@router.get("/live-sessions/{session_id}/ingest", response_model=IngestOut)
def ingest(session_id: uuid.UUID, response: Response, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    """Encoder settings for the venue (RTMPS or SRT). Secret: stream managers only, every read audited,
    never stored by NAFAR (fetched from the provider each time)."""
    s = _load(db, session_id)
    p.require(P.STREAM_MANAGE, _target(s))
    if s.provider != PROVIDER:
        raise conflict("simulated", "This session uses the simulated provider: there is nothing to send")
    if get_settings().streaming_simulated:
        raise DomainError(503, "stream_unavailable", "The live provider is switched off")
    try:
        i = live_stream().ingest(s.provider_ref)
    except StreamError:
        raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
    audit(db, p.id, "live.ingest_viewed", "live_session", s.id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return IngestOut(rtmps_url=i.rtmps_url, rtmps_key=i.rtmps_key, srt_url=i.srt_url,
                     srt_stream_id=i.srt_stream_id, srt_passphrase=i.srt_passphrase)


def _manage(db: Session, session_id: uuid.UUID, p: Principal) -> LiveSession:
    s = _load(db, session_id, lock=True)
    p.require(P.STREAM_MANAGE, _target(s))
    return s


def _done(db: Session, s: LiveSession, p: Principal) -> LiveSessionOut:
    db.commit()
    db.expire_all()
    return _session_out(_load(db, s.id), p)


@router.post("/live-sessions/{session_id}/start", response_model=LiveSessionOut)
def start(session_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    s = _manage(db, session_id, p)
    if s.status != LiveStatus.SCHEDULED:
        raise conflict("bad_status", f"Cannot start a {s.status.value} session")
    event_status = db.scalar(select(Event.status).where(Event.id == s.event_id))
    if event_status == EventStatus.DRAFT or event_status in CLOSED_EVENT_STATUSES:
        raise conflict("event_not_public", f"Cannot go on air for a {event_status.value} event")
    s.status, s.started_at = LiveStatus.LIVE, utcnow()
    audit(db, p.id, "live.started", "live_session", s.id)
    return _done(db, s, p)


@router.post("/live-sessions/{session_id}/end", response_model=LiveSessionOut)
def end(session_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Ends the live, or cancels one that has not started (it then never starts)."""
    s = _manage(db, session_id, p)
    if s.status not in (LiveStatus.SCHEDULED, LiveStatus.LIVE):
        raise conflict("bad_status", f"Cannot end a {s.status.value} session")
    now = utcnow()
    s.status, s.ended_at, s.recitation_active = LiveStatus.ENDED, now, False
    for seg in db.scalars(select(RelaySegment).where(RelaySegment.session_id == s.id,
                                                     RelaySegment.status == RelayStatus.ON_AIR)):
        seg.status, seg.ended_at = RelayStatus.DONE, now
    audit(db, p.id, "live.ended", "live_session", s.id)
    out = _done(db, s, p)
    disconnect(s.provider, s.provider_ref)
    return out


@router.put("/live-sessions/{session_id}/recitation", response_model=LiveSessionOut)
def set_recitation(session_id: uuid.UUID, data: RecitationIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    s = _manage(db, session_id, p)
    if s.status != LiveStatus.LIVE:
        raise conflict("not_live", "The session is not on air")
    s.recitation_active = data.active
    audit(db, p.id, "live.recitation_started" if data.active else "live.recitation_ended", "live_session", s.id)
    return _done(db, s, p)


@router.post("/live-sessions/{session_id}/relay", response_model=LiveSessionOut, status_code=201)
def add_segment(session_id: uuid.UUID, data: RelaySegmentIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    s = _manage(db, session_id, p)
    if s.status == LiveStatus.ENDED:
        raise conflict("bad_status", "The session has ended")
    position = (db.scalar(select(func.max(RelaySegment.position)).where(RelaySegment.session_id == s.id)) or 0) + 1
    seg = RelaySegment(session_id=s.id, position=position, **data.model_dump())
    db.add(seg)
    db.flush()
    audit(db, p.id, "relay.segment_added", "relay_segment", seg.id, city=data.city)
    return _done(db, s, p)


@router.post("/relay-segments/{segment_id}/approve", response_model=RelaySegmentOut)
def approve_segment(segment_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The committee validates each Relay reciter before the segment can go on air."""
    seg = db.scalars(select(RelaySegment).where(RelaySegment.id == segment_id).with_for_update()).first()
    if seg is None:
        raise not_found("relay_segment")
    s = db.get(LiveSession, seg.session_id)
    p.require(P.RELAY_APPROVE, _target(s))
    if s.status == LiveStatus.ENDED or seg.status != RelayStatus.PLANNED:
        raise conflict("bad_status", "Only planned segments of a running or scheduled session can be approved")
    if seg.approved_by is None:
        seg.approved_by = p.id
        audit(db, p.id, "relay.segment_approved", "relay_segment", seg.id)
    db.commit()
    return _segment_out(seg)


@router.post("/relay-segments/{segment_id}/withdraw", response_model=LiveSessionOut)
def withdraw_segment(segment_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Remove a planned city from the program (reciter unavailable, connection test failed...)."""
    seg = db.scalars(select(RelaySegment).where(RelaySegment.id == segment_id)).first()
    if seg is None:
        raise not_found("relay_segment")
    s = _manage(db, seg.session_id, p)
    seg = db.scalars(select(RelaySegment).where(RelaySegment.id == segment_id).with_for_update()).one()
    if seg.status != RelayStatus.PLANNED:
        raise conflict("bad_status", "Only a planned segment can be withdrawn")
    audit(db, p.id, "relay.segment_withdrawn", "relay_segment", seg.id, city=seg.city)
    db.delete(seg)
    return _done(db, s, p)


@router.post("/live-sessions/{session_id}/relay/advance", response_model=LiveSessionOut)
def advance(session_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Pass the microphone: the city on air hands over to the next one in the program."""
    s = _manage(db, session_id, p)
    if s.status != LiveStatus.LIVE:
        raise conflict("not_live", "The session is not on air")
    segs = list(db.scalars(select(RelaySegment).where(RelaySegment.session_id == s.id)
                           .order_by(RelaySegment.position).with_for_update()).all())
    upcoming = next((x for x in segs if x.status == RelayStatus.PLANNED), None)
    if upcoming is not None and upcoming.approved_by is None:
        raise conflict("reciter_not_approved", "The committee has not approved the next reciter")
    now = utcnow()
    for x in segs:
        if x.status == RelayStatus.ON_AIR:
            x.status, x.ended_at = RelayStatus.DONE, now
    db.flush()  # one city on air at a time (partial unique index)
    if upcoming is not None:
        upcoming.status, upcoming.started_at = RelayStatus.ON_AIR, now
        audit(db, p.id, "relay.on_air", "relay_segment", upcoming.id, city=upcoming.city)
    else:
        audit(db, p.id, "relay.finished", "live_session", s.id)
    return _done(db, s, p)


# ------------------------------------------------------------------ simulated provider
def _sim_source(db: Session, stream_id: uuid.UUID, token: str) -> None:
    """The simulated provider serves main stage sessions, room lives (Nafar Connect) and community
    recitals (Nafar Watch) alike."""
    if not get_settings().streaming_simulated:
        raise not_found("stream")
    s = db.get(LiveSession, stream_id)
    if s is not None:
        on_air = s.status == LiveStatus.LIVE
    else:
        room_live = db.get(RoomLive, stream_id)
        if room_live is not None:
            on_air = room_live.status == RoomLiveStatus.LIVE
        else:
            recital = db.get(Recital, stream_id)
            if recital is None:
                raise not_found("live_session")
            on_air = recital.status == RecitalStatus.LIVE
    if parse_playback_token(token, stream_id) is None:
        raise DomainError(403, "invalid_playback_token", "Playback token invalid or expired")
    if not on_air:
        raise DomainError(410, "not_live", "This live session is not on air")


_M3U8 = "application/vnd.apple.mpegurl"


@router.get("/sim-stream/{session_id}/master.m3u8", include_in_schema=False)
def sim_master(session_id: uuid.UUID, token: str = Query(max_length=300), db: Session = Depends(get_db)):
    _sim_source(db, session_id, token)
    lines = ["#EXTM3U", "#EXT-X-VERSION:3"]
    for name, kbps in AUDIO_RENDITIONS:  # lowest first: players start cautiously on weak networks
        lines += [f'#EXT-X-STREAM-INF:BANDWIDTH={kbps * 1000 + 16000},CODECS="mp4a.40.2"',
                  f"{name}/live.m3u8?token={token}"]
    return Response("\n".join(lines) + "\n", media_type=_M3U8, headers={"Cache-Control": "no-store"})


@router.get("/sim-stream/{session_id}/{rendition}/live.m3u8", include_in_schema=False)
def sim_playlist(session_id: uuid.UUID, rendition: str, token: str = Query(max_length=300),
                 db: Session = Depends(get_db)):
    _sim_source(db, session_id, token)
    if rendition not in dict(AUDIO_RENDITIONS):
        raise not_found("rendition")
    n = int(time.time() // SEGMENT_SECONDS)
    first = n - WINDOW + 1
    # Every simulated segment is the same file (same timestamps), so each one is a discontinuity;
    # the discontinuity sequence moves with the window as the spec requires.
    lines = ["#EXTM3U", "#EXT-X-VERSION:3", f"#EXT-X-TARGETDURATION:{SEGMENT_SECONDS}",
             f"#EXT-X-MEDIA-SEQUENCE:{first}", f"#EXT-X-DISCONTINUITY-SEQUENCE:{first}"]
    for i in range(first, n + 1):
        lines += ["#EXT-X-DISCONTINUITY", f"#EXTINF:{SEGMENT_DURATION},", f"{i}.ts?token={token}"]
    return Response("\n".join(lines) + "\n", media_type=_M3U8, headers={"Cache-Control": "max-age=2"})


def _segment_bytes(rendition: str) -> bytes:
    kbps = dict(AUDIO_RENDITIONS)[rendition]
    return resources.files("app").joinpath(f"static/sim_stream/audio_{kbps}.ts").read_bytes()


@router.get("/sim-stream/{session_id}/{rendition}/{seq}.ts", include_in_schema=False)
def sim_segment(session_id: uuid.UUID, rendition: str, seq: int, token: str = Query(max_length=300),
                db: Session = Depends(get_db)):
    _sim_source(db, session_id, token)
    if rendition not in dict(AUDIO_RENDITIONS):
        raise not_found("rendition")
    return Response(_segment_bytes(rendition), media_type="video/mp2t", headers={"Cache-Control": "max-age=60"})
