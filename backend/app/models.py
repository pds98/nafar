"""NAFAR domain model (Phase 1: identity, RBAC, venues, smart event management).

Conventions
- UUID primary keys, timezone-aware timestamps (UTC).
- Enums are stored as VARCHAR + CHECK (non-native) so they evolve with plain migrations.
- Capacity invariants are enforced by the database (CHECK constraints) *and* by
  conditional atomic UPDATEs in app/services/capacity.py. The DB is the last line of defence.
- Vocabulary (kept distinct on purpose, see brief):
    Application        = a request to attend (physical or remote)
    selected           = seats offered and held, awaiting confirmation before a deadline
    confirmed          = reservation, tickets issued
    Scan / is_inside   = actual attendance (entry/exit accounting)
    estimated_attendance (EventVenue) = manual estimate reported by venue staff
"""

import enum
import uuid
from datetime import date, datetime, timezone

from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    Enum,
    Float,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _enum(cls: type[enum.Enum], name: str) -> Enum:
    return Enum(
        cls,
        name=name,
        native_enum=False,
        create_constraint=True,
        length=32,
        values_callable=lambda e: [m.value for m in e],
        validate_strings=True,
    )


class Role(str, enum.Enum):
    GUEST = "guest"
    LISTENER = "listener"
    RECITER = "reciter"
    GUARDIAN = "guardian"
    SCHOOL_REP = "school_rep"
    TEACHER = "teacher"
    JUROR = "juror"
    REGIONAL_COORD = "regional_coord"
    ORGANIZER = "organizer"
    VENUE_MANAGER = "venue_manager"
    EVENT_STAFF = "event_staff"
    MEDIA_TEAM = "media_team"
    SPONSOR = "sponsor"
    COMMITTEE = "committee"
    PLATFORM_ADMIN = "platform_admin"


class ScopeType(str, enum.Enum):
    PLATFORM = "platform"
    REGION = "region"
    EVENT = "event"
    VENUE = "venue"
    SCHOOL = "school"
    FAMILY = "family"
    COMPETITION = "competition"


class VenueKind(str, enum.Enum):
    ARENA = "arena"
    COMMUNITY_CENTER = "community_center"
    MOSQUE = "mosque"
    SCHOOL = "school"
    OTHER = "other"


class VenueStatus(str, enum.Enum):
    PENDING = "pending"
    APPROVED = "approved"
    REJECTED = "rejected"
    SUSPENDED = "suspended"


class EventStatus(str, enum.Enum):
    DRAFT = "draft"
    REGISTRATION_OPEN = "registration_open"
    REGISTRATION_CLOSED = "registration_closed"
    ALLOCATED = "allocated"
    POSTPONED = "postponed"
    CANCELLED = "cancelled"
    COMPLETED = "completed"


class CapacityStatus(str, enum.Enum):
    PROPOSED = "proposed"
    APPROVED = "approved"


class ApplicationMode(str, enum.Enum):
    PHYSICAL = "physical"
    REMOTE = "remote"


class ApplicationStatus(str, enum.Enum):
    APPLIED = "applied"
    SELECTED = "selected"
    WAITLISTED = "waitlisted"
    CONFIRMED = "confirmed"
    DECLINED = "declined"
    EXPIRED = "expired"
    CANCELLED = "cancelled"


SEAT_HOLDING_STATUSES = (ApplicationStatus.SELECTED, ApplicationStatus.CONFIRMED)


class TicketStatus(str, enum.Enum):
    VALID = "valid"
    REVOKED = "revoked"


class ScanDirection(str, enum.Enum):
    IN = "in"
    OUT = "out"


class ScanResult(str, enum.Enum):
    ACCEPTED = "accepted"
    REJECTED_INVALID = "rejected_invalid"
    REJECTED_REVOKED = "rejected_revoked"
    REJECTED_WRONG_VENUE = "rejected_wrong_venue"
    REJECTED_ALREADY_INSIDE = "rejected_already_inside"
    REJECTED_NOT_INSIDE = "rejected_not_inside"


class AllocationRunStatus(str, enum.Enum):
    COMMITTED = "committed"
    DRAWN = "drawn"


class AllocationOutcome(str, enum.Enum):
    SELECTED = "selected"
    WAITLISTED = "waitlisted"


class SensitiveActionKind(str, enum.Enum):
    CANCEL_EVENT = "cancel_event"
    POSTPONE_EVENT = "postpone_event"


class SensitiveActionStatus(str, enum.Enum):
    PENDING = "pending"
    EXECUTED = "executed"
    REJECTED = "rejected"


class NotificationChannel(str, enum.Enum):
    SMS = "sms"
    PUSH = "push"
    EMAIL = "email"


# --------------------------------------------------------------------------- identity


DELETED_EMAIL_DOMAIN = "@deleted.nafar.invalid"  # placeholder contact of an account its owner deleted


class User(Base):
    __tablename__ = "users"
    __table_args__ = (CheckConstraint("phone IS NOT NULL OR email IS NOT NULL", name="user_has_contact"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    full_name: Mapped[str] = mapped_column(String(200))
    phone: Mapped[str | None] = mapped_column(String(32), unique=True)
    email: Mapped[str | None] = mapped_column(String(254), unique=True)
    password_hash: Mapped[str | None] = mapped_column(String(255))  # null for assisted, phone-only users
    preferred_language: Mapped[str] = mapped_column(String(8), default="fr")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_via_assisted: Mapped[bool] = mapped_column(Boolean, default=False)
    # Set only when the person proved they hold the phone (OTP). Unverified phones never receive
    # assisted reservations. Phone-OTP sign-up (Phase 2 increment 1) will set it at registration.
    phone_verified_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    # Bumped to invalidate every token issued so far (account claimed, password reset, logout-all).
    token_version: Mapped[int] = mapped_column(Integer, default=0, server_default="0")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    roles: Mapped[list["RoleAssignment"]] = relationship(
        back_populates="user", cascade="all, delete-orphan", foreign_keys="RoleAssignment.user_id"
    )

    @property
    def has_password(self) -> bool:
        return self.password_hash is not None


class UserBlock(Base):
    """A member who no longer wants to see, or be seen by, another one. The other is never told."""

    __tablename__ = "user_blocks"
    __table_args__ = (CheckConstraint("blocker_id <> blocked_id", name="block_not_self"),)

    blocker_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    blocked_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                                  index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoleAssignment(Base):
    __tablename__ = "role_assignments"
    __table_args__ = (UniqueConstraint("user_id", "role", "scope_type", "scope_id", name="uq_role_assignment",
                                       postgresql_nulls_not_distinct=True),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    role: Mapped[Role] = mapped_column(_enum(Role, "role"))
    scope_type: Mapped[ScopeType] = mapped_column(_enum(ScopeType, "scope_type"), default=ScopeType.PLATFORM)
    # Region name, or UUID (as text) of the event / venue / school ... ; NULL for platform scope.
    scope_id: Mapped[str | None] = mapped_column(String(64))
    granted_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    user: Mapped[User] = relationship(back_populates="roles", foreign_keys=[user_id])


class PhoneOtp(Base):
    """Self-service sign-in / sign-up code sent by SMS (SIMULATED in Phase 1-2)."""

    __tablename__ = "phone_otps"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    phone: Mapped[str] = mapped_column(String(32), index=True)
    code_hash: Mapped[str] = mapped_column(String(128))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0)


class PasswordReset(Base):
    """One-time code to choose a new password: sent by e-mail or SMS, or given by an admin ("support")."""

    __tablename__ = "password_resets"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    channel: Mapped[str] = mapped_column(String(8))  # email | sms | support
    code_hash: Mapped[str] = mapped_column(String(128))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    created_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))


class AssistedOtp(Base):
    """One-time code sent (simulated SMS) to a phone so staff can register that person."""

    __tablename__ = "assisted_otps"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    phone: Mapped[str] = mapped_column(String(32), index=True)
    code_hash: Mapped[str] = mapped_column(String(128))
    requested_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0)


# --------------------------------------------------------------------------- venues & events


