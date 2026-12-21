"""Verified Quranic text (Hafs, Uthmani) with translations of the meanings, read from
app/data/quran_text_hafs.json.gz (Arabic, fr, en) and app/data/quran_text_wo.json.gz (Wolof, for
the verses whose alignment could be checked). Never generated: see tools/gen_quran_text.py and
tools/gen_quran_wolof.py for the sources. There is no Warsh text yet, so nothing is shown under a
Warsh recitation but its reference."""

import gzip
import json
from functools import lru_cache
from importlib import resources


@lru_cache
def _data() -> dict:
    raw = resources.files("app.data").joinpath("quran_text_hafs.json.gz").read_bytes()
    return json.loads(gzip.decompress(raw).decode("utf-8"))


@lru_cache
def _wolof() -> dict[str, str]:
    raw = resources.files("app.data").joinpath("quran_text_wo.json.gz").read_bytes()
    return json.loads(gzip.decompress(raw).decode("utf-8"))["verses"]


@lru_cache
def _translit() -> dict:
    raw = resources.files("app.data").joinpath("quran_translit.json.gz").read_bytes()
    return json.loads(gzip.decompress(raw).decode("utf-8"))


def transliteration(surah: int, number: int) -> str:
    """The verse in Latin letters (Tanzil transliteration), to read along. Never generated."""
    return _translit()["surahs"][surah - 1][number - 1]


def translation_lang(lang: str) -> str | None:
    """Arabic readers get no translation; other unknown languages get French."""
    if lang == "ar":
        return None
    return lang if lang in langs() else "fr"


def _meaning(surah: int, number: int, lang: str) -> str | None:
    if lang == "wo":
        return _wolof().get(f"{surah}:{number}")  # None where the alignment could not be checked
    return _data()["surahs"][surah - 1][number - 1][1 + _data()["langs"].index(lang)] or None


def verses(surah: int, first: int, last: int, lang: str) -> list[tuple[int, str, str | None]]:
    rows = _data()["surahs"][surah - 1]
    tl = translation_lang(lang)
    return [(n, rows[n - 1][0], _meaning(surah, n, tl) if tl else None) for n in range(first, last + 1)]


def langs() -> list[str]:
    """The languages with a verified translation of the meanings."""
    return [*_data()["langs"], "wo"]


def verse(surah: int, number: int) -> tuple[str, dict[str, str]]:
    """The Arabic text of one verse and every verified translation of its meaning."""
    text = _data()["surahs"][surah - 1][number - 1][0]
    meanings = {lang: _meaning(surah, number, lang) for lang in langs()}
    return text, {k: v for k, v in meanings.items() if v}
