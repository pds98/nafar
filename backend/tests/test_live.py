"""Increment 5: live main stage, audio-only playback on 3G, NAFAR Light, Relay, organiser board."""

import re
import time
import uuid

from sqlalchemy import select

from app import live_counters
from app.db import SessionLocal
from app.models import LightCount, Role, ScopeType
from app.services.live import snapshot_lights
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key, ready_venue

SEGMENT_SECONDS = 5.968
THREE_G_FLOOR_BPS = 200_000  # a weak 3G link; real 3G usually does better


def _session(client, w, start=True):
    media = make_user(Role.MEDIA_TEAM, ScopeType.EVENT, w.event_id)
    r = client.post(f"/events/{w.event_id}/live-sessions", headers=media.h,
                    json={"title": "Grande soirée (démo)", "scheduled_at": "2027-03-01T20:00:00Z"})
    assert r.status_code == 201, r.text
    sid = r.json()["id"]
    if start:
        assert client.post(f"/live-sessions/{sid}/start", headers=media.h).status_code == 200
    return sid, media


def test_audio_only_live_plays_on_a_weak_3g_link(client):
    """Exit criterion: a test live is read in audio only over 3G."""
    w = build_world(client)
    sid, media = _session(client, w)
    pb = client.post(f"/live-sessions/{sid}/playback")  # no account needed: free public access
    assert pb.status_code == 200, pb.text
    body = pb.json()
    assert body["simulated"] and [r["kbps"] for r in body["renditions"]] == [48, 96, 160]
    token = body["token"]

    master = client.get(f"/sim-stream/{sid}/master.m3u8", params={"token": token})
    assert master.status_code == 200 and master.headers["content-type"].startswith("application/vnd.apple.mpegurl")
    variants = [line for line in master.text.splitlines() if line.endswith(f"token={token}")]
    assert variants[0].startswith("audio_48/")  # the lowest rendition comes first

    playlist = client.get(f"/sim-stream/{sid}/audio_48/live.m3u8", params={"token": token})
    assert "#EXT-X-TARGETDURATION:6" in playlist.text and "#EXT-X-ENDLIST" not in playlist.text  # live
    segments = re.findall(r"^(\d+)\.ts\?token=", playlist.text, re.M)
    assert len(segments) == 3
    seg = client.get(f"/sim-stream/{sid}/audio_48/{segments[-1]}.ts", params={"token": token})
    assert seg.status_code == 200 and seg.content[0] == 0x47  # MPEG-TS sync byte
    bitrate = len(seg.content) * 8 / SEGMENT_SECONDS
    assert bitrate < 96_000, bitrate  # 48 kb/s audio + container overhead
    # Each 6 s segment downloads in well under half its duration on a weak 3G link.
    assert len(seg.content) * 8 / THREE_G_FLOOR_BPS < SEGMENT_SECONDS / 2

    # Tokens: bound to the session, required, and useless once the live ends.
    other, _ = _session(client, w)
    assert client.get(f"/sim-stream/{other}/master.m3u8", params={"token": token}).status_code == 403
    assert client.get(f"/sim-stream/{sid}/audio_48/live.m3u8", params={"token": "x.y"}).status_code == 403
    assert client.get(f"/sim-stream/{sid}/audio_999/live.m3u8", params={"token": token}).status_code == 404
    assert client.post(f"/live-sessions/{sid}/end", headers=media.h).status_code == 200
    assert client.get(f"/sim-stream/{sid}/audio_48/live.m3u8", params={"token": token}).status_code == 410
    assert client.post(f"/live-sessions/{sid}/playback").status_code == 409


def test_audience_counts_each_listener_once_and_hides_during_recitation(client):
    w = build_world(client)
    sid, media = _session(client, w)
    first = client.post(f"/live-sessions/{sid}/playback").json()["token"]
    renewed = client.post(f"/live-sessions/{sid}/playback", json={"renew": first}).json()["token"]
    second = client.post(f"/live-sessions/{sid}/playback").json()["token"]
    for t in (first, renewed, first, second):
        assert client.post(f"/live-sessions/{sid}/heartbeat", json={"token": t}).status_code == 204
    assert client.post(f"/live-sessions/{sid}/heartbeat", json={"token": "forged.token"}).status_code == 401

    board = client.get(f"/events/{w.event_id}/dashboard", headers=w.organizer.h).json()
    assert board["live"][0]["audience"] == 2  # renewing a token keeps the same listener
    state = client.get(f"/live-sessions/{sid}/state").json()
    assert state["audience"] == 0  # public numbers are rounded down: fewer than ten shows 0

    assert client.put(f"/live-sessions/{sid}/recitation", headers=media.h, json={"active": True}).status_code == 200
    state = client.get(f"/live-sessions/{sid}/state").json()
    assert state["recitation_active"] and state["audience"] is None


