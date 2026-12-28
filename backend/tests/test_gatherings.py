import uuid

from app.api.gatherings import Formula, allocate
from tests.test_connect import member
from tests.test_recitals import join, recital


def test_exact_remainders():
    ids = [uuid.uuid4() for _ in range(5)]
    tasks = allocate([Formula(label="A", total=1000, people=ids[:3]),
                      Formula(label="B", total=1000, people=ids[1:]),
                      Formula(label="C", total=1001, people=ids)], {str(x): "X" for x in ids})
    for t, n in zip(tasks, [3, 4, 5]):
        shares = list(t["shares"].values())
        assert len(shares) == n and sum(shares) == t["total"] and max(shares) - min(shares) <= 1


def test_circle_progress_private_and_voice(client):
    host, a, other = (member(client, n) for n in ("Host test", "Member test", "Other test"))
    circle = client.post("/dhikr", json={"name": "Test"}, headers=host.h).json()
    path = "/dhikr/" + circle["id"]
    assert client.get(path, headers=other.h).status_code == 404

    def send(u, action, **data):
        return client.post(path, headers=u.h, json={"action": action, **data})

    assert send(a, "join").status_code == 200
    assert client.get("/dhikr", headers=a.h).json()[0]["id"] == circle["id"]
    assert send(a, "launch").status_code == 403
    assert send(host, "launch", formulas=[
        {"label": "A", "total": 1, "people": [str(host.id)]},
        {"label": "B", "total": 2, "people": [str(a.id)]}]).status_code == 200
    assert send(other, "join").status_code == 409
    assert send(a, "count", index=0, count=1).status_code == 409
    assert send(a, "done").status_code == 409
    assert send(a, "count", index=1, count=3).status_code == 409
    assert send(a, "count", index=1, count=2).status_code == 200
    t = send(a, "count", index=1, count=1).json()["tasks"][0]
    assert t["counts"] == {str(a.id): 2} and t["index"] == 1
    assert send(a, "done").status_code == 200
    assert send(a, "done").status_code == 200  # retried confirmation

    def alerts(u):  # confirmations; a member only hears about their own share ("step")
        items = client.get("/notifications", headers=u.h).json()["items"]
        return [x["params"] for x in items if x["params"].get("dhikr_id") == circle["id"] and "step" not in x["params"]]

    assert alerts(host) == [{"dhikr_id": circle["id"], "title": "Test", "member": "Member test", "complete": False}]
    assert not alerts(other) and not alerts(a)
    assert send(host, "close").status_code == 409
    send(host, "count", count=1)
    send(host, "done")
    assert len(alerts(host)) == 1
    assert send(host, "close", message="Merci").json()["phase"] == "closed"
    path += "/voice"
    assert client.put(path, headers=a.h, content=bytes(4000)).status_code == 403
    assert client.put(path, headers=host.h, content=bytes(4000)).status_code == 200
    assert client.get(path, headers=other.h).status_code == 404
    assert client.get(path, headers=a.h).content.startswith(b"RIFF")


def test_contest_without_ending_live(client):
    host, a, b, voter = (member(client, name + " test") for name in ("Host", "Ali", "Baba", "Viewer"))
    rid = recital(client, host, capacity=8)["id"]
    base = "/recitals/" + rid
    for person in (a, b, voter):
        assert join(client, person, rid).status_code == 200
    assert client.post(base + "/start", headers=host.h).status_code == 200

    def send(u, action, **data):
        return client.post(base + "/contest", headers=u.h, json={"action": action, **data})

    assert send(host, "invite", ids=[str(a.id), str(b.id)]).status_code == 200
    assert send(host, "start").status_code == 409
    for person in (a, b):
        assert client.post(base + "/speak/accept", headers=person.h).status_code == 200
    assert send(host, "start").status_code == 200
    assert send(voter, "finish").status_code == 403
    assert send(host, "finish").status_code == 200
    assert send(voter, "vote", candidate=str(a.id)).status_code == 409
    assert send(host, "open").status_code == 200
    assert send(a, "vote", candidate=str(a.id)).status_code == 403
    assert send(voter, "vote", candidate=str(a.id), score=4, comment="Bravo").status_code == 200
    assert send(voter, "vote", candidate=str(b.id)).status_code == 409
    assert "totals" not in client.get(base + "/contest", headers=voter.h).json()
    assert send(host, "close").status_code == 200
    seen = client.get(base + "/contest", headers=host.h).json()
    assert seen["totals"][str(a.id)] == {"votes": 1, "average": 4}
    assert seen["comments"][0]["text"] == "Bravo"
    assert send(host, "winner", candidate=str(b.id)).status_code == 200
    assert client.get(base + "/contest", headers=voter.h).json()["winner"] == str(b.id)
    assert client.get(base, headers=host.h).json()["status"] == "live"


