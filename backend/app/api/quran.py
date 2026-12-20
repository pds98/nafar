"""Verified Quranic text under recitations (read only, public).

Hafs only: under a Warsh recitation the client shows the reference, never Hafs text."""

import json
from functools import lru_cache
from importlib import resources

from fastapi import APIRouter, Query, Response
from pydantic import BaseModel

from app.errors import DomainError
from app.models import Riwaya
from app.services import academy as meta
from app.services import quran_text

router = APIRouter(prefix="/quran", tags=["quran"])

MAX_VERSES = 300


class VerseOut(BaseModel):
    number: int
    text: str
    translation: str | None


class VersesOut(BaseModel):
    surah: int
    name_ar: str
    name_translit: str
    riwaya: Riwaya
    available: bool  # False for Warsh: no verified text yet
    translation_lang: str | None
    source: str
    verses: list[VerseOut]


SOURCE = ("Texte uthmani (Hafs) : Complexe du Roi Fahd via quranenc.com. Traductions du sens : "
          "M. Hamidullah (fr), Saheeh International (en).")


@router.get("/verses", response_model=VersesOut)
def get_verses(surah: int = Query(ge=1, le=114), first: int = Query(1, ge=1), last: int | None = Query(None, ge=1),
               riwaya: Riwaya = Riwaya.HAFS, lang: str = Query("fr", max_length=5)):
    s = meta.surahs()[surah - 1]
    count = s.ayahs[riwaya]
    last = last or first
    if first > last or last > count:
        raise DomainError(422, "bad_reference", "These verses do not exist in this riwaya")
    if last - first + 1 > MAX_VERSES:
        raise DomainError(422, "too_many_verses", f"At most {MAX_VERSES} verses at once")
    base = VersesOut(surah=surah, name_ar=s.name_ar, name_translit=s.name_translit, riwaya=riwaya,
                     available=riwaya == Riwaya.HAFS, translation_lang=quran_text.translation_lang(lang),
                     source=SOURCE, verses=[])
    if riwaya != Riwaya.HAFS:
        return base
    base.verses = [VerseOut(number=n, text=t, translation=tr) for n, t, tr in quran_text.verses(surah, first, last, lang)]
    return base


# ------------------------------------------------------------------ recitations
class ReciterOut(BaseModel):
    """A human reciter whose recordings are distributed freely online. The app plays the files from
    their source; NAFAR keeps no copy. `mode`: "ayah" (one file per verse, follows the text verse by
    verse) or "surah" (one file per surah). Templates: {sss} surah, {aaa} verse, both on 3 digits."""

    id: str
    name: str
    name_ar: str
    riwaya: Riwaya
    style: str  # murattal | mujawwad | muallim (repeat-after-me, for learners)
    mode: str
    url: str
    low_data_url: str | None  # smaller files for weak networks
    source: str


@lru_cache
def _reciters() -> list[ReciterOut]:
    raw = json.loads(resources.files("app.data").joinpath("reciters.json").read_text("utf-8"))
    return [ReciterOut(**{k: v for k, v in r.items() if k in ReciterOut.model_fields}) for r in raw["reciters"]]


@router.get("/reciters", response_model=list[ReciterOut])
def reciters(response: Response, riwaya: Riwaya | None = None):
    """Hafs and Warsh are never mixed: a Warsh reciter is only offered with the Warsh reading."""
    response.headers["Cache-Control"] = "public, max-age=86400"
    return [r for r in _reciters() if riwaya is None or r.riwaya == riwaya]
