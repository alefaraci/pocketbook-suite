"""The items of a feed and of a site's page: what the choice is made from.

An item is {"id", "source", "outlet", "lang", "hint", "own", "url", "title", "summary",
"time"}: `id` is the first 16 hex digits of the sha256 of `url`, `source` and `outlet` the
source's id and name, `hint` its theme or None, `time` seconds since the epoch, UTC.

Feeds and pages come from sites nobody vouches for. They are only ever read from the bytes
`fetch` downloaded: feedparser is handed a stream, never a string, because it fetches an
address or opens a file name by itself. Titles and summaries come out as plain text, titles
without the hour some pages put before them (titles.py), and addresses only as whole http(s)
ones. `collect` records a source that fails, and goes on.
"""
import calendar
import codecs
import hashlib
import io
import re
import unicodedata
from html.parser import HTMLParser
from urllib.parse import unquote, urljoin, urlsplit, urlunsplit

import feedparser

from . import fetch, titles

MAX_SUMMARY = 300
MAX_TITLE = 300
MAX_URL = 2000
MAX_SEEN = 500  # addresses remembered for a source, and looked at in one page or feed
FIRST_READ = 5  # links a site gives the first time it is read
MIN_LINK_TEXT = 25
TRACKING = ("fbclid", "gclid")
FEED_TYPES = ("application/rss+xml", "application/atom+xml")
SKIPPED = ("script", "style", "template", "noscript")  # their content is not text
YEAR = re.compile(r"/20\d\d/")
EXTENSION = re.compile(r"\.[a-z0-9]{1,5}$", re.IGNORECASE)
LETTER = re.compile(r"[^\W\d_]")
CHARSET = re.compile(rb"""<meta[^>]+charset\s*=\s*["']?\s*([A-Za-z0-9_.:-]{1,40})""",
                     re.IGNORECASE)
CHARSET_ZONE = 4096  # where a <meta> declaring the charset is looked for
# The encodings a page may declare, as codecs.lookup names them: text encodings only, each
# decoding any bytes in linear time. A page can name any codec Python has, and some are
# not for text or take minutes over a page (punycode): no other is ever used.
TEXT_ENCODINGS = frozenset(
    ["utf-8", "ascii", "koi8-r", "koi8-u", "mac-roman", "shift_jis", "cp932", "euc_jp",
     "iso2022_jp", "gb2312", "gbk", "gb18030", "big5", "cp950", "euc_kr", "cp949"]
    + ["iso8859-%d" % n for n in range(1, 17) if n != 12]
    + ["cp%d" % n for n in range(1250, 1259)])
FALLBACK = "cp1252"  # what browsers read an undeclared page that is not UTF-8 as
# Read as browsers read them: as Windows-1252, which has the curly quotes and the dashes
# that pages declared in these two are written with all the same
AS_FALLBACK = ("iso8859-1", "ascii")
# A page is UTF-8 when it has at least this many well-formed characters outside ASCII for
# each byte that is not UTF-8: a stray byte in a page of accented letters does not make
# every one of them come out as two wrong characters.
UTF8_RATIO = 4


class NotAFeed(ValueError):
    """`entries` was given something that is not RSS or Atom: a page, an empty answer."""


def _plain(text):
    return not any(c.isspace() or unicodedata.category(c) == "Cc" for c in text)


def _tracking(pair):
    name = unquote(pair.partition("=")[0]).lower()
    return name.startswith("utm_") or name in TRACKING


def clean_url(url, base):
    """`url` made whole against `base`, if it is http(s) with a host and no user or password;
    without its fragment and without utm_*, fbclid and gclid; the host in lowercase. None
    for anything else, and for a link to `base` itself ("#top")."""
    if not isinstance(url, str):
        return None
    url = url.strip()
    if not url or url.startswith("#") or len(url) > MAX_URL or not _plain(url):
        return None
    try:
        if isinstance(base, str) and base:
            url = urljoin(base.strip(), url)
        parts = urlsplit(url)
        _ = parts.port  # raises ValueError for a port that is not a number
    except ValueError:
        return None
    if parts.scheme not in ("http", "https") or not parts.hostname or "@" in parts.netloc:
        return None
    query = "&".join(p for p in parts.query.split("&") if p and not _tracking(p))
    url = urlunsplit((parts.scheme, parts.netloc.lower(), parts.path or "/", query, ""))
    return url if len(url) <= MAX_URL else None


