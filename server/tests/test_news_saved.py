"""The collection of the articles saved from Safari. `make` is a fake with the signature of
clean.make and the clock a fake that moves only when a test moves it; the files are real ones, in
a temporary folder. Most tests work the links by hand with `step`; the last ones start the
thread."""
import json
import logging
import os
import shutil
import tempfile
import threading
import time
import unittest
from unittest import mock

from news import claude, clean, fetch
from news.saved import Saved

NOW = 1797512400  # 2026-12-17 14:00 in Amsterdam
MINUTE = 60
DAY = 86400
SITE = "https://www.sito.test/"
PHOTO = "0123456789ab.jpg"


class Clock:
    def __init__(self):
        self.now = NOW

    def __call__(self):
        return self.now


class FakeMake:
    """Each call takes the next outcome: an exception to raise, a function of `known` to call
    first, or, when there are none left, an article named after the link. `during`, if set, is
    called while the link is being worked; with a gate, it waits on it."""

    def __init__(self, *outcomes, gate=None):
        self.outcomes = list(outcomes)
        self.gate = gate
        self.during = None
        self.calls = []
        self.urls = []
        self.started = threading.Event()

    def __call__(self, config, prompts, url, get, claude_run, folder_maker, known):
        self.calls.append((config, prompts, get, claude_run))
        self.urls.append(url)
        self.folder = folder_maker()
        with open(os.path.join(self.folder, "pieces.md"), "w") as f:
            f.write("the page")
        self.started.set()
        if self.during is not None:
            self.during()
        if self.gate is not None and not self.gate.wait(10):
            raise AssertionError("the gate was never opened")
        outcome = self.outcomes.pop(0) if self.outcomes else None
        if callable(outcome):
            outcome = outcome(known)
        if isinstance(outcome, BaseException):
            raise outcome
        return outcome or ({"title": "Da " + url, "outlet": "Il Sito",
                            "photo": {"file": PHOTO, "w": 4, "h": 3},
                            "blocks": [{"kind": "text", "text": "Perché \ud800 no"}]},
                           {PHOTO: b"jpeg of " + url.encode()})


def page_at(*addresses):
    """What clean.make does with the addresses a page is found to have."""
    def outcome(known):
        return clean.Known() if any(known(address) for address in addresses) else None
    return outcome


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.config = {"data_dir": os.path.join(self.tmp, "data")}
        self.clock = Clock()
        self.make = FakeMake()

    def open(self, threads=False):
        """The collection as the service finds it at a start."""
        saved = Saved(self.config, {"pick": "p"}, make=self.make, clock=self.clock,
                      threads=threads)
        self.addCleanup(saved.close)
        return saved

    def path(self, *parts):
        return os.path.join(self.config["data_dir"], "saved", *parts)

    def add(self, saved, *names):
        for name in names:
            self.clock.now += 1
            self.assertEqual(saved.add(SITE + name), "new")

    def step(self, saved, *outcomes):
        """Work one link, which ends as the first of `outcomes`: the lines of the log."""
        self.make.outcomes[:0] = outcomes
        with self.assertLogs("news.saved", logging.INFO) as logs:
            self.assertTrue(saved.step())
        return "\n".join(logs.output)

    def ready(self, saved, *names):
        for name in names:
            self.add(saved, name)
            self.step(saved)

    def listing(self, saved):
        return json.loads(saved.listing())

    def titles(self, saved):
        return [a["title"].removeprefix("Da " + SITE) for a in self.listing(saved)["articles"]]

    def links(self):
        with open(self.path("links.json"), encoding="utf-8") as f:
            return json.load(f)["links"]


