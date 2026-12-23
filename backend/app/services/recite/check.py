"""Follows a recitation in its passage and says, word by word, what to correct ("Tiens-moi ma leçon").

ear.py writes the sounds that were said. Here they are found in the passage near the last word recited
(people stop, start again a few words back, or skip), then imam.py compares them with the sounds expected.
The expected text is always the verified one: nothing is generated."""

import re
from dataclasses import dataclass, field
from functools import lru_cache

import numpy as np
from quran_transcript import Aya

from app.models import Riwaya
from app.services import academy as meta
from app.services import quran_text
from app.services.recite import ear, imam

BACK, AHEAD = 90, 420  # sounds looked at before and after the last word recited
MIN_SOUNDS = 4  # shorter than that is a breath, a cough or a click
FAR = 0.5  # more than half of the sounds differ: something else was said
SURE_FINE = 0.3  # below that confidence a remark on length or nasal sound is left out
# A mistake is shown only when the sound fits what was heard much better than the right reading (difference
# of log-probabilities). Set on 273 learners' and 66 teachers' recitations: teachers 0 false mistakes in 255
# words, and 94 % of the letters and all the vowels changed on purpose are still found.
SURE_CLEAR = 12.0
ISTIADHA = "أَعُوذُ بِٱللَّهِ مِنَ ٱلشَّيْطَـٰنِ ٱلرَّجِيمِ"


@dataclass(frozen=True)
class Word:
    verse: int
    word: int  # position in the app's own text of the verse, from 0
    spelling: str  # the phonetizer's spelling


@dataclass
class Note:
    kind: str  # missing | letter | vowel | dropped | added | short | long | uneven | nasal | bounce | double | clear_n
    expected: str = ""
    heard: str = ""


@dataclass
class Verdict:
    verse: int
    word: int
    status: str  # ok | mistake (another sound, a word left out) | refine (length, nasal sound...)
    notes: list[Note] = field(default_factory=list)


@dataclass
class Result:
    recognised: bool
    cursor: int  # the next word expected, as a position in the passage
    words: list[Verdict]


def _letters(word: str) -> int:
    return len(re.findall(r"[\u0621-\u063A\u0641-\u064A\u0671]", word)) or 1


def _app_positions(spelled: list[str], shown: list[str]) -> list[int]:
    """Where each of the phonetizer's words is in the app's text. The two editions cut a word differently
    in six verses: there, words are matched by how far they are in the verse."""
    if len(spelled) == len(shown):
        return list(range(len(shown)))
    ends = np.cumsum([_letters(w) for w in shown]) / sum(_letters(w) for w in shown)
    out, seen, total = [], 0, sum(_letters(w) for w in spelled)
    for w in spelled:
        out.append(min(int(np.searchsorted(ends, (seen + _letters(w) / 2) / total)), len(shown) - 1))
        seen += _letters(w)
    return out


@lru_cache(maxsize=512)
def _verse(surah: int, verse: int) -> tuple[list[Word], str, list[tuple[int, int]]]:
    spelled = Aya(surah, verse).get().uthmani.split()
    shown = quran_text.verses(surah, verse, verse, "ar")[0][1].split()
    ref = imam.expected(spelled)
    words = [Word(verse, p, w) for p, w in zip(_app_positions(spelled, shown), spelled)]
    return words, ref.phonemes, ref.spans


@dataclass(frozen=True)
class Passage:
    surah: int
    words: list[Word]
    script: str
    spans: list[tuple[int, int]]


@lru_cache(maxsize=128)
def passage(surah: int, first: int, last: int) -> Passage:
    words, script, spans = [], "", []
    for v in range(first, last + 1):
        w, ph, sp = _verse(surah, v)
        spans += [(a + len(script), b + len(script)) for a, b in sp]
        words += w
        script += ph
    return Passage(surah, words, script, spans)


@lru_cache
def _openings() -> tuple[str, str]:
    return imam.expected(ISTIADHA.split()).phonemes, imam.expected(Aya(1, 1).get().uthmani.split()).phonemes