class Venue(Base):
    __tablename__ = "venues"
    __table_args__ = (CheckConstraint("max_capacity > 0", name="venue_max_capacity_positive"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    name: Mapped[str] = mapped_column(String(200))
    kind: Mapped[VenueKind] = mapped_column(_enum(VenueKind, "venue_kind"))
    city: Mapped[str] = mapped_column(String(120))
    region: Mapped[str] = mapped_column(String(120), index=True)
    country: Mapped[str] = mapped_column(String(2), default="SN")
    # Plain lat/lon in Phase 1; a PostGIS geography column + GiST index is added by migration
    # 0002 when the extension is available (see docker-compose: postgis/postgis image).
    latitude: Mapped[float | None] = mapped_column(Float)
    longitude: Mapped[float | None] = mapped_column(Float)
    # Safety ceiling declared for the venue; any event capacity must stay <= this.
    max_capacity: Mapped[int] = mapped_column(Integer)
    accessibility_info: Mapped[str | None] = mapped_column(Text)
    status: Mapped[VenueStatus] = mapped_column(_enum(VenueStatus, "venue_status"), default=VenueStatus.PENDING)
    manager_user_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    approved_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Event(Base):
    __tablename__ = "events"
    __table_args__ = (
        CheckConstraint("max_party_size BETWEEN 1 AND 20", name="event_party_size_range"),
        CheckConstraint("confirmation_window_hours BETWEEN 1 AND 336", name="event_confirm_window_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="")
    starts_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    status: Mapped[EventStatus] = mapped_column(_enum(EventStatus, "event_status"), default=EventStatus.DRAFT)
    registration_closes_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    confirmation_window_hours: Mapped[int] = mapped_column(Integer, default=48)
    max_party_size: Mapped[int] = mapped_column(Integer, default=6)
    remote_participation_enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    status_reason: Mapped[str | None] = mapped_column(Text)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    venues: Mapped[list["EventVenue"]] = relationship(back_populates="event", cascade="all, delete-orphan")
    sessions: Mapped[list["EventSession"]] = relationship(
        back_populates="event", cascade="all, delete-orphan", order_by="EventSession.starts_at"
    )


class EventSession(Base):
    """One dated occurrence of an event (e.g. Friday night, Saturday afternoon).

    A venue can host several sessions, each with its own independently approved capacity
    (one EventVenue row per venue and session). An event without sessions keeps the single
    schedule carried by Event.starts_at.
    """

    __tablename__ = "event_sessions"
    __table_args__ = (
        CheckConstraint("ends_at IS NULL OR ends_at > starts_at", name="session_ends_after_start"),
        UniqueConstraint("event_id", "id", name="uq_event_session_event"),  # target of the composite FK
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id", ondelete="CASCADE"), index=True)
    label: Mapped[str] = mapped_column(String(120))
    starts_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    event: Mapped[Event] = relationship(back_populates="sessions")


class EventVenue(Base):
    """One physical location of an event with its own independently approved capacity."""

    __tablename__ = "event_venues"
    __table_args__ = (
        UniqueConstraint("event_id", "venue_id", "session_id", name="uq_event_venue_session",
                         postgresql_nulls_not_distinct=True),
        CheckConstraint("approved_capacity >= 0", name="ev_capacity_non_negative"),
        # THE invariant: seats held (selected + confirmed) never exceed approved capacity.
        CheckConstraint("held_seats >= 0 AND held_seats <= approved_capacity", name="ev_held_within_capacity"),
        CheckConstraint("estimated_attendance IS NULL OR estimated_attendance >= 0", name="ev_estimate_non_negative"),
        # A venue's session must belong to the same event (enforced by the database, not only the API).
        ForeignKeyConstraint(["event_id", "session_id"], ["event_sessions.event_id", "event_sessions.id"],
                             name="fk_event_venue_session_same_event"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id", ondelete="CASCADE"), index=True)
    venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("venues.id"))
    session_id: Mapped[uuid.UUID | None] = mapped_column(index=True)
    approved_capacity: Mapped[int] = mapped_column(Integer)
    capacity_status: Mapped[CapacityStatus] = mapped_column(
        _enum(CapacityStatus, "capacity_status"), default=CapacityStatus.PROPOSED
    )
    capacity_approved_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    held_seats: Mapped[int] = mapped_column(Integer, default=0)
    estimated_attendance: Mapped[int | None] = mapped_column(Integer)
    # The night itself: a partner centre shows the live on a giant screen; the door state is computed
    # from the people inside unless the venue team sets it ("full", "closed") with a message.
    screening: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    door_override: Mapped[str | None] = mapped_column(String(10))  # open | full | closed
    door_message: Mapped[str] = mapped_column(String(280), default="", server_default="")
    door_updated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    event: Mapped[Event] = relationship(back_populates="venues")
    venue: Mapped[Venue] = relationship()
    session: Mapped[EventSession | None] = relationship(
        foreign_keys=[session_id], primaryjoin="EventVenue.session_id == EventSession.id", viewonly=True
    )
    categories: Mapped[list["AllocationCategory"]] = relationship(
        back_populates="event_venue", cascade="all, delete-orphan", order_by="AllocationCategory.priority"
    )


class AllocationCategory(Base):
    """A quota of seats (e.g. general public, families, accessibility, Quranic schools)."""

    __tablename__ = "allocation_categories"
    __table_args__ = (
        UniqueConstraint("event_venue_id", "code", name="uq_category_code"),
        CheckConstraint("quota_seats >= 0", name="cat_quota_non_negative"),
        CheckConstraint("held_seats >= 0 AND held_seats <= quota_seats", name="cat_held_within_quota"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("event_venues.id", ondelete="CASCADE"), index=True)
    code: Mapped[str] = mapped_column(String(40))
    name: Mapped[str] = mapped_column(String(120))
    quota_seats: Mapped[int] = mapped_column(Integer)
    held_seats: Mapped[int] = mapped_column(Integer, default=0)
    priority: Mapped[int] = mapped_column(Integer, default=100)

    event_venue: Mapped[EventVenue] = relationship(back_populates="categories")


class Application(Base):
    __tablename__ = "applications"
    __table_args__ = (
        UniqueConstraint("event_id", "user_id", name="uq_one_application_per_user_event"),
        CheckConstraint("party_size BETWEEN 1 AND 20", name="app_party_size_range"),
        CheckConstraint(
            "(mode = 'remote' AND event_venue_id IS NULL AND category_id IS NULL)"
            " OR (mode = 'physical' AND event_venue_id IS NOT NULL AND category_id IS NOT NULL)",
            name="app_mode_consistency",
        ),
        UniqueConstraint("event_venue_id", "backup_code_lookup", name="uq_app_backup_code"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    mode: Mapped[ApplicationMode] = mapped_column(_enum(ApplicationMode, "application_mode"))
    event_venue_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("event_venues.id"), index=True)
    category_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("allocation_categories.id"), index=True)
    party_size: Mapped[int] = mapped_column(Integer, default=1)
    accessibility_needs: Mapped[str | None] = mapped_column(Text)
    status: Mapped[ApplicationStatus] = mapped_column(
        _enum(ApplicationStatus, "application_status"), default=ApplicationStatus.APPLIED, index=True
    )
    lottery_rank: Mapped[int | None] = mapped_column(Integer)
    confirm_deadline: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), index=True)
    assisted_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    # SMS backup code (8 characters, derived from the id): keyed hash for gate lookups, slow salted
    # hash for staff lists used offline. Set when the reservation is confirmed.
    backup_code_lookup: Mapped[str | None] = mapped_column(String(64))
    backup_code_offline: Mapped[str | None] = mapped_column(String(64))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, onupdate=utcnow)


class ArrivalWave(Base):
    """An arrival time slot at one gate, so that a full arena does not arrive at once.
    Each confirmed party gets the earliest wave with room for all of it."""

    __tablename__ = "arrival_waves"
    __table_args__ = (
        CheckConstraint("ends_at > starts_at", name="wave_ends_after_start"),
        CheckConstraint("capacity > 0", name="wave_capacity_positive"),
        CheckConstraint("assigned >= 0 AND assigned <= capacity", name="wave_assigned_within_capacity"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("event_venues.id", ondelete="CASCADE"), index=True)
    gate: Mapped[str] = mapped_column(String(40))
    starts_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ends_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    capacity: Mapped[int] = mapped_column(Integer)
    assigned: Mapped[int] = mapped_column(Integer, default=0)


class Ticket(Base):
    """One ticket per seat, so entry/exit accounting counts people, not reservations."""

    __tablename__ = "tickets"
    __table_args__ = (UniqueConstraint("application_id", "seat_index", name="uq_ticket_seat"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    application_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("applications.id", ondelete="CASCADE"), index=True)
    event_venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("event_venues.id"), index=True)
    seat_index: Mapped[int] = mapped_column(Integer)
    wave_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("arrival_waves.id", ondelete="SET NULL"))
    status: Mapped[TicketStatus] = mapped_column(_enum(TicketStatus, "ticket_status"), default=TicketStatus.VALID)
    is_inside: Mapped[bool] = mapped_column(Boolean, default=False)
    # Device time of the scan that set is_inside: offline scans synced late never override a newer one.
    state_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    issued_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Scan(Base):
    """Entry/exit scan. `id` is generated by the scanning device, which makes offline batch sync idempotent."""

    __tablename__ = "scans"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    ticket_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("tickets.id"), index=True)
    event_venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("event_venues.id"), index=True)
    direction: Mapped[ScanDirection] = mapped_column(_enum(ScanDirection, "scan_direction"))
    result: Mapped[ScanResult] = mapped_column(_enum(ScanResult, "scan_result"))
    device_id: Mapped[str] = mapped_column(String(80))
    staff_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    scanned_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))  # device clock
    received_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    offline: Mapped[bool] = mapped_column(Boolean, default=False)
    # How the holder was identified: "qr" or "code" (SMS backup code typed by staff).
    method: Mapped[str] = mapped_column(String(8), default="qr", server_default="qr")
    # Offline scan the server could not accept (e.g. the same ticket admitted by two devices while
    # offline): the person may physically be inside, so a supervisor must look at it.
    flagged: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false", index=True)
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    review_note: Mapped[str | None] = mapped_column(Text)


