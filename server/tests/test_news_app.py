"""The HTTP service the reader talks to, and `python -m news`.

The service is the real one, on 127.0.0.1 port 0; `jobs` is a fake and `store` a real Store
in a temporary folder, seen through a spy that records every call and its arguments (or a
fake that raises). Every test checks, when it ends, that nothing was written to stderr (no
access log, no traceback) and that no log line of the service holds a token.
"""
import base64
import http.client
import io
import json
import logging
import os
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

from news import __main__ as service, app, edition, saved, store

TOKEN = "test-token-" + "x" * 29  # 40 characters, obviously fake
ADD_TOKEN = "test-add-token-" + "a" * 25  # the Shortcut's, the same
SECRET = "very-private-detail"
NOW = 1797312600  # 2026-12-15 06:30 in Amsterdam
THEMES = [{"id": "politica", "name": "Politica"}, {"id": "estero", "name": "Estero"}]
PARAGRAPH = ("Un paragrafo con <b>segni</b> & \"virgolette\" e 'apici', lungo abbastanza da "
             "sembrare quello di un articolo vero: è così.")
JOB = "0123456789abcdef0123456789abcdef"
SERVER_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EDITION_NAME = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}")
PHOTO_NAME = re.compile(r"[0-9a-f]{12}\.jpg")


def written(name, theme, photo=True):
    urls = ["https://example.org/" + name]
    key = edition.key(urls, "haiku", 1)
    return {"key": key, "theme": theme, "importance": 1,
            "article": {"title": "Titolo <" + name + "> & «virgolette»",
                        "summary": "Sommario \"" + name + "\" & <script>.",
                        "paragraphs": [PARAGRAPH]},
            "written": True, "short": False,
            "photo": {"file": key[:12] + ".jpg", "w": 1200, "h": 675, "credit": "Il Post"}
            if photo else None,
            "urls": urls, "time": NOW - 600, "sources": [{"outlet": "Il Post", "title": name}]}


def make_edition(edition_id, made):
    built, meta = edition.build(edition_id, made, "morning", THEMES,
                                [written("a" + edition_id, "politica"),
                                 written("b" + edition_id, "estero", photo=False)],
                                None, None, {"theme_articles": 15, "max_briefs": 12})
    photos = {a["photo"]["file"]: b"\xff\xd8\xff\xe0 jpeg \x00\x01\x80 " + a["id"].encode()
              for a in built["articles"] if "photo" in a}
    return built, meta, photos


class FakeJobs:
    def __init__(self):
        self.calls = []
        self.fail = None  # an exception every method raises
        self.jobs = {JOB: {"state": "done", "kind": "extra", "phase": None, "done": 3,
                           "total": 3, "edition": "2026-12-15-0630", "changed": True,
                           "left_out": 1, "failures": [{"source": "il-post",
                                                        "error": "http_403"}],
                           "warnings": ["progress:KeyError"], "error": None, "detail": None}}

    def _call(self, name, *args):
        self.calls.append((name,) + args)
        if self.fail is not None:
            raise self.fail

    def refresh(self):
        self._call("refresh")
        return "f" * 32

    def get(self, job_id):
        self._call("get", job_id)
        job = self.jobs.get(job_id)
        return dict(job) if job else None

    def health(self):
        self._call("health")
        return {"latest": "2026-12-15-0630", "last_failure": {
            "at": NOW, "kind": "morning", "error": "claude_failed", "detail": None},
            "running": True,
            "source_failures": {"at": NOW, "sources": {"il-post": "http_403"}}}


class Spy:
    """A Store's methods, each call recorded; or, with `fail`, raising it."""

    def __init__(self, real):
        self.real = real
        self.calls = []
        self.fail = None
        self.photo = None  # a path photo_path gives instead of the real one

    def __getattr__(self, name):
        method = getattr(self.real, name)

        def call(*args):
            self.calls.append((name,) + args)
            if self.fail is not None:
                raise self.fail
            if name == "photo_path" and self.photo is not None:
                return self.photo
            return method(*args)
        return call


class FakeSaved:
    """The collection of the saved articles: `add` gives `answer`, or raises it."""

    def __init__(self):
        self.added = []
        self.answer = "new"

    def add(self, url):
        self.added.append(url)
        if isinstance(self.answer, Exception):
            raise self.answer
        return self.answer


class FakePages:
    def __init__(self):
        self.paths = []
        self.fail = None

    def handle(self, handler):
        self.paths.append(handler.path)
        if self.fail is not None:
            raise self.fail
        if handler.path != "/fonti":
            return False
        handler.send_bytes(200, "text/html; charset=utf-8", "<p>fonti</p>".encode())
        return True


class ServiceCase(unittest.TestCase):
    pages = False

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        # stderr while the test runs: an access log or a traceback would land here
        self.stderr = io.StringIO()
        patcher = mock.patch("sys.stderr", self.stderr)
        patcher.start()
        self.addCleanup(patcher.stop)
        # the service's own log, kept here and not passed on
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

        self.config = {"token": TOKEN, "add_token": ADD_TOKEN, "listen": "127.0.0.1", "port": 0,
                       "claude": {"model": "haiku", "effort": "high"}}
        self.real_store = store.Store(os.path.join(self.dir, "data"))
        self.store = Spy(self.real_store)
        self.jobs = FakeJobs()
        self.fake_pages = FakePages() if self.pages else None
        self.saved = FakeSaved()
        self.server = app.make_server(self.config, self.jobs, self.store, self.fake_pages)
        self.server.saved = self.saved
        self.port = self.server.server_address[1]
        # connections the server is done with, handle_error included
        self.finished = 0
        self.finished_cond = threading.Condition()
        shutdown_request = self.server.shutdown_request

        def finished(request):
            shutdown_request(request)
            with self.finished_cond:
                self.finished += 1
                self.finished_cond.notify_all()
        self.server.shutdown_request = finished
        thread = threading.Thread(target=self.server.serve_forever, args=(0.05,), daemon=True)
        thread.start()

        def stop():
            self.server.shutdown()
            self.server.server_close()
            thread.join(5)
        self.addCleanup(stop)

    def check_quiet(self):
        self.assertEqual(self.stderr.getvalue(), "")
        for line in self.logged:
            for secret in (TOKEN, ADD_TOKEN, SECRET):
                self.assertNotIn(secret, line)

    def save(self, edition_id, made=NOW):
        built, meta, photos = make_edition(edition_id, made)
        self.real_store.save_edition(built, meta, photos)
        return built, photos

    def call(self, method, path, token=TOKEN, body=None, headers=None, auth=None):
        """(status, body as bytes, response). The token never comes back."""
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        sent = dict(headers or {})
        if auth is not None:
            sent["Authorization"] = auth
        elif token is not None:
            sent["Authorization"] = "Bearer " + token
        try:
            conn.request(method, path, body=body, headers=sent)
            resp = conn.getresponse()
            data = resp.read()
        finally:
            conn.close()
        self.check_response(resp, data)
        return resp.status, data, resp

    def check_response(self, resp, data):
        for secret in (TOKEN, ADD_TOKEN, SECRET):
            self.assertNotIn(secret.encode(), data)
            for name, value in resp.getheaders():
                self.assertNotIn(secret, value)
        self.assertEqual(resp.getheader("X-Content-Type-Options"), "nosniff")
        self.assertNotIn("python", (resp.getheader("Server") or "").lower())
        if resp.getheader("Content-Length") is None:
            self.fail("no Content-Length")

    def json(self, method, path, **kwargs):
        status, data, resp = self.call(method, path, **kwargs)
        self.assertEqual(resp.getheader("Content-Type"), "application/json; charset=utf-8")
        self.assertEqual(resp.getheader("Content-Length"), str(len(data)))
        return status, json.loads(data.decode("utf-8"))

    def raw(self, request, timeout=10):
        """Send `request` (bytes) as it is; (status, body) of the answer, or None when the
        connection is closed without one."""
        with socket.create_connection(("127.0.0.1", self.port), timeout=timeout) as s:
            s.sendall(request)
            resp = http.client.HTTPResponse(s, method=request.split(b" ", 1)[0].decode())
            try:
                resp.begin()
            except http.client.RemoteDisconnected:
                return None
            data = resp.read()
        self.check_response(resp, data)
        return resp.status, data

    def wait_finished(self, count):
        with self.finished_cond:
            self.assertTrue(self.finished_cond.wait_for(lambda: self.finished >= count, 10),
                            (self.finished, count))

    def bad_names_never_reach_store(self):
        for call in self.store.calls:
            if call[0] == "load":
                self.assertTrue(EDITION_NAME.fullmatch(call[1]), call)
            if call[0] == "photo_path":
                self.assertTrue(EDITION_NAME.fullmatch(call[1]), call)
                self.assertTrue(PHOTO_NAME.fullmatch(call[2]), call)


