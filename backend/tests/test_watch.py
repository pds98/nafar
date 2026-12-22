"""Nafar Watch videos: posting, processing, human review, feed by time, likes, views, comments,
reports, follows and the verified talent badge."""

import subprocess
import tempfile
from pathlib import Path

from app.api.connect import CONSENT_TEXT_VERSION
from app.models import Role
from app.services.clips import process_pending_clips
from tests.conftest import make_user
from tests.test_connect import member

TUS = {"Tus-Resumable": "1.0.0"}
CONSENT = {"accepted": True, "text_version": CONSENT_TEXT_VERSION}


def video_file(seconds: float = 4.0, gps: str = "") -> bytes:
    """A synthetic test pattern with a tone (never a voice), optionally tagged with a location."""
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "v.mp4"
        cmd = ["ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", f"testsrc=size=320x240:rate=10:duration={seconds}",
               "-f", "lavfi", "-i", f"sine=frequency=440:duration={seconds}", "-shortest",
               "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac"]
        if gps:
            cmd += ["-metadata", f"location={gps}", "-metadata", "title=Secret title"]
        subprocess.run([*cmd, str(out)], check=True)
        return out.read_bytes()


def post_clip(client, author, data: bytes, **kw):
    body = {"title": "Sourate Al-Mulk (démo)", "riwaya": "hafs", "surah": 67, "ayah_from": 1, "ayah_to": 5,
            "upload_length": len(data)} | kw
    r = client.post("/watch/clips", headers=author.h, json=body)
    assert r.status_code == 201, r.text
    out = r.json()
    url = out["upload_url"]
    h = {**author.h, **TUS, "Content-Type": "application/offset+octet-stream"}
    half = len(data) // 2
    assert client.patch(url, headers={**h, "Upload-Offset": "0"}, content=data[:half]).status_code == 204
    offset = int(client.head(url, headers={**author.h, **TUS}).headers["Upload-Offset"])
    r = client.patch(url, headers={**h, "Upload-Offset": str(offset)}, content=data[offset:])
    assert r.status_code == 204, r.text
    return out["clip"]["id"]


def process():
    from app.db import SessionLocal

    with SessionLocal() as db:
        return process_pending_clips(db, limit=20)


def publish(client, reviewer, clip_id):
    r = client.put(f"/watch/clips/{clip_id}/review", headers=reviewer.h, json={"decision": "publish"})
    assert r.status_code == 200, r.text
    return r.json()


def test_video_is_reviewed_by_a_person_before_anyone_sees_it(client):
    author = member(client, "Talent fictif", region="Thiès")
    viewer = member(client, "Spectatrice fictive")
    reviewer = make_user(Role.COMMITTEE)
    cid = post_clip(client, author, video_file(gps="+14.7+17.4"))
    assert client.get(f"/watch/clips/{cid}", headers=author.h).json()["status"] == "processing"
    assert process() == 1
    mine = client.get(f"/watch/clips/{cid}", headers=author.h).json()
    assert mine["status"] == "pending_review" and mine["region"] == "Thiès" and mine["surah_name"] == "Al-Mulk"
    assert mine["poster_url"] and mine["video_url"]  # the author can check what was processed
    # not visible to others, not in the feed
    assert client.get(f"/watch/clips/{cid}", headers=viewer.h).status_code == 404
    assert client.get("/watch/feed", headers=viewer.h).json() == []
    # the author cannot publish their own video, even with the right
    from tests.conftest import add_role
    add_role(author, Role.COMMITTEE)
    assert client.put(f"/watch/clips/{cid}/review", headers=author.h, json={"decision": "publish"}).status_code == 403
    queue = client.get("/watch/review/clips", headers=reviewer.h).json()
    assert [c["id"] for c in queue] == [cid]
    assert client.get("/watch/review/clips", headers=viewer.h).status_code == 403
    publish(client, reviewer, cid)
    feed = client.get("/watch/feed", headers=viewer.h).json()
    assert [c["id"] for c in feed] == [cid] and feed[0]["author_name"] == "Talent fictif"
    # the file plays through its signed link, with Range, and carries none of the original metadata
    url = feed[0]["video_url"].replace("http://testserver", "")
    r = client.get(url, headers={"Range": "bytes=0-99"})
    assert r.status_code == 206 and len(r.content) == 100 and r.headers["content-type"] == "video/mp4"
    full = client.get(url).content
    assert b"Secret title" not in full and b"+14.7" not in full
    assert client.get(url.split("?")[0] + "?t=forged").status_code == 403
    poster = client.get(feed[0]["poster_url"].replace("http://testserver", ""))
    assert poster.status_code == 200 and poster.content[:2] == b"\xff\xd8"