def _prefix(opening: str, script: str) -> int:
    """How many sounds at the start of [script] are the opening formula (0: it was not said)."""
    prev = list(range(len(script) + 1))
    for i, c in enumerate(opening, 1):
        row = [i]
        for j, h in enumerate(script, 1):
            row.append(min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (c != h)))
        prev = row
    best = min(range(len(prev)), key=lambda j: prev[j])
    return best if prev[best] <= 0.35 * len(opening) else 0


def _find(script: str, ref: str, at: int) -> tuple[int, int, float]:
    """Where [script] is in [ref]: (start, end, differences). Any place may match, but starting far from
    [at] costs a little, so that a phrase said twice in a surah is taken where the reciter is."""
    lo, hi = max(0, at - BACK), min(len(ref), at + AHEAD)
    window = ref[lo:hi]
    n = len(window)
    cost = [abs(lo + j - at) * (0.03 if lo + j < at else 0.06) for j in range(n + 1)]
    start = list(range(n + 1))
    for i, h in enumerate(script, 1):
        row, from_ = [cost[0] + 1], [start[0]]
        for j in range(1, n + 1):
            best, s = cost[j - 1] + (window[j - 1] != h), start[j - 1]
            if cost[j] + 1 < best:
                best, s = cost[j] + 1, start[j]
            if row[j - 1] + 1 < best:
                best, s = row[j - 1] + 1, from_[j - 1]
            row.append(best)
            from_.append(s)
        cost, start = row, from_
    end = max(range(n + 1), key=lambda j: (-round(cost[j], 6), j))
    return lo + start[end], lo + end, cost[end]


_MARKS = re.compile("[^\u0621-\u063A\u0641-\u064A]")


def _shown(sounds: str) -> str:
    """Sounds as letters people know: length and nasal marks removed, repeats collapsed."""
    letters = _MARKS.sub("", imam.strip_len(sounds)).replace("ٲ", "ا")
    return letters if len(letters) <= 6 else ""


def _note(n: dict) -> Note | None:
    rule = n["rule"]
    if rule == "word":
        return Note("missing")
    if rule == "vowel":
        return Note("vowel", imam.strip_len(n["expected"]), imam.strip_len(n["heard"]))
    if rule in ("letter", "dropped", "added"):
        exp, got = _shown(n["expected"]), _shown(n["heard"])
        if not exp and not got:
            return Note("vowel")
        return Note("letter" if exp and got else "dropped" if exp else "added", exp, got)
    if rule == "madd_added":
        return Note("long")
    if rule.endswith(":uneven"):
        return Note("uneven")
    if rule in imam.MADD:
        allowed = n["expected"] if isinstance(n["expected"], list) else [n["expected"]]
        return Note("short" if n["heard"] < min(allowed) else "long", str(min(allowed)), str(n["heard"]))
    if rule in ("ghunnah", "idgham_ghunnah"):
        return Note("nasal")
    if rule in ("ikhfa", "iqlab", "idgham"):
        return Note("nasal" if n["heard"] else "clear_n")
    if rule == "shadda":
        return Note("double")
    if rule == "qalqalah":
        return Note("bounce")
    return None


def _delivered(words: list[Word], script: str) -> imam.Ref:
    """The words as they were recited, pauses included. imam.recited finds the pauses inside a verse, when
    they explain clearly more of the sound; at the end of a verse a pause is the rule, so it is taken as
    soon as it fits better ("as-samad", not "as-samadu")."""
    spelled = [w.spelling for w in words]
    cache: dict[tuple[int, int], imam.Ref] = {}

    def ref(a: int, b: int) -> imam.Ref:
        if (a, b) not in cache:
            cache[(a, b)] = imam.expected(spelled[a:b])
        return cache[(a, b)]

    def cost(parts: list[tuple[int, int]]) -> int:
        return imam.Levenshtein.distance("".join(ref(a, b).phonemes for a, b in parts), script)

    parts = [(0, len(words))]
    best = cost(parts)
    for k in range(1, len(words)):
        if words[k].verse != words[k - 1].verse:
            a, b = parts[-1]
            split = [*parts[:-1], (a, k), (k, b)]
            if (c := cost(split)) < best:
                best, parts = c, split
    if len(parts) == 1:
        return imam.recited(spelled, script)
    # each verse then has its own share of the sounds, in which the other pauses are looked for
    whole = imam._join([(ref(a, b), a) for a, b in parts])
    at = imam._boundaries(whole.phonemes, script)
    refs, done = [], 0
    for a, b in parts:
        size = len(ref(a, b).phonemes)
        inner = imam.recited(spelled[a:b], script[at[done]:at[done + size]])
        inner.index = [a + k for k in inner.index]
        refs.append(inner)
        done += size
    return _joined(refs)


