"""Platform admins see everyone who signed up; demo accounts are left out of the counts."""

from app.db import SessionLocal
from app.models import AuditLog, Role, User
from tests.conftest import make_user
from tests.test_connect import member


def test_admin_lists_signups_newest_first(client):
    admin = make_user(Role.PLATFORM_ADMIN, name="Admin")
    member(client, "Awa Fall", region="Thiès")
    with SessionLocal() as db:
        db.add(User(full_name="Moussa Démo", email="talent9@demo.nafar.test"))
        db.commit()

    r = client.get("/admin/users", headers=admin.h)
    assert r.status_code == 200, r.text
    body = r.json()
    names = [u["full_name"] for u in body["items"]]
    assert "Awa Fall" in names and "Moussa Démo" not in names
    assert body["total"] == body["matching"] == len(body["items"]) and body["last_24h"] == body["total"]
    awa = next(u for u in body["items"] if u["full_name"] == "Awa Fall")
    assert awa["region"] == "Thiès" and awa["country"] == "SN" and awa["roles"][0]["role"] == "listener"
    times = [u["created_at"] for u in body["items"]]
    assert times == sorted(times, reverse=True)

    found = client.get("/admin/users", params={"q": "awa"}, headers=admin.h).json()
    assert [u["full_name"] for u in found["items"]] == ["Awa Fall"] and found["matching"] == 1
    with_demo = client.get("/admin/users", params={"include_demo": True}, headers=admin.h).json()
    assert any(u["demo"] for u in with_demo["items"]) and with_demo["total"] == body["total"]
    with SessionLocal() as db:
        assert db.query(AuditLog).filter(AuditLog.action == "users.listed").count() == 3


def test_only_platform_admins_see_the_list(client):
    for role in (Role.LISTENER, Role.COMMITTEE, Role.ORGANIZER):
        u = make_user(role)
        assert client.get("/admin/users", headers=u.h).status_code == 403
    assert client.get("/admin/users").status_code == 401
