"""Regenerate app/data/quran_surahs.json from the quran-meta npm package (MIT licence).

Only metadata is taken (Arabic surah names, transliterated names, verse counts per riwaya, and
where each of the 604 pages and 30 juz of the Madani mushaf (Hafs, King Fahd Complex) begins): no Quranic text. The package's JavaScript is never executed, its data arrays are read as text.

    npm pack quran-meta@7.1.0 && mkdir qm && tar xzf quran-meta-7.1.0.tgz -C qm
    python -I tools/gen_quran_meta.py qm/package/dist > app/data/quran_surahs.json

Checks: 114 surahs, 6236 verses in Hafs (Kufan counting), 6214 in Warsh (Madani counting), 604 pages.
"""

import glob
import json
import re
import sys

VERSION = "7.1.0"


def _array_after(text: str, marker: str) -> list:
    text = text[text.index(marker) + len(marker):]
    text = text[text.index("["):]
    depth = 0
    for i, c in enumerate(text):
        depth += c == "["
        depth -= c == "]"
        if depth == 0:
            break
    body = re.sub(r"/\*.*?\*/", "", text[: i + 1], flags=re.S)
    return json.loads(re.sub(r",\s*([\]}])", r"\1", body))


def _read(dist: str, pattern: str) -> str:
    (path,) = glob.glob(f"{dist}/{pattern}")
    with open(path, encoding="utf-8") as f:
        return f.read()


def main(dist: str) -> None:
    hafs = _array_after(_read(dist, "HafsLists-*.js"), "SurahList:")
    warsh = _array_after(_read(dist, "WarshLists-*.js"), "SurahList:")
    en = _array_after(_read(dist, "surah.en-*.js"), "const surahNamesEn = ")
    ar = _array_after(_read(dist, "surah.ar-*.js"), "const surahNamesAr = ")
    rows = [[n, ar[n][0], en[n][0], hafs[n][1], warsh[n][1]] for n in range(1, 115)]
    assert sum(r[3] for r in rows) == 6236 and sum(r[4] for r in rows) == 6214, "unexpected verse totals"
    # PageList / JuzList: the global number (1..6236) of the first verse of each page / juz, a 0 in
    # front and the end sentinel 6237 behind. Stored as [surah, verse] pairs.
    lists = _read(dist, "HafsLists-*.js")
    starts = [sum(r[3] for r in rows[:i]) + 1 for i in range(114)]

    def refs(marker: str) -> list[list[int]]:
        out = []
        for g in _array_after(lists, marker)[1:-1]:
            s = max(i for i in range(114) if starts[i] <= g)
            out.append([s + 1, g - starts[s] + 1])
        return out

    hafs_pages, hafs_juz = refs("PageList:"), refs("JuzList:")
    assert len(hafs_pages) == 604 and hafs_pages[:2] == [[1, 1], [2, 1]], "unexpected pages"
    assert len(hafs_juz) == 30 and hafs_juz[1] == [2, 142] and hafs_juz[29] == [78, 1], "unexpected juz"
    doc = {"source": f"quran-meta {VERSION} (MIT, github.com/quran-center/quran-meta): surah names, "
                     "per-riwaya verse counts and the first verse of each Madani mushaf page and juz (Hafs). "
                     "Regenerate with backend/tools/gen_quran_meta.py; never edit by hand.",
           "surahs": rows, "hafs_pages": hafs_pages, "hafs_juz": hafs_juz}
    print(json.dumps(doc, ensure_ascii=False, indent=0))


if __name__ == "__main__":
    main(sys.argv[1])
