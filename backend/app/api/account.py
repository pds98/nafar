"""My account: change my name or password, block someone, delete my account.

Deleting is immediate and final. What identifies the person or was made by them goes: name, phone, e-mail,
password, videos and recordings (files included), messages, comments, community profile, their children's
names. The bare row stays, unnamed, because the audit log and other people's records point to it.
"""

import uuid
from datetime import date
from typing import Literal

from fastapi import APIRouter, Depends, Response
from pydantic import BaseModel, Field
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app import ratelimit
from app.api import circles, connect, impact, recitals, talents
from app.api.deps import Principal, current_principal
from app.api.gatherings import Gathering
from app.audit import audit
from app.config import get_settings
from app.db import Base, get_db
from app.errors import DomainError, conflict, not_found
from app.models import (
    DELETED_EMAIL_DOMAIN,
    Application,
    ApplicationStatus,
    AssistedOtp,
    Candidate,
    Clip,
    ClipStatus,
    ConnectProfile,
    Course,
    CourseStatus,
    Daara,
    DaaraNeed,
    DaaraStatus,
    Follow,
    GuardianConsent,
    IdempotencyRecord,
    MemberRole,
    NeedStatus,
    NotificationOutbox,
    PhoneOtp,
    Pledge,
    PledgeStatus,
    Recital,
    RecitalSeat,
    Role,
    RoleAssignment,
    Room,
    RoomLive,
    RoomMember,
    RoomStatus,
    Submission,
    TeacherProfile,
    TeacherStatus,
    User,
    UserBlock,
    utcnow,
)
from app.schemas import OtpRequestOut, TokenOut, UserOut
from app.security import create_access_token, hash_password, verify_password
from app.services import clips as clip_media
from app.services import password_reset, phone_identity, reservations
from app.services.blocks import lock_pair

router = APIRouter(prefix="/me", tags=["account"])

GONE = "Compte supprimé"  # what others read where a name had to stay


class ProfileIn(BaseModel):
    full_name: str | None = Field(default=None, min_length=2, max_length=200)
    preferred_language: Literal["fr", "en", "ar", "wo"] | None = None