class _Text(HTMLParser):
    """The text of a bit of HTML: tags gone, entities read, nothing from scripts or styles."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.skipping = 0

    def handle_starttag(self, tag, attrs):
        if tag in SKIPPED:
            self.skipping += 1

    def handle_endtag(self, tag):
        if tag in SKIPPED and self.skipping:
            self.skipping -= 1

    def handle_data(self, data):
        if not self.skipping:
            self.parts.append(data)


def _squeeze(text):
    """Control characters and runs of white space become one space."""
    text = "".join(" " if unicodedata.category(c) == "Cc" else c for c in text)
    return " ".join(text.split())


def _text(html):
    """Plain text from a bit of HTML, on one line."""
    if not isinstance(html, str) or not html:
        return ""
    parser = _Text()
    parser.feed(html)
    parser.close()
    return _squeeze("".join(parser.parts))


def _cut(text, limit):
    """`text` in at most `limit` characters, cut at a space where it can be, with "…"."""
    if len(text) <= limit:
        return text
    head = text[:limit - 1]
    if " " in head:
        head = head.rsplit(" ", 1)[0]
    return head.rstrip(" ,;:.-") + "…"


def _title(text):
    """Text on one line as a title: without the hour before it, then cut to MAX_TITLE."""
    return _cut(titles.without_hour(text), MAX_TITLE)


def _item(source, url, title, summary, when):
    return {
        "id": hashlib.sha256(url.encode("utf-8")).hexdigest()[:16],
        "source": source["id"],
        "outlet": source["name"],
        "lang": source["lang"],
        "hint": source.get("theme"),
        "own": source["own"],
        "url": url,
        "title": title,
        "summary": summary,
        "time": when,
    }


def _time(entry, now):
    """When the entry came out: `published`, else `updated`, else `now`; never after `now`."""
    for key in ("published_parsed", "updated_parsed"):
        parsed = dict.get(entry, key)  # not entry.get: it maps a missing key to another
        if parsed:
            try:
                return min(calendar.timegm(parsed), now)
            except (TypeError, ValueError, OverflowError):
                continue
    return now


def _summary(entry):
    text = entry.get("summary")
    if not text:
        for content in entry.get("content") or ():
            text = content.get("value")
            if text:
                break
    return _cut(_text(text), MAX_SUMMARY)


def _newest(items, limit):
    """The most recent first, each address once, at most `limit`."""
    items = sorted(items, key=lambda item: -item["time"])  # stable: the feed's order on ties
    out, urls = [], set()
    for item in items:
        if item["url"] not in urls:
            urls.add(item["url"])
            out.append(item)
            if len(out) == limit:
                break
    return out


def entries(source, body, now, config, base_url=None):
    """The items of the feed `body` (RSS or Atom, as bytes) from the last `window_hours`,
    the most recent first, at most `max_per_source`. Relative links are made whole against
    `base_url` (the address the feed came from), or the source's address. NotAFeed if
    `body` is not a feed; an entry without a title or a usable link is left out."""
    return _entries(source, body, now, config, base_url)[:config["max_per_source"]]


def _entries(source, body, now, config, base_url):
    """`entries` without the limit of `max_per_source`: at most MAX_SEEN."""
    base = base_url or source["url"]
    parsed = feedparser.parse(io.BytesIO(body), response_headers={"content-location": base})
    if not parsed.get("version") and not parsed.get("entries"):
        raise NotAFeed("not_a_feed")
    oldest = now - config["window_hours"] * 3600
    found = []
    for entry in parsed.entries:
        url = clean_url(entry.get("link"), base)
        title = _title(_text(entry.get("title")))
        when = _time(entry, now)
        if url and title and when >= oldest:
            found.append(_item(source, url, title, _summary(entry), when))
    return _newest(found, MAX_SEEN)


class _Page(HTMLParser):
    """The links of a page, as (href, text), and the hrefs of the feeds it declares."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.anchors = []
        self.feeds = []
        self.href = None
        self.parts = []
        self.skipping = 0

    def _close_anchor(self):
        if self.href is not None:
            self.anchors.append((self.href, "".join(self.parts)))
        self.href, self.parts = None, []

    def handle_starttag(self, tag, attrs):
        attrs = {name: value or "" for name, value in attrs}
        if tag in SKIPPED:
            self.skipping += 1
        elif tag == "a":
            self._close_anchor()  # an <a> is never inside another
            if "href" in attrs:
                self.href = attrs["href"]
        elif tag == "link":
            rels = attrs.get("rel", "").lower().split()
            kind = attrs.get("type", "").split(";")[0].strip().lower()
            if "alternate" in rels and kind in FEED_TYPES and attrs.get("href"):
                self.feeds.append(attrs["href"])

    def handle_startendtag(self, tag, attrs):
        if tag not in SKIPPED:
            self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag in SKIPPED and self.skipping:
            self.skipping -= 1
        elif tag == "a":
            self._close_anchor()

    def handle_data(self, data):
        if self.href is not None and not self.skipping:
            self.parts.append(data)

    def close(self):
        super().close()
        self._close_anchor()


