"""Forgotten password: codes by e-mail or SMS, codes given by an admin, limits and ownership."""

import smtplib
from datetime import timedelta

import pytest

from app import email_templates
from app.config import Settings, _check_providers, get_settings
from app.db import SessionLocal
from app.models import NotificationOutbox, PasswordReset, Role, RoleAssignment, ScopeType, User, utcnow
from app.providers import email as email_provider
from app.security import create_access_token, hash_password
from app.services.notifications import dispatch_outbox
from app.sms_templates import LANGUAGES
from tests.conftest import add_role, make_user

NEW = "nouveau-mot-2026"


def account(phone=None, email=None, verified=False, lang="fr"):
    with SessionLocal() as db:
        u = User(full_name="Awa Fictive", phone=phone, email=email, password_hash=hash_password("ancien-mot"),
                 preferred_language=lang, phone_verified_at=utcnow() if verified else None)
        u.roles.append(RoleAssignment(role=Role.LISTENER, scope_type=ScopeType.PLATFORM))
        db.add(u)
        db.commit()
        return u.id


def forgot(client, identifier):
    r = client.post("/auth/password/forgot", json={"identifier": identifier})
    assert r.status_code == 202, r.text
    return r.json()


def reset(client, identifier, code, password=NEW):
    return client.post("/auth/password/reset", json={"identifier": identifier, "code": code, "new_password": password})


def wrong(code):
    return "000000" if code != "000000" else "111111"


class FakeSmtp:
    sent: list = []
    error: Exception | None = None

    def __init__(self, host, port, timeout=None):
        self.tls = False

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def starttls(self, context=None):
        self.tls = True

    def login(self, user, password):
        assert self.tls, "password sent in clear"

    def send_message(self, msg):
        if FakeSmtp.error:
            raise FakeSmtp.error
        FakeSmtp.sent.append(msg)


@pytest.fixture
def smtp(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "smtp_host", "smtp.example.test")
    monkeypatch.setattr(s, "smtp_user", "nafar@example.test")
    monkeypatch.setattr(s, "smtp_password", "secret")
    monkeypatch.setattr(email_provider.smtplib, "SMTP", FakeSmtp)
    FakeSmtp.sent, FakeSmtp.error = [], None
    return FakeSmtp


