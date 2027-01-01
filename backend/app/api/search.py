"""Search from the home screen: talents, videos and recitals, from the same box.

"comment prier" finds the videos that speak of prayer; "Al Badri" finds Al Badri's page and his
videos. Results come by how many of the words they contain, then by date. Never by views, likes or
followers: search is no ranking of reciters.

Only what is already public comes out: published videos, talents who have a published video or the
verified badge, and recitals open to the public or to followers. Invitation-only recitals and private
rooms never appear. `GET /search/people` finds members by name, to invite them (a live, a room).
"""

from fastapi import APIRouter, Depends, Query, Request
from sqlalchemy import exists, func, or_, select
from sqlalchemy.orm import Session

from app import ratelimit
from app.api.connect import banned_from_community
from app.api.deps import Principal, current_principal
from app.api.recitals import OPEN, STALE_AFTER
from app.api.recitals import _out as recital_out
from app.api.watch import _clips_out, _creator_out
from app.db import get_db
from app.errors import DomainError
from app.models import (
    Clip,
    ClipStatus,
    ConnectProfile,
    ConnectStatus,
    CreatorProfile,
    Recital,
    RecitalAudience,
    RecitalBan,
    RecitalStatus,
    utcnow,
)
from app.schemas import PersonOut, SearchOut
from app.services import search as s
from app.services.academy import surahs
from app.services.blocks import hidden

router = APIRouter(prefix="/search", tags=["search"])

CANDIDATES = 300
MAX_CLIPS = 40
MAX_CREATORS = 12
MAX_RECITALS = 10


def _surahs_named(terms: list[str]) -> dict[int, str]:
    """Surahs whose name contains one of the words ("mulk" → 67), with their normalised names."""
    out: dict[int, str] = {}
    for m in surahs():
        name = s.normalize(f"{m.name_translit} {m.name_ar}")
        if any(s.has(name, t) for t in terms if not t.isdigit()):
            out[m.number] = name
    return out


@router.get("", response_model=SearchOut)
def search(request: Request, q: str = Query(min_length=1, max_length=120), p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    ratelimit.hit("search", str(p.id), limit=120, window_s=60)
    terms = s.terms(q)
    if not terms:
        return SearchOut(query=q, terms=[], creators=[], clips=[], recitals=[])
    need = s.needed(len(terms))
    named = _surahs_named(terms)
    meta = surahs()

    # ---- talents: their name (or "albadri" typed in one word)
    name = s.sql_text(ConnectProfile.display_name)
    compact = "".join(terms) if len(terms) == 1 else s.normalize(q).replace(" ", "")
    public = or_(
        exists().where(Clip.author_id == ConnectProfile.user_id, Clip.status == ClipStatus.PUBLISHED,
                       Clip.private.is_(False)),
        exists().where(CreatorProfile.user_id == ConnectProfile.user_id, CreatorProfile.verified_at.is_not(None)),
    )
    word_match = or_(*(s.sql_has(name, t) for t in terms))
    if len(compact) >= 4:
        word_match = or_(word_match, func.replace(name, " ", "").contains(compact))
    rows = db.execute(select(ConnectProfile.user_id, ConnectProfile.display_name).where(
        ConnectProfile.status == ConnectStatus.ACTIVE, public, word_match,
        ConnectProfile.user_id.not_in(hidden(p.id))).limit(CANDIDATES)).all()
    scored = []
    for uid, display in rows:
        n = s.normalize(display)
        hits = [t for t in terms if s.has(n, t)]
        strong = any(len(t) >= 3 for t in hits) or len(hits) == len(terms) or \
            (len(compact) >= 4 and compact in n.replace(" ", ""))
        if strong:
            scored.append((-len(hits), n, uid))
    scored.sort()
    creator_ids = [uid for _, _, uid in scored[:MAX_CREATORS]]
    creators = [_creator_out(db, uid, p) for uid in creator_ids]

    # ---- videos: title, description, place, author's name, surah name
    hay = s.sql_text(Clip.title, Clip.description, Clip.region, ConnectProfile.display_name)
    cond = [s.sql_has(hay, t) for t in terms]
    if named:
        cond.append(Clip.surah.in_(named))
    if creator_ids:
        cond.append(Clip.author_id.in_(creator_ids))
    found = db.execute(select(Clip, ConnectProfile.display_name)
                       .join(ConnectProfile, ConnectProfile.user_id == Clip.author_id)
                       .where(Clip.status == ClipStatus.PUBLISHED, Clip.private.is_(False), or_(*cond),
                              Clip.author_id.not_in(hidden(p.id)))
                       .order_by(Clip.published_at.desc()).limit(CANDIDATES)).all()
    ranked = []
    for clip, author in found:
        text = s.normalize(" ".join([clip.title, clip.description, clip.region, author,
                                     meta[clip.surah - 1].name_translit if clip.surah else ""]))
        hits = sum(1 for t in terms if s.has(text, t))
        by_author = clip.author_id in creator_ids
        if hits >= need or by_author:
            ranked.append((hits, clip))
    ranked.sort(key=lambda x: x[0], reverse=True)  # stable: newest first among equals
    clips = _clips_out(db, [c for _, c in ranked[:MAX_CLIPS]], p, request)

    # ---- recitals open to the public or followers, on air or coming up
    host = s.sql_text(Recital.title, Recital.description, ConnectProfile.display_name)
    rec = db.execute(select(Recital, ConnectProfile.display_name)
                     .join(ConnectProfile, ConnectProfile.user_id == Recital.host_id)
                     .where(Recital.host_id.not_in(hidden(p.id)), Recital.status.in_(OPEN), Recital.audience != RecitalAudience.INVITE,
                            or_(Recital.status == RecitalStatus.LIVE, Recital.scheduled_at > utcnow() - STALE_AFTER),
                            Recital.id.not_in(select(RecitalBan.recital_id).where(RecitalBan.user_id == p.id)),
                            or_(*(s.sql_has(host, t) for t in terms)))
                     .order_by(Recital.status != RecitalStatus.LIVE, Recital.scheduled_at).limit(CANDIDATES)).all()
    recitals = []
    for r, hname in rec:
        text = s.normalize(f"{r.title} {r.description} {hname}")
        if sum(1 for t in terms if s.has(text, t)) >= need or r.host_id in creator_ids:
            recitals.append(recital_out(db, r, p))
        if len(recitals) >= MAX_RECITALS:
            break
    return SearchOut(query=q, terms=terms, creators=creators, clips=clips, recitals=recitals)


@router.get("/people", response_model=list[PersonOut])
def people(q: str = Query(min_length=2, max_length=80), p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    """Members of the community by name, to invite them. Only the name and the city: never a phone."""
    if banned_from_community(db, p):
        raise DomainError(403, "connect_banned", "Your access to the community is suspended")
    ratelimit.hit("people_search", str(p.id), limit=60, window_s=60)
    terms = [t for t in s.normalize(q).split() if t]
    if not terms:
        return []
    name = s.sql_text(ConnectProfile.display_name)
    rows = db.execute(select(ConnectProfile.user_id, ConnectProfile.display_name, ConnectProfile.region).where(
        ConnectProfile.status == ConnectStatus.ACTIVE, ConnectProfile.user_id != p.id,
        ConnectProfile.user_id.not_in(hidden(p.id)),
        *(s.sql_has(name, t) for t in terms)).order_by(func.lower(ConnectProfile.display_name)).limit(20)).all()
    return [PersonOut(user_id=uid, display_name=n, region=reg or "") for uid, n, reg in rows]
