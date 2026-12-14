"""Pilot providers: SMS routing and retries, bot check, object storage, Cloudflare Stream.

No test reaches a real provider: HTTP calls go to httpx mock transports or fakes.
"""

import base64
import json
from pathlib import Path
from urllib.parse import parse_qs

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import select
from sqlalchemy import update as sa_update

from app.config import Settings, _check_providers, get_settings, sms_routes
from app.db import SessionLocal
from app.models import AuditLog, NotificationOutbox
from app.providers import captcha
from app.providers import sms as sms_mod
from app.providers import storage as storage_mod
from app.providers import stream as stream_mod
from app.providers.sms import OrangeSms, PermanentSmsError, SmsRouter, TransientSmsError, TwilioSms
from app.services.notifications import MAX_ATTEMPTS, dispatch_outbox, notify_phone
from tests.conftest import make_user
from tests.helpers import build_world
from tests.test_live import _session


@pytest.fixture
def settings(monkeypatch):
    s = get_settings()

    def set_(**kw):
        for k, v in kw.items():
            monkeypatch.setattr(s, k, v)
    return set_


@pytest.fixture(autouse=True)
def reset_providers():
    yield
    sms_mod.set_router(None)
    storage_mod.set_storage(None)
    stream_mod.set_stream(None)


# ------------------------------------------------------------------ SMS
class FakeSms:
    def __init__(self, name, fail=None):
        self.name, self.fail, self.sent = name, fail, []

    def send(self, to, text):
        if self.fail:
            raise self.fail
        self.sent.append((to, text))
        return f"{self.name}-{len(self.sent)}"


def _real_router(**providers):
    r = SmsRouter(providers)
    r.simulated = False
    r.routes = sms_routes(Settings(sms_routes="+221:orange,*:twilio"))
    sms_mod.set_router(r)
    return r


def test_each_number_goes_to_its_provider_and_codes_are_redacted(client):
    orange, twilio = FakeSms("orange"), FakeSms("twilio")
    _real_router(orange=orange, twilio=twilio)
    with SessionLocal() as db:
        notify_phone(db, "+221771234567", "sign_in_code", code="111111")
        notify_phone(db, "+15145550123", "sign_in_code", lang="en", code="222222")
        db.commit()
        assert dispatch_outbox(db) == 2
        rows = {r.phone: r for r in db.scalars(select(NotificationOutbox)).all()}
    assert [to for to, _ in orange.sent] == ["+221771234567"] and "111111" in orange.sent[0][1]
    assert [to for to, _ in twilio.sent] == ["+15145550123"] and "222222" in twilio.sent[0][1]
    for r in rows.values():
        assert r.status == "sent" and r.payload["code"] == "[redacted]" and r.attempts == 1 and r.sent_at
    assert rows["+221771234567"].provider_ref == "orange-1"


def test_outages_are_retried_then_given_up_and_refused_numbers_fail_at_once(client):
    flaky = FakeSms("twilio", fail=TransientSmsError("503"))
    _real_router(twilio=flaky, orange=FakeSms("orange", fail=PermanentSmsError("invalid number")))
    with SessionLocal() as db:
        notify_phone(db, "+15145550123", "sign_in_code", code="222222")
        notify_phone(db, "+221770000000", "sign_in_code", code="333333")
        db.commit()
        dispatch_outbox(db)
        rows = {r.phone: r for r in db.scalars(select(NotificationOutbox)).all()}
        assert rows["+15145550123"].status == "queued" and rows["+15145550123"].payload["code"] == "222222"
        assert rows["+221770000000"].status == "failed" and rows["+221770000000"].payload["code"] == "[redacted]"
        row = rows["+15145550123"]
        assert row.next_attempt_at is not None
        assert dispatch_outbox(db) == 0  # waits before retrying: outages rarely last seconds
        for _ in range(MAX_ATTEMPTS):
            db.execute(sa_update(NotificationOutbox).values(next_attempt_at=None))
            db.commit()
            dispatch_outbox(db)
        db.expire_all()
        row = db.scalars(select(NotificationOutbox).where(NotificationOutbox.phone == "+15145550123")).one()
    assert row.status == "failed" and row.attempts == MAX_ATTEMPTS and row.payload["code"] == "[redacted]"
    assert "503" in row.last_error