def test_rejection_tells_the_author_why_and_deletes_the_files(client):
    author = member(client, "Talent fictif")
    reviewer = make_user(Role.MEDIA_TEAM)
    cid = post_clip(client, author, video_file())
    process()
    r = client.put(f"/watch/clips/{cid}/review", headers=reviewer.h, json={"decision": "reject"})
    assert r.json()["detail"]["code"] == "note_required"
    r = client.put(f"/watch/clips/{cid}/review", headers=reviewer.h,
                   json={"decision": "reject", "note": "Lecture Warsh annoncée Hafs"})
    assert r.status_code == 200
    mine = client.get(f"/watch/clips/{cid}", headers=author.h).json()
    assert mine["status"] == "rejected" and mine["status_reason"] == "Lecture Warsh annoncée Hafs"
    assert mine["video_url"] is None


def test_a_child_is_kept_as_sound_only_with_consent(client):
    teacher = member(client, "Maître fictif")
    reviewer = make_user(Role.COMMITTEE)
    data = video_file()
    r = client.post("/watch/clips", headers=teacher.h, json={
        "title": "Élève du daara (démo)", "riwaya": "warsh", "upload_length": len(data), "features_minor": True})
    assert r.json()["detail"]["code"] == "consent_required"
    cid = post_clip(client, teacher, data, features_minor=True, consent=CONSENT, riwaya="warsh",
                    surah=1, ayah_from=1, ayah_to=7)
    process()
    publish(client, reviewer, cid)
    clip = client.get(f"/watch/clips/{cid}", headers=teacher.h).json()
    assert clip["audio_only"] and clip["poster_url"] is None and clip["features_minor"]
    r = client.get(clip["video_url"].replace("http://testserver", ""))
    assert r.headers["content-type"] == "audio/mp4"


def test_verses_must_exist_in_the_chosen_reading(client):
    author = member(client, "Talent fictif")
    r = client.post("/watch/clips", headers=author.h, json={
        "title": "Al-Fatiha", "riwaya": "hafs", "surah": 1, "ayah_from": 1, "ayah_to": 9, "upload_length": 10})
    assert r.status_code == 422 and r.json()["detail"]["code"] == "bad_reference"
    # nothing without a community profile (adults only)
    stranger = make_user()
    r = client.post("/watch/clips", headers=stranger.h, json={"title": "Test", "riwaya": "hafs", "upload_length": 10})
    assert r.json()["detail"]["code"] == "connect_profile_required"


def test_likes_views_comments_saves_and_feed_by_time_only(client):
    author = member(client, "Talent fictif")
    fan = member(client, "Fan fictif")
    other = member(client, "Autre fictif")
    reviewer = make_user(Role.COMMITTEE)
    first = post_clip(client, author, video_file(), title="Première")
    second = post_clip(client, author, video_file(), title="Deuxième")
    process()
    publish(client, reviewer, first)
    publish(client, reviewer, second)
    # many likes on the older one do not move it up: time order only
    assert client.post(f"/watch/clips/{first}/like", headers=fan.h).json() == {"active": True, "count": 1}
    assert client.post(f"/watch/clips/{first}/like", headers=other.h).json() == {"active": True, "count": 2}
    assert client.post(f"/watch/clips/{first}/like", headers=fan.h).json()["count"] == 2  # once per person
    feed = client.get("/watch/feed", headers=fan.h).json()
    assert [c["title"] for c in feed] == ["Deuxième", "Première"]
    assert feed[1]["likes"] == 2 and feed[1]["liked_by_me"]
    # views: one per person
    for _ in range(3):
        client.post(f"/watch/clips/{first}/view", headers=fan.h)
    assert client.post(f"/watch/clips/{first}/view", headers=other.h).json()["count"] == 2
    # comments: the video's author removes one, a stranger cannot
    c = client.post(f"/watch/clips/{first}/comments", headers=fan.h, json={"body": "Machallah"}).json()
    c2 = client.post(f"/watch/clips/{first}/comments", headers=other.h, json={"body": "Hors sujet"}).json()
    assert client.delete(f"/watch/comments/{c['id']}", headers=other.h).status_code == 403
    assert client.delete(f"/watch/comments/{c2['id']}", headers=author.h).status_code == 204
    assert [x["body"] for x in client.get(f"/watch/clips/{first}/comments", headers=fan.h).json()] == ["Machallah"]
    # saves
    client.post(f"/watch/clips/{second}/save", headers=fan.h)
    assert [x["id"] for x in client.get("/watch/clips/saved", headers=fan.h).json()] == [second]
    # filters
    assert client.get("/watch/feed?riwaya=warsh", headers=fan.h).json() == []
    assert len(client.get("/watch/feed?surah=67", headers=fan.h).json()) == 2


