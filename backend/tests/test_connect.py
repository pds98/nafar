"""Nafar Connect: rooms, posts, member-hosted lives, child protection, reports and moderation."""

from datetime import datetime, timedelta, timezone

from app.api.connect import CONSENT_TEXT_VERSION, RULES_VERSION
from app.db import SessionLocal
from app.models import AuditLog, Role, ScopeType
from tests.conftest import make_user

SOON = (datetime.now(timezone.utc) + timedelta(minutes=10)).isoformat()
CONSENT = {"accepted": True, "text_version": CONSENT_TEXT_VERSION}


def member(client, name="Awa", role=Role.LISTENER, scope_type=ScopeType.PLATFORM, scope_id=None, region="Dakar"):
    a = make_user(role, scope_type, scope_id, name=name)
    r = client.put("/connect/profile", headers=a.h, json={
        "display_name": name, "region": region, "country": "SN", "adult": True, "rules_version": RULES_VERSION})
    assert r.status_code == 200, r.text
    return a


def room(client, owner, **kw):
    body = {"kind": "community", "name": "Cercle fictif", "language": "fr"} | kw
    r = client.post("/connect/rooms", headers=owner.h, json=body)
    assert r.status_code == 201, r.text
    return r.json()


def test_profile_is_for_adults_with_current_rules(client, make):
    u = make()
    base = {"display_name": "Moussa", "region": "Thiès", "adult": True, "rules_version": RULES_VERSION}
    assert client.put("/connect/profile", headers=u.h, json=base | {"adult": False}).json()["detail"]["code"] == "adult_only"
    assert client.put("/connect/profile", headers=u.h, json=base | {"rules_version": "old"}).status_code == 409
    # nothing in Connect works without a profile
    r = client.post("/connect/rooms", headers=u.h, json={"kind": "community", "name": "Salon", "language": "fr"})
    assert r.json()["detail"]["code"] == "connect_profile_required"
    assert client.put("/connect/profile", headers=u.h, json=base).status_code == 200
    me = client.get("/connect/profile", headers=u.h).json()
    assert me["display_name"] == "Moussa" and "phone" not in me


def test_family_room_is_private_and_joined_with_its_code(client):
    mum = member(client, "Mère fictive")
    cousin = member(client, "Cousin fictif")
    stranger = member(client, "Inconnu fictif")
    fam = room(client, mum, kind="family", name="Famille Fictive", is_private=False)
    assert fam["is_private"] and fam["invite_code"] and fam["my_role"] == "owner"
    # invisible to others, absent from discovery
    assert client.get(f"/connect/rooms/{fam['id']}", headers=stranger.h).status_code == 404
    assert all(x["id"] != fam["id"] for x in client.get("/connect/rooms", headers=stranger.h).json())
    assert client.post(f"/connect/rooms/{fam['id']}/join", headers=stranger.h, json={"invite_code": "WRONG"}).status_code == 404
    # the code, typed in lower case, works
    joined = client.post("/connect/join", headers=cousin.h, json={"invite_code": fam["invite_code"].lower()})
    assert joined.status_code == 200 and joined.json()["my_role"] == "member"
    assert joined.json()["invite_code"] == fam["invite_code"]  # family members can invite relatives
    members = client.get(f"/connect/rooms/{fam['id']}/members", headers=cousin.h).json()
    assert [m["display_name"] for m in members] == ["Mère fictive", "Cousin fictif"]
    assert all("phone" not in m for m in members)
    # a new code stops the old one
    new = client.post(f"/connect/rooms/{fam['id']}/invite-code", headers=mum.h).json()["invite_code"]
    assert new != fam["invite_code"]
    assert client.post("/connect/join", headers=stranger.h, json={"invite_code": fam["invite_code"]}).status_code == 404


def test_regional_rooms_are_opened_by_that_regions_coordinator(client):
    listener = member(client, "Ali")
    coord = member(client, "Coordinatrice", Role.REGIONAL_COORD, ScopeType.REGION, "Dakar")
    body = {"kind": "regional", "name": "Dakar", "language": "wo", "region": "Dakar", "is_private": True}
    assert client.post("/connect/rooms", headers=listener.h, json=body).status_code == 403
    assert client.post("/connect/rooms", headers=coord.h, json=body | {"region": "Thiès"}).status_code == 403
    r = room(client, coord, **body)
    assert r["kind"] == "regional" and not r["is_private"] and r["invite_code"] is None