class AllocationRun(Base):
    """Commit-reveal lottery: seed hash is published before registration closes, seed revealed at draw."""

    __tablename__ = "allocation_runs"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("event_venues.id"), index=True)
    status: Mapped[AllocationRunStatus] = mapped_column(
        _enum(AllocationRunStatus, "allocation_run_status"), default=AllocationRunStatus.COMMITTED
    )
    algorithm_version: Mapped[str] = mapped_column(String(40))
    seed_hash: Mapped[str] = mapped_column(String(64))
    seed: Mapped[str] = mapped_column(String(64))  # secret until drawn; never serialised before that
    # Announced at commit time: which public value will be mixed in, and when it will be read.
    entropy_source: Mapped[str | None] = mapped_column(String(300))
    public_entropy: Mapped[str | None] = mapped_column(String(200))
    # Frozen at registration close: sha256 over the sorted entries, so entries can't change before the draw.
    entries_digest: Mapped[str | None] = mapped_column(String(64))
    results_digest: Mapped[str | None] = mapped_column(String(64))
    # Category quotas the draw actually used ({code: seats}); quotas may be redistributed later.
    draw_quotas: Mapped[dict | None] = mapped_column(JSON)
    # Seats of the venue still free when the draw started (approved capacity minus seats held).
    draw_capacity: Mapped[int | None] = mapped_column(Integer)
    # Category codes in the order the draw walked them (priority, then code).
    draw_category_order: Mapped[list | None] = mapped_column(JSON)
    committed_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    committed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    drawn_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    drawn_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class AllocationResult(Base):
    __tablename__ = "allocation_results"
    __table_args__ = (UniqueConstraint("run_id", "rank", name="uq_run_rank"),)

    run_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("allocation_runs.id", ondelete="CASCADE"), primary_key=True)
    application_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("applications.id"), primary_key=True)
    category_code: Mapped[str] = mapped_column(String(40))
    rank: Mapped[int] = mapped_column(Integer)
    party_size: Mapped[int] = mapped_column(Integer)
    outcome: Mapped[AllocationOutcome] = mapped_column(_enum(AllocationOutcome, "allocation_outcome"))


# --------------------------------------------------------------------------- governance & plumbing


class SensitiveAction(Base):
    """Four-eyes workflow: a second authorised person must approve cancel/postpone."""

    __tablename__ = "sensitive_actions"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    kind: Mapped[SensitiveActionKind] = mapped_column(_enum(SensitiveActionKind, "sensitive_action_kind"))
    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id"), index=True)
    payload: Mapped[dict] = mapped_column(JSON, default=dict)
    reason: Mapped[str] = mapped_column(Text)
    status: Mapped[SensitiveActionStatus] = mapped_column(
        _enum(SensitiveActionStatus, "sensitive_action_status"), default=SensitiveActionStatus.PENDING
    )
    requested_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    decided_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class NotificationOutbox(Base):
    """Transactional outbox: queued → sending → sent | simulated_sent | failed (retried while queued)."""

    __tablename__ = "notification_outbox"
    __table_args__ = (Index("ix_outbox_due", "created_at", postgresql_where=text("status IN ('queued', 'sending')")),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"), index=True)
    phone: Mapped[str | None] = mapped_column(String(32))
    channel: Mapped[NotificationChannel] = mapped_column(_enum(NotificationChannel, "notification_channel"))
    template: Mapped[str] = mapped_column(String(80))
    payload: Mapped[dict] = mapped_column(JSON, default=dict)
    priority: Mapped[str] = mapped_column(String(16), default="normal")  # normal | emergency
    status: Mapped[str] = mapped_column(String(24), default="queued")  # queued|sending|(simulated_)sent|failed|cancelled
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    sent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0, server_default="0")
    claimed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    next_attempt_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))  # retry back-off
    provider_ref: Mapped[str | None] = mapped_column(String(80))
    last_error: Mapped[str | None] = mapped_column(String(200))


class StorageDeletion(Base):
    """A file to delete once the change that orphaned it is committed (withdrawal, consent revoked...).
    Kept until the deletion succeeds, so a storage outage never leaves a voice behind unnoticed."""

    __tablename__ = "storage_deletions"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    kind: Mapped[str] = mapped_column(String(8))  # raw (local volume) | anon (configured storage)
    key: Mapped[str] = mapped_column(String(200))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    attempts: Mapped[int] = mapped_column(Integer, default=0, server_default="0")
    last_error: Mapped[str | None] = mapped_column(String(200))


class AuditLog(Base):
    """Append-only (UPDATE/DELETE blocked by a trigger in the migration)."""

    __tablename__ = "audit_log"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, index=True)
    actor_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    action: Mapped[str] = mapped_column(String(80), index=True)
    entity_type: Mapped[str] = mapped_column(String(40))
    entity_id: Mapped[str] = mapped_column(String(64), index=True)
    data: Mapped[dict] = mapped_column(JSON, default=dict)


class IdempotencyRecord(Base):
    __tablename__ = "idempotency_records"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), primary_key=True)
    key: Mapped[str] = mapped_column(String(100), primary_key=True)
    route: Mapped[str] = mapped_column(String(120))
    request_hash: Mapped[str] = mapped_column(String(64))
    status_code: Mapped[int | None] = mapped_column(Integer)
    response: Mapped[dict | list | None] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# --- Increment 5: live (simulated streaming), NAFAR Light, Relay, broadcast centres -------------


class LiveStatus(str, enum.Enum):
    SCHEDULED = "scheduled"
    LIVE = "live"
    ENDED = "ended"


class RelayStatus(str, enum.Enum):
    PLANNED = "planned"
    ON_AIR = "on_air"
    DONE = "done"


class LiveSession(Base):
    """The main stage of an event (HLS from the managed provider; simulated in this phase).

    `recitation_active` is set by the control room while someone recites: the apps then remove
    every counter and interaction except the silent Light.
    """

    __tablename__ = "live_sessions"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    status: Mapped[LiveStatus] = mapped_column(_enum(LiveStatus, "live_status"), default=LiveStatus.SCHEDULED)
    scheduled_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    recitation_active: Mapped[bool] = mapped_column(Boolean, default=False)
    provider: Mapped[str] = mapped_column(String(40), default="simulated")
    provider_ref: Mapped[str] = mapped_column(String(120))
    # When the provider's live input and recordings were deleted (retention, see app.services.live).
    provider_purged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    event: Mapped["Event"] = relationship()
    segments: Mapped[list["RelaySegment"]] = relationship(
        back_populates="session", cascade="all, delete-orphan", order_by="RelaySegment.position")


class RelaySegment(Base):
    """NAFAR Relay: the microphone passes from city to city within the same stream.

    A segment goes on air only once the committee has approved its reciter.
    """

    __tablename__ = "relay_segments"
    __table_args__ = (
        UniqueConstraint("session_id", "position", name="uq_relay_position"),
        # one city on air at a time
        Index("uq_relay_one_on_air", "session_id", unique=True, postgresql_where=text("status = 'on_air'")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("live_sessions.id", ondelete="CASCADE"), index=True)
    position: Mapped[int] = mapped_column(Integer)
    city: Mapped[str] = mapped_column(String(120))
    country: Mapped[str] = mapped_column(String(2))
    reciter_name: Mapped[str] = mapped_column(String(200))  # public display name, as approved
    scheduled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    status: Mapped[RelayStatus] = mapped_column(_enum(RelayStatus, "relay_status"), default=RelayStatus.PLANNED)
    approved_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    session: Mapped[LiveSession] = relationship(back_populates="segments")


class LightCount(Base):
    """NAFAR Light, aggregated per minute. Who lit a light is never stored in the database."""

    __tablename__ = "light_counts"

    event_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("events.id"), primary_key=True)
    minute: Mapped[datetime] = mapped_column(DateTime(timezone=True), primary_key=True)
    lights: Mapped[int] = mapped_column(Integer)


class VenueChecklistItem(Base):
    """Readiness checklist of a venue / broadcast centre; all items are required before approval."""

    __tablename__ = "venue_checklist"

    venue_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("venues.id", ondelete="CASCADE"), primary_key=True)
    item: Mapped[str] = mapped_column(String(40), primary_key=True)
    done: Mapped[bool] = mapped_column(Boolean, default=False)
    note: Mapped[str | None] = mapped_column(Text)
    checked_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    checked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


