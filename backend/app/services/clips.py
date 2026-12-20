"""Recitation videos (Nafar Watch): processing after upload.

A video arrives in pieces (tus, like auditions). Once complete, the worker makes the copy people
will watch, with ffmpeg:
  - H.264 at 720p at most, AAC sound, `+faststart` so it plays while it downloads on a weak network;
  - every metadata field dropped (GPS, device, date, title...);
  - when a child appears, sound only: no picture is ever kept, not even a poster.
A poster frame (JPEG) is taken from adult clips. The raw upload is then deleted, and the clip
waits for a reviewer (a person) before anyone else sees it.
"""

import hashlib
import hmac
import logging
import os
import shutil
import subprocess
import uuid
from datetime import timedelta
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.models import Clip, ClipStatus, utcnow
from app.providers.storage import storage
from app.services.media import _SAFE_INPUT, abs_path, queue_delete

log = logging.getLogger("nafar.clips")

MAX_UPLOAD_BYTES = 400 * 1024 * 1024  # a 10-minute phone video
MAX_DURATION_S = 10 * 60
MAX_REPLAY_DURATION_S = 3 * 3600  # the replay of a recital (imported by the worker, never uploaded)
MAX_REPLAY_BYTES = 6 * 1024 * 1024 * 1024
MIN_DURATION_S = 3
FFMPEG_TIMEOUT_S = 900
CLAIM_LEASE = timedelta(minutes=30)
REPLAY_FFMPEG_TIMEOUT_S = 4 * 3600
REPLAY_CLAIM_LEASE = timedelta(hours=5)


class ClipError(Exception):
    """The file cannot be used (reason shown to the author)."""


def raw_relpath(clip_id: uuid.UUID) -> str:
    return f"raw/clip-{clip_id}.bin"


def _key(clip_id: uuid.UUID, ext: str) -> str:
    """Stable on retry, but reveals nothing (keyed with a server secret)."""
    digest = hmac.new(get_settings().otp_secret.encode(), f"nafar-clip:{clip_id}".encode(), hashlib.sha256)
    return f"clips/{digest.hexdigest()[:32]}.{ext}"


def _run(args: list[str], stdout=subprocess.DEVNULL, timeout: int = FFMPEG_TIMEOUT_S) -> subprocess.CompletedProcess:
    """ffmpeg at low priority: the API and the lives stay responsive while a video is converted.
    The worker converts one video at a time (never several in parallel)."""
    if shutil.which("nice"):
        args = ["nice", "-n", "10", *args]
    try:
        return subprocess.run(args, stdout=stdout, stderr=subprocess.PIPE, timeout=timeout, check=False)
    except subprocess.TimeoutExpired as e:
        raise ClipError("unreadable") from e


def _duration(path: Path, max_s: int = MAX_DURATION_S) -> float:
    """Duration of the decoded sound (never the uploader-controlled header)."""
    r = _run(["ffmpeg", "-nostdin", "-v", "error", *_SAFE_INPUT, "-i", str(path), "-map", "0:a:0",
              "-t", str(max_s + 1), "-ac", "1", "-ar", "8000", "-f", "s16le", "-"], stdout=subprocess.PIPE,
             timeout=_timeout(max_s))
    if r.returncode != 0 or not r.stdout:
        raise ClipError("no_audio")
    return len(r.stdout) / 2 / 8000


def _timeout(max_s: int) -> int:
    return FFMPEG_TIMEOUT_S if max_s <= MAX_DURATION_S else REPLAY_FFMPEG_TIMEOUT_S


def _has_video(path: Path) -> bool:
    r = _run(["ffmpeg", "-nostdin", "-v", "error", *_SAFE_INPUT, "-i", str(path), "-map", "0:v:0",
              "-frames:v", "1", "-f", "null", "-"])
    return r.returncode == 0


def transcode(raw: Path, out_dir: Path, clip_id: uuid.UUID, sound_only: bool,
              max_s: int = MAX_DURATION_S) -> tuple[str, str | None, float, bool]:
    """Write the watchable copy (and poster); return (video key, poster key, duration, audio_only)."""
    if shutil.which("ffmpeg") is None:
        raise RuntimeError("ffmpeg is required to process videos")
    duration = _duration(raw, max_s)
    if duration < MIN_DURATION_S:
        raise ClipError("too_short")
    if duration > max_s:
        raise ClipError("too_long")
    audio_only = sound_only or not _has_video(raw)
    limit = ["-t", str(max_s + 1)]
    clean = ["-map_metadata", "-1", "-map_chapters", "-1", "-sn", "-dn", "-fflags", "+bitexact",
             "-movflags", "+faststart"]
    video_key = _key(clip_id, "m4a" if audio_only else "mp4")
    out = out_dir / Path(video_key).name
    out.parent.mkdir(parents=True, exist_ok=True)
    if audio_only:
        args = ["-vn", "-map", "0:a:0", "-ac", "1", "-ar", "44100", "-c:a", "aac", "-b:a", "96k", "-f", "mp4"]
    else:
        args = ["-map", "0:v:0", "-map", "0:a:0", "-vf", "scale=-2:'min(720,ih)'", "-c:v", "libx264",
                "-preset", "veryfast", "-crf", "26", "-pix_fmt", "yuv420p",
                "-threads", str(max(1, get_settings().ffmpeg_threads)), "-c:a", "aac", "-b:a", "96k",
                "-ac", "2", "-f", "mp4"]
    r = _run(["ffmpeg", "-nostdin", "-v", "error", "-y", *_SAFE_INPUT, "-i", str(raw), *limit, *args, *clean,
              str(out)], timeout=_timeout(max_s))
    if r.returncode != 0:
        out.unlink(missing_ok=True)
        raise ClipError("unreadable")
    os.utime(out, (0, 0))
    poster_key = None
    if not audio_only:
        poster_key = _key(clip_id, "jpg")
        poster = out_dir / Path(poster_key).name
        at = "1" if duration > 2 else "0"
        r = _run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-ss", at, "-i", str(out), "-frames:v", "1",
                  "-vf", "scale=540:-2", "-map_metadata", "-1", "-q:v", "4", str(poster)])
        if r.returncode != 0:
            poster.unlink(missing_ok=True)
            poster_key = None
    return video_key, poster_key, round(duration, 2), audio_only


