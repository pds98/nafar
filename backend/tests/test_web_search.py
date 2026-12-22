"""Assistant web search: SearXNG results, pages read safely, the local model answers with sources."""

import httpx

from app.api import assistant
from app.config import get_settings
from app.services import web_search
from tests.conftest import make_user

PAGE = """<html><head><script>var x = 'Kaaba Kaaba Kaaba';</script><title>Kaaba</title></head><body>
<nav>Accueil Kaaba Menu Connexion et autres liens du site qui ne servent à rien pour la question posée ici.</nav>
<p>La Kaaba est un édifice cubique situé au centre de la mosquée al-Masjid al-Haram, à La Mecque, en Arabie.</p>
<p>Selon le Coran, la Kaaba a été construite par Abraham et son fils Ismaël, qui se sont aidés d'une pierre.</p>
<p>Le climat de la région est désertique et chaud la plus grande partie de l'année, avec très peu de pluie.</p>
<footer>Mentions légales, cookies, contact : un pied de page assez long pour être un paragraphe mais ignoré.</footer>
</body></html>"""


def test_best_paragraphs_keeps_the_text_that_answers():
    text = web_search.best_paragraphs(PAGE, "Qui a construit la Kaaba ?")
    assert "construite par Abraham" in text
    assert "climat" not in text
    assert "var x" not in text and "Mentions" not in text and "Connexion" not in text


def test_only_public_pages_are_read():
    assert not web_search.is_public_url("http://localhost:8000/admin")
    assert not web_search.is_public_url("http://127.0.0.1/")
    assert not web_search.is_public_url("http://10.0.0.5/")
    assert not web_search.is_public_url("http://169.254.169.254/latest/meta-data")
    assert not web_search.is_public_url("file:///etc/passwd")
    assert not web_search.is_public_url("ftp://example.org/x")


def _searx(monkeypatch, results, pages=None):
    monkeypatch.setattr(get_settings(), "assistant_search_url", "http://searxng:8080")
    calls = []

    def get(url, params=None, timeout=None):
        calls.append((url, params))
        return httpx.Response(200, json={"results": results}, request=httpx.Request("GET", url))

    monkeypatch.setattr(web_search.httpx, "get", get)
    monkeypatch.setattr(web_search, "_fetch", lambda url: (pages or {}).get(url, ""))
    return calls


def test_search_reads_pages_and_skips_videos(monkeypatch):
    calls = _searx(monkeypatch, [
        {"url": "https://www.youtube.com/watch?v=1", "title": "Vidéo", "content": "Une vidéo sur la Kaaba"},
        {"url": "https://fr.wikipedia.org/wiki/Kaaba", "title": "Kaaba — Wikipédia", "content": "La Kaaba..."},
        {"url": "https://fr.wikipedia.org/wiki/Mecque", "title": "La Mecque", "content": "Même site"},
        {"url": "https://exemple.sn/kaaba", "title": "Histoire", "content": "Ibrahim et Ismaël bâtirent la Kaaba."},
    ], pages={"https://fr.wikipedia.org/wiki/Kaaba": PAGE})
    found = web_search.search("Qui a construit la Kaaba ?", "wo")
    assert [f.domain for f in found] == ["fr.wikipedia.org", "exemple.sn"]
    assert "construite par Abraham" in found[0].text  # read from the page
    assert found[1].text == "Ibrahim et Ismaël bâtirent la Kaaba."  # page not read: the snippet
    url, params = calls[0]
    assert url == "http://searxng:8080/search"
    assert params["format"] == "json" and params["language"] == "fr" and "islam" in params["q"]


def test_search_off_or_down_gives_nothing(monkeypatch):
    assert web_search.search("Kaaba", "fr") == []  # no NAFAR_ASSISTANT_SEARCH_URL
    monkeypatch.setattr(get_settings(), "assistant_search_url", "http://searxng:8080")

    def down(*a, **kw):
        raise httpx.ConnectError("refused")

    monkeypatch.setattr(web_search.httpx, "get", down)
    assert web_search.search("Kaaba", "fr") == []


def test_local_assistant_answers_from_the_web_with_sources(client, monkeypatch):
    _searx(monkeypatch, [{"url": "https://fr.wikipedia.org/wiki/Kaaba", "title": "Kaaba — Wikipédia",
                          "content": ""}], pages={"https://fr.wikipedia.org/wiki/Kaaba": PAGE})
    monkeypatch.setattr(get_settings(), "assistant_ollama_url", "http://ollama:11434")
    seen = []

    def chat(url, json=None, timeout=None):
        seen.append(json)
        return httpx.Response(200, json={"message": {"content": "La Kaaba a été construite par Abraham et son fils Ismaël."}},
                              request=httpx.Request("POST", url))

    monkeypatch.setattr(assistant.httpx, "post", chat)
    u = make_user()
    r = client.post("/assistant/ask", headers=u.h, json={"question": "Qui a construit la Kaaba ?"})
    assert r.status_code == 200, r.text
    assert r.json()["sources"] == [{"title": "Kaaba — Wikipédia", "url": "https://fr.wikipedia.org/wiki/Kaaba"}]
    prompt = seen[0]["messages"][1]["content"]
    assert "Web pages found" in prompt and "[fr.wikipedia.org]" in prompt and "construite par Abraham" in prompt
