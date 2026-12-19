"""The HTTP service the e-reader calls. JSON in, JSON out, a bearer token on every call.

Nothing printed here carries a token, a title or a text: the default access log is off.
"""
import hmac
import json
import logging
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import schema
from .books import BOOK_ID
from .engines import EFFORTS, MODEL_NAME

log = logging.getLogger(__name__)

JOB_ID = re.compile(r"^[0-9a-f]{32}$")
POSITION_KEYS = ("xpointer", "page", "pages", "percent")
DRAIN_LIMIT = 8 * 1024 * 1024  # of an oversized body, thrown away unread
MAX_FIELD = 300  # title, authors, language strings


class BadRequest(Exception):
    def __init__(self, field):
        super().__init__(field)
        self.field = field


def _opt_str(data, field):
    value = data.get(field)
    if value is not None and not isinstance(value, str):
        raise BadRequest(field)
    return value[:MAX_FIELD] if value else None


def _number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _position(value):
    if value is None:
        return None
    if not isinstance(value, dict):
        raise BadRequest("position")
    clean = {}
    for key in POSITION_KEYS:
        item = value.get(key)
        if item is not None and not (_number(item) or isinstance(item, str)):
            raise BadRequest("position")
        clean[key] = item[:MAX_FIELD] if isinstance(item, str) else item
    return clean


def parse_request(data):
    """The cleaned request, or BadRequest naming the field."""
    if not isinstance(data, dict):
        raise BadRequest("json")
    book = data.get("book")
    if not isinstance(book, dict):
        raise BadRequest("book")
    book_id = book.get("id")
    if not isinstance(book_id, str) or not BOOK_ID.fullmatch(book_id):
        raise BadRequest("book.id")
    text = data.get("text")
    if not isinstance(text, str) or not text.strip():
        raise BadRequest("text")
    covers = data.get("covers")
    if covers is not None:
        if not (isinstance(covers, dict) and _number(covers.get("from")) and _number(covers.get("to"))):
            raise BadRequest("covers")
        covers = {"from": covers["from"], "to": covers["to"]}
    truncated = data.get("truncated", False)
    if not isinstance(truncated, bool):
        raise BadRequest("truncated")
    previous = data.get("previous")
    if previous is not None:
        previous, why = schema.validate(previous)
        if previous is None:
            raise BadRequest("previous")
    for field in ("title", "authors"):
        if book.get(field) is not None and not isinstance(book[field], str):
            raise BadRequest("book." + field)
    # The reader's choice of model and effort for the `claude` engine: they end on a command
    # line (a list, no shell), so a model is a plain name and an effort one of Claude Code's
    model = data.get("model")
    if model is not None and not (isinstance(model, str) and MODEL_NAME.fullmatch(model)):
        raise BadRequest("model")
    effort = data.get("effort")
    if effort is not None and not (isinstance(effort, str) and effort in EFFORTS):
        raise BadRequest("effort")
    return {
        "book": {"id": book_id, "title": (book.get("title") or "")[:MAX_FIELD],
                 "authors": (book.get("authors") or "")[:MAX_FIELD]},
        "position": _position(data.get("position")),
        "text": text, "truncated": truncated, "covers": covers,
        "language_hint": _opt_str(data, "language_hint"),
        "language_forced": _opt_str(data, "language_forced"),
        "previous": previous, "model": model, "effort": effort,
    }


def stored_book(books, book_id):
    """What GET /v1/books/<id> serves, or None. latest.json sits in a folder the `claude`
    engine can write to, so it is checked again before it goes out."""
    if not BOOK_ID.fullmatch(book_id):
        return None
    latest = books.latest(book_id)
    result = None
    if isinstance(latest, dict):
        result, _ = schema.validate(latest.get("result"))
    if result is None:
        if latest is not None:
            log.warning("latest.json of book %s does not validate", book_id)
        return None
    made, engine = latest.get("made"), latest.get("engine")
    try:
        position = _position(latest.get("position"))
    except BadRequest:
        position = None
    return {"result": result, "position": position,
            "made": made if isinstance(made, str) else None,
            "engine": engine if isinstance(engine, str) else None}


