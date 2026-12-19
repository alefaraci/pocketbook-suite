"""Configuration and the job queue.

One worker thread runs the replays one at a time. A job: prepare the book's folder, save the
request and the text, run the engine, save the result. The `claude` engine runs in a fresh
copy of the book's history (run/<id>/), made just before and removed just after; if it cannot
be made, Claude Code is not started. The worker never dies: any exception
becomes an "engine_failed" error with a fixed detail.
Nothing here logs the title, the text, the token or a key.
"""
import collections
import json
import logging
import os
import queue
import threading
import time
import traceback
import uuid

from . import engines, prompt

log = logging.getLogger(__name__)

ENGINES = ("claude", "anthropic", "openai")
MIN_TOKEN = 32
KEEP_JOBS = 50
DEFAULTS = {"listen": "0.0.0.0", "port": 8790, "max_body": 4194304, "max_queue": 3}


class ConfigError(ValueError):
    """The message names the field, never its value."""


def _int(config, field, minimum):
    value = config[field]
    if isinstance(value, bool) or not isinstance(value, int) or value < minimum:
        raise ConfigError("config field '%s' must be an integer >= %d" % (field, minimum))


def load_config(path):
    try:
        with open(path, encoding="utf-8") as f:
            config = json.load(f)
    except OSError as e:
        raise ConfigError("cannot read the config file (%s)" % type(e).__name__)
    except ValueError:
        raise ConfigError("the config file is not valid JSON")
    if not isinstance(config, dict):
        raise ConfigError("the config file must hold a JSON object")
    for field in ("token", "engine", "data_dir", "prompts_dir"):
        if not isinstance(config.get(field), str) or not config[field]:
            raise ConfigError("config field '%s' is missing or not a string" % field)
    if len(config["token"]) < MIN_TOKEN:
        raise ConfigError("config field 'token' must have at least %d characters" % MIN_TOKEN)
    if config["engine"] not in ENGINES:
        raise ConfigError("config field 'engine' must be one of: " + ", ".join(ENGINES))
    for field, value in DEFAULTS.items():
        config.setdefault(field, value)
    if not isinstance(config["listen"], str):
        raise ConfigError("config field 'listen' must be a string")
    _int(config, "port", 0)
    _int(config, "max_body", 1)
    _int(config, "max_queue", 0)
    block = config.get(config["engine"])
    if not isinstance(block, dict):
        raise ConfigError("config block '%s' is missing" % config["engine"])
    if config["engine"] == "claude" and not (isinstance(block.get("home"), str) and block["home"]):
        raise ConfigError("config field 'claude.home' is missing")
    return config


