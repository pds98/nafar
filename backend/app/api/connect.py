"""Nafar Connect: the international community. Family, community and regional rooms, posts, lives
hosted by members, reports and moderation.

Rules
- Adults only: a person joins Connect by declaring they are 18 or older and accepting the community
  rules (versioned). A child never has a community account.
- A child may appear in a live only when the host is their parent or guardian and accepts the consent
  text (versioned) for that live. Outside a family room a platform moderator approves the live first.
  A live where a child appears is only visible to the room's members, never in public listings.
- Room lives are never recorded (no replay): the provider input is deleted once the live ends.
- No ranking anywhere: rooms are listed by name, lives by time, members by name. Likes and viewer
  counts exist only outside recitation; during a recitation only the silent Light remains.
- Members see each other's display name and region, never a phone number. A report never tells the
  room's moderators who reported.
- Room moderators (owner, moderators) act inside their room. Platform moderators (`connect:moderate`,
  scoped by region for regional coordinators) review reports, approve lives with children, suspend
  rooms and ban accounts from the community.
"""

import logging
import secrets
import uuid
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, Query, Request, Response
from sqlalchemy import delete, func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app import live_counters, ratelimit
from app.api.auth import client_ip
from app.api.deps import Principal, current_principal
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    ConnectProfile,
    ConnectStatus,
    MemberRole,
    NotificationKind,
    PostLike,
    PostStatus,
    Report,
    ReportReason,
    ReportStatus,
    ReportTarget,
    Room,
    RoomBan,
    RoomKind,
    RoomLive,
    RoomLiveLike,
    RoomLiveStatus,
    RoomMember,
    RoomPost,
    RoomStatus,
    utcnow,
)
from app.providers.stream import PROVIDER, StreamError
from app.providers.stream import stream as live_stream
from app.rbac import P, Target, roles_with
from app.schemas import (
    ConnectBanIn,
    ConnectProfileIn,
    ConnectProfileOut,
    HeartbeatIn,
    IngestOut,
    InvitedOut,
    InvitePeopleIn,
    JoinIn,
    LightOut,
    LikeOut,
    MemberRoleIn,
    ModerationNoteIn,
    PlaybackIn,
    PlaybackOut,
    PostIn,
    PostOut,
    RecitationIn,
    RenditionOut,
    ReportIn,
    ReportOut,
    ReportReviewIn,
    RoomIn,
    RoomLiveIn,
    RoomLiveOut,
    RoomLiveReviewIn,
    RoomMemberOut,
    RoomOut,
    RoomStatusIn,
    RoomUpdateIn,
)
from app.security import parse_playback_renewal, parse_playback_token, playback_token
from app.services.blocks import blocked_between, hidden
from app.services.live import disconnect
from app.services.notify import notify

router = APIRouter(prefix="/connect", tags=["connect"])
log = logging.getLogger("nafar.connect")

# Versions of the texts shown in the app. Bump with the text.
RULES_VERSION = "2026-12-rules"
CONSENT_TEXT_VERSION = "2026-12-connect"

MAX_OWNED_ROOMS = 10
MAX_MEMBERS = {RoomKind.FAMILY: 60, RoomKind.COMMUNITY: 5000, RoomKind.REGIONAL: 100_000}
AUTO_HIDE_REPORTS = 3  # distinct open reports that hide a post until a moderator looks at it
PAGE = 50
INVITE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O, 1/I: read aloud on the phone
LIVE_STALE_AFTER = timedelta(hours=12)  # a scheduled live never started is dropped from listings

AUDIO_RENDITIONS = (("audio_48", 48), ("audio_96", 96), ("audio_160", 160))
MODS = (MemberRole.OWNER, MemberRole.MODERATOR)


# ------------------------------------------------------------------ helpers
def _new_code() -> str:
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(10))


def _profile(db: Session, p: Principal) -> ConnectProfile:
    """The person's community profile; acting in Connect needs one, and an active one."""
    prof = db.get(ConnectProfile, p.id)
    if prof is None:
        raise DomainError(403, "connect_profile_required", "Join the community first (profile and rules)")
    if prof.status == ConnectStatus.BANNED:
        raise DomainError(403, "connect_banned", "Your access to the community is suspended")
    if prof.rules_version != RULES_VERSION:
        raise DomainError(403, "rules_outdated", f"Please read and accept community rules version {RULES_VERSION}")
    return prof


def banned_from_community(db: Session, p: Principal) -> bool:
    prof = db.get(ConnectProfile, p.id)
    return prof is not None and prof.status == ConnectStatus.BANNED


def _target(room: Room) -> Target:
    return Target(region=room.region)


def _platform_mod(p: Principal | None, room: Room) -> bool:
    return p is not None and p.can(P.CONNECT_MODERATE, _target(room))


def _role(db: Session, room_id: uuid.UUID, user_id: uuid.UUID) -> MemberRole | None:
    return db.scalar(select(RoomMember.role).where(RoomMember.room_id == room_id, RoomMember.user_id == user_id))


def _load_room(db: Session, room_id: uuid.UUID, lock: bool = False) -> Room:
    q = select(Room).where(Room.id == room_id)
    room = db.scalars(q.with_for_update() if lock else q).first()
    if room is None:
        raise not_found("room")
    return room


def _visible_room(db: Session, room_id: uuid.UUID, p: Principal, lock: bool = False) -> tuple[Room, MemberRole | None]:
    """A private, suspended or archived room only exists for its members and platform moderators."""
    room = _load_room(db, room_id, lock=lock)
    role = _role(db, room.id, p.id)
    if role is None and not _platform_mod(p, room):
        if room.is_private or room.status != RoomStatus.ACTIVE:
            raise not_found("room")
    return room, role


def _writable(room: Room) -> None:
    if room.status == RoomStatus.SUSPENDED:
        raise conflict("room_suspended", "This room is suspended by the moderators")
    if room.status == RoomStatus.ARCHIVED:
        raise conflict("room_archived", "This room is archived")


def _room_mod(db: Session, room_id: uuid.UUID, p: Principal, lock: bool = False) -> tuple[Room, MemberRole | None]:
    """Owner or moderator of the room, or platform moderator."""
    room, role = _visible_room(db, room_id, p, lock=lock)
    if role not in MODS and not _platform_mod(p, room):
        raise forbidden("Only the room's moderators can do this")
    return room, role


def _member_counts(db: Session, ids: list[uuid.UUID]) -> dict[uuid.UUID, int]:
    if not ids:
        return {}
    return dict(db.execute(select(RoomMember.room_id, func.count()).where(RoomMember.room_id.in_(ids))
                           .group_by(RoomMember.room_id)).all())


def _rooms_out(db: Session, rooms: list[Room], p: Principal) -> list[RoomOut]:
    ids = [r.id for r in rooms]
    counts = _member_counts(db, ids)
    roles = dict(db.execute(select(RoomMember.room_id, RoomMember.role).where(
        RoomMember.room_id.in_(ids), RoomMember.user_id == p.id)).all()) if ids else {}
    unseen = set(db.scalars(hidden(p.id)).all()) if ids else set()
    live = {rid for rid, host in db.execute(select(RoomLive.room_id, RoomLive.host_id).where(
        RoomLive.room_id.in_(ids), RoomLive.status == RoomLiveStatus.LIVE)).all()
        if host not in unseen or roles.get(rid) in MODS} if ids else set()
    out = []
    for r in rooms:
        role = roles.get(r.id)
        show_code = role in MODS or (r.kind == RoomKind.FAMILY and role is not None)  # family shares its code
        out.append(RoomOut(id=r.id, kind=r.kind, name=r.name, description=r.description, language=r.language,
                           region=r.region, country=r.country, is_private=r.is_private,
                           members_can_host=r.members_can_host, status=r.status, status_reason=r.status_reason,
                           member_count=counts.get(r.id, 0), live_now=r.id in live, my_role=role,
                           invite_code=r.invite_code if show_code else None, created_at=r.created_at))
    return out


