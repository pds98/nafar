"""Regenerate app/data/quran_translit.json.gz: a reading of each verse in Latin letters (Hafs).

Source: the English transliteration of tanzil.net (tanzil.net/trans/en.transliteration), as shipped
in the quran-json npm package (CC BY-SA 4.0). Never generated: the only change is Tanzil's "AA"
(their spelling of the letter ʿayn) written as "ʿ", so that it reads like the rest of the app.

    npm pack quran-json@3.1.2 && mkdir qj && tar xzf quran-json-3.1.2.tgz -C qj
    python -I tools/gen_quran_translit.py qj/package/dist/quran_transliteration.json app/data/quran_translit.json.gz

Checks: 114 surahs, each with the verse count of app/data/quran_surahs.json (Hafs).
"""

import gzip
import json
import sys
from pathlib import Path

SOURCE = "Tanzil.net (en.transliteration), via the quran-json 3.1.2 npm package (CC BY-SA 4.0)"


def main(src: str, out: str) -> None:
    data = json.loads(Path(src).read_text("utf-8"))
    meta = json.loads((Path(__file__).resolve().parents[1] / "app/data/quran_surahs.json").read_text("utf-8"))
    counts = [row[3] for row in meta["surahs"]]
    assert len(data) == 114, "expected 114 surahs"
    surahs = []
    for i, s in enumerate(data):
        verses = [v["transliteration"].strip().replace("AA", "ʿ") for v in s["verses"]]
        assert len(verses) == counts[i], f"surah {i + 1}: {len(verses)} verses, expected {counts[i]}"
        assert all(verses), f"surah {i + 1}: empty transliteration"
        surahs.append(verses)
    with gzip.open(out, "wt", encoding="utf-8", compresslevel=9) as f:
        json.dump({"source": SOURCE, "surahs": surahs}, f, ensure_ascii=False, separators=(",", ":"))
    print(f"{sum(map(len, surahs))} verses", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
