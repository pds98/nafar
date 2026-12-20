"""Pilot providers: SMS routing and retries, bot check, object storage, self-hosted live (MediaMTX).

No test reaches a real provider: HTTP calls go to httpx mock transports or fakes.
"""

import base64
import json
from pathlib import Path
from urllib.parse import parse_qs

import httpx
import pytest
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
    with pytest.raises(RuntimeError, match="NAFAR_LIVE_PUBLIC_HOST"):
        _check_providers(Settings(streaming_simulated=False))
    with pytest.raises(RuntimeError, match="32 characters"):
        _check_providers(Settings(streaming_simulated=False, live_public_host="live.x", live_stream_secret="short",
                                  mediamtx_api_password="p"))
    with pytest.raises(RuntimeError, match="NAFAR_S3_BUCKET"):
        _check_providers(Settings(storage_backend="s3"))
    with pytest.raises(RuntimeError, match="NAFAR_SMS_ROUTES is empty"):
        _check_providers(Settings(sms_simulated=False, sms_routes=" , "))
    with pytest.raises(RuntimeError, match="RETENTION"):
        _check_providers(Settings(stream_retention_days=-1))
    _check_providers(Settings())  # everything simulated: nothing required


def test_live_keys_and_viewing_links_are_signed_and_expire(settings):
    settings(live_stream_secret="k" * 40)
    path = "rec/" + "a" * 24
    key = stream_mod.publish_key(path)
    assert stream_mod.check_publish_key(path, key)
    assert not stream_mod.check_publish_key("rec/" + "b" * 24, key)  # one key per live
    assert not stream_mod.check_publish_key("../etc/" + "a" * 24, key)
    tok = stream_mod.read_token(path, 2_000_000_000)
    assert stream_mod.check_read_token(path, tok, now=1_999_999_999)
    assert not stream_mod.check_read_token(path, tok, now=2_000_000_001)  # expired
    assert not stream_mod.check_read_token(path, tok.replace(tok[-1], "0" if tok[-1] != "0" else "1"))
    assert not stream_mod.check_read_token(path, key)  # a publish key is not a viewing link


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


# ------------------------------------------------------------------ live (MediaMTX, self-hosted)
class FakeStream:
    """The real MediaMTX provider, its control API mocked, recordings in a temporary folder."""

    def __init__(self):
        import tempfile

        self.calls = []
        self.real = stream_mod.MediaMTXStream(httpx.Client(base_url="http://mediamtx:9997",
                                                           transport=httpx.MockTransport(self.handler)))
        self.real.public = self.real.ingest_host = "live.example.org"
        self.real.recordings_dir = Path(tempfile.mkdtemp(prefix="nafar-rec-"))
        self.publishing = True

    def handler(self, req: httpx.Request):
        self.calls.append((req.method, req.url.path))
        if req.url.path.startswith("/v3/paths/get/"):
            if not self.publishing:
                return httpx.Response(404, json={"error": "path not found"})
            return httpx.Response(200, json={"source": {"type": "srtConn", "id": "s1"}})
        return httpx.Response(200, json={})


def _real_stream(settings):
    fake = FakeStream()
    stream_mod.set_stream(fake.real)
    settings(streaming_simulated=False, live_stream_secret="k" * 40, mediamtx_api_password="api-pass")
    return fake


