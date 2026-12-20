"""Live video provider: Cloudflare Stream.

One live input per live session. The encoder in the venue (OBS, a hardware encoder) pushes RTMPS
or SRT; listeners play HLS. Playback URLs are signed locally (RS256 with a Stream signing key),
expire with NAFAR's own playback token and carry no user id. Ingest credentials are never stored
by NAFAR: they are fetched from Cloudflare when a stream manager asks for them.
NAFAR is audio-first: the encoder sends the recitation with a still picture (NAFAR card), apps
play the audio and may hide the picture.

Community recitals can also be sent from the host's phone with WebRTC (WHIP); viewers then play
them with WebRTC too (WHEP). The provider cannot record or play such inputs over HLS, so a replay
needs an encoder (RTMPS/SRT). A recording kept for a replay is downloaded once as MP4 (signed URL),
processed and reviewed like any video, then deleted at the provider.
"""

import base64
import time
from dataclasses import dataclass

import httpx
import jwt

from app.config import get_settings


class StreamError(Exception):
    pass


def load_signing_key(value: str):
    """Cloudflare returns the key's PEM base64-encoded ("pem" field); a plain PEM is accepted too."""
    from cryptography.hazmat.primitives.serialization import load_pem_private_key

    text = value.strip()
    try:
        pem = text.encode() if text.startswith("-----BEGIN") else base64.b64decode(text, validate=True)
        return load_pem_private_key(pem, password=None)
    except (ValueError, TypeError) as e:
        raise RuntimeError("NAFAR_CLOUDFLARE_STREAM_KEY_PEM is not a usable signing key") from e


@dataclass
class Ingest:
    rtmps_url: str
    rtmps_key: str
    srt_url: str
    srt_stream_id: str
    srt_passphrase: str
    webrtc_url: str = ""  # WHIP publish URL (a credential: its secret is in the URL)


@dataclass
class Recording:
    uid: str
    ready: bool
    duration_s: float


