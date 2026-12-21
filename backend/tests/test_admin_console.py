"""Admin cockpit: overview of the whole platform, account controls, voice-command log."""

from app.db import SessionLocal
from app.models import AuditLog, Role, User
from tests.conftest import make_user


def test_overview_counts_real_people_and_logs_the_read(client):
    admin = make_user(Role.PLATFORM_ADMIN, name="Admin")
    make_user(Role.LISTENER, name="Ami Inscrit")
    with SessionLocal() as db:
        db.add(User(full_name="Démo", email="x1@demo.nafar.test"))
        db.commit()

    r = client.get("/admin/overview", headers=admin.h)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["users_total"] == 2 and body["users_24h"] == 2
    assert len(body["signups_14d"]) == 14 and body["signups_14d"][-1]["count"] == 2
    assert body["recent_signups"][0]["full_name"] in {"Admin", "Ami Inscrit"}
    assert "Démo" not in [u["full_name"] for u in body["recent_signups"]]
    assert set(body["queues"]) == {"venues", "teachers", "daaras", "videos", "reports"}
    assert client.get("/admin/overview", headers=admin.h).status_code == 200  # auto-refresh: logged once
    with SessionLocal() as db:
        assert db.query(AuditLog).filter(AuditLog.action == "admin.overview_viewed").count() == 1
    assert "admin.overview_viewed" not in [a["action"] for a in client.get("/admin/overview", headers=admin.h).json()["activity"]]


def test_only_platform_admins_open_the_cockpit(client):
    for role in (Role.LISTENER, Role.COMMITTEE):
        u = make_user(role)
        assert client.get("/admin/overview", headers=u.h).status_code == 403
        assert client.post("/admin/voice-log", headers=u.h, json={"transcript": "x", "intent": "y"}).status_code == 403


def test_suspend_blocks_sign_in_and_open_sessions_then_reactivate(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    friend = make_user(Role.LISTENER)
    assert client.get("/me", headers=friend.h).status_code == 200

    r = client.post(f"/admin/users/{friend.id}/suspend", headers=admin.h, json={"reason": "test"})
    assert r.status_code == 200 and r.json()["is_active"] is False
    assert client.get("/me", headers=friend.h).status_code == 401
    with SessionLocal() as db:
        email = db.get(User, friend.id).email
    assert client.post("/auth/login", json={"identifier": email, "password": "password123"}).status_code == 401

    r = client.post(f"/admin/users/{friend.id}/reactivate", headers=admin.h)
    assert r.status_code == 200 and r.json()["is_active"] is True
    assert client.post("/auth/login", json={"identifier": email, "password": "password123"}).status_code == 200
    with SessionLocal() as db:
        actions = {a.action for a in db.query(AuditLog).filter(AuditLog.entity_id == str(friend.id))}
    assert {"user.suspended", "user.reactivated"} <= actions


def test_admin_cannot_suspend_self_or_another_admin(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    other = make_user(Role.PLATFORM_ADMIN)
    assert client.post(f"/admin/users/{admin.id}/suspend", headers=admin.h).status_code == 403
    assert client.post(f"/admin/users/{other.id}/suspend", headers=admin.h).status_code == 409


def test_revoke_role_but_not_committee_roles(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    friend = make_user(Role.LISTENER)
    r = client.post("/admin/roles", headers=admin.h, json={"user_id": str(friend.id), "role": "media_team"})
    assert r.status_code == 201, r.text
    role_id = r.json()["id"]
    assert client.delete(f"/admin/roles/{role_id}", headers=admin.h).status_code == 204
    users = client.get("/admin/users", headers=admin.h).json()["items"]
    roles = next(u["roles"] for u in users if u["id"] == str(friend.id))
    assert [x["role"] for x in roles] == ["listener"] and roles[0]["id"]

    juror = make_user(Role.JUROR)
    jr = next(u["roles"][0]["id"] for u in client.get("/admin/users", headers=admin.h).json()["items"]
              if u["id"] == str(juror.id))
    assert client.delete(f"/admin/roles/{jr}", headers=admin.h).status_code == 409
    own = next(u["roles"][0]["id"] for u in client.get("/admin/users", headers=admin.h).json()["items"]
               if u["id"] == str(admin.id))
    assert client.delete(f"/admin/roles/{own}", headers=admin.h).status_code == 403


def test_voice_commands_are_logged(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    r = client.post("/admin/voice-log", headers=admin.h, json={"transcript": "ouvre les inscrits", "intent": "open:/users"})
    assert r.status_code == 204
    with SessionLocal() as db:
        row = db.query(AuditLog).filter(AuditLog.action == "admin.voice_command").one()
        assert row.data == {"transcript": "ouvre les inscrits", "intent": "open:/users"}
