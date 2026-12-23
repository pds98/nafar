"""Voice assistant: offline without a key, Claude's answer passed through and filtered with one."""

from types import SimpleNamespace

import httpx

from app.api import assistant
from app.config import get_settings
from tests.conftest import make_user


def _fake_response(text, stop_reason="end_turn"):
    return SimpleNamespace(stop_reason=stop_reason, content=[SimpleNamespace(type="text", text=text)])


class _FakeClient:
    def __init__(self, response):
        self.calls = []
        self.response = response
        self.beta = SimpleNamespace(messages=SimpleNamespace(create=self._create))

    def _create(self, **kw):
        self.calls.append(kw)
        return self.response


def test_offline_without_key(client):
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Comment faire les ablutions ?"})
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "assistant_offline"


def test_requires_sign_in(client):
    assert client.post("/assistant/ask", json={"question": "Bonjour"}).status_code == 401


def test_answer_and_sections(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_api_key", "test-key")
    fake = _FakeClient(_fake_response(
        '{"answer": "Lavez les mains trois fois, puis...", "open": ["wudu", "farata", "nowhere"]}'))
    monkeypatch.setattr(assistant, "_client", lambda key: fake)
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Comment faire les ablutions ?", "lang": "wo"})
    assert r.status_code == 200, r.text
    assert r.json() == {"answer": "Lavez les mains trois fois, puis...", "open": ["wudu", "farata"], "sources": []}
    call = fake.calls[0]
    assert call["model"] == "claude-opus-5-5"
    assert "Wolof" in call["messages"][0]["content"]
    assert call["output_config"]["format"]["type"] == "json_schema"


def test_refusal_gives_polite_answer(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_api_key", "test-key")
    monkeypatch.setattr(assistant, "_client", lambda key: _FakeClient(_fake_response("", "refusal")))
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "???", "lang": "en"})
    assert r.status_code == 200
    assert r.json()["open"] == []
    assert "imam" in r.json()["answer"]


def test_rate_limited(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_api_key", "test-key")
    monkeypatch.setattr(get_settings(), "assistant_per_hour", 2)
    monkeypatch.setattr(assistant, "_client", lambda key: _FakeClient(_fake_response('{"answer": "Oui.", "open": []}')))
    u = make_user()
    codes = [client.post("/assistant/ask", headers=u.h, json={"question": "Question ?"}).status_code for _ in range(3)]
    assert codes == [200, 200, 429]


# --- Free local model (Ollama on the server) ------------------------------------------------------

class _FakeOllama:
    def __init__(self, content):
        self.content = content
        self.calls = []

    def __call__(self, url, json=None, timeout=None):
        self.calls.append((url, json))
        req = httpx.Request("POST", url)
        return httpx.Response(200, json={"message": {"role": "assistant", "content": self.content}}, request=req)


PIEDS = "Les ablutions > Les pieds: Laver le pied droit, cheville comprise, puis le gauche, 3 fois chacun."
ZAKAT = "Les 5 piliers > L'aumône (Zakât): Chaque année, donner 2,5 % de l'épargne qui a atteint le seuil."


def _local(monkeypatch, content):
    monkeypatch.setattr(get_settings(), "assistant_ollama_url", "http://ollama:11434")
    fake = _FakeOllama(content)
    monkeypatch.setattr(assistant.httpx, "post", fake)
    return fake


def test_local_model_answers_from_the_guides(client, monkeypatch):
    fake = _local(monkeypatch, "On lave chaque pied 3 fois, le droit puis le gauche.")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h,
                    json={"question": "Combien de fois on lave les pieds ?", "context": [PIEDS]})
    assert r.status_code == 200, r.text
    assert r.json() == {"answer": "On lave chaque pied 3 fois, le droit puis le gauche.", "open": [], "sources": []}
    url, body = fake.calls[0]
    assert url == "http://ollama:11434/api/chat"
    assert body["model"] == get_settings().assistant_ollama_model
    assert body["options"]["temperature"] == 0
    assert "Laver le pied droit" in body["messages"][1]["content"]
    assert "Answer in French" in body["messages"][1]["content"]


def test_local_model_answers_wolof_questions_in_french(client, monkeypatch):
    fake = _local(monkeypatch, "On lave chaque pied 3 fois.")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Ñaata yoon...", "lang": "wo", "context": [PIEDS]})
    assert r.status_code == 200
    assert "Answer in French" in fake.calls[0][1]["messages"][1]["content"]


