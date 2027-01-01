"""Nafar Watch: live recitals hosted by the community, like a calm Twitch.

Rules
- Watching a live and sending lights asks for nothing but an account. Hosting, writing in the chat and
  coming on stage need the community profile (a name, 18 or older, rules accepted: one tap in the app).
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
- Main stage: the host can name a co-host (who runs the régie with them but never ends the recital),
  invite as a Surprise someone who is live right now in a public room or another public recital (they
  accept or decline; a child through their parent with consent, sound only), and mark strong moments.
  Marked moments are cut from the replay into their own videos, reviewed by a person before the feed.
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
from app.api.connect import banned_from_community as _community_banned
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    OPEN_SPEAK,
    Clip,
    ClipStatus,
    ConnectProfile,
    ConnectStatus,
    Follow,
    HighlightState,
    NotificationKind,
    Recital,
    RecitalAudience,
    RecitalBan,
    RecitalBroadcast,
    RecitalGuest,
    RecitalHighlight,
    RecitalMessage,
    RecitalModerator,
    RecitalSeat,
    RecitalStatus,
    Reminder,
    Room,
    RoomLive,
    RoomLiveStatus,
    RoomStatus,
    SeatState,
    SpeakPolicy,
    SpeakRequest,
    SpeakStatus,
    User,
    utcnow,
)
from app.providers.stream import PROVIDER, StreamError, viewer_tag
from app.providers.stream import stream as live_stream
from app.rbac import P
from app.schemas import (
    AudienceMemberOut,
    BanOut,
    ChatIn,
    ChatOut,
    ChatPageOut,
    CohostIn,
    ConsentIn,
    GuestIngestOut,
    HeartbeatIn,
    HighlightIn,
    HighlightOut,
    IngestOut,
    InvitationOut,
    InvitePeopleIn,
    InviteSpeakerIn,
    LightIn,
    LiveMediaIn,
    ModerationNoteIn,
    PersonOut,
    PlaybackIn,
    PlaybackOut,
    RecitalGuestsOut,
    RecitalIn,
    RecitalJoinIn,
    RecitalLightOut,
    RecitalOut,
    RecitalSettingsIn,
    RecitalUserIn,
    RecitationIn,
    RenditionOut,
    SpeakActionIn,
    SpeakerOut,
    SpeakIn,
    SurpriseCandidateOut,
    SurpriseIn,
)
from app.security import parse_playback_renewal, parse_playback_token, playback_token
from app.services.blocks import blocked_between, hidden
from app.services.live import cut_viewer, disconnect, free_place, promote
from app.services.notify import fanout, notify

router = APIRouter(prefix="/recitals", tags=["recitals"])
log = logging.getLogger("nafar.recitals")

MAX_OPEN_RECITALS = 3  # scheduled or live, per host
MAX_ON_STAGE = 8
STALE_AFTER = timedelta(hours=12)  # a scheduled recital never started leaves the listings
OPEN = (RecitalStatus.SCHEDULED, RecitalStatus.LIVE)
CONTEST_NOTE = "Invitation au concours en direct"  # marks the stage invitations sent by a contest
MAX_GUESTS = 5  # people a host invites by name, per recital


# ------------------------------------------------------------------ helpers
def _code() -> str:
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(10))


def _platform_mod(p: Principal) -> bool:
    return p.can(P.CONNECT_MODERATE)


def _is_mod(db: Session, r: Recital, user_id: uuid.UUID) -> bool:
    return db.get(RecitalModerator, (r.id, user_id)) is not None


def _is_cohost(r: Recital, user_id: uuid.UUID) -> bool:
    return r.cohost_accepted and r.cohost_id == user_id


def _staff(db: Session, r: Recital, p: Principal) -> bool:
    return r.host_id == p.id or _is_cohost(r, p.id) or _is_mod(db, r, p.id) or _platform_mod(p)


def _open_speak(db: Session, r: Recital, user_id: uuid.UUID, statuses=OPEN_SPEAK) -> bool:
    return db.scalar(select(SpeakRequest.id).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == user_id,
                                                   SpeakRequest.status.in_(statuses)).limit(1)) is not None


def _seat(db: Session, r: Recital, user_id: uuid.UUID) -> RecitalSeat | None:
    return db.get(RecitalSeat, (r.id, user_id))


def _guest(db: Session, r: Recital, user_id: uuid.UUID) -> bool:
    return db.get(RecitalGuest, (r.id, user_id)) is not None


def _banned(db: Session, r: Recital, user_id: uuid.UUID) -> bool:
    return db.get(RecitalBan, (r.id, user_id)) is not None or blocked_between(db, r.host_id, user_id)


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
    if r.audience == RecitalAudience.INVITE and _seat(db, r, p.id) is None and r.cohost_id != p.id \
            and not _open_speak(db, r, p.id) and not _guest(db, r, p.id):
        raise not_found("recital")  # a Surprise guest, an invited co-host or a guest by name can open it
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
    """Seated (not waiting), on stage (a Surprise guest has no place), or staff."""
    seat = _seat(db, r, p.id)
    return (seat is not None and seat.state == SeatState.SEATED) or _staff(db, r, p) \
        or _open_speak(db, r, p.id, (SpeakStatus.ON_STAGE,))


def _out(db: Session, r: Recital, p: Principal) -> RecitalOut:
    staff = _staff(db, r, p)
    seat = _seat(db, r, p.id)
    mine = db.scalars(select(SpeakRequest).where(
        SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id, SpeakRequest.status.in_(OPEN_SPEAK))).first()
    speak = mine.status if mine else None
    waiting = db.scalar(select(func.count()).select_from(RecitalSeat).where(
        RecitalSeat.recital_id == r.id, RecitalSeat.state == SeatState.WAITING)) if staff else None
    on_air = r.status == RecitalStatus.LIVE
    host_mic, host_camera = live_counters.media(r.id) if on_air else (True, True)
    quiet = r.recitation_active and not staff  # no counter during a recitation
    show_cohost = r.cohost_id is not None and (r.cohost_accepted or r.host_id == p.id or r.cohost_id == p.id)
    return RecitalOut(
        id=r.id, host_id=r.host_id, host_name=_names(db, {r.host_id}).get(r.host_id, ""), title=r.title,
        description=r.description, scheduled_at=r.scheduled_at, riwaya=r.riwaya, audience=r.audience,
        capacity=r.capacity, seats_taken=None if quiet else r.seats_taken, waiting=waiting,
        speak_policy=r.speak_policy, status=r.status, recitation_active=r.recitation_active,
        entries_closed=r.entries_closed, slow_mode_s=r.slow_mode_s,
        blocked_words=list(r.blocked_words or []) if staff else None,
        invite_code=r.invite_code if staff else None,
        lights=live_counters.lights(r.id) if on_air or r.status == RecitalStatus.ENDED else None,
        lit_by_me=on_air and live_counters.has_lit(r.id, p.id),
        sparkles=live_counters.sparkles(r.id) if on_air else None,
        online=live_counters.online(r.id) if on_air and not quiet else None,
        host_mic=host_mic, host_camera=host_camera, my_seat=seat.state if seat else None,
        my_speak_status=speak, can_host=r.host_id == p.id, can_moderate=staff,
        can_end=r.host_id == p.id or _platform_mod(p), ended_by_moderator=r.ended_by_moderator, started_at=r.started_at,
        ended_at=r.ended_at, simulated=r.provider in ("simulated", "pending"),
        broadcast=r.broadcast, keep_replay=r.keep_replay, replay_state=r.replay_state if staff else None,
        replay_clip_id=db.scalar(select(Clip.id).where(Clip.recital_id == r.id, Clip.kind == "replay",
                                                      Clip.status == ClipStatus.PUBLISHED)
                                 .limit(1)) if r.status == RecitalStatus.ENDED else None,
        cohost_id=r.cohost_id if show_cohost else None,
        cohost_name=_names(db, {r.cohost_id}).get(r.cohost_id, "") if show_cohost else "",
        cohost_accepted=r.cohost_accepted, is_cohost=_is_cohost(r, p.id),
        cohost_invited_me=r.cohost_id == p.id and not r.cohost_accepted and r.status in OPEN,
        contest_invite=mine is not None and speak == SpeakStatus.INVITED and mine.note == CONTEST_NOTE,
        my_invite_note=mine.note if mine and speak == SpeakStatus.INVITED else "",
        my_surprise_from=mine.surprise_from if mine else "")


def _short_name(full_name: str) -> str:
    """Someone who only watches has no community name: the first name and an initial are enough."""
    parts = full_name.split()
    if not parts or not any(c.isalpha() for c in parts[0]):  # never a phone number
        return ""
    return parts[0][:40] + (f" {parts[-1][0].upper()}." if len(parts) > 1 and parts[-1][0].isalpha() else "")


def _people(db: Session, ids: set[uuid.UUID]) -> dict[uuid.UUID, tuple[str, str, bool]]:
    """Name, region, and whether they have a community profile."""
    if not ids:
        return {}
    out = {u: (_short_name(n), "", False)
           for u, n in db.execute(select(User.id, User.full_name).where(User.id.in_(ids))).all()}
    for pr in db.scalars(select(ConnectProfile).where(ConnectProfile.user_id.in_(ids))).all():
        out[pr.user_id] = (pr.display_name, pr.region, True)
    return out


def _invited(db: Session, r: Recital, user_id: uuid.UUID, kind: str, ref: str) -> None:
    notify(db, user_id, NotificationKind.INVITATION, ref, {
        "recital_id": str(r.id), "title": r.title, "host_name": _names(db, {r.host_id}).get(r.host_id, ""),
        "invitation": kind})


def _consent(c: ConsentIn | None) -> str:
    if c is None:
        raise conflict("consent_required", "Consent of the parent or guardian is required when a child speaks")
    if c.text_version != CONSENT_TEXT_VERSION:
        raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")
    return c.text_version


# ------------------------------------------------------------------ create, list, settings
@router.post("", response_model=RecitalOut, status_code=201)
def create_recital(data: RecitalIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    if db.scalar(select(func.count()).select_from(Recital).where(
            Recital.host_id == p.id, Recital.status.in_(OPEN))) >= MAX_OPEN_RECITALS:
        raise conflict("too_many_recitals", f"At most {MAX_OPEN_RECITALS} planned recitals at a time")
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
        q = q.where(or_(Recital.host_id == p.id, Recital.cohost_id == p.id), or_(Recital.status.in_(OPEN), Recital.ended_at > utcnow() - STALE_AFTER))
    else:
        q = q.where(Recital.status.in_(OPEN), or_(Recital.status == RecitalStatus.LIVE,
                                                  Recital.scheduled_at > utcnow() - STALE_AFTER))
        inside = select(RecitalSeat.recital_id).where(RecitalSeat.user_id == p.id)
        mods = select(RecitalModerator.recital_id).where(RecitalModerator.user_id == p.id)
        guests = select(RecitalGuest.recital_id).where(RecitalGuest.user_id == p.id)
        banned = select(RecitalBan.recital_id).where(RecitalBan.user_id == p.id)
        q = q.where(or_(Recital.audience != RecitalAudience.INVITE, Recital.id.in_(inside), Recital.id.in_(mods),
                        Recital.id.in_(guests), Recital.host_id == p.id, Recital.cohost_id == p.id),
                    Recital.id.not_in(banned), Recital.host_id.not_in(hidden(p.id)))
        if scope == "following":
            q = q.where(Recital.host_id.in_(select(Follow.creator_id).where(Follow.follower_id == p.id)))
    rows = db.scalars(q.order_by(Recital.status != RecitalStatus.LIVE, Recital.scheduled_at).limit(100)).all()
    return [_out(db, r, p) for r in rows]


@router.get("/invitations", response_model=list[InvitationOut])
def my_invitations(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Invitations waiting for my answer: to the stage (a Surprise or not) and to co-host."""
    out: list[InvitationOut] = []
    reqs = db.execute(select(SpeakRequest, Recital).join(Recital, Recital.id == SpeakRequest.recital_id).where(
        SpeakRequest.user_id == p.id, SpeakRequest.status == SpeakStatus.INVITED,
        Recital.status.in_(OPEN))).all()
    hosts = _names(db, {r.host_id for _, r in reqs})
    for req, r in reqs:
        out.append(InvitationOut(kind="surprise" if req.surprise_from
                                 else "contest" if req.note == CONTEST_NOTE else "stage", recital_id=r.id,
                                 recital_title=r.title, host_name=hosts.get(r.host_id, ""), status=r.status,
                                 note=req.note, surprise_from=req.surprise_from, created_at=req.created_at))
    co = db.scalars(select(Recital).where(Recital.cohost_id == p.id, Recital.cohost_accepted.is_(False),
                                          Recital.status.in_(OPEN))).all()
    hosts = _names(db, {r.host_id for r in co})
    for r in co:
        out.append(InvitationOut(kind="cohost", recital_id=r.id, recital_title=r.title,
                                 host_name=hosts.get(r.host_id, ""), status=r.status, note="", surprise_from="",
                                 created_at=r.created_at))
    out.sort(key=lambda i: i.created_at, reverse=True)
    return out


