"""The admin sees every live and ends it; the host sees who is there and takes someone out for good."""

import httpx

from app.db import SessionLocal
from app.models import AuditLog, Role
from app.providers import stream as stream_mod
from tests.conftest import make_user
from tests.test_connect import member
from tests.test_recitals import SOON, join, recital
from tests.test_replays import _mediamtx, reset_stream, settings  # noqa: F401 - fixtures


def lives(client, who, state):
    r = client.get(f"/admin/lives?state={state}", headers=who.h)
    assert r.status_code == 200, r.text
    return r.json()


def test_admin_sees_every_live_even_by_invitation_and_ends_or_cancels_it(client):
    admin, host = make_user(Role.PLATFORM_ADMIN), member(client, "Hôte fictif")
    secret = recital(client, host, audience="invite", title="Entre nous")["id"]
    planned = recital(client, host, title="Plus tard")["id"]
    room = client.post("/connect/rooms", headers=host.h, json={
        "kind": "community", "name": "Salon fictif", "language": "fr"}).json()
    live = client.post(f"/connect/rooms/{room['id']}/lives", headers=host.h, json={
        "title": "Live du salon", "scheduled_at": SOON}).json()["id"]
    client.post(f"/recitals/{secret}/start", headers=host.h)

    on_air = lives(client, admin, "on_air")
    assert on_air["counts"] == {"on_air": 1, "upcoming": 2, "past": 0}
    assert [(x["title"], x["private"], x["host_name"]) for x in on_air["items"]] == [("Entre nous", True, "Hôte fictif")]
    assert {(x["kind"], x["title"]) for x in lives(client, admin, "upcoming")["items"]} == {
        ("recital", "Plus tard"), ("room", "Live du salon")}

    for url in (f"/recitals/{secret}/end", f"/recitals/{planned}/end", f"/connect/lives/{live}/end"):
        assert client.post(url, headers=admin.h, json={"reason": "hors sujet"}).status_code == 200
    past = {x["title"]: x for x in lives(client, admin, "past")["items"]}
    assert past["Entre nous"]["cancelled"] is False and past["Plus tard"]["cancelled"] is True
    assert past["Live du salon"]["cancelled"] is True
    assert all(x["ended_by_moderator"] and not x["can_end"] for x in past.values())
    mine = client.get(f"/recitals/{secret}", headers=host.h).json()
    assert mine["status"] == "ended" and mine["ended_by_moderator"] is True
    with SessionLocal() as db:
        assert db.query(AuditLog).filter(AuditLog.action == "admin.lives_viewed").count() == 1  # not each refresh


def test_pages_follow_each_other_across_kinds(client):
    admin, host = make_user(Role.PLATFORM_ADMIN), member(client, "Hôte fictif")
    for i in range(3):
        recital(client, host, title=f"Récital {i}")
    seen = [client.get(f"/admin/lives?state=upcoming&limit=1&offset={i}", headers=admin.h).json()["items"][0]["title"]
            for i in range(3)]
    assert sorted(seen) == ["Récital 0", "Récital 1", "Récital 2"]


def test_only_moderators_list_the_lives(client):
    for role in (Role.LISTENER, Role.ORGANIZER):
        assert client.get("/admin/lives", headers=make_user(role).h).status_code == 403
    assert client.get("/admin/lives").status_code == 401


def test_the_host_sees_who_is_there_now(client):
    host, a, b = (member(client, n) for n in ("Hôte fictif", "Présente", "Partie"))
    rid = recital(client, host, capacity=5)["id"]
    for who in (a, b):
        join(client, who, rid)
    client.post(f"/recitals/{rid}/start", headers=host.h)
    client.get(f"/recitals/{rid}", headers=a.h)  # the app asks every few seconds while the live is open
    people = {m["display_name"]: m["online"] for m in client.get(f"/recitals/{rid}/audience", headers=host.h).json()}
    assert people == {"Présente": True, "Partie": False}
    assert client.get(f"/recitals/{rid}/audience", headers=a.h).status_code == 403