class Boom:
    name = "twilio"

    def send(self, to, text):
        raise RuntimeError("provider returned something odd")


def test_an_unexpected_provider_error_does_not_resend_what_was_already_sent(client):
    ok = FakeSms("orange")
    _real_router(orange=ok, twilio=Boom())
    with SessionLocal() as db:
        notify_phone(db, "+221771234567", "sign_in_code", code="111111")
        notify_phone(db, "+15145550123", "sign_in_code", code="222222")
        db.commit()
        assert dispatch_outbox(db) == 2
        rows = {r.phone: r for r in db.scalars(select(NotificationOutbox)).all()}
    assert rows["+221771234567"].status == "sent"
    assert rows["+15145550123"].status == "queued" and rows["+15145550123"].last_error == "unexpected RuntimeError"
    with SessionLocal() as db:
        dispatch_outbox(db)
    assert len(ok.sent) == 1  # the Senegalese SMS went out once


def test_a_reclaimed_row_belongs_to_its_new_sender_and_crash_loops_stop(client):
    from datetime import timedelta

    from app.services import notifications as n

    twilio = FakeSms("twilio")
    _real_router(twilio=twilio)
    with SessionLocal() as db:
        notify_phone(db, "+15145550123", "sign_in_code", code="222222")
        db.commit()
        claimed, _, first_claim = n._claim(db, 10)  # worker A claims, then stalls
        assert len(claimed) == 1
        db.execute(sa_update(NotificationOutbox).values(claimed_at=first_claim - n.SEND_LEASE - timedelta(seconds=1)))
        db.commit()
        dispatch_outbox(db)  # worker B takes over after the lease and sends
        row = db.scalars(select(NotificationOutbox)).one()
        assert row.status == "sent" and row.attempts == 2
        n._record(db, row.id, first_claim, "failed", None, "late")  # A wakes up: ignored
        db.expire_all()
        assert db.scalars(select(NotificationOutbox)).one().status == "sent"

        notify_phone(db, "+15145550124", "sign_in_code", code="333333")
        db.commit()
        stuck = db.scalars(select(NotificationOutbox).where(NotificationOutbox.phone == "+15145550124")).one()
        stuck.attempts = n.MAX_ATTEMPTS  # three crashes mid-send
        db.commit()
        dispatch_outbox(db)
        db.expire_all()
        stuck = db.scalars(select(NotificationOutbox).where(NotificationOutbox.phone == "+15145550124")).one()
    assert stuck.status == "failed" and stuck.last_error == "max_attempts" and stuck.payload["code"] == "[redacted]"
    assert [to for to, _ in twilio.sent] == ["+15145550123"]


def test_routes_are_checked_and_ordered():
    assert sms_routes(Settings(sms_routes="*:twilio, +221:orange, +2217:twilio")) == [
        ("+2217", "twilio"), ("+221", "orange"), ("*", "twilio")]
    for bad in ("+221:sinch", "221:orange", "orange"):
        with pytest.raises(RuntimeError):
            sms_routes(Settings(sms_routes=bad))


def test_twilio_request_and_errors():
    seen = []

    def handler(req: httpx.Request):
        seen.append(req)
        to = parse_qs(req.content.decode())["To"][0]
        if to == "+10000000000":
            return httpx.Response(400, json={"code": 21211, "message": "invalid To"})
        if to == "+10000000001":
            return httpx.Response(503)
        if to == "+10000000002":
            return httpx.Response(401, json={"code": 20003, "message": "Authenticate"})
        return httpx.Response(201, json={"sid": "SM123"})

    t = TwilioSms(httpx.Client(transport=httpx.MockTransport(handler)))
    t.sid, t.token, t.service = "AC1", "secret", "MG1"
    assert t.send("+15145550123", "Bonjour") == "SM123"
    form = parse_qs(seen[0].content.decode())
    assert seen[0].url.path == "/2010-04-01/Accounts/AC1/Messages.json"
    assert form == {"To": ["+15145550123"], "Body": ["Bonjour"], "MessagingServiceSid": ["MG1"]}
    assert seen[0].headers["authorization"] == "Basic " + base64.b64encode(b"AC1:secret").decode()
    with pytest.raises(PermanentSmsError) as refused:
        t.send("+10000000000", "x")
    assert str(refused.value) == "twilio 400 code=21211"  # never the provider's text (it quotes the number)
    with pytest.raises(TransientSmsError):
        t.send("+10000000001", "x")
    with pytest.raises(TransientSmsError):  # bad or rotated credentials: kept for retry, not failed
        t.send("+10000000002", "x")


