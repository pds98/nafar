import uuid
from datetime import date, datetime
from typing import Literal

from pydantic import AwareDatetime, BaseModel, ConfigDict, EmailStr, Field, model_validator

from app.models import (
    AllocationOutcome,
    AllocationRunStatus,
    ApplicationMode,
    ApplicationStatus,
    CapacityStatus,
    ClipStatus,
    CompetitionStatus,
    ConnectStatus,
    CourseLevel,
    CourseStatus,
    DaaraStatus,
    Decision,
    EnrollmentStatus,
    EventStatus,
    LiveStatus,
    MemberRole,
    NeedCategory,
    NeedStatus,
    PledgeStatus,
    PostStatus,
    RecitalAudience,
    RecitalBroadcast,
    RecitalStatus,
    RelayStatus,
    ReportReason,
    ReportStatus,
    ReportTarget,
    Riwaya,
    Role,
    RoomKind,
    RoomLiveStatus,
    RoomStatus,
    ScanDirection,
    ScanResult,
    ScopeType,
    SeatState,
    SensitiveActionKind,
    SensitiveActionStatus,
    SpeakPolicy,
    SpeakStatus,
    StepState,
    SubmissionStatus,
    TeacherStatus,
    TicketStatus,
    VenueKind,
    VenueStatus,
)
from app.phone import Phone


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# ---------------------------------------------------------------- auth / users
class RegisterIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=200)
    phone: Phone | None = None
    email: EmailStr | None = None
    password: str = Field(min_length=8, max_length=128)
    preferred_language: Literal["fr", "en", "ar", "wo"] = "fr"

    @model_validator(mode="after")
    def _contact(self):
        if not self.phone and not self.email:
            raise ValueError("phone or email is required")
        return self


class LoginIn(BaseModel):
    identifier: str  # phone or email
    password: str


class ForgotPasswordIn(BaseModel):
    identifier: str = Field(min_length=3, max_length=254)  # phone or email
    captcha_token: str | None = Field(default=None, max_length=2048)  # as in OtpRequestIn


class ForgotPasswordOut(BaseModel):
    channel: Literal["email", "sms"]
    # False while the server cannot send by this channel: the person asks the NAFAR team for a code.
    # Says nothing about whether the account exists.
    delivery_available: bool
    simulated_code: str | None = None  # dev only


class ResetPasswordIn(BaseModel):
    identifier: str = Field(min_length=3, max_length=254)
    code: str = Field(pattern=r"^[0-9]{6}$")
    new_password: str = Field(min_length=8, max_length=128)


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"
    is_new_user: bool | None = None


class OtpRequestIn(BaseModel):
    phone: Phone
    # Language of the app, used for the SMS when the number has no account yet.
    language: Literal["fr", "en", "ar", "wo"] | None = None
    # Cloudflare Turnstile token, required when the server has a bot check configured
    # (see GET /config/public). The apps get one from GET /captcha in a web view.
    captcha_token: str | None = Field(default=None, max_length=2048)


class PublicConfigOut(BaseModel):
    captcha_required: bool
    captcha_site_key: str | None
    simulated: dict[str, bool]
    contact_email: str | None = None  # where members write to the team


class OtpRequestOut(BaseModel):
    expires_at: datetime
    simulated: bool
    simulated_code: str | None = None  # dev only, while SMS is simulated


class OtpVerifyIn(BaseModel):
    phone: Phone
    code: str = Field(pattern=r"^[0-9]{6}$")
    full_name: str | None = Field(default=None, min_length=2, max_length=200)
    preferred_language: Literal["fr", "en", "ar", "wo"] = "fr"


class RoleOut(ORM):
    id: uuid.UUID | None = None
    role: Role
    scope_type: ScopeType
    scope_id: str | None


class UserOut(ORM):
    id: uuid.UUID
    full_name: str
    phone: str | None
    phone_verified_at: datetime | None = None
    email: str | None
    preferred_language: str
    has_password: bool = False  # false: signs in with a code only
    roles: list[RoleOut]


class AdminUserOut(BaseModel):
    id: uuid.UUID
    full_name: str
    phone: str | None
    email: str | None
    preferred_language: str
    created_at: datetime
    is_active: bool
    phone_verified: bool
    created_via_assisted: bool
    demo: bool  # fictional demo account (seed), never a real person
    region: str = ""
    country: str | None = None
    roles: list[RoleOut]


class AdminUsersOut(BaseModel):
    total: int  # real people only (demo accounts left out)
    last_24h: int
    last_7d: int
    matching: int  # with the search applied
    items: list[AdminUserOut]


class RoleAssignIn(BaseModel):
    user_id: uuid.UUID
    role: Role
    scope_type: ScopeType = ScopeType.PLATFORM
    scope_id: str | None = None


# ---------------------------------------------------------------- venues
class VenueIn(BaseModel):
    name: str = Field(min_length=2, max_length=200)
    kind: VenueKind
    city: str
    region: str
    country: str = Field(default="SN", min_length=2, max_length=2)
    latitude: float | None = Field(default=None, ge=-90, le=90)
    longitude: float | None = Field(default=None, ge=-180, le=180)
    max_capacity: int = Field(gt=0, le=200_000)
    accessibility_info: str | None = None


class VenueOut(ORM):
    id: uuid.UUID
    name: str
    kind: VenueKind
    city: str
    region: str
    country: str
    latitude: float | None
    longitude: float | None
    max_capacity: int
    accessibility_info: str | None
    status: VenueStatus


class NearbyIn(BaseModel):
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    radius_km: float = Field(default=25, gt=0, le=500)
    limit: int = Field(default=20, ge=1, le=100)


class NearbyVenueOut(VenueOut):
    distance_km: float


# ---------------------------------------------------------------- events
class EventIn(BaseModel):
    title: str = Field(min_length=3, max_length=200)
    description: str = ""
    starts_at: AwareDatetime
    ends_at: AwareDatetime | None = None
    registration_closes_at: AwareDatetime | None = None
    confirmation_window_hours: int = Field(default=48, ge=1, le=336)
    max_party_size: int = Field(default=6, ge=1, le=20)
    remote_participation_enabled: bool = True


class EventPatch(BaseModel):
    title: str | None = Field(default=None, min_length=3, max_length=200)
    description: str | None = None
    ends_at: AwareDatetime | None = None
    registration_closes_at: AwareDatetime | None = None
    confirmation_window_hours: int | None = Field(default=None, ge=1, le=336)
    max_party_size: int | None = Field(default=None, ge=1, le=20)


class CategoryIn(BaseModel):
    code: str = Field(pattern=r"^[a-z0-9_]{2,40}$")
    name: str
    quota_seats: int = Field(ge=0)
    priority: int = 100


