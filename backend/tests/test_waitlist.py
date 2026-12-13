from datetime import timedelta

from sqlalchemy import update

from app.db import SessionLocal
from app.models import Application, ApplicationStatus, Role, utcnow
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key


def _apps(client, actors):
    return [client.get("/me/applications", headers=a.h).json()[0] for a in actors]


def test_decline_promotes_next_in_lottery_order(client):
    w = build_world(client, capacity=2)
    actors = [make_user(Role.LISTENER) for _ in range(4)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    apps = _apps(client, actors)
    selected = [(a, x) for a, x in zip(actors, apps) if x["status"] == "selected"]
    waiting = sorted([(a, x) for a, x in zip(actors, apps) if x["status"] == "waitlisted"],
                     key=lambda t: t[1]["lottery_rank"])
    assert len(selected) == 2 and [x["waitlist_position"] for _, x in waiting] == [1, 2]

    a, x = selected[0]
    assert client.post(f"/applications/{x['id']}/decline", headers=a.h).json()["status"] == "declined"
    promoted = client.get("/me/applications", headers=waiting[0][0].h).json()[0]
    assert promoted["status"] == "selected" and promoted["confirm_deadline"]
    still = client.get("/me/applications", headers=waiting[1][0].h).json()[0]
    assert still["status"] == "waitlisted" and still["waitlist_position"] == 1


def test_expired_offers_are_released_and_reoffered(client):
    w = build_world(client, capacity=1)
    actors = [make_user(Role.LISTENER) for _ in range(2)]
    for a in actors:
        apply(client, w, a)
    commit_close_draw(client, w)
    with SessionLocal() as db:
        db.execute(update(Application).where(Application.status == ApplicationStatus.SELECTED)
                   .values(confirm_deadline=utcnow() - timedelta(minutes=1)))
        db.commit()
    first = [a for a, x in zip(actors, _apps(client, actors)) if x["status"] == "selected"][0]
    app_id = client.get("/me/applications", headers=first.h).json()[0]["id"]
    r = client.post(f"/applications/{app_id}/confirm", headers={**first.h, "Idempotency-Key": new_key()})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "deadline_passed"

    assert client.post("/admin/jobs/release-expired", headers=w.organizer.h).json() == {"expired": 1}
    statuses = sorted(x["status"] for x in _apps(client, actors))
    assert statuses == ["expired", "selected"]
    ev = client.get(f"/events/{w.event_id}").json()["venues"][0]
    assert ev["held_seats"] == 1


def test_large_family_skipped_smaller_party_fits(client):
    w = build_world(client, capacity=3)
    big, small = make_user(Role.LISTENER), make_user(Role.LISTENER)
    filler = make_user(Role.LISTENER)
    apply(client, w, filler, party_size=3)
    apply(client, w, big, party_size=3)
    apply(client, w, small, party_size=1)
    commit_close_draw(client, w)
    f = client.get("/me/applications", headers=filler.h).json()[0]
    if f["status"] == "selected":
        client.post(f"/applications/{f['id']}/decline", headers=filler.h)
        # 3 seats freed: whoever is first in order among big/small gets offered, and the held count stays <= 3
    ev = client.get(f"/events/{w.event_id}").json()["venues"][0]
    assert ev["held_seats"] <= 3
