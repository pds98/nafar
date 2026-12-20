"""Main stage of a recital: co-host, Surprise from another live, highlights cut from the replay."""

from datetime import timedelta

from sqlalchemy import select, update

from app.db import SessionLocal
from app.models import Clip, ClipStatus, HighlightState, Recital, RecitalHighlight, Role, utcnow
from app.services.replays import import_replays
from tests.conftest import make_user
from tests.test_connect import SOON, member, room
from tests.test_recitals import CONSENT, join, recital
from tests.test_replays import _cloudflare, _settle, reset_stream, settings  # noqa: F401 - fixtures
from tests.test_watch import process, video_file


def test_cohost_runs_the_regie_but_never_ends_the_recital(client):
    host, co, viewer = member(client, "Hôte fictif"), member(client, "Co-hôte fictif"), member(client, "Auditeur")
    rid = recital(client, host, audience="invite")["id"]
    # only the host invites a co-host
    assert client.put(f"/recitals/{rid}/cohost", headers=viewer.h, json={"user_id": str(co.id)}).status_code == 404
    r = client.put(f"/recitals/{rid}/cohost", headers=host.h, json={"user_id": str(co.id)}).json()
    assert r["cohost_id"] == str(co.id) and not r["cohost_accepted"]
    # the invitee sees the invitation (even for an invite-only recital) and accepts
    inv = client.get("/recitals/invitations", headers=co.h).json()
    assert [(i["kind"], i["recital_id"]) for i in inv] == [("cohost", rid)]
    seen = client.get(f"/recitals/{rid}", headers=co.h).json()
    assert seen["cohost_invited_me"] and not seen["can_moderate"]
    ok = client.post(f"/recitals/{rid}/cohost/accept", headers=co.h).json()
    assert ok["is_cohost"] and ok["can_moderate"] and not ok["can_host"]
    assert client.get("/recitals/invitations", headers=co.h).json() == []
    assert rid in [x["id"] for x in client.get("/recitals", params={"scope": "hosting"}, headers=co.h).json()]
    # runs the régie: recitation mode once live, but cannot end nor ban the host
    client.post(f"/recitals/{rid}/start", headers=host.h)
    assert client.put(f"/recitals/{rid}/recitation", headers=co.h, json={"active": True}).status_code == 200
    assert client.post(f"/recitals/{rid}/end", headers=co.h).status_code == 403
    assert client.post(f"/recitals/{rid}/bans", headers=co.h, json={"user_id": str(host.id)}).status_code == 409
    # everyone sees who co-hosts; the co-host steps down
    join(client, viewer, rid, invite_code=client.get(f"/recitals/{rid}", headers=host.h).json()["invite_code"])
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["cohost_name"] == "Co-hôte fictif"
    assert client.delete(f"/recitals/{rid}/cohost", headers=co.h).status_code == 204
    assert client.get(f"/recitals/{rid}", headers=co.h).status_code == 404  # back to a stranger


def test_surprise_invites_someone_live_elsewhere_who_accepts_and_can_watch(client):
    host, talent, parent, idle = (member(client, n, region=reg) for n, reg in (
        ("Hôte fictif", "Dakar"), ("Jeune talent fictif", "Kaolack"), ("Parent fictif", "Thiès"),
        ("Pas en direct", "Dakar")))
    rid = recital(client, host, capacity=1)["id"]
    assert client.get(f"/recitals/{rid}/surprise/candidates", headers=host.h).json()["detail"]["code"] == "not_live"
    client.post(f"/recitals/{rid}/start", headers=host.h)
    # the talent is live in a public community room in Kaolack
    salon = room(client, talent, name="Salon des jeunes de Kaolack (démo)")
    live = client.post(f"/connect/rooms/{salon['id']}/lives", headers=talent.h,
                       json={"title": "Veillée fictive", "scheduled_at": SOON}).json()
    client.post(f"/connect/lives/{live['id']}/start", headers=talent.h)
    # another host is live in a public recital
    other_host = member(client, "Autre hôte fictif")
    other = recital(client, other_host, title="Veillée de Touba (démo)")
    client.post(f"/recitals/{other['id']}/start", headers=other_host.h)
    cand = client.get(f"/recitals/{rid}/surprise/candidates", headers=host.h).json()
    assert [(c["display_name"], c["kind"], c["where"]) for c in cand] == [
        ("Autre hôte fictif", "recital", "Veillée de Touba (démo)"),
        ("Jeune talent fictif", "room", "Salon des jeunes de Kaolack (démo)")]
    # only staff, and only people live elsewhere
    assert client.get(f"/recitals/{rid}/surprise/candidates", headers=talent.h).status_code == 403
    no = client.post(f"/recitals/{rid}/surprise", headers=host.h, json={"user_id": str(idle.id)})
    assert no.json()["detail"]["code"] == "not_live_elsewhere"
    s = client.post(f"/recitals/{rid}/surprise", headers=host.h, json={"user_id": str(talent.id), "note": "Venez !"})
    assert s.status_code == 201 and s.json()["surprise_from"] == "Salon des jeunes de Kaolack (démo)"
    inv = client.get("/recitals/invitations", headers=talent.h).json()
    assert inv[0]["kind"] == "surprise" and inv[0]["host_name"] == "Hôte fictif" and inv[0]["note"] == "Venez !"
    # the talent has no place (capacity reached by nobody here) but can accept and then watch
    acc = client.post(f"/recitals/{rid}/speak/accept", headers=talent.h)
    assert acc.status_code == 200 and acc.json()["status"] == "on_stage"
    assert client.post(f"/recitals/{rid}/playback", headers=talent.h).status_code == 200
    # a child invited by Surprise: accepted by the parent with consent, sound only
    pl = room(client, parent, name="Cercle fictif de Thiès")
    pl_live = client.post(f"/connect/rooms/{pl['id']}/lives", headers=parent.h,
                          json={"title": "Lecture fictive", "scheduled_at": SOON}).json()
    client.post(f"/connect/lives/{pl_live['id']}/start", headers=parent.h)
    client.post(f"/recitals/{rid}/surprise", headers=host.h, json={"user_id": str(parent.id)})
    child = client.post(f"/recitals/{rid}/speak/accept", headers=parent.h,
                        json={"for_minor": True, "consent": CONSENT}).json()
    assert child["for_minor"] and child["camera_allowed"] is False