class CategoryOut(ORM):
    id: uuid.UUID
    code: str
    name: str
    quota_seats: int
    held_seats: int
    priority: int


class EventSessionIn(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    label: str = Field(min_length=2, max_length=120)
    starts_at: AwareDatetime
    ends_at: AwareDatetime | None = None

    @model_validator(mode="after")
    def _ends_after_start(self):
        if self.ends_at is not None and self.ends_at <= self.starts_at:
            raise ValueError("ends_at must be after starts_at")
        return self


class EventSessionOut(ORM):
    id: uuid.UUID
    label: str
    starts_at: datetime
    ends_at: datetime | None


class EventVenueIn(BaseModel):
    venue_id: uuid.UUID
    session_id: uuid.UUID | None = None  # None: the event's own schedule
    approved_capacity: int = Field(ge=0)
    categories: list[CategoryIn] = Field(min_length=1)


class QuotaTransferIn(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    from_code: str = Field(pattern=r"^[a-z0-9_]{2,40}$")
    to_code: str = Field(pattern=r"^[a-z0-9_]{2,40}$")
    seats: int = Field(gt=0, le=200_000)
    reason: str = Field(min_length=5, max_length=500)


class EventVenueOut(ORM):
    event_venue_id: uuid.UUID
    session_id: uuid.UUID | None = None
    venue: VenueOut
    approved_capacity: int
    capacity_status: CapacityStatus
    held_seats: int
    categories: list[CategoryOut]


class EventOut(ORM):
    id: uuid.UUID
    title: str
    description: str
    starts_at: datetime
    ends_at: datetime | None
    status: EventStatus
    status_reason: str | None
    registration_closes_at: datetime | None
    confirmation_window_hours: int
    max_party_size: int
    remote_participation_enabled: bool
    sessions: list[EventSessionOut] = []
    venues: list[EventVenueOut] = []


class ReasonIn(BaseModel):
    reason: str = Field(min_length=5, max_length=2000)


class PostponeIn(ReasonIn):
    new_starts_at: AwareDatetime


class SensitiveActionOut(ORM):
    id: uuid.UUID
    kind: SensitiveActionKind
    event_id: uuid.UUID
    reason: str
    payload: dict
    status: SensitiveActionStatus
    requested_by: uuid.UUID
    decided_by: uuid.UUID | None
    created_at: datetime


class AlertIn(BaseModel):
    message: str = Field(min_length=5, max_length=480)
    event_venue_id: uuid.UUID | None = None


# ---------------------------------------------------------------- applications & tickets
class ApplicationIn(BaseModel):
    mode: ApplicationMode
    event_venue_id: uuid.UUID | None = None
    category_code: str | None = None
    party_size: int = Field(default=1, ge=1, le=20)
    accessibility_needs: str | None = Field(default=None, max_length=1000)

    @model_validator(mode="after")
    def _consistency(self):
        if self.mode == ApplicationMode.PHYSICAL and not self.event_venue_id:
            raise ValueError("event_venue_id is required for physical attendance")
        if self.mode == ApplicationMode.REMOTE and (self.event_venue_id or self.category_code):
            raise ValueError("remote participation does not take a venue or category")
        return self


class AssistedOtpIn(BaseModel):
    event_venue_id: uuid.UUID
    phone: Phone
    language: Literal["fr", "en", "ar", "wo"] | None = None  # language of the SMS, chosen with the person


class AssistedOtpOut(BaseModel):
    expires_at: datetime
    simulated: bool
    simulated_code: str | None = None  # only returned while SMS is simulated (dev / demo)


class AssistedApplicationIn(ApplicationIn):
    phone: Phone
    full_name: str = Field(min_length=2, max_length=200)
    otp_code: str = Field(pattern=r"^[0-9]{6}$")


class ApplicationOut(ORM):
    id: uuid.UUID
    event_id: uuid.UUID
    user_id: uuid.UUID
    mode: ApplicationMode
    event_venue_id: uuid.UUID | None
    category_code: str | None = None
    party_size: int
    accessibility_needs: str | None
    status: ApplicationStatus
    lottery_rank: int | None
    waitlist_position: int | None = None
    confirm_deadline: datetime | None
    created_at: datetime


class TicketOut(BaseModel):
    id: uuid.UUID
    application_id: uuid.UUID
    event_id: uuid.UUID
    event_venue_id: uuid.UUID
    seat_index: int
    status: TicketStatus
    qr_payload: str
    # 8-character code sent by SMS, valid for the whole party (one entry per person).
    backup_code: str | None = None
    # Arrival wave: come to this gate in this time slot (None: at the opening).
    arrival_gate: str | None = None
    arrival_from: datetime | None = None
    arrival_until: datetime | None = None


# ---------------------------------------------------------------- allocation
class CommitIn(BaseModel):
    entropy_source: str | None = Field(default=None, max_length=300)


class CommitOut(BaseModel):
    run_id: uuid.UUID
    seed_hash: str
    algorithm_version: str
    entropy_source: str | None = None


class DrawIn(BaseModel):
    public_entropy: str | None = Field(default=None, max_length=200)


class AllocationResultOut(BaseModel):
    rank: int
    application_id_hash: str
    category_code: str
    party_size: int
    outcome: AllocationOutcome


class AllocationRunOut(BaseModel):
    id: uuid.UUID
    event_venue_id: uuid.UUID
    status: AllocationRunStatus
    algorithm_version: str
    seed_hash: str
    seed: str | None
    public_entropy: str | None
    entropy_source: str | None
    entries_digest: str | None
    committed_by_differs_from_drawer: bool
    results_digest: str | None
    draw_quotas: dict[str, int] | None = None
    draw_capacity: int | None = None
    draw_category_order: list[str] | None = None
    committed_at: datetime
    drawn_at: datetime | None
    results: list[AllocationResultOut]
    verification: str


# ---------------------------------------------------------------- scans & dashboards
class ScanIn(BaseModel):
    """Either the QR payload, or the 8-character SMS backup code typed by staff."""

    scan_id: uuid.UUID
    qr_payload: str | None = Field(default=None, max_length=200)
    code: str | None = Field(default=None, max_length=20)
    direction: ScanDirection
    device_id: str = Field(min_length=1, max_length=80)
    scanned_at: datetime | None = None
    # Offline sync only: what the device decided at the gate. A scan the device accepted but the
    # server rejects is flagged for a supervisor (the person probably went in).
    local_result: ScanResult | None = None

    @model_validator(mode="after")
    def _one_credential(self) -> "ScanIn":
        if (self.qr_payload is None) == (self.code is None):
            raise ValueError("Send exactly one of qr_payload or code")
        return self


class ScanBatchIn(BaseModel):
    event_venue_id: uuid.UUID
    scans: list[ScanIn] = Field(max_length=5000)


class ScanOut(BaseModel):
    scan_id: uuid.UUID
    result: ScanResult
    ticket_id: uuid.UUID | None
    replayed: bool = False
    method: str = "qr"
    # An offline scan the server could not accept: the holder may be inside, a supervisor must check.
    flagged: bool = False


class ScanConflictOut(BaseModel):
    scan_id: uuid.UUID
    ticket_id: uuid.UUID | None
    direction: ScanDirection
    result: ScanResult
    method: str
    device_id: str
    scanned_at: datetime
    received_at: datetime
    reviewed: bool
    review_note: str | None
    can_review: bool = False  # whether the caller may close it (scan:review)


class ScanReviewIn(BaseModel):
    note: str = Field(min_length=3, max_length=500)


class GateOut(BaseModel):
    """A venue entrance the current staff member may control."""

    event_venue_id: uuid.UUID
    event_title: str
    venue_name: str
    city: str
    starts_at: datetime


class SigningKeyOut(BaseModel):
    algorithm: str = "Ed25519"
    key_id: str
    public_key: str  # base64url, raw 32 bytes


class WaveIn(BaseModel):
    gate: str = Field(min_length=1, max_length=40)
    starts_at: AwareDatetime
    ends_at: AwareDatetime
    capacity: int = Field(ge=1, le=100000)


class WaveOut(ORM):
    id: uuid.UUID
    gate: str
    starts_at: datetime
    ends_at: datetime
    capacity: int
    assigned: int


class DoorIn(BaseModel):
    """`auto`: computed from the people inside. Otherwise the venue team decides."""

    status: Literal["auto", "open", "full", "closed"]
    message: str = Field(default="", max_length=280)


class ScreeningIn(BaseModel):
    screening: bool


class TonightVenueOut(BaseModel):
    """Aggregates only: never a name or a ticket."""

    event_venue_id: uuid.UUID
    session_id: uuid.UUID | None
    name: str
    city: str
    region: str
    kind: str
    latitude: float | None
    longitude: float | None
    screening: bool  # partner centre with a giant screen
    door: Literal["open", "filling", "full", "closed"]
    door_setting: Literal["auto", "open", "full", "closed"] = "auto"  # set by the venue team, or automatic
    sold_out: bool  # every seat is taken: without a ticket, do not come
    fill_percent: int  # people inside, in steps of 5 %
    message: str
    updated_at: datetime | None


class TonightOut(BaseModel):
    event_id: uuid.UUID
    title: str
    starts_at: datetime
    venues: list[TonightVenueOut]
    remote_enabled: bool
    live_session_id: uuid.UUID | None  # "watch from here"
    live_on_air: bool


class OccupancyOut(BaseModel):
    event_venue_id: uuid.UUID
    approved_capacity: int
    applications: int
    applied_seats: int
    selected_pending_seats: int
    confirmed_seats: int
    waitlisted_seats: int
    checked_in_present: int
    entries: int
    exits: int
    estimated_attendance: int | None
    remote_registrations: int


class EstimateIn(BaseModel):
    estimated_attendance: int = Field(ge=0)


class ManifestOut(BaseModel):
    """Signed staff list for offline gates.

    `payload` is a JSON string, signed as-is (no re-serialisation on the device):
    {"format", "event_venue_id", "generated_at", "valid_tickets": [ids], "revoked_tickets": [ids],
     "codes": [{"hash": pbkdf2 hex, "tickets": [ids by seat]}], "code_iterations"}.
    Verify `signature` (Ed25519, base64url) with the key from GET /tickets/signing-key.
    """

    format: str = "nafar-manifest-v2"
    key_id: str
    payload: str
    signature: str


# ---------------------------------------------------------------- live (increment 5)
class LiveSessionIn(BaseModel):
    title: str = Field(min_length=2, max_length=200)
    scheduled_at: AwareDatetime


class RelaySegmentIn(BaseModel):
    city: str = Field(min_length=2, max_length=120)
    country: str = Field(pattern=r"^[A-Z]{2}$")
    reciter_name: str = Field(min_length=2, max_length=200)
    scheduled_at: AwareDatetime | None = None


class RelaySegmentOut(ORM):
    id: uuid.UUID
    position: int
    city: str
    country: str
    reciter_name: str
    scheduled_at: datetime | None
    status: RelayStatus
    approved: bool
    started_at: datetime | None
    ended_at: datetime | None


class LiveSessionOut(BaseModel):
    id: uuid.UUID
    event_id: uuid.UUID
    title: str
    status: LiveStatus
    scheduled_at: datetime
    started_at: datetime | None
    ended_at: datetime | None
    recitation_active: bool
    provider: str
    # Public program: approved segments only (the control room and the committee also see the others).
    relay: list[RelaySegmentOut]
    # What the caller may do (always false for anonymous listeners).
    can_manage: bool = False
    can_approve_relay: bool = False


class RecitationIn(BaseModel):
    active: bool


class IngestOut(BaseModel):
    """Where the venue's encoder sends the live (secret: treat like a password)."""

    rtmps_url: str
    rtmps_key: str
    srt_url: str
    srt_stream_id: str
    srt_passphrase: str
    webrtc_url: str = ""  # WHIP: the host's phone publishes here (recitals sent from the app)


class RenditionOut(BaseModel):
    name: str
    kind: Literal["audio", "video", "webrtc"]
    kbps: int
    url: str


class PlaybackOut(BaseModel):
    """Short-lived signed access to the stream. Renew before `expires_at` (same viewer id)."""

    token: str
    expires_at: datetime
    master_url: str
    renditions: list[RenditionOut]
    simulated: bool
    webrtc_url: str | None = None  # WHEP: set when the host sends from their phone (play with WebRTC)


class PlaybackIn(BaseModel):
    renew: str | None = Field(default=None, max_length=300)  # previous token: keeps the viewer id


class HeartbeatIn(BaseModel):
    token: str = Field(max_length=300)
    country: str | None = Field(default=None, pattern=r"^[A-Z]{2}$")


class LiveStateOut(BaseModel):
    """What every screen shows, polled every few seconds.

    During a recitation `audience` is null (counters are hidden); the constellation (`lights`)
    stays, silently. Public numbers are rounded down (0 means fewer than ten).
    """

    session_id: uuid.UUID
    status: LiveStatus
    recitation_active: bool
    on_air: RelaySegmentOut | None
    next: RelaySegmentOut | None
    lights: int | None
    audience: int | None
    generated_at: datetime


class LightOut(BaseModel):
    lit: bool
    lights: int | None


class RecitalLightOut(LightOut):
    sparkles: int | None = None  # running total of taps: lights twinkling over the picture


class LightIn(BaseModel):
    """Taps on the Light button gathered by the app (sent every second or so)."""
    taps: int = Field(default=1, ge=1, le=50)


class DashboardVenueOut(BaseModel):
    event_venue_id: uuid.UUID
    venue_name: str
    city: str
    kind: VenueKind
    approved_capacity: int
    applications: int
    confirmed_seats: int
    checked_in_present: int
    estimated_attendance: int | None


class DashboardLiveOut(BaseModel):
    session_id: uuid.UUID
    title: str
    status: LiveStatus
    recitation_active: bool
    audience: int | None  # exact estimate for organisers (not rounded)
    audience_by_country: dict[str, int]  # only countries above the privacy threshold


class DashboardOut(BaseModel):
    """Organiser board: requests, confirmed, present, estimated online audience (no personal data)."""

    event_id: uuid.UUID
    generated_at: datetime
    applications: int
    confirmed_seats: int
    checked_in_present: int
    # Event-wide figures (null, and `live` empty, for someone who only sees some venues).
    event_wide: bool
    remote_registrations: int | None
    lights: int | None
    venues: list[DashboardVenueOut]
    live: list[DashboardLiveOut]


class ChecklistItemOut(BaseModel):
    item: str
    label: str
    done: bool
    note: str | None
    checked_at: datetime | None


class ChecklistItemIn(BaseModel):
    done: bool
    note: str | None = Field(default=None, max_length=500)


# ------------------------------------------------------------------ talents and jury (increment 6)
class CriterionIn(BaseModel):
    code: str = Field(pattern=r"^[a-z][a-z0-9_]{1,39}$")
    label: str = Field(min_length=2, max_length=200)
    description: str = Field(default="", max_length=1000)
    max_points: int = Field(ge=1, le=100)
    weight: int = Field(default=1, ge=1, le=10)


class CriterionOut(ORM):
    code: str
    label: str
    description: str
    max_points: int
    weight: int


class CompetitionIn(BaseModel):
    title: str = Field(min_length=3, max_length=200)
    description: str = Field(default="", max_length=4000)
    riwaya: Riwaya
    closes_at: AwareDatetime
    min_age: int | None = Field(default=None, ge=3, le=120)
    max_age: int | None = Field(default=None, ge=3, le=120)
    jurors_per_submission: int = Field(default=3, ge=1, le=9)

    @model_validator(mode="after")
    def _ages(self):
        if self.min_age is not None and self.max_age is not None and self.min_age > self.max_age:
            raise ValueError("min_age must not exceed max_age")
        return self


class CompetitionOut(ORM):
    id: uuid.UUID
    title: str
    description: str
    riwaya: Riwaya
    status: CompetitionStatus
    closes_at: datetime
    min_age: int | None
    max_age: int | None
    jurors_per_submission: int
    criteria: list[CriterionOut]
    judging_started_at: datetime | None
    published_at: datetime | None


class JurorOut(BaseModel):
    user_id: uuid.UUID
    full_name: str
    assigned: int
    evaluated: int


class CompetitionAdminOut(CompetitionOut):
    submissions_by_status: dict[str, int]
    jurors: list[JurorOut]
    missing_juror_slots: int


class JurorIn(BaseModel):
    """The account to name as juror: its id, or the phone (E.164) or e-mail it signs in with."""

    user_id: uuid.UUID | None = None
    contact: str | None = Field(default=None, min_length=5, max_length=254)

    @model_validator(mode="after")
    def _one(self):
        if (self.user_id is None) == (self.contact is None):
            raise ValueError("give user_id or contact")
        return self


class ConsentIn(BaseModel):
    """The parent or guardian ticks the consent text of this version (shown in the app)."""

    accepted: Literal[True]
    text_version: str = Field(min_length=1, max_length=20)


class CandidateIn(BaseModel):
    is_self: bool
    full_name: str = Field(min_length=2, max_length=200)
    birth_date: date
    region: str = Field(min_length=2, max_length=100)
    consent: ConsentIn | None = None


class CandidateOut(BaseModel):
    id: uuid.UUID
    is_self: bool
    full_name: str
    birth_date: date
    region: str
    is_minor: bool
    consent_active: bool
    consent_granted_at: datetime | None


class SubmissionIn(BaseModel):
    candidate_id: uuid.UUID
    riwaya: Riwaya


class MySubmissionOut(BaseModel):
    id: uuid.UUID
    competition_id: uuid.UUID
    competition_title: str
    competition_status: CompetitionStatus
    candidate_id: uuid.UUID
    candidate_name: str
    riwaya: Riwaya
    status: SubmissionStatus
    status_reason: str | None
    upload_url: str | None  # tus endpoint while uploading
    upload_offset: int | None
    upload_length: int | None
    created_at: datetime
    # Only once the committee has published the results (never marks before that).
    decision: Decision | None = None
    mean_total: float | None = None
    feedback: list[str] | None = None


class JuryAssignmentOut(BaseModel):
    """Everything a juror receives: no name, no region, no age, no account, no file metadata."""

    id: uuid.UUID
    anon_code: str
    competition_id: uuid.UUID
    competition_title: str
    riwaya: Riwaya
    criteria: list[CriterionOut]
    duration_s: float | None
    peaks: list[int]
    audio_url: str
    evaluation: "EvaluationOut | None"


class EvaluationIn(BaseModel):
    scores: dict[str, int]
    feedback: str = Field(min_length=10, max_length=2000)


class EvaluationOut(BaseModel):
    scores: dict[str, int]
    total: float
    feedback: str
    submitted_at: datetime


class RecuseIn(BaseModel):
    reason: Literal["recognised_voice", "conflict"]


class ConflictIn(BaseModel):
    person_name: str = Field(min_length=2, max_length=200)
    relation: str = Field(min_length=2, max_length=100)


class ConflictOut(BaseModel):
    id: uuid.UUID
    person_name: str
    relation: str
    created_at: datetime
    reviewed: bool


class ConflictAdminOut(ConflictOut):
    juror_user_id: uuid.UUID
    juror_name: str
    matched_candidate_id: uuid.UUID | None
    reviewed_at: datetime | None


class ConflictReviewIn(BaseModel):
    matched_candidate_id: uuid.UUID | None  # null: no candidate concerned


class CandidateIdentityOut(BaseModel):
    """Committee only (to match conflict declarations); never served to jurors."""

    candidate_id: uuid.UUID
    full_name: str
    region: str
    birth_year: int


class ResultRowOut(BaseModel):
    submission_id: uuid.UUID
    anon_code: str
    status: SubmissionStatus
    evaluations: int
    expected: int
    mean_total: float | None
    spread: float | None  # highest minus lowest total: large gaps deserve a discussion
    criteria_means: dict[str, float]
    decision: Decision | None
    decision_note: str | None


class DuplicateReviewIn(BaseModel):
    accept: bool  # true: a genuine new audition; false: a copy, refused


class DecisionIn(BaseModel):
    decision: Decision
    note: str = Field(min_length=3, max_length=2000)


JuryAssignmentOut.model_rebuild()


# ---------------------------------------------------------------- Nafar Academy
Language = Literal["fr", "en", "ar", "wo"]


class SurahOut(BaseModel):
    number: int
    name_ar: str
    name_translit: str
    ayahs: int  # in the requested riwaya's counting


class TeacherProfileIn(BaseModel):
    display_name: str = Field(min_length=2, max_length=120)
    bio: str = Field(default="", max_length=2000)
    riwayat: list[Riwaya] = Field(min_length=1, max_length=2)
    ijaza: str = Field(default="", max_length=2000)
    languages: list[Language] = Field(min_length=1, max_length=4)


class TeacherProfileOut(ORM):
    user_id: uuid.UUID
    display_name: str
    bio: str
    riwayat: list[Riwaya]
    ijaza: str
    languages: list[str]
    status: TeacherStatus
    review_note: str
    reviewed_at: datetime | None
    created_at: datetime


class TeacherReviewIn(BaseModel):
    status: Literal["approved", "rejected", "suspended"]
    note: str = Field(default="", max_length=1000)


class CourseStepIn(BaseModel):
    surah: int = Field(ge=1, le=114)
    ayah_from: int = Field(ge=1)
    ayah_to: int = Field(ge=1)


class CourseStepOut(ORM):
    id: uuid.UUID
    position: int
    surah: int
    ayah_from: int
    ayah_to: int


class CourseIn(BaseModel):
    title: str = Field(min_length=3, max_length=200)
    description: str = Field(default="", max_length=4000)
    riwaya: Riwaya
    level: CourseLevel
    language: Language
    mode: str = Field(default="", max_length=120)
    min_age: int | None = Field(default=None, ge=4, le=120)
    max_age: int | None = Field(default=None, ge=4, le=120)
    max_learners: int = Field(default=30, ge=1, le=500)

    @model_validator(mode="after")
    def _ages(self):
        if self.min_age is not None and self.max_age is not None and self.min_age > self.max_age:
            raise ValueError("min_age must not exceed max_age")
        return self


class CourseOut(ORM):
    id: uuid.UUID
    teacher_user_id: uuid.UUID
    teacher_name: str
    title: str
    description: str
    riwaya: Riwaya
    level: CourseLevel
    language: str
    mode: str
    min_age: int | None
    max_age: int | None
    max_learners: int
    seats_left: int
    status: CourseStatus
    steps: list[CourseStepOut]
    published_at: datetime | None


class LearnerIn(BaseModel):
    is_self: bool
    full_name: str = Field(min_length=2, max_length=200)
    birth_date: date


class LearnerOut(BaseModel):
    id: uuid.UUID
    is_self: bool
    full_name: str
    birth_date: date
    is_minor: bool


class EnrollIn(BaseModel):
    learner_id: uuid.UUID
    consent: ConsentIn | None = None  # required for a minor, given by the parent or guardian


class StepProgressOut(BaseModel):
    step_id: uuid.UUID
    state: StepState | None  # None: not started
    teacher_note: str = ""
    validated_at: datetime | None = None
    next_review_at: datetime | None = None
    review_due: bool = False


class EnrollmentOut(BaseModel):
    id: uuid.UUID
    status: EnrollmentStatus
    course: CourseOut
    learner: LearnerOut
    progress: list[StepProgressOut]
    created_at: datetime


class StepStateIn(BaseModel):
    state: Literal["learning", "ready"]


class ReviewIn(BaseModel):
    result: Literal["good", "hard"]


class TeacherValidateIn(BaseModel):
    note: str = Field(default="", max_length=500)


class TeacherRevisitIn(BaseModel):
    note: str = Field(min_length=1, max_length=500)


class TeachingLearnerOut(BaseModel):
    """What a teacher sees of a learner: a name and whether a parent manages the account. No contact data."""

    enrollment_id: uuid.UUID
    learner_name: str
    is_minor: bool
    progress: list[StepProgressOut]
    enrolled_at: datetime


class TeachingCourseOut(BaseModel):
    course: CourseOut
    learners: list[TeachingLearnerOut]


# ---------------------------------------------------------------- Nafar Connect
Country = Field(default=None, pattern=r"^[A-Z]{2}$")


class ConnectProfileIn(BaseModel):
    display_name: str = Field(min_length=2, max_length=80)
    region: str = Field(default="", max_length=100)
    country: str | None = Country
    adult: bool  # "I am 18 or older": children never have their own community account
    rules_version: str = Field(max_length=20)


class ConnectProfileOut(ORM):
    user_id: uuid.UUID
    display_name: str
    region: str
    country: str | None
    rules_version: str
    status: ConnectStatus
    status_reason: str
    created_at: datetime


class RoomIn(BaseModel):
    kind: RoomKind
    name: str = Field(min_length=3, max_length=120)
    description: str = Field(default="", max_length=1000)
    language: Language
    region: str | None = Field(default=None, min_length=2, max_length=100)
    country: str | None = Country
    is_private: bool = False  # family rooms are always private, regional rooms always public
    members_can_host: bool = False


class RoomUpdateIn(BaseModel):
    name: str = Field(min_length=3, max_length=120)
    description: str = Field(default="", max_length=1000)
    language: Language
    members_can_host: bool = False


class RoomOut(BaseModel):
    """`member_count` is shown on the room itself; lists never sort by it."""

    id: uuid.UUID
    kind: RoomKind
    name: str
    description: str
    language: str
    region: str | None
    country: str | None
    is_private: bool
    members_can_host: bool
    status: RoomStatus
    status_reason: str
    member_count: int
    live_now: bool
    my_role: MemberRole | None
    invite_code: str | None  # only for the room's owner and moderators
    created_at: datetime


class JoinIn(BaseModel):
    invite_code: str | None = Field(default=None, max_length=16)


class RoomMemberOut(BaseModel):
    """Display name and region only: never a phone number."""

    user_id: uuid.UUID
    display_name: str
    region: str
    role: MemberRole
    joined_at: datetime


class MemberRoleIn(BaseModel):
    role: Literal["moderator", "member"]


class ModerationNoteIn(BaseModel):
    reason: str = Field(default="", max_length=500)


class PostIn(BaseModel):
    body: str = Field(min_length=1, max_length=1000)


class PostOut(BaseModel):
    id: uuid.UUID
    room_id: uuid.UUID
    author_id: uuid.UUID
    author_name: str
    body: str  # empty when removed
    status: PostStatus
    likes: int
    liked_by_me: bool
    mine: bool
    created_at: datetime


class LikeOut(BaseModel):
    liked: bool
    likes: int | None  # None during a recitation: no counter is shown


class RoomLiveIn(BaseModel):
    title: str = Field(min_length=3, max_length=200)
    scheduled_at: AwareDatetime
    features_minor: bool = False
    consent: ConsentIn | None = None  # required when a child appears, from their parent or guardian


class RoomLiveOut(BaseModel):
    """Counters are null during a recitation: only the silent Light remains."""

    id: uuid.UUID
    room_id: uuid.UUID
    room_name: str
    host_id: uuid.UUID
    host_name: str
    title: str
    scheduled_at: datetime
    status: RoomLiveStatus
    features_minor: bool
    review_note: str
    recitation_active: bool
    started_at: datetime | None
    ended_at: datetime | None
    viewers: int | None
    likes: int | None
    lights: int | None
    liked_by_me: bool
    lit_by_me: bool
    can_host: bool  # this person drives the live (host)
    can_moderate: bool  # this person may end it (room or platform moderator)
    simulated: bool


class RoomLiveReviewIn(BaseModel):
    approve: bool
    note: str = Field(default="", max_length=500)


class ReportIn(BaseModel):
    target_type: ReportTarget
    target_id: uuid.UUID
    reason: ReportReason
    note: str = Field(default="", max_length=500)


class ReportOut(BaseModel):
    id: uuid.UUID
    target_type: ReportTarget
    target_id: uuid.UUID
    room_id: uuid.UUID
    room_name: str
    reason: ReportReason
    note: str
    status: ReportStatus
    reports_on_target: int
    excerpt: str  # the reported post, live title, room name or member name, for the moderator
    review_note: str
    created_at: datetime
    reviewed_at: datetime | None


class ReportReviewIn(BaseModel):
    action: Literal["dismiss", "remove_post", "restore_post", "end_live", "remove_member", "suspend_room",
                    "ban_user"]
    note: str = Field(default="", max_length=500)


class RoomStatusIn(BaseModel):
    status: Literal["active", "suspended"]
    reason: str = Field(default="", max_length=500)


class ConnectBanIn(BaseModel):
    banned: bool
    reason: str = Field(default="", max_length=500)


# ---------------------------------------------------------------- Nafar Impact
class DaaraIn(BaseModel):
    """Proposed by an adult who represents the daara. No child's name or photo, ever."""

    name: str = Field(min_length=3, max_length=160)
    region: str = Field(min_length=2, max_length=100)
    city: str = Field(min_length=2, max_length=100)
    description: str = Field(default="", max_length=3000)
    riwayat: list[Riwaya] = Field(default_factory=list, max_length=2)
    languages: list[Language] = Field(default_factory=list, max_length=4)
    learners_count: int = Field(default=0, ge=0, le=5000)
    teachers_count: int = Field(default=0, ge=0, le=500)
    adult_confirmed: bool
    charter_version: str = Field(max_length=20)


class DaaraOut(BaseModel):
    id: uuid.UUID
    name: str
    region: str
    city: str
    description: str
    riwayat: list[Riwaya]
    languages: list[str]
    learners_count: int
    teachers_count: int
    status: DaaraStatus
    review_note: str  # empty for the public
    open_needs: int
    is_mine: bool
    created_at: datetime
    reviewed_at: datetime | None


class DaaraReviewIn(BaseModel):
    status: Literal["approved", "rejected", "suspended"]
    note: str = Field(default="", max_length=1000)


class NeedIn(BaseModel):
    title: str = Field(min_length=3, max_length=160)
    description: str = Field(default="", max_length=3000)
    category: NeedCategory
    target_xof: int = Field(ge=1000, le=50_000_000)
    learners_helped: int = Field(default=0, ge=0, le=5000)


class NeedOut(BaseModel):
    id: uuid.UUID
    daara_id: uuid.UUID
    daara_name: str
    region: str
    city: str
    title: str
    description: str
    category: NeedCategory
    target_xof: int
    pledged_xof: int  # simulated promises
    learners_helped: int
    status: NeedStatus
    review_note: str  # empty for the public
    report: str
    is_mine: bool  # the caller represents this daara
    created_at: datetime
    opened_at: datetime | None
    closed_at: datetime | None


class DaaraDetailOut(BaseModel):
    daara: DaaraOut
    needs: list[NeedOut]


class NeedReviewIn(BaseModel):
    status: Literal["open", "rejected", "closed"]
    note: str = Field(default="", max_length=1000)


class NeedCloseIn(BaseModel):
    report: str = Field(min_length=20, max_length=3000)


class PledgeIn(BaseModel):
    amount_xof: int = Field(ge=500, le=5_000_000)


class PledgeOut(BaseModel):
    id: uuid.UUID
    amount_xof: int
    status: PledgeStatus
    simulated: bool
    need: NeedOut
    created_at: datetime
    cancelled_at: datetime | None


class ImpactSummaryOut(BaseModel):
    """Platform-wide totals only (no per-daara comparison)."""

    daaras: int
    open_needs: int
    closed_needs: int
    pledged_xof: int
    simulated: bool


# ---------------------------------------------------------------- Nafar Watch: videos
class ClipIn(BaseModel):
    title: str = Field(min_length=3, max_length=160)
    description: str = Field(default="", max_length=1000)
    riwaya: Riwaya
    surah: int | None = Field(default=None, ge=1, le=114)
    ayah_from: int | None = Field(default=None, ge=1, le=286)
    ayah_to: int | None = Field(default=None, ge=1, le=286)
    region: str = Field(default="", max_length=100)
    upload_length: int = Field(gt=0)
    features_minor: bool = False
    consent: ConsentIn | None = None  # required when a child appears: parent, guardian or teacher
    private: bool = False  # kept for the author only (no review); can be made public later
    in_talents: bool = False  # also shown on the Talents page once published

    @model_validator(mode="after")
    def _ayahs(self):
        if (self.ayah_from or self.ayah_to) and self.surah is None:
            raise ValueError("Give the surah of the verses")
        if self.ayah_from and self.ayah_to and self.ayah_from > self.ayah_to:
            raise ValueError("ayah_from must not be after ayah_to")
        return self


class ClipVisibilityIn(BaseModel):
    private: bool


class ClipTalentsIn(BaseModel):
    in_talents: bool


class QuotaOut(BaseModel):
    used_bytes: int
    quota_bytes: int
    uploads_paused: bool  # the server is short of disk space: try again later


class ClipOut(BaseModel):
    """Views and likes are shown: a clip is a replay, never a recitation in progress. No ranking:
    feeds are ordered by time only."""

    id: uuid.UUID
    author_id: uuid.UUID
    author_name: str
    author_verified: bool
    title: str
    description: str
    riwaya: Riwaya
    surah: int | None
    surah_name: str | None
    ayah_from: int | None
    ayah_to: int | None
    region: str
    features_minor: bool
    audio_only: bool
    duration_s: float | None
    status: ClipStatus
    status_reason: str
    video_url: str | None  # signed, short-lived; None until published (or for its author once processed)
    poster_url: str | None
    views: int
    likes: int
    comments: int
    liked_by_me: bool
    saved_by_me: bool
    following_author: bool
    can_manage: bool
    published_at: datetime | None
    created_at: datetime
    recital_id: uuid.UUID | None = None  # the replay (or a highlight) of this recital
    kind: Literal["upload", "replay", "highlight"] = "upload"
    private: bool = False
    in_talents: bool = False


class ClipCreatedOut(BaseModel):
    clip: ClipOut
    upload_url: str  # tus: PATCH the pieces here


class ClipReviewIn(BaseModel):
    decision: Literal["publish", "reject", "remove"]
    note: str = Field(default="", max_length=500)


class ClipReportIn(BaseModel):
    reason: ReportReason
    note: str = Field(default="", max_length=500)


class CommentIn(BaseModel):
    body: str = Field(min_length=1, max_length=500)


class CommentOut(BaseModel):
    id: uuid.UUID
    user_id: uuid.UUID
    display_name: str
    body: str
    created_at: datetime
    can_delete: bool


class CountOut(BaseModel):
    active: bool
    count: int


class CreatorOut(BaseModel):
    user_id: uuid.UUID
    display_name: str
    region: str
    bio: str
    verified: bool
    discovered_note: str
    followers: int
    clips: int
    following: bool
    is_me: bool
    blocked: bool = False  # by me


class TalentOut(BaseModel):
    """A person on the Talents page, with their latest talent videos."""

    creator: CreatorOut
    clips: list[ClipOut]
    latest_at: datetime  # pass the last one as `before` for the next page


class CreatorUpdateIn(BaseModel):
    bio: str = Field(default="", max_length=600)


class CreatorVerifyIn(BaseModel):
    verified: bool
    discovered_note: str = Field(default="", max_length=200)


# ---------------------------------------------------------------- Nafar Watch: live recitals
class RecitalIn(BaseModel):
    title: str = Field(min_length=3, max_length=160)
    description: str = Field(default="", max_length=1000)
    scheduled_at: AwareDatetime
    riwaya: Riwaya
    audience: RecitalAudience = RecitalAudience.PUBLIC
    capacity: int = Field(ge=1, le=50000)
    speak_policy: SpeakPolicy = SpeakPolicy.REQUEST
    broadcast: RecitalBroadcast = RecitalBroadcast.PHONE
    keep_replay: bool = False  # encoder only: recorded, then reviewed by the team before publication


class RecitalSettingsIn(BaseModel):
    """Everything optional: only what is given changes."""

    title: str | None = Field(default=None, min_length=3, max_length=160)
    capacity: int | None = Field(default=None, ge=1, le=50000)
    audience: RecitalAudience | None = None
    speak_policy: SpeakPolicy | None = None
    entries_closed: bool | None = None
    slow_mode_s: int | None = Field(default=None, ge=0, le=600)
    blocked_words: list[str] | None = Field(default=None, max_length=100)


class RecitalOut(BaseModel):
    """During a recitation `seats_taken` is null (no counter), only the silent Lights remain."""

    id: uuid.UUID
    host_id: uuid.UUID
    host_name: str
    title: str
    description: str
    scheduled_at: datetime
    riwaya: Riwaya
    audience: RecitalAudience
    capacity: int
    seats_taken: int | None
    waiting: int | None  # host and moderators only
    speak_policy: SpeakPolicy
    status: RecitalStatus
    recitation_active: bool
    entries_closed: bool
    slow_mode_s: int
    blocked_words: list[str] | None  # host and moderators only
    invite_code: str | None  # host and moderators only
    lights: int | None
    lit_by_me: bool
    sparkles: int | None = None
    # People with the live open right now (the host not counted). Null when not on air, and for the
    # audience during a recitation (no counter).
    online: int | None = None
    host_mic: bool = True  # what the host turned on, when sending from their phone
    host_camera: bool = True
    my_seat: SeatState | None
    my_speak_status: SpeakStatus | None
    can_host: bool
    can_moderate: bool
    can_end: bool = False  # the host, or the platform's moderators
    ended_by_moderator: bool = False
    started_at: datetime | None
    ended_at: datetime | None
    simulated: bool
    broadcast: RecitalBroadcast = RecitalBroadcast.PHONE
    keep_replay: bool = False
    replay_state: str | None = None  # host and moderators only
    replay_clip_id: uuid.UUID | None = None  # once the team published the replay
    cohost_id: uuid.UUID | None = None  # shown to everyone once accepted; to the host and invitee before
    cohost_name: str = ""
    cohost_accepted: bool = False
    is_cohost: bool = False  # I am the accepted co-host
    cohost_invited_me: bool = False  # the host asked me to co-host, waiting for my answer
    my_invite_note: str = ""  # the host's word with my invitation to the stage
    contest_invite: bool = False  # the invitation to the stage is for a contest
    my_surprise_from: str = ""  # my invitation (or my place on stage) is a Surprise from there


class RecitalJoinIn(BaseModel):
    invite_code: str | None = Field(default=None, max_length=16)


class SpeakIn(BaseModel):
    note: str = Field(default="", max_length=200)
    for_minor: bool = False
    consent: ConsentIn | None = None  # the parent or guardian, when a child speaks


class SpeakerOut(BaseModel):
    id: uuid.UUID
    user_id: uuid.UUID
    display_name: str
    region: str
    note: str
    for_minor: bool
    camera_allowed: bool  # never for a child: sound only
    status: SpeakStatus
    muted: bool
    created_at: datetime
    surprise_from: str = ""  # a Surprise: where they were when invited
    # On stage and sending: where to watch and hear them (WebRTC, the link expires). Never for a
    # child's camera: the app shows a child sound only.
    whep_url: str | None = None
    is_me: bool = False  # this row is the caller (their own place on stage)
    mic_on: bool = True  # what they turned on themselves (`muted`: the host turned it off)
    camera_on: bool = True


class LiveMediaIn(BaseModel):
    """What I just turned on or off while sending: the others then see my name, not a frozen picture."""

    mic: bool
    camera: bool


class GuestIngestOut(BaseModel):
    """Where a guest on stage sends their camera and microphone from the phone (WHIP)."""

    webrtc_url: str
    camera_allowed: bool


class SpeakActionIn(BaseModel):
    action: Literal["accept", "refuse", "mute", "unmute", "remove"]


class InviteSpeakerIn(BaseModel):
    user_id: uuid.UUID
    note: str = Field(default="", max_length=200)


class CohostIn(BaseModel):
    user_id: uuid.UUID


class SurpriseCandidateOut(BaseModel):
    """Someone live right now elsewhere (a public community room or another public recital)."""

    user_id: uuid.UUID
    display_name: str
    region: str
    where: str  # "Salon des jeunes de Kaolack", a recital title...
    kind: Literal["room", "recital"]


class SurpriseIn(BaseModel):
    user_id: uuid.UUID
    note: str = Field(default="", max_length=200)


class InvitationOut(BaseModel):
    """An invitation waiting for my answer: to the stage (Surprise or not) or to co-host."""

    kind: Literal["stage", "surprise", "cohost", "contest"]
    recital_id: uuid.UUID
    recital_title: str
    host_name: str
    status: RecitalStatus
    note: str
    surprise_from: str
    created_at: datetime


class HighlightIn(BaseModel):
    title: str = Field(min_length=1, max_length=160)
    back_s: int = Field(default=30, ge=0, le=180)  # the moment started this long ago
    duration_s: int = Field(default=60, ge=10, le=180)


class HighlightOut(BaseModel):
    id: uuid.UUID
    title: str
    at_s: int
    duration_s: int
    state: Literal["marked", "cut", "skipped", "failed"]
    clip_id: uuid.UUID | None
    created_at: datetime


class AudienceMemberOut(BaseModel):
    user_id: uuid.UUID
    display_name: str
    region: str
    seat: SeatState
    is_moderator: bool
    joined_at: datetime
    online: bool = False  # has the live open right now
    has_profile: bool = True  # accepted the community rules: can be named moderator


class RecitalUserIn(BaseModel):
    user_id: uuid.UUID
    reason: str = Field(default="", max_length=300)


class BanOut(BaseModel):
    user_id: uuid.UUID
    display_name: str
    reason: str
    created_at: datetime


class ChatIn(BaseModel):
    body: str = Field(min_length=1, max_length=300)


class ChatOut(BaseModel):
    id: uuid.UUID
    user_id: uuid.UUID
    display_name: str
    body: str
    created_at: datetime
    is_host: bool
    can_delete: bool


class ChatPageOut(BaseModel):
    paused: bool  # during a recitation: the chat waits, only the Lights remain
    slow_mode_s: int
    messages: list[ChatOut]


class CollectionIn(BaseModel):
    title: str = Field(min_length=3, max_length=120)
    description: str = Field(default="", max_length=500)
    position: int = Field(default=0, ge=0, le=1000)
    active: bool = True
    clip_ids: list[uuid.UUID] = Field(default_factory=list, max_length=60)


class CollectionOut(BaseModel):
    """A team selection; `preview` = its first published clips, in the team's order."""

    id: uuid.UUID
    title: str
    description: str
    position: int
    active: bool
    clips: int
    preview: list[ClipOut]


# --- Notifications and tours -------------------------------------------------------------------


class NotificationOut(BaseModel):
    """Written in the reader's language by the app, from `kind` and `params`."""

    id: uuid.UUID
    kind: Literal["live_followed", "clip_followed", "reminder_recital", "reminder_event", "invitation"]
    params: dict
    read: bool
    created_at: datetime


class NotificationPageOut(BaseModel):
    unread: int
    items: list[NotificationOut]


class NotificationReadIn(BaseModel):
    ids: list[uuid.UUID] | None = Field(default=None, max_length=200)  # None: all


class NotificationPrefsIO(BaseModel):
    lives: bool = True
    clips: bool = True
    reminders: bool = True
    invitations: bool = True


class ReminderOut(BaseModel):
    target_kind: Literal["recital", "event"]
    target_id: uuid.UUID
    remind_at: datetime
    sent: bool


class TourStopTalentOut(BaseModel):
    user_id: uuid.UUID
    display_name: str
    region: str


class TourStopOut(BaseModel):
    id: uuid.UUID
    position: int
    city: str
    region: str
    country: str
    latitude: float
    longitude: float
    visited_on: date | None
    summary: str
    talents_found: int
    talents: list[TourStopTalentOut]
    event_id: uuid.UUID | None


class TourOut(BaseModel):
    id: uuid.UUID
    title: str
    description: str
    status: Literal["draft", "published"]
    published_at: datetime | None
    stops: list[TourStopOut]
    can_manage: bool


class TourIn(BaseModel):
    title: str = Field(min_length=1, max_length=160)
    description: str = Field(default="", max_length=4000)


class TourStopIn(BaseModel):
    city: str = Field(min_length=1, max_length=120)
    region: str = Field(default="", max_length=120)
    country: str = Field(default="SN", min_length=2, max_length=2, pattern="^[A-Z]{2}$")
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    visited_on: date | None = None
    summary: str = Field(default="", max_length=2000)
    talents_found: int = Field(default=0, ge=0, le=100000)
    event_id: uuid.UUID | None = None


class TourStopTalentsIn(BaseModel):
    user_ids: list[uuid.UUID] = Field(default_factory=list, max_length=50)


# ------------------------------------------------------------------ search and invitations
class PersonOut(BaseModel):
    """A member as others see them: name and city, never a phone number."""

    user_id: uuid.UUID
    display_name: str
    region: str


class SearchOut(BaseModel):
    """Talents, videos and recitals for the words typed (by how many words match, then by date)."""

    query: str
    terms: list[str]
    creators: list[CreatorOut]
    clips: list[ClipOut]
    recitals: list[RecitalOut]


class InvitePeopleIn(BaseModel):
    user_ids: list[uuid.UUID] = Field(min_length=1, max_length=20)


class RecitalGuestsOut(BaseModel):
    """People the host invited (at most `limit` per recital) and how many places are left to invite."""

    guests: list[PersonOut]
    limit: int
    left: int


class InvitedOut(BaseModel):
    invited: int