class AuthTest(ServiceCase):
    PATHS = ["/v1/health", "/v1/editions", "/v1/editions/latest", "/v1/editions/2026-12-15-0630",
             "/v1/editions/2026-12-15-0630/img/0123456789ab.jpg", "/v1/jobs/" + JOB,
             "/v1/refresh", "/v1/nope", "/v1/", "/v1", "/v1/editions/..%2F..%2Fetc",
             "/v1/saved", "/v1/saved/0123456789ab/img/0123456789ab.jpg", "/v1/add/", "/v1/Add",
             "/v1/health?x=1"]
    AUTHS = [None, "Bearer " + ADD_TOKEN, "Bearer " + "y" * 40, "Bearer " + TOKEN + "x",
             "Bearer " + TOKEN[:-1],
             "Basic " + base64.b64encode(("user:" + TOKEN).encode()).decode(),
             "Basic " + base64.b64encode((":" + TOKEN).encode()).decode(),
             TOKEN, "Bearer", "Bearer ", "Token " + TOKEN, "Bearer " + "é" * 40,
             b"Bearer \xe2\x82\xac" + b"x" * 37, "Bearer " + "z" * 8000]

    def test_every_v1_route_wants_the_token(self):
        self.save("2026-12-15-0630")
        self.store.calls.clear()
        expected = None
        for path in self.PATHS:
            for method in ("GET", "POST", "PUT", "DELETE", "OPTIONS", "PATCH", "FOO"):
                for auth in self.AUTHS:
                    kwargs = {"auth": auth} if auth is not None else {"token": None}
                    status, data, resp = self.call(method, path, body=b"{}" if method == "POST"
                                                   else None, **kwargs)
                    self.assertEqual((status, data), (401, b'{"error": "unauthorized"}'),
                                     (method, path, auth))
                    headers = sorted((k, v) for k, v in resp.getheaders() if k != "Date")
                    if expected is None:
                        expected = headers
                    self.assertEqual(headers, expected, (method, path))
        self.assertIn(("Cache-Control", "no-store"), expected)
        self.assertEqual(self.jobs.calls, [])
        self.assertEqual(self.store.calls, [])

    def test_head_without_token(self):
        status, data, resp = self.call("HEAD", "/v1/health", token=None)
        self.assertEqual((status, data), (401, b""))
        self.assertEqual(resp.getheader("Content-Length"), str(len(b'{"error": "unauthorized"}')))

    def test_right_token(self):
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)
        self.assertEqual(self.json("GET", "/v1/health", auth="bearer " + TOKEN)[0], 200)


