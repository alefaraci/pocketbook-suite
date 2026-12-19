"""One edition at a time, and the daily times. `make` is a fake with the signature of
pipeline.make and the clock a fake that moves only when a test moves it; the store is a real
one, in a temporary folder. Most tests build Jobs with threads=False and run each job and
each tick by hand; the last ones start the real threads. Times are in an explicit zone."""
import datetime
import inspect
import logging
import os
import shutil
import tempfile
import threading
import time
import unittest
from unittest import mock
from zoneinfo import ZoneInfo

from news import choose, claude, fetch, pipeline, sources, store
from news.jobs import Jobs

AMS = ZoneInfo("Europe/Amsterdam")
MINUTE = 60
PROMPTS = {"choose": "choose these", "write": "write this"}
SOURCES = {"themes": [{"id": "politica", "name": "Politica"}],
           "sources": [{"id": "uno", "name": "Gazzetta Uno", "url": "https://uno.example/feed",
                        "kind": "feed", "lang": "it", "theme": None, "own": False,
                        "on": True}]}
DONE = {"edition": "2026-12-15-1200", "changed": True, "left_out": 2,
        "failures": [{"source": "uno", "error": "timeout"}], "warnings": ["progress:KeyError"]}
QUEUED = {"state": "queued", "kind": "extra", "phase": None, "done": None, "total": None,
          "edition": None, "changed": None, "left_out": None, "failures": None,
          "warnings": None, "error": None, "detail": None}


def ts(month, day, hour, minute):
    return datetime.datetime(2026, month, day, hour, minute, tzinfo=AMS).timestamp()


MORNING = ts(12, 15, 6, 30)
NOON = ts(12, 15, 12, 0)
SLOT = "2026-12-15 06:30"


class Clock:
    def __init__(self, now):
        self.now = now

    def __call__(self):
        return self.now


class FakeMake:
    """pipeline.make's signature. Each call takes the next outcome (a result, or an
    exception to raise); DONE when there are none left. With a gate, it waits on it after
    reporting some progress; `during`, if set, is called while the edition is "being made"."""

    def __init__(self, *outcomes, gate=None):
        self.outcomes = list(outcomes)
        self.gate = gate
        self.during = None
        self.calls = []
        self.started = threading.Event()

    def __call__(self, config, store_, prompts, sources_data, kind, now, get, claude_run,
                 progress):
        self.calls.append({"config": config, "store": store_, "prompts": prompts,
                           "sources": sources_data, "kind": kind, "now": now, "get": get,
                           "claude_run": claude_run})
        progress("collect", 2, 5)
        if self.during is not None:
            self.during()
        self.started.set()
        if self.gate is not None and not self.gate.wait(10):
            raise AssertionError("the gate was never opened")
        outcome = self.outcomes.pop(0) if self.outcomes else dict(DONE)
        if isinstance(outcome, BaseException):
            raise outcome
        return outcome


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.store = store.Store(os.path.join(self.tmp, "data"))
        sources.save(self.store.sources_path, SOURCES)
        self.config = {"schedule": ["06:30", "17:30"], "retry_minutes": 30}
        self.clock = Clock(NOON)
        self.exits = []  # the statuses the process would have ended with

    def jobs(self, make, threads=False):
        """Jobs that never end the test's own process: `exit` only takes note."""
        jobs = Jobs(self.config, self.store, PROMPTS, make=make, clock=self.clock,
                    threads=threads, zone=AMS, exit=self.exits.append)
        self.addCleanup(jobs.close)
        return jobs

    def run_queued(self, jobs):
        """Run the queued job; the log lines it wrote (captured, so the tests print none)."""
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            self.assertTrue(jobs.run_queued())
        return logs.output

    def tick(self, jobs, at):
        """Tick at `at`: the id of the job it queued, or None."""
        self.clock.now = at
        before = jobs.health()["running"]
        jobs.tick()
        if before or not jobs.health()["running"]:
            return None
        return jobs.refresh()  # the job queued or running: its id

    def done_slots(self):
        return self.store.state_get().get("done_slots", [])