class AddTest(Case):
    def test_a_link_becomes_an_article(self):
        saved = self.open()
        self.assertEqual(self.listing(saved),
                         {"version": 1, "articles": [], "pending": 0, "failed": []})
        self.assertFalse(saved.step())
        self.assertEqual(saved.add(SITE + "a?utm_source=x&p=1#top"), "new")
        self.assertEqual(self.listing(saved)["pending"], 1)
        self.make.during = lambda: self.assertEqual(self.listing(saved)["pending"], 1)
        log = self.step(saved)
        listed = self.listing(saved)
        article = listed["articles"][0]
        self.assertRegex(article["id"], r"\A[0-9a-f]{12}\Z")
        self.assertEqual(article, {
            "id": article["id"], "saved": NOW, "title": "Da " + SITE + "a?p=1",
            "outlet": "Il Sito", "photo": {"file": PHOTO, "w": 4, "h": 3},
            "blocks": [{"kind": "text", "text": "Perché ? no"}]})
        self.assertEqual((listed["pending"], listed["failed"]), (0, []))
        self.assertRegex(log, r"saved=%s outcome=ok seconds=[0-9.]+\Z" % article["id"])
        self.assertEqual(self.make.calls,
                         [(self.config, {"pick": "p"}, fetch.get, claude.run)])
        self.assertFalse(os.path.exists(self.make.folder))
        self.assertFalse(saved.step())

    def test_the_listing_is_utf_8_with_no_escape_of_a_character(self):
        """KOReader's JSON does not join the two escapes of a character past U+FFFF."""
        saved = self.open()
        self.add(saved, "a")
        self.step(saved, lambda known: ({"title": "Emoji \U0001f4f0", "outlet": "Il Sito", "blocks": [
            {"kind": "text", "text": "\U0001d465 è \ud800"}]}, {}))
        body = saved.listing()
        self.assertIn("Emoji \U0001f4f0".encode("utf-8"), body)
        self.assertIn("\U0001d465 è ?".encode("utf-8"), body)
        self.assertNotIn(b"\\u", body)

    def test_same_link_with_another_tail(self):
        saved = self.open()
        same = [SITE + "a/b?p=1" + tail for tail in (
            "", "&utm_source=x", "&homepagePosition=3", "#a", "&MC_CID=1&mc_eid=2", "&igshid=x",
            "&ref_src=x")] + ["http://sito.test/a/b/?p=1", "  HTTPS://WWW.SITO.TEST/a/b?p=1 "]
        self.add(saved, "a/b?p=1")
        for url in same:  # waiting
            self.assertEqual(saved.add(url), "known", url)
        self.step(saved)
        for url in same:  # ready
            self.assertEqual(saved.add(url), "known", url)
        for url in ("a/b?p=2", "a/b", "A/b?p=1", "a?p=1"):
            self.assertEqual(saved.add(SITE + url), "new", url)

    def test_what_is_downloaded_is_the_link_cleaned_as_the_sources_are(self):
        saved = self.open()
        saved.add("http://www.sito.test/a/?homepagePosition=3&utm_medium=x#b")
        self.step(saved)
        self.assertEqual(self.make.urls, ["http://www.sito.test/a/?homepagePosition=3"])

    def test_bad_links(self):
        saved = self.open()
        with mock.patch("socket.getaddrinfo", side_effect=AssertionError("a look-up")):
            for url in (None, 3, ["x"], "", "ciao", "ftp://sito.test/a", "file:///etc/passwd",
                        "javascript:alert(1)", "https://", "https://u:p@sito.test/",
                        SITE + "a" * 2000, SITE + "a b", "http://localhost/", "http://localhost./",
                        "http://nas/x", "http://127.0.0.1/", "http://10.1.2.3:8080/",
                        "http://192.168.1.1/", "http://172.16.0.1/", "http://100.100.1.1/",
                        "http://169.254.1.1/", "http://[::1]/", "http://[fd00::1]/",
                        "http://2130706433/", "http://[x/", "https://a.test/\ud800"):
                self.assertEqual(saved.add(url), "bad", url)
            self.assertEqual(saved.add("http://8.8.8.8/a"), "new")
        self.assertEqual(self.listing(saved)["pending"], 1)

    def test_no_more_than_fifty_wait(self):
        saved = self.open()
        self.add(saved, *("a%d" % n for n in range(50)))
        self.assertEqual(saved.add(SITE + "more"), "full")
        self.assertEqual(saved.add(SITE + "a0"), "known")
        self.assertEqual(self.listing(saved)["pending"], 50)
        self.step(saved)
        self.add(saved, "more")

    def test_a_link_that_cannot_be_kept_is_not_taken(self):
        saved = self.open()
        self.add(saved, "a")
        with mock.patch("news.store._replace", side_effect=OSError("disk full")):
            self.assertRaises(OSError, saved.add, SITE + "b")
        self.assertEqual(self.listing(saved)["pending"], 1)
        self.add(saved, "b")

    def test_the_links_are_for_the_service_alone(self):
        self.add(self.open(), "a")
        self.assertEqual(os.stat(self.path("links.json")).st_mode & 0o777, 0o600)


