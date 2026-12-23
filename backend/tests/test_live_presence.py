"""Watching without a community profile, how many people are there, what is turned on, and people who
closed the app without leaving."""

import time
import uuid

import pytest

from app import live_counters
from app.db import SessionLocal
from app.models import ConnectProfile, ConnectStatus, Recital, SpeakRequest
from app.providers.stream import PROVIDER, StreamError, set_stream, viewer_tag
from app.services import live as live_service
from app.services.live import release_absent
from tests.conftest import make_user
from tests.test_connect import member
from tests.test_recitals import CONSENT, join, recital


def ago(rid, user, seconds):
    live_counters._client().zadd(live_counters._here_key(uuid.UUID(rid)), {str(user.id): time.time() - seconds})


def on_air(client, host, started_ago=600, **kw):
    rid = recital(client, host, capacity=kw.pop("capacity", 10), **kw)["id"]
    assert client.post(f"/recitals/{rid}/start", headers=host.h).status_code == 200
    with SessionLocal() as db:
        r = db.get(Recital, uuid.UUID(rid))
        r.started_at = live_service.utcnow() - live_service.timedelta(seconds=started_ago)
        db.commit()
    return rid


def absent():
    with SessionLocal() as db:
        return release_absent(db)


def get(client, who, rid):
    return client.get(f"/recitals/{rid}", headers=who.h).json()


def test_watching_needs_no_community_profile_but_speaking_does(client):
    host, viewer = member(client, "Hôte fictif"), make_user(name="Moussa Fictif Ndiaye")
    rid = on_air(client, host)
    assert join(client, viewer, rid).json()["my_seat"] == "seated"
    assert client.post(f"/recitals/{rid}/light", headers=viewer.h, json={"taps": 2}).status_code == 200
    assert client.get(f"/recitals/{rid}/chat", headers=viewer.h).status_code == 200
    # writing or coming on stage: a name, 18 or older, the rules
    for path, body in (("chat", {"body": "Salam"}), ("speak", {})):
        r = client.post(f"/recitals/{rid}/{path}", headers=viewer.h, json=body)
        assert r.json()["detail"]["code"] == "connect_profile_required"
    # the host sees a first name and an initial, never the full name, and cannot name them moderator
    seen = client.get(f"/recitals/{rid}/audience", headers=host.h).json()[0]
    assert seen["display_name"] == "Moussa N." and not seen["has_profile"]
    r = client.post(f"/recitals/{rid}/moderators", headers=host.h, json={"user_id": str(viewer.id)})
    assert r.json()["detail"]["code"] == "no_profile"
    # an invitation on stage does not go round the rule
    client.post(f"/recitals/{rid}/speakers/invite", headers=host.h, json={"user_id": str(viewer.id)})
    r = client.post(f"/recitals/{rid}/speak/accept", headers=viewer.h)
    assert r.json()["detail"]["code"] == "connect_profile_required"


def test_someone_banned_from_the_community_does_not_come_in(client):
    host, banned = member(client, "Hôte fictif"), member(client, "Banni fictif")
    rid = on_air(client, host)
    with SessionLocal() as db:
        db.get(ConnectProfile, banned.id).status = ConnectStatus.BANNED
        db.commit()
    assert join(client, banned, rid).json()["detail"]["code"] == "connect_banned"


def test_everyone_sees_how_many_are_there_except_during_a_recitation(client):
    host, a, b = member(client, "Hôte fictif"), make_user(), make_user()
    rid = on_air(client, host)
    for u in (a, b):
        join(client, u, rid)
        get(client, u, rid)
    assert get(client, a, rid)["online"] == 2 and get(client, host, rid)["online"] == 2
    ago(rid, b, 60)
    assert get(client, a, rid)["online"] == 1
    client.put(f"/recitals/{rid}/recitation", headers=host.h, json={"active": True})
    assert get(client, a, rid)["online"] is None and get(client, host, rid)["online"] == 1


def test_what_is_turned_on_is_told_to_everyone(client):
    host, guest, parent = member(client, "Hôte fictif"), member(client, "Invité fictif"), member(client, "Parent")
    rid = on_air(client, host)
    for u, body in ((guest, {}), (parent, {"for_minor": True, "consent": CONSENT})):
        join(client, u, rid)
        assert client.put(f"/recitals/{rid}/media", headers=u.h,
                          json={"mic": True, "camera": True}).json()["detail"]["code"] == "not_on_stage"
        req = client.post(f"/recitals/{rid}/speak", headers=u.h, json=body).json()
        client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "accept"})
    assert client.put(f"/recitals/{rid}/media", headers=host.h, json={"mic": True, "camera": False}).status_code == 204
    client.put(f"/recitals/{rid}/media", headers=guest.h, json={"mic": False, "camera": True})
    client.put(f"/recitals/{rid}/media", headers=parent.h, json={"mic": True, "camera": True})
    r = get(client, guest, rid)
    assert r["host_mic"] and not r["host_camera"]
    stage = {s["display_name"]: s for s in client.get(f"/recitals/{rid}/speakers", headers=guest.h).json()}
    assert not stage["Invité fictif"]["mic_on"] and stage["Invité fictif"]["camera_on"]
    assert stage["Parent"]["mic_on"] and not stage["Parent"]["camera_on"]  # never a child's camera


