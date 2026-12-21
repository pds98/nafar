"""Community recitals: places never exceeded, waiting list, audience, stage requests, chat paused
during recitation, moderators and blocks."""

import threading
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.api.connect import CONSENT_TEXT_VERSION
from app.main import app
from app.models import Role
from tests.conftest import make_user
from tests.test_connect import member

SOON = (datetime.now(timezone.utc) + timedelta(minutes=10)).isoformat()
CONSENT = {"accepted": True, "text_version": CONSENT_TEXT_VERSION}


def recital(client, host, **kw):
    body = {"title": "Récital du vendredi (démo)", "scheduled_at": SOON, "riwaya": "hafs", "capacity": 2,
            "audience": "public", "speak_policy": "request"} | kw
    r = client.post("/recitals", headers=host.h, json=body)
    assert r.status_code == 201, r.text
    return r.json()


def join(client, who, rid, **kw):
    return client.post(f"/recitals/{rid}/join", headers=who.h, json=kw or None)


def test_places_are_never_exceeded_and_the_line_moves(client):
    host = member(client, "Hôte fictif")
    a, b, c, d = (member(client, n) for n in ("A fictif", "B fictif", "C fictif", "D fictif"))
    rid = recital(client, host)["id"]
    assert join(client, a, rid).json()["my_seat"] == "seated"
    assert join(client, b, rid).json()["my_seat"] == "seated"
    assert join(client, c, rid).json()["my_seat"] == "waiting"
    assert join(client, d, rid).json()["my_seat"] == "waiting"
    assert join(client, a, rid).json()["seats_taken"] == 2  # joining twice changes nothing
    state = client.get(f"/recitals/{rid}", headers=host.h).json()
    assert state["seats_taken"] == 2 and state["waiting"] == 2 and state["capacity"] == 2
    # someone leaves: the first in line takes the place
    assert client.post(f"/recitals/{rid}/leave", headers=a.h).status_code == 204
    assert client.get(f"/recitals/{rid}", headers=c.h).json()["my_seat"] == "seated"
    assert client.get(f"/recitals/{rid}", headers=d.h).json()["my_seat"] == "waiting"
    # the host cannot go below the people inside, but can add places
    r = client.put(f"/recitals/{rid}/settings", headers=host.h, json={"capacity": 1})
    assert r.json()["detail"]["code"] == "capacity_below_seated"
    r = client.put(f"/recitals/{rid}/settings", headers=host.h, json={"capacity": 3})
    assert r.json()["seats_taken"] == 3 and r.json()["waiting"] == 0
    # closing the entries stops newcomers
    client.put(f"/recitals/{rid}/settings", headers=host.h, json={"entries_closed": True})
    late = member(client, "Retard fictif")
    assert join(client, late, rid).json()["detail"]["code"] == "entries_closed"


def test_concurrent_joins_never_overfill(client):
    host = member(client, "Hôte fictif")
    rid = recital(client, host, capacity=5)["id"]
    people = [member(client, f"Fidèle {i}") for i in range(20)]
    results = []

    def go(u):
        results.append(TestClient(app).post(f"/recitals/{rid}/join", headers=u.h).json()["my_seat"])

    threads = [threading.Thread(target=go, args=(u,)) for u in people]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert results.count("seated") == 5 and results.count("waiting") == 15
    assert client.get(f"/recitals/{rid}", headers=host.h).json()["seats_taken"] == 5


def test_audience_followers_and_invite_code(client):
    host = member(client, "Hôte fictif")
    fan, stranger = member(client, "Fan fictif"), member(client, "Inconnu fictif")
    fol = recital(client, host, audience="followers")["id"]
    assert join(client, fan, fol).json()["detail"]["code"] == "followers_only"
    client.post(f"/watch/creators/{host.id}/follow", headers=fan.h)
    assert join(client, fan, fol).json()["my_seat"] == "seated"
    inv = recital(client, host, audience="invite")
    code = client.get(f"/recitals/{inv['id']}", headers=host.h).json()["invite_code"]
    assert code and inv["invite_code"] == code
    # invisible without the code, absent from listings
    assert client.get(f"/recitals/{inv['id']}", headers=stranger.h).status_code == 404
    assert all(x["id"] != inv["id"] for x in client.get("/recitals", headers=stranger.h).json())
    assert join(client, stranger, inv["id"], invite_code="WRONG").status_code == 404
    r = client.post("/recitals/join", headers=stranger.h, json={"invite_code": code.lower()})
    assert r.status_code == 200 and r.json()["my_seat"] == "seated" and r.json()["invite_code"] is None