def test_local_model_is_not_asked_without_passages(client, monkeypatch):
    fake = _local(monkeypatch, "La Kaaba a été construite par...")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Qui a construit la Kaaba ?"})
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "assistant_no_answer"
    assert fake.calls == []


def test_local_model_says_the_guides_dont_answer(client, monkeypatch):
    _local(monkeypatch, "NO_ANSWER")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Et la viande ?", "context": [PIEDS]})
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "assistant_no_answer"


def test_local_answer_with_a_number_not_in_the_guides_is_refused(client, monkeypatch):
    _local(monkeypatch, "On lave les pieds 2 fois.")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Les pieds ?", "context": [PIEDS]})
    assert r.status_code == 503


def test_grounded_numbers():
    assert assistant.grounded("Zakat is 2.5% of savings.", [ZAKAT])
    assert assistant.grounded("La zakat est de 2,5 %.", [ZAKAT])
    assert not assistant.grounded("La zakat est de 10 %.", [ZAKAT])
    assert not assistant.grounded("Le passage dit 2,5 %.", [ZAKAT])


def test_quoted_verses_are_refused(client, monkeypatch):
    _local(monkeypatch, "Allah dit : « Ô vous qui croyez... »")
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Les pieds ?", "context": [PIEDS]})
    assert r.status_code == 503
    assert assistant.looks_like_quran_quote("\ufd3f بِسْمِ \ufd3e", "ar")
    assert assistant.looks_like_quran_quote("Il dit " + "ا" * 41, "fr")
    assert not assistant.looks_like_quran_quote("Dites Allahu akbar (ٱللَّٰهُ أَكْبَرُ).", "fr")


def test_local_model_down(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_ollama_url", "http://ollama:11434")

    def down(*a, **kw):
        raise httpx.ConnectError("refused")

    monkeypatch.setattr(assistant.httpx, "post", down)
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Les pieds ?", "context": [PIEDS]})
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "assistant_unavailable"


def test_claude_gets_the_passages_too(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_api_key", "test-key")
    fake = _FakeClient(_fake_response('{"answer": "Trois fois.", "open": ["wudu"]}'))
    monkeypatch.setattr(assistant, "_client", lambda key: fake)
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Les pieds ?", "context": [PIEDS]})
    assert r.status_code == 200
    assert "Laver le pied droit" in fake.calls[0]["messages"][0]["content"]


def test_ensure_local_model_pulls_once(monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_ollama_url", "http://ollama:11434")
    have = []
    pulls = []

    def get(url, timeout=None):
        return httpx.Response(200, json={"models": [{"name": n} for n in have]}, request=httpx.Request("GET", url))

    def post(url, json=None, timeout=None):
        pulls.append(json["model"])
        have.append(json["model"])
        return httpx.Response(200, json={"status": "success"}, request=httpx.Request("POST", url))

    monkeypatch.setattr(assistant.httpx, "get", get)
    monkeypatch.setattr(assistant.httpx, "post", post)
    assistant.ensure_local_model()
    assistant.ensure_local_model()
    assert pulls == [get_settings().assistant_ollama_model]


def test_numbers_must_match_whole_quantities():
    assert not assistant.grounded("3 fois", ["30 fois"])
    assert not assistant.grounded("5 %", ["2,5 %"])
    assert not assistant.grounded("2,5 %", ["2,5 jours"])
    assert assistant.grounded("٢٫٥٪", ["2,5 %"])


def test_cloud_refuses_unsupported_quantity(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "assistant_api_key", "test-key")
    fake = _FakeClient(_fake_response('{"answer": "10 %", "open": []}'))
    monkeypatch.setattr(assistant, "_client", lambda key: fake)
    r = client.post("/assistant/ask", headers=make_user().h, json={"question": "Zakât ?", "context": [ZAKAT]})
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "assistant_no_answer"


def test_personal_ruling_does_not_leave_server(client, monkeypatch):
    fake = _local(monkeypatch, "unverified")
    r = client.post("/assistant/ask", headers=make_user().h, json={"question": "Mon divorce est-il valide ?"})
    assert r.status_code == 200 and "imam" in r.json()["answer"]
    assert fake.calls == []
