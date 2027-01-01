"""Admin cockpit: one view over the whole platform, account controls and the voice-command log.

Platform admins only (permission user:manage). Every read and every action is written to the audit log.
"""

import uuid
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.api.operations import DEMO_EMAIL_DOMAIN
from app.audit import audit
from app.db import get_db
from app.errors import conflict, forbidden, not_found
from app.models import (
    DELETED_EMAIL_DOMAIN,
    AuditLog,
    Clip,
    ClipStatus,
    Daara,
    DaaraNeed,
    DaaraStatus,
    Event,
    EventStatus,
    LiveSession,
    LiveStatus,
    NeedStatus,
    Recital,
    RecitalStatus,
    Report,
    ReportStatus,
    Role,
    RoleAssignment,
    RoomLive,
    RoomLiveStatus,
    TeacherProfile,
    TeacherStatus,
    User,
    Venue,
    VenueStatus,
    utcnow,
)
from app.rbac import ROLES_NEEDING_COMMITTEE_APPROVAL, P
from app.services import password_reset

router = APIRouter(tags=["admin-console"])


class SignupPoint(BaseModel):
    day: str  # YYYY-MM-DD (UTC)
    count: int


class RecentSignup(BaseModel):
    id: uuid.UUID
    full_name: str
    created_at: str


class ActivityItem(BaseModel):
    id: int
    at: str
    action: str
    actor: str
    entity_type: str
    entity_id: str


class OverviewOut(BaseModel):
    users_total: int
    users_24h: int
    users_7d: int
    users_suspended: int
    signups_14d: list[SignupPoint]
    recent_signups: list[RecentSignup]
    queues: dict[str, int]  # things waiting for a decision, by area
    live_now: int
    events_active: int
    clips_published: int
    recitals_upcoming: int
    activity: list[ActivityItem]


def _real():
    return or_(User.email.is_(None), ~or_(User.email.like(f"%{DEMO_EMAIL_DOMAIN}"),
                                          User.email.like(f"%{DELETED_EMAIL_DOMAIN}")))


def _count(db: Session, model, *where) -> int:
    return db.scalar(select(func.count()).select_from(model).where(*where)) or 0


