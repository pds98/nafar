"""Phase 2 increment 2: event sessions, quota transfers between categories, nearby venues."""

from app.models import Role, ScopeType
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, ready_venue


def _new_event(client, w, title="Deux soirées (démo)"):
    r = client.post("/events", headers=w.organizer.h, json={"title": title, "starts_at": "2027-04-02T20:00:00Z",
                                                             "ends_at": "2027-04-02T23:00:00Z"})
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _add_session(client, w, event_id, label, start, end=None):
    return client.post(f"/events/{event_id}/sessions", headers=w.organizer.h,
                       json={"label": label, "starts_at": start, "ends_at": end})


def _add_venue(client, w, event_id, capacity, session_id=None):
    return client.post(f"/events/{event_id}/venues", headers=w.organizer.h, json={
        "venue_id": w.venue_id, "session_id": session_id, "approved_capacity": capacity,
        "categories": [{"code": "general", "name": "Général", "quota_seats": capacity}]})


# ------------------------------------------------------------------ sessions
def test_same_venue_hosts_two_sessions_with_independent_capacity(client):
    w = build_world(client, capacity=4)
    event_id = _new_event(client, w)
    fri = _add_session(client, w, event_id, "Vendredi soir", "2027-04-02T20:00:00Z", "2027-04-02T23:00:00Z")
    sat = _add_session(client, w, event_id, "Samedi après-midi", "2027-04-03T15:00:00Z")
    assert fri.status_code == sat.status_code == 201
    sessions = sat.json()["sessions"]
    assert [s["label"] for s in sessions] == ["Vendredi soir", "Samedi après-midi"]

    r1 = _add_venue(client, w, event_id, 3, sessions[0]["id"])
    r2 = _add_venue(client, w, event_id, 5, sessions[1]["id"])
    assert r1.status_code == r2.status_code == 201, r2.text
    venues = r2.json()["venues"]
    assert {(v["session_id"], v["approved_capacity"]) for v in venues} == {
        (sessions[0]["id"], 3), (sessions[1]["id"], 5)}
    # the same venue cannot be added twice to the same session
    assert _add_venue(client, w, event_id, 2, sessions[0]["id"]).json()["detail"]["code"] == "venue_already_added"


def test_session_must_belong_to_the_event(client):
    w = build_world(client)
    other = _new_event(client, w, "Autre événement (démo)")
    s = _add_session(client, w, other, "Ailleurs", "2027-05-01T20:00:00Z").json()["sessions"][0]
    event_id = _new_event(client, w)
    assert _add_venue(client, w, event_id, 2, s["id"]).status_code == 404


def test_session_end_before_start_rejected_and_listener_cannot_add(client):
    w = build_world(client)
    event_id = _new_event(client, w)
    assert _add_session(client, w, event_id, "Inversée", "2027-04-02T20:00:00Z",
                        "2027-04-02T19:00:00Z").status_code == 422
    listener = make_user(Role.LISTENER)
    r = client.post(f"/events/{event_id}/sessions", headers=listener.h,
                    json={"label": "Pirate", "starts_at": "2027-04-02T20:00:00Z"})
    assert r.status_code == 403


def test_postpone_moves_every_session_by_the_same_offset(client):
    w = build_world(client)
    event_id = _new_event(client, w)
    _add_session(client, w, event_id, "Vendredi", "2027-04-02T20:00:00Z", "2027-04-02T23:00:00Z")
    _add_session(client, w, event_id, "Samedi", "2027-04-03T15:00:00Z")
    r = client.post(f"/events/{event_id}/postpone", headers=w.organizer.h,
                    json={"reason": "Alerte météo (démo)", "new_starts_at": "2027-04-09T20:00:00Z"})
    assert r.status_code == 202, r.text
    assert client.post(f"/sensitive-actions/{r.json()['id']}/approve", headers=w.organizer2.h).status_code == 200
    ev = client.get(f"/events/{event_id}").json()
    assert ev["starts_at"].startswith("2027-04-09T20:00") and ev["ends_at"].startswith("2027-04-09T23:00")
    assert [(s["starts_at"][:16], (s["ends_at"] or "")[:16]) for s in ev["sessions"]] == [
        ("2027-04-09T20:00", "2027-04-09T23:00"), ("2027-04-10T15:00", "")]


