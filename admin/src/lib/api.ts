/**
 * NAFAR admin — typed API client.
 *
 * Mirrors backend/openapi.json exactly (schemas and paths). Everything that
 * talks to the FastAPI backend lives in this single file so that contract
 * changes can be fixed in one place.
 *
 * Auth: bearer JWT stored in localStorage (DEV ONLY). The production target is
 * an httpOnly, Secure, SameSite=strict cookie set by the backend — see README.
 */

export const API_BASE_URL = (process.env.NEXT_PUBLIC_API_BASE_URL ?? "http://localhost:8000").replace(
  /\/+$/,
  "",
);

const TOKEN_KEY = "nafar_admin_token";

// ---------------------------------------------------------------------------
// Schemas (backend/openapi.json → components.schemas)
// ---------------------------------------------------------------------------

export type Language = "fr" | "en" | "ar" | "wo";

export type Role =
  | "guest"
  | "listener"
  | "reciter"
  | "guardian"
  | "school_rep"
  | "teacher"
  | "juror"
  | "regional_coord"
  | "organizer"
  | "venue_manager"
  | "event_staff"
  | "media_team"
  | "sponsor"
  | "committee"
  | "platform_admin";

export type ScopeType = "platform" | "region" | "event" | "venue" | "school" | "family" | "competition";

/** RoleOut */
export interface RoleOut {
  /** Present on admin views; needed to revoke the role. */
  id?: string | null;
  role: Role;
  scope_type: ScopeType;
  scope_id: string | null;
}

/** AdminUserOut — one person who signed up (platform admin view). */
export interface AdminUserOut {
  id: string;
  full_name: string;
  phone: string | null;
  email: string | null;
  preferred_language: string;
  created_at: string;
  is_active: boolean;
  phone_verified: boolean;
  created_via_assisted: boolean;
  demo: boolean;
  region: string;
  country: string | null;
  roles: RoleOut[];
}

/** AdminUsersOut — counts leave demo accounts out. */
export interface AdminUsersOut {
  total: number;
  last_24h: number;
  last_7d: number;
  matching: number;
  items: AdminUserOut[];
}

/** OverviewOut — the admin cockpit (`GET /admin/overview`). */
export interface OverviewOut {
  users_total: number;
  users_24h: number;
  users_7d: number;
  users_suspended: number;
  signups_14d: { day: string; count: number }[];
  recent_signups: { id: string; full_name: string; created_at: string }[];
  queues: Record<"venues" | "teachers" | "daaras" | "videos" | "reports", number>;
  live_now: number;
  events_active: number;
  clips_published: number;
  recitals_upcoming: number;
  activity: { id: number; at: string; action: string; actor: string; entity_type: string; entity_id: string }[];
}

export type LiveState = "on_air" | "upcoming" | "past";

/** AdminLiveOut — one live, whatever its kind (`GET /admin/lives`). */
export interface AdminLiveOut {
  kind: "recital" | "room" | "event";
  id: string;
  title: string;
  host_name: string;
  place: string;
  event_id: string | null;
  private: boolean;
  state: LiveState;
  cancelled: boolean;
  late: boolean;
  ended_by_moderator: boolean;
  scheduled_at: string;
  started_at: string | null;
  ended_at: string | null;
  created_at: string;
  seats_taken: number | null;
  capacity: number | null;
  here: number | null;
  can_end: boolean;
  simulated: boolean;
}

export interface AdminLivesOut {
  counts: Record<LiveState, number>;
  items: AdminLiveOut[];
}

/** AudienceMemberOut — someone who joined a recital. */
export interface AudienceMemberOut {
  user_id: string;
  display_name: string;
  region: string;
  seat: "seated" | "waiting";
  is_moderator: boolean;
  joined_at: string;
  online: boolean;
}

/** BanOut — someone taken out of a recital. */
export interface BanOut {
  user_id: string;
  display_name: string;
  reason: string;
  created_at: string;
}

/** UserOut */
export interface UserOut {
  id: string;
  full_name: string;
  phone: string | null;
  /** Set once the user proved they receive SMS on `phone` (OTP sign-in). */
  phone_verified_at?: string | null;
  email: string | null;
  preferred_language: string;
  roles: RoleOut[];
}

/** TokenOut */
export interface TokenOut {
  access_token: string;
  token_type?: string;
  /** Only on `/auth/otp/verify`: true when the call created the account. */
  is_new_user?: boolean | null;
}

/** PublicConfigOut — what the sign-in page needs (no secret). */
export interface PublicConfigOut {
  captcha_required: boolean;
  captcha_site_key: string | null;
  simulated: Record<string, boolean>;
}

/** OtpRequestOut — `simulated_code` is only echoed in dev with simulated SMS. */
export interface OtpRequestOut {
  expires_at: string;
  simulated: boolean;
  simulated_code?: string | null;
}

/** OtpVerifyIn */
export interface OtpVerifyIn {
  /** E.164, e.g. +221771234567. */
  phone: string;
  /** Six digits. */
  code: string;
  /** Required only when the phone has no account yet (`full_name_required`). */
  full_name?: string | null;
  preferred_language?: Language;
}

export type EventStatus =
  | "draft"
  | "registration_open"
  | "registration_closed"
  | "allocated"
  | "postponed"
  | "cancelled"
  | "completed";

export type VenueKind = "arena" | "community_center" | "mosque" | "school" | "other";
export type VenueStatus = "pending" | "approved" | "rejected" | "suspended";

/** VenueOut */
export interface VenueOut {
  id: string;
  name: string;
  kind: VenueKind;
  city: string;
  region: string;
  country: string;
  latitude: number | null;
  longitude: number | null;
  max_capacity: number;
  accessibility_info: string | null;
  status: VenueStatus;
}

/** VenueIn */
export interface VenueIn {
  name: string;
  kind: VenueKind;
  city: string;
  region: string;
  country?: string;
  latitude?: number | null;
  longitude?: number | null;
  max_capacity: number;
  accessibility_info?: string | null;
}

/** CategoryIn */
export interface CategoryIn {
  code: string;
  name: string;
  quota_seats: number;
  priority?: number;
}

/** CategoryOut */
export interface CategoryOut {
  id: string;
  code: string;
  name: string;
  quota_seats: number;
  held_seats: number;
  priority: number;
}

export type CapacityStatus = "proposed" | "approved";

/** EventSessionOut: one dated occurrence of an event. */
export interface EventSessionOut {
  id: string;
  label: string;
  starts_at: string;
  ends_at: string | null;
}

/** EventSessionIn */
export interface EventSessionIn {
  label: string;
  starts_at: string;
  ends_at?: string | null;
}

/** QuotaTransferIn: move unheld seats between two categories of one event venue. */
export interface QuotaTransferIn {
  from_code: string;
  to_code: string;
  seats: number;
  reason: string;
}

/** EventVenueOut */
export interface EventVenueOut {
  event_venue_id: string;
  /** null: the event's own schedule */
  session_id: string | null;
  venue: VenueOut;
  approved_capacity: number;
  capacity_status: CapacityStatus;
  held_seats: number;
  categories: CategoryOut[];
}

/** EventVenueIn */
export interface EventVenueIn {
  venue_id: string;
  session_id?: string | null;
  approved_capacity: number;
  categories: CategoryIn[];
}

/** EventOut */
export interface EventOut {
  id: string;
  title: string;
  description: string;
  starts_at: string;
  ends_at: string | null;
  status: EventStatus;
  status_reason: string | null;
  registration_closes_at: string | null;
  confirmation_window_hours: number;
  max_party_size: number;
  remote_participation_enabled: boolean;
  sessions: EventSessionOut[];
  venues: EventVenueOut[];
}

/** EventIn */
export interface EventIn {
  title: string;
  description?: string;
  starts_at: string;
  ends_at?: string | null;
  registration_closes_at?: string | null;
  confirmation_window_hours?: number;
  max_party_size?: number;
  remote_participation_enabled?: boolean;
}

