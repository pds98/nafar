import pytest
from sqlalchemy import text

from app.db import engine
from app.models import Role, ScopeType
from app.rbac import ROLE_PERMISSIONS, P
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key


def test_every_role_has_baseline_and_admin_cannot_scan():
    assert len(Role) == 15
    for r in Role:
        assert P.EVENT_READ in ROLE_PERMISSIONS[r]
    assert P.TICKET_SCAN not in ROLE_PERMISSIONS[Role.PLATFORM_ADMIN]
    assert P.CAPACITY_APPROVE not in ROLE_PERMISSIONS[Role.ORGANIZER]  # venue team approves capacity
    assert P.SUBMISSION_EVALUATE in ROLE_PERMISSIONS[Role.JUROR]


def test_listener_cannot_create_event(client):
    listener = make_user(Role.LISTENER)
    r = client.post("/events", headers=listener.h, json={"title": "x" * 5, "starts_at": "2027-01-01T00:00:00Z"})
    assert r.status_code == 403


def test_guest_can_read_events_but_not_apply(client):
    w = build_world(client)
    assert client.get("/events").status_code == 200
    r = client.post(f"/events/{w.event_id}/applications", json={"mode": "remote"})
    assert r.status_code == 401


def test_staff_scoped_to_other_venue_cannot_scan(client):
    w = build_world(client)
    outsider = make_user(Role.EVENT_STAFF, ScopeType.VENUE, "00000000-0000-0000-0000-000000000000")
    r = client.post(f"/event-venues/{w.event_venue_id}/scans", headers=outsider.h, json={
        "scan_id": "11111111-1111-1111-1111-111111111111", "qr_payload": "x", "direction": "in", "device_id": "d"})
    assert r.status_code == 403


def test_venue_manager_cannot_self_approve_venue(client):
    vm = make_user(Role.VENUE_MANAGER, ScopeType.REGION, "Thiès")
    from tests.conftest import add_role
    add_role(vm, Role.REGIONAL_COORD, ScopeType.REGION, "Thiès")
    r = client.post("/venues", headers=vm.h, json={"name": "Lieu fictif", "kind": "other", "city": "Thiès",
                                                     "region": "Thiès", "max_capacity": 100})
    assert client.post(f"/venues/{r.json()['id']}/approve", headers=vm.h).status_code == 409


def test_cancel_requires_second_person_and_releases_everything(client):
    w = build_world(client, capacity=3)
    a = make_user(Role.LISTENER)
    apply(client, w, a, party_size=2)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    client.post(f"/applications/{app_id}/confirm", headers={**a.h, "Idempotency-Key": new_key()})

    r = client.post(f"/events/{w.event_id}/cancel", headers=w.organizer.h, json={"reason": "Consignes de sécurité"})
    assert r.status_code == 202
    action = r.json()["id"]
    assert client.post(f"/sensitive-actions/{action}/approve", headers=w.organizer.h).status_code == 403
    assert client.post(f"/sensitive-actions/{action}/approve", headers=w.organizer2.h).status_code == 200

    ev = client.get(f"/events/{w.event_id}").json()
    assert ev["status"] == "cancelled" and ev["venues"][0]["held_seats"] == 0
    assert all(t["status"] == "revoked" for t in client.get("/me/tickets", headers=a.h).json())
    assert client.get("/me/applications", headers=a.h).json()[0]["status"] == "cancelled"


def test_audit_log_is_append_only(client):
    build_world(client)
    with pytest.raises(Exception, match="append-only"):
        with engine.begin() as conn:
            conn.execute(text("UPDATE audit_log SET action = 'tampered'"))


def test_committee_roles_cannot_be_assigned_by_admin_alone(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    target = make_user(Role.LISTENER)
    r = client.post("/admin/roles", headers=admin.h, json={"user_id": str(target.id), "role": "juror"})
    assert r.status_code == 409


def test_assisted_registration_with_otp(client):
    w = build_world(client)
    r = client.post("/assisted/otp", headers=w.staff.h, json={"phone": "+221700000001", "event_venue_id": w.event_venue_id})
    assert r.status_code == 201 and r.json()["simulated"] is True
    code = r.json()["simulated_code"]
    body = {"mode": "physical", "event_venue_id": w.event_venue_id, "party_size": 2,
            "phone": "+221700000001", "full_name": "Personne Fictive", "otp_code": "000000" if code != "000000" else "111111"}
    assert client.post(f"/events/{w.event_id}/assisted-applications", headers=w.staff.h, json=body).status_code == 422
    body["otp_code"] = code
    key = new_key()
    r = client.post(f"/events/{w.event_id}/assisted-applications", headers={**w.staff.h, "Idempotency-Key": key}, json=body)
    assert r.status_code == 201, r.text
    r2 = client.post(f"/events/{w.event_id}/assisted-applications", headers={**w.staff.h, "Idempotency-Key": key}, json=body)
    assert r2.json()["id"] == r.json()["id"]
    listener = make_user(Role.LISTENER)
    assert client.post("/assisted/otp", headers=listener.h, json={"phone": "+221700000002", "event_venue_id": w.event_venue_id}).status_code == 403
