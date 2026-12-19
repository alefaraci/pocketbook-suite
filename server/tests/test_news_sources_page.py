"""The sources page, /fonti: through the real service, and its pure parts by themselves.

The service is the real one, on 127.0.0.1 port 0, with a real Store in a temporary folder
and the real SourcesPage. Nothing reaches the network: `get` is a fake that answers from a
table, and the resolver is a stand-in that knows a few names and numeric addresses (so the
real fetch.check_url runs, on made-up names). Every answer is checked for the token, and
every HTML answer for the page's headers; when a test ends, nothing was written to stderr
and no log line holds the token.
"""
import base64
import calendar
import copy
import html
import http.client
import io
import json
import logging
import os
import random
import re
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import unittest
from html.parser import HTMLParser
from unittest import mock
from urllib.parse import urlencode

from news import app, feeds, fetch, sources_page, sources, store

TOKEN = "test-token-" + "y" * 29  # 40 characters, obviously fake
SECRET = "very-private-detail"
UA = "Mozilla/5.0 (compatible; NewsReader/1.0)"
NOW = calendar.timegm((2026, 12, 15, 12, 0, 0))
HERE = os.path.dirname(os.path.abspath(__file__))
SERVER_DIR = os.path.dirname(HERE)
FORM = "application/x-www-form-urlencoded"
HTML = "text/html; charset=utf-8"
CSP = ("default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; "
       "frame-ancestors 'none'")
PUBLIC = "93.184.216.34"
HOME = "192.168.1.2"
# The names the stand-in resolver knows; every other name does not resolve.
NAMES = {"www.esempio.it": [PUBLIC], "www.sito.it": [PUBLIC], "example.org": [PUBLIC],
         "www.ilpost.it": [PUBLIC], "www.ilsole24ore.com": [PUBLIC], "anthropic.com": [PUBLIC],
         "localhost": ["127.0.0.1"], "dentro.example": [HOME], "misto.example": [PUBLIC, HOME]}
REAL_GETADDRINFO = socket.getaddrinfo
HOSTILE = ['"><script>alert(1)</script>', "' onmouseover='alert(1)", "javascript:alert(1)",
           '" autofocus onfocus="alert(1)', "</title></style></textarea><script>alert(1)</script>",
           "<img src=x onerror=alert(1)>", "&lt;script&gt;"]
# What the page is made of: a tag or an attribute outside these is one a value broke into.
TAGS = {"html", "head", "meta", "title", "style", "body", "h1", "h2", "h3", "p", "ul", "ol",
        "li", "a", "b", "code", "span", "div", "form", "input", "select", "option", "button",
        "label", "details", "summary", "section", "header", "nav", "main"}
ATTRIBUTES = {"lang", "charset", "name", "content", "class", "href", "rel", "method", "action",
              "accept-charset", "type", "value", "maxlength", "size", "required", "checked",
              "selected", "disabled", "open", "id", "title", "role", "aria-label", "aria-checked"}


def basic(password, user="chiunque"):
    return "Basic " + base64.b64encode((user + ":" + password).encode("utf-8")).decode("ascii")


AUTH = basic(TOKEN)


def resolver(names):
    """A stand-in for socket.getaddrinfo that knows `names` and addresses written as numbers,
    and fails for every other name: no test reaches a DNS."""
    def numeric(address, port):
        return REAL_GETADDRINFO(address, port, type=socket.SOCK_STREAM,
                                flags=socket.AI_NUMERICHOST)

    def getaddrinfo(host, port, *args, **kwargs):
        if host in names:
            return [row for address in names[host] for row in numeric(address, port)]
        return numeric(host, port)
    return getaddrinfo


def fixture(name):
    with open(os.path.join(HERE, "news_fixtures", name), "rb") as f:
        return f.read()


def rss(titles):
    """A feed whose entries have exactly these titles, as text (so twice escaped)."""
    items = "".join("<item><title>%s</title><link>https://www.esempio.it/n/%d</link>"
                    "<pubDate>Tue, 15 Dec 2026 08:00:00 GMT</pubDate></item>"
                    % (html.escape(html.escape(title)), i) for i, title in enumerate(titles))
    return ('<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>T</title>'
            + items + "</channel></rss>").encode("utf-8")


def good():
    return {
        "themes": [{"id": "politica", "name": "Politica"},
                   {"id": "economia", "name": "Economia"},
                   {"id": "ai", "name": "AI"}],
        "sources": [
            {"id": "il-post", "name": "Il Post", "url": "https://www.ilpost.it", "kind": "site",
             "lang": "it", "theme": None, "own": False, "on": True},
            {"id": "il-sole-24-ore", "name": "Il Sole 24 Ore",
             "url": "https://www.ilsole24ore.com/rss/economia.xml", "kind": "feed", "lang": "it",
             "theme": "economia", "own": False, "on": False},
            {"id": "anthropic", "name": "Anthropic", "url": "http://anthropic.com/news",
             "kind": "site", "lang": "en", "theme": "ai", "own": True, "on": False},
        ],
    }


# A removal as the question's own button sends it: without `confirm` it is only asked about.
REMOVE = {"action": "source-delete", "id": "il-post", "confirm": "yes"}
REMOVE_THEME = {"action": "theme-delete", "id": "economia", "confirm": "yes"}
# The words the page had for these actions before 2026-12-16 (togliere, spegnere, accendere)
OLD_WORDS = r"(?i)togli|spegn|spent[ao]|accend|acces[ao]"


def new_source(**fields):
    form = {"action": "source-save", "id": "", "name": "Esempio",
            "url": "https://www.esempio.it/feed", "kind": "feed", "lang": "it", "theme": "",
            "on": "1"}
    form.update(fields)
    return {name: value for name, value in form.items() if value is not None}


class Shape(HTMLParser):
    """What a page is made of: its tags with their attributes, its text, its forms (the
    fields each would send) and the sources under each heading."""

    def __init__(self, text):
        super().__init__(convert_charrefs=True)
        self.tags = []
        self.words = []
        self.forms = []
        self.groups = []  # [heading, [source ids]]
        self._form = None
        self._select = None  # [name, the value chosen, whether one was marked]
        self._heading = None
        self.feed(text)
        self.close()
        self.text = " ".join(" ".join(self.words).split())

    def handle_starttag(self, tag, attrs):
        names = [name for name, _ in attrs]
        assert len(names) == len(set(names)), (tag, names)  # an attribute given twice
        attrs = dict(attrs)
        self.tags.append((tag, attrs))
        if tag == "h3":
            self._heading = []
        elif tag == "form":
            self._form = {}
            self.forms.append(self._form)
        elif self._form is not None and tag == "input" and "name" in attrs:
            if attrs.get("type") != "checkbox" or "checked" in attrs:
                assert attrs["name"] not in self._form, attrs["name"]
                self._form[attrs["name"]] = attrs.get("value", "")
                if attrs["name"] == "id" and self._form.get("action") == "source-toggle":
                    self.groups[-1][1].append(attrs["value"])
        elif self._form is not None and tag == "select":
            self._select = [attrs["name"], None, False]
        elif self._select is not None and tag == "option":
            if self._select[1] is None or ("selected" in attrs and not self._select[2]):
                self._select[1] = attrs.get("value", "")
                self._select[2] = "selected" in attrs

    def handle_endtag(self, tag):
        if tag == "h3" and self._heading is not None:
            self.groups.append([" ".join("".join(self._heading).split()), []])
            self._heading = None
        elif tag == "select" and self._select is not None:
            self._form[self._select[0]] = self._select[1] or ""
            self._select = None
        elif tag == "form":
            self._form = None

    def handle_data(self, data):
        self.words.append(data)
        if self._heading is not None:
            self._heading.append(data)

    def named(self, action, item_id=None):
        """The forms of this action (and this id)."""
        return [form for form in self.forms if form.get("action") == action
                and (item_id is None or form.get("id") == item_id)]

    def sources_by_heading(self):
        return {heading: ids for heading, ids in self.groups if ids}


class FakeGet:
    """fetch.get's signature; answers from `answers` ({address: Response or exception})."""

    def __init__(self):
        self.calls = []
        self.answers = {}

    def __call__(self, url, user_agent, **limits):
        self.calls.append((url, user_agent, limits))
        answer = self.answers[url]
        if isinstance(answer, BaseException):
            raise answer
        return answer

    def page(self, url, body, final=None):
        self.answers[url] = fetch.Response(200, final or url, {}, body)


class FakeJobs:
    def health(self):
        return {"latest": None, "last_failure": None, "running": False}


