"""Increment 4: signed tickets, SMS backup codes, signed staff lists, offline conflicts."""

import base64
import json
import random
import uuid

import pytest
from cryptography.exceptions import InvalidSignature
from sqlalchemy import select

from app.db import SessionLocal
from app.models import NotificationOutbox, Role
from app.services.notifications import dispatch_outbox
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw, new_key
from tests.offline_gate import OfflineGate


def _confirmed_party(client, w, size=3):
    a = make_user(Role.LISTENER)
    assert apply(client, w, a, party_size=size).status_code == 201
    return a


def _confirm(client, a):
    app = client.get("/me/applications", headers=a.h).json()[0]
    r = client.post(f"/applications/{app['id']}/confirm", headers={**a.h, "Idempotency-Key": new_key()})
    assert r.status_code == 200, r.text
    return client.get("/me/tickets", headers=a.h).json()


def _scan(client, w, **kw):
    body = {"scan_id": str(uuid.uuid4()), "direction": "in", "device_id": "gate-1", **kw}
    return client.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h, json=body)


def _pubkey(client):
    k = client.get("/tickets/signing-key").json()
    assert k["algorithm"] == "Ed25519"
    return base64.urlsafe_b64decode(k["public_key"] + "=" * (-len(k["public_key"]) % 4))


def test_backup_code_admits_one_person_per_entry_and_goes_by_sms(client):
    w = build_world(client, capacity=6)
    a = _confirmed_party(client, w, size=3)
    commit_close_draw(client, w)
    tickets = _confirm(client, a)
    code = tickets[0]["backup_code"]
    assert len(code) == 11 and code[5] == "-" and all(t["backup_code"] == code for t in tickets)

    with SessionLocal() as db:
        row = db.scalars(select(NotificationOutbox).where(
            NotificationOutbox.user_id == a.id, NotificationOutbox.template == "reservation_confirmed")).one()
        assert row.payload["code"] == code
        dispatch_outbox(db)
        db.refresh(row)
        assert row.payload["code"] == "[redacted]"

    typed = code.lower().replace("-", " ").replace("0", "o")  # what a hurried agent might type
    assert [_scan(client, w, code=typed).json()["result"] for _ in range(4)] == [
        "accepted", "accepted", "accepted", "rejected_already_inside"]
    out = _scan(client, w, code=code, direction="out").json()
    assert out["result"] == "accepted" and out["method"] == "code"
    assert _scan(client, w, code=code).json()["result"] == "accepted"
    assert _scan(client, w, code="ZZZZZ-ZZZZZ").json()["result"] == "rejected_invalid"
    assert _scan(client, w, code="ZZZZ²-ZZZZZ").json()["result"] == "rejected_invalid"
    assert _scan(client, w, code=code, qr_payload=tickets[0]["qr_payload"]).status_code == 422


def test_ticket_signature_binds_ticket_and_venue(client):
    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=1)
    commit_close_draw(client, w)
    qr = _confirm(client, a)[0]["qr_payload"]
    head, tid, ev, sig = qr.split(".")
    other = base64.urlsafe_b64encode(uuid.uuid4().bytes).rstrip(b"=").decode()
    assert _scan(client, w, qr_payload=f"{head}.{tid}.{other}.{sig}").json()["result"] == "rejected_invalid"
    assert _scan(client, w, qr_payload=f"{head}.{other}.{ev}.{sig}").json()["result"] == "rejected_invalid"
    assert _scan(client, w, qr_payload=qr).json()["result"] == "accepted"


def test_signed_list_verifies_and_rejects_tampering(client):
    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=2)
    commit_close_draw(client, w)
    _confirm(client, a)
    m = client.get(f"/event-venues/{w.event_venue_id}/offline-manifest", headers=w.staff.h).json()
    gate = OfflineGate("gate-x", _pubkey(client), m)
    assert len(gate.valid) == 2 and len(gate.codes) == 1
    body = json.loads(m["payload"])
    body["valid_tickets"].append(str(uuid.uuid4()))
    forged = dict(m, payload=json.dumps(body, separators=(",", ":"), sort_keys=True))
    with pytest.raises(InvalidSignature):
        OfflineGate("gate-x", _pubkey(client), forged)


