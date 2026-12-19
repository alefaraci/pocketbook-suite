"""One edition at a time, and the daily times.

A job makes one edition with `pipeline.make`: an `extra` one when someone asks (`refresh`),
a `morning` or `evening` one when its time comes (`tick`, every TICK_SECONDS). There is never
more than one job queued or running: `make` clears every run folder when it ends, so two
must never run at once, and whoever asks while one is on gets that one's id.

With threads=True a worker thread runs the jobs and a schedule thread calls `tick`; with
threads=False nothing runs by itself, and the caller (the tests) runs the queued job with
`run_queued` and calls `tick` by hand. No thread dies of an exception.

A scheduled slot (schedule.py) is done when its job ends well, with a new edition or with
nothing to put in the one there is (`changed` False: nothing is new, or nothing could be
written, which its warnings say), or when its retry fails too.
A job of a slot that fails is tried once more, `retry_minutes` after the last failure; an
`extra` that fails is not tried again, but it pushes back the retry a slot is waiting for.
What is done and the last failure, with the slot it leaves waiting, are kept in the state
(`done_slots`, `last_failure`) so that a restart neither makes a slot again nor tries a
failed one before its time; and in memory too, so that a state that cannot be written does
not make an edition every TICK_SECONDS. The state is changed only through
`store.state_update` (the pipeline changes other keys of it from the worker) and what is read
back from it is not trusted.

A slot is attempted twice at most, however many times the service starts again. Before a
slot's job calls `make`, the attempt is written in the state (`attempt`), and taken out when
the job ends: an attempt found there at the start is one that the process did not survive (a
kill for memory, a crash in a parser, the ceiling below), and it counts as a failure of that
slot like any other. Without this, a job that kills the process would be queued again at
every start, a Claude Code run each time.

Nothing bounds how long `make` takes, so a job has a ceiling here: when one is older than
MAX_JOB_SECONDS, `tick` logs it and ends the process through `exit`, for systemd to start
the service again (which then counts the attempt as failed, as above).

The sources that failed at the last run that ended well, with a new edition or without
(`failures` in make's result), are in the job, in the job's log line, in the state
(`source_failures`) and in `health`.

The log, a job's `detail` and `last_failure` never carry text from the web or a secret: a
fixed code, the class of an exception, the id of a source (a slug), or the detail of
choose.ClaudeUnavailable, which is scrubbed where it is made and bounded here (and not
logged).
"""
import collections
import datetime
import logging
import math
import os
import queue
import re
import threading
import time
import traceback
import uuid

from . import choose, claude, fetch, pipeline, schedule, sources

log = logging.getLogger(__name__)

KEEP_JOBS = 20
KEEP_SLOTS = 10  # the done slots kept in the state
TICK_SECONDS = 30
JOIN_SECONDS = 10  # how long `close` waits for a job in flight, which it does not interrupt
MAX_JOB_SECONDS = 3 * 3600  # the ceiling: a job older than this is stuck, and the process ends
MAX_DETAIL = 300  # characters of a detail
MAX_LOGGED = 20  # failed sources named in a job's log line
MAX_SOURCE_FAILURES = 100  # failed sources kept in the state
CODE = re.compile(r"[a-z_]{1,40}")
FAILURE_CODE = re.compile(r"[a-z0-9_]{1,40}")  # why a source failed: http_403, not_a_feed
CLASS_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,59}")
KINDS = ("morning", "evening", "extra")
INTERRUPTED = "interrupted"  # the detail of an attempt the process did not survive
# What `get` gives besides "state" and "kind"; None until it means something
FIELDS = ("phase", "done", "total", "edition", "changed", "left_out", "failures", "warnings",
          "error", "detail")


def _bounded(detail):
    return detail[:MAX_DETAIL] if isinstance(detail, str) else None


def _code(text):
    return text if isinstance(text, str) and CODE.fullmatch(text) else None


def _slots(value):
    """The slots a state's `done_slots` holds: its strings, the last KEEP_SLOTS."""
    if not isinstance(value, list):
        return []
    return [slot for slot in value if isinstance(slot, str)][-KEEP_SLOTS:]


