"""My account: name, password, blocking someone, deleting the account."""
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from time import sleep

from sqlalchemy import select

from app.api.circles import Circle
from app.api.connect import RULES_VERSION
from app.api.gatherings import Gathering
from app.db import SessionLocal
from app.models import (
    Clip,
    ClipStatus,
    ConnectProfile,
    Learner,
    Recital,
    RecitalStatus,
    Role,
    Room,
    RoomStatus,
    Submission,
    User,
    utcnow,
)
from app.services.media import abs_path
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw
from tests.test_impact import approved_daara, open_need
from tests.test_talents import apply as audition
from tests.test_talents import audition_file, candidate, committee_competition, process


def profile(client, u, name):
    r = client.put("/connect/profile", headers=u.h, json={
        "display_name": name, "region": "Dakar", "country": "SN", "adult": True, "rules_version": RULES_VERSION})
    assert r.status_code == 200, r.text


def a_clip(author, title):
    with SessionLocal() as db:
        c = Clip(author_id=author.id, title=title, riwaya="hafs", status=ClipStatus.PUBLISHED, published_at=utcnow(),
                 upload_length=1, video_key=f"clips/{author.id}.mp4")
        db.add(c)
        db.commit()
        return c.id


def test_name_language_and_password(client):
    a = make_user(name="Awa")
    r = client.patch("/me", headers=a.h, json={"full_name": "  Awa   Fall ", "preferred_language": "wo"})
    assert r.status_code == 200 and r.json()["full_name"] == "Awa Fall" and r.json()["has_password"]
    assert r.json()["preferred_language"] == client.get("/me", headers=a.h).json()["preferred_language"] == "wo"
    assert client.patch("/me", headers=a.h, json={"full_name": "   "}).status_code == 422
    bad = client.post("/me/password", headers=a.h, json={"current_password": "x", "new_password": "nouveau-mot"})
    assert bad.status_code == 403 and bad.json()["detail"]["code"] == "wrong_password"
    ok = client.post("/me/password", headers=a.h, json={"current_password": "password123", "new_password": "nouveau-mot"})
    assert ok.status_code == 200
    assert client.get("/me", headers=a.h).status_code == 401  # other sessions are over
    assert client.get("/me", headers={"Authorization": f"Bearer {ok.json()['access_token']}"}).status_code == 200
    with SessionLocal() as db:
        email = db.get(User, a.id).email
    for pw, status in (("password123", 401), ("nouveau-mot", 200)):
        assert client.post("/auth/login", json={"identifier": email, "password": pw}).status_code == status


def test_block_hides_both_ways(client):
    a, b = make_user(), make_user()
    profile(client, a, "Awa")
    profile(client, b, "Badou")
    clip = a_clip(b, title="Al-Mulk du soir")
    assert client.post(f"/watch/creators/{b.id}/follow", headers=a.h).json()["following"]
    c = client.post(f"/watch/clips/{clip}/comments", headers=a.h, json={"body": "Macha Allah"})
    assert c.status_code == 201
    assert client.post(f"/watch/clips/{clip}/save", headers=a.h).status_code == 200
    room = client.post("/connect/rooms", headers=b.h, json={"kind": "community", "name": "Salon", "language": "fr",
                                                            "is_private": False}).json()["id"]
    live = client.post(f"/connect/rooms/{room}/lives", headers=b.h, json={
        "title": "Ce soir", "scheduled_at": (utcnow() + timedelta(hours=1)).isoformat()}).json()["id"]
    assert client.post(f"/connect/lives/{live}/start", headers=b.h).status_code == 200
    assert client.get(f"/connect/lives/{live}", headers=a.h).status_code == 200
    assert client.put(f"/me/blocks/{a.id}", headers=a.h).status_code == 409
    for _ in range(2):  # twice is harmless
        assert client.put(f"/me/blocks/{b.id}", headers=a.h).status_code == 204
    for who in (a, b):
        other = b if who is a else a
        assert client.get("/search/people", headers=who.h, params={"q": "ad" if who is a else "aw"}).json() == []
        assert client.post(f"/watch/creators/{other.id}/follow", headers=who.h).status_code == 403
    assert client.get("/watch/feed", headers=a.h).json() == []
    assert client.get(f"/watch/clips/{clip}", headers=a.h).status_code == 404  # not by its link either
    assert client.get("/watch/clips/saved", headers=a.h).json() == client.get("/watch/following", headers=a.h).json() == []
    assert client.post(f"/watch/clips/{clip}/report", headers=a.h, json={"reason": "other"}).status_code == 201
    assert client.delete(f"/watch/clips/{clip}/save", headers=a.h).status_code == 200  # what one left can be taken back
    for lives, code in ((client.get(f"/connect/rooms/{room}/lives", headers=a.h), 200),
                        (client.get(f"/connect/lives/{live}", headers=a.h), 404)):
        assert lives.status_code == code and (code == 404 or lives.json() == [])
    assert not client.get(f"/connect/rooms/{room}", headers=a.h).json()["live_now"]
    assert client.get(f"/connect/rooms/{room}", headers=b.h).json()["live_now"]
    assert client.get("/search", headers=a.h, params={"q": "mulk"}).json()["clips"] == []
    assert client.get(f"/watch/clips/{clip}/comments", headers=b.h).json() == []
    assert client.post(f"/watch/clips/{clip}/comments", headers=a.h, json={"body": "encore"}).status_code == 404
    seen = client.get(f"/watch/creators/{b.id}", headers=a.h).json()
    assert seen["blocked"] and not seen["following"]
    assert not client.get(f"/watch/creators/{a.id}", headers=b.h).json()["blocked"]  # never told
    assert client.get("/me/blocks", headers=a.h).json() == [{"user_id": str(b.id), "display_name": "Badou"}]
    assert client.delete(f"/me/blocks/{b.id}", headers=a.h).status_code == 204
    assert len(client.get("/watch/feed", headers=a.h).json()) == 1


