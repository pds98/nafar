import uuid

from app.models import Role
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key, ready_venue


def test_full_flow_registration_to_entry(client):
    w = build_world(client, capacity=5)
    listener = make_user(Role.LISTENER)
    r = apply(client, w, listener, party_size=3, key=new_key())
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "applied"

    remote = make_user(Role.LISTENER)
    r = client.post(f"/events/{w.event_id}/applications", headers=remote.h, json={"mode": "remote"})
    assert r.status_code == 201 and r.json()["event_venue_id"] is None

    run = commit_close_draw(client, w)
    assert run["seed"] and run["results"][0]["outcome"] == "selected"

    app = client.get("/me/applications", headers=listener.h).json()[0]
    assert app["status"] == "selected" and app["confirm_deadline"]
    r = client.post(f"/applications/{app['id']}/confirm", headers={**listener.h, "Idempotency-Key": new_key()})
    assert r.status_code == 200 and r.json()["status"] == "confirmed"

    tickets = client.get("/me/tickets", headers=listener.h).json()
    assert len(tickets) == 3 and all(t["qr_payload"].startswith("NAFAR2.") for t in tickets)

    def scan(ticket, direction):
        return client.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h, json={
            "scan_id": str(uuid.uuid4()), "qr_payload": ticket["qr_payload"], "direction": direction,
            "device_id": "gate-1"}).json()["result"]

    assert scan(tickets[0], "in") == "accepted"
    assert scan(tickets[0], "in") == "rejected_already_inside"  # anti-passback
    assert scan(tickets[1], "in") == "accepted"
    assert scan(tickets[1], "out") == "accepted"
    forged = dict(tickets[2], qr_payload=tickets[2]["qr_payload"][:-4] + "abcd")
    assert scan(forged, "in") == "rejected_invalid"

    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["confirmed_seats"] == 3 and occ["checked_in_present"] == 1
    assert occ["entries"] == 2 and occ["exits"] == 1 and occ["remote_registrations"] == 1


def test_public_cannot_see_seed_before_draw(client):
    w = build_world(client)
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run = client.get(f"/allocation-runs/{r.json()['run_id']}").json()
    assert run["seed"] is None and len(run["seed_hash"]) == 64


def test_close_requires_committed_seed(client):
    w = build_world(client)
    r = client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "lottery_not_committed"


def test_capacity_cannot_exceed_venue_maximum_or_quotas(client):
    w = build_world(client, capacity=10)
    venue = client.get("/venues").json()[0]
    r = client.post(f"/events/{w.event_id}/venues", headers=w.organizer.h, json={
        "venue_id": venue["id"], "approved_capacity": 10, "categories": [{"code": "general", "name": "G", "quota_seats": 11}]})
    assert r.status_code in (409, 422)


def test_unapproved_capacity_blocks_applications(client):
    w = build_world(client)
    org = w.organizer
    r = client.post("/venues", headers=w.venue_manager.h, json={
        "name": "Salle fictive", "kind": "mosque", "city": "Thiès", "region": "Dakar", "max_capacity": 50})
    vid = r.json()["id"]
    ready_venue(client, w.venue_manager, vid)
    client.post(f"/venues/{vid}/approve", headers=w.coordinator.h)
    r = client.post(f"/events/{w.event_id}/venues", headers=org.h, json={
        "venue_id": vid, "approved_capacity": 20, "categories": [{"code": "general", "name": "G", "quota_seats": 20}]})
    ev2 = [v for v in r.json()["venues"] if v["venue"]["id"] == vid][0]["event_venue_id"]
    listener = make_user(Role.LISTENER)
    r = client.post(f"/events/{w.event_id}/applications", headers=listener.h,
                    json={"mode": "physical", "event_venue_id": ev2, "party_size": 1})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "venue_not_approved"


def test_party_size_limit_and_duplicate_application(client):
    w = build_world(client, max_party_size=4)
    listener = make_user(Role.LISTENER)
    assert apply(client, w, listener, party_size=5).status_code == 422
    assert apply(client, w, listener, party_size=2).status_code == 201
    r = apply(client, w, listener, party_size=1)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "already_applied"