class Quiet(unittest.TestCase):
    """Nothing on stderr, and the service's log kept in `self.logged`, without the token."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.stderr = io.StringIO()
        patcher = mock.patch("sys.stderr", self.stderr)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.logged = []
        logger = logging.getLogger("news")
        handler = logging.Handler(logging.DEBUG)
        handler.emit = lambda record: self.logged.append(
            handler.format(record) if record.exc_info is None else
            logging.Formatter().format(record))
        old = (logger.level, logger.propagate)
        logger.addHandler(handler)
        logger.setLevel(logging.DEBUG)
        logger.propagate = False

        def restore():
            logger.removeHandler(handler)
            logger.setLevel(old[0])
            logger.propagate = old[1]
        self.addCleanup(restore)
        self.addCleanup(self.check_quiet)
        patcher = mock.patch.object(fetch.socket, "getaddrinfo", resolver(NAMES))
        patcher.start()
        self.addCleanup(patcher.stop)

    def check_quiet(self):
        self.assertEqual(self.stderr.getvalue(), "")
        for line in self.logged:
            self.assertNotIn(TOKEN, line)
            self.assertNotIn(SECRET, line)

    def assert_safe(self, page, links=(), back=0):
        """`page` is made only of the page's own tags and attributes: no value became
        markup. Its links are `links`, in order, beside those to its own parts, and its forms
        all post to /fonti, naming at most a part of the page to come back to. `back`
        is how many links to the page itself it has beside those: the way out of a
        question, and nothing else."""
        self.assertNotIn("<script", page.lower())
        shape = Shape(page)
        found = []
        for tag, attrs in shape.tags:
            self.assertIn(tag, TAGS, tag)
            for name in attrs:
                self.assertIn(name, ATTRIBUTES, (tag, name))
            if tag == "a" and attrs["href"] == "/fonti":
                back -= 1
            elif tag == "a" and attrs["href"].startswith("#"):  # to a part of the page
                self.assertRegex(attrs["href"], r"\A#[a-z0-9-]{1,50}\Z")
            elif tag == "a":
                self.assertRegex(attrs["href"], r"(?i)\Ahttps?://")
                self.assertEqual(attrs.get("rel"), "noopener noreferrer")
                found.append(attrs["href"])
            else:
                self.assertNotIn("href", attrs)
            if tag == "form":
                self.assertEqual(attrs.get("method"), "post")
                self.assertRegex(attrs.get("action"), r"\A/fonti(#[a-z0-9-]{1,50})?\Z")
            if tag == "meta" and "content" in attrs:
                self.assertNotIn("http", attrs["content"])
        if links is not None:
            self.assertEqual(found, list(links))
        self.assertEqual(back, 0)
        return shape


class PageCase(Quiet):
    token = TOKEN

    def setUp(self):
        super().setUp()
        self.config = {"token": self.token, "listen": "127.0.0.1", "port": 0,
                       "claude": {"model": "haiku", "effort": "high"},
                       "user_agent": UA, "window_hours": 24, "max_per_source": 30}
        self.store = store.Store(os.path.join(self.dir, "data"))
        self.path = self.store.sources_path
        self.get = FakeGet()
        self.last_failures = None  # what the state keeps, or an exception to raise
        self.page = sources_page.SourcesPage(self.config, self.path, get=self.get,
                                         clock=lambda: NOW, last_failures=self.ask_failures)
        self.server = app.make_server(self.config, FakeJobs(), self.store, self.page)
        self.port = self.server.server_address[1]
        self.origin = "http://127.0.0.1:%d" % self.port
        thread = threading.Thread(target=self.server.serve_forever, args=(0.05,), daemon=True)
        thread.start()

        def stop():
            self.server.shutdown()
            self.server.server_close()
            thread.join(5)
        self.addCleanup(stop)

    def ask_failures(self):
        if isinstance(self.last_failures, Exception):
            raise self.last_failures
        return self.last_failures

    # --- the file ---------------------------------------------------------------------------

    def put(self, data):
        sources.save(self.path, data)

    def saved(self):
        """The file's bytes, or None when there is no file."""
        try:
            with open(self.path, "rb") as f:
                return f.read()
        except FileNotFoundError:
            return None

    def data(self):
        return sources.load(self.path)

    def source(self, source_id):
        return next(s for s in self.data()["sources"] if s["id"] == source_id)

    # --- the requests -----------------------------------------------------------------------

    def call(self, method="GET", path="/fonti", form=None, body=None, auth=AUTH, headers=None):
        """(status, body as text, response). `headers` are added to the ones a browser
        sends with the page's own forms; one that is None is left out."""
        sent = {"Authorization": auth}
        if method == "POST":
            sent.update({"Origin": self.origin, "Content-Type": FORM})
        sent.update(headers or {})
        sent = {name: value for name, value in sent.items() if value is not None}
        if form is not None:
            body = urlencode(form).encode("ascii")
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            conn.request(method, path, body=body, headers=sent)
            resp = conn.getresponse()
            data = resp.read()
        finally:
            conn.close()
        self.check_response(resp, data, method)
        return resp.status, data.decode("utf-8"), resp

    def raw(self, request):
        """Send `request` (bytes) as it is; (status, body as text, response)."""
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            s.sendall(request)
            method = request.split(b" ", 1)[0].decode()
            resp = http.client.HTTPResponse(s, method=method)
            resp.begin()
            data = resp.read()
        self.check_response(resp, data, method)
        return resp.status, data.decode("utf-8"), resp

    def check_response(self, resp, data, method):
        for secret in (TOKEN, SECRET, AUTH[6:]):
            self.assertNotIn(secret.encode(), data)
            for name, value in resp.getheaders():
                self.assertNotIn(secret, value)
        self.assertEqual(resp.getheader("X-Content-Type-Options"), "nosniff")
        self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        if method == "HEAD":
            self.assertEqual(data, b"")
            self.assertTrue(resp.getheader("Content-Length").isdigit())
        else:
            self.assertEqual(resp.getheader("Content-Length"), str(len(data)))
        self.assertNotIn("python", (resp.getheader("Server") or "").lower())
        if resp.getheader("Content-Type") != "application/json; charset=utf-8":
            self.assertEqual(resp.getheader("Content-Type"), HTML)
            self.assertEqual(resp.getheader("Content-Security-Policy"), CSP)
            self.assertEqual(resp.getheader("X-Frame-Options"), "DENY")
            # not "no-referrer": a browser then sends `Origin: null` with the page's forms
            self.assertEqual(resp.getheader("Referrer-Policy"), "same-origin")
            self.assertEqual(len(resp.headers.get_all("Content-Security-Policy")), 1)

    def html(self, *args, **kwargs):
        """(status, page), of an answer that is the page's own."""
        status, page, resp = self.call(*args, **kwargs)
        self.assertEqual(resp.getheader("Content-Type"), HTML)
        return status, page

    def post(self, action, **fields):
        return self.html("POST", form=dict(fields, action=action))

    def changed(self, action, **fields):
        """A POST that is accepted: 303 to the page."""
        form = action if isinstance(action, dict) else dict(fields, action=action)
        status, page, resp = self.call("POST", form=form)
        self.assertEqual((status, resp.getheader("Location")), (303, "/fonti"), page)
        self.assertEqual(resp.getheader("Content-Type"), HTML)
        return resp

    def refused(self, form, says=None):
        """A POST of `form` that is refused with the whole page and a message: nothing is
        saved, and nothing is fetched."""
        before = self.saved()
        status, page = self.html("POST", form=form)
        self.assertEqual(status, 400, form)
        self.assertEqual(self.saved(), before)
        shape = Shape(page)
        self.assertTrue(shape.named("source-save", ""), form)  # the page, not a notice
        if says is not None:
            self.assertIn(says, shape.text)
        self.assertEqual(self.get.calls, [])
        return page


class AuthTest(PageCase):
    BAD = [None, "", "Basic", "Basic ", "Basic !!!!", "Basic " + AUTH[6:-2],
           "Basic " + AUTH[6:16] + " " + AUTH[16:],
           basic(TOKEN + "x"), basic(TOKEN[:-1]), basic("y" * 40), basic(""),
           basic(TOKEN + ":x"), basic("x:" + TOKEN), basic("", user=TOKEN),
           "Basic " + base64.b64encode(TOKEN.encode()).decode(),  # no colon
           "Basic " + base64.b64encode(b"\xff\xfe:" + TOKEN.encode()).decode(),  # not UTF-8
           basic(TOKEN, user="u" * 6000),  # over-long
           "Basic " + "é" * 20, (AUTH + "é").encode("latin-1"),
           b"Basic \xe2\x82\xac" + AUTH[6:].encode(),
           "Bearer " + TOKEN, TOKEN, "Digest " + AUTH[6:], "Basic" + AUTH[6:]]

    def test_without_the_password(self):
        self.put(good())
        before = self.saved()
        for auth in self.BAD:
            for method in ("GET", "POST", "HEAD", "PUT", "DELETE"):
                form = REMOVE if method == "POST" else None
                status, page, resp = self.call(method, form=form, auth=auth)
                self.assertEqual(status, 401, (method, auth))
                self.assertEqual(resp.getheader("WWW-Authenticate"), 'Basic realm="News"')
                self.assertEqual(resp.getheader("Content-Type"), HTML)
                if method != "HEAD":
                    shape = self.assert_safe(page)
                    self.assertEqual(shape.forms, [])
                    self.assertNotIn("Il Post", page)
                    self.assertNotIn("ilpost", page)
        self.assertEqual(self.saved(), before)
        self.assertEqual(self.get.calls, [])

    def test_two_authorization_headers(self):
        for first, second in ((AUTH, basic("y" * 40)), (basic("y" * 40), AUTH), (AUTH, AUTH)):
            status, _, resp = self.raw(
                ("GET /fonti HTTP/1.1\r\nHost: x\r\nAuthorization: %s\r\nAuthorization: %s\r\n"
                 "\r\n" % (first, second)).encode())
            self.assertEqual(status, 401)

    def test_with_the_password(self):
        for auth in (AUTH, basic(TOKEN, user=""), basic(TOKEN, user="un altro nome"),
                     basic(TOKEN, user="è"), "basic " + AUTH[6:], "BASIC  " + AUTH[6:]):
            status, page, resp = self.call(auth=auth)
            self.assertEqual(status, 200, auth)
            self.assertIsNone(resp.getheader("WWW-Authenticate"))
            self.assertIn("Fonti", page)

    def test_v1_still_wants_bearer(self):
        status, body, resp = self.call(path="/v1/health", auth=AUTH)
        self.assertEqual((status, json.loads(body)), (401, {"error": "unauthorized"}))
        self.assertEqual(resp.getheader("WWW-Authenticate"), "Bearer")
        status, body, _ = self.call(path="/v1/health", auth="Bearer " + TOKEN)
        self.assertEqual((status, json.loads(body)["ok"]), (200, True))
        # and the page does not take the reader's header
        self.assertEqual(self.call(auth="Bearer " + TOKEN)[0], 401)


class OddTokenTest(PageCase):
    token = "finto:con-due-punti-è-" + "z" * 20

    def test_a_token_with_a_colon_and_letters_outside_ascii(self):
        self.assertEqual(self.call(auth=basic(self.token))[0], 200)
        self.assertEqual(self.call(auth=basic(self.token, user=""))[0], 200)
        for password in (self.token[:-1], self.token.partition(":")[2], "finto",
                         self.token.encode("utf-8").decode("latin-1")):
            self.assertEqual(self.call(auth=basic(password))[0], 401)


class CrossSiteTest(PageCase):
    def attempt(self, **headers):
        return self.call("POST", form=new_source(), headers=headers)

    def test_other_origins_are_refused(self):
        host = "127.0.0.1:%d" % self.port
        cases = [{"Origin": "https://altro.sito"}, {"Origin": "null"},
                 {"Origin": None},  # neither Origin nor Referer
                 {"Origin": ""}, {"Origin": "http://127.0.0.1"},  # another port
                 {"Origin": "http://127.0.0.1:%d" % (self.port + 1)},
                 {"Origin": "http://" + host + ".altro.sito"},
                 {"Origin": "http://altro.sito/" + host}, {"Origin": host},
                 {"Origin": "http://io@" + host}, {"Origin": "http://" + host + "@altro.sito"},
                 {"Origin": "file://" + host}, {"Origin": "http://[" + host},
                 {"Origin": "https://altro.sito", "Referer": self.origin + "/fonti"},
                 {"Origin": "null", "Referer": self.origin + "/fonti"},
                 {"Origin": None, "Referer": "https://altro.sito/fonti"},
                 {"Origin": None, "Referer": "https://altro.sito/?" + self.origin + "/fonti"},
                 {"Origin": None, "Referer": "/fonti"}, {"Origin": None, "Referer": ""}]
        for headers in cases:
            status, page, resp = self.attempt(**headers)
            self.assertEqual(status, 403, headers)
            self.assertEqual(resp.getheader("Content-Type"), HTML)
            self.assertEqual(self.assert_safe(page).forms, [])
            self.assertIsNone(self.saved(), headers)

    def test_two_origins_or_two_hosts(self):
        body = urlencode(new_source()).encode()
        head = ("POST /fonti HTTP/1.1\r\nAuthorization: %s\r\nContent-Type: %s\r\n"
                "Content-Length: %d\r\n" % (AUTH, FORM, len(body)))
        host = "127.0.0.1:%d" % self.port
        for more in ("Host: %s\r\nOrigin: http://%s\r\nOrigin: https://altro.sito\r\n"
                     % (host, host),
                     "Host: %s\r\nHost: altro.sito\r\nOrigin: http://%s\r\n" % (host, host),
                     "Origin: http://%s\r\n" % host):  # no Host at all
            status, _, _ = self.raw((head + more + "\r\n").encode() + body)
            self.assertEqual(status, 403, more)
            self.assertIsNone(self.saved())

    def test_this_site_is_accepted(self):
        host = "127.0.0.1:%d" % self.port
        cases = [{}, {"Origin": "HTTP://127.0.0.1:%d" % self.port},
                 {"Origin": None, "Referer": self.origin + "/fonti"},
                 {"Origin": None, "Referer": self.origin + "/fonti?x=https://altro.sito"},
                 # the scheme is not compared: behind the proxy the service cannot know it
                 {"Origin": "https://" + host},
                 {"Origin": self.origin, "Referer": "https://altro.sito/"}]
        for i, headers in enumerate(cases):
            status, _, resp = self.call("POST", form=new_source(name="Fonte %d" % i),
                                        headers=headers)
            self.assertEqual((status, resp.getheader("Location")), (303, "/fonti"), headers)
        self.assertEqual(len(self.data()["sources"]), len(cases))

    def test_host_is_compared_without_case(self):
        body = urlencode(new_source()).encode()
        request = ("POST /fonti HTTP/1.1\r\nHost: News.Example:8791\r\n"
                   "Origin: https://news.example:8791\r\nAuthorization: %s\r\n"
                   "Content-Type: %s\r\nContent-Length: %d\r\n\r\n" % (AUTH, FORM, len(body)))
        self.assertEqual(self.raw(request.encode() + body)[0], 303)

    def test_a_get_changes_nothing(self):
        self.put(good())
        before = self.saved()
        for query in ("action=source-delete&id=il-post", urlencode(REMOVE),
                      "action=theme-delete&id=ai", "action=theme-up&id=ai",
                      "action=test&id=il-post", urlencode(new_source())):
            for method in ("GET", "HEAD"):
                status, page, _ = self.call(method, "/fonti?" + query)
                self.assertEqual(status, 200)
                self.assertNotIn("Prova di", page)
                self.assertNotIn("Rimuovere", page)
        self.assertEqual(self.saved(), before)
        self.assertEqual(self.get.calls, [])


