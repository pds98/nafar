"""The Nafar Watch demo fills the feed and Live with fictional content, processed like real uploads."""

from tests.test_connect import member
from tools import seed_watch_demo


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