@router.get("/{recital_id}", response_model=RecitalOut)
def get_recital(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The app asks every few seconds: that is also how the host knows who is there right now."""
    r = _load(db, recital_id, p)
    if r.status in OPEN and r.host_id != p.id and _inside(db, r, p):
        live_counters.seen(r.id, p.id)
    return _out(db, r, p)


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
        promote(db, r)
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
def _guests_out(db: Session, r: Recital) -> RecitalGuestsOut:
    rows = db.execute(select(RecitalGuest.user_id, ConnectProfile.display_name, ConnectProfile.region)
                      .join(ConnectProfile, ConnectProfile.user_id == RecitalGuest.user_id)
                      .where(RecitalGuest.recital_id == r.id).order_by(RecitalGuest.created_at)).all()
    guests = [PersonOut(user_id=u, display_name=n, region=reg or "") for u, n, reg in rows]
    return RecitalGuestsOut(guests=guests, limit=MAX_GUESTS, left=max(0, MAX_GUESTS - len(guests)))


@router.get("/{recital_id}/guests", response_model=RecitalGuestsOut)
def list_guests(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The host and co-host see whom they invited by name."""
    r = _load(db, recital_id, p)
    if r.host_id != p.id and not _is_cohost(r, p.id):
        raise forbidden("Only the host sees the guests")
    return _guests_out(db, r)


@router.post("/{recital_id}/guests", response_model=RecitalGuestsOut)
def invite_guests(recital_id: uuid.UUID, data: InvitePeopleIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    """Invite people by name (at most five per recital): each one is told in the app and takes a place
    without the code. Someone blocked from the recital cannot be invited."""
    _profile(db, p)
    r = _load(db, recital_id, p, lock=True)
    if r.host_id != p.id and not _is_cohost(r, p.id):
        raise forbidden("Only the host invites guests")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    ratelimit.hit("recital_guests", str(p.id), limit=30, window_s=3600)
    have = set(db.scalars(select(RecitalGuest.user_id).where(RecitalGuest.recital_id == r.id)).all())
    wanted = [u for u in dict.fromkeys(data.user_ids) if u not in have and u not in (r.host_id, r.cohost_id)]
    if len(have) + len(wanted) > MAX_GUESTS:
        raise conflict("too_many_guests", f"At most {MAX_GUESTS} guests by name per recital")
    active = set(db.scalars(select(ConnectProfile.user_id).where(
        ConnectProfile.user_id.in_(wanted), ConnectProfile.status == ConnectStatus.ACTIVE)).all()) if wanted else set()
    for u in wanted:
        if u not in active or _banned(db, r, u):
            raise not_found("member")
    for u in wanted:
        db.add(RecitalGuest(recital_id=r.id, user_id=u, invited_by=p.id))
        _invited(db, r, u, "guest", f"guest:{r.id}")
    if wanted:
        audit(db, p.id, "recital.guests_invited", "recital", r.id, count=len(wanted))
    db.commit()
    return _guests_out(db, r)


@router.post("/{recital_id}/join", response_model=RecitalOut)
def join(recital_id: uuid.UUID, data: RecitalJoinIn | None = None, p: Principal = Depends(current_principal),
         db: Session = Depends(get_db)):
    """Take a place, or a place in line when it is full. No community profile needed to watch."""
    if _community_banned(db, p):
        raise DomainError(403, "connect_banned", "Your access to the community is suspended")
    q = select(Recital).where(Recital.id == recital_id).with_for_update()
    r = db.scalars(q).first()
    if r is None or _banned(db, r, p.id):
        raise not_found("recital")
    if _staff(db, r, p):  # the host and moderators never take a place
        return _out(db, r, p)
    if _seat(db, r, p.id) is not None:
        return _out(db, r, p)
    if r.audience == RecitalAudience.INVITE and not _guest(db, r, p.id):
        code = ((data.invite_code if data else None) or "").strip().upper()
        if not code or not r.invite_code or not secrets.compare_digest(code, r.invite_code):
            raise not_found("recital")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if r.audience == RecitalAudience.FOLLOWERS and db.get(Follow, (p.id, r.host_id)) is None \
            and not _guest(db, r, p.id):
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
    stage = free_place(db, r, p.id)
    db.commit()
    live_counters.gone(r.id, p.id)
    for ref in stage:
        disconnect(r.provider, ref)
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
                log.warning("could not stop live path %s", ref)
            raise conflict("bad_status", f"Cannot start a {r.status.value} recital")
        r.provider, r.provider_ref = PROVIDER, ref
    r.status, r.started_at = RecitalStatus.LIVE, utcnow()
    audit(db, p.id, "recital.started", "recital", r.id)
    if r.audience != RecitalAudience.INVITE:  # an invite-only recital is never announced
        fanout(db, r.host_id, NotificationKind.LIVE_FOLLOWED, f"recital:{r.id}",
               {"recital_id": str(r.id), "title": r.title, "host_name": _names(db, {r.host_id}).get(r.host_id, "")})
    db.execute(update(Reminder).where(Reminder.target_kind == "recital", Reminder.target_id == r.id,
                                      Reminder.sent_at.is_(None)).values(remind_at=utcnow()))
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
    if r.keep_replay and r.status == RecitalStatus.ENDED and r.provider == PROVIDER:
        r.replay_state = "waiting"  # the worker imports the recording for review
    guests = list(db.scalars(select(SpeakRequest.media_ref).where(
        SpeakRequest.recital_id == r.id, SpeakRequest.status == SpeakStatus.ON_STAGE,
        SpeakRequest.media_ref.is_not(None))).all())
    db.execute(update(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.status.in_(OPEN_SPEAK))
               .values(status=SpeakStatus.DONE, decided_at=utcnow()))
    audit(db, p.id, "recital.ended", "recital", r.id, by_moderator=not host,
          reason=(data.reason if data else "").strip())
    db.commit()
    disconnect(r.provider, r.provider_ref)
    for ref in guests:
        disconnect(r.provider, ref)
    return _out(db, r, p)


@router.get("/{recital_id}/ingest", response_model=IngestOut)
def ingest(recital_id: uuid.UUID, request: Request, response: Response, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    """Where the host sends the recital: the WHIP address for the phone, or encoder settings.
    Host only, read from the provider each time (never stored), audited. Secret: like a password."""
    r = _host(db, recital_id, p)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "Start the recital first")
    if r.provider != PROVIDER:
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
    if r.provider == PROVIDER and r.broadcast == RecitalBroadcast.PHONE:
        if get_settings().streaming_simulated:
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        url = live_stream().whep_url(r.provider_ref, int(exp.timestamp()), viewer_tag(r.id, p.id))
        return PlaybackOut(token=token, expires_at=exp, master_url=url, webrtc_url=url,
                           renditions=[RenditionOut(name="webrtc", kind="webrtc", kbps=0, url=url)], simulated=False)
    if r.provider == PROVIDER:
        if get_settings().streaming_simulated:
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        try:
            url = live_stream().signed_manifest(r.provider_ref, int(exp.timestamp()), viewer_tag(r.id, p.id))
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


@router.post("/{recital_id}/light", response_model=RecitalLightOut)
def light(recital_id: uuid.UUID, data: LightIn | None = None, p: Principal = Depends(current_principal),
          db: Session = Depends(get_db)):
    """One silent Light per person, allowed during a recitation too. Each tap also makes lights
    twinkle over the picture for everyone (the app gathers taps and sends them about once a second)."""
    r = _load(db, recital_id, p)
    if not _inside(db, r, p):
        raise conflict("no_place", "Take a place first")
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "Lights can be lit while the recital is on air")
    ratelimit.hit("sparkle", str(p.id), limit=90, window_s=60)
    live_counters.light(r.id, p.id)
    total = live_counters.sparkle(r.id, (data or LightIn()).taps)
    return RecitalLightOut(lit=True, lights=live_counters.lights(r.id), sparkles=total)


# ------------------------------------------------------------------ the stage
GUEST_LINK_S = 6 * 3600


def _guest_whep(r: Recital | None, x: SpeakRequest, me: uuid.UUID | None) -> str | None:
    """Where to watch and hear a guest on stage: for people inside a recital on air only."""
    if r is None or x.status != SpeakStatus.ON_STAGE or not x.media_ref or r.status != RecitalStatus.LIVE \
            or r.provider != PROVIDER or get_settings().streaming_simulated:
        return None
    return live_stream().whep_url(x.media_ref, int(utcnow().timestamp()) + GUEST_LINK_S,
                                  viewer_tag(r.id, me) if me else "")


def _speakers_out(db: Session, rows: list[SpeakRequest], watch: Recital | None = None,
                  me: uuid.UUID | None = None) -> list[SpeakerOut]:
    """`watch`: the recital, when the caller may watch the stage (inside or staff); `me`: the caller."""
    ids = {x.user_id for x in rows}
    profs = {pr.user_id: pr for pr in db.scalars(select(ConnectProfile).where(ConnectProfile.user_id.in_(ids))).all()} \
        if ids else {}
    on = {x.id: live_counters.media(x.id) for x in rows if x.status == SpeakStatus.ON_STAGE}
    return [SpeakerOut(mic_on=on.get(x.id, (True, True))[0], camera_on=on.get(x.id, (True, True))[1], id=x.id, user_id=x.user_id, display_name=profs[x.user_id].display_name if x.user_id in profs
                       else "", region=profs[x.user_id].region if x.user_id in profs else "", note=x.note,
                       for_minor=x.for_minor, camera_allowed=not x.for_minor, status=x.status, muted=x.muted,
                       created_at=x.created_at, surprise_from=x.surprise_from, whep_url=_guest_whep(watch, x, me),
                       is_me=me is not None and x.user_id == me)
            for x in rows]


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
    _profile(db, p)
    r = _load(db, recital_id, p, lock=True)
    req = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                SpeakRequest.status == SpeakStatus.INVITED).with_for_update()).first()
    if req is None:
        raise not_found("invitation")
    if data and data.for_minor:
        if req.note == CONTEST_NOTE:
            raise conflict("contest_adults_only", "Contests are for adults only")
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
    gone = []
    for req in db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                     SpeakRequest.status.in_(OPEN_SPEAK)).with_for_update()).all():
        if req.status == SpeakStatus.ON_STAGE and req.media_ref:
            gone.append(req.media_ref)
        req.status = SpeakStatus.DONE if req.status == SpeakStatus.ON_STAGE else SpeakStatus.CANCELLED
        req.decided_at = utcnow()
    db.commit()
    for ref in gone:
        disconnect(PROVIDER, ref)
    return Response(status_code=204)