def test_orange_fetches_one_token_and_only_sends_to_senegal():
    calls = []

    def handler(req: httpx.Request):
        calls.append(req)
        if req.url.path == "/oauth/v3/token":
            return httpx.Response(200, json={"access_token": "tok", "expires_in": 3600})
        body = json.loads(req.content)["outboundSMSMessageRequest"]
        assert body["address"] == "tel:+221771234567" and body["senderName"] == "NAFAR"
        return httpx.Response(201, json={"outboundSMSMessageRequest": {
            "resourceURL": "https://api.orange.com/smsmessaging/v1/outbound/x/requests/abc123"}})

    o = OrangeSms(httpx.Client(transport=httpx.MockTransport(handler)))
    o.cid, o.secret, o.sender, o.sender_name = "id", "pw", "tel:+2210000", "NAFAR"
    assert o.send("+221771234567", "Salaam") == "abc123"
    assert o.send("+221771234567", "Salaam") == "abc123"
    assert [c.url.path for c in calls].count("/oauth/v3/token") == 1
    assert calls[1].url.raw_path.startswith(b"/smsmessaging/v1/outbound/tel%3A%2B2210000/requests")
    assert calls[1].headers["authorization"] == "Bearer tok"
    with pytest.raises(PermanentSmsError):
        o.send("+15145550123", "x")


def test_real_providers_need_their_settings():
    with pytest.raises(RuntimeError, match="NAFAR_TWILIO_ACCOUNT_SID"):
        _check_providers(Settings(sms_simulated=False))
    with pytest.raises(RuntimeError, match="NAFAR_TURNSTILE_SECRET"):
        _check_providers(Settings(env="staging", sms_simulated=False, twilio_account_sid="a", twilio_auth_token="b",
                                  twilio_from="+1"))
    with pytest.raises(RuntimeError, match="NAFAR_CLOUDFLARE_ACCOUNT_ID"):
        _check_providers(Settings(streaming_simulated=False))
    with pytest.raises(RuntimeError, match="NAFAR_S3_BUCKET"):
        _check_providers(Settings(storage_backend="s3"))
    with pytest.raises(RuntimeError, match="NAFAR_SMS_ROUTES is empty"):
        _check_providers(Settings(sms_simulated=False, sms_routes=" , "))
    with pytest.raises(RuntimeError, match="RETENTION"):
        _check_providers(Settings(stream_retention_days=-1))
    _check_providers(Settings())  # everything simulated: nothing required


def test_the_signing_key_is_accepted_as_cloudflare_returns_it_or_as_plain_pem():
    from app.providers.stream import load_signing_key

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption())
    assert load_signing_key(base64.b64encode(pem).decode()).key_size == 2048
    assert load_signing_key(pem.decode()).key_size == 2048
    with pytest.raises(RuntimeError):
        load_signing_key("not a key")


def test_a_replaced_sign_in_code_is_never_sent(client):
    twilio = FakeSms("twilio")
    _real_router(twilio=twilio)
    client.post("/auth/otp/request", json={"phone": "+15145550123"})
    client.post("/auth/otp/request", json={"phone": "+15145550123"})
    with SessionLocal() as db:
        statuses = [r.status for r in db.scalars(select(NotificationOutbox).order_by(NotificationOutbox.created_at))]
        assert statuses == ["cancelled", "queued"]
        assert all(r.payload["code"] == "[redacted]" for r in db.scalars(select(NotificationOutbox).where(
            NotificationOutbox.status == "cancelled")))
        dispatch_outbox(db)
    assert len(twilio.sent) == 1


def test_dispatch_endpoints_say_whether_sms_are_real(client, settings):
    from app.models import Role

    admin = make_user(Role.PLATFORM_ADMIN)
    assert client.post("/admin/jobs/dispatch-notifications", headers=admin.h).json()["simulated"] is True
    settings(sms_simulated=False)
    _real_router(twilio=FakeSms("twilio"))
    assert client.post("/admin/jobs/dispatch-notifications", headers=admin.h).json()["simulated"] is False