def test_country_audience_is_reported_only_above_the_threshold():
    sid = uuid.uuid4()
    for _ in range(400):
        live_counters.record_heartbeat(sid, uuid.uuid4(), "SN")
    for _ in range(600):
        live_counters.record_heartbeat(sid, uuid.uuid4(), "CA")
    by_country = live_counters.audience_by_country(sid)
    assert "SN" not in by_country and by_country["CA"] >= live_counters.COUNTRY_THRESHOLD


def test_public_counts_are_rounded_down():
    assert [live_counters.public_count(n) for n in (0, 9, 10, 999, 1_234, 123_456)] == [0, 0, 10, 990, 1_200, 123_000]


def test_one_silent_light_per_person_per_event(client):
    w = build_world(client)
    sid, media = _session(client, w)
    a, b = make_user(Role.LISTENER), make_user(Role.LISTENER)
    assert client.post(f"/live-sessions/{sid}/light").status_code == 401
    for actor in (a, a, b):  # a second tap changes nothing
        assert client.post(f"/live-sessions/{sid}/light", headers=actor.h).json()["lit"]
    assert client.get(f"/live-sessions/{sid}/light", headers=a.h).json()["lit"]
    assert not client.get(f"/live-sessions/{sid}/light", headers=make_user(Role.LISTENER).h).json()["lit"]
    # Same event, another session (e.g. the second half): still one light each.
    sid2, _ = _session(client, w)
    client.post(f"/live-sessions/{sid2}/light", headers=a.h)
    assert client.get(f"/events/{w.event_id}/dashboard", headers=w.organizer.h).json()["lights"] == 2

    with SessionLocal() as db:
        assert snapshot_lights(db) == 1
        db.commit()
        assert db.scalars(select(LightCount.lights).where(LightCount.event_id == uuid.UUID(w.event_id))).one() == 2

    assert client.post(f"/live-sessions/{sid}/end", headers=media.h).status_code == 200
    assert client.post(f"/live-sessions/{sid}/light", headers=b.h).status_code == 409


def test_relay_passes_the_microphone_only_to_approved_reciters(client):
    w = build_world(client)
    sid, media = _session(client, w)
    committee = make_user(Role.COMMITTEE)
    seg_ids = []
    for city, cc, name in [("Dakar", "SN", "Récitant fictif A"), ("Saint-Louis", "SN", "Récitant fictif B"),
                           ("Montréal", "CA", "Récitant fictif C")]:
        r = client.post(f"/live-sessions/{sid}/relay", headers=media.h,
                        json={"city": city, "country": cc, "reciter_name": name})
        assert r.status_code == 201, r.text
        seg_ids.append(r.json()["relay"][-1]["id"])
    assert client.get(f"/live-sessions/{sid}").json()["relay"] == []  # nothing public before approval
    assert len(client.get(f"/live-sessions/{sid}", headers=media.h).json()["relay"]) == 3

    assert client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h).json()["detail"]["code"] == \
        "reciter_not_approved"
    assert client.post(f"/relay-segments/{seg_ids[0]}/approve", headers=media.h).status_code == 403
    for s in seg_ids[:2]:
        assert client.post(f"/relay-segments/{s}/approve", headers=committee.h).status_code == 200

    assert client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h).status_code == 200
    state = client.get(f"/live-sessions/{sid}/state").json()
    assert state["on_air"]["city"] == "Dakar" and state["next"]["city"] == "Saint-Louis"
    assert client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h).status_code == 200
    r = client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h)  # Montréal not approved yet
    assert r.status_code == 409
    state = client.get(f"/live-sessions/{sid}/state").json()
    assert state["on_air"]["city"] == "Saint-Louis" and state["next"] is None  # unapproved stays hidden
    client.post(f"/relay-segments/{seg_ids[2]}/approve", headers=committee.h)
    relay = client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h).json()["relay"]
    assert [s["status"] for s in relay] == ["done", "done", "on_air"]
    relay = client.post(f"/live-sessions/{sid}/relay/advance", headers=media.h).json()["relay"]
    assert [s["status"] for s in relay] == ["done", "done", "done"]