@router.get("/admin/overview", response_model=OverviewOut)
def overview(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Everything at a glance: sign-ups, what waits for a decision, what is live, latest activity."""
    p.require(P.USER_MANAGE)
    now = utcnow()
    real = _real()
    start = (now - timedelta(days=13)).replace(hour=0, minute=0, second=0, microsecond=0)
    day = func.date_trunc("day", User.created_at)
    per_day = {d.date().isoformat(): n for d, n in db.execute(
        select(day, func.count()).where(real, User.created_at >= start).group_by(day))}
    signups = [SignupPoint(day=(start + timedelta(days=i)).date().isoformat(),
                           count=per_day.get((start + timedelta(days=i)).date().isoformat(), 0)) for i in range(14)]
    recent = db.scalars(select(User).where(real).order_by(User.created_at.desc(), User.id).limit(6)).all()

    rows = db.execute(select(AuditLog, User.full_name).outerjoin(User, User.id == AuditLog.actor_id)
                      .where(AuditLog.action != "admin.overview_viewed")
                      .order_by(AuditLog.id.desc()).limit(14)).all()
    activity = [ActivityItem(id=a.id, at=a.at.isoformat(), action=a.action, actor=name or "Système",
                             entity_type=a.entity_type, entity_id=a.entity_id) for a, name in rows]

    queues = {
        "venues": _count(db, Venue, Venue.status == VenueStatus.PENDING),
        "teachers": _count(db, TeacherProfile, TeacherProfile.status == TeacherStatus.PENDING),
        "daaras": _count(db, Daara, Daara.status == DaaraStatus.PENDING)
        + _count(db, DaaraNeed, DaaraNeed.status == NeedStatus.PENDING),
        "videos": _count(db, Clip, Clip.status == ClipStatus.PENDING_REVIEW),
        "reports": _count(db, Report, Report.status == ReportStatus.OPEN),
    }
    out = OverviewOut(
        users_total=_count(db, User, real),
        users_24h=_count(db, User, real, User.created_at >= now - timedelta(days=1)),
        users_7d=_count(db, User, real, User.created_at >= now - timedelta(days=7)),
        users_suspended=_count(db, User, real, User.is_active.is_(False)),
        signups_14d=signups,
        recent_signups=[RecentSignup(id=u.id, full_name=u.full_name, created_at=u.created_at.isoformat())
                        for u in recent],
        queues=queues,
        live_now=_count(db, LiveSession, LiveSession.status == LiveStatus.LIVE)
        + _count(db, Recital, Recital.status == RecitalStatus.LIVE)
        + _count(db, RoomLive, RoomLive.status == RoomLiveStatus.LIVE),
        events_active=_count(db, Event, Event.status.not_in([EventStatus.CANCELLED, EventStatus.DRAFT])),
        clips_published=_count(db, Clip, Clip.status == ClipStatus.PUBLISHED),
        recitals_upcoming=_count(db, Recital, Recital.status == RecitalStatus.SCHEDULED),
        activity=activity,
    )
    # The cockpit refreshes itself: note the read once per 10 minutes per admin, not every refresh.
    seen = db.scalar(select(AuditLog.id).where(AuditLog.actor_id == p.id, AuditLog.action == "admin.overview_viewed",
                                               AuditLog.at >= now - timedelta(minutes=10)).limit(1))
    if seen is None:
        audit(db, p.id, "admin.overview_viewed", "platform", "all")
        db.commit()
    return out


def _target_user(db: Session, p: Principal, user_id: uuid.UUID) -> User:
    p.require(P.USER_MANAGE)
    if user_id == p.id:
        raise forbidden("You cannot do this to your own account")
    user = db.get(User, user_id)
    if user is None or (user.email or "").endswith(DELETED_EMAIL_DOMAIN):
        raise not_found("user")
    return user


class AccountStateOut(BaseModel):
    id: uuid.UUID
    is_active: bool


class ReasonIn(BaseModel):
    reason: str = Field(default="", max_length=300)


@router.post("/admin/users/{user_id}/suspend", response_model=AccountStateOut)
def suspend_user(user_id: uuid.UUID, data: ReasonIn | None = None, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """Block an account at once: sign-in refused and every open session ended."""
    user = _target_user(db, p, user_id)
    if any(r.role.value == "platform_admin" for r in user.roles):
        raise conflict("admin_protected", "Another platform admin cannot be suspended from the console")
    if user.is_active:
        user.is_active = False
        user.token_version += 1
        audit(db, p.id, "user.suspended", "user", user.id, reason=(data.reason if data else ""))
        db.commit()
    return AccountStateOut(id=user.id, is_active=user.is_active)


@router.post("/admin/users/{user_id}/reactivate", response_model=AccountStateOut)
def reactivate_user(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    user = _target_user(db, p, user_id)
    if not user.is_active:
        user.is_active = True
        audit(db, p.id, "user.reactivated", "user", user.id)
        db.commit()
    return AccountStateOut(id=user.id, is_active=user.is_active)


class ResetCodeOut(BaseModel):
    code: str
    expires_at: datetime


@router.post("/admin/users/{user_id}/reset-code", response_model=ResetCodeOut, status_code=201)
def issue_reset_code(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """A code to give to someone who forgot their password and cannot receive ours by e-mail or SMS.
    Shown once, valid 24 hours. Never for an account whose rights the admin could not grant alone."""
    user = _target_user(db, p, user_id)
    if any(r.role == Role.PLATFORM_ADMIN or r.role in ROLES_NEEDING_COMMITTEE_APPROVAL for r in user.roles):
        raise conflict("account_protected", "Admins, committee members and jurors reset their password themselves")
    if not user.is_active:
        raise conflict("account_disabled", "Reactivate this account first")
    row, code = password_reset.issue_support_code(db, user, p.id)
    out = ResetCodeOut(code=code, expires_at=row.expires_at)
    db.commit()
    return out


@router.delete("/admin/roles/{role_id}", status_code=204)
def revoke_role(role_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.USER_MANAGE)
    ra = db.get(RoleAssignment, role_id)
    if ra is None:
        raise not_found("role")
    if ra.user_id == p.id:
        raise forbidden("You cannot change your own roles")
    if ra.role in ROLES_NEEDING_COMMITTEE_APPROVAL:
        raise conflict("committee_approval_required", "Committee and juror roles are changed by the committee")
    user = db.get(User, ra.user_id)
    user.token_version += 1  # permissions are read per request, but end cached sessions too
    audit(db, p.id, "role.revoked", "user", ra.user_id, role=ra.role.value,
          scope=f"{ra.scope_type.value}:{ra.scope_id}")
    db.delete(ra)
    db.commit()


class VoiceCommandIn(BaseModel):
    transcript: str = Field(min_length=1, max_length=200)
    intent: str = Field(min_length=1, max_length=40)  # what the console understood, e.g. "open:/users"


@router.post("/admin/voice-log", status_code=204)
def voice_log(data: VoiceCommandIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Each voice command is noted in the audit log (the sound itself never leaves the browser)."""
    p.require(P.USER_MANAGE)
    audit(db, p.id, "admin.voice_command", "platform", "voice", transcript=data.transcript, intent=data.intent)
    db.commit()
