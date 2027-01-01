"""Nafar Watch: recitation videos posted in the app, and the people behind them.

Rules
- Posting needs a community profile (adults only). When a child appears, the poster is their parent,
  guardian or teacher and accepts the consent text; the clip is then kept as sound only (no face,
  no poster picture).
- Every clip is heard by a reviewer (`clip:review`: committee, media team, platform admin) before it is
  published: a real human voice (never a synthetic reciter), the right reading (Hafs or Warsh, never
  mixed), nothing that exposes a child.
- Feeds are ordered by time only. Views, likes and comments exist (a clip is a replay, never a
  recitation in progress), but nothing is ever ranked: no "top", no leaderboard.
- Three reports hide a clip until a reviewer looks at it again.
- Files are served through short-lived signed links (players cannot send a header).
- Private videos are kept for their author only: nobody else, reviewers included, sees them; making
  one public sends it to review first.
- Quotas: a total size per member (NAFAR_UPLOAD_QUOTA_MB), and uploads pause while the server's
  disk has less than NAFAR_MIN_FREE_DISK_MB free.
"""

import logging
import shutil
import uuid
from datetime import datetime

from fastapi import APIRouter, Depends, Header, Query, Request, Response
from fastapi.responses import FileResponse, RedirectResponse
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from starlette.concurrency import run_in_threadpool

from app import ratelimit
from app.api.connect import CONSENT_TEXT_VERSION, _names, _profile
from app.api.deps import Principal, current_principal
from app.api.talents import TUS_VERSION, _require_tus, _tus_headers
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    Clip,
    ClipCollection,
    ClipCollectionItem,
    ClipComment,
    ClipLike,
    ClipReport,
    ClipSave,
    ClipStatus,
    ClipView,
    ConnectProfile,
    CreatorProfile,
    Follow,
    NotificationKind,
    Riwaya,
    UserBlock,
    utcnow,
)
from app.providers.storage import storage
from app.rbac import P
from app.schemas import (
    ClipCreatedOut,
    ClipIn,
    ClipOut,
    ClipReportIn,
    ClipReviewIn,
    ClipTalentsIn,
    ClipVisibilityIn,
    CollectionIn,
    CollectionOut,
    CommentIn,
    CommentOut,
    CountOut,
    CreatorOut,
    CreatorUpdateIn,
    CreatorVerifyIn,
    QuotaOut,
    TalentOut,
)
from app.security import parse_playback_token, playback_token
from app.services import clips as clip_media
from app.services import media
from app.services.academy import check_step, surahs
from app.services.blocks import blocked_between, hidden, lock_pair
from app.services.notify import fanout

router = APIRouter(prefix="/watch", tags=["watch"])
log = logging.getLogger("nafar.watch")

PAGE = 20
MAX_OPEN_UPLOADS = 5  # clips uploading, processing or waiting for review, per person
AUTO_HIDE_REPORTS = 3
VISIBLE = (ClipStatus.PUBLISHED,)


# ------------------------------------------------------------------ helpers
def _reviewer(p: Principal) -> bool:
    return p.can(P.CLIP_REVIEW)


def _verified(db: Session, ids: set[uuid.UUID]) -> set[uuid.UUID]:
    if not ids:
        return set()
    return set(db.scalars(select(CreatorProfile.user_id).where(
        CreatorProfile.user_id.in_(ids), CreatorProfile.verified_at.is_not(None))).all())


def _counts(db: Session, model, ids: list[uuid.UUID]) -> dict[uuid.UUID, int]:
    if not ids:
        return {}
    return dict(db.execute(select(model.clip_id, func.count()).where(model.clip_id.in_(ids))
                           .group_by(model.clip_id)).all())


def _mine(db: Session, model, ids: list[uuid.UUID], user_id: uuid.UUID) -> set[uuid.UUID]:
    if not ids:
        return set()
    return set(db.scalars(select(model.clip_id).where(model.clip_id.in_(ids), model.user_id == user_id)).all())


def _media_url(request: Request, clip: Clip, kind: str, viewer: uuid.UUID) -> str | None:
    key = clip.video_key if kind == "video" else clip.poster_key
    if not key:
        return None
    token, _ = playback_token(clip.id, viewer)
    return str(request.url_for("clip_media", clip_id=clip.id, kind=kind).include_query_params(t=token))