def test_follow_feed_badge_and_reports(client):
    author = member(client, "Talent fictif")
    fan = member(client, "Fan fictif")
    reviewer = make_user(Role.COMMITTEE)
    cid = post_clip(client, author, video_file())
    process()
    publish(client, reviewer, cid)
    assert client.get("/watch/feed?scope=following", headers=fan.h).json() == []
    assert client.post(f"/watch/creators/{fan.id}/follow", headers=fan.h).json()["detail"]["code"] == "self_follow"
    prof = client.post(f"/watch/creators/{author.id}/follow", headers=fan.h).json()
    assert prof["followers"] == 1 and prof["following"] and prof["clips"] == 1 and not prof["verified"]
    assert len(client.get("/watch/feed?scope=following", headers=fan.h).json()) == 1
    # the committee verifies the talent and notes where they were discovered
    assert client.put(f"/watch/creators/{author.id}/verify", headers=fan.h, json={"verified": True}).status_code == 403
    v = client.put(f"/watch/creators/{author.id}/verify", headers=reviewer.h,
                   json={"verified": True, "discovered_note": "Découvert en tournée, étape de Thiès"}).json()
    assert v["verified"] and v["discovered_note"].startswith("Découvert")
    assert client.get("/watch/feed", headers=fan.h).json()[0]["author_verified"]
    # three reports hide the video until a reviewer looks again
    for i in range(3):
        u = member(client, f"Signaleur {i}")
        r = client.post(f"/watch/clips/{cid}/report", headers=u.h, json={"reason": "other"})
    assert r.json()["hidden"]
    assert client.get("/watch/feed", headers=fan.h).json() == []
    publish(client, reviewer, cid)
    assert len(client.get("/watch/feed", headers=fan.h).json()) == 1


def test_author_takes_a_video_down(client):
    author = member(client, "Talent fictif")
    fan = member(client, "Fan fictif")
    reviewer = make_user(Role.COMMITTEE)
    cid = post_clip(client, author, video_file())
    process()
    url = publish(client, reviewer, cid)["video_url"].replace("http://testserver", "")
    assert client.delete(f"/watch/clips/{cid}", headers=fan.h).status_code == 404
    assert client.delete(f"/watch/clips/{cid}", headers=author.h).status_code == 204
    assert client.get("/watch/feed", headers=fan.h).json() == []
    assert client.get(url).status_code == 404