class RoutesTest(ServiceCase):
    def test_health(self):
        status, data, resp = self.call("GET", "/v1/health")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data), {
            "ok": True, "model": "haiku", "effort": "high", "latest": "2026-12-15-0630",
            "last_failure": {"at": NOW, "kind": "morning", "error": "claude_failed",
                             "detail": None},
            "running": True,
            "source_failures": {"at": NOW, "sources": {"il-post": "http_403"}}})
        self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        self.assertEqual(resp.getheader("Content-Type"), "application/json; charset=utf-8")
        self.assertEqual(resp.getheader("Content-Length"), str(len(data)))

    def test_editions(self):
        self.assertEqual(self.json("GET", "/v1/editions"), (200, {"editions": []}))
        self.save("2026-12-14-1730", NOW - 13 * 3600)
        self.save("2026-12-15-0630")
        status, data = self.json("GET", "/v1/editions")
        self.assertEqual(status, 200)
        self.assertEqual(data, {"editions": [
            {"id": "2026-12-15-0630", "made": NOW, "kind": "morning", "articles": 2},
            {"id": "2026-12-14-1730", "made": NOW - 13 * 3600, "kind": "morning",
             "articles": 2}]})

    def test_edition_is_the_stored_file(self):
        self.save("2026-12-14-1730", NOW - 13 * 3600)
        built, _ = self.save("2026-12-15-0630")
        path = os.path.join(self.dir, "data", "editions", "2026-12-15-0630", "edition.json")
        with open(path, "rb") as f:
            stored = f.read()
        self.assertIn(b"<script>", stored)
        self.assertIn("«".encode("utf-8"), stored)
        for name in ("2026-12-15-0630", "latest"):
            status, data, resp = self.call("GET", "/v1/editions/" + name)
            self.assertEqual(status, 200)
            self.assertEqual(data, stored)
            self.assertEqual(json.loads(data.decode("utf-8")), built)
            self.assertEqual(resp.getheader("Content-Type"), "application/json; charset=utf-8")
            self.assertEqual(resp.getheader("Content-Length"), str(len(stored)))
            self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        self.assertEqual(json.loads(self.call("GET", "/v1/editions/2026-12-14-1730")[1])["id"],
                         "2026-12-14-1730")

    def test_no_edition(self):
        self.assertEqual(self.json("GET", "/v1/editions/latest"), (404, {"error": "no_edition"}))
        self.save("2026-12-15-0630")
        for name in ("2026-12-15-0631", "..%2F..%2Fetc", "..", "%2e%2e", "2026-12-15-063",
                     "2026-12-15-0630%00", "2026-12-15-0630.json", "LATEST", "",
                     "%EF%BC%92026-12-15-0630"):
            self.assertEqual(self.json("GET", "/v1/editions/" + name),
                             (404, {"error": "no_edition"}), name)
        self.bad_names_never_reach_store()

    def test_photo(self):
        built, photos = self.save("2026-12-15-0630")
        name, data = next(iter(photos.items()))
        status, body, resp = self.call("GET", "/v1/editions/2026-12-15-0630/img/" + name)
        self.assertEqual((status, body), (200, data))
        self.assertEqual(resp.getheader("Content-Type"), "image/jpeg")
        self.assertEqual(resp.getheader("Content-Length"), str(len(data)))
        self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        other = "0" * 12 + ".jpg"
        for path in ("2026-12-15-0630/img/" + other, "2026-12-15-0631/img/" + name,
                     "2026-12-15-0630/img/..%2Fx", "2026-12-15-0630/img/..%2Fedition.json",
                     "2026-12-15-0630/img/edition.json", "2026-12-15-0630/img/meta.json",
                     "..%2F..%2Fetc/img/" + name, "latest/img/" + name,
                     "2026-12-15-0630/img/" + name.upper(), "2026-12-15-0630/img/" + name + "%00",
                     "2026-12-15-0630/img/"):
            self.assertEqual(self.json("GET", "/v1/editions/" + path),
                             (404, {"error": "no_photo"}), path)
        self.bad_names_never_reach_store()

    def test_photo_link_is_not_followed(self):
        _, photos = self.save("2026-12-15-0630")
        name = next(iter(photos))
        folder = os.path.join(self.dir, "data", "editions", "2026-12-15-0630")
        secret = os.path.join(self.dir, "secret.jpg")
        with open(secret, "wb") as f:
            f.write(SECRET.encode())
        os.unlink(os.path.join(folder, name))
        os.symlink(secret, os.path.join(folder, name))
        self.assertEqual(self.json("GET", "/v1/editions/2026-12-15-0630/img/" + name),
                         (404, {"error": "no_photo"}))
        # a link, or nothing, where the store said a photo was: swapped or pruned in between
        self.store.photo = secret + ".link"
        os.symlink(secret, self.store.photo)
        self.assertEqual(self.json("GET", "/v1/editions/2026-12-15-0630/img/" + name),
                         (404, {"error": "no_photo"}))
        self.store.photo = os.path.join(self.dir, "gone.jpg")
        self.assertEqual(self.json("GET", "/v1/editions/2026-12-15-0630/img/" + name),
                         (404, {"error": "no_photo"}))
        self.store.photo = self.dir  # a folder
        self.assertEqual(self.json("GET", "/v1/editions/2026-12-15-0630/img/" + name),
                         (404, {"error": "no_photo"}))

    def test_refresh(self):
        self.assertEqual(self.json("POST", "/v1/refresh"), (202, {"job": "f" * 32}))
        self.assertEqual(self.json("POST", "/v1/refresh", body=b"x" * 1024),
                         (202, {"job": "f" * 32}))
        self.assertEqual(self.json("POST", "/v1/refresh", body=b'{"a": 1}'),
                         (202, {"job": "f" * 32}))
        self.assertEqual(self.jobs.calls, [("refresh",)] * 3)

    def test_refresh_body_too_large(self):
        status, data = self.json("POST", "/v1/refresh", body=b"x" * 1025)
        self.assertEqual((status, data), (413, {"error": "too_large"}))
        self.assertEqual(self.jobs.calls, [])

    def test_jobs(self):
        status, data = self.json("GET", "/v1/jobs/" + JOB)
        self.assertEqual((status, data), (200, self.jobs.jobs[JOB]))
        self.assertEqual(data["warnings"], ["progress:KeyError"])
        self.assertEqual(self.json("GET", "/v1/jobs/" + "e" * 32), (404, {"error": "no_job"}))
        self.jobs.calls.clear()
        for name in ("..%2Fx", JOB.upper(), JOB[:-1], JOB + "0", "", "%30" * 32,
                     JOB + "%00", "..", "%D9%A1" * 32):
            self.assertEqual(self.json("GET", "/v1/jobs/" + name), (404, {"error": "no_job"}),
                             name)
        self.assertEqual(self.jobs.calls, [])

    def test_not_found(self):
        for path in ("/v1/nope", "/v1/", "/v1", "/v1/editions/a/b", "/v1/editions/x/img",
                     "/v1/editions/x/img/y/z", "/v1/health/", "/v1/healthz", "/v1/jobs",
                     "/v1/refresh/x", "/fonti", "/", "/v2/health", "/V1/health",
                     "/%76%31/health", "/v1/health#x", "/v1/../v1/health"):
            self.assertEqual(self.json("GET", path), (404, {"error": "not_found"}), path)

    def test_methods(self):
        self.save("2026-12-15-0630")
        cases = [("PUT", "/v1/refresh", "POST"), ("GET", "/v1/refresh", "POST"),
                 ("DELETE", "/v1/refresh", "POST"), ("HEAD", "/v1/refresh", "POST"),
                 ("POST", "/v1/health", "GET, HEAD"), ("OPTIONS", "/v1/health", "GET, HEAD"),
                 ("DELETE", "/v1/editions/2026-12-15-0630", "GET, HEAD"),
                 ("PATCH", "/v1/editions", "GET, HEAD"), ("FOO", "/v1/jobs/" + JOB, "GET, HEAD"),
                 ("PUT", "/v1/editions/2026-12-15-0630/img/0123456789ab.jpg", "GET, HEAD")]
        for method, path, allow in cases:
            status, data, resp = self.call(method, path)
            self.assertEqual(status, 405, (method, path))
            self.assertEqual(resp.getheader("Allow"), allow)
            if method != "HEAD":
                self.assertEqual(json.loads(data), {"error": "method_not_allowed"})
        self.assertEqual(self.jobs.calls, [])
        self.assertEqual([c for c in self.store.calls if c[0] != "latest_id"], [])
        # a method no route has, on no route: not found
        self.assertEqual(self.json("FOO", "/v1/nope"), (404, {"error": "not_found"}))

    def test_head(self):
        _, photos = self.save("2026-12-15-0630")
        for path in ("/v1/health", "/v1/editions/latest",
                     "/v1/editions/2026-12-15-0630/img/" + next(iter(photos))):
            status, full, got = self.call("GET", path)
            status, data, resp = self.call("HEAD", path)
            self.assertEqual((status, data), (200, b""))
            self.assertEqual(resp.getheader("Content-Length"), str(len(full)))
            self.assertEqual(resp.getheader("Content-Type"), got.getheader("Content-Type"))

    def test_keep_alive(self):
        """Several requests on one connection, a POST with a body among them."""
        self.save("2026-12-15-0630")
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        self.addCleanup(conn.close)
        auth = {"Authorization": "Bearer " + TOKEN}
        for method, path, body, status in (("GET", "/v1/health", None, 200),
                                           ("POST", "/v1/refresh", b"abc", 202),
                                           ("GET", "/v1/editions/latest", None, 200),
                                           ("GET", "/v1/nope", None, 404),
                                           ("GET", "/v1/editions", None, 200)):
            conn.request(method, path, body=body, headers=auth)
            resp = conn.getresponse()
            resp.read()
            self.assertEqual(resp.status, status, path)
            self.assertFalse(resp.will_close, path)