@router.patch("", response_model=UserOut)
def update_profile(data: ProfileIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if data.full_name is not None:
        name = " ".join(data.full_name.split())
        if len(name) < 2:
            raise DomainError(422, "validation_error", "Name too short")
        p.user.full_name = name
        audit(db, p.id, "user.renamed", "user", p.id)
    if data.preferred_language:
        p.user.preferred_language = data.preferred_language
    db.commit()
    return p.user


def _check_password(p: Principal, password: str) -> None:
    """Someone holding an unlocked phone must not be able to take or erase the account."""
    if p.user.password_hash is None:
        return
    ratelimit.hit("account_password", str(p.id), limit=10, window_s=900)
    if not verify_password(password, p.user.password_hash):
        raise DomainError(403, "wrong_password", "Wrong password")


class PasswordIn(BaseModel):
    current_password: str = Field(max_length=128)
    new_password: str = Field(min_length=8, max_length=128)


@router.post("/password", response_model=TokenOut)
def change_password(data: PasswordIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Every other session is ended; the answer carries the new one for this phone."""
    if p.user.password_hash is None:
        raise conflict("no_password", "This account signs in with a code")
    _check_password(p, data.current_password)
    p.user.password_hash = hash_password(data.new_password)
    p.user.token_version += 1
    password_reset.retire_all(db, p.id)
    audit(db, p.id, "user.password_changed", "user", p.id)
    db.commit()
    return TokenOut(access_token=create_access_token(p.id, p.user.token_version))


# ------------------------------------------------------------------ blocking
class BlockedOut(BaseModel):
    user_id: uuid.UUID
    display_name: str


@router.get("/blocks", response_model=list[BlockedOut])
def my_blocks(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.execute(select(UserBlock.blocked_id, ConnectProfile.display_name)
                      .outerjoin(ConnectProfile, ConnectProfile.user_id == UserBlock.blocked_id)
                      .where(UserBlock.blocker_id == p.id).order_by(func.lower(ConnectProfile.display_name))).all()
    return [BlockedOut(user_id=uid, display_name=name or GONE) for uid, name in rows]


@router.put("/blocks/{user_id}", status_code=204)
def block(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    if user_id == p.id:
        raise conflict("self_block", "You cannot block yourself")
    if db.get(User, user_id) is None:
        raise not_found("user")
    ratelimit.hit("block", str(p.id), limit=100, window_s=3600)
    lock_pair(db, p.id, user_id)
    db.execute(insert(UserBlock).values(blocker_id=p.id, blocked_id=user_id, created_at=utcnow())
               .on_conflict_do_nothing())
    db.execute(delete(Follow).where(or_((Follow.follower_id == p.id) & (Follow.creator_id == user_id),
                                        (Follow.follower_id == user_id) & (Follow.creator_id == p.id))))
    db.commit()
    return Response(status_code=204)


@router.delete("/blocks/{user_id}", status_code=204)
def unblock(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    db.execute(delete(UserBlock).where(UserBlock.blocker_id == p.id, UserBlock.blocked_id == user_id))
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ deleting
class DeleteIn(BaseModel):
    password: str = Field(default="", max_length=128)
    code: str = Field(default="", max_length=6)  # an account without a password: the code received by SMS


@router.post("/delete/code", response_model=OtpRequestOut, status_code=202)
def delete_code(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Sends the code that confirms the deletion of an account that signs in by SMS."""
    if p.user.password_hash is not None or not p.user.phone:
        raise conflict("password_required", "This account is confirmed with its password")
    ratelimit.hit("account_delete_code", str(p.id), limit=3, window_s=600)
    otp, code = phone_identity.issue_code(db, p.user.phone, p.user.preferred_language)
    db.commit()
    s = get_settings()
    echo = s.sms_simulated and s.env == "dev"
    return OtpRequestOut(expires_at=otp.expires_at, simulated=s.sms_simulated, simulated_code=code if echo else None)


def _confirm_deletion(db: Session, p: Principal, data: DeleteIn) -> None:
    if p.user.password_hash is not None:
        return _check_password(p, data.password)
    ratelimit.hit("account_password", str(p.id), limit=10, window_s=900)
    if not p.user.phone or phone_identity.check_code(db, p.user.phone, data.code) is None:
        raise DomainError(422, "otp_invalid", "Invalid or expired code")


def _check_not_last_admin(db: Session, p: Principal) -> None:
    if not any(r.role == Role.PLATFORM_ADMIN for r in p.assignments):
        return
    db.execute(select(func.pg_advisory_xact_lock(func.hashtext("last_admin"))))  # two admins leaving take turns
    if not db.scalar(select(func.count()).select_from(RoleAssignment).join(User, User.id == RoleAssignment.user_id).where(
            RoleAssignment.role == Role.PLATFORM_ADMIN, RoleAssignment.user_id != p.id, User.is_active)):
        raise conflict("last_admin", "Name another platform admin first")


# Rows kept, emptied of what identifies the person, because other people's records or a pending job
# (purging a live's recording, deleting a file) hang on them. Every other table goes by its foreign key.
_KEPT = {"clips", "recitals", "room_lives", "daaras", "teacher_profiles", "pledges", "gatherings", "circles"}


def _leave_lives(db: Session, p: Principal) -> None:
    """Nobody stays on air, nor in a place, on a deleted account. Each step commits on its own, before the
    rest: ending a live talks to the video server, and a live closed for nothing beats one left on air."""
    for rid in db.scalars(select(Recital.id).where(Recital.host_id == p.id, Recital.status.in_(recitals.OPEN))).all():
        recitals.end(rid, None, p, db)
    for rid in db.scalars(select(RecitalSeat.recital_id).join(Recital, Recital.id == RecitalSeat.recital_id).where(
            RecitalSeat.user_id == p.id, Recital.status.in_(recitals.OPEN))).all():
        recitals.leave(rid, p, db)
    lives = db.scalars(select(RoomLive).where(RoomLive.host_id == p.id, RoomLive.status.in_(connect._OPEN_LIVE))
                       .with_for_update()).all()
    refs = [(lv.provider, lv.provider_ref) for lv in lives]
    for lv in lives:
        connect._close_live(lv, moderator=False)
    db.commit()
    for provider, ref in refs:
        connect.disconnect(provider, ref)


def _give_up_places(db: Session, p: Principal) -> None:
    held = (ApplicationStatus.APPLIED, ApplicationStatus.WAITLISTED, ApplicationStatus.SELECTED,
            ApplicationStatus.CONFIRMED)
    for app in db.scalars(select(Application).where(Application.user_id == p.id).order_by(Application.id)
                          .with_for_update()).all():
        app.accessibility_needs = None
        if app.status in held:
            try:
                reservations.decline(db, app, p.id)
            except DomainError as e:
                if e.detail["code"] != "entries_frozen":  # drawn later, an unanswered offer goes to the next person
                    raise


def _erase_auditions(db: Session, p: Principal) -> None:
    for c in db.scalars(select(Candidate).where(Candidate.manager_user_id == p.id)).all():
        for sub in db.scalars(select(Submission).where(Submission.candidate_id == c.id).with_for_update()).all():
            if sub.status in talents.ACTIVE and sub.decided_at is None:
                talents._withdraw(db, sub, p.id, "account_deleted")
            else:
                talents._erase_media(sub)
        db.execute(update(GuardianConsent).where(GuardianConsent.candidate_id == c.id,
                                                 GuardianConsent.revoked_at.is_(None)).values(revoked_at=utcnow()))
        c.full_name, c.region, c.birth_date = GONE, "", date(c.birth_date.year, 1, 1)


def _leave_rooms(db: Session, p: Principal) -> None:
    """A room goes to its longest-standing moderator; without one it is archived."""
    for room in db.scalars(select(Room).join(RoomMember, RoomMember.room_id == Room.id).where(
            RoomMember.user_id == p.id, RoomMember.role == MemberRole.OWNER).with_for_update(of=Room)).all():
        db.execute(delete(RoomMember).where(RoomMember.room_id == room.id, RoomMember.user_id == p.id))
        heir = db.scalars(select(RoomMember).where(RoomMember.room_id == room.id,
                                                   RoomMember.role == MemberRole.MODERATOR)
                          .order_by(RoomMember.joined_at).limit(1)).first()
        if heir is not None:
            heir.role = MemberRole.OWNER
        elif room.status == RoomStatus.ACTIVE:
            room.status = RoomStatus.ARCHIVED
        db.flush()


def _leave_groups(db: Session, p: Principal) -> None:
    me = str(p.id)
    for c in db.scalars(select(circles.Circle).where(circles.Circle.body["members"].has_key(me))
                        .with_for_update()).all():
        others = [u for u in c.body["order"] if u != me]
        if not others:
            db.delete(c)
        elif c.kind == "khatm":
            c.body = circles._off(c.body, me)
            c.owner = uuid.UUID(others[0]) if c.owner == p.id else c.owner
        else:
            b = dict(c.body)
            if c.owner == p.id:
                if b["phase"] == "open" and c.starts_at > utcnow():
                    b["phase"] = "cancelled"
                    circles._tell(db, c, "cancelled", others, by=me)
                c.owner = uuid.UUID(others[0])
            for k in ("members", "sides"):
                b[k] = {u: v for u, v in b[k].items() if u != me}
            c.body = {**b, "order": others, "imam": None if b["imam"] == me else b["imam"]}
    for g in db.scalars(select(Gathering).where(or_(
            Gathering.owner == p.id, Gathering.body["members"].has_key(me),
            Gathering.body["invited"].has_key(me))).with_for_update()).all():
        b = dict(g.body)
        if me in b.get("invited", {}):
            b["invited"] = {u: n for u, n in b["invited"].items() if u != me}
        others = [u for u in b["members"] if u != me]
        if g.recital is None and not others:
            db.delete(g)
            continue
        if g.owner == p.id:
            g.voice = None
            b.pop("voice", None)
            g.owner = uuid.UUID(others[0]) if g.recital is None else db.get(Recital, g.recital).host_id
        if me in b["members"]:
            if b["phase"] == "waiting":  # nothing shared out yet
                b["members"] = {u: n for u, n in b["members"].items() if u != me}
                b["plan"] = [{**i, "people": [u for u in i["people"] if u != me] or None} if i.get("people") else i
                             for i in b.get("plan", [])]
            else:  # a share was given out: it stays, without a name
                b["members"] = {**b["members"], me: GONE}
        b["ranked"] = [u for u in b.get("ranked", []) if u != me]
        g.body = b


def _stop_teaching_and_giving(db: Session, p: Principal) -> None:
    t = db.get(TeacherProfile, p.id)
    if t is not None:
        db.execute(update(Course).where(Course.teacher_user_id == p.id).values(status=CourseStatus.ARCHIVED))
        t.display_name, t.bio, t.ijaza, t.status = GONE, "", "", TeacherStatus.SUSPENDED
    for d in db.scalars(select(Daara).where(Daara.rep_user_id == p.id)).all():
        if d.status != DaaraStatus.REJECTED:
            d.status, d.review_note = DaaraStatus.SUSPENDED, "Le représentant a supprimé son compte."
    for pledge_id in db.scalars(select(Pledge.id).join(DaaraNeed, DaaraNeed.id == Pledge.need_id).where(
            Pledge.donor_user_id == p.id, Pledge.status == PledgeStatus.PROMISED,
            DaaraNeed.status.in_((NeedStatus.OPEN, NeedStatus.FUNDED)))).all():
        impact.withdraw_pledge(db, pledge_id, p)


@router.post("/delete", status_code=204)
def delete_account(data: DeleteIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _confirm_deletion(db, p, data)
    _check_not_last_admin(db, p)
    _leave_lives(db, p)
    # From here on, one transaction. The row is held against every other write of this account (see `deps`).
    _check_not_last_admin(db, p)
    db.refresh(p.user, with_for_update=True)
    if not p.user.is_active:
        raise DomainError(401, "invalid_token", "Invalid or expired token")
    if db.scalar(select(Recital.id).where(Recital.host_id == p.id, Recital.status.in_(recitals.OPEN)).limit(1)) or db.scalar(
            select(RoomLive.id).where(RoomLive.host_id == p.id, RoomLive.status.in_(connect._OPEN_LIVE)).limit(1)):
        raise conflict("try_again", "A live was just created on this account: try again")
    _give_up_places(db, p)
    _erase_auditions(db, p)
    _leave_rooms(db, p)
    _leave_groups(db, p)
    _stop_teaching_and_giving(db, p)

    for clip in db.scalars(select(Clip).where(Clip.author_id == p.id).with_for_update()).all():
        clip.status, clip.status_reason = ClipStatus.REMOVED, "account_deleted"
        clip.title, clip.description, clip.region = "", "", ""
        clip_media.delete_clip_files(db, clip)
    db.execute(update(Recital).where(Recital.host_id == p.id).values(
        title="", description="", keep_replay=False, replay_state="none"))
    db.execute(update(Recital).where(Recital.cohost_id == p.id).values(cohost_id=None, cohost_accepted=False))
    db.execute(update(RoomLive).where(RoomLive.host_id == p.id).values(title=""))

    user = p.user
    if user.phone:
        for model in (PhoneOtp, AssistedOtp, NotificationOutbox):
            db.execute(delete(model).where(model.phone == user.phone))
    db.execute(delete(NotificationOutbox).where(NotificationOutbox.user_id == p.id))
    db.execute(delete(IdempotencyRecord).where(IdempotencyRecord.user_id == p.id))
    db.flush()
    db.expire(user, ["roles"])
    for table in Base.metadata.tables.values():
        if table.name in _KEPT:
            continue
        for fk in table.foreign_keys:
            if fk.column.table.name == "users" and fk.ondelete == "CASCADE":
                db.execute(delete(table).where(fk.parent == p.id))

    user.full_name, user.phone, user.password_hash = GONE, None, None
    user.email = f"{p.id}{DELETED_EMAIL_DOMAIN}"  # an account always has a contact: this one leads nowhere
    user.is_active, user.phone_verified_at = False, None
    user.token_version += 1
    audit(db, p.id, "user.deleted", "user", p.id)
    db.commit()
    return Response(status_code=204)