def decode(body):
    """(text, encoding): a page as text. It is UTF-8 if all of it is, or nearly all of it
    (UTF8_RATIO; what is not becomes "\ufffd"); else it is in the charset its <meta>
    declares when that is in TEXT_ENCODINGS (ISO-8859-1 and ASCII read as Windows-1252),
    else in Windows-1252. Never an error, and never a codec the page chose."""
    try:
        return body.decode("utf-8"), "utf-8"
    except UnicodeDecodeError:
        pass
    text = body.decode("utf-8", "replace")
    broken = text.count("\ufffd") - body.count("\ufffd".encode("utf-8"))
    beyond_ascii = len(text) - len(text.encode("ascii", "ignore")) - broken
    if broken * UTF8_RATIO <= beyond_ascii:
        return text, "utf-8"
    found = CHARSET.search(body[:CHARSET_ZONE])
    encoding = FALLBACK
    if found:
        try:
            name = codecs.lookup(found.group(1).decode("ascii")).name
        except LookupError:
            name = None
        if name in TEXT_ENCODINGS and name not in AS_FALLBACK:
            encoding = name
    return body.decode(encoding, "replace"), encoding


def _page(body):
    parser = _Page()
    parser.feed(decode(body)[0])
    parser.close()
    return parser


def _site(host):
    host = host.lower()
    return host[4:] if host.startswith("www.") else host


def _same_site(url, site):
    host = urlsplit(url).hostname or ""
    return host == site or host.endswith("." + site)


def _article_path(url):
    """A path with a year in it (/2026/), or whose last piece is three words or more joined
    by hyphens ("borsa-chiude-in-rialzo"): what an article's address looks like."""
    path = unquote(urlsplit(url).path)
    if YEAR.search(path):
        return True
    last = EXTENSION.sub("", path.rstrip("/").rsplit("/", 1)[-1])
    return sum(1 for word in last.split("-") if LETTER.search(word)) >= 3


def links(source, body, base_url, seen, now, config):
    """The articles a site's page (`body`, bytes, from `base_url`) links to: links to the
    same site or one of its subdomains, with at least 25 characters of text and an article's
    path, not in `seen`. The text is the title, without the hour before it (which counts in
    those 25); no summary; the time is `now`. In the page's order, each address once, at most
    `max_per_source`."""
    found = [item for item in _links(source, body, base_url, now) if item["url"] not in seen]
    return found[:config["max_per_source"]]


def _links(source, body, base_url, now):
    """`links` whatever was seen and without the limit of `max_per_source`: every article
    the page links to, at most MAX_SEEN."""
    base = clean_url(base_url, None)
    if not base:
        return []
    site = _site(urlsplit(base).hostname)
    found, urls = [], set()
    for href, text in _page(body).anchors:
        url = clean_url(href, base)
        text = _squeeze(text)
        if (not url or url == base or url in urls or len(text) < MIN_LINK_TEXT
                or not _same_site(url, site) or not _article_path(url)):
            continue
        urls.add(url)
        found.append(_item(source, url, _title(text), "", now))
        if len(found) == MAX_SEEN:
            break
    return found


