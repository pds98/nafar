import uuid

import pytest

from app.api.gatherings import Formula, allocate, split
from app.errors import DomainError
from tests.conftest import make_user
from tests.test_connect import member


@pytest.mark.parametrize("unit,total,n", [("juz", 30, 4), ("juz", 30, 5), ("hizb", 60, 6), ("verse", 6236, 7)])
def test_partition(unit, total, n):
    ids = [uuid.uuid4() for _ in range(n)]
    plan = Formula(label="Coran", people=ids, unit=unit, total=total)
    task, = allocate([plan], {str(u): "M" for u in ids})
    cursor = 1
    for u in map(str, ids):
        assert task["starts"][u] == cursor
        cursor += task["shares"][u]
    assert cursor == total + 1
    sizes = list(task["shares"].values())
    assert max(sizes) - min(sizes) <= 1
    with pytest.raises(DomainError):
        allocate([plan.model_copy(update={"first": 2})], {str(u): "M" for u in ids})


def test_reading_private(client):
    host, reader = member(client, "Host test"), member(client, "Reader test")
    cid = client.post("/dhikr", headers=host.h, json={"name": "Lecture"}).json()["id"]
    path = "/dhikr/" + cid
    assert client.post(path, headers=reader.h, json={"action": "join"}).status_code == 200
    plan = {"unit": "verse", "label": "Coran", "first": 8, "total": 5, "people": [str(host.id), str(reader.id)]}
    assert client.post(path, headers=host.h, json={"action": "launch", "formulas": [plan]}).status_code == 200
    item = client.get(path, headers=reader.h).json()["tasks"][0]
    assert item["starts"] == {str(reader.id): 11}
    assert item["shares"] == {str(reader.id): 2}
    assert client.post(path, headers=reader.h, json={"action": "done"}).status_code == 409
    assert client.post(path, headers=reader.h, json={"action": "count", "count": 2}).status_code == 200
    assert client.post(path, headers=reader.h, json={"action": "done"}).status_code == 200


def test_separate_dhikr_shares():
    ids = [uuid.uuid4() for _ in range(5)]
    tasks = allocate([
        Formula(label="Basmala", total=100, people=ids),
        Formula(label="Astaghfirullah", total=100, people=ids[1:]),
        Formula(label="Autre", total=100, people=ids[::2]),
    ], {str(u): "M" for u in ids})
    assert list(tasks[0]["shares"].values()) == [20] * 5
    assert list(tasks[1]["shares"].values()) == [25] * 4
    assert list(tasks[2]["shares"].values()) == [33, 33, 34]
    assert str(ids[1]) not in tasks[2]["shares"]


def test_every_dhikr_divided_by_the_people():
    two, four = ["a", "b"], ["a", "b", "c", "d"]

    def item(label, total, **k):
        return {"label": label, "total": total, "n": None, "people": None, **k}

    # 2 dhikrs of 100 for 2 people: 50 of each, each
    assert [t["shares"] for t in split([item("Bismillah", 100), item("La ilaha", 100)], two)] == [
        {"a": 50, "b": 50}] * 2
    # 1000 for 4 people
    assert split([item("La ilaha", 1000)], four)[0]["shares"] == dict.fromkeys(four, 250)
    # 5 then 6 dhikrs of 200
    for n in (5, 6):
        assert [t["shares"] for t in split([item(str(i), 200) for i in range(n)], four)] == [
            dict.fromkeys(four, 50)] * n
    # remainders: exact, and not always for the same person
    odd = split([item("A", 100), item("B", 100), item("C", 100)], ["a", "b", "c"])
    assert all(sum(t["shares"].values()) == 100 for t in odd)
    assert [max(t["shares"], key=t["shares"].get) for t in odd] == ["a", "b", "c"]
    # only 2 of the 4: those who have the least so far; or exactly the ones chosen; never a share of zero
    some = split([item("A", 100, people=["a", "b"]), item("B", 100, n=2), item("C", 3)], four)
    assert [t["shares"] for t in some] == [{"a": 50, "b": 50}, {"c": 50, "d": 50}, {"a": 1, "b": 1, "c": 1}]