class CloudflareStream:
    API = "https://api.cloudflare.com/client/v4/accounts/{account}/stream"

    def __init__(self, client: httpx.Client | None = None):
        s = get_settings()
        self.base = self.API.format(account=s.cloudflare_account_id)
        self.customer = s.cloudflare_stream_customer_code
        self.key_id = s.cloudflare_stream_key_id
        self._pem = s.cloudflare_stream_key_pem
        self.client = client or httpx.Client(timeout=10.0, headers={
            "Authorization": f"Bearer {s.cloudflare_stream_token}"})

    def _call(self, method: str, path: str, **kw) -> dict:
        try:
            resp = self.client.request(method, f"{self.base}{path}", **kw)
        except httpx.HTTPError as e:
            raise StreamError(f"cloudflare network error: {type(e).__name__}") from e
        if resp.status_code == 404 and (method == "DELETE" or path.endswith("/videos")):
            return {}  # already gone: purging twice is fine
        try:
            body = resp.json()
        except ValueError:
            body = {}
        if not isinstance(body, dict):
            body = {}
        if resp.status_code >= 300 or not isinstance(body, dict) or not body.get("success", False):
            errors = body.get("errors") or resp.text[:200]
            raise StreamError(f"cloudflare {resp.status_code}: {errors}")
        return body.get("result") or {}

    def create_live_input(self, name: str, record: bool = True) -> str:
        """`record`: main stage lives are recorded for replays (validated before any publication),
        playable only with a signed URL. Room lives are never recorded."""
        result = self._call("POST", "/live_inputs", json={
            "meta": {"name": name[:100]},
            "recording": {"mode": "automatic" if record else "off", "requireSignedURLs": True,
                          "timeoutSeconds": 60},
        })
        return result["uid"]

    def delete_live_input(self, uid: str) -> None:
        self._call("DELETE", f"/live_inputs/{uid}")

    def ingest(self, uid: str) -> Ingest:
        r = self._call("GET", f"/live_inputs/{uid}")
        rtmps, srt, rtc = r.get("rtmps") or {}, r.get("srt") or {}, r.get("webRTC") or {}
        return Ingest(rtmps.get("url", ""), rtmps.get("streamKey", ""), srt.get("url", ""),
                      srt.get("streamId", ""), srt.get("passphrase", ""), rtc.get("url", ""))

    def whep_url(self, uid: str) -> str:
        """WebRTC playback of a phone-sent input (the provider does not sign these)."""
        return f"https://{self.customer}.cloudflarestream.com/{uid}/webRTC/play"

    def recordings(self, uid: str) -> list[Recording]:
        videos = self._call("GET", f"/live_inputs/{uid}/videos")
        out = []
        for v in videos if isinstance(videos, list) else []:
            if not isinstance(v, dict) or not v.get("uid"):
                continue
            state = (v.get("status") or {}).get("state", "") if isinstance(v.get("status"), dict) else ""
            out.append(Recording(str(v["uid"]), state == "ready" and bool(v.get("readyToStream", True)),
                                 float(v.get("duration") or 0)))
        return out

    def request_download(self, video_uid: str) -> tuple[str, float]:
        """Ask for (or check) the MP4 of a recording: (status, percent). Safe to call again."""
        r = self._call("POST", f"/{video_uid}/downloads")
        d = r.get("default") if isinstance(r, dict) else None
        if not isinstance(d, dict):
            raise StreamError("no download in the provider answer")
        return str(d.get("status", "")), float(d.get("percentComplete") or 0)

    def signed_download_url(self, video_uid: str, expires_at: int) -> str:
        try:
            key = load_signing_key(self._pem)
            token = jwt.encode({"sub": video_uid, "kid": self.key_id, "exp": int(expires_at), "downloadable": True,
                                "nbf": int(time.time()) - 60}, key, algorithm="RS256", headers={"kid": self.key_id})
        except (RuntimeError, ValueError, TypeError, jwt.PyJWTError) as e:
            raise StreamError(f"cannot sign download URL: {type(e).__name__}") from None
        return f"https://{self.customer}.cloudflarestream.com/{token}/downloads/default.mp4"

    def download(self, url: str, dest, max_bytes: int) -> int:
        """Stream a file to `dest`; refuse anything larger than `max_bytes`."""
        n = 0
        try:
            with httpx.stream("GET", url, timeout=60.0, follow_redirects=True) as resp:
                if resp.status_code != 200:
                    raise StreamError(f"download {resp.status_code}")
                with open(dest, "wb") as f:
                    for chunk in resp.iter_bytes(1 << 20):
                        n += len(chunk)
                        if n > max_bytes:
                            raise StreamError("recording too large")
                        f.write(chunk)
        except httpx.HTTPError as e:
            raise StreamError(f"download network error: {type(e).__name__}") from e
        return n

    def purge(self, uid: str) -> None:
        """Delete the recordings of a live input, then the input itself (retention)."""
        for _ in range(50):  # list again until empty, whatever page size the provider uses
            videos = self._call("GET", f"/live_inputs/{uid}/videos")
            uids = [v["uid"] for v in videos if isinstance(v, dict) and v.get("uid")] if isinstance(videos, list) else []
            if not uids:
                break
            for vid in uids:
                self._call("DELETE", f"/{vid}")
        else:
            raise StreamError("recordings still listed after 50 rounds")
        self.delete_live_input(uid)

    def signed_manifest(self, uid: str, expires_at: int) -> str:
        try:
            key = load_signing_key(self._pem)
            token = jwt.encode({"sub": uid, "kid": self.key_id, "exp": int(expires_at),
                                "nbf": int(time.time()) - 60}, key, algorithm="RS256", headers={"kid": self.key_id})
        except (RuntimeError, ValueError, TypeError, jwt.PyJWTError) as e:
            raise StreamError(f"cannot sign playback URL: {type(e).__name__}") from None
        return f"https://{self.customer}.cloudflarestream.com/{token}/manifest/video.m3u8"


_stream: CloudflareStream | None = None


def stream() -> CloudflareStream:
    global _stream
    if _stream is None:
        _stream = CloudflareStream()
    return _stream


def set_stream(s) -> None:
    global _stream
    _stream = s
