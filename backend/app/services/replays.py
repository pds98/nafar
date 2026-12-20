"""Replays of recitals sent from an encoder (the only ones the provider records).

After the end, the worker:
  1. waits for the provider's recording to be ready (up to REPLAY_WAIT), picks the longest one;
  2. asks for its MP4 and downloads it once, with a short signed URL;
  3. creates a video (WatchClip) by the host, waiting for processing like any upload: metadata
     dropped, sound only when a child spoke on stage, then a person reviews it before anyone sees it.
The provider input and its recordings are then deleted by `purge_recital_inputs`.
States: waiting -> downloading -> imported | none (nothing recorded) | failed.
"""

import logging
import time
from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.models import Clip, ClipStatus, Recital, RecitalStatus, SpeakRequest, SpeakStatus, utcnow
from app.providers.stream import PROVIDER, StreamError
from app.providers.stream import stream as live_stream
from app.services.clips import MAX_REPLAY_BYTES, raw_relpath
from app.services.highlights import skip_marked
from app.services.media import abs_path

log = logging.getLogger("nafar.replays")

REPLAY_SETTLE = timedelta(minutes=2)  # the provider closes the recording after the input goes idle
REPLAY_WAIT = timedelta(hours=2)
FINAL_STATES = ("imported", "none", "failed")


def _minor_consent(db: Session, recital_id) -> str | None:
    """A child may have been on stage (any child request not refused): the replay is sound only,
    under the consent their parent or guardian gave."""
    return db.scalar(select(SpeakRequest.consent_text_version).where(
        SpeakRequest.recital_id == recital_id, SpeakRequest.for_minor.is_(True),
        SpeakRequest.status != SpeakStatus.REFUSED).limit(1))


def _set(db: Session, recital_id, state: str, ref: str | None = None) -> None:
    r = db.scalars(select(Recital).where(Recital.id == recital_id).with_for_update()).one()
    r.replay_state = state
    if ref is not None:
        r.replay_ref = ref
    if state in ("none", "failed"):
        skip_marked(db, r.id)  # no replay: the marked moments cannot be cut
    audit(db, None, f"recital.replay_{state}", "recital", r.id)
    db.commit()


def import_replays(db: Session, limit: int = 3) -> int:
    if get_settings().streaming_simulated:
        return 0
    now = utcnow()
    due = db.execute(select(Recital.id, Recital.provider_ref, Recital.replay_state, Recital.replay_ref,
                            Recital.ended_at).where(
        Recital.provider == PROVIDER, Recital.status == RecitalStatus.ENDED, Recital.keep_replay.is_(True),
        Recital.replay_state.in_(("waiting", "downloading")), Recital.ended_at < now - REPLAY_SETTLE)
        .order_by(Recital.ended_at).limit(limit)).all()
    db.rollback()
    done = 0
    for recital_id, input_uid, state, video_uid, ended_at in due:
        try:
            if state == "waiting":
                ready = [v for v in live_stream().recordings(input_uid) if v.ready]
                if not ready:
                    if utcnow() - ended_at > REPLAY_WAIT:
                        _set(db, recital_id, "none")
                    continue
                video_uid = max(ready, key=lambda v: v.duration_s).uid
                live_stream().request_download(video_uid)
                _set(db, recital_id, "downloading", video_uid)
                continue
            status, _pct = live_stream().request_download(video_uid)
            if status != "ready":
                if utcnow() - ended_at > REPLAY_WAIT * 3:
                    _set(db, recital_id, "failed")
                continue
            r = db.get(Recital, recital_id)
            consent = _minor_consent(db, r.id)
            clip = Clip(author_id=r.host_id, title=r.title[:160], description=r.description,
                        riwaya=r.riwaya, region="", features_minor=consent is not None, consent_text_version=consent,
                        recital_id=r.id, kind="replay", status=ClipStatus.UPLOADING, upload_length=0)
            db.add(clip)
            db.flush()
            clip_id, rel = clip.id, raw_relpath(clip.id)
            db.commit()
            dest = abs_path(rel)
            dest.parent.mkdir(parents=True, exist_ok=True)
            url = live_stream().signed_download_url(video_uid, int(time.time()) + 3600)
            try:
                size = live_stream().download(url, dest, MAX_REPLAY_BYTES)
            except StreamError:
                dest.unlink(missing_ok=True)
                db.delete(db.get(Clip, clip_id))
                db.commit()
                raise
            clip = db.get(Clip, clip_id)
            clip.upload_length = clip.upload_offset = size
            clip.raw_path, clip.status, clip.completed_at = rel, ClipStatus.PROCESSING, utcnow()
            db.commit()
            _set(db, recital_id, "imported")
            done += 1
        except StreamError as e:
            db.rollback()
            log.warning("replay of recital %s not imported yet (%s); will retry", recital_id, e)
    return done