# ------------------------------------------------------------------ quota transfers
def test_quota_transfer_moves_unheld_seats_and_promotes_waitlist(client):
    w = build_world(client, capacity=4, quotas={"general": 2, "accessibility": 2})
    general = [make_user(Role.LISTENER) for _ in range(4)]
    for a in general:
        assert apply(client, w, a).status_code == 201
    commit_close_draw(client, w)  # nobody applied for accessibility: 2 seats unused
    statuses = sorted(client.get("/me/applications", headers=a.h).json()[0]["status"] for a in general)
    assert statuses == ["selected", "selected", "waitlisted", "waitlisted"]

    r = client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=w.organizer.h, json={
        "from_code": "accessibility", "to_code": "general", "seats": 2, "reason": "Places accessibilité non demandées"})
    assert r.status_code == 200, r.text
    quotas = {c["code"]: (c["quota_seats"], c["held_seats"]) for c in r.json()["categories"]}
    assert quotas == {"general": (4, 4), "accessibility": (0, 0)}
    assert r.json()["held_seats"] == 4 and r.json()["approved_capacity"] == 4
    statuses = sorted(client.get("/me/applications", headers=a.h).json()[0]["status"] for a in general)
    assert statuses == ["selected"] * 4


def test_quota_transfer_cannot_take_held_seats(client):
    w = build_world(client, capacity=4, quotas={"general": 2, "families": 2})
    a = make_user(Role.LISTENER)
    apply(client, w, a, category="families", party_size=2)
    commit_close_draw(client, w)
    r = client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=w.organizer.h, json={
        "from_code": "families", "to_code": "general", "seats": 1, "reason": "Essai de reprise de places"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "quota_in_use"


def test_quota_transfer_requires_quota_permission_in_scope(client):
    w = build_world(client, capacity=4, quotas={"general": 2, "families": 2})
    body = {"from_code": "families", "to_code": "general", "seats": 1, "reason": "Tentative non autorisée"}
    for actor in (make_user(Role.LISTENER), w.venue_manager,
                  make_user(Role.ORGANIZER, ScopeType.EVENT, "00000000-0000-0000-0000-000000000000")):
        assert client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=actor.h,
                           json=body).status_code == 403
    same = {**body, "to_code": "families"}
    assert client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=w.organizer.h,
                       json=same).status_code == 422


# ------------------------------------------------------------------ nearby venues
def test_nearby_venues_nearest_first_within_radius(client):
    w = build_world(client)  # Pikine 14.75, -17.39
    coord = w.coordinator
    for name, lat, lon in [("Centre fictif de Rufisque", 14.716, -17.273), ("Centre fictif de Thiès", 14.79, -16.93)]:
        r = client.post("/venues", headers=w.venue_manager.h, json={
            "name": name, "kind": "community_center", "city": name.split()[-1], "region": "Dakar",
            "latitude": lat, "longitude": lon, "max_capacity": 100})
        ready_venue(client, w.venue_manager, r.json()["id"])
        assert client.post(f"/venues/{r.json()['id']}/approve", headers=coord.h).status_code == 200
    r = client.post("/venues/nearby", json={"lat": 14.69, "lon": -17.45, "radius_km": 25})  # Dakar centre
    assert r.status_code == 200, r.text
    got = [(v["city"], v["distance_km"]) for v in r.json()]
    assert [c for c, _ in got] == ["Pikine", "Rufisque"]  # Thiès (~57 km) is outside the radius
    assert 8 < got[0][1] < 10 and got[0][1] < got[1][1]
    assert client.post("/venues/nearby", json={"lat": 95, "lon": 0}).status_code == 422


def test_nearby_without_postgis_gives_the_same_answer(client, monkeypatch):
    import app.api.venues as venues_api

    build_world(client)
    body = {"lat": 14.69, "lon": -17.45, "radius_km": 25}
    with_geog = client.post("/venues/nearby", json=body).json()
    monkeypatch.setattr(venues_api, "_HAS_GEOG", False)
    plain = client.post("/venues/nearby", json=body).json()
    assert [v["id"] for v in plain] == [v["id"] for v in with_geog]
    assert abs(plain[0]["distance_km"] - with_geog[0]["distance_km"]) < 0.1


