"""Recitals sent from the phone (WebRTC) or an encoder, and replays reviewed before publication."""

import base64
import json
from datetime import timedelta

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import select, update

from app.config import get_settings
from app.db import SessionLocal
from app.models import AuditLog, Clip, ClipStatus, Recital, Role, utcnow
from app.providers import stream as stream_mod
from app.services.live import purge_recital_inputs
from app.services.replays import import_replays
from tests.conftest import make_user
from tests.test_connect import member
from tests.test_recitals import CONSENT, join, recital
from tests.test_watch import process, video_file


@pytest.fixture
def settings(monkeypatch):
    s = get_settings()

    def set_(**kw):
        for k, v in kw.items():
            monkeypatch.setattr(s, k, v)
    return set_


@pytest.fixture(autouse=True)
def reset_stream():
    yield
    stream_mod.set_stream(None)


class FakeCloudflare:
    """Live inputs with WHIP/WHEP, one recording, and an MP4 download that is ready on the 2nd ask."""

    def __init__(self, mp4: bytes):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        self.public = key.public_key()
        pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
        self.real = stream_mod.CloudflareStream(httpx.Client(transport=httpx.MockTransport(self.api)))
        self.real.customer, self.real.key_id, self.real._pem = "customer-demo", "kid1", base64.b64encode(pem).decode()
        self.real.base = "https://api.cloudflare.com/client/v4/accounts/acc/stream"
        self.mp4, self.modes, self.asks, self.deleted, self.fetched = mp4, [], 0, [], []
        self.recordings = [{"uid": "vid-short", "duration": 3, "status": {"state": "ready"}},
                           {"uid": "vid-main", "duration": 4, "status": {"state": "ready"}}]

    def api(self, req: httpx.Request):
        path = req.url.path.removeprefix("/client/v4/accounts/acc/stream")
        ok = lambda result: httpx.Response(200, json={"success": True, "result": result})  # noqa: E731
        if req.method == "DELETE":
            self.deleted.append(path)
            if path.startswith("/vid"):
                self.recordings = [v for v in self.recordings if f"/{v['uid']}" != path]
            return ok(None)
        if path == "/live_inputs" and req.method == "POST":
            self.modes.append(json.loads(req.content)["recording"]["mode"])
            return ok({"uid": f"in{len(self.modes)}"})
        if path.endswith("/videos"):
            return ok(self.recordings)
        if path.endswith("/downloads"):
            self.asks += 1
            status = "ready" if self.asks >= 2 else "inprogress"
            return ok({"default": {"status": status, "percentComplete": 100.0 if status == "ready" else 40.0,
                                   "url": "https://customer-demo.cloudflarestream.com/vid-main/downloads/default.mp4"}})
        uid = path.rsplit("/", 1)[-1]
        return ok({"uid": uid, "rtmps": {"url": "rtmps://live.cloudflare.com:443/live/", "streamKey": "KEY"},
                   "srt": {"url": "srt://live.cloudflare.com:778", "streamId": "SID", "passphrase": "PASS"},
                   "webRTC": {"url": f"https://customer-demo.cloudflarestream.com/SECRET{uid}/webRTC/publish"},
                   "webRTCPlayback": {"url": f"https://customer-demo.cloudflarestream.com/{uid}/webRTC/play"}})

    def download(self, url, dest, max_bytes):
        token = url.split("/")[3]
        claims = jwt.decode(token, self.public, algorithms=["RS256"])
        assert claims["sub"] == "vid-main" and claims["downloadable"] is True
        self.fetched.append(url)
        dest.write_bytes(self.mp4)
        return len(self.mp4)


def _cloudflare(settings, mp4=b""):
    fake = FakeCloudflare(mp4)
    fake.real.download = fake.download
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False)
    return fake


def _settle(rid):
    with SessionLocal() as db:
        db.execute(update(Recital).where(Recital.id == rid).values(ended_at=utcnow() - timedelta(minutes=5)))
        db.commit()