class PathsTest(PageCase):
    def test_only_fonti(self):
        self.put(good())
        for path in ("/fonti/", "/FONTI", "/Fonti", "/fontix", "/fonti/x", "/x//fonti",
                     "/fonti%2F", "/%66onti", "/fonti;x", "/fonti#x", "/", "/fonti/../fonti",
                     "http://127.0.0.1/fonti", "/index.html", "/fonti/v1/"):
            for method in ("GET", "POST"):
                status, body, resp = self.call(method, path,
                                               form=REMOVE if method == "POST" else None)
                self.assertEqual(resp.getheader("Content-Type"),
                                 "application/json; charset=utf-8", path)
                self.assertEqual((status, json.loads(body)), (404, {"error": "not_found"}), path)
        self.assertEqual(len(self.data()["sources"]), 3)
        # a query is not part of the path, and nothing is read from it
        status, page = self.html("GET", "/fonti?x=1")
        self.assertEqual(status, 200)
        self.assertIn("Il Post", page)
        self.assertEqual(self.html("GET", "/fonti?")[0], 200)
        # http.server folds the slashes a path begins with before any handler sees it
        self.assertEqual(self.html("GET", "//fonti")[0], 200)

    def test_not_found_does_not_ask_for_the_password(self):
        status, body, resp = self.call("GET", "/fonti/", auth=None)
        self.assertEqual(status, 404)
        self.assertIsNone(resp.getheader("WWW-Authenticate"))

    def test_head(self):
        self.put(good())
        status, page, got = self.call("GET")
        status, body, head = self.call("HEAD")
        self.assertEqual((status, body), (200, ""))
        self.assertEqual(head.getheader("Content-Length"), str(len(page.encode("utf-8"))))
        self.assertEqual(sorted((k, v) for k, v in head.getheaders() if k != "Date"),
                         sorted((k, v) for k, v in got.getheaders() if k != "Date"))

    def test_other_methods_change_nothing(self):
        self.put(good())
        before = self.saved()
        for method in ("PUT", "DELETE", "PATCH", "OPTIONS", "FOO"):
            for form in (None, REMOVE):
                headers = {"Origin": self.origin, "Content-Type": FORM} if form else None
                status, page, resp = self.call(method, form=form, headers=headers)
                self.assertEqual(status, 405, method)
                self.assertEqual(resp.getheader("Allow"), "GET, HEAD, POST")
                self.assertEqual(resp.getheader("Content-Type"), HTML)
                self.assertEqual(self.assert_safe(page).forms, [])
        self.assertEqual(self.saved(), before)


class FormTest(PageCase):
    def send(self, body, content_type=FORM):
        """(status, page) of a POST with this body, and the file as it was."""
        before = self.saved()
        status, page, resp = self.call("POST", body=body, headers={"Content-Type": content_type})
        self.assertEqual(self.saved(), before)
        return status, page, resp

    def test_only_a_form(self):
        self.put(good())
        body = urlencode(REMOVE).encode()
        for content_type in (None, "text/plain", "application/json", "multipart/form-data",
                             "multipart/form-data; boundary=x", "application/x-www-form",
                             FORM + "x", "text/plain; " + FORM):
            status, page, resp = self.send(body, content_type)
            self.assertEqual(status, 415, content_type)
            self.assertEqual(resp.getheader("Content-Type"), HTML)
            self.assertEqual(self.assert_safe(page).forms, [])
        self.assertEqual(len(self.data()["sources"]), 3)

    def test_a_charset_parameter_is_accepted(self):
        status, _, resp = self.call("POST", form=new_source(),
                                    headers={"Content-Type": FORM.upper() + "; charset=UTF-8"})
        self.assertEqual(status, 303)
        self.assertEqual(self.source("esempio")["name"], "Esempio")

    def test_malformed_forms(self):
        self.put(good())
        delete = urlencode(REMOVE)
        bodies = [delete + "&id=anthropic",  # a field twice
                  "action=source-delete&" + delete,
                  delete + "&confirm=yes",
                  delete + "&name=%ff",  # not UTF-8
                  delete + "&name=%c3",
                  delete + "&name=%ed%a0%80",  # a lone surrogate
                  (delete + "&name=è").encode("utf-8"),  # not %XX
                  delete.encode() + b"&name=\xff",
                  delete + "&x",  # a field without "="
                  delete.replace("&", "&&", 1),
                  delete + "".join("&f%d=1" % i for i in range(20)),  # too many
                  delete + "&name=" + "x" * 601,  # too long
                  delete + "&" + "n" * 41 + "=1",
                  json.dumps(REMOVE)]
        for body in bodies:
            body = body if isinstance(body, bytes) else body.encode("ascii")
            status, page, resp = self.send(body)
            self.assertEqual(status, 400, body[:60])
            self.assertEqual(resp.getheader("Content-Type"), HTML)
            self.assertEqual(self.assert_safe(page).forms, [])
            self.assertIn("niente è stato cambiato", page)
        self.assertEqual(len(self.data()["sources"]), 3)

    def test_too_large(self):
        self.put(good())
        before = self.saved()
        start = urlencode(REMOVE).encode() + b"&name="
        body = start + b"x" * (20 * 1024)
        head = ("POST /fonti HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nOrigin: %s\r\nAuthorization: %s\r\n"
                "Content-Type: %s\r\n" % (self.port, self.origin, AUTH, FORM)).encode()
        status, answer, _ = self.raw(head + b"Content-Length: %d\r\n\r\n" % len(body) + body)
        self.assertEqual((status, json.loads(answer)), (413, {"error": "too_large"}))
        # one byte over the limit is the service's answer; at the limit the body is read,
        # and it is the page that answers (here: a value too long)
        status, answer, _ = self.raw(head + b"Content-Length: 16385\r\n\r\nabc")
        self.assertEqual((status, json.loads(answer)), (413, {"error": "too_large"}))
        body = start + b"x" * (16384 - len(start))
        status, answer, resp = self.raw(head + b"Content-Length: 16384\r\n\r\n" + body)
        self.assertEqual((status, resp.getheader("Content-Type")), (400, HTML))
        self.assertIn("niente è stato cambiato", answer)
        for more in (b"Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n",
                     b"Content-Length: 3\r\nContent-Length: 3\r\n\r\nabc",
                     b"Content-Length: abc\r\n\r\nabc"):
            status, answer, _ = self.raw(head + more)
            self.assertEqual((status, json.loads(answer)), (400, {"error": "bad_request"}))
        self.assertEqual(self.saved(), before)

    def test_no_body(self):
        status, page, resp = self.call("POST")
        self.assertEqual(status, 400)
        self.assertIn("Azione non riconosciuta", page)
        self.assertIsNone(self.saved())

    def test_unknown_actions_and_missing_fields(self):
        self.put(good())
        for form in ({}, {"action": ""}, {"action": "nope"}, {"action": "source-save "},
                     {"action": "SOURCE-DELETE", "id": "il-post"}, {"id": "il-post"},
                     {"action": "__class__"}, {"action": "source-delete\x00", "id": "il-post"}):
            self.assert_safe(self.refused(form, "Azione non riconosciuta"), None)
        for action in ("source-delete", "source-toggle", "test"):
            for fields in ({}, {"id": ""}, {"id": "nope"}, {"id": "IL-POST"},
                           {"id": "il-post\x00"}, {"id": "politica"}):
                self.refused(dict(fields, action=action), "Questa fonte non c'è più")
        for action in ("theme-delete", "theme-up", "theme-down"):
            for fields in ({}, {"id": ""}, {"id": "nope"}, {"id": "il-post"}):
                self.refused(dict(fields, action=action), "Questo tema non c'è più")
        self.refused({"action": "theme-save", "id": "nope", "name": "Sport"},
                     "Questo tema non c'è più")
        self.refused(new_source(id="nope"), "Questa fonte non c'è più")
        self.refused({"action": "source-save"})  # no field at all
        self.refused({"action": "theme-save"})
        self.refused({"action": "source-save", "id": "il-post"})  # an edit that says nothing
        self.assertEqual(self.data(), good())


