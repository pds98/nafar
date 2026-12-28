"""Group Quran and group prayer: join with a link and a first name, no community profile."""
import uuid
from datetime import timedelta

import pytest

from app.api.circles import _blank, remind_prayers, share_out
from app.db import SessionLocal
from app.models import User, utcnow


def owned(juz, who):
    return [i + 1 for i, j in enumerate(juz) if j["who"] == who]


@pytest.mark.parametrize("n", [1, 2, 4, 7, 30])
def test_the_30_juz_are_shared_evenly_and_in_order(n):
    people = [f"u{i}" for i in range(n)]
    juz = share_out(_blank(), people)
    sizes = [len(owned(juz, u)) for u in people]
    assert sum(sizes) == 30 and max(sizes) - min(sizes) <= 1
    assert [j["who"] for j in juz] == sorted((j["who"] for j in juz), key=people.index)


def test_a_juz_begun_never_changes_hands():
    juz = share_out(_blank(), ["a", "b"])
    juz[1]["pages"], juz[19]["done"], juz[19]["pages"] = 3, True, 20
    after = share_out(juz, ["a", "b", "c"])
    assert after[1]["who"] == "a" and after[19]["who"] == "b"
    assert [len(owned(after, u)) for u in "abc"] == [10, 10, 10]
    # nothing moved between a and b, only towards c
    assert all(x["who"] == y["who"] or y["who"] == "c" for x, y in zip(juz, after, strict=True))
    left = share_out(after, ["a", "c"])
    assert left[19]["done"] and left[19]["who"] == "b"  # read before leaving: stays read
    assert {j["who"] for i, j in enumerate(left) if i != 19} == {"a", "c"}


def test_khatm_from_the_link_to_the_end(client, make):
    host, guest, out = make(name="Pape Diop"), make(name="Awa Ndiaye"), make(name="Autre")
    c = client.post("/khatm", headers=host.h, json={"name": "Khatm du vendredi"}).json()
    path = f"/khatm/{c['id']}"
    assert {j["who"] for j in c["juz"]} == {str(host.id)}
    door = client.get(path + "/door", headers=guest.h).json()
    assert door == {"name": "Khatm du vendredi", "host": "Pape Diop", "people": 1, "done": 0, "open": True}
    assert client.get(path, headers=guest.h).status_code == 404
    v = client.post(path, headers=guest.h, json={"action": "join"}).json()  # no community profile at all
    assert owned(v["juz"], str(guest.id)) == list(range(16, 31))
    assert client.post(path, headers=guest.h, json={"action": "read", "juz": 1, "done": True}).status_code == 409
    v = client.post(path, headers=guest.h, json={"action": "give", "juz": 16, "to": str(host.id)}).json()
    assert v["juz"][15]["who"] == str(host.id)
    assert client.post(path, headers=guest.h, json={"action": "close"}).status_code == 403
    assert client.get(path, headers=out.h).status_code == 404
    for n in range(1, 31):
        who = host if n <= 16 else guest
        v = client.post(path, headers=who.h, json={"action": "read", "juz": n, "pages": 20, "done": True}).json()
    assert all(j["done"] for j in v["juz"])
    bell = client.get("/notifications", headers=host.h).text
    assert "complete" in bell and "given" in bell
    assert client.post(path, headers=host.h, json={"action": "close", "message": "Barakallah"}).json()["phase"] == "closed"
    v = client.post(path, headers=host.h, json={"action": "again"}).json()
    assert v["round"] == 2 and not any(j["done"] for j in v["juz"])
    assert client.post(path, headers=guest.h, json={"action": "leave"}).json() == {"left": True}
    assert client.get("/khatm", headers=guest.h).json() == []


def test_a_phone_number_is_never_shown_as_a_name(client, make):
    host = make(name="Pape Diop")
    cid = client.post("/khatm", headers=host.h, json={"name": "Lecture"}).json()["id"]
    phone = make(name="x")
    with SessionLocal() as db:
        db.get(User, phone.id).full_name = "+221 77 000 00 00"
        db.commit()
    r = client.post(f"/khatm/{cid}", headers=phone.h, json={"action": "join"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "name_needed"
    r = client.post(f"/khatm/{cid}", headers=phone.h, json={"action": "join", "me": "Moussa"}).json()
    assert [m["name"] for m in r["members"]] == ["Pape Diop", "Moussa"]


def test_prayer_is_its_own_thing(client, make):
    host, guest = make(name="Pape Diop"), make(name="Awa Ndiaye")
    new = {"prayer": "maghrib", "at": (utcnow() + timedelta(minutes=50)).isoformat(), "place": "Mosquée du quartier",
           "side": "men"}
    assert client.post("/prayers", headers=host.h, json=new | {"at": "2020-01-01T10:00:00Z"}).status_code == 409
    c = client.post("/prayers", headers=host.h, json=new).json()
    path = f"/prayers/{c['id']}"
    assert client.get("/khatm", headers=host.h).json() == []
    assert client.get(f"/khatm/{c['id']}/door", headers=host.h).status_code == 404
    assert client.get(path + "/door", headers=guest.h).json()["place"] == "Mosquée du quartier"
    v = client.post(path, headers=guest.h, json={"action": "join", "side": "women"}).json()
    assert [(m["name"], m["side"]) for m in v["members"]] == [("Pape Diop", "men"), ("Awa Ndiaye", "women")]
    assert client.post(path, headers=guest.h, json={"action": "imam", "to": str(guest.id)}).status_code == 403
    assert client.post(path, headers=host.h, json={"action": "imam", "to": str(uuid.uuid4())}).status_code == 409
    assert client.post(path, headers=host.h, json={"action": "imam", "to": str(host.id)}).json()["imam"] == str(host.id)
    with SessionLocal() as db:
        assert remind_prayers(db) == 0
    soon = (utcnow() + timedelta(minutes=25)).isoformat()
    client.post(path, headers=host.h, json={"action": "edit", "at": soon, "place": "Grande mosquée"})
    with SessionLocal() as db:
        from app.api.circles import Circle
        db.get(Circle, uuid.UUID(c["id"])).starts_at = utcnow() + timedelta(minutes=10)
        db.commit()
        assert remind_prayers(db) == 1 and remind_prayers(db) == 0
    bell = client.get("/notifications", headers=guest.h).text
    assert "moved" in bell and "soon" in bell
    assert client.post(path, headers=host.h, json={"action": "cancel"}).json()["phase"] == "cancelled"
    assert client.post(path, headers=make(name="Tard").h, json={"action": "join"}).status_code == 409
