"""Regenerate app/data/quran_text_wo.json.gz: the Wolof translation of the meanings, verse by verse.

Source: the Wolof translation by Sëriñ Seexunaa Lóo Ngaabu (written by Allaaji Mamadu Ngeer and
Góorgi Jaw, updated by Sëriñ Muntaqaa Mbàkke), as published in the Hugging Face dataset
cibfaye/wolof-french-alxuraan (Apache-2.0). Never generated, never machine-translated.

The dataset's numbering slips in places (verses repeated, missing or shifted), so a Wolof verse is
kept only when two signals agree: its own label is unique, and the French printed beside it in the
dataset matches our verified French (Hamidullah) for that same verse. In places the dataset's Wolof
column itself slips against its French (the end of one verse printed as the next one), so two more
checks drop a verse: a Wolof text far shorter or longer than its French, and a Wolof verse that only
finishes the sentence of the one before (both are dropped then). Every other verse has no Wolof
here, and the app says so instead of showing a doubtful one.

    pip install pyarrow   # only for this tool
    curl -LO https://huggingface.co/datasets/cibfaye/wolof-french-alxuraan/resolve/main/data/train-00000-of-00001.parquet
    python -I tools/gen_quran_wolof.py train-00000-of-00001.parquet app/data/quran_text_wo.json.gz
"""

import collections
import difflib
import gzip
import json
import re
import sys
import unicodedata
from pathlib import Path

import pyarrow.parquet as pq

DATASET = "huggingface.co/datasets/cibfaye/wolof-french-alxuraan"
MIN_FRENCH_MATCH = 0.85
# Wolof length / French length outside this range (on texts long enough to judge) = a slipped verse.
MIN_LENGTH_RATIO, MAX_LENGTH_RATIO, MIN_JUDGED = 0.35, 2.2, 30
HAFS = Path(__file__).resolve().parent.parent / "app" / "data" / "quran_text_hafs.json.gz"


def _norm(s: str | None) -> str:
    s = unicodedata.normalize("NFKD", s or "").lower().replace("´", "'").replace("’", "'")
    s = "".join(c for c in s if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", s).strip()


def main(parquet: str, out: str) -> None:
    hafs = json.loads(gzip.decompress(HAFS.read_bytes()))
    col = 1 + hafs["langs"].index("fr")
    ours = {(s + 1, v + 1): _norm(row[col]) for s, rows in enumerate(hafs["surahs"]) for v, row in enumerate(rows)}
    rows = pq.read_table(parquet).to_pylist()
    labels = collections.Counter((int(r["sourate"]), int(r["verset"])) for r in rows
                                 if r["sourate"] is not None and r["verset"] is not None)
    verses: dict[str, str] = {}
    for r in rows:
        if r["sourate"] is None or r["verset"] is None:
            continue
        key = (int(r["sourate"]), int(r["verset"]))
        wo = (r["translation"]["wo"] or "").strip()
        if labels[key] != 1 or key not in ours or not wo:
            continue
        match = difflib.SequenceMatcher(None, ours[key], _norm(r["translation"]["fr"]), autojunk=False).ratio()
        if match >= MIN_FRENCH_MATCH:
            verses[f"{key[0]}:{key[1]}"] = re.sub(r"\s+([,.;:!?])", r"\1", re.sub(r"\s+", " ", wo))
    # A Wolof verse that starts in lower case after one that stops mid-sentence, where the French
    # starts a new sentence: the dataset cut a verse in two. Neither half can be trusted.
    for key in list(verses):
        s, v = map(int, key.split(":"))
        prev, wo = verses.get(f"{s}:{v - 1}"), verses[key]
        fr = hafs["surahs"][s - 1][v - 1][col]
        if prev and wo[:1].islower() and prev[-1:] not in ".!?»”\")" and fr[:1].isupper():
            verses.pop(key, None)
            verses.pop(f"{s}:{v - 1}", None)
    for key in list(verses):
        s, v = map(int, key.split(":"))
        fr, wo = hafs["surahs"][s - 1][v - 1][col], verses[key]
        ratio = len(wo) / max(len(fr), 1)
        if (ratio < MIN_LENGTH_RATIO and len(fr) >= MIN_JUDGED) or (ratio > MAX_LENGTH_RATIO and len(wo) >= MIN_JUDGED):
            del verses[key]
    assert len(verses) > 6000, f"only {len(verses)} verses kept: has the dataset changed?"
    doc = {
        "source": ("Wolof: Sëriñ Seexunaa Lóo Ngaabu (written by Allaaji Mamadu Ngeer and Góorgi Jaw, updated by "
                   f"Sëriñ Muntaqaa Mbàkke), from {DATASET} (Apache-2.0). Kept only where the dataset's French "
                   "matches the verified French verse and the Wolof fits its verse. Regenerate with backend/tools/gen_quran_wolof.py."),
        "verses": verses,  # "surah:verse" -> Wolof translation of the meaning
    }
    with gzip.open(out, "wt", encoding="utf-8", compresslevel=9) as f:
        json.dump(doc, f, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    print(f"{len(verses)} of {len(ours)} verses", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
