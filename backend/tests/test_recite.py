"""The recitation check: the phrase is found in the passage and each word gets its verdict. The model is
replaced by what it would write (the expected sounds, then the same with a mistake): no voice in tests."""

import numpy as np
import pytest

from app.api import recite
from app.config import get_settings
from app.services import academy, quran_text
from app.services.recite import check, ear
from tests.conftest import make_user

SOUND = (np.zeros(16000, "<i2")).tobytes()


def heard(script: str) -> ear.Heard:
    return ear.Heard(script, [0.99] * len(script), [i * 0.1 for i in range(len(script) + 1)])


def said(p: check.Passage, a: int, b: int) -> str:
    return check.imam.expected([w.spelling for w in p.words[a:b]]).phonemes


def status(r: check.Result) -> list[str]:
    return [w.status for w in r.words]


def test_every_word_of_the_quran_text_is_reachable():
    """Both editions agree on the words, except six verses where the match must stay in order."""
    different = 0
    for s in academy.surahs():
        for v in range(1, s.ayahs["hafs"] + 1):
            shown = quran_text.verses(s.number, v, v, "ar")[0][1].split()
            spelled = check.Aya(s.number, v).get().uthmani.split()
            at = check._app_positions(spelled, shown)
            assert at == sorted(at) and at[0] == 0 and at[-1] == len(shown) - 1
            different += len(spelled) != len(shown)
    assert different == 6


def test_a_correct_recitation_has_no_remark_and_moves_forward():
    p = check.passage(112, 1, 4)
    r = check.follow_heard(heard(said(p, 0, 4)), p, 0)
    assert (r.recognised, r.cursor, status(r)) == (True, 4, ["ok"] * 4)
    r = check.follow_heard(heard(said(p, 4, len(p.words))), p, r.cursor)
    assert r.cursor == len(p.words)
    assert set(status(r)) == {"ok"}
    assert (r.words[0].verse, r.words[0].word) == (2, 0)


def test_a_short_pause_between_verses_is_not_a_mistake():
    p = check.passage(112, 1, 4)
    r = check.follow_heard(heard(p.script), p, 0)  # every verse with its pausal end, in one phrase
    assert (r.cursor, set(status(r))) == (len(p.words), {"ok"})


def test_a_mistake_needs_the_sound_to_fit_it_clearly_better():
    p = check.passage(112, 1, 1)
    right = said(p, 0, 4)
    at = right.rindex("ح")
    wrong = right[:at] + "خ" + right[at + 1:]
    symbols = ear._phonemes()
    for sure, expected in ((0.9, "mistake"), (0.5, "ok")):
        frames = np.full((3 * len(wrong), 43), 1e-6)
        for i, c in enumerate(wrong):
            frames[3 * i, symbols.index(c) + 1] = 1.0
            frames[3 * i + 1:3 * i + 3, 0] = 1.0
        frames[3 * at] = 1e-6
        frames[3 * at, symbols.index("خ") + 1] = sure
        frames[3 * at, symbols.index("ح") + 1] = (1 - sure) if expected == "ok" else 1e-9
        h = ear.Heard(wrong, [0.99] * len(wrong), [i * 0.1 for i in range(len(wrong) + 1)], np.log(frames))
        r = check.follow_heard(h, p, 0)
        assert [w.status for w in r.words][-1] == expected


def test_the_opening_formulas_are_not_mistakes():
    p = check.passage(112, 1, 4)
    istiadha, basmala = check._openings()
    r = check.follow_heard(heard(istiadha + basmala + said(p, 0, 4)), p, 0)
    assert (r.cursor, status(r)) == (4, ["ok"] * 4)
    r = check.follow_heard(heard(basmala), p, 0)
    assert (r.recognised, r.cursor, r.words) == (True, 0, [])
    # in Al-Fatiha the basmala is the first verse
    f = check.passage(1, 1, 7)
    r = check.follow_heard(heard(said(f, 0, 4)), f, 0)
    assert (r.cursor, status(r)) == (4, ["ok"] * 4)


def test_a_wrong_letter_is_shown_on_its_word():
    p = check.passage(112, 1, 4)
    script = said(p, 0, 4)
    at = script.rindex("ح")
    r = check.follow_heard(heard(script[:at] + "خ" + script[at + 1:]), p, 0)
    assert status(r) == ["ok", "ok", "ok", "mistake"]
    assert [(n.kind, n.expected, n.heard) for n in r.words[3].notes] == [("letter", "ح", "خ")]