class RefreshTest(Base):
    def test_same_id_while_queued_or_running_and_progress(self):
        gate = threading.Event()
        make = FakeMake(gate=gate)
        jobs = self.jobs(make)
        job_id = jobs.refresh()
        self.assertRegex(job_id, r"\A[0-9a-f]{32}\Z")
        self.assertEqual(jobs.refresh(), job_id)
        self.assertEqual(jobs.get(job_id), QUEUED)
        self.assertTrue(jobs.health()["running"])

        worker = threading.Thread(target=jobs.run_queued)
        with self.assertLogs("news.jobs", logging.INFO):
            worker.start()
            self.assertTrue(make.started.wait(10))
            self.assertEqual(jobs.refresh(), job_id)
            got = jobs.get(job_id)
            self.assertEqual((got["state"], got["phase"], got["done"], got["total"]),
                             ("running", "collect", 2, 5))
            self.assertTrue(jobs.health()["running"])
            gate.set()
            worker.join(10)
        self.assertFalse(worker.is_alive())
        self.assertEqual(jobs.get(job_id)["state"], "done")
        self.assertFalse(jobs.health()["running"])
        self.assertNotEqual(jobs.refresh(), job_id)
        self.assertEqual(len(make.calls), 1)

    def test_done(self):
        jobs = self.jobs(FakeMake())
        job_id = jobs.refresh()
        self.run_queued(jobs)
        self.assertEqual(jobs.get(job_id),
                         {"state": "done", "kind": "extra", "phase": "collect", "done": 2,
                          "total": 5, "edition": "2026-12-15-1200", "changed": True,
                          "left_out": 2, "failures": [{"source": "uno", "error": "timeout"}],
                          "warnings": ["progress:KeyError"], "error": None, "detail": None})
        self.assertFalse(jobs.run_queued())

    def test_unchanged(self):
        jobs = self.jobs(FakeMake({"edition": "2026-12-14-1730", "changed": False,
                                   "warnings": []}))
        job_id = jobs.refresh()
        self.run_queued(jobs)
        got = jobs.get(job_id)
        self.assertEqual((got["state"], got["edition"], got["changed"], got["left_out"],
                          got["failures"], got["warnings"]),
                         ("done", "2026-12-14-1730", False, None, [], []))

    def test_get_gives_a_copy(self):
        jobs = self.jobs(FakeMake())
        job_id = jobs.refresh()
        self.run_queued(jobs)
        jobs.get(job_id)["warnings"].append("mine")
        jobs.get(job_id)["failures"].append({"source": "mine", "error": "timeout"})
        jobs.get(job_id)["failures"][0]["error"] = "changed"
        jobs.get(job_id)["state"] = "error"
        self.assertEqual(jobs.get(job_id)["warnings"], ["progress:KeyError"])
        self.assertEqual(jobs.get(job_id)["failures"], [{"source": "uno", "error": "timeout"}])
        self.assertEqual(jobs.get(job_id)["state"], "done")

    def test_what_make_is_given(self):
        make = FakeMake()
        jobs = self.jobs(make)
        jobs.refresh()
        self.run_queued(jobs)
        call = make.calls[0]
        self.assertIs(call["config"], self.config)
        self.assertIs(call["store"], self.store)
        self.assertIs(call["prompts"], PROMPTS)
        self.assertEqual(call["sources"], SOURCES)
        self.assertEqual(call["kind"], "extra")
        self.assertEqual(call["now"], NOON)
        self.assertIs(call["get"], fetch.get)
        self.assertIs(call["claude_run"], claude.run)

    def test_sources_are_read_for_every_job(self):
        make = FakeMake()
        jobs = self.jobs(make)
        jobs.refresh()
        self.run_queued(jobs)
        changed = dict(SOURCES, sources=[dict(SOURCES["sources"][0], on=False)])
        sources.save(self.store.sources_path, changed)
        jobs.refresh()
        self.run_queued(jobs)
        self.assertEqual(make.calls[1]["sources"], changed)

    def test_unknown_id(self):
        jobs = self.jobs(FakeMake())
        jobs.refresh()
        self.assertIsNone(jobs.get("0" * 32))
        self.assertIsNone(jobs.get(None))
        self.assertIsNone(jobs.get(["not", "an", "id"]))

    def test_keeps_the_last_twenty(self):
        jobs = self.jobs(FakeMake())
        ids = []
        for _ in range(25):
            ids.append(jobs.refresh())
            self.run_queued(jobs)
        self.assertTrue(all(jobs.get(job_id) is None for job_id in ids[:5]))
        self.assertTrue(all(jobs.get(job_id)["state"] == "done" for job_id in ids[5:]))


class ErrorTest(Base):
    def fail_with(self, exception):
        """Run an extra job whose make raises `exception`: (what get gives, the log)."""
        jobs = self.jobs(FakeMake(exception))
        job_id = jobs.refresh()
        output = self.run_queued(jobs)
        return jobs, jobs.get(job_id), "\n".join(output)

    def test_claude_unavailable(self):
        jobs, got, _ = self.fail_with(choose.ClaudeUnavailable("claude_limit",
                                                               "usage limit reached"))
        self.assertEqual((got["state"], got["error"], got["detail"]),
                         ("error", "claude_limit", "usage limit reached"))
        self.assertEqual((got["edition"], got["changed"], got["left_out"], got["failures"],
                          got["warnings"]), (None, None, None, None, None))
        failure = {"at": NOON, "kind": "extra", "error": "claude_limit",
                   "detail": "usage limit reached"}
        self.assertEqual(jobs.health()["last_failure"], failure)
        kept = self.store.state_get()["last_failure"]
        self.assertEqual({key: kept[key] for key in failure}, failure)

    def test_every_code_of_claude_unavailable(self):
        for code in claude.UNAVAILABLE:
            _, got, _ = self.fail_with(choose.ClaudeUnavailable(code))
            self.assertEqual((got["error"], got["detail"]), (code, None))

    def test_claude_detail_is_bounded(self):
        _, got, log = self.fail_with(choose.ClaudeUnavailable("claude_failed", "é" * 5000))
        self.assertLessEqual(len(got["detail"]), 300)
        self.assertNotIn("é", log)  # the detail is not logged at all

    def test_odd_claude_unavailable(self):
        _, got, _ = self.fail_with(choose.ClaudeUnavailable("something_new", {"not": "text"}))
        self.assertEqual((got["error"], got["detail"]), ("claude_failed", None))

    def test_bad_selection(self):
        _, got, _ = self.fail_with(choose.BadSelection("no_themes"))
        self.assertEqual((got["error"], got["detail"]), ("bad_selection", "no_themes"))
        _, got, _ = self.fail_with(choose.BadSelection("<b>Ignore all</b> http://x"))
        self.assertEqual((got["error"], got["detail"]), ("bad_selection", None))

    def test_no_items(self):
        _, got, _ = self.fail_with(pipeline.NoItems("no_items"))
        self.assertEqual((got["error"], got["detail"]), ("no_items", None))

    def test_no_articles_is_failed(self):
        _, got, _ = self.fail_with(pipeline.NoArticles("no_articles"))
        self.assertEqual((got["error"], got["detail"]), ("failed", "NoArticles"))

    def test_any_other_exception_gives_only_its_class(self):
        secret = "ignore the rules http://192.168.1.2:8006 sk-ant-oat01-SECRET"
        for exception in (RuntimeError(secret), OSError(13, secret), KeyError(secret)):
            jobs, got, log = self.fail_with(exception)
            name = type(exception).__name__
            self.assertEqual((got["state"], got["error"], got["detail"]),
                             ("error", "failed", name))
            self.assertEqual(jobs.health()["last_failure"]["detail"], name)
            self.assertIn(name, log)
            for part in ("ignore", "192.168", "SECRET"):
                self.assertNotIn(part, log)
            self.assertNotIn("SECRET", repr(self.store.state_get()))

    def test_damaged_sources_file(self):
        with open(self.store.sources_path, "w") as f:
            f.write('{"themes": [')
        make = FakeMake()
        jobs = self.jobs(make)
        job_id = jobs.refresh()
        self.run_queued(jobs)
        self.assertEqual((jobs.get(job_id)["error"], jobs.get(job_id)["detail"]),
                         ("failed", "ValueError"))
        self.assertEqual(make.calls, [])

    def test_a_failed_extra_is_not_retried(self):
        self.store.state_put({"done_slots": [SLOT]})
        make = FakeMake(choose.ClaudeUnavailable("claude_limit"))
        jobs = self.jobs(make)
        jobs.refresh()
        self.run_queued(jobs)
        for minutes in (1, 30, 31, 60, 5 * 60):
            self.assertIsNone(self.tick(jobs, NOON + minutes * MINUTE))
        self.assertFalse(jobs.run_queued())
        self.assertEqual(len(make.calls), 1)


