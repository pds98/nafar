"""Verified Quranic text under recitations (read only, public).

Hafs only: under a Warsh recitation the client shows the reference, never Hafs text."""

import json
from functools import lru_cache
from importlib import resources

from fastapi import APIRouter, Path, Query, Response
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
    transliteration: str  # the verse in Latin letters (Tanzil), to read along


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
          "M. Hamidullah (fr), Saheeh International (en), Sëriñ Seexunaa Lóo Ngaabu (wo). "
          "Lecture en lettres latines : Tanzil.net.")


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
    base.verses = [VerseOut(number=n, text=t, translation=tr, transliteration=quran_text.transliteration(surah, n))
                   for n, t, tr in quran_text.verses(surah, first, last, lang)]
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


# ------------------------------------------------------------------ the mushaf, page by page
PAGES = 604


class PageVerseOut(BaseModel):
    surah: int
    number: int
    text: str
    translations: dict[str, str]  # lang -> verified translation of the meaning
    transliteration: str  # the verse in Latin letters (Tanzil)


class PageSurahOut(BaseModel):
    """A surah that has verses on the page; `starts` when its first verse is there (title + basmala)."""

    number: int
    name_ar: str
    name_translit: str
    ayahs: int
    starts: bool
    basmala: str | None  # said before verse 1 (not a verse here); none for Al-Fatiha and At-Tawba


class PageOut(BaseModel):
    page: int
    pages: int
    juz: int
    surahs: list[PageSurahOut]
    verses: list[PageVerseOut]
    source: str


class PageIndexOut(BaseModel):
    """Where each page begins, so that the app finds the page of any verse."""

    pages: int
    starts: list[tuple[int, int]]
    langs: list[str]


@router.get("/pages", response_model=PageIndexOut)
def page_index(response: Response):
    """The 604 pages of the Madani mushaf (Hafs only: there is no verified Warsh text yet)."""
    response.headers["Cache-Control"] = "public, max-age=86400"
    return PageIndexOut(pages=PAGES, starts=list(meta.hafs_pages()), langs=quran_text.langs())


@router.get("/page/{page}", response_model=PageOut)
def page(response: Response, page: int = Path(ge=1, le=PAGES)):
    """One page of the mushaf: the verified Hafs text with every verified translation of its meaning."""
    response.headers["Cache-Control"] = "public, max-age=86400"
    refs = meta.page_verses(page)
    verses = []
    for s, v in refs:
        text, translations = quran_text.verse(s, v)
        verses.append(PageVerseOut(surah=s, number=v, text=text, translations=translations,
                                   transliteration=quran_text.transliteration(s, v)))
    seen: list[int] = []
    for s, _ in refs:
        if s not in seen:
            seen.append(s)
    all_surahs = meta.surahs()
    basmala = quran_text.verse(1, 1)[0]  # verse 1 of Al-Fatiha, from the same verified text
    out = [PageSurahOut(number=n, name_ar=all_surahs[n - 1].name_ar, name_translit=all_surahs[n - 1].name_translit,
                        ayahs=all_surahs[n - 1].ayahs[Riwaya.HAFS], starts=(n, 1) in refs,
                        basmala=basmala if (n, 1) in refs and n not in (1, 9) else None) for n in seen]
    return PageOut(page=page, pages=PAGES, juz=meta.juz_of(refs[0]), surahs=out, verses=verses, source=SOURCE)


class MeaningVoiceOut(BaseModel):
    """A human voice reading a translation of the meanings, verse by verse (never a synthetic voice).
    `url`: {sss} surah, {aaa} verse, both on 3 digits."""

    lang: str
    name: str
    translation: str
    url: str
    source: str


@lru_cache
def _voices() -> list[MeaningVoiceOut]:
    raw = json.loads(resources.files("app.data").joinpath("reciters.json").read_text("utf-8"))
    return [MeaningVoiceOut(**v) for v in raw.get("meaning_voices", [])]


@router.get("/meaning-voices", response_model=list[MeaningVoiceOut])
def meaning_voices(response: Response):
    response.headers["Cache-Control"] = "public, max-age=86400"
    return _voices()