/** EventPatch */
export interface EventPatch {
  title?: string | null;
  description?: string | null;
  ends_at?: string | null;
  registration_closes_at?: string | null;
  confirmation_window_hours?: number | null;
  max_party_size?: number | null;
}

export type SensitiveActionKind = "cancel_event" | "postpone_event";
export type SensitiveActionStatus = "pending" | "executed" | "rejected";

/** SensitiveActionOut */
export interface SensitiveActionOut {
  id: string;
  kind: SensitiveActionKind;
  event_id: string;
  reason: string;
  payload: Record<string, unknown>;
  status: SensitiveActionStatus;
  requested_by: string;
  decided_by: string | null;
  created_at: string;
}

/** CommitOut */
export interface CommitOut {
  run_id: string;
  seed_hash: string;
  algorithm_version: string;
}

export type AllocationOutcome = "selected" | "waitlisted";
export type AllocationRunStatus = "committed" | "drawn";

/** AllocationResultOut */
export interface AllocationResultOut {
  rank: number;
  application_id_hash: string;
  category_code: string;
  party_size: number;
  outcome: AllocationOutcome;
}

/** AllocationRunOut */
export interface AllocationRunOut {
  id: string;
  event_venue_id: string;
  status: AllocationRunStatus;
  algorithm_version: string;
  seed_hash: string;
  seed: string | null;
  public_entropy: string | null;
  results_digest: string | null;
  /** Category quotas the draw used ({code: seats}); quotas may be redistributed after the draw. */
  draw_quotas?: Record<string, number> | null;
  draw_capacity?: number | null;
  draw_category_order?: string[] | null;
  committed_at: string;
  drawn_at: string | null;
  results: AllocationResultOut[];
  verification: string;
}

/** ScanConflictOut: offline scan accepted at a gate but refused at sync. */
export interface ScanConflictOut {
  scan_id: string;
  ticket_id: string | null;
  direction: "in" | "out";
  result: string;
  method: "qr" | "code";
  device_id: string;
  scanned_at: string;
  received_at: string;
  reviewed: boolean;
  review_note: string | null;
  /** Whether the caller may close it (supervisors); gate staff only see it. */
  can_review: boolean;
}

/** Live (increment 5) — LiveStatus / RelayStatus */
export type LiveStatus = "scheduled" | "live" | "ended";
export type RelayStatus = "planned" | "on_air" | "done";

/** RelaySegmentOut — NAFAR Relay: one city of the program. */
export interface RelaySegmentOut {
  id: string;
  position: number;
  city: string;
  country: string;
  reciter_name: string;
  scheduled_at: string | null;
  status: RelayStatus;
  /** Approved by the committee (required before going on air). */
  approved: boolean;
  started_at: string | null;
  ended_at: string | null;
}

/** LiveSessionOut — the main stage. The control room also sees unapproved Relay segments. */
export interface LiveSessionOut {
  id: string;
  event_id: string;
  title: string;
  status: LiveStatus;
  scheduled_at: string;
  started_at: string | null;
  ended_at: string | null;
  recitation_active: boolean;
  provider: string;
  relay: RelaySegmentOut[];
  /** What the signed-in caller may do on this session. */
  can_manage: boolean;
  can_approve_relay: boolean;
}

/** IngestOut — encoder settings for the venue. Secret: never stored by NAFAR, shown on demand. */
export interface IngestOut {
  rtmps_url: string;
  rtmps_key: string;
  srt_url: string;
  srt_stream_id: string;
  srt_passphrase: string;
}

/** LiveStateOut — public; audience is null during a recitation, numbers rounded down. */
export interface LiveStateOut {
  session_id: string;
  status: LiveStatus;
  recitation_active: boolean;
  on_air: RelaySegmentOut | null;
  next: RelaySegmentOut | null;
  lights: number | null;
  audience: number | null;
  generated_at: string;
}

/** DashboardOut — organiser board (aggregates only). */
export interface DashboardVenueOut {
  event_venue_id: string;
  venue_name: string;
  city: string;
  kind: VenueKind;
  approved_capacity: number;
  applications: number;
  confirmed_seats: number;
  checked_in_present: number;
  estimated_attendance: number | null;
}

export interface DashboardLiveOut {
  session_id: string;
  title: string;
  status: LiveStatus;
  recitation_active: boolean;
  /** Exact estimate for organisers; null if counters are unavailable. */
  audience: number | null;
  /** Only countries above the privacy threshold (500). */
  audience_by_country: Record<string, number>;
}

export interface DashboardOut {
  event_id: string;
  generated_at: string;
  applications: number;
  confirmed_seats: number;
  checked_in_present: number;
  /** False for someone who only sees some venues: event-wide figures are then null and `live` empty. */
  event_wide: boolean;
  remote_registrations: number | null;
  lights: number | null;
  venues: DashboardVenueOut[];
  live: DashboardLiveOut[];
}

/** ChecklistItemOut — venue readiness; every item is required before approval. */
export interface ChecklistItemOut {
  item: string;
  label: string;
  done: boolean;
  note: string | null;
  checked_at: string | null;
}

/** OccupancyOut */
export interface OccupancyOut {
  event_venue_id: string;
  approved_capacity: number;
  applications: number;
  applied_seats: number;
  selected_pending_seats: number;
  confirmed_seats: number;
  waitlisted_seats: number;
  checked_in_present: number;
  entries: number;
  exits: number;
  estimated_attendance: number | null;
  remote_registrations: number;
}

export type ApplicationMode = "physical" | "remote";
export type ApplicationStatus =
  | "applied"
  | "selected"
  | "waitlisted"
  | "confirmed"
  | "declined"
  | "expired"
  | "cancelled";

/** ApplicationOut */
export interface ApplicationOut {
  id: string;
  event_id: string;
  user_id: string;
  mode: ApplicationMode;
  event_venue_id: string | null;
  category_code?: string | null;
  party_size: number;
  accessibility_needs: string | null;
  status: ApplicationStatus;
  lottery_rank: number | null;
  waitlist_position?: number | null;
  confirm_deadline: string | null;
  created_at: string;
}

/** AssistedOtpOut */
export interface AssistedOtpOut {
  expires_at: string;
  simulated: boolean;
  simulated_code?: string | null;
}

/**
 * AssistedApplicationIn. Remote: send only `mode` (+ identity/otp).
 * Physical: `category_code` defaults server-side to "general".
 */
export type AssistedApplicationIn = {
  phone: string;
  full_name: string;
  otp_code: string;
} & (
  | { mode: "remote" }
  | {
      mode: "physical";
      event_venue_id: string;
      category_code?: string | null;
      party_size?: number;
      accessibility_needs?: string | null;
    }
);

export type ScanDirection = "in" | "out";
export type ScanResult =
  | "accepted"
  | "rejected_invalid"
  | "rejected_revoked"
  | "rejected_wrong_venue"
  | "rejected_already_inside"
  | "rejected_not_inside";

/** ScanIn */
export interface ScanIn {
  scan_id: string;
  qr_payload: string;
  direction: ScanDirection;
  device_id: string;
  scanned_at?: string | null;
}

/** ScanOut */
export interface ScanOut {
  scan_id: string;
  result: ScanResult;
  ticket_id: string | null;
  replayed?: boolean;
}

/** AuditLog rows (`GET /admin/audit-log` — untyped in the spec). */
export interface AuditEntry {
  id: string;
  at: string;
  actor_id: string | null;
  action: string;
  entity_type: string;
  entity_id: string;
  data: Record<string, unknown>;
}

// Backwards-friendly aliases used by pages.
export type Me = UserOut;
export type Venue = VenueOut;
export type EventDetail = EventOut;
export type EventSummary = EventOut;
export type EventVenue = EventVenueOut;
export type AllocationRun = AllocationRunOut;
export type Occupancy = OccupancyOut;

// ---------------------------------------------------------------------------
// Token storage
// ---------------------------------------------------------------------------

export function getToken(): string | null {
  if (typeof window === "undefined") return null;
  return window.localStorage.getItem(TOKEN_KEY);
}

export function setToken(token: string): void {
  window.localStorage.setItem(TOKEN_KEY, token);
}