class AddTest(ServiceCase):
    LINK = "https://www.sito.test/articolo?p=1"

    def add(self, body, method="POST", **kwargs):
        """(status, the answer's text), which is always one line of plain text."""
        kwargs.setdefault("token", ADD_TOKEN)
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        status, data, resp = self.call(method, "/v1/add", body=body, **kwargs)
        self.assertEqual(resp.getheader("Content-Type"), "text/plain; charset=utf-8")
        self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        self.assertEqual(len(data.splitlines()), 1)
        return status, data.decode("utf-8")

    def test_answers_are_one_line(self):
        for answer, said in (("new", (200, "Articolo inviato alle News di PocketBook")),
                             ("known", (200, "Articolo già presente nelle News di PocketBook")),
                             ("bad", (400, "Questo non è il link di una pagina")),
                             ("full", (503, "News ha già troppi link in attesa"))):
            self.saved.answer = answer
            self.assertEqual(self.add({"url": self.LINK, "altro": 1}), said)
        self.assertEqual(self.saved.added, [self.LINK] * 4)

    def test_a_link_that_cannot_be_written(self):
        self.saved.answer = OSError(28, SECRET, "/var/lib/news/" + SECRET)
        failed = (500, "News non è riuscito a salvare il link")
        self.assertEqual(self.add({"url": self.LINK}), failed)
        self.assertEqual(self.logged, ["add request failed: OSError"])

    def test_the_key_is_its_own(self):
        wrong = (401, "La chiave del comando non è giusta")
        for auth in AuthTest.AUTHS + ["Bearer " + TOKEN]:
            if auth != "Bearer " + ADD_TOKEN:
                for method in ("POST", "GET", "PUT"):  # the key comes before the method
                    self.assertEqual(self.add({"url": self.LINK}, method, token=None, auth=auth),
                                     wrong, auth)
        self.assertEqual(self.saved.added, [])
        self.assertEqual(self.add({"url": self.LINK}, auth="bearer " + ADD_TOKEN)[0], 200)

    def test_without_a_key_in_the_settings_nobody_adds(self):
        del self.config["add_token"]
        server = app.make_server(self.config, self.jobs, self.store)
        self.addCleanup(server.server_close)
        self.server.RequestHandlerClass = server.RequestHandlerClass
        for token in (None, "", "None", ADD_TOKEN, TOKEN):
            self.assertEqual(self.add({"url": self.LINK}, token=token)[0], 401, token)
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_bodies(self):
        for body in (b"", b"{", b"\xff\xfe\x00", b"[" * 4096, self.LINK.encode(), [self.LINK],
                     self.LINK, None, 7, {}, {"URL": self.LINK}, {"url": None},
                     {"url": [self.LINK]}, {"url": {"url": self.LINK}}):
            self.assertEqual(self.add(body), (400, "Questo non è il link di una pagina"), body)
        self.assertEqual(self.saved.added, [])
        body = json.dumps({"url": self.LINK}).encode()
        self.assertEqual(self.add(body.ljust(4096))[0], 200)
        bad = "Questo non è il link di una pagina"
        self.assertEqual(self.add(body.ljust(4097)), (413, bad))
        self.assertEqual(self.add(body, headers={"Content-Length": "1e3"}), (400, bad))
        self.assertEqual(self.add(body, headers={"X-%d" % n: "x" for n in range(200)}), (431, bad))
        self.assertEqual(self.saved.added, [self.LINK])

    def test_other_methods(self):
        bad = "Questo non è il link di una pagina"
        self.assertEqual(self.add(b"", "GET"), (405, bad))
        status, data, resp = self.call("GET", "/v1/add?url=x", token=ADD_TOKEN)
        self.assertEqual((status, data.decode("utf-8")), (405, bad))
        self.assertEqual(resp.getheader("Allow"), "POST")

    def test_an_unexpected_exception(self):
        self.saved.answer = RuntimeError(SECRET)
        self.assertEqual(self.add({"url": self.LINK}),
                         (500, "News non è riuscito a salvare il link"))
        self.assertEqual(self.logged, ["add request failed: RuntimeError"])

    def test_a_body_that_was_not_read_closes_the_connection(self):
        _, _, resp = self.call("POST", "/v1/add", token=TOKEN, body=b"{}")
        self.assertEqual((resp.status, resp.getheader("Connection")), (401, "close"))
        _, _, resp = self.call("POST", "/v1/add", token=ADD_TOKEN, body=b"{}")
        self.assertEqual((resp.status, resp.getheader("Connection")), (400, None))

    def test_no_collection(self):
        """The service started without it: it says so, and the news go on."""
        self.server.saved = None
        self.assertEqual(self.add({"url": self.LINK}),
                         (500, "News non è riuscito a salvare il link"))
        self.assertEqual(self.json("GET", "/v1/saved"), (404, {"error": "not_found"}))
        self.assertEqual(self.json("GET", "/v1/saved/0123456789ab/img/0123456789ab.jpg"),
                         (404, {"error": "no_photo"}))
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)


class SavedTest(ServiceCase):
    """With the real collection, whose `make` is a fake."""
    PHOTO = "0123456789ab.jpg"

    def open(self, threads=False, gate=None):
        started = threading.Event()

        def make(*args):
            started.set()
            if gate is not None:
                gate.wait(10)
            return {"title": "Perché \ud800", "outlet": "Il Sito", "blocks": []}, {
                self.PHOTO: b"the jpeg"}
        self.config["data_dir"] = os.path.join(self.dir, "data")
        self.server.saved = saved.Saved(self.config, {}, make=make, threads=threads)
        self.addCleanup(self.server.saved.close)
        return started

    def add(self, url="https://www.sito.test/a"):
        return self.call("POST", "/v1/add", token=ADD_TOKEN, body=json.dumps({"url": url}))[0]

    def test_listing(self):
        self.open()
        self.assertEqual(self.json("GET", "/v1/saved"), (200, {
            "version": 1, "articles": [], "pending": 0, "failed": []}))
        self.assertEqual([self.add(), self.add(), self.add("http://127.0.0.1/"), self.add("")],
                         [200, 200, 400, 400])
        self.assertTrue(self.server.saved.step())
        status, data, resp = self.call("GET", "/v1/saved")
        self.assertEqual((status, data), (200, self.server.saved.listing()))
        self.assertEqual(json.loads(data)["articles"][0]["outlet"], "Il Sito")
        head = self.call("HEAD", "/v1/saved")[2]
        self.assertEqual(head.getheader("Content-Length"), str(len(data)))

    def test_add_is_immediate(self):
        gate = threading.Event()
        started = self.open(threads=True, gate=gate)
        self.addCleanup(gate.set)
        self.assertEqual(self.add(), 200)
        self.assertTrue(started.wait(10))  # the first link is being worked, and stays so
        self.assertEqual(self.add("https://www.sito.test/b"), 200)
        self.assertEqual(self.json("GET", "/v1/saved")[1]["pending"], 2)

    def test_image_names(self):
        self.open()
        self.add()
        self.server.saved.step()
        name = self.json("GET", "/v1/saved")[1]["articles"][0]["id"]
        status, data, resp = self.call("GET", "/v1/saved/%s/img/%s" % (name, self.PHOTO))
        self.assertEqual((status, data, resp.getheader("Content-Type")),
                         (200, b"the jpeg", "image/jpeg"))
        for path in ("0" * 12 + "/img/" + self.PHOTO, name + "/img/" + "0" * 12 + ".jpg",
                     name + "/img/..%2Fx", name + "/img/article.json", "..%2Ftoken/img/x",
                     "../img/" + self.PHOTO, "run/img/" + self.PHOTO, "/img/" + self.PHOTO,
                     name + "/img/" + self.PHOTO.upper(), name.upper() + "/img/" + self.PHOTO,
                     name + "/img/" + self.PHOTO + "%00", name + "/img/"):
            self.assertEqual(self.json("GET", "/v1/saved/" + path), (404, {"error": "no_photo"}),
                             path)
        for path in ("/" + name, "/" + name + "/img", "/../token", "/"):
            self.assertEqual(self.json("GET", "/v1/saved" + path), (404, {"error": "not_found"}))

    def test_an_image_swapped_for_a_link_is_not_followed(self):
        """Between the moment its path is given and the one it is opened."""
        secret = os.path.join(self.dir, "secret.jpg")
        with open(secret, "wb") as f:
            f.write(SECRET.encode())
        os.symlink(secret, secret + ".link")
        self.open()
        for path in (secret + ".link", os.path.join(self.dir, "gone.jpg"), self.dir):
            with mock.patch.object(self.server.saved, "image", return_value=path):
                self.assertEqual(self.json("GET", "/v1/saved/0123456789ab/img/" + self.PHOTO),
                                 (404, {"error": "no_photo"}))