# ---------------------------------------------------------------------------------------------
# Talents and jury (Phase 2, increment 6)
#
# Identity and judging are kept apart on purpose:
#   candidates (who)  <- submissions (anon_code) -> media_assets (anonymised audio only)
#                                                -> jury_assignments -> evaluations
# Jurors only ever reach assignments, the anonymised audio and the rubric. Public appreciation,
# when it comes, gets its own table with no key towards evaluations.
# ---------------------------------------------------------------------------------------------
class Riwaya(str, enum.Enum):
    HAFS = "hafs"
    WARSH = "warsh"


class CompetitionStatus(str, enum.Enum):
    DRAFT = "draft"  # the committee prepares the rubric and the jury
    OPEN = "open"  # candidates apply and upload
    JUDGING = "judging"  # applications closed, jurors evaluate anonymously
    PUBLISHED = "published"  # decisions and feedback visible to candidates


class SubmissionStatus(str, enum.Enum):
    UPLOADING = "uploading"
    PROCESSING = "processing"  # complete upload, anonymisation pending
    READY = "ready"  # anonymised audio available to jurors
    DUPLICATE = "duplicate"  # same audio as another submission: held for the committee
    REJECTED = "rejected"  # unreadable file, too long, no audio, or incomplete when judging began
    WITHDRAWN = "withdrawn"  # by the candidate, or consent revoked


class Decision(str, enum.Enum):
    QUALIFIED = "qualified"
    NOT_QUALIFIED = "not_qualified"


class Competition(Base):
    __tablename__ = "competitions"
    __table_args__ = (CheckConstraint("jurors_per_submission BETWEEN 1 AND 9", name="competition_jurors_range"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="")
    riwaya: Mapped[Riwaya] = mapped_column(_enum(Riwaya, "riwaya"))  # never mixed within a competition
    status: Mapped[CompetitionStatus] = mapped_column(_enum(CompetitionStatus, "competition_status"),
                                                      default=CompetitionStatus.DRAFT)
    closes_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    min_age: Mapped[int | None] = mapped_column(Integer)
    max_age: Mapped[int | None] = mapped_column(Integer)
    jurors_per_submission: Mapped[int] = mapped_column(Integer, default=3)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    judging_started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    criteria: Mapped[list["RubricCriterion"]] = relationship(
        cascade="all, delete-orphan", order_by="RubricCriterion.position")


class RubricCriterion(Base):
    """One line of the committee's grid: points from 0 to max_points, weighted in the total."""

    __tablename__ = "rubric_criteria"
    __table_args__ = (
        UniqueConstraint("competition_id", "code", name="uq_rubric_code"),
        CheckConstraint("max_points BETWEEN 1 AND 100", name="rubric_max_points_range"),
        CheckConstraint("weight BETWEEN 1 AND 10", name="rubric_weight_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    competition_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("competitions.id", ondelete="CASCADE"), index=True)
    position: Mapped[int] = mapped_column(Integer)
    code: Mapped[str] = mapped_column(String(40))
    label: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="")
    max_points: Mapped[int] = mapped_column(Integer)
    weight: Mapped[int] = mapped_column(Integer, default=1)


class Candidate(Base):
    """Who recites. Managed by the person themself (adult) or by their parent or guardian (minor).

    Never exposed to jurors.
    """

    __tablename__ = "candidates"
    __table_args__ = (
        # an adult applies once, as themself; children are added one by one by their parent
        Index("uq_candidate_self", "manager_user_id", unique=True, postgresql_where=text("is_self")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    manager_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    is_self: Mapped[bool] = mapped_column(Boolean)  # false: the manager is the parent or guardian
    full_name: Mapped[str] = mapped_column(String(200))
    birth_date: Mapped[date] = mapped_column(Date)
    region: Mapped[str] = mapped_column(String(100))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class GuardianConsent(Base):
    """Explicit, versioned and revocable consent of a parent or guardian for a minor's auditions."""

    __tablename__ = "guardian_consents"
    __table_args__ = (
        # at most one active consent per candidate
        Index("uq_consent_active", "candidate_id", unique=True, postgresql_where=text("revoked_at IS NULL")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    candidate_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("candidates.id", ondelete="CASCADE"), index=True)
    guardian_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    text_version: Mapped[str] = mapped_column(String(20))
    granted_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Submission(Base):
    """One audition in one competition. Jurors only know it by its random anon_code."""

    __tablename__ = "submissions"
    __table_args__ = (
        # one live audition per candidate and competition (a withdrawn or rejected one may be replaced)
        Index("uq_submission_candidate", "competition_id", "candidate_id", unique=True,
              postgresql_where=text("status NOT IN ('withdrawn', 'rejected')")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    competition_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("competitions.id"), index=True)
    candidate_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("candidates.id"), index=True)
    submitted_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    anon_code: Mapped[str] = mapped_column(String(12), unique=True)
    riwaya: Mapped[Riwaya] = mapped_column(_enum(Riwaya, "riwaya"))
    status: Mapped[SubmissionStatus] = mapped_column(_enum(SubmissionStatus, "submission_status"),
                                                     default=SubmissionStatus.UPLOADING)
    status_reason: Mapped[str | None] = mapped_column(String(200))
    decision: Mapped[Decision | None] = mapped_column(_enum(Decision, "decision"))
    decision_note: Mapped[str | None] = mapped_column(Text)
    decided_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    competition: Mapped[Competition] = relationship()
    candidate: Mapped[Candidate] = relationship()
    media: Mapped["MediaAsset | None"] = relationship(back_populates="submission", uselist=False,
                                                      cascade="all, delete-orphan")


class MediaAsset(Base):
    """The audition file: resumable upload (tus), then an anonymised audio-only copy.

    The raw upload (with whatever metadata, picture or video it carried) is deleted once the
    anonymised copy exists. pcm_sha256 is a fingerprint of the decoded sound, so the same audio
    re-encoded or re-tagged is still recognised as a duplicate.
    """

    __tablename__ = "media_assets"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    submission_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("submissions.id", ondelete="CASCADE"), unique=True)
    upload_length: Mapped[int] = mapped_column(Integer)
    upload_offset: Mapped[int] = mapped_column(Integer, default=0)
    raw_path: Mapped[str | None] = mapped_column(String(300))
    anon_path: Mapped[str | None] = mapped_column(String(300))
    duration_s: Mapped[float | None] = mapped_column(Float)
    peaks: Mapped[list | None] = mapped_column(JSON)  # 64 values 0..100: the waveform jurors see
    pcm_sha256: Mapped[str | None] = mapped_column(String(64), index=True)
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    claimed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))  # worker lease
    processed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    submission: Mapped[Submission] = relationship(back_populates="media")


class JuryAssignment(Base):
    __tablename__ = "jury_assignments"
    __table_args__ = (UniqueConstraint("submission_id", "juror_user_id", name="uq_jury_assignment"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    submission_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("submissions.id", ondelete="CASCADE"), index=True)
    juror_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    assigned_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    recused_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    recusal_reason: Mapped[str | None] = mapped_column(String(40))

    submission: Mapped[Submission] = relationship()
    evaluation: Mapped["Evaluation | None"] = relationship(back_populates="assignment", uselist=False,
                                                           cascade="all, delete-orphan", passive_deletes=True)


class Evaluation(Base):
    """A juror's independent marks. Final once submitted; never shown to the other jurors."""

    __tablename__ = "evaluations"

    assignment_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("jury_assignments.id", ondelete="CASCADE"),
                                                     primary_key=True)
    scores: Mapped[dict] = mapped_column(JSON)  # {criterion code: points}
    total: Mapped[float] = mapped_column(Float)  # weighted, out of 100
    feedback: Mapped[str] = mapped_column(Text)  # written for the candidate, shown after publication
    submitted_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    assignment: Mapped[JuryAssignment] = relationship(back_populates="evaluation")


class ConflictDeclaration(Base):
    """A juror names people they are close to; the committee, who sees identities, matches them.

    Matched candidates are taken away from that juror. The juror never learns who matched.
    """

    __tablename__ = "conflict_declarations"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    competition_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("competitions.id", ondelete="CASCADE"), index=True)
    juror_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    person_name: Mapped[str] = mapped_column(String(200))
    relation: Mapped[str] = mapped_column(String(100))  # family, student, school, neighbour...
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    matched_candidate_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("candidates.id"))


# ---------------------------------------------------------------------------------------------
# Nafar Academy (learning the Quran)
#
#   teacher_profiles (validated by the committee)  -> courses (one riwaya each) -> course_steps
#   learners (an adult themself, or a child managed by a parent) -> enrollments -> step_progress
#
# Steps only hold references (surah, first and last verse) checked against verified metadata
# (app/data/quran_surahs.json). No Quranic text is stored or generated here.
# Progress is private to the learner, their parent or guardian and their teacher: no ranking.
# ---------------------------------------------------------------------------------------------
class TeacherStatus(str, enum.Enum):
    PENDING = "pending"
    APPROVED = "approved"
    REJECTED = "rejected"
    SUSPENDED = "suspended"


