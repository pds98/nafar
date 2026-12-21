"""Role-based access control for the 15 NAFAR roles.

Source of truth for the matrix: /docs/rbac.md (design lane, v0.1). Each permission is
`resource:action`. A role assignment carries a scope; a permission is granted when the
user holds a role that has it AND the assignment's scope covers the target resource.

Conditional cells of the matrix (◐) are encoded as the bare permission here and the
condition is enforced in the service (e.g. four-eyes for cancel/postpone).
"""

from dataclasses import dataclass
from enum import Enum

from app.models import Role, RoleAssignment, ScopeType


class P(str, Enum):
    EVENT_READ = "event:read"
    EVENT_WRITE = "event:write"
    EVENT_CANCEL = "event:cancel"  # cancel / postpone, four-eyes
    CAPACITY_PROPOSE = "capacity:propose"
    CAPACITY_APPROVE = "capacity:approve"
    QUOTA_CONFIGURE = "quota:configure"
    APPLICATION_CREATE = "application:create"
    APPLICATION_ASSISTED = "ticket:issue_assisted"
    LOTTERY_RUN = "lottery:run"
    RESERVATION_CONFIRM = "reservation:confirm"
    RESERVATION_LIST = "reservation:list"
    TICKET_SCAN = "ticket:scan"
    OCCUPANCY_DASHBOARD = "occupancy:dashboard"
    SCAN_REVIEW = "scan:review"  # close offline gate conflicts (supervisors, not gate staff)
    ALERT_EMERGENCY = "alert:emergency_send"
    VENUE_APPLY = "venue:apply"
    VENUE_APPROVE = "venue:approve"
    VENUE_REPORT = "venue:report"
    STREAM_MANAGE = "stream:manage"
    STREAM_PLAY = "stream:play"
    RELAY_APPROVE = "relay:approve"  # committee validates each Relay reciter before air
    FAMILY_ROOM_CREATE = "family_room:create"
    REGIONAL_ROOM_CREATE = "regional_room:create"  # open the official room of a region
    CONNECT_MODERATE = "connect:moderate"  # reports, minor lives, room suspension, community bans
    SUBMISSION_CREATE = "submission:create"
    CONSENT_MANAGE = "consent:manage"
    SUBMISSION_EVALUATE = "submission:evaluate"
    COI_DECLARE = "coi:declare"
    RUBRIC_CONFIGURE = "rubric:configure"
    QUALIFICATION_DECIDE = "qualification:decide"
    PROFILE_PUBLIC_APPROVE = "profile_public:approve"
    QURAN_TEXT_APPROVE = "quran_text:approve"
    CONTENT_PUBLISH = "content:publish"
    CLIP_REVIEW = "clip:review"  # hear each video before it is published; verify talents
    COURSE_MANAGE = "course:manage"
    TEACHER_APPROVE = "teacher:approve"  # validate a teacher's profile and ijaza before they teach
    CERTIFICATE_ISSUE = "certificate:issue"
    SCHOOL_MANAGE = "school:manage"
    IMPACT_CREATE = "impact_project:create"  # a validated daara representative publishes needs
    IMPACT_VERIFY = "impact_project:verify"  # validate daaras and their needs before they appear
    ANALYTICS_AGGREGATE = "analytics:aggregate"
    USER_MANAGE = "user:manage"
    AUDIT_READ = "audit_log:read"
    DATA_EXPORT = "data:export"


_ALL_ROLES = set(Role)

ROLE_PERMISSIONS: dict[Role, set[P]] = {r: {P.EVENT_READ, P.STREAM_PLAY} for r in _ALL_ROLES}


def _grant(perm: P, *roles: Role) -> None:
    for r in roles:
        ROLE_PERMISSIONS[r].add(perm)


