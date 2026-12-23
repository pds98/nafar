"""Learning a surah by heart: "Tiens-moi ma leçon" (the recitation is followed and checked) and the place
of each word in a reciter's recording (to repeat only a few words).

Voices are never kept: a phrase arrives as sound, is compared with the verified text in memory, and is
gone when the answer leaves. Hafs only, like the text. It helps to review; it does not replace a teacher."""

import json
import logging
import subprocess
import threading

import httpx
import numpy as np
import redis
from fastapi import APIRouter, Depends, Path, Query, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel

from app import ratelimit
from app.api.deps import Principal, current_principal
from app.api.quran import _reciters
from app.config import get_settings
from app.errors import DomainError, not_found
from app.models import Riwaya
from app.services.recite import check, ear

log = logging.getLogger("nafar.recite")
router = APIRouter(prefix="/recite", tags=["recite"])

MAX_VERSES = 60  # one lesson
MAX_BYTES = int(ear.MAX_SECONDS + 1) * ear.RATE * 2
MAX_TEACHER_BYTES = 12_000_000
MAX_TEACHER_SECONDS = 900
_turns = threading.Semaphore(2)  # phrases listened to at once per process: the lives keep their CPU


class NoteOut(BaseModel):
    """What to correct. `kind`: missing, letter, vowel, dropped, added, double (shadda), short / long /
    uneven (length of a vowel), nasal, clear_n (a nun to hide or merge), bounce (qalqala)."""

    kind: str
    expected: str
    heard: str


class WordOut(BaseModel):
    verse: int
    word: int  # position in the verse's text, split on spaces, from 0
    status: str  # ok | mistake | refine
    notes: list[NoteOut]


class CheckOut(BaseModel):
    recognised: bool  # False: this was not the passage (or could not be understood); nothing is judged
    cursor: int  # to send back with the next phrase
    total: int  # words in the passage: the lesson is finished when cursor reaches it
    next_verse: int | None  # the word expected next, in the verse's text (none: finished)
    next_word: int | None
    words: list[WordOut]


class StatusOut(BaseModel):
    available: bool


class TimeOut(BaseModel):
    word: int
    start: float
    end: float


def _offline() -> DomainError:
    return DomainError(503, "recite_offline", "Checking a recitation is not available on this server")


@router.get("/status", response_model=StatusOut)
def status():
    return StatusOut(available=ear.available())


def _checked(audio: np.ndarray, p: check.Passage, cursor: int, cut: bool, resumed: bool) -> check.Result:
    if not _turns.acquire(timeout=15):
        raise DomainError(503, "recite_busy", "Too many recitations at once, try again")
    try:
        return check.follow(audio, p, cursor, cut=cut, resumed=resumed)
    except ear.EarUnavailable as e:
        raise _offline() from e
    finally:
        _turns.release()


@router.post("/check", response_model=CheckOut, openapi_extra={"requestBody": {"required": True, "content": {
    "application/octet-stream": {"schema": {"type": "string", "format": "binary"}}}}})