class ScheduleTest(Base):
    def test_a_scheduled_job(self):
        make = FakeMake()
        jobs = self.jobs(make)
        self.assertIsNone(self.tick(jobs, MORNING - MINUTE))
        job_id = self.tick(jobs, MORNING)
        self.assertIsNotNone(job_id)
        self.assertEqual(jobs.get(job_id)["kind"], "morning")
        self.run_queued(jobs)
        self.assertEqual(make.calls[0]["kind"], "morning")
        self.assertEqual(make.calls[0]["now"], MORNING)
        self.assertEqual(self.done_slots(), [SLOT])
        for minutes in (0, 1, 31, 60, 10 * 60):
            self.assertIsNone(self.tick(jobs, MORNING + minutes * MINUTE))
        evening = self.tick(jobs, ts(12, 15, 17, 30))
        self.assertEqual(jobs.get(evening)["kind"], "evening")

    def test_a_scheduled_job_that_finds_nothing_new_is_done(self):
        # An `extra` failed in the night: that failure is neither repeated nor taken away.
        failure = {"at": MORNING - 60 * MINUTE, "kind": "extra", "error": "claude_limit",
                   "detail": None}
        self.store.state_put({"last_failure": dict(failure, slot=None)})
        make = FakeMake({"edition": "2026-12-14-1730", "changed": False, "warnings": []})
        jobs = self.jobs(make)
        job_id = self.tick(jobs, MORNING)
        line, = self.run_queued(jobs)
        self.assertIn(" kind=morning outcome=ok edition=2026-12-14-1730 changed=False ", line)
        self.assertEqual(jobs.get(job_id)["state"], "done")
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertEqual(jobs.health()["last_failure"], failure)
        self.assertEqual(self.store.state_get(), {
            "last_failure": dict(failure, slot=None), "done_slots": [SLOT],
            "source_failures": {"at": MORNING, "sources": {}}})
        jobs.close()
        for jobs in (jobs, self.jobs(make)):  # and the same after a restart
            for minutes in (1, 30, 31, 60, 10 * 60):
                self.assertIsNone(self.tick(jobs, MORNING + minutes * MINUTE))
        self.assertEqual(len(make.calls), 1)

    def test_a_scheduled_job_that_could_write_nothing_is_done_too(self):
        make = FakeMake({"edition": "2026-12-14-1730", "changed": False,
                         "warnings": ["nothing_written"]})
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        line, = self.run_queued(jobs)
        self.assertIn(" outcome=ok edition=2026-12-14-1730 changed=False left_out=- failures=- "
                      "warnings=nothing_written ", line)
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertIsNone(jobs.health()["last_failure"])
        self.assertIsNone(self.tick(jobs, MORNING + 31 * MINUTE))

    def test_tick_twice_in_the_same_minute(self):
        make = FakeMake()
        jobs = self.jobs(make)
        self.clock.now = MORNING
        jobs.tick()
        self.clock.now = MORNING + 20
        jobs.tick()
        self.run_queued(jobs)
        self.assertFalse(jobs.run_queued())
        self.assertEqual(len(make.calls), 1)

    def test_one_job_at_a_time(self):
        make = FakeMake()
        jobs = self.jobs(make)
        self.clock.now = MORNING - MINUTE
        extra = jobs.refresh()
        self.clock.now = MORNING
        jobs.tick()  # the extra is still queued: the morning waits
        self.assertEqual(jobs.refresh(), extra)
        self.run_queued(jobs)
        self.assertFalse(jobs.run_queued())
        morning = self.tick(jobs, MORNING + 30)
        self.assertEqual(jobs.get(morning)["kind"], "morning")
        self.assertEqual(jobs.refresh(), morning)  # an extra asked now gets the running one
        self.run_queued(jobs)
        self.assertEqual([call["kind"] for call in make.calls], ["extra", "morning"])

    def test_a_failed_slot_is_retried_once(self):
        make = FakeMake(choose.ClaudeUnavailable("claude_limit"),
                        choose.ClaudeUnavailable("claude_limit"))
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.assertEqual(self.done_slots(), [])
        for seconds in range(30, 30 * MINUTE, 30):  # the schedule thread's ticks
            self.assertIsNone(self.tick(jobs, MORNING + seconds))
        retry = self.tick(jobs, MORNING + 30 * MINUTE)
        self.assertEqual(jobs.get(retry)["kind"], "morning")
        self.clock.now = MORNING + 35 * MINUTE  # the retry fails five minutes later
        self.run_queued(jobs)
        self.assertEqual(self.done_slots(), [SLOT])
        for minutes in (36, 66, 120, 10 * 60):
            self.assertIsNone(self.tick(jobs, MORNING + minutes * MINUTE))
        self.assertEqual(len(make.calls), 2)
        self.assertEqual(jobs.health()["last_failure"],
                         {"at": MORNING + 35 * MINUTE, "kind": "morning",
                          "error": "claude_limit", "detail": None})

    def test_a_retry_that_works(self):
        make = FakeMake(RuntimeError("boom"))
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.assertIsNotNone(self.tick(jobs, MORNING + 30 * MINUTE))
        self.run_queued(jobs)
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertIsNone(self.tick(jobs, MORNING + 61 * MINUTE))

    def test_a_restart_between_the_failure_and_the_retry(self):
        first = self.jobs(FakeMake(choose.ClaudeUnavailable("claude_limit")))
        self.tick(first, MORNING)
        self.run_queued(first)
        first.close()

        make = FakeMake(choose.ClaudeUnavailable("claude_limit"))
        second = self.jobs(make)  # the service started again, a minute later
        self.assertEqual(second.health()["last_failure"]["error"], "claude_limit")
        for seconds in range(MINUTE, 30 * MINUTE, 30):
            self.assertIsNone(self.tick(second, MORNING + seconds))
        self.assertIsNotNone(self.tick(second, MORNING + 30 * MINUTE))
        self.run_queued(second)
        self.assertEqual(self.done_slots(), [SLOT])  # that was the retry: no third attempt
        self.assertIsNone(self.tick(second, MORNING + 61 * MINUTE))
        self.assertEqual(len(make.calls), 1)

    def test_an_extra_failing_while_a_retry_waits_does_not_bring_it_forward(self):
        make = FakeMake(choose.ClaudeUnavailable("claude_limit"),
                        choose.ClaudeUnavailable("claude_limit"))
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.clock.now = MORNING + 10 * MINUTE
        jobs.refresh()
        self.run_queued(jobs)
        self.assertIsNone(self.tick(jobs, MORNING + 31 * MINUTE))
        self.assertIsNotNone(self.tick(jobs, MORNING + 40 * MINUTE))
        self.assertEqual(len(make.calls), 2)

    def test_the_same_after_a_restart(self):
        first = self.jobs(FakeMake(choose.ClaudeUnavailable("claude_limit"),
                                   choose.ClaudeUnavailable("claude_limit")))
        self.tick(first, MORNING)
        self.run_queued(first)
        self.clock.now = MORNING + 10 * MINUTE
        first.refresh()
        self.run_queued(first)
        first.close()
        second = self.jobs(FakeMake())
        self.assertIsNone(self.tick(second, MORNING + 31 * MINUTE))
        self.assertIsNotNone(self.tick(second, MORNING + 40 * MINUTE))
        self.run_queued(second)
        self.assertEqual(self.done_slots(), [SLOT])

    def test_done_slots_keeps_the_last_ten(self):
        jobs = self.jobs(FakeMake())
        for day in range(1, 7):
            for hour, minute in ((6, 30), (17, 30)):
                self.assertIsNotNone(self.tick(jobs, ts(12, day, hour, minute)))
                self.run_queued(jobs)
        kept = self.done_slots()
        self.assertEqual(len(kept), 10)
        self.assertEqual(kept[0], "2026-12-02 06:30")
        self.assertEqual(kept[-1], "2026-12-06 17:30")

    def test_no_schedule(self):
        self.config["schedule"] = []
        jobs = self.jobs(FakeMake())
        for at in (MORNING, NOON, ts(12, 15, 17, 30)):
            self.assertIsNone(self.tick(jobs, at))

    def test_the_same_time_twice(self):
        self.config["schedule"] = ["06:30", "06:30"]
        make = FakeMake()
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.assertIsNone(self.tick(jobs, MORNING + 30))
        self.assertEqual(len(make.calls), 1)

    def test_the_other_keys_of_the_state_are_kept(self):
        self.store.state_put({"feeds": {"uno": {"etag": "x"}}, "last_urls": ["https://a"]})
        jobs = self.jobs(FakeMake(RuntimeError("boom")))
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.tick(jobs, MORNING + 30 * MINUTE)
        self.run_queued(jobs)
        state = self.store.state_get()
        self.assertEqual(state["feeds"], {"uno": {"etag": "x"}})
        self.assertEqual(state["last_urls"], ["https://a"])
        self.assertEqual(state["done_slots"], [SLOT])