def test_rooms_are_listed_by_name_never_by_size(client):
    a, b = member(client, "Amina"), member(client, "Binta")
    big = room(client, a, name="Zawiya fictive")
    small = room(client, a, name="Atelier fictif")
    for _ in range(3):
        client.post(f"/connect/rooms/{big['id']}/join", headers=member(client, "Xavier").h)
    client.post(f"/connect/rooms/{small['id']}/join", headers=b.h)
    names = [x["name"] for x in client.get("/connect/rooms", headers=b.h).json()]
    assert names == ["Atelier fictif", "Zawiya fictive"]


def test_posts_likes_and_reports_hide_then_moderator_decides(client):
    owner = member(client, "Hôte")
    author = member(client, "Auteur")
    readers = [member(client, f"Lecteur {i}") for i in range(3)]
    outsider = member(client, "Dehors")
    r = room(client, owner)
    for u in (author, *readers):
        assert client.post(f"/connect/rooms/{r['id']}/join", headers=u.h).status_code == 200
    assert client.post(f"/connect/rooms/{r['id']}/posts", headers=outsider.h, json={"body": "Salut"}).status_code == 403
    post = client.post(f"/connect/rooms/{r['id']}/posts", headers=author.h, json={"body": "Bonjour à tous"}).json()
    like = client.post(f"/connect/posts/{post['id']}/like", headers=readers[0].h).json()
    assert like == {"liked": True, "likes": 1}
    assert client.post(f"/connect/posts/{post['id']}/like", headers=readers[0].h).json()["likes"] == 1  # once each
    # three reports hide the post for everyone but its author and the moderators
    for u in readers:
        assert client.post("/connect/reports", headers=u.h, json={
            "target_type": "post", "target_id": post["id"], "reason": "spam"}).status_code == 201
    feed = lambda who: client.get(f"/connect/rooms/{r['id']}/posts", headers=who.h).json()  # noqa: E731
    assert feed(readers[0]) == []
    assert feed(author)[0]["status"] == "hidden"
    assert feed(owner)[0]["status"] == "hidden"
    reports = client.get(f"/connect/rooms/{r['id']}/reports", headers=owner.h).json()
    assert len(reports) == 3 and reports[0]["excerpt"] == "Bonjour à tous"
    assert all("reporter_id" not in x for x in reports)  # moderators never see who reported
    assert client.get(f"/connect/rooms/{r['id']}/reports", headers=readers[0].h).status_code == 403
    out = client.put(f"/connect/reports/{reports[0]['id']}/review", headers=owner.h,
                     json={"action": "remove_post", "note": "Publicité"}).json()
    assert out["status"] == "actioned"
    assert client.get(f"/connect/rooms/{r['id']}/reports", headers=owner.h).json() == []  # all three closed
    assert feed(author) == []
    # suspending a room is for platform moderators only
    p2 = client.post(f"/connect/rooms/{r['id']}/posts", headers=author.h, json={"body": "Encore"}).json()
    client.post("/connect/reports", headers=readers[1].h, json={"target_type": "post", "target_id": p2["id"],
                                                                 "reason": "other"})
    rep = client.get(f"/connect/rooms/{r['id']}/reports", headers=owner.h).json()[0]
    assert client.put(f"/connect/reports/{rep['id']}/review", headers=owner.h,
                      json={"action": "suspend_room", "note": "x"}).status_code == 403


