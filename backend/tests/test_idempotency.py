from app.models import Role
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key


def test_same_key_replays_same_response(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    key = new_key()
    r1 = apply(client, w, a, party_size=2, key=key)
    r2 = apply(client, w, a, party_size=2, key=key)
    assert r1.status_code == 201 and r2.status_code == 201 and r1.json() == r2.json()


def test_same_key_different_body_is_rejected(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    key = new_key()
    apply(client, w, a, party_size=2, key=key)
    r = apply(client, w, a, party_size=3, key=key)
    assert r.status_code == 422 and r.json()["detail"]["code"] == "idempotency_key_reused"


def test_failed_request_does_not_burn_key(client):
    w = build_world(client, max_party_size=2)
    a = make_user(Role.LISTENER)
    key = new_key()
    assert apply(client, w, a, party_size=2, category="nope", key=key).status_code == 422
    assert apply(client, w, a, party_size=2, category="nope", key=key).status_code == 422  # re-executed, not replayed


def test_double_confirm_issues_tickets_once(client):
    w = build_world(client)
    a = make_user(Role.LISTENER)
    apply(client, w, a, party_size=3)
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    for _ in range(3):
        assert client.post(f"/applications/{app_id}/confirm", headers={**a.h, "Idempotency-Key": new_key()}).status_code == 200
    assert len(client.get("/me/tickets", headers=a.h).json()) == 3