def test_three_minutes_without_a_sign_free_the_place(client):
    host, gone, brief, later, waiting = (member(client, n) for n in ("Hôte", "Parti", "Bref", "Plus tard", "Attend"))
    rid = on_air(client, host, capacity=3)
    for u in (gone, brief, later, waiting):
        join(client, u, rid)
    ago(rid, gone, 200)
    ago(rid, brief, 100)  # a short cut in the network
    ago(rid, later, 3000)  # looked at it before the start, never since: a place kept
    assert absent() == 1
    assert get(client, gone, rid)["my_seat"] is None
    assert get(client, brief, rid)["my_seat"] == "seated" and get(client, waiting, rid)["my_seat"] == "seated"
    assert get(client, host, rid)["seats_taken"] == 3
    assert absent() == 0
    client.post(f"/recitals/{rid}/leave", headers=brief.h)
    assert join(client, gone, rid).json()["my_seat"] == "seated"  # opening the live again is enough


def test_by_invitation_or_entries_closed_the_place_is_kept(client):
    host, gone = member(client, "Hôte"), member(client, "Parti")
    inv = recital(client, host, audience="invite")
    client.post("/recitals/join", headers=gone.h, json={"invite_code": inv["invite_code"]})
    client.post(f"/recitals/{inv['id']}/start", headers=host.h)
    with SessionLocal() as db:
        db.get(Recital, uuid.UUID(inv["id"])).started_at = live_service.utcnow() - live_service.timedelta(hours=1)
        db.commit()
    ago(inv["id"], gone, 900)
    assert absent() == 0
    assert get(client, gone, inv["id"])["my_seat"] == "seated"


class Server:
    """The live server, saying who is connected."""

    def __init__(self):
        self.tags, self.paths, self.down, self.stopped = set(), set(), False, []

    def connected(self):
        if self.down:
            raise StreamError("down")
        return self.tags, self.paths

    def stop(self, ref):
        self.stopped.append(ref)


@pytest.fixture
def server(monkeypatch):
    from app.config import get_settings

    s = Server()
    set_stream(s)
    monkeypatch.setattr(get_settings(), "streaming_simulated", False)
    yield s
    set_stream(None)


def test_listening_or_speaking_in_the_background_is_never_taken_out(client, server, monkeypatch):
    from app.config import get_settings

    host, listens, speaks, left = (member(client, n) for n in ("Hôte", "Écoute", "Parle", "Parti"))
    monkeypatch.setattr(get_settings(), "streaming_simulated", True)
    rid = on_air(client, host)
    reqs = {}
    for u in (listens, speaks, left):
        join(client, u, rid)
    for u in (speaks, left):
        reqs[u.id] = client.post(f"/recitals/{rid}/speak", headers=u.h, json={}).json()["id"]
        client.put(f"/recitals/{rid}/speakers/{reqs[u.id]}", headers=host.h, json={"action": "accept"})
    monkeypatch.setattr(get_settings(), "streaming_simulated", False)
    with SessionLocal() as db:
        db.get(Recital, uuid.UUID(rid)).provider = PROVIDER
        db.get(SpeakRequest, uuid.UUID(reqs[speaks.id])).media_ref = "live/" + "a" * 24
        db.get(SpeakRequest, uuid.UUID(reqs[left.id])).media_ref = "live/" + "b" * 24
        db.commit()
    server.tags, server.paths = {viewer_tag(rid, listens.id)}, {"live/" + "a" * 24}
    for u in (listens, speaks, left):
        ago(rid, u, 400)
    server.down = True
    assert absent() == 0  # on any doubt, nobody is taken out
    server.down = False
    assert absent() == 1
    assert server.stopped == ["live/" + "b" * 24]
    assert get(client, host, rid)["online"] == 2  # still there, even if their app says nothing
    assert get(client, listens, rid)["my_seat"] == "seated"
    assert get(client, speaks, rid)["my_speak_status"] == "on_stage"
    assert get(client, left, rid)["my_seat"] is None
