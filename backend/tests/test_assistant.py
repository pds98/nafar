"""Voice assistant: offline without a key, Claude's answer passed through and filtered with one."""

from types import SimpleNamespace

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
    assert r.json() == {"answer": "Lavez les mains trois fois, puis...", "open": ["wudu", "farata"]}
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
