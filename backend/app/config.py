import base64
import binascii
from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="NAFAR_", env_file=".env", extra="ignore")

    env: str = "dev"
    database_url: str = "postgresql+psycopg://nafar:nafar@localhost:5432/nafar"
    redis_url: str = "redis://localhost:6379/0"
    jwt_secret: str = "dev-only-jwt-secret-change-me-0123456789"
    jwt_ttl_minutes: int = 60 * 12
    ticket_secret: str = "dev-only-ticket-secret-change-me"
    otp_secret: str = "dev-only-otp-secret-change-me"
    # Ed25519 private key for tickets and staff lists: base64 of the 32-byte seed. Empty in dev only
    # (a key is then derived from ticket_secret). Only the public key ever reaches a device.
    ticket_signing_key: str = ""
    # Number of reverse proxies in front of the API whose X-Forwarded-For we trust (0 = none).
    trusted_proxy_hops: int = 0
    cors_origins: list[str] = ["http://localhost:3000", "http://localhost:3001"]
    # Audition files (raw uploads until anonymised, then the anonymised audio). Object storage later.
    media_dir: str = "var/media"
    # Simulated integrations: nothing leaves the platform while these are true.
    sms_simulated: bool = True
    streaming_simulated: bool = True
    payments_simulated: bool = True

    # --- Real providers (pilot). Secrets come from the environment, never from the repository. ---
    # SMS routing: comma-separated "prefix:provider" rules, the longest matching prefix wins,
    # "*" is the fallback. Example: "+221:orange,*:twilio". Providers: twilio, orange.
    sms_routes: str = "*:twilio"
    sms_timeout_s: float = 8.0
    twilio_account_sid: str = ""
    twilio_auth_token: str = ""
    twilio_messaging_service_sid: str = ""  # preferred (sender pool, alphanumeric sender per country)
    twilio_from: str = ""  # used when no messaging service is set
    orange_client_id: str = ""
    orange_client_secret: str = ""
    orange_sender_address: str = ""  # "tel:+221XXXXXXXX", the number Orange attached to the contract
    orange_sender_name: str = ""  # optional approved sender name, e.g. "NAFAR"
    # E-mail (password reset codes) through any SMTP server. Empty host = no e-mail is sent.
    smtp_host: str = ""  # e.g. smtp.gmail.com
    smtp_port: int = 587  # 587 (STARTTLS) or 465 (TLS)
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = ""  # "NAFAR <contact@example.org>"; defaults to smtp_user
    smtp_timeout_s: float = 8.0
    # Shown to members in the app (help, privacy requests). Empty: no address is shown.
    contact_email: str = ""
    # Bot check before a sign-in SMS (Cloudflare Turnstile). Empty secret = no check (dev only).
    turnstile_secret: str = ""
    turnstile_site_key: str = ""  # public, served to the apps by /config/public
    # Where processed files live (auditions, videos, posters): "local" (media_dir, served by the API)
    # or "s3" (any S3-compatible store: MinIO, Garage, Scaleway, AWS...) for a later migration.
    storage_backend: str = "local"
    s3_endpoint_url: str = ""
    s3_region: str = "auto"
    s3_bucket: str = ""
    s3_access_key_id: str = ""
    s3_secret_access_key: str = ""
    # Live with MediaMTX (self-hosted, free) when streaming_simulated is false. The encoder (OBS) or the
    # phone sends to MediaMTX; viewers go through Caddy, which asks the API (/internal/live-gate)
    # whether each link is valid. MediaMTX asks the API (/internal/mediamtx/auth) before every publish.
    live_public_host: str = ""  # e.g. live.example.org: HLS and WebRTC (WHIP/WHEP) over HTTPS via Caddy
    live_ingest_host: str = ""  # where OBS sends RTMP/SRT (defaults to live_public_host); ports 1935 and 8890
    live_stream_secret: str = ""  # signs publish keys and viewing links (32+ characters)
    mediamtx_api_url: str = "http://mediamtx:9997"
    mediamtx_api_password: str = ""  # MediaMTX control API (user "nafar"), checked by /internal/mediamtx/auth
    recordings_dir: str = "/recordings"  # MediaMTX recordings (shared volume, read by the worker)
    # Quotas: per member (total of their videos), and a floor of free disk below which uploads wait.
    upload_quota_mb: int = 2048
    min_free_disk_mb: int = 5120
    # ffmpeg runs one job at a time in the worker, niced, with this many threads (VPS-friendly).
    ffmpeg_threads: int = 2
    # Days after a live ends before its provider input and recordings are deleted (replays must be
    # validated and exported within that time).
    stream_retention_days: int = 30
    # Voice assistant ("Apprendre l'islam"): questions on practice and help finding things in the app.
    # Without a key the app answers offline from its own guides (free). With a key, Claude answers.
    # Without a key but with a local Ollama (free, runs on the server), a small open model answers
    # from the passages of the app's guides that the app sends with the question.
    assistant_api_key: str = ""  # Anthropic API key, server .env only
    assistant_model: str = "claude-opus-5-5"
    assistant_ollama_url: str = ""  # e.g. http://ollama:11434 (compose profile "ai")
    # Qwen3 4B Instruct (Apache-2.0), 4-bit, about 2.5 GB, pulled by Ollama straight from Hugging Face.
    assistant_ollama_model: str = "huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF:Q4_K_M"
    # Free web search for the local assistant: SearXNG (compose profile "ai"), e.g. http://searxng:8080.
    assistant_search_url: str = ""
    assistant_ollama_timeout: int = 120  # seconds: usually 3 to 15 s on 2 CPU cores
    assistant_per_hour: int = 30  # questions per member per hour
    # "Tiens-moi ma leçon": a 23 MB open model listens to the recitation on this server's CPU (free). The
    # Docker image carries it; without the file the app says that checking is not available here.
    recite_model_path: str = "/opt/nafar-models/tajweed-v2.onnx"
    recite_per_hour: int = 900  # phrases checked per member per hour (about one every 4 s)


