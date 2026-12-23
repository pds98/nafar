"""Live counters in Redis: estimated audience and NAFAR Light.

- Audience: one HyperLogLog per live session and minute, fed by player heartbeats that carry a
  random viewer id (never a user id). The estimate is the union of the current and previous
  minute. Per-country counts exist only above a threshold, so a small group is never exposed.
- Light: one Redis set per event holding the ids of users who lit their light, so a person
  lights at most one light per event, whatever the device. Only per-minute totals reach
  PostgreSQL (light_counts); the set expires a week after the last light.
- Presence: who is inside a recital right now (the app asks for the recital every few seconds). Shown
  to the host and moderators only (everyone else sees how many), never stored in PostgreSQL.
- Last seen: the same marks are kept while the live lasts, so that the worker gives back the place of
  someone who left for good (services/live.py, release_absent).
- Microphone and camera: whether each person sending turned them on, so that the others see their
  name instead of a frozen picture.
- Cut: viewing links of someone taken out of a recital, refused until they would have expired.
- Sparkles: every tap on the Light button of a recital adds to one running total, which the
  apps turn into lights twinkling over the picture (like hearts elsewhere, never a ranking).

Unlike rate limiting, these do not fail open silently: a Redis outage surfaces as 503 on the
light button and as "unknown" (None) audience on dashboards.
"""

import time
import uuid
from functools import lru_cache

import redis

from app.config import get_settings
from app.errors import DomainError

COUNTRY_THRESHOLD = 500
_MINUTE = 60
_LIGHT_TTL = 7 * 24 * 3600


@lru_cache
def _client() -> redis.Redis:
    return redis.Redis.from_url(get_settings().redis_url, socket_timeout=0.5, socket_connect_timeout=0.5)