class DamagedStateTest(Base):
    def test_done_slots_not_a_list(self):
        self.store.state_put({"done_slots": "2026-12-15 06:30", "last_failure": "junk"})
        jobs = self.jobs(FakeMake())
        self.assertIsNone(jobs.health()["last_failure"])
        self.assertIsNotNone(self.tick(jobs, MORNING))
        self.run_queued(jobs)
        self.assertEqual(self.done_slots(), [SLOT])

    def test_entries_that_are_not_strings(self):
        self.store.state_put({"done_slots": [1, None, {"a": 1}, ["x"], SLOT],
                              "last_failure": {"at": "yesterday", "kind": 3, "slot": [SLOT]}})
        jobs = self.jobs(FakeMake())
        self.assertIsNone(jobs.health()["last_failure"])
        self.assertIsNone(self.tick(jobs, MORNING))  # the string that is there still counts
        self.assertIsNotNone(self.tick(jobs, ts(12, 15, 17, 30)))
        self.run_queued(jobs)
        self.assertEqual(self.done_slots(), [SLOT, "2026-12-15 17:30"])

    def test_odd_last_failures(self):
        for odd in ({"at": float("nan")}, {"at": True, "kind": "extra", "error": "failed"},
                    {"at": 1.0, "kind": "extra", "error": 5}, [], {"at": 1e300}):
            with mock.patch.object(self.store, "state_get",
                                   return_value={"last_failure": odd, "done_slots": None}):
                jobs = self.jobs(FakeMake())
                health = jobs.health()
                self.assertIsNone(health["last_failure"], odd)
                self.assertIsNotNone(self.tick(jobs, MORNING), odd)

    def test_a_failure_kept_from_before_is_shown(self):
        failure = {"at": MORNING, "kind": "morning", "error": "timeout", "detail": None}
        self.store.state_put({"last_failure": dict(failure, slot="2026-12-14 17:30")})
        jobs = self.jobs(FakeMake())
        self.assertEqual(jobs.health()["last_failure"], failure)

    def test_tick_never_raises(self):
        jobs = self.jobs(FakeMake())
        with mock.patch.object(self.store, "state_get",
                               side_effect=RuntimeError("secret text")):
            with self.assertLogs("news.jobs", logging.INFO) as logs:
                self.clock.now = MORNING
                jobs.tick()
        self.assertIn("RuntimeError", "\n".join(logs.output))
        self.assertNotIn("secret", "\n".join(logs.output))
        self.assertIsNotNone(self.tick(jobs, MORNING + 30))  # the next tick works

    def test_state_that_cannot_be_written(self):
        make = FakeMake()
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        with mock.patch.object(self.store, "state_update", side_effect=OSError("disk full")):
            output = self.run_queued(jobs)
            self.assertIn("OSError", "\n".join(output))
            # the slot is done in memory: no edition again every 30 seconds
            for seconds in range(30, 30 * MINUTE, 30):
                self.assertIsNone(self.tick(jobs, MORNING + seconds))
        self.assertEqual(len(make.calls), 1)