class HostileTest(ServiceCase):
    def request(self, target, method=b"GET", headers=b"", body=b""):
        return (method + b" " + target + b" HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer "
                + TOKEN.encode() + b"\r\n" + headers + b"\r\n" + body)

    def test_paths(self):
        self.save("2026-12-15-0630")
        cases = [
            (b"/v1/editions/..%2F..%2Fetc", 404), (b"/v1/editions/%2e%2e%2f%2e%2e", 404),
            (b"/v1/editions/2026-12-15-0630/img/..%2Fx", 404),
            (b"/v1/editions/2026-12-15-0630%00", 404), (b"/v1/editions/%ff%fe", 404),
            (b"/v1/editions/\xc3\xa9", 404), (b"/v1/editions/\xff", 404),
            ("/v1/editions/２０２６-12-15-0630".encode("utf-8"), 404),
            (("/v1/jobs/" + "\u0661" * 32).encode("utf-8"), 404),
            (b"/v1/editions/" + b"a" * 60000, 404), (b"/v1/" + b"/" * 1000, 404),
            (b"/v1/health?x=1", 200), (b"/v1/health?", 200), (b"/v1/editions?x=..%2F", 200),
            (b"/v1/health#x", 404), (b"/v1/editions/2026-12-15-0630#", 404),
            (b"http://127.0.0.1/v1/health", 404), (b"*", 404),
            (b"/v1/jobs/" + b"%30" * 32, 404), (b"/v1/editions/2026-12-15-0630/img/%2e", 404),
            (b"/v1/./health", 404), (b"/v1/editions/./2026-12-15-0630", 404),
            (b"/v1\\editions", 404), (b"/v1/editions/2026-12-15-0630\\", 404)]
        for target, status in cases:
            got = self.raw(self.request(target))
            self.assertIsNotNone(got, target[:60])
            self.assertEqual(got[0], status, target[:60])
            if status != 200:
                self.assertIn("error", json.loads(got[1]))
        self.bad_names_never_reach_store()
        self.assertEqual(self.jobs.calls, [("health",)] * 2)  # the two with a query string

    def test_request_line_too_long(self):
        got = self.raw(self.request(b"/v1/" + b"a" * 70000))
        self.assertEqual(got[0], 414)
        self.assertIn("error", json.loads(got[1]))

    def test_too_many_headers(self):
        got = self.raw(self.request(b"/v1/health", headers=b"".join(
            b"X-%d: y\r\n" % i for i in range(200))))
        self.assertEqual(got[0], 431)
        self.assertIn("error", json.loads(got[1]))

    def test_bad_request_line(self):
        for line, status in ((b"GET /v1/health HTTP/9.9\r\n\r\n", 505), (b"GET\r\n\r\n", 400),
                             (b"GET /v1/health HTTP/1.1 x\r\n\r\n", 400),
                             (b"POST /v1/refresh\r\n\r\n", 400),
                             (b"\x00\x01\x02 / HTTP/1.1\r\n\r\n", 404)):
            got = self.raw(line)
            self.assertIsNotNone(got, line)
            self.assertEqual(got[0], status, line)
            self.assertIn("error", json.loads(got[1]))
        self.assertEqual(self.jobs.calls, [])

    def test_no_version(self):
        """A request line with no HTTP version (HTTP/0.9 to http.server): 400, with a
        status line, the connection closed, before the token.

        Whether http.server then reads headers depends on its version: Python 3.13.18 reads
        none, 3.13.5 (Debian 13's, the one on the server) reads them up to the empty line. So
        the request that ends without one has its sending side closed here: left open, the
        older one waits for the rest until the connection's timeout and then closes it with
        no answer, the newer one answers 400 at once."""
        self.save("2026-12-15-0630")
        for line in (b"GET /v1/health\r\n\r\n", b"GET /\r\n\r\n", b"GET /v1/refresh\r\n",
                     b"GET /v1/editions/latest\r\nAuthorization: Bearer " + TOKEN.encode()
                     + b"\r\n\r\n", b"GET /fonti\r\n\r\n"):
            with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
                s.sendall(line)
                if not line.endswith(b"\r\n\r\n"):
                    s.shutdown(socket.SHUT_WR)
                resp = http.client.HTTPResponse(s, method="GET")
                resp.begin()
                data = resp.read()
                self.check_response(resp, data)
                self.assertEqual((resp.status, json.loads(data)),
                                 (400, {"error": "bad_request"}), line)
                self.assertTrue(resp.will_close)
                self.assertEqual(s.recv(100), b"")
        self.assertEqual(self.jobs.calls, [])
        self.assertEqual(self.store.calls, [])

    def test_request_line_cut_short(self):
        """The client stops sending in the middle of the request line."""
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            s.sendall(b"GET /v1/hea")
            s.shutdown(socket.SHUT_WR)
            resp = http.client.HTTPResponse(s, method="GET")
            resp.begin()
            data = resp.read()
            self.check_response(resp, data)
            self.assertEqual((resp.status, json.loads(data)), (400, {"error": "bad_request"}))
        self.assertEqual(self.jobs.calls, [])

    def reset_after(self, *steps):
        """A connection that sends `steps` (bytes, or "read": read one answer), then is
        reset (SO_LINGER 0: an RST, not a FIN). Returns when the server is done with it."""
        before = self.finished
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            for step in steps:
                if step == "read":
                    resp = http.client.HTTPResponse(s, method="GET")
                    try:
                        resp.begin()
                        resp.read()
                    finally:
                        resp.close()
                else:
                    s.sendall(step)
            time.sleep(0.05)  # the server reads what was sent, and waits for more
            s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        self.wait_finished(before + 1)

    def test_resets_are_quiet(self):
        """A client that resets the connection, wherever it does, leaves nothing on stderr
        and nothing in the log (check_quiet, at the end), and the service goes on."""
        auth = b"Authorization: Bearer " + TOKEN.encode() + b"\r\n"
        self.reset_after(b"GET /v1/hea")  # in the request line
        self.reset_after(b"GET /v1/health HTTP/1.1\r\nHost: x\r\n")  # in the headers
        self.reset_after(b"GET /v1/health HTTP/1.1\r\n" + auth + b"\r\n", "read")  # idle
        self.reset_after(b"GET /v1/" + b"a" * 70000 + b" HTTP/1.1\r\n\r\n")  # 414
        self.reset_after(b"GET /v1/health HTTP/9.9\r\n\r\n")  # 505
        self.reset_after(b"GET /v1/health HTTP/1.1\r\n"
                         + b"".join(b"X-%d: y\r\n" % i for i in range(200)) + b"\r\n")  # 431
        self.reset_after(b"POST /v1/refresh HTTP/1.1\r\n" + auth
                         + b"Content-Length: 10\r\n\r\nabc")  # in the body
        self.assertEqual(self.logged, [])
        self.assertEqual(self.jobs.calls, [("health",)])
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def gone(self, request):
        """Send `request` to a server that cannot write its answer; what arrived before
        the connection was closed (the server is done with it when this returns)."""
        before = self.finished
        data = b""
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            try:
                s.sendall(request)
                while True:
                    piece = s.recv(65536)
                    if not piece:
                        break
                    data += piece
            except ConnectionError:  # closed with part of the request unread
                pass
        self.wait_finished(before + 1)
        return data

    def answered_by_itself(self):
        """A request for each place where the service writes an answer."""
        auth = b"Authorization: Bearer " + TOKEN.encode() + b"\r\n"
        return (b"GET /v1/" + b"a" * 70000 + b" HTTP/1.1\r\n\r\n",  # 414, by http.server
                b"GET /v1/health HTTP/9.9\r\n\r\n",  # 505, by http.server
                b"GET /v1/health HTTP/1.1\r\n"
                + b"".join(b"X-%d: y\r\n" % i for i in range(200)) + b"\r\n",  # 431, the same
                b"GET /v1/health HTTP/1.1 x\r\n\r\n",  # 400, the same
                b"GET /v1/health\r\n\r\n",  # 400, no version
                b"GET /v1/health HTTP/1.1\r\n\r\n",  # 401
                b"GET /v1/health HTTP/1.1\r\n" + auth + b"\r\n",  # 200
                b"GET /altro HTTP/1.1\r\n\r\n",  # 404
                b"POST /v1/refresh HTTP/1.1\r\n" + auth + b"Content-Length: 5000\r\n\r\n")  # 413

    def test_an_answer_that_cannot_be_written_is_quiet(self):
        """The client is gone by the time the answer is written, so the write itself
        fails: at every place, http.server's own error answers included, nothing reaches
        stderr or the log (check_quiet, at the end), and the service goes on."""
        handler = self.server.RequestHandlerClass
        for failure in (BrokenPipeError(32, "Broken pipe"),
                        ConnectionResetError(54, "Connection reset by peer"),
                        TimeoutError("timed out")):
            with mock.patch.object(handler, "end_headers", side_effect=failure) as failed:
                for request in self.answered_by_itself():
                    self.assertEqual(self.gone(request), b"", request[:40])
            self.assertEqual(failed.call_count, len(self.answered_by_itself()))
        self.assertEqual(self.logged, [])
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_a_body_that_cannot_be_written_is_quiet(self):
        """The same, with the headers gone out and the write of the body failing."""
        handler = self.server.RequestHandlerClass
        end_headers = handler.end_headers
        writes = []

        class Gone:
            closed = False

            def write(self, data):
                writes.append(len(data))
                raise BrokenPipeError(32, "Broken pipe")

            def flush(self):
                pass

            def close(self):
                pass

        def then_gone(self):
            end_headers(self)
            self.wfile = Gone()

        with mock.patch.object(handler, "end_headers", then_gone):
            for request in self.answered_by_itself():
                answer = self.gone(request)
                self.assertTrue(answer.startswith(b"HTTP/1.1 "), request[:40])
                self.assertTrue(answer.endswith(b"\r\n\r\n"), request[:40])  # and no body
        self.assertEqual(len(writes), len(self.answered_by_itself()))
        self.assertEqual(self.logged, [])
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_a_body_that_cannot_be_read_is_quiet(self):
        """The client resets the connection in the middle of the body it is sending."""
        handler = self.server.RequestHandlerClass
        parse_request = handler.parse_request
        reads = []

        class Gone:
            closed = False

            def read(self, size=-1):
                reads.append(size)
                raise ConnectionResetError(54, "Connection reset by peer")

            def close(self):
                pass

        def then_gone(self):
            parsed = parse_request(self)
            self.rfile = Gone()
            return parsed

        request = self.request(b"/v1/refresh", b"POST", b"Content-Length: 10\r\n", b"abc")
        with mock.patch.object(handler, "parse_request", then_gone):
            self.assertEqual(self.gone(request), b"")
        self.assertEqual(reads, [10])
        self.assertEqual((self.logged, self.jobs.calls), ([], []))
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_an_error_of_http_server_always_has_its_status_line(self):
        """http.server answers some bad request lines while it still takes the request for
        HTTP/0.9, to which it sends no status line and no headers; which ones, depends on
        its version. Here it is made to do so for every request."""
        handler = self.server.RequestHandlerClass

        def parse_request(self):
            self.command, self.request_version = None, "HTTP/0.9"
            self.close_connection = True
            self.requestline = "POST /v1/refresh"
            self.send_error(400, "Bad HTTP/0.9 request type ('POST')")
            return False

        with mock.patch.object(handler, "parse_request", parse_request):
            got = self.raw(b"POST /v1/refresh\r\n\r\n")
        self.assertEqual(got, (400, b'{"error": "bad_request"}'))
        self.assertEqual(self.jobs.calls, [])

    def test_handle_error_says_only_the_class(self):
        """An exception out of a connection's handler that is not the client going away:
        one line with its class, no address, no traceback, no text."""
        def broken(handler):
            raise RuntimeError(SECRET + " " + TOKEN)
        with mock.patch.object(self.server.RequestHandlerClass, "parse_request", broken):
            before = self.finished
            self.assertIsNone(self.raw(self.request(b"/v1/health")))
            self.wait_finished(before + 1)
        self.assertEqual(self.logged, ["connection failed: RuntimeError"])
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_post_lengths(self):
        cases = [(b"Content-Length: -1\r\n", 400), (b"Content-Length: abc\r\n", 400),
                 ("Content-Length: ¹²\r\n".encode("utf-8"), 400),
                 (b"Content-Length: 1e3\r\n", 400), (b"Content-Length: 0x10\r\n", 400),
                 (b"Content-Length: \r\n", 400), (b"Content-Length: 1 2\r\n", 400),
                 (b"Content-Length: 3\r\nContent-Length: 3\r\n", 400),
                 (b"Content-Length: " + b"9" * 5000 + b"\r\n", 400),
                 (b"Content-Length: 99999999999999999999\r\n", 413),
                 (b"Content-Length: 1025\r\n", 413),
                 (b"Transfer-Encoding: chunked\r\n", 400),
                 (b"Transfer-Encoding: chunked\r\nContent-Length: 3\r\n", 400)]
        for headers, status in cases:
            got = self.raw(self.request(b"/v1/refresh", b"POST", headers, b"abc"))
            self.assertEqual(got[0], status, headers[:60])
            self.assertEqual(json.loads(got[1]),
                             {"error": "bad_request" if status == 400 else "too_large"})
        self.assertEqual(self.jobs.calls, [])
        # no length: no body
        got = self.raw(self.request(b"/v1/refresh", b"POST"))
        self.assertEqual(got, (202, b'{"job": "' + b"f" * 32 + b'"}'))
        got = self.raw(self.request(b"/v1/refresh", b"POST", b"Content-Length: 0003\r\n", b"abc"))
        self.assertEqual(got[0], 202)

    def test_body_on_a_get_closes_the_connection(self):
        """What a client sent and was not read is never taken for the next request."""
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            smuggled = self.request(b"/v1/refresh", b"POST")
            s.sendall(self.request(b"/v1/health", headers=b"Content-Length: %d\r\n"
                                   % len(smuggled), body=smuggled))
            resp = http.client.HTTPResponse(s, method="GET")
            resp.begin()
            resp.read()
            self.assertEqual(resp.status, 200)
            self.assertTrue(resp.will_close)
            self.assertEqual(s.recv(100), b"")
        self.assertEqual(self.jobs.calls, [("health",)])

    def test_body_never_arrives(self):
        """With a short timeout: the connection is dropped and no job is asked for."""
        self.server.RequestHandlerClass.timeout = 0.3
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            s.sendall(self.request(b"/v1/refresh", b"POST", b"Content-Length: 10\r\n", b"abc"))
            started = time.monotonic()
            self.assertEqual(s.recv(100), b"")
            self.assertLess(time.monotonic() - started, 5)
        self.assertEqual(self.jobs.calls, [])

    def test_slow_client_does_not_hold_the_service(self):
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as slow:
            slow.sendall(b"GET /v1/health HTTP/1.1\r\nHost: x\r\n")  # and nothing more
            started = time.monotonic()
            self.assertEqual(self.json("GET", "/v1/health")[0], 200)
            self.assertLess(time.monotonic() - started, 2)
            with socket.create_connection(("127.0.0.1", self.port), timeout=10) as stalled:
                stalled.sendall(self.request(b"/v1/refresh", b"POST", b"Content-Length: 10\r\n"))
                self.assertEqual(self.json("GET", "/v1/editions")[0], 200)

    def test_handler_timeout(self):
        self.assertEqual(self.server.RequestHandlerClass.timeout, app.TIMEOUT)
        self.assertTrue(self.server.daemon_threads)


