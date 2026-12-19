"""The HTTP service the e-reader calls: the editions, their photos, a new edition on request, the
articles saved from Safari; and the one address the Shortcut sends a link to.

Every path under /v1/ wants `Authorization: Bearer <token>`, checked before the path is even
looked at, so that without the token every route, existing or not, gives the same 401. Only
/v1/add has a key of its own, `add_token`, which opens nothing else and without which, in the
settings, it stays closed; the reader's does not open it. The Shortcut shows what it answers as
it is: one line of plain text in Italian (ADD_ANSWERS). Other paths go to `pages` (the sources
page, which does its own authentication) or are not found.

Requests are not trusted. A path is never decoded or normalised: the names in it are matched
as they come against the patterns of an edition, a photo and a job, and one that does not
match is not found without asking `store` or `jobs`; `saved` matches those it is given itself.
A body is read only on POST /v1/refresh, at most MAX_BODY bytes and ignored, and on POST
/v1/add, at most MAX_LINK bytes of JSON; a request that brought a body that was not read is
answered with the connection closed, so that the body is never taken for the next request.

The log gets the class of an exception and nothing else: no access log, no address, no path,
no header. Nothing from an edition, a job or a saved article ever goes into a header or an HTML
page: an edition goes out as the JSON it is stored as.
"""
import email.message
import hmac
import json
import logging
import os
import re
import stat
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import edition

log = logging.getLogger(__name__)

# Seconds a connection may wait for a read or a write before it is dropped. Each connection
# has a thread of its own, so a slow or stalled client holds only its own thread, and for at
# most this long at each step; a photo of a few hundred KB to the reader over a VPN takes far
# less. Read by make_server.
TIMEOUT = 30
MAX_BODY = 1024  # bytes of a POST /v1/refresh body read (and thrown away)
MAX_LINK = 4096  # bytes of a POST /v1/add body
MAX_PHOTO = 16 * 1024 * 1024  # bytes of a photo served; a larger file is not one of ours
JSON = "application/json; charset=utf-8"
TEXT = "text/plain; charset=utf-8"
ADD = "/v1/add"
JOB_ID = re.compile(r"[0-9a-f]{32}")
READ = ("GET", "HEAD")
# path pattern, methods, what answers; a group is a name, matched again before use
ROUTES = (
    (re.compile(r"/v1/health"), READ, "health"),
    (re.compile(r"/v1/editions"), READ, "editions"),
    (re.compile(r"/v1/editions/([^/]*)"), READ, "edition"),
    (re.compile(r"/v1/editions/([^/]*)/img/([^/]*)"), READ, "photo"),
    (re.compile(r"/v1/refresh"), ("POST",), "refresh"),
    (re.compile(r"/v1/jobs/([^/]*)"), READ, "job"),
    (re.compile(ADD), ("POST",), "add"),
    (re.compile(r"/v1/saved"), READ, "saved"),
    (re.compile(r"/v1/saved/([^/]*)/img/([^/]*)"), READ, "saved_photo"),
)
# What /v1/add answers: to what saved.add returns, when it fails, and to a wrong key
# (`_error` gives the lines of "bad" and "failed" with a status of its own)
ADD_ANSWERS = {
    "new": (200, "Articolo inviato alle News di PocketBook"),
    "known": (200, "Articolo già presente nelle News di PocketBook"),
    "bad": (400, "Questo non è il link di una pagina"),
    "full": (503, "News ha già troppi link in attesa"),
    "failed": (500, "News non è riuscito a salvare il link"),
    "unauthorized": (401, "La chiave del comando non è giusta"),
}
CHALLENGE = (("WWW-Authenticate", "Bearer"),)  # with every 401
# The service's codes for the errors http.server answers by itself
ERRORS = {400: "bad_request", 408: "timeout", 413: "too_large", 414: "too_long",
          431: "too_large", 501: "not_implemented", 505: "bad_version"}


def _json(data):
    # ASCII: what a job reports cannot fail to encode. ValueError for NaN.
    return json.dumps(data, ensure_ascii=True, allow_nan=False).encode("ascii")


def _read_photo(path):
    """The bytes of the regular file at `path`, or None: gone (pruned since its path was
    given), a link (never followed), not a regular file, over MAX_PHOTO."""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(path, flags)
    except (OSError, ValueError):
        return None
    try:
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                return None
            data = f.read(MAX_PHOTO + 1)
    except OSError:
        return None
    return data if len(data) <= MAX_PHOTO else None


class _Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        """An exception out of a connection's handler, mostly before `_serve` (reading the
        request line or the headers, http.server's own error answers): nothing for a client
        that went away or was too slow, else one line with the class. socketserver's own
        prints the traceback and the client's address."""
        error = sys.exc_info()[1]
        if not isinstance(error, (ConnectionError, TimeoutError)):
            log.error("connection failed: %s", type(error).__name__)