@router.get("/{recital_id}/speakers", response_model=list[SpeakerOut])
def speakers(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Staff: requests and invitations (oldest first) and the stage. Others: who is on stage."""
    r = _load(db, recital_id, p)
    shown = OPEN_SPEAK if _staff(db, r, p) else (SpeakStatus.ON_STAGE,)
    rows = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.status.in_(shown))
                      .order_by(SpeakRequest.created_at)).all()
    watch = r if _staff(db, r, p) or _inside(db, r, p) else None
    return _speakers_out(db, list(rows), watch, p.id)


@router.post("/{recital_id}/speak/ingest", response_model=GuestIngestOut)
def guest_ingest(recital_id: uuid.UUID, response: Response, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """A guest on stage: where to send my camera and microphone from this phone (a secret, never
    cached). A child is heard with the camera off: the app sends sound only."""
    r = _load(db, recital_id, p, lock=True)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "This recital is not on air")
    if r.provider != PROVIDER or get_settings().streaming_simulated:
        raise DomainError(503, "stream_unavailable", "The live provider is switched off")
    req = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                SpeakRequest.status == SpeakStatus.ON_STAGE).with_for_update()).first()
    if req is None:
        raise conflict("not_on_stage", "You are not on stage")
    if not req.media_ref:
        req.media_ref = live_stream().create_live_input(f"NAFAR guest {req.id}", record=False)
    audit(db, p.id, "speak.ingest_viewed", "speak_request", req.id, recital_id=r.id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return GuestIngestOut(webrtc_url=live_stream().ingest(req.media_ref).webrtc_url, camera_allowed=not req.for_minor)


@router.put("/{recital_id}/media", status_code=204)
def set_media(recital_id: uuid.UUID, data: LiveMediaIn, p: Principal = Depends(current_principal),
              db: Session = Depends(get_db)) -> Response:
    """The host or a guest on stage turned their microphone or camera on or off (told to everyone)."""
    r = _load(db, recital_id, p)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "This recital is not on air")
    if r.host_id == p.id:
        ref, camera = r.id, data.camera
    else:
        req = db.scalars(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == p.id,
                                                    SpeakRequest.status == SpeakStatus.ON_STAGE)).first()
        if req is None:
            raise conflict("not_on_stage", "You are not on stage")
        ref, camera = req.id, data.camera and not req.for_minor
    ratelimit.hit("live_media", str(p.id), limit=60, window_s=60)
    live_counters.set_media(ref, data.mic, camera)
    return Response(status_code=204)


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
    if data.action == "remove":
        disconnect(PROVIDER, req.media_ref)  # off the stage: their phone is cut off
    return _speakers_out(db, [req], r, p.id)[0]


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
    _invited(db, r, data.user_id, "stage", f"stage:{req.id}")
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
    if not _staff(db, r, p):  # who moderates sees everything
        q = q.where(RecitalMessage.user_id.not_in(hidden(p.id)))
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
    people = _people(db, {s.user_id for s in seats})
    mods = set(db.scalars(select(RecitalModerator.user_id).where(RecitalModerator.recital_id == r.id)).all())
    now = live_counters.here(r.id) if r.status in OPEN else set()
    out = []
    for s in seats:
        name, region, profile = people.get(s.user_id, ("", "", False))
        out.append(AudienceMemberOut(user_id=s.user_id, display_name=name, region=region, seat=s.state,
                                     is_moderator=s.user_id in mods, joined_at=s.joined_at, online=s.user_id in now,
                                     has_profile=profile))
    return out


@router.post("/{recital_id}/bans", response_model=BanOut, status_code=201)
def ban(recital_id: uuid.UUID, data: RecitalUserIn, p: Principal = Depends(current_principal),
        db: Session = Depends(get_db)):
    """Take someone out of this recital: they lose their place (it goes to the next in line), stop
    seeing and hearing it at once, leave the stage, and cannot come back unless they are let in again."""
    r = _mod(db, recital_id, p)
    if data.user_id in (r.host_id, p.id):
        raise conflict("cannot_ban", "The host cannot be blocked from their own recital")
    if (_is_mod(db, r, data.user_id) or r.cohost_id == data.user_id) and r.host_id != p.id \
            and not _platform_mod(p):
        raise forbidden("Only the host blocks a moderator or the co-host")
    if r.cohost_id == data.user_id:
        r.cohost_id, r.cohost_accepted = None, False
    if db.get(RecitalBan, (r.id, data.user_id)) is None:
        db.add(RecitalBan(recital_id=r.id, user_id=data.user_id, banned_by=p.id, reason=data.reason.strip()))
    db.execute(delete(RecitalModerator).where(RecitalModerator.recital_id == r.id,
                                              RecitalModerator.user_id == data.user_id))
    stage = free_place(db, r, data.user_id)
    audit(db, p.id, "recital.banned", "recital", r.id, user_id=data.user_id)
    db.commit()
    live_counters.gone(r.id, data.user_id)
    cut_viewer(r.provider, r.id, data.user_id)
    for ref in stage:
        disconnect(r.provider, ref)
    ban_row = db.get(RecitalBan, (r.id, data.user_id))
    return BanOut(user_id=data.user_id, display_name=_people(db, {data.user_id}).get(data.user_id, ("",))[0],
                  reason=ban_row.reason, created_at=ban_row.created_at)


@router.get("/{recital_id}/bans", response_model=list[BanOut])
def bans(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    r = _load(db, recital_id, p)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators see blocks")
    rows = db.scalars(select(RecitalBan).where(RecitalBan.recital_id == r.id).order_by(RecitalBan.created_at)).all()
    people = _people(db, {b.user_id for b in rows})
    return [BanOut(user_id=b.user_id, display_name=people.get(b.user_id, ("",))[0], reason=b.reason, created_at=b.created_at)
            for b in rows]


@router.delete("/{recital_id}/bans/{user_id}", status_code=204)
def unban(recital_id: uuid.UUID, user_id: uuid.UUID, p: Principal = Depends(current_principal),
          db: Session = Depends(get_db)):
    r = _mod(db, recital_id, p)
    db.execute(delete(RecitalBan).where(RecitalBan.recital_id == r.id, RecitalBan.user_id == user_id))
    audit(db, p.id, "recital.unbanned", "recital", r.id, user_id=user_id)
    db.commit()
    live_counters.uncut(viewer_tag(r.id, user_id))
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
        raise conflict("no_profile", "This person has not accepted the community rules yet")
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


# ------------------------------------------------------------------ co-host
@router.put("/{recital_id}/cohost", response_model=RecitalOut)
def invite_cohost(recital_id: uuid.UUID, data: CohostIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    """The host asks someone with a community profile to co-host; they accept or decline."""
    r = _host(db, recital_id, p)
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    if data.user_id == r.host_id:
        raise conflict("cohost_is_host", "You already host this recital")
    if db.get(ConnectProfile, data.user_id) is None or _banned(db, r, data.user_id):
        raise not_found("user")
    r.cohost_id, r.cohost_accepted = data.user_id, False
    audit(db, p.id, "recital.cohost_invited", "recital", r.id, user_id=str(data.user_id))
    _invited(db, r, data.user_id, "cohost", f"cohost:{r.id}:{int(utcnow().timestamp())}")
    db.commit()
    return _out(db, r, p)


@router.post("/{recital_id}/cohost/accept", response_model=RecitalOut)
def accept_cohost(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    r = _load(db, recital_id, p, lock=True)
    if r.cohost_id != p.id or r.cohost_accepted:
        raise not_found("invitation")
    if r.status not in OPEN:
        raise conflict("bad_status", f"The recital is {r.status.value}")
    r.cohost_accepted = True
    audit(db, p.id, "recital.cohost_accepted", "recital", r.id)
    db.commit()
    return _out(db, r, p)


@router.delete("/{recital_id}/cohost", status_code=204)
def remove_cohost(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The host withdraws the co-host, or the co-host (invited or not) steps down."""
    r = _load(db, recital_id, p, lock=True)
    if r.host_id != p.id and r.cohost_id != p.id:
        raise forbidden("Only the host or the co-host does this")
    if r.cohost_id is not None:
        audit(db, p.id, "recital.cohost_removed", "recital", r.id, user_id=str(r.cohost_id))
        r.cohost_id, r.cohost_accepted = None, False
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ Surprise
def _candidates(db: Session, r: Recital) -> list[SurpriseCandidateOut]:
    """People live right now in a public room, or hosting or on stage in another public recital.
    Never ordered by audience: by name."""
    rows: dict[uuid.UUID, tuple[str, str]] = {}
    for host_id, name in db.execute(select(RoomLive.host_id, Room.name).join(Room, Room.id == RoomLive.room_id).where(
            RoomLive.status == RoomLiveStatus.LIVE, Room.is_private.is_(False),
            Room.status == RoomStatus.ACTIVE)).all():
        rows.setdefault(host_id, ("room", name))
    others = select(Recital.id).where(Recital.status == RecitalStatus.LIVE, Recital.id != r.id,
                                      Recital.audience == RecitalAudience.PUBLIC)
    for host_id, title in db.execute(select(Recital.host_id, Recital.title).where(Recital.id.in_(others))).all():
        rows.setdefault(host_id, ("recital", title))
    for user_id, title in db.execute(select(SpeakRequest.user_id, Recital.title).join(
            Recital, Recital.id == SpeakRequest.recital_id).where(
            SpeakRequest.recital_id.in_(others), SpeakRequest.status == SpeakStatus.ON_STAGE)).all():
        rows.setdefault(user_id, ("recital", title))
    banned = set(db.scalars(select(RecitalBan.user_id).where(RecitalBan.recital_id == r.id)).all())
    for uid in [r.host_id, r.cohost_id, *banned]:
        rows.pop(uid, None)
    if not rows:
        return []
    profs = {pr.user_id: pr for pr in db.scalars(select(ConnectProfile).where(
        ConnectProfile.user_id.in_(rows.keys()))).all()}
    out = [SurpriseCandidateOut(user_id=uid, display_name=profs[uid].display_name, region=profs[uid].region,
                                where=where, kind=kind) for uid, (kind, where) in rows.items() if uid in profs]
    return sorted(out, key=lambda c: c.display_name.lower())


@router.get("/{recital_id}/surprise/candidates", response_model=list[SurpriseCandidateOut])
def surprise_candidates(recital_id: uuid.UUID, p: Principal = Depends(current_principal),
                        db: Session = Depends(get_db)):
    r = _load(db, recital_id, p)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators do this")
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "The recital is not on air")
    return _candidates(db, r)