def _joined(refs: list[imam.Ref]) -> imam.Ref:
    """imam._join for parts that may themselves hold several breaths."""
    out = imam._join([(r, 0) for r in refs])
    out.index = [k for r in refs for k in r.index]
    out.ends, words = [], 0
    for r in refs:
        out.ends += [words + e for e in r.ends]
        words += len(r.words)
    return out


def _margin(heard: ear.Heard, script: str, start: int, end: int, right: str) -> float:
    """How much better the sound fits what was heard, script[start:end], than the [right] sounds there."""
    if heard.frames is None:
        return float("inf")
    # the length of a vowel or of a nasal sound is another remark: any length is fine here
    ways = {right, *(re.sub(r"([اۥۦنمںوي])\1{2,}", lambda m, n=n: m[1] * n, right) for n in (1, 2, 3))}
    best = max(ear.likelihood(heard.frames, script[:start] + w + script[end:]) for w in ways)
    return ear.likelihood(heard.frames, script) - best


def _judge(words: list[Word], heard: ear.Heard) -> dict[int, tuple[str, list[Note]]]:
    ref = _delivered(words, heard.script)
    at = imam._boundaries(ref.phonemes, heard.script)
    out: dict[int, tuple[str, list[Note]]] = {}
    for k, w in enumerate(imam.listen(ref, heard.script, heard_probs=heard.probs, min_prob=SURE_FINE, min_prob_jali=0.0,
                                      heard_times=heard.times, langs=("en",))):
        remarks = w["notes"]
        clear = any(n["severity"] == "jali" for n in remarks)
        if clear:
            a, b = ref.spans[k]
            if _margin(heard, heard.whole, heard.offset + at[a], heard.offset + at[b], ref.phonemes[a:b]) < SURE_CLEAR:
                clear, remarks = False, [n for n in remarks if n["severity"] != "jali"]
        notes: list[Note] = []
        for n in remarks:
            made = _note(n)
            if made and made not in notes:
                notes.append(made)
        # a word said again after a stop is judged on its last reading
        out[w["index"]] = ("mistake" if clear else "refine" if notes else "ok", notes)
    return out


def _skipped(p: Passage, first: int, last: int, script: str) -> int:
    """The word really said at the end of the phrase, [last] or one of the two after it. Someone who skips
    a word and stops soon after leaves few sounds to tell it: the next word then looks like the skipped one
    badly said."""
    def differences(end: int) -> int:
        spelled = [w.spelling for w in [*p.words[first:last], p.words[end]]]
        return imam.Levenshtein.distance(imam.recited(spelled, script).phonemes, script)

    ends = [k for k in (last + 1, last + 2) if k < len(p.words)]
    best = min(ends, key=differences, default=last)
    return best if differences(best) + MIN_SOUNDS <= differences(last) else last


def follow(audio: np.ndarray, p: Passage, cursor: int, *, cut: bool = False, resumed: bool = False) -> Result:
    """One phrase of the recitation. [cut]: the phrase was cut for its length, not at a pause, so its last
    word comes again at the start of the next one, which is [resumed]."""
    return follow_heard(ear.hear(audio), p, cursor, cut=cut, resumed=resumed)