class CollectionTest(Case):
    def test_sixteenth_takes_the_oldest_out(self):
        saved = self.open()
        self.ready(saved, *("a%d" % n for n in range(15)))
        first = self.listing(saved)["articles"][-1]["id"]
        self.add(saved, "a15")
        self.assertEqual(len(self.titles(saved)), 15)  # only the ready ones count
        self.assertTrue(os.path.isdir(self.path(first)))
        self.step(saved)
        self.assertEqual(self.titles(saved), ["a%d" % n for n in range(15, 0, -1)])
        self.assertFalse(os.path.exists(self.path(first)))
        self.assertIsNone(saved.image(first, PHOTO))
        self.ready(saved, "a0")
        self.assertEqual(self.titles(saved)[:2], ["a0", "a15"])
        self.assertNotEqual(self.listing(saved)["articles"][0]["id"], first)
        self.assertEqual(len(os.listdir(self.path())), 16)  # the articles and links.json

    def test_order_is_when_the_link_came(self):
        saved = self.open()
        self.add(saved, "a", "b")
        self.step(saved, clean.Wait("claude_limit"))
        self.clock.now += 15 * MINUTE
        self.step(saved)
        self.assertEqual(self.titles(saved), ["b"])
        self.step(saved)
        self.assertEqual(self.titles(saved), ["b", "a"])
        self.clock.now -= DAY  # the clock set back does not change it
        self.ready(saved, "c")
        self.assertEqual(self.titles(saved), ["c", "b", "a"])

    def test_image(self):
        saved = self.open()
        self.ready(saved, "a")
        article = self.listing(saved)["articles"][0]["id"]
        with open(saved.image(article, PHOTO), "rb") as f:
            self.assertEqual(f.read(), b"jpeg of " + SITE.encode() + b"a")
        os.symlink(self.path("links.json"), self.path(article, "fedcba987654.jpg"))
        os.symlink(self.path(article), self.path("fedcba987654"))
        for names in ((article, "fedcba987654.jpg"), ("fedcba987654", PHOTO),
                      (article, "111111111111.jpg"), ("111111111111", PHOTO),
                      (article, "article.json"), (article, "../links.json"), ("..", PHOTO),
                      (article.upper() + "A", PHOTO), (article + "\n", PHOTO), (None, PHOTO),
                      (article, None)):
            self.assertIsNone(saved.image(*names), names)


class KnownTest(Case):
    def test_known_page_goes_quietly(self):
        saved = self.open()
        self.ready(saved, "a")
        self.add(saved, "short")
        log = self.step(saved, page_at(SITE + "short", SITE + "a?homepagePosition=1"))
        self.assertIn("outcome=known", log)
        listed = self.listing(saved)
        self.assertEqual((len(listed["articles"]), listed["pending"], listed["failed"]),
                         (1, 0, []))
        self.assertEqual(len(self.links()), 1)

    def test_the_link_being_worked_is_not_known(self):
        saved = self.open()
        self.add(saved, "a")
        self.step(saved, page_at(SITE + "a"))
        self.assertEqual(self.titles(saved), ["a"])

    def test_a_page_whose_link_still_waits_is_known_and_a_failed_one_is_not(self):
        saved = self.open()
        self.add(saved, "bad")
        self.step(saved, clean.Failed("no_article"))
        self.add(saved, "short", "a")
        self.assertIn("known", self.step(saved, page_at(SITE + "a")))
        self.step(saved, page_at(SITE + "a", SITE + "bad"))
        self.assertEqual(self.titles(saved), ["a"])

    def test_an_article_is_known_by_its_page_s_address_too(self):
        saved = self.open()
        self.add(saved, "short")
        self.step(saved, page_at(SITE + "a"))
        self.assertEqual(saved.add(SITE + "a?utm_source=x"), "known")
        self.assertEqual(self.open().add(SITE + "a"), "known")  # after a restart as well

    def test_a_site_that_gives_its_front_page_for_every_article(self):
        saved = self.open()
        for name in ("a", "b"):
            self.add(saved, name)
            self.step(saved, page_at(SITE + name, SITE))
        self.assertEqual(self.titles(saved), ["b", "a"])