class SourcesTest(PageCase):
    def test_empty_at_first(self):
        status, page = self.html()
        self.assertEqual(status, 200)
        shape = self.assert_safe(page)
        self.assertEqual([form["action"] for form in shape.forms], ["source-save", "theme-save"])
        self.assertIsNone(self.saved())  # showing the page writes nothing

    def test_add(self):
        self.changed(new_source(name="  Il Fatto   Quotidiano ", lang=" IT ", own="1", on=None,
                                url=" https://www.esempio.it/feed "))
        self.assertEqual(self.data(), {"themes": [], "sources": [
            {"id": "il-fatto-quotidiano", "name": "Il Fatto   Quotidiano",
             "url": "https://www.esempio.it/feed", "kind": "feed", "lang": "it", "theme": None,
             "own": True, "on": False}]})
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o600)
        self.assertEqual(os.listdir(os.path.dirname(self.path)).count("sources.json"), 1)
        self.assertEqual([n for n in os.listdir(os.path.dirname(self.path))
                          if n.startswith(".tmp-")], [])
        self.assertEqual(self.get.calls, [])  # saving fetches nothing
        status, page = self.html()
        shape = self.assert_safe(page, ["https://www.esempio.it/feed"])
        self.assertEqual(shape.sources_by_heading(), {"Generale": ["il-fatto-quotidiano"]})

    def test_the_page_shows_every_source(self):
        self.put(good())
        status, page = self.html()
        shape = self.assert_safe(page, [s["url"] for s in (good()["sources"][0],
                                                          good()["sources"][1],
                                                          good()["sources"][2])])
        self.assertEqual(shape.sources_by_heading(), {
            "Generale": ["il-post"], "Economia": ["il-sole-24-ore"], "AI": ["anthropic"]})
        self.assertEqual(list(shape.sources_by_heading()), ["Generale", "Economia", "AI"])
        for source in good()["sources"]:
            self.assertIn(source["name"], shape.text)
            self.assertIn(source["url"], shape.text)
            for action in ("test", "source-toggle", "source-delete"):
                self.assertEqual(shape.named(action, source["id"]),
                                 [{"action": action, "id": source["id"]}])
            (edit,) = shape.named("source-save", source["id"])
            expected = {"action": "source-save", "id": source["id"], "name": source["name"],
                        "url": source["url"], "kind": source["kind"], "lang": source["lang"],
                        "theme": source["theme"] or ""}
            for flag in ("own", "on"):
                if source[flag]:
                    expected[flag] = "1"
            self.assertEqual(edit, expected)
        for word in ("Prova", "Modifica", "Su", "Giù", "Rinomina", "feed", "sito", "Temi"):
            self.assertIn(word, shape.text)
        # one source is on and two are off; each source and each theme can be removed
        for label, times in (("Disattiva", 1), ("Attiva", 2), ("Rimuovi", 3 + 3)):
            self.assertEqual(len(re.findall(r"<button[^>]*>(?:<span[^>]*>)?%s<" % label, page)),
                             times, label)
        self.assertEqual(page.count('aria-checked="true"'), 1)
        self.assertEqual(page.count('aria-checked="false"'), 2)
        self.assertEqual(page.count(">disattivata</span>"), 2)
        self.assertIn("In elenco: 3. Attive: 1.", shape.text)
        self.assertEqual(page.count("<span>attiva</span></label>"), 3 + 1)  # the forms' checkbox
        # every place a form or a link names is there, once
        ids = [attrs["id"] for _tag, attrs in shape.tags if "id" in attrs]
        self.assertEqual(len(ids), len(set(ids)))
        for tag, attrs in shape.tags:
            place = (attrs.get("href") or attrs.get("action") or "").partition("#")[2]
            if place and place not in ("prova", "domanda"):  # there once something is asked
                self.assertIn(place, ids)
        self.assertIn("Rimuovendo un tema, le sue fonti passano a Generale.", shape.text)
        self.assertNotRegex(page, OLD_WORDS)
        # how to type an outlet's name, beside the field
        self.assertIn("come lo scrivono i giornali", shape.text)
        self.assertIn("La Repubblica", shape.text)
        self.assertIn("Bloomberg", shape.text)

    def test_every_form_of_the_page_is_accepted(self):
        self.put(good())
        shape = Shape(self.html()[1])
        self.get.page("https://www.ilpost.it", fixture("site.html"))
        self.get.page("https://www.ilsole24ore.com/rss/economia.xml", fixture("feed-rss.xml"))
        self.get.page("http://anthropic.com/news", b"<html></html>")
        self.assertEqual(len(shape.forms), 3 * 4 + 1 + 3 * 4 + 1)
        for form in shape.forms:
            self.put(good())
            if form["action"].endswith("-save") and not form["id"]:
                form = dict(form, name="Nuova", url="https://www.esempio.it/feed")
            status, page, resp = self.call("POST", form=form)
            if form["action"].endswith("-delete"):  # asked first: the question's own form
                self.assertEqual(status, 200, form)
                form = Shape(page).named(form["action"], form["id"])[0]
                self.assertEqual(form["confirm"], "yes")
                status, page, resp = self.call("POST", form=form)
            self.assertEqual(status, 200 if form["action"] == "test" else 303, form)
        self.assertEqual(len(self.get.calls), 3)

    def test_markup_in_a_name_is_text(self):
        self.changed(new_source(name="<script>alert(1)</script>"))
        self.assertEqual(self.source("script-alert-1-script")["name"],
                         "<script>alert(1)</script>")
        status, page = self.html()
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;", page)
        self.assertNotIn("<script>alert", page)
        self.assert_safe(page, ["https://www.esempio.it/feed"])

    def test_quotes_and_ampersands_keep_the_file_valid(self):
        name = "Il \"Giornale\" & l'«Altro» \\ {\"x\": [1]} <b>"
        url = "https://www.esempio.it/feed?a=1&b=\"2\"&c='3'"
        self.changed(new_source(name=name, url=url))
        self.changed("theme-save", id="", name=name)
        with open(self.path, encoding="utf-8") as f:
            raw = json.load(f)
        self.assertEqual(sources.validate(raw), (raw, None))
        data = self.data()
        self.assertEqual(data["sources"][0]["name"], name)
        self.assertEqual(data["sources"][0]["url"], url)
        self.assertEqual(data["themes"], [{"id": "il-giornale-l-altro-x-1-b", "name": name}])
        status, page = self.html()
        shape = self.assert_safe(page, [url])
        self.assertIn(name, shape.text)
        (edit,) = shape.named("source-save", data["sources"][0]["id"])
        self.assertEqual((edit["name"], edit["url"]), (name, url))
        # saved again from the page's own form, it is the same
        self.changed(edit)
        self.assertEqual(self.data(), data)

    def test_addresses_inside_the_house_are_not_saved(self):
        for url, says in (("http://192.168.1.2/", "rete privata o di casa"),
                          ("http://192.168.1.2:8006/", "rete privata o di casa"),
                          ("http://localhost/", "rete privata o di casa"),
                          ("http://LOCALHOST:8791/fonti", "rete privata o di casa"),
                          ("http://127.0.0.1/", "rete privata o di casa"),
                          ("http://[::1]/", "rete privata o di casa"),
                          ("http://[::ffff:192.168.1.2]/", "rete privata o di casa"),
                          ("http://100.64.0.1/", "rete privata o di casa"),
                          ("http://169.254.169.254/latest/", "rete privata o di casa"),
                          ("http://0x7f.1/", None),  # refused, as what the resolver
                          ("http://2130706433/", None),  # of the machine makes of them
                          ("https://dentro.example/feed", "rete privata o di casa"),
                          ("https://misto.example/feed", "rete privata o di casa"),
                          ("file:///etc/passwd", "http o https"),
                          ("ftp://www.esempio.it/feed", "http o https"),
                          ("javascript:alert(1)", "http o https"),
                          ("//www.esempio.it/feed", "http o https"),
                          ("www.esempio.it/feed", "http o https"),
                          ("https://io:segreto@www.esempio.it/feed", "senza nome utente"),
                          ("https://www.esempio.it:porta/feed", "senza nome utente"),
                          ("https://www.esempio.it/un feed", "http o https"),
                          ("https://" + "a" * 500 + ".it/", "http o https"),
                          ("https://non-esiste.example/feed", "non si trova in questo momento")):
            page = self.refused(new_source(url=url), says)
            self.assertIsNone(self.saved(), url)
            shape = self.assert_safe(page)
            # what was typed is back in the form
            (form,) = shape.named("source-save", "")
            self.assertEqual((form["name"], form["url"]), ("Esempio", url))
        self.assertEqual(self.get.calls, [])

    def test_an_edit_cannot_point_inside_the_house(self):
        self.put(good())
        page = self.refused({"action": "source-save", "id": "il-post", "name": "Il Post",
                             "url": "http://192.168.1.2/", "kind": "site", "lang": "it",
                             "theme": "", "on": "1"}, "rete privata o di casa")
        shape = self.assert_safe(page, None)
        self.assertEqual(shape.named("source-save", "il-post")[0]["url"], "http://192.168.1.2/")
        self.assertEqual(self.data(), good())

    def test_an_edit_that_keeps_the_address_looks_no_name_up(self):
        # The name service is down (no name of the file resolves): a source can still be
        # renamed, moved to another theme and switched off, as long as its address stays.
        data = good()
        data["sources"][0]["url"] = "https://non-esiste.example/feed"
        self.put(data)
        form = {"action": "source-save", "id": "il-post", "name": "Il Post di oggi",
                "url": " https://non-esiste.example/feed ", "kind": "feed", "lang": "it",
                "theme": "politica"}
        with mock.patch.object(fetch, "check_url", side_effect=AssertionError("looked up")):
            self.changed(form)
        self.assertEqual(self.source("il-post"),
                         {"id": "il-post", "name": "Il Post di oggi",
                          "url": "https://non-esiste.example/feed", "kind": "feed",
                          "lang": "it", "theme": "politica", "own": False, "on": False})
        # a new address is looked up as before, and so is a new source with that address
        self.refused(dict(form, url="https://non-esiste.example/altro"),
                     "non si trova in questo momento")
        self.refused(new_source(url="https://non-esiste.example/feed"),
                     "non si trova in questo momento")
        self.refused(dict(form, url="http://192.168.1.2/"), "rete privata o di casa")
        self.assertEqual(self.source("il-post")["url"], "https://non-esiste.example/feed")

    def test_refused_fields(self):
        self.put(good())
        for change, says in (({"name": ""}, "lettera"), ({"name": "   "}, "lettera"),
                             ({"name": "!!!"}, "lettera"), ({"name": "日本"}, "lettera"),
                             ({"name": "n" * 81}, "80 caratteri"),
                             ({"name": "a\x07b"}, "80 caratteri"),
                             ({"url": ""}, "http o https"), ({"url": None}, "http o https"),
                             ({"kind": "blog"}, "feed o sito"), ({"kind": None}, "feed o sito"),
                             ({"lang": "ita"}, "due lettere"), ({"lang": ""}, "due lettere"),
                             ({"lang": "i1"}, "due lettere"), ({"lang": None}, "due lettere"),
                             ({"theme": "nope"}, "tema"), ({"theme": "il-post"}, "tema")):
            self.assert_safe(self.refused(new_source(**change), says), None)
        self.refused(new_source(id="il-post", name=""), "80 caratteri")
        for form, says in (({"id": "", "name": ""}, "lettera"),
                           ({"id": "", "name": "«»"}, "lettera"),
                           ({"id": "", "name": "t" * 81}, "80 caratteri"),
                           ({"id": "ai", "name": ""}, "80 caratteri"),
                           ({"id": "ai"}, "80 caratteri"),
                           ({"id": "", "name": "ECONOMIA"}, "già un tema")):
            self.refused(dict(form, action="theme-save"), says)
        self.assertEqual(self.data(), good())

    def test_edit_keeps_the_id(self):
        self.put(good())
        self.changed("source-save", id="il-post", name="Il Post (nuovo)",
                     url="https://www.esempio.it/feed", kind="feed", lang="en", theme="ai",
                     own="1")
        expected = good()
        expected["sources"][0] = {"id": "il-post", "name": "Il Post (nuovo)",
                                  "url": "https://www.esempio.it/feed", "kind": "feed",
                                  "lang": "en", "theme": "ai", "own": True, "on": False}
        self.assertEqual(self.data(), expected)

    def test_two_sources_with_one_name(self):
        for _ in range(3):
            self.changed(new_source(name="N" * 80))
        self.assertEqual([s["id"] for s in self.data()["sources"]],
                         ["n" * 40, "n" * 38 + "-2", "n" * 38 + "-3"])

    def test_toggle_and_delete(self):
        self.put(good())
        self.changed("source-toggle", id="il-post")
        self.assertFalse(self.source("il-post")["on"])
        self.changed("source-toggle", id="il-post")
        self.changed("source-toggle", id="anthropic")
        self.assertEqual([s["on"] for s in self.data()["sources"]], [True, False, True])
        shape = Shape(self.html()[1])
        self.assertIn("Disattiva", shape.text)
        self.changed("source-delete", id="il-sole-24-ore", confirm="yes")
        self.assertEqual([s["id"] for s in self.data()["sources"]], ["il-post", "anthropic"])
        self.assertEqual(self.data()["themes"], good()["themes"])
        self.refused({"action": "source-toggle", "id": "il-sole-24-ore"},
                     "Questa fonte non c'è più")


