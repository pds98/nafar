"""Live video provider: Cloudflare Stream.

One live input per live session. The encoder in the venue (OBS, a hardware encoder) pushes RTMPS
or SRT; listeners play HLS. Playback URLs are signed locally (RS256 with a Stream signing key),
expire with NAFAR's own playback token and carry no user id. Ingest credentials are never stored
by NAFAR: they are fetched from Cloudflare when a stream manager asks for them.
NAFAR is audio-first: the encoder sends the recitation with a still picture (NAFAR card), apps
play the audio and may hide the picture.
"""

import base64
import time
from dataclasses import dataclass

import httpx
import jwt

from app.config import get_settings


class StreamError(Exception):
    pass


@dataclass
class Ingest:
    rtmps_url: str
    rtmps_key: str
    srt_url: str
    srt_stream_id: str
    srt_passphrase: str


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
        if resp.status_code == 404 and method == "DELETE":
            return {}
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

    def create_live_input(self, name: str) -> str:
        result = self._call("POST", "/live_inputs", json={
            "meta": {"name": name[:100]},
            # Recorded for replays (validated before any publication), playable only with a signed URL.
            "recording": {"mode": "automatic", "requireSignedURLs": True, "timeoutSeconds": 60},
        })
        return result["uid"]

    def delete_live_input(self, uid: str) -> None:
        self._call("DELETE", f"/live_inputs/{uid}")

    def ingest(self, uid: str) -> Ingest:
        r = self._call("GET", f"/live_inputs/{uid}")
        rtmps, srt = r.get("rtmps") or {}, r.get("srt") or {}
        return Ingest(rtmps.get("url", ""), rtmps.get("streamKey", ""), srt.get("url", ""),
                      srt.get("streamId", ""), srt.get("passphrase", ""))

    def purge(self, uid: str) -> None:
        """Delete the recordings of a live input, then the input itself (retention)."""
        videos = self._call("GET", f"/live_inputs/{uid}/videos")
        for v in videos if isinstance(videos, list) else []:
            if v.get("uid"):
                self._call("DELETE", f"/{v['uid']}")
        self.delete_live_input(uid)

    def signed_manifest(self, uid: str, expires_at: int) -> str:
        try:
            pem = base64.b64decode(self._pem, validate=True)
            token = jwt.encode({"sub": uid, "kid": self.key_id, "exp": int(expires_at),
                                "nbf": int(time.time()) - 60}, pem, algorithm="RS256", headers={"kid": self.key_id})
        except (ValueError, TypeError, jwt.PyJWTError) as e:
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