def test_mediamtx_paths_signed_playback_and_secret_ingest(client, settings):
    _real_stream(settings)
    w = build_world(client)
    sid, media_team = _session(client, w)
    with SessionLocal() as db:
        from app.models import LiveSession
        path = db.scalars(select(LiveSession)).one().provider_ref
    assert path.startswith("rec/")  # main stage: recorded for replays

    pb = client.post(f"/live-sessions/{sid}/playback").json()
    assert pb["simulated"] is False and pb["renditions"][0]["url"] == pb["master_url"]
    host, kind, token, rest = pb["master_url"].removeprefix("https://").split("/", 3)
    assert host == "live.example.org" and kind == "hls" and rest == f"{path}/index.m3u8"
    exp = __import__("datetime").datetime.fromisoformat(pb["expires_at"]).timestamp()
    assert abs(int(token.split(".")[0]) - exp) < 2
    # Caddy checks the link before every playlist and segment
    gate = lambda uri: client.get("/internal/live-gate", headers={"X-Forwarded-Uri": uri}).status_code  # noqa: E731
    assert gate(f"/hls/{token}/{path}/index.m3u8") == 200
    assert gate(f"/hls/{token}/{path}/segment12.mp4?x=1") == 200
    assert gate(f"/hls/{token}/rec/{'f' * 24}/index.m3u8") == 403  # another live
    assert gate(f"/hls/1.{'0' * 32}/{path}/index.m3u8") == 403
    assert gate("/hls/x") == 403

    assert client.get(f"/live-sessions/{sid}/ingest").status_code == 401
    listener = make_user()
    assert client.get(f"/live-sessions/{sid}/ingest", headers=listener.h).status_code == 403
    r = client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h)
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    key = stream_mod.publish_key(path)
    assert r.json()["srt_stream_id"] == f"publish:{path}:nafar:{key}"
    with SessionLocal() as db:
        assert db.scalars(select(AuditLog).where(AuditLog.action == "live.ingest_viewed")).first() is not None

    # MediaMTX asks before accepting the encoder
    auth = lambda **b: client.post("/internal/mediamtx/auth", json={  # noqa: E731
        "user": "", "password": "", "query": "", "ip": "1.2.3.4", **b}).status_code
    assert auth(action="publish", protocol="rtmp", path=path, query=f"key={key}") == 200
    assert auth(action="publish", protocol="srt", path=path, user="nafar", password=key) == 200
    assert auth(action="publish", protocol="rtmp", path=path, query="key=wrong") == 401
    assert auth(action="read", protocol="hls", path=path) == 200  # only reachable through Caddy
    assert auth(action="read", protocol="rtsp", path=path) == 401
    assert auth(action="read", protocol="rtmp", path=path, query=f"token={token}") == 200
    assert auth(action="api", protocol="", path="", user="nafar", password="api-pass") == 200
    assert auth(action="api", protocol="", path="", user="nafar", password="nope") == 401
    assert auth(action="playback", protocol="", path=path) == 401
    assert client.post("/internal/mediamtx/auth", content=b"not json").status_code == 401


def test_simulated_sessions_have_no_ingest(client, settings):
    w = build_world(client)
    sid, media_team = _session(client, w)
    assert client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h).json()["detail"]["code"] == "simulated"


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
    fake = _real_stream(settings)
    w = build_world(client)
    sid, media_team = _session(client, w)
    settings(streaming_simulated=True)  # operator switches the live server off
    before = len(fake.calls)
    assert client.post(f"/live-sessions/{sid}/playback").json()["detail"]["code"] == "stream_unavailable"
    r = client.get(f"/live-sessions/{sid}/ingest", headers=media_team.h)
    assert r.status_code == 503 and len(fake.calls) == before


def test_an_ended_live_cannot_publish_and_recordings_go_after_retention(client, settings):
    from datetime import timedelta

    from sqlalchemy import update

    from app.models import LiveSession, utcnow
    from app.services.live import purge_live_inputs

    fake = _real_stream(settings)
    settings(stream_retention_days=30)
    w = build_world(client)
    sid, media_team = _session(client, w)
    with SessionLocal() as db:
        path = db.scalars(select(LiveSession)).one().provider_ref
    rec = fake.real.recordings_dir / path / "2026-12-20_20-00-00-000000.mp4"
    rec.parent.mkdir(parents=True)
    rec.write_bytes(b"recording")
    assert client.post(f"/live-sessions/{sid}/end", headers=media_team.h).status_code == 200
    assert ("POST", "/v3/srtconns/kick/s1") in fake.calls  # the encoder is cut off
    key = stream_mod.publish_key(path)
    assert client.post("/internal/mediamtx/auth", json={
        "action": "publish", "protocol": "rtmp", "path": path, "query": f"key={key}"}).status_code == 401
    with SessionLocal() as db:
        assert purge_live_inputs(db) == 0  # ended just now: kept for replays
        db.execute(update(LiveSession).values(ended_at=utcnow() - timedelta(days=31)))
        db.commit()
        fake.publishing = False
        assert purge_live_inputs(db) == 1
        assert purge_live_inputs(db) == 0
        assert db.scalars(select(LiveSession)).one().provider_purged_at is not None
    assert not rec.exists()


