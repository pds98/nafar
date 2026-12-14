"""Audition files: storage, anonymisation and fingerprint (increment 6).

An upload arrives in pieces (tus). Once complete, `process_pending` turns it into an anonymised,
audio-only copy with ffmpeg:
  - no video stream, so no face, no cover picture, no school sign in the background;
  - every container and stream metadata field dropped (title, artist, comment, GPS, device...);
  - mono AAC at a fixed rate, with bit-exact flags so not even the encoder version leaks.
The raw upload is then deleted. Jurors only ever receive the anonymised copy, kept in the
configured storage (local folder or S3-compatible bucket, app.providers.storage).

The fingerprint is a SHA-256 of the decoded sound (8 kHz mono PCM): re-tagging or re-wrapping
the same recording gives the same value, so the same audition cannot be entered twice.
A re-recording is a new performance and is not a duplicate.
"""

import hashlib
import hmac
import logging
import os
import shutil
import subprocess
import uuid
from array import array
from datetime import timedelta
from pathlib import Path

from sqlalchemy import event, select
from sqlalchemy.orm import Session, object_session

from app.audit import audit
from app.config import get_settings
from app.models import MediaAsset, StorageDeletion, Submission, SubmissionStatus, utcnow
from app.providers.storage import storage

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


def _delete_raw(rel: str) -> None:
    abs_path(rel).unlink(missing_ok=True)


def _delete_now(kind: str, key: str) -> None:
    if kind == "raw":
        _delete_raw(key)
    else:
        storage().delete(key)


def queue_delete(db: Session, kind: str, key: str) -> None:
    """Delete `key` once this transaction commits (and retry until it works). Never before:
    a rolled-back withdrawal must not lose the file it still points to."""
    db.add(StorageDeletion(kind=kind, key=key))
    db.info["purge_media"] = True


def delete_files(asset: MediaAsset) -> None:
    db = object_session(asset)
    if db is None:  # pragma: no cover - assets are always loaded through a session
        raise RuntimeError("delete_files needs an attached asset")
    if asset.raw_path:
        queue_delete(db, "raw", asset.raw_path)
    if asset.anon_path:
        queue_delete(db, "anon", asset.anon_path)
    asset.raw_path = None
    asset.anon_path = None


def purge_deletions(db: Session, limit: int = 200) -> int:
    """Carry out queued deletions; a failure stays queued (attempts, last_error) for the next run."""
    # Fewest failures first: a few stubborn files must not hold back everything queued after them.
    rows = db.scalars(select(StorageDeletion).order_by(StorageDeletion.attempts, StorageDeletion.created_at)
                      .limit(limit)
                      .with_for_update(skip_locked=True)).all()
    done = 0
    for row in rows:
        try:
            _delete_now(row.kind, row.key)
        except Exception as e:  # noqa: BLE001 - logged and retried; never silently forgotten
            row.attempts, row.last_error = row.attempts + 1, type(e).__name__[:200]
            log.warning("could not delete %s %s (attempt %d); will retry", row.kind, row.key, row.attempts)
            continue
        db.delete(row)
        done += 1
    db.commit()
    return done


@event.listens_for(Session, "after_commit")
def _purge_after_commit(session: Session) -> None:
    if session.info.pop("purge_media", False):
        from app.db import SessionLocal

        try:
            with SessionLocal() as db:
                purge_deletions(db)
        except Exception:  # noqa: BLE001 - the worker retries what is left
            log.exception("deletion after commit failed; the worker will retry")


def read_anon(key: str) -> bytes:
    return storage().get(key)


# Only plain local files, only audio/video containers we expect: a crafted playlist or concat file
# cannot make ffmpeg read other files or reach the network.
_SAFE_INPUT = ["-protocol_whitelist", "file", "-format_whitelist",
               "mp3,mov,mp4,m4a,3gp,3g2,mj2,ogg,wav,flac,aac,amr,amrnb,amrwb,matroska,webm"]
CLAIM_LEASE = timedelta(minutes=15)  # a crashed worker's claim expires after this


def _run(args: list[str], stdout=subprocess.DEVNULL) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(args, stdout=stdout, stderr=subprocess.PIPE, timeout=FFMPEG_TIMEOUT_S, check=False)
    except subprocess.TimeoutExpired as e:  # e.g. a file built to decode forever
        raise MediaError("unreadable") from e


