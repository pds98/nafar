"""Strong moments of a recital, cut from its replay.

The régie marks a moment live (`recital_highlights`). Once the replay has been processed (metadata
dropped, sound only when a child was on stage), each marked moment is cut from that watchable copy
into its own raw file, and becomes a video by the host that goes through the normal path again:
processing, then review by a person before anyone sees it. Moments are never picked by numbers.
The replay recording starts when the input goes live, close to `started_at`: the cut can be a few
seconds early or late, which the reviewer sees.
"""

import logging
import shutil
import subprocess
from pathlib import Path

from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.audit import audit
from app.models import Clip, ClipStatus, HighlightState, Recital, RecitalHighlight, utcnow
from app.services.clips import raw_relpath
from app.services.media import abs_path

log = logging.getLogger("nafar.highlights")

CUT_TIMEOUT_S = 300  # re-encoded (exact start and end), at most 3 minutes long


def skip_marked(db: Session, recital_id) -> None:
    """No replay to cut from (nothing recorded, or the import failed)."""
    db.execute(update(RecitalHighlight).where(RecitalHighlight.recital_id == recital_id,
                                              RecitalHighlight.state == HighlightState.MARKED)
               .values(state=HighlightState.SKIPPED))


def _cut(src: Path, dest: Path, at_s: int, duration_s: int) -> bool:
    if shutil.which("ffmpeg") is None:
        raise RuntimeError("ffmpeg is required to cut highlights")
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        r = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-ss", str(at_s), "-i", str(src),
                            "-t", str(duration_s), "-map", "0:v:0?", "-map", "0:a:0", "-c:v", "libx264",
                            "-preset", "veryfast", "-crf", "20", "-c:a", "aac", "-b:a", "128k",
                            "-f", "mp4", str(dest)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                           timeout=CUT_TIMEOUT_S, check=False)
    except subprocess.TimeoutExpired:
        return False
    if r.returncode != 0:
        log.warning("ffmpeg could not cut a highlight: %s", r.stderr.decode(errors="replace")[-300:])
    return r.returncode == 0 and dest.exists() and dest.stat().st_size > 0


def cut_highlights(db: Session, replay_clip_id, watchable: Path, replay_duration_s: float) -> int:
    """Cut every marked moment of the replay's recital from its watchable copy (before it is removed
    from the work folder). Each cut is committed on its own."""
    replay = db.get(Clip, replay_clip_id)
    if replay is None or replay.kind != "replay" or replay.recital_id is None:
        return 0
    r = db.get(Recital, replay.recital_id)
    marked = db.scalars(select(RecitalHighlight).where(RecitalHighlight.recital_id == r.id,
                                                       RecitalHighlight.state == HighlightState.MARKED)
                        .order_by(RecitalHighlight.at_s)).all()
    done = 0
    for h in marked:
        if h.at_s >= replay_duration_s - 5:
            h.state = HighlightState.SKIPPED
            db.commit()
            continue
        clip = Clip(author_id=r.host_id, title=h.title, description=r.title, riwaya=r.riwaya, region="",
                    features_minor=replay.features_minor, consent_text_version=replay.consent_text_version,
                    recital_id=r.id, kind="highlight", status=ClipStatus.UPLOADING, upload_length=0)
        db.add(clip)
        db.flush()
        rel = raw_relpath(clip.id)
        dest = abs_path(rel)
        if not _cut(watchable, dest, h.at_s, h.duration_s):
            dest.unlink(missing_ok=True)
            db.delete(clip)
            h.state = HighlightState.FAILED
            db.commit()
            log.warning("highlight %s of recital %s could not be cut", h.id, r.id)
            continue
        size = dest.stat().st_size
        clip.upload_length = clip.upload_offset = size
        clip.raw_path, clip.status, clip.completed_at = rel, ClipStatus.PROCESSING, utcnow()
        h.state, h.clip_id = HighlightState.CUT, clip.id
        audit(db, None, "recital.highlight_cut", "recital", r.id, clip_id=str(clip.id))
        db.commit()
        done += 1
    return done