def _minute(now: float | None = None) -> int:
    return int((now if now is not None else time.time()) // _MINUTE)


def _aud_key(session_id: uuid.UUID, minute: int, country: str | None = None) -> str:
    base = f"nafar:aud:{session_id}:{minute}"
    return f"{base}:{country}" if country else base


def record_heartbeat(session_id: uuid.UUID, viewer_id: uuid.UUID, country: str | None) -> None:
    m = _minute()
    try:
        pipe = _client().pipeline()
        pipe.pfadd(_aud_key(session_id, m), str(viewer_id))
        pipe.expire(_aud_key(session_id, m), 3 * _MINUTE)
        if country:
            pipe.pfadd(_aud_key(session_id, m, country), str(viewer_id))
            pipe.expire(_aud_key(session_id, m, country), 3 * _MINUTE)
            pipe.sadd(f"nafar:audc:{session_id}:{m}", country)
            pipe.expire(f"nafar:audc:{session_id}:{m}", 3 * _MINUTE)
        pipe.execute()
    except redis.RedisError as e:  # pragma: no cover - depends on infra
        raise DomainError(503, "live_counters_unavailable", "Live counters are temporarily unavailable") from e


def audience(session_id: uuid.UUID) -> int | None:
    """Distinct viewers over the last minute or so; None when Redis is unreachable."""
    m = _minute()
    try:
        return int(_client().pfcount(_aud_key(session_id, m), _aud_key(session_id, m - 1)))
    except redis.RedisError:  # pragma: no cover
        return None


def audience_by_country(session_id: uuid.UUID) -> dict[str, int]:
    """Countries with at least COUNTRY_THRESHOLD listeners; smaller groups are not reported."""
    m = _minute()
    try:
        c = _client()
        countries = {x.decode() for x in c.sunion(f"nafar:audc:{session_id}:{m}", f"nafar:audc:{session_id}:{m - 1}")}
        out = {}
        for cc in sorted(countries):
            n = int(c.pfcount(_aud_key(session_id, m, cc), _aud_key(session_id, m - 1, cc)))
            if n >= COUNTRY_THRESHOLD:
                out[cc] = n
        return out
    except redis.RedisError:  # pragma: no cover
        return {}


HERE_S = 25  # the app asks every 4 s; a phone on a slow network may miss a few
_SEEN_TTL = 24 * 3600  # longer than any live
STILL_WATCHING_S = 40  # a mark by the worker holds until its next pass


def _here_key(live_id: uuid.UUID) -> str:
    return f"nafar:here:{live_id}"


def seen(live_id: uuid.UUID, user_id: uuid.UUID, hold_s: float = 0) -> None:
    """This person has the live open now (best effort). `hold_s`: and for that long at least."""
    now = time.time()
    try:
        pipe = _client().pipeline()
        pipe.zadd(_here_key(live_id), {str(user_id): now + hold_s}, gt=True)
        pipe.zremrangebyscore(_here_key(live_id), "-inf", now - _SEEN_TTL)
        pipe.expire(_here_key(live_id), _SEEN_TTL)
        pipe.execute()
    except redis.RedisError:  # pragma: no cover
        pass


def gone(live_id: uuid.UUID, user_id: uuid.UUID) -> None:
    try:
        _client().zrem(_here_key(live_id), str(user_id))
    except redis.RedisError:  # pragma: no cover
        pass


def here(live_id: uuid.UUID) -> set[uuid.UUID]:
    """Who has the live open now (empty when Redis is unreachable)."""
    try:
        rows = _client().zrangebyscore(_here_key(live_id), time.time() - HERE_S, "+inf")
    except redis.RedisError:  # pragma: no cover
        return set()
    return {uuid.UUID(x.decode()) for x in rows}


def online(live_id: uuid.UUID) -> int | None:
    """How many people have the live open now; None when Redis is unreachable."""
    try:
        return int(_client().zcount(_here_key(live_id), time.time() - HERE_S, "+inf"))
    except redis.RedisError:  # pragma: no cover
        return None


def last_seen(live_id: uuid.UUID) -> dict[uuid.UUID, float] | None:
    """When each person last had the live open (Unix time); None when Redis is unreachable."""
    try:
        rows = _client().zrange(_here_key(live_id), 0, -1, withscores=True)
    except redis.RedisError:  # pragma: no cover
        return None
    return {uuid.UUID(k.decode()): float(v) for k, v in rows}


def watching(viewer: str) -> None:
    """A viewing link (HLS) is being used right now, whatever the app itself does."""
    if not viewer:
        return
    try:
        _client().set(f"nafar:watching:{viewer}", 1, ex=_MINUTE)
    except redis.RedisError:  # pragma: no cover
        pass


def is_watching(viewer: str) -> bool:
    try:
        return bool(_client().exists(f"nafar:watching:{viewer}"))
    except redis.RedisError:  # pragma: no cover - never take someone out on a doubt
        return True


def set_media(ref: uuid.UUID, mic: bool, camera: bool) -> None:
    """What the host (`ref`: the recital) or a guest (`ref`: their stage request) turned on."""
    try:
        _client().set(f"nafar:media:{ref}", f"{int(mic)}{int(camera)}", ex=_SEEN_TTL)
    except redis.RedisError:  # pragma: no cover - only an icon depends on it
        pass


def media(ref: uuid.UUID) -> tuple[bool, bool]:
    """(microphone, camera); both on when nothing was said."""
    try:
        v = _client().get(f"nafar:media:{ref}")
    except redis.RedisError:  # pragma: no cover
        v = None
    return (v[:1] == b"1", v[1:2] == b"1") if v else (True, True)


_CUT_TTL = 24 * 3600  # longer than any viewing link


def cut(viewer: str) -> None:
    try:
        _client().set(f"nafar:cut:{viewer}", 1, ex=_CUT_TTL)
    except redis.RedisError:  # pragma: no cover - their WebRTC session is closed all the same
        pass


def uncut(viewer: str) -> None:
    try:
        _client().delete(f"nafar:cut:{viewer}")
    except redis.RedisError:  # pragma: no cover
        pass


def is_cut(viewer: str) -> bool:
    if not viewer:
        return False
    try:
        return bool(_client().exists(f"nafar:cut:{viewer}"))
    except redis.RedisError:  # pragma: no cover - the link itself is still checked
        return False


def _lights_key(event_id: uuid.UUID) -> str:
    return f"nafar:lights:{event_id}"


def light(event_id: uuid.UUID, user_id: uuid.UUID) -> bool:
    """Light this user's light for the event; False if it was already lit."""
    try:
        pipe = _client().pipeline()
        pipe.sadd(_lights_key(event_id), str(user_id))
        pipe.expire(_lights_key(event_id), _LIGHT_TTL)
        added, _ = pipe.execute()
    except redis.RedisError as e:  # pragma: no cover
        raise DomainError(503, "live_counters_unavailable", "Lights are temporarily unavailable") from e
    return bool(added)


def has_lit(event_id: uuid.UUID, user_id: uuid.UUID) -> bool:
    try:
        return bool(_client().sismember(_lights_key(event_id), str(user_id)))
    except redis.RedisError:  # pragma: no cover
        return False


def lights(event_id: uuid.UUID) -> int | None:
    try:
        return int(_client().scard(_lights_key(event_id)))
    except redis.RedisError:  # pragma: no cover
        return None


def _sparkles_key(event_id: uuid.UUID) -> str:
    return f"nafar:sparkles:{event_id}"


def sparkle(event_id: uuid.UUID, taps: int) -> int | None:
    """Add `taps` sparkles (a tap on the Light button: lights that twinkle on everyone's screen).

    Only a running total, never per person: it feeds the animation, not a ranking.
    """
    try:
        pipe = _client().pipeline()
        pipe.incrby(_sparkles_key(event_id), taps)
        pipe.expire(_sparkles_key(event_id), _LIGHT_TTL)
        total, _ = pipe.execute()
    except redis.RedisError:  # pragma: no cover - the twinkle is best effort
        return None
    return int(total)


def sparkles(event_id: uuid.UUID) -> int | None:
    try:
        v = _client().get(_sparkles_key(event_id))
    except redis.RedisError:  # pragma: no cover
        return None
    return int(v) if v is not None else 0


def public_count(n: int | None) -> int | None:
    """Rounded down for public display: exact small numbers are never shown."""
    if n is None:
        return None
    if n < 10:
        return 0
    step = 10 if n < 1_000 else 100 if n < 100_000 else 1_000
    return n - n % step