# ------------------------------------------------------------------ bot check
def test_sign_in_sms_needs_the_bot_check_once_configured(client, settings, monkeypatch):
    assert client.get("/config/public").json()["captcha_required"] is False
    assert client.get("/captcha").status_code == 404
    settings(turnstile_secret="sec", turnstile_site_key="0x4AAA")
    cfg = client.get("/config/public").json()
    assert cfg["captcha_required"] and cfg["captcha_site_key"] == "0x4AAA"
    page = client.get("/captcha", params={"lang": "wo"})
    assert page.status_code == 200 and 'data-sitekey="0x4AAA"' in page.text and 'data-language="fr"' in page.text
    csp = page.headers["content-security-policy"]
    assert "challenges.cloudflare.com" in csp and "frame-ancestors 'none'" in csp
    assert page.headers["x-frame-options"] == "DENY" and "parent.postMessage" not in page.text

    tokens = []

    def fake_verify(token, ip, client=None):
        tokens.append(token)
        return token == "good"
    monkeypatch.setattr(captcha, "verify", fake_verify)
    r = client.post("/auth/otp/request", json={"phone": "+15145550123"})
    assert r.status_code == 422 and r.json()["detail"]["code"] == "captcha_failed"
    r = client.post("/auth/otp/request", json={"phone": "+15145550123", "captcha_token": "good"})
    assert r.status_code == 202, r.text
    assert tokens == [None, "good"]
    # Failed bot checks from one shared address do not use up its SMS allowance.
    for _ in range(25):
        client.post("/auth/otp/request", json={"phone": "+15145550199"})
    assert client.post("/auth/otp/request", json={"phone": "+15145550188", "captcha_token": "good"}).status_code == 202


def test_turnstile_verification_fails_closed(settings):
    settings(turnstile_secret="sec")
    sent = []

    def ok(req):
        sent.append(parse_qs(req.content.decode()))
        return httpx.Response(200, json={"success": True, "action": captcha.ACTION})
    assert captcha.verify("tok", "1.2.3.4", httpx.Client(transport=httpx.MockTransport(ok)))
    other = httpx.Client(transport=httpx.MockTransport(
        lambda r: httpx.Response(200, json={"success": True, "action": "someone-else"})))
    assert not captcha.verify("tok", None, other)  # a token minted for another page
    assert sent[0] == {"secret": ["sec"], "response": ["tok"], "remoteip": ["1.2.3.4"]}
    no = httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(200, json={"success": False})))
    down = httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(502)))
    assert not captcha.verify("tok", None, no)
    assert not captcha.verify("tok", None, down)
    assert not captcha.verify(None, None, no)


# ------------------------------------------------------------------ storage
class FakeS3:
    def __init__(self):
        self.objects = {}

    def put_object(self, Bucket, Key, Body, ContentType):  # noqa: N803 - boto3 names
        self.objects[(Bucket, Key)] = Body.read()

    def get_object(self, Bucket, Key):  # noqa: N803
        import io
        return {"Body": io.BytesIO(self.objects[(Bucket, Key)])}

    def delete_object(self, Bucket, Key):  # noqa: N803
        self.objects.pop((Bucket, Key), None)


def test_anonymised_auditions_go_to_the_bucket_and_raw_files_never_do(client, settings):
    from tests.test_talents import apply as apply_audition
    from tests.test_talents import audition_file, candidate, committee_competition, process

    settings(s3_bucket="nafar-media")
    fake = FakeS3()
    storage_mod.set_storage(storage_mod.S3Storage(client=fake))
    cid, committee, jurors = committee_competition(client, jurors=1, per=1)
    manager = make_user()
    cand = candidate(client, manager, "Candidat Démo", "Dakar")
    sid = apply_audition(client, manager, cid, cand, audition_file(440, title="Nom du candidat"))
    assert process() == 1
    keys = [k for _, k in fake.objects]
    assert len(keys) == 1 and keys[0].startswith("anon/") and keys[0].endswith(".m4a")
    from app.services.media import anon_key
    with SessionLocal() as db:
        asset_id = db.scalars(select(__import__("app.models", fromlist=["MediaAsset"]).MediaAsset.id)).one()
    assert keys[0] == anon_key(asset_id) == anon_key(asset_id)  # same name on a retry
    assert str(asset_id) not in keys[0]
    media_root = Path(get_settings().media_dir)
    assert not (media_root / keys[0]).exists()  # local copy removed once stored
    assert not list((media_root / "raw").glob("*"))  # raw upload gone too

    assert client.post(f"/competitions/{cid}/start-judging", headers=committee.h).status_code == 200
    a = client.get("/jury/assignments", headers=jurors[0].h).json()[0]
    audio = client.get(f"/jury/assignments/{a['id']}/audio", headers=jurors[0].h)
    assert audio.status_code == 200 and audio.content == next(iter(fake.objects.values()))

    assert sid
    assert client.post(f"/talent/candidates/{cand}/consent/revoke", headers=manager.h).status_code == 200
    assert fake.objects == {}