def test_plan_first_then_join_without_a_community_profile(client):
    host, awa, baba = make_user(), make_user(), make_user()
    made = client.post("/dhikr", headers=host.h, json={
        "name": "Jeudi", "size": 2, "plan": [{"label": "Bismillah", "total": 100}, {"label": "La ilaha", "total": 100}]})
    assert made.status_code == 200, made.text
    path = "/dhikr/" + made.json()["id"]
    # shared out before anyone joins, with a place kept for the second person
    assert [t["shares"] for t in made.json()["split"]] == [{str(host.id): 50, "?2": 50}] * 2

    def send(u, action, **data):
        return client.post(path, headers=u.h, json={"action": action, **data})

    seen = send(awa, "join").json()
    assert [t["shares"] for t in seen["split"]] == [{str(host.id): 50, str(awa.id): 50}] * 2
    assert seen["members"][str(awa.id)]
    steps = [x["params"]["step"] for x in client.get("/notifications", headers=host.h).json()["items"]]
    assert steps == ["full"]
    # one more than expected: the shares follow
    assert sorted(send(baba, "join").json()["split"][0]["shares"].values()) == [33, 33, 34]
    assert send(awa, "plan", plan=[{"label": "X", "total": 5}]).status_code == 403
    assert send(host, "plan", plan=[{"label": "X", "total": 5, "people": [str(uuid.uuid4())]}]).status_code == 409
    changed = send(host, "plan", size=3, plan=[{"label": "La ilaha", "total": 90},
                                               {"label": "Salat", "total": 10, "people": [str(awa.id)]}])
    assert changed.json()["split"][1]["shares"] == {str(awa.id): 10}

    assert send(host, "launch").json()["phase"] == "active"
    mine = client.get(path, headers=awa.h).json()
    assert [t["shares"] for t in mine["tasks"]] == [{str(awa.id): 30}, {str(awa.id): 10}]
    assert mine["split"][0]["shares"] == dict.fromkeys(map(str, (host.id, awa.id, baba.id)), 30)
    send(awa, "count", index=1, count=4)
    assert client.get(path, headers=baba.h).json()["said"] == 4
    assert send(host, "plan", plan=[{"label": "X", "total": 5}]).status_code == 409
    row = client.get("/dhikr", headers=awa.h).json()[0]
    assert (row["mine"], row["counted"], row["members"]) == (40, 4, 3)
    assert client.get("/search/people?q=test", headers=awa.h).status_code == 200


def test_two_people_never_reveal_the_other_count(client):
    host, awa = make_user(), make_user()
    path = "/dhikr/" + client.post("/dhikr", headers=host.h, json={
        "name": "Duo", "plan": [{"label": "A", "total": 10}]}).json()["id"]
    client.post(path, headers=awa.h, json={"action": "join"})
    client.post(path, headers=host.h, json={"action": "launch"})
    assert "said" not in client.get(path, headers=awa.h).json()
    assert client.get(path, headers=host.h).json()["said"] == 0


def test_the_invitation_shows_what_the_newcomer_would_say(client):
    host, awa, baba = make_user(), make_user(), make_user()
    path = "/dhikr/" + client.post("/dhikr", headers=host.h, json={"name": "Jeudi", "size": 4, "plan": [
        {"label": "A", "total": 1000}, {"label": "B", "total": 9, "people": [str(host.id)]}]}).json()["id"]
    door = client.get(path + "/door", headers=awa.h).json()
    assert (door["size"], door["share"]) == (4, [{"label": "A", "total": 1000, "people": 4, "mine": 250}])
    assert "members" not in door
    client.post(path, headers=host.h, json={"action": "plan", "size": 1, "plan": [{"label": "A", "total": 100}]})
    client.post(path, headers=awa.h, json={"action": "join"})
    door = client.get(path + "/door", headers=baba.h).json()  # one more than expected: still welcome
    assert door["size"] == 3 and door["share"][0]["people"] == 3


def test_a_phone_account_is_asked_for_a_first_name_once(client):
    host, nameless = make_user(name="Pape Diop"), make_user(name="+221 77 000 00 00")
    path = "/dhikr/" + client.post("/dhikr", headers=host.h, json={"name": "Jeudi"}).json()["id"]
    assert client.get(path + "/door", headers=nameless.h).status_code == 200
    refused = client.post(path, headers=nameless.h, json={"action": "join"})
    assert refused.status_code == 409 and "name_needed" in refused.text
    joined = client.post(path, headers=nameless.h, json={"action": "join", "my_name": " Awa "})
    assert joined.json()["members"][str(nameless.id)] == "Awa"
    assert client.post("/dhikr", headers=nameless.h, json={"name": "Autre"}).status_code == 200