export function clearToken(): void {
  if (typeof window === "undefined") return;
  window.localStorage.removeItem(TOKEN_KEY);
}

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/**
 * Backend errors are `{"detail": {"code", "message"}}` (DomainError) or, for
 * request validation, FastAPI's 422 `{"detail": [{loc, msg, type}, ...]}`.
 */
export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
    /** Stable machine code from `detail.code` (or "validation_error"/"network_error"). */
    public code: string | null = null,
    public body?: unknown,
  ) {
    super(message);
    this.name = "ApiError";
  }
}

/** French copy for known backend error codes (the backend messages are English). */
const ERROR_MESSAGES_FR: Record<string, string> = {
  invalid_credentials: "Identifiants incorrects.",
  invalid_token: "Session expirée. Veuillez vous reconnecter.",
  daara_not_approved: "Validez d'abord le daara.",
  note_required: "Écrivez une note pour expliquer la décision.",
  committee_cannot_judge: "Un membre du comité ne peut pas être juré du même concours.",
  conflicts_pending: "Examinez d'abord toutes les déclarations de conflit d'intérêts.",
  processing_pending: "Des enregistrements complets sont encore en préparation : réessayez dans un instant.",
  judging_started: "L'évaluation a commencé : utilisez « Je reconnais cette voix » sur l'audition.",
  captcha_failed: "La vérification anti-robot n'a pas abouti. Réessayez.",
  stream_unavailable: "Le fournisseur vidéo ne répond pas. Réessayez dans un instant.",
  simulated: "Ce direct utilise le fournisseur simulé : aucun encodeur à configurer.",
  rubric_frozen: "La grille est figée depuis le début de l'évaluation.",
  rubric_missing: "Définissez la grille avant d'ouvrir les candidatures.",
  not_enough_jurors: "Pas assez de jurés pour le nombre de jurés par audition.",
  evaluations_pending: "Tous les jurés n'ont pas encore noté cette audition.",
  decisions_pending: "Certaines auditions n'ont pas encore de décision.",
  already_evaluated: "Les notes sont définitives une fois envoyées.",
  scores_incomplete: "Notez chaque critère de la grille.",
  score_out_of_range: "Une note dépasse le maximum du critère.",
  not_authenticated: "Authentification requise.",
  forbidden: "Vous n'avez pas les droits nécessaires pour cette action.",
  account_exists: "Un compte existe déjà pour ce téléphone ou cet e-mail.",
  self_approval: "Un lieu ne peut pas être validé par son propre gestionnaire.",
  event_closed: "Cet événement ne peut plus être modifié.",
  rules_frozen: "Les règles d'attribution sont figées une fois les inscriptions ouvertes.",
  event_locked: "Les lieux ne peuvent être ajoutés qu'avant la clôture des inscriptions.",
  venue_not_approved: "Le lieu (ou sa capacité) n'est pas encore validé.",
  capacity_above_venue_max: "La capacité dépasse le maximum de sécurité déclaré du lieu.",
  duplicate_category: "Les codes de catégorie doivent être uniques.",
  quotas_exceed_capacity: "La somme des quotas dépasse la capacité approuvée.",
  venue_already_added: "Ce lieu est déjà rattaché à l'événement.",
  bad_transition: "Cette transition de statut n'est pas autorisée.",
  lottery_not_committed: "Engagez la graine du tirage pour chaque lieu avant de clôturer les inscriptions.",
  already_decided: "Cette action a déjà été tranchée.",
  commit_requires_open_registration: "La graine doit être engagée pendant que les inscriptions sont ouvertes.",
  already_committed: "Une graine est déjà engagée pour ce lieu.",
  already_drawn: "Ce tirage a déjà été effectué.",
  draw_requires_closed_registration: "Clôturez les inscriptions avant d'effectuer le tirage.",
  registration_not_open: "Les inscriptions ne sont pas ouvertes pour cet événement.",
  party_too_large: "Le groupe dépasse la taille maximale autorisée.",
  unknown_category: "Catégorie inconnue pour ce lieu.",
  remote_disabled: "La participation à distance n'est pas activée pour cet événement.",
  already_applied: "Une demande existe déjà pour cette personne et cet événement.",
  otp_invalid: "Code de vérification invalide ou expiré. Demandez un nouveau code.",
  rate_limited: "Trop de tentatives. Patientez quelques minutes avant de réessayer.",
  otp_rate_limited: "Trop de codes demandés pour ce numéro. Patientez quelques minutes avant de réessayer.",
  full_name_required: "Ce numéro n'a pas encore de compte : indiquez un nom pour le créer.",
  account_needs_staff_review: "Ce numéro est lié à un compte du personnel jamais vérifié : contactez le support.",
  account_disabled: "Ce compte est désactivé.",
  committee_approval_required: "Cette attribution de rôle nécessite l'approbation du comité.",
  scope_id_required: "Le périmètre (scope_id) est requis pour ce rôle.",
};

interface DomainErrorDetail {
  code: string;
  message: string;
}

function isDomainDetail(d: unknown): d is DomainErrorDetail {
  return !!d && typeof d === "object" && "code" in d && "message" in d;
}

function parseError(status: number, body: unknown): ApiError {
  const detail = body && typeof body === "object" && "detail" in body ? (body as { detail: unknown }).detail : undefined;
  if (isDomainDetail(detail)) {
    let text = ERROR_MESSAGES_FR[detail.code] ?? (detail.code.endsWith("_not_found") ? "Ressource introuvable." : null);
    // "forbidden" carries a specific reason (e.g. four-eyes rule): keep it as context.
    if (detail.code === "forbidden" && detail.message && detail.message !== "Not allowed") {
      text = `${text} (${detail.message})`;
    }
    text = text ?? detail.message;
    return new ApiError(status, text, detail.code, body);
  }
  if (Array.isArray(detail)) {
    const text = detail
      .map((d) => {
        if (!d || typeof d !== "object") return String(d);
        const e = d as { loc?: unknown[]; msg?: unknown };
        const field = Array.isArray(e.loc) ? e.loc.filter((x) => x !== "body").join(".") : "";
        return field ? `${field} : ${String(e.msg)}` : String(e.msg);
      })
      .join(" ; ");
    return new ApiError(status, `Données invalides — ${text}`, "validation_error", body);
  }
  if (typeof detail === "string") return new ApiError(status, detail, null, body);
  return new ApiError(status, `Erreur ${status}`, null, body);
}

// ---------------------------------------------------------------------------
// Core request helper
// ---------------------------------------------------------------------------