def test_entry_of_2000_people_on_4_offline_gates(client):
    """Exit criterion: every entry synced exactly once, every double admission flagged, no fake ticket in."""
    rng = random.Random(2027)
    w = build_world(client, capacity=2000, max_party_size=4)
    parties = [_confirmed_party(client, w, size=4) for _ in range(500)]
    commit_close_draw(client, w)
    tickets_by_party = [_confirm(client, a) for a in parties]

    # Ten reservations are cancelled after the gates downloaded their list (stale list offline).
    m = client.get(f"/event-venues/{w.event_venue_id}/offline-manifest", headers=w.staff.h).json()
    gates = [OfflineGate(f"gate-{i}", _pubkey(client), m) for i in range(4)]
    cancelled = set(range(10))
    for i in cancelled:
        app_id = tickets_by_party[i][0]["application_id"]
        assert client.post(f"/applications/{app_id}/decline", headers=parties[i].h).status_code == 200

    # Everybody comes to one gate; 100 parties use the SMS code, the others their QR.
    for i, tickets in enumerate(tickets_by_party):
        if i < 110 and i >= 10:
            gate = rng.choice(gates)
            for _ in tickets:
                assert gate.scan(code=tickets[0]["backup_code"]) == "accepted"
        else:
            for t in tickets:
                assert rng.choice(gates).scan(qr=t["qr_payload"]) == "accepted"  # stale list: cancelled ones pass
    # 20 people forward a screenshot of their ticket: a friend tries it at another gate.
    shared = [tickets_by_party[i][0] for i in range(200, 220)]
    for t in shared:
        first_gate = next(g for g in gates if t["id"] in g.inside)
        other = next(g for g in gates if g is not first_gate)
        assert other.scan(qr=t["qr_payload"]) == "accepted"  # each gate only knows its own entries
    # 5 forged QR codes never get in.
    for t in tickets_by_party[300][:1] * 5:
        assert gates[0].scan(qr=t["qr_payload"][:-6] + "AAAAAA") == "rejected_invalid"

    # Network back: gates sync in any order, one of them twice.
    results = []
    order = gates[:]
    rng.shuffle(order)
    for g in order + [order[0]]:
        r = client.post("/scans/batch", headers=w.staff.h, json={"event_venue_id": w.event_venue_id,
                                                                  "scans": g.queue})
        assert r.status_code == 200, r.text
        results.append(r.json())
    first_pass = [s for batch in results[:4] for s in batch]
    assert all(s["replayed"] for s in results[4])  # re-sync changes nothing

    accepted = [s for s in first_pass if s["result"] == "accepted"]
    flagged = [s for s in first_pass if s["flagged"]]
    assert len(accepted) == 2000 - 40  # every valid person counted once (10 cancelled parties of 4)
    assert len(flagged) == 40 + 20      # cancelled tickets used offline + shared screenshots
    assert sum(1 for s in first_pass if s["result"] == "rejected_invalid") == 5
    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["checked_in_present"] == 1960 and occ["entries"] == 1960

    conflicts = client.get(f"/event-venues/{w.event_venue_id}/scan-conflicts", headers=w.staff.h).json()
    assert len(conflicts) == 60
    r = client.post(f"/scans/{conflicts[0]['scan_id']}/review", headers=w.organizer.h,
                    json={"note": "Vérifié à l'entrée : capture d'écran partagée, personne raccompagnée."})
    assert r.status_code == 200 and r.json()["reviewed"]
    assert len(client.get(f"/event-venues/{w.event_venue_id}/scan-conflicts", headers=w.staff.h).json()) == 59


