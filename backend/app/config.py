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
    return s