def test_reset_by_email_signs_in_and_ends_old_sessions(client, smtp):
    uid = account(email="awa@example.test", lang="en")
    old = {"Authorization": f"Bearer {create_access_token(uid)}"}
    assert client.get("/me", headers=old).status_code == 200

    out = forgot(client, " AWA@example.test ")
    assert out == {"channel": "email", "delivery_available": True, "simulated_code": None}
    with SessionLocal() as db:
        dispatch_outbox(db)
        row = db.query(NotificationOutbox).one()
        assert row.status == "sent" and row.payload["code"] == "[redacted]"
        code_row = db.query(PasswordReset).one()
    msg = smtp.sent[0]
    code = msg["Subject"][-6:]
    assert msg["To"] == "awa@example.test" and code.isdigit() and code in msg.get_content()
    assert "new NAFAR password" in msg.get_content() and code not in code_row.code_hash

    r = reset(client, "awa@example.test", code)
    assert r.status_code == 200, r.text
    assert client.get("/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).status_code == 200
    assert client.get("/me", headers=old).status_code == 401
    login = {"identifier": "awa@example.test"}
    assert client.post("/auth/login", json={**login, "password": NEW}).status_code == 200
    assert client.post("/auth/login", json={**login, "password": "ancien-mot"}).status_code == 401
    assert reset(client, "awa@example.test", code).status_code == 422  # single use


def test_unknown_account_gets_the_same_answer(client, smtp):
    account(email="known@example.test")
    assert forgot(client, "known@example.test") == forgot(client, "nobody@example.test")
    with SessionLocal() as db:
        assert db.query(PasswordReset).count() == 1
    r = reset(client, "nobody@example.test", "123456")
    assert r.status_code == 422 and r.json()["detail"]["code"] == "otp_invalid"


def test_nothing_is_promised_or_stored_while_email_is_off(client, monkeypatch):
    account(email="awa@example.test")
    monkeypatch.setattr(get_settings(), "env", "staging")
    assert forgot(client, "awa@example.test") == {"channel": "email", "delivery_available": False,
                                                  "simulated_code": None}
    with SessionLocal() as db:
        assert db.query(PasswordReset).count() == 0 and db.query(NotificationOutbox).count() == 0


def test_code_dies_after_five_tries_newer_code_or_time(client):
    account(phone="+221771000101", verified=True)
    code = forgot(client, "77 100 01 01")["simulated_code"]
    for _ in range(5):
        assert reset(client, "+221771000101", wrong(code)).status_code == 422
    assert reset(client, "+221771000101", code).status_code == 422

    account(email="b@example.test")
    first = forgot(client, "b@example.test")["simulated_code"]
    second = forgot(client, "b@example.test")["simulated_code"]
    if first != second:
        assert reset(client, "b@example.test", first).status_code == 422
    with SessionLocal() as db:
        db.query(PasswordReset).update({"expires_at": utcnow() - timedelta(seconds=1)})
        db.commit()
    assert reset(client, "b@example.test", second).status_code == 422
    assert client.post("/auth/password/forgot", json={"identifier": "b@example.test"}).status_code == 202
    assert client.post("/auth/password/forgot", json={"identifier": "b@example.test"}).status_code == 429


def test_sms_never_opens_an_account_whose_number_is_not_proven(client):
    account(phone="+221771000102", email="owner@example.test")  # anyone could have typed this number
    forgot(client, "+221771000102")
    with SessionLocal() as db:
        assert db.query(PasswordReset).count() == 0

    uid = account(phone="+221771000103")  # only reachable through this number: the SMS proves it
    code = forgot(client, "+221771000103")["simulated_code"]
    assert reset(client, "+221771000103", code).status_code == 200
    with SessionLocal() as db:
        assert db.get(User, uid).phone_verified_at is not None


def test_admin_gives_a_code(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    uid = account(phone="+221771000104")
    url = f"/admin/users/{uid}/reset-code"
    assert client.post(url, headers=make_user(Role.ORGANIZER).h).status_code == 403
    r = client.post(url, headers=admin.h)
    assert r.status_code == 201, r.text
    code = r.json()["code"]
    other = forgot(client, "+221771000104")["simulated_code"]  # does not cancel the admin's code
    assert reset(client, "+221771000104", code).status_code == 200
    assert reset(client, "+221771000104", other).status_code == 422  # the password changed: all codes die
    with SessionLocal() as db:
        assert db.get(User, uid).phone_verified_at is None  # an admin code proves nothing about the phone


def test_admin_code_refused_for_protected_or_suspended_accounts(client):
    admin = make_user(Role.PLATFORM_ADMIN)
    assert client.post(f"/admin/users/{admin.id}/reset-code", headers=admin.h).status_code == 403
    for role in (Role.PLATFORM_ADMIN, Role.COMMITTEE, Role.JUROR):
        target = make_user(Role.LISTENER)
        add_role(target, role)
        assert client.post(f"/admin/users/{target.id}/reset-code", headers=admin.h).status_code == 409
    u = make_user(Role.LISTENER)
    code = client.post(f"/admin/users/{u.id}/reset-code", headers=admin.h).json()["code"]
    client.post(f"/admin/users/{u.id}/suspend", headers=admin.h)
    assert client.post(f"/admin/users/{u.id}/reset-code", headers=admin.h).status_code == 409
    with SessionLocal() as db:
        email = db.get(User, u.id).email
    assert reset(client, email, code).status_code == 422


def test_owner_claiming_the_number_cancels_earlier_codes(client):
    phone = "+221771000105"
    uid = account(phone=phone)
    admin = make_user(Role.PLATFORM_ADMIN)
    code = client.post(f"/admin/users/{uid}/reset-code", headers=admin.h).json()["code"]
    otp = client.post("/auth/otp/request", json={"phone": phone}).json()["simulated_code"]
    assert client.post("/auth/otp/verify", json={"phone": phone, "code": otp}).status_code == 200
    assert reset(client, phone, code).status_code == 422


def test_smtp_errors_retry_or_fail(client, smtp):
    account(email="x@example.test")
    for error, status in ((smtplib.SMTPAuthenticationError(535, b"no"), "queued"),
                          (smtplib.SMTPRecipientsRefused({"x@example.test": (550, b"unknown x@example.test")}),
                           "failed")):
        smtp.error = error
        with SessionLocal() as db:
            db.query(NotificationOutbox).delete()
            db.commit()
        forgot(client, "x@example.test")
        with SessionLocal() as db:
            dispatch_outbox(db)
            row = db.query(NotificationOutbox).one()
            assert row.status == status and "x@example" not in row.last_error


def test_email_templates_and_settings():
    for texts in email_templates.TEMPLATES.values():
        assert set(texts) == set(LANGUAGES)
        for lang in LANGUAGES:
            subject, text = email_templates.render("password_reset_code", lang, {"code": "123456"})
            assert "123456" in subject and "123456" in text
    with pytest.raises(RuntimeError, match="NAFAR_SMTP_PASSWORD"):
        _check_providers(Settings(smtp_host="smtp.example.test", smtp_user="a@example.test"))