def test_someone_taken_out_is_cut_off_at_once_and_can_be_let_in_again(client, settings):  # noqa: F811
    fake = _mediamtx(settings)
    host, guest, other = (member(client, n) for n in ("Hôte fictif", "Gêneur", "Auditeur"))
    rid = recital(client, host, capacity=5)["id"]
    for who in (guest, other):
        join(client, who, rid)
    client.post(f"/recitals/{rid}/start", headers=host.h)
    urls = {u.id: client.post(f"/recitals/{rid}/playback", headers=u.h).json()["webrtc_url"] for u in (guest, other)}
    tags = {u: url.rpartition("?v=")[2] for u, url in urls.items()}
    assert tags[guest.id] and tags[guest.id] != tags[other.id]
    req = client.post(f"/recitals/{rid}/speak", headers=guest.h, json={"note": ""}).json()
    client.put(f"/recitals/{rid}/speakers/{req['id']}", headers=host.h, json={"action": "accept"})
    client.post(f"/recitals/{rid}/speak/ingest", headers=guest.h)
    stage = fake.paths[-1]

    base = fake.real.client

    def api(req: httpx.Request):
        if req.url.path == "/v3/webrtcsessions/list":
            return httpx.Response(200, json={"pageCount": 1, "items": [
                {"id": "s-guest", "state": "read", "query": f"v={tags[guest.id]}"},
                {"id": "s-other", "state": "read", "query": f"v={tags[other.id]}"},
                {"id": "s-host", "state": "publish", "query": ""}]})
        return fake.api(req)
    fake.real.client = httpx.Client(base_url=base.base_url, transport=httpx.MockTransport(api))
    gate = lambda url: client.get("/internal/live-gate", headers={  # noqa: E731
        "X-Forwarded-Uri": url.removeprefix("https://live.example.org"), "X-Forwarded-Method": "POST"}).status_code
    assert gate(urls[guest.id]) == 200

    assert client.post(f"/recitals/{rid}/bans", headers=host.h, json={"user_id": str(guest.id)}).status_code == 201
    kicks = [c[1] for c in fake.calls if "webrtcsessions/kick" in c[1]]
    assert kicks == ["/v3/webrtcsessions/kick/s-guest"]
    assert ("GET", f"/v3/paths/get/{stage}") in fake.calls  # their own camera is cut too
    assert gate(urls[guest.id]) == 403 and gate(urls[other.id]) == 200
    # the tag cannot be taken off the link
    assert gate(urls[guest.id].replace(f".{tags[guest.id]}.", ".")) == 403
    assert client.get(f"/recitals/{rid}", headers=guest.h).status_code == 404
    assert join(client, guest, rid).status_code == 404

    assert client.delete(f"/recitals/{rid}/bans/{guest.id}", headers=host.h).status_code == 204
    assert join(client, guest, rid).json()["my_seat"] == "seated"
    assert gate(client.post(f"/recitals/{rid}/playback", headers=guest.h).json()["webrtc_url"]) == 200


def test_viewing_links_name_nobody_and_old_ones_still_work():
    path = "live/" + "a" * 24
    old = stream_mod.read_token(path, 4_000_000_000)
    assert stream_mod.check_read_token(path, old) and stream_mod.token_viewer(old) == ""
    tag = stream_mod.viewer_tag("live", "user")
    tok = stream_mod.read_token(path, 4_000_000_000, tag)
    assert stream_mod.check_read_token(path, tok) and stream_mod.token_viewer(tok) == tag
    assert not stream_mod.check_read_token(path, tok.replace(tag, "0" * 16))


def test_an_admin_takes_out_a_moderator_but_never_the_host(client):
    admin, host, mod = make_user(Role.PLATFORM_ADMIN), member(client, "Hôte fictif"), member(client, "Modo")
    rid = recital(client, host)["id"]
    join(client, mod, rid)
    client.post(f"/recitals/{rid}/moderators", headers=host.h, json={"user_id": str(mod.id)})
    assert client.post(f"/recitals/{rid}/bans", headers=admin.h, json={"user_id": str(host.id)}).status_code == 409
    assert client.post(f"/recitals/{rid}/bans", headers=admin.h, json={"user_id": str(mod.id)}).status_code == 201
    assert client.get(f"/recitals/{rid}", headers=mod.h).status_code == 404