def test_stage_requests_decided_by_the_host_and_children_heard_without_camera(client):
    host = member(client, "Hôte fictif")
    a, parent = member(client, "Récitante fictive"), member(client, "Parent fictif")
    rid = recital(client, host, capacity=10)["id"]
    # nobody inside: no request
    assert client.post(f"/recitals/{rid}/speak", headers=a.h, json={}).json()["detail"]["code"] == "no_place"
    join(client, a, rid)
    join(client, parent, rid)
    req = client.post(f"/recitals/{rid}/speak", headers=a.h, json={"note": "Al-Ikhlas"}).json()
    assert req["status"] == "pending" and req["camera_allowed"]
    assert client.post(f"/recitals/{rid}/speak", headers=a.h, json={}).json()["detail"]["code"] == "already_asked"
    r = client.post(f"/recitals/{rid}/speak", headers=parent.h, json={"for_minor": True})
    assert r.json()["detail"]["code"] == "consent_required"
    child = client.post(f"/recitals/{rid}/speak", headers=parent.h, json={"for_minor": True, "consent": CONSENT}).json()
    assert child["for_minor"] and not child["camera_allowed"]
    # only the staff sees requests; others see the stage
    assert client.get(f"/recitals/{rid}/speakers", headers=a.h).json() == []
    assert len(client.get(f"/recitals/{rid}/speakers", headers=host.h).json()) == 2
    assert client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=parent.h, json={"action": "accept"}).status_code == 403
    on = client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "accept"}).json()
    assert on["status"] == "on_stage"
    assert client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "mute"}).json()["muted"]
    client.put(f"/recitals/{rid}/speakers/{child['id']}", headers=host.h, json={"action": "refuse"})
    assert [s["display_name"] for s in client.get(f"/recitals/{rid}/speakers", headers=parent.h).json()] == [
        "Récitante fictive"]
    assert client.get(f"/recitals/{rid}", headers=a.h).json()["my_speak_status"] == "on_stage"
    # "nobody speaks": requests closed
    client.put(f"/recitals/{rid}/settings", headers=host.h, json={"speak_policy": "none"})
    r = client.post(f"/recitals/{rid}/speak", headers=parent.h, json={})
    assert r.json()["detail"]["code"] == "requests_closed"
    # invited only: the host invites, the person accepts
    client.put(f"/recitals/{rid}/settings", headers=host.h, json={"speak_policy": "invited"})
    inv = client.post(f"/recitals/{rid}/speakers/invite", headers=host.h, json={"user_id": str(parent.id)}).json()
    assert inv["status"] == "invited"
    assert client.post(f"/recitals/{rid}/speak/accept", headers=parent.h).json()["status"] == "on_stage"


def test_chat_pauses_during_recitation_and_counters_hide(client):
    host = member(client, "Hôte fictif")
    a = member(client, "Fidèle fictif")
    rid = recital(client, host, capacity=10)["id"]
    join(client, a, rid)
    assert client.post(f"/recitals/{rid}/start", headers=host.h).json()["status"] == "live"
    assert client.post(f"/recitals/{rid}/chat", headers=a.h, json={"body": "Salam"}).status_code == 201
    client.put(f"/recitals/{rid}/recitation", headers=host.h, json={"active": True})
    r = client.post(f"/recitals/{rid}/chat", headers=a.h, json={"body": "Bravo"})
    assert r.json()["detail"]["code"] == "chat_paused"
    seen = client.get(f"/recitals/{rid}", headers=a.h).json()
    assert seen["seats_taken"] is None and seen["recitation_active"]  # no counter during recitation
    assert client.get(f"/recitals/{rid}", headers=host.h).json()["seats_taken"] == 1  # the host still manages places
    lit = client.post(f"/recitals/{rid}/light", headers=a.h).json()
    assert lit["lit"] and lit["lights"] == 1 and lit["sparkles"] == 1
    # more taps make more lights twinkle on screen, still one Light per person
    lit = client.post(f"/recitals/{rid}/light", headers=a.h, json={"taps": 7}).json()
    assert lit["lights"] == 1 and lit["sparkles"] == 8
    assert client.post(f"/recitals/{rid}/light", headers=a.h, json={"taps": 500}).status_code == 422
    assert client.get(f"/recitals/{rid}", headers=a.h).json()["sparkles"] == 8
    assert client.get(f"/recitals/{rid}/chat", headers=a.h).json()["paused"]
    client.put(f"/recitals/{rid}/recitation", headers=host.h, json={"active": False})
    # blocked words and slow mode for the audience
    client.put(f"/recitals/{rid}/settings", headers=host.h, json={"blocked_words": ["Arnaque"], "slow_mode_s": 60})
    r = client.post(f"/recitals/{rid}/chat", headers=a.h, json={"body": "c'est une arnaque"})
    assert r.json()["detail"]["code"] == "blocked_word"
    assert client.post(f"/recitals/{rid}/chat", headers=a.h, json={"body": "Machallah"}).json()["detail"]["code"] == \
        "slow_mode"
    page = client.get(f"/recitals/{rid}/chat", headers=a.h).json()
    assert [m["body"] for m in page["messages"]] == ["Salam"] and page["slow_mode_s"] == 60
    # playback for people inside only
    assert client.post(f"/recitals/{rid}/playback", headers=a.h).json()["simulated"]
    waiting = member(client, "Dehors fictif")
    assert client.post(f"/recitals/{rid}/playback", headers=waiting.h).json()["detail"]["code"] == "no_place"


