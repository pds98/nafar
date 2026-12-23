"""Live video provider: MediaMTX, self-hosted on the NAFAR server (free and open source).

One MediaMTX path per live: `rec/<id>` when it is recorded for a replay, `live/<id>` when it is not
(MediaMTX records by path name, see deploy/staging/mediamtx.yml). Nothing is created in advance at
MediaMTX: a path exists while someone publishes to it.

  - The venue encoder (OBS...) publishes RTMP or SRT with a publish key; the host's phone publishes
    WebRTC (WHIP). MediaMTX asks NAFAR before accepting any publish (/internal/mediamtx/auth): the key
    must match AND the live must still be open in the database, so an ended live cannot restart.
  - Viewers play HLS (encoder lives) or WebRTC (WHEP, phone lives) through Caddy at
    `https://<live_public_host>/hls/<token>/...` or `/webrtc/<token>/...`. Caddy asks NAFAR whether
    the token is valid for that path before every request (/internal/live-gate). Tokens expire.
  - MediaMTX never transcodes (it repackages only): a recording is converted once, by the worker,
    with ffmpeg, like any uploaded video.

Publish keys are derived from NAFAR_LIVE_STREAM_SECRET (HMAC of the path): never stored.
"""

import hashlib
import hmac
import logging
import re
import secrets
import shutil
import time
from dataclasses import dataclass
from pathlib import Path

import httpx

from app.config import get_settings

log = logging.getLogger("nafar.stream")

PROVIDER = "mediamtx"  # value of provider columns for a real live
PATH_RE = re.compile(r"^(rec|live)/[0-9a-f]{24}$")
SETTLED_S = 60  # a recording file untouched for this long is complete


class StreamError(Exception):
    pass


@dataclass
class Ingest:
    rtmps_url: str  # field names kept for the apps: RTMP server URL (OBS "Server")
    rtmps_key: str  # OBS "Stream key"
    srt_url: str
    srt_stream_id: str
    srt_passphrase: str
    webrtc_url: str = ""  # WHIP publish URL (a credential: its key is in the URL)


@dataclass
class Recording:
    uid: str  # file path relative to the recordings folder
    ready: bool
    duration_s: float  # size in bytes stands in for length when comparing recordings of one live


def _sig(purpose: str, msg: str, n: int = 32) -> str:
    key = get_settings().live_stream_secret.encode()
    return hmac.new(key, f"nafar-live:{purpose}:{msg}".encode(), hashlib.sha256).hexdigest()[:n]


def publish_key(path: str) -> str:
    return _sig("publish", path)


def viewer_tag(live_id, user_id) -> str:
    """Names one person inside one live without saying who they are: carried by their viewing links,
    so that someone taken out of the live is cut off (links refused, WebRTC session closed)."""
    return _sig("viewer", f"{live_id}:{user_id}", 16)


def read_token(path: str, expires_at: int, viewer: str = "") -> str:
    exp = int(expires_at)
    if not viewer:
        return f"{exp}.{_sig('read', f'{path}:{exp}')}"
    return f"{exp}.{viewer}.{_sig('read', f'{path}:{exp}:{viewer}')}"


def token_viewer(token: str) -> str:
    """The viewer tag of a token already checked ("" when the link names nobody)."""
    parts = token.split(".")
    return parts[1] if len(parts) == 3 else ""


def check_publish_key(path: str, key: str) -> bool:
    return bool(PATH_RE.match(path)) and bool(key) and hmac.compare_digest(publish_key(path), key)


def check_read_token(path: str, token: str, now: float | None = None) -> bool:
    if not PATH_RE.match(path) or "." not in token:
        return False
    exp = token.partition(".")[0]
    if not exp.isdigit() or int(exp) < (now or time.time()):
        return False
    return hmac.compare_digest(read_token(path, int(exp), token_viewer(token)).encode(), token.encode())


