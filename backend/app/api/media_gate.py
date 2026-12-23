"""Doors of the self-hosted live server (MediaMTX), asked by MediaMTX and Caddy, never by the apps.

- `POST /internal/mediamtx/auth`: MediaMTX asks before every publish, read and API call. Publishing
  needs the path's key AND a live still open in the database. Reading over HLS or WebRTC is allowed
  here because those ports are only reachable through Caddy, which checks the viewer's link first;
  any other read (RTMP, RTSP, SRT) needs a viewing token.
- `GET /internal/live-gate`: Caddy's `forward_auth` before every HLS or WebRTC request on the live
  host. The link carries a token: a viewing token (expires) or, to publish from a phone (WHIP), the key.

Both answer 200 (allowed) or 401/403 with no detail. Caddy blocks /internal/* from the internet.
"""

import hmac
from urllib.parse import parse_qs

from fastapi import APIRouter, Depends, Header, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app import live_counters
from app.config import get_settings
from app.db import get_db
from app.models import (
    LiveSession,
    LiveStatus,
    Recital,
    RecitalStatus,
    RoomLive,
    RoomLiveStatus,
    SpeakRequest,
    SpeakStatus,
)
from app.providers.stream import PATH_RE, PROVIDER, check_publish_key, check_read_token, token_viewer

router = APIRouter(prefix="/internal", include_in_schema=False)

DENY = Response(status_code=401)


def live_open(db: Session, path: str) -> bool:
    """A publish is accepted only while the live it belongs to is planned or on air (or, for a
    guest's own path, while they are on the stage of a recital on air)."""
    if db.scalar(select(LiveSession.id).where(
            LiveSession.provider == PROVIDER, LiveSession.provider_ref == path,
            LiveSession.status.in_((LiveStatus.SCHEDULED, LiveStatus.LIVE)))):
        return True
    if db.scalar(select(RoomLive.id).where(
            RoomLive.provider == PROVIDER, RoomLive.provider_ref == path,
            RoomLive.status.in_((RoomLiveStatus.SCHEDULED, RoomLiveStatus.LIVE)))):
        return True
    if db.scalar(select(Recital.id).where(
            Recital.provider == PROVIDER, Recital.provider_ref == path, Recital.status == RecitalStatus.LIVE)):
        return True
    # A guest on the stage of a recital on air sends their own camera and microphone.
    return bool(db.scalar(select(SpeakRequest.id).join(Recital, Recital.id == SpeakRequest.recital_id).where(
        SpeakRequest.media_ref == path, SpeakRequest.status == SpeakStatus.ON_STAGE,
        Recital.provider == PROVIDER, Recital.status == RecitalStatus.LIVE)))


def _query(q: str) -> dict[str, str]:
    return {k: v[0] for k, v in parse_qs(q or "", keep_blank_values=True).items()}


@router.post("/mediamtx/auth")
async def mediamtx_auth(request: Request, db: Session = Depends(get_db)) -> Response:
    s = get_settings()
    try:
        body = await request.json()
    except ValueError:
        return DENY
    if not isinstance(body, dict):
        return DENY
    action, protocol = str(body.get("action", "")), str(body.get("protocol", ""))
    path, user, password = str(body.get("path", "")), str(body.get("user", "")), str(body.get("password", ""))
    query = _query(str(body.get("query", "")))
    if action in ("api", "metrics"):
        ok = user == "nafar" and bool(s.mediamtx_api_password) and hmac.compare_digest(password, s.mediamtx_api_password)
        return Response(status_code=200) if ok else DENY
    if not PATH_RE.match(path):
        return DENY
    if action == "publish":
        if protocol == "webrtc":  # WHIP: only reachable through Caddy, which checked the key in the link
            ok = live_open(db, path)
        else:
            ok = check_publish_key(path, query.get("key") or password) and live_open(db, path)
        return Response(status_code=200) if ok else DENY
    if action == "read":
        if protocol in ("hls", "webrtc"):
            return Response(status_code=200)
        token = query.get("token") or password
        return Response(status_code=200) if check_read_token(path, token) else DENY
    return DENY  # playback server, pprof...: never


@router.get("/live-gate")
def live_gate(uri: str = Header(default="", alias="X-Forwarded-Uri"),
              method: str = Header(default="GET", alias="X-Forwarded-Method"),
              db: Session = Depends(get_db)) -> Response:
    """`/hls/<token>/<rec|live>/<id>/...` or `/webrtc/<token>/<rec|live>/<id>/<whip|whep>`."""
    parts = uri.split("?", 1)[0].lstrip("/").split("/")
    if len(parts) < 5 or parts[0] not in ("hls", "webrtc"):
        return Response(status_code=403)
    kind, token, path, rest = parts[0], parts[1], f"{parts[2]}/{parts[3]}", parts[4:]
    if method == "OPTIONS":  # CORS preflight of the web app: no secret involved
        return Response(status_code=200) if PATH_RE.match(path) else Response(status_code=403)
    if kind == "webrtc" and rest[:1] == ["whip"]:
        ok = check_publish_key(path, token) and live_open(db, path)
    else:
        # Someone the host took out keeps a link that has not expired: it no longer opens.
        ok = check_read_token(path, token) and not live_counters.is_cut(token_viewer(token))
        if ok and kind == "hls":
            live_counters.watching(token_viewer(token))
    return Response(status_code=200) if ok else Response(status_code=403)
