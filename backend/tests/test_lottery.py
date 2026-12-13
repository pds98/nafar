import hashlib

from app.models import Role
from app.services.allocation import order_key
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw


def sha(s: str) -> str:
    return hashlib.sha256(s.encode()).hexdigest()


def test_oversubscribed_lottery_respects_capacity_and_quotas(client):
    w = build_world(client, capacity=20, quotas={"families": 8, "general": 12})
    for i in range(40):
        apply(client, w, make_user(Role.LISTENER), party_size=1 + i % 3, category="families" if i % 2 else "general")
    run = commit_close_draw(client, w)
    by_cat = {}
    for r in run["results"]:
        if r["outcome"] == "selected":
            by_cat[r["category_code"]] = by_cat.get(r["category_code"], 0) + r["party_size"]
    assert by_cat["families"] <= 8 and by_cat["general"] <= 12
    assert any(r["outcome"] == "waitlisted" for r in run["results"])
    ev = client.get(f"/events/{w.event_id}").json()["venues"][0]
    assert ev["held_seats"] == sum(by_cat.values()) <= 20
    assert client.get(f"/events/{w.event_id}").json()["status"] == "allocated"


def test_lottery_is_publicly_reproducible(client):
    w = build_world(client, capacity=6)
    for _ in range(15):
        apply(client, w, make_user(Role.LISTENER), party_size=1)
    run = commit_close_draw(client, w, entropy="loterie-publique-42")
    assert sha(run["seed"]) == run["seed_hash"]
    final_seed = sha(f"{run['seed']}:{run['public_entropy']}")
    hashes = [r["application_id_hash"] for r in run["results"]]
    assert hashes == sorted(hashes, key=lambda h: sha(f"{final_seed}:{h}"))
    selected = [r for r in run["results"] if r["outcome"] == "selected"]
    assert len(selected) == 6 and [r["rank"] for r in selected] == [1, 2, 3, 4, 5, 6]


def test_order_key_uses_hashed_id():
    import uuid

    a = uuid.uuid4()
    assert order_key("s", a) == sha(f"s:{sha(str(a))}")


def test_cannot_draw_twice_or_commit_twice(client):
    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    run = commit_close_draw(client, w)
    assert client.post(f"/allocation-runs/{run['id']}/draw", headers=w.organizer2.h, json={}).status_code == 409
    assert client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h).status_code == 409
