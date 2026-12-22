"""Web search for the assistant, free and self-hosted: SearXNG (open source metasearch, compose
profile "ai") gives results, then the best paragraphs of the first pages are read so the local model
answers from real text, not from two-line snippets.

Only public http(s) pages are fetched (no address of the server's own network), small and quickly."""

from __future__ import annotations

import ipaddress
import logging
import re
import socket
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from html.parser import HTMLParser
from urllib.parse import urlparse

import httpx

from app.config import get_settings

log = logging.getLogger("nafar.web_search")

MAX_PAGE_BYTES = 1_500_000
PAGE_TIMEOUT = 6.0
USER_AGENT = "Mozilla/5.0 (compatible; NAFAR-assistant/1.0)"

# Sites never used as sources (video and social pages carry no readable answer).
SKIP_DOMAINS = ("youtube.com", "youtu.be", "facebook.com", "instagram.com", "tiktok.com", "x.com",
                "twitter.com", "pinterest.", "amazon.", "ebay.")

_WORD = re.compile(r"[^\W\d_]{3,}", re.UNICODE)


@dataclass
class WebSource:
    title: str
    url: str
    text: str  # what the model reads: the best paragraphs of the page, or the search snippet

    @property
    def domain(self) -> str:
        host = urlparse(self.url).hostname or ""
        return host.removeprefix("www.")


def _terms(s: str) -> set[str]:
    return {w.lower()[:6] for w in _WORD.findall(s)}


def is_public_url(url: str) -> bool:
    """http(s) only, and every address of the host is public (no localhost, Docker network, metadata)."""
    p = urlparse(url)
    if p.scheme not in ("http", "https") or not p.hostname:
        return False
    try:
        infos = socket.getaddrinfo(p.hostname, p.port or (443 if p.scheme == "https" else 80))
    except OSError:
        return False
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if not ip.is_global:
            return False
    return bool(infos)


class _Text(HTMLParser):
    """Paragraph text of a page, without scripts, menus, headers and footers."""

    SKIP = {"script", "style", "noscript", "nav", "header", "footer", "aside", "form", "svg", "button"}
    BLOCK = {"p", "li", "h1", "h2", "h3", "h4", "blockquote", "dd", "td", "div", "section", "article", "br"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.depth_skip = 0
        self.parts: list[str] = []
        self.cur: list[str] = []

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.depth_skip += 1
        elif tag in self.BLOCK:
            self._flush()

    def handle_endtag(self, tag):
        if tag in self.SKIP and self.depth_skip:
            self.depth_skip -= 1
        elif tag in self.BLOCK:
            self._flush()

    def handle_data(self, data):
        if not self.depth_skip:
            self.cur.append(data)

    def _flush(self):
        text = " ".join("".join(self.cur).split())
        if text:
            self.parts.append(text)
        self.cur = []

    def paragraphs(self) -> list[str]:
        self._flush()
        return [p for p in self.parts if len(p) >= 80]


def best_paragraphs(html: str, question: str, limit_chars: int = 900) -> str:
    """The paragraphs of a page that share the most words with the question, in page order."""
    parser = _Text()
    try:
        parser.feed(html)
    except Exception:  # broken HTML: keep what was read
        pass
    paras = parser.paragraphs()
    q = _terms(question)
    scored = sorted(((len(q & _terms(p)), i, p) for i, p in enumerate(paras)), key=lambda x: (-x[0], x[1]))
    picked: list[tuple[int, str]] = []
    used = 0
    for score, i, p in scored:
        if score == 0 or used >= limit_chars:
            break
        p = p[: limit_chars - used]
        picked.append((i, p))
        used += len(p)
    return " ".join(p for _, p in sorted(picked))


def _fetch(url: str) -> str:
    if not is_public_url(url):
        return ""
    with httpx.Client(timeout=PAGE_TIMEOUT, follow_redirects=False, headers={"User-Agent": USER_AGENT}) as c:
        for _ in range(3):  # follow a few redirects by hand, checking each target
            with c.stream("GET", url) as r:
                if r.is_redirect:
                    url = str(r.url.join(r.headers.get("location", "")))
                    if not is_public_url(url):
                        return ""
                    continue
                if r.status_code != 200 or "html" not in r.headers.get("content-type", ""):
                    return ""
                body = b""
                for chunk in r.iter_bytes():
                    body += chunk
                    if len(body) > MAX_PAGE_BYTES:
                        break
                return body.decode(r.encoding or "utf-8", errors="replace")
    return ""


def search(question: str, lang: str, pages: int = 3) -> list[WebSource]:
    """Searches the web (SearXNG) and reads the first pages. Empty when search is off or fails."""
    s = get_settings()
    if not s.assistant_search_url:
        return []
    language = "fr" if lang in ("fr", "wo") else lang
    try:
        r = httpx.get(s.assistant_search_url.rstrip("/") + "/search",
                      params={"q": f"{question} islam", "format": "json", "language": language, "safesearch": 1},
                      timeout=12)
        r.raise_for_status()
        results = r.json().get("results", [])
    except (httpx.HTTPError, ValueError) as e:
        log.warning("web search failed: %s", type(e).__name__)
        return []
    found: list[WebSource] = []
    seen: set[str] = set()
    for item in results:
        url = str(item.get("url") or "")
        src = WebSource(title=str(item.get("title") or "").strip(), url=url, text=str(item.get("content") or "").strip())
        if not url.startswith(("http://", "https://")) or src.domain in seen:
            continue
        if any(d in src.domain for d in SKIP_DOMAINS):
            continue
        seen.add(src.domain)
        found.append(src)
        if len(found) == pages:
            break

    def read(src: WebSource) -> WebSource:
        try:
            text = best_paragraphs(_fetch(src.url), question)
        except (httpx.HTTPError, UnicodeError) as e:
            log.info("page not read (%s): %s", type(e).__name__, src.domain)
            text = ""
        return WebSource(src.title, src.url, text or src.text)

    with ThreadPoolExecutor(max_workers=pages) as pool:
        read_sources = list(pool.map(read, found))
    return [x for x in read_sources if x.text]
