"""Recitals sent from the phone (WebRTC) or an encoder, and replays reviewed before publication."""

import os
import tempfile
import time
from datetime import timedelta
from pathlib import Path

import httpx
import pytest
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


class FakeMediaMTX:
    """The real MediaMTX provider with its control API mocked and a temporary recordings folder.
    `mp4`: what the encoder (or the phone) "sent" to each recorded path, written as MediaMTX would."""

    def __init__(self, mp4: bytes, root: Path):
        self.calls, self.mp4, self.root = [], mp4, root
        self.real = stream_mod.MediaMTXStream(httpx.Client(base_url="http://mediamtx:9997",
                                                           transport=httpx.MockTransport(self.api)))
        self.real.recordings_dir, self.real.public, self.real.ingest_host = root, "live.example.org", "live.example.org"
        self.paths: list[str] = []
        create = self.real.create_live_input

        def create_and_record(name, record=True):
            path = create(name, record)
            self.paths.append(path)
            if record and mp4:
                for i, data in enumerate((mp4[: len(mp4) // 3], mp4)):  # a short piece, then the main one
                    f = root / path / f"2026-12-20_20-0{i}-00-000000.mp4"
                    f.parent.mkdir(parents=True, exist_ok=True)
                    f.write_bytes(data)
                    os.utime(f, (time.time() - 600, time.time() - 600))
            return path
        self.real.create_live_input = create_and_record

    def api(self, req: httpx.Request):
        self.calls.append((req.method, req.url.path))
        if req.url.path.startswith("/v3/paths/get/"):
            return httpx.Response(200, json={"name": req.url.path[14:], "source": {"type": "rtmpConn", "id": "c1"}})
        return httpx.Response(200, json={})


def _mediamtx(settings, mp4=b""):
    root = Path(tempfile.mkdtemp(prefix="nafar-rec-"))
    fake = FakeMediaMTX(mp4, root)
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False, live_stream_secret="s" * 40)
    return fake


def _settle(rid):
    with SessionLocal() as db:
        db.execute(update(Recital).where(Recital.id == rid).values(ended_at=utcnow() - timedelta(minutes=5)))
        db.commit()


def test_phone_recital_publishes_with_whip_and_plays_with_whep(client, settings):
    fake = _mediamtx(settings)
    host, viewer, other = member(client, "Hôte fictif"), member(client, "Auditeur"), member(client, "Curieux")
    r = recital(client, host)
    assert r["broadcast"] == "phone" and r["keep_replay"] is False
    rid = r["id"]
    assert client.post(f"/recitals/{rid}/start", headers=host.h).status_code == 200
    path = fake.paths[0]
    assert path.startswith("live/")  # no replay asked: not recorded
    # the WHIP address is a secret: host only, never cached, audited
    assert client.get(f"/recitals/{rid}/ingest", headers=viewer.h).status_code == 403
    ing = client.get(f"/recitals/{rid}/ingest", headers=host.h)
    assert ing.status_code == 200 and ing.headers["cache-control"] == "no-store"
    whip = ing.json()["webrtc_url"]
    assert whip == f"https://live.example.org/webrtc/{stream_mod.publish_key(path)}/{path}/whip"
    assert ing.json()["rtmps_key"] == ""
    with SessionLocal() as db:
        assert db.scalars(select(AuditLog).where(AuditLog.action == "recital.ingest_viewed")).first() is not None
    # people with a place play it with WebRTC, through a link that expires
    join(client, viewer, rid)
    pb = client.post(f"/recitals/{rid}/playback", headers=viewer.h).json()
    assert pb["webrtc_url"].startswith("https://live.example.org/webrtc/") and pb["webrtc_url"].endswith(f"/{path}/whep")
    assert pb["renditions"][0]["kind"] == "webrtc" and pb["simulated"] is False
    assert client.post(f"/recitals/{rid}/playback", headers=other.h).json()["detail"]["code"] == "no_place"
    # Caddy lets the phone publish, and the viewer play
    gate = lambda uri, m="POST": client.get("/internal/live-gate", headers={  # noqa: E731
        "X-Forwarded-Uri": uri, "X-Forwarded-Method": m}).status_code
    assert gate(whip.removeprefix("https://live.example.org")) == 200
    assert gate(pb["webrtc_url"].removeprefix("https://live.example.org")) == 200
    assert gate(f"/webrtc/{'0' * 32}/{path}/whip") == 403
    # a phone recital can keep a replay now (MediaMTX records WebRTC too)
    ok = client.post("/recitals", headers=host.h, json={
        "title": "Depuis le téléphone", "scheduled_at": r["scheduled_at"], "riwaya": "hafs", "capacity": 5,
        "keep_replay": True})
    assert ok.status_code == 201, ok.text
    # after the end the phone is cut off and cannot publish again
    client.post(f"/recitals/{rid}/end", headers=host.h)
    assert ("POST", "/v3/rtmpconns/kick/c1") in fake.calls
    assert gate(whip.removeprefix("https://live.example.org")) == 403
    with SessionLocal() as db:
        assert purge_recital_inputs(db) == 1


def test_encoder_replay_is_imported_sound_only_with_a_child_and_reviewed_first(client, settings):
    fake = _mediamtx(settings, video_file(4.0))
    host, viewer = member(client, "Hôte fictif"), member(client, "Parent fictif")
    rid = recital(client, host, broadcast="encoder", keep_replay=True)["id"]
    client.post(f"/recitals/{rid}/start", headers=host.h)
    path = fake.paths[0]
    assert path.startswith("rec/")
    ing = client.get(f"/recitals/{rid}/ingest", headers=host.h).json()
    app_, _, name = path.partition("/")
    assert ing["rtmps_url"] == f"rtmp://live.example.org:1935/{app_}"
    assert ing["rtmps_key"] == f"{name}?key={stream_mod.publish_key(path)}" and ing["webrtc_url"] == ""
    join(client, viewer, rid)
    pb = client.post(f"/recitals/{rid}/playback", headers=viewer.h).json()
    assert pb["webrtc_url"] is None and pb["master_url"].endswith(f"/{path}/index.m3u8")
    # a child is heard (through the parent's request, with consent)
    req = client.post(f"/recitals/{rid}/speak", headers=viewer.h, json={"for_minor": True, "consent": CONSENT})
    assert req.status_code in (200, 201), req.text
    ended = client.post(f"/recitals/{rid}/end", headers=host.h).json()
    assert ended["replay_state"] == "waiting" and ended["replay_clip_id"] is None
    with SessionLocal() as db:
        assert purge_recital_inputs(db) == 0  # kept until the replay is imported
    _settle(rid)
    with SessionLocal() as db:
        assert import_replays(db) == 0  # picked the longest recording
        assert db.get(Recital, rid).replay_state == "downloading"
        assert db.get(Recital, rid).replay_ref == f"{path}/2026-12-20_20-01-00-000000.mp4"
        assert import_replays(db) == 1  # copied once from the recordings folder
    process()
    with SessionLocal() as db:
        clip = db.scalars(select(Clip).where(Clip.recital_id == rid)).one()
        assert clip.status == ClipStatus.PENDING_REVIEW and clip.audio_only and clip.poster_key is None
        assert clip.features_minor and clip.author_id == host.id
        cid = clip.id
        assert purge_recital_inputs(db) == 1
    assert not (fake.root / path).exists()  # the recording is deleted once imported
    # nobody sees it before a person publishes it
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["replay_clip_id"] is None
    reviewer = make_user(Role.COMMITTEE)
    r = client.put(f"/watch/clips/{cid}/review", headers=reviewer.h, json={"decision": "publish"})
    assert r.status_code == 200, r.text
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["replay_clip_id"] == str(cid)
    assert client.get(f"/watch/clips/{cid}", headers=viewer.h).json()["recital_id"] == rid


def test_nothing_recorded_gives_up_and_simulation_calls_nobody(client, settings):
    _mediamtx(settings)  # the encoder never sent anything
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


def test_a_guest_on_stage_sends_their_camera_and_everyone_inside_sees_them(client, settings):
    fake = _mediamtx(settings)
    host, guest, viewer, outsider = (member(client, n) for n in ("Hôte fictif", "Invité", "Auditeur", "Dehors"))
    rid = recital(client, host, capacity=5)["id"]
    for who in (guest, viewer):
        join(client, who, rid)
    client.post(f"/recitals/{rid}/start", headers=host.h)
    req = client.post(f"/recitals/{rid}/speak", headers=guest.h, json={"note": "Al-Ikhlas"}).json()
    # not on stage yet: no address to send to
    assert client.post(f"/recitals/{rid}/speak/ingest", headers=guest.h).json()["detail"]["code"] == "not_on_stage"
    client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "accept"})
    ing = client.post(f"/recitals/{rid}/speak/ingest", headers=guest.h)
    assert ing.status_code == 200 and ing.headers["cache-control"] == "no-store"
    assert ing.json()["camera_allowed"] is True
    whip = ing.json()["webrtc_url"]
    gpath = fake.paths[-1]
    assert gpath.startswith("live/") and gpath != fake.paths[0]  # its own path, never recorded
    assert whip == f"https://live.example.org/webrtc/{stream_mod.publish_key(gpath)}/{gpath}/whip"
    # the same address when asked again
    assert client.post(f"/recitals/{rid}/speak/ingest", headers=guest.h).json()["webrtc_url"] == whip
    gate = lambda uri, m="POST": client.get("/internal/live-gate", headers={  # noqa: E731
        "X-Forwarded-Uri": uri, "X-Forwarded-Method": m}).status_code
    assert gate(whip.removeprefix("https://live.example.org")) == 200
    # people inside (and the host) get a link to watch the guest; someone outside does not
    for who in (host, viewer):
        on = [s for s in client.get(f"/recitals/{rid}/speakers", headers=who.h).json() if s["status"] == "on_stage"]
        assert on[0]["whep_url"].endswith(f"/{gpath}/whep")
        assert gate(on[0]["whep_url"].removeprefix("https://live.example.org")) == 200
        assert on[0]["is_me"] is False
    mine = client.get(f"/recitals/{rid}/speakers", headers=guest.h).json()
    assert [s["is_me"] for s in mine if s["status"] == "on_stage"] == [True]
    out = client.get(f"/recitals/{rid}/speakers", headers=outsider.h).json()
    assert all(s["whep_url"] is None for s in out)
    # off the stage: the guest's phone is cut off and cannot send again
    client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "remove"})
    assert gate(whip.removeprefix("https://live.example.org")) == 403
    assert ("GET", f"/v3/paths/get/{gpath}") in fake.calls


def test_a_child_on_stage_is_heard_with_the_camera_off(client, settings):
    _mediamtx(settings)
    host, parent = member(client, "Hôte fictif"), member(client, "Parent fictif")
    rid = recital(client, host, capacity=5)["id"]
    join(client, parent, rid)
    client.post(f"/recitals/{rid}/start", headers=host.h)
    req = client.post(f"/recitals/{rid}/speak", headers=parent.h, json={"for_minor": True, "consent": CONSENT}).json()
    client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "accept"})
    assert client.post(f"/recitals/{rid}/speak/ingest", headers=parent.h).json()["camera_allowed"] is False
    # the guest's path closes with the recital
    client.post(f"/recitals/{rid}/end", headers=host.h)
    assert client.post(f"/recitals/{rid}/speak/ingest", headers=parent.h).json()["detail"]["code"] == "not_live"