export function newIdempotencyKey(): string {
  if (typeof crypto !== "undefined" && "randomUUID" in crypto) return crypto.randomUUID();
  return `${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

interface RequestOptions {
  method?: "GET" | "POST" | "PATCH" | "PUT" | "DELETE";
  body?: unknown;
  /** Value for the `Idempotency-Key` header (only on endpoints that accept it). */
  idempotencyKey?: string;
  signal?: AbortSignal;
}

/**
 * A 401 `invalid_token` (expired or revoked server-side) always ends the
 * session; any other 401 does too, except under `/auth/*` where it only means
 * wrong credentials.
 */
export function shouldSignOut(status: number, code: string | null, path: string): boolean {
  if (status !== 401) return false;
  return code === "invalid_token" || !path.startsWith("/auth/");
}


// ---------------------------------------------------------------- Nafar Watch (videos)
export type ClipStatus = "uploading" | "processing" | "pending_review" | "published" | "private" | "rejected" | "removed";

export interface ClipOut {
  id: string;
  author_id: string;
  author_name: string;
  author_verified: boolean;
  title: string;
  description: string;
  riwaya: Riwaya;
  surah: number | null;
  surah_name: string | null;
  ayah_from: number | null;
  ayah_to: number | null;
  region: string;
  features_minor: boolean;
  audio_only: boolean;
  duration_s: number | null;
  status: ClipStatus;
  status_reason: string;
  video_url: string | null;
  poster_url: string | null;
  created_at: string;
  kind?: "upload" | "replay" | "highlight";
  private?: boolean;
}

export interface CollectionOut {
  id: string;
  title: string;
  description: string;
  position: number;
  active: boolean;
  clips: number;
  preview: ClipOut[];
}

export interface CollectionIn {
  title: string;
  description: string;
  position: number;
  active: boolean;
  clip_ids: string[];
}

export interface CreatorOut {
  user_id: string;
  display_name: string;
  region: string;
  bio: string;
  verified: boolean;
  discovered_note: string;
  followers: number;
  clips: number;
}

export interface TourStopTalentOut {
  user_id: string;
  display_name: string;
  region: string;
}

export interface TourStopOut {
  id: string;
  position: number;
  city: string;
  region: string;
  country: string;
  latitude: number;
  longitude: number;
  visited_on: string | null;
  summary: string;
  talents_found: number;
  talents: TourStopTalentOut[];
  event_id: string | null;
}

export interface TourOut {
  id: string;
  title: string;
  description: string;
  status: "draft" | "published";
  published_at: string | null;
  stops: TourStopOut[];
  can_manage: boolean;
}

export interface TourStopIn {
  city: string;
  region: string;
  country: string;
  latitude: number;
  longitude: number;
  visited_on: string | null;
  summary: string;
  talents_found: number;
}

export interface WaveOut {
  id: string;
  gate: string;
  starts_at: string;
  ends_at: string;
  capacity: number;
  assigned: number;
}

export type DoorStatus = "auto" | "open" | "full" | "closed";

export interface TonightVenueOut {
  event_venue_id: string;
  name: string;
  city: string;
  screening: boolean;
  door: "open" | "filling" | "full" | "closed";
  door_setting: DoorStatus;
  sold_out: boolean;
  fill_percent: number;
  message: string;
  updated_at: string | null;
}

async function request<T>(path: string, opts: RequestOptions = {}): Promise<T> {
  const headers: Record<string, string> = { Accept: "application/json" };
  const token = getToken();
  if (token) headers.Authorization = `Bearer ${token}`;
  if (opts.body !== undefined) headers["Content-Type"] = "application/json";
  if (opts.idempotencyKey) headers["Idempotency-Key"] = opts.idempotencyKey;

  let res: Response;
  try {
    res = await fetch(`${API_BASE_URL}${path}`, {
      method: opts.method ?? "GET",
      headers,
      body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
      signal: opts.signal,
      cache: "no-store",
    });
  } catch (e) {
    if (e instanceof DOMException && e.name === "AbortError") throw e;
    throw new ApiError(0, "Impossible de joindre le serveur. Vérifiez votre connexion.", "network_error");
  }

  const text = await res.text();
  let data: unknown = undefined;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = text;
    }
  }

  if (!res.ok) {
    const err = parseError(res.status, data);
    if (shouldSignOut(res.status, err.code, path)) {
      clearToken();
      if (typeof window !== "undefined" && !window.location.pathname.startsWith("/login")) {
        window.location.href = "/login";
      }
    }
    if (res.status === 429 && !err.code) {
      throw new ApiError(429, ERROR_MESSAGES_FR.rate_limited, "rate_limited", data);
    }
    throw err;
  }
  return data as T;
}

const enc = encodeURIComponent;

/** Authenticated binary download (e.g. the anonymised audition audio), as an object URL. */
export async function fetchObjectUrl(url: string): Promise<string> {
  const token = getToken();
  let res: Response;
  try {
    res = await fetch(url, { headers: token ? { Authorization: `Bearer ${token}` } : {}, cache: "no-store" });
  } catch {
    throw new ApiError(0, "Impossible de joindre le serveur. Vérifiez votre connexion.", "network_error");
  }
  if (!res.ok) {
    let data: unknown;
    try {
      data = await res.json();
    } catch {
      data = undefined;
    }
    throw parseError(res.status, data);
  }
  return URL.createObjectURL(await res.blob());
}

// ---------------------------------------------------------------------------
// Talents and jury (increment 6)
// ---------------------------------------------------------------------------

export type Riwaya = "hafs" | "warsh";
export type CompetitionStatus = "draft" | "open" | "judging" | "published";
export type SubmissionStatus = "uploading" | "processing" | "ready" | "duplicate" | "rejected" | "withdrawn";
export type Decision = "qualified" | "not_qualified";

export interface CriterionIn {
  code: string;
  label: string;
  description?: string;
  max_points: number;
  weight?: number;
}

export interface CriterionOut {
  code: string;
  label: string;
  description: string;
  max_points: number;
  weight: number;
}

export interface CompetitionIn {
  title: string;
  description?: string;
  riwaya: Riwaya;
  closes_at: string;
  min_age?: number | null;
  max_age?: number | null;
  jurors_per_submission?: number;
}

export interface CompetitionOut {
  id: string;
  title: string;
  description: string;
  riwaya: Riwaya;
  status: CompetitionStatus;
  closes_at: string;
  min_age: number | null;
  max_age: number | null;
  jurors_per_submission: number;
  criteria: CriterionOut[];
  judging_started_at: string | null;
  published_at: string | null;
}

export interface JurorOut {
  user_id: string;
  full_name: string;
  assigned: number;
  evaluated: number;
}

/** Committee view: counts per status, jurors and their load. */
export interface CompetitionAdminOut extends CompetitionOut {
  submissions_by_status: Record<string, number>;
  jurors: JurorOut[];
  missing_juror_slots: number;
}

/** Committee only: identities, to match conflict declarations. Never shown on the jury pages. */
export interface CandidateIdentityOut {
  candidate_id: string;
  full_name: string;
  region: string;
  birth_year: number;
}

export interface ConflictOut {
  id: string;
  person_name: string;
  relation: string;
  created_at: string;
  reviewed: boolean;
}

export interface ConflictAdminOut extends ConflictOut {
  juror_user_id: string;
  juror_name: string;
  matched_candidate_id: string | null;
  reviewed_at: string | null;
}

/** Ordered by anonymous code, never ranked. */
export interface ResultRowOut {
  submission_id: string;
  anon_code: string;
  status: SubmissionStatus;
  evaluations: number;
  expected: number;
  mean_total: number | null;
  spread: number | null;
  criteria_means: Record<string, number>;
  decision: Decision | null;
  decision_note: string | null;
}

export interface EvaluationOut {
  scores: Record<string, number>;
  total: number;
  feedback: string;
  submitted_at: string;
}

/** What a juror receives: no name, region, age, account or file metadata. */
export interface JuryAssignmentOut {
  id: string;
  anon_code: string;
  competition_id: string;
  competition_title: string;
  riwaya: Riwaya;
  criteria: CriterionOut[];
  duration_s: number | null;
  peaks: number[];
  audio_url: string;
  evaluation: EvaluationOut | null;
}

// ---------------------------------------------------------------------------
// Nafar Connect (community)
// ---------------------------------------------------------------------------

export type RoomKind = "family" | "community" | "regional";
export type RoomStatus = "active" | "suspended" | "archived";
export type MemberRole = "owner" | "moderator" | "member";
export type RoomLiveStatus = "pending_review" | "scheduled" | "live" | "ended" | "rejected";
export type ReportTarget = "post" | "live" | "room" | "member";
export type ReportReason = "spam" | "harassment" | "hate" | "inappropriate" | "minor_safety" | "other";
export type ReportStatus = "open" | "actioned" | "dismissed";
export type ReportAction =
  | "dismiss"
  | "remove_post"
  | "restore_post"
  | "end_live"
  | "remove_member"
  | "suspend_room"
  | "ban_user";

/** Version of the community rules the app shows (backend RULES_VERSION). */
export const CONNECT_RULES_VERSION = "2026-12-rules";

export interface ConnectProfileIn {
  display_name: string;
  region: string;
  country: string | null;
  /** "I am 18 or older": children never have a community account. */
  adult: boolean;
  rules_version: string;
}

export interface ConnectProfileOut {
  user_id: string;
  display_name: string;
  region: string;
  country: string | null;
  rules_version: string;
  status: "active" | "banned";
  status_reason: string;
  created_at: string;
}

export interface RoomIn {
  kind: RoomKind;
  name: string;
  description: string;
  language: Language;
  region: string | null;
  country: string | null;
  is_private: boolean;
  members_can_host: boolean;
}