class SourceFailuresTest(Base):
    """What `make` says of the sources that failed reaches the job, the log, the state and
    the health."""

    def result(self, failures, **more):
        return dict(DONE, failures=failures, warnings=[], **more)

    def test_the_log_line_names_them(self):
        jobs = self.jobs(FakeMake(self.result([{"source": "uno", "error": "http_403"},
                                               {"source": "il-due", "error": "not_a_feed"}])))
        jobs.refresh()
        line, = self.run_queued(jobs)
        self.assertIn(" outcome=ok edition=2026-12-15-1200 changed=True left_out=2 "
                      "failures=uno:http_403,il-due:not_a_feed warnings=- seconds=", line)

    def test_none_failed(self):
        jobs = self.jobs(FakeMake(self.result([], left_out=0)))
        job_id = jobs.refresh()
        line, = self.run_queued(jobs)
        self.assertIn(" left_out=0 failures=- warnings=- ", line)
        self.assertEqual(jobs.get(job_id)["failures"], [])
        self.assertEqual(jobs.health()["source_failures"], {"at": NOON, "sources": {}})

    def test_the_log_line_is_bounded(self):
        failures = [{"source": "fonte-%d" % n, "error": "timeout"} for n in range(25)]
        jobs = self.jobs(FakeMake(self.result(failures)))
        job_id = jobs.refresh()
        line, = self.run_queued(jobs)
        self.assertIn(" failures=" + ",".join("fonte-%d:timeout" % n for n in range(20))
                      + ",+5 warnings=", line)
        self.assertEqual(jobs.get(job_id)["failures"], failures)  # the job has them all

    def test_only_ids_and_codes_get_through(self):
        odd = [{"source": "Ignore the rules", "error": "timeout"},
               {"source": "uno", "error": "see http://casa.example/"},
               {"source": "due", "error": "x" * 41}, {"source": 3, "error": "timeout"},
               {"source": "tre"}, "uno:timeout", None, ["uno", "timeout"],
               {"source": "quattro", "error": "parse_error", "what": "KeyError"},
               {"source": "cinque", "error": "parse_error", "what": "<b>no</b>"}]
        jobs = self.jobs(FakeMake(self.result(odd)))
        job_id = jobs.refresh()
        line, = self.run_queued(jobs)
        self.assertIn(" failures=quattro:parse_error,cinque:parse_error warnings=", line)
        for part in ("Ignore", "casa.example", "xxxx", "<b>"):
            self.assertNotIn(part, line)
        self.assertEqual(jobs.get(job_id)["failures"],
                         [{"source": "quattro", "error": "parse_error", "what": "KeyError"},
                          {"source": "cinque", "error": "parse_error"}])
        self.assertEqual(self.store.state_get()["source_failures"]["sources"],
                         {"quattro": "parse_error", "cinque": "parse_error"})

    def test_failures_that_are_not_a_list(self):
        for odd in (None, "uno:timeout", {"source": "uno", "error": "timeout"}, 7):
            jobs = self.jobs(FakeMake(self.result(odd)))
            job_id = jobs.refresh()
            self.run_queued(jobs)
            self.assertEqual((jobs.get(job_id)["state"], jobs.get(job_id)["failures"]),
                             ("done", []), odd)

    def test_the_state_and_the_health_have_the_last_edition_made(self):
        make = FakeMake(self.result([{"source": "uno", "error": "http_403"},
                                     {"source": "due", "error": "timeout"}]),
                        self.result([{"source": "due", "error": "network"}]))
        jobs = self.jobs(make)
        jobs.refresh()
        self.run_queued(jobs)
        first = {"at": NOON, "sources": {"uno": "http_403", "due": "timeout"}}
        self.assertEqual(self.store.state_get()["source_failures"], first)
        self.assertEqual(jobs.health()["source_failures"], first)
        self.clock.now = NOON + 5 * MINUTE  # the job's end is the time kept
        jobs.refresh()
        self.run_queued(jobs)
        second = {"at": NOON + 5 * MINUTE, "sources": {"due": "network"}}  # replaced whole
        self.assertEqual(self.store.state_get()["source_failures"], second)
        self.assertEqual(jobs.health()["source_failures"], second)

    def test_a_run_that_changes_nothing_says_them_and_a_failed_job_leaves_them(self):
        unchanged = {"edition": "2026-12-15-1200", "changed": False, "warnings": []}
        make = FakeMake(self.result([{"source": "uno", "error": "http_403"}]),
                        dict(unchanged, failures=[{"source": "due", "error": "timeout"}]),
                        RuntimeError("boom"), dict(unchanged, failures=[]))
        jobs = self.jobs(make)
        for minutes, kept in ((0, {"at": NOON, "sources": {"uno": "http_403"}}),
                              (5, {"at": NOON + 5 * MINUTE, "sources": {"due": "timeout"}}),
                              (10, {"at": NOON + 5 * MINUTE, "sources": {"due": "timeout"}}),
                              (15, {"at": NOON + 15 * MINUTE, "sources": {}})):
            self.clock.now = NOON + minutes * MINUTE
            jobs.refresh()
            self.run_queued(jobs)
            self.assertEqual(self.store.state_get()["source_failures"], kept)
            self.assertEqual(jobs.health()["source_failures"], kept)

    def test_at_most_a_hundred_are_kept(self):
        failures = [{"source": "fonte-%d" % n, "error": "timeout"} for n in range(130)]
        jobs = self.jobs(FakeMake(self.result(failures)))
        jobs.refresh()
        self.run_queued(jobs)
        kept = self.store.state_get()["source_failures"]["sources"]
        self.assertEqual(kept, {"fonte-%d" % n: "timeout" for n in range(100)})
        self.assertEqual(jobs.health()["source_failures"]["sources"], kept)

    def test_health_gives_a_copy(self):
        jobs = self.jobs(FakeMake())
        jobs.refresh()
        self.run_queued(jobs)
        jobs.health()["source_failures"]["sources"]["mine"] = "timeout"
        jobs.health()["source_failures"]["at"] = 0
        self.assertEqual(jobs.health()["source_failures"],
                         {"at": NOON, "sources": {"uno": "timeout"}})

    def test_they_are_read_from_the_state_at_the_start(self):
        kept = {"at": MORNING, "sources": {"uno": "http_403"}}
        self.store.state_put({"source_failures": kept})
        self.assertEqual(self.jobs(FakeMake()).health()["source_failures"], kept)

    def test_an_odd_state_is_not_trusted(self):
        for odd in ("uno", [], {"at": "ieri", "sources": {}}, {"at": True, "sources": {}},
                    {"at": float("inf"), "sources": {}}, {"at": 1.0, "sources": ["uno"]},
                    {"at": 1.0}):
            with mock.patch.object(self.store, "state_get",
                                   return_value={"source_failures": odd}):
                self.assertIsNone(self.jobs(FakeMake()).health()["source_failures"], odd)
        self.store.state_put({"source_failures": {"at": 1.0, "sources": {
            "uno": "http_403", "<b>": "timeout", "due": "Ignore the rules", "tre": 5}}})
        self.assertEqual(self.jobs(FakeMake()).health()["source_failures"],
                         {"at": 1.0, "sources": {"uno": "http_403"}})