def make_server(config, jobs, books):
    token = config["token"].encode("utf-8")
    max_body = config["max_body"]

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        timeout = 30  # a stalled client must not hold a thread forever

        def log_message(self, format, *args):
            pass  # paths and headers may carry secrets

        def _send(self, status, data, close=False):
            payload = json.dumps(data, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            if close:
                self.send_header("Connection", "close")
                self.close_connection = True
            self.end_headers()
            self.wfile.write(payload)

        def _error(self, status, message, detail=None, close=False):
            error = {"message": message}
            if detail is not None:
                error["detail"] = detail
            self._send(status, {"error": error}, close)

        def _authorized(self):
            header = self.headers.get("Authorization") or ""
            given = header[7:] if header.startswith("Bearer ") else ""
            return hmac.compare_digest(given.encode("utf-8"), token)

        def _guard(self):
            if self._authorized():
                return True
            self._error(401, "unauthorized", close=True)
            return False

        def do_GET(self):
            if not self._guard():
                return
            path = self.path.split("?", 1)[0]
            if path == "/v1/health":
                block = config.get(config["engine"]) or {}
                # model, effort: the settings' own, used when a request names none (null:
                # the engine's)
                return self._send(200, {"ok": True, "engine": config["engine"],
                                        "model": block.get("model"), "effort": block.get("effort")})
            m = re.fullmatch(r"/v1/jobs/([0-9a-f]{32})", path)
            if m:
                job = jobs.get(m.group(1))
                return self._send(200, job) if job else self._error(404, "not_found")
            m = re.fullmatch(r"/v1/books/([^/]+)", path)
            if m:
                found = stored_book(books, m.group(1))
                return self._send(200, found) if found else self._error(404, "not_found")
            self._error(404, "not_found")

        def do_DELETE(self):
            """DELETE /v1/books/<id>: everything kept about the book goes (the reader's bin,
            and its "made again from the start"). 200 whether or not there was anything;
            409 while a replay of the book waits or runs."""
            if not self._guard():
                return
            m = re.fullmatch(r"/v1/books/([^/]+)", self.path.split("?", 1)[0])
            if not m or not BOOK_ID.fullmatch(m.group(1)):
                return self._error(404, "not_found")
            try:
                had = jobs.forget(m.group(1))
            except OSError as e:
                log.error("book=%s cannot be forgotten (%s)", m.group(1), type(e).__name__)
                return self._error(500, "cannot_delete")
            if had is None:
                return self._error(409, "busy")
            log.info("book=%s forgotten (had a folder: %s)", m.group(1), had)
            self._send(200, {"ok": True, "deleted": had})

        def do_POST(self):
            if not self._guard():
                return
            if self.path.split("?", 1)[0] != "/v1/magic-lens":
                return self._error(404, "not_found", close=True)
            length = self.headers.get("Content-Length")
            if not length or not (length.isascii() and length.isdigit()):  # never "¹²"
                return self._error(400, "bad_request", "content_length", close=True)
            if int(length) > max_body:
                # Discard (never keep) a bounded amount so the client can finish sending and
                # read the answer; past the bound the connection is just closed.
                left = min(int(length), DRAIN_LIMIT)
                while left > 0:
                    chunk = self.rfile.read(min(left, 65536))
                    if not chunk:
                        break
                    left -= len(chunk)
                return self._error(413, "too_large", close=True)
            raw = self.rfile.read(int(length))
            try:
                request = parse_request(json.loads(raw.decode("utf-8")))
            except (ValueError, RecursionError):
                return self._error(400, "bad_request", "json")
            except BadRequest as e:
                return self._error(400, "bad_request", e.field)
            job_id = jobs.submit(request)
            if job_id is None:
                return self._error(429, "busy")
            self._send(202, {"job": job_id})

    server = ThreadingHTTPServer((config["listen"], config["port"]), Handler)
    server.daemon_threads = True
    return server