class MediaMTXStream:
    def __init__(self, client: httpx.Client | None = None):
        s = get_settings()
        self.public = s.live_public_host
        self.ingest_host = s.live_ingest_host or s.live_public_host
        self.recordings_dir = Path(s.recordings_dir)
        self.client = client or httpx.Client(base_url=s.mediamtx_api_url, timeout=5.0,
                                             auth=("nafar", s.mediamtx_api_password))

    # ---------------------------------------------------------------- inputs
    def create_live_input(self, name: str, record: bool = True) -> str:
        """`record`: main stage lives and recitals with a replay are recorded (validated before any
        publication). Room lives are never recorded. `name` is only for logs."""
        path = f"{'rec' if record else 'live'}/{secrets.token_hex(12)}"
        log.info("live path %s for %s", path, name[:100])
        return path

    def delete_live_input(self, uid: str) -> None:
        self.stop(uid)

    def stop(self, uid: str) -> None:
        """Disconnect whoever still publishes to the path (best effort: MediaMTX refuses them anyway
        once the live is closed in the database)."""
        try:
            r = self.client.get(f"/v3/paths/get/{uid}")
            if r.status_code == 404:
                return
            r.raise_for_status()
            src = (r.json() or {}).get("source") or {}
        except (httpx.HTTPError, ValueError) as e:
            raise StreamError(f"mediamtx api: {type(e).__name__}") from e
        kinds = {"rtmpConn": "rtmpconns", "rtmpsConn": "rtmpconns", "srtConn": "srtconns",
                 "webRTCSession": "webrtcsessions", "rtspSession": "rtspsessions", "rtspsSession": "rtspsessions"}
        kind = kinds.get(str(src.get("type", "")))
        if kind and src.get("id"):
            try:
                self.client.post(f"/v3/{kind}/kick/{src['id']}")
            except httpx.HTTPError as e:
                raise StreamError(f"mediamtx kick: {type(e).__name__}") from e

    def _webrtc_sessions(self) -> list[dict]:
        items, page, pages = [], 0, 1
        while page < pages:
            r = self.client.get("/v3/webrtcsessions/list", params={"itemsPerPage": 500, "page": page})
            r.raise_for_status()
            body = r.json() or {}
            items += body.get("items") or []
            pages, page = int(body.get("pageCount") or 0), page + 1
        return items

    def connected(self) -> tuple[set[str], set[str]]:
        """Who is really connected in WebRTC right now: the tags of those watching (`v=<tag>` in
        their links) and the paths being sent. True even when the app is behind another one."""
        try:
            items = self._webrtc_sessions()
        except (httpx.HTTPError, ValueError) as e:
            raise StreamError(f"mediamtx sessions: {type(e).__name__}") from e
        tags = {q[2:] for x in items if x.get("state") == "read"
                for q in str(x.get("query", "")).split("&") if q.startswith("v=")}
        return tags, {str(x.get("path", "")) for x in items if x.get("state") == "publish"}

    def cut_viewer(self, viewer: str) -> int:
        """Close the WebRTC sessions someone still watches with (their links carry `v=<tag>`). HLS
        needs nothing: each segment goes through the gate, which refuses them."""
        try:
            ids = [x["id"] for x in self._webrtc_sessions()
                   if x.get("state") == "read" and f"v={viewer}" in str(x.get("query", "")).split("&")]
            for sid in ids:
                self.client.post(f"/v3/webrtcsessions/kick/{sid}")
        except (httpx.HTTPError, ValueError) as e:
            raise StreamError(f"mediamtx kick viewer: {type(e).__name__}") from e
        return len(ids)

    def ingest(self, uid: str) -> Ingest:
        app, _, name = uid.partition("/")
        key = publish_key(uid)
        return Ingest(rtmps_url=f"rtmp://{self.ingest_host}:1935/{app}", rtmps_key=f"{name}?key={key}",
                      srt_url=f"srt://{self.ingest_host}:8890",
                      srt_stream_id=f"publish:{uid}:nafar:{key}", srt_passphrase="",
                      webrtc_url=f"https://{self.public}/webrtc/{key}/{uid}/whip")

    # ---------------------------------------------------------------- playback
    def whep_url(self, uid: str, expires_at: int | None = None, viewer: str = "") -> str:
        exp = expires_at or int(time.time()) + 12 * 3600
        url = f"https://{self.public}/webrtc/{read_token(uid, exp, viewer)}/{uid}/whep"
        return f"{url}?v={viewer}" if viewer else url

    def signed_manifest(self, uid: str, expires_at: int, viewer: str = "") -> str:
        return f"https://{self.public}/hls/{read_token(uid, expires_at, viewer)}/{uid}/index.m3u8"

    # ---------------------------------------------------------------- recordings
    def _dir(self, uid: str) -> Path:
        if not PATH_RE.match(uid):
            raise StreamError("bad live path")
        return self.recordings_dir / uid

    def recordings(self, uid: str) -> list[Recording]:
        d = self._dir(uid)
        if not d.is_dir():
            return []
        now = time.time()
        out = []
        for f in sorted(d.iterdir()):
            if f.is_file() and f.suffix == ".mp4":
                st = f.stat()
                out.append(Recording(str(f.relative_to(self.recordings_dir)), now - st.st_mtime > SETTLED_S,
                                     float(st.st_size)))
        return out

    def request_download(self, video_uid: str) -> tuple[str, float]:
        """Local files: nothing to prepare."""
        return ("ready", 100.0) if (self.recordings_dir / video_uid).is_file() else ("missing", 0.0)

    def signed_download_url(self, video_uid: str, expires_at: int) -> str:
        p = (self.recordings_dir / video_uid).resolve()
        if self.recordings_dir.resolve() not in p.parents:
            raise StreamError("recording outside the recordings folder")
        return str(p)

    def download(self, url: str, dest, max_bytes: int) -> int:
        src = Path(url)
        try:
            size = src.stat().st_size
            if size > max_bytes:
                raise StreamError("recording too large")
            shutil.copyfile(src, dest)
        except OSError as e:
            raise StreamError(f"copy failed: {type(e).__name__}") from e
        return size

    def purge(self, uid: str) -> None:
        """Disconnect the publisher and delete the recordings of the path (retention)."""
        try:
            self.stop(uid)
        except StreamError as e:
            log.warning("could not reach MediaMTX to stop %s (%s); deleting the recordings anyway", uid, e)
        shutil.rmtree(self._dir(uid), ignore_errors=True)


_stream: MediaMTXStream | None = None


def stream() -> MediaMTXStream:
    global _stream
    if _stream is None:
        _stream = MediaMTXStream()
    return _stream


def set_stream(s) -> None:
    global _stream
    _stream = s
