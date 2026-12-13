"""Concurrency tests against a real PostgreSQL: many threads, separate connections, one barrier."""

import json
import threading
import uuid
from concurrent.futures import ThreadPoolExecutor

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text, update
from sqlalchemy.exc import IntegrityError

from app.db import SessionLocal, engine
from app.main import app
from app.models import EventVenue, Role
from app.services import capacity
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw


def _parallel(n, fn):
    barrier = threading.Barrier(n)

    def run(i):
        barrier.wait()
        return fn(i)

    with ThreadPoolExecutor(max_workers=n) as pool:
        return list(pool.map(run, range(n)))


def test_concurrent_holds_never_exceed_capacity(client):
    w = build_world(client, capacity=10, quotas={"general": 10})
    ev_id = uuid.UUID(w.event_venue_id)
    with SessionLocal() as db:
        cat_id = db.get(EventVenue, ev_id).categories[0].id

    def take(i):
        with SessionLocal() as db:
            ok = capacity.hold_seats(db, ev_id, cat_id, 1 + i % 2)
            db.commit()
            return ok

    results = _parallel(40, take)
    with SessionLocal() as db:
        held = db.get(EventVenue, ev_id).held_seats
    assert held <= 10
    assert held == sum(1 + i % 2 for i, ok in enumerate(results) if ok)
    assert held >= 9  # nearly full: only a 2-seat request may have failed at the edge


def test_database_check_constraint_is_last_line_of_defence(client):
    w = build_world(client, capacity=5)
    with pytest.raises(IntegrityError):
        with SessionLocal() as db:
            db.execute(update(EventVenue).where(EventVenue.id == uuid.UUID(w.event_venue_id)).values(held_seats=6))
            db.commit()


def test_concurrent_duplicate_applications_create_one(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    key = uuid.uuid4().hex

    def go(i):
        return apply(TestClient(app), w, a, party_size=2, key=key if i % 2 else None)

    codes = [r.status_code for r in _parallel(12, go)]
    with engine.connect() as c:
        n = c.execute(text("SELECT count(*) FROM applications WHERE user_id = :u"), {"u": a.id}).scalar()
    assert n == 1
    assert set(codes) <= {201, 409}


def test_concurrent_confirm_same_key_issues_tickets_once(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    apply(client, w, a, party_size=4)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    key = uuid.uuid4().hex

    def go(i):
        return TestClient(app).post(f"/applications/{app_id}/confirm",
                                    headers={**a.h, "Idempotency-Key": key if i % 2 else uuid.uuid4().hex})

    assert all(r.status_code == 200 for r in _parallel(10, go))
    with engine.connect() as c:
        n = c.execute(text("SELECT count(*) FROM tickets t JOIN applications a ON a.id = t.application_id "
                           "WHERE a.user_id = :u"), {"u": a.id}).scalar()
    assert n == 4


def test_two_gates_scanning_same_ticket_admit_once(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    apply(client, w, a)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    client.post(f"/applications/{app_id}/confirm", headers=a.h)
    qr = client.get("/me/tickets", headers=a.h).json()[0]["qr_payload"]

    def go(i):
        return TestClient(app).post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h, json={
            "scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": "in", "device_id": f"gate-{i}"}).json()

    results = [r["result"] for r in _parallel(8, go)]
    assert results.count("accepted") == 1
    assert results.count("rejected_already_inside") == 7


def test_offline_batch_resync_is_idempotent(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    apply(client, w, a, party_size=2)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    client.post(f"/applications/{app_id}/confirm", headers=a.h)
    qrs = [t["qr_payload"] for t in client.get("/me/tickets", headers=a.h).json()]
    scans = [{"scan_id": str(uuid.uuid4()), "qr_payload": q, "direction": "in", "device_id": "offline-1",
              "scanned_at": f"2027-03-01T19:0{i}:00Z"} for i, q in enumerate(qrs)]
    body = {"event_venue_id": w.event_venue_id, "scans": scans}

    def go(i):
        return TestClient(app).post("/scans/batch", headers=w.staff.h, json=body).json()

    _parallel(4, go)
    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["checked_in_present"] == 2 and occ["entries"] == 2
    manifest = client.get(f"/event-venues/{w.event_venue_id}/offline-manifest", headers=w.staff.h).json()
    assert len(json.loads(manifest["payload"])["valid_tickets"]) == 2


def test_concurrent_declines_and_expiry_keep_counts_consistent(client):
    w = build_world(client, capacity=5)
    actors = [make_user(Role.LISTENER) for _ in range(15)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    apps = {a.id: client.get("/me/applications", headers=a.h).json()[0] for a in actors}
    selected = [a for a in actors if apps[a.id]["status"] == "selected"]
    org = w.organizer

    def go(i):
        c = TestClient(app)
        if i < len(selected):
            a = selected[i]
            return c.post(f"/applications/{apps[a.id]['id']}/decline", headers=a.h).status_code
        return c.post("/admin/jobs/release-expired", headers=org.h).status_code

    assert all(code == 200 for code in _parallel(len(selected) + 3, go))
    with engine.connect() as c:
        held = c.execute(text("SELECT held_seats FROM event_venues WHERE id = :i"), {"i": w.event_venue_id}).scalar()
        real = c.execute(text("SELECT coalesce(sum(party_size),0) FROM applications WHERE event_venue_id = :i "
                              "AND status IN ('selected','confirmed')"), {"i": w.event_venue_id}).scalar()
    assert held == real <= 5


def test_capacity_storm_small(monkeypatch):
    """CI-sized run of loadtest/capacity_storm.py (the full run is 10,000 requests)."""
    from loadtest.capacity_storm import run

    monkeypatch.setenv("NAFAR_LOADTEST_THROWAWAY_DB", "1")
    r = run(requests=1500, cap=400, workers=16)
    assert r["held"] == r["category_held"] == r["expected"] <= 400
    assert r["winners"] > 0
