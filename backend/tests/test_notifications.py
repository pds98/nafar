"""The bell: followers told in batches by the worker, reminders, invitations, choices; and tours."""

from datetime import timedelta

from sqlalchemy import select, update

from app.db import SessionLocal
from app.models import Notification, NotificationFanout, Recital, Reminder, Role, utcnow
from app.services import notify
from app.services.notify import send_fanouts, send_reminders
from tests.conftest import make_user
from tests.helpers import build_world
from tests.test_connect import member
from tests.test_recitals import recital
from tests.test_watch import post_clip, process, publish, video_file


def _bell(client, who):
    return client.get("/notifications", headers=who.h).json()


def test_followers_are_told_in_batches_when_a_talent_goes_live_or_publishes(client, monkeypatch):
    host = member(client, "Talent fictif")
    fans = [member(client, f"Fan fictif {i}") for i in range(5)]
    for f in fans:
        client.post(f"/watch/creators/{host.id}/follow", headers=f.h)
    # one fan does not want to hear about lives
    assert client.put("/notifications/prefs", headers=fans[0].h, json={"lives": False}).json()["lives"] is False
    rid = recital(client, host)["id"]
    client.post(f"/recitals/{rid}/start", headers=host.h)
    assert _bell(client, fans[1])["unread"] == 0  # nothing during the request: the worker sends it
    monkeypatch.setattr(notify, "BATCH", 2)
    with SessionLocal() as db:
        written = sum(send_fanouts(db) for _ in range(3))  # batches of 2 followers
        assert written == 4  # five followers, one muted
        job = db.scalars(select(NotificationFanout)).one()
        assert job.done_at is not None and job.sent == 5
    page = _bell(client, fans[1])
    assert page["unread"] == 1 and page["items"][0]["kind"] == "live_followed"
    assert page["items"][0]["params"] == {"recital_id": rid, "title": "Récital du vendredi (démo)",
                                          "host_name": "Talent fictif"}
    assert _bell(client, fans[0])["unread"] == 0
    # a published video is announced once, even if published again after reports
    reviewer = make_user(Role.COMMITTEE)
    cid = post_clip(client, host, video_file())
    process()
    publish(client, reviewer, cid)
    with SessionLocal() as db:
        for _ in range(4):
            send_fanouts(db)
    kinds = [n["kind"] for n in _bell(client, fans[0])["items"]]
    assert kinds == ["clip_followed"]
    # read all
    assert client.post("/notifications/read", headers=fans[1].h, json={}).status_code == 204
    assert _bell(client, fans[1])["unread"] == 0
    # an invite-only recital is never announced
    secret = recital(client, member(client, "Hôte discret"), audience="invite")
    with SessionLocal() as db:
        before = db.scalar(select(NotificationFanout.id).where(NotificationFanout.ref == f"recital:{secret['id']}"))
    assert before is None


