"""Words typed in the search box, made comparable with what people wrote.

"Prière", "PRIERE" and "priere" are the same word; "Al-Badri" and "Al Badri" are the same name;
"prier" finds "prière". No dictionary, no external service: accents are removed, punctuation becomes
a space, small common words are dropped and long words are shortened to their start, then each word
is looked for at the beginning of a word of the text.
"""

import re
import unicodedata

from sqlalchemy import func
from sqlalchemy.sql.elements import ColumnElement

# French, English and Wolof words that say nothing about what is searched
STOPWORDS = frozenset("""
a au aux avec ce ces cet cette comment dans de des du en et je la le les leur lui ma mais me mes mon ne ni
nos notre on ou par pas pour qu que quel quelle quels quoi sa se ses si son sur ta te tes ton tu un une vos
votre vous y d l j c n s t qu est sont faire fait video videos
the of and to in for on with how what is are an
ci ak la nga naka nan bu yu mu ma
""".split())

ACCENTED = "àáâãäåāçèéêëēìíîïīñòóôõöōùúûüūýÿÀÁÂÃÄÅĀÇÈÉÊËĒÌÍÎÏĪÑÒÓÔÕÖŌÙÚÛÜŪÝŸ"
PUNCT = "-'’.,;:!?()[]\"«»_/"


def normalize(text: str) -> str:
    """Lower case, no accents, letters and digits separated by single spaces."""
    t = unicodedata.normalize("NFKD", text or "")
    t = "".join(ch for ch in t if not unicodedata.combining(ch)).lower()
    t = t.replace("œ", "oe").replace("æ", "ae")
    return " ".join(re.findall(r"[0-9a-z\u0600-\u06ff]+", t))


def _stem(word: str) -> str:
    """Keep the start of a long word, so that "prier", "prière" and "prières" meet."""
    if word.isdigit() or len(word) <= 4:
        return word
    return word[: max(4, len(word) - 2)]


def terms(query: str) -> list[str]:
    """The words to look for, in the order typed, each once."""
    out: list[str] = []
    for w in normalize(query).split():
        if w in STOPWORDS:
            continue
        s = _stem(w)
        if s not in out:
            out.append(s)
    return out[:8]


def _sql_map() -> tuple[str, str]:
    plain = "".join(normalize(ch)[:1] for ch in ACCENTED)
    assert len(plain) == len(ACCENTED)
    return ACCENTED + PUNCT, plain + " " * len(PUNCT)


_FROM_SQL, _TO_SQL = _sql_map()


def sql_text(*cols) -> ColumnElement:
    """The same normalisation in the database (columns joined by spaces)."""
    joined = func.concat_ws(" ", *cols)
    return func.translate(func.lower(joined), _FROM_SQL, _TO_SQL)


def sql_has(text_expr: ColumnElement, term: str) -> ColumnElement:
    """`term` starts a word of the text. Terms are letters and digits only (see `normalize`)."""
    return text_expr.op("~")(r"(^|[^0-9a-z])" + re.escape(term))


def has(text: str, term: str) -> bool:
    return re.search(r"(^|[^0-9a-z])" + re.escape(term), text) is not None


def needed(n_terms: int) -> int:
    """How many of the words a result must contain: half of them, at least one."""
    return max(1, (n_terms + 1) // 2)