def test_room_live_counts_and_likes_only_outside_recitation(client):
    host = member(client, "Hôte")
    viewer = member(client, "Spectatrice")
    r = room(client, host)
    client.post(f"/connect/rooms/{r['id']}/join", headers=viewer.h)
    # plain members host only when the room allows it
    assert client.post(f"/connect/rooms/{r['id']}/lives", headers=viewer.h,
                       json={"title": "Mon direct", "scheduled_at": SOON}).status_code == 403
    live = client.post(f"/connect/rooms/{r['id']}/lives", headers=host.h,
                       json={"title": "Veillée fictive", "scheduled_at": SOON}).json()
    assert live["status"] == "scheduled" and live["can_host"]
    assert client.post(f"/connect/lives/{live['id']}/start", headers=viewer.h).status_code == 403
    on = client.post(f"/connect/lives/{live['id']}/start", headers=host.h).json()
    assert on["status"] == "live" and on["simulated"]
    assert client.get(f"/connect/rooms/{r['id']}", headers=viewer.h).json()["live_now"]
    # playback through the simulated provider, then a heartbeat counts one viewer
    pb = client.post(f"/connect/lives/{live['id']}/playback", headers=viewer.h).json()
    assert client.get(f"/sim-stream/{live['id']}/master.m3u8", params={"token": pb["token"]}).status_code == 200
    assert client.post(f"/connect/lives/{live['id']}/heartbeat", json={"token": pb["token"]}).status_code == 204
    assert client.post(f"/connect/lives/{live['id']}/like", headers=viewer.h).json() == {"liked": True, "likes": 1}
    state = client.get(f"/connect/lives/{live['id']}", headers=viewer.h).json()
    assert state["viewers"] == 1 and state["likes"] == 1
    # recitation: counters disappear, likes refused, the silent Light stays
    assert client.put(f"/connect/lives/{live['id']}/recitation", headers=viewer.h, json={"active": True}).status_code == 403
    client.put(f"/connect/lives/{live['id']}/recitation", headers=host.h, json={"active": True})
    quiet = client.get(f"/connect/lives/{live['id']}", headers=viewer.h).json()
    assert quiet["recitation_active"] and quiet["viewers"] is None and quiet["likes"] is None
    assert client.post(f"/connect/lives/{live['id']}/like", headers=host.h).json()["detail"]["code"] == \
        "recitation_in_progress"
    assert client.post(f"/connect/lives/{live['id']}/light", headers=viewer.h).json() == {"lit": True, "lights": 1}
    assert client.post(f"/connect/lives/{live['id']}/light", headers=viewer.h).json()["lights"] == 1  # one each
    ended = client.post(f"/connect/lives/{live['id']}/end", headers=host.h).json()
    assert ended["status"] == "ended"
    assert client.get(f"/sim-stream/{live['id']}/master.m3u8", params={"token": pb["token"]}).status_code == 410


def test_child_in_a_live_needs_consent_and_review_outside_family(client):
    parent = member(client, "Parent fictif")
    mod = member(client, "Modératrice", Role.COMMITTEE)
    public = member(client, "Public")
    r = room(client, parent, name="Daara fictive en ligne")
    body = {"title": "Mon fils récite", "scheduled_at": SOON, "features_minor": True}
    assert client.post(f"/connect/rooms/{r['id']}/lives", headers=parent.h, json=body).json()["detail"]["code"] == \
        "consent_required"
    bad = body | {"consent": {"accepted": True, "text_version": "old"}}
    assert client.post(f"/connect/rooms/{r['id']}/lives", headers=parent.h, json=bad).status_code == 409
    live = client.post(f"/connect/rooms/{r['id']}/lives", headers=parent.h, json=body | {"consent": CONSENT}).json()
    assert live["status"] == "pending_review"
    assert client.post(f"/connect/lives/{live['id']}/start", headers=parent.h).json()["detail"]["code"] == \
        "awaiting_review"
    # a child is never shown to people outside the room, even in a public room
    assert client.get(f"/connect/lives/{live['id']}", headers=public.h).status_code == 404
    queue = client.get("/connect/moderation/lives", headers=mod.h).json()
    assert [x["id"] for x in queue] == [live["id"]]
    assert client.get("/connect/moderation/lives", headers=public.h).status_code == 403
    assert client.put(f"/connect/lives/{live['id']}/review", headers=mod.h, json={"approve": False}).status_code == 422
    ok = client.put(f"/connect/lives/{live['id']}/review", headers=mod.h, json={"approve": True}).json()
    assert ok["status"] == "scheduled"
    client.post(f"/connect/lives/{live['id']}/start", headers=parent.h)
    assert all(x["id"] != live["id"] for x in client.get("/connect/lives", headers=public.h).json())
    assert client.post(f"/connect/lives/{live['id']}/playback", headers=public.h).status_code == 404
    with SessionLocal() as db:
        assert db.query(AuditLog).filter(AuditLog.action == "consent.granted").count() == 1
    # in a family room, the parent's consent is enough
    fam = room(client, parent, kind="family", name="Famille fictive")
    flive = client.post(f"/connect/rooms/{fam['id']}/lives", headers=parent.h, json=body | {"consent": CONSENT}).json()
    assert flive["status"] == "scheduled"