def test_block_moderators_and_end(client):
    host = member(client, "Hôte fictif")
    mod, troll, next_in_line = member(client, "Modo fictif"), member(client, "Perturbateur fictif"), member(client, "Suivant")
    rid = recital(client, host, capacity=2)["id"]
    join(client, mod, rid)
    join(client, troll, rid)
    assert join(client, next_in_line, rid).json()["my_seat"] == "waiting"
    # only the host names moderators, among people inside
    assert client.post(f"/recitals/{rid}/moderators", headers=mod.h, json={"user_id": str(mod.id)}).status_code == 403
    ppl = client.post(f"/recitals/{rid}/moderators", headers=host.h, json={"user_id": str(mod.id)}).json()
    assert next(x for x in ppl if x["user_id"] == str(mod.id))["is_moderator"]
    # the moderator blocks the troll: their place goes to the next in line, the recital disappears for them
    b = client.post(f"/recitals/{rid}/bans", headers=mod.h, json={"user_id": str(troll.id), "reason": "insultes"})
    assert b.status_code == 201
    assert client.get(f"/recitals/{rid}", headers=troll.h).status_code == 404
    assert join(client, troll, rid).status_code == 404
    assert client.get(f"/recitals/{rid}", headers=next_in_line.h).json()["my_seat"] == "seated"
    assert client.post(f"/recitals/{rid}/bans", headers=mod.h, json={"user_id": str(host.id)}).status_code == 409
    # a moderator does not end the recital; a platform moderator can
    client.post(f"/recitals/{rid}/start", headers=host.h)
    assert client.post(f"/recitals/{rid}/end", headers=mod.h).status_code == 403
    platform = make_user(Role.COMMITTEE)
    r = client.post(f"/recitals/{rid}/end", headers=platform.h, json={"reason": "signalement"})
    assert r.json()["status"] == "ended"
    assert all(x["id"] != rid for x in client.get("/recitals", headers=mod.h).json())


def test_listing_live_first_then_by_time_never_by_audience(client):
    host, host2 = member(client, "Hôte un"), member(client, "Hôte deux")
    early = recital(client, host, title="Tôt", scheduled_at=(datetime.now(timezone.utc) + timedelta(hours=1)).isoformat())
    late = recital(client, host2, title="Tard", scheduled_at=(datetime.now(timezone.utc) + timedelta(hours=5)).isoformat())
    client.post(f"/recitals/{late['id']}/start", headers=host2.h)
    viewer = member(client, "Spectateur")
    assert [x["title"] for x in client.get("/recitals", headers=viewer.h).json()] == ["Tard", "Tôt"]
    assert [x["id"] for x in client.get("/recitals?scope=hosting", headers=host.h).json()] == [early["id"]]
    for _ in range(2):
        recital(client, host, title="Encore")
    r = client.post("/recitals", headers=host.h, json={"title": "Trop", "scheduled_at": SOON, "riwaya": "hafs",
                                                       "capacity": 5})
    assert r.json()["detail"]["code"] == "too_many_recitals"