def test_phone_recital_publishes_with_whip_and_plays_with_whep(client, settings):
    fake = _cloudflare(settings)
    host, viewer, other = member(client, "Hôte fictif"), member(client, "Auditeur"), member(client, "Curieux")
    r = recital(client, host)
    assert r["broadcast"] == "phone" and r["keep_replay"] is False
    rid = r["id"]
    assert client.post(f"/recitals/{rid}/start", headers=host.h).status_code == 200
    assert fake.modes == ["off"]  # a phone input cannot be recorded
    # the WHIP address is a secret: host only, never cached, audited
    assert client.get(f"/recitals/{rid}/ingest", headers=viewer.h).status_code == 403
    ing = client.get(f"/recitals/{rid}/ingest", headers=host.h)
    assert ing.status_code == 200 and ing.headers["cache-control"] == "no-store"
    assert ing.json()["webrtc_url"].endswith("/webRTC/publish") and ing.json()["rtmps_key"] == ""
    with SessionLocal() as db:
        assert db.scalars(select(AuditLog).where(AuditLog.action == "recital.ingest_viewed")).first() is not None
    # people with a place play it with WebRTC
    join(client, viewer, rid)
    pb = client.post(f"/recitals/{rid}/playback", headers=viewer.h).json()
    assert pb["webrtc_url"] == "https://customer-demo.cloudflarestream.com/in1/webRTC/play"
    assert pb["renditions"][0]["kind"] == "webrtc" and pb["simulated"] is False
    assert client.post(f"/recitals/{rid}/playback", headers=other.h).json()["detail"]["code"] == "no_place"
    # a phone recital cannot keep a replay
    bad = client.post("/recitals", headers=host.h, json={
        "title": "Sans encodeur", "scheduled_at": r["scheduled_at"], "riwaya": "hafs", "capacity": 5,
        "keep_replay": True})
    assert bad.status_code == 409 and bad.json()["detail"]["code"] == "replay_needs_encoder"
    # after the end, nothing stays at the provider
    client.post(f"/recitals/{rid}/end", headers=host.h)
    with SessionLocal() as db:
        assert purge_recital_inputs(db) == 1
    assert "/live_inputs/in1" in fake.deleted


def test_encoder_replay_is_imported_sound_only_with_a_child_and_reviewed_first(client, settings):
    fake = _cloudflare(settings, video_file(4.0))
    host, viewer = member(client, "Hôte fictif"), member(client, "Parent fictif")
    rid = recital(client, host, broadcast="encoder", keep_replay=True)["id"]
    client.post(f"/recitals/{rid}/start", headers=host.h)
    assert fake.modes == ["automatic"]
    ing = client.get(f"/recitals/{rid}/ingest", headers=host.h).json()
    assert ing["rtmps_key"] == "KEY" and ing["webrtc_url"] == ""
    join(client, viewer, rid)
    pb = client.post(f"/recitals/{rid}/playback", headers=viewer.h).json()
    assert pb["webrtc_url"] is None and pb["master_url"].endswith("/manifest/video.m3u8")
    # a child is heard (through the parent's request, with consent)
    req = client.post(f"/recitals/{rid}/speak", headers=viewer.h, json={"for_minor": True, "consent": CONSENT})
    assert req.status_code in (200, 201), req.text
    ended = client.post(f"/recitals/{rid}/end", headers=host.h).json()
    assert ended["replay_state"] == "waiting" and ended["replay_clip_id"] is None
    with SessionLocal() as db:
        assert purge_recital_inputs(db) == 0  # kept until the replay is imported
    _settle(rid)
    with SessionLocal() as db:
        assert import_replays(db) == 0  # asked for the MP4 (longest recording)
        assert db.get(Recital, rid).replay_state == "downloading"
        assert db.get(Recital, rid).replay_ref == "vid-main"
        assert import_replays(db) == 1  # ready: downloaded once with a signed URL
    assert len(fake.fetched) == 1
    process()
    with SessionLocal() as db:
        clip = db.scalars(select(Clip).where(Clip.recital_id == rid)).one()
        assert clip.status == ClipStatus.PENDING_REVIEW and clip.audio_only and clip.poster_key is None
        assert clip.features_minor and clip.author_id == host.id
        cid = clip.id
        assert purge_recital_inputs(db) == 1
    assert "/live_inputs/in1" in fake.deleted
    # nobody sees it before a person publishes it
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["replay_clip_id"] is None
    reviewer = make_user(Role.COMMITTEE)
    r = client.put(f"/watch/clips/{cid}/review", headers=reviewer.h, json={"decision": "publish"})
    assert r.status_code == 200, r.text
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["replay_clip_id"] == str(cid)
    assert client.get(f"/watch/clips/{cid}", headers=viewer.h).json()["recital_id"] == rid


def test_nothing_recorded_gives_up_and_simulation_calls_nobody(client, settings):
    fake = _cloudflare(settings)
    fake.recordings = []
    host = member(client, "Hôte fictif")
    rid = recital(client, host, broadcast="encoder", keep_replay=True)["id"]
    client.post(f"/recitals/{rid}/start", headers=host.h)
    client.post(f"/recitals/{rid}/end", headers=host.h)
    with SessionLocal() as db:
        db.execute(update(Recital).where(Recital.id == rid).values(ended_at=utcnow() - timedelta(hours=3)))
        db.commit()
        import_replays(db)
        assert db.get(Recital, rid).replay_state == "none"
        assert purge_recital_inputs(db) == 1
    settings(streaming_simulated=True)
    with SessionLocal() as db:
        assert import_replays(db) == 0