class EndsTest(Case):
    def test_wait_holds_the_whole_queue_and_is_not_the_link_s_fault(self):
        saved = self.open()
        self.add(saved, "a", "b")
        for _ in range(4):
            self.assertIn("outcome=wait ", self.step(saved, clean.Wait("claude_limit")))
            self.assertEqual([link["tries"] for link in self.links()], [0, 0])
            self.assertEqual(self.listing(saved)["pending"], 2)
            self.clock.now += 15 * MINUTE - 1
            self.assertFalse(saved.step())  # the other link waits too
            self.clock.now += 1
        self.step(saved)
        self.step(saved)
        self.assertEqual(self.make.urls, [SITE + name for name in "ababab"])
        self.assertEqual(self.titles(saved), ["b", "a"])

    def test_links_that_always_wait_do_not_stop_the_others(self):
        saved = self.open()
        self.add(saved, "a", "b", "c", "d")
        for _ in range(6):
            self.step(saved, lambda known: clean.Wait("claude_limit")
                      if self.make.urls[-1] in (SITE + "a", SITE + "b") else None)
            self.clock.now += 15 * MINUTE
        self.assertEqual(self.titles(saved), ["d", "c"])
        self.assertEqual(self.make.urls, [SITE + name for name in "abcdab"])
        self.step(saved)
        self.step(saved)
        self.assertEqual(self.titles(saved), ["d", "c", "b", "a"])

    def test_failed_is_final_and_the_next_link_starts_at_once(self):
        saved = self.open()
        self.add(saved, "a", "b")
        self.assertIn("outcome=failed:timeout ", self.step(saved, clean.Failed("timeout")))
        failed = [{"id": self.links()[0]["id"], "name": "sito.test"}]
        self.assertEqual(self.listing(saved),
                         {"version": 1, "articles": [], "pending": 1, "failed": failed})
        self.step(saved)
        self.assertEqual(self.titles(saved), ["b"])
        self.clock.now += DAY
        self.assertFalse(saved.step())
        self.assertEqual(self.listing(saved)["failed"], failed)

    def test_any_exception_is_final(self):
        saved = self.open()
        for outcome in (RuntimeError("at " + SITE), SystemExit(1), lambda known: "nonsense"):
            self.add(saved, "a%d" % self.clock.now)
            log = self.step(saved, outcome)
            self.assertIn("outcome=failed:failed ", log)
            self.assertNotIn("sito.test", log)
        self.assertFalse(saved.step())
        self.assertEqual(len(self.listing(saved)["failed"]), 3)

    def test_a_failed_link_sent_again_is_not_failed_any_more(self):
        saved = self.open()
        self.add(saved, "a", "b")
        self.step(saved, clean.Failed("timeout"))
        self.step(saved, clean.Failed("timeout"))
        with mock.patch("news.store._replace", side_effect=OSError("disk full")):
            self.assertRaises(OSError, saved.add, SITE + "a")
        self.assertEqual(len(self.listing(saved)["failed"]), 2)
        self.assertEqual(saved.add(SITE + "a/?utm_source=x"), "new")
        listed = self.listing(saved)
        self.assertEqual((listed["pending"], len(listed["failed"])), (1, 1))
        self.step(saved)
        self.assertEqual(self.titles(saved), ["a/"])

    def test_failed_ones_are_kept_a_week_fifteen_at_most(self):
        saved = self.open()
        self.add(saved, "old")
        self.clock.now += 30 * DAY  # it waited long: the week is from when it failed
        self.step(saved, clean.Failed("no_article"))
        self.clock.now += 7 * DAY - 1
        self.assertEqual(len(self.listing(saved)["failed"]), 1)
        self.clock.now += 1
        self.assertEqual(self.listing(saved)["failed"], [])
        for n in range(16):
            self.add(saved, "b%d" % n)
            self.step(saved, clean.Failed("no_article"))
        self.assertEqual(len(self.listing(saved)["failed"]), 15)
        self.assertEqual(len(self.links()), 15)

    def test_a_clock_set_back_holds_nothing_for_long(self):
        saved = self.open()
        self.add(saved, "a")
        self.step(saved, clean.Wait("claude_limit"))
        self.clock.now -= DAY
        self.step(saved)
        self.assertEqual(self.titles(saved), ["a"])