def follow_heard(heard: ear.Heard, p: Passage, cursor: int, *, cut: bool = False, resumed: bool = False) -> Result:
    cursor = max(0, min(cursor, len(p.words)))
    if len(heard.script) < MIN_SOUNDS:
        return Result(True, cursor, [])
    if cursor == 0:
        opening_said = False
        for k, opening in enumerate(_openings()):
            if k == 1 and p.surah == 1 and p.words[0].verse == 1:
                break  # the basmala is the first verse of Al-Fatiha: it is part of the lesson
            cut_at = _prefix(opening, heard.script)
            if cut_at:
                opening_said = True
                heard = heard.after(cut_at)
        if opening_said and len(heard.script) < MIN_SOUNDS:
            return Result(True, 0, [])
    at = p.spans[cursor][0] if cursor < len(p.words) else len(p.script)
    start, end, cost = _find(heard.script, p.script, at)
    if cost > FAR * len(heard.script):
        return Result(False, cursor, [])
    # a word skipped just after the first one can look like a start further on, with odd sounds before it
    if start > at and imam.Levenshtein.distance(heard.script, p.script[at:end]) <= cost + MIN_SOUNDS:
        start = at
    said = [k for k, (a, b) in enumerate(p.spans) if b > a and min(b, end) - max(a, start) >= 0.4 * (b - a)]
    if not said:
        return Result(False, cursor, [])
    first, last = said[0], said[-1]
    said = list(range(first, last + 1))
    verdicts = _judge([p.words[k] for k in said], heard)
    if verdicts.get(last - first, ("ok",))[0] == "mistake" and (end := _skipped(p, first, last, heard.script)) > last:
        said = [*range(first, last), end]
        verdicts, last = _judge([p.words[k] for k in said], heard), end
    out = {said[k]: v for k, v in verdicts.items()}
    for k in {*range(cursor, first), *range(first, last)} - set(said):  # words jumped over
        out[k] = ("mistake", [Note("missing")])
    if resumed and first < cursor:
        out.pop(first, None)
    if cut and last > first:
        out.pop(last, None)
        last -= 1
    return Result(True, last + 1, [Verdict(p.words[k].verse, p.words[k].word, s, n)
                                   for k, (s, n) in sorted(out.items())])


def phrases(audio: np.ndarray, longest: float = 22.0) -> list[tuple[int, int]]:
    """A long recording, cut at its quietest moments into phrases the model can hear."""
    limit, out, start = int(longest * ear.RATE), [], 0
    step = ear.RATE // 50
    while len(audio) - start > limit:
        lo = start + limit // 2
        frames = audio[lo:start + limit]
        level = np.square(frames[: len(frames) // step * step].reshape(-1, step)).mean(axis=1)
        smooth = np.convolve(level, np.ones(10) / 10, mode="same")
        cut = lo + (int(smooth[5:-5].argmin()) + 5) * step
        out.append((start, cut))
        start = cut
    return [*out, (start, len(audio))]


def teacher_times(audio: np.ndarray, surah: int, verse: int) -> list[tuple[int, float, float]]:
    """(word of the app's text, start, end) in seconds, for a verse recited by a teacher."""
    p, cursor = passage(surah, verse, verse), 0
    found: dict[int, tuple[float, float]] = {}
    for a, b in phrases(audio):
        heard = ear.hear(audio[a:b])
        if len(heard.script) < MIN_SOUNDS:
            continue
        at = p.spans[cursor][0] if cursor < len(p.words) else len(p.script)
        start, end, cost = _find(heard.script, p.script, at)
        said = [k for k, (x, y) in enumerate(p.spans) if y > x and min(y, end) - max(x, start) >= 0.4 * (y - x)]
        if not said or cost > FAR * len(heard.script):
            continue
        ref = imam.recited([w.spelling for w in p.words[said[0]:said[-1] + 1]], heard.script)
        where = imam._boundaries(ref.phonemes, heard.script)
        for k, (x, y) in enumerate(ref.spans):
            if y <= x:
                continue
            w = p.words[said[0] + ref.index[k]].word
            t0, t1 = a / ear.RATE + heard.times[where[x]], a / ear.RATE + heard.times[where[y]]
            old = found.get(w)
            found[w] = (min(old[0], t0), max(old[1], t1)) if old else (t0, t1)
        cursor = said[-1] + 1
    return [(w, *found[w]) for w in sorted(found)]


def valid_range(surah: int, first: int, last: int) -> bool:
    return 1 <= first <= last <= meta.surahs()[surah - 1].ayahs[Riwaya.HAFS]
