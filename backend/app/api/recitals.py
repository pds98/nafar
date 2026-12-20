"""Nafar Watch: live recitals hosted by the community, like a calm Twitch.

Rules
- Anyone with a community profile (adults only) can host. The host fixes the number of places
  (`capacity`) and who may watch: everyone, their followers, or people with the invite code.
- Places are never exceeded: `seats_taken` changes only under the recital's row lock and a CHECK
  keeps it within the capacity. A full recital puts newcomers on a waiting list, first come first
  served; when someone leaves (or the host adds places) the next person in line gets the place.
- The host decides who speaks: nobody, on request (each request accepted or refused), or only people
  they invite. A child speaks only through their parent or guardian's request, with consent, and is
  heard with the camera off.
- During a recitation: no counter, no chat, no like. Only the silent Light remains.
- The host and the moderators they name can mute, take off stage, block someone (who loses their
  place), close the entries, slow the chat and block words. Platform moderators can end any recital.
- No ranking anywhere: recitals are listed by time, never by audience.
- Sent from the host's phone (WebRTC, played with WebRTC) or from an encoder such as OBS
  (RTMPS/SRT, played with signed HLS). Only an encoder recital can keep a replay: the worker imports
  the recording as a video that a person reviews before anyone sees it (sound only if a child spoke),
  then the provider input and its recordings are deleted.
"""

import logging
import secrets
import uuid
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, Query, Request, Response
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app import live_counters, ratelimit
from app.api.auth import client_ip
from app.api.connect import AUDIO_RENDITIONS, CONSENT_TEXT_VERSION, INVITE_ALPHABET, _names, _profile
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    Clip,
    ClipStatus,
    ConnectProfile,
    Follow,
    Recital,
    RecitalAudience,
    RecitalBan,
    RecitalBroadcast,
    RecitalMessage,
    RecitalModerator,
    RecitalSeat,
    RecitalStatus,
    SeatState,
    SpeakPolicy,
    SpeakRequest,
    SpeakStatus,
    utcnow,
)
from app.providers.stream import StreamError
from app.providers.stream import stream as live_stream
from app.rbac import P
from app.schemas import (
    AudienceMemberOut,
    BanOut,
    ChatIn,
    ChatOut,
    ChatPageOut,
    ConsentIn,
    HeartbeatIn,
    IngestOut,
    InviteSpeakerIn,
    LightOut,
    ModerationNoteIn,
    PlaybackIn,
    PlaybackOut,
    RecitalIn,
    RecitalJoinIn,
    RecitalOut,
    RecitalSettingsIn,
    RecitalUserIn,
    RecitationIn,
    RenditionOut,
    SpeakActionIn,
    SpeakerOut,
    SpeakIn,
)
from app.security import parse_playback_renewal, parse_playback_token, playback_token

router = APIRouter(prefix="/recitals", tags=["recitals"])
log = logging.getLogger("nafar.recitals")

MAX_OPEN_RECITALS = 3  # scheduled or live, per host
MAX_ON_STAGE = 8
STALE_AFTER = timedelta(hours=12)  # a scheduled recital never started leaves the listings
OPEN = (RecitalStatus.SCHEDULED, RecitalStatus.LIVE)
OPEN_SPEAK = (SpeakStatus.PENDING, SpeakStatus.INVITED, SpeakStatus.ON_STAGE)


# ------------------------------------------------------------------ helpers
def _code() -> str:
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(10))


def _platform_mod(p: Principal) -> bool:
    return p.can(P.CONNECT_MODERATE)


def _is_mod(db: Session, r: Recital, user_id: uuid.UUID) -> bool:
    return db.get(RecitalModerator, (r.id, user_id)) is not None


def _staff(db: Session, r: Recital, p: Principal) -> bool:
    return r.host_id == p.id or _is_mod(db, r, p.id) or _platform_mod(p)


def _seat(db: Session, r: Recital, user_id: uuid.UUID) -> RecitalSeat | None:
    return db.get(RecitalSeat, (r.id, user_id))


def _banned(db: Session, r: Recital, user_id: uuid.UUID) -> bool:
    return db.get(RecitalBan, (r.id, user_id)) is not None


def _load(db: Session, recital_id: uuid.UUID, p: Principal, lock: bool = False) -> Recital:
    """An invite-only recital exists only for its host, moderators and the people inside.
    Someone blocked no longer sees it."""
    q = select(Recital).where(Recital.id == recital_id)
    r = db.scalars(q.with_for_update() if lock else q).first()
    if r is None:
        raise not_found("recital")
    if _staff(db, r, p):
        return r
    if _banned(db, r, p.id):
        raise not_found("recital")
    if r.audience == RecitalAudience.INVITE and _seat(db, r, p.id) is None:
        raise not_found("recital")
    return r


