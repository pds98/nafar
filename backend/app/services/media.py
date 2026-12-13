"""Audition files: storage, anonymisation and fingerprint (increment 6).

An upload arrives in pieces (tus). Once complete, `process_pending` turns it into an anonymised,
audio-only copy with ffmpeg:
  - no video stream, so no face, no cover picture, no school sign in the background;
  - every container and stream metadata field dropped (title, artist, comment, GPS, device...);
  - mono AAC at a fixed rate, with bit-exact flags so not even the encoder version leaks.
The raw upload is then deleted. Jurors only ever receive the anonymised copy.

The fingerprint is a SHA-256 of the decoded sound (8 kHz mono PCM): re-tagging or re-wrapping
the same recording gives the same value, so the same audition cannot be entered twice.
A re-recording is a new performance and is not a duplicate.
"""

import hashlib
import logging
import os
import shutil
import subprocess
import uuid
from array import array
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit import audit
from app.config import get_settings
from app.models import MediaAsset, Submission, SubmissionStatus, utcnow

log = logging.getLogger("nafar.media")

MAX_UPLOAD_BYTES = 60 * 1024 * 1024  # a 10-minute audition, even as uncompressed-ish audio
MAX_CHUNK_BYTES = 8 * 1024 * 1024
MAX_DURATION_S = 15 * 60
MIN_DURATION_S = 5
PEAKS = 64
FFMPEG_TIMEOUT_S = 300


class MediaError(Exception):
    """The file cannot be used as an audition (reason shown to the candidate)."""


def media_root() -> Path:
    root = Path(get_settings().media_dir)
    root.mkdir(parents=True, exist_ok=True)
    return root


def raw_relpath(asset_id: uuid.UUID) -> str:
    return f"raw/{asset_id}.bin"


def abs_path(rel: str) -> Path:
    root = media_root().resolve()
    p = (root / rel).resolve()
    if root not in p.parents:  # paths are ours, but never trust a path blindly
        raise ValueError("media path outside the media root")
    return p


def append_chunk(asset: MediaAsset, data: bytes) -> None:
    p = abs_path(asset.raw_path or raw_relpath(asset.id))
    p.parent.mkdir(parents=True, exist_ok=True)
    with open(p, "r+b" if p.exists() else "wb") as f:
        f.truncate(asset.upload_offset)  # a chunk interrupted half-way is dropped, then resent
        f.seek(asset.upload_offset)
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def delete_files(asset: MediaAsset) -> None:
    for rel in (asset.raw_path, asset.anon_path):
        if rel:
            try:
                abs_path(rel).unlink(missing_ok=True)
            except (OSError, ValueError):
                log.warning("could not delete %s", rel)
    asset.raw_path = None
    asset.anon_path = None


def _run(args: list[str], stdout=subprocess.DEVNULL) -> subprocess.CompletedProcess:
    return subprocess.run(args, stdout=stdout, stderr=subprocess.PIPE, timeout=FFMPEG_TIMEOUT_S, check=False)


def _probe_duration(path: Path) -> float:
    r = _run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "format=duration",
              "-of", "default=noprint_wrappers=1:nokey=1", str(path)], stdout=subprocess.PIPE)
    try:
        return float(r.stdout.decode().strip())
    except ValueError as e:
        raise MediaError("no_audio") from e


def anonymise(raw: Path, out: Path) -> tuple[float, list[int], str]:
    """Write the anonymised copy; return (duration, waveform peaks, fingerprint)."""
    if shutil.which("ffmpeg") is None or shutil.which("ffprobe") is None:
        raise RuntimeError("ffmpeg and ffprobe are required to process auditions")
    duration = _probe_duration(raw)
    if duration < MIN_DURATION_S:
        raise MediaError("too_short")
    if duration > MAX_DURATION_S:
        raise MediaError("too_long")
    out.parent.mkdir(parents=True, exist_ok=True)
    r = _run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(raw),
              "-vn", "-sn", "-dn", "-map", "0:a:0", "-map_metadata", "-1", "-map_chapters", "-1",
              "-ac", "1", "-ar", "44100", "-c:a", "aac", "-b:a", "64k",
              "-fflags", "+bitexact", "-flags:a", "+bitexact", "-movflags", "+faststart",
              "-f", "mp4", str(out)])
    if r.returncode != 0:
        raise MediaError("unreadable")
    pcm = _run(["ffmpeg", "-nostdin", "-v", "error", "-i", str(raw), "-map", "0:a:0",
                "-ac", "1", "-ar", "8000", "-f", "s16le", "-"], stdout=subprocess.PIPE)
    if pcm.returncode != 0 or not pcm.stdout:
        raise MediaError("unreadable")
    samples = array("h")
    samples.frombytes(pcm.stdout[: len(pcm.stdout) // 2 * 2])
    step = max(1, len(samples) // PEAKS)
    peaks = [min(100, round(max((abs(x) for x in samples[i:i + step]), default=0) * 100 / 32768))
             for i in range(0, step * PEAKS, step)][:PEAKS]
    return duration, peaks, hashlib.sha256(pcm.stdout).hexdigest()


def process_pending(db: Session, limit: int = 10) -> int:
    """Anonymise complete uploads (SKIP LOCKED: several workers can run). Caller commits."""
    assets = db.scalars(select(MediaAsset).join(Submission).where(
        Submission.status == SubmissionStatus.PROCESSING, MediaAsset.processed_at.is_(None))
        .order_by(MediaAsset.completed_at).limit(limit).with_for_update(skip_locked=True, of=MediaAsset)).all()
    for asset in assets:
        sub = asset.submission
        raw = abs_path(asset.raw_path or raw_relpath(asset.id))
        anon_rel = f"anon/{uuid.uuid4()}.m4a"  # random name: nothing to link it back to the candidate
        try:
            duration, peaks, fingerprint = anonymise(raw, abs_path(anon_rel))
        except MediaError as e:
            sub.status, sub.status_reason = SubmissionStatus.REJECTED, str(e)
            delete_files(asset)
            asset.processed_at = utcnow()
            audit(db, None, "submission.rejected", "submission", sub.id, reason=str(e))
            continue
        asset.anon_path, asset.duration_s, asset.peaks, asset.pcm_sha256 = anon_rel, duration, peaks, fingerprint
        asset.processed_at = utcnow()
        try:
            raw.unlink(missing_ok=True)  # the original, with its metadata, is not kept
        except OSError:
            log.warning("could not delete raw upload %s", asset.id)
        asset.raw_path = None
        db.flush()  # earlier auditions of this batch count too
        twin = db.scalar(select(Submission.id).join(MediaAsset).where(
            MediaAsset.pcm_sha256 == fingerprint, MediaAsset.id != asset.id,
            Submission.status.not_in((SubmissionStatus.WITHDRAWN, SubmissionStatus.REJECTED))).limit(1))
        if twin is not None:
            sub.status, sub.status_reason = SubmissionStatus.DUPLICATE, "same_audio"
            audit(db, None, "submission.duplicate", "submission", sub.id, same_as=twin)
        else:
            sub.status = SubmissionStatus.READY
            audit(db, None, "submission.ready", "submission", sub.id)
    return len(assets)