def _clips_out(db: Session, clips: list[Clip], p: Principal, request: Request) -> list[ClipOut]:
    ids = [c.id for c in clips]
    authors = {c.author_id for c in clips}
    names = _names(db, authors)
    verified = _verified(db, authors)
    views, likes = _counts(db, ClipView, ids), _counts(db, ClipLike, ids)
    comments = dict(db.execute(select(ClipComment.clip_id, func.count()).where(
        ClipComment.clip_id.in_(ids), ClipComment.removed_by.is_(None)).group_by(ClipComment.clip_id)).all()) \
        if ids else {}
    liked, saved = _mine(db, ClipLike, ids, p.id), _mine(db, ClipSave, ids, p.id)
    following = set(db.scalars(select(Follow.creator_id).where(
        Follow.follower_id == p.id, Follow.creator_id.in_(authors))).all()) if authors else set()
    reviewer = _reviewer(p)
    meta = surahs()
    out = []
    for c in clips:
        manage = c.author_id == p.id or reviewer
        playable = c.status == ClipStatus.PUBLISHED or (manage and c.video_key is not None)
        out.append(ClipOut(
            id=c.id, author_id=c.author_id, author_name=names.get(c.author_id, ""),
            author_verified=c.author_id in verified, title=c.title, description=c.description, riwaya=c.riwaya,
            surah=c.surah, surah_name=meta[c.surah - 1].name_translit if c.surah else None,
            ayah_from=c.ayah_from, ayah_to=c.ayah_to, region=c.region, features_minor=c.features_minor,
            audio_only=c.audio_only, duration_s=c.duration_s, status=c.status,
            status_reason=c.status_reason if manage else "",
            video_url=_media_url(request, c, "video", p.id) if playable else None,
            poster_url=_media_url(request, c, "poster", p.id) if playable else None,
            views=views.get(c.id, 0), likes=likes.get(c.id, 0), comments=comments.get(c.id, 0),
            liked_by_me=c.id in liked, saved_by_me=c.id in saved, following_author=c.author_id in following,
            can_manage=manage, published_at=c.published_at, created_at=c.created_at, recital_id=c.recital_id,
            kind=c.kind, private=c.private, in_talents=c.in_talents))
    return out


def _clip_out(db: Session, clip: Clip, p: Principal, request: Request) -> ClipOut:
    return _clips_out(db, [clip], p, request)[0]


def _load_clip(db: Session, clip_id: uuid.UUID, p: Principal, lock: bool = False, blocked_too: bool = False) -> Clip:
    """A clip not published yet exists only for its author and the reviewers. Blocking hides it both ways,
    except (`blocked_too`) to report it or to take back what one left on it."""
    q = select(Clip).where(Clip.id == clip_id)
    clip = db.scalars(q.with_for_update() if lock else q).first()
    if clip is None or (clip.status not in VISIBLE and clip.author_id != p.id and not _reviewer(p)):
        raise not_found("clip")
    if clip.status == ClipStatus.PRIVATE and clip.author_id != p.id:
        raise not_found("clip")  # private: its author only
    if not (blocked_too or clip.author_id == p.id or _reviewer(p)) and blocked_between(db, p.id, clip.author_id):
        raise not_found("clip")
    return clip


def _published(db: Session, clip_id: uuid.UUID, p: Principal) -> Clip:
    clip = _load_clip(db, clip_id, p)
    if clip.status != ClipStatus.PUBLISHED:
        raise conflict("not_published", "This video is not published")
    return clip


# ------------------------------------------------------------------ posting
def _used_bytes(db: Session, user_id: uuid.UUID) -> int:
    return int(db.scalar(select(func.coalesce(func.sum(Clip.upload_length), 0)).where(
        Clip.author_id == user_id, Clip.kind == "upload",
        Clip.status.not_in((ClipStatus.REMOVED, ClipStatus.REJECTED)))) or 0)


def _disk_low() -> bool:
    s = get_settings()
    try:
        free = shutil.disk_usage(s.media_dir).free
    except OSError:
        return False
    return free < s.min_free_disk_mb * 1024 * 1024


def _check_quota(db: Session, user_id: uuid.UUID, size: int) -> None:
    quota = get_settings().upload_quota_mb * 1024 * 1024
    if _used_bytes(db, user_id) + size > quota:
        raise DomainError(413, "quota_exceeded", f"Your videos may take at most {get_settings().upload_quota_mb} MB: "
                                                 "delete one to post another")
    if _disk_low():
        raise DomainError(507, "server_full", "The server is short of space: try again later")