def test_verified_quran_text_under_recitations(client):
    r = client.get("/quran/verses", params={"surah": 1, "first": 1, "last": 7, "lang": "fr"}).json()
    assert r["available"] and r["translation_lang"] == "fr" and len(r["verses"]) == 7
    assert r["verses"][0]["text"].startswith("بِسۡمِ") and "Allah" in r["verses"][0]["translation"]
    en = client.get("/quran/verses", params={"surah": 112, "first": 1, "last": 4, "lang": "en"}).json()
    assert en["translation_lang"] == "en" and len(en["verses"]) == 4
    ar = client.get("/quran/verses", params={"surah": 2, "first": 255, "lang": "ar"}).json()
    assert ar["translation_lang"] is None and ar["verses"][0]["translation"] is None
    wo = client.get("/quran/verses", params={"surah": 2, "first": 255, "lang": "wo"}).json()
    assert wo["translation_lang"] == "wo" and wo["verses"][0]["translation"].startswith("Yàlla")
    # every verse also comes in Latin letters (Tanzil), to read along
    assert r["verses"][0]["transliteration"] == "Bismi Allahi alrrahmani alrraheemi"
    assert en["verses"][0]["transliteration"] == "Qul huwa Allahu ahadun"
    # a Wolof verse that the dataset cut in two is left out rather than shown wrong
    assert client.get("/quran/verses", params={"surah": 50, "first": 27, "lang": "wo"}).json()["verses"][0][
        "translation"] is None
    # Warsh: never Hafs text under a Warsh recitation
    w = client.get("/quran/verses", params={"surah": 1, "first": 1, "last": 7, "riwaya": "warsh"}).json()
    assert not w["available"] and w["verses"] == []
    bad = client.get("/quran/verses", params={"surah": 1, "first": 1, "last": 8})
    assert bad.json()["detail"]["code"] == "bad_reference"


def test_team_selections_and_young_talents(client):
    author = member(client, "Talent fictif")
    viewer = member(client, "Spectatrice fictive")
    reviewer = make_user(Role.COMMITTEE)
    adult = post_clip(client, author, video_file())
    child = post_clip(client, author, video_file(), features_minor=True, consent=CONSENT)
    process()
    publish(client, reviewer, adult)
    publish(client, reviewer, child)
    assert [c["id"] for c in client.get("/watch/feed", params={"young": True}, headers=viewer.h).json()] == [child]

    body = {"title": "Talents découverts (démo)", "clip_ids": [child, adult]}
    assert client.post("/watch/collections", headers=viewer.h, json=body).status_code == 403
    col = client.post("/watch/collections", headers=reviewer.h, json=body).json()
    assert col["clips"] == 2 and [c["id"] for c in col["preview"]] == [child, adult]  # the team's order
    listed = client.get("/watch/collections", headers=viewer.h).json()
    assert [c["id"] for c in listed] == [col["id"]]
    assert [c["id"] for c in client.get(f"/watch/collections/{col['id']}/clips", headers=viewer.h).json()] == [child, adult]
    # hidden selection: gone for viewers
    client.put(f"/watch/collections/{col['id']}", headers=reviewer.h, json={**body, "active": False})
    assert client.get("/watch/collections", headers=viewer.h).json() == []
    assert client.get(f"/watch/collections/{col['id']}/clips", headers=viewer.h).status_code == 404
    # a clip that is not published cannot be selected
    pending = post_clip(client, author, video_file())
    r = client.put(f"/watch/collections/{col['id']}", headers=reviewer.h, json={**body, "clip_ids": [pending]})
    assert r.json()["detail"]["code"] == "clip_not_published"
    # verified talents, by name
    client.put(f"/watch/creators/{author.id}/verify", headers=reviewer.h, json={"verified": True})
    assert [c["display_name"] for c in client.get("/watch/creators", headers=viewer.h).json()] == ["Talent fictif"]


def test_private_videos_stay_with_their_author_and_need_review_to_go_public(client):
    author, other = member(client, "Talent fictif"), member(client, "Voisin")
    reviewer = make_user(Role.COMMITTEE)
    cid = post_clip(client, author, video_file(4.0), private=True)
    process()
    mine = client.get(f"/watch/clips/{cid}", headers=author.h).json()
    assert mine["status"] == "private" and mine["private"] and mine["video_url"]  # ready, no review needed
    assert client.get(f"/watch/clips/{cid}", headers=other.h).status_code == 404
    assert client.get(f"/watch/clips/{cid}", headers=reviewer.h).status_code == 404  # not even reviewers
    assert all(c["id"] != cid for c in client.get("/watch/feed", headers=other.h).json())
    # the author plays it from the disk, with seeking (Range)
    video = client.get(mine["video_url"], headers={"Range": "bytes=0-99"})
    assert video.status_code == 206 and len(video.content) == 100 and video.headers["content-type"] == "video/mp4"
    assert client.get(mine["poster_url"]).headers["content-type"] == "image/jpeg"
    # going public: a person listens first
    r = client.put(f"/watch/clips/{cid}/visibility", headers=author.h, json={"private": False})
    assert r.json()["status"] == "pending_review" and not r.json()["private"]
    assert client.put(f"/watch/clips/{cid}/visibility", headers=other.h, json={"private": True}).status_code == 404
    publish(client, reviewer, cid)
    assert any(c["id"] == cid for c in client.get("/watch/feed", headers=other.h).json())
    # and back to private at any time
    assert client.put(f"/watch/clips/{cid}/visibility", headers=author.h, json={"private": True}).json()["status"] == "private"
    assert client.get(f"/watch/clips/{cid}", headers=other.h).status_code == 404