def _claim(db: Session) -> tuple[uuid.UUID, str, bool, bool, str] | None:
    now = utcnow()
    clip = db.scalars(select(Clip).where(
        Clip.status == ClipStatus.PROCESSING,
        (Clip.claimed_at.is_(None))
        | ((Clip.recital_id.is_(None)) & (Clip.claimed_at < now - CLAIM_LEASE))
        | ((Clip.recital_id.is_not(None)) & (Clip.claimed_at < now - REPLAY_CLAIM_LEASE)))
        .order_by(Clip.completed_at).limit(1).with_for_update(skip_locked=True)).first()
    if clip is None:
        return None
    clip.claimed_at = now
    raw = clip.raw_path or raw_relpath(clip.id)
    db.commit()
    return clip.id, raw, clip.features_minor, clip.recital_id is not None, clip.kind


def _finish(db: Session, clip_id: uuid.UUID, outcome: tuple[str, str | None, float, bool] | ClipError) -> None:
    clip = db.scalars(select(Clip).where(Clip.id == clip_id).with_for_update()).first()
    produced = [k for k in outcome[:2] if k] if not isinstance(outcome, ClipError) else []
    if clip is None or clip.status != ClipStatus.PROCESSING:
        db.rollback()  # deleted by its author meanwhile: keep nothing
        for k in produced:
            queue_delete(db, "anon", k)
        db.commit()
        return
    raw = clip.raw_path or raw_relpath(clip.id)
    clip.raw_path = None
    queue_delete(db, "raw", raw)  # the original, with its metadata, is never kept
    if isinstance(outcome, ClipError):
        clip.status, clip.status_reason = ClipStatus.REJECTED, str(outcome)
        audit(db, None, "clip.unreadable", "clip", clip.id, reason=str(outcome))
    else:
        clip.video_key, clip.poster_key, clip.duration_s, clip.audio_only = outcome
        clip.status = ClipStatus.PRIVATE if clip.private else ClipStatus.PENDING_REVIEW
        audit(db, None, "clip.processed", "clip", clip.id, audio_only=clip.audio_only)
    db.commit()


def _replay_moments(db: Session, clip_id: uuid.UUID, work: Path,
                    outcome: tuple[str, str | None, float, bool] | ClipError) -> None:
    """Cut the marked moments from the replay's watchable copy while it is still in the work folder
    (storing moves it away). An unusable replay: the moments are skipped."""
    from app.services.highlights import cut_highlights, skip_marked  # noqa: PLC0415 - import cycle
    try:
        if isinstance(outcome, ClipError):
            rid = db.scalar(select(Clip.recital_id).where(Clip.id == clip_id))
            if rid is not None:
                skip_marked(db, rid)
                db.commit()
        else:
            cut_highlights(db, clip_id, work / Path(outcome[0]).name, outcome[2])
    except Exception:  # noqa: BLE001 - the replay itself goes on; its moments stay marked
        db.rollback()
        log.exception("could not cut the highlights of replay %s", clip_id)


def process_pending_clips(db: Session, limit: int = 5) -> int:
    done = 0
    for _ in range(limit):
        claim = _claim(db)
        if claim is None:
            break
        clip_id, raw_rel, minor, replay, kind = claim
        work = abs_path(f"work/{clip_id}")
        try:
            outcome: tuple[str, str | None, float, bool] | ClipError = transcode(
                abs_path(raw_rel), work, clip_id, sound_only=minor,
                max_s=MAX_REPLAY_DURATION_S if replay else MAX_DURATION_S)
        except ClipError as e:
            outcome = e
        except OSError:
            outcome = ClipError("unreadable")
        if kind == "replay":
            _replay_moments(db, clip_id, work, outcome)
        if not isinstance(outcome, ClipError):
            try:
                for key in (k for k in outcome[:2] if k):
                    storage().put(key, work / Path(key).name)
            except Exception:  # noqa: BLE001 - storage outage: the lease expires and the job is retried
                log.exception("could not store clip %s; will retry", clip_id)
                shutil.rmtree(work, ignore_errors=True)
                continue
        _finish(db, clip_id, outcome)
        shutil.rmtree(work, ignore_errors=True)
        done += 1
    return done


def delete_clip_files(db: Session, clip: Clip) -> None:
    """Queue every file of the clip for deletion (after commit)."""
    for kind, key in (("raw", clip.raw_path), ("anon", clip.video_key), ("anon", clip.poster_key)):
        if key:
            queue_delete(db, kind, key)
    clip.raw_path = clip.video_key = clip.poster_key = None