def _failure(value):
    """(last failure as `health` gives it, the slot it left waiting for its retry or None)
    from a state's `last_failure`; (None, None) for anything that is not one."""
    if not isinstance(value, dict):
        return None, None
    at, kind, error = value.get("at"), value.get("kind"), value.get("error")
    if (isinstance(at, bool) or not isinstance(at, (int, float)) or not math.isfinite(at)
            or not isinstance(kind, str) or kind not in KINDS or _code(error) is None):
        return None, None
    slot = value.get("slot")
    return ({"at": at, "kind": kind, "error": error, "detail": _bounded(value.get("detail"))},
            slot if isinstance(slot, str) else None)


def _number(value):
    return (not isinstance(value, bool) and isinstance(value, (int, float))
            and math.isfinite(value))


def _failures(value):
    """The `failures` of make's result as a job gives them: [{"source": id, "error": code}],
    with "what" (the class of an exception) where feeds.collect gave one. Only what has the
    shape of an id and of a code is passed on: it goes into the log and out to the reader."""
    out = []
    for entry in value if isinstance(value, list) else ():
        if not isinstance(entry, dict):
            continue
        source, error = entry.get("source"), entry.get("error")
        if (isinstance(source, str) and sources.ID.fullmatch(source)
                and isinstance(error, str) and FAILURE_CODE.fullmatch(error)):
            kept = {"source": source, "error": error}
            what = entry.get("what")
            if isinstance(what, str) and CLASS_NAME.fullmatch(what):
                kept["what"] = what
            out.append(kept)
    return out


def _logged(failures):
    """Failures for a log line: `id:code,id:code`, the first MAX_LOGGED and then `+K` for
    the K that are left; `-` for none."""
    pairs = ["%s:%s" % (failure["source"], failure["error"])
             for failure in failures[:MAX_LOGGED]]
    if len(failures) > MAX_LOGGED:
        pairs.append("+%d" % (len(failures) - MAX_LOGGED))
    return ",".join(pairs) or "-"


def _source_failures(value):
    """{"at", "sources": {source id: code}} from a state's `source_failures`, at most
    MAX_SOURCE_FAILURES of them; None for anything that is not one."""
    if not isinstance(value, dict) or not _number(value.get("at")):
        return None
    found = value.get("sources")
    if not isinstance(found, dict):
        return None
    kept = [(source, code) for source, code in found.items()
            if isinstance(source, str) and sources.ID.fullmatch(source)
            and isinstance(code, str) and FAILURE_CODE.fullmatch(code)]
    return {"at": value["at"], "sources": dict(kept[:MAX_SOURCE_FAILURES])}


def _attempt(value):
    """(slot, kind, whether it was the retry) from a state's `attempt`; None for anything
    that is not one."""
    if not isinstance(value, dict):
        return None
    slot, kind, retry = value.get("slot"), value.get("kind"), value.get("retry")
    if (not isinstance(slot, str) or not isinstance(kind, str) or kind not in KINDS
            or not isinstance(retry, bool)):
        return None
    return slot, kind, retry