def test_skipped_words_are_missing_and_going_back_corrects():
    p = check.passage(113, 1, 5)
    verse2 = next(k for k, w in enumerate(p.words) if w.verse == 2)
    verse3 = next(k for k, w in enumerate(p.words) if w.verse == 3)
    verse4 = next(k for k, w in enumerate(p.words) if w.verse == 4)
    r = check.follow_heard(heard(said(p, verse3, verse4)), p, verse2)
    assert r.cursor == verse4
    assert [n.kind for w in r.words if w.verse == 2 for n in w.notes] == ["missing"] * (verse3 - verse2)
    assert {w.status for w in r.words if w.verse == 3} == {"ok"}
    r = check.follow_heard(heard(said(p, verse2, verse3)), p, r.cursor)
    assert r.cursor == verse3
    assert {(w.verse, w.status) for w in r.words} == {(2, "ok")}


def test_a_word_skipped_just_before_a_stop_is_missing_not_badly_said():
    p = check.passage(112, 4, 4)
    spelled = [w.spelling for w in p.words]
    r = check.follow_heard(heard(check.imam.expected([*spelled[:3], spelled[4]]).phonemes), p, 0)
    assert (r.cursor, status(r)) == (5, ["ok", "ok", "ok", "mistake", "ok"])
    assert [n.kind for n in r.words[3].notes] == ["missing"]


# what the model wrote, twice, for a real voice without the second word
@pytest.mark.parametrize("script", ["قُلهلَااهُءَحَدڇ", "قُللَااهُءَحَدڇ"])
def test_a_word_skipped_after_the_first_one_is_the_one_marked(script):
    p = check.passage(112, 1, 4)
    r = check.follow_heard(heard(script), p, 0)
    assert r.cursor == 4
    assert (r.words[0].status, r.words[1].status, r.words[3].status) == ("ok", "mistake", "ok")


def test_something_else_is_not_judged():
    p = check.passage(112, 1, 4)
    r = check.follow_heard(heard("شَششَرَبَغَضَشَخَزَ"), p, 4)
    assert (r.recognised, r.cursor, r.words) == (False, 4, [])


def test_a_phrase_cut_for_its_length_leaves_its_last_word_to_the_next():
    p = check.passage(1, 1, 7)
    r = check.follow_heard(heard(said(p, 0, 6)), p, 0, cut=True)
    assert (r.cursor, len(r.words)) == (5, 5)


def test_long_recordings_are_cut_where_it_is_quiet():
    rng = np.random.default_rng(1)
    audio = rng.normal(0, 0.2, 40 * ear.RATE).astype(np.float32)
    audio[15 * ear.RATE:16 * ear.RATE] = 0
    parts = check.phrases(audio)
    assert parts[0][0] == 0 and parts[-1][1] == len(audio)
    assert 15 * ear.RATE <= parts[0][1] <= 16 * ear.RATE
    assert all(b - a <= 22 * ear.RATE for a, b in parts)


def _url(**q):
    q = {"surah": 112, "first": 1, "last": 4, **q}
    return "/recite/check?" + "&".join(f"{k}={v}" for k, v in q.items())


def test_check_endpoint(client, monkeypatch):
    u = make_user()
    p = check.passage(112, 1, 4)
    monkeypatch.setattr(ear, "hear", lambda audio: heard(said(p, 0, 4)))
    assert client.post(_url(), content=SOUND).status_code == 401
    r = client.post(_url(), content=SOUND, headers=u.h)
    assert r.status_code == 200, r.text
    assert (r.json()["cursor"], r.json()["total"], len(r.json()["words"])) == (4, len(p.words), 4)
    assert (r.json()["next_verse"], r.json()["next_word"]) == (2, 0)
    assert r.json()["words"][0] == {"verse": 1, "word": 0, "status": "ok", "notes": []}
    assert client.post(_url(last=5), content=SOUND, headers=u.h).status_code == 422
    assert client.post(_url(surah=2, last=100), content=SOUND, headers=u.h).status_code == 422
    assert client.post(_url(), content=b"00", headers=u.h).status_code == 422
    assert client.post(_url(), content=SOUND * 31, headers=u.h).status_code == 413


def test_processing_failure_is_not_a_network_failure(client, monkeypatch):
    def fail(audio):
        raise RuntimeError("private model details")

    monkeypatch.setattr(ear, "hear", fail)
    response = client.post(_url(), content=SOUND, headers=make_user().h)
    assert response.status_code == 500
    assert response.json()["detail"]["code"] == "recite_processing"
    assert "private model details" not in response.text