def test_upload_quota_and_disk_floor(client, monkeypatch):
    from app.api import watch as watch_api
    from app.config import get_settings

    author = member(client, "Talent fictif")
    monkeypatch.setattr(get_settings(), "upload_quota_mb", 1)
    q = client.get("/watch/quota", headers=author.h).json()
    assert q == {"used_bytes": 0, "quota_bytes": 1024 * 1024, "uploads_paused": False}
    body = {"title": "Trop lourde (démo)", "riwaya": "hafs", "upload_length": 2 * 1024 * 1024}
    r = client.post("/watch/clips", headers=author.h, json=body)
    assert r.status_code == 413 and r.json()["detail"]["code"] == "quota_exceeded"
    monkeypatch.setattr(watch_api, "_disk_low", lambda: True)
    r = client.post("/watch/clips", headers=author.h, json=body | {"upload_length": 1000})
    assert r.status_code == 507 and r.json()["detail"]["code"] == "server_full"


def test_free_human_recitations_never_mix_hafs_and_warsh(client):
    every = client.get("/quran/reciters").json()
    assert len(every) >= 20 and len({r["id"] for r in every}) == len(every)
    hafs = client.get("/quran/reciters", params={"riwaya": "hafs"}).json()
    warsh = client.get("/quran/reciters", params={"riwaya": "warsh"}).json()
    assert hafs and warsh and len(hafs) + len(warsh) == len(every)
    assert all(r["riwaya"] == "hafs" and r["mode"] == "ayah" for r in hafs)
    assert all(r["riwaya"] == "warsh" and r["mode"] == "surah" for r in warsh)  # follows no Hafs verse split
    for r in every:
        assert r["url"].startswith("https://") and "{sss}" in r["url"]
        assert ("{aaa}" in r["url"]) == (r["mode"] == "ayah")
        assert r["source"] in ("EveryAyah.com", "MP3Quran.net")
    alafasy = next(r for r in hafs if r["id"] == "alafasy")
    assert alafasy["url"].format(sss="067", aaa="001") == "https://everyayah.com/data/Alafasy_128kbps/067001.mp3"


def test_the_mushaf_page_by_page(client):
    index = client.get("/quran/pages").json()
    assert index["pages"] == 604 and len(index["starts"]) == 604
    assert index["starts"][:3] == [[1, 1], [2, 1], [2, 6]] and index["starts"][-1] == [112, 1]
    assert "fr" in index["langs"] and "en" in index["langs"]
    first = client.get("/quran/page/1").json()
    assert [v["number"] for v in first["verses"]] == list(range(1, 8)) and first["juz"] == 1
    assert first["surahs"] == [{"number": 1, "name_ar": first["surahs"][0]["name_ar"], "name_translit": "Al-Faatiha",
                                "ayahs": 7, "starts": True, "basmala": None}]
    v1 = first["verses"][0]
    assert v1["text"].startswith("بِسۡمِ") and v1["translations"]["fr"].startswith("Au nom d'Allah")
    assert v1["translations"]["en"].startswith("In the name of Allah")
    assert v1["translations"]["wo"].startswith("Ci turu Yàlla")
    assert index["langs"] == ["fr", "en", "wo"]
    # Every verse is on exactly one page, in order.
    seen = []
    for p in (2, 3, 50, 582, 603, 604):
        seen.append(client.get(f"/quran/page/{p}").json())
    assert seen[0]["verses"][0] == {**seen[0]["verses"][0], "surah": 2, "number": 1}
    assert seen[0]["verses"][-1]["number"] == 5 and seen[1]["verses"][0]["number"] == 6
    assert seen[2]["surahs"][0]["number"] == 3 and seen[2]["surahs"][0]["starts"] and seen[2]["juz"] == 3
    assert seen[2]["surahs"][0]["basmala"] == v1["text"]
    assert seen[3]["verses"][0]["surah"] == 78 and seen[3]["juz"] == 30
    last = seen[5]
    assert [s["number"] for s in last["surahs"]] == [112, 113, 114] and all(s["starts"] for s in last["surahs"])
    assert last["verses"][-1] == {**last["verses"][-1], "surah": 114, "number": 6}
    from app.services import academy
    assert sum(len(academy.page_verses(p)) for p in range(1, 605)) == 6236
    assert client.get("/quran/page/605").status_code == 422