def test_public_lives_feed_is_by_time(client):
    host = member(client, "Hôte")
    other = member(client, "Autre")
    r = room(client, host, members_can_host=True)
    client.post(f"/connect/rooms/{r['id']}/join", headers=other.h)
    later = (datetime.now(timezone.utc) + timedelta(hours=3)).isoformat()
    a = client.post(f"/connect/rooms/{r['id']}/lives", headers=other.h, json={"title": "Plus tard", "scheduled_at": later})
    b = client.post(f"/connect/rooms/{r['id']}/lives", headers=host.h, json={"title": "Bientôt", "scheduled_at": SOON})
    assert a.status_code == b.status_code == 201
    feed = client.get("/connect/lives", headers=member(client, "Visiteur").h).json()
    assert [x["title"] for x in feed] == ["Bientôt", "Plus tard"]


def test_removed_member_cannot_come_back_and_their_live_ends(client):
    owner = member(client, "Propriétaire")
    troll = member(client, "Perturbateur")
    fam = room(client, owner, kind="family", name="Famille fictive", members_can_host=True)
    client.post("/connect/join", headers=troll.h, json={"invite_code": fam["invite_code"]})
    live = client.post(f"/connect/rooms/{fam['id']}/lives", headers=troll.h,
                       json={"title": "Direct", "scheduled_at": SOON}).json()
    client.post(f"/connect/lives/{live['id']}/start", headers=troll.h)
    assert client.post(f"/connect/rooms/{fam['id']}/members/{owner.id}/remove", headers=troll.h).status_code == 403
    assert client.post(f"/connect/rooms/{fam['id']}/members/{troll.id}/remove", headers=owner.h,
                       json={"reason": "Insultes"}).status_code == 204
    assert client.get(f"/connect/lives/{live['id']}", headers=owner.h).json()["status"] == "ended"
    assert client.post("/connect/join", headers=troll.h, json={"invite_code": fam["invite_code"]}).status_code == 403


def test_platform_moderation_suspends_rooms_and_bans_accounts(client):
    owner = member(client, "Propriétaire")
    admin = member(client, "Admin", Role.PLATFORM_ADMIN)
    coord_thies = member(client, "Coord Thiès", Role.REGIONAL_COORD, ScopeType.REGION, "Thiès")
    r = room(client, owner, region="Dakar")
    live = client.post(f"/connect/rooms/{r['id']}/lives", headers=owner.h,
                       json={"title": "Direct", "scheduled_at": SOON}).json()
    # a regional coordinator only moderates their own region
    assert client.put(f"/connect/rooms/{r['id']}/status", headers=coord_thies.h,
                      json={"status": "suspended", "reason": "x"}).status_code == 403
    assert client.put(f"/connect/rooms/{r['id']}/status", headers=admin.h, json={"status": "suspended"}).status_code == 422
    s = client.put(f"/connect/rooms/{r['id']}/status", headers=admin.h,
                   json={"status": "suspended", "reason": "Contenu contraire aux règles"}).json()
    assert s["status"] == "suspended"
    assert client.get(f"/connect/lives/{live['id']}", headers=owner.h).json()["status"] == "ended"
    assert client.post(f"/connect/rooms/{r['id']}/posts", headers=owner.h, json={"body": "x"}).json()["detail"]["code"] \
        == "room_suspended"
    assert client.get(f"/connect/rooms/{r['id']}", headers=member(client, "Visiteur").h).status_code == 404
    assert [x["id"] for x in client.get("/connect/moderation/rooms", headers=admin.h).json()] == [r["id"]]
    assert client.get("/connect/moderation/rooms", headers=coord_thies.h).json() == []
    # community ban
    assert client.put(f"/connect/users/{owner.id}/ban", headers=coord_thies.h,
                      json={"banned": True, "reason": "x"}).status_code == 403
    assert client.put(f"/connect/users/{owner.id}/ban", headers=admin.h,
                      json={"banned": True, "reason": "Harcèlement répété"}).json()["status"] == "banned"
    assert client.post("/connect/rooms", headers=owner.h, json={"kind": "community", "name": "Nouveau",
                                                                 "language": "fr"}).json()["detail"]["code"] == "connect_banned"