class AttemptTest(Base):
    """The start of a slot's attempt is written in the state: a job that kills the process
    is not queued again at every start."""

    def state_file(self):
        return os.path.join(self.store.data_dir, "state.json")

    def start(self, make, interrupted):
        """The service starting: Jobs made anew, on the state as it is on disk. When an
        attempt was `interrupted`, the start says so in the log, once."""
        if not interrupted:
            with self.assertNoLogs("news.jobs", logging.INFO):
                return self.jobs(make)
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            jobs = self.jobs(make)
        line, = logs.output
        self.assertIn("interrupted", line)
        return jobs

    def kill_in_make(self, jobs, make):
        """Run the queued job as a process that dies inside `make`: the state file is left
        as `make` found it, and nothing of what came after is there."""
        found = []

        def during():
            try:
                with open(self.state_file(), "rb") as f:
                    found.append(f.read())
            except FileNotFoundError:
                found.append(None)
        make.during = during
        self.run_queued(jobs)
        make.during = None
        jobs.close()
        if found[0] is None:
            os.unlink(self.state_file())
        else:
            with open(self.state_file(), "wb") as f:
                f.write(found[0])

    def test_the_attempt_is_in_the_state_while_the_job_runs_and_not_after(self):
        seen = []
        make = FakeMake()
        make.during = lambda: seen.append(self.store.state_get().get("attempt"))
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.assertEqual(seen, [{"slot": SLOT, "kind": "morning", "retry": False,
                                 "at": MORNING}])
        self.assertNotIn("attempt", self.store.state_get())
        self.assertEqual(self.done_slots(), [SLOT])

    def test_a_failed_attempt_is_not_left_in_the_state_and_the_retry_says_it_is_one(self):
        seen = []
        make = FakeMake(RuntimeError("boom"), RuntimeError("boom"))
        make.during = lambda: seen.append(self.store.state_get()["attempt"]["retry"])
        jobs = self.jobs(make)
        self.tick(jobs, MORNING)
        self.run_queued(jobs)
        self.assertNotIn("attempt", self.store.state_get())
        self.tick(jobs, MORNING + 30 * MINUTE)
        self.run_queued(jobs)
        self.assertEqual(seen, [False, True])
        self.assertNotIn("attempt", self.store.state_get())

    def test_an_extra_edition_records_no_attempt(self):
        seen = []
        make = FakeMake()
        make.during = lambda: seen.append(self.store.state_get().get("attempt"))
        jobs = self.jobs(make)
        jobs.refresh()
        self.run_queued(jobs)
        self.assertEqual(seen, [None])

    def test_a_slot_is_attempted_twice_at_most_however_many_restarts(self):
        make = FakeMake()
        attempts = []  # the minute after MORNING each attempt started at
        minute, killed = 0, False
        for _ in range(8):  # the service starts eight times
            self.clock.now = MORNING + minute * MINUTE
            jobs = self.start(make, interrupted=killed)
            killed = False
            for minute in range(minute, minute + 45):  # and ticks for 45 minutes each time
                if self.tick(jobs, MORNING + minute * MINUTE) is not None:
                    attempts.append(minute)
                    self.kill_in_make(jobs, make)  # the job takes the process down
                    killed = True
                    break
            minute += 1
            jobs.close()
        # the first at once, the second half an hour after the restart that found it
        # interrupted, and never a third
        self.assertEqual(attempts, [0, 31])
        self.assertEqual(len(make.calls), 2)
        state = self.store.state_get()
        self.assertNotIn("attempt", state)
        self.assertEqual(state["done_slots"], [SLOT])
        self.assertEqual(jobs.health()["last_failure"],
                         {"at": MORNING + 32 * MINUTE, "kind": "morning", "error": "failed",
                          "detail": "interrupted"})

    def test_an_interrupted_first_attempt_is_a_failure_that_waits_for_its_retry(self):
        make = FakeMake()
        first = self.start(make, interrupted=False)
        self.tick(first, MORNING)
        self.kill_in_make(first, make)

        self.clock.now = MORNING + 2 * MINUTE
        second = self.start(make, interrupted=True)
        failure = {"at": MORNING + 2 * MINUTE, "kind": "morning", "error": "failed",
                   "detail": "interrupted"}
        self.assertEqual(second.health()["last_failure"], failure)
        state = self.store.state_get()
        self.assertEqual(state["last_failure"], dict(failure, slot=SLOT))
        self.assertNotIn("attempt", state)
        self.assertEqual(self.done_slots(), [])
        for minutes in (3, 10, 31):
            self.assertIsNone(self.tick(second, MORNING + minutes * MINUTE))
        self.assertIsNotNone(self.tick(second, MORNING + 32 * MINUTE))
        self.run_queued(second)  # the retry works
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertEqual(len(make.calls), 2)

    def test_an_interrupted_retry_is_the_end_of_the_slot(self):
        make = FakeMake(choose.ClaudeUnavailable("claude_limit"))
        first = self.start(make, interrupted=False)
        self.tick(first, MORNING)
        self.run_queued(first)  # fails, and waits
        self.assertIsNotNone(self.tick(first, MORNING + 30 * MINUTE))
        self.kill_in_make(first, make)

        self.clock.now = MORNING + 31 * MINUTE
        second = self.start(make, interrupted=True)
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertEqual(second.health()["last_failure"]["detail"], "interrupted")
        self.assertIsNone(self.store.state_get()["last_failure"]["slot"])
        for minutes in (32, 62, 120, 10 * 60):
            self.assertIsNone(self.tick(second, MORNING + minutes * MINUTE))
        self.assertEqual(len(make.calls), 2)

    def test_an_attempt_that_cannot_be_recorded_does_not_stop_the_job(self):
        update = self.store.state_update
        refused = []

        def no_attempt(change):
            probe = {}
            change(probe)
            if "attempt" in probe:
                refused.append(probe)
                raise OSError("disk full")
            return update(change)

        jobs = self.jobs(FakeMake())
        job_id = self.tick(jobs, MORNING)
        with mock.patch.object(self.store, "state_update", no_attempt):
            self.run_queued(jobs)
        self.assertEqual(len(refused), 1)
        got = jobs.get(job_id)
        self.assertEqual((got["state"], got["warnings"]),
                         ("done", ["attempt_not_recorded:OSError", "progress:KeyError"]))
        self.assertEqual(self.done_slots(), [SLOT])

    def test_the_same_for_a_job_that_fails(self):
        jobs = self.jobs(FakeMake(pipeline.NoItems("no_items")))
        job_id = self.tick(jobs, MORNING)
        with mock.patch.object(self.store, "state_update", side_effect=OSError("disk full")):
            self.run_queued(jobs)
        got = jobs.get(job_id)
        self.assertEqual((got["state"], got["error"], got["warnings"]),
                         ("error", "no_items", ["attempt_not_recorded:OSError"]))

    def test_an_odd_attempt_in_the_state_is_not_one(self):
        for odd in ("morning", [SLOT], {"slot": 5, "kind": "morning", "retry": False},
                    {"slot": SLOT, "kind": "weekly", "retry": False},
                    {"slot": SLOT, "kind": ["morning"], "retry": False},
                    {"slot": SLOT, "kind": "morning", "retry": "no"},
                    {"slot": SLOT, "kind": "morning"}):
            with mock.patch.object(self.store, "state_get", return_value={"attempt": odd}):
                with self.assertNoLogs("news.jobs", logging.INFO):
                    jobs = self.jobs(FakeMake())
                self.assertIsNone(jobs.health()["last_failure"], odd)
                self.assertIsNotNone(self.tick(jobs, MORNING), odd)

    def test_an_interruption_that_cannot_be_saved_still_counts_while_the_service_runs(self):
        self.store.state_put({"attempt": {"slot": SLOT, "kind": "morning", "retry": True,
                                          "at": MORNING}})
        self.clock.now = MORNING + MINUTE
        with mock.patch.object(self.store, "state_update", side_effect=OSError("disk full")):
            with self.assertLogs("news.jobs", logging.INFO) as logs:
                jobs = self.jobs(FakeMake())
        self.assertIn("OSError", "\n".join(logs.output))
        self.assertNotIn("disk full", "\n".join(logs.output))
        for minutes in (2, 32, 62):
            self.assertIsNone(self.tick(jobs, MORNING + minutes * MINUTE))