async def check_phrase(request: Request, surah: int = Query(ge=1, le=114), first: int = Query(ge=1),
                       last: int = Query(ge=1), cursor: int = Query(0, ge=0), cut: bool = False,
                       resumed: bool = False, principal: Principal = Depends(current_principal)):
    """One phrase (from one pause to the next): the body is 16-bit little-endian mono sound at 16 kHz."""
    if not check.valid_range(surah, first, last):
        raise DomainError(422, "bad_reference", "These verses do not exist")
    if last - first + 1 > MAX_VERSES:
        raise DomainError(422, "too_many_verses", f"At most {MAX_VERSES} verses in one lesson")
    await run_in_threadpool(ratelimit.hit, "recite", str(principal.id), get_settings().recite_per_hour, 3600)
    body = bytearray()
    async for chunk in request.stream():
        body += chunk
        if len(body) > MAX_BYTES:
            raise DomainError(413, "phrase_too_long", "A phrase lasts at most 30 seconds")
    audio = np.frombuffer(bytes(body[: len(body) // 2 * 2]), "<i2").astype(np.float32) / 32768
    if len(audio) < ear.RATE // 5:
        raise DomainError(422, "phrase_too_short", "Nothing to listen to")
    try:
        p = await run_in_threadpool(check.passage, surah, first, last)
        result = await run_in_threadpool(_checked, audio, p, cursor, cut, resumed)
    except DomainError:
        raise
    except Exception as exc:
        # Keep the error inside the CORS middleware. Never log voice data or transcriptions.
        log.error("Recitation processing failed (%s)", type(exc).__name__)
        raise DomainError(500, "recite_processing", "Could not check the phrase") from exc
    after = p.words[result.cursor] if result.cursor < len(p.words) else None
    return CheckOut(recognised=result.recognised, cursor=result.cursor, total=len(p.words),
                    next_verse=after.verse if after else None, next_word=after.word if after else None, words=[
        WordOut(verse=w.verse, word=w.word, status=w.status,
                notes=[NoteOut(kind=n.kind, expected=n.expected, heard=n.heard) for n in w.notes])
        for w in result.words])


# ------------------------------------------------------------------ where each word is in a recording
def _fetch(url: str) -> bytes:
    """A verse from the reciter's public source (addresses come from reciters.json only)."""
    out = bytearray()
    with httpx.stream("GET", url, timeout=20, follow_redirects=False) as r:
        r.raise_for_status()
        for chunk in r.iter_bytes():
            out += chunk
            if len(out) > MAX_TEACHER_BYTES:
                raise ValueError("recording too large")
    return bytes(out)


def _decode(data: bytes) -> np.ndarray:
    run = subprocess.run(["ffmpeg", "-v", "error", "-i", "pipe:0", "-t", str(MAX_TEACHER_SECONDS), "-ar",
                          str(ear.RATE), "-ac", "1", "-f", "f32le", "pipe:1"],
                         input=data, capture_output=True, timeout=60, check=True)
    return np.frombuffer(run.stdout, np.float32)


@router.get("/timings/{reciter_id}/{surah}/{verse}", response_model=list[TimeOut])
def timings(reciter_id: str = Path(max_length=60), surah: int = Path(ge=1, le=114), verse: int = Path(ge=1),
            low_data: bool = False, principal: Principal = Depends(current_principal)):
    """Start and end of each word in the reciter's recording of a verse. Only these times are kept."""
    reciter = next((r for r in _reciters() if r.id == reciter_id), None)
    if reciter is None or reciter.riwaya != Riwaya.HAFS or reciter.mode != "ayah":
        raise not_found("reciter")
    if not check.valid_range(surah, verse, verse):
        raise DomainError(422, "bad_reference", "This verse does not exist")
    template = reciter.low_data_url if low_data and reciter.low_data_url else reciter.url
    url = template.replace("{sss}", f"{surah:03d}").replace("{aaa}", f"{verse:03d}")
    key = f"nafar:recite:times:v1:{url}"
    try:
        kept = ratelimit._client().get(key)
    except redis.RedisError:
        kept = None
    if kept:
        return json.loads(kept)
    ratelimit.hit("recite-times", str(principal.id), 300, 3600)
    if not _turns.acquire(timeout=15):
        raise DomainError(503, "recite_busy", "Too many recitations at once, try again")
    try:
        out = check.teacher_times(_decode(_fetch(url)), surah, verse)
    except ear.EarUnavailable as e:
        raise _offline() from e
    except (httpx.HTTPError, subprocess.SubprocessError, ValueError) as e:
        log.warning("word times failed for %s: %s", url, type(e).__name__)
        raise DomainError(503, "timings_unavailable", "The words of this verse cannot be located now") from e
    finally:
        _turns.release()
    rows = [{"word": w, "start": round(a, 2), "end": round(b, 2)} for w, a, b in out]
    if rows:
        try:
            ratelimit._client().set(key, json.dumps(rows), ex=90 * 86400)
        except redis.RedisError:
            pass
    return rows