def test_highlights_are_cut_from_the_replay_and_reviewed_first(client, settings):  # noqa: F811
    _cloudflare(settings, video_file(30.0))
    host, viewer = member(client, "Hôte fictif"), member(client, "Auditeur")
    rid = recital(client, host, broadcast="encoder", keep_replay=True)["id"]
    assert client.post(f"/recitals/{rid}/highlights", headers=host.h, json={"title": "x"}).status_code == 409
    client.post(f"/recitals/{rid}/start", headers=host.h)
    with SessionLocal() as db:  # pretend the recital has been on air for 20 seconds
        db.execute(update(Recital).where(Recital.id == rid).values(started_at=utcnow() - timedelta(seconds=20)))
        db.commit()
    join(client, viewer, rid)
    assert client.post(f"/recitals/{rid}/highlights", headers=viewer.h, json={"title": "x"}).status_code == 403
    h = client.post(f"/recitals/{rid}/highlights", headers=host.h,
                    json={"title": "Al-Mulk, verset 1 (démo)", "back_s": 15, "duration_s": 10}).json()
    assert h["state"] == "marked" and 4 <= h["at_s"] <= 6
    late = client.post(f"/recitals/{rid}/highlights", headers=host.h, json={"title": "Trop tard (démo)"}).json()
    with SessionLocal() as db:  # this one lies beyond the end of the recording
        db.execute(update(RecitalHighlight).where(RecitalHighlight.id == late["id"]).values(at_s=500))
        db.commit()
    client.post(f"/recitals/{rid}/end", headers=host.h)
    _settle(rid)
    with SessionLocal() as db:
        import_replays(db)
        assert import_replays(db) == 1
    process()  # the replay, then the cut moment (processed like any video)
    process()
    with SessionLocal() as db:
        cut = db.scalars(select(Clip).where(Clip.recital_id == rid, Clip.kind == "highlight")).one()
        assert cut.status == ClipStatus.PENDING_REVIEW and cut.title == "Al-Mulk, verset 1 (démo)"
        assert 8 <= (cut.duration_s or 0) <= 12 and cut.author_id == host.id
        states = {x.title: x.state for x in db.scalars(select(RecitalHighlight)).all()}
        assert states == {"Al-Mulk, verset 1 (démo)": HighlightState.CUT, "Trop tard (démo)": HighlightState.SKIPPED}
        cid = cut.id
    listed = client.get(f"/recitals/{rid}/highlights", headers=host.h).json()
    assert [x["clip_id"] for x in listed if x["state"] == "cut"] == [str(cid)]
    # nobody sees it before a person publishes it; then it is labelled as a highlight
    assert client.get(f"/watch/clips/{cid}", headers=viewer.h).status_code == 404
    reviewer = make_user(Role.COMMITTEE)
    client.put(f"/watch/clips/{cid}/review", headers=reviewer.h, json={"decision": "publish"})
    out = client.get(f"/watch/clips/{cid}", headers=viewer.h).json()
    assert out["kind"] == "highlight" and out["recital_id"] == rid
    # the recital's replay link still points to the full replay, never to a moment
    assert client.get(f"/recitals/{rid}", headers=viewer.h).json()["replay_clip_id"] is None


def test_without_a_replay_marked_moments_are_skipped(client):
    host = member(client, "Hôte fictif")
    rid = recital(client, host)["id"]
    client.post(f"/recitals/{rid}/start", headers=host.h)
    h = client.post(f"/recitals/{rid}/highlights", headers=host.h, json={"title": "Moment (démo)"}).json()
    assert h["state"] == "skipped"
    assert client.delete(f"/recitals/{rid}/highlights/{h['id']}", headers=host.h).status_code == 204
