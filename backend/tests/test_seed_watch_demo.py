"""The Nafar Watch demo fills the feed and Live with fictional content, processed like real uploads."""

import subprocess
import sys

from sqlalchemy import select

from app.db import SessionLocal
from app.models import Clip
from app.providers.storage import storage
from tests.test_connect import member
from tools import seed_watch_demo


def _max_volume(key: str) -> str:
    path = storage().local_path(key)
    r = subprocess.run(["ffmpeg", "-nostdin", "-i", str(path), "-map", "0:a:0", "-af", "volumedetect", "-f", "null",
                        "-"], capture_output=True, text=True, check=True)
    return next(line for line in r.stderr.splitlines() if "max_volume" in line)


def test_seed_fills_feed_and_live(client, monkeypatch):
    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)  # quicker in tests
    assert seed_watch_demo.main() == 0
    assert seed_watch_demo.main() == 0  # second run adds nothing

    viewer = member(client, "Lectrice")
    feed = client.get("/watch/feed", headers=viewer.h).json()
    assert len(feed) == len(seed_watch_demo.CLIPS)
    assert all(c["title"].endswith("(démo)") for c in feed)
    assert all(c["poster_url"] and c["in_talents"] and not c["features_minor"] for c in feed)
    talents = client.get("/watch/talents", headers=viewer.h).json()
    assert sum(len(t["clips"]) for t in talents) == len(seed_watch_demo.CLIPS)

    assert client.get("/recitals", headers=viewer.h).json() == []  # Live: only recitals real people create

    tours = client.get("/tours", headers=viewer.h).json()
    assert len(tours) == 1 and len(tours[0]["stops"]) == len(seed_watch_demo.TOUR_STOPS)
    named = [t["display_name"] for s in tours[0]["stops"] for t in s["talents"]]
    assert named == ["Aïssatou Ba (démo)", "Moussa Diop (démo)"]  # verified talents only


def test_older_demo_is_replaced_by_the_examples(client, monkeypatch):
    from app.models import ClipStatus, Riwaya, User, utcnow

    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)
    assert seed_watch_demo.main() == 0
    real = member(client, "Vraie personne")
    examples = {c[0] for c in seed_watch_demo.CLIPS}
    with SessionLocal() as db:  # what an older demo left: other titles, by the demo accounts
        for c in db.scalars(select(Clip)).all():
            c.title = f"Couleurs {c.surah} (démo)"
        demo = db.scalars(select(User).where(User.email == "talent1@demo.nafar.test")).one()
        assert demo.id != real.id
        db.add(Clip(author_id=real.id, title="Ma vidéo (démo)", riwaya=Riwaya.HAFS, upload_length=1,
                    status=ClipStatus.PUBLISHED, published_at=utcnow()))
        db.commit()
    assert seed_watch_demo.main() == 0
    feed = client.get("/watch/feed", headers=real.h).json()
    assert {c["title"] for c in feed} == examples | {"Ma vidéo (démo)"}  # a real person's video is kept
    cols = client.get("/watch/collections", headers=real.h).json()
    assert len(cols) == 1 and cols[0]["clips"] >= len(examples)


def test_demo_videos_are_silent(client, monkeypatch):
    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)
    assert seed_watch_demo.main() == 0
    monkeypatch.setattr(sys, "argv", ["seed_watch_demo", "--silence"])
    assert seed_watch_demo.main() == 0  # an older demo is fixed in place
    with SessionLocal() as db:
        clips = db.scalars(select(Clip).where(Clip.title.like("%(démo)"))).all()
        assert len(clips) == len(seed_watch_demo.CLIPS)
        for c in clips:
            assert "-91" in _max_volume(c.video_key), c.title  # -91 dB: digital silence
    viewer = member(client, "Lecteur")
    assert len(client.get("/watch/feed", headers=viewer.h).json()) == len(seed_watch_demo.CLIPS)


def test_remove_lives_clears_older_demo_recitals(client, monkeypatch):
    from datetime import timedelta

    from app.models import Recital, RecitalAudience, Riwaya, SpeakPolicy, User, utcnow

    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)
    assert seed_watch_demo.main() == 0
    host = member(client, "Hôte réel")
    real = client.post("/recitals", headers=host.h, json={
        "title": "Mon vrai récital", "scheduled_at": (utcnow() + timedelta(hours=1)).isoformat(), "riwaya": "hafs",
        "audience": "public", "capacity": 50, "speak_policy": "none"}).json()
    with SessionLocal() as db:  # what an older demo left
        demo = db.scalars(select(User).where(User.email == "talent1@demo.nafar.test")).one()
        db.add(Recital(host_id=demo.id, title="Veillée Al-Mulk entre amis (démo)", scheduled_at=utcnow(),
                       riwaya=Riwaya.HAFS, audience=RecitalAudience.PUBLIC, capacity=200,
                       speak_policy=SpeakPolicy.REQUEST))
        db.commit()
    viewer = member(client, "Spectateur")
    assert len(client.get("/recitals", headers=viewer.h).json()) == 2
    monkeypatch.setattr(sys, "argv", ["seed_watch_demo", "--remove-lives"])
    assert seed_watch_demo.main() == 0
    assert [r["id"] for r in client.get("/recitals", headers=viewer.h).json()] == [real["id"]]


def test_worker_silences_an_older_demo_once(client, monkeypatch):
    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)
    assert seed_watch_demo.main() == 0
    from app.services.media import media_root

    (media_root() / seed_watch_demo.SILENCED_MARK).unlink(missing_ok=True)
    assert seed_watch_demo.silence_demo_once() == len(seed_watch_demo.CLIPS)
    assert seed_watch_demo.silence_demo_once() == 0  # done once per server
    (media_root() / seed_watch_demo.SILENCED_MARK).unlink()