/** Lists are sorted by name, never by `member_count`. */
export interface RoomOut {
  id: string;
  kind: RoomKind;
  name: string;
  description: string;
  language: string;
  region: string | null;
  country: string | null;
  is_private: boolean;
  members_can_host: boolean;
  status: RoomStatus;
  status_reason: string;
  member_count: number;
  live_now: boolean;
  my_role: MemberRole | null;
  invite_code: string | null;
  created_at: string;
}

/** Counters are null during a recitation: only the silent Light remains. */
export interface RoomLiveOut {
  id: string;
  room_id: string;
  room_name: string;
  host_id: string;
  host_name: string;
  title: string;
  scheduled_at: string;
  status: RoomLiveStatus;
  features_minor: boolean;
  review_note: string;
  recitation_active: boolean;
  started_at: string | null;
  ended_at: string | null;
  viewers: number | null;
  likes: number | null;
  lights: number | null;
  liked_by_me: boolean;
  lit_by_me: boolean;
  can_host: boolean;
  can_moderate: boolean;
  simulated: boolean;
}

/** The reporter is never part of a report seen by moderators. */
export interface ReportOut {
  id: string;
  target_type: ReportTarget;
  target_id: string;
  room_id: string;
  room_name: string;
  reason: ReportReason;
  note: string;
  status: ReportStatus;
  reports_on_target: number;
  excerpt: string;
  review_note: string;
  created_at: string;
  reviewed_at: string | null;
}

// ---------------------------------------------------------------------------
// Nafar Academy
// ---------------------------------------------------------------------------

export type TeacherStatus = "pending" | "approved" | "rejected" | "suspended";
export type CourseLevel = "beginner" | "intermediate" | "advanced";
export type CourseStatus = "draft" | "published" | "archived";
export type StepState = "learning" | "ready" | "validated";

/** SurahOut — verified metadata (quran-meta, MIT); verse count in the requested riwaya's counting. */
export interface SurahOut {
  number: number;
  name_ar: string;
  name_translit: string;
  ayahs: number;
}

export interface TeacherProfileIn {
  display_name: string;
  bio: string;
  riwayat: Riwaya[];
  ijaza: string;
  languages: Language[];
}

export interface TeacherProfileOut extends TeacherProfileIn {
  user_id: string;
  status: TeacherStatus;
  review_note: string;
  reviewed_at: string | null;
  created_at: string;
}

export interface CourseStepIn {
  surah: number;
  ayah_from: number;
  ayah_to: number;
}

export interface CourseStepOut extends CourseStepIn {
  id: string;
  position: number;
}

export interface CourseIn {
  title: string;
  description: string;
  riwaya: Riwaya;
  level: CourseLevel;
  language: Language;
  mode: string;
  min_age: number | null;
  max_age: number | null;
  max_learners: number;
}

export interface CourseOut extends CourseIn {
  id: string;
  teacher_user_id: string;
  teacher_name: string;
  seats_left: number;
  status: CourseStatus;
  steps: CourseStepOut[];
  published_at: string | null;
}

export interface StepProgressOut {
  step_id: string;
  /** null: not started. */
  state: StepState | null;
  teacher_note: string;
  validated_at: string | null;
  next_review_at: string | null;
  review_due: boolean;
}

/** What a teacher sees of a learner: a name and the minor flag, never contact data. */
export interface TeachingLearnerOut {
  enrollment_id: string;
  learner_name: string;
  is_minor: boolean;
  progress: StepProgressOut[];
  enrolled_at: string;
}

export interface TeachingCourseOut {
  course: CourseOut;
  learners: TeachingLearnerOut[];
}

// ---------------------------------------------------------------------------
// Nafar Impact (daaras, needs, simulated pledges)
// ---------------------------------------------------------------------------

export type DaaraStatus = "pending" | "approved" | "rejected" | "suspended";
export type NeedCategory =
  | "food"
  | "books"
  | "lighting"
  | "water"
  | "health"
  | "shelter"
  | "teacher_support"
  | "other";
export type NeedStatus = "pending" | "open" | "funded" | "closed" | "rejected" | "withdrawn";

/** DaaraOut — no child's name or photo; learners_count is an approximate total. */
export interface DaaraOut {
  id: string;
  name: string;
  region: string;
  city: string;
  description: string;
  riwayat: Riwaya[];
  languages: string[];
  learners_count: number;
  teachers_count: number;
  status: DaaraStatus;
  review_note: string;
  open_needs: number;
  is_mine: boolean;
  created_at: string;
  reviewed_at: string | null;
}

/** NeedOut — amounts in FCFA (XOF); pledged_xof sums SIMULATED promises. */
export interface NeedOut {
  id: string;
  daara_id: string;
  daara_name: string;
  region: string;
  city: string;
  title: string;
  description: string;
  category: NeedCategory;
  target_xof: number;
  pledged_xof: number;
  learners_helped: number;
  status: NeedStatus;
  review_note: string;
  report: string;
  is_mine: boolean;
  created_at: string;
  opened_at: string | null;
  closed_at: string | null;
}

export interface ImpactSummaryOut {
  daaras: number;
  open_needs: number;
  closed_needs: number;
  pledged_xof: number;
  simulated: boolean;
}

// ---------------------------------------------------------------------------
// Endpoints (backend/openapi.json → paths)
// ---------------------------------------------------------------------------