def test_printable_tickets_pdf(client, tmp_path):
    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=2)
    commit_close_draw(client, w)
    tickets = _confirm(client, a)
    app_id = tickets[0]["application_id"]
    r = client.get(f"/applications/{app_id}/tickets.pdf", headers=a.h)
    assert r.status_code == 200 and r.headers["content-type"] == "application/pdf"
    pdf = r.content
    assert pdf.startswith(b"%PDF-1.4") and pdf.rstrip().endswith(b"%%EOF")
    assert pdf.count(b"/Type /Page ") == 2
    assert tickets[0]["backup_code"].encode() in pdf
    # Someone else cannot download them.
    assert client.get(f"/applications/{app_id}/tickets.pdf", headers=make_user(Role.LISTENER).h).status_code == 403


def test_staff_see_their_gates_only(client):
    w = build_world(client, capacity=4)
    gates = client.get("/me/gates", headers=w.staff.h).json()
    assert [g["event_venue_id"] for g in gates] == [w.event_venue_id]
    assert client.get("/me/gates", headers=make_user(Role.LISTENER).h).json() == []


def test_app_vectors_match_the_backend():
    """mobile/test/fixtures/offline_gate_vectors.json is what the backend produces today."""
    from tools.gen_gate_vectors import PATH, build

    assert json.loads(PATH.read_text()) == build(), "regenerate with: python -m tools.gen_gate_vectors"


def test_sync_respects_what_the_gate_decided(client):
    """A person turned away at an offline gate is not counted inside, and nothing is flagged."""
    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=1)
    commit_close_draw(client, w)
    qr = _confirm(client, a)[0]["qr_payload"]
    body = {"event_venue_id": w.event_venue_id, "scans": [
        {"scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": "in", "device_id": "g",
         "local_result": "rejected_revoked"}]}
    out = client.post("/scans/batch", headers=w.staff.h, json=body).json()[0]
    assert out["result"] == "rejected_revoked" and not out["flagged"]
    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["checked_in_present"] == 0
    # Accepted at the gate but unknown here (wrong venue): flagged.
    other = build_world(client, capacity=2)
    body = {"event_venue_id": other.event_venue_id, "scans": [
        {"scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": "in", "device_id": "g",
         "local_result": "accepted"}]}
    out = client.post("/scans/batch", headers=other.staff.h, json=body).json()[0]
    assert out["result"] == "rejected_wrong_venue" and out["flagged"]


def test_only_supervisors_close_conflicts(client):
    w = build_world(client, capacity=2)
    a = _confirmed_party(client, w, size=1)
    commit_close_draw(client, w)
    qr = _confirm(client, a)[0]["qr_payload"]
    scans = [{"scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": "in", "device_id": f"g{i}",
              "local_result": "accepted"} for i in range(2)]
    client.post("/scans/batch", headers=w.staff.h, json={"event_venue_id": w.event_venue_id, "scans": scans})
    conflicts = client.get(f"/event-venues/{w.event_venue_id}/scan-conflicts", headers=w.organizer.h).json()
    assert len(conflicts) == 1 and conflicts[0]["can_review"]
    seen_by_gate = client.get(f"/event-venues/{w.event_venue_id}/scan-conflicts", headers=w.staff.h).json()
    assert not seen_by_gate[0]["can_review"]
    note = {"note": "Vérifié sur place."}
    assert client.post(f"/scans/{conflicts[0]['scan_id']}/review", headers=w.staff.h, json=note).status_code == 403
    assert client.post(f"/scans/{conflicts[0]['scan_id']}/review", headers=w.venue_manager.h,
                       json=note).status_code == 200


def test_legacy_nafar1_ticket_still_accepted_online(client):
    from app.security import ticket_qr_payload

    w = build_world(client, capacity=2)
    a = _confirmed_party(client, w, size=1)
    commit_close_draw(client, w)
    t = _confirm(client, a)[0]
    legacy = ticket_qr_payload(uuid.UUID(t["id"]), uuid.UUID(t["event_venue_id"]))
    assert _scan(client, w, qr_payload=legacy).json()["result"] == "accepted"