class Jobs:
    def __init__(self, config, store, prompts, make=pipeline.make, clock=time.time,
                 threads=True, zone=None, exit=os._exit):
        """`prompts` is what pipeline.load_prompts returns, `clock` gives seconds since the
        epoch, `zone` is the zone of the daily times (the server's, schedule.local_zone,
        when None). `exit(status)` is what ends the process when a job is over the ceiling:
        os._exit, which waits for no thread (the stuck one would never end)."""
        self.config = config
        self.store = store
        self.prompts = prompts
        self._make = make
        self._clock = clock
        self._exit = exit
        self._zone = zone if zone is not None else schedule.local_zone()
        self._lock = threading.Lock()
        self._jobs = collections.OrderedDict()
        self._pending = None  # the id of the job queued or running
        self._queue = queue.Queue()
        self._stop = threading.Event()
        self._done = []  # slots done since the start, the last KEEP_SLOTS
        state = self.store.state_get()
        self._last_failure, waiting = _failure(state.get("last_failure"))
        # (slot, time of the last failure) while a failed slot waits for its retry
        self._retry = (waiting, self._last_failure["at"]) if waiting else None
        self._source_failures = _source_failures(state.get("source_failures"))
        interrupted = _attempt(state.get("attempt"))
        if interrupted is not None:
            self._interrupted(*interrupted)
        self._threads = []
        if threads:
            for name, target in (("news-worker", self._work), ("news-schedule", self._ticks)):
                thread = threading.Thread(target=target, name=name, daemon=True)
                thread.start()
                self._threads.append(thread)

    def close(self):
        """Stop the threads. A job in flight is not interrupted: it is waited for, at most
        JOIN_SECONDS. Can be called more than once."""
        self._stop.set()
        if self._threads:
            self._queue.put(None)
        for thread in self._threads:
            thread.join(JOIN_SECONDS)

    # --- the public side ---------------------------------------------------------------

    def refresh(self):
        """Queue an `extra` edition and return its job id; while a job is queued or running,
        that job's id."""
        with self._lock:
            if self._pending is None:
                self._queue_job("extra", None, False)
            return self._pending

    def get(self, job_id):
        """{"state": queued|running|done|error, "kind", "phase", "done", "total", "edition",
        "changed", "left_out", "failures", "warnings", "error", "detail"}, a copy; None for
        an id that is not one of the jobs kept. `failures` is None until the job is done,
        then the sources that could not be read, [{"source": id, "error": code}] (with
        "what", the class of an exception, when the code is parse_error): empty when every
        source answered."""
        with self._lock:
            job = self._jobs.get(job_id) if isinstance(job_id, str) else None
            if job is None:
                return None
            out = {field: job[field] for field in ("state", "kind") + FIELDS}
            if out["warnings"] is not None:
                out["warnings"] = list(out["warnings"])
            if out["failures"] is not None:
                out["failures"] = [dict(failure) for failure in out["failures"]]
            return out

    def health(self):
        """{"latest": the latest edition's id or None, "last_failure": {"at", "kind",
        "error", "detail"} or None, "running": whether a job is queued or running,
        "source_failures": {"at", "sources": {source id: code}} or None}. `source_failures`
        is what the last job that ended well found, whether the edition changed or not: when
        it ended, and the sources that could not be read then (none: an empty object); None
        until one has."""
        try:
            latest = self.store.latest_id()
        except Exception as e:
            log.error("latest edition not read: %s", type(e).__name__)
            latest = None
        with self._lock:
            failure = dict(self._last_failure) if self._last_failure else None
            found = self._source_failures
            if found is not None:
                found = {"at": found["at"], "sources": dict(found["sources"])}
            return {"latest": latest, "last_failure": failure,
                    "running": self._pending is not None, "source_failures": found}

    def tick(self):
        """End the process if the job queued or running is over the ceiling; else queue the
        scheduled edition that is due (schedule.due), unless a job is queued or running
        (the next tick will); a slot that failed only once `retry_minutes` after the last
        failure. Never raises: an error is logged, by its class."""
        try:
            self._ceiling()
            self._tick()
        except Exception as e:
            log.error("tick failed: %s", type(e).__name__)

    def run_queued(self):
        """Run the queued job in this thread, for Jobs made with threads=False. False when no
        job was waiting."""
        try:
            job_id = self._queue.get_nowait()
        except queue.Empty:
            return False
        if job_id is None:
            return False
        self._run(job_id)
        return True

    # --- queueing ------------------------------------------------------------------------

    def _queue_job(self, kind, slot, retry):
        """Under the lock."""
        job_id = uuid.uuid4().hex
        self._jobs[job_id] = dict({field: None for field in FIELDS}, state="queued",
                                  kind=kind, slot=slot, retry=retry, since=self._clock())
        self._pending = job_id
        while len(self._jobs) > KEEP_JOBS:
            oldest = next(iter(self._jobs))
            if oldest == self._pending:
                break
            del self._jobs[oldest]
        self._queue.put(job_id)

    def _ceiling(self):
        with self._lock:
            job = self._jobs.get(self._pending)
            if job is None:
                return
            kind, age = job["kind"], self._clock() - job["since"]
        if age > MAX_JOB_SECONDS:
            log.error("job kind=%s is %d seconds old, over the ceiling: the service ends, "
                      "to be started again", kind, age)
            self._exit(1)

    def _tick(self):
        stored = _slots(self.store.state_get().get("done_slots"))
        now = self._clock()
        when = datetime.datetime.fromtimestamp(now, self._zone)
        with self._lock:
            if self._pending is not None:
                return
            found = schedule.due(when, self.config["schedule"], set(stored) | set(self._done))
            if found is None:
                return
            slot, kind = found
            retry = self._retry is not None and self._retry[0] == slot
            if retry and now < self._retry[1] + self.config["retry_minutes"] * 60:
                return
            self._queue_job(kind, slot, retry)

    # --- the threads -----------------------------------------------------------------------

    def _work(self):
        while True:
            job_id = self._queue.get()
            if job_id is None or self._stop.is_set():
                return
            self._run(job_id)

    def _ticks(self):
        while not self._stop.is_set():
            self.tick()
            self._stop.wait(TICK_SECONDS)

    # --- a job ---------------------------------------------------------------------------

    def _run(self, job_id):
        """Run a job to its end. Nothing is raised from here, whatever `make` does and
        whatever it returns: the worker must never die, or the next job would wait for
        ever."""
        with self._lock:
            job = self._jobs[job_id]
            job["state"] = "running"
            kind = job["kind"]
        started = time.monotonic()
        try:
            outcome, said = self._edition(job_id, job)
            self._finish(job_id, outcome)
            seconds = time.monotonic() - started
            if "error" in outcome:
                log.warning("job=%s kind=%s outcome=error:%s seconds=%.1f", job_id, kind,
                            outcome["error"], seconds)
            else:
                log.info("job=%s kind=%s outcome=ok %s seconds=%.1f", job_id, kind, said,
                         seconds)
        except BaseException as e:  # a bug in the lines above: the job ends all the same
            self._abandon(job_id, e)

    def _edition(self, job_id, job):
        """Make the job's edition: (how it ended, what the log says of one that ended
        well). An exception, and a result that is not what `make` returns, are a failed
        job."""
        kind, slot = job["kind"], job["slot"]

        def progress(phase, done, total):
            with self._lock:
                job.update(phase=phase, done=done, total=total)

        early = []  # what went wrong here, before `make`, without stopping the job
        try:
            if slot is not None:
                self._record_attempt(job, early)
            data = sources.load(self.store.sources_path)
            result = self._make(self.config, self.store, self.prompts, data, kind,
                                self._clock(), fetch.get, claude.run, progress)
            failures = _failures(result.get("failures"))
            outcome = {"edition": result["edition"], "changed": result["changed"],
                       "left_out": result.get("left_out"), "failures": failures,
                       "warnings": early + list(result.get("warnings") or [])}
            left_out = outcome["left_out"]
            said = ("edition=%s changed=%s left_out=%s failures=%s warnings=%s"
                    % (outcome["edition"], outcome["changed"],
                       "-" if left_out is None else left_out, _logged(failures),
                       ",".join(outcome["warnings"]) or "-"))
            return outcome, said
        except choose.ClaudeUnavailable as e:
            code = e.code if e.code in claude.UNAVAILABLE else "claude_failed"
            outcome = {"error": code, "detail": _bounded(e.detail)}
        except choose.BadSelection as e:
            outcome = {"error": "bad_selection", "detail": _code(str(e))}
        except pipeline.NoItems:
            outcome = {"error": "no_items"}
        except BaseException as e:  # the worker must never die
            # The class and the frames only: an exception's text can carry a page's or a path
            outcome = {"error": "failed", "detail": type(e).__name__}
            log.error("job=%s crashed: %s\n%s", job_id, type(e).__name__,
                      "".join(traceback.format_tb(e.__traceback__)))
        if early:
            outcome["warnings"] = early
        return outcome, None

    def _record_attempt(self, job, warnings):
        """Write in the state that this attempt at the job's slot has started. A state that
        cannot be written does not stop the job: it is noted in `warnings`, as a code and
        the class of the exception."""
        record = {"slot": job["slot"], "kind": job["kind"], "retry": job["retry"],
                  "at": self._clock()}

        def change(state):
            state["attempt"] = record

        try:
            self.store.state_update(change)
        except Exception as e:
            warnings.append("attempt_not_recorded:" + type(e).__name__)

    def _settle(self, kind, slot, retry, error, detail, now):
        """Under the lock. Note how an attempt ended (`error` None: well): (whether its slot
        is done, the failure as `health` gives it or None, the slot now waiting for its
        retry or None)."""
        failed = error is not None
        done = slot is not None and (not failed or retry)
        if done:
            self._done = [s for s in self._done if s != slot][-(KEEP_SLOTS - 1):] + [slot]
            if self._retry is not None and self._retry[0] == slot:
                self._retry = None
        failure = None
        if failed:
            if slot is not None and not done:
                self._retry = (slot, now)
            elif slot is None and self._retry is not None:
                self._retry = (self._retry[0], now)  # the retry waits from this failure
            failure = {"at": now, "kind": kind, "error": error, "detail": detail}
            self._last_failure = failure
        return done, failure, self._retry[0] if self._retry else None

    @staticmethod
    def _settled(state, slot, done, failure, waiting):
        """What `_settle` noted, in the state."""
        if slot is not None:
            state.pop("attempt", None)  # the attempt has an outcome
        if done:
            kept = [s for s in _slots(state.get("done_slots")) if s != slot]
            state["done_slots"] = (kept + [slot])[-KEEP_SLOTS:]
            last = state.get("last_failure")
            if isinstance(last, dict) and last.get("slot") == slot:
                last["slot"] = None
        if failure is not None:
            state["last_failure"] = dict(failure, slot=waiting)

    def _finish(self, job_id, outcome):
        """Record how the job ended, in memory and then in the state."""
        now = self._clock()
        found = None  # the sources that failed, when the job ended well
        if "error" not in outcome:
            found = {"at": now, "sources": {
                failure["source"]: failure["error"]
                for failure in outcome["failures"][:MAX_SOURCE_FAILURES]}}
        with self._lock:
            job = self._jobs[job_id]
            job.update(outcome, state="error" if "error" in outcome else "done")
            self._pending = None
            slot = job["slot"]
            done, failure, waiting = self._settle(job["kind"], slot, job["retry"],
                                                  job["error"], job["detail"], now)
            if found is not None:
                self._source_failures = found

        def change(state):
            self._settled(state, slot, done, failure, waiting)
            if found is not None:
                state["source_failures"] = found

        if slot is not None or failure is not None or found is not None:
            try:
                self.store.state_update(change)
            except Exception as e:
                log.error("job=%s state not saved: %s", job_id, type(e).__name__)

    def _interrupted(self, slot, kind, retry):
        """At the start: the state says an attempt at `slot` began, and nothing says how it
        ended. The process did not survive it. It counts as a failure: the slot is tried
        once more, `retry_minutes` from now, or is done if that was already the retry."""
        now = self._clock()
        with self._lock:
            done, failure, waiting = self._settle(kind, slot, retry, "failed", INTERRUPTED,
                                                  now)
        log.warning("kind=%s outcome=error:failed detail=%s: the service stopped while it "
                    "was being made", kind, INTERRUPTED)
        try:
            self.store.state_update(
                lambda state: self._settled(state, slot, done, failure, waiting))
        except Exception as e:
            log.error("interrupted attempt not saved: %s", type(e).__name__)

    def _abandon(self, job_id, error):
        """A job whose end could not be recorded as it should: it is failed, nothing is
        left waiting on it, and its slot is not made again while the service runs (a slot
        tried again at every tick would be a Claude Code run each time)."""
        with self._lock:
            job = self._jobs.get(job_id)
            if job is not None:
                job.update(state="error", error="failed", detail=type(error).__name__)
                if job["slot"] is not None and job["slot"] not in self._done:
                    self._done.append(job["slot"])
            if self._pending == job_id:
                self._pending = None
        log.error("job=%s abandoned: %s", job_id, type(error).__name__)
