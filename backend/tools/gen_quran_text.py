"""Regenerate app/data/quran_text_hafs.json.gz from the quran-json npm package (CC BY-SA 4.0).

NAFAR never writes or generates Quranic text: this file is a copy of published, verified data.
  - Arabic: Uthmani text (Hafs 'an 'Asim), from The Noble Qur'an Encyclopedia (quranenc.com);
  - French: translation of the meanings by Muhammad Hamidullah (via tanzil.net);
  - English: Saheeh International (via tanzil.net).
There is no Warsh text here: under a Warsh recitation the app shows the reference only, never Hafs text.

    npm pack quran-json@3.1.2 && mkdir qj && tar xzf quran-json-3.1.2.tgz -C qj
    python -I tools/gen_quran_text.py qj/package/dist app/data/quran_text_hafs.json.gz

Checks: 114 surahs, 6236 verses, each surah's verse count equal to app/data/quran_surahs.json
(quran-meta, Hafs), every verse with its Arabic text and both translations.
"""

import gzip
import json
import sys
from pathlib import Path

VERSION = "3.1.2"
LANGS = ("fr", "en")


def _load(dist: Path, name: str) -> list:
    with open(dist / name, encoding="utf-8") as f:
        return json.load(f)


def main(dist_dir: str, out: str) -> None:
    dist = Path(dist_dir)
    arabic = _load(dist, "quran.json")
    trans = {lang: _load(dist, f"quran_{lang}.json") for lang in LANGS}
    meta = json.loads((Path(__file__).resolve().parents[1] / "app/data/quran_surahs.json").read_text("utf-8"))
    hafs_counts = [row[3] for row in meta["surahs"]]

    assert len(arabic) == 114, "expected 114 surahs"
    surahs = []
    for i, s in enumerate(arabic):
        n = i + 1
        assert s["id"] == n
        verses = s["verses"]
        assert len(verses) == hafs_counts[i], f"surah {n}: {len(verses)} verses, quran-meta says {hafs_counts[i]}"
        rows = []
        for j, v in enumerate(verses):
            assert v["id"] == j + 1 and v["text"].strip()
            row = [v["text"].strip()]
            for lang in LANGS:
                tv = trans[lang][i]["verses"][j]
                assert tv["id"] == j + 1 and tv["translation"].strip(), f"{lang} {n}:{j + 1} missing"
                row.append(tv["translation"].strip())
            rows.append(row)
        surahs.append(rows)
    assert sum(len(r) for r in surahs) == 6236

    doc = {
        "source": (f"quran-json {VERSION} (CC BY-SA 4.0, github.com/risan/quran-json). Arabic Uthmani (Hafs) from "
                   "quranenc.com; fr: Muhammad Hamidullah; en: Saheeh International (both via tanzil.net). "
                   "Regenerate with backend/tools/gen_quran_text.py; never edit by hand."),
        "langs": list(LANGS),
        "surahs": surahs,  # surahs[s-1][a-1] = [arabic, fr, en]
    }
    with gzip.open(out, "wt", encoding="utf-8", compresslevel=9) as f:
        json.dump(doc, f, ensure_ascii=False, separators=(",", ":"))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
