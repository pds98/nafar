"""Regression tests for the independent QC review findings."""

import uuid

from sqlalchemy import text

from app.db import engine
from app.models import Role, ScopeType
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw


def _otp(client, w, phone):
    return client.post("/assisted/otp", headers=w.staff.h,
                       json={"phone": phone, "event_venue_id": w.event_venue_id}).json()["simulated_code"]


def test_assisted_reservation_takes_number_back_from_unverified_squatter(client):
    w = build_world(client)
    phone = "+221770000123"
    r = client.post("/auth/register", json={"full_name": "Squatteur", "phone": phone, "password": "password123"})
    assert r.status_code == 201
    squat = client.post("/auth/login", json={"identifier": phone, "password": "password123"}).json()["access_token"]
    code = _otp(client, w, phone)
    r = client.post(f"/events/{w.event_id}/assisted-applications", headers=w.staff.h, json={
        "mode": "physical", "event_venue_id": w.event_venue_id, "party_size": 3,
        "phone": phone, "full_name": "Vraie Personne", "otp_code": code})
    assert r.status_code == 201
    # the squatter's session and password are gone: they can't see or confirm the reservation
    assert client.get("/me/applications", headers={"Authorization": f"Bearer {squat}"}).status_code == 401
    assert client.post("/auth/login", json={"identifier": phone, "password": "password123"}).status_code == 401


def test_otp_requires_scope_and_is_rate_limited(client):
    w = build_world(client)
    other_staff = make_user(Role.EVENT_STAFF, ScopeType.VENUE, str(uuid.uuid4()))
    r = client.post("/assisted/otp", headers=other_staff.h, json={"phone": "+221770000999",
                                                                   "event_venue_id": w.event_venue_id})
    assert r.status_code == 403
    codes = [client.post("/assisted/otp", headers=w.staff.h, json={"phone": "+221770000999",
             "event_venue_id": w.event_venue_id}).status_code for _ in range(6)]
    assert codes[:5] == [201] * 5 and codes[5] == 429


def test_wrong_otp_attempts_are_counted(client):
    w = build_world(client)
    phone = "+221770000555"
    code = _otp(client, w, phone)
    body = {"mode": "physical", "event_venue_id": w.event_venue_id, "phone": phone, "full_name": "Personne Fictive"}
    wrong = "000000" if code != "000000" else "111111"
    for _ in range(5):
        r = client.post(f"/events/{w.event_id}/assisted-applications", headers=w.staff.h, json={**body, "otp_code": wrong})
        assert r.status_code == 422
    r = client.post(f"/events/{w.event_id}/assisted-applications", headers=w.staff.h, json={**body, "otp_code": code})
    assert r.status_code == 422  # locked after 5 failures


def test_draw_requires_second_person_and_announced_entropy(client):
    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h,
                    json={"entropy_source": "Tirage public fictif du 1er mars 2027"})
    run_id = r.json()["run_id"]
    client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer.h, json={"public_entropy": "42"})
    assert r.json()["detail"]["code"] == "four_eyes_required"
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={})
    assert r.json()["detail"]["code"] == "entropy_required"
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "42"})
    run = r.json()
    assert r.status_code == 200 and run["entries_digest"] and run["committed_by_differs_from_drawer"]


def test_cancelled_event_cannot_be_revived_by_pending_postpone(client):
    w = build_world(client)
    r = client.post(f"/events/{w.event_id}/cancel", headers=w.organizer.h, json={"reason": "Raison de sécurité"})
    assert r.status_code == 202
    r2 = client.post(f"/events/{w.event_id}/postpone", headers=w.organizer.h,
                     json={"reason": "Report fictif", "new_starts_at": "2027-05-01T20:00:00Z"})
    assert r2.status_code == 409 and r2.json()["detail"]["code"] == "action_pending"


def test_postpone_keeps_lifecycle_moving(client):
    w = build_world(client)
    a = client.post(f"/events/{w.event_id}/postpone", headers=w.organizer.h,
                    json={"reason": "Report fictif", "new_starts_at": "2027-05-01T20:00:00Z"}).json()
    assert client.post(f"/sensitive-actions/{a['id']}/approve", headers=w.organizer2.h).status_code == 200
    ev = client.get(f"/events/{w.event_id}").json()
    assert ev["status"] == "registration_open" and ev["starts_at"].startswith("2027-05-01")
    apply(client, w, make_user(Role.LISTENER))
    commit_close_draw(client, w)


def test_exit_recorded_after_revocation_and_no_decline_while_inside(client):
    w = build_world(client, capacity=2)
    a = make_user(Role.LISTENER)
    apply(client, w, a, party_size=1)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    client.post(f"/applications/{app_id}/confirm", headers=a.h)
    qr = client.get("/me/tickets", headers=a.h).json()[0]["qr_payload"]

    def scan(direction):
        return client.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h, json={
            "scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": direction, "device_id": "g"}).json()["result"]

    assert scan("in") == "accepted"
    r = client.post(f"/applications/{app_id}/decline", headers=a.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "holder_inside"
    # event cancelled while the person is inside: exit must still be counted
    act = client.post(f"/events/{w.event_id}/cancel", headers=w.organizer.h, json={"reason": "Urgence fictive"}).json()
    client.post(f"/sensitive-actions/{act['id']}/approve", headers=w.organizer2.h)
    assert scan("in") == "rejected_revoked"
    assert scan("out") == "accepted"
    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["checked_in_present"] == 0


def test_admin_cannot_self_assign_and_duplicates_are_409(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    r = client.post("/admin/roles", headers=admin.h, json={"user_id": str(admin.id), "role": "organizer"})
    assert r.status_code == 403
    u = make_user(Role.LISTENER)
    body = {"user_id": str(u.id), "role": "organizer"}
    assert client.post("/admin/roles", headers=admin.h, json=body).status_code == 201
    assert client.post("/admin/roles", headers=admin.h, json=body).status_code == 409


def test_staff_can_report_estimate(client):
    w = build_world(client)
    r = client.put(f"/event-venues/{w.event_venue_id}/estimated-attendance", headers=w.staff.h,
                   json={"estimated_attendance": 5})
    assert r.status_code == 200 and r.json()["estimated_attendance"] == 5


def test_pending_venues_are_not_public(client):
    w = build_world(client)
    client.post("/venues", headers=w.venue_manager.h, json={"name": "Lieu en attente", "kind": "other",
                                                             "city": "Dakar", "region": "Dakar", "max_capacity": 10})
    assert client.get("/venues?status=pending").status_code == 401
    assert len(client.get("/venues?status=pending", headers=w.coordinator.h).json()) == 1
    assert client.get("/venues?status=pending", headers=make_user(Role.LISTENER).h).json() == []


def test_scan_id_from_other_venue_is_not_replayed(client):
    w = build_world(client)
    sid = str(uuid.uuid4())
    client.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h,
                json={"scan_id": sid, "qr_payload": "bogus", "direction": "in", "device_id": "g"})
    w2 = build_world(client)
    r = client.post(f"/event-venues/{w2.event_venue_id}/scans", headers=w2.staff.h,
                    json={"scan_id": sid, "qr_payload": "bogus", "direction": "in", "device_id": "g"})
    assert r.status_code == 409


def test_audit_log_cannot_be_truncated(client):
    build_world(client)
    try:
        with engine.begin() as conn:
            conn.execute(text("TRUNCATE audit_log"))
        raise AssertionError("truncate should fail")
    except Exception as e:  # noqa: BLE001
        assert "append-only" in str(e)