def make_server(config, jobs, store, pages=None):
    """The service on config["listen"], config["port"], not yet serving; OSError if the
    port cannot be had. `jobs` is kept as `server.jobs` and read at each request: it may be
    set there after this returns, before serving (__main__ takes the port first, so that no
    job starts when the port is in use). `server.saved`, None until it is set there too, is the
    collection of the saved articles; without it none is listed and no link taken. `pages`, if
    given, has `handle(handler) -> bool`: it is offered every request whose path is not under
    /v1/, and may answer it with the handler's `read_body` and `send_bytes`."""
    token = config["token"].encode("utf-8")
    add_token = config["add_token"].encode("utf-8") if "add_token" in config else None
    model = config["claude"]["model"]
    effort = config["claude"]["effort"]

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        timeout = TIMEOUT

        # --- what http.server does by itself -------------------------------------------

        def version_string(self):
            return "news"  # not Python's version

        def log_message(self, format, *args):
            pass  # the access log: paths and headers are what a client sent

        def send_response(self, code, message=None):
            self._started = True
            super().send_response(code, message)

        def send_error(self, code, message=None, explain=None):
            """http.server's own errors (a bad request line, headers too long or too
            many), as the service's own, the connection closed. Always with a status
            line and headers: to a request it took for HTTP/0.9, http.server would send
            the body alone, and which requests it takes for that depends on its version."""
            if getattr(self, "request_version", None) == "HTTP/0.9":
                self.request_version = ""
            self._error(code, ERRORS.get(code, "error"), close=True)

        def __getattr__(self, name):
            # Any method http.server is given (it looks for do_<METHOD>) is answered here,
            # with a 405 on a route or a 404 elsewhere, never with http.server's 501.
            if name.startswith("do_"):
                return self._serve
            raise AttributeError(name)

        # --- for this module and for `pages` -------------------------------------------

        def send_bytes(self, status, content_type, payload, headers=(), close=False):
            """Answer with `payload`. Content-Length is always set; to HEAD the body is
            not sent. The connection is closed when asked, and when the request brought a
            body that was not read."""
            if self._unread_body():
                close = True
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            for name, value in headers:
                self.send_header(name, value)
            if close:
                self.send_header("Connection", "close")
                self.close_connection = True
            self.end_headers()
            if getattr(self, "command", None) != "HEAD":
                self.wfile.write(payload)

        def read_body(self, limit):
            """The request's body, at most `limit` bytes (b"" when there is none); or None,
            when it has been answered (400 for a length that is not one plain number or
            for a Transfer-Encoding, 413 over `limit`) or the connection has been dropped
            (the body did not arrive in time, or not whole): the caller then just returns."""
            lengths = self.headers.get_all("Content-Length") or []
            if self.headers.get("Transfer-Encoding") is not None or len(lengths) > 1:
                return self._error(400, "bad_request", close=True)
            if not lengths:
                self._consumed = True
                return b""
            length = lengths[0]
            if not (length.isascii() and length.isdigit()):  # never "-1", "1e3" or "¹²"
                return self._error(400, "bad_request", close=True)
            try:
                size = int(length)
            except ValueError:  # more digits than int() takes
                return self._error(400, "bad_request", close=True)
            if size > limit:
                return self._error(413, "too_large", close=True)
            try:
                data = self.rfile.read(size)
            except OSError:
                data = b""
            if len(data) < size:
                self.close_connection = True
                return None
            self._consumed = True
            return data

        # --- the requests --------------------------------------------------------------

        def _has_headers(self):
            # A request line with no version ("GET /path", or one cut short) is HTTP/0.9 to
            # http.server, which then leaves `headers` a plain dict or does not read them.
            return (getattr(self, "request_version", None) != "HTTP/0.9"
                    and isinstance(getattr(self, "headers", None), email.message.Message))

        def _unread_body(self):
            if not self._has_headers() or getattr(self, "_consumed", False):
                return False
            headers = self.headers
            if headers.get("Transfer-Encoding") is not None:
                return True
            return any(value.strip("0") for value in headers.get_all("Content-Length") or [])

        def _error(self, status, code, headers=(), close=False):
            if getattr(self, "path", "").partition("?")[0] == ADD:  # no path: a bad request line
                line = ADD_ANSWERS["failed" if status >= 500 else "bad"][1]
                return self.send_bytes(status, TEXT, line.encode("utf-8"), headers, close)
            self.send_bytes(status, JSON, _json({"error": code}), headers, close)

        def _authorized(self, key):
            """Whether the request brought `key`; never, when that is None."""
            header = self.headers.get("Authorization")
            if key is None or not isinstance(header, str):
                return False
            scheme, _, given = header.partition(" ")
            if scheme.lower() != "bearer":
                return False
            try:
                given = given.encode("utf-8")
            except UnicodeError:  # a lone surrogate: http.server's latin-1 never makes one
                return False
            return hmac.compare_digest(given, key)

        def _serve(self):
            self._started = False
            self._consumed = False
            what = "pages"
            try:
                if not self._has_headers():
                    # Answered as HTTP/1.x (http.server sends no status line to HTTP/0.9),
                    # before the token is looked for and before `pages` sees it.
                    self.request_version = ""
                    return self._error(400, "bad_request", close=True)
                path = self.path.partition("?")[0]
                if path == "/v1" or path.startswith("/v1/"):
                    what = "v1"
                    if path == ADD:
                        if not self._authorized(add_token):
                            return self._answer_add("unauthorized", CHALLENGE, close=True)
                    elif not self._authorized(token):
                        return self._error(401, "unauthorized", CHALLENGE, close=True)
                    for pattern, methods, name in ROUTES:
                        found = pattern.fullmatch(path)
                        if found:
                            if self.command not in methods:
                                return self._error(405, "method_not_allowed",
                                                   (("Allow", ", ".join(methods)),))
                            what = name
                            return getattr(self, "_" + name)(*found.groups())
                    return self._error(404, "not_found")
                if pages is not None and pages.handle(self):
                    return
                self._error(404, "not_found")
            except (ConnectionError, TimeoutError):
                self.close_connection = True  # the client went away
            except Exception as e:
                # The class only: an exception's text can carry a path or what was sent
                log.error("%s request failed: %s", what, type(e).__name__)
                self.close_connection = True
                if not self._started:
                    try:
                        self._error(500, "failed", close=True)
                    except Exception:  # nothing leaves here, whatever state the handler is in
                        self.close_connection = True

        do_GET = do_HEAD = do_POST = _serve

        def _health(self):
            health = self.server.jobs.health()
            self.send_bytes(200, JSON, _json({
                "ok": True, "model": model, "effort": effort,
                "latest": health.get("latest"), "last_failure": health.get("last_failure"),
                "running": health.get("running"),
                "source_failures": health.get("source_failures")}))

        def _editions(self):
            self.send_bytes(200, JSON, _json({"editions": store.list()}))

        def _edition(self, name):
            if name == "latest":
                edition_id = store.latest_id()
            else:
                edition_id = name if edition.EDITION_ID.fullmatch(name) else None
            obj = store.load(edition_id) if edition_id is not None else None
            if obj is None:
                return self._error(404, "no_edition")
            self.send_bytes(200, JSON, edition.dumps(obj))  # the bytes it is stored as

        def _photo(self, edition_id, file):
            path = None
            if edition.EDITION_ID.fullmatch(edition_id) and edition.PHOTO_FILE.fullmatch(file):
                path = store.photo_path(edition_id, file)
            self._send_photo(path)

        def _send_photo(self, path):
            data = _read_photo(path) if path is not None else None
            if data is None:
                return self._error(404, "no_photo")
            self.send_bytes(200, "image/jpeg", data)

        def _refresh(self):
            if self.read_body(MAX_BODY) is None:
                return
            self.send_bytes(202, JSON, _json({"job": self.server.jobs.refresh()}))

        def _job(self, job_id):
            job = self.server.jobs.get(job_id) if JOB_ID.fullmatch(job_id) else None
            if job is None:
                return self._error(404, "no_job")
            self.send_bytes(200, JSON, _json(job))

        def _add(self):
            body = self.read_body(MAX_LINK)
            if body is None:
                return
            try:
                sent = json.loads(body)
            except (ValueError, RecursionError):
                sent = None
            url = sent.get("url") if isinstance(sent, dict) else None
            saved = self.server.saved
            if saved is None:
                return self._answer_add("failed")
            try:
                outcome = saved.add(url) if isinstance(url, str) else "bad"
            except OSError as e:
                log.error("add request failed: %s", type(e).__name__)
                outcome = "failed"
            self._answer_add(outcome)

        def _answer_add(self, outcome, headers=(), close=False):
            status, line = ADD_ANSWERS[outcome]
            self.send_bytes(status, TEXT, line.encode("utf-8"), headers, close)

        def _saved(self):
            saved = self.server.saved
            if saved is None:
                return self._error(404, "not_found")
            self.send_bytes(200, JSON, saved.listing())

        def _saved_photo(self, article_id, file):
            saved = self.server.saved
            self._send_photo(saved.image(article_id, file) if saved is not None else None)

    server = _Server((config["listen"], config["port"]), Handler)
    server.jobs = jobs
    server.saved = None
    return server