R = Role
_grant(P.EVENT_WRITE, R.ORGANIZER, R.PLATFORM_ADMIN)
_grant(P.EVENT_CANCEL, R.ORGANIZER, R.PLATFORM_ADMIN)
_grant(P.CAPACITY_PROPOSE, R.ORGANIZER, R.VENUE_MANAGER)
_grant(P.CAPACITY_APPROVE, R.VENUE_MANAGER)
_grant(P.QUOTA_CONFIGURE, R.ORGANIZER)
_grant(P.APPLICATION_CREATE, R.LISTENER, R.RECITER, R.GUARDIAN)
_grant(P.APPLICATION_ASSISTED, R.REGIONAL_COORD, R.EVENT_STAFF)
_grant(P.LOTTERY_RUN, R.ORGANIZER)
_grant(P.RESERVATION_CONFIRM, R.LISTENER, R.RECITER, R.GUARDIAN)
_grant(P.RESERVATION_LIST, R.REGIONAL_COORD, R.ORGANIZER, R.VENUE_MANAGER)
_grant(P.TICKET_SCAN, R.EVENT_STAFF)
_grant(P.SCAN_REVIEW, R.REGIONAL_COORD, R.ORGANIZER, R.VENUE_MANAGER, R.PLATFORM_ADMIN)
_grant(P.OCCUPANCY_DASHBOARD, R.REGIONAL_COORD, R.ORGANIZER, R.VENUE_MANAGER, R.SPONSOR, R.PLATFORM_ADMIN)
_grant(P.ALERT_EMERGENCY, R.REGIONAL_COORD, R.ORGANIZER, R.VENUE_MANAGER)
_grant(P.VENUE_APPLY, R.VENUE_MANAGER)
_grant(P.VENUE_APPROVE, R.REGIONAL_COORD, R.ORGANIZER)
_grant(P.VENUE_REPORT, R.VENUE_MANAGER, R.EVENT_STAFF)
_grant(P.STREAM_MANAGE, R.MEDIA_TEAM)
_grant(P.RELAY_APPROVE, R.COMMITTEE)
_grant(P.FAMILY_ROOM_CREATE, R.LISTENER, R.RECITER, R.GUARDIAN)
_grant(P.REGIONAL_ROOM_CREATE, R.REGIONAL_COORD, R.PLATFORM_ADMIN)
_grant(P.CONNECT_MODERATE, R.REGIONAL_COORD, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.SUBMISSION_CREATE, R.RECITER, R.GUARDIAN, R.SCHOOL_REP, R.TEACHER)
_grant(P.CONSENT_MANAGE, R.GUARDIAN)
_grant(P.SUBMISSION_EVALUATE, R.JUROR)
_grant(P.COI_DECLARE, R.JUROR, R.COMMITTEE)
_grant(P.RUBRIC_CONFIGURE, R.COMMITTEE)
_grant(P.QUALIFICATION_DECIDE, R.JUROR, R.COMMITTEE)
_grant(P.PROFILE_PUBLIC_APPROVE, R.COMMITTEE)
_grant(P.QURAN_TEXT_APPROVE, R.COMMITTEE)
_grant(P.CONTENT_PUBLISH, R.MEDIA_TEAM, R.COMMITTEE)
_grant(P.CLIP_REVIEW, R.MEDIA_TEAM, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.COURSE_MANAGE, R.TEACHER)
_grant(P.TEACHER_APPROVE, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.CERTIFICATE_ISSUE, R.TEACHER, R.COMMITTEE)
_grant(P.SCHOOL_MANAGE, R.SCHOOL_REP)
_grant(P.IMPACT_CREATE, R.SCHOOL_REP)
_grant(P.IMPACT_VERIFY, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.ANALYTICS_AGGREGATE, R.REGIONAL_COORD, R.ORGANIZER, R.VENUE_MANAGER, R.SPONSOR, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.USER_MANAGE, R.PLATFORM_ADMIN)
_grant(P.AUDIT_READ, R.ORGANIZER, R.COMMITTEE, R.PLATFORM_ADMIN)
_grant(P.DATA_EXPORT, R.ORGANIZER, R.PLATFORM_ADMIN)

# The platform admin sees and steers every operational area (person's request, 2026-12-21). Still kept for
# other roles on purpose: jury marks and conflicts, guardian consent, Quranic text approval, the lottery
# draw (four-eyes), capacity approval (the venue's own team), gate scanning, Relay reciters and public
# talent profiles (committee).
for _perm in (P.QUOTA_CONFIGURE, P.APPLICATION_ASSISTED, P.RESERVATION_LIST, P.ALERT_EMERGENCY, P.VENUE_APPROVE,
              P.STREAM_MANAGE, P.CONTENT_PUBLISH):
    _grant(_perm, R.PLATFORM_ADMIN)

# Roles the platform admin may not assign alone (matrix note 14).
ROLES_NEEDING_COMMITTEE_APPROVAL = {Role.COMMITTEE, Role.JUROR}


@dataclass(frozen=True)
class Target:
    """What the permission is checked against. All fields optional; platform-wide if empty."""

    event_id: str | None = None
    venue_id: str | None = None
    region: str | None = None
    competition_id: str | None = None
    school_id: str | None = None  # a daara or school


def scope_covers(assignment: RoleAssignment, target: Target) -> bool:
    st, sid = assignment.scope_type, assignment.scope_id
    if st == ScopeType.PLATFORM:
        return True
    if st == ScopeType.EVENT:
        return target.event_id is not None and sid == target.event_id
    if st == ScopeType.VENUE:
        return target.venue_id is not None and sid == target.venue_id
    if st == ScopeType.REGION:
        return target.region is not None and sid is not None and sid.lower() == target.region.lower()
    if st == ScopeType.COMPETITION:
        return target.competition_id is not None and sid == target.competition_id
    if st == ScopeType.SCHOOL:
        return target.school_id is not None and sid == target.school_id
    return False  # family scopes are not used yet


def has_permission(assignments: list[RoleAssignment], perm: P, target: Target | None = None) -> bool:
    target = target or Target()
    return any(perm in ROLE_PERMISSIONS[a.role] and scope_covers(a, target) for a in assignments)


def roles_with(perm: P) -> set[Role]:
    return {r for r, perms in ROLE_PERMISSIONS.items() if perm in perms}