def test_two_gates_typing_the_same_code_at_once_admit_two_people(client):
    import threading

    from fastapi.testclient import TestClient

    from app.main import app as asgi

    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=2)
    commit_close_draw(client, w)
    code = _confirm(client, a)[0]["backup_code"]
    results = []

    def go():
        c = TestClient(asgi)
        results.append(c.post(f"/event-venues/{w.event_venue_id}/scans", headers=w.staff.h, json={
            "scan_id": str(uuid.uuid4()), "code": code, "direction": "in", "device_id": "g"}).json()["result"])

    threads = [threading.Thread(target=go) for _ in range(3)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert sorted(results) == ["accepted", "accepted", "rejected_already_inside"]


def test_exit_at_another_gate_synced_first_keeps_the_count_right(client):
    """Gate A lets someone in, gate B lets them out; B's phone finds the network first."""
    from datetime import UTC, datetime, timedelta

    w = build_world(client, capacity=2)
    a = _confirmed_party(client, w, size=1)
    commit_close_draw(client, w)
    qr = _confirm(client, a)[0]["qr_payload"]
    t0 = datetime.now(UTC) - timedelta(hours=1)

    def sync(direction, at, gate):
        body = {"event_venue_id": w.event_venue_id, "scans": [
            {"scan_id": str(uuid.uuid4()), "qr_payload": qr, "direction": direction, "device_id": gate,
             "scanned_at": at.isoformat(), "local_result": "accepted"}]}
        return client.post("/scans/batch", headers=w.staff.h, json=body).json()[0]

    out_b = sync("out", t0 + timedelta(minutes=30), "gate-b")
    in_a = sync("in", t0, "gate-a")
    assert out_b["result"] == in_a["result"] == "accepted"
    assert not out_b["flagged"] and not in_a["flagged"]
    occ = client.get(f"/event-venues/{w.event_venue_id}/occupancy", headers=w.organizer.h).json()
    assert occ["checked_in_present"] == 0
    # They come back later, online: admitted once, the second time refused.
    assert _scan(client, w, qr_payload=qr).json()["result"] == "accepted"
    assert _scan(client, w, qr_payload=qr).json()["result"] == "rejected_already_inside"
    # An offline entry older than that online one is a second use of the ticket: flagged.
    late = sync("in", t0 + timedelta(minutes=45), "gate-c")
    assert late["result"] == "rejected_already_inside" and late["flagged"]


def test_cancelled_party_inside_can_still_leave_with_the_code(client):
    w = build_world(client, capacity=4)
    a = _confirmed_party(client, w, size=2)
    commit_close_draw(client, w)
    code = _confirm(client, a)[0]["backup_code"]
    app_id = client.get("/me/applications", headers=a.h).json()[0]["id"]
    assert client.post(f"/applications/{app_id}/decline", headers=a.h).status_code == 200
    # The list still knows the code (tickets revoked): no entry, but an exit is recognised.
    m = client.get(f"/event-venues/{w.event_venue_id}/offline-manifest", headers=w.staff.h).json()
    gate = OfflineGate("gate-x", _pubkey(client), m)
    assert gate.scan(code=code) == "rejected_revoked"
    assert gate.scan(code=code, direction="out") == "accepted"
    assert gate.scan(code="ZZZZZ-ZZZZZ", direction="out") == "rejected_invalid"


def test_malformed_signing_key_stops_startup(monkeypatch):
    from app.config import get_settings

    for bad in ("not base64!", base64.b64encode(b"short").decode()):
        monkeypatch.setenv("NAFAR_TICKET_SIGNING_KEY", bad)
        get_settings.cache_clear()
        with pytest.raises(RuntimeError, match="32-byte"):
            get_settings()
    monkeypatch.delenv("NAFAR_TICKET_SIGNING_KEY")
    get_settings.cache_clear()
    get_settings()
