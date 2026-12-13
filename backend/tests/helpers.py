"""Builds a ready-to-use event: approved venue, approved capacity, open registration."""

import uuid
from dataclasses import dataclass

from app.models import Role, ScopeType
from tests.conftest import Actor, make_user


@dataclass
class World:
    organizer: Actor
    organizer2: Actor
    venue_manager: Actor
    coordinator: Actor
    staff: Actor
    event_id: str
    event_venue_id: str
    venue_id: str


def ready_venue(client, manager: Actor, venue_id: str) -> None:
    """The venue manager ticks every readiness checklist item (required before approval)."""
    for item in client.get(f"/venues/{venue_id}/checklist", headers=manager.h).json():
        r = client.put(f"/venues/{venue_id}/checklist/{item['item']}", headers=manager.h, json={"done": True})
        assert r.status_code == 200, r.text


def build_world(client, capacity=10, quotas=None, max_party_size=6, confirmation_window_hours=48) -> World:
    quotas = quotas or {"general": capacity}
    organizer = make_user(Role.ORGANIZER)
    organizer2 = make_user(Role.ORGANIZER)
    vm = make_user(Role.VENUE_MANAGER, ScopeType.REGION, "Dakar")
    coord = make_user(Role.REGIONAL_COORD, ScopeType.REGION, "Dakar")

    r = client.post("/venues", headers=vm.h, json={
        "name": "Centre communautaire fictif de Pikine", "kind": "community_center", "city": "Pikine",
        "region": "Dakar", "latitude": 14.75, "longitude": -17.39, "max_capacity": max(capacity, 1) * 2})
    assert r.status_code == 201, r.text
    venue_id = r.json()["id"]
    ready_venue(client, vm, venue_id)
    assert client.post(f"/venues/{venue_id}/approve", headers=coord.h).status_code == 200

    r = client.post("/events", headers=organizer.h, json={
        "title": "Soirée de récitation (démo)", "starts_at": "2027-03-01T20:00:00Z",
        "max_party_size": max_party_size, "confirmation_window_hours": confirmation_window_hours})
    assert r.status_code == 201, r.text
    event_id = r.json()["id"]

    cats = [{"code": c, "name": c.title(), "quota_seats": q, "priority": i} for i, (c, q) in enumerate(quotas.items())]
    r = client.post(f"/events/{event_id}/venues", headers=organizer.h,
                    json={"venue_id": venue_id, "approved_capacity": capacity, "categories": cats})
    assert r.status_code == 201, r.text
    ev_id = r.json()["venues"][0]["event_venue_id"]
    assert client.post(f"/event-venues/{ev_id}/approve-capacity", headers=vm.h).status_code == 200
    assert client.post(f"/events/{event_id}/open-registration", headers=organizer.h).status_code == 200
    staff = make_user(Role.EVENT_STAFF, ScopeType.VENUE, venue_id)
    return World(organizer, organizer2, vm, coord, staff, event_id, ev_id, venue_id)


def apply(client, w: World, actor: Actor, party_size=1, category="general", key=None):
    headers = dict(actor.h)
    if key:
        headers["Idempotency-Key"] = key
    return client.post(f"/events/{w.event_id}/applications", headers=headers, json={
        "mode": "physical", "event_venue_id": w.event_venue_id, "category_code": category, "party_size": party_size})


def commit_close_draw(client, w: World, entropy="demo-entropy"):
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    assert r.status_code == 201, r.text
    run_id = r.json()["run_id"]
    r = client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    assert r.status_code == 200, r.text
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": entropy})
    assert r.status_code == 200, r.text
    return r.json()


def new_key() -> str:
    return uuid.uuid4().hex