class FailureTest(ServiceCase):
    def test_store_raises(self):
        self.store.fail = RuntimeError(SECRET + " " + TOKEN)
        for path in ("/v1/editions", "/v1/editions/latest", "/v1/editions/2026-12-15-0630",
                     "/v1/editions/2026-12-15-0630/img/0123456789ab.jpg"):
            status, data, resp = self.call("GET", path)
            self.assertEqual((status, json.loads(data)), (500, {"error": "failed"}), path)
        self.assertTrue(self.logged)
        for line in self.logged:
            self.assertIn("RuntimeError", line)
        self.store.fail = None
        self.assertEqual(self.json("GET", "/v1/editions"), (200, {"editions": []}))

    def test_jobs_raise(self):
        self.jobs.fail = OSError(2, SECRET, "/var/lib/news/" + SECRET)
        for method, path in (("GET", "/v1/health"), ("POST", "/v1/refresh"),
                             ("GET", "/v1/jobs/" + JOB)):
            self.assertEqual(self.json(method, path), (500, {"error": "failed"}), path)
        self.assertEqual(len(self.logged), 3)
        self.assertNotIn("/var/lib", "\n".join(self.logged))
        self.jobs.fail = None
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)

    def test_bad_value_from_jobs(self):
        self.jobs.jobs[JOB]["done"] = float("nan")
        self.assertEqual(self.json("GET", "/v1/jobs/" + JOB), (500, {"error": "failed"}))
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)