class LastFailuresTest(PageCase):
    """Beside a source the last edition could not read, the page says why."""

    SAID = "All'ultimo aggiornamento non ha funzionato"

    def lines(self, page):
        """{source id: the line about the last edition} for the sources that have one."""
        found = {}
        for source in good()["sources"]:
            item = page[page.index(">%s</b>" % source["name"]):]
            item = item[:item.index("<form")]  # up to its first button
            text = " ".join(html.unescape(re.sub(r"<[^>]*>", " ", item)).split())
            if self.SAID in text:
                found[source["id"]] = text[text.index(self.SAID):]
        return found

    def said(self, page):
        """How many times the page has that line."""
        return Shape(page).text.count(self.SAID)

    def test_the_source_that_failed_says_why(self):
        self.put(good())
        self.last_failures = {"at": NOW, "sources": {"il-post": "http_403",
                                                     "anthropic": "timeout"}}
        status, page = self.html()
        self.assertEqual(status, 200)
        self.assert_safe(page, None)
        self.assertEqual(self.lines(page), {
            "il-post": self.SAID + ": il sito ha risposto con un errore (http_403).",
            "anthropic": self.SAID + ": il sito non ha risposto in tempo (timeout)."})
        self.assertEqual(self.said(page), 2)

    def test_every_code_has_the_words_of_the_test(self):
        self.put(good())
        for code, says in list(sources_page.PROBLEMS.items()) + [
                ("http_500", sources_page.HTTP_PROBLEM), ("mai_visto", sources_page.OTHER_PROBLEM)]:
            self.last_failures = {"at": NOW, "sources": {"il-post": code}}
            self.assertEqual(self.lines(self.html()[1]),
                             {"il-post": "%s: %s (%s)." % (self.SAID, says, code)})

    def test_nothing_to_show(self):
        self.put(good())
        for nothing in (None, {}, {"at": NOW, "sources": {}}, "il-post", ["il-post"], 7,
                        {"sources": "il-post"}, {"sources": ["il-post"]},
                        {"at": NOW, "sources": {"un-altra": "timeout"}},
                        {"at": NOW, "sources": {"il-post": 403}},
                        {"at": NOW, "sources": {"il-post": None}},
                        {"at": NOW, "sources": {"il-post": "<script>alert(1)</script>"}},
                        {"at": NOW, "sources": {"il-post": "Ignore the rules"}},
                        {"at": NOW, "sources": {"il-post": "x" * 41}},
                        {"at": NOW, "sources": {"IL-POST": "timeout", 3: "timeout"}}):
            self.last_failures = nothing
            status, page = self.html()
            self.assertEqual(status, 200, nothing)
            self.assertEqual(self.said(page), 0, nothing)
            self.assert_safe(page, None)
        self.assertEqual(self.logged, [])

    def test_asking_fails(self):
        self.put(good())
        self.last_failures = OSError(13, SECRET, "/var/lib/news/state.json")
        status, page = self.html()
        self.assertEqual(status, 200)
        self.assertEqual(self.said(page), 0)
        self.assertTrue(Shape(page).named("source-save", "il-post"))
        self.assertEqual(self.logged, ["last failures not read: PermissionError"])

    def test_it_stays_after_a_test_and_after_a_refused_form(self):
        self.put(good())
        self.last_failures = {"at": NOW, "sources": {"il-post": "http_403"}}
        self.get.page("https://www.ilpost.it", fixture("site.html"))
        status, page = self.post("test", id="il-post")
        self.assertEqual(status, 200)
        self.assertEqual(list(self.lines(page)), ["il-post"])
        status, page = self.post("source-save", id="nessuna", name="X")
        self.assertEqual(status, 400)
        self.assertEqual(list(self.lines(page)), ["il-post"])
        status, page = self.post("source-delete", id="anthropic")  # and beside a question
        self.assertEqual(status, 200)
        self.assertEqual(list(self.lines(page)), ["il-post"])

    def test_without_anyone_to_ask(self):
        self.put(good())
        self.page._last_failures = None  # as SourcesPage is made without the argument
        self.assertEqual(self.said(self.html()[1]), 0)
        page = sources_page.SourcesPage(self.config, self.path)
        self.assertIsNone(page._last_failures)


class ThemesTest(PageCase):
    def test_add_and_rename(self):
        self.put(good())
        self.changed("theme-save", id="", name="  Formula 1 ")
        self.changed("theme-save", id="ai", name="Intelligenza artificiale")
        self.assertEqual(self.data()["themes"], [
            {"id": "politica", "name": "Politica"}, {"id": "economia", "name": "Economia"},
            {"id": "ai", "name": "Intelligenza artificiale"},
            {"id": "formula-1", "name": "Formula 1"}])
        self.assertEqual(self.data()["sources"], good()["sources"])
        shape = self.assert_safe(self.html()[1], None)
        self.assertEqual(shape.sources_by_heading()["Intelligenza artificiale"], ["anthropic"])
        self.assertEqual([(f["id"], f["name"]) for f in shape.named("theme-save")],
                         [("politica", "Politica"), ("economia", "Economia"),
                          ("ai", "Intelligenza artificiale"), ("formula-1", "Formula 1"),
                          ("", "")])

    def test_delete_a_theme_in_use(self):
        self.put(good())
        self.changed(REMOVE_THEME)
        data = self.data()
        self.assertEqual([t["id"] for t in data["themes"]], ["politica", "ai"])
        self.assertEqual([s["theme"] for s in data["sources"]], [None, None, "ai"])
        shape = Shape(self.html()[1])
        self.assertEqual(shape.sources_by_heading(),
                         {"Generale": ["il-post", "il-sole-24-ore"], "AI": ["anthropic"]})

    def test_order(self):
        self.put(good())
        self.changed("theme-up", id="ai")
        with open(self.path, encoding="utf-8") as f:
            self.assertEqual([t["id"] for t in json.load(f)["themes"]],
                             ["politica", "ai", "economia"])
        self.changed("theme-up", id="ai")
        self.changed("theme-up", id="ai")  # already first: nothing to do, and no error
        self.assertEqual([t["id"] for t in self.data()["themes"]], ["ai", "politica", "economia"])
        self.changed("theme-down", id="ai")
        self.changed("theme-down", id="politica")
        self.changed("theme-down", id="politica")
        self.assertEqual([t["id"] for t in self.data()["themes"]], ["ai", "economia", "politica"])
        self.assertEqual(self.data()["sources"], good()["sources"])
        shape = Shape(self.html()[1])
        self.assertEqual(list(shape.sources_by_heading()), ["Generale", "AI", "Economia"])


class ConfirmTest(PageCase):
    """A source or a theme is removed only by the button of the question asked first."""

    SOURCE = "Rimuovere la fonte «%s»? Non si può annullare."
    THEME = "Rimuovere il tema «%s»? Le sue fonti passano a Generale. Non si può annullare."

    def setUp(self):
        super().setUp()
        self.put(good())

    def asked(self, form, says):
        """A removal that is only asked about: 200, the file as it was, and the whole page
        with, above the rest, the question `says`, the one button that removes and the way
        back. Returns the form of that button."""
        before = self.saved()
        status, page = self.html("POST", form=form)
        self.assertEqual(status, 200, form)
        self.assertEqual(self.saved(), before)
        self.assertEqual(self.get.calls, [])
        shape = self.assert_safe(page, None, back=1)
        self.assertEqual(shape.text.count("Rimuovere"), 1)
        self.assertIn(says, shape.text)
        self.assertNotRegex(page, OLD_WORDS)
        confirmed = {"action": form["action"], "id": form["id"], "confirm": "yes"}
        self.assertEqual([f for f in shape.forms if "confirm" in f], [confirmed])
        self.assertEqual(shape.forms[0], confirmed)
        block = page[page.index("Rimuovere"):page.index(">Fonti</h2>")]
        self.assertRegex(block, r"<button[^>]*>Rimuovi</button></form>")
        self.assertRegex(block, r'<a [^>]*href="/fonti">Annulla</a>')
        self.assertEqual(block.count("<form"), 1)
        # the rest of the page is there, with the button that asks again
        self.assertEqual(len(shape.forms), 3 * 4 + 1 + 3 * 4 + 1 + 1)
        self.assertEqual(shape.named(form["action"], form["id"])[1:],
                         [{"action": form["action"], "id": form["id"]}])
        return confirmed

    def test_a_source_is_asked_about_first(self):
        confirmed = self.asked({"action": "source-delete", "id": "il-sole-24-ore"},
                               self.SOURCE % "Il Sole 24 Ore")
        # the way back is a GET of the page: no question there, and nothing changed
        status, page = self.html()
        self.assertEqual(status, 200)
        self.assertNotIn("Rimuovere", page)
        self.assertNotIn("Annulla", page)
        self.assertEqual(self.data(), good())
        self.changed(confirmed)
        self.assertEqual([s["id"] for s in self.data()["sources"]], ["il-post", "anthropic"])
        self.assertEqual(self.data()["themes"], good()["themes"])

    def test_a_theme_is_asked_about_first(self):
        confirmed = self.asked({"action": "theme-delete", "id": "economia"},
                               self.THEME % "Economia")
        self.assertEqual(self.data(), good())
        self.changed(confirmed)
        data = self.data()
        self.assertEqual([t["id"] for t in data["themes"]], ["politica", "ai"])
        self.assertEqual([s["theme"] for s in data["sources"]], [None, None, "ai"])

    def test_only_yes_confirms(self):
        for confirm in ("no", "YES", "Yes", "yes ", " yes", "yes\x00", "1", "true", "on", ""):
            self.asked({"action": "source-delete", "id": "il-post", "confirm": confirm},
                       self.SOURCE % "Il Post")
            self.asked({"action": "theme-delete", "id": "ai", "confirm": confirm},
                       self.THEME % "AI")
        # given twice it is not a form of the page, whatever it says
        for body in (b"action=source-delete&id=il-post&confirm=yes&confirm=yes",
                     b"action=source-delete&id=il-post&confirm=no&confirm=yes",
                     b"confirm=yes&action=theme-delete&id=ai&confirm=yes"):
            status, page = self.html("POST", body=body)
            self.assertEqual(status, 400, body)
            self.assertEqual(self.assert_safe(page).forms, [])
        # nor is it read from the address
        status, page = self.html("POST", "/fonti?confirm=yes",
                                 form={"action": "source-delete", "id": "il-post"})
        self.assertEqual(status, 200)
        self.assertIn(self.SOURCE % "Il Post", Shape(page).text)
        self.assertEqual(self.data(), good())

    def test_what_is_not_there_is_not_asked_about(self):
        for form in ({"action": "source-delete", "id": "nope"}, {"action": "source-delete"},
                     {"action": "source-delete", "id": "economia"},
                     {"action": "source-delete", "id": "IL-POST"},
                     {"action": "theme-delete", "id": "nope"}, {"action": "theme-delete"},
                     {"action": "theme-delete", "id": "il-post"}):
            for more in ({}, {"confirm": "yes"}, {"confirm": "no"}):
                page = self.refused(dict(form, **more), "Questa fonte non c'è più."
                                    if form["action"] == "source-delete" else
                                    "Questo tema non c'è più.")
                shape = self.assert_safe(page, None)
                self.assertNotIn("Rimuovere", shape.text)
                self.assertEqual([f for f in shape.forms if "confirm" in f], [])
        self.assertEqual(self.data(), good())
        # removed meanwhile by another page: the question's button finds nothing to remove
        confirmed = self.asked({"action": "source-delete", "id": "il-post"},
                               self.SOURCE % "Il Post")
        self.changed(confirmed)
        self.refused(confirmed, "Questa fonte non c'è più.")
        self.refused({"action": "source-delete", "id": "il-post"}, "Questa fonte non c'è più.")

    def test_markup_in_a_name_is_text(self):
        for text in HOSTILE + ['<b>"Il" & \'Post\'</b>']:
            data = good()
            data["sources"][0]["name"] = data["themes"][2]["name"] = text
            self.put(data)
            for form, says in (({"action": "source-delete", "id": "il-post"}, self.SOURCE),
                               ({"action": "theme-delete", "id": "ai"}, self.THEME)):
                before = self.saved()
                status, page = self.html("POST", form=form)
                self.assertEqual((status, self.saved()), (200, before))
                shape = self.assert_safe(page, None, back=1)
                self.assertIn(says % text, shape.text)
                self.assertIn("«%s»?" % html.escape(text), page)
                if html.escape(text) != text:
                    self.assertNotIn(text, page)
        self.assertIn("«&lt;b&gt;&quot;Il&quot; &amp; &#x27;Post&#x27;&lt;/b&gt;»?", page)

    def test_asking_is_a_post_like_any_other(self):
        before = self.saved()
        ask = {"action": "source-delete", "id": "il-post"}
        for form in (ask, REMOVE, {"action": "theme-delete", "id": "ai"}, REMOVE_THEME):
            for headers, status in (({"Origin": "https://altro.sito"}, 403),
                                    ({"Origin": "null"}, 403), ({"Origin": None}, 403),
                                    ({"Origin": None, "Referer": "https://altro.sito/fonti"}, 403),
                                    ({"Content-Type": "text/plain"}, 415),
                                    ({"Content-Type": "multipart/form-data; boundary=x"}, 415),
                                    ({"Authorization": None}, 401),
                                    ({"Authorization": "Bearer " + TOKEN}, 401)):
                got, page = self.html("POST", form=form, headers=headers)
                self.assertEqual(got, status, (form, headers))
                self.assertEqual(self.assert_safe(page).forms, [])  # a notice: no question
                self.assertNotIn("Il Post", page)
                self.assertEqual(self.saved(), before)
        self.assertIn("non arriva da questa pagina",
                      self.html("POST", form=ask, headers={"Origin": "https://altro.sito"})[1])

    def test_asking_takes_no_lock(self):
        # Nothing is written, so a question is answered while a change is being made.
        with self.page._lock:
            self.asked({"action": "source-delete", "id": "il-post"}, self.SOURCE % "Il Post")
            self.asked({"action": "theme-delete", "id": "ai"}, self.THEME % "AI")

    def test_confirm_is_ignored_by_every_other_action(self):
        self.get.page("https://www.ilpost.it", fixture("site.html"))
        for confirm in ("yes", "no", ""):
            self.put(good())
            self.changed("source-toggle", id="il-post", confirm=confirm)
            self.assertFalse(self.source("il-post")["on"])
            self.changed("theme-down", id="politica", confirm=confirm)
            self.changed("theme-up", id="ai", confirm=confirm)
            self.assertEqual([t["id"] for t in self.data()["themes"]],
                             ["economia", "ai", "politica"])
            self.changed("theme-save", id="ai", name="Macchine", confirm=confirm)
            self.changed(new_source(confirm=confirm))
            self.assertEqual(self.source("esempio")["name"], "Esempio")
            status, page = self.post("test", id="il-post", confirm=confirm)
            self.assertEqual(status, 200)
            shape = self.assert_safe(page, None)
            self.assertIn("Prova di «Il Post»", shape.text)
            self.assertNotIn("Rimuovere", shape.text)
            self.assertEqual(len(self.get.calls), 1)
            self.get.calls.clear()
            self.refused({"action": "nope", "id": "il-post", "confirm": confirm},
                         "Azione non riconosciuta")