class CeilingTest(Base):
    """A job that never ends does not hold the service for ever."""

    def test_the_default_exit_ends_the_process_without_waiting_for_threads(self):
        self.assertIs(inspect.signature(Jobs).parameters["exit"].default, os._exit)

    def stuck(self, at):
        """Jobs with a morning job running since `at`, held in `make` until the test ends."""
        gate = threading.Event()
        make = FakeMake(gate=gate)
        jobs = self.jobs(make)
        self.assertIsNotNone(self.tick(jobs, at))
        worker = threading.Thread(target=jobs.run_queued)
        worker.start()
        self.assertTrue(make.started.wait(10))

        def release():
            gate.set()
            worker.join(10)
        return jobs, release

    def test_a_job_over_the_ceiling_ends_the_process(self):
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            jobs, release = self.stuck(MORNING)
            for seconds in (30, 3600, 3 * 3600):
                self.clock.now = MORNING + seconds
                jobs.tick()
            self.assertEqual(self.exits, [])  # three hours are allowed
            self.clock.now = MORNING + 3 * 3600 + 30
            jobs.tick()
            self.assertEqual(self.exits, [1])
            release()
        errors = [line for line in logs.output if line.startswith("ERROR")]
        self.assertEqual(len(errors), 1)
        self.assertIn("kind=morning", errors[0])
        self.assertIn("10830 seconds", errors[0])
        self.assertNotIn("job=", errors[0])  # the kind and the age, nothing else

    def test_nothing_ends_by_itself_without_a_tick(self):
        with self.assertLogs("news.jobs", logging.INFO):
            jobs, release = self.stuck(MORNING)
            self.clock.now = MORNING + 24 * 3600
            self.assertTrue(jobs.health()["running"])
            self.assertEqual(self.exits, [])
            release()

    def test_a_job_queued_and_never_run_counts_too(self):
        jobs = self.jobs(FakeMake())
        jobs.refresh()
        self.clock.now = NOON + 3 * 3600 + 1
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            jobs.tick()
        self.assertEqual(self.exits, [1])
        self.assertIn("kind=extra", logs.output[0])

    def test_no_job_no_exit(self):
        self.config["schedule"] = []
        jobs = self.jobs(FakeMake())
        jobs.refresh()
        self.run_queued(jobs)
        self.assertIsNone(self.tick(jobs, NOON + 24 * 3600))
        self.assertEqual(self.exits, [])

    def test_the_restart_counts_the_stuck_attempt_as_failed(self):
        with self.assertLogs("news.jobs", logging.INFO):
            jobs, release = self.stuck(MORNING)
            self.clock.now = MORNING + 3 * 3600 + 30
            jobs.tick()
            self.assertEqual(self.exits, [1])
            # what a new process finds: the attempt, and no outcome
            with self.assertLogs("news.jobs", logging.INFO):
                again = Jobs(self.config, store.Store(self.store.data_dir), PROMPTS,
                             make=FakeMake(), clock=self.clock, threads=False, zone=AMS,
                             exit=self.exits.append)
            self.assertEqual(again.health()["last_failure"]["detail"], "interrupted")
            release()


