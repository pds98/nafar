"""Every SMS exists in every app language, renders with its parameters, and goes out in the
recipient's language. International numbers (e.g. Canada +1) sign in like Senegalese ones."""

import string

from sqlalchemy import select

from app.db import SessionLocal
from app.models import NotificationOutbox, User
from app.services.notifications import dispatch_outbox
from app.sms_templates import LANGUAGES, TEMPLATES, render


def test_every_template_in_every_language_with_same_fields():
    for name, texts in TEMPLATES.items():
        assert set(texts) == set(LANGUAGES), name
        fields = {f for _, f, _, _ in string.Formatter().parse(texts["fr"]) if f}
        for lang, text in texts.items():
            assert {f for _, f, _, _ in string.Formatter().parse(text) if f} == fields, (name, lang)
            payload = {f: "X" for f in fields}
            assert "X" in render(name, lang, payload) or not fields


def test_unknown_language_falls_back_to_french():
    assert render("sign_in_code", "ff", {"code": "123456"}) == render("sign_in_code", "fr", {"code": "123456"})


def test_canadian_number_signs_up_and_sms_uses_app_language(client):
    r = client.post("/auth/otp/request", json={"phone": "+1 (514) 555-0123", "language": "en"})
    assert r.status_code == 202, r.text
    code = r.json()["simulated_code"]
    with SessionLocal() as db:
        row = db.scalars(select(NotificationOutbox).where(NotificationOutbox.phone == "+15145550123")).one()
        assert row.payload["lang"] == "en"

    r = client.post("/auth/otp/verify", json={"phone": "+15145550123", "code": code,
                                              "full_name": "Test Canada", "preferred_language": "en"})
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        user = db.scalars(select(User).where(User.phone == "+15145550123")).one()
        assert user.phone_verified_at is not None and user.preferred_language == "en"
        assert dispatch_outbox(db) >= 1


def test_existing_account_gets_sms_in_its_own_language(client):
    r = client.post("/auth/otp/request", json={"phone": "+33612345678", "language": "ar"})
    code = r.json()["simulated_code"]
    client.post("/auth/otp/verify", json={"phone": "+33612345678", "code": code,
                                          "full_name": "Test France", "preferred_language": "wo"})
    client.post("/auth/otp/request", json={"phone": "+33612345678", "language": "en"})
    with SessionLocal() as db:
        rows = db.scalars(select(NotificationOutbox).where(NotificationOutbox.phone == "+33612345678")
                          .order_by(NotificationOutbox.created_at)).all()
        assert [r.payload["lang"] for r in rows] == ["ar", "wo"]


def test_broken_row_is_marked_failed_and_does_not_block_others(client):
    from app.services.notifications import notify_phone
    with SessionLocal() as db:
        notify_phone(db, "+221770000001", "sign_in_code")  # missing {code}
        notify_phone(db, "+221770000002", "sign_in_code", code="123456")
        db.commit()
        assert dispatch_outbox(db) == 2
        rows = {r.phone: r.status for r in db.scalars(select(NotificationOutbox)).all()}
    assert rows == {"+221770000001": "failed", "+221770000002": "simulated_sent"}