class DiskTest(Case):
    def interrupted(self):
        """The service starts, and ends while a link is being worked."""
        saved = self.open()
        self.make.during = lambda: shutil.copytree(self.path(), self.path() + ".then")
        self.step(saved)
        self.make.during = None
        shutil.rmtree(self.path())
        os.rename(self.path() + ".then", self.path())

    def test_interrupted_once_is_made_again(self):
        self.add(self.open(), "a", "b")
        self.interrupted()
        saved = self.open()
        self.assertEqual(self.listing(saved)["pending"], 2)
        self.step(saved, clean.Wait("claude_limit"))
        self.assertEqual([link["tries"] for link in self.links()], [1, 0])
        self.clock.now += 15 * MINUTE
        self.step(saved)
        self.step(saved)
        self.assertEqual(self.titles(saved), ["b", "a"])

    def test_interrupted_twice_is_failed(self):
        saved = self.open()
        self.ready(saved, "ready")
        self.add(saved, "a", "b")
        self.interrupted()
        self.interrupted()
        with self.assertLogs("news.saved", logging.WARNING) as logs:
            saved = self.open()
        self.assertRegex(logs.output[0], r"saved=[0-9a-f]{12} outcome=failed:interrupted\Z")
        listed = self.listing(saved)
        self.assertEqual((listed["pending"], len(listed["failed"])), (1, 1))
        self.step(saved)
        self.assertEqual(self.titles(saved), ["b", "ready"])
        self.assertEqual(self.make.urls, [SITE + name for name in ("ready", "a", "a", "b")])

    def test_a_stop_of_the_service_fails_no_link(self):
        """systemd ends Claude Code and the service together: the worker can see the first before
        `close` is called, or after."""
        def closing():
            self.make.during = None
            saved.close()
        for during, outcome in ((None, clean.Interrupted()), (closing, clean.Interrupted()),
                                (closing, clean.Failed("claude_failed")),
                                (closing, RuntimeError("cut short"))):
            with self.subTest(outcome=outcome, closed=during is not None):
                shutil.rmtree(self.config["data_dir"], True)
                saved = self.open()
                self.add(saved, "a", "b")
                self.make.during = during
                self.assertIn("outcome=interrupted ", self.step(saved, outcome))
                self.assertFalse(saved.step())  # `b` is not begun, to be interrupted too
                self.assertEqual([link["tries"] for link in self.links()], [1, 0])
                saved = self.open()
                self.assertEqual(self.listing(saved)["failed"], [])
                self.step(saved)
                self.step(saved)
                self.assertEqual(self.titles(saved), ["b", "a"])

    def test_an_article_made_while_the_service_stops_is_kept(self):
        saved = self.open()
        self.add(saved, "a")
        self.make.during = saved.close
        self.step(saved)
        self.assertEqual(self.titles(self.open()), ["a"])

    def test_damaged_links(self):
        self.ready(self.open(), "a", "b")
        good = self.links()
        other = dict(good[0], id="111111111111", state="waiting")
        for bad in (None, 3, {}, dict(other, id="../x"), dict(other, id=good[0]["id"]),
                    dict(other, url="file:///x"), dict(other, url=None), dict(other, at="x"),
                    dict(other, at=1.5), dict(other, tries=True), dict(other, tries=-1),
                    dict(other, failed_at=None), dict(other, state="x"), dict(other, state=[])):
            with open(self.path("links.json"), "w") as f:
                json.dump({"links": good + [bad]}, f)
            listed = self.listing(self.open())
            self.assertEqual((len(listed["articles"]), listed["pending"]), (2, 0), bad)
        with open(self.path("links.json"), "w") as f:
            json.dump({"links": [dict(good[0], also=[None]), dict(good[1], also=3)]}, f)
        self.assertEqual(self.titles(self.open()), ["b", "a"])
        for text in ('{"links": [{"id": "', "[]", '{"links": 3}', ""):
            with open(self.path("links.json"), "w") as f:
                f.write(text)
            saved = self.open()
            self.assertEqual(self.titles(saved), [])
        self.ready(saved, "c")

    def test_damaged_article(self):
        saved = self.open()
        self.ready(saved, "a", "b", "c")
        c, b, _ = [article["id"] for article in self.listing(saved)["articles"]]
        os.unlink(self.path(b, "article.json"))
        with open(self.path(c, "article.json"), "w") as f:
            f.write('{"title": ')
        self.assertEqual(self.titles(saved), ["a"])
        saved = self.open()  # at a start their links are worked again, and keep their place
        self.assertEqual((self.titles(saved), self.listing(saved)["pending"]), (["a"], 2))
        self.step(saved)
        self.step(saved)
        self.assertEqual(self.titles(saved), ["c", "b", "a"])

    def test_leftovers_go_at_the_start(self):
        saved = self.open()
        self.ready(saved, "a")
        kept = set(os.listdir(self.path()))
        for name in ("run/run-x", ".tmp-111111111111", "222222222222", "other"):
            os.makedirs(self.path(name))
        outside = os.path.join(self.tmp, "outside")
        os.makedirs(os.path.join(outside, "x"))
        os.symlink(outside, self.path("333333333333"))
        saved = self.open()
        self.assertEqual(set(os.listdir(self.path())), kept)
        self.assertTrue(os.path.isdir(os.path.join(outside, "x")))
        self.assertEqual(self.titles(saved), ["a"])

    def test_a_disk_that_cannot_be_written(self):
        saved = self.open()
        self.add(saved, "a")
        with mock.patch("news.store._replace", side_effect=OSError("at " + SITE)):
            with self.assertLogs("news.saved", logging.ERROR) as logs:
                self.assertFalse(saved.step())  # not begun: the try could not be counted
        self.assertNotIn("sito.test", "".join(logs.output))
        self.assertEqual(self.make.urls, [])
        self.clock.now += 15 * MINUTE
        with mock.patch("news.store._write_file", side_effect=OSError("disk full")):
            self.assertIn("failed:failed", self.step(saved))
        self.assertEqual(os.listdir(self.path()), ["links.json"])
        self.ready(saved, "a")
        self.assertEqual(self.titles(saved), ["a"])

    def test_log_has_no_link(self):
        saved = self.open()
        self.ready(saved, "a")
        with self.assertLogs("news.saved", logging.DEBUG) as logs:
            for outcome in (None, page_at(SITE + "a"), clean.Failed("timeout"),
                            RuntimeError(SITE), clean.Wait("claude_limit")):
                self.add(saved, "x%d" % self.clock.now)
                self.make.outcomes = [outcome]
                self.assertTrue(saved.step())
        self.assertNotIn("sito", "\n".join(logs.output).lower())