def test_purging_twice_is_harmless_and_failed_deletions_do_not_block_the_queue(client, settings):
    from app.models import StorageDeletion
    from app.services.media import purge_deletions

    fake = _real_stream(settings)
    fake.publishing = False
    fake.real.purge("rec/" + "c" * 24)  # nothing there any more: fine
    down = stream_mod.MediaMTXStream(httpx.Client(base_url="http://mediamtx:9997", transport=httpx.MockTransport(
        lambda r: (_ for _ in ()).throw(httpx.ConnectError("down")))))
    down.recordings_dir = fake.real.recordings_dir
    down.purge("rec/" + "c" * 24)  # MediaMTX unreachable: recordings are deleted anyway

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

    _real_stream(settings)
    host = member(client, "Hôte")
    r = room(client, host)
    live = client.post(f"/connect/rooms/{r['id']}/lives", headers=host.h, json={
        "title": "Veillée", "scheduled_at": datetime.now(timezone.utc).isoformat()}).json()
    on = client.post(f"/connect/lives/{live['id']}/start", headers=host.h).json()
    assert on["status"] == "live" and not on["simulated"]
    with SessionLocal() as db:
        path = db.scalars(select(RoomLive)).one().provider_ref
    assert path.startswith("live/")  # never recorded
    ingest = client.get(f"/connect/lives/{live['id']}/ingest", headers=host.h)
    assert ingest.status_code == 200 and ingest.json()["rtmps_key"].endswith(f"?key={stream_mod.publish_key(path)}")
    viewer = member(client, "Spectateur")
    assert client.get(f"/connect/lives/{live['id']}/ingest", headers=viewer.h).status_code == 403
    pb = client.post(f"/connect/lives/{live['id']}/playback", headers=viewer.h).json()
    assert pb["master_url"].startswith("https://live.example.org/hls/")
    with SessionLocal() as db:
        assert purge_room_live_inputs(db) == 0  # still on air
    client.post(f"/connect/lives/{live['id']}/end", headers=host.h)
    with SessionLocal() as db:
        assert purge_room_live_inputs(db) == 1  # right after the end, no retention
        assert purge_room_live_inputs(db) == 0
        assert db.scalars(select(RoomLive)).one().provider_purged_at is not None


def test_local_files_move_to_an_s3_store_in_one_command(settings, capsys):
    from app.services.media import abs_path
    from tools.migrate_storage import main

    assert main([]) == 1  # still on the disk: nothing to do
    settings(storage_backend="s3", s3_bucket="nafar-media")
    fake = FakeS3()
    storage_mod.set_storage(None)
    for key in ("clips/a.mp4", "clips/a.jpg", "anon/b.m4a"):
        f = abs_path(key)
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(b"x" * 10)
    raw = abs_path("raw/clip-1.bin")
    raw.parent.mkdir(parents=True, exist_ok=True)
    raw.write_bytes(b"raw")
    import tools.migrate_storage as mig
    orig = mig.S3Storage
    mig.S3Storage = lambda: orig(client=fake)
    try:
        assert main([]) == 0 and fake.objects == {}  # dry run
        assert main(["--apply"]) == 0
    finally:
        mig.S3Storage = orig
    assert {("nafar-media", "clips/a.mp4"), ("nafar-media", "anon/b.m4a")} <= set(fake.objects)
    assert not abs_path("clips/a.mp4").exists() and raw.exists()  # raw uploads never leave the server
