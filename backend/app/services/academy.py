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
def surahs() -> tuple[SurahMeta, ...]:
    raw = json.loads(resources.files("app.data").joinpath("quran_surahs.json").read_text(encoding="utf-8"))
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
