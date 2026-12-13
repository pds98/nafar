"""Increment 3 rules: application window, offer deadlines, automatic release worker."""

import threading
import uuid
from datetime import datetime, timedelta

from sqlalchemy import update

from app.db import SessionLocal
from app.models import Application, ApplicationMode, ApplicationStatus, Event, Role, utcnow
from app.schemas import ApplicationIn
from app.services.reservations import create_application
from app.worker import run_once
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw


def _set_event(event_id, **values):
    with SessionLocal() as db:
        db.execute(update(Event).where(Event.id == uuid.UUID(event_id)).values(**values))
        db.commit()


def _apps(client, actors):
    return [client.get("/me/applications", headers=a.h).json()[0] for a in actors]


def test_applications_refused_after_announced_close_time(client):
    w = build_world(client)
    assert apply(client, w, make_user(Role.LISTENER)).status_code == 201
    _set_event(w.event_id, registration_closes_at=utcnow() - timedelta(seconds=1))
    r = apply(client, w, make_user(Role.LISTENER))
    assert r.status_code == 409 and r.json()["detail"]["code"] == "registration_window_closed"


def test_close_waits_for_in_flight_application_so_the_draw_is_not_blocked(client):
    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    late = make_user(Role.LISTENER)

    db = SessionLocal()
    create_application(db, uuid.UUID(w.event_id), late.id, ApplicationIn(
        mode=ApplicationMode.PHYSICAL, event_venue_id=uuid.UUID(w.event_venue_id), category_code="general"))
    closed = {}
    t = threading.Thread(target=lambda: closed.setdefault(
        "r", client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)))
    t.start()
    t.join(timeout=1.0)
    assert t.is_alive(), "closing must wait for the application in flight"
    db.commit()
    db.close()
    t.join(timeout=10)
    assert closed["r"].status_code == 200
    # The frozen entries include the late application, so the draw goes through.
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert r.status_code == 200, r.text
    assert len(r.json()["results"]) == 2


def test_offer_deadline_never_after_event_start(client):
    w = build_world(client, confirmation_window_hours=72)
    starts = utcnow() + timedelta(hours=3)
    _set_event(w.event_id, starts_at=starts)
    a = make_user(Role.LISTENER)
    apply(client, w, a)
    commit_close_draw(client, w)
    deadline = datetime.fromisoformat(_apps(client, [a])[0]["confirm_deadline"])
    assert abs((deadline - starts).total_seconds()) < 1


def test_no_promotion_once_event_has_started(client):
    w = build_world(client, capacity=1)
    actors = [make_user(Role.LISTENER) for _ in range(2)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    _set_event(w.event_id, starts_at=utcnow() - timedelta(minutes=5))
    sel = [(a, x) for a, x in zip(actors, _apps(client, actors)) if x["status"] == "selected"][0]
    client.post(f"/applications/{sel[1]['id']}/decline", headers=sel[0].h)
    assert sorted(x["status"] for x in _apps(client, actors)) == ["declined", "waitlisted"]


def test_worker_releases_expired_offers_and_promotes(client):
    w = build_world(client, capacity=1)
    actors = [make_user(Role.LISTENER) for _ in range(2)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    with SessionLocal() as db:
        db.execute(update(Application).where(Application.status == ApplicationStatus.SELECTED)
                   .values(confirm_deadline=utcnow() - timedelta(minutes=1)))
        db.commit()
    out = run_once()
    assert out["expired"] == 1 and out["sent"] >= 1
    assert sorted(x["status"] for x in _apps(client, actors)) == ["expired", "selected"]
    assert run_once()["expired"] == 0