def _room_out(db: Session, room: Room, p: Principal) -> RoomOut:
    return _rooms_out(db, [room], p)[0]


def _names(db: Session, ids: set[uuid.UUID]) -> dict[uuid.UUID, str]:
    if not ids:
        return {}
    return dict(db.execute(select(ConnectProfile.user_id, ConnectProfile.display_name)
                           .where(ConnectProfile.user_id.in_(ids))).all())


# ------------------------------------------------------------------ profile
@router.get("/profile", response_model=ConnectProfileOut)
def my_profile(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    prof = db.get(ConnectProfile, p.id)
    if prof is None:
        raise not_found("connect_profile")
    return prof


@router.put("/profile", response_model=ConnectProfileOut)
def set_profile(data: ConnectProfileIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Join the community, or update the profile. Needs the 18+ declaration and the current rules."""
    if not data.adult:
        raise conflict("adult_only", "The community is for adults; a parent or guardian takes part for a child")
    if data.rules_version != RULES_VERSION:
        raise conflict("rules_outdated", f"Please read and accept community rules version {RULES_VERSION}")
    prof = db.scalars(select(ConnectProfile).where(ConnectProfile.user_id == p.id).with_for_update()).first()
    if prof is not None and prof.status == ConnectStatus.BANNED:
        raise DomainError(403, "connect_banned", "Your access to the community is suspended")
    if prof is None:
        prof = ConnectProfile(user_id=p.id, adult_confirmed_at=utcnow(), status=ConnectStatus.ACTIVE)
        db.add(prof)
        audit(db, p.id, "connect.joined", "connect_profile", p.id, rules_version=data.rules_version)
    elif prof.rules_version != data.rules_version:
        audit(db, p.id, "connect.rules_accepted", "connect_profile", p.id, rules_version=data.rules_version)
    prof.display_name, prof.region, prof.country = data.display_name.strip(), data.region.strip(), data.country
    prof.rules_version = data.rules_version
    db.commit()
    return prof


# ------------------------------------------------------------------ rooms
@router.post("/rooms", response_model=RoomOut, status_code=201)
def create_room(data: RoomIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Family rooms are private (invite code). Regional rooms are public and opened by a regional
    coordinator of that region, or a platform admin. Community rooms are open to every member."""
    _profile(db, p)
    ratelimit.hit("room_create", str(p.id), limit=5, window_s=86_400)
    region = data.region.strip() if data.region else None
    if data.kind == RoomKind.REGIONAL:
        if not region:
            raise DomainError(422, "region_required", "A regional room needs its region")
        p.require(P.REGIONAL_ROOM_CREATE, Target(region=region))
        private = False
    elif data.kind == RoomKind.FAMILY:
        private = True
    else:
        private = data.is_private
    owned = db.scalar(select(func.count()).select_from(RoomMember).join(Room, Room.id == RoomMember.room_id).where(
        RoomMember.user_id == p.id, RoomMember.role == MemberRole.OWNER, Room.status != RoomStatus.ARCHIVED))
    if data.kind != RoomKind.REGIONAL and owned >= MAX_OWNED_ROOMS:
        raise conflict("too_many_rooms", f"At most {MAX_OWNED_ROOMS} rooms per person")
    room = Room(kind=data.kind, name=data.name.strip(), description=data.description.strip(), language=data.language,
                region=region, country=data.country, is_private=private,
                invite_code=_new_code() if private else None, members_can_host=data.members_can_host,
                created_by=p.id)
    db.add(room)
    db.flush()
    db.add(RoomMember(room_id=room.id, user_id=p.id, role=MemberRole.OWNER))
    audit(db, p.id, "room.created", "room", room.id, kind=data.kind.value, region=region)
    db.commit()
    return _room_out(db, room, p)


@router.get("/rooms", response_model=list[RoomOut])
def discover_rooms(kind: RoomKind | None = None, region: str | None = Query(None, max_length=100),
                   language: str | None = Query(None, max_length=8), q: str | None = Query(None, max_length=60),
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Public, active rooms, by name (never by size or activity)."""
    stmt = select(Room).where(Room.is_private.is_(False), Room.status == RoomStatus.ACTIVE)
    if kind is not None:
        stmt = stmt.where(Room.kind == kind)
    if region:
        stmt = stmt.where(func.lower(Room.region) == region.strip().lower())
    if language:
        stmt = stmt.where(Room.language == language)
    if q:
        stmt = stmt.where(Room.name.ilike(f"%{q.strip().replace('%', '').replace('_', '')}%"))
    rooms = db.scalars(stmt.order_by(func.lower(Room.name), Room.id).limit(200)).all()
    return _rooms_out(db, list(rooms), p)


@router.get("/rooms/mine", response_model=list[RoomOut])
def my_rooms(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rooms = db.scalars(select(Room).join(RoomMember, RoomMember.room_id == Room.id).where(
        RoomMember.user_id == p.id, Room.status != RoomStatus.ARCHIVED).order_by(func.lower(Room.name))).all()
    return _rooms_out(db, list(rooms), p)


@router.get("/rooms/{room_id}", response_model=RoomOut)
def get_room(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    room, _ = _visible_room(db, room_id, p)
    return _room_out(db, room, p)


@router.put("/rooms/{room_id}", response_model=RoomOut)
def update_room(room_id: uuid.UUID, data: RoomUpdateIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    room, role = _room_mod(db, room_id, p, lock=True)
    if role not in MODS:
        raise forbidden("Only the room's moderators edit it")
    _writable(room)
    room.name, room.description, room.language = data.name.strip(), data.description.strip(), data.language
    room.members_can_host = data.members_can_host
    audit(db, p.id, "room.updated", "room", room.id)
    db.commit()
    return _room_out(db, room, p)


@router.post("/rooms/{room_id}/archive", response_model=RoomOut)
def archive_room(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    room, role = _visible_room(db, room_id, p, lock=True)
    if role != MemberRole.OWNER:
        raise forbidden("Only the owner archives the room")
    _writable(room)
    if db.scalar(select(RoomLive.id).where(RoomLive.room_id == room.id, RoomLive.status == RoomLiveStatus.LIVE)):
        raise conflict("live_on_air", "End the live first")
    room.status = RoomStatus.ARCHIVED
    audit(db, p.id, "room.archived", "room", room.id)
    db.commit()
    return _room_out(db, room, p)


@router.post("/rooms/{room_id}/invite-code", response_model=RoomOut)
def new_invite_code(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """A new code for a private room; the old one stops working (a code was shared too widely)."""
    room, role = _room_mod(db, room_id, p, lock=True)
    if role not in MODS:
        raise forbidden("Only the room's moderators change the code")
    if not room.is_private:
        raise conflict("public_room", "A public room has no invite code")
    room.invite_code = _new_code()
    audit(db, p.id, "room.invite_code_changed", "room", room.id)
    db.commit()
    return _room_out(db, room, p)


def _join(db: Session, room: Room, p: Principal) -> RoomOut:
    _writable(room)
    if db.scalar(select(RoomBan.user_id).where(RoomBan.room_id == room.id, RoomBan.user_id == p.id)):
        raise forbidden("The moderators of this room removed you")
    if _role(db, room.id, p.id) is not None:
        return _room_out(db, room, p)
    if _member_counts(db, [room.id]).get(room.id, 0) >= MAX_MEMBERS[room.kind]:
        raise conflict("room_full", "This room is full")
    db.add(RoomMember(room_id=room.id, user_id=p.id, role=MemberRole.MEMBER))
    audit(db, p.id, "room.joined", "room", room.id)
    db.commit()
    return _room_out(db, room, p)


@router.post("/rooms/{room_id}/join", response_model=RoomOut)
def join_room(room_id: uuid.UUID, data: JoinIn | None = None, p: Principal = Depends(current_principal),
              db: Session = Depends(get_db)):
    _profile(db, p)
    room = _load_room(db, room_id, lock=True)  # serialises joins: the member limit holds
    if room.is_private:
        code = (data.invite_code if data else None) or ""
        if not room.invite_code or not secrets.compare_digest(code.strip().upper(), room.invite_code):
            raise not_found("room")
    elif room.status != RoomStatus.ACTIVE:
        raise not_found("room")
    return _join(db, room, p)


@router.post("/join", response_model=RoomOut)
def join_by_code(data: JoinIn, request: Request, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """Join a private room with the code a member shared (family rooms)."""
    _profile(db, p)
    ratelimit.hit("room_code", str(p.id), limit=10, window_s=600)  # codes cannot be guessed by trying
    ratelimit.hit("room_code_ip", client_ip(request), limit=30, window_s=600)
    code = (data.invite_code or "").strip().upper()
    room = db.scalars(select(Room).where(Room.invite_code == code).with_for_update()).first() if code else None
    if room is None:
        raise not_found("room")
    return _join(db, room, p)


@router.post("/rooms/{room_id}/invite", response_model=InvitedOut)
def invite_people(room_id: uuid.UUID, data: InvitePeopleIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    """Invite members by name: each one is told in the app and joins in one touch. In a private room
    only those who may share the code invite (moderators; every member of a family room)."""
    _profile(db, p)
    room, role = _visible_room(db, room_id, p)
    _writable(room)
    if role is None or (room.is_private and room.kind != RoomKind.FAMILY and role not in MODS):
        raise forbidden("Only the room's members who share its code invite")
    ratelimit.hit("room_invite", str(p.id), limit=60, window_s=3600)
    already = set(db.scalars(select(RoomMember.user_id).where(RoomMember.room_id == room.id)).all())
    wanted = [u for u in dict.fromkeys(data.user_ids) if u not in already]
    active = set(db.scalars(select(ConnectProfile.user_id).where(
        ConnectProfile.user_id.in_(wanted), ConnectProfile.status == ConnectStatus.ACTIVE)).all()) if wanted else set()
    banned = set(db.scalars(select(RoomBan.user_id).where(RoomBan.room_id == room.id,
                                                          RoomBan.user_id.in_(wanted))).all()) if wanted else set()
    by = _names(db, {p.id}).get(p.id, "")
    sent = 0
    for u in wanted:
        if u not in active or u in banned:
            continue
        notify(db, u, NotificationKind.INVITATION, f"room:{room.id}", {
            "invitation": "room", "room_id": str(room.id), "title": room.name, "host_name": by,
            "invite_code": room.invite_code or ""})
        sent += 1
    if sent:
        audit(db, p.id, "room.people_invited", "room", room.id, count=sent)
    db.commit()
    return InvitedOut(invited=sent)


@router.post("/rooms/{room_id}/leave", status_code=204)
def leave_room(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    room = _load_room(db, room_id)
    role = _role(db, room.id, p.id)
    if role is None:
        raise not_found("room")
    if role == MemberRole.OWNER:
        raise conflict("owner_cannot_leave", "The owner archives the room instead")
    db.execute(delete(RoomMember).where(RoomMember.room_id == room.id, RoomMember.user_id == p.id))
    audit(db, p.id, "room.left", "room", room.id)
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ members
@router.get("/rooms/{room_id}/members", response_model=list[RoomMemberOut])
def list_members(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Members only. By name: moderators first, then everyone else."""
    room, role = _visible_room(db, room_id, p)
    if role is None and not _platform_mod(p, room):
        raise forbidden("Members only")
    rows = db.execute(select(RoomMember, ConnectProfile).join(
        ConnectProfile, ConnectProfile.user_id == RoomMember.user_id).where(RoomMember.room_id == room.id)
        .order_by(RoomMember.role != MemberRole.OWNER, RoomMember.role != MemberRole.MODERATOR,
                  func.lower(ConnectProfile.display_name)).limit(1000)).all()
    return [RoomMemberOut(user_id=m.user_id, display_name=prof.display_name, region=prof.region, role=m.role,
                          joined_at=m.joined_at) for m, prof in rows]


@router.put("/rooms/{room_id}/members/{user_id}/role", response_model=RoomMemberOut)
def set_member_role(room_id: uuid.UUID, user_id: uuid.UUID, data: MemberRoleIn,
                    p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    room, role = _visible_room(db, room_id, p, lock=True)
    if role != MemberRole.OWNER:
        raise forbidden("Only the owner names moderators")
    _writable(room)
    m = db.scalars(select(RoomMember).where(RoomMember.room_id == room.id, RoomMember.user_id == user_id)
                   .with_for_update()).first()
    if m is None or m.role == MemberRole.OWNER:
        raise not_found("member")
    m.role = MemberRole(data.role)
    audit(db, p.id, "room.member_role", "room", room.id, user_id=user_id, role=data.role)
    db.commit()
    prof = db.get(ConnectProfile, user_id)
    return RoomMemberOut(user_id=user_id, display_name=prof.display_name if prof else "", region=prof.region if prof else "",
                         role=m.role, joined_at=m.joined_at)


def _remove_member(db: Session, room: Room, user_id: uuid.UUID, actor: Principal, actor_role: MemberRole | None,
                   reason: str) -> None:
    m = db.scalars(select(RoomMember).where(RoomMember.room_id == room.id, RoomMember.user_id == user_id)
                   .with_for_update()).first()
    if m is None:
        raise not_found("member")
    if m.role == MemberRole.OWNER:
        raise forbidden("The owner cannot be removed; a platform moderator suspends the room instead")
    if m.role == MemberRole.MODERATOR and actor_role != MemberRole.OWNER and not _platform_mod(actor, room):
        raise forbidden("Only the owner removes a moderator")
    if user_id == actor.id:
        raise forbidden("Leave the room instead")
    db.delete(m)
    if db.get(RoomBan, (room.id, user_id)) is None:
        db.add(RoomBan(room_id=room.id, user_id=user_id, banned_by=actor.id, reason=reason))
    for live in db.scalars(select(RoomLive).where(RoomLive.room_id == room.id, RoomLive.host_id == user_id,
                                                  RoomLive.status.in_(_OPEN_LIVE)).with_for_update()):
        _close_live(live, moderator=True)
    audit(db, actor.id, "room.member_removed", "room", room.id, user_id=user_id)


@router.post("/rooms/{room_id}/members/{user_id}/remove", status_code=204)
def remove_member(room_id: uuid.UUID, user_id: uuid.UUID, data: ModerationNoteIn | None = None,
                  p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Remove someone from the room; they cannot come back, even with the invite code."""
    room, role = _room_mod(db, room_id, p, lock=True)
    _remove_member(db, room, user_id, p, role, (data.reason if data else "").strip())
    db.commit()
    return Response(status_code=204)


@router.delete("/rooms/{room_id}/bans/{user_id}", status_code=204)
def lift_ban(room_id: uuid.UUID, user_id: uuid.UUID, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    room, _ = _room_mod(db, room_id, p)
    db.execute(delete(RoomBan).where(RoomBan.room_id == room.id, RoomBan.user_id == user_id))
    audit(db, p.id, "room.ban_lifted", "room", room.id, user_id=user_id)
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ posts
def _posts_out(db: Session, posts: list[RoomPost], p: Principal) -> list[PostOut]:
    ids = [x.id for x in posts]
    likes = dict(db.execute(select(PostLike.post_id, func.count()).where(PostLike.post_id.in_(ids))
                            .group_by(PostLike.post_id)).all()) if ids else {}
    mine = set(db.scalars(select(PostLike.post_id).where(PostLike.post_id.in_(ids), PostLike.user_id == p.id)).all()) \
        if ids else set()
    names = _names(db, {x.author_id for x in posts})
    return [PostOut(id=x.id, room_id=x.room_id, author_id=x.author_id, author_name=names.get(x.author_id, ""),
                    body="" if x.status == PostStatus.REMOVED else x.body, status=x.status, likes=likes.get(x.id, 0),
                    liked_by_me=x.id in mine, mine=x.author_id == p.id, created_at=x.created_at) for x in posts]


@router.get("/rooms/{room_id}/posts", response_model=list[PostOut])
def list_posts(room_id: uuid.UUID, before: datetime | None = None, p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    """Newest first, by time only. Hidden posts are shown to moderators (to decide) and to their author."""
    room, role = _visible_room(db, room_id, p)
    if room.is_private and role is None and not _platform_mod(p, room):
        raise forbidden("Members only")
    mod = role in MODS or _platform_mod(p, room)
    q = select(RoomPost).where(RoomPost.room_id == room.id)
    if mod:
        q = q.where(RoomPost.status != PostStatus.REMOVED)
    else:
        q = q.where(or_(RoomPost.status == PostStatus.VISIBLE,
                        (RoomPost.status == PostStatus.HIDDEN) & (RoomPost.author_id == p.id)),
                    RoomPost.author_id.not_in(hidden(p.id)))
    if before is not None:
        q = q.where(RoomPost.created_at < before)
    posts = db.scalars(q.order_by(RoomPost.created_at.desc(), RoomPost.id).limit(PAGE)).all()
    return _posts_out(db, list(posts), p)


@router.post("/rooms/{room_id}/posts", response_model=PostOut, status_code=201)
def create_post(room_id: uuid.UUID, data: PostIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    _profile(db, p)
    room, role = _visible_room(db, room_id, p)
    if role is None:
        raise forbidden("Join the room to write in it")
    _writable(room)
    body = data.body.strip()
    if not body:
        raise DomainError(422, "empty_post", "Write something first")
    ratelimit.hit("post", str(p.id), limit=10, window_s=60)
    ratelimit.hit("post_day", str(p.id), limit=300, window_s=86_400)
    post = RoomPost(room_id=room.id, author_id=p.id, body=body)
    db.add(post)
    db.commit()
    return _posts_out(db, [post], p)[0]


def _load_post(db: Session, post_id: uuid.UUID, p: Principal, lock: bool = False) -> tuple[RoomPost, Room, MemberRole | None]:
    q = select(RoomPost).where(RoomPost.id == post_id)
    post = db.scalars(q.with_for_update() if lock else q).first()
    if post is None or post.status == PostStatus.REMOVED:
        raise not_found("post")
    room, role = _visible_room(db, post.room_id, p)
    mod = role in MODS or _platform_mod(p, room)
    if (room.is_private and role is None and not mod) or (
            post.status == PostStatus.HIDDEN and not mod and post.author_id != p.id):
        raise not_found("post")
    return post, room, role


@router.delete("/posts/{post_id}", status_code=204)
def delete_post(post_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The author deletes their own post (its text is erased)."""
    post, _, _ = _load_post(db, post_id, p, lock=True)
    if post.author_id != p.id:
        raise forbidden("Only the author deletes a post; moderators remove it")
    post.status, post.body, post.removed_by, post.removal_reason = PostStatus.REMOVED, "", p.id, "author"
    db.execute(delete(PostLike).where(PostLike.post_id == post.id))
    _close_reports(db, ReportTarget.POST, post.id, p.id, ReportStatus.ACTIONED, "deleted by its author")
    db.commit()
    return Response(status_code=204)


def _set_post(db: Session, post: RoomPost, status: PostStatus, actor: uuid.UUID, reason: str) -> None:
    post.status, post.removed_by, post.removal_reason = status, actor if status == PostStatus.REMOVED else None, reason
    if status == PostStatus.REMOVED:
        post.body = ""  # removed words are not kept
        db.execute(delete(PostLike).where(PostLike.post_id == post.id))
    audit(db, actor, f"post.{status.value}", "room_post", post.id, room_id=post.room_id)


@router.post("/posts/{post_id}/remove", status_code=204)
def remove_post(post_id: uuid.UUID, data: ModerationNoteIn | None = None, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    post, room, role = _load_post(db, post_id, p, lock=True)
    if role not in MODS and not _platform_mod(p, room):
        raise forbidden("Only the room's moderators remove a post")
    _set_post(db, post, PostStatus.REMOVED, p.id, (data.reason if data else "").strip())
    _close_reports(db, ReportTarget.POST, post.id, p.id, ReportStatus.ACTIONED, "post removed")
    db.commit()
    return Response(status_code=204)


@router.post("/posts/{post_id}/restore", response_model=PostOut)
def restore_post(post_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Show again a post hidden by reports, after reading it."""
    post, room, role = _load_post(db, post_id, p, lock=True)
    if role not in MODS and not _platform_mod(p, room):
        raise forbidden("Only the room's moderators restore a post")
    _set_post(db, post, PostStatus.VISIBLE, p.id, "")
    _close_reports(db, ReportTarget.POST, post.id, p.id, ReportStatus.DISMISSED, "post restored")
    db.commit()
    return _posts_out(db, [post], p)[0]


@router.post("/posts/{post_id}/like", response_model=LikeOut)
def like_post(post_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    post, room, role = _load_post(db, post_id, p)
    if role is None:
        raise forbidden("Join the room first")
    if post.status != PostStatus.VISIBLE:
        raise conflict("post_hidden", "This post is waiting for a moderator")
    ratelimit.hit("like", str(p.id), limit=120, window_s=60)
    if db.get(PostLike, (post.id, p.id)) is None:
        db.add(PostLike(post_id=post.id, user_id=p.id))
        try:
            db.commit()
        except IntegrityError:  # double tap from two devices
            db.rollback()
    return LikeOut(liked=True, likes=_post_likes(db, post.id))


@router.delete("/posts/{post_id}/like", response_model=LikeOut)
def unlike_post(post_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    post, _, _ = _load_post(db, post_id, p)
    db.execute(delete(PostLike).where(PostLike.post_id == post.id, PostLike.user_id == p.id))
    db.commit()
    return LikeOut(liked=False, likes=_post_likes(db, post.id))


def _post_likes(db: Session, post_id: uuid.UUID) -> int:
    return db.scalar(select(func.count()).select_from(PostLike).where(PostLike.post_id == post_id)) or 0


# ------------------------------------------------------------------ lives
_OPEN_LIVE = (RoomLiveStatus.PENDING_REVIEW, RoomLiveStatus.SCHEDULED, RoomLiveStatus.LIVE)


def _close_live(live: RoomLive, moderator: bool) -> None:
    now = utcnow()
    if live.status == RoomLiveStatus.PENDING_REVIEW:
        live.status = RoomLiveStatus.REJECTED
    else:
        live.status = RoomLiveStatus.ENDED
    live.ended_at, live.recitation_active = now, False
    live.ended_by_moderator = live.ended_by_moderator or moderator


def _live_visible(live: RoomLive, room: Room, role: MemberRole | None, p: Principal) -> bool:
    if role is not None or _platform_mod(p, room):
        return True
    # A live where a child appears, or in a private or inactive room, is for members only.
    return not live.features_minor and not room.is_private and room.status == RoomStatus.ACTIVE and live.status in (
        RoomLiveStatus.SCHEDULED, RoomLiveStatus.LIVE, RoomLiveStatus.ENDED)


def _load_live(db: Session, live_id: uuid.UUID, p: Principal, lock: bool = False,
               blocked_too: bool = False) -> tuple[RoomLive, Room, MemberRole | None]:
    """Blocking hides a live both ways, except from who moderates it, or (`blocked_too`) to report it."""
    q = select(RoomLive).where(RoomLive.id == live_id)
    live = db.scalars(q.with_for_update() if lock else q).first()
    if live is None:
        raise not_found("room_live")
    room = _load_room(db, live.room_id)
    role = _role(db, room.id, p.id)
    if not _live_visible(live, room, role, p):
        raise not_found("room_live")
    if live.status == RoomLiveStatus.PENDING_REVIEW and live.host_id != p.id and not _platform_mod(p, room):
        raise not_found("room_live")
    if not (blocked_too or live.host_id == p.id or role in MODS or _platform_mod(p, room)) and blocked_between(
            db, p.id, live.host_id):
        raise not_found("room_live")
    return live, room, role


def _lives_out(db: Session, rows: list[tuple[RoomLive, Room]], p: Principal) -> list[RoomLiveOut]:
    ids = [lv.id for lv, _ in rows]
    likes = dict(db.execute(select(RoomLiveLike.live_id, func.count()).where(RoomLiveLike.live_id.in_(ids))
                            .group_by(RoomLiveLike.live_id)).all()) if ids else {}
    mine = set(db.scalars(select(RoomLiveLike.live_id).where(RoomLiveLike.live_id.in_(ids),
                                                             RoomLiveLike.user_id == p.id)).all()) if ids else set()
    roles = dict(db.execute(select(RoomMember.room_id, RoomMember.role).where(
        RoomMember.room_id.in_({r.id for _, r in rows}), RoomMember.user_id == p.id)).all()) if rows else {}
    names = _names(db, {lv.host_id for lv, _ in rows})
    out = []
    for lv, room in rows:
        on_air = lv.status == RoomLiveStatus.LIVE
        quiet = lv.recitation_active  # during a recitation: no counter, no like, only the Light
        out.append(RoomLiveOut(
            id=lv.id, room_id=room.id, room_name=room.name, host_id=lv.host_id, host_name=names.get(lv.host_id, ""),
            title=lv.title, scheduled_at=lv.scheduled_at, status=lv.status, features_minor=lv.features_minor,
            review_note=lv.review_note if lv.host_id == p.id or _platform_mod(p, room) else "",
            recitation_active=lv.recitation_active, started_at=lv.started_at, ended_at=lv.ended_at,
            viewers=live_counters.audience(lv.id) if on_air and not quiet else None,
            likes=None if quiet else likes.get(lv.id, 0),
            lights=live_counters.lights(lv.id) if on_air or lv.status == RoomLiveStatus.ENDED else None,
            liked_by_me=lv.id in mine, lit_by_me=on_air and live_counters.has_lit(lv.id, p.id),
            can_host=lv.host_id == p.id,
            can_moderate=roles.get(room.id) in MODS or _platform_mod(p, room),
            simulated=lv.provider == "simulated"))
    return out


def _live_out(db: Session, live: RoomLive, room: Room, p: Principal) -> RoomLiveOut:
    return _lives_out(db, [(live, room)], p)[0]


def _may_host(room: Room, role: MemberRole | None) -> bool:
    return role in MODS or (role == MemberRole.MEMBER and room.members_can_host)


@router.post("/rooms/{room_id}/lives", response_model=RoomLiveOut, status_code=201)
def create_live(room_id: uuid.UUID, data: RoomLiveIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Plan a live in the room. When a child appears, the host is their parent or guardian and gives
    consent; outside a family room a platform moderator approves the live before it can start."""
    _profile(db, p)
    room, role = _visible_room(db, room_id, p)
    if not _may_host(room, role):
        raise forbidden("The room's moderators decide who hosts lives")
    _writable(room)
    consent = None
    if data.features_minor:
        if data.consent is None:
            raise conflict("consent_required", "Parental consent is required when a child appears")
        if data.consent.text_version != CONSENT_TEXT_VERSION:
            raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")
        consent = data.consent.text_version
    if db.scalar(select(func.count()).select_from(RoomLive).where(
            RoomLive.host_id == p.id, RoomLive.status.in_(_OPEN_LIVE))) >= 5:
        raise conflict("too_many_lives", "At most 5 planned lives at a time")
    status = (RoomLiveStatus.PENDING_REVIEW if data.features_minor and room.kind != RoomKind.FAMILY
              else RoomLiveStatus.SCHEDULED)
    live = RoomLive(room_id=room.id, host_id=p.id, title=data.title.strip(), scheduled_at=data.scheduled_at,
                    status=status, features_minor=data.features_minor, consent_text_version=consent,
                    provider="pending", provider_ref="")
    db.add(live)
    db.flush()
    if consent:
        audit(db, p.id, "consent.granted", "room_live", live.id, text_version=consent)
    audit(db, p.id, "room_live.created", "room_live", live.id, room_id=room.id, minor=data.features_minor)
    db.commit()
    return _live_out(db, live, room, p)


@router.get("/rooms/{room_id}/lives", response_model=list[RoomLiveOut])
def room_lives(room_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """On air and upcoming lives of the room, by time."""
    room, role = _visible_room(db, room_id, p)
    lives = db.scalars(select(RoomLive).where(
        RoomLive.room_id == room.id, RoomLive.status.in_(_OPEN_LIVE),
        RoomLive.scheduled_at > utcnow() - LIVE_STALE_AFTER).order_by(RoomLive.scheduled_at)).all()
    unseen = set() if role in MODS or _platform_mod(p, room) else set(db.scalars(hidden(p.id)).all())
    rows = [(lv, room) for lv in lives if lv.host_id not in unseen and _live_visible(lv, room, role, p) and (
        lv.status != RoomLiveStatus.PENDING_REVIEW or lv.host_id == p.id or _platform_mod(p, room))]
    return _lives_out(db, rows, p)


@router.get("/lives", response_model=list[RoomLiveOut])
def lives_feed(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Lives on air or coming up in my rooms and in public rooms, by time (never by audience)."""
    mine = select(RoomMember.room_id).where(RoomMember.user_id == p.id)
    rows = db.execute(select(RoomLive, Room).join(Room, Room.id == RoomLive.room_id).where(
        RoomLive.status.in_((RoomLiveStatus.SCHEDULED, RoomLiveStatus.LIVE)),
        RoomLive.host_id.not_in(hidden(p.id)),
        RoomLive.scheduled_at > utcnow() - LIVE_STALE_AFTER, Room.status == RoomStatus.ACTIVE,
        or_(Room.id.in_(mine), (Room.is_private.is_(False)) & (RoomLive.features_minor.is_(False))))
        .order_by(RoomLive.status != RoomLiveStatus.LIVE, RoomLive.scheduled_at).limit(100)).all()
    return _lives_out(db, [(lv, r) for lv, r in rows], p)


@router.get("/lives/{live_id}", response_model=RoomLiveOut)
def get_live(live_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    live, room, _ = _load_live(db, live_id, p)
    return _live_out(db, live, room, p)


def _host_live(db: Session, live_id: uuid.UUID, p: Principal) -> tuple[RoomLive, Room]:
    live, room, role = _load_live(db, live_id, p, lock=True)
    if live.host_id != p.id:
        raise forbidden("Only the host drives the live")
    if role is None:
        raise forbidden("You are no longer a member of this room")
    return live, room


@router.post("/lives/{live_id}/start", response_model=RoomLiveOut)
def start_live(live_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    live, room = _host_live(db, live_id, p)
    _writable(room)
    if live.status == RoomLiveStatus.PENDING_REVIEW:
        raise conflict("awaiting_review", "A moderator must approve this live first (a child appears)")
    if live.status != RoomLiveStatus.SCHEDULED:
        raise conflict("bad_status", f"Cannot start a {live.status.value} live")
    if db.scalar(select(RoomLive.id).where(RoomLive.room_id == room.id, RoomLive.status == RoomLiveStatus.LIVE)):
        raise conflict("room_busy", "Another live is on air in this room")
    if get_settings().streaming_simulated:
        live.provider, live.provider_ref = "simulated", f"sim-{uuid.uuid4().hex[:12]}"
    else:
        db.rollback()  # no row lock held during the provider call
        try:
            ref = live_stream().create_live_input(f"NAFAR room {room.id} {live.title}", record=False)
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
        live = db.scalars(select(RoomLive).where(RoomLive.id == live_id).with_for_update()).one()
        if live.status != RoomLiveStatus.SCHEDULED:
            try:
                live_stream().delete_live_input(ref)
            except StreamError:
                log.warning("could not stop live path %s", ref)
            raise conflict("bad_status", f"Cannot start a {live.status.value} live")
        live.provider, live.provider_ref = PROVIDER, ref
    live.status, live.started_at = RoomLiveStatus.LIVE, utcnow()
    audit(db, p.id, "room_live.started", "room_live", live.id)
    try:
        db.commit()
    except IntegrityError:  # another live went on air in the same instant
        db.rollback()
        raise conflict("room_busy", "Another live is on air in this room") from None
    return _live_out(db, live, room, p)


@router.post("/lives/{live_id}/end", response_model=RoomLiveOut)
def end_live(live_id: uuid.UUID, data: ModerationNoteIn | None = None, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    """The host ends or cancels the live; a room or platform moderator can end it too."""
    live, room, role = _load_live(db, live_id, p, lock=True)
    host = live.host_id == p.id
    if not host and role not in MODS and not _platform_mod(p, room):
        raise forbidden("Only the host or a moderator ends the live")
    if live.status not in _OPEN_LIVE:
        raise conflict("bad_status", f"The live is already {live.status.value}")
    _close_live(live, moderator=not host)
    audit(db, p.id, "room_live.ended", "room_live", live.id, by_moderator=not host,
          reason=(data.reason if data else "").strip())
    db.commit()
    disconnect(live.provider, live.provider_ref)
    return _live_out(db, live, room, p)


@router.put("/lives/{live_id}/recitation", response_model=RoomLiveOut)
def set_recitation(live_id: uuid.UUID, data: RecitationIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """While someone recites: counters and likes disappear, only the silent Light remains."""
    live, room = _host_live(db, live_id, p)
    if live.status != RoomLiveStatus.LIVE:
        raise conflict("not_live", "The live is not on air")
    live.recitation_active = data.active
    audit(db, p.id, "room_live.recitation_started" if data.active else "room_live.recitation_ended", "room_live", live.id)
    db.commit()
    return _live_out(db, live, room, p)


@router.get("/lives/{live_id}/ingest", response_model=IngestOut)
def live_ingest(live_id: uuid.UUID, response: Response, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Encoder settings (RTMPS or SRT) for the host only, read from the provider each time, audited."""
    live, _ = _host_live(db, live_id, p)
    if live.status != RoomLiveStatus.LIVE:
        raise conflict("not_live", "Start the live first")
    if live.provider != PROVIDER:
        raise conflict("simulated", "This live uses the simulated provider: there is nothing to send")
    if get_settings().streaming_simulated:
        raise DomainError(503, "stream_unavailable", "The live provider is switched off")
    db.rollback()
    try:
        i = live_stream().ingest(live.provider_ref)
    except StreamError:
        raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
    audit(db, p.id, "room_live.ingest_viewed", "room_live", live.id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return IngestOut(rtmps_url=i.rtmps_url, rtmps_key=i.rtmps_key, srt_url=i.srt_url,
                     srt_stream_id=i.srt_stream_id, srt_passphrase=i.srt_passphrase)


@router.post("/lives/{live_id}/playback", response_model=PlaybackOut)
def live_playback(live_id: uuid.UUID, request: Request, data: PlaybackIn | None = None,
                  p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    live, room, _ = _load_live(db, live_id, p)
    if live.status != RoomLiveStatus.LIVE:
        raise conflict("not_live", "This live is not on air")
    renewal = parse_playback_renewal(data.renew, live.id) if data and data.renew else None
    if renewal is not None:
        ratelimit.hit("playback_renew", client_ip(request), limit=120, window_s=60)
        token, exp = playback_token(live.id, renewal[0], first_issued=renewal[1])
    else:
        ratelimit.hit("playback", client_ip(request), limit=30, window_s=60)
        token, exp = playback_token(live.id, uuid.uuid4())
    if live.provider == PROVIDER:
        if get_settings().streaming_simulated:
            raise DomainError(503, "stream_unavailable", "The live provider is switched off")
        try:
            url = live_stream().signed_manifest(live.provider_ref, int(exp.timestamp()))
        except StreamError:
            raise DomainError(503, "stream_unavailable", "The live provider is unavailable") from None
        return PlaybackOut(token=token, expires_at=exp, master_url=url,
                           renditions=[RenditionOut(name="auto", kind="audio", kbps=0, url=url)], simulated=False)
    base = str(request.base_url).rstrip("/")
    renditions = [RenditionOut(name=n, kind="audio", kbps=k, url=f"{base}/sim-stream/{live.id}/{n}/live.m3u8?token={token}")
                  for n, k in AUDIO_RENDITIONS]
    return PlaybackOut(token=token, expires_at=exp, master_url=f"{base}/sim-stream/{live.id}/master.m3u8?token={token}",
                       renditions=renditions, simulated=True)


@router.post("/lives/{live_id}/heartbeat", status_code=204)
def live_heartbeat(live_id: uuid.UUID, data: HeartbeatIn) -> Response:
    """Players send one every ~30 s; viewers are counted once per minute (HyperLogLog, no user id)."""
    viewer = parse_playback_token(data.token, live_id)
    if viewer is None:
        raise DomainError(401, "invalid_playback_token", "Playback token invalid or expired")
    live_counters.record_heartbeat(live_id, viewer, None)
    return Response(status_code=204)


@router.post("/lives/{live_id}/light", response_model=LightOut)
def light(live_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """NAFAR Light: one silent light per person and per live, allowed during a recitation too."""
    _profile(db, p)
    live, _, _ = _load_live(db, live_id, p)
    if live.status != RoomLiveStatus.LIVE:
        raise conflict("not_live", "Lights can be lit while the live is on air")
    live_counters.light(live.id, p.id)
    return LightOut(lit=True, lights=live_counters.lights(live.id))


@router.post("/lives/{live_id}/like", response_model=LikeOut)
def like_live(live_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    live, _, _ = _load_live(db, live_id, p)
    if live.status != RoomLiveStatus.LIVE:
        raise conflict("not_live", "The live is not on air")
    if live.recitation_active:
        raise conflict("recitation_in_progress", "No likes during a recitation: light your Light instead")
    ratelimit.hit("like", str(p.id), limit=120, window_s=60)
    if db.get(RoomLiveLike, (live.id, p.id)) is None:
        db.add(RoomLiveLike(live_id=live.id, user_id=p.id))
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
    return LikeOut(liked=True, likes=_live_likes(db, live.id))


@router.delete("/lives/{live_id}/like", response_model=LikeOut)
def unlike_live(live_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    live, _, _ = _load_live(db, live_id, p)
    db.execute(delete(RoomLiveLike).where(RoomLiveLike.live_id == live.id, RoomLiveLike.user_id == p.id))
    db.commit()
    return LikeOut(liked=False, likes=None if live.recitation_active else _live_likes(db, live.id))


def _live_likes(db: Session, live_id: uuid.UUID) -> int:
    return db.scalar(select(func.count()).select_from(RoomLiveLike).where(RoomLiveLike.live_id == live_id)) or 0


# ------------------------------------------------------------------ reports
def _report_room(db: Session, data: ReportIn, p: Principal) -> tuple[Room, str]:
    """Room of the reported thing, checking the reporter can see it. Returns the room and an excerpt."""
    if data.target_type == ReportTarget.POST:
        post, room, _ = _load_post(db, data.target_id, p)
        return room, post.body[:280]
    if data.target_type == ReportTarget.LIVE:
        live, room, _ = _load_live(db, data.target_id, p, blocked_too=True)
        return room, live.title
    if data.target_type == ReportTarget.ROOM:
        room, _ = _visible_room(db, data.target_id, p)
        return room, room.name
    raise DomainError(422, "room_required", "Report a member from inside a room")


@router.post("/reports", status_code=201)
def create_report(data: ReportIn, room_id: uuid.UUID | None = None, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)) -> dict:
    """Report a post, a live, a room, or a member (with `room_id`). The room's moderators never see
    who reported. A post with several reports is hidden until a moderator looks at it."""
    _profile(db, p)
    ratelimit.hit("report", str(p.id), limit=20, window_s=3600)
    if data.target_type == ReportTarget.MEMBER:
        if room_id is None:
            raise DomainError(422, "room_required", "Report a member from inside a room")
        room, role = _visible_room(db, room_id, p)
        if role is None or _role(db, room.id, data.target_id) is None:
            raise not_found("member")
    else:
        room, _ = _report_room(db, data, p)
    existing = db.scalar(select(Report.id).where(Report.target_type == data.target_type,
                                                 Report.target_id == data.target_id, Report.reporter_id == p.id,
                                                 Report.status == ReportStatus.OPEN))
    if existing is None:
        db.add(Report(target_type=data.target_type, target_id=data.target_id, room_id=room.id, reporter_id=p.id,
                      reason=data.reason, note=data.note.strip()))
        try:
            db.flush()
        except IntegrityError:
            db.rollback()
            return {"received": True}
        if data.target_type == ReportTarget.POST:
            post = db.scalars(select(RoomPost).where(RoomPost.id == data.target_id).with_for_update()).one()
            if post.status == PostStatus.VISIBLE and _open_reports(db, ReportTarget.POST, post.id) >= AUTO_HIDE_REPORTS:
                post.status = PostStatus.HIDDEN
                audit(db, None, "post.hidden_by_reports", "room_post", post.id, room_id=room.id)
        audit(db, p.id, "report.created", "report", data.target_id, target_type=data.target_type.value,
              reason=data.reason.value)
        db.commit()
    return {"received": True}


def _open_reports(db: Session, target_type: ReportTarget, target_id: uuid.UUID) -> int:
    return db.scalar(select(func.count()).select_from(Report).where(
        Report.target_type == target_type, Report.target_id == target_id, Report.status == ReportStatus.OPEN)) or 0


def _close_reports(db: Session, target_type: ReportTarget, target_id: uuid.UUID, actor: uuid.UUID,
                   status: ReportStatus, note: str) -> None:
    now = utcnow()
    for r in db.scalars(select(Report).where(Report.target_type == target_type, Report.target_id == target_id,
                                             Report.status == ReportStatus.OPEN).with_for_update()):
        r.status, r.reviewed_by, r.reviewed_at, r.review_note = status, actor, now, note


def _excerpt(db: Session, r: Report) -> str:
    if r.target_type == ReportTarget.POST:
        post = db.get(RoomPost, r.target_id)
        return post.body[:280] if post else ""
    if r.target_type == ReportTarget.LIVE:
        live = db.get(RoomLive, r.target_id)
        return live.title if live else ""
    if r.target_type == ReportTarget.ROOM:
        room = db.get(Room, r.target_id)
        return room.name if room else ""
    prof = db.get(ConnectProfile, r.target_id)
    return prof.display_name if prof else ""


def _reports_out(db: Session, reports: list[Report]) -> list[ReportOut]:
    rooms = {r.id: r.name for r in db.scalars(select(Room).where(Room.id.in_({x.room_id for x in reports})))} \
        if reports else {}
    return [ReportOut(id=r.id, target_type=r.target_type, target_id=r.target_id, room_id=r.room_id,
                      room_name=rooms.get(r.room_id, ""), reason=r.reason, note=r.note, status=r.status,
                      reports_on_target=_open_reports(db, r.target_type, r.target_id), excerpt=_excerpt(db, r),
                      review_note=r.review_note, created_at=r.created_at, reviewed_at=r.reviewed_at) for r in reports]


def _require_any_moderator(p: Principal) -> None:
    """Holds connect:moderate in some scope; each row is then filtered by that scope."""
    if not any(a.role in roles_with(P.CONNECT_MODERATE) for a in p.assignments):
        raise forbidden(f"Missing permission {P.CONNECT_MODERATE.value}")


def _report_order(q):
    # Child safety first, then oldest first: never by who or which room.
    return q.order_by(Report.reason != ReportReason.MINOR_SAFETY, Report.created_at)


@router.get("/reports", response_model=list[ReportOut])
def platform_reports(status: ReportStatus = ReportStatus.OPEN, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    """Platform moderators: open reports in their scope (a regional coordinator sees their region)."""
    _require_any_moderator(p)
    rows = db.execute(_report_order(select(Report, Room).join(Room, Room.id == Report.room_id)
                                    .where(Report.status == status)).limit(500)).all()
    return _reports_out(db, [r for r, room in rows if _platform_mod(p, room)])


@router.get("/rooms/{room_id}/reports", response_model=list[ReportOut])
def room_reports(room_id: uuid.UUID, status: ReportStatus = ReportStatus.OPEN,
                 p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The room's own moderators see reports about posts, lives and members of their room."""
    room, _ = _room_mod(db, room_id, p)
    reports = db.scalars(_report_order(select(Report).where(
        Report.room_id == room.id, Report.status == status, Report.target_type != ReportTarget.ROOM)).limit(500)).all()
    return _reports_out(db, list(reports))


@router.put("/reports/{report_id}/review", response_model=ReportOut)
def review_report(report_id: uuid.UUID, data: ReportReviewIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    """Decide on a report. The decision closes every open report on the same target."""
    r = db.scalars(select(Report).where(Report.id == report_id).with_for_update()).first()
    if r is None:
        raise not_found("report")
    room = _load_room(db, r.room_id, lock=True)
    role = _role(db, room.id, p.id)
    platform = _platform_mod(p, room)
    if not platform and (role not in MODS or r.target_type == ReportTarget.ROOM):
        raise not_found("report")
    if r.status != ReportStatus.OPEN:
        raise conflict("already_reviewed", "This report was already handled")
    if data.action == "suspend_room" and not platform:
        raise forbidden("Only platform moderators suspend rooms")
    if data.action == "ban_user" and not p.can(P.CONNECT_MODERATE):
        raise forbidden("Only platform-wide moderators ban an account from the community")
    note = data.note.strip()
    status = ReportStatus.DISMISSED if data.action in ("dismiss", "restore_post") else ReportStatus.ACTIONED
    t, tid = r.target_type, r.target_id
    if data.action in ("remove_post", "restore_post"):
        if t != ReportTarget.POST:
            raise DomainError(422, "bad_action", "This report is not about a post")
        post = db.scalars(select(RoomPost).where(RoomPost.id == tid).with_for_update()).first()
        if post is not None and post.status != PostStatus.REMOVED:
            _set_post(db, post, PostStatus.REMOVED if data.action == "remove_post" else PostStatus.VISIBLE, p.id, note)
    elif data.action == "end_live":
        if t != ReportTarget.LIVE:
            raise DomainError(422, "bad_action", "This report is not about a live")
        live = db.scalars(select(RoomLive).where(RoomLive.id == tid).with_for_update()).first()
        if live is not None and live.status in _OPEN_LIVE:
            _close_live(live, moderator=True)
            audit(db, p.id, "room_live.ended", "room_live", live.id, by_moderator=True, reason=note)
    elif data.action == "remove_member":
        user_id = _report_user(db, r)
        if user_id is None:
            raise DomainError(422, "bad_action", "Nobody to remove for this report")
        if _role(db, room.id, user_id) is not None:
            _remove_member(db, room, user_id, p, role, note)
    elif data.action == "suspend_room":
        _suspend(db, room, p, note)
    elif data.action == "ban_user":
        user_id = _report_user(db, r)
        if user_id is None:
            raise DomainError(422, "bad_action", "Nobody to ban for this report")
        _ban(db, user_id, p, True, note)
    _close_reports(db, t, tid, p.id, status, note)
    audit(db, p.id, f"report.{data.action}", "report", r.id, target_type=t.value)
    db.commit()
    db.refresh(r)
    return _reports_out(db, [r])[0]


def _report_user(db: Session, r: Report) -> uuid.UUID | None:
    if r.target_type == ReportTarget.MEMBER:
        return r.target_id
    if r.target_type == ReportTarget.POST:
        return db.scalar(select(RoomPost.author_id).where(RoomPost.id == r.target_id))
    if r.target_type == ReportTarget.LIVE:
        return db.scalar(select(RoomLive.host_id).where(RoomLive.id == r.target_id))
    return None


# ------------------------------------------------------------------ platform moderation
def _suspend(db: Session, room: Room, p: Principal, reason: str) -> None:
    if not reason:
        raise DomainError(422, "note_required", "Explain the decision to the room's members")
    room.status, room.status_reason = RoomStatus.SUSPENDED, reason
    for live in db.scalars(select(RoomLive).where(RoomLive.room_id == room.id, RoomLive.status.in_(_OPEN_LIVE))
                           .with_for_update()):
        _close_live(live, moderator=True)
    audit(db, p.id, "room.suspended", "room", room.id)


@router.put("/rooms/{room_id}/status", response_model=RoomOut)
def set_room_status(room_id: uuid.UUID, data: RoomStatusIn, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    room = _load_room(db, room_id, lock=True)
    p.require(P.CONNECT_MODERATE, _target(room))
    if room.status == RoomStatus.ARCHIVED:
        raise conflict("room_archived", "This room is archived")
    if data.status == "suspended":
        _suspend(db, room, p, data.reason.strip())
    else:
        room.status, room.status_reason = RoomStatus.ACTIVE, ""
        audit(db, p.id, "room.reactivated", "room", room.id)
    db.commit()
    return _room_out(db, room, p)


def _ban(db: Session, user_id: uuid.UUID, p: Principal, banned: bool, reason: str) -> ConnectProfile:
    if user_id == p.id:
        raise forbidden("Another moderator decides about your own account")
    prof = db.scalars(select(ConnectProfile).where(ConnectProfile.user_id == user_id).with_for_update()).first()
    if prof is None:
        raise not_found("connect_profile")
    if banned:
        if not reason:
            raise DomainError(422, "note_required", "Explain the decision to the person")
        prof.status, prof.status_reason = ConnectStatus.BANNED, reason
        for live in db.scalars(select(RoomLive).where(RoomLive.host_id == user_id, RoomLive.status.in_(_OPEN_LIVE))
                               .with_for_update()):
            _close_live(live, moderator=True)
    else:
        prof.status, prof.status_reason = ConnectStatus.ACTIVE, ""
    audit(db, p.id, "connect.banned" if banned else "connect.unbanned", "connect_profile", user_id)
    return prof


@router.put("/users/{user_id}/ban", response_model=ConnectProfileOut)
def ban_user(user_id: uuid.UUID, data: ConnectBanIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    """Suspend (or restore) someone's access to the whole community. Platform-wide moderators only."""
    p.require(P.CONNECT_MODERATE)
    prof = _ban(db, user_id, p, data.banned, data.reason.strip())
    db.commit()
    return prof


@router.get("/moderation/rooms", response_model=list[RoomOut])
def suspended_rooms(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Suspended rooms in my scope, by name, so they can be reopened."""
    _require_any_moderator(p)
    rooms = db.scalars(select(Room).where(Room.status == RoomStatus.SUSPENDED)
                       .order_by(func.lower(Room.name)).limit(500)).all()
    return _rooms_out(db, [r for r in rooms if _platform_mod(p, r)], p)


@router.get("/moderation/lives", response_model=list[RoomLiveOut])
def lives_to_review(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Lives where a child appears, outside family rooms, waiting for approval (oldest first)."""
    rows = db.execute(select(RoomLive, Room).join(Room, Room.id == RoomLive.room_id).where(
        RoomLive.status == RoomLiveStatus.PENDING_REVIEW).order_by(RoomLive.created_at).limit(200)).all()
    _require_any_moderator(p)
    return _lives_out(db, [(lv, r) for lv, r in rows if _platform_mod(p, r)], p)


@router.put("/lives/{live_id}/review", response_model=RoomLiveOut)
def review_live(live_id: uuid.UUID, data: RoomLiveReviewIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    live = db.scalars(select(RoomLive).where(RoomLive.id == live_id).with_for_update()).first()
    if live is None:
        raise not_found("room_live")
    room = _load_room(db, live.room_id)
    p.require(P.CONNECT_MODERATE, _target(room))
    if live.host_id == p.id:
        raise forbidden("Another moderator reviews your own live")
    if live.status != RoomLiveStatus.PENDING_REVIEW:
        raise conflict("bad_status", f"Cannot review a {live.status.value} live")
    if not data.approve and not data.note.strip():
        raise DomainError(422, "note_required", "Explain the decision to the host")
    live.status = RoomLiveStatus.SCHEDULED if data.approve else RoomLiveStatus.REJECTED
    live.reviewed_by, live.review_note = p.id, data.note.strip()
    if not data.approve:
        live.ended_at = utcnow()
    audit(db, p.id, "room_live.approved" if data.approve else "room_live.rejected", "room_live", live.id)
    db.commit()
    return _live_out(db, live, room, p)