_DEV_SECRETS = {"dev-only-jwt-secret-change-me-0123456789", "dev-only-ticket-secret-change-me",
                "dev-only-otp-secret-change-me"}


@lru_cache
def get_settings() -> Settings:
    s = Settings()
    secrets_ = (s.jwt_secret, s.ticket_secret, s.otp_secret)
    if s.env != "dev" and (set(secrets_) & _DEV_SECRETS or min(len(x) for x in secrets_) < 32):
        raise RuntimeError("Set strong NAFAR_JWT_SECRET, NAFAR_TICKET_SECRET and NAFAR_OTP_SECRET outside dev")
    if s.env != "dev" and not s.ticket_signing_key:
        raise RuntimeError("Set NAFAR_TICKET_SIGNING_KEY (base64 Ed25519 seed) outside dev")
    if s.ticket_signing_key:
        try:
            seed = base64.b64decode(s.ticket_signing_key, validate=True)
        except (binascii.Error, ValueError):
            seed = b""
        if len(seed) != 32:
            raise RuntimeError("NAFAR_TICKET_SIGNING_KEY must be the base64 of a 32-byte Ed25519 seed")
    if s.env == "prod" and s.sms_simulated:
        raise RuntimeError("SMS cannot be simulated in prod: assisted registration relies on real OTP delivery")
    _check_providers(s)
    return s


def sms_routes(s: Settings) -> list[tuple[str, str]]:
    """[(prefix, provider)], longest prefix first; "*" sorts last."""
    rules = []
    for part in s.sms_routes.split(","):
        part = part.strip()
        if not part:
            continue
        prefix, _, provider = part.rpartition(":")
        if not prefix or provider not in ("twilio", "orange"):
            raise RuntimeError(f"Bad NAFAR_SMS_ROUTES rule {part!r} (expected prefix:twilio or prefix:orange)")
        if prefix != "*" and not (prefix.startswith("+") and prefix[1:].isdigit()):
            raise RuntimeError(f"Bad NAFAR_SMS_ROUTES prefix {prefix!r} (expected +<digits> or *)")
        rules.append((prefix, provider))
    return sorted(rules, key=lambda r: -1 if r[0] == "*" else len(r[0]), reverse=True)


def _missing(s: Settings, *names: str) -> list[str]:
    return [f"NAFAR_{n.upper()}" for n in names if not getattr(s, n)]


def _check_providers(s: Settings) -> None:
    """Fail at start-up, not at the first SMS, when a real provider lacks its credentials."""
    missing: list[str] = []
    if s.stream_retention_days < 1:
        raise RuntimeError("NAFAR_STREAM_RETENTION_DAYS must be at least 1")
    if not s.sms_simulated:
        routes = sms_routes(s)
        if not routes:
            raise RuntimeError("NAFAR_SMS_ROUTES is empty: real SMS need at least one route (e.g. *:twilio)")
        used = {p for _, p in routes}
        if "twilio" in used:
            missing += _missing(s, "twilio_account_sid", "twilio_auth_token")
            if not (s.twilio_messaging_service_sid or s.twilio_from):
                missing.append("NAFAR_TWILIO_MESSAGING_SERVICE_SID or NAFAR_TWILIO_FROM")
        if "orange" in used:
            missing += _missing(s, "orange_client_id", "orange_client_secret", "orange_sender_address")
        if s.env != "dev":  # real SMS cost money: no sign-in SMS without the bot check
            missing += _missing(s, "turnstile_secret", "turnstile_site_key")
    if s.smtp_host:
        if s.smtp_user:
            missing += _missing(s, "smtp_password")
        elif not s.smtp_from:
            missing.append("NAFAR_SMTP_USER or NAFAR_SMTP_FROM")
    if s.storage_backend not in ("local", "s3"):
        raise RuntimeError("NAFAR_STORAGE_BACKEND must be local or s3")
    if s.storage_backend == "s3":
        missing += _missing(s, "s3_bucket", "s3_access_key_id", "s3_secret_access_key")
    if not s.streaming_simulated:
        missing += _missing(s, "live_public_host", "live_stream_secret", "mediamtx_api_password")
        if s.live_stream_secret and len(s.live_stream_secret) < 32:
            raise RuntimeError("NAFAR_LIVE_STREAM_SECRET must be at least 32 characters")
    if missing:
        raise RuntimeError("Missing provider settings: " + ", ".join(missing))