@router.get("/quota", response_model=QuotaOut)
def my_quota(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return QuotaOut(used_bytes=_used_bytes(db, p.id), quota_bytes=get_settings().upload_quota_mb * 1024 * 1024,
                    uploads_paused=_disk_low())


@router.put("/clips/{clip_id}/visibility", response_model=ClipOut)
def set_visibility(clip_id: uuid.UUID, data: ClipVisibilityIn, request: Request,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The author keeps a video for themselves, or offers it to everyone (reviewed first)."""
    clip = _my_upload(db, clip_id, p, lock=True)
    if clip.status in (ClipStatus.REMOVED, ClipStatus.REJECTED):
        raise conflict("bad_status", f"Cannot change a {clip.status.value} video")
    if clip.private != data.private:
        clip.private = data.private
        if data.private and clip.status in (ClipStatus.PUBLISHED, ClipStatus.PENDING_REVIEW):
            clip.status = ClipStatus.PRIVATE
        elif not data.private and clip.status == ClipStatus.PRIVATE:
            clip.status = ClipStatus.PENDING_REVIEW  # a person listens before anyone else sees it
        audit(db, p.id, "clip.visibility", "clip", clip.id, private=data.private)
        db.commit()
    return _clip_out(db, clip, p, request)


@router.put("/clips/{clip_id}/talents", response_model=ClipOut)
def set_in_talents(clip_id: uuid.UUID, data: ClipTalentsIn, request: Request,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The author adds their video to the Talents page, or takes it off (it stays in the feed)."""
    clip = _my_upload(db, clip_id, p, lock=True)
    if clip.status in (ClipStatus.REMOVED, ClipStatus.REJECTED):
        raise conflict("bad_status", f"Cannot change a {clip.status.value} video")
    if clip.in_talents != data.in_talents:
        clip.in_talents = data.in_talents
        audit(db, p.id, "clip.talents", "clip", clip.id, in_talents=data.in_talents)
        db.commit()
    return _clip_out(db, clip, p, request)


@router.post("/clips", response_model=ClipCreatedOut, status_code=201)
def create_clip(data: ClipIn, request: Request, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Describe the video, then send the file in pieces (tus) to `upload_url`."""
    prof = _profile(db, p)
    if data.upload_length > clip_media.MAX_UPLOAD_BYTES:
        raise DomainError(413, "too_large", f"At most {clip_media.MAX_UPLOAD_BYTES} bytes")
    if data.surah and data.ayah_from:
        reason = check_step(data.surah, data.ayah_from, data.ayah_to or data.ayah_from, data.riwaya)
        if reason:
            raise DomainError(422, "bad_reference", reason)
    consent = None
    if data.features_minor:
        if data.consent is None:
            raise conflict("consent_required", "Consent of the parent or guardian is required when a child appears")
        if data.consent.text_version != CONSENT_TEXT_VERSION:
            raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")
        consent = data.consent.text_version
    _check_quota(db, p.id, data.upload_length)
    ratelimit.hit("clip_create", str(p.id), limit=20, window_s=3600)
    if db.scalar(select(func.count()).select_from(Clip).where(Clip.author_id == p.id, Clip.status.in_(
            (ClipStatus.UPLOADING, ClipStatus.PROCESSING, ClipStatus.PENDING_REVIEW)))) >= MAX_OPEN_UPLOADS:
        raise conflict("too_many_pending", f"At most {MAX_OPEN_UPLOADS} videos waiting at a time")
    clip = Clip(author_id=p.id, title=data.title.strip(), description=data.description.strip(), riwaya=data.riwaya,
                surah=data.surah, ayah_from=data.ayah_from,
                ayah_to=data.ayah_to or data.ayah_from, region=(data.region or prof.region).strip(),
                features_minor=data.features_minor, consent_text_version=consent, upload_length=data.upload_length,
                private=data.private, in_talents=data.in_talents)
    db.add(clip)
    db.flush()
    clip.raw_path = clip_media.raw_relpath(clip.id)
    if consent:
        audit(db, p.id, "consent.granted", "clip", clip.id, text_version=consent)
    audit(db, p.id, "clip.created", "clip", clip.id, minor=data.features_minor)
    db.commit()
    return ClipCreatedOut(clip=_clip_out(db, clip, p, request),
                          upload_url=str(request.url_for("clip_tus_head", clip_id=clip.id)))


def _my_upload(db: Session, clip_id: uuid.UUID, p: Principal, lock: bool = False) -> Clip:
    q = select(Clip).where(Clip.id == clip_id, Clip.author_id == p.id)
    clip = db.scalars(q.with_for_update() if lock else q).first()
    if clip is None:
        raise not_found("upload")
    return clip


@router.options("/uploads", include_in_schema=False)
def clip_tus_options() -> Response:
    return Response(status_code=204, headers={"Tus-Resumable": TUS_VERSION, "Tus-Version": TUS_VERSION,
                                              "Tus-Extension": "creation",
                                              "Tus-Max-Size": str(clip_media.MAX_UPLOAD_BYTES)})


@router.head("/uploads/{clip_id}", name="clip_tus_head", include_in_schema=False)
def clip_tus_head(clip_id: uuid.UUID, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)) -> Response:
    clip = _my_upload(db, clip_id, p)
    return Response(status_code=200, headers=_tus_headers(**{"Upload-Offset": str(clip.upload_offset),
                                                             "Upload-Length": str(clip.upload_length)}))


@router.patch("/uploads/{clip_id}", include_in_schema=False)
async def clip_tus_patch(clip_id: uuid.UUID, request: Request,
                         upload_offset: int = Header(alias="Upload-Offset"),
                         tus_resumable: str | None = Header(default=None, alias="Tus-Resumable"),
                         content_type: str | None = Header(default=None, alias="Content-Type"),
                         p: Principal = Depends(current_principal), db: Session = Depends(get_db)) -> Response:
    _require_tus(tus_resumable)
    if content_type != "application/offset+octet-stream":
        raise DomainError(415, "bad_content_type", "Content-Type: application/offset+octet-stream")
    await run_in_threadpool(_my_upload, db, clip_id, p)
    db.rollback()
    body = bytearray()
    async for chunk in request.stream():
        body += chunk
        if len(body) > media.MAX_CHUNK_BYTES:
            raise DomainError(413, "chunk_too_large", f"At most {media.MAX_CHUNK_BYTES} bytes per request")
    return await run_in_threadpool(_clip_append, db, clip_id, p, upload_offset, bytes(body))


def _clip_append(db: Session, clip_id: uuid.UUID, p: Principal, upload_offset: int, body: bytes) -> Response:
    clip = _my_upload(db, clip_id, p, lock=True)
    if clip.status != ClipStatus.UPLOADING:
        raise conflict("not_uploading", "This video is not waiting for a file")
    if upload_offset != clip.upload_offset:
        raise DomainError(409, "offset_mismatch", f"Expected offset {clip.upload_offset}")
    if clip.upload_offset + len(body) > clip.upload_length:
        raise DomainError(413, "beyond_length", "More bytes than announced")
    media.append_chunk(clip, body)
    clip.upload_offset += len(body)
    if clip.upload_offset == clip.upload_length:
        clip.completed_at, clip.status = utcnow(), ClipStatus.PROCESSING
        audit(db, p.id, "clip.uploaded", "clip", clip.id, bytes=clip.upload_length)
    db.commit()
    return Response(status_code=204, headers=_tus_headers(**{"Upload-Offset": str(clip.upload_offset)}))


@router.delete("/clips/{clip_id}", status_code=204)
def delete_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The author takes their video down (at any stage). Its files are deleted."""
    clip = _my_upload(db, clip_id, p, lock=True)
    if clip.status == ClipStatus.REMOVED:
        return Response(status_code=204)
    clip.status, clip.status_reason = ClipStatus.REMOVED, "by_author"
    clip_media.delete_clip_files(db, clip)
    audit(db, p.id, "clip.removed", "clip", clip.id, by="author")
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ watching
@router.get("/feed", response_model=list[ClipOut])
def feed(request: Request, scope: str = Query(default="all", pattern="^(all|following)$"),
         riwaya: Riwaya | None = None, region: str | None = Query(default=None, max_length=100),
         surah: int | None = Query(default=None, ge=1, le=114), before: datetime | None = None,
         young: bool = False, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Published videos, newest first (never by popularity). `before` pages backwards.
    `young` = recitations by children (sound only), to discover young talents."""
    q = select(Clip).where(Clip.status == ClipStatus.PUBLISHED, Clip.author_id.not_in(hidden(p.id)))
    if young:
        q = q.where(Clip.features_minor.is_(True))
    if scope == "following":
        q = q.where(Clip.author_id.in_(select(Follow.creator_id).where(Follow.follower_id == p.id)))
    if riwaya:
        q = q.where(Clip.riwaya == riwaya)
    if region:
        q = q.where(func.lower(Clip.region) == region.strip().lower())
    if surah:
        q = q.where(Clip.surah == surah)
    if before:
        q = q.where(Clip.published_at < before)
    clips = db.scalars(q.order_by(Clip.published_at.desc(), Clip.id).limit(PAGE)).all()
    return _clips_out(db, list(clips), p, request)


@router.get("/clips/mine", response_model=list[ClipOut])
def my_clips(request: Request, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    clips = db.scalars(select(Clip).where(Clip.author_id == p.id, Clip.status != ClipStatus.REMOVED)
                       .order_by(Clip.created_at.desc()).limit(100)).all()
    return _clips_out(db, list(clips), p, request)


@router.get("/clips/saved", response_model=list[ClipOut])
def saved_clips(request: Request, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    clips = db.scalars(select(Clip).join(ClipSave, ClipSave.clip_id == Clip.id).where(
        ClipSave.user_id == p.id, Clip.status == ClipStatus.PUBLISHED, Clip.author_id.not_in(hidden(p.id))).order_by(ClipSave.created_at.desc())
        .limit(100)).all()
    return _clips_out(db, list(clips), p, request)


@router.get("/clips/{clip_id}", response_model=ClipOut)
def get_clip(clip_id: uuid.UUID, request: Request, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    return _clip_out(db, _load_clip(db, clip_id, p), p, request)


@router.get("/media/{clip_id}/{kind}", name="clip_media", include_in_schema=False)
def clip_media_file(clip_id: uuid.UUID, kind: str, t: str = Query(max_length=300), db: Session = Depends(get_db)):
    """The video (or poster) behind a signed link. Served from the disk with Range support (players
    seek without loading the whole file in memory), or a short link to the S3-compatible store."""
    if kind not in ("video", "poster") or parse_playback_token(t, clip_id) is None:
        raise DomainError(403, "invalid_media_token", "Link invalid or expired")
    clip = db.get(Clip, clip_id)
    key = (clip.video_key if kind == "video" else clip.poster_key) if clip is not None else None
    if clip is None or key is None or clip.status in (ClipStatus.REMOVED, ClipStatus.REJECTED):
        raise not_found("media")
    ctype = "image/jpeg" if kind == "poster" else ("audio/mp4" if clip.audio_only else "video/mp4")
    db.rollback()
    store = storage()
    local = store.local_path(key)
    if local is not None:
        if not local.is_file():
            raise not_found("media")
        return FileResponse(local, media_type=ctype, headers={"Cache-Control": "private, max-age=3600"})
    return RedirectResponse(store.temporary_url(key, ctype, 3600), status_code=307,
                            headers={"Cache-Control": "no-store"})


@router.post("/clips/{clip_id}/view", response_model=CountOut)
def view_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Sent by the player after a few seconds. One view per person and video."""
    clip = _published(db, clip_id, p)
    ratelimit.hit("clip_view", str(p.id), limit=600, window_s=3600)
    if db.get(ClipView, (clip.id, p.id)) is None:
        db.add(ClipView(clip_id=clip.id, user_id=p.id))
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
    return CountOut(active=True, count=_counts(db, ClipView, [clip.id]).get(clip.id, 0))


def _toggle(db: Session, model, clip_id: uuid.UUID, p: Principal, on: bool) -> CountOut:
    clip = _published(db, clip_id, p) if on else _load_clip(db, clip_id, p, blocked_too=True)
    if on:
        ratelimit.hit("clip_toggle", str(p.id), limit=300, window_s=60)
        if db.get(model, (clip.id, p.id)) is None:
            db.add(model(clip_id=clip.id, user_id=p.id))
            try:
                db.commit()
            except IntegrityError:
                db.rollback()
    else:
        db.execute(delete(model).where(model.clip_id == clip.id, model.user_id == p.id))
        db.commit()
    return CountOut(active=on, count=_counts(db, model, [clip.id]).get(clip.id, 0))


@router.post("/clips/{clip_id}/like", response_model=CountOut)
def like_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    return _toggle(db, ClipLike, clip_id, p, True)


@router.delete("/clips/{clip_id}/like", response_model=CountOut)
def unlike_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _toggle(db, ClipLike, clip_id, p, False)


@router.post("/clips/{clip_id}/save", response_model=CountOut)
def save_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _toggle(db, ClipSave, clip_id, p, True)


@router.delete("/clips/{clip_id}/save", response_model=CountOut)
def unsave_clip(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _toggle(db, ClipSave, clip_id, p, False)


# ------------------------------------------------------------------ comments
@router.get("/clips/{clip_id}/comments", response_model=list[CommentOut])
def list_comments(clip_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    clip = _load_clip(db, clip_id, p)
    rows = db.scalars(select(ClipComment).where(ClipComment.clip_id == clip.id, ClipComment.removed_by.is_(None),
                                                 ClipComment.user_id.not_in(hidden(p.id)))
                      .order_by(ClipComment.created_at).limit(200)).all()
    names = _names(db, {c.user_id for c in rows})
    mod = clip.author_id == p.id or _reviewer(p)
    return [CommentOut(id=c.id, user_id=c.user_id, display_name=names.get(c.user_id, ""), body=c.body,
                       created_at=c.created_at, can_delete=mod or c.user_id == p.id) for c in rows]


@router.post("/clips/{clip_id}/comments", response_model=CommentOut, status_code=201)
def add_comment(clip_id: uuid.UUID, data: CommentIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    prof = _profile(db, p)
    clip = _published(db, clip_id, p)
    ratelimit.hit("clip_comment", str(p.id), limit=20, window_s=60)
    c = ClipComment(clip_id=clip.id, user_id=p.id, body=data.body.strip())
    db.add(c)
    db.commit()
    return CommentOut(id=c.id, user_id=p.id, display_name=prof.display_name, body=c.body, created_at=c.created_at,
                      can_delete=True)


@router.delete("/comments/{comment_id}", status_code=204)
def delete_comment(comment_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The commenter, the video's author or a reviewer removes a comment."""
    c = db.get(ClipComment, comment_id)
    if c is None or c.removed_by is not None:
        raise not_found("comment")
    clip = _load_clip(db, c.clip_id, p, blocked_too=True)
    if c.user_id != p.id and clip.author_id != p.id and not _reviewer(p):
        raise forbidden("Only the author of the comment or of the video can remove it")
    c.removed_by = p.id
    if c.user_id != p.id:
        audit(db, p.id, "clip_comment.removed", "clip_comment", c.id, clip_id=clip.id)
    db.commit()
    return Response(status_code=204)


# ------------------------------------------------------------------ reports and review
@router.post("/clips/{clip_id}/report", status_code=201)
def report_clip(clip_id: uuid.UUID, data: ClipReportIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)) -> dict:
    """Report a video. The author never learns who reported."""
    _profile(db, p)
    clip = _load_clip(db, clip_id, p, lock=True, blocked_too=True)
    if clip.author_id == p.id:
        raise conflict("own_clip", "You cannot report your own video")
    ratelimit.hit("clip_report", str(p.id), limit=20, window_s=3600)
    if db.get(ClipReport, (clip.id, p.id)) is None:
        db.add(ClipReport(clip_id=clip.id, reporter_id=p.id, reason=data.reason, note=data.note.strip()))
        db.flush()
    hidden = False
    n = db.scalar(select(func.count()).select_from(ClipReport).where(ClipReport.clip_id == clip.id)) or 0
    if clip.status == ClipStatus.PUBLISHED and n >= AUTO_HIDE_REPORTS:
        clip.status, clip.status_reason, hidden = ClipStatus.PENDING_REVIEW, "reported", True
        audit(db, None, "clip.hidden_by_reports", "clip", clip.id, reports=n)
    db.commit()
    return {"reported": True, "hidden": hidden}


@router.get("/review/clips", response_model=list[ClipOut])
def review_queue(request: Request, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Videos waiting for a reviewer, oldest first."""
    p.require(P.CLIP_REVIEW)
    clips = db.scalars(select(Clip).where(Clip.status == ClipStatus.PENDING_REVIEW)
                       .order_by(Clip.created_at).limit(100)).all()
    return _clips_out(db, list(clips), p, request)


@router.put("/clips/{clip_id}/review", response_model=ClipOut)
def review_clip(clip_id: uuid.UUID, data: ClipReviewIn, request: Request, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Publish, reject (with the reason the author will read) or remove a published video."""
    p.require(P.CLIP_REVIEW)
    clip = _load_clip(db, clip_id, p, lock=True)
    if clip.author_id == p.id:
        raise forbidden("Another reviewer decides on your own video")
    now = utcnow()
    if data.decision == "publish":
        if clip.status != ClipStatus.PENDING_REVIEW:
            raise conflict("bad_status", f"Cannot publish a {clip.status.value} video")
        clip.status, clip.status_reason = ClipStatus.PUBLISHED, ""
        first = clip.published_at is None
        clip.published_at = clip.published_at or now
        db.execute(delete(ClipReport).where(ClipReport.clip_id == clip.id))  # looked at again: reports closed
        if first:
            fanout(db, clip.author_id, NotificationKind.CLIP_FOLLOWED, f"clip:{clip.id}", {
                "clip_id": str(clip.id), "title": clip.title, "kind": clip.kind,
                "author_name": _names(db, {clip.author_id}).get(clip.author_id, "")})
    elif data.decision == "reject":
        if clip.status != ClipStatus.PENDING_REVIEW:
            raise conflict("bad_status", f"Cannot reject a {clip.status.value} video")
        if not data.note.strip():
            raise DomainError(422, "note_required", "Tell the author why")
        clip.status, clip.status_reason = ClipStatus.REJECTED, data.note.strip()
        clip_media.delete_clip_files(db, clip)
    else:
        if clip.status not in (ClipStatus.PUBLISHED, ClipStatus.PENDING_REVIEW):
            raise conflict("bad_status", f"Cannot remove a {clip.status.value} video")
        clip.status, clip.status_reason = ClipStatus.REMOVED, data.note.strip() or "by_moderator"
        clip_media.delete_clip_files(db, clip)
    clip.reviewed_by, clip.reviewed_at = p.id, now
    audit(db, p.id, f"clip.{data.decision}", "clip", clip.id, note=data.note.strip())
    db.commit()
    return _clip_out(db, clip, p, request)


# ------------------------------------------------------------------ creators and follows
def _creator_out(db: Session, user_id: uuid.UUID, p: Principal) -> CreatorOut:
    prof = db.get(ConnectProfile, user_id)
    if prof is None:
        raise not_found("creator")
    cp = db.get(CreatorProfile, user_id)
    followers = db.scalar(select(func.count()).select_from(Follow).where(Follow.creator_id == user_id)) or 0
    n_clips = db.scalar(select(func.count()).select_from(Clip).where(
        Clip.author_id == user_id, Clip.status == ClipStatus.PUBLISHED)) or 0
    following = db.get(Follow, (p.id, user_id)) is not None
    return CreatorOut(user_id=user_id, display_name=prof.display_name, region=prof.region,
                      bio=cp.bio if cp else "", verified=bool(cp and cp.verified_at),
                      discovered_note=cp.discovered_note if cp else "", followers=followers, clips=n_clips,
                      following=following, is_me=user_id == p.id,
                      blocked=db.get(UserBlock, (p.id, user_id)) is not None)


@router.get("/creators/{user_id}", response_model=CreatorOut)
def get_creator(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _creator_out(db, user_id, p)


@router.get("/creators/{user_id}/clips", response_model=list[ClipOut])
def creator_clips(user_id: uuid.UUID, request: Request, before: datetime | None = None,
                  p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    q = select(Clip).where(Clip.author_id == user_id, Clip.status == ClipStatus.PUBLISHED,
                           Clip.author_id.not_in(hidden(p.id)))
    if before:
        q = q.where(Clip.published_at < before)
    return _clips_out(db, list(db.scalars(q.order_by(Clip.published_at.desc()).limit(60)).all()), p, request)


@router.put("/creators/me", response_model=CreatorOut)
def update_me(data: CreatorUpdateIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    cp = db.get(CreatorProfile, p.id) or CreatorProfile(user_id=p.id)
    cp.bio = data.bio.strip()
    db.add(cp)
    db.commit()
    return _creator_out(db, p.id, p)


@router.put("/creators/{user_id}/verify", response_model=CreatorOut)
def verify_creator(user_id: uuid.UUID, data: CreatorVerifyIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """The committee gives (or takes back) the 'verified talent' badge, with where they were discovered."""
    p.require(P.CLIP_REVIEW)
    if user_id == p.id:
        raise forbidden("Another reviewer verifies you")
    if db.get(ConnectProfile, user_id) is None:
        raise not_found("creator")
    cp = db.get(CreatorProfile, user_id) or CreatorProfile(user_id=user_id)
    cp.verified_at, cp.verified_by = (utcnow(), p.id) if data.verified else (None, None)
    cp.discovered_note = data.discovered_note.strip()
    db.add(cp)
    audit(db, p.id, "creator.verified" if data.verified else "creator.unverified", "user", user_id)
    db.commit()
    return _creator_out(db, user_id, p)


@router.post("/creators/{user_id}/follow", response_model=CreatorOut)
def follow(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _profile(db, p)
    if user_id == p.id:
        raise conflict("self_follow", "You cannot follow yourself")
    if db.get(ConnectProfile, user_id) is None:
        raise not_found("creator")
    ratelimit.hit("follow", str(p.id), limit=120, window_s=3600)
    lock_pair(db, p.id, user_id)
    if blocked_between(db, p.id, user_id):
        raise forbidden("You cannot follow this person")
    if db.get(Follow, (p.id, user_id)) is None:
        db.add(Follow(follower_id=p.id, creator_id=user_id))
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
    return _creator_out(db, user_id, p)


@router.delete("/creators/{user_id}/follow", response_model=CreatorOut)
def unfollow(user_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    db.execute(delete(Follow).where(Follow.follower_id == p.id, Follow.creator_id == user_id))
    db.commit()
    return _creator_out(db, user_id, p)


@router.get("/following", response_model=list[CreatorOut])
def following(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    ids = db.scalars(select(Follow.creator_id).join(ConnectProfile, ConnectProfile.user_id == Follow.creator_id)
                     .where(Follow.follower_id == p.id).order_by(ConnectProfile.display_name).limit(500)).all()
    return [_creator_out(db, i, p) for i in ids]


# ------------------------------------------------------------------ team selections
def _collection_clips(db: Session, collection_id: uuid.UUID, p: Principal, limit: int | None = None) -> list[Clip]:
    q = (select(Clip).join(ClipCollectionItem, ClipCollectionItem.clip_id == Clip.id)
         .where(ClipCollectionItem.collection_id == collection_id, Clip.status == ClipStatus.PUBLISHED,
                Clip.author_id.not_in(hidden(p.id)))
         .order_by(ClipCollectionItem.position, Clip.published_at.desc()))
    return list(db.scalars(q.limit(limit) if limit else q).all())


def _collection_out(db: Session, c: ClipCollection, p: Principal, request: Request) -> CollectionOut:
    total = db.scalar(select(func.count()).select_from(ClipCollectionItem).join(Clip, Clip.id == ClipCollectionItem.clip_id)
                      .where(ClipCollectionItem.collection_id == c.id, Clip.status == ClipStatus.PUBLISHED)) or 0
    return CollectionOut(id=c.id, title=c.title, description=c.description, position=c.position, active=c.active,
                         clips=total, preview=_clips_out(db, _collection_clips(db, c.id, p, 6), p, request))


@router.get("/collections", response_model=list[CollectionOut])
def list_collections(request: Request, all: bool = False, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    """Selections in the team's order. Reviewers may ask for inactive ones too (`all`)."""
    q = select(ClipCollection)
    if not (all and _reviewer(p)):
        q = q.where(ClipCollection.active.is_(True))
    cols = db.scalars(q.order_by(ClipCollection.position, ClipCollection.created_at.desc()).limit(30)).all()
    out = [_collection_out(db, c, p, request) for c in cols]
    return out if all and _reviewer(p) else [c for c in out if c.clips > 0]


@router.get("/collections/{collection_id}/clips", response_model=list[ClipOut])
def collection_clips(collection_id: uuid.UUID, request: Request, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    c = db.get(ClipCollection, collection_id)
    if c is None or (not c.active and not _reviewer(p)):
        raise not_found("collection")
    return _clips_out(db, _collection_clips(db, c.id, p), p, request)


def _set_items(db: Session, c: ClipCollection, clip_ids: list[uuid.UUID]) -> None:
    ids = list(dict.fromkeys(clip_ids))
    if ids:
        found = set(db.scalars(select(Clip.id).where(Clip.id.in_(ids), Clip.status == ClipStatus.PUBLISHED)).all())
        missing = [str(i) for i in ids if i not in found]
        if missing:
            raise DomainError(422, "clip_not_published", "Only published videos can be selected")
    db.execute(delete(ClipCollectionItem).where(ClipCollectionItem.collection_id == c.id))
    db.add_all([ClipCollectionItem(collection_id=c.id, clip_id=cid, position=i) for i, cid in enumerate(ids)])


@router.post("/collections", response_model=CollectionOut, status_code=201)
def create_collection(data: CollectionIn, request: Request, p: Principal = Depends(current_principal),
                      db: Session = Depends(get_db)):
    p.require(P.CLIP_REVIEW)
    c = ClipCollection(title=data.title.strip(), description=data.description.strip(), position=data.position,
                       active=data.active, created_by=p.id)
    db.add(c)
    db.flush()
    _set_items(db, c, data.clip_ids)
    audit(db, p.id, "collection.created", "clip_collection", c.id)
    db.commit()
    return _collection_out(db, c, p, request)


@router.put("/collections/{collection_id}", response_model=CollectionOut)
def update_collection(collection_id: uuid.UUID, data: CollectionIn, request: Request,
                      p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.CLIP_REVIEW)
    c = db.get(ClipCollection, collection_id, with_for_update=True)
    if c is None:
        raise not_found("collection")
    c.title, c.description, c.position, c.active = data.title.strip(), data.description.strip(), data.position, data.active
    _set_items(db, c, data.clip_ids)
    audit(db, p.id, "collection.updated", "clip_collection", c.id)
    db.commit()
    return _collection_out(db, c, p, request)


@router.delete("/collections/{collection_id}", status_code=204)
def delete_collection(collection_id: uuid.UUID, p: Principal = Depends(current_principal),
                      db: Session = Depends(get_db)):
    p.require(P.CLIP_REVIEW)
    c = db.get(ClipCollection, collection_id)
    if c is None:
        raise not_found("collection")
    db.delete(c)
    audit(db, p.id, "collection.deleted", "clip_collection", collection_id)
    db.commit()
    return Response(status_code=204)


TALENTS_PAGE = 30
TALENT_CLIPS = 6  # videos shown per person on the Talents page; the rest is on their own page


@router.get("/talents", response_model=list[TalentOut])
def talents_page(request: Request, before: datetime | None = None, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """People who put videos in Talents, the latest video first (never by popularity).
    `before` pages backwards."""
    in_page = (Clip.status == ClipStatus.PUBLISHED, Clip.in_talents.is_(True), Clip.author_id.not_in(hidden(p.id)))
    latest = func.max(Clip.published_at)
    q = (select(Clip.author_id, latest).join(ConnectProfile, ConnectProfile.user_id == Clip.author_id)
         .where(*in_page).group_by(Clip.author_id))
    if before:
        q = q.having(latest < before)
    people = db.execute(q.order_by(latest.desc(), Clip.author_id).limit(TALENTS_PAGE)).all()
    if not people:
        return []
    rank = func.row_number().over(partition_by=Clip.author_id, order_by=(Clip.published_at.desc(), Clip.id))
    ranked = select(Clip.id, rank.label("n")).where(
        *in_page, Clip.author_id.in_([uid for uid, _ in people])).subquery()
    clips = db.scalars(select(Clip).join(ranked, ranked.c.id == Clip.id).where(ranked.c.n <= TALENT_CLIPS)
                       .order_by(Clip.published_at.desc(), Clip.id)).all()
    by_author: dict[uuid.UUID, list[ClipOut]] = {}
    for c in _clips_out(db, list(clips), p, request):
        by_author.setdefault(c.author_id, []).append(c)
    return [TalentOut(creator=_creator_out(db, uid, p), clips=by_author.get(uid, []), latest_at=at)
            for uid, at in people]


@router.get("/creators", response_model=list[CreatorOut])
def list_creators(verified: bool = True, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Verified talents, by name (never by followers: no ranking)."""
    q = select(CreatorProfile.user_id).join(ConnectProfile, ConnectProfile.user_id == CreatorProfile.user_id)
    q = q.where(CreatorProfile.user_id.not_in(hidden(p.id)))
    if verified:
        q = q.where(CreatorProfile.verified_at.is_not(None))
    ids = db.scalars(q.order_by(func.lower(ConnectProfile.display_name)).limit(100)).all()
    return [_creator_out(db, uid, p) for uid in ids]
