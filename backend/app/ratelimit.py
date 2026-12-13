"""Fixed-window rate limiting in Redis.

Fails open (logs a warning) if Redis is unreachable: login and OTP endpoints also have
database-side limits (OTP count per phone, attempts per code), so an outage of Redis
degrades protection but never locks everyone out.
"""

import logging
import time
from functools import lru_cache

import redis

from app.config import get_settings
from app.errors import DomainError

log = logging.getLogger("nafar.ratelimit")


@lru_cache
def _client() -> redis.Redis:
    return redis.Redis.from_url(get_settings().redis_url, socket_timeout=0.5, socket_connect_timeout=0.5)


def hit(scope: str, ident: str, limit: int, window_s: int) -> None:
    """Count one event; raise 429 when `limit` is exceeded within the current window."""
    window = int(time.time() // window_s)
    key = f"nafar:rl:{scope}:{ident}:{window}"
    try:
        pipe = _client().pipeline()
        pipe.incr(key)
        pipe.expire(key, window_s + 5)
        count = pipe.execute()[0]
    except redis.RedisError as e:  # pragma: no cover - depends on infra
        log.warning("rate limiter unavailable (%s); failing open for %s", e, scope)
        return
    if count > limit:
        raise DomainError(429, "rate_limited", "Too many attempts; please wait and try again")


def reset(scope: str, ident: str, window_s: int) -> None:
    window = int(time.time() // window_s)
    try:
        _client().delete(f"nafar:rl:{scope}:{ident}:{window}")
    except redis.RedisError:  # pragma: no cover
        pass
