"""Verified Quranic text under recitations (read only, public).

Hafs only: under a Warsh recitation the client shows the reference, never Hafs text."""

from fastapi import APIRouter, Query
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