def test_invite_by_name_then_tell_everyone(client):
    host, a, b, other = (member(client, n) for n in ("Host test", "Awa test", "Baba test", "Other test"))
    cid = client.post("/dhikr", json={"name": "Jeudi"}, headers=host.h).json()["id"]
    path = "/dhikr/" + cid

    def send(u, action, **data):
        return client.post(path, headers=u.h, json={"action": action, **data})

    def bell(u):
        items = client.get("/notifications", headers=u.h).json()["items"]
        return [x["params"].get("step") or x["params"].get("invitation") for x in reversed(items)
                if x["params"].get("dhikr_id") == cid]

    ids = [str(a.id), str(b.id), str(host.id)]
    assert send(host, "invite", ids=ids).json()["invited"] == {str(a.id): "Awa test", str(b.id): "Baba test"}
    assert send(host, "invite", ids=ids).status_code == 200  # not told twice
    assert bell(a) == bell(b) == ["dhikr"] and bell(host) == bell(other) == []
    # the invitation opens a door that shows no member and no share
    assert client.get(path + "/door", headers=a.h).json() == {"name": "Jeudi", "host": "Host test", "phase": "waiting"}
    assert client.get(path, headers=a.h).status_code == 404
    joined = send(a, "join").json()
    assert "invited" not in joined
    assert client.get(path, headers=host.h).json()["invited"] == {str(b.id): "Baba test"}
    assert send(a, "invite", ids=[str(other.id)]).status_code == 403

    send(b, "join")
    assert send(host, "launch", formulas=[{"label": "A", "total": 100, "people": [str(a.id), str(host.id)]}]
                ).status_code == 200
    assert bell(a) == ["dhikr", "launched"] and bell(b) == ["dhikr"] and bell(host) == []
    assert send(host, "invite", ids=[str(other.id)]).status_code == 409


def test_counted_elsewhere_and_close_without_waiting(client):
    host, a, b = (member(client, n) for n in ("Host test", "Awa test", "Baba test"))
    path = "/dhikr/" + client.post("/dhikr", json={"name": "Jeudi"}, headers=host.h).json()["id"]

    def send(u, action, **data):
        return client.post(path, headers=u.h, json={"action": action, **data})

    for u in (a, b):
        send(u, "join")
    assert send(a, "done", anyway=True).status_code == 409  # nothing shared yet
    send(host, "launch", formulas=[{"label": "A", "total": 100, "people": [str(a.id), str(b.id)]}])
    assert send(host, "done", anyway=True).status_code == 409  # no share
    assert send(a, "done").status_code == 409
    done = send(a, "done", anyway=True).json()
    assert done["tasks"][0]["counts"] == {str(a.id): 50} and done["done"] == [str(a.id)]
    seen = client.get(path, headers=host.h).json()
    assert seen["tasks"][0]["counts"] == {str(a.id): 50} and seen["done"] == [str(a.id)]
    assert send(host, "close", message="Merci").status_code == 409
    assert send(a, "close", anyway=True).status_code == 403
    assert send(host, "close", message="Merci", anyway=True).json()["phase"] == "closed"
    assert client.put(path + "/voice", headers=host.h, content=bytes(4000)).status_code == 200
    steps = [x["params"].get("step") for x in client.get("/notifications", headers=b.h).json()["items"]]
    assert sorted(steps) == ["closed", "launched", "voice"]