def test_delete_account(client):
    a, b = make_user(name="Awa Fall"), make_user(name="Badou Sy")
    for u, n in ((a, "Awa"), (b, "Badou")):
        profile(client, u, n)
    clip = a_clip(a, title="Ma voix")
    video = abs_path(f"clips/{a.id}.mp4")
    video.parent.mkdir(parents=True, exist_ok=True)
    video.write_bytes(b"x")
    room = client.post("/connect/rooms", headers=a.h, json={"kind": "community", "name": "Salon d'Awa", "language": "fr",
                                                            "is_private": False}).json()["id"]
    client.post(f"/connect/rooms/{room}/posts", headers=a.h, json={"body": "Salam"})
    rec = client.post("/recitals", headers=a.h, json={
        "title": "Soirée", "scheduled_at": (utcnow() + timedelta(hours=2)).isoformat(), "riwaya": "hafs",
        "audience": "public", "capacity": 50, "speak_policy": "none"})
    assert rec.status_code == 201, rec.text
    khatm = client.post("/khatm", headers=a.h, json={"name": "Khatm", "me": "Awa"}).json()["id"]
    assert client.post(f"/khatm/{khatm}", headers=b.h, json={"action": "join", "me": "Badou"}).status_code == 200
    alone = client.post("/khatm", headers=a.h, json={"name": "Seule", "me": "Awa"}).json()["id"]
    meet = client.post("/prayers", headers=a.h, json={"prayer": "fajr", "at": (utcnow() + timedelta(hours=3)).isoformat(),
                                                      "place": "Dakar", "side": "women", "me": "Awa"})
    assert meet.status_code == 200, meet.text
    client.post(f"/prayers/{meet.json()['id']}", headers=b.h, json={"action": "join", "side": "men", "me": "Badou"})
    dhikr = client.post("/dhikr", headers=a.h, json={"name": "Dhikr", "my_name": "Awa"}).json()["id"]
    client.post(f"/dhikr/{dhikr}", headers=b.h, json={"action": "join", "my_name": "Badou"})
    with SessionLocal() as db:
        db.add(Learner(manager_user_id=a.id, is_self=False, full_name="Enfant d'Awa", birth_date=utcnow().date()))
        db.commit()

    assert client.post("/me/delete", headers=a.h, json={"password": "non"}).status_code == 403
    r = client.post("/me/delete", headers=a.h, json={"password": "password123"})
    assert r.status_code == 204, r.text
    assert client.get("/me", headers=a.h).status_code == 401
    with SessionLocal() as db:
        u = db.get(User, a.id)
        assert (u.full_name, u.phone, u.password_hash, u.is_active) == ("Compte supprimé", None, None, False)
        c = db.get(Clip, clip)
        assert c.status == ClipStatus.REMOVED and c.title == "" and c.video_key is None
        assert not video.exists()
        assert db.get(ConnectProfile, a.id) is None and db.scalars(select(Learner)).first() is None
        assert db.get(Recital, rec.json()["id"]).status == RecitalStatus.CANCELLED
        assert db.get(Room, room).status == RoomStatus.ARCHIVED
        assert db.get(Circle, alone) is None
        for body in [x.body for x in db.scalars(select(Circle))] + [x.body for x in db.scalars(select(Gathering))]:
            assert str(a.id) not in str(body) and "Awa" not in str(body["members"])
    k = client.get(f"/khatm/{khatm}", headers=b.h).json()
    assert all(j["who"] == str(b.id) for j in k["juz"])
    assert client.get(f"/dhikr/{dhikr}", headers=b.h).json()["owner"] == str(b.id)
    assert client.get(f"/prayers/{meet.json()['id']}", headers=b.h).json()["phase"] == "cancelled"