def test_reminders_for_a_recital_and_an_event_and_invitations(client):
    host, fan, other = member(client, "Hôte fictif"), member(client, "Auditrice"), member(client, "Curieux")
    rid = recital(client, host, scheduled_at=(utcnow() + timedelta(hours=3)).isoformat())["id"]
    rem = client.put(f"/reminders/recital/{rid}", headers=fan.h).json()
    assert rem["target_kind"] == "recital" and not rem["sent"]
    assert [x["target_id"] for x in client.get("/reminders", headers=fan.h).json()] == [rid]
    with SessionLocal() as db:
        assert send_reminders(db) == 0  # not yet: ten minutes before
    # going live early makes the reminder due at once
    client.post(f"/recitals/{rid}/start", headers=host.h)
    with SessionLocal() as db:
        assert send_reminders(db) == 1
    n = _bell(client, fan)["items"][0]
    assert n["kind"] == "reminder_recital" and n["params"]["live"] is True
    # an event reminder, thirty minutes before
    w = build_world(client)
    assert client.put(f"/reminders/event/{w.event_id}", headers=fan.h).status_code == 200
    with SessionLocal() as db:
        db.execute(update(Reminder).where(Reminder.target_kind == "event").values(remind_at=utcnow() - timedelta(1)))
        db.commit()
        assert send_reminders(db) == 1
    assert _bell(client, fan)["items"][0]["kind"] == "reminder_event"
    assert client.delete(f"/reminders/event/{w.event_id}", headers=fan.h).status_code == 204
    # invitations to the stage and to co-host reach the bell at once
    client.post(f"/recitals/{rid}/join", headers=other.h)
    client.post(f"/recitals/{rid}/speakers/invite", headers=host.h, json={"user_id": str(other.id)})
    client.put(f"/recitals/{rid}/cohost", headers=host.h, json={"user_id": str(fan.id)})
    assert _bell(client, other)["items"][0]["params"]["invitation"] == "stage"
    assert _bell(client, fan)["items"][0]["params"]["invitation"] == "cohost"
    # a muted kind is not written
    client.put("/notifications/prefs", headers=other.h, json={"invitations": False})
    client.post(f"/recitals/{rid}/speakers/invite", headers=host.h, json={"user_id": str(other.id)})
    assert len(_bell(client, other)["items"]) == 1
    # old notifications go away
    with SessionLocal() as db:
        db.execute(update(Notification).values(created_at=utcnow() - timedelta(days=61)))
        db.commit()
        assert notify.purge_old(db, force=True) >= 3
    assert _bell(client, fan)["items"] == []
    with SessionLocal() as db:
        assert db.get(Recital, rid) is not None


def test_tours_show_stops_and_name_only_verified_talents(client):
    team, fan = make_user(Role.COMMITTEE), member(client, "Auditeur")
    talent, unverified = member(client, "Talent vérifié fictif"), member(client, "Pas vérifié")
    client.put(f"/watch/creators/{talent.id}/verify", headers=team.h, json={"verified": True})
    assert client.post("/tours", headers=fan.h, json={"title": "x"}).status_code == 403
    t = client.post("/tours", headers=team.h, json={"title": "Tournée des daaras (démo)"}).json()
    assert client.get(f"/tours/{t['id']}", headers=fan.h).status_code == 404  # draft
    assert client.post(f"/tours/{t['id']}/publish", headers=team.h).json()["detail"]["code"] == "no_stops"
    for city, lat, lng in (("Saint-Louis", 16.03, -16.49), ("Touba", 14.85, -15.88)):
        r = client.post(f"/tours/{t['id']}/stops", headers=team.h, json={
            "city": city, "latitude": lat, "longitude": lng, "visited_on": "2026-11-02", "talents_found": 4,
            "summary": "Trois daaras visités (démo)."})
        assert r.status_code == 201, r.text
    stop = r.json()["stops"][1]
    bad = client.put(f"/tours/{t['id']}/stops/{stop['id']}/talents", headers=team.h,
                     json={"user_ids": [str(unverified.id)]})
    assert bad.json()["detail"]["code"] == "not_verified"
    client.put(f"/tours/{t['id']}/stops/{stop['id']}/talents", headers=team.h, json={"user_ids": [str(talent.id)]})
    client.post(f"/tours/{t['id']}/publish", headers=team.h)
    seen = client.get("/tours", headers=fan.h).json()
    assert [s["city"] for s in seen[0]["stops"]] == ["Saint-Louis", "Touba"]
    assert seen[0]["stops"][1]["talents"] == [{"user_id": str(talent.id), "display_name": "Talent vérifié fictif",
                                               "region": "Dakar"}]
    assert not seen[0]["can_manage"]
    # if the badge is withdrawn, the name leaves the map
    client.put(f"/watch/creators/{talent.id}/verify", headers=team.h, json={"verified": False})
    assert client.get(f"/tours/{t['id']}", headers=fan.h).json()["stops"][1]["talents"] == []