# ------------------------------------------------------------------ review regressions
def test_quotas_frozen_between_commit_and_draw_and_recorded_by_the_draw(client):
    w = build_world(client, capacity=4, quotas={"general": 2, "accessibility": 2})
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    body = {"from_code": "accessibility", "to_code": "general", "seats": 1, "reason": "Avant le tirage"}
    r = client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=w.organizer.h, json=body)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "lottery_committed"

    client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=w.organizer.h,
                       json=body).status_code == 200
    run = client.get(f"/allocation-runs/{run_id}", headers=w.organizer.h).json()
    assert run["draw_quotas"] == {"general": 2, "accessibility": 2}  # what the draw used, not today's quotas


def test_dates_without_time_zone_are_rejected_not_500(client):
    w = build_world(client)
    event_id = _new_event(client, w)
    assert _add_session(client, w, event_id, "Mixte", "2027-04-02T20:00:00Z", "2027-04-02T23:00:00").status_code == 422
    r = client.post(f"/events/{event_id}/postpone", headers=w.organizer.h,
                    json={"reason": "Sans fuseau horaire", "new_starts_at": "2027-04-09T20:00:00"})
    assert r.status_code == 422


# ------------------------------------------------------------------ Sourcery review regressions
def test_database_refuses_a_session_from_another_event(client):
    import pytest
    from sqlalchemy import text
    from sqlalchemy.exc import IntegrityError

    from app.db import SessionLocal

    w = build_world(client)
    other = _new_event(client, w, "Autre événement (démo)")
    foreign = _add_session(client, w, other, "Ailleurs", "2027-05-01T20:00:00Z").json()["sessions"][0]["id"]
    with SessionLocal() as db, pytest.raises(IntegrityError):
        db.execute(text("UPDATE event_venues SET session_id = :s WHERE id = :ev"),
                   {"s": foreign, "ev": w.event_venue_id})


def test_quota_transfer_retry_with_same_key_moves_seats_once(client):
    w = build_world(client, capacity=4, quotas={"general": 2, "families": 2})
    body = {"from_code": "families", "to_code": "general", "seats": 1, "reason": "Réessai réseau"}
    h = {**w.organizer.h, "Idempotency-Key": "transfer-key-0001"}
    first = client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=h, json=body)
    again = client.post(f"/event-venues/{w.event_venue_id}/quota-transfer", headers=h, json=body)
    assert first.status_code == again.status_code == 200
    quotas = {c["code"]: c["quota_seats"] for c in client.get(f"/events/{w.event_id}").json()["venues"][0]["categories"]}
    assert quotas == {"general": 3, "families": 1}


def test_blank_session_label_rejected(client):
    w = build_world(client)
    event_id = _new_event(client, w)
    assert _add_session(client, w, event_id, "     ", "2027-04-02T20:00:00Z").status_code == 422


def test_postpone_tells_each_person_the_new_date_of_their_own_session(client):
    from sqlalchemy import select

    from app.db import SessionLocal
    from app.models import NotificationOutbox

    w = build_world(client)
    event_id = _new_event(client, w)
    sat = _add_session(client, w, event_id, "Samedi", "2027-04-03T15:00:00Z").json()["sessions"][0]
    ev = _add_venue(client, w, event_id, 5, sat["id"]).json()["venues"][0]
    client.post(f"/event-venues/{ev['event_venue_id']}/approve-capacity", headers=w.venue_manager.h)
    client.post(f"/events/{event_id}/open-registration", headers=w.organizer.h)
    a = make_user(Role.LISTENER)
    r = client.post(f"/events/{event_id}/applications", headers=a.h, json={
        "mode": "physical", "event_venue_id": ev["event_venue_id"], "category_code": "general", "party_size": 1})
    assert r.status_code == 201, r.text
    r = client.post(f"/events/{event_id}/postpone", headers=w.organizer.h,
                    json={"reason": "Report d'une semaine", "new_starts_at": "2027-04-09T20:00:00Z"})
    client.post(f"/sensitive-actions/{r.json()['id']}/approve", headers=w.organizer2.h)
    with SessionLocal() as db:
        row = db.scalars(select(NotificationOutbox).where(NotificationOutbox.user_id == a.id,
                                                          NotificationOutbox.template == "event_postponed")).one()
    assert row.payload["new_starts_at"].startswith("2027-04-10T15:00")  # Saturday's session, a week later