@router.post("/{recital_id}/surprise", response_model=SpeakerOut, status_code=201)
def surprise(recital_id: uuid.UUID, data: SurpriseIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    """Invite on stage someone live elsewhere right now. Nothing happens until they accept."""
    r = _mod(db, recital_id, p)
    if r.status != RecitalStatus.LIVE:
        raise conflict("not_live", "The recital is not on air")
    found = next((c for c in _candidates(db, r) if c.user_id == data.user_id), None)
    if found is None:
        raise conflict("not_live_elsewhere", "This person is not live in a public room or recital right now")
    ratelimit.hit("surprise", str(r.id), limit=10, window_s=600)
    req = SpeakRequest(recital_id=r.id, user_id=data.user_id, note=data.note.strip(), status=SpeakStatus.INVITED,
                       decided_by=p.id, surprise_from=found.where[:200])
    db.add(req)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("already_asked", "This person already has a request or invitation open") from None
    audit(db, p.id, "speak.surprise", "speak_request", req.id, recital_id=r.id)
    _invited(db, r, data.user_id, "surprise", f"stage:{req.id}")
    db.commit()
    return _speakers_out(db, [req])[0]


# ------------------------------------------------------------------ highlights
def _highlight_out(h: RecitalHighlight) -> HighlightOut:
    return HighlightOut(id=h.id, title=h.title, at_s=h.at_s, duration_s=h.duration_s, state=h.state.value,
                        clip_id=h.clip_id, created_at=h.created_at)


MAX_HIGHLIGHTS = 30


@router.post("/{recital_id}/highlights", response_model=HighlightOut, status_code=201)
def mark_highlight(recital_id: uuid.UUID, data: HighlightIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """Mark a strong moment that just happened. Cut later from the replay, reviewed before the feed."""
    r = _mod(db, recital_id, p)
    if r.status != RecitalStatus.LIVE or r.started_at is None:
        raise conflict("not_live", "The recital is not on air")
    n = db.scalar(select(func.count()).select_from(RecitalHighlight).where(RecitalHighlight.recital_id == r.id)) or 0
    if n >= MAX_HIGHLIGHTS:
        raise conflict("too_many_highlights", f"At most {MAX_HIGHLIGHTS} moments per recital")
    elapsed = int((utcnow() - r.started_at).total_seconds())
    h = RecitalHighlight(recital_id=r.id, title=data.title.strip(), at_s=max(0, elapsed - data.back_s),
                         duration_s=data.duration_s, marked_by=p.id,
                         state=HighlightState.MARKED if r.keep_replay else HighlightState.SKIPPED)
    db.add(h)
    audit(db, p.id, "recital.highlight_marked", "recital", r.id)
    db.commit()
    return _highlight_out(h)


@router.get("/{recital_id}/highlights", response_model=list[HighlightOut])
def highlights(recital_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    r = _load(db, recital_id, p)
    if not _staff(db, r, p):
        raise forbidden("Only the host and the moderators do this")
    rows = db.scalars(select(RecitalHighlight).where(RecitalHighlight.recital_id == r.id)
                      .order_by(RecitalHighlight.at_s)).all()
    return [_highlight_out(h) for h in rows]


@router.delete("/{recital_id}/highlights/{highlight_id}", status_code=204)
def delete_highlight(recital_id: uuid.UUID, highlight_id: uuid.UUID, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    r = _mod(db, recital_id, p)
    h = db.get(RecitalHighlight, highlight_id)
    if h is None or h.recital_id != r.id:
        raise not_found("highlight")
    if h.state == HighlightState.CUT:
        raise conflict("highlight_cut", "Already cut into a video: remove the video instead")
    db.delete(h)
    db.commit()
    return Response(status_code=204)