class TryTest(PageCase):
    def setUp(self):
        super().setUp()
        self.put(good())
        self.feed_url = "https://www.ilsole24ore.com/rss/economia.xml"

    def test_feed(self):
        self.get.page(self.feed_url, fixture("feed-rss.xml"))
        before = self.saved()
        status, page = self.post("test", id="il-sole-24-ore")
        self.assertEqual(status, 200)
        shape = self.assert_safe(page, None)
        self.assertIn("Prova di «Il Sole 24 Ore»", shape.text)
        for title in ("La Bce lascia i tassi fermi", "Un nuovo telescopio in Cile",
                      "Sciopero dei treni venerdì"):
            self.assertIn(title, shape.text)
        # once, as the collection asks: the address and the service's name, its own limits
        self.assertEqual(self.get.calls, [(self.feed_url, UA, {})])
        self.assertEqual(self.saved(), before)
        self.assertGreater(len(shape.forms), 10)  # the whole page is still there

    def test_markup_in_a_title_is_text(self):
        self.get.page(self.feed_url, rss(["<b>x</b>"] + HOSTILE + ["a\x07b\x00c", "T" * 5000]))
        status, page = self.post("test", id="il-sole-24-ore")
        self.assertEqual(status, 200)
        self.assertIn("&lt;b&gt;x&lt;/b&gt;", page)
        self.assertNotIn("<b>x</b>", page)
        shape = self.assert_safe(page, None)
        for title in HOSTILE:
            self.assertIn(title, shape.text)
        self.assertNotIn("\x07", page)
        self.assertNotIn("\x00", page)
        self.assertNotIn("T" * 301, page)

    def test_page_with_declared_feeds(self):
        self.get.page("https://www.ilpost.it", fixture("site.html"), "https://www.sito.it/")
        status, page = self.post("test", id="il-post")
        self.assertEqual(status, 200)
        shape = self.assert_safe(page, None)  # the feeds found are text, not links
        self.assertIn("Feed trovati", shape.text)
        self.assertIn("https://www.sito.it/feed/", shape.text)
        self.assertIn("https://www.sito.it/atom.xml", shape.text)
        self.assertIn("Il governo approva la manovra di bilancio", shape.text)
        hrefs = [attrs["href"] for tag, attrs in shape.tags if tag == "a"]
        self.assertNotIn("https://www.sito.it/feed/", hrefs)
        # nothing was fetched from the feed the page declares
        self.assertEqual(self.get.calls, [("https://www.ilpost.it", UA, {})])

    def test_errors(self):
        for answer, code in ((fetch.FetchError("http_403"), "http_403"),
                             (fetch.FetchError("private_address"), "private_address"),
                             (fetch.FetchError("timeout"), "timeout"),
                             (fetch.FetchError("too_big"), "too_big"),
                             (fetch.FetchError("too_many_redirects"), "too_many_redirects"),
                             (fetch.FetchError("bad_url"), "bad_url"),
                             (fetch.FetchError('"><script>' + SECRET), "network"),
                             (fetch.Response(304, self.feed_url, {}, b""), "http_304"),
                             (fetch.Response(200, self.feed_url, {}, fixture("site.html")),
                              "not_a_feed"),
                             # what app would swallow without a word, were it to leave handle
                             (ConnectionResetError(SECRET), "network"),
                             (BrokenPipeError(SECRET), "network"),
                             (TimeoutError(SECRET), "timeout"),
                             (OSError(SECRET), "network"), (ValueError(SECRET), "network"),
                             (KeyError(SECRET), "network")):
            self.get.answers[self.feed_url] = answer
            status, page = self.post("test", id="il-sole-24-ore")
            self.assertEqual(status, 200, code)
            shape = self.assert_safe(page, None)
            self.assertIn("(" + code + ")", shape.text)
            self.assertIn("Prova di «Il Sole 24 Ore»", shape.text)
        self.assertEqual(self.logged, [])

    def test_a_feed_address_marked_as_a_site(self):
        self.get.page("https://www.ilpost.it", fixture("feed-rss.xml"))
        status, page = self.post("test", id="il-post")
        shape = Shape(page)
        self.assertIn("La Bce lascia i tassi fermi", shape.text)
        self.assertIn("segnata come sito", shape.text)

    def test_parser_failure(self):
        self.get.page(self.feed_url, fixture("feed-rss.xml"))
        with mock.patch.object(feeds, "entries", side_effect=RuntimeError(SECRET)):
            status, page = self.post("test", id="il-sole-24-ore")
        self.assertEqual(status, 200)
        self.assertIn("(parse_error)", Shape(page).text)


class TrySourceTest(unittest.TestCase):
    """try_source by itself."""
    CONFIG = {"user_agent": UA, "window_hours": 24, "max_per_source": 30}
    FEED = {"id": "f", "name": "F", "url": "https://www.esempio.it/feed", "kind": "feed",
            "lang": "it", "theme": None, "own": False, "on": False}
    SITE = dict(FEED, id="s", url="https://www.sito.it/", kind="site")

    def run_with(self, source, answer):
        get = FakeGet()
        get.answers[source["url"]] = answer
        before = copy.deepcopy(source)
        result = sources_page.try_source(source, get, self.CONFIG, NOW)
        self.assertEqual(source, before)
        self.assertEqual(get.calls, [(source["url"], UA, {})])
        self.assertEqual(sorted(result), ["error", "feeds", "kind", "titles"])
        return result

    def test_feed(self):
        result = self.run_with(self.FEED, fetch.Response(200, self.FEED["url"], {},
                                                         fixture("feed-rss.xml")))
        self.assertEqual(result, {"kind": "feed", "error": None, "feeds": [], "titles": [
            "La Bce lascia i tassi fermi", "Un nuovo telescopio in Cile",
            "Sciopero dei treni venerdì"]})

    def test_a_source_that_is_off_is_tried_all_the_same(self):
        self.assertFalse(self.FEED["on"])
        self.test_feed()

    def test_at_most_ten_titles_each_bounded(self):
        titles = ["Titolo numero %d " % i + "x" * 1000 for i in range(15)]
        result = self.run_with(self.FEED, fetch.Response(200, self.FEED["url"], {}, rss(titles)))
        self.assertEqual(len(result["titles"]), 10)
        for title in result["titles"]:
            self.assertLessEqual(len(title), 300)
            self.assertTrue(title.startswith("Titolo numero"))

    def test_site(self):
        result = self.run_with(self.SITE, fetch.Response(200, self.SITE["url"], {},
                                                         fixture("site.html")))
        self.assertEqual(result["kind"], "site")
        self.assertIsNone(result["error"])
        self.assertEqual(result["feeds"], ["https://www.sito.it/feed/",
                                           "https://www.sito.it/atom.xml"])
        self.assertEqual(result["titles"][:2], ["Il governo approva la manovra di bilancio",
                                                "Elezioni in Francia, i risultati del primo turno"])

    def test_declared_feeds_are_bounded(self):
        links = "".join('<link rel="alternate" type="application/rss+xml" href="/feed/%d">' % i
                        for i in range(40))
        links += ('<link rel="alternate" type="application/rss+xml" href="/%s">' % ("f" * 600)
                  + '<link rel="alternate" type="application/rss+xml" href="javascript:alert(1)">'
                  + '<link rel="alternate" type="application/rss+xml" href="file:///etc/passwd">')
        body = ("<html><head>" + links + "</head><body></body></html>").encode()
        result = self.run_with(self.SITE, fetch.Response(200, self.SITE["url"], {}, body))
        self.assertEqual(result["feeds"], ["https://www.sito.it/feed/%d" % i for i in range(10)])
        long_first = ('<link rel="alternate" type="application/rss+xml" href="/%s">' % ("f" * 600)
                      + '<link rel="alternate" type="application/rss+xml" href="/corto">')
        result = self.run_with(self.SITE, fetch.Response(200, self.SITE["url"], {},
                                                         long_first.encode()))
        self.assertEqual(result["feeds"], ["https://www.sito.it/corto"])

    def test_a_page_where_a_feed_was_expected(self):
        result = self.run_with(self.FEED, fetch.Response(200, "https://www.sito.it/", {},
                                                         fixture("site.html")))
        self.assertEqual(result, {"kind": "site", "error": "not_a_feed", "titles": [],
                                  "feeds": ["https://www.sito.it/feed/",
                                            "https://www.sito.it/atom.xml"]})

    def test_never_raises(self):
        for answer, code in ((fetch.FetchError("http_500"), "http_500"),
                             (fetch.FetchError("network"), "network"),
                             (fetch.FetchError(None), "network"),
                             (fetch.FetchError("x" * 200), "network"),
                             (fetch.FetchError("Bad Code"), "network"),
                             (ConnectionError(), "network"), (TimeoutError(), "timeout"),
                             (socket.gaierror(8, "nodename"), "network"),
                             (RuntimeError(), "network"), (None, "network"),
                             (fetch.Response("no", "u", {}, b""), "network"),
                             (fetch.Response(500, "u", {}, b""), "http_500"),
                             (fetch.Response(200, None, {}, None), "parse_error"),
                             (fetch.Response(200, self.FEED["url"], {}, b""), "not_a_feed")):
            result = self.run_with(self.FEED, answer)
            self.assertEqual((result["error"], result["titles"]), (code, []), answer)
        with mock.patch.object(feeds, "links", side_effect=RuntimeError(SECRET)):
            result = self.run_with(self.SITE, fetch.Response(200, self.SITE["url"], {},
                                                             fixture("site.html")))
        self.assertEqual((result["error"], result["titles"]), ("parse_error", []))