def _host(db: Session, recital_id: uuid.UUID, p: Principal) -> Recital:
    r = _load(db, recital_id, p, lock=True)
    if r.host_id != p.id:
        raise forbidden("Only the host does this")
    return r


def _mod(db: Session, recital_id: uuid.UUID, p: Principal) -> Recital:
    r = _load(db, recital_id, p, lock=True)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators do this")
    return r


def _inside(db: Session, r: Recital, p: Principal) -> bool:
    """Seated (not waiting), or staff."""
    seat = _seat(db, r, p.id)
    return (seat is not None and seat.state == SeatState.SEATED) or _staff(db, r, p)


def _out(db: Session, r: Recital, p: Principal) -> RecitalOut:
    staff = _staff(db, r, p)
    seat = _seat(db, r, p.id)
    speak = db.scalar(select(SpeakRequest.status).where(
        SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id, SpeakRequest.status.in_(OPEN_SPEAK)))
    waiting = db.scalar(select(func.count()).select_from(RecitalSeat).where(
        RecitalSeat.recital_id == r.id, RecitalSeat.state == SeatState.WAITING)) if staff else None
    on_air = r.status == RecitalStatus.LIVE
    quiet = r.recitation_active and not staff  # no counter during a recitation
    return RecitalOut(
        id=r.id, host_id=r.host_id, host_name=_names(db, {r.host_id}).get(r.host_id, ""), title=r.title,
        description=r.description, scheduled_at=r.scheduled_at, riwaya=r.riwaya, audience=r.audience,
        capacity=r.capacity, seats_taken=None if quiet else r.seats_taken, waiting=waiting,
        speak_policy=r.speak_policy, status=r.status, recitation_active=r.recitation_active,
        entries_closed=r.entries_closed, slow_mode_s=r.slow_mode_s,
        blocked_words=list(r.blocked_words or []) if staff else None,
        invite_code=r.invite_code if staff else None,
        lights=live_counters.lights(r.id) if on_air or r.status == RecitalStatus.ENDED else None,
        lit_by_me=on_air and live_counters.has_lit(r.id, p.id), my_seat=seat.state if seat else None,
        my_speak_status=speak, can_host=r.host_id == p.id, can_moderate=staff, started_at=r.started_at,
        ended_at=r.ended_at, simulated=r.provider in ("simulated", "pending"),
        broadcast=r.broadcast, keep_replay=r.keep_replay, replay_state=r.replay_state if staff else None,
        replay_clip_id=db.scalar(select(Clip.id).where(Clip.recital_id == r.id, Clip.status == ClipStatus.PUBLISHED)
                                 .limit(1)) if r.status == RecitalStatus.ENDED else None)


def _consent(c: ConsentIn | None) -> str:
    if c is None:
        raise conflict("consent_required", "Consent of the parent or guardian is required when a child speaks")
    if c.text_version != CONSENT_TEXT_VERSION:
        raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")
    return c.text_version


def _promote(db: Session, r: Recital) -> int:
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


def _free_place(db: Session, r: Recital, user_id: uuid.UUID) -> None:
    """Someone leaves (or is blocked): their place goes to the next in line. Their stage request ends."""
    seat = _seat(db, r, user_id)
    if seat is not None:
        was_seated = seat.state == SeatState.SEATED
        db.delete(seat)
        db.flush()
        if was_seated:
            r.seats_taken -= 1
            _promote(db, r)
    now = utcnow()
    for req in db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == user_id,
                                                     SpeakRequest.status.in_(OPEN_SPEAK))).all():
        req.status = SpeakStatus.DONE if req.status == SpeakStatus.ON_STAGE else SpeakStatus.CANCELLED
        req.decided_at = now