# ------------------------------------------------------------------ live (Cloudflare Stream)
class FakeStream:
    def __init__(self):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        self.public = key.public_key()
        pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
        self.real = stream_mod.CloudflareStream(httpx.Client(transport=httpx.MockTransport(self.handler)))
        self.real.customer, self.real.key_id, self.real._pem = "customer-demo", "kid1", base64.b64encode(pem).decode()
        self.real.base = "https://api.cloudflare.com/client/v4/accounts/acc/stream"
        self.calls = []
        self.recordings = {"rec1", "rec2"}
        self.recording_modes = []

    def handler(self, req: httpx.Request):
        self.calls.append((req.method, req.url.path))
        if req.method == "DELETE":
            self.recordings.discard(req.url.path.rsplit("/", 1)[-1])
            return httpx.Response(200, json={"success": True, "result": None})
        if req.url.path.endswith("/videos"):  # one recording per page, as if paginated
            page = sorted(self.recordings)[:1]
            return httpx.Response(200, json={"success": True, "result": [{"uid": u} for u in page]})
        if req.method == "POST":
            body = json.loads(req.content)
            assert body["recording"]["requireSignedURLs"] is True
            self.recording_modes.append(body["recording"]["mode"])
            return httpx.Response(200, json={"success": True, "result": {"uid": "live123"}})
        return httpx.Response(200, json={"success": True, "result": {
            "uid": "live123", "rtmps": {"url": "rtmps://live.cloudflare.com:443/live/", "streamKey": "KEY"},
            "srt": {"url": "srt://live.cloudflare.com:778", "streamId": "SID", "passphrase": "PASS"}}})


def test_cloudflare_live_inputs_signed_playback_and_secret_ingest(client, settings):
    fake = FakeStream()
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False)
    w = build_world(client)
    sid, media_team = _session(client, w)
    assert ("POST", "/client/v4/accounts/acc/stream/live_inputs") in fake.calls

    pb = client.post(f"/live-sessions/{sid}/playback").json()
    assert pb["simulated"] is False and pb["renditions"][0]["url"] == pb["master_url"]
    host, token, rest = pb["master_url"].removeprefix("https://").split("/", 2)
    assert host == "customer-demo.cloudflarestream.com" and rest == "manifest/video.m3u8"
    claims = jwt.decode(token, fake.public, algorithms=["RS256"])
    assert claims["sub"] == "live123" and claims["kid"] == "kid1"
    assert abs(claims["exp"] - __import__("datetime").datetime.fromisoformat(pb["expires_at"]).timestamp()) < 2
    assert "user" not in json.dumps(claims)

    assert client.get(f"/live-sessions/{sid}/ingest").status_code == 401
    listener = make_user()
    assert client.get(f"/live-sessions/{sid}/ingest", headers=listener.h).status_code == 403
    r = client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h)
    assert r.status_code == 200 and r.json()["rtmps_key"] == "KEY" and r.headers["cache-control"] == "no-store"
    with SessionLocal() as db:
        assert db.scalars(select(AuditLog).where(AuditLog.action == "live.ingest_viewed")).first() is not None


