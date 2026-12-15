"""Verified Quranic text (Hafs, Uthmani) with translations of the meanings, read from
app/data/quran_text_hafs.json.gz. Never generated: see tools/gen_quran_text.py for the sources.
There is no Warsh text yet, so nothing is shown under a Warsh recitation but its reference."""

import gzip
import json
from functools import lru_cache
from importlib import resources


@lru_cache
def _data() -> dict:
    raw = resources.files("app.data").joinpath("quran_text_hafs.json.gz").read_bytes()
    return json.loads(gzip.decompress(raw).decode("utf-8"))


def translation_lang(lang: str) -> str | None:
    """Arabic readers get no translation; Wolof falls back to French until a verified one exists."""
    if lang == "ar":
        return None
    return lang if lang in _data()["langs"] else "fr"


def verses(surah: int, first: int, last: int, lang: str) -> list[tuple[int, str, str | None]]:
    rows = _data()["surahs"][surah - 1]
    tl = translation_lang(lang)
    col = None if tl is None else 1 + _data()["langs"].index(tl)
    return [(n, rows[n - 1][0], rows[n - 1][col] if col else None) for n in range(first, last + 1)]