def test_meanings_read_by_a_human_voice(client):
    voices = client.get("/quran/meaning-voices").json()
    assert voices and all(v["url"].startswith("https://") and "{aaa}" in v["url"] for v in voices)
    en = next(v for v in voices if v["lang"] == "en")
    assert en["name"] == "Ibrahim Walk" and en["translation"] == "Saheeh International"


def test_author_adds_a_video_to_talents(client):
    """A filmed video goes to the Talents page AND the home feed, only once a person has reviewed it."""
    demba = member(client, "Demba fictif", region="Dakar")
    other = member(client, "Autre talent fictif")
    viewer = member(client, "Spectatrice fictive")
    reviewer = make_user(Role.COMMITTEE)
    data = video_file()
    cid = post_clip(client, demba, data, in_talents=True)
    plain = post_clip(client, demba, data)
    process()

    def talents(**params):
        r = client.get("/watch/talents", headers=viewer.h, params=params)
        assert r.status_code == 200, r.text
        return r.json()

    assert talents() == []  # not reviewed yet
    publish(client, reviewer, plain)
    assert talents() == []  # published, but its author did not choose Talents
    publish(client, reviewer, cid)
    page = talents()
    assert [t["creator"]["display_name"] for t in page] == ["Demba fictif"]
    assert [c["id"] for c in page[0]["clips"]] == [cid]
    assert {c["id"] for c in client.get("/watch/feed", headers=viewer.h).json()} == {cid, plain}

    # the latest video first, whatever its likes; `before` pages backwards
    second = post_clip(client, other, data, in_talents=True)
    process()
    publish(client, reviewer, second)
    client.post(f"/watch/clips/{cid}/like", headers=viewer.h)
    page = talents()
    assert [t["creator"]["user_id"] for t in page] == [str(other.id), str(demba.id)]
    assert [t["creator"]["user_id"] for t in talents(before=page[0]["latest_at"])] == [str(demba.id)]

    # only the author decides, and can change their mind; the video stays in the feed
    url = f"/watch/clips/{cid}/talents"
    assert client.put(url, headers=viewer.h, json={"in_talents": False}).status_code == 404
    assert client.put(url, headers=demba.h, json={"in_talents": False}).json()["in_talents"] is False
    assert [t["creator"]["user_id"] for t in talents()] == [str(other.id)]
    assert cid in {c["id"] for c in client.get("/watch/feed", headers=viewer.h).json()}
    # a private video never shows, even when marked for Talents
    client.put(url, headers=demba.h, json={"in_talents": True})
    client.put(f"/watch/clips/{cid}/visibility", headers=demba.h, json={"private": True})
    assert [t["creator"]["user_id"] for t in talents()] == [str(other.id)]


def test_web_app_can_follow_an_upload(client):
    """A browser hides tus headers from the web app unless the server exposes them."""
    from app.config import get_settings

    author = member(client, "Talent du web")
    r = client.post("/watch/clips", headers=author.h, json={
        "title": "Depuis le web", "riwaya": "hafs", "upload_length": 1000})
    r = client.head(r.json()["upload_url"], headers={**author.h, **TUS, "Origin": get_settings().cors_origins[0]})
    assert r.status_code == 200 and r.headers["Upload-Offset"] == "0"
    exposed = {h.strip().lower() for h in r.headers["access-control-expose-headers"].split(",")}
    assert {"upload-offset", "upload-length", "location"} <= exposed
