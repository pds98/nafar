"""Nafar Academy helpers: verified surah metadata and the spaced review schedule."""

import json
from dataclasses import dataclass
from datetime import datetime, timedelta
from functools import lru_cache
from importlib import resources

from app.models import Riwaya


@dataclass(frozen=True)
class SurahMeta:
    number: int
    name_ar: str
    name_translit: str
    ayahs: dict[Riwaya, int]


@lru_cache
def _raw() -> dict:
    return json.loads(resources.files("app.data").joinpath("quran_surahs.json").read_text(encoding="utf-8"))


@lru_cache
def hafs_pages() -> tuple[tuple[int, int], ...]:
    """The first verse (surah, verse) of each of the 604 pages of the Madani mushaf (Hafs)."""
    return tuple((s, v) for s, v in _raw()["hafs_pages"])


@lru_cache
def hafs_juz() -> tuple[tuple[int, int], ...]:
    """The first verse (surah, verse) of each of the 30 juz (Hafs)."""
    return tuple((s, v) for s, v in _raw()["hafs_juz"])


def juz_of(ref: tuple[int, int]) -> int:
    return max(i + 1 for i, start in enumerate(hafs_juz()) if start <= ref)


def page_verses(page: int) -> list[tuple[int, int]]:
    """Every (surah, verse) printed on one page of the Madani mushaf, in reading order."""
    pages = hafs_pages()
    s, v = pages[page - 1]
    end = pages[page] if page < len(pages) else (115, 1)
    out = []
    while (s, v) < end:
        out.append((s, v))
        v += 1
        if v > surahs()[s - 1].ayahs[Riwaya.HAFS]:
            s, v = s + 1, 1
    return out


@lru_cache
def surahs() -> tuple[SurahMeta, ...]:
    raw = _raw()
    return tuple(SurahMeta(n, ar, tr, {Riwaya.HAFS: hafs, Riwaya.WARSH: warsh})
                 for n, ar, tr, hafs, warsh in raw["surahs"])


def ayah_count(surah: int, riwaya: Riwaya) -> int:
    return surahs()[surah - 1].ayahs[riwaya]


def check_step(surah: int, ayah_from: int, ayah_to: int, riwaya: Riwaya) -> str | None:
    """None when the reference exists in this riwaya's counting, otherwise the reason."""
    if not 1 <= surah <= 114:
        return "surah must be between 1 and 114"
    last = ayah_count(surah, riwaya)
    if not 1 <= ayah_from <= ayah_to <= last:
        return f"surah {surah} has {last} verses in {riwaya.value}"
    return None


# Days until the next review of a validated step, by review level. A good review moves one level
# up, a hard one goes back to the first level. No score, no comparison between learners.
REVIEW_DAYS = (1, 3, 7, 14, 30, 60)
REVIEW_EARLY = timedelta(hours=12)  # a review counts if done up to 12 h before it is due


def next_review(level: int, now: datetime) -> datetime:
    return now + timedelta(days=REVIEW_DAYS[min(level, len(REVIEW_DAYS) - 1)])