def test_simulated_sessions_have_no_ingest_and_provider_errors_are_clean(client, settings):
    w = build_world(client)
    sid, media_team = _session(client, w)
    assert client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h).json()["detail"]["code"] == "simulated"

    broken = stream_mod.CloudflareStream(httpx.Client(transport=httpx.MockTransport(
        lambda r: httpx.Response(500, json={"success": False, "errors": [{"message": "boom"}]}))))
    stream_mod.set_stream(broken)
    settings(streaming_simulated=False)
    r = client.post(f"/events/{w.event_id}/live-sessions", headers=media_team.h,
                    json={"title": "Soirée", "scheduled_at": "2027-03-01T20:00:00Z"})
    assert r.status_code == 503 and r.json()["detail"]["code"] == "stream_unavailable"


def test_first_administrator_is_granted_from_the_server(capsys):
    from app.models import Role, RoleAssignment, User
    from tools.grant_role import main

    assert main(["+221771112233", "platform_admin"]) == 1  # no account yet
    with SessionLocal() as db:
        db.add(User(full_name="Admin Pilote", phone="+221771112233"))
        db.commit()
    assert main(["77 111 22 33", "platform_admin"]) == 0
    assert main(["+221771112233", "platform_admin"]) == 0
    assert "already granted" in capsys.readouterr().out
    with SessionLocal() as db:
        roles = db.scalars(select(RoleAssignment).join(User, RoleAssignment.user_id == User.id)
                           .where(User.phone == "+221771112233")).all()
        assert [r.role for r in roles] == [Role.PLATFORM_ADMIN]
        assert db.scalars(select(AuditLog).where(AuditLog.action == "role.granted_cli")).first() is not None


class FlakyS3(FakeS3):
    def __init__(self):
        super().__init__()
        self.down = False

    def delete_object(self, Bucket, Key):  # noqa: N803
        if self.down:
            raise ConnectionError("bucket unreachable")
        super().delete_object(Bucket, Key)


def test_a_bucket_outage_never_leaves_a_withdrawn_voice_behind(client, settings):
    from app.models import StorageDeletion
    from app.services.media import purge_deletions
    from tests.test_talents import apply as apply_audition
    from tests.test_talents import audition_file, candidate, committee_competition, process

    settings(s3_bucket="nafar-media")
    fake = FlakyS3()
    storage_mod.set_storage(storage_mod.S3Storage(client=fake))
    cid, _, _ = committee_competition(client, jurors=1, per=1)
    manager = make_user()
    cand = candidate(client, manager, "Candidat Démo", "Thiès")
    sid = apply_audition(client, manager, cid, cand, audition_file(523))
    process()
    assert len(fake.objects) == 1
    fake.down = True
    assert client.post(f"/talent/submissions/{sid}/withdraw", headers=manager.h).status_code == 200
    assert len(fake.objects) == 1  # still there: the bucket refused
    with SessionLocal() as db:
        row = db.scalars(select(StorageDeletion)).one()
        assert row.kind == "anon" and row.attempts == 1 and row.last_error == "ConnectionError"
    fake.down = False
    with SessionLocal() as db:
        assert purge_deletions(db) == 1  # the worker's next run
        assert db.scalars(select(StorageDeletion)).first() is None
    assert fake.objects == {}


def test_the_kill_switch_stops_every_call_to_the_live_provider(client, settings):
    fake = FakeStream()
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False)
    w = build_world(client)
    sid, media_team = _session(client, w)
    settings(streaming_simulated=True)  # operator switches the provider off
    before = len(fake.calls)
    assert client.post(f"/live-sessions/{sid}/playback").json()["detail"]["code"] == "stream_unavailable"
    r = client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h)
    assert r.status_code == 503 and len(fake.calls) == before

    settings(streaming_simulated=False)
    fake.real._pem = "not base64!"
    assert client.post(f"/live-sessions/{sid}/playback").status_code == 503  # bad key: clean error, no 500


def test_recordings_are_deleted_after_the_retention_period(client, settings):
    from datetime import timedelta

    from sqlalchemy import update

    from app.models import LiveSession, utcnow
    from app.services.live import purge_live_inputs

    fake = FakeStream()
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False, stream_retention_days=30)
    w = build_world(client)
    sid, media_team = _session(client, w)
    assert client.post(f"/live-sessions/{sid}/end", headers=media_team.h).status_code == 200
    with SessionLocal() as db:
        assert purge_live_inputs(db) == 0  # ended just now: kept for replays
        db.execute(update(LiveSession).values(ended_at=utcnow() - timedelta(days=31)))
        db.commit()
        assert purge_live_inputs(db) == 1
        assert purge_live_inputs(db) == 0
        assert db.scalars(select(LiveSession)).one().provider_purged_at is not None
    base = "/client/v4/accounts/acc/stream"
    assert [c for c in fake.calls if c[0] == "DELETE"] == [
        ("DELETE", f"{base}/rec1"), ("DELETE", f"{base}/rec2"), ("DELETE", f"{base}/live_inputs/live123")]


