"""Hears a recitation: 16 kHz audio -> Quran phonetic script, with the time and confidence of each sound.

The model is HisnLabs Tajweed v2 (Apache-2.0, 23 MB, runs on the CPU): it writes what was *said*, it does not
know which verse was meant, so it does not "correct" a mistake on its own. Nothing is kept: the audio only
lives in memory for the time of the request."""

import json
import logging
import threading
from dataclasses import dataclass
from functools import lru_cache
from importlib import resources
from pathlib import Path

import numpy as np

from app.config import get_settings

RATE = 16000
MAX_SECONDS = 29.0
_LEAD = int(RATE * 0.4)  # the training clips start and end with silence
_FFT, _HOP, _MELS = 400, 160, 80


class EarUnavailable(Exception):
    """The model file (or its runtime) is not on this server."""


@dataclass(frozen=True)
class Heard:
    script: str
    probs: list[float]
    times: list[float]  # start of each symbol (s), then the end of the last one
    frames: np.ndarray | None = None  # the model's log-probabilities, to weigh another reading
    before: str = ""  # sounds already set aside at the start (they are still in [frames])

    @property
    def whole(self) -> str:
        return self.before + self.script

    @property
    def offset(self) -> int:
        return len(self.before)

    def after(self, n: int) -> "Heard":
        return Heard(self.script[n:], self.probs[n:], self.times[n:], self.frames, self.before + self.script[:n])


def likelihood(frames: np.ndarray, script: str) -> float:
    """How well the sound fits [script] (log-probability over every way of placing its symbols in time)."""
    symbols = _phonemes()
    ids = [symbols.index(c) + 1 for c in script]
    states = np.zeros(2 * len(ids) + 1, np.int64)
    states[1::2] = ids
    skip = np.zeros(len(states), bool)  # from one symbol straight to the next, when they differ
    skip[3::2] = states[3::2] != states[1:-2:2]
    alpha = np.full(len(states), -np.inf)
    alpha[0] = frames[0, 0]
    if len(ids):
        alpha[1] = frames[0, ids[0]]
    for row in frames[1:]:
        one = np.concatenate([[-np.inf], alpha[:-1]])
        two = np.where(skip, np.concatenate([[-np.inf, -np.inf], alpha[:-2]]), -np.inf)
        alpha = np.logaddexp(np.logaddexp(alpha, one), two) + row[states]
    return float(np.logaddexp(alpha[-1], alpha[-2]) if len(ids) else alpha[-1])


@lru_cache
def _mel_filters() -> np.ndarray:
    """Whisper's 80 mel bands (Slaney scale and normalisation)."""
    fmin, fsp, log_start = 0.0, 200.0 / 3, 1000.0
    min_log = (log_start - fmin) / fsp
    step = np.log(6.4) / 27.0
    max_mel = min_log + np.log((RATE / 2) / log_start) / step
    mels = np.linspace(0.0, max_mel, _MELS + 2)
    hz = np.where(mels >= min_log, log_start * np.exp(step * (mels - min_log)), fmin + fsp * mels)
    freqs = np.fft.rfftfreq(_FFT, 1.0 / RATE)
    ramps = hz[:, None] - freqs[None, :]
    width = np.diff(hz)
    lower, upper = -ramps[:-2] / width[:-1, None], ramps[2:] / width[1:, None]
    weights = np.maximum(0, np.minimum(lower, upper))
    return (weights * (2.0 / (hz[2:] - hz[:-2]))[:, None]).astype(np.float32)


def log_mel(audio: np.ndarray) -> np.ndarray:
    """Whisper's log-mel spectrogram, at the audio's real length (no padding to 30 s)."""
    window = np.hanning(_FFT + 1)[:-1].astype(np.float32)
    padded = np.pad(audio, _FFT // 2, mode="reflect")
    frames = np.lib.stride_tricks.sliding_window_view(padded, _FFT)[::_HOP][:-1]
    power = np.abs(np.fft.rfft(frames * window, axis=-1)) ** 2
    logs = np.log10(np.maximum(_mel_filters() @ power.T, 1e-10))
    logs = np.maximum(logs, logs.max() - 8.0)
    return ((logs + 4.0) / 4.0).astype(np.float32)


@lru_cache
def _phonemes() -> list[str]:
    return json.loads(resources.files("app.data").joinpath("recite_phonemes.json").read_text("utf-8"))


_lock = threading.Lock()


@lru_cache
def _load(path: str):
    # Some CPU builds reject optimized kernels. Try a portable sequential session
    # once before declaring the recognizer unavailable. Cache only successful loads.
    try:
        import onnxruntime as ort

        if not Path(path).is_file():
            raise FileNotFoundError(path)
        for portable in (False, True):
            try:
                options = ort.SessionOptions()
                options.intra_op_num_threads = 1 if portable else 2
                options.inter_op_num_threads = 1
                if portable:
                    options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL
                    options.enable_cpu_mem_arena = False
                session = ort.InferenceSession(path, options, providers=["CPUExecutionProvider"])
                # A session can load but fail at first inference. Probe without a user's voice.
                probe = session.run(None, {"mel": np.zeros((1, 80, 100), np.float32),
                                           "riwaya": np.array([0], np.int64)})[0]
                if probe.ndim != 3 or probe.shape[1] == 0 or probe.shape[-1] != len(_phonemes()) + 1:
                    raise ValueError("Unexpected recitation model output")
                return session
            except Exception:
                if portable:
                    raise
                logging.getLogger(__name__).warning("Retrying recognizer with portable CPU settings")
    except Exception as exc:
        # Only model setup and a synthetic probe run here, never a request body.
        logging.getLogger(__name__).exception("Recitation model initialization failed")
        raise EarUnavailable("Model unavailable") from exc


def available() -> bool:
    try:
        with _lock:
            _load(get_settings().recite_model_path)
        return True
    except EarUnavailable:
        return False


def hear(audio: np.ndarray) -> Heard:
    """One phrase, at most 30 s, mono 16 kHz in [-1, 1]. Hafs only."""
    with _lock:
        session = _load(get_settings().recite_model_path)
    silence = np.zeros(_LEAD, np.float32)
    padded = np.concatenate([silence, audio.astype(np.float32)[: int(MAX_SECONDS * RATE)], silence])
    mel = log_mel(padded)
    mel = mel[:, : min(3000, mel.shape[1] // 2 * 2)]
    logp = session.run(None, {"mel": mel[None], "riwaya": np.array([0], np.int64)})[0][0]
    ids, step = logp.argmax(-1), len(padded) / RATE / logp.shape[0]
    symbols = _phonemes()
    out, probs, times, prev, last = [], [], [], 0, 0
    for t, i in enumerate(ids):  # CTC best path: 0 is the blank, repeats are collapsed
        if i != 0:
            last = t
            if i != prev:
                out.append(symbols[i - 1])
                probs.append(float(np.exp(logp[t, i])))
                times.append(max(0.0, (t + 0.5) * step - _LEAD / RATE))
        prev = i
    times.append(max(0.0, (last + 1) * step - _LEAD / RATE) if out else 0.0)
    return Heard("".join(out), probs, times, logp)