def test_only_the_media_team_of_the_event_runs_the_control_room(client):
    w = build_world(client)
    other = build_world(client)
    sid, _ = _session(client, w, start=False)
    outsider = make_user(Role.MEDIA_TEAM, ScopeType.EVENT, other.event_id)
    for actor in (outsider, w.organizer, make_user(Role.LISTENER)):
        assert client.post(f"/live-sessions/{sid}/start", headers=actor.h).status_code == 403
        assert client.post(f"/events/{w.event_id}/live-sessions", headers=actor.h,
                           json={"title": "x" * 5, "scheduled_at": "2027-03-01T20:00:00Z"}).status_code == 403
    assert client.post(f"/live-sessions/{sid}/playback").status_code == 409  # not on air yet


def test_organiser_board_is_up_to_date_within_seconds(client):
    """Exit criterion: the board reflects a gate scan at the next poll (polled every 5 s)."""
    w = build_world(client, capacity=4)
    listener = make_user(Role.LISTENER)
    assert apply(client, w, listener, party_size=2).status_code == 201
    commit_close_draw(client, w)
    app_id = client.get("/me/applications", headers=listener.h).json()[0]["id"]
    client.post(f"/applications/{app_id}/confirm", headers={**listener.h, "Idempotency-Key": new_key()})
    qr = client.get("/me/tickets", headers=listener.h).json()[0]["qr_payload"]

    before = client.get(f"/events/{w.event_id}/dashboard", headers=w.organizer.h).json()
    assert (before["applications"], before["confirmed_seats"], before["checked_in_present"]) == (1, 2, 0)
    scanned_at = time.monotonic()
    client.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h,
                json={"scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": "in", "device_id": "g1"})
    after = client.get(f"/events/{w.event_id}/dashboard", headers=w.organizer.h).json()
    assert after["checked_in_present"] == 1 and after["venues"][0]["checked_in_present"] == 1
    assert time.monotonic() - scanned_at < 10

    assert client.get(f"/events/{w.event_id}/dashboard", headers=listener.h).status_code == 403
    sponsor = make_user(Role.SPONSOR)  # aggregates only: sponsors may read the board
    assert client.get(f"/events/{w.event_id}/dashboard", headers=sponsor.h).status_code == 200


def test_centres_are_approved_only_once_ready(client):
    w = build_world(client)
    vm, coord = w.venue_manager, w.coordinator
    r = client.post("/venues", headers=vm.h, json={
        "name": "Centre de diffusion fictif de Guédiawaye", "kind": "community_center", "city": "Guédiawaye",
        "region": "Dakar", "max_capacity": 300})
    vid = r.json()["id"]
    r = client.post(f"/venues/{vid}/approve", headers=coord.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "checklist_incomplete"
    items = client.get(f"/venues/{vid}/checklist", headers=coord.h).json()  # the approver can read it
    assert len(items) == 6 and not any(i["done"] for i in items)
    assert client.put(f"/venues/{vid}/checklist/first_aid", headers=coord.h, json={"done": True}).status_code == 403
    assert client.put(f"/venues/{vid}/checklist/unknown", headers=vm.h, json={"done": True}).status_code == 404
    assert client.get(f"/venues/{vid}/checklist", headers=make_user(Role.LISTENER).h).status_code == 403

    ready_venue(client, vm, vid)
    assert client.post(f"/venues/{vid}/approve", headers=coord.h).json()["status"] == "approved"
    # Readiness lost (e.g. the screen broke): approval is withdrawn until it is given again.
    client.put(f"/venues/{vid}/checklist/screen_sound_tested", headers=vm.h,
               json={"done": False, "note": "Projecteur en panne"})
    statuses = {v["id"]: v["status"] for v in client.get("/venues", headers=coord.h).json()}
    assert statuses.get(vid, "pending") != "approved"