def test_purging_twice_is_harmless_and_failed_deletions_do_not_block_the_queue(client):
    from app.models import StorageDeletion
    from app.services.media import purge_deletions

    gone = stream_mod.CloudflareStream(httpx.Client(transport=httpx.MockTransport(
        lambda r: httpx.Response(404, json={"success": False, "errors": [{"code": 10003}]}))))
    gone.base = "https://api.cloudflare.com/client/v4/accounts/acc/stream"
    gone.purge("live123")  # input already deleted by an earlier run that stopped before recording it

    class Picky:
        def delete(self, key):
            if key.startswith("anon/stuck"):
                raise ConnectionError("no")

    storage_mod.set_storage(Picky())
    with SessionLocal() as db:
        for i in range(3):
            db.add(StorageDeletion(kind="anon", key=f"anon/stuck{i}.m4a", attempts=5))
        db.add(StorageDeletion(kind="anon", key="anon/fresh.m4a"))
        db.commit()
        assert purge_deletions(db, limit=2) == 1  # the fresh one goes first
        assert {r.key for r in db.scalars(select(StorageDeletion))} == {f"anon/stuck{i}.m4a" for i in range(3)}


def test_files_kept_locally_stay_readable_after_switching_to_the_bucket(settings):
    from botocore.exceptions import ClientError

    from app.services.media import abs_path

    class Empty:
        def get_object(self, Bucket, Key):  # noqa: N803
            raise ClientError({"Error": {"Code": "NoSuchKey"}}, "GetObject")

        def delete_object(self, Bucket, Key):  # noqa: N803
            pass

    settings(s3_bucket="b")
    local = abs_path("anon/old.m4a")
    local.parent.mkdir(parents=True, exist_ok=True)
    local.write_bytes(b"old audio")
    s3 = storage_mod.S3Storage(client=Empty())
    assert s3.get("anon/old.m4a") == b"old audio"
    s3.delete("anon/old.m4a")
    assert not local.exists()
    with pytest.raises(ClientError):
        s3.get("anon/missing.m4a")


def test_room_lives_are_not_recorded_and_leave_nothing_at_the_provider(client, settings):
    from datetime import datetime, timezone

    from app.models import RoomLive
    from app.services.live import purge_room_live_inputs
    from tests.test_connect import member, room

    fake = FakeStream()
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False)
    host = member(client, "Hôte")
    r = room(client, host)
    live = client.post(f"/connect/rooms/{r['id']}/lives", headers=host.h, json={
        "title": "Veillée", "scheduled_at": datetime.now(timezone.utc).isoformat()}).json()
    on = client.post(f"/connect/lives/{live['id']}/start", headers=host.h).json()
    assert on["status"] == "live" and not on["simulated"] and fake.recording_modes == ["off"]
    ingest = client.get(f"/connect/lives/{live['id']}/ingest", headers=host.h)
    assert ingest.status_code == 200 and ingest.json()["rtmps_key"] == "KEY"
    viewer = member(client, "Spectateur")
    assert client.get(f"/connect/lives/{live['id']}/ingest", headers=viewer.h).status_code == 403
    pb = client.post(f"/connect/lives/{live['id']}/playback", headers=viewer.h).json()
    assert pb["master_url"].startswith("https://customer-demo.cloudflarestream.com/")
    with SessionLocal() as db:
        assert purge_room_live_inputs(db) == 0  # still on air
    client.post(f"/connect/lives/{live['id']}/end", headers=host.h)
    with SessionLocal() as db:
        assert purge_room_live_inputs(db) == 1  # right after the end, no retention
        assert purge_room_live_inputs(db) == 0
        assert db.scalars(select(RoomLive)).one().provider_purged_at is not None
    assert ("DELETE", "/client/v4/accounts/acc/stream/live_inputs/live123") in fake.calls
