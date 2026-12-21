"""Search from the home screen (topics and people), guests invited by name to a live (five at most)
and invitations to a community room."""

from datetime import timedelta

from app.db import SessionLocal
from app.models import Clip, ClipStatus, Riwaya, utcnow
from app.services import search as s
from tests.test_connect import member, room
from tests.test_recitals import join, recital


def clip(author, title, description="", surah=None, minutes_ago=0, status=ClipStatus.PUBLISHED, private=False):
    with SessionLocal() as db:
        c = Clip(author_id=author.id, title=title, description=description, riwaya=Riwaya.HAFS, surah=surah,
                 region="Dakar", status=status, private=private, upload_length=1,
                 published_at=utcnow() - timedelta(minutes=minutes_ago) if status == ClipStatus.PUBLISHED else None)
        db.add(c)
        db.commit()
        return str(c.id)


def test_words_are_compared_without_accents_or_small_words():
    assert s.terms("Comment prier ?") == ["prie"]
    assert s.terms("Al-Badri") == s.terms("al badri") == ["al", "badr"]
    assert s.normalize("PRIÈRE du Maghrib") == "priere du maghrib"
    assert s.has(s.normalize("La prière expliquée"), s.terms("prier")[0])
    assert not s.has("salat", "al")  # a word must start with the term


def test_topic_finds_the_videos_that_speak_of_it(client):
    aziz = member(client, "Aziz Fall")
    demba = member(client, "Demba Sow")
    viewer = member(client, "Awa")
    a = clip(aziz, "Comment faire la prière (démo)", minutes_ago=10)
    b = clip(demba, "Les ablutions avant de prier", minutes_ago=5)
    clip(demba, "Sourate Al-Mulk", surah=67)
    clip(aziz, "Prière cachée", status=ClipStatus.PENDING_REVIEW)  # not published: never found
    clip(aziz, "Prière privée", private=True)
    out = client.get("/search", params={"q": "comment prier"}, headers=viewer.h).json()
    assert [c["id"] for c in out["clips"]] == [b, a]  # same number of words: newest first
    assert out["creators"] == []  # nobody is called "prier"


def test_a_name_gives_the_page_and_all_their_videos(client):
    badri = member(client, "Al Badri")
    other = member(client, "Moussa Diop")
    viewer = member(client, "Awa")
    first = clip(badri, "Récital du Coran, fillette de 12 ans", minutes_ago=30)
    second = clip(badri, "Sourate Ya-Sin", surah=36, minutes_ago=20)
    clip(other, "Sourate Ya-Sin", surah=36)
    nobody = member(client, "Al Badri sans vidéo")  # no published video, not verified: not a talent page
    for q in ("Al-Badri", "al badri", "ALBADRI", "Badri"):
        out = client.get("/search", params={"q": q}, headers=viewer.h).json()
        assert [c["user_id"] for c in out["creators"]] == [str(badri.id)], q
        assert {c["id"] for c in out["clips"]} == {first, second}, q
    assert str(nobody.id) not in str(out)
    # a precise search brings the right recitation first, and still the page
    out = client.get("/search", params={"q": "récital le Coran fillette de 12 ans Al-Badri"}, headers=viewer.h).json()
    assert out["clips"][0]["id"] == first
    assert out["creators"][0]["display_name"] == "Al Badri"
    # the surah name works too
    out = client.get("/search", params={"q": "yasin"}, headers=viewer.h).json()
    assert len(out["clips"]) == 0  # "ya sin" is two words in the name
    out = client.get("/search", params={"q": "Ya-Sin"}, headers=viewer.h).json()
    assert len(out["clips"]) == 2


def test_recitals_in_search_but_never_invitation_only(client):
    host = member(client, "Al Badri")
    viewer = member(client, "Awa")
    open_one = recital(client, host, title="Veillée du vendredi")
    recital(client, host, title="Veillée en famille", audience="invite")
    out = client.get("/search", params={"q": "veillée"}, headers=viewer.h).json()
    assert [r["id"] for r in out["recitals"]] == [open_one["id"]]


def test_people_search_for_invitations_shows_name_and_city_only(client):
    me = member(client, "Pape")
    member(client, "Aziz Fall", region="Thiès")
    out = client.get("/search/people", params={"q": "aziz"}, headers=me.h).json()
    assert out == [{"user_id": out[0]["user_id"], "display_name": "Aziz Fall", "region": "Thiès"}]
    assert client.get("/search/people", params={"q": "pape"}, headers=me.h).json() == []  # never myself


def test_host_invites_five_people_by_name_even_to_an_invite_only_live(client):
    host = member(client, "Hôte")
    guests = [member(client, f"Invité {i}") for i in range(6)]
    r = recital(client, host, audience="invite", capacity=10)
    rid = r["id"]
    assert client.get(f"/recitals/{rid}", headers=guests[0].h).status_code == 404  # not invited yet
    ids = [str(g.id) for g in guests]
    assert client.post(f"/recitals/{rid}/guests", headers=guests[0].h, json={"user_ids": ids[1:2]}).status_code == 404
    too_many = client.post(f"/recitals/{rid}/guests", headers=host.h, json={"user_ids": ids})
    assert too_many.status_code == 409 and too_many.json()["detail"]["code"] == "too_many_guests"
    out = client.post(f"/recitals/{rid}/guests", headers=host.h, json={"user_ids": ids[:5]}).json()
    assert out["left"] == 0 and len(out["guests"]) == 5 and out["limit"] == 5
    assert client.post(f"/recitals/{rid}/guests", headers=host.h, json={"user_ids": ids[5:]}).status_code == 409
    # each guest is told, sees the live in Live and takes a place without the code
    note = client.get("/notifications", headers=guests[0].h).json()
    items = note["items"] if isinstance(note, dict) else note
    assert any(n["params"].get("invitation") == "guest" and n["params"]["recital_id"] == rid for n in items)
    assert rid in [x["id"] for x in client.get("/recitals", headers=guests[0].h).json()]
    assert join(client, guests[0], rid).json()["my_seat"] == "seated"
    assert join(client, guests[5], rid).status_code == 404  # not invited, no code
    assert client.get(f"/recitals/{rid}/guests", headers=guests[0].h).status_code == 403


def test_room_members_invite_people(client):
    owner = member(client, "Fatou")
    friend = member(client, "Aziz")
    outsider = member(client, "Moussa")
    fam = room(client, owner, kind="family", name="Famille Sow")
    out = client.post(f"/connect/rooms/{fam['id']}/invite", headers=owner.h, json={"user_ids": [str(friend.id)]})
    assert out.json() == {"invited": 1}
    note = client.get("/notifications", headers=friend.h).json()
    items = note["items"] if isinstance(note, dict) else note
    inv = next(n for n in items if n["params"].get("invitation") == "room")
    assert inv["params"]["room_id"] == fam["id"] and inv["params"]["invite_code"]
    # the code in the invitation lets them in
    joined = client.post("/connect/join", headers=friend.h, json={"invite_code": inv["params"]["invite_code"]})
    assert joined.status_code == 200
    # someone outside a private room cannot invite
    assert client.post(f"/connect/rooms/{fam['id']}/invite", headers=outsider.h,
                       json={"user_ids": [str(owner.id)]}).status_code == 404