class ThreadTest(Case):
    def wait_for(self, condition):
        deadline = time.monotonic() + 10
        while not condition() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertTrue(condition())

    def test_the_thread_works_what_comes_and_outlives_an_exception(self):
        self.make = FakeMake(RuntimeError("boom"))
        with self.assertLogs("news.saved", logging.INFO):
            saved = self.open(threads=True)
            with mock.patch.object(saved, "_due", side_effect=RuntimeError("a bug")) as due:
                self.add(saved, "z")
                self.wait_for(lambda: due.called)
            self.add(saved, "a", "b")
            self.wait_for(lambda: len(self.titles(saved)) == 2)
            saved.close()
        self.assertNotIn("news-saved", [thread.name for thread in threading.enumerate()])
        saved.close()  # twice is fine

    def test_nobody_waits_for_a_link_being_worked(self):
        gate = threading.Event()
        self.make = FakeMake(gate=gate)
        with self.assertLogs("news.saved", logging.INFO):
            saved = self.open(threads=True)
            self.add(saved, "a")
            self.assertTrue(self.make.started.wait(10))
            started = time.monotonic()
            self.add(saved, "b")
            self.assertEqual(saved.add(SITE + "a"), "known")
            self.assertEqual(self.listing(saved)["pending"], 2)
            self.assertLess(time.monotonic() - started, 2)
            gate.set()
            self.wait_for(lambda: self.listing(saved)["pending"] == 0)
            saved.close()

    def test_close_is_prompt(self):
        saved = self.open(threads=True)
        started = time.monotonic()
        saved.close()
        self.assertLess(time.monotonic() - started, 2)


if __name__ == "__main__":
    unittest.main()
