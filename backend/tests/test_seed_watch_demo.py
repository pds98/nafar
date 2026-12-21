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
    child = next(c for c in feed if c["features_minor"])
    assert child["audio_only"] and child["poster_url"] is None
    assert all(c["poster_url"] for c in feed if not c["features_minor"])

    recitals = client.get("/recitals", headers=viewer.h).json()
    assert any(r["status"] == "live" for r in recitals)
    assert all(r["audience"] != "invite" for r in recitals)  # invitation-only stays hidden

    tours = client.get("/tours", headers=viewer.h).json()
    assert len(tours) == 1 and len(tours[0]["stops"]) == len(seed_watch_demo.TOUR_STOPS)
    named = [t["display_name"] for s in tours[0]["stops"] for t in s["talents"]]
    assert named == ["Aïssatou Ba (démo)", "Moussa Diop (démo)"]  # verified talents only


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


def test_worker_silences_an_older_demo_once(client, monkeypatch):
    monkeypatch.setattr(seed_watch_demo, "SECONDS", 4)
    assert seed_watch_demo.main() == 0
    from app.services.media import media_root

    (media_root() / seed_watch_demo.SILENCED_MARK).unlink(missing_ok=True)
    assert seed_watch_demo.silence_demo_once() == len(seed_watch_demo.CLIPS)
    assert seed_watch_demo.silence_demo_once() == 0  # done once per server
    (media_root() / seed_watch_demo.SILENCED_MARK).unlink()
