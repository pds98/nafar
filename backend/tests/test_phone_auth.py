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


def test_phone_owner_claims_account_squatted_by_password_signup(client):
    phone = "+221771000004"
    client.post("/auth/register", json={"full_name": "Squatteur", "phone": phone, "email": "sq@example.com",
                                        "password": "password123"})
    old = client.post("/auth/login", json={"identifier": phone, "password": "password123"}).json()["access_token"]
    code = _request(client, phone)
    r = client.post("/auth/otp/verify", json={"phone": phone, "code": code})
    assert r.status_code == 200 and r.json()["is_new_user"] is False
    assert client.get("/me", headers={"Authorization": f"Bearer {old}"}).status_code == 401
    assert client.post("/auth/login", json={"identifier": "sq@example.com", "password": "password123"}).status_code == 401
    me = client.get("/me", headers={"Authorization": f"Bearer {r.json()['access_token']}"}).json()
    assert me["phone_verified_at"] and me["email"] is None


def test_login_brute_force_is_rate_limited(client):
    client.post("/auth/register", json={"full_name": "Personne", "email": "p@example.com", "password": "password123"})
    codes = [client.post("/auth/login", json={"identifier": "p@example.com", "password": "wrong-pass"}).status_code
             for _ in range(11)]
    assert codes[:10] == [401] * 10 and codes[10] == 429


def test_e164_required(client):
    assert client.post("/auth/otp/request", json={"phone": "771234567"}).status_code == 422