class PagesTest(ServiceCase):
    pages = True

    def test_pages_hook(self):
        status, data, resp = self.call("GET", "/fonti", token=None)
        self.assertEqual((status, data), (200, b"<p>fonti</p>"))
        self.assertEqual(resp.getheader("Content-Type"), "text/html; charset=utf-8")
        self.assertEqual(self.json("GET", "/altro", token=None), (404, {"error": "not_found"}))
        self.assertEqual(self.json("POST", "/altro", token=None, body=b"x" * 100),
                         (404, {"error": "not_found"}))
        self.assertEqual(self.fake_pages.paths, ["/fonti", "/altro", "/altro"])
        # /v1/ never goes to the pages, with or without the token
        self.assertEqual(self.json("GET", "/v1/health", token=None)[0], 401)
        self.assertEqual(self.json("GET", "/v1/nope")[0], 404)
        self.assertEqual(self.json("GET", "/v1/health")[0], 200)
        basic = "Basic " + base64.b64encode(("x:" + TOKEN).encode()).decode()
        self.assertEqual(self.json("GET", "/v1/health", auth=basic)[0], 401)
        self.assertEqual(self.fake_pages.paths, ["/fonti", "/altro", "/altro"])

    def test_no_version_never_reaches_pages(self):
        with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
            s.sendall(b"GET /fonti\r\n\r\n")
            resp = http.client.HTTPResponse(s, method="GET")
            resp.begin()
            self.assertEqual((resp.status, json.loads(resp.read())),
                             (400, {"error": "bad_request"}))
        self.assertEqual(self.fake_pages.paths, [])

    def test_pages_raise(self):
        self.fake_pages.fail = ValueError(SECRET)
        self.assertEqual(self.json("GET", "/fonti", token=None), (500, {"error": "failed"}))
        self.assertEqual(len(self.logged), 1)
        self.assertIn("ValueError", self.logged[0])
        self.fake_pages.fail = None
        self.assertEqual(self.call("GET", "/fonti", token=None)[0], 200)