class Jobs:
    def __init__(self, config, books, run=engines.run):
        self.config = config
        self.books = books
        self.run = run
        self.prompts = prompt.load(config["prompts_dir"])
        self._lock = threading.Lock()
        self._jobs = collections.OrderedDict()
        self._by_book = {}
        self._queue = queue.Queue()
        self._thread = threading.Thread(target=self._work, name="magic-lens-worker", daemon=True)
        self._thread.start()

    def close(self):
        self._queue.put(None)
        self._thread.join(10)

    # ---- the public side ------------------------------------------------------------------

    def submit(self, request):
        """Queue a replay and return the job id; the same book already waiting or running
        gives that job's id back. Returns None when the queue is full."""
        book_id = request["book"]["id"]
        with self._lock:
            existing = self._by_book.get(book_id)
            if existing:
                return existing
            active = len(self._by_book)
            if active >= self.config["max_queue"] + 1:  # one running + max_queue waiting
                return None
            job_id = uuid.uuid4().hex
            self._jobs[job_id] = {"state": "queued", "result": None, "error": None, "book": book_id}
            self._by_book[book_id] = job_id
            while len(self._jobs) > KEEP_JOBS:
                oldest = next(iter(self._jobs))
                if self._jobs[oldest]["state"] in ("queued", "running"):
                    break
                del self._jobs[oldest]
        self._queue.put((job_id, request))
        return job_id

    def forget(self, book_id):
        """Everything kept about the book removed (Books.forget): True if there was a
        folder, False if there was none; None, and nothing removed, while a replay of the
        book waits or runs. Under the lock a submit takes, so no job starts on half a
        folder. Raises OSError if the folder cannot be removed."""
        with self._lock:
            if book_id in self._by_book:
                return None
            return self.books.forget(book_id)

    def get(self, job_id):
        with self._lock:
            job = self._jobs.get(job_id)
            if job is None:
                return None
            return {"state": job["state"], "result": job["result"], "error": job["error"]}

    # ---- the worker -----------------------------------------------------------------------

    def _finish(self, job_id, book_id, state, result, error):
        with self._lock:
            job = self._jobs[job_id]
            job.update(state=state, result=result, error=error)
            self._by_book.pop(book_id, None)

    def _work(self):
        while True:
            item = self._queue.get()
            if item is None:
                return
            job_id, request = item
            book_id = request["book"]["id"]
            with self._lock:
                self._jobs[job_id]["state"] = "running"
            started = time.monotonic()
            try:
                outcome = self._process(request)
            except BaseException as e:  # the worker must never die
                # Frames only: an exception's own text could carry the title or the text.
                log.error("job %s crashed: %s\n%s", job_id, type(e).__name__,
                          "".join(traceback.format_tb(e.__traceback__)))
                outcome = {"ok": False, "message": "engine_failed", "detail": "internal_error"}
            seconds = time.monotonic() - started
            if outcome.get("ok"):
                self._finish(job_id, book_id, "done", outcome["result"], None)
                label = "ok"
            else:
                error = {"message": outcome.get("message") or "engine_failed",
                         "detail": outcome.get("detail")}
                self._finish(job_id, book_id, "error", None, error)
                label = "error:" + str(error["message"])
            # model: asked by the request, else what the engine says it ran (engines.py)
            log.info("job=%s book=%s engine=%s model=%s effort=%s outcome=%s seconds=%.1f",
                     job_id, book_id, self.config["engine"],
                     request.get("model") or outcome.get("model") or "-",
                     request.get("effort") or "-", label, seconds)

    def _process(self, request):
        book = request["book"]
        folder = self.books.prepare(book)
        previous = request.get("previous")
        saved = {k: request.get(k) for k in ("position", "truncated", "covers",
                                             "language_hint", "language_forced")}
        n, text_file, previous_file = self.books.save_request(
            book["id"], prompt.frame(request["text"]), saved, previous)
        args = {"text": request["text"], "truncated": request.get("truncated"),
                "covers": request.get("covers"), "language_hint": request.get("language_hint"),
                "language_forced": request.get("language_forced"), "previous": previous}
        # model and effort: the reader's choice for the `claude` engine (app.py checked them)
        job = {"folder": folder, "args": args, "prompts": self.prompts,
               "text_file": text_file, "previous_file": previous_file,
               "model": request.get("model"), "effort": request.get("effort")}
        if self.config["engine"] == "claude":
            outcome = self._run_in_copy(book["id"], job)
        else:
            outcome = self.run(self.config, job)
        if outcome.get("ok"):
            self.books.save_result(book["id"], n, outcome["result"], request.get("position"),
                                   self.config["engine"])
        return outcome

    def _run_in_copy(self, book_id, job):
        """Claude Code never runs in the book's folder: only in a fresh copy of its history,
        so nothing the model writes there reaches the book or a later run."""
        try:
            run = self.books.run_folder(book_id)
        except OSError as e:
            log.error("book=%s run folder failed: %s", book_id, type(e).__name__)
            self.books.clear_run(book_id)
            return {"ok": False, "message": "engine_failed", "detail": "run_folder"}
        try:
            return self.run(self.config, dict(job, folder=run))
        finally:
            self.books.clear_run(book_id)  # logs if it cannot; the next run starts by removing it