def test_without_the_model_the_app_is_told(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "recite_model_path", "/nowhere/model.onnx")
    u = make_user()
    assert client.get("/recite/status").json() == {"available": False}
    r = client.post(_url(), content=SOUND, headers=u.h)
    assert (r.status_code, r.json()["detail"]["code"]) == (503, "recite_offline")


def test_word_times_of_a_reciter_are_kept(client, monkeypatch):
    u = make_user()
    p = check.passage(112, 1, 1)
    calls = []
    monkeypatch.setattr(recite, "_fetch", lambda url: calls.append(url) or b"mp3")
    monkeypatch.setattr(recite, "_decode", lambda data: np.zeros(3 * ear.RATE, np.float32))
    monkeypatch.setattr(ear, "hear", lambda audio: heard(said(p, 0, 4)))
    for _ in range(2):
        r = client.get("/recite/timings/husary-muallim/112/1", headers=u.h)
        assert r.status_code == 200, r.text
        words = r.json()
        assert [w["word"] for w in words] == [0, 1, 2, 3]
        assert all(a["end"] <= b["start"] + 0.01 for a, b in zip(words, words[1:]))
    assert calls == ["https://everyayah.com/data/Husary_Muallim_128kbps/112001.mp3"]
    assert client.get("/recite/timings/nobody/112/1", headers=u.h).status_code == 404


@pytest.mark.parametrize("seconds", [1.0, 2.5])
def test_log_mel_shape(seconds):
    mel = ear.log_mel(np.zeros(int(seconds * ear.RATE), np.float32))
    assert mel.shape == (80, int(seconds * 100)) and mel.dtype == np.float32


def test_broken_runtime_is_reported_without_server_error(client, monkeypatch, tmp_path):
    import onnxruntime as ort

    model = tmp_path / "model.onnx"
    model.write_bytes(b"test")
    monkeypatch.setattr(get_settings(), "recite_model_path", str(model))
    attempts = []

    def fail(path, options, providers):
        attempts.append(options.intra_op_num_threads)
        raise RuntimeError("runtime failure")

    monkeypatch.setattr(ort, "InferenceSession", fail)
    response = client.get("/recite/status")
    assert response.status_code == 200 and response.json() == {"available": False}
    assert attempts == [2, 1]
    result = client.post(_url(), content=SOUND, headers=make_user().h)
    assert result.status_code == 503 and result.json()["detail"]["code"] == "recite_offline"


def test_portable_cpu_fallback(monkeypatch, tmp_path):
    import onnxruntime as ort

    model = tmp_path / "portable.onnx"
    model.write_bytes(b"test")

    class Session:
        def run(self, outputs, inputs):
            assert inputs["mel"].shape == (1, 80, 100)
            return [np.zeros((1, 50, len(ear._phonemes()) + 1))]

    def create(path, options, providers):
        if options.intra_op_num_threads == 2:
            raise RuntimeError("unsupported optimizer")
        return Session()

    monkeypatch.setattr(ort, "InferenceSession", create)
    assert isinstance(ear._load(str(model)), Session)


def test_pinned_model_inference(client, monkeypatch, tmp_path):
    """Run the actual Docker model on synthetic PCM. Local tests stay offline."""
    import hashlib
    import os
    import warnings
    from pathlib import Path

    import httpx

    model = Path(get_settings().recite_model_path)
    if not model.is_file():
        if os.getenv("GITHUB_ACTIONS") != "true":
            pytest.skip("Install the recitation model locally to exercise CPU inference")
        # Same immutable artifact and digest as the API image, no credentials or user data.
        url = ("https://huggingface.co/Hisnlabs/tajweed-v2/resolve/"
               "b3b0503d32b4d9a8a0447880b4564fd3e9d69c15/onnx/model-int8.onnx")
        try:
            response = httpx.get(url, follow_redirects=True, timeout=30)
            response.raise_for_status()
        except httpx.HTTPError:
            warnings.warn("Pinned model unavailable, ONNX integration check skipped", stacklevel=1)
            pytest.skip("Model download unavailable")
        expected = "79cca1a2fc7ef81e325a3071a5f26cfec69203ef2c63177549065cdc1022c373"
        assert hashlib.sha256(response.content).hexdigest() == expected
        model = tmp_path / "model.onnx"
        model.write_bytes(response.content)
        monkeypatch.setattr(get_settings(), "recite_model_path", str(model))
    assert client.get("/recite/status").json() == {"available": True}
    r = client.post(_url(), content=SOUND, headers=make_user().h)
    assert r.status_code == 200 and isinstance(r.json()["recognised"], bool)