class MainCase(unittest.TestCase):
    """The settings and the prompts `python -m news` starts with."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.prompts = os.path.join(self.dir, "prompts")
        os.makedirs(self.prompts)
        for name in ("choose.md", "write.md", "pick.md", "translate.md"):
            with open(os.path.join(self.prompts, name), "w") as f:
                f.write("instructions")

    def settings(self, **changes):
        data = {"token": TOKEN, "data_dir": os.path.join(self.dir, "data"),
                "prompts_dir": self.prompts, "listen": "127.0.0.1", "port": 0,
                "schedule": [],  # no edition is ever due: nothing reaches the network
                "claude": {"command": os.path.join(self.dir, "no-claude"),
                           "home": os.path.join(self.dir, "home")}}
        data.update(changes)
        return data

    def write(self, content):
        path = os.path.join(self.dir, "config.json")
        with open(path, "w", encoding="utf-8") as f:
            f.write(content if isinstance(content, str) else json.dumps(content))
        return path



class StopTest(MainCase):
    """What ends the service, tried inside this process: nothing here serves for real."""

    def test_stop_is_not_an_exception(self):
        self.assertTrue(issubclass(service._Stop, BaseException))
        self.assertFalse(issubclass(service._Stop, Exception))
        with self.assertRaises(service._Stop):
            service._stop(signal.SIGTERM, None)

    def test_a_stop_while_a_connection_is_being_taken_ends_serving(self):
        # SIGTERM's handler runs wherever the main thread is: here, inside the server's
        # handling of a connection, where an Exception is that connection's failure.
        config = {"token": TOKEN, "listen": "127.0.0.1", "port": 0,
                  "claude": {"model": "haiku", "effort": "high"}}
        server = app.make_server(config, None, store.Store(os.path.join(self.dir, "data")), None)
        self.addCleanup(server.server_close)

        def process_request(request, client_address):
            raise service._Stop()
        server.process_request = process_request
        client = socket.create_connection(("127.0.0.1", server.server_address[1]), timeout=10)
        self.addCleanup(client.close)
        watchdog = threading.Timer(3, server.shutdown)  # were the stop taken for a failure
        watchdog.start()
        self.addCleanup(watchdog.join)
        self.addCleanup(watchdog.cancel)
        with mock.patch("sys.stderr", io.StringIO()):
            with self.assertRaises(service._Stop):
                server.serve_forever(0.05)

    def test_a_failure_right_after_the_jobs_start_still_closes_everything(self):
        closed, handlers = [], []

        class Jobs:
            def __init__(self, *args):
                pass

            def close(self):
                closed.append("jobs")

        class Saved(Jobs):
            def close(self):
                closed.append("saved")

        make_server = app.make_server

        def spied(*args):
            server = make_server(*args)
            close = server.server_close
            server.server_close = lambda: (closed.append("server"), close())[1]
            return server

        def fake_signal(number, handler):
            handlers.append((number, handler))
            if len(handlers) == 1:
                raise ValueError("signal only works in main thread")

        path = self.write(self.settings())
        with mock.patch.object(service, "_logging", create=True), \
                mock.patch.object(service.jobs, "Jobs", Jobs), \
                mock.patch.object(service.saved, "Saved", Saved), \
                mock.patch.object(service.app, "make_server", spied), \
                mock.patch.object(service.signal, "signal", fake_signal):
            with self.assertRaises(ValueError):
                service.main(["--config", path])
        # the links first: while an edition is waited for, a link cut short must not be dropped
        self.assertEqual(closed, ["server", "saved", "jobs"])
        self.assertEqual(handlers, [(signal.SIGTERM, service._stop),
                                    (signal.SIGTERM, signal.SIG_IGN)])

    def test_a_stop_that_comes_with_the_first_line_of_the_log_is_a_clean_end(self):
        closed = []

        class Jobs:
            def __init__(self, *args):
                pass

            def close(self):
                closed.append("jobs")

        def info(*args):
            raise service._Stop()

        path = self.write(self.settings())
        with mock.patch.object(service, "_logging", create=True), \
                mock.patch.object(service.jobs, "Jobs", Jobs), \
                mock.patch.object(service.signal, "signal"), \
                mock.patch.object(service.log, "info", info):
            self.assertEqual(service.main(["--config", path]), 0)
        self.assertEqual(closed, ["jobs"])


class MainTest(MainCase):
    """python -m news, as a process of its own."""

    def run_main(self, path):
        return subprocess.run([sys.executable, "-m", "news", "--config", path], cwd=SERVER_DIR,
                              capture_output=True, text=True, timeout=30)

    def assert_fails(self, path, says):
        done = self.run_main(path)
        self.assertEqual(done.returncode, 2, done.stderr)
        self.assertEqual(done.stdout, "")
        lines = done.stderr.splitlines()
        self.assertEqual(len(lines), 1, done.stderr)
        self.assertIn(says, lines[0])
        for secret in (TOKEN, self.dir, "/var", "127.0.0.1", SECRET):
            self.assertNotIn(secret, done.stderr)
        return lines[0]

    def test_bad_settings(self):
        self.assert_fails(self.write('{"token": "' + TOKEN + '", ' + SECRET), "JSON")
        self.assert_fails(self.write(self.settings(token=SECRET)), "token")
        self.assert_fails(self.write(self.settings(port="x" + TOKEN)), "port")
        self.assert_fails(os.path.join(self.dir, "missing.json"), "config")
        os.unlink(os.path.join(self.dir, "config.json"))
        self.assertFalse(os.path.exists(os.path.join(self.dir, "data")))

    def test_no_prompts(self):
        os.unlink(os.path.join(self.prompts, "write.md"))
        self.assert_fails(self.write(self.settings()), "prompts")

    def test_data_folder(self):
        blocker = os.path.join(self.dir, "file")
        with open(blocker, "w") as f:
            f.write("x")
        self.assert_fails(self.write(self.settings(data_dir=os.path.join(blocker, "data"))),
                          "data")

    def test_port_in_use(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            s.listen()
            line = self.assert_fails(self.write(self.settings(port=s.getsockname()[1])), "port")
        self.assertNotIn("Traceback", line)
        # the port is taken before Jobs starts: no state, no run folder used
        self.assertFalse(os.path.exists(os.path.join(self.dir, "data", "state.json")))

    def start(self, settings):
        """The service as a process, once it listens: (the process, its port, the lines it
        wrote until then)."""
        proc = subprocess.Popen([sys.executable, "-m", "news", "--config", self.write(settings)],
                                cwd=SERVER_DIR, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                text=True)
        self.addCleanup(proc.kill)
        lines = []
        while True:
            line = proc.stderr.readline()
            if not line:
                self.fail("the service ended: " + "".join(lines))
            lines.append(line)
            m = re.search(r"listening on port (\d+)", line)
            if m:
                return proc, int(m.group(1)), lines

    def test_unknown_settings_are_named_once_at_start(self):
        settings = self.settings(max_storie=12)
        settings["claude"]["timout"] = 900
        settings[SECRET] = SECRET  # not what a setting is called: counted, not shown
        proc, port, lines = self.start(settings)
        proc.send_signal(signal.SIGTERM)
        out, err = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(lines, [
            "WARNING news: settings that are not known, and not used: "
            "claude.timout, max_storie, 1 more\n",
            "INFO news: listening on port %d\n" % port])
        self.assertEqual((out, err), ("", ""))

    def test_the_news_go_on_without_the_saved_articles(self):
        settings = self.settings(add_token=ADD_TOKEN)
        os.makedirs(settings["data_dir"])
        with open(os.path.join(settings["data_dir"], "saved"), "w") as f:
            f.write("a file where the folder goes")
        proc, port, lines = self.start(settings)
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        self.addCleanup(conn.close)
        answers = []
        for method, path, token in (("GET", "/v1/health", TOKEN), ("GET", "/v1/saved", TOKEN),
                                    ("POST", "/v1/add", ADD_TOKEN)):
            conn.request(method, path, body=b"{}" if method == "POST" else None,
                         headers={"Authorization": "Bearer " + token})
            resp = conn.getresponse()
            resp.read()
            answers.append(resp.status)
        proc.send_signal(signal.SIGTERM)
        out, err = proc.communicate(timeout=20)
        self.assertEqual(answers, [200, 404, 500])
        self.assertEqual(lines, ["ERROR news: the saved articles cannot be used: FileExistsError\n",
                                 "INFO news: listening on port %d\n" % port])
        self.assertEqual((proc.returncode, out, err), (0, "", ""))

    def test_known_settings_say_nothing(self):
        proc, port, lines = self.start(self.settings())
        proc.send_signal(signal.SIGTERM)
        out, err = proc.communicate(timeout=20)
        self.assertEqual(lines, ["INFO news: listening on port %d\n" % port])
        self.assertEqual((proc.returncode, out, err), (0, "", ""))

    def test_only_the_services_own_lines_reach_the_log(self):
        # The libraries that read the pages log addresses and text: a page with no article
        # in it, read as the pipeline reads it, and then a line from each of them.
        code = """if True:
            import logging
            from news import __main__ as service, extract
            service._logging()
            page = b"<html><head><title>x</title></head><body><p>y</p></body></html>"
            extract.article(page, "https://www.esempio.it/2026/12/15/una-pagina-vuota")
            for name in ("trafilatura", "trafilatura.core", "htmldate.core", "courlan.clean"):
                logging.getLogger(name).error("not passed on: https://www.esempio.it/x")
                logging.getLogger(name).warning("nor this")
            logging.getLogger("news.jobs").info("a line of the service")
            logging.getLogger("news").debug("too fine")
            logging.getLogger("altro").info("not at this level")
            logging.getLogger("altro").warning("a warning of somebody else")
        """
        done = subprocess.run([sys.executable, "-c", code], cwd=SERVER_DIR, capture_output=True,
                              text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stderr.splitlines(), ["INFO news.jobs: a line of the service",
                                                    "WARNING altro: a warning of somebody else"])

    def test_serves_and_stops_on_sigterm(self):
        path = self.write(self.settings())
        proc = subprocess.Popen([sys.executable, "-m", "news", "--config", path],
                                cwd=SERVER_DIR, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                text=True)
        self.addCleanup(proc.kill)
        line = proc.stderr.readline()
        m = re.search(r"listening on port (\d+)", line)
        self.assertIsNotNone(m, line)
        conn = http.client.HTTPConnection("127.0.0.1", int(m.group(1)), timeout=10)
        conn.request("GET", "/v1/health", headers={"Authorization": "Bearer " + TOKEN})
        resp = conn.getresponse()
        health = json.loads(resp.read())
        conn.close()
        self.assertEqual(resp.status, 200)
        self.assertEqual(health, {"ok": True, "model": "haiku", "effort": "medium",
                                  "latest": None, "last_failure": None, "running": False,
                                  "source_failures": None})
        proc.send_signal(signal.SIGTERM)
        out, err = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, err)
        rest = line + err
        for secret in (TOKEN, self.dir, "127.0.0.1", "/v1/health", "Traceback"):
            self.assertNotIn(secret, rest)


if __name__ == "__main__":
    unittest.main()
