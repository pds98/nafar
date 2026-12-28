"""Background worker: expired offers, SMS dispatch, per-minute Light totals, audition and video processing.

    python -m app.worker            # loop forever (docker compose service "worker")
    python -m app.worker --once     # one pass, e.g. from an external cron

Each job runs in its own transaction. Both jobs lock rows with SKIP LOCKED, so several workers
(or a worker and the admin "run now" buttons) can run at the same time without double work.
"""

import argparse
import logging
import threading
import time

from app.api.circles import remind_prayers
from app.db import SessionLocal
from app.services.clips import process_pending_clips
from app.services.live import (
    purge_live_inputs,
    purge_recital_inputs,
    purge_room_live_inputs,
    release_absent,
    snapshot_lights,
)
from app.services.media import process_pending, purge_deletions
from app.services.notifications import dispatch_outbox
from app.services.notify import purge_old as purge_notifications
from app.services.notify import send_fanouts, send_reminders
from app.services.replays import import_replays
from app.services.reservations import release_expired

log = logging.getLogger("nafar.worker")


def run_once() -> dict[str, int]:
    """Release offers past their confirmation deadline (promoting the waiting list), then send SMS."""
    out = {"expired": 0, "sent": 0, "lights": 0, "media": 0, "clips": 0, "replays": 0, "deleted": 0, "live_purged": 0,
           "notified": 0, "absent": 0}
    with SessionLocal() as db:
        try:
            out["absent"] = release_absent(db)  # people who closed the app during a live (commits itself)
        except Exception:
            db.rollback()
            log.exception("release_absent failed")
    with SessionLocal() as db:
        try:
            out["expired"] = release_expired(db)
            db.commit()
        except Exception:
            db.rollback()
            log.exception("release_expired failed")
    with SessionLocal() as db:
        try:
            out["sent"] = dispatch_outbox(db)  # commits itself
        except Exception:
            db.rollback()
            log.exception("dispatch_outbox failed")
    with SessionLocal() as db:
        try:
            out["lights"] = snapshot_lights(db)
            db.commit()
        except Exception:
            db.rollback()
            log.exception("snapshot_lights failed")
    with SessionLocal() as db:
        try:
            out["media"] = process_pending(db)  # anonymise complete audition uploads (commits itself)
        except Exception:
            db.rollback()
            log.exception("process_pending failed")
    with SessionLocal() as db:
        try:
            out["replays"] = import_replays(db)  # recordings of encoder recitals, imported for review
        except Exception:
            db.rollback()
            log.exception("import_replays failed")
    with SessionLocal() as db:
        try:
            out["clips"] = process_pending_clips(db)  # recitation videos: watchable copy, then review
        except Exception:
            db.rollback()
            log.exception("process_pending_clips failed")
    with SessionLocal() as db:
        try:
            out["deleted"] = purge_deletions(db)  # files orphaned by withdrawals, retried until gone
        except Exception:
            db.rollback()
            log.exception("purge_deletions failed")
    with SessionLocal() as db:
        try:
            out["live_purged"] = purge_live_inputs(db)  # provider recordings past their retention
        except Exception:
            db.rollback()
            log.exception("purge_live_inputs failed")
    with SessionLocal() as db:
        try:
            out["live_purged"] += purge_room_live_inputs(db)  # room lives: nothing kept after the end
        except Exception:
            db.rollback()
            log.exception("purge_room_live_inputs failed")
    with SessionLocal() as db:
        try:
            out["live_purged"] += purge_recital_inputs(db)  # community recitals: after the replay, if any
        except Exception:
            db.rollback()
            log.exception("purge_recital_inputs failed")
    with SessionLocal() as db:
        try:
            out["notified"] = send_fanouts(db)  # followers of a talent who went live or published
            out["notified"] += send_reminders(db)
            out["notified"] += remind_prayers(db)  # people meeting to pray, twenty minutes before
        except Exception:
            db.rollback()
            log.exception("notifications failed")
    with SessionLocal() as db:
        try:
            purge_notifications(db)
        except Exception:
            db.rollback()
            log.exception("purge of old notifications failed")
    return out


def _prepare_local_assistant() -> None:
    """Downloads the assistant's local model into Ollama once (a few minutes, in the background)."""
    from app.api.assistant import ensure_local_model

    for _ in range(10):  # Ollama may start after the worker
        try:
            ensure_local_model()
            return
        except Exception as e:
            log.warning("local assistant model not ready yet: %s", type(e).__name__)
            time.sleep(30)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--once", action="store_true", help="run one pass and exit")
    parser.add_argument("--interval", type=float, default=30.0, help="seconds between passes")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(levelname)s %(message)s")
    try:  # once per server: the demo videos made before December 2026 had a background noise
        from tools.seed_watch_demo import silence_demo_once

        if n := silence_demo_once():
            log.info("demo videos made silent: %d", n)
    except Exception:
        log.exception("could not make the demo videos silent")
    if not args.once:
        threading.Thread(target=_prepare_local_assistant, daemon=True).start()
    while True:
        try:
            out = run_once()
            if out["expired"] or out["sent"] or out["media"] or out["clips"] or out["replays"]:
                log.info("pass done: %s", out)
        except Exception:  # e.g. the database is unreachable: log, wait, try again
            log.exception("worker pass failed")
        if args.once:
            return
        time.sleep(args.interval)


if __name__ == "__main__":
    main()