def test_contest_invites_by_name_before_the_live(client):
    host, a, b, c, voter = (member(client, name + " test") for name in ("Hosta", "Alia", "Babou", "Cire", "Vie"))
    rid = recital(client, host, capacity=8, audience="invite")["id"]
    base = "/recitals/" + rid

    def send(u, action, **data):
        return client.post(base + "/contest", headers=u.h, json={"action": action, **data})

    def state(u):
        return client.get(base + "/contest", headers=u.h).json()

    # nobody has a place yet, and the live has not started
    assert send(host, "invite", ids=[str(a.id)]).json()["detail"]["code"] == "contest_needs_two"
    assert send(host, "invite", ids=[str(a.id), str(host.id)]).status_code == 409
    assert send(host, "invite", ids=[str(a.id), str(b.id)]).status_code == 200
    note = client.get("/notifications", headers=a.h).json()["items"][0]["params"]
    assert note["invitation"] == "contest" and note["recital_id"] == rid
    assert client.get("/recitals/invitations", headers=a.h).json()[0]["kind"] == "contest"
    assert client.get(base, headers=a.h).json()["contest_invite"] is True
    assert state(a)["phase"] == "inviting" and state(a)["eligible"] is False
    assert client.get(base + "/contest", headers=voter.h).status_code == 404

    # one declines: someone else is added, then they are invited again
    assert client.delete(base + "/speak", headers=b.h).status_code == 204
    assert send(host, "invite", ids=[str(c.id)]).status_code == 200
    assert send(host, "invite", ids=[str(b.id)]).status_code == 200
    child = {"for_minor": True, "consent": {"accepted": True, "text_version": "x"}}
    assert client.post(base + "/speak/accept", headers=a.h, json=child).status_code in (409, 422)
    for person in (a, b):
        assert client.post(base + "/speak/accept", headers=person.h).status_code == 200
    assert send(host, "start").json()["detail"]["code"] == "not_live"
    assert client.post(base + "/start", headers=host.h).status_code == 200
    assert send(host, "start").status_code == 200
    assert set(state(host)["members"]) == {str(a.id), str(b.id)}  # who did not answer is left out

    def muted():
        return {x["user_id"]: x["muted"] for x in client.get(base + "/speakers", headers=host.h).json()}

    # one voice at a time
    assert send(a, "turn", candidate=str(a.id)).status_code == 403
    assert send(host, "turn", candidate=str(c.id)).json()["detail"]["code"] == "contest_not_on_stage"
    assert send(host, "turn", candidate=str(a.id)).status_code == 200
    assert state(b)["turn"] == str(a.id) and muted() == {str(a.id): False, str(b.id): True}
    assert send(host, "turn", candidate=str(b.id)).status_code == 200
    assert muted() == {str(a.id): True, str(b.id): False} and state(host)["passed"] == [str(a.id), str(b.id)]
    assert send(host, "finish").status_code == 200
    assert state(host)["turn"] is None and muted() == {str(a.id): False, str(b.id): False}

    # who left the stage of a private live can come back in to follow the end
    assert client.delete(base + "/speak", headers=a.h).status_code == 204
    assert join(client, a, rid).status_code == 200
    assert send(host, "open").status_code == 200
    assert send(a, "vote", candidate=str(b.id)).status_code == 403


def test_at_most_eight_contestants(client):
    host, *people = (member(client, f"Person {i} test") for i in range(10))
    rid = recital(client, host, capacity=8)["id"]

    def invite(ids):
        return client.post(f"/recitals/{rid}/contest", headers=host.h, json={"action": "invite", "ids": ids})

    ids = [str(x.id) for x in people]
    assert invite(ids[:8]).status_code == 200
    assert invite(ids[8:]).json()["detail"]["code"] == "contest_full"