class RenderTest(Quiet):
    """render by itself: whatever it is given comes out as text."""

    def hostile_data(self, text):
        return {"themes": [{"id": text, "name": text}, {"id": "t2", "name": text}],
                "sources": [{"id": text, "name": text, "url": text, "kind": text, "lang": text,
                             "theme": text, "own": True, "on": True},
                            {"id": "s2", "name": text, "url": text, "kind": "site",
                             "lang": text, "theme": None, "own": False, "on": False},
                            {"id": "s3", "name": text, "url": "https://example.org/" + text,
                             "kind": "feed", "lang": "it", "theme": "nope", "own": text,
                             "on": text}]}

    def test_a_failed_source_is_said_as_text(self):
        data = good()
        for text in HOSTILE:
            page = sources_page.render(data, failed={"il-post": text, text: text,
                                                   "anthropic": "timeout"})
            shape = self.assert_safe(page, None)
            self.assertIn("(%s)" % text, shape.text)
        for odd in (None, "il-post", ["il-post"], 7):
            self.assertNotIn("ultima edizione", sources_page.render(data, failed=odd))
        self.assertNotIn("ultima edizione", sources_page.render(data))

    def test_last_failed_keeps_only_ids_with_codes(self):
        self.assertEqual(sources_page.last_failed(
            {"at": 1, "sources": {"il-post": "http_403", "<b>": "timeout", "due": "No!",
                                  "tre": None, 4: "timeout", "cinque": "not_a_feed"}}),
            {"il-post": "http_403", "cinque": "not_a_feed"})
        many = {"fonte-%d" % n: "timeout" for n in range(2000)}
        self.assertEqual(len(sources_page.last_failed({"sources": many})), 500)
        for odd in (None, "x", [], 7, {"sources": None}, {"sources": []}, {"at": 1}):
            self.assertEqual(sources_page.last_failed(odd), {})

    def test_hostile_text_everywhere(self):
        for text in HOSTILE:
            data = self.hostile_data(text)
            forms = [None] + [
                {"action": action, "id": item_id, "name": text, "url": text, "kind": text,
                 "lang": text, "theme": text, "own": text, "on": text, text: text}
                for action in ("source-save", "theme-save", text)
                for item_id in ("", text, "s2", "t2")]
            tests = [None,
                     {"source": text, "kind": text, "titles": [text] * 3, "feeds": [text] * 3,
                      "error": text},
                     {"source": "s2", "kind": "feed", "titles": [text], "feeds": [text],
                      "error": None},
                     {"source": "s2", "kind": "site", "titles": [], "feeds": [text],
                      "error": "not_a_feed"},
                     {"kind": text, "titles": [text], "feeds": [], "error": "http_" + text}]
            for form in forms:
                for test in tests:
                    page = sources_page.render(data, message=text, test=test, form=form)
                    shape = self.assert_safe(page, ["https://example.org/" + text])
                    self.assertIn(text, shape.text)
                    if html.escape(text) != text:
                        self.assertNotIn(text, page)
        page = sources_page.render(self.hostile_data("&lt;script&gt;"), message="&lt;script&gt;")
        self.assertIn("&amp;lt;script&amp;gt;", page)  # escaped once, never taken as escaped

    def test_the_question_is_text(self):
        for text in HOSTILE + ["%s", "%(name)s", "100%"]:
            data = self.hostile_data(text)
            links = ["https://example.org/" + text]
            for action, item_id, asks in (("source-delete", text, "la fonte"),
                                          ("source-delete", "s2", "la fonte"),
                                          ("theme-delete", text, "il tema"),
                                          ("theme-delete", "t2", "il tema")):
                page = sources_page.render(data, confirm={"action": action, "id": item_id})
                shape = self.assert_safe(page, links, back=1)
                self.assertIn("Rimuovere %s «%s»?" % (asks, text), shape.text)
                self.assertEqual(shape.forms[0],
                                 {"action": action, "id": item_id, "confirm": "yes"})
                if html.escape(text) != text:
                    self.assertNotIn(text, page)
            # nothing is asked about what is not there, nor for any other action
            for form in ({"action": "source-delete", "id": "t2"}, {"action": "theme-delete"},
                         {"action": "theme-delete", "id": "s2"}, {"action": text, "id": text},
                         {"action": "source-toggle", "id": "s2", "confirm": "yes"},
                         {"id": "s2"}, {text: text}, {}, None):
                page = sources_page.render(data, confirm=form)
                self.assertEqual(page, sources_page.render(data), form)
                self.assertNotIn("Rimuovere", page)
                self.assert_safe(page, links)
        page = sources_page.render(self.hostile_data("&lt;b&gt;"),
                                 confirm={"action": "theme-delete", "id": "t2"})
        self.assertIn("Rimuovere il tema «&amp;lt;b&amp;gt;»?", page)  # escaped once

    def test_only_http_addresses_are_links(self):
        data = good()
        urls = ["javascript:alert(1)", "JavaScript:alert(1)", " javascript:alert(1)",
                "data:text/html,<script>alert(1)</script>", "vbscript:x", "file:///etc/passwd",
                "//example.org/x", "/fonti", "", "https:example.org", "http:/example.org",
                "java\tscript:alert(1)", "\x01javascript:alert(1)"]
        for url in urls:
            data["sources"][0]["url"] = url
            shape = self.assert_safe(sources_page.render(data),
                                     [s["url"] for s in data["sources"][1:]])
            self.assertIn(" ".join(url.split()), shape.text)
        for url in ("https://example.org/x", "http://example.org/x", "HTTPS://example.org/x"):
            data["sources"][0]["url"] = url
            self.assert_safe(sources_page.render(data), [s["url"] for s in data["sources"]])

    def test_what_a_test_shows_is_bounded(self):
        result = {"source": "il-post", "kind": "site", "error": None,
                  "titles": ["titolo %d " % i + "t" * 5000 for i in range(50)],
                  "feeds": ["https://example.org/feed/%d/" % i + "f" * 5000 for i in range(50)]}
        shape = self.assert_safe(sources_page.render(good(), test=result), None)
        self.assertIn("titolo 9 ", shape.text)
        self.assertNotIn("titolo 10 ", shape.text)
        self.assertIn("/feed/9/", shape.text)
        self.assertNotIn("/feed/10/", shape.text)
        self.assertNotIn("t" * 301, shape.text)
        self.assertNotIn("f" * 501, shape.text)
        self.assertLess(len(sources_page.render(good(), message="m" * 100000)),
                        len(sources_page.render(good())) + 2000)

    def test_no_script_and_nothing_from_outside(self):
        page = sources_page.render(good(), message="Un messaggio", test={
            "source": "il-post", "kind": "site", "titles": ["Un titolo"], "feeds": [],
            "error": None}, confirm={"action": "theme-delete", "id": "ai"})
        shape = self.assert_safe(page, [s["url"] for s in good()["sources"]], back=1)
        self.assertTrue(page.startswith("<!DOCTYPE html>"))
        for tag, attrs in shape.tags:
            self.assertNotIn(tag, ("script", "link", "img", "iframe", "object", "embed", "base"))
            for name in attrs:
                self.assertFalse(name.startswith("on"), name)
                self.assertNotIn(name, ("src", "style", "srcset", "formaction"))
        self.assertNotIn("@import", page)
        self.assertNotIn("url(", page)
        self.assertEqual(page.count("<style>"), 1)
        self.assertIn(("html", {"lang": "it"}), shape.tags)
        self.assertIn(("meta", {"charset": "utf-8"}), shape.tags)
        self.assertIn("Un messaggio", shape.text)
        self.assertIn("Un titolo", shape.text)
        self.assertIn("Rimuovere il tema «AI»?", shape.text)

    def test_empty(self):
        shape = self.assert_safe(sources_page.render({"themes": [], "sources": []}))
        self.assertEqual([form["action"] for form in shape.forms], ["source-save", "theme-save"])
        self.assertEqual(shape.named("source-save")[0],
                         {"action": "source-save", "id": "", "name": "", "url": "",
                          "kind": "feed", "lang": "it", "theme": "", "on": "1"})

    def test_a_refused_form_is_put_back(self):
        refused = {"action": "source-save", "id": "", "name": "Un nome", "url": "http://x/",
                   "kind": "site", "lang": "nl", "theme": "ai", "own": "1"}
        shape = Shape(sources_page.render(good(), message="No", form=refused))
        self.assertEqual(shape.named("source-save", ""), [refused])
        refused["id"] = "il-post"
        shape = Shape(sources_page.render(good(), message="No", form=refused))
        self.assertEqual(shape.named("source-save", "il-post"), [refused])
        self.assertEqual(shape.named("source-save", "")[0]["name"], "")
        self.assertIn(("details", {"open": None}), shape.tags)
        shape = Shape(sources_page.render(good(), form={"action": "theme-save", "id": "",
                                                      "name": "Sport & motori"}))
        self.assertEqual(shape.named("theme-save", "")[0]["name"], "Sport & motori")
        shape = Shape(sources_page.render(good(), form={"action": "theme-save", "id": "ai",
                                                      "name": ""}))
        self.assertEqual(shape.named("theme-save", "ai")[0]["name"], "")
        self.assertEqual(shape.named("theme-save", "politica")[0]["name"], "Politica")


