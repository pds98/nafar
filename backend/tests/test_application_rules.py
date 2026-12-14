"""Increment 3 rules: application window, offer deadlines, automatic release worker."""

import threading
import uuid
from datetime import datetime, timedelta

from sqlalchemy import select, update

from app.db import SessionLocal
from app.models import (
    Application,
    ApplicationMode,
    ApplicationStatus,
    Event,
    EventSession,
    EventVenue,
    NotificationOutbox,
    Role,
    utcnow,
)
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


def test_close_waits_for_an_application_between_its_check_and_its_insert(client, monkeypatch):
    """Close registration while an application has passed its status check but is not inserted yet."""
    from app.services import reservations

    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    late = make_user(Role.LISTENER)

    checked, go = threading.Event(), threading.Event()
    real_application = reservations.Application

    def paused_application(**kw):  # called after every check, right before the insert
        checked.set()
        assert go.wait(10)
        return real_application(**kw)

    def late_apply():
        with SessionLocal() as db:
            create_application(db, uuid.UUID(w.event_id), late.id, ApplicationIn(
                mode=ApplicationMode.PHYSICAL, event_venue_id=uuid.UUID(w.event_venue_id), category_code="general"))
            db.commit()

    monkeypatch.setattr(reservations, "Application", paused_application)
    t_apply = threading.Thread(target=late_apply)
    t_apply.start()
    assert checked.wait(10)
    monkeypatch.setattr(reservations, "Application", real_application)
    closed = {}
    t_close = threading.Thread(target=lambda: closed.setdefault(
        "r", client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)))
    t_close.start()
    t_close.join(timeout=1.0)
    assert t_close.is_alive(), "closing must wait for the application in flight"
    go.set()
    t_apply.join(timeout=10)
    t_close.join(timeout=10)
    assert closed["r"].status_code == 200
    # The frozen entries include the late application, so the draw goes through.
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert r.status_code == 200, r.text
    assert len(r.json()["results"]) == 2


def test_decline_refused_between_close_and_draw(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    app_id = apply(client, w, a).json()["id"]
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    assert client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h).status_code == 200
    r = client.post(f"/applications/{app_id}/decline", headers=a.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "entries_frozen"
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert r.status_code == 200, r.text
    assert client.post(f"/applications/{app_id}/decline", headers=a.h).json()["status"] == "declined"


def test_commit_refused_after_the_application_window(client):
    w = build_world(client)
    _set_event(w.event_id, registration_closes_at=utcnow() - timedelta(seconds=1))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "commit_after_window"


def test_draw_refused_once_the_session_has_started(client):
    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    _set_event(w.event_id, starts_at=utcnow() - timedelta(minutes=1))
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "session_started"


def test_deadline_and_promotion_follow_the_venue_session_not_the_first_one(client):
    w = build_world(client, capacity=1, confirmation_window_hours=72)
    later = utcnow() + timedelta(hours=5)
    with SessionLocal() as db:
        s = EventSession(event_id=uuid.UUID(w.event_id), label="Samedi", starts_at=later)
        db.add(s)
        db.flush()
        db.execute(update(EventVenue).where(EventVenue.id == uuid.UUID(w.event_venue_id)).values(session_id=s.id))
        db.commit()
    actors = [make_user(Role.LISTENER) for _ in range(2)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    # The event's first session (Event.starts_at) begins before this venue's session.
    _set_event(w.event_id, starts_at=utcnow() - timedelta(minutes=5))
    sel = [(a, x) for a, x in zip(actors, _apps(client, actors)) if x["status"] == "selected"][0]
    assert abs((datetime.fromisoformat(sel[1]["confirm_deadline"]) - later).total_seconds()) < 1
    client.post(f"/applications/{sel[1]['id']}/decline", headers=sel[0].h)
    after = {x["status"]: x for x in _apps(client, actors)}
    assert set(after) == {"declined", "selected"}  # the Saturday waiting list is still served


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
    expired_user = [a for a, x in zip(actors, _apps(client, actors)) if x["status"] == "expired"][0]
    with SessionLocal() as db:
        rows = db.scalars(select(NotificationOutbox).where(
            NotificationOutbox.user_id == expired_user.id, NotificationOutbox.template == "offer_expired")).all()
        # One message only. Test accounts have an e-mail and no phone: nothing to send it to.
        assert [(r.status, r.last_error) for r in rows] == [("failed", "no_phone")]
    assert run_once()["expired"] == 0


def test_close_time_frozen_once_registration_opened(client):
    w = build_world(client)
    r = client.patch(f"/events/{w.event_id}", headers=w.organizer.h,
                     json={"registration_closes_at": "2027-02-20T20:00:00Z"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "rules_frozen"


def test_postponing_gives_capped_offers_their_window_back(client):
    w = build_world(client, confirmation_window_hours=72)
    soon = utcnow() + timedelta(hours=3)
    _set_event(w.event_id, starts_at=soon)
    a = make_user(Role.LISTENER)
    apply(client, w, a)
    commit_close_draw(client, w)
    before = datetime.fromisoformat(_apps(client, [a])[0]["confirm_deadline"])
    assert abs((before - soon).total_seconds()) < 1
    new_start = (utcnow() + timedelta(days=30)).isoformat()
    act = client.post(f"/events/{w.event_id}/postpone", headers=w.organizer.h,
                      json={"reason": "Report fictif", "new_starts_at": new_start}).json()
    assert client.post(f"/sensitive-actions/{act['id']}/approve", headers=w.organizer2.h).status_code == 200
    after = datetime.fromisoformat(_apps(client, [a])[0]["confirm_deadline"])
    assert after - utcnow() > timedelta(hours=71)