# ------------------------------------------------------------------ create, list, settings
@router.post("", response_model=RecitalOut, status_code=201)
def create_recital(data: RecitalIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    if db.scalar(select(func.count()).select_from(Recital).where(
            Recital.host_id == p.id, Recital.status.in_(OPEN))) >= MAX_OPEN_RECITALS:
        raise conflict("too_many_recitals", f"At most {MAX_OPEN_RECITALS} planned recitals at a time")
    if data.keep_replay and data.broadcast != RecitalBroadcast.ENCODER:
        raise conflict("replay_needs_encoder", "A replay can only be kept when sending from an encoder (OBS)")
    ratelimit.hit("recital_create", str(p.id), limit=10, window_s=3600)
    r = Recital(broadcast=data.broadcast, keep_replay=data.keep_replay, host_id=p.id, title=data.title.strip(), description=data.description.strip(),
                scheduled_at=data.scheduled_at, riwaya=data.riwaya, audience=data.audience, capacity=data.capacity,
                speak_policy=data.speak_policy, invite_code=_code() if data.audience == RecitalAudience.INVITE else None,
                blocked_words=[])
    db.add(r)
    db.flush()
    audit(db, p.id, "recital.created", "recital", r.id, capacity=r.capacity, audience=r.audience.value)
    db.commit()
    return _out(db, r, p)


@router.get("", response_model=list[RecitalOut])
def list_recitals(scope: str = Query(default="open", pattern="^(open|hosting|following)$"),
                  p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """On air first, then coming up, by time (never by audience). `hosting`: mine, `following`:
    hosted by people I follow."""
    q = select(Recital)
    if scope == "hosting":
        q = q.where(Recital.host_id == p.id, or_(Recital.status.in_(OPEN), Recital.ended_at > utcnow() - STALE_AFTER))
    else:
        q = q.where(Recital.status.in_(OPEN), or_(Recital.status == RecitalStatus.LIVE,
                                                  Recital.scheduled_at > utcnow() - STALE_AFTER))
        inside = select(RecitalSeat.recital_id).where(RecitalSeat.user_id == p.id)
        mods = select(RecitalModerator.recital_id).where(RecitalModerator.user_id == p.id)
        banned = select(RecitalBan.recital_id).where(RecitalBan.user_id == p.id)
        q = q.where(or_(Recital.audience != RecitalAudience.INVITE, Recital.id.in_(inside), Recital.id.in_(mods),
                        Recital.host_id == p.id), Recital.id.not_in(banned))
        if scope == "following":
            q = q.where(Recital.host_id.in_(select(Follow.creator_id).where(Follow.follower_id == p.id)))
    rows = db.scalars(q.order_by(Recital.status != RecitalStatus.LIVE, Recital.scheduled_at).limit(100)).all()
    return [_out(db, r, p) for r in rows]


@router.get("/{recital_id}", response_model=RecitalOut)
def get_recital(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _out(db, _load(db, recital_id, p), p)


@router.put("/{recital_id}/settings", response_model=RecitalOut)
def update_settings(recital_id: uuid.UUID, data: RecitalSettingsIn, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    """The host changes anything; moderators can close the entries, slow the chat and block words."""
    r = _mod(db, recital_id, p)
    host = r.host_id == p.id
    if not host and any(v is not None for v in (data.title, data.capacity, data.audience, data.speak_policy)):
        raise forbidden("Only the host changes the title, places, audience and who speaks")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if data.title is not None:
        r.title = data.title.strip()
    if data.capacity is not None:
        if data.capacity < r.seats_taken:
            raise conflict("capacity_below_seated",
                           f"{r.seats_taken} people are already inside: you cannot go below that")
        r.capacity = data.capacity
        _promote(db, r)
    if data.audience is not None:
        r.audience = data.audience
        if data.audience == RecitalAudience.INVITE and not r.invite_code:
            r.invite_code = _code()
    if data.speak_policy is not None:
        r.speak_policy = data.speak_policy
    if data.entries_closed is not None:
        r.entries_closed = data.entries_closed
    if data.slow_mode_s is not None:
        r.slow_mode_s = data.slow_mode_s
    if data.blocked_words is not None:
        r.blocked_words = sorted({w.strip().lower()[:40] for w in data.blocked_words if w.strip()})
    audit(db, p.id, "recital.settings", "recital", r.id,
          changed=sorted(k for k, v in data.model_dump().items() if v is not None))
    db.commit()
    return _out(db, r, p)


@router.post("/{recital_id}/invite-code", response_model=RecitalOut)
def new_invite_code(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """A new code stops the old one (people already inside stay)."""
    r = _host(db, recital_id, p)
    r.invite_code = _code()
    audit(db, p.id, "recital.invite_code_renewed", "recital", r.id)
    db.commit()
    return _out(db, r, p)


# ------------------------------------------------------------------ places
@router.post("/{recital_id}/join", response_model=RecitalOut)
def join(recital_id: uuid.UUID, data: RecitalJoinIn | None = None, p: Principal = Depends(current_principal),
         db: Session = Depends(get_db)):
    """Take a place, or a place in line when it is full."""
    _profile(db, p)
    q = select(Recital).where(Recital.id == recital_id).with_for_update()
    r = db.scalars(q).first()
    if r is None or _banned(db, r, p.id):
        raise not_found("recital")
    if _staff(db, r, p):  # the host and moderators never take a place
        return _out(db, r, p)
    if _seat(db, r, p.id) is not None:
        return _out(db, r, p)
    if r.audience == RecitalAudience.INVITE:
        code = ((data.invite_code if data else None) or "").strip().upper()
        if not code or not r.invite_code or not secrets.compare_digest(code, r.invite_code):
            raise not_found("recital")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if r.audience == RecitalAudience.FOLLOWERS and db.get(Follow, (p.id, r.host_id)) is None:
        raise conflict("followers_only", "Follow the host to join this recital")
    if r.entries_closed:
        raise conflict("entries_closed", "The host has closed the entries")
    ratelimit.hit("recital_join", str(p.id), limit=60, window_s=60)
    state = SeatState.SEATED if r.seats_taken < r.capacity else SeatState.WAITING
    if state == SeatState.SEATED:
        r.seats_taken += 1
    db.add(RecitalSeat(recital_id=r.id, user_id=p.id, state=state))
    db.commit()
    return _out(db, r, p)


@router.post("/join", response_model=RecitalOut)
def join_by_code(data: RecitalJoinIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Join an invite-only recital with its code alone."""
    code = (data.invite_code or "").strip().upper()
    rid = db.scalar(select(Recital.id).where(Recital.invite_code == code)) if code else None
    if rid is None:
        raise not_found("recital")
    return join(rid, RecitalJoinIn(invite_code=code), p, db)


@router.post("/{recital_id}/leave", status_code=204)
def leave(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    r = db.scalars(select(Recital).where(Recital.id == recital_id).with_for_update()).first()
    if r is None:
        raise not_found("recital")
    _free_place(db, r, p.id)
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ on air
@router.post("/{recital_id}/start", response_model=RecitalOut)
def start(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    r = _host(db, recital_id, p)
    if r.status != RecitalStatus.SCHEDULED:
        raise conflict("bad_status", f"Cannot start a {r.status.value} recital")
    if db.scalar(select(Recital.id).where(Recital.host_id == p.id, Recital.status == RecitalStatus.LIVE)):
        raise conflict("already_live", "You already have a recital on air")
    if get_settings().streaming_simulated:
        r.provider, r.provider_ref = "simulated", f"sim-{uuid.uuid4().hex[:12]}"
    else:
        db.rollback()  # no row lock held during the provider call
        try:
            ref = live_stream().create_live_input(f"NAFAR recital {r.id}", record=r.keep_replay)
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
        r = db.scalars(select(Recital).where(Recital.id == recital_id).with_for_update()).one()
        if r.status != RecitalStatus.SCHEDULED:
            try:
                live_stream().delete_live_input(ref)
            except StreamError:
                log.warning("orphan Cloudflare live input %s; delete it by hand", ref)
            raise conflict("bad_status", f"Cannot start a {r.status.value} recital")
        r.provider, r.provider_ref = "cloudflare", ref
    r.status, r.started_at = RecitalStatus.LIVE, utcnow()
    audit(db, p.id, "recital.started", "recital", r.id)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise conflict("already_live", "You already have a recital on air") from None
    return _out(db, r, p)


@router.post("/{recital_id}/end", response_model=RecitalOut)
def end(recital_id: uuid.UUID, data: ModerationNoteIn | None = None, p: Principal = Depends(current_principal),
        db: Session = Depends(get_db)):
    """The host ends (or cancels) the recital; a platform moderator can end any recital."""
    r = _load(db, recital_id, p, lock=True)
    host = r.host_id == p.id
    if not host and not _platform_mod(p):
        raise forbidden("Only the host ends the recital")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is already {r.status.value}")
    r.status = RecitalStatus.ENDED if r.status == RecitalStatus.LIVE else RecitalStatus.CANCELLED
    r.ended_at, r.recitation_active = utcnow(), False
    r.ended_by_moderator = not host
    if r.keep_replay and r.status == RecitalStatus.ENDED and r.provider == "cloudflare":
        r.replay_state = "waiting"  # the worker imports the recording for review
    db.execute(update(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.status.in_(OPEN_SPEAK))
               .values(status=SpeakStatus.DONE, decided_at=utcnow()))
    audit(db, p.id, "recital.ended", "recital", r.id, by_moderator=not host,
          reason=(data.reason if data else "").strip())
    db.commit()
    return _out(db, r, p)


@router.get("/{recital_id}/ingest", response_model=IngestOut)
def ingest(recital_id: uuid.UUID, request: Request, response: Response, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    """Where the host sends the recital: the WHIP address for the phone, or encoder settings.
    Host only, read from the provider each time (never stored), audited. Secret: like a password."""
    r = _host(db, recital_id, p)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "Start the recital first")
    if r.provider != "cloudflare":
        raise conflict("simulated", "This recital uses the simulated provider: there is nothing to send")
    if get_settings().streaming_simulated:
        raise DomainError(503, "stream_unavailable", "The live provider is switched off")
    ratelimit.hit("recital_ingest", client_ip(request), limit=20, window_s=60)
    ref, phone = r.provider_ref, r.broadcast == RecitalBroadcast.PHONE
    db.rollback()
    try:
        i = live_stream().ingest(ref)
    except StreamError:
        raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
    audit(db, p.id, "recital.ingest_viewed", "recital", recital_id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    if phone:
        return IngestOut(rtmps_url="", rtmps_key="", srt_url="", srt_stream_id="", srt_passphrase="",
                         webrtc_url=i.webrtc_url)
    return IngestOut(rtmps_url=i.rtmps_url, rtmps_key=i.rtmps_key, srt_url=i.srt_url,
                     srt_stream_id=i.srt_stream_id, srt_passphrase=i.srt_passphrase)


@router.put("/{recital_id}/recitation", response_model=RecitalOut)
def set_recitation(recital_id: uuid.UUID, data: RecitationIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """While someone recites: no counter, the chat waits, only the silent Light remains."""
    r = _mod(db, recital_id, p)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "The recital is not on air")
    r.recitation_active = data.active
    audit(db, p.id, "recital.recitation_started" if data.active else "recital.recitation_ended", "recital", r.id)
    db.commit()
    return _out(db, r, p)


@router.post("/{recital_id}/playback", response_model=PlaybackOut)
def playback(recital_id: uuid.UUID, request: Request, data: PlaybackIn | None = None,
             p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """A playback link for people with a place (not those waiting) and the staff."""
    r = _load(db, recital_id, p)
    if not _inside(db, r, p):
        raise conflict("no_place", "Take a place first (or wait for yours)")
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "This recital is not on air")
    renewal = parse_playback_renewal(data.renew, r.id) if data and data.renew else None
    if renewal is not None:
        ratelimit.hit("playback_renew", client_ip(request), limit=120, window_s=60)
        token, exp = playback_token(r.id, renewal[0], first_issued=renewal[1])
    else:
        ratelimit.hit("playback", client_ip(request), limit=30, window_s=60)
        token, exp = playback_token(r.id, uuid.uuid4())
    if r.provider == "cloudflare" and r.broadcast == RecitalBroadcast.PHONE:
        if get_settings().streaming_simulated:
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        url = live_stream().whep_url(r.provider_ref)
        return PlaybackOut(token=token, expires_at=exp, master_url=url, webrtc_url=url,
                           renditions=[RenditionOut(name="webrtc", kind="webrtc", kbps=0, url=url)], simulated=False)
    if r.provider == "cloudflare":
        if get_settings().streaming_simulated:
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        try:
            url = live_stream().signed_manifest(r.provider_ref, int(exp.timestamp()))
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
        return PlaybackOut(token=token, expires_at=exp, master_url=url,
                           renditions=[RenditionOut(name="auto", kind="video", kbps=0, url=url)], simulated=False)
    base = str(request.base_url).rstrip("/")
    renditions = [RenditionOut(name=n, kind="audio", kbps=k, url=f"{base}/sim-stream/{r.id}/{n}/live.m3u8?token={token}")
                  for n, k in AUDIO_RENDITIONS]
    return PlaybackOut(token=token, expires_at=exp, master_url=f"{base}/sim-stream/{r.id}/master.m3u8?token={token}",
                       renditions=renditions, simulated=True)


@router.post("/{recital_id}/heartbeat", status_code=204)
def heartbeat(recital_id: uuid.UUID, data: HeartbeatIn) -> Response:
    viewer = parse_playback_token(data.token, recital_id)
    if viewer is None:
        raise DomainError(401, "invalid_playback_token", "Playback token invalid or expired")
    live_counters.record_heartbeat(recital_id, viewer, None)
    return Response(status_code=204)


@router.post("/{recital_id}/light", response_model=LightOut)
def light(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """One silent Light per person, allowed during a recitation too."""
    r = _load(db, recital_id, p)
    if not _inside(db, r, p):
        raise conflict("no_place", "Take a place first")
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "Lights can be lit while the recital is on air")
    live_counters.light(r.id, p.id)
    return LightOut(lit=True, lights=live_counters.lights(r.id))


# ------------------------------------------------------------------ the stage
def _speakers_out(db: Session, rows: list[SpeakRequest]) -> list[SpeakerOut]:
    ids = {x.user_id for x in rows}
    profs = {pr.user_id: pr for pr in db.scalars(select(ConnectProfile).where(ConnectProfile.user_id.in_(ids))).all()} \
        if ids else {}
    return [SpeakerOut(id=x.id, user_id=x.user_id, display_name=profs[x.user_id].display_name if x.user_id in profs
                       else "", region=profs[x.user_id].region if x.user_id in profs else "", note=x.note,
                       for_minor=x.for_minor, camera_allowed=not x.for_minor, status=x.status, muted=x.muted,
                       created_at=x.created_at) for x in rows]


@router.post("/{recital_id}/speak", response_model=SpeakerOut, status_code=201)
def ask_to_speak(recital_id: uuid.UUID, data: SpeakIn, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """Ask the host for the stage (when the host takes requests)."""
    _profile(db, p)
    r = _load(db, recital_id, p, lock=True)
    seat = _seat(db, r, p.id)
    if seat is None or seat.state != SeatState.SEATED:
        raise conflict("no_place", "Take a place first")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if r.speak_policy != SpeakPolicy.REQUEST:
        raise conflict("requests_closed", "The host does not take requests to speak" if r.speak_policy ==
                       SpeakPolicy.NONE else "Only people the host invites speak")
    consent = _consent(data.consent) if data.for_minor else None
    ratelimit.hit("speak", str(p.id), limit=10, window_s=600)
    req = SpeakRequest(recital_id=r.id, user_id=p.id, note=data.note.strip(), for_minor=data.for_minor,
                       consent_text_version=consent, status=SpeakStatus.PENDING)
    db.add(req)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("already_asked", "You already have a request open") from None
    if consent:
        audit(db, p.id, "consent.granted", "speak_request", req.id, text_version=consent)
    db.commit()
    return _speakers_out(db, [req])[0]


@router.post("/{recital_id}/speak/accept", response_model=SpeakerOut)
def accept_invitation(recital_id: uuid.UUID, data: SpeakIn | None = None, p: Principal = Depends(current_principal),
                      db: Session = Depends(get_db)):
    """Accept the host's invitation to the stage. For a child: their parent or guardian, with consent."""
    r = _load(db, recital_id, p, lock=True)
    req = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                SpeakRequest.status == SpeakStatus.INVITED).with_for_update()).first()
    if req is None:
        raise not_found("invitation")
    if data and data.for_minor:
        req.for_minor, req.consent_text_version = True, _consent(data.consent)
        audit(db, p.id, "consent.granted", "speak_request", req.id, text_version=req.consent_text_version)
    _stage_room(db, r)
    req.status, req.decided_at = SpeakStatus.ON_STAGE, utcnow()
    db.commit()
    return _speakers_out(db, [req])[0]


@router.delete("/{recital_id}/speak", status_code=204)
def stop_speaking(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Withdraw my request, decline an invitation, or leave the stage."""
    r = _load(db, recital_id, p)
    for req in db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                     SpeakRequest.status.in_(OPEN_SPEAK)).with_for_update()).all():
        req.status = SpeakStatus.DONE if req.status == SpeakStatus.ON_STAGE else SpeakStatus.CANCELLED
        req.decided_at = utcnow()
    db.commit()
    return Response(status_code=204)


@router.get("/{recital_id}/speakers", response_model=list[SpeakerOut])
def speakers(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Staff: requests and invitations (oldest first) and the stage. Others: who is on stage."""
    r = _load(db, recital_id, p)
    shown = OPEN_SPEAK if _staff(db, r, p) else (SpeakStatus.ON_STAGE,)
    rows = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.status.in_(shown))
                      .order_by(SpeakRequest.created_at)).all()
    return _speakers_out(db, list(rows))


def _stage_room(db: Session, r: Recital) -> None:
    n = db.scalar(select(func.count()).select_from(SpeakRequest).where(
        SpeakRequest.recital_id == r.id, SpeakRequest.status == SpeakStatus.ON_STAGE)) or 0
    if n >= MAX_ON_STAGE:
        raise conflict("stage_full", f"At most {MAX_ON_STAGE} people on stage at once")


@router.put("/{recital_id}/speakers/{request_id}", response_model=SpeakerOut)
def decide_speaker(recital_id: uuid.UUID, request_id: uuid.UUID, data: SpeakActionIn,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Accept or refuse a request, mute or unmute, take someone off the stage."""
    r = _mod(db, recital_id, p)
    req = db.scalars(select(SpeakRequest).where(SpeakRequest.id == request_id, SpeakRequest.recital_id == r.id)
                     .with_for_update()).first()
    if req is None:
        raise not_found("speak_request")
    allowed = {"accept": (SpeakStatus.PENDING,), "refuse": (SpeakStatus.PENDING, SpeakStatus.INVITED),
               "mute": (SpeakStatus.ON_STAGE,), "unmute": (SpeakStatus.ON_STAGE,), "remove": (SpeakStatus.ON_STAGE,)}
    if req.status not in allowed[data.action]:
        raise conflict("bad_status", f"Cannot {data.action} a {req.status.value} request")
    if data.action == "accept":
        _stage_room(db, r)
        req.status = SpeakStatus.ON_STAGE
    elif data.action == "refuse":
        req.status = SpeakStatus.REFUSED
    elif data.action == "remove":
        req.status = SpeakStatus.DONE
    else:
        req.muted = data.action == "mute"
    req.decided_by, req.decided_at = p.id, utcnow()
    audit(db, p.id, f"speak.{data.action}", "speak_request", req.id, recital_id=r.id)
    db.commit()
    return _speakers_out(db, [req])[0]


@router.post("/{recital_id}/speakers/invite", response_model=SpeakerOut, status_code=201)
def invite_speaker(recital_id: uuid.UUID, data: InviteSpeakerIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """Invite someone who has a place to come on stage; they accept or decline."""
    r = _mod(db, recital_id, p)
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    seat = _seat(db, r, data.user_id)
    if seat is None or seat.state != SeatState.SEATED:
        raise conflict("no_place", "This person has no place in the recital")
    req = SpeakRequest(recital_id=r.id, user_id=data.user_id, note=data.note.strip(), status=SpeakStatus.INVITED,
                       decided_by=p.id)
    db.add(req)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("already_asked", "This person already has a request or invitation open") from None
    audit(db, p.id, "speak.invited", "speak_request", req.id, recital_id=r.id)
    db.commit()
    return _speakers_out(db, [req])[0]


# ------------------------------------------------------------------ chat
@router.get("/{recital_id}/chat", response_model=ChatPageOut)
def chat(recital_id: uuid.UUID, after: datetime | None = None, p: Principal = Depends(current_principal),
         db: Session = Depends(get_db)):
    """The latest messages (poll with `after`)."""
    r = _load(db, recital_id, p)
    if not _inside(db, r, p):
        raise conflict("no_place", "Take a place first")
    q = select(RecitalMessage).where(RecitalMessage.recital_id == r.id, RecitalMessage.removed_by.is_(None))
    if after:
        q = q.where(RecitalMessage.created_at > after)
    rows = list(reversed(db.scalars(q.order_by(RecitalMessage.created_at.desc()).limit(50)).all()))
    names = _names(db, {m.user_id for m in rows})
    staff = _staff(db, r, p)
    return ChatPageOut(paused=r.recitation_active, slow_mode_s=r.slow_mode_s, messages=[
        ChatOut(id=m.id, user_id=m.user_id, display_name=names.get(m.user_id, ""), body=m.body, created_at=m.created_at,
                is_host=m.user_id == r.host_id, can_delete=staff or m.user_id == p.id) for m in rows])


@router.post("/{recital_id}/chat", response_model=ChatOut, status_code=201)
def post_chat(recital_id: uuid.UUID, data: ChatIn, p: Principal = Depends(current_principal),
              db: Session = Depends(get_db)):
    prof = _profile(db, p)
    r = _load(db, recital_id, p)
    if not _inside(db, r, p):
        raise conflict("no_place", "Take a place first")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if r.recitation_active:
        raise conflict("chat_paused", "The chat waits during the recitation: light your Light instead")
    staff = _staff(db, r, p)
    body = data.body.strip()
    if not staff:
        low = body.lower()
        if any(w in low for w in (r.blocked_words or [])):
            raise DomainError(422, "blocked_word", "This message contains a word the host has blocked")
        if r.slow_mode_s:
            last = db.scalar(select(func.max(RecitalMessage.created_at)).where(
                RecitalMessage.recital_id == r.id, RecitalMessage.user_id == p.id))
            if last is not None and last > utcnow() - timedelta(seconds=r.slow_mode_s):
                raise DomainError(429, "slow_mode", f"One message every {r.slow_mode_s} seconds")
    ratelimit.hit("recital_chat", str(p.id), limit=20, window_s=60)
    m = RecitalMessage(recital_id=r.id, user_id=p.id, body=body)
    db.add(m)
    db.commit()
    return ChatOut(id=m.id, user_id=p.id, display_name=prof.display_name, body=m.body, created_at=m.created_at,
                   is_host=p.id == r.host_id, can_delete=True)


@router.delete("/{recital_id}/chat/{message_id}", status_code=204)
def delete_chat(recital_id: uuid.UUID, message_id: uuid.UUID, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    r = _load(db, recital_id, p)
    m = db.get(RecitalMessage, message_id)
    if m is None or m.recital_id != r.id or m.removed_by is not None:
        raise not_found("message")
    if m.user_id != p.id and not _staff(db, r, p):
        raise forbidden("Only the author, the host or a moderator removes a message")
    m.removed_by = p.id
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ people: audience, blocks, moderators
@router.get("/{recital_id}/audience", response_model=list[AudienceMemberOut])
def audience(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Who is inside and who waits (staff only), in order of arrival."""
    r = _load(db, recital_id, p)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators see the audience")
    seats = db.scalars(select(RecitalSeat).where(RecitalSeat.recital_id == r.id)
                       .order_by(RecitalSeat.state, RecitalSeat.joined_at).limit(1000)).all()
    profs = {pr.user_id: pr for pr in db.scalars(select(ConnectProfile).where(
        ConnectProfile.user_id.in_({s.user_id for s in seats}))).all()} if seats else {}
    mods = set(db.scalars(select(RecitalModerator.user_id).where(RecitalModerator.recital_id == r.id)).all())
    return [AudienceMemberOut(user_id=s.user_id, display_name=profs[s.user_id].display_name if s.user_id in profs
                              else "", region=profs[s.user_id].region if s.user_id in profs else "", seat=s.state,
                              is_moderator=s.user_id in mods, joined_at=s.joined_at) for s in seats]


@router.post("/{recital_id}/bans", response_model=BanOut, status_code=201)
def ban(recital_id: uuid.UUID, data: RecitalUserIn, p: Principal = Depends(current_principal),
        db: Session = Depends(get_db)):
    """Block someone from this recital: they lose their place (it goes to the next in line)."""
    r = _mod(db, recital_id, p)
    if data.user_id in (r.host_id, p.id):
        raise conflict("cannot_ban", "The host cannot be blocked from their own recital")
    if _is_mod(db, r, data.user_id) and r.host_id != p.id:
        raise forbidden("Only the host blocks a moderator")
    if db.get(RecitalBan, (r.id, data.user_id)) is None:
        db.add(RecitalBan(recital_id=r.id, user_id=data.user_id, banned_by=p.id, reason=data.reason.strip()))
    db.execute(delete(RecitalModerator).where(RecitalModerator.recital_id == r.id,
                                              RecitalModerator.user_id == data.user_id))
    _free_place(db, r, data.user_id)
    audit(db, p.id, "recital.banned", "recital", r.id, user_id=data.user_id)
    db.commit()
    ban_row = db.get(RecitalBan, (r.id, data.user_id))
    return BanOut(user_id=data.user_id, display_name=_names(db, {data.user_id}).get(data.user_id, ""),
                  reason=ban_row.reason, created_at=ban_row.created_at)


@router.get("/{recital_id}/bans", response_model=list[BanOut])
def bans(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    r = _load(db, recital_id, p)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators see blocks")
    rows = db.scalars(select(RecitalBan).where(RecitalBan.recital_id == r.id).order_by(RecitalBan.created_at)).all()
    names = _names(db, {b.user_id for b in rows})
    return [BanOut(user_id=b.user_id, display_name=names.get(b.user_id, ""), reason=b.reason, created_at=b.created_at)
            for b in rows]


@router.delete("/{recital_id}/bans/{user_id}", status_code=204)
def unban(recital_id: uuid.UUID, user_id: uuid.UUID, p: Principal = Depends(current_principal),
          db: Session = Depends(get_db)):
    r = _mod(db, recital_id, p)
    db.execute(delete(RecitalBan).where(RecitalBan.recital_id == r.id, RecitalBan.user_id == user_id))
    audit(db, p.id, "recital.unbanned", "recital", r.id, user_id=user_id)
    db.commit()
    return Response(status_code=204)


@router.post("/{recital_id}/moderators", response_model=list[AudienceMemberOut], status_code=201)
def add_moderator(recital_id: uuid.UUID, data: RecitalUserIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    """The host names a moderator among the people inside (they keep their place)."""
    r = _host(db, recital_id, p)
    if data.user_id == p.id:
        raise conflict("already_host", "You are the host")
    seat = _seat(db, r, data.user_id)
    if seat is None:
        raise conflict("no_place", "Name a moderator among the people inside")
    if db.get(ConnectProfile, data.user_id) is None:
        raise not_found("user")
    if db.get(RecitalModerator, (r.id, data.user_id)) is None:
        db.add(RecitalModerator(recital_id=r.id, user_id=data.user_id, added_by=p.id))
        audit(db, p.id, "recital.moderator_added", "recital", r.id, user_id=data.user_id)
    db.commit()
    return audience(recital_id, p, db)


@router.delete("/{recital_id}/moderators/{user_id}", status_code=204)
def remove_moderator(recital_id: uuid.UUID, user_id: uuid.UUID, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    r = _host(db, recital_id, p)
    db.execute(delete(RecitalModerator).where(RecitalModerator.recital_id == r.id, RecitalModerator.user_id == user_id))
    audit(db, p.id, "recital.moderator_removed", "recital", r.id, user_id=user_id)
    db.commit()
    return Response(status_code=204)