class CourseLevel(str, enum.Enum):
    BEGINNER = "beginner"
    INTERMEDIATE = "intermediate"
    ADVANCED = "advanced"


class CourseStatus(str, enum.Enum):
    DRAFT = "draft"
    PUBLISHED = "published"
    ARCHIVED = "archived"


class EnrollmentStatus(str, enum.Enum):
    ACTIVE = "active"
    WITHDRAWN = "withdrawn"


class StepState(str, enum.Enum):
    LEARNING = "learning"  # the learner is working on it
    READY = "ready"  # the learner says they know it, waiting for the teacher to listen
    VALIDATED = "validated"  # the teacher listened and validated it


class TeacherProfile(Base):
    __tablename__ = "teacher_profiles"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    display_name: Mapped[str] = mapped_column(String(120))
    bio: Mapped[str] = mapped_column(Text, default="")
    riwayat: Mapped[list] = mapped_column(JSON)  # riwaya values the teacher may teach
    ijaza: Mapped[str] = mapped_column(Text, default="")  # declared chain / certificate, checked by people
    languages: Mapped[list] = mapped_column(JSON)  # teaching languages (fr, en, ar, wo ...)
    status: Mapped[TeacherStatus] = mapped_column(_enum(TeacherStatus, "teacher_status"),
                                                  default=TeacherStatus.PENDING)
    review_note: Mapped[str] = mapped_column(Text, default="")
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Course(Base):
    __tablename__ = "courses"
    __table_args__ = (
        CheckConstraint("max_learners BETWEEN 1 AND 500", name="course_max_learners_range"),
        CheckConstraint("min_age IS NULL OR max_age IS NULL OR min_age <= max_age", name="course_age_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    teacher_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("teacher_profiles.user_id"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str] = mapped_column(Text, default="")
    riwaya: Mapped[Riwaya] = mapped_column(_enum(Riwaya, "riwaya"))  # never mixed within a course
    level: Mapped[CourseLevel] = mapped_column(_enum(CourseLevel, "course_level"))
    language: Mapped[str] = mapped_column(String(8))  # language the teacher teaches in
    mode: Mapped[str] = mapped_column(String(120), default="")  # where / how: "Daara X, Thiès", "Online"
    min_age: Mapped[int | None] = mapped_column(Integer)
    max_age: Mapped[int | None] = mapped_column(Integer)
    max_learners: Mapped[int] = mapped_column(Integer, default=30)
    status: Mapped[CourseStatus] = mapped_column(_enum(CourseStatus, "course_status"), default=CourseStatus.DRAFT)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    steps: Mapped[list["CourseStep"]] = relationship(cascade="all, delete-orphan", order_by="CourseStep.position")


class CourseStep(Base):
    """A surah, or part of one, to memorise. Verse numbers follow the course's riwaya counting."""

    __tablename__ = "course_steps"
    __table_args__ = (
        UniqueConstraint("course_id", "position", name="uq_course_step_position"),
        CheckConstraint("surah BETWEEN 1 AND 114", name="course_step_surah_range"),
        CheckConstraint("ayah_from >= 1 AND ayah_from <= ayah_to", name="course_step_ayah_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    course_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("courses.id", ondelete="CASCADE"), index=True)
    position: Mapped[int] = mapped_column(Integer)
    surah: Mapped[int] = mapped_column(Integer)
    ayah_from: Mapped[int] = mapped_column(Integer)
    ayah_to: Mapped[int] = mapped_column(Integer)


class Learner(Base):
    """Who learns. Managed by the person themself (adult) or by their parent or guardian (minor)."""

    __tablename__ = "learners"
    __table_args__ = (
        Index("uq_learner_self", "manager_user_id", unique=True, postgresql_where=text("is_self")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    manager_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    is_self: Mapped[bool] = mapped_column(Boolean)
    full_name: Mapped[str] = mapped_column(String(200))
    birth_date: Mapped[date] = mapped_column(Date)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Enrollment(Base):
    __tablename__ = "enrollments"
    __table_args__ = (
        Index("uq_enrollment_active", "course_id", "learner_id", unique=True,
              postgresql_where=text("status = 'active'")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    course_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("courses.id"), index=True)
    learner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("learners.id", ondelete="CASCADE"), index=True)
    status: Mapped[EnrollmentStatus] = mapped_column(_enum(EnrollmentStatus, "enrollment_status"),
                                                     default=EnrollmentStatus.ACTIVE)
    # For a minor: the parent or guardian accepted this version of the consent text.
    consent_text_version: Mapped[str | None] = mapped_column(String(20))
    consent_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    progress: Mapped[list["StepProgress"]] = relationship(cascade="all, delete-orphan")


class StepProgress(Base):
    __tablename__ = "step_progress"
    __table_args__ = (
        UniqueConstraint("enrollment_id", "step_id", name="uq_step_progress"),
        CheckConstraint("review_level BETWEEN 0 AND 10", name="step_progress_review_level"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    enrollment_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("enrollments.id", ondelete="CASCADE"), index=True)
    step_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("course_steps.id", ondelete="CASCADE"))
    state: Mapped[StepState] = mapped_column(_enum(StepState, "step_state"))
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    validated_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    validated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    teacher_note: Mapped[str] = mapped_column(Text, default="")  # for the learner and their parent
    # Spaced review of validated steps: the interval grows with each good review.
    review_level: Mapped[int] = mapped_column(Integer, default=0)
    last_reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    next_review_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), index=True)


# ---------------------------------------------------------------------------------------------
# Nafar Connect: the international community
#
#   connect_profiles (adults only, community rules accepted)
#   rooms (family: private, invite code · community: public or private · regional: public, opened
#          by a regional coordinator) -> room_members -> room_posts -> post_likes
#                                    -> room_lives (hosted by members) -> room_live_likes
#   reports -> reviewed by room moderators or platform moderators (connect:moderate)
#
# No ranking anywhere: rooms are listed by name, lives by time. Likes and view counts exist only
# outside recitation; during a recitation only the silent Light remains. A child never has an
# account: a parent or guardian may show their child in a live, with consent, and outside family
# rooms a platform moderator approves that live first. Room lives are not recorded.
# ---------------------------------------------------------------------------------------------
class ConnectStatus(str, enum.Enum):
    ACTIVE = "active"
    BANNED = "banned"  # by a platform moderator, with a reason


class RoomKind(str, enum.Enum):
    FAMILY = "family"
    COMMUNITY = "community"
    REGIONAL = "regional"


class RoomStatus(str, enum.Enum):
    ACTIVE = "active"
    SUSPENDED = "suspended"  # by a platform moderator: hidden, read-only for its members
    ARCHIVED = "archived"  # by its owner


class MemberRole(str, enum.Enum):
    OWNER = "owner"
    MODERATOR = "moderator"
    MEMBER = "member"


class PostStatus(str, enum.Enum):
    VISIBLE = "visible"
    HIDDEN = "hidden"  # several reports: hidden until a moderator looks at it
    REMOVED = "removed"  # by a moderator, or deleted by its author


class RoomLiveStatus(str, enum.Enum):
    PENDING_REVIEW = "pending_review"  # a child appears and the room is not a family room
    SCHEDULED = "scheduled"
    LIVE = "live"
    ENDED = "ended"
    REJECTED = "rejected"


class ReportTarget(str, enum.Enum):
    POST = "post"
    LIVE = "live"
    ROOM = "room"
    MEMBER = "member"


class ReportReason(str, enum.Enum):
    SPAM = "spam"
    HARASSMENT = "harassment"
    HATE = "hate"
    INAPPROPRIATE = "inappropriate"
    MINOR_SAFETY = "minor_safety"
    OTHER = "other"


class ReportStatus(str, enum.Enum):
    OPEN = "open"
    ACTIONED = "actioned"
    DISMISSED = "dismissed"


class ConnectProfile(Base):
    """Community identity: a display name, never a phone number. Adults only (declared)."""

    __tablename__ = "connect_profiles"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    display_name: Mapped[str] = mapped_column(String(80))
    region: Mapped[str] = mapped_column(String(100), default="")  # city or region, as the person writes it
    country: Mapped[str | None] = mapped_column(String(2))
    adult_confirmed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    rules_version: Mapped[str] = mapped_column(String(20))
    status: Mapped[ConnectStatus] = mapped_column(_enum(ConnectStatus, "connect_status"), default=ConnectStatus.ACTIVE)
    status_reason: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Room(Base):
    __tablename__ = "rooms"
    __table_args__ = (
        CheckConstraint("kind <> 'regional' OR (region IS NOT NULL AND NOT is_private)", name="room_regional_public"),
        CheckConstraint("kind <> 'family' OR is_private", name="room_family_private"),
        CheckConstraint("NOT is_private OR invite_code IS NOT NULL", name="room_private_has_code"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    kind: Mapped[RoomKind] = mapped_column(_enum(RoomKind, "room_kind"))
    name: Mapped[str] = mapped_column(String(120))
    description: Mapped[str] = mapped_column(Text, default="")
    language: Mapped[str] = mapped_column(String(8))
    region: Mapped[str | None] = mapped_column(String(100), index=True)  # required for regional rooms
    country: Mapped[str | None] = mapped_column(String(2))
    is_private: Mapped[bool] = mapped_column(Boolean)
    invite_code: Mapped[str | None] = mapped_column(String(16), unique=True)
    members_can_host: Mapped[bool] = mapped_column(Boolean, default=False)
    status: Mapped[RoomStatus] = mapped_column(_enum(RoomStatus, "room_status"), default=RoomStatus.ACTIVE)
    status_reason: Mapped[str] = mapped_column(Text, default="")
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoomMember(Base):
    __tablename__ = "room_members"
    __table_args__ = (Index("uq_room_one_owner", "room_id", unique=True, postgresql_where=text("role = 'owner'")),)

    room_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("rooms.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                               index=True)
    role: Mapped[MemberRole] = mapped_column(_enum(MemberRole, "member_role"), default=MemberRole.MEMBER)
    joined_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoomBan(Base):
    """Removed from a room by its moderators: cannot join again, even with the invite code."""

    __tablename__ = "room_bans"

    room_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("rooms.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    banned_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    reason: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoomPost(Base):
    __tablename__ = "room_posts"
    __table_args__ = (Index("ix_room_posts_room_created", "room_id", "created_at"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    room_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("rooms.id", ondelete="CASCADE"))
    author_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    body: Mapped[str] = mapped_column(Text)
    status: Mapped[PostStatus] = mapped_column(_enum(PostStatus, "post_status"), default=PostStatus.VISIBLE)
    removed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    removal_reason: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class PostLike(Base):
    __tablename__ = "post_likes"

    post_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("room_posts.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoomLive(Base):
    """A live hosted by a member in their room. Never recorded; streaming simulated or Cloudflare."""

    __tablename__ = "room_lives"
    __table_args__ = (
        # at most one live on air per room
        Index("uq_room_one_live", "room_id", unique=True, postgresql_where=text("status = 'live'")),
        CheckConstraint("NOT features_minor OR consent_text_version IS NOT NULL", name="room_live_minor_consent"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    room_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("rooms.id", ondelete="CASCADE"), index=True)
    host_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    scheduled_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    status: Mapped[RoomLiveStatus] = mapped_column(_enum(RoomLiveStatus, "room_live_status"))
    # A child appears: the host is their parent or guardian and accepted this consent text version.
    features_minor: Mapped[bool] = mapped_column(Boolean, default=False)
    consent_text_version: Mapped[str | None] = mapped_column(String(20))
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    review_note: Mapped[str] = mapped_column(Text, default="")
    recitation_active: Mapped[bool] = mapped_column(Boolean, default=False)
    provider: Mapped[str] = mapped_column(String(40), default="simulated")
    provider_ref: Mapped[str] = mapped_column(String(120))
    provider_purged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_by_moderator: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RoomLiveLike(Base):
    """A like on a room live, only accepted outside recitation."""

    __tablename__ = "room_live_likes"

    live_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("room_lives.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Report(Base):
    __tablename__ = "reports"
    __table_args__ = (
        # one open report per person and target
        Index("uq_report_open", "target_type", "target_id", "reporter_id", unique=True,
              postgresql_where=text("status = 'open'")),
        Index("ix_reports_status_created", "status", "created_at"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    target_type: Mapped[ReportTarget] = mapped_column(_enum(ReportTarget, "report_target"))
    target_id: Mapped[uuid.UUID] = mapped_column()
    room_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("rooms.id", ondelete="CASCADE"), index=True)
    reporter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    reason: Mapped[ReportReason] = mapped_column(_enum(ReportReason, "report_reason"))
    note: Mapped[str] = mapped_column(Text, default="")
    status: Mapped[ReportStatus] = mapped_column(_enum(ReportStatus, "report_status"), default=ReportStatus.OPEN)
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    review_note: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# ---------------------------------------------------------------------------------------------
# Nafar Impact: support for daaras and their learners
#
#   daaras (proposed by an adult who represents it, validated by the committee or an admin
#           before anyone sees it) -> daara_needs (validated too) -> pledges (SIMULATED promises)
#
# Children are protected: there is no learner profile, no child's name and no photo here. A need
# says how many learners it helps, never who. No ranking: daaras are listed by name, needs by
# date, never by money raised. Payments are simulated: a pledge is a promise, no money moves.
# ---------------------------------------------------------------------------------------------
class DaaraStatus(str, enum.Enum):
    PENDING = "pending"  # waiting for the committee
    APPROVED = "approved"  # visible to everyone
    REJECTED = "rejected"  # with a note; the representative may correct and resubmit
    SUSPENDED = "suspended"  # hidden at once, with its needs


class NeedCategory(str, enum.Enum):
    FOOD = "food"
    BOOKS = "books"  # mushafs, slates, notebooks
    LIGHTING = "lighting"
    WATER = "water"
    HEALTH = "health"
    SHELTER = "shelter"  # roof, mats, rent, repairs
    TEACHER_SUPPORT = "teacher_support"
    OTHER = "other"


class NeedStatus(str, enum.Enum):
    PENDING = "pending"  # waiting for the committee
    OPEN = "open"  # visible, accepts pledges
    FUNDED = "funded"  # pledges reached the target
    CLOSED = "closed"  # the daara reported what was done
    REJECTED = "rejected"
    WITHDRAWN = "withdrawn"  # by the daara, before any pledge


class PledgeStatus(str, enum.Enum):
    PROMISED = "promised"
    CANCELLED = "cancelled"


class Daara(Base):
    __tablename__ = "daaras"
    __table_args__ = (
        CheckConstraint("learners_count BETWEEN 0 AND 5000", name="daara_learners_range"),
        CheckConstraint("teachers_count BETWEEN 0 AND 500", name="daara_teachers_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    rep_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    name: Mapped[str] = mapped_column(String(160))
    region: Mapped[str] = mapped_column(String(100))
    city: Mapped[str] = mapped_column(String(100))
    description: Mapped[str] = mapped_column(Text, default="")
    riwayat: Mapped[list] = mapped_column(JSON)  # riwaya values taught (informative)
    languages: Mapped[list] = mapped_column(JSON)
    learners_count: Mapped[int] = mapped_column(Integer, default=0)  # approximate, never a list of names
    teachers_count: Mapped[int] = mapped_column(Integer, default=0)
    # The representative declared being an adult and accepted this version of the Impact charter.
    charter_version: Mapped[str] = mapped_column(String(20))
    status: Mapped[DaaraStatus] = mapped_column(_enum(DaaraStatus, "daara_status"), default=DaaraStatus.PENDING,
                                                index=True)
    review_note: Mapped[str] = mapped_column(Text, default="")
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class DaaraNeed(Base):
    __tablename__ = "daara_needs"
    __table_args__ = (
        CheckConstraint("target_xof BETWEEN 1000 AND 50000000", name="need_target_range"),
        CheckConstraint("pledged_xof >= 0 AND pledged_xof <= target_xof", name="need_pledged_range"),
        CheckConstraint("learners_helped BETWEEN 0 AND 5000", name="need_learners_range"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    daara_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("daaras.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(160))
    description: Mapped[str] = mapped_column(Text, default="")
    category: Mapped[NeedCategory] = mapped_column(_enum(NeedCategory, "need_category"))
    target_xof: Mapped[int] = mapped_column(Integer)
    pledged_xof: Mapped[int] = mapped_column(Integer, default=0)  # sum of active promises (simulated)
    learners_helped: Mapped[int] = mapped_column(Integer, default=0)  # how many, never who
    status: Mapped[NeedStatus] = mapped_column(_enum(NeedStatus, "need_status"), default=NeedStatus.PENDING,
                                               index=True)
    review_note: Mapped[str] = mapped_column(Text, default="")
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    report: Mapped[str] = mapped_column(Text, default="")  # what the daara did with the support
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    opened_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    closed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Pledge(Base):
    """A SIMULATED promise of support. No money moves; the daara only sees totals, never who."""

    __tablename__ = "pledges"
    __table_args__ = (CheckConstraint("amount_xof BETWEEN 500 AND 5000000", name="pledge_amount_range"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    need_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("daara_needs.id", ondelete="CASCADE"), index=True)
    donor_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    amount_xof: Mapped[int] = mapped_column(Integer)
    status: Mapped[PledgeStatus] = mapped_column(_enum(PledgeStatus, "pledge_status"), default=PledgeStatus.PROMISED)
    simulated: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    cancelled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


# ====================================================================== Nafar Watch: videos and recitals
class ClipStatus(str, enum.Enum):
    UPLOADING = "uploading"
    PROCESSING = "processing"
    PENDING_REVIEW = "pending_review"  # a reviewer listens before anyone else sees it
    PUBLISHED = "published"
    PRIVATE = "private"  # ready, seen by its author only (no review needed while nobody else sees it)
    REJECTED = "rejected"  # unreadable file, or refused by a reviewer (reason given)
    REMOVED = "removed"  # taken down later by its author or a moderator


class Follow(Base):
    """Someone follows a creator (talent, daara, host). Counts only: no ranking anywhere."""

    __tablename__ = "follows"
    __table_args__ = (CheckConstraint("follower_id <> creator_id", name="follow_not_self"),)

    follower_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    creator_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                                  index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class CreatorProfile(Base):
    """What the committee adds to a community profile: the 'verified talent' badge and where the
    talent was discovered (e.g. a tour stop). Never a score."""

    __tablename__ = "creator_profiles"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    bio: Mapped[str] = mapped_column(Text, default="")
    verified_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    verified_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    discovered_note: Mapped[str] = mapped_column(String(200), default="")


class Clip(Base):
    """A recitation video posted in the app. Reviewed by a person before it is published.

    When a child appears, the poster is their parent, guardian or teacher with the guardian's
    consent, and the clip is kept as sound only (no face, no picture)."""

    __tablename__ = "clips"
    __table_args__ = (
        CheckConstraint("NOT features_minor OR consent_text_version IS NOT NULL", name="clip_minor_consent"),
        CheckConstraint("surah IS NULL OR surah BETWEEN 1 AND 114", name="clip_surah_range"),
        CheckConstraint("ayah_from IS NULL OR ayah_to IS NULL OR ayah_from <= ayah_to", name="clip_ayah_order"),
        CheckConstraint("upload_offset >= 0 AND upload_offset <= upload_length", name="clip_upload_offset"),
        Index("ix_clips_published", "status", "published_at"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    author_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(160))
    description: Mapped[str] = mapped_column(Text, default="")
    riwaya: Mapped[Riwaya] = mapped_column(_enum(Riwaya, "riwaya"))
    surah: Mapped[int | None] = mapped_column(Integer)
    ayah_from: Mapped[int | None] = mapped_column(Integer)
    ayah_to: Mapped[int | None] = mapped_column(Integer)
    region: Mapped[str] = mapped_column(String(100), default="")
    features_minor: Mapped[bool] = mapped_column(Boolean, default=False)
    consent_text_version: Mapped[str | None] = mapped_column(String(20))
    # The author's choice: private videos are kept for themselves; public ones are reviewed, then published.
    private: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    # The author's choice: also shown on the Talents page (once published), under their name.
    in_talents: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    # Set for the replay of a recital (imported by the worker, reviewed like any video).
    recital_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("recitals.id", ondelete="SET NULL"), index=True)
    kind: Mapped[str] = mapped_column(String(12), default="upload")  # upload | replay | highlight
    status: Mapped[ClipStatus] = mapped_column(_enum(ClipStatus, "clip_status"), default=ClipStatus.UPLOADING)
    status_reason: Mapped[str] = mapped_column(Text, default="")
    # upload (tus) and processing
    upload_length: Mapped[int] = mapped_column(BigInteger)
    upload_offset: Mapped[int] = mapped_column(BigInteger, default=0)
    raw_path: Mapped[str | None] = mapped_column(String(300))
    video_key: Mapped[str | None] = mapped_column(String(300))  # mp4 (or m4a when sound only)
    poster_key: Mapped[str | None] = mapped_column(String(300))  # jpg; never for a clip with a child
    audio_only: Mapped[bool] = mapped_column(Boolean, default=False)
    duration_s: Mapped[float | None] = mapped_column(Float)
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    claimed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    # review
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipLike(Base):
    __tablename__ = "clip_likes"

    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipSave(Base):
    __tablename__ = "clip_saves"

    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                               index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipView(Base):
    """One view per person and clip (counted after a few seconds of watching)."""

    __tablename__ = "clip_views"

    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipComment(Base):
    __tablename__ = "clip_comments"
    __table_args__ = (Index("ix_clip_comments_clip_created", "clip_id", "created_at"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"))
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    body: Mapped[str] = mapped_column(String(500))
    removed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipReport(Base):
    """A report on a published clip. Three open reports hide it until a reviewer looks."""

    __tablename__ = "clip_reports"

    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"), primary_key=True)
    reporter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    reason: Mapped[ReportReason] = mapped_column(_enum(ReportReason, "report_reason"))
    note: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipCollection(Base):
    """A selection made by the team ("Talents découverts cette semaine", "Sourate Al-Mulk par 10 voix").
    Shown in the order the team chose, never by popularity."""

    __tablename__ = "clip_collections"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    title: Mapped[str] = mapped_column(String(120))
    description: Mapped[str] = mapped_column(Text, default="")
    position: Mapped[int] = mapped_column(Integer, default=0)
    active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ClipCollectionItem(Base):
    __tablename__ = "clip_collection_items"

    collection_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clip_collections.id", ondelete="CASCADE"),
                                                     primary_key=True)
    clip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("clips.id", ondelete="CASCADE"), primary_key=True)
    position: Mapped[int] = mapped_column(Integer, default=0)


class RecitalAudience(str, enum.Enum):
    PUBLIC = "public"
    FOLLOWERS = "followers"
    INVITE = "invite"


class SpeakPolicy(str, enum.Enum):
    NONE = "none"  # everyone listens
    REQUEST = "request"  # anyone seated may ask; the host or a moderator decides each time
    INVITED = "invited"  # only people the host invites go on stage


class RecitalStatus(str, enum.Enum):
    SCHEDULED = "scheduled"
    LIVE = "live"
    ENDED = "ended"
    CANCELLED = "cancelled"


class SeatState(str, enum.Enum):
    SEATED = "seated"
    WAITING = "waiting"


class SpeakStatus(str, enum.Enum):
    PENDING = "pending"  # asked, waiting for the host
    INVITED = "invited"  # the host invited, waiting for the person
    ON_STAGE = "on_stage"
    REFUSED = "refused"
    DONE = "done"  # left or was taken off the stage
    CANCELLED = "cancelled"


OPEN_SPEAK = (SpeakStatus.PENDING, SpeakStatus.INVITED, SpeakStatus.ON_STAGE)


class RecitalBroadcast(str, enum.Enum):
    """How the host sends the recital: from the app on their phone (WebRTC, not recordable),
    or from an encoder such as OBS (RTMPS/SRT, can keep a replay)."""

    PHONE = "phone"
    ENCODER = "encoder"


class Recital(Base):
    """A live recital anyone in the community can host, with a fixed number of places.

    `seats_taken` is only changed by conditional UPDATEs, and the CHECK keeps it within the
    capacity whatever the concurrency: a full recital sends newcomers to the waiting list."""

    __tablename__ = "recitals"
    __table_args__ = (
        CheckConstraint("capacity BETWEEN 1 AND 50000", name="recital_capacity_range"),
        CheckConstraint("seats_taken >= 0 AND seats_taken <= capacity", name="recital_seats_within_capacity"),
        CheckConstraint("audience <> 'invite' OR invite_code IS NOT NULL", name="recital_invite_has_code"),
        CheckConstraint("slow_mode_s BETWEEN 0 AND 600", name="recital_slow_mode_range"),
        CheckConstraint("cohost_id IS NULL OR cohost_id <> host_id", name="recital_cohost_not_host"),
        CheckConstraint("cohost_id IS NOT NULL OR NOT cohost_accepted", name="recital_cohost_accepted_needs_cohost"),
        Index("uq_recital_host_one_live", "host_id", unique=True, postgresql_where=text("status = 'live'")),
        Index("ix_recitals_status_time", "status", "scheduled_at"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    host_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(160))
    description: Mapped[str] = mapped_column(Text, default="")
    scheduled_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    riwaya: Mapped[Riwaya] = mapped_column(_enum(Riwaya, "riwaya"))  # one reading per recital, never mixed
    audience: Mapped[RecitalAudience] = mapped_column(_enum(RecitalAudience, "recital_audience"))
    invite_code: Mapped[str | None] = mapped_column(String(16), unique=True)
    capacity: Mapped[int] = mapped_column(Integer)
    seats_taken: Mapped[int] = mapped_column(Integer, default=0)
    speak_policy: Mapped[SpeakPolicy] = mapped_column(_enum(SpeakPolicy, "speak_policy"))
    status: Mapped[RecitalStatus] = mapped_column(_enum(RecitalStatus, "recital_status"),
                                                  default=RecitalStatus.SCHEDULED)
    recitation_active: Mapped[bool] = mapped_column(Boolean, default=False)
    entries_closed: Mapped[bool] = mapped_column(Boolean, default=False)
    slow_mode_s: Mapped[int] = mapped_column(Integer, default=0)
    blocked_words: Mapped[list] = mapped_column(JSON, default=list)
    provider: Mapped[str] = mapped_column(String(40), default="pending")
    provider_ref: Mapped[str] = mapped_column(String(120), default="")
    provider_purged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    broadcast: Mapped[RecitalBroadcast] = mapped_column(_enum(RecitalBroadcast, "recital_broadcast"),
                                                        default=RecitalBroadcast.PHONE)
    # Replay: recorded by the provider, imported as a video that a person reviews before anyone sees it.
    keep_replay: Mapped[bool] = mapped_column(Boolean, default=False)
    replay_state: Mapped[str] = mapped_column(String(20), default="")  # waiting|downloading|imported|none|failed
    replay_ref: Mapped[str] = mapped_column(String(120), default="")  # provider recording id
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    ended_by_moderator: Mapped[bool] = mapped_column(Boolean, default=False)
    # Co-host: invited by the host, runs the régie with them once they accept (never ends the recital).
    cohost_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    cohost_accepted: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RecitalSeat(Base):
    __tablename__ = "recital_seats"
    __table_args__ = (Index("ix_recital_seats_waiting", "recital_id", "state", "joined_at"),)

    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                               index=True)
    state: Mapped[SeatState] = mapped_column(_enum(SeatState, "seat_state"))
    joined_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RecitalModerator(Base):
    __tablename__ = "recital_moderators"

    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    added_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RecitalBan(Base):
    __tablename__ = "recital_bans"

    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    banned_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    reason: Mapped[str] = mapped_column(String(300), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RecitalGuest(Base):
    """Someone the host invited by name (at most five per recital). A guest finds the recital in
    their notifications and takes a place without the code, even when it is invitation-only."""

    __tablename__ = "recital_guests"

    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
                                               index=True)
    invited_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class SpeakRequest(Base):
    """Asking for (or being invited to) the stage. When a child speaks, the request comes from their
    parent or guardian with consent, and the child is heard with the camera off."""

    __tablename__ = "speak_requests"
    __table_args__ = (
        Index("uq_speak_open", "recital_id", "user_id", unique=True,
              postgresql_where=text("status IN ('pending', 'invited', 'on_stage')")),
        CheckConstraint("NOT for_minor OR consent_text_version IS NOT NULL", name="speak_minor_consent"),
        Index("ix_speak_media_ref", "media_ref", unique=True, postgresql_where=text("media_ref IS NOT NULL")),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    note: Mapped[str] = mapped_column(String(200), default="")
    for_minor: Mapped[bool] = mapped_column(Boolean, default=False)
    consent_text_version: Mapped[str | None] = mapped_column(String(20))
    status: Mapped[SpeakStatus] = mapped_column(_enum(SpeakStatus, "speak_status"))
    muted: Mapped[bool] = mapped_column(Boolean, default=False)
    # Surprise: invited from another live (a community room or another recital), shown to them.
    surprise_from: Mapped[str] = mapped_column(String(200), default="")
    # On stage: the guest's own WebRTC path on the live server (camera and microphone), never recorded.
    media_ref: Mapped[str | None] = mapped_column(String(64))
    decided_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class HighlightState(str, enum.Enum):
    MARKED = "marked"  # marked live, waiting for the replay
    CUT = "cut"  # a video was made from the replay; a person reviews it before anyone sees it
    SKIPPED = "skipped"  # no replay to cut from
    FAILED = "failed"


class RecitalHighlight(Base):
    """A strong moment marked live by the régie. Cut from the replay into its own video, reviewed by a
    person before it reaches the feed. Never chosen by audience numbers."""

    __tablename__ = "recital_highlights"
    __table_args__ = (
        CheckConstraint("at_s >= 0", name="highlight_at_positive"),
        CheckConstraint("duration_s BETWEEN 10 AND 180", name="highlight_duration_range"),
        Index("ix_recital_highlights_recital", "recital_id", "at_s"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"))
    title: Mapped[str] = mapped_column(String(160))
    at_s: Mapped[int] = mapped_column(Integer)  # start, in seconds from the start of the recital
    duration_s: Mapped[int] = mapped_column(Integer)
    state: Mapped[HighlightState] = mapped_column(_enum(HighlightState, "highlight_state"),
                                                  default=HighlightState.MARKED)
    clip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("clips.id", ondelete="SET NULL"))
    marked_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class RecitalMessage(Base):
    __tablename__ = "recital_messages"
    __table_args__ = (Index("ix_recital_messages_time", "recital_id", "created_at"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    recital_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"))
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    body: Mapped[str] = mapped_column(String(300))
    removed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# ---------------------------------------------------------------------------------------------
# Notifications and tours (step 6)
#
# Notifications live in the app (a bell): a talent I follow goes live or publishes, a reminder I
# set, an invitation to the stage. Text is never stored: a kind and a few values, written in the
# reader's language by the app. Sending to many followers happens in the worker, in batches, so a
# talent with millions of followers never slows a request down. Phone push comes with the stores.


class NotificationKind(str, enum.Enum):
    LIVE_FOLLOWED = "live_followed"  # a host I follow is on air
    CLIP_FOLLOWED = "clip_followed"  # a talent I follow published a recitation
    REMINDER_RECITAL = "reminder_recital"
    REMINDER_EVENT = "reminder_event"
    INVITATION = "invitation"  # to the stage, a Surprise, or to co-host


class Notification(Base):
    __tablename__ = "notifications"
    __table_args__ = (
        Index("ix_notifications_user_time", "user_id", "created_at"),
        Index("uq_notification_once", "user_id", "kind", "ref", unique=True),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    kind: Mapped[NotificationKind] = mapped_column(_enum(NotificationKind, "notification_kind"))
    ref: Mapped[str] = mapped_column(String(80))  # what it is about (once per person): recital id...
    params: Mapped[dict] = mapped_column(JSON, default=dict)  # names and titles, no personal data
    read_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class NotificationPrefs(Base):
    """What a person wants to hear about. No row: everything on."""

    __tablename__ = "notification_prefs"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    lives: Mapped[bool] = mapped_column(Boolean, default=True)
    clips: Mapped[bool] = mapped_column(Boolean, default=True)
    reminders: Mapped[bool] = mapped_column(Boolean, default=True)
    invitations: Mapped[bool] = mapped_column(Boolean, default=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class NotificationFanout(Base):
    """'Tell the followers of X': sent by the worker in batches, resumable (`cursor`)."""

    __tablename__ = "notification_fanouts"
    __table_args__ = (Index("ix_fanouts_pending", "done_at", "created_at"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    kind: Mapped[NotificationKind] = mapped_column(_enum(NotificationKind, "notification_kind"))
    ref: Mapped[str] = mapped_column(String(80))
    params: Mapped[dict] = mapped_column(JSON, default=dict)
    followers_of: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    cursor: Mapped[uuid.UUID | None] = mapped_column()  # last follower reached
    sent: Mapped[int] = mapped_column(Integer, default=0)
    done_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Reminder(Base):
    """'Remind me': a recital (10 minutes before) or an event (30 minutes before)."""

    __tablename__ = "reminders"
    __table_args__ = (
        CheckConstraint("target_kind IN ('recital', 'event')", name="reminder_target_kind"),
        Index("ix_reminders_due", "sent_at", "remind_at"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    target_kind: Mapped[str] = mapped_column(String(10), primary_key=True)
    target_id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    remind_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    sent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class TourStatus(str, enum.Enum):
    DRAFT = "draft"
    PUBLISHED = "published"


class Tour(Base):
    """A tour of the team through towns and daaras, to discover voices. Shown as a map."""

    __tablename__ = "tours"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    title: Mapped[str] = mapped_column(String(160))
    description: Mapped[str] = mapped_column(Text, default="")
    status: Mapped[TourStatus] = mapped_column(_enum(TourStatus, "tour_status"), default=TourStatus.DRAFT)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    stops: Mapped[list["TourStop"]] = relationship(
        back_populates="tour", cascade="all, delete-orphan", order_by="TourStop.position")


class TourStop(Base):
    """A town on the tour. `talents_found` counts every voice heard there, children included, but only
    verified adult talents are named (each one linked to their page)."""

    __tablename__ = "tour_stops"
    __table_args__ = (
        UniqueConstraint("tour_id", "position", name="uq_tour_stop_position"),
        CheckConstraint("latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180", name="tour_stop_coords"),
        CheckConstraint("talents_found >= 0", name="tour_stop_talents_positive"),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    tour_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("tours.id", ondelete="CASCADE"), index=True)
    position: Mapped[int] = mapped_column(Integer)
    city: Mapped[str] = mapped_column(String(120))
    region: Mapped[str] = mapped_column(String(120), default="")
    country: Mapped[str] = mapped_column(String(2), default="SN")
    latitude: Mapped[float] = mapped_column(Float)
    longitude: Mapped[float] = mapped_column(Float)
    visited_on: Mapped[date | None] = mapped_column(Date)
    summary: Mapped[str] = mapped_column(Text, default="")
    talents_found: Mapped[int] = mapped_column(Integer, default=0)
    event_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("events.id", ondelete="SET NULL"))

    tour: Mapped[Tour] = relationship(back_populates="stops")


class TourStopTalent(Base):
    __tablename__ = "tour_stop_talents"

    stop_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("tour_stops.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
