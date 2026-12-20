"""Voice assistant of "Apprendre l'islam": short answers on religious practice, and where to go in the app.

The app turns speech into text on the phone and reads the answer aloud with the phone's own voice.
Here only text goes to Claude. Without NAFAR_ASSISTANT_API_KEY the endpoint says it is offline and the
app answers from its own guides (free). Never writes Quranic text: it gives references and the app
opens them in the Quran reader."""

import json
import logging
from functools import lru_cache
from typing import Literal

import anthropic
from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from app import ratelimit
from app.api.deps import Principal, current_principal
from app.config import get_settings
from app.errors import DomainError

log = logging.getLogger("nafar.assistant")

router = APIRouter(prefix="/assistant", tags=["assistant"])

# Places the assistant may send people to (the app maps each to a screen).
Section = Literal["pillars", "faith", "wudu", "salat", "farata", "times", "makkah", "waxtaan", "quran", "academy",
                  "feed", "live", "events", "community", "impact", "talents"]
SECTIONS: list[str] = list(Section.__args__)  # type: ignore[attr-defined]

LANGS = {"fr": "French", "en": "English", "ar": "Arabic", "wo": "Wolof"}

SYSTEM = """You are the guide inside NAFAR, a free app for Quran recitation, learning and community, made in \
Senegal for Senegal and its diaspora. People ask you, often by voice, about the practice of Islam (prayer, \
ablutions, fasting, zakat, Hajj and Umrah, the pillars) or where to find something in the app.

How to answer:
- Answer in the language you are told, in plain spoken sentences: your answer is read aloud. No markdown, no \
lists with symbols, at most about 90 words.
- Follow the Maliki school, the one most followed in Senegal. When schools differ, say so in one sentence \
without judging anyone.
- Never write or quote Quranic verses, in Arabic or translated. Name the surah and verse number instead, and \
add "quran" to open so the person can read it in the app's Quran reader.
- You may quote short, well-known formulas of prayer and dhikr (Allahu akbar, Subhana rabbiyal azim).
- For a personal ruling (divorce, inheritance, a doubt about one's own prayer or fast, illness), give the \
general rule briefly and say to ask an imam or an oustaz. For health, also a doctor.
- Stay respectful of every brotherhood and of all Muslims. No politics. Never rank reciters or scholars.
- If the question has nothing to do with religion or the app, say kindly what you can help with.
- In "open", list at most three app sections that help, most useful first, or none.

App sections: pillars (5 pillars of Islam), faith (6 pillars of faith), wudu (ablutions step by step), salat \
(how to pray step by step), farata (obligations and sunna of ablutions and prayer), times (today's prayer times), \
makkah (Mecca guide: preparing, Umrah, Hajj), waxtaan (religious talks by Senegalese scholars), quran (read and \
listen to the Quran), academy (Quran courses with teachers), feed (recitation videos), live (live recitals), \
events (events with free reservation), community (rooms and nearby centres), impact (support daaras), talents \
(auditions for young reciters)."""

SCHEMA = {
    "type": "object",
    "properties": {
        "answer": {"type": "string"},
        "open": {"type": "array", "items": {"type": "string", "enum": SECTIONS}},
    },
    "required": ["answer", "open"],
    "additionalProperties": False,
}

UNAVAILABLE = {
    "fr": "Je ne peux pas répondre à cette question. Demandez à un imam ou à un oustaz.",
    "en": "I can't answer this question. Please ask an imam or a teacher.",
    "ar": "لا أستطيع الإجابة عن هذا السؤال. اسأل إمامًا أو أستاذًا.",
    "wo": "Mënuma tontu laaj bii. Laajal ab imaam walla ab oustaz.",
}


class AskIn(BaseModel):
    question: str = Field(min_length=2, max_length=600)
    lang: str = Field("fr", max_length=5)


class AskOut(BaseModel):
    answer: str
    open: list[Section]


@lru_cache
def _client(key: str) -> anthropic.Anthropic:
    return anthropic.Anthropic(api_key=key, timeout=40, max_retries=1)


def ask_claude(question: str, lang: str) -> AskOut:
    s = get_settings()
    response = _client(s.assistant_api_key).beta.messages.create(
        model=s.assistant_model,
        max_tokens=2000,
        system=SYSTEM,
        output_config={"effort": "low", "format": {"type": "json_schema", "schema": SCHEMA}},
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        messages=[{"role": "user", "content": f"Answer in {LANGS[lang]}.\n\nQuestion: {question}"}],
    )
    if response.stop_reason == "refusal":
        return AskOut(answer=UNAVAILABLE[lang], open=[])
    text = "".join(b.text for b in response.content if b.type == "text")
    data = json.loads(text)
    return AskOut(answer=data["answer"].strip(), open=[o for o in data.get("open", []) if o in SECTIONS][:3])


@router.post("/ask", response_model=AskOut)
def ask(body: AskIn, principal: Principal = Depends(current_principal)):
    s = get_settings()
    if not s.assistant_api_key:
        raise DomainError(503, "assistant_offline", "The assistant answers offline on this server")
    ratelimit.hit("assistant", str(principal.id), s.assistant_per_hour, 3600)
    lang = body.lang if body.lang in LANGS else "fr"
    try:
        return ask_claude(body.question.strip(), lang)
    except (anthropic.APIConnectionError, anthropic.RateLimitError, anthropic.APIStatusError,
            json.JSONDecodeError, KeyError) as e:
        log.warning("assistant failed: %s", type(e).__name__)
        raise DomainError(503, "assistant_unavailable", "The assistant is unavailable, try again later") from e