export const api = {
  // auth
  login: (identifier: string, password: string) =>
    request<TokenOut>("/auth/login", { method: "POST", body: { identifier, password } }),
  /** `POST /auth/otp/request` (202). 429 `otp_rate_limited` / `rate_limited` when abused. */
  requestOtp: (phone: string, language: Language = "fr", captchaToken?: string | null) =>
    request<OtpRequestOut>("/auth/otp/request", {
      method: "POST",
      body: { phone, language, ...(captchaToken ? { captcha_token: captchaToken } : {}) },
    }),
  /** `GET /config/public`: is the bot check required before a sign-in SMS? */
  publicConfig: () => request<PublicConfigOut>("/config/public"),
  /**
   * `POST /auth/otp/verify`. 422 `full_name_required` when the phone has no account:
   * resubmit the SAME code with `full_name` (it is not consumed). 422 `otp_invalid`.
   */
  verifyOtp: (body: OtpVerifyIn) => request<TokenOut>("/auth/otp/verify", { method: "POST", body }),
  me: () => request<UserOut>("/me"),

  /** `GET /admin/users` — everyone who signed up, newest first (platform admin; each read is audited). */
  listUsers: (params: { q?: string; includeDemo?: boolean; limit?: number; offset?: number } = {}) => {
    const q = new URLSearchParams();
    if (params.q) q.set("q", params.q);
    if (params.includeDemo) q.set("include_demo", "true");
    if (params.limit) q.set("limit", String(params.limit));
    if (params.offset) q.set("offset", String(params.offset));
    const qs = q.toString();
    return request<AdminUsersOut>(`/admin/users${qs ? `?${qs}` : ""}`);
  },

  /** `GET /admin/overview` — the whole platform at a glance (platform admin; audited). */
  overview: () => request<OverviewOut>("/admin/overview"),
  /** Every live ever created, by state (platform moderators; audited). */
  adminLives: (state: LiveState, offset = 0, limit = 50) =>
    request<AdminLivesOut>(`/admin/lives?state=${state}&offset=${offset}&limit=${limit}`),
  /** Ends a live on air, or cancels one that has not started. The reason goes to the audit log. */
  endAnyLive: (l: AdminLiveOut, reason: string) =>
    request<unknown>(
      `${l.kind === "recital" ? "/recitals" : l.kind === "room" ? "/connect/lives" : "/live-sessions"}/${enc(l.id)}/end`,
      { method: "POST", body: l.kind === "event" ? undefined : { reason } },
    ),
  recitalAudience: (id: string) => request<AudienceMemberOut[]>(`/recitals/${enc(id)}/audience`),
  recitalBans: (id: string) => request<BanOut[]>(`/recitals/${enc(id)}/bans`),
  takeOut: (id: string, userId: string) =>
    request<BanOut>(`/recitals/${enc(id)}/bans`, { method: "POST", body: { user_id: userId, reason: "" } }),
  letBack: (id: string, userId: string) =>
    request<void>(`/recitals/${enc(id)}/bans/${enc(userId)}`, { method: "DELETE" }),
  /** Blocks sign-in and ends every open session of that person. */
  suspendUser: (id: string, reason = "") =>
    request<{ id: string; is_active: boolean }>(`/admin/users/${enc(id)}/suspend`, { method: "POST", body: { reason } }),
  reactivateUser: (id: string) =>
    request<{ id: string; is_active: boolean }>(`/admin/users/${enc(id)}/reactivate`, { method: "POST" }),
  /** A one-time code (24 h) for someone who forgot their password. 409 for admins, committee and jurors. */
  issueResetCode: (id: string) =>
    request<{ code: string; expires_at: string }>(`/admin/users/${enc(id)}/reset-code`, { method: "POST" }),
  /** 409 `committee_approval_required` for committee/juror roles. */
  assignRole: (user_id: string, role: Role) =>
    request<RoleOut>("/admin/roles", { method: "POST", body: { user_id, role, scope_type: "platform" } }),
  revokeRole: (roleId: string) => request<void>(`/admin/roles/${enc(roleId)}`, { method: "DELETE" }),
  /** Notes a voice command in the audit log (only the words, never the sound). */
  voiceLog: (transcript: string, intent: string) =>
    request<void>("/admin/voice-log", { method: "POST", body: { transcript: transcript.slice(0, 200), intent } }),

  // venues
  /** `GET /venues?status=` — backend defaults to `approved`. */
  listVenues: (params: { status?: VenueStatus; region?: string } = {}) => {
    const q = new URLSearchParams();
    if (params.status) q.set("status", params.status);
    if (params.region) q.set("region", params.region);
    const qs = q.toString();
    return request<VenueOut[]>(`/venues${qs ? `?${qs}` : ""}`);
  },
  createVenue: (payload: VenueIn) => request<VenueOut>("/venues", { method: "POST", body: payload }),
  approveVenue: (id: string) => request<VenueOut>(`/venues/${enc(id)}/approve`, { method: "POST" }),

  // events
  listEvents: () => request<EventOut[]>("/events"),
  getEvent: (id: string) => request<EventOut>(`/events/${enc(id)}`),
  createEvent: (payload: EventIn) => request<EventOut>("/events", { method: "POST", body: payload }),
  updateEvent: (id: string, payload: EventPatch) =>
    request<EventOut>(`/events/${enc(id)}`, { method: "PATCH", body: payload }),
  /** Returns the whole event (201 EventOut). Capacity starts as `proposed`. */
  addEventVenue: (eventId: string, payload: EventVenueIn) =>
    request<EventOut>(`/events/${enc(eventId)}/venues`, { method: "POST", body: payload }),
  addSession: (eventId: string, payload: EventSessionIn) =>
    request<EventOut>(`/events/${enc(eventId)}/sessions`, { method: "POST", body: payload }),
  /** 409 `quota_in_use` when the source category does not have that many unheld seats. */
  transferQuota: (eventVenueId: string, payload: QuotaTransferIn, idempotencyKey: string) =>
    request<EventVenueOut>(`/event-venues/${enc(eventVenueId)}/quota-transfer`, {
      method: "POST",
      body: payload,
      idempotencyKey,
    }),
  /** Venue manager approves the proposed capacity. */
  approveCapacity: (eventVenueId: string) =>
    request<EventVenueOut>(`/event-venues/${enc(eventVenueId)}/approve-capacity`, { method: "POST" }),
  openRegistration: (id: string) => request<EventOut>(`/events/${enc(id)}/open-registration`, { method: "POST" }),
  closeRegistration: (id: string) => request<EventOut>(`/events/${enc(id)}/close-registration`, { method: "POST" }),
  /** 202: creates a pending SensitiveAction that a second organizer must approve. */
  cancelEvent: (id: string, reason: string) =>
    request<SensitiveActionOut>(`/events/${enc(id)}/cancel`, { method: "POST", body: { reason } }),
  /** 202: creates a pending SensitiveAction that a second organizer must approve. */
  postponeEvent: (id: string, new_starts_at: string, reason: string) =>
    request<SensitiveActionOut>(`/events/${enc(id)}/postpone`, { method: "POST", body: { reason, new_starts_at } }),
  listSensitiveActions: (eventId: string) =>
    request<SensitiveActionOut[]>(`/events/${enc(eventId)}/sensitive-actions`),
  approveSensitiveAction: (actionId: string) =>
    request<SensitiveActionOut>(`/sensitive-actions/${enc(actionId)}/approve`, { method: "POST" }),
  rejectSensitiveAction: (actionId: string) =>
    request<SensitiveActionOut>(`/sensitive-actions/${enc(actionId)}/reject`, { method: "POST" }),
  sendAlert: (eventId: string, message: string, event_venue_id?: string | null) =>
    request<Record<string, unknown>>(`/events/${enc(eventId)}/alerts`, {
      method: "POST",
      body: { message, event_venue_id: event_venue_id ?? null },
    }),

  // assisted registration (staff)
  requestAssistedOtp: (phone: string) => request<AssistedOtpOut>("/assisted/otp", { method: "POST", body: { phone } }),
  createAssistedApplication: (eventId: string, payload: AssistedApplicationIn, idempotencyKey: string) =>
    request<ApplicationOut>(`/events/${enc(eventId)}/assisted-applications`, {
      method: "POST",
      body: payload,
      idempotencyKey,
    }),

  // allocation (commit while registration open → draw after close → audit)
  commitAllocation: (eventVenueId: string) =>
    request<CommitOut>(`/event-venues/${enc(eventVenueId)}/allocation/commit`, { method: "POST" }),
  drawAllocation: (runId: string, public_entropy?: string | null) =>
    request<AllocationRunOut>(`/allocation-runs/${enc(runId)}/draw`, {
      method: "POST",
      body: { public_entropy: public_entropy?.trim() ? public_entropy.trim() : null },
    }),
  listAllocationRuns: (eventVenueId: string) =>
    request<AllocationRunOut[]>(`/event-venues/${enc(eventVenueId)}/allocation-runs`),
  getAllocationRun: (runId: string) => request<AllocationRunOut>(`/allocation-runs/${enc(runId)}`),

  // operations
  scan: (eventVenueId: string, scan: ScanIn) =>
    request<ScanOut>(`/event-venues/${enc(eventVenueId)}/scans`, { method: "POST", body: scan }),
  scanBatch: (event_venue_id: string, scans: ScanIn[]) =>
    request<ScanOut[]>("/scans/batch", { method: "POST", body: { event_venue_id, scans } }),
  getScanConflicts: (eventVenueId: string, signal?: AbortSignal) =>
    request<ScanConflictOut[]>(`/event-venues/${enc(eventVenueId)}/scan-conflicts`, { signal }),
  reviewScanConflict: (scanId: string, note: string) =>
    request<ScanConflictOut>(`/scans/${enc(scanId)}/review`, { method: "POST", body: { note } }),
  getOccupancy: (eventVenueId: string, signal?: AbortSignal) =>
    request<OccupancyOut>(`/event-venues/${enc(eventVenueId)}/occupancy`, { signal }),
  waves: (eventVenueId: string) => request<WaveOut[]>(`/event-venues/${enc(eventVenueId)}/waves`),
  addWave: (eventVenueId: string, body: { gate: string; starts_at: string; ends_at: string; capacity: number }) =>
    request<WaveOut>(`/event-venues/${enc(eventVenueId)}/waves`, { method: "POST", body }),
  deleteWave: (eventVenueId: string, waveId: string) =>
    request<void>(`/event-venues/${enc(eventVenueId)}/waves/${enc(waveId)}`, { method: "DELETE" }),
  getDoor: (eventVenueId: string) => request<TonightVenueOut>(`/event-venues/${enc(eventVenueId)}/door`),
  setDoor: (eventVenueId: string, status: DoorStatus, message: string) =>
    request<TonightVenueOut>(`/event-venues/${enc(eventVenueId)}/door`, { method: "PUT", body: { status, message } }),
  setScreening: (eventVenueId: string, screening: boolean) =>
    request<{ screening: boolean }>(`/event-venues/${enc(eventVenueId)}/screening`, {
      method: "PUT",
      body: { screening },
    }),
  setEstimatedAttendance: (eventVenueId: string, estimated_attendance: number) =>
    request<OccupancyOut>(`/event-venues/${enc(eventVenueId)}/estimated-attendance`, {
      method: "PUT",
      body: { estimated_attendance },
    }),
  auditLog: (params: { entity_id?: string; limit?: number } = {}) => {
    const q = new URLSearchParams();
    if (params.entity_id) q.set("entity_id", params.entity_id);
    if (params.limit) q.set("limit", String(params.limit));
    const qs = q.toString();
    return request<AuditEntry[]>(`/admin/audit-log${qs ? `?${qs}` : ""}`);
  },
  jobReleaseExpired: () => request<{ expired: number }>("/admin/jobs/release-expired", { method: "POST" }),
  jobDispatchNotifications: () =>
    request<{ processed: number; simulated?: boolean }>("/admin/jobs/dispatch-notifications", { method: "POST" }),

  // live (increment 5) — control room needs stream:manage on the event
  listLiveSessions: (eventId: string) => request<LiveSessionOut[]>(`/live-sessions?event_id=${enc(eventId)}`),
  getLiveSession: (id: string) => request<LiveSessionOut>(`/live-sessions/${enc(id)}`),
  getLiveState: (id: string, signal?: AbortSignal) =>
    request<LiveStateOut>(`/live-sessions/${enc(id)}/state`, { signal }),
  createLiveSession: (eventId: string, title: string, scheduled_at: string) =>
    request<LiveSessionOut>(`/events/${enc(eventId)}/live-sessions`, { method: "POST", body: { title, scheduled_at } }),
  getIngest: (id: string) => request<IngestOut>(`/live-sessions/${enc(id)}/ingest`),
  startLive: (id: string) => request<LiveSessionOut>(`/live-sessions/${enc(id)}/start`, { method: "POST" }),
  endLive: (id: string) => request<LiveSessionOut>(`/live-sessions/${enc(id)}/end`, { method: "POST" }),
  setRecitation: (id: string, active: boolean) =>
    request<LiveSessionOut>(`/live-sessions/${enc(id)}/recitation`, { method: "PUT", body: { active } }),
  addRelaySegment: (id: string, body: { city: string; country: string; reciter_name: string }) =>
    request<LiveSessionOut>(`/live-sessions/${enc(id)}/relay`, { method: "POST", body }),
  /** Committee only (relay:approve). */
  approveRelaySegment: (segmentId: string) =>
    request<RelaySegmentOut>(`/relay-segments/${enc(segmentId)}/approve`, { method: "POST" }),
  /** Removes a planned city from the program (stream:manage). */
  withdrawRelaySegment: (segmentId: string) =>
    request<LiveSessionOut>(`/relay-segments/${enc(segmentId)}/withdraw`, { method: "POST" }),
  /** 409 `reciter_not_approved` when the next city's reciter is not approved yet. */
  advanceRelay: (id: string) => request<LiveSessionOut>(`/live-sessions/${enc(id)}/relay/advance`, { method: "POST" }),
  getDashboard: (eventId: string, signal?: AbortSignal) =>
    request<DashboardOut>(`/events/${enc(eventId)}/dashboard`, { signal }),

  // venue readiness checklist
  getChecklist: (venueId: string) => request<ChecklistItemOut[]>(`/venues/${enc(venueId)}/checklist`),
  /** Venue manager only. Unticking an item of an approved venue withdraws its approval. */
  setChecklistItem: (venueId: string, item: string, done: boolean, note?: string | null) =>
    request<ChecklistItemOut[]>(`/venues/${enc(venueId)}/checklist/${enc(item)}`, {
      method: "PUT",
      body: { done, note: note ?? null },
    }),

  // talents: committee
  listCompetitions: () => request<CompetitionOut[]>("/competitions"),
  createCompetition: (body: CompetitionIn) => request<CompetitionOut>("/competitions", { method: "POST", body }),
  competitionAdmin: (id: string) => request<CompetitionAdminOut>(`/competitions/${enc(id)}/admin`),
  /** Frozen once judging starts (409 `rubric_frozen`). */
  setRubric: (id: string, criteria: CriterionIn[]) =>
    request<CompetitionOut>(`/competitions/${enc(id)}/rubric`, { method: "PUT", body: criteria }),
  openCompetition: (id: string) => request<CompetitionOut>(`/competitions/${enc(id)}/open`, { method: "POST" }),
  /** By the phone (E.164) or e-mail the juror signs in with. */
  addJuror: (id: string, contact: string) =>
    request<CompetitionAdminOut>(`/competitions/${enc(id)}/jurors`, { method: "POST", body: { contact } }),
  startJudging: (id: string) =>
    request<CompetitionAdminOut>(`/competitions/${enc(id)}/start-judging`, { method: "POST" }),
  competitionCandidates: (id: string) => request<CandidateIdentityOut[]>(`/competitions/${enc(id)}/candidates`),
  listConflicts: (id: string) => request<ConflictAdminOut[]>(`/competitions/${enc(id)}/conflicts`),
  reviewConflict: (conflictId: string, matched_candidate_id: string | null) =>
    request<ConflictAdminOut>(`/conflicts/${enc(conflictId)}/review`, { method: "PUT", body: { matched_candidate_id } }),
  results: (id: string) => request<ResultRowOut[]>(`/competitions/${enc(id)}/results`),
  decide: (submissionId: string, decision: Decision, note: string) =>
    request<ResultRowOut>(`/submissions/${enc(submissionId)}/decision`, { method: "PUT", body: { decision, note } }),
  /** Held duplicate: accept (a genuine new audition) or refuse (a copy). */
  reviewDuplicate: (submissionId: string, accept: boolean) =>
    request<ResultRowOut | null>(`/submissions/${enc(submissionId)}/duplicate-review`, {
      method: "PUT",
      body: { accept },
    }),
  publishResults: (id: string) => request<CompetitionOut>(`/competitions/${enc(id)}/publish`, { method: "POST" }),

  // talents: jury
  myAssignments: () => request<JuryAssignmentOut[]>("/jury/assignments"),
  /** Final once sent (409 `already_evaluated`). */
  evaluate: (assignmentId: string, scores: Record<string, number>, feedback: string) =>
    request<EvaluationOut>(`/jury/assignments/${enc(assignmentId)}/evaluation`, {
      method: "PUT",
      body: { scores, feedback },
    }),
  recuse: (assignmentId: string, reason: "recognised_voice" | "conflict") =>
    request<void>(`/jury/assignments/${enc(assignmentId)}/recuse`, { method: "POST", body: { reason } }),
  declareConflict: (competitionId: string, person_name: string, relation: string) =>
    request<ConflictOut>(`/competitions/${enc(competitionId)}/conflicts`, {
      method: "POST",
      body: { person_name, relation },
    }),
  myConflicts: (competitionId: string) => request<ConflictOut[]>(`/competitions/${enc(competitionId)}/my-conflicts`),
  // connect (community): moderation
  /** 404 `connect_profile_not_found` before the person joined the community. */
  myConnectProfile: () => request<ConnectProfileOut>("/connect/profile"),
  saveConnectProfile: (body: ConnectProfileIn) =>
    request<ConnectProfileOut>("/connect/profile", { method: "PUT", body }),
  /** Public, active rooms, by name. */
  listRooms: (kind?: RoomKind) => request<RoomOut[]>(`/connect/rooms${kind ? `?kind=${enc(kind)}` : ""}`),
  /** Regional rooms: regional coordinator of that region (regional_room:create) or platform admin. */
  createRoom: (body: RoomIn) => request<RoomOut>("/connect/rooms", { method: "POST", body }),
  /** connect:moderate in the room's region. A reason is required to suspend; open lives end at once. */
  setRoomStatus: (roomId: string, status: "active" | "suspended", reason: string) =>
    request<RoomOut>(`/connect/rooms/${enc(roomId)}/status`, { method: "PUT", body: { status, reason } }),
  /** Suspended rooms in my scope, by name. */
  suspendedRooms: () => request<RoomOut[]>("/connect/moderation/rooms"),
  /** Open reports in my scope: child safety first, then oldest first. */
  listReports: (status: ReportStatus = "open") => request<ReportOut[]>(`/connect/reports?status=${enc(status)}`),
  /** Closes every open report on the same target. */
  reviewReport: (reportId: string, action: ReportAction, note: string) =>
    request<ReportOut>(`/connect/reports/${enc(reportId)}/review`, { method: "PUT", body: { action, note } }),
  /** Lives where a child appears, outside family rooms, waiting for approval. */
  livesToReview: () => request<RoomLiveOut[]>("/connect/moderation/lives"),
  /** A note is required to refuse. Nobody reviews their own live. */
  reviewLive: (liveId: string, approve: boolean, note: string) =>
    request<RoomLiveOut>(`/connect/lives/${enc(liveId)}/review`, { method: "PUT", body: { approve, note } }),
  /** Platform-wide moderators only; a reason is required to ban. */
  banFromCommunity: (userId: string, banned: boolean, reason: string) =>
    request<ConnectProfileOut>(`/connect/users/${enc(userId)}/ban`, { method: "PUT", body: { banned, reason } }),
  // academy: surah metadata
  surahs: (riwaya: Riwaya) => request<SurahOut[]>(`/academy/surahs?riwaya=${enc(riwaya)}`),
  // academy: teacher profile (any signed-in user may apply)
  /** 404 `teacher_profile_not_found` when the user never applied. */
  myTeacherProfile: () => request<TeacherProfileOut>("/academy/teacher-profile"),
  /** Changing the riwayat or the ijaza sends an approved profile back to the committee. */
  saveTeacherProfile: (body: TeacherProfileIn) =>
    request<TeacherProfileOut>("/academy/teacher-profile", { method: "PUT", body }),
  // academy: committee (teacher:approve)
  listTeachers: (status?: TeacherStatus) =>
    request<TeacherProfileOut[]>(`/academy/teachers${status ? `?status=${enc(status)}` : ""}`),
  /** A note is required to reject or suspend. Suspension hides the teacher's courses at once. */
  reviewTeacher: (userId: string, status: "approved" | "rejected" | "suspended", note: string) =>
    request<TeacherProfileOut>(`/academy/teachers/${enc(userId)}/review`, { method: "PUT", body: { status, note } }),
  allCourses: () => request<CourseOut[]>("/academy/courses?all=true"),
  // academy: teacher
  myCourses: () => request<CourseOut[]>("/academy/teaching/courses"),
  getCourse: (id: string) => request<CourseOut>(`/academy/courses/${enc(id)}`),
  createCourse: (body: CourseIn) => request<CourseOut>("/academy/courses", { method: "POST", body }),
  updateCourse: (id: string, body: CourseIn) =>
    request<CourseOut>(`/academy/courses/${enc(id)}`, { method: "PUT", body }),
  /** Draft only (409 `steps_frozen`); 422 `invalid_step` when a verse does not exist in the riwaya. */
  setCourseSteps: (id: string, steps: CourseStepIn[]) =>
    request<CourseOut>(`/academy/courses/${enc(id)}/steps`, { method: "PUT", body: steps }),
  publishCourse: (id: string) => request<CourseOut>(`/academy/courses/${enc(id)}/publish`, { method: "POST" }),
  archiveCourse: (id: string) => request<CourseOut>(`/academy/courses/${enc(id)}/archive`, { method: "POST" }),
  teachingCourse: (id: string) => request<TeachingCourseOut>(`/academy/teaching/courses/${enc(id)}`),
  validateStep: (enrollmentId: string, stepId: string, note: string) =>
    request<StepProgressOut>(`/academy/teaching/enrollments/${enc(enrollmentId)}/steps/${enc(stepId)}/validate`, {
      method: "POST",
      body: { note },
    }),
  revisitStep: (enrollmentId: string, stepId: string, note: string) =>
    request<StepProgressOut>(`/academy/teaching/enrollments/${enc(enrollmentId)}/steps/${enc(stepId)}/revisit`, {
      method: "POST",
      body: { note },
    }),
  // impact: committee (impact_project:verify)
  impactSummary: () => request<ImpactSummaryOut>("/impact/summary"),
  reviewDaaras: (status?: DaaraStatus) =>
    request<DaaraOut[]>(`/impact/review/daaras${status ? `?status=${enc(status)}` : ""}`),
  /** A note is required to reject or suspend. Suspension hides the daara and its needs at once. */
  reviewDaara: (id: string, status: "approved" | "rejected" | "suspended", note: string) =>
    request<DaaraOut>(`/impact/review/daaras/${enc(id)}`, { method: "PUT", body: { status, note } }),
  reviewNeeds: (status?: NeedStatus) =>
    request<NeedOut[]>(`/impact/review/needs${status ? `?status=${enc(status)}` : ""}`),
  /** open = validate; rejected and closed need a note; closing cancels the simulated promises. */
  reviewNeed: (id: string, status: "open" | "rejected" | "closed", note: string) =>
    request<NeedOut>(`/impact/review/needs/${enc(id)}`, { method: "PUT", body: { status, note } }),

  // Nafar Watch: a person reviews every video before it reaches the feed.
  reviewClips: () => request<ClipOut[]>("/watch/review/clips"),
  /** A note is required to reject or remove (the author reads it). */
  reviewClip: (id: string, decision: "publish" | "reject" | "remove", note: string) =>
    request<ClipOut>(`/watch/clips/${enc(id)}/review`, { method: "PUT", body: { decision, note } }),
  publishedClips: () => request<ClipOut[]>("/watch/feed"),
  collections: () => request<CollectionOut[]>("/watch/collections?all=true"),
  collectionClips: (id: string) => request<ClipOut[]>(`/watch/collections/${enc(id)}/clips`),
  createCollection: (body: CollectionIn) =>
    request<CollectionOut>("/watch/collections", { method: "POST", body }),
  updateCollection: (id: string, body: CollectionIn) =>
    request<CollectionOut>(`/watch/collections/${enc(id)}`, { method: "PUT", body }),
  deleteCollection: (id: string) => request<void>(`/watch/collections/${enc(id)}`, { method: "DELETE" }),
  creator: (userId: string) => request<CreatorOut>(`/watch/creators/${enc(userId)}`),
  verifyCreator: (userId: string, verified: boolean, discoveredNote: string) =>
    request<CreatorOut>(`/watch/creators/${enc(userId)}/verify`, {
      method: "PUT",
      body: { verified, discovered_note: discoveredNote },
    }),
  verifiedCreators: () => request<CreatorOut[]>("/watch/creators"),
  tours: () => request<TourOut[]>("/tours"),
  createTour: (title: string, description: string) =>
    request<TourOut>("/tours", { method: "POST", body: { title, description } }),
  updateTour: (id: string, title: string, description: string) =>
    request<TourOut>(`/tours/${enc(id)}`, { method: "PUT", body: { title, description } }),
  publishTour: (id: string, publish: boolean) =>
    request<TourOut>(`/tours/${enc(id)}/${publish ? "publish" : "unpublish"}`, { method: "POST" }),
  addStop: (id: string, body: TourStopIn) => request<TourOut>(`/tours/${enc(id)}/stops`, { method: "POST", body }),
  deleteStop: (id: string, stopId: string) =>
    request<void>(`/tours/${enc(id)}/stops/${enc(stopId)}`, { method: "DELETE" }),
  setStopTalents: (id: string, stopId: string, userIds: string[]) =>
    request<TourOut>(`/tours/${enc(id)}/stops/${enc(stopId)}/talents`, { method: "PUT", body: { user_ids: userIds } }),
};