def anonymise(raw: Path, out: Path) -> tuple[float, list[int], str]:
    """Write the anonymised copy; return (duration, waveform peaks, fingerprint).

    The duration is measured on the decoded sound, not read from the (uploader-controlled) header,
    and decoding stops at the maximum length whatever the file claims.
    """
    if shutil.which("ffmpeg") is None:
        raise RuntimeError("ffmpeg is required to process auditions")
    limit = ["-t", str(MAX_DURATION_S + 1)]
    pcm = _run(["ffmpeg", "-nostdin", "-v", "error", *_SAFE_INPUT, "-i", str(raw), "-map", "0:a:0", *limit,
                "-ac", "1", "-ar", "8000", "-f", "s16le", "-"], stdout=subprocess.PIPE)
    if pcm.returncode != 0 or not pcm.stdout:
        raise MediaError("no_audio")
    duration = len(pcm.stdout) / 2 / 8000
    if duration < MIN_DURATION_S:
        raise MediaError("too_short")
    if duration > MAX_DURATION_S:
        raise MediaError("too_long")
    out.parent.mkdir(parents=True, exist_ok=True)
    r = _run(["ffmpeg", "-nostdin", "-v", "error", "-y", *_SAFE_INPUT, "-i", str(raw), *limit,
              "-vn", "-sn", "-dn", "-map", "0:a:0", "-map_metadata", "-1", "-map_chapters", "-1",
              "-ac", "1", "-ar", "44100", "-c:a", "aac", "-b:a", "64k",
              "-fflags", "+bitexact", "-flags:a", "+bitexact", "-movflags", "+faststart",
              "-f", "mp4", str(out)])
    if r.returncode != 0:
        out.unlink(missing_ok=True)
        raise MediaError("unreadable")
    os.utime(out, (0, 0))  # file dates say nothing about when the candidate sent it
    samples = array("h")
    samples.frombytes(pcm.stdout[: len(pcm.stdout) // 2 * 2])
    step = max(1, len(samples) // PEAKS)
    peaks = [min(100, round(max((abs(x) for x in samples[i:i + step]), default=0) * 100 / 32768))
             for i in range(0, step * PEAKS, step)][:PEAKS]
    return round(duration, 2), peaks, hashlib.sha256(pcm.stdout).hexdigest()


def _claim(db: Session) -> tuple[uuid.UUID, str] | None:
    """Take one complete upload (short transaction: no lock is held while ffmpeg runs)."""
    now = utcnow()
    asset = db.scalars(select(MediaAsset).join(Submission).where(
        Submission.status == SubmissionStatus.PROCESSING, MediaAsset.processed_at.is_(None),
        (MediaAsset.claimed_at.is_(None)) | (MediaAsset.claimed_at < now - CLAIM_LEASE))
        .order_by(MediaAsset.completed_at).limit(1).with_for_update(skip_locked=True, of=MediaAsset)).first()
    if asset is None:
        return None
    asset.claimed_at = now
    raw = asset.raw_path or raw_relpath(asset.id)
    db.commit()
    return asset.id, raw


def _finish(db: Session, asset_id: uuid.UUID, outcome: tuple[str, float, list[int], str] | MediaError) -> None:
    """Record the result, unless the audition was withdrawn meanwhile. Locks submission, then asset
    (the same order as withdraw and consent revocation). Files are removed only after commit."""
    asset = db.get(MediaAsset, asset_id)
    sub = db.scalars(select(Submission).where(Submission.id == asset.submission_id).with_for_update()).one() \
        if asset is not None else None
    if asset is not None:
        db.refresh(asset, with_for_update=True)
    produced = outcome[0] if not isinstance(outcome, MediaError) else None
    if asset is None or sub is None or sub.status != SubmissionStatus.PROCESSING or asset.processed_at is not None:
        db.rollback()  # withdrawn, consent revoked or already done: keep nothing
        if produced:
            queue_delete(db, "anon", produced)
            db.commit()
    else:
        raw = asset.raw_path or raw_relpath(asset.id)
        asset.processed_at, asset.raw_path = utcnow(), None
        queue_delete(db, "raw", raw)  # the original, with its metadata, is not kept
        if isinstance(outcome, MediaError):
            sub.status, sub.status_reason = SubmissionStatus.REJECTED, str(outcome)
            audit(db, None, "submission.rejected", "submission", sub.id, reason=str(outcome))
        else:
            anon_rel, duration, peaks, fingerprint = outcome
            asset.anon_path, asset.duration_s, asset.peaks, asset.pcm_sha256 = anon_rel, duration, peaks, fingerprint
            db.flush()
            twin = db.scalar(select(Submission.id).join(MediaAsset).where(
                MediaAsset.pcm_sha256 == fingerprint, MediaAsset.id != asset.id,
                Submission.competition_id == sub.competition_id,
                Submission.status.in_((SubmissionStatus.READY, SubmissionStatus.PROCESSING))).limit(1))
            if twin is not None:
                sub.status, sub.status_reason = SubmissionStatus.DUPLICATE, "same_audio"
                audit(db, None, "submission.duplicate", "submission", sub.id, same_as=twin)
            else:
                sub.status = SubmissionStatus.READY
                audit(db, None, "submission.ready", "submission", sub.id)
        db.commit()


def anon_key(asset_id: uuid.UUID) -> str:
    """Name of the anonymised copy: the same on every retry (an upload whose answer was lost is
    overwritten, never orphaned), yet keyed with a server secret so it reveals nothing."""
    digest = hmac.new(get_settings().otp_secret.encode(), f"nafar-anon:{asset_id}".encode(), hashlib.sha256)
    return f"anon/{digest.hexdigest()[:32]}.m4a"


def process_pending(db: Session, limit: int = 10) -> int:
    """Anonymise complete uploads one at a time, each in its own short transactions. Several
    workers can run: a claim is a lease, and the final write re-checks the audition's state."""
    done = 0
    for _ in range(limit):
        claim = _claim(db)
        if claim is None:
            break
        asset_id, raw_rel = claim
        anon_rel = anon_key(asset_id)
        try:
            duration, peaks, fingerprint = anonymise(abs_path(raw_rel), abs_path(anon_rel))
            outcome: tuple[str, float, list[int], str] | MediaError = (anon_rel, duration, peaks, fingerprint)
        except MediaError as e:
            outcome = e
        except OSError:
            outcome = MediaError("unreadable")
        if not isinstance(outcome, MediaError):
            try:
                storage().put(anon_rel, abs_path(anon_rel))  # only the anonymised copy leaves the server
            except Exception:  # noqa: BLE001 - storage outage: the claim lease expires and the job is retried
                log.exception("could not store the anonymised copy of %s; will retry", asset_id)
                abs_path(anon_rel).unlink(missing_ok=True)
                continue
        _finish(db, asset_id, outcome)
        done += 1
    return done
