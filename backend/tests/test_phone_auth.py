"""Phase 2 increment 1: sign-up / sign-in by phone OTP, phone ownership, rate limits."""


def _request(client, phone):
    r = client.post("/auth/otp/request", json={"phone": phone})
    assert r.status_code == 202, r.text
    body = r.json()
    assert body["simulated"] is True and len(body["simulated_code"]) == 6
    return body["simulated_code"]


def _wrong(code):
    return "000000" if code != "000000" else "111111"


def test_sign_up_then_sign_in_by_phone(client):
    phone = "+221771000001"
    code = _request(client, phone)
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code})
    assert r.status_code == 422 and r.json()["detail"]["code"] == "full_name_required"
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "Awa Fictive",
                                              "preferred_language": "wo"})
    assert r.status_code == 200 and r.json()["is_new_user"] is True
    me = client.get("/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert me["phone"] == phone and me["phone_verified_at"] and me["preferred_language"] == "wo"
    assert [x["role"] for x in me["roles"]] == ["listener"]

    # code is single-use
    assert client.post("/auth/otp/verify", json={"phone": phone, "code": code}).status_code == 422
    code2 = _request(client, phone)
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code2})
    assert r.status_code == 200 and r.json()["is_new_user"] is False


def test_wrong_codes_lock_the_code(client):
    phone = "+221771000002"
    code = _request(client, phone)
    for _ in range(5):
        assert client.post("/auth/otp/verify", json={"phone": phone, "code": _wrong(code),
                                                     "full_name": "X Fictif"}).status_code == 422
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "X Fictif"})
    assert r.status_code == 422


def test_otp_request_is_rate_limited(client):
    phone = "+221771000003"
    codes = [client.post("/auth/otp/request", json={"phone": phone}).status_code for _ in range(4)]
    assert codes == [202, 202, 202, 429]


def test_proven_owner_gets_own_account_and_squatter_loses_the_number(client):
    phone = "+221771000004"
    client.post("/auth/register", json={"full_name": "Squatteur", "phone": "221 77 100 00 04",
                                        "email": "sq@example.com", "password": "password123"})
    old = client.post("/auth/login", json={"identifier": phone, "password": "password123"}).json()["access_token"]
    code = _request(client, phone)
    # code is checked first; holder learns a name is needed and the code stays valid
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code})
    assert r.status_code == 422 and r.json()["detail"]["code"] == "full_name_required"
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "Vraie Personne"})
    assert r.status_code == 200 and r.json()["is_new_user"] is True
    me = client.get("/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert me["full_name"] == "Vraie Personne" and me["phone"] == phone and me["phone_verified_at"]
    # the squatter keeps their email account, without the number, and their old session is revoked
    assert client.get("/me", headers={"Authorization": f"Bearer {old}"}).status_code == 401
    t = client.post("/auth/login", json={"identifier": "sq@example.com", "password": "password123"}).json()
    sq = client.get("/me", headers={"Authorization": f"Bearer {t['access_token']}"}).json()
    assert sq["phone"] is None


def test_sms_never_grants_staff_rights(client):
    from app.models import Role
    from tests.conftest import add_role

    phone = "+221771000005"
    r = client.post("/auth/register", json={"full_name": "Agent", "phone": phone, "password": "password123"})
    from tests.conftest import Actor
    add_role(Actor(r.json()["id"], ""), Role.ORGANIZER)
    code = _request(client, phone)
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "Intrus"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "account_needs_staff_review"


def test_no_existence_oracle_without_a_valid_code(client):
    client.post("/auth/register", json={"full_name": "Aa", "phone": "+221771000006", "password": "password123"})
    for phone in ("+221771000006", "+221771000007"):
        r = client.post("/auth/otp/verify", json={"phone": phone, "code": "123456"})
        assert r.status_code == 422 and r.json()["detail"]["code"] == "otp_invalid"


def test_phone_spellings_are_one_identity(client):
    client.post("/auth/register", json={"full_name": "Aa", "phone": "00221771000008", "password": "password123"})
    r = client.post("/auth/register", json={"full_name": "Bb", "phone": "+221 77 100-00-08", "password": "password123"})
    assert r.status_code == 409
    assert client.post("/auth/login", json={"identifier": "221771000008", "password": "password123"}).status_code == 200


def test_sign_in_codes_are_redacted_after_delivery(client):
    from sqlalchemy import text

    from app.db import SessionLocal, engine
    from app.services.notifications import dispatch_outbox

    _request(client, "+221771000009")
    with SessionLocal() as db:
        dispatch_outbox(db)
    with engine.connect() as c:
        payloads = c.execute(text("SELECT payload FROM notification_outbox WHERE template='sign_in_code'")).scalars().all()
    assert payloads and all(p["code"] == "[redacted]" for p in payloads)


def test_login_brute_force_is_rate_limited(client):
    client.post("/auth/register", json={"full_name": "Personne", "email": "p@example.com", "password": "password123"})
    codes = [client.post("/auth/login", json={"identifier": "p@example.com", "password": "wrong-pass"}).status_code
             for _ in range(11)]
    assert codes[:10] == [401] * 10 and codes[10] == 429


def test_e164_required(client):
    assert client.post("/auth/otp/request", json={"phone": "12345"}).status_code == 422


def test_senegal_national_number_gets_221():
    from app.phone import normalize_phone

    assert normalize_phone("77 123 45 67") == "+221771234567"
    assert normalize_phone("221771234567") == "+221771234567"
    assert normalize_phone("0033612345678") == "+33612345678"


def test_new_code_retires_previous_one(client):
    phone = "+221771000010"
    first = _request(client, phone)
    second = _request(client, phone)
    if first != second:
        r = client.post("/auth/otp/verify", json={"phone": phone, "code": first, "full_name": "Aa Bb"})
        assert r.status_code == 422
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": second, "full_name": "Aa Bb"})
    assert r.status_code == 200


def test_concurrent_wrong_guesses_cannot_exceed_five(client):
    import threading
    from concurrent.futures import ThreadPoolExecutor

    from fastapi.testclient import TestClient
    from sqlalchemy import text

    from app.db import engine
    from app.main import app

    phone = "+221771000011"
    code = _request(client, phone)
    wrong = _wrong(code)
    barrier = threading.Barrier(8)

    def guess(i):
        barrier.wait()
        c = TestClient(app)
        return c.post("/auth/otp/verify", json={"phone": phone, "code": wrong, "full_name": "Aa Bb"}).status_code

    with ThreadPoolExecutor(8) as pool:
        list(pool.map(guess, range(8)))
    with engine.connect() as c:
        attempts = c.execute(text("SELECT max(attempts) FROM phone_otps WHERE phone = :p"), {"p": phone}).scalar()
    assert attempts == 5
    assert client.post("/auth/otp/verify", json={"phone": phone, "code": code, "full_name": "Aa Bb"}).status_code == 422