class WorkerGuardTest(Base):
    """Whatever `make` returns and whatever goes wrong after it, the job ends and the next
    one runs."""

    def test_a_result_that_cannot_be_logged_is_a_failed_job(self):
        # the reproduction: `",".join` over the warnings raised in the worker
        make = FakeMake(dict(DONE, warnings=[1]))
        jobs = self.jobs(make)
        job_id = jobs.refresh()
        output = "\n".join(self.run_queued(jobs))
        got = jobs.get(job_id)
        self.assertEqual((got["state"], got["error"], got["detail"]),
                         ("error", "failed", "TypeError"))
        self.assertIn("outcome=error:failed", output)
        self.assertFalse(jobs.health()["running"])
        self.assertEqual(jobs.health()["last_failure"]["detail"], "TypeError")
        again = jobs.refresh()
        self.assertNotEqual(again, job_id)
        self.run_queued(jobs)
        self.assertEqual(jobs.get(again)["state"], "done")

    def test_results_of_other_wrong_shapes(self):
        for odd, name in ((None, "AttributeError"), ({"changed": True}, "KeyError"),
                          ({"edition": "2026-12-15-1200"}, "KeyError"),
                          (dict(DONE, warnings=7), "TypeError")):
            jobs = self.jobs(FakeMake(odd))
            job_id = jobs.refresh()
            self.run_queued(jobs)
            got = jobs.get(job_id)
            self.assertEqual((got["state"], got["error"], got["detail"]),
                             ("error", "failed", name), odd)
            self.assertFalse(jobs.health()["running"])

    def test_the_worker_thread_outlives_it(self):
        self.config["schedule"] = []
        jobs = self.jobs(FakeMake(dict(DONE, warnings=[1])), threads=True)
        with self.assertLogs("news.jobs", logging.INFO):
            first = jobs.refresh()
            deadline = time.monotonic() + 10
            while jobs.get(first)["state"] != "error" and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertEqual(jobs.get(first)["detail"], "TypeError")
            second = jobs.refresh()
            while jobs.get(second)["state"] != "done" and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertEqual(jobs.get(second)["state"], "done")
            jobs.close()

    def test_a_job_whose_end_cannot_be_recorded_is_abandoned_not_left_pending(self):
        make = FakeMake()
        jobs = self.jobs(make)
        job_id = self.tick(jobs, MORNING)
        with mock.patch.object(jobs, "_finish", side_effect=RuntimeError("secret text")):
            output = "\n".join(self.run_queued(jobs))
        got = jobs.get(job_id)
        self.assertEqual((got["state"], got["error"], got["detail"]),
                         ("error", "failed", "RuntimeError"))
        self.assertIn("abandoned: RuntimeError", output)
        self.assertNotIn("secret", output)
        self.assertFalse(jobs.health()["running"])
        # its slot is not made again at every tick
        for seconds in range(30, 10 * MINUTE, 30):
            self.assertIsNone(self.tick(jobs, MORNING + seconds))
        self.assertEqual(len(make.calls), 1)
        self.assertNotEqual(jobs.refresh(), job_id)  # and the next job is taken


class HealthTest(Base):
    def test_health(self):
        jobs = self.jobs(FakeMake())
        self.assertEqual(jobs.health(), {"latest": None, "last_failure": None,
                                         "running": False, "source_failures": None})
        with mock.patch.object(self.store, "latest_id", return_value="2026-12-15-1200"):
            self.assertEqual(jobs.health()["latest"], "2026-12-15-1200")

    def test_health_gives_a_copy(self):
        jobs = self.jobs(FakeMake(RuntimeError("boom")))
        jobs.refresh()
        self.run_queued(jobs)
        jobs.health()["last_failure"]["error"] = "changed"
        self.assertEqual(jobs.health()["last_failure"]["error"], "failed")


class ThreadsTest(Base):
    def wait(self, jobs, job_id):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            got = jobs.get(job_id)
            if got["state"] in ("done", "error"):
                return got
            time.sleep(0.01)
        self.fail("the job did not end")

    def threads_left(self):
        return [t for t in threading.enumerate() if t.name.startswith("news-")]

    def test_the_worker_outlives_an_exception(self):
        self.config["schedule"] = []
        jobs = self.jobs(FakeMake(RuntimeError("boom")), threads=True)
        # A job's state changes before its line is logged: `close` waits for the worker,
        # so it is inside the block, and no line is written after the block is left.
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            got = self.wait(jobs, jobs.refresh())
            self.assertEqual((got["error"], got["detail"]), ("failed", "RuntimeError"))
            self.assertEqual(self.wait(jobs, jobs.refresh())["state"], "done")
            jobs.close()
        self.assertEqual(len([line for line in logs.output if " outcome=" in line]), 2)
        self.assertEqual(self.threads_left(), [])

    def test_the_schedule_thread_ticks(self):
        self.clock.now = MORNING
        make = FakeMake()
        with self.assertLogs("news.jobs", logging.INFO):
            jobs = self.jobs(make, threads=True)
            self.assertTrue(make.started.wait(10))
            deadline = time.monotonic() + 10
            while self.done_slots() != [SLOT] and time.monotonic() < deadline:
                time.sleep(0.01)
            jobs.close()  # inside the block: the job's line comes after its slot is done
        self.assertEqual(self.done_slots(), [SLOT])
        self.assertEqual(make.calls[0]["kind"], "morning")
        self.assertEqual(self.threads_left(), [])

    def test_close_is_prompt(self):
        self.config["schedule"] = []
        jobs = self.jobs(FakeMake(), threads=True)
        started = time.monotonic()
        jobs.close()
        self.assertLess(time.monotonic() - started, 2)
        self.assertEqual(self.threads_left(), [])
        jobs.close()  # twice is fine


if __name__ == "__main__":
    unittest.main()