def feed_links(body, base_url):
    """The addresses of the RSS and Atom feeds the page declares with <link rel="alternate">,
    whole, each once, in the page's order."""
    out = []
    for href in _page(body).feeds:
        url = clean_url(href, base_url)
        if url and url not in out:
            out.append(url)
    return out


def seen_before(state, source_id):
    """The addresses kept for a source, whatever the file held; other keys are ignored."""
    old = state.get(source_id) if isinstance(state, dict) else None
    seen = old.get("seen") if isinstance(old, dict) else None
    return [url for url in seen if isinstance(url, str)] if isinstance(seen, list) else []


def _read(source, response, seen, now, config):
    """(the items to give, every address found, None), or ([], [], failure) for an answer
    that could not be read. `seen` is what the source gave before, None if it never gave
    anything.

    A feed gives its most recent items, seen or not: each has its date. A site's link has
    none, and is taken for an article of now: so a site gives only the links it had not
    shown before, and the first time it is read only its first FIRST_READ, because the rest
    of what a page shows can be weeks old."""
    try:
        if source["kind"] == "site":
            found = _links(source, response.body, response.url, now)
            new = [item for item in found if item["url"] not in (seen or ())]
            limit = FIRST_READ if seen is None else config["max_per_source"]
        else:
            found = new = _entries(source, response.body, now, config, response.url)
            limit = config["max_per_source"]
        return new[:max(limit, 0)], [item["url"] for item in found], None
    except NotAFeed:
        return [], [], {"source": source["id"], "error": "not_a_feed"}
    except Exception as e:  # one source's bad input or a bug: that source only
        # The class only: a message can carry an address or the page's text.
        return [], [], {"source": source["id"], "error": "parse_error",
                        "what": type(e).__name__}


def collect(sources, config, get, state, now):
    """Read every source that is on, through `get` (fetch.get's signature).

    Every run downloads every source: no ETag or date is sent, so a feed that has not changed
    still gives its items of the last `window_hours`. Returns (items, failures, state).
    `failures` is [{"source": id, "error": code}] with the code a FetchError's, "http_304"
    (an answer nobody asked for), "not_a_feed" (a feed source's body is not a feed) or
    "parse_error", which also has "what": the class of the exception a parser raised. A
    source that fails gives no items, and the others go on. An address given by two sources
    stays with the first.

    A source gives at most `max_per_source` items: a feed its most recent of the last
    `window_hours`, a site the first links of its page that it had not shown before. Every
    article found in the page or the feed is remembered as seen, given or not, so what a
    site did not give at one read is not news at the next. The first time a site is read
    (the state has no address for it) it gives its first 5 links only, and the rest of the
    page is remembered as seen.

    `state` is {source id: {"seen": [addresses, at most 500]}}; what comes back is a new
    one, for the sources given: a source's entry changes only when it was read. The
    addresses found at this read are the last of the list, so one that is still in the page
    or the feed is never dropped from it; of a page or a feed only the first 500 articles
    are looked at."""
    items, failures, urls, out = [], [], set(), {}
    for source in sources:
        seen = seen_before(state, source["id"])
        if isinstance(state, dict) and source["id"] in state:
            out[source["id"]] = {"seen": seen}  # kept, unless the source is read below
        if not source["on"]:
            continue
        try:
            response = get(source["url"], config["user_agent"])
            if response.status != 200:
                raise fetch.FetchError("http_%d" % response.status)
        except fetch.FetchError as e:
            failures.append({"source": source["id"], "error": e.code})
            continue
        found, there, failure = _read(source, response, set(seen) if seen else None, now,
                                      config)
        if failure:
            failures.append(failure)
            continue
        still = set(there)
        out[source["id"]] = {
            "seen": ([url for url in seen if url not in still] + there)[-MAX_SEEN:]}
        for item in found:
            if item["url"] not in urls:
                urls.add(item["url"])
                items.append(item)
    return items, failures, out