class ApplyTest(unittest.TestCase):
    """apply by itself: pure, and total."""
    ACTIONS = ["source-save", "source-delete", "source-toggle", "theme-save", "theme-delete",
               "theme-up", "theme-down"]

    def test_each_action(self):
        data = good()
        before = copy.deepcopy(data)
        new, message = sources_page.apply(data, new_source(theme="ai", own="1"))
        self.assertIsNone(message)
        self.assertEqual(new["sources"][3], {
            "id": "esempio", "name": "Esempio", "url": "https://www.esempio.it/feed",
            "kind": "feed", "lang": "it", "theme": "ai", "own": True, "on": True})
        self.assertEqual(new["sources"][:3], before["sources"])
        new, message = sources_page.apply(data, {"action": "source-toggle", "id": "anthropic"})
        self.assertEqual((new["sources"][2]["on"], message), (True, None))
        new, message = sources_page.apply(data, {"action": "source-delete", "id": "il-post"})
        self.assertEqual(([s["id"] for s in new["sources"]], message),
                         (["il-sole-24-ore", "anthropic"], None))
        new, message = sources_page.apply(data, {"action": "theme-save", "id": "", "name": "Sport"})
        self.assertEqual((new["themes"][3], message), ({"id": "sport", "name": "Sport"}, None))
        new, message = sources_page.apply(data, {"action": "theme-delete", "id": "ai"})
        self.assertEqual((len(new["themes"]), new["sources"][2]["theme"], message),
                         (2, None, None))
        new, message = sources_page.apply(data, {"action": "theme-down", "id": "politica"})
        self.assertEqual([t["id"] for t in new["themes"]], ["economia", "politica", "ai"])
        new, message = sources_page.apply(data, {"action": "theme-up", "id": "politica"})
        self.assertEqual((new, message), (data, None))
        self.assertEqual(data, before)  # never changed in place

    def test_a_refusal_returns_the_data_as_it_was(self):
        data = good()
        for form in ({}, {"action": "nope"}, {"action": "source-delete", "id": "nope"},
                     new_source(url="ftp://x"), new_source(name=""),
                     {"action": "theme-save", "id": "", "name": "Politica"}):
            new, message = sources_page.apply(data, form)
            self.assertEqual(new, good())
            self.assertIsInstance(message, str)
            self.assertTrue(message)

    def test_total(self):
        rng = random.Random(13)
        words = (HOSTILE + ["", " ", "1", "0", "on", "feed", "site", "it", "en", "IT", "nope",
                            "il-post", "anthropic", "il-sole-24-ore", "politica", "economia",
                            "ai", "Il Post", "Politica", "x" * 600, "\x00", "a\x07b", "\ud800",
                            "日本", "è", "-", "--", "a" * 40, "A" * 80, "A" * 81,
                            "https://www.esempio.it/feed", "http://192.168.1.2/",
                            "https://example.org/" + "p" * 480, "javascript:alert(1)", "None",
                            "null", "true", "[]", "{}", "sources[0].id", "__proto__"])
        fields = ["action", "id", "name", "url", "kind", "lang", "theme", "own", "on", "x"]
        data = good()
        changes = refusals = 0
        for _ in range(6000):
            form = {field: rng.choice(words) for field in fields if rng.random() < 0.8}
            if rng.random() < 0.5:  # an id that is there, or the empty one of a new item
                form["id"] = rng.choice([""] + [item["id"] for item in
                                                data["sources"] + data["themes"]])
            if rng.random() < 0.9:
                form["action"] = rng.choice(self.ACTIONS)
            if rng.random() < 0.5 and form.get("action") == "source-save":
                form.update(kind=rng.choice(["feed", "site"]), lang=rng.choice(["it", "en"]),
                            url="https://www.esempio.it/" + rng.choice(["a", "b"]),
                            theme=rng.choice(["", "ai", "politica"]))
            before, sent = copy.deepcopy(data), dict(form)
            result = sources_page.apply(data, form)
            self.assertIsInstance(result, tuple)
            new, message = result
            self.assertEqual(data, before)
            self.assertEqual(form, sent)
            self.assertEqual(sources.validate(new), (new, None), form)
            if message is None:
                changes += 1
                data = new
            else:
                refusals += 1
                self.assertIsInstance(message, str)
                self.assertEqual(new, before, form)
        self.assertGreater(changes, 500)
        self.assertGreater(refusals, 500)
        ids = [s["id"] for s in data["sources"]]
        self.assertEqual(len(ids), len(set(ids)))


class DamagedTest(PageCase):
    def write(self, content):
        with open(self.path, "wb") as f:
            f.write(content)

    def test_a_damaged_file_is_never_overwritten(self):
        self.get.page("https://www.ilpost.it", fixture("site.html"))
        valid = json.dumps(good()).encode()
        for content, says in ((b'{"themes": [', "JSON"), (b"", "JSON"),
                              (b"\xff\xfe" + SECRET.encode(), "JSON"),
                              (valid[:-40], "JSON"), (b"[]", "data"),
                              (valid.replace(b'"it"', b'"ita"', 1), "sources[0].lang"),
                              (json.dumps({"themes": [], "sources": [
                                  dict(good()["sources"][0], name=SECRET, theme="via")]}).encode(),
                               "sources[0].theme")):
            self.write(content)
            for method, form in (("GET", None), ("HEAD", None),
                                 ("POST", {"action": "source-toggle", "id": "il-post"}),
                                 ("POST", {"action": "source-delete", "id": "il-post"}),
                                 ("POST", REMOVE), ("POST", dict(REMOVE_THEME, confirm="no")),
                                 ("POST", {"action": "test", "id": "il-post"}),
                                 ("POST", {"action": "theme-up", "id": "ai"}),
                                 ("POST", {"action": "theme-save", "id": "", "name": "Sport"}),
                                 ("POST", new_source()), ("POST", {"action": "nope"}),
                                 ("POST", {})):
                status, page, resp = self.call(method, form=form)
                self.assertEqual(status, 500, (says, form))
                self.assertEqual(resp.getheader("Content-Type"), HTML)
                self.assertIsNone(resp.getheader("Location"))
                if method != "HEAD":
                    shape = self.assert_safe(page)
                    self.assertEqual(shape.forms, [])
                    self.assertIn("non si può leggere", shape.text)
                    self.assertIn(says, shape.text)
                self.assertEqual(self.saved(), content)
        self.assertEqual(self.get.calls, [])
        self.assertEqual(os.listdir(os.path.dirname(self.path)).count("sources.json"), 1)
        # put right by hand, the page is back
        self.write(valid)
        self.assertEqual(self.html()[0], 200)
        self.changed("source-toggle", id="il-post")

    def test_a_file_that_cannot_be_opened(self):
        os.mkdir(self.path)  # a folder where the file should be
        status, page = self.html()
        self.assertEqual(status, 500)
        self.assertIn("non si può leggere", page)
        self.assertNotIn(self.dir, page)
        self.assertNotIn("sources.json", page)
        self.assertEqual(self.html("POST", form=new_source())[0], 500)
        self.assertTrue(os.path.isdir(self.path))

    def test_a_save_that_fails(self):
        self.put(good())
        before = self.saved()
        for error in (PermissionError(13, "Permission denied", SECRET), BrokenPipeError(SECRET),
                      TimeoutError(SECRET), UnicodeEncodeError("utf-8", "\ud800", 0, 1, SECRET)):
            with mock.patch.object(sources, "save", side_effect=error):
                status, page = self.post("source-toggle", id="il-post")
            self.assertEqual(status, 500)
            shape = self.assert_safe(page, None)
            self.assertIn("Non è stato possibile scrivere il file", shape.text)
            self.assertGreater(len(shape.forms), 10)
        self.assertEqual(self.saved(), before)
        self.assertEqual(len(self.logged), 4)
        self.assertIn("PermissionError", self.logged[0])

    def test_a_lone_surrogate_typed_by_hand(self):
        data = good()
        text = json.dumps(data).replace("Il Post", "Il \\ud83d Post")
        self.write(text.encode())
        status, page = self.html()
        self.assertEqual(status, 200)
        self.assertIn("Post", page)
        status, page = self.post("source-toggle", id="anthropic")
        self.assertEqual(status, 500)  # it cannot be written as UTF-8: said, not crashed
        self.assertEqual(self.saved(), text.encode())
        self.assertEqual(len(self.logged), 1)


class TogetherTest(PageCase):
    def test_two_posts_at_once_lose_nothing(self):
        self.put(good())
        names = ["Tema %02d" % i for i in range(24)]
        failures = []
        stop = threading.Event()

        def add(mine):
            for name in mine:
                try:
                    status, _, _ = self.call("POST", form={"action": "theme-save", "id": "",
                                                           "name": name})
                    if status != 303:
                        failures.append((name, status))
                except Exception as e:  # reported below, in the test's own thread
                    failures.append((name, repr(e)))

        def read():  # what a job does when it starts: never half a file
            while not stop.is_set():
                try:
                    sources.load(self.path)
                except Exception as e:
                    failures.append(("read", repr(e)))
                    return

        reader = threading.Thread(target=read)
        reader.start()
        threads = [threading.Thread(target=add, args=(names[i::6],)) for i in range(6)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(30)
        stop.set()
        reader.join(30)
        self.assertEqual(failures, [])
        self.assertEqual(sorted(t["name"] for t in self.data()["themes"][3:]), names)
        self.assertEqual(self.data()["sources"], good()["sources"])

    def test_the_change_is_made_on_the_file_as_it_is_then(self):
        """A source saved while its address was being checked is not lost."""
        self.put(good())
        real = fetch.check_url

        def slow(url):
            real(url)
            # another request, or a hand, changes the file meanwhile
            sources.save(self.path, sources.drop_theme(sources.load(self.path), "politica"))
        with mock.patch.object(fetch, "check_url", slow):
            self.changed(new_source(theme="ai"))
        data = self.data()
        self.assertEqual([t["id"] for t in data["themes"]], ["economia", "ai"])
        self.assertEqual([s["id"] for s in data["sources"]],
                         ["il-post", "il-sole-24-ore", "anthropic", "esempio"])


class MainTest(unittest.TestCase):
    """python -m news serves the page."""

    def test_the_service_has_the_page(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        prompts = os.path.join(folder, "prompts")
        os.makedirs(prompts)
        for name in ("choose.md", "write.md", "pick.md", "translate.md"):
            with open(os.path.join(prompts, name), "w") as f:
                f.write("instructions")
        path = os.path.join(folder, "config.json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump({"token": TOKEN, "data_dir": os.path.join(folder, "data"),
                       "prompts_dir": prompts, "listen": "127.0.0.1", "port": 0,
                       "schedule": [],  # no edition is ever due: nothing reaches the network
                       "claude": {"command": os.path.join(folder, "no-claude"),
                                  "home": os.path.join(folder, "home")}}, f)
        proc = subprocess.Popen([sys.executable, "-m", "news", "--config", path],
                                cwd=SERVER_DIR, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                text=True)
        self.addCleanup(proc.kill)
        line = proc.stderr.readline()
        found = re.search(r"listening on port (\d+)", line)
        self.assertIsNotNone(found, line)
        port = int(found.group(1))

        def call(method, auth=None, form=None):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
            headers = {"Authorization": auth} if auth else {}
            if form is not None:
                headers.update({"Origin": "http://127.0.0.1:%d" % port, "Content-Type": FORM})
            conn.request(method, "/fonti", body=urlencode(form) if form is not None else None,
                         headers=headers)
            resp = conn.getresponse()
            data = resp.read().decode("utf-8")
            conn.close()
            return resp, data

        resp, _ = call("GET")
        self.assertEqual((resp.status, resp.getheader("WWW-Authenticate")),
                         (401, 'Basic realm="News"'))
        resp, page = call("GET", AUTH)
        self.assertEqual((resp.status, resp.getheader("Content-Type")), (200, HTML))
        self.assertEqual(resp.getheader("Content-Security-Policy"), CSP)
        self.assertIn("Fonti", page)
        # no sources file at the first start, and none made by looking
        sources_file = os.path.join(folder, "data", "sources.json")
        self.assertFalse(os.path.exists(sources_file))
        resp, _ = call("POST", AUTH, {"action": "theme-save", "id": "", "name": "Politica"})
        self.assertEqual((resp.status, resp.getheader("Location")), (303, "/fonti"))
        self.assertEqual(sources.load(sources_file),
                         {"themes": [{"id": "politica", "name": "Politica"}], "sources": []})
        self.assertEqual(stat.S_IMODE(os.stat(sources_file).st_mode), 0o600)
        proc.send_signal(signal.SIGTERM)
        out, err = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, err)
        for secret in (TOKEN, folder, "/fonti", "Traceback", AUTH[6:]):
            self.assertNotIn(secret, line + err)


if __name__ == "__main__":
    unittest.main()