def test_last_admin_stays_and_a_deleted_account_leaves_the_console(client):
    a, u = make_user(Role.PLATFORM_ADMIN), make_user(name="Parti")
    pw = {"password": "password123"}
    assert client.post("/me/delete", headers=a.h, json=pw).json()["detail"]["code"] == "last_admin"
    assert client.post("/me/delete", headers=u.h, json=pw).status_code == 204
    listed = client.get("/admin/users", headers=a.h, params={"include_demo": True}).json()
    assert str(u.id) not in [i["id"] for i in listed["items"]] and listed["total"] == 1
    assert client.post(f"/admin/users/{u.id}/reactivate", headers=a.h).status_code == 404
    make_user(Role.PLATFORM_ADMIN)
    assert client.post("/me/delete", headers=a.h, json=pw).status_code == 204


def test_deleting_gives_places_promises_and_auditions_back(client):
    w = build_world(client, capacity=1)
    committee = make_user(Role.COMMITTEE)
    rep, daara = approved_daara(client, committee)
    need = open_need(client, rep, committee, daara)
    a, b = make_user(name="Un"), make_user(name="Deux")
    for u in (a, b):
        assert apply(client, w, u).status_code == 201
    commit_close_draw(client, w)
    first = {u.id: client.get("/me/applications", headers=u.h).json()[0]["status"] for u in (a, b)}
    gone, stays = (a, b) if first[a.id] == "selected" else (b, a)
    assert client.post(f"/impact/needs/{need}/pledges", headers=gone.h, json={"amount_xof": 5000}).status_code == 201
    cid, _, _ = committee_competition(client)
    kid = candidate(client, gone, "Enfant Fictif", "Dakar", minor=True)
    sid = audition(client, gone, cid, kid, audition_file(440))
    process()
    assert client.post("/me/delete", headers=gone.h, json={"password": "password123"}).status_code == 204
    assert client.get("/me/applications", headers=stays.h).json()[0]["status"] == "selected"
    assert client.get(f"/impact/needs/{need}", headers=stays.h).json()["pledged_xof"] == 0
    with SessionLocal() as db:
        sub = db.get(Submission, sid)
        assert sub.status.value == "withdrawn" and sub.media.anon_path is None
        assert sub.candidate.full_name == "Compte supprimé" and sub.candidate.birth_date.month == 1
    # The daara stays with its needs and other people's promises, hidden until the committee finds someone.
    assert client.post("/me/delete", headers=rep.h, json={"password": "password123"}).status_code == 204
    assert client.get(f"/impact/needs/{need}", headers=stays.h).status_code == 404


def test_deleting_between_the_closing_and_the_draw(client):
    """The entries are frozen: the draw must still be verifiable, so the unnamed entry stays in it."""
    w = build_world(client, capacity=1)
    a = make_user()
    assert apply(client, w, a).status_code == 201
    run = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h).json()["run_id"]
    client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h)
    assert client.post("/me/delete", headers=a.h, json={"password": "password123"}).status_code == 204
    assert client.post(f"/allocation-runs/{run}/draw", headers=w.organizer2.h,
                       json={"public_entropy": "x" * 12}).status_code == 200


def test_an_account_without_a_password_is_deleted_with_a_code(client):
    phone = "+221770001122"
    code = client.post("/auth/otp/request", json={"phone": phone}).json()["simulated_code"]
    token = client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "Awa Fictive"}).json()
    h = {"Authorization": f"Bearer {token['access_token']}"}
    assert client.post("/me/delete", headers=h, json={}).json()["detail"]["code"] == "otp_invalid"
    r = client.post("/me/delete/code", headers=h)
    assert r.status_code == 202, r.text
    assert client.post("/me/delete", headers=h, json={"code": r.json()["simulated_code"]}).status_code == 204
    assert client.get("/me", headers=h).status_code == 401
    assert client.post("/me/delete/code", headers=make_user().h).status_code == 409  # has a password


def test_two_admins_leaving_at_once_and_a_write_behind_a_deletion(client):
    a, b, u = make_user(Role.PLATFORM_ADMIN), make_user(Role.PLATFORM_ADMIN), make_user()
    with ThreadPoolExecutor(2) as pool:
        done = sorted(pool.map(lambda x: client.post("/me/delete", headers=x.h, json={"password": "password123"})
                               .status_code, (a, b)))
        assert done == [204, 409]
        with SessionLocal() as db:  # a deletion under way
            row = db.get(User, u.id, with_for_update=True)
            late = pool.submit(client.patch, "/me", headers=u.h, json={"full_name": "Trop tard"})
            sleep(0.4)
            assert not late.done()
            row.is_active = False
            db.commit()
        assert late.result(timeout=10).status_code == 401
