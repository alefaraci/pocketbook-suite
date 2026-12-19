"""One edition from start to finish, and one run after the other. No test here reaches the network
or starts a process: `get` is a dictionary of answers with the signature of `fetch.get`, and
`claude_run` a fake with the shape of `claude.run` that tells the choice from the writing by
what the folder holds (`items/` or `sources/`). The store is a real one, in a temporary folder;
the parts between (feeds, extract, images, choose, write, edition) are the real ones too."""
import calendar
import copy
import email.utils
import hashlib
import io
import itertools
import json
import os
import shutil
import tempfile
import threading
import unittest
from unittest import mock

from PIL import Image

from news import choose, config, edition, pipeline, store
from news.fetch import FetchError, Response

HERE = os.path.dirname(os.path.abspath(__file__))
PROMPTS_DIR = os.path.join(os.path.dirname(HERE), "news", "prompts")
NOW = calendar.timegm((2026, 12, 15, 12, 0, 0))
LONE = chr(0xD800)

THEMES = [{"id": "politica", "name": "Politica"}, {"id": "economia", "name": "Economia"},
          {"id": "estero", "name": "Estero"}]
OUTLETS = {"uno": ("Gazzetta Uno", "it"), "due": ("Corriere Due", "it"),
           "tre": ("Daily Three", "en")}
FEED = "https://www.%s.example/feed"
PAGE = "https://www.%s.example/notizie/%s"
PHOTO = "https://img.%s.example/foto/%s.jpg"
DATA = {"themes": THEMES,
        "sources": [{"id": name, "name": outlet, "url": FEED % name, "kind": "feed",
                     "lang": lang, "theme": None, "own": False, "on": True}
                    for name, (outlet, lang) in OUTLETS.items()]}
# story: (theme, importance, the sources that tell it)
STORIES = {
    "alfa": ("politica", 1, ("uno", "due", "tre")),
    "beta": ("economia", 1, ("uno", "due")),
    "gamma": ("politica", 2, ("uno",)),
    "delta": ("economia", 2, ("due",)),
    "epsilon": ("estero", 2, ("tre",)),
    "zeta": ("estero", 3, ("uno", "tre")),
}
PAGES = sum(len(tellers) for _, _, tellers in STORIES.values())


def picture(width, height):
    out = io.BytesIO()
    Image.new("RGB", (width, height), (200, 30, 30)).save(out, "JPEG")
    return out.getvalue()


JPEG = picture(1600, 900)


def title(name, story):
    if OUTLETS[name][1] == "en":
        return "%s, the story of the day as the third source tells it" % story.capitalize()
    return "%s, la notizia del giorno secondo la fonte %s" % (story.capitalize(), name)


def summary(name, story):
    return "Il riassunto della notizia %s nel feed della fonte %s." % (story, name)


def when(name, story):
    """When a source published a story: alfa is the newest, and `uno` is first on each."""
    return NOW - 600 * (list(STORIES).index(story) + 1) - 60 * list(OUTLETS).index(name)


def paragraphs(name, story):
    """The text of a story on a source's page: `uno` has the longest, `tre` the shortest."""
    if OUTLETS[name][1] == "en":
        return ["The %s paragraph of the story %s as the third source tells it: a sentence long "
                "enough to look like the text of a real article, with the facts in order, who "
                "did them, where they happened and what the people who saw them think."
                % (which, story) for which in ("first", "second", "third")]
    count = 4 if name == "uno" else 3
    return ["Il %s paragrafo della notizia %s come la racconta la fonte %s: un periodo lungo "
            "abbastanza da sembrare il testo di un articolo vero, con i fatti in ordine, chi li "
            "ha compiuti, dove sono accaduti e che cosa ne pensano le persone che li hanno "
            "visti da vicino." % (which, story, name)
            for which in ("primo", "secondo", "terzo", "quarto")[:count]]


def page(texts, photo=None):
    head = '<meta property="og:image" content="%s">' % photo if photo else ""
    return ('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Titolo</title>%s</head>'
            "<body><article>%s</article></body></html>"
            % (head, "".join("<p>%s</p>" % text for text in texts))).encode("utf-8")


def rss(entries):
    """An RSS feed of (title, link, summary, time) entries."""
    body = "".join("<item><title>%s</title><link>%s</link><description>%s</description>"
                   "<pubDate>%s</pubDate></item>"
                   % (title_, link, summary_, email.utils.formatdate(time, usegmt=True))
                   for title_, link, summary_, time in entries)
    return ('<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>T</title>'
            "%s</channel></rss>" % body).encode("utf-8")


def feed(name, summaries=None, stories=None):
    """The RSS feed of a source: the stories it tells, or only `stories`."""
    return rss([(title(name, story), PAGE % (name, story),
                 (summaries or {}).get(story, summary(name, story)), when(name, story))
                for story, (_, _, tellers) in STORIES.items()
                if name in tellers and (stories is None or story in stories)])


def item_id(url):
    return hashlib.sha256(url.encode("utf-8")).hexdigest()[:16]


def chosen(story):
    """The story as the choice answers it."""
    theme, importance, tellers = STORIES[story]
    return {"items": [item_id(PAGE % (name, story)) for name in tellers], "theme": theme,
            "importance": importance}


def urls(story):
    return [PAGE % (name, story) for name in STORIES[story][2]]


def key(story):
    return edition.key(urls(story), "haiku", pipeline.PROMPT_VERSION)


def article(story):
    """What the model writes about a story: no number, no quotation, no outlet's name."""
    return {"title": "%s: che cosa è successo" % story.capitalize(),
            "summary": "Il sommario dell'articolo su %s, in una frase sola." % story,
            "paragraphs": ["Il primo paragrafo dell'articolo su %s, scritto dal modello con "
                           "parole sue." % story,
                           "Il secondo paragrafo dell'articolo su %s, che chiude il racconto "
                           "dei fatti." % story]}


def ok(data):
    return {"ok": True, "data": data}


def fail(code, detail=None):
    return {"ok": False, "error": code, "detail": detail}


class World:
    """A small web: three sources that tell six stories, each on a page with a photo. `get`
    has the signature of `fetch.get` and answers from `web` (address -> the body, or the
    exception to raise); what is not there is a 404."""

    def __init__(self):
        self.lock = threading.Lock()
        self.asked = []  # (address, max_bytes), in the order asked
        self.events = []  # (thread, "get" or "sleep", the address or the seconds)
        self.web = {FEED % name: feed(name) for name in OUTLETS}
        for story, (_, _, tellers) in STORIES.items():
            for name in tellers:
                self.web[PAGE % (name, story)] = page(paragraphs(name, story),
                                                      PHOTO % (name, story))
                self.web[PHOTO % (name, story)] = JPEG

    def get(self, url, user_agent, etag=None, modified=None, max_bytes=2_000_000, timeout=15):
        with self.lock:
            self.asked.append((url, max_bytes))
            self.events.append((threading.get_ident(), "get", url))
        answer = self.web.get(url, FetchError("http_404"))
        if isinstance(answer, Exception):
            raise answer
        if len(answer) > max_bytes:
            raise FetchError("too_big")
        return Response(200, url, {}, answer)

    def sleep(self, seconds):
        with self.lock:
            self.events.append((threading.get_ident(), "sleep", seconds))

    def addresses(self, since=0):
        return [url for url, _ in self.asked[since:]]


class Claude:
    """A fake `claude.run`. The choice answers `choice()`; a writing run answers
    `article(story, run)`, where `story` is read from the title in `sources/01.md` and `run`
    counts the writing runs from 1. It records what it was asked."""

    def __init__(self):
        self.lock = threading.Lock()
        self.offered = []  # the item ids of items/, for each run of the choice
        self.wrote = []  # the story of each writing run, in the order they started
        self.files = []  # {file: text} of sources/, for each writing run
        self.choice = lambda: ok({"stories": [chosen(story) for story in STORIES]})
        self.article = self.good

    @staticmethod
    def good(story, run):
        return ok(article(story))

    @staticmethod
    def _read(folder):
        files = {}
        for name in sorted(os.listdir(folder)):
            with open(os.path.join(folder, name), encoding="utf-8", newline="") as f:
                files[name] = f.read()
        return files

    def __call__(self, config, folder, system, user):
        if os.path.isdir(os.path.join(folder, "items")):
            lines = "".join(self._read(os.path.join(folder, "items")).values()).splitlines()
            with self.lock:
                self.offered.append([line.split(" | ")[0] for line in lines])
            return self.choice()
        files = self._read(os.path.join(folder, "sources"))
        story = files["01.md"].splitlines()[3].split(": ", 1)[1].split(",")[0].lower()
        with self.lock:
            self.wrote.append(story)
            self.files.append(files)
            run = len(self.wrote)
        return self.article(story, run)


class Case(unittest.TestCase):
    def setUp(self):
        self.data = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.data, True)
        self.store = store.Store(self.data)
        self.world = World()
        self.claude = Claude()
        self.config = dict(config.DEFAULTS, claude={
            "command": "claude", "home": "/nonexistent", "model": "haiku", "effort": "high",
            "timeout": 600})
        self.prompts = pipeline.load_prompts(PROMPTS_DIR)
        self.progress = []  # (phase, done, total, thread)
        threads = threading.active_count()
        # Whatever a test did, no thread of the pipeline outlives `make`.
        self.addCleanup(lambda: self.assertEqual(threading.active_count(), threads))

    def report(self, phase, done, total):
        self.progress.append((phase, done, total, threading.get_ident()))

    def make(self, kind="morning", data=DATA, progress=None):
        """One edition, with a clock that stands still and a sleep that only takes note."""
        return pipeline.make(self.config, self.store, self.prompts, data, kind, NOW,
                             self.world.get, self.claude, progress or self.report,
                             clock=lambda: 1000.0, sleep=self.world.sleep)

    def load(self, out):
        """The edition `make` says it made, and its articles by the story they tell."""
        made = self.store.load(out["edition"])  # None unless `edition.validate` accepts it
        self.assertIsNotNone(made)
        return made, {a["title"].split(":")[0].split(",")[0].lower(): a
                      for a in made["articles"]}

    def from_scratch(self):
        """Take every edition away: the next run has only the cache and the state."""
        shutil.rmtree(os.path.join(self.data, "editions"))
        os.mkdir(os.path.join(self.data, "editions"))

    def folder(self, *names):
        return sorted(os.listdir(os.path.join(self.data, *names)))

    def assertNothingSaved(self):
        self.assertEqual(self.folder("editions"), [])
        self.assertEqual(self.store.state_get(), {})
        self.assertEqual(self.folder("run"), [])


class LoadPromptsTest(unittest.TestCase):
    def test_the_four_files(self):
        prompts = pipeline.load_prompts(PROMPTS_DIR)
        self.assertEqual(sorted(prompts), ["choose", "pick", "translate", "write"])
        for name in prompts:
            with open(os.path.join(PROMPTS_DIR, name + ".md"), encoding="utf-8") as f:
                self.assertEqual(prompts[name], f.read())
        self.assertIn("{language}", prompts["write"])
        self.assertIn("{language}", prompts["translate"])

    def test_one_missing(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        with open(os.path.join(folder, "choose.md"), "w", encoding="utf-8") as f:
            f.write("x")
        with self.assertRaises(OSError):
            pipeline.load_prompts(folder)


class WholeEditionTest(Case):
    def test_a_whole_edition(self):
        out = self.make()
        self.assertEqual(set(out), {"edition", "changed", "left_out", "failures", "warnings"})
        self.assertEqual((out["changed"], out["left_out"], out["failures"], out["warnings"]),
                         (True, 0, [], []))
        made, articles = self.load(out)
        self.assertEqual(edition.validate(made), (made, None))
        self.assertEqual((made["kind"], made["made"]), ("morning", NOW))
        self.assertEqual(sorted(articles), sorted(STORIES))
        self.assertEqual(self.store.list(), [{"id": out["edition"], "made": NOW,
                                              "kind": "morning", "articles": 6}])

        alfa = articles["alfa"]
        written = article("alfa")
        self.assertEqual((alfa["title"], alfa["summary"], alfa["paragraphs"]),
                         (written["title"], written["summary"], written["paragraphs"]))
        self.assertEqual((alfa["id"], alfa["theme"], alfa["written"], alfa["new"]),
                         (key("alfa")[:12], "politica", True, True))
        self.assertEqual(alfa["time"], when("uno", "alfa"))  # the newest of its sources
        self.assertEqual(alfa["sources"], [
            {"outlet": OUTLETS[name][0], "title": title(name, "alfa")}
            for name in ("uno", "due", "tre")])
        self.assertEqual(made["front"]["lead"], alfa["id"])
        self.assertEqual(self.store.meta(out["edition"])["articles"][alfa["id"]],
                         {"urls": urls("alfa"), "short": False, "waiting": [], "base": 3})

        # One run for the choice, offered every item; one for each story.
        self.assertEqual([len(ids) for ids in self.claude.offered], [PAGES])
        self.assertEqual(sorted(self.claude.wrote), sorted(STORIES))
        files = self.claude.files[self.claude.wrote.index("alfa")]
        self.assertEqual(sorted(files), ["01.md", "02.md", "03.md"])
        self.assertEqual(files["01.md"].split("\n\n", 1)[1],
                         "\n\n".join(paragraphs("uno", "alfa")) + "\n")
        # Every article is kept, by its key, as soon as it is written.
        self.assertEqual(self.folder("cache", "articles"),
                         sorted(key(story) + ".json" for story in STORIES))
        self.assertEqual(self.folder("run"), [])

    def test_the_photos_are_saved_with_the_edition(self):
        out = self.make()
        made, articles = self.load(out)
        for story, found in articles.items():
            photo = found["photo"]
            # Of the source with the longest text: `uno` where it tells the story.
            name = STORIES[story][2][0]
            self.assertEqual(photo, {"file": found["id"] + ".jpg", "w": 1200, "h": 675,
                                     "caption": None, "credit": OUTLETS[name][0]})
            self.assertIn((PHOTO % (name, story), 10_000_000), self.world.asked)
            self.assertIn((PAGE % (name, story), 2_000_000), self.world.asked)
            with Image.open(self.store.photo_path(out["edition"], photo["file"])) as image:
                self.assertEqual((image.format, image.mode, image.size),
                                 ("JPEG", "L", (1200, 675)))
        # One photo for each article, and no more: the other sources' are not asked for.
        self.assertEqual(len([url for url in self.world.addresses() if "/foto/" in url]), 6)

    def test_progress_goes_through_the_five_phases_in_order(self):
        self.make()
        phases = [phase for phase, _ in itertools.groupby(step[0] for step in self.progress)]
        self.assertEqual(phases, ["collect", "choose", "texts", "write", "layout"])
        for phase, total in (("collect", 3), ("choose", 1), ("texts", PAGES), ("write", 6),
                             ("layout", 6)):
            steps = [(done, of) for name, done, of, _ in self.progress if name == phase]
            self.assertEqual(steps, [(done, total) for done in range(total + 1)], phase)
        # Always from the thread that called `make`, so never two at once.
        self.assertEqual({thread for *_, thread in self.progress}, {threading.get_ident()})

    def test_a_progress_that_raises_does_not_cost_the_edition(self):
        def broken(phase, done, total):
            raise FetchError("timeout")  # the one exception `collect` would take for a source's

        out = self.make(progress=broken)
        self.assertEqual((out["left_out"], out["failures"]), (0, []))
        self.assertEqual(len(self.load(out)[0]["articles"]), 6)
        # Said once, however many times it happened, and by the exception's class alone.
        self.assertEqual(out["warnings"], ["progress:FetchError"])

    def test_a_warning_carries_the_class_of_the_exception_and_nothing_of_its_message(self):
        calls = []

        def broken(phase, done, total):
            calls.append(phase)
            raise (KeyError if len(calls) == 1 else OSError)("segreto in https://casa.example/")

        out = self.make(progress=broken)
        self.assertEqual(out["warnings"], ["progress:KeyError"])  # the first, once
        self.assertNotIn("segreto", repr(out))
        self.assertNotIn("casa.example", repr(out))
        self.assertGreater(len(calls), 20)  # it goes on being called

    def test_the_state_is_saved_with_the_edition_and_keeps_what_others_wrote(self):
        self.store.state_update(lambda state: state.update(done_slots=["2026-12-15 06:30"]))
        self.make()
        state = self.store.state_get()
        self.assertEqual(sorted(state), ["done_slots", "feeds", "last_urls", "tries"])
        self.assertEqual(state["done_slots"], ["2026-12-15 06:30"])
        self.assertEqual(sorted(state["feeds"]), ["due", "tre", "uno"])
        self.assertEqual(sorted(state["feeds"]["due"]["seen"]),
                         sorted(PAGE % ("due", story) for story in ("alfa", "beta", "delta")))
        self.assertEqual(sorted(state["last_urls"]),
                         sorted(url for story in STORIES for url in urls(story)))

    def test_an_unknown_kind(self):
        with self.assertRaises(ValueError):
            self.make(kind="notte")
        self.assertEqual(self.world.asked, [])
        self.assertNothingSaved()

    def test_no_themes(self):
        with self.assertRaises(choose.BadSelection) as raised:
            self.make(data=dict(DATA, themes=[]))
        self.assertEqual(str(raised.exception), "no_themes")
        self.assertEqual((self.world.asked, self.claude.offered), ([], []))
        self.assertNothingSaved()


class CacheTest(Case):
    def test_made_again_nothing_is_written_again(self):
        self.world.web[FEED % "tre"] = feed("tre", stories=("alfa", "zeta"))
        first = self.make()
        self.world.web[FEED % "tre"] = feed("tre")  # epsilon is out
        asked = len(self.world.asked)
        second = self.make()
        self.assertEqual(len(self.claude.offered), 2)  # the choice is made again
        self.assertEqual(self.claude.wrote[5:], ["epsilon"])
        self.assertNotEqual(second["edition"], first["edition"])
        self.assertEqual((second["changed"], second["left_out"]), (True, 0))
        # Besides the feeds, only the page and the photo of the story written are asked for.
        self.assertEqual([url for url in self.world.addresses(asked) if "/feed" not in url],
                         [PAGE % ("tre", "epsilon"), PHOTO % ("tre", "epsilon")])
        before, after = self.load(first)[1], self.load(second)[1]
        self.assertEqual({story: found["new"] for story, found in after.items()},
                         {story: story == "epsilon" for story in STORIES})
        for story in before:
            self.assertEqual(after[story], dict(before[story], new=False))
            self.assertIn("photo", after[story])

    def test_from_scratch_the_articles_come_from_the_cache(self):
        self.make()
        self.from_scratch()
        asked = len(self.world.asked)
        articles = self.load(self.make())[1]
        self.assertEqual(len(self.claude.wrote), 6)
        self.assertEqual([url for url in self.world.addresses(asked) if "/notizie/" in url], [])
        self.assertEqual({story: (found["written"], found["new"])
                          for story, found in articles.items()},
                         {story: (True, True) for story in STORIES})

    def test_another_model_or_other_instructions_do_not_use_what_is_kept(self):
        self.make()
        self.from_scratch()
        self.config["claude"]["model"] = "sonnet"
        self.make()
        self.assertEqual(len(self.claude.wrote), 12)
        self.from_scratch()
        with mock.patch.object(pipeline, "PROMPT_VERSION", pipeline.PROMPT_VERSION + 1):
            self.make()
        self.assertEqual(len(self.claude.wrote), 18)

    def test_what_the_cache_holds_is_not_trusted(self):
        self.make()
        url = PAGE % ("uno", "gamma")
        self.store.page_put(url, {"paragraphs": "non una lista", "photo": 3})
        self.store.article_put(key("gamma"), {"title": "x", "paragraphs": [LONE]})
        self.store.article_put(key("delta"), [1, 2])
        self.from_scratch()
        asked = len(self.world.asked)
        out = self.make()
        self.assertIn(url, self.world.addresses(asked))  # downloaded again
        self.assertEqual(sorted(self.claude.wrote[6:]), ["delta", "gamma"])  # written again
        self.assertEqual(self.load(out)[1]["gamma"]["paragraphs"], article("gamma")["paragraphs"])


class NothingNewTest(Case):
    """When every item was already there at the last run, no Claude Code run is made."""

    def test_nothing_new_whatever_the_kind(self):
        first = self.make()
        for kind in edition.KINDS:
            self.assertEqual(self.make(kind=kind), {"edition": first["edition"],
                                                    "changed": False, "failures": [],
                                                    "warnings": []}, kind)
        self.assertEqual((len(self.claude.offered), len(self.claude.wrote)), (1, 6))
        self.assertEqual(self.folder("editions"), [first["edition"]])

    def test_extra_with_fewer_items_is_nothing_new(self):
        first = self.make()
        self.world.web[FEED % "tre"] = FetchError("timeout")
        self.assertEqual(self.make(kind="extra"),
                         {"edition": first["edition"], "changed": False, "warnings": [],
                          "failures": [{"source": "tre", "error": "timeout"}]})

    def test_extra_with_nothing_new_and_a_progress_that_raises(self):
        first = self.make()

        def broken(phase, done, total):
            raise ZeroDivisionError("x")

        self.assertEqual(self.make(kind="extra", progress=broken),
                         {"edition": first["edition"], "changed": False, "failures": [],
                          "warnings": ["progress:ZeroDivisionError"]})

    def test_extra_with_something_new(self):
        whole = self.world.web[FEED % "tre"]
        self.world.web[FEED % "tre"] = FetchError("http_500")
        first = self.make()
        self.world.web[FEED % "tre"] = whole
        out = self.make(kind="extra")
        self.assertEqual((out["changed"], out["failures"]), (True, []))
        self.assertNotEqual(out["edition"], first["edition"])
        made, articles = self.load(out)
        self.assertEqual(made["kind"], "extra")
        # epsilon is told by `tre` alone; alfa and zeta by one more source than the two and the
        # one they had, which is enough to write them again.
        self.assertEqual({story: found["new"] for story, found in articles.items()},
                         {"alfa": True, "beta": False, "gamma": False, "delta": False,
                          "epsilon": True, "zeta": True})
        self.assertEqual(self.store.meta(out["edition"])["articles"][articles["alfa"]["id"]],
                         {"urls": urls("alfa"), "short": False, "waiting": [], "base": 3})

    def test_extra_without_an_edition_to_point_at_makes_one(self):
        known = [url for story in STORIES for url in urls(story)]
        self.store.state_update(lambda state: state.update(last_urls=known))
        out = self.make(kind="extra")
        self.assertTrue(out["changed"])
        self.assertEqual(len(self.load(out)[0]["articles"]), 6)

    def test_a_state_of_the_wrong_shape(self):
        first = self.make()
        self.store.state_put({"last_urls": {"non": "una lista"}, "feeds": [3]})
        out = self.make(kind="extra")  # nothing is known to have been seen: a choice is made
        self.assertEqual(out, {"edition": first["edition"], "changed": False, "failures": [],
                               "warnings": []})
        self.assertEqual((len(self.claude.offered), len(self.claude.wrote)), (2, 6))
        self.assertEqual(sorted(self.store.state_get()["feeds"]), ["due", "tre", "uno"])
        self.make(kind="extra")  # and the state is right again
        self.assertEqual(len(self.claude.offered), 2)


class RunsTest(Case):
    """Several runs, each from what the one before left, over feeds that change. Every source
    is Italian; a story is in politica unless `tell` says otherwise, and the choice puts
    together what has the same name, or what `self.groups` says."""

    THEMES = [{"id": name, "name": name.capitalize()}
              for name in ("politica", "economia", "estero", "scienza", "cultura")]

    def setUp(self):
        super().setUp()
        self.now = NOW
        self.themes = self.THEMES
        self.items = {}  # address -> (source number, story, time)
        self.theme = {}  # story -> its theme
        self.summary = "Un riassunto."  # of every item in the feeds
        self.groups = None  # [(theme, [addresses])], for a choice that groups otherwise
        self.claude.choice = self.choice

    @staticmethod
    def link(n, story):
        return "https://www.f%02d.example/notizie/%s" % (n, story)

    def links(self, story, *numbers):
        return [self.link(n, story) for n in numbers]

    def tell(self, story, *numbers, theme="politica", minutes=60):
        """These sources publish the story, all `minutes` before NOW: each on a page with a
        photo."""
        self.theme[story] = theme
        for n in numbers:
            url, photo = self.link(n, story), "https://www.f%02d.example/foto/%s.jpg" % (n, story)
            self.items[url] = (n, story, NOW - 60 * minutes)
            self.world.web[url] = page(paragraphs("uno", story), photo)
            self.world.web[photo] = JPEG
        return self.links(story, *numbers)

    def choice(self):
        """Of the items offered, those of a story together; importance 2."""
        groups = self.groups
        if groups is None:
            by_story = {}
            for url, (_, story, _) in self.items.items():
                by_story.setdefault(story, []).append(url)
            groups = [(self.theme[story], urls_) for story, urls_ in by_story.items()]
        return ok({"stories": [{"items": [item_id(url) for url in urls_], "theme": theme,
                                "importance": 2} for theme, urls_ in groups]})

    def run_once(self, kind="morning"):
        """One run, an hour after the one before: what `make` returns."""
        sources = []
        for n in sorted({n for n, _, _ in self.items.values()}):
            feed_url = "https://www.f%02d.example/feed" % n
            sources.append({"id": "f%02d" % n, "name": "Foglio %02d" % n, "url": feed_url,
                            "kind": "feed", "lang": "it", "theme": None, "own": False,
                            "on": True})
            self.world.web[feed_url] = rss([
                ("%s, la notizia del giorno secondo il foglio %02d" % (story.capitalize(), n),
                 url, self.summary, time) for url, (of, story, time) in self.items.items()
                if of == n])
        self.progress.clear()
        out = pipeline.make(self.config, self.store, self.prompts,
                            {"themes": self.themes, "sources": sources}, kind, self.now,
                            self.world.get, self.claude, self.report, clock=lambda: 1000.0,
                            sleep=self.world.sleep)
        self.now += 3600
        return out

    def runs(self):
        """(runs of the choice, stories written in order) since the start."""
        return len(self.claude.offered), list(self.claude.wrote)

    def about(self, out):
        """{story: (the addresses it is made from, those that wait)}, sorted."""
        articles = self.load(out)[1]
        told = self.store.meta(out["edition"])["articles"]
        return {story: (sorted(told[found["id"]]["urls"]), sorted(told[found["id"]]["waiting"]))
                for story, found in articles.items()}

    def failing(self, *stories):
        """Writing runs whose answer is refused for these stories: with no Italian text of
        theirs to stand in, they come to nothing."""
        self.claude.article = lambda story, run: (fail("bad_json") if story in stories
                                                  else ok(article(story)))
        patched = mock.patch.object(pipeline.write, "fallback", lambda sources, config: None)
        patched.start()
        self.addCleanup(patched.stop)

    def assertUnchanged(self, out, latest, warnings=()):
        self.assertEqual(out, {"edition": latest["edition"], "changed": False, "failures": [],
                               "warnings": list(warnings)})

    # --- an edition that grows ---

    def thirty(self):
        names = [first + second for first in "qz" for second in "abcdefghijklmno"]
        for number, name in enumerate(names):
            self.tell(name, 0, theme=self.THEMES[number % 5]["id"], minutes=100 + number)
        return names

    def test_thirty_then_six_then_nothing(self):
        names = self.thirty()
        first = self.run_once()
        self.assertEqual((first["changed"], first["left_out"]), (True, 0))
        before = self.load(first)[1]
        self.assertEqual(sorted(before), sorted(names))
        self.assertEqual(self.runs()[0], 1)
        self.assertEqual(len(self.runs()[1]), 30)

        fresh = ["va", "vb", "vc", "vd", "ve"]
        for number, name in enumerate(fresh):
            self.tell(name, 1, theme=self.THEMES[number]["id"], minutes=5)
        self.tell("qa", 1, minutes=5)  # one source more, on one it had
        asked = len(self.world.asked)
        second = self.run_once("evening")
        self.assertEqual((second["changed"], second["left_out"], second["warnings"]),
                         (True, 0, []))
        self.assertEqual(self.runs()[0], 2)
        self.assertEqual(sorted(self.runs()[1][30:]), sorted(fresh + ["qa"]))
        made, after = self.load(second)
        self.assertEqual(sorted(after), sorted(names + fresh))
        self.assertEqual({name for name, found in after.items() if found["new"]},
                         {*fresh, "qa"})
        self.assertNotEqual(after["qa"]["id"], before["qa"]["id"])
        self.assertEqual(self.store.meta(second["edition"])["articles"][after["qa"]["id"]],
                         {"urls": self.links("qa", 0, 1), "short": False, "waiting": [],
                          "base": 2})
        for name in names[1:]:
            self.assertEqual(after[name], dict(before[name], new=False))
            paths = [self.store.photo_path(out["edition"], found[name]["photo"]["file"])
                     for out, found in ((first, before), (second, after))]
            with open(paths[0], "rb") as old, open(paths[1], "rb") as new:
                self.assertEqual(old.read(), new.read())
        # The front page is made of what is new; nothing of the rest is downloaded, and the
        # phases count the six stories to write.
        self.assertIn(made["front"]["lead"], [after[name]["id"] for name in fresh + ["qa"]])
        self.assertEqual([url for url in self.world.addresses(asked) if "/q" in url
                          and "qa" not in url], [])
        self.assertEqual([next(of for phase, _, of, _ in self.progress if phase == wanted)
                          for wanted in ("texts", "write", "layout")], [7, 6, 6])

        runs, folders = self.runs(), self.folder("editions")
        self.assertUnchanged(self.run_once("morning"), second)
        self.assertEqual((self.runs(), self.folder("editions")), (runs, folders))

    def test_something_new_but_nothing_to_write(self):
        self.tell("qa", 0, 1, 2)
        self.tell("qb", 0)
        first = self.run_once()
        kept = [("politica", self.links("qa", 0, 1, 2)), ("politica", self.links("qb", 0))]
        self.tell("qc", 1)
        self.groups = kept  # the choice leaves the new one out
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 2)
        self.assertEqual(len(self.runs()[1]), 2)
        self.assertEqual([step[0] for step in self.progress][-1], "choose")
        self.assertEqual(self.folder("editions"), [first["edition"]])
        self.assertEqual(self.folder("run"), [])
        # It is remembered as seen, as after an edition saved: no more choices for it.
        self.assertEqual(sorted(self.store.state_get()["last_urls"]), sorted(self.items))
        self.assertIn(self.link(1, "qc"), self.store.state_get()["feeds"]["f01"]["seen"])
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 2)

    def test_the_same_sources_grouped_in_another_way(self):
        self.tell("qa", 0, 1, 2)
        self.tell("qb", 0, 1, 2)
        first = self.run_once()
        a, b = self.links("qa", 0, 1, 2), self.links("qb", 0, 1, 2)
        for groups in ([("politica", a + b)],
                       [("politica", a[:1]), ("politica", a[1:]), ("estero", b)],
                       [("politica", a[:2] + b[2:]), ("politica", b[:2] + a[2:])]):
            self.tell("other", len(self.items))  # something the choice leaves out
            self.groups = groups
            self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 4)
        self.assertEqual(len(self.runs()[1]), 2)
        # With enough new addresses a group that touches two articles replaces both.
        self.groups = [("politica", a + b + self.tell("qa", 3, 4, 5))]
        last = self.run_once()
        self.assertEqual(self.about(last), {"qa": (sorted(a + b + self.links("qa", 3, 4, 5)),
                                                   [])})

    def test_two_editions_are_kept(self):
        made = []
        for name in ("qa", "qb", "qc", "qd"):
            self.tell(name, 0)
            made.append(self.run_once()["edition"])
        self.assertEqual(self.folder("editions"), made[2:])
        self.assertEqual(sorted(self.load({"edition": made[3]})[1]), ["qa", "qb", "qc", "qd"])

    def test_no_theme_has_more_than_its_articles(self):
        self.config["theme_articles"] = 2
        for minutes, name in ((50, "qa"), (40, "qb"), (30, "qc")):
            self.tell(name, 0, minutes=minutes)
            self.tell(name.replace("q", "z"), 0, theme="estero", minutes=minutes)
            out = self.run_once()
        self.assertEqual(sorted(self.load(out)[1]), ["qb", "qc", "zb", "zc"])
        self.assertEqual([len(page_["articles"]) for page_ in self.load(out)[0]["pages"]], [2, 2])

    # --- an article that gets more sources ---

    def test_too_few_sources_wait_and_add_up_with_those_of_later_runs(self):
        self.tell("qa", *range(7))
        first = self.run_once()
        before, edition_file = self.load(first)[1]["qa"], self.store.load(first["edition"])
        self.tell("qa", 7)
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs(), (2, ["qa"]))
        self.assertEqual(self.about(first), {"qa": (self.links("qa", *range(7)),
                                                    self.links("qa", 7))})
        self.assertEqual(self.store.load(first["edition"]), edition_file)
        self.assertUnchanged(self.run_once(), first)  # the same items: not even a choice
        self.assertEqual(self.runs()[0], 2)

        self.store = store.Store(self.data)  # the service starts again
        del self.items[self.link(7, "qa")]  # and the eighth is in no feed any more
        self.tell("qa", 8, 9)  # two more would not be enough without it
        second = self.run_once()
        self.assertTrue(second["changed"])
        self.assertEqual(self.runs(), (3, ["qa", "qa"]))
        after = self.load(second)[1]["qa"]
        self.assertNotEqual(after["id"], before["id"])
        self.assertTrue(after["new"])
        self.assertEqual(self.about(second), {"qa": (self.links("qa", *range(10)), [])})

    def test_a_story_that_goes_on_is_written_again_with_as_many_sources_each_time(self):
        self.tell("qa", *range(7))
        self.run_once()
        for turn in range(1, 5):  # only the last source is still in the feeds, and three more
            first = 7 + 3 * (turn - 1)
            for url in self.links("qa", *range(first - 1)):
                self.items.pop(url, None)
            self.tell("qa", *range(first, first + 3))
            out = self.run_once()
            self.assertTrue(out["changed"])
            self.assertEqual(self.about(out),
                             {"qa": (sorted(self.links("qa", *range(first + 3))), [])})
        self.assertEqual(self.runs()[1], ["qa"] * 5)

    def test_how_many_sources_are_enough_is_a_setting(self):
        self.config["rewrite_percent"] = 28  # of seven, two; at 35 they would be three
        self.tell("qa", *range(7))
        first = self.run_once()
        self.tell("qa", 7)
        self.assertUnchanged(self.run_once(), first)
        self.tell("qa", 8)
        self.assertTrue(self.run_once()["changed"])
        self.assertEqual(self.runs()[1], ["qa", "qa"])

    def test_what_waits_goes_on_waiting_in_an_edition_saved_for_something_else(self):
        self.tell("qa", *range(7))
        before = self.load(self.run_once())[1]["qa"]
        self.tell("qa", 7)
        self.tell("qb", 0)
        second = self.run_once()
        self.assertEqual(self.load(second)[1]["qa"], dict(before, new=False))
        self.assertEqual(self.about(second)["qa"][1], self.links("qa", 7))
        self.tell("qa", 8, 9)
        third = self.load(self.run_once())[1]
        self.assertEqual((len(third), third["qa"]["new"], third["qb"]["new"]), (2, True, False))

    def test_an_update_that_fails_is_tried_again_and_is_never_a_story_of_its_own(self):
        self.tell("qa", 0, 1)
        first = self.run_once()
        before = self.load(first)[1]["qa"]
        self.tell("qa", 2, 3)
        self.tell("qb", 0)
        self.failing("qa")
        second = self.run_once()
        self.assertEqual((second["changed"], second["left_out"]), (True, 1))
        self.assertEqual(self.load(second)[1]["qa"], dict(before, new=False))
        self.assertEqual(self.about(second)["qa"], (self.links("qa", 0, 1),
                                                    self.links("qa", 2, 3)))
        # The same items: it is tried again, now as a group of the new addresses alone.
        self.claude.article = self.claude.good
        self.groups = [("politica", self.links("qa", 2, 3)), ("politica", self.links("qb", 0))]
        third = self.run_once()
        self.assertTrue(third["changed"])
        self.assertEqual(sorted(self.load(third)[1]), ["qa", "qb"])
        self.assertEqual(self.about(third)["qa"], (self.links("qa", 0, 1, 2, 3), []))

    def test_the_only_story_cannot_be_written_and_there_is_no_edition(self):
        self.tell("qa", 0)
        self.failing("qa")
        for kind in edition.KINDS:
            with self.assertRaises(pipeline.NoArticles):
                self.run_once(kind)
            self.assertNothingSaved()
        self.claude.article = self.claude.good
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa"])

    def test_the_only_story_cannot_be_written_and_there_is_an_edition(self):
        self.tell("qa", 0)
        first = self.run_once()
        state, meta = self.store.state_get(), self.store.meta(first["edition"])
        self.tell("qb", 0, 1)
        self.failing("qb")
        for count, kind in enumerate(("extra", "morning"), 1):  # tried again at the next run
            self.assertUnchanged(self.run_once(kind), first, ["nothing_written"])
            self.assertEqual(self.runs()[0], 1 + count)
            self.assertEqual(self.store.state_get(),
                             dict(state, tries=dict.fromkeys(self.links("qb", 0, 1), count)))
            self.assertEqual(self.store.meta(first["edition"]), meta)
        self.assertEqual(self.folder("editions"), [first["edition"]])
        self.claude.article = self.claude.good
        second = self.run_once()
        self.assertEqual((second["changed"], second["warnings"]), (True, []))
        self.assertEqual(sorted(self.load(second)[1]), ["qa", "qb"])

    def test_an_update_that_fails_alone_never_becomes_a_second_article(self):
        self.tell("qa", 0, 1)
        first = self.run_once()
        state = self.store.state_get()
        self.tell("qa", 2, 3)
        self.failing("qa")
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.store.state_get(),  # the count is of what it brought
                         dict(state, tries=dict.fromkeys(self.links("qa", 2, 3), 1)))
        self.assertEqual(self.about(first), {"qa": (self.links("qa", 0, 1),
                                                    self.links("qa", 2, 3))})
        # A new address comes back by itself, without any the article is made from.
        self.claude.article = self.claude.good
        self.groups = [("politica", self.links("qa", 2))]
        second = self.run_once()
        self.assertEqual(self.about(second), {"qa": (self.links("qa", 0, 1, 2, 3), [])})

    def refuse(self, *stories):
        """Writing runs whose answer is refused for these stories: they come out in a source's
        own words."""
        self.claude.article = lambda story, run: (fail("bad_json") if story in stories
                                                  else ok(article(story)))

    def test_a_sources_own_words_do_not_replace_a_written_article(self):
        self.tell("qa", 0)
        first = self.run_once()
        before = self.load(first)[1]["qa"]
        self.assertTrue(before["written"])
        self.tell("qa", 1)
        self.refuse("qa")
        asked = len(self.world.asked)
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])  # alone
        self.assertEqual([url for url in self.world.addresses(asked) if "/foto/" in url], [])
        self.tell("qb", 0)
        second = self.run_once()  # beside one that is written
        self.assertEqual((second["changed"], second["left_out"]), (True, 1))
        self.assertEqual(self.load(second)[1]["qa"], dict(before, new=False))
        self.assertEqual(self.about(second)["qa"], (self.links("qa", 0), self.links("qa", 1)))
        self.claude.article = self.claude.good
        third = self.run_once()  # the same items
        after = self.load(third)[1]["qa"]
        self.assertEqual((after["new"], after["written"]), (True, True))
        self.assertEqual(self.about(third)["qa"], (self.links("qa", 0, 1), []))

    def test_a_sources_own_words_replace_a_sources_own_words(self):
        self.tell("qa", 0)
        self.refuse("qa")
        first = self.run_once()  # a new story goes in all the same
        before = self.load(first)[1]["qa"]
        self.assertFalse(before["written"])
        self.tell("qa", 1)
        second = self.run_once()
        after = self.load(second)[1]["qa"]
        self.assertEqual((after["new"], after["written"], len(after["sources"])),
                         (True, False, 2))
        self.assertEqual((second["left_out"], second["warnings"]), (0, []))
        self.claude.article = self.claude.good
        self.tell("qa", 2, 3)
        self.assertTrue(self.load(self.run_once())[1]["qa"]["written"])

    def test_a_sources_own_words_do_not_replace_two_articles_if_one_was_written(self):
        self.tell("qa", 0, 1)
        self.tell("qb", 0)
        self.refuse("qa")
        first = self.run_once()
        self.groups = [("politica", self.links("qa", 0, 1) + self.links("qb", 0)
                        + self.tell("qa", 2, 3))]
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual({name: found["written"] for name, found in self.load(first)[1].items()},
                         {"qa": False, "qb": True})

    def test_nor_a_written_article_with_the_same_id_when_its_meta_is_gone(self):
        self.tell("qa", 0)
        first = self.run_once()
        before = self.load(first)[1]["qa"]
        self.cut(first, "meta.json")
        shutil.rmtree(os.path.join(self.data, "cache", "articles"))
        os.mkdir(os.path.join(self.data, "cache", "articles"))
        self.tell("qb", 0)
        self.refuse("qa")
        self.assertEqual(self.load(self.run_once())[1]["qa"], dict(before, new=False))

    def test_a_sources_own_words_go_in_when_the_written_article_is_of_a_theme_taken_away(self):
        self.tell("qa", 0, theme="estero")
        first = self.run_once()
        self.assertTrue(self.load(first)[1]["qa"]["written"])
        shutil.rmtree(os.path.join(self.data, "cache", "articles"))
        os.mkdir(os.path.join(self.data, "cache", "articles"))
        self.themes = [theme for theme in self.THEMES if theme["id"] != "estero"]
        self.theme["qa"] = "cultura"  # the same source, and so the same id
        self.tell("qb", 0)
        self.refuse("qa")
        second = self.run_once()
        self.assertEqual(second["left_out"], 0)
        found = {a["id"]: (a["theme"], a["written"]) for a in self.load(second)[0]["articles"]}
        self.assertEqual(found[self.load(first)[1]["qa"]["id"]], ("cultura", False))

    def test_a_story_that_fails_is_not_counted_as_seen(self):
        self.tell("qa", 0)
        self.tell("qb", 0, 1)
        self.failing("qb")
        first = self.run_once()
        self.assertEqual((first["changed"], first["left_out"]), (True, 1))
        state = self.store.state_get()
        self.assertEqual(state["last_urls"], self.links("qa", 0))
        self.assertEqual({name: kept["seen"] for name, kept in state["feeds"].items()},
                         {"f00": self.links("qa", 0), "f01": []})
        self.claude.article = self.claude.good
        second = self.run_once()  # with the same items
        self.assertEqual(sorted(self.load(second)[1]), ["qa", "qb"])
        self.assertUnchanged(self.run_once(), second)

    # --- what can never be written ---

    SITE = "https://www.quattro.example/"

    def site_link(self, name):
        return self.SITE + "2026/12/15/%s-la-notizia-del-giorno" % name

    def run_site(self, *names, empty=()):
        """A run over one site, whose page links to these stories in this order; the pages of
        those in `empty` are there and have no text (a video, a gallery). The choice makes a
        story of each link, one theme after the other."""
        links = [self.site_link(name) for name in names]
        self.world.web[self.SITE] = ("<html><body>%s</body></html>" % "".join(
            '<a href="%s">%s, la notizia del giorno raccontata dal sito</a>'
            % (link, name.capitalize()) for link, name in zip(links, names))).encode()
        for link, name in zip(links, names):
            self.world.web.setdefault(link, page([] if name in empty
                                                 else paragraphs("uno", name)))
        self.claude.choice = lambda: ok({"stories": [
            {"items": [item], "theme": self.THEMES[number % 5]["id"], "importance": 1}
            for number, item in enumerate(self.claude.offered[-1])]})
        out = pipeline.make(self.config, self.store, self.prompts, {
            "themes": self.THEMES, "sources": [
                {"id": "quattro", "name": "Sito Quattro", "kind": "site", "url": self.SITE,
                 "lang": "it", "theme": None, "own": False, "on": True}]}, "morning", self.now,
            self.world.get, self.claude, self.report, clock=lambda: 1000.0,
            sleep=self.world.sleep)
        self.now += 3600
        return out

    def seen(self):
        return self.store.state_get()["feeds"]["quattro"]["seen"]

    def tries(self):
        return self.store.state_get().get("tries")

    def test_the_link_of_a_site_whose_story_fails_is_given_again(self):
        # A site gives each link once: counted as seen, nothing would ever try it again.
        self.failing("teta")
        self.assertEqual(self.run_site("eta", "teta")["left_out"], 1)
        self.assertEqual(self.seen(), [self.site_link("eta")])
        self.assertEqual(self.tries(), {self.site_link("teta"): 1})
        self.claude.article = self.claude.good
        out = self.run_site("eta", "teta")
        self.assertEqual(self.claude.offered[-1], [item_id(self.site_link("teta"))])
        self.assertEqual(sorted(self.load(out)[1]), ["eta", "teta"])
        self.assertEqual(self.tries(), {})

    def test_a_page_without_text_is_seen_at_once(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        self.world.web[self.link(0, "qb")] = page([])
        self.summary = ""
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        for _ in range(4):
            self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs(), (2, ["qa"]))
        # Nor is it a story to write when something else comes.
        self.tell("qc", 0)
        self.assertEqual(self.run_once()["left_out"], 0)
        self.assertEqual(self.runs(), (3, ["qa", "qc"]))

    def test_a_page_without_text_beside_a_story_that_is_written(self):
        self.tell("qa", 0)
        self.tell("qb", 0)
        self.world.web[self.link(0, "qb")] = page([])
        self.summary = ""
        first = self.run_once()
        self.assertEqual((first["changed"], first["left_out"]), (True, 1))
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 1)

    def video_and_article(self):
        """One source gives a video a minute ago and an article two hours ago, about the same
        story; the page of the video has no text."""
        self.summary = ""
        self.tell("qv", 0, minutes=1)
        self.tell("qb", 0, minutes=120)
        self.world.web[self.link(0, "qv")] = page([])
        return ("politica", self.links("qv", 0) + self.links("qb", 0))

    def test_an_article_under_a_video_of_the_same_source_is_read_at_the_next_run(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.groups = [("politica", self.links("qa", 0)), self.video_and_article()]
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.tries(), {self.link(0, "qv"): 3, self.link(0, "qb"): 1})
        self.assertNotIn(self.link(0, "qb"), self.world.addresses())
        second = self.run_once()
        self.assertTrue(second["changed"])
        articles = self.load(second)[1]
        self.assertEqual(sorted(articles), ["qa", "qb"])
        self.assertEqual(articles["qb"]["time"], NOW - 120 * 60)
        self.assertEqual(self.about(second)["qb"],  # the video is covered by it all the same
                         (sorted(self.links("qv", 0) + self.links("qb", 0)), []))
        self.assertEqual(self.tries(), {})
        self.assertUnchanged(self.run_once(), second)

    def test_an_article_under_a_video_beside_a_story_that_is_written(self):
        self.tell("qa", 0)
        self.groups = [("politica", self.links("qa", 0)), self.video_and_article()]
        first = self.run_once()
        self.assertEqual((first["left_out"], sorted(self.load(first)[1])), (1, ["qa"]))
        second = self.run_once()
        self.assertEqual((second["left_out"], sorted(self.load(second)[1])), (0, ["qa", "qb"]))

    def test_two_pages_without_text_of_the_same_source_are_opened_once_each(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.groups = [("politica", self.links("qa", 0)), self.video_and_article()]
        self.world.web[self.link(0, "qb")] = page([])
        for _ in range(2):
            self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.tries(), {self.link(0, "qv"): 3, self.link(0, "qb"): 3})
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs(), (3, ["qa"]))

    def test_the_empty_pages_of_a_site_do_not_keep_a_good_one_out(self):
        first = self.run_site("eta")
        empty = ["q" + a + b for a in "abcdef" for b in "abcde"]
        self.assertEqual(len(empty), self.config["max_per_source"])
        names = [*empty, "teta", "eta"]
        self.assertUnchanged(self.run_site(*names, empty=empty), first, ["nothing_written"])
        self.assertEqual(sorted(self.seen()), sorted(map(self.site_link, ["eta", *empty])))
        second = self.run_site(*names, empty=empty)
        self.assertEqual(self.claude.offered[-1], [item_id(self.site_link("teta"))])
        self.assertEqual(sorted(self.load(second)[1]), ["eta", "teta"])
        self.assertEqual(self.tries(), {})

    def test_a_site_read_for_the_first_time_does_not_give_its_old_links(self):
        # It gives the first five; the rest of the page can be weeks old, and is not news
        # because one of the five could not be written.
        self.tell("qa", 0)
        self.run_once()
        names = ["q" + a + b for a in "ab" for b in "abcde"]
        self.failing(*names[1:])
        self.assertEqual(self.run_site(*names, empty=names[:1])["warnings"], ["nothing_written"])
        self.run_site(*names)
        self.assertEqual(self.claude.offered[-1],
                         [item_id(self.site_link(name)) for name in names[1:5]])

    def test_a_page_that_does_not_download_is_tried_three_times(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        self.summary = ""
        self.world.web[self.link(0, "qb")] = FetchError("timeout")
        for count in (1, 2, 3):
            asked = len(self.world.asked)
            self.assertUnchanged(self.run_once(), first, ["nothing_written"])
            self.assertIn(self.link(0, "qb"), self.world.addresses(asked))
            self.assertEqual((self.runs()[0], self.tries()),
                             (1 + count, {self.link(0, "qb"): count}))
            self.assertEqual(self.link(0, "qb") in self.store.state_get()["last_urls"],
                             count == 3)
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 4)

    def test_a_page_that_comes_back_at_the_second_run(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        self.summary = ""
        there = self.world.web[self.link(0, "qb")]
        self.world.web[self.link(0, "qb")] = FetchError("timeout")
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.world.web[self.link(0, "qb")] = there
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa", "qb"])
        self.assertEqual(self.tries(), {})

    def test_an_article_refused_three_times_is_given_up_until_another_source_comes(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0, 1)
        self.failing("qb")
        for _ in range(3):
            self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertUnchanged(self.run_once(), first)
        wrote = self.runs()[1].count("qb")
        self.assertEqual(self.runs()[0], 4)
        # Offered again with something else, or in other groups, it costs nothing more.
        self.tell("qc", 0)
        second = self.run_once()
        self.assertEqual((second["left_out"], sorted(self.load(second)[1])), (0, ["qa", "qc"]))
        self.tell("qd", 0)
        self.groups = [("politica", [url]) for url in self.links("qb", 0, 1)]
        self.assertUnchanged(self.run_once(), second)
        self.assertEqual(self.runs()[1].count("qb"), wrote)
        self.claude.article = self.claude.good
        self.groups = None
        self.tell("qb", 2)
        self.assertEqual(self.about(self.run_once())["qb"], (self.links("qb", 0, 1, 2), []))
        self.assertEqual(self.tries(), {})

    def test_an_update_given_up_waits_and_comes_back_with_another_source(self):
        self.tell("qa", 0)
        first = self.run_once()
        before = self.load(first)[1]["qa"]
        self.tell("qa", 1)
        self.refuse("qa")  # in a source's own words, against a written article
        for _ in range(3):
            self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs()[0], 4)
        self.assertEqual(self.about(first), {"qa": (self.links("qa", 0), self.links("qa", 1))})
        wrote = len(self.runs()[1])
        self.tell("qb", 0)
        second = self.run_once()  # offered again: neither written nor a second article
        self.assertEqual(self.runs()[1][wrote:], ["qb"])
        self.assertEqual(self.load(second)[1]["qa"], dict(before, new=False))
        self.assertEqual(self.about(second)["qa"][1], self.links("qa", 1))
        self.claude.article = self.claude.good
        self.tell("qa", 2)
        third = self.run_once()
        self.assertEqual(self.about(third)["qa"], (self.links("qa", 0, 1, 2), []))

    def test_the_counts_are_those_of_what_the_sources_still_give(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        self.tell("qc", 0)
        self.failing("qb", "qc")
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.tries(), {self.link(0, "qb"): 1, self.link(0, "qc"): 1})
        del self.items[self.link(0, "qb")]
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.tries(), {self.link(0, "qc"): 2})
        del self.items[self.link(0, "qc")]
        self.tell("qd", 0)
        self.assertTrue(self.run_once()["changed"])
        self.assertEqual(self.tries(), {})

    def test_the_counts_are_cleaned_when_there_is_nothing_to_write_too(self):
        self.tell("qa", 0, 1, 2, 3)
        first = self.run_once()
        self.tell("qb", 0)
        self.failing("qb")
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        self.assertEqual(self.tries(), {self.link(0, "qb"): 1})
        del self.items[self.link(0, "qb")]
        self.tell("qa", 4)  # too few for another article: it waits
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.tries(), {})

    def test_giving_up_changes_nothing_else_of_what_was_seen(self):
        self.tell("qa", 0, 1)
        first = self.run_once()
        before = self.store.state_get()
        del self.items[self.link(1, "qa")]
        self.tell("qb", 0)
        self.tell("qc", 2)
        self.world.web[self.link(0, "qb")] = page([])
        self.summary = ""
        self.failing("qc")
        self.assertUnchanged(self.run_once(), first, ["nothing_written"])
        state = self.store.state_get()
        self.assertEqual(state["last_urls"], [self.link(0, "qa"), self.link(0, "qb")])
        self.assertEqual(state["feeds"], {**before["feeds"], "f00": {
            "seen": [self.link(0, "qa"), self.link(0, "qb")]}})

    def test_counts_of_the_wrong_shape_are_from_zero(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        url = self.link(0, "qb")
        self.failing("qb")
        for odd in (None, [], "x", 3, [url], {url: None}, {url: "3"}, {url: True}, {url: 3.0},
                    {url: -1}, {url: 0}, {url: 10 ** 30}, {url: [3]}, {url: {"n": 3}}):
            with self.subTest(odd):
                self.store.state_update(lambda state: state.update(tries=odd))
                self.assertUnchanged(self.run_once(), first, ["nothing_written"])
                self.assertEqual(self.tries(), {url: 1})

    def test_odd_states_when_something_is_given_up(self):
        for odd in (None, [3], "x", {"f00": 3}, {"f00": {"seen": "x"}}):
            with self.subTest(odd):
                self.tell("qa", 0)
                first = self.run_once()
                self.tell("qb", 0)
                self.world.web[self.link(0, "qb")] = page([])
                self.summary = ""
                self.store.state_update(lambda state: state.update(feeds=odd, last_urls=odd))
                self.assertUnchanged(self.run_once(), first, ["nothing_written"])
                self.assertEqual(self.store.state_get()["last_urls"], self.links("qb", 0))
                self.from_scratch()
                self.store.state_put({})
                self.items.clear()

    # --- limits and themes ---

    def test_a_story_too_old_for_a_full_theme_is_not_written(self):
        self.config["theme_articles"] = 2
        self.tell("qa", 0, minutes=10)
        self.tell("qb", 0, minutes=20)
        first = self.run_once()
        self.tell("qc", 0, minutes=30)
        asked = len(self.world.asked)
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.runs(), (2, self.runs()[1][:2]))
        self.assertEqual([url for url in self.world.addresses(asked) if "/feed" not in url], [])
        self.assertUnchanged(self.run_once(), first)  # seen: no more choices for it
        self.assertEqual(self.runs()[0], 2)
        # In a theme with room it is written, and so is one as recent as the oldest there.
        self.theme["qc"] = "estero"
        self.tell("qd", 0, minutes=20)
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa", "qc", "qd"])

    def test_an_update_too_old_for_a_full_theme_waits(self):
        self.config["theme_articles"] = 2
        self.tell("qa", 0, 1, minutes=10)
        self.tell("qb", 0, minutes=20)
        self.tell("zc", 0, theme="estero", minutes=90)
        first = self.run_once()
        self.tell("zc", 1, minutes=80)  # grouped with politica now, where it has no room
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.about(first)["zc"], (self.links("zc", 0), self.links("zc", 1)))
        self.assertEqual(len(self.runs()[1]), 3)
        # The place of the article it replaces is its own: there is room where that one is.
        self.tell("qb", 1, 2, minutes=20)
        self.theme["zc"] = "estero"
        second = self.run_once()
        self.assertEqual({name for name, found in self.load(second)[1].items() if found["new"]},
                         {"qb", "zc"})

    def test_an_update_is_not_too_old_for_the_place_of_its_own_article(self):
        self.config["theme_articles"] = 1
        self.tell("qa", 0, minutes=10)
        self.tell("qa", 1, minutes=40)
        before = self.load(self.run_once())[1]["qa"]
        self.tell("qa", 2, 3, minutes=50)
        self.groups = [("politica", self.links("qa", 1, 2, 3))]  # without the most recent
        after = self.load(self.run_once())[1]["qa"]
        self.assertTrue(after["new"])
        self.assertEqual(after["time"], before["time"])  # never an older one in its place

    def test_an_update_under_a_full_theme_is_as_recent_as_its_article(self):
        self.config["theme_articles"] = 1
        self.tell("qa", 0, theme="estero", minutes=10)
        self.tell("qa", 1, theme="estero", minutes=40)
        self.tell("qb", 0, theme="politica", minutes=20)
        self.run_once()
        self.tell("qa", 2, 3, minutes=50)
        self.groups = [("politica", self.links("qa", 1, 2, 3))]
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa"])

    def test_an_update_older_than_its_article_and_a_newer_story_in_the_same_run(self):
        self.config["theme_articles"] = 2
        self.tell("qa", 0, minutes=10)
        self.tell("qa", 1, minutes=40)
        self.tell("qb", 0, minutes=20)
        self.run_once()
        self.tell("qa", 2, 3, minutes=50)
        self.tell("qc", 0, minutes=5)
        self.groups = [("politica", self.links("qa", 1, 2, 3)), ("politica", self.links("qc", 0))]
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa", "qc"])

    def test_nothing_is_saved_when_no_story_written_stays_in_the_edition(self):
        self.tell("qa", 0, minutes=10)
        self.tell("qb", 0, 1, minutes=20)
        self.tell("qd", 0, minutes=15)
        with mock.patch.object(edition, "MAX_ARTICLES", 2):
            first = self.run_once()
            self.assertEqual(sorted(self.load(first)[1]), ["qa", "qd"])
            self.assertEqual(first["left_out"], 1)
            self.tell("qc", 0, theme="estero", minutes=30)
            self.assertUnchanged(self.run_once(), first)
            self.assertEqual(self.folder("editions"), [first["edition"]])
            self.assertIn("qc", self.runs()[1])
            self.assertUnchanged(self.run_once(), first)
            self.assertEqual(self.runs()[0], 2)
            # One that fails beside them is not counted as seen here either.
            self.tell("qe", 0, theme="estero", minutes=40)
            self.failing("qe")
            for choices in (3, 4):
                self.assertUnchanged(self.run_once(), first)
                self.assertEqual(self.runs()[0], choices)
            self.assertNotIn(self.link(0, "qe"), self.store.state_get()["last_urls"])

    def test_a_theme_taken_away_and_its_story_under_another(self):
        self.tell("qa", 0)
        self.tell("zb", 0, theme="estero")
        self.tell("zc", 0, theme="estero")
        self.run_once()
        self.themes = [theme for theme in self.THEMES if theme["id"] != "estero"]
        self.theme["zb"] = "cultura"
        self.tell("qd", 0)
        self.groups = [("politica", self.links("qa", 0)), ("politica", self.links("qd", 0)),
                       ("cultura", self.links("zb", 0))]
        second = self.run_once()
        made, articles = self.load(second)
        self.assertEqual([theme["id"] for theme in made["themes"]], ["politica", "cultura"])
        self.assertEqual({name: found["new"] for name, found in articles.items()},
                         {"qa": False, "qd": True, "zb": True})

    def test_what_waits_is_kept_beside_the_articles_of_a_theme_taken_away(self):
        self.tell("qa", 0, 1, 2)
        self.tell("zb", 0, theme="estero")
        first = self.run_once()
        self.themes = [theme for theme in self.THEMES if theme["id"] != "estero"]
        self.tell("qc", 1)  # something the choice leaves out
        self.groups = [("politica", self.links("qa", 0) + self.links("zb", 0))]
        self.assertUnchanged(self.run_once(), first)
        told = self.store.meta(first["edition"])["articles"]
        ids = {name: found["id"] for name, found in self.load(first)[1].items()}
        self.assertEqual(told[ids["zb"]]["urls"], self.links("zb", 0))  # still there
        self.assertEqual(told[ids["qa"]]["waiting"], self.links("zb", 0))
        # Now it is a source of qa's that waits: alone, it is not a story.
        self.tell("qd", 1)
        self.groups = [("politica", self.links("zb", 0)), ("politica", self.links("qd", 1))]
        self.assertEqual(sorted(self.load(self.run_once())[1]), ["qa", "qd"])

    # --- what is read back from the disk ---

    def path(self, out, name):
        return os.path.join(self.data, "editions", out["edition"], name)

    def cut(self, out, name):
        """Leave half of a file of an edition."""
        with open(self.path(out, name), "rb") as f:
            data = f.read()
        with open(self.path(out, name), "wb") as f:
            f.write(data[:len(data) // 2])

    def test_an_edition_cut_short_is_started_again(self):
        self.tell("qa", 0)
        self.tell("qb", 0)
        first = self.run_once()
        self.cut(first, "edition.json")
        self.groups = [("politica", self.links("qb", 0))]
        second = self.run_once()  # the same items, but not those of an edition there is
        self.assertEqual((second["changed"], second["warnings"]), (True, ["previous_unreadable"]))
        self.assertEqual(sorted(self.load(second)[1]), ["qb"])
        self.assertEqual(self.run_once()["warnings"], [])

    def test_an_edition_cut_short_with_a_good_one_before_it(self):
        self.tell("qa", 0)
        first = self.run_once()
        self.tell("qb", 0)
        self.cut(self.run_once(), "edition.json")
        third = self.run_once()
        self.assertEqual((third["changed"], third["warnings"]), (True, ["previous_unreadable"]))
        self.assertEqual({name: found["new"] for name, found in self.load(third)[1].items()},
                         {"qa": False, "qb": True})
        self.assertEqual(self.folder("editions"), [first["edition"], third["edition"]])
        self.assertUnchanged(self.run_once(), third)

    def test_an_edition_that_goes_while_the_run_is_on(self):
        self.tell("qa", 0)
        self.run_once()
        self.tell("qb", 0)
        with mock.patch.object(self.store, "load", return_value=None):
            out = self.run_once()
        self.assertEqual(out["warnings"], ["previous_unreadable"])
        self.assertEqual(sorted(self.load(out)[1]), ["qa", "qb"])

    def test_a_meta_that_cannot_be_read(self):
        self.tell("qa", 0)
        self.tell("qb", 0)
        first = self.run_once()
        self.cut(first, "meta.json")
        self.tell("qc", 0)
        second = self.run_once()
        self.assertEqual(second["warnings"], ["previous_meta_unreadable"])
        self.assertEqual(sorted(a["title"] for a in self.load(second)[0]["articles"]),
                         [article(name)["title"] for name in ("qa", "qb", "qc")])
        self.assertEqual(len(self.runs()[1]), 3)  # the cache had the others

    def test_the_photo_of_a_kept_article_is_gone(self):
        self.tell("qa", 0)
        self.tell("qb", 0)
        first = self.run_once()
        before = self.load(first)[1]
        os.unlink(self.path(first, before["qa"]["photo"]["file"]))
        self.tell("qc", 0)
        second = self.run_once()
        self.assertEqual((second["changed"], second["warnings"]), (True, []))
        after = self.load(second)[1]
        self.assertEqual(sorted(after), ["qa", "qb", "qc"])
        self.assertNotIn("photo", after["qa"])
        self.assertEqual(after["qb"]["photo"], before["qb"]["photo"])

    def test_an_hour_before_the_title_of_a_kept_article(self):
        self.tell("qa", 0)
        first = self.run_once()
        made, before = self.load(first)
        bare = before["qa"]["title"]
        made["articles"][0]["title"] = "20:13" + bare
        with open(self.path(first, "edition.json"), "wb") as f:
            f.write(edition.dumps(made))
        # No edition is made only to take it off.
        self.assertUnchanged(self.run_once(), first)
        self.assertEqual(self.load(first)[0]["articles"][0]["title"], "20:13" + bare)
        self.tell("qb", 0)
        after = self.load(self.run_once())[1]
        self.assertEqual(sorted(after), ["qa", "qb"])
        self.assertEqual(after["qa"], dict(before["qa"], new=False, title=bare))

    def test_the_first_run_on_an_edition_of_the_older_kind(self):
        # As the server has them: four editions, each from scratch, a list of addresses for
        # each article in the meta, two secondaries and six briefs on the front page.
        self.config["keep_editions"] = 9
        for number in range(10):
            self.tell("q" + "abcdefghij"[number], 0, 1, 2,
                      theme=self.THEMES[number % 5]["id"], minutes=20 + number)
        folders = []
        for _ in range(4):
            with mock.patch.object(self.store, "latest_id", return_value=None):
                folders.append(self.run_once())
        last = folders[-1]
        made, before = self.load(last)
        front = made["front"]
        front["briefs"] = (front["secondary"][2:] + front["briefs"])[:6]
        front["secondary"] = front["secondary"][:2]
        self.assertEqual(edition.validate(made), (made, None))
        with open(self.path(last, "edition.json"), "wb") as f:
            f.write(edition.dumps(made))
        told = self.store.meta(last["edition"])["articles"]
        with open(self.path(last, "meta.json"), "w", encoding="utf-8") as f:
            json.dump({"articles": {i: entry["urls"] for i, entry in told.items()}}, f)

        self.config["keep_editions"] = 2
        self.tell("qa", 3, 4)
        self.tell("qb", 3)
        self.tell("zz", 0)
        out = self.run_once()
        self.assertEqual((out["changed"], out["left_out"], out["warnings"]), (True, 0, []))
        made, after = self.load(out)
        self.assertEqual({name for name, found in after.items() if found["new"]}, {"qa", "zz"})
        self.assertEqual((len(after), len(made["front"]["secondary"])), (11, 6))
        self.assertEqual(self.about(out)["qb"], (self.links("qb", 0, 1, 2), self.links("qb", 3)))
        self.assertEqual(after["qc"], dict(before["qc"], new=False))
        self.assertEqual(self.folder("editions"), [last["edition"], out["edition"]])

    def test_what_cannot_be_written_after_a_run_that_saves_nothing_is_a_warning(self):
        self.tell("qa", 0, 1, 2)
        first = self.run_once()
        self.tell("qa", 3)
        with mock.patch.object(self.store, "state_update", side_effect=OSError("segreto")), \
                mock.patch.object(self.store, "save_meta", side_effect=PermissionError("segreto")):
            out = self.run_once()
        self.assertUnchanged(out, first, ["meta_not_saved:PermissionError",
                                          "state_not_saved:OSError"])


class ClaudeMissingTest(Case):
    def test_claude_limit_at_the_choice(self):
        self.claude.choice = lambda: fail("claude_limit", "usage limit reached")
        with self.assertRaises(choose.ClaudeUnavailable) as raised:
            self.make()
        self.assertEqual((raised.exception.code, raised.exception.detail),
                         ("claude_limit", "usage limit reached"))
        self.assertNothingSaved()
        self.assertEqual((len(self.claude.offered), self.claude.wrote), (1, []))
        self.assertEqual(self.world.addresses(), [FEED % name for name in OUTLETS])  # no page

    def test_a_choice_that_cannot_be_used(self):
        self.claude.choice = lambda: ok({"stories": []})
        with self.assertRaises(choose.BadSelection):
            self.make()
        self.assertEqual(len(self.claude.offered), 2)
        self.assertNothingSaved()

    def test_claude_limit_at_the_fourth_writing(self):
        self.config["writers"] = 1
        self.claude.article = lambda story, run: (fail("claude_limit") if run == 4
                                                  else ok(article(story)))
        with self.assertRaises(choose.ClaudeUnavailable) as raised:
            self.make()
        self.assertEqual(raised.exception.code, "claude_limit")
        self.assertNothingSaved()
        # No run was started after the one that failed, and the three before it are kept.
        self.assertEqual(len(self.claude.wrote), 4)
        self.assertEqual(self.folder("cache", "articles"),
                         sorted(key(story) + ".json" for story in self.claude.wrote[:3]))

        # The next attempt writes only the three that are missing.
        self.claude.article = self.claude.good
        out = self.make()
        self.assertEqual(sorted(self.claude.wrote[:3] + self.claude.wrote[4:]), sorted(STORIES))
        self.assertEqual((out["left_out"], len(self.load(out)[0]["articles"])), (0, 6))

    def slow(self, *stories):
        """Writing runs that do not end in time for these stories, and work for the rest."""
        self.config["writers"] = 1
        self.claude.article = lambda story, run: (fail("timeout") if story in stories
                                                  else ok(article(story)))

    def test_one_writing_that_times_out_costs_that_story_not_the_edition(self):
        self.slow("gamma")
        out = self.make()
        self.assertEqual((out["changed"], out["left_out"]), (True, 0))
        articles = self.load(out)[1]
        self.assertEqual(sorted(articles), sorted(STORIES))
        # gamma in its Italian source's own words, after one run and no second attempt
        self.assertEqual((articles["gamma"]["written"], articles["gamma"]["paragraphs"]),
                         (False, paragraphs("uno", "gamma")))
        self.assertEqual(self.claude.wrote.count("gamma"), 1)
        self.assertEqual([found["written"] for story, found in sorted(articles.items())
                          if story != "gamma"], [True] * 5)
        # what stands in for it is not kept: an edition from scratch tries to write it
        self.assertNotIn(key("gamma") + ".json", self.folder("cache", "articles"))
        self.claude.article = self.claude.good
        self.from_scratch()
        self.make()
        self.assertEqual(self.claude.wrote[6:], ["gamma"])

    def test_a_story_with_no_italian_source_that_times_out_is_left_out(self):
        self.slow("epsilon")
        out = self.make()
        self.assertEqual(out["left_out"], 1)
        self.assertEqual(sorted(self.load(out)[1]), ["alfa", "beta", "delta", "gamma", "zeta"])

    def test_two_stories_that_time_out_are_still_an_edition(self):
        self.slow("gamma", "epsilon")
        out = self.make()
        self.assertEqual(out["left_out"], 1)
        articles = self.load(out)[1]
        self.assertEqual(sorted(articles), ["alfa", "beta", "delta", "gamma", "zeta"])
        self.assertFalse(articles["gamma"]["written"])
        self.assertEqual(len(self.claude.wrote), 6)

    def test_the_third_story_that_times_out_stops_the_edition(self):
        self.assertEqual(pipeline.MAX_TIMEOUTS, 3)
        self.slow("beta", "delta", "epsilon", "zeta")
        with self.assertRaises(choose.ClaudeUnavailable) as raised:
            self.make()
        self.assertEqual((raised.exception.code, raised.exception.detail), ("timeout", None))
        self.assertNothingSaved()
        # It stopped at the third: nothing was started after it, and what was written
        # before is kept for the next attempt.
        slow = [story for story in self.claude.wrote if story in ("beta", "delta", "epsilon",
                                                                  "zeta")]
        self.assertEqual(len(slow), 3)
        self.assertEqual(self.claude.wrote[-1], slow[-1])
        self.assertEqual(self.folder("cache", "articles"),
                         sorted(key(story) + ".json" for story in self.claude.wrote
                                if story not in slow))

    def test_a_timeout_at_the_choice_stops_the_edition_at_once(self):
        self.claude.choice = lambda: fail("timeout")
        with self.assertRaises(choose.ClaudeUnavailable) as raised:
            self.make()
        self.assertEqual(raised.exception.code, "timeout")
        self.assertEqual((len(self.claude.offered), self.claude.wrote), (1, []))
        self.assertNothingSaved()

    def test_the_other_codes_still_stop_it_at_the_first(self):
        for code in ("claude_limit", "claude_auth", "no_token", "cannot_start", "claude_failed"):
            self.claude = Claude()
            self.config["writers"] = 1
            self.claude.article = lambda story, run, code=code: fail(code)
            with self.assertRaises(choose.ClaudeUnavailable) as raised:
                self.make()
            self.assertEqual(raised.exception.code, code)
            self.assertEqual(len(self.claude.wrote), 1, code)
            self.assertNothingSaved()

    def test_writers_in_flight_are_waited_for_and_what_they_wrote_is_kept(self):
        # Three at a time. The third run is told of the limit while the other two are still
        # working; these go on only once the pipeline has stopped: one then answers with an
        # article, the other with something that would be worth a second attempt.
        stops, flying, each = [], threading.Semaphore(0), pipeline._each

        def spied(work, entries, threads, report):
            def seen(entry, stop):
                stops.append(stop)
                return work(entry, stop)
            return each(seen, entries, threads, report)

        def answer(story, run):
            if run == 3:
                self.assertTrue(flying.acquire(timeout=10) and flying.acquire(timeout=10))
                return fail("claude_limit")
            if run > 3:
                return ok(article(story))
            flying.release()
            self.assertTrue(stops[-1].wait(10))
            return ok(article(story)) if run == 1 else fail("bad_json")

        self.claude.article = answer
        with mock.patch.object(pipeline, "_each", spied):
            with self.assertRaises(choose.ClaudeUnavailable):
                self.make()
        self.assertEqual(len(self.claude.wrote), 3)  # no new story, and no second attempt
        self.assertEqual(self.folder("cache", "articles"), [key(self.claude.wrote[0]) + ".json"])
        self.assertNothingSaved()

    def test_an_error_while_writing_goes_through(self):
        def answer(story, run):
            if story == "delta":
                raise OSError("no space left")
            return ok(article(story))

        self.claude.article = answer
        with self.assertRaises(OSError):
            self.make()
        self.assertNothingSaved()

    def test_an_error_nobody_expected_while_reading_the_pages(self):
        self.world.web[PAGE % ("uno", "gamma")] = RuntimeError("boom")
        with self.assertRaises(RuntimeError):
            self.make()
        self.assertEqual(self.claude.wrote, [])
        self.assertNothingSaved()

    def test_the_feeds_state_waits_for_an_edition(self):
        # A site without a feed gives only the links it has not given before: were they
        # remembered before the edition is saved, the attempt after a failure would not
        # find them.
        link = "https://www.quattro.example/2026/12/15/eta-la-notizia-del-giorno"
        data = copy.deepcopy(DATA)
        data["sources"].append({"id": "quattro", "name": "Sito Quattro", "kind": "site",
                                "url": "https://www.quattro.example/", "lang": "it",
                                "theme": None, "own": False, "on": True})
        self.world.web["https://www.quattro.example/"] = (
            '<html><body><a href="%s">Eta, la notizia del giorno raccontata dal sito</a>'
            "</body></html>" % link).encode("utf-8")

        self.claude.choice = lambda: fail("claude_limit")
        with self.assertRaises(choose.ClaudeUnavailable):
            self.make(data=data)
        self.assertNothingSaved()
        self.claude.choice = Claude().choice
        self.make(data=data)
        self.assertEqual(self.store.state_get()["feeds"]["quattro"], {"seen": [link]})
        self.assertFalse(self.make(data=data)["changed"])
        self.assertEqual([item_id(link) in offered for offered in self.claude.offered],
                         [True, True])


class ArticlesTest(Case):
    def test_refused_twice_with_an_italian_source_it_comes_out_in_the_sources_words(self):
        self.claude.article = lambda story, run: (fail("bad_json") if story == "gamma"
                                                  else ok(article(story)))
        out = self.make()
        self.assertEqual(out["left_out"], 0)
        gamma = self.load(out)[1]["gamma"]
        self.assertEqual((gamma["written"], gamma["title"], gamma["paragraphs"]),
                         (False, title("uno", "gamma"), paragraphs("uno", "gamma")))
        self.assertEqual(self.claude.wrote.count("gamma"), 2)
        # In the edition it is an article like the others. But a source's own words are not
        # kept in the cache: an edition from scratch tries again, and writes nothing else.
        self.assertFalse(self.make()["changed"])
        self.assertNotIn(key("gamma") + ".json", self.folder("cache", "articles"))
        self.claude.article = self.claude.good
        self.from_scratch()
        out = self.make()
        self.assertEqual(self.claude.wrote[7:], ["gamma"])
        self.assertTrue(self.load(out)[1]["gamma"]["written"])

    def test_refused_twice_with_english_sources_only_it_is_left_out(self):
        self.claude.article = lambda story, run: (fail("bad_json") if story == "epsilon"
                                                  else ok(article(story)))
        out = self.make()
        self.assertEqual((out["changed"], out["left_out"]), (True, 1))
        self.assertEqual(sorted(self.load(out)[1]), ["alfa", "beta", "delta", "gamma", "zeta"])

    def test_no_article_at_all_is_no_edition(self):
        self.claude.choice = lambda: ok({"stories": [chosen("epsilon")]})
        self.claude.article = lambda story, run: fail("bad_json")
        with self.assertRaises(pipeline.NoArticles):
            self.make()
        self.assertNothingSaved()

    def test_a_source_nobody_can_name_does_not_cost_the_edition(self):
        # `edition.validate` refuses a source without a name, and the store an edition it
        # refuses: the name goes from the list of an article's sources, and an article with
        # no other source is left out.
        data = copy.deepcopy(DATA)
        data["sources"][1]["name"] = LONE  # `due`: nothing is left of it once cleaned
        out = self.make(data=data)
        self.assertEqual(out["left_out"], 1)
        articles = self.load(out)[1]
        self.assertEqual(sorted(articles), ["alfa", "beta", "epsilon", "gamma", "zeta"])
        self.assertEqual([source["outlet"] for source in articles["alfa"]["sources"]],
                         ["Gazzetta Uno", "Daily Three"])
        self.assertEqual(articles["alfa"]["photo"]["credit"], "Gazzetta Uno")

    def test_an_edition_that_is_not_valid_is_not_saved(self):
        build = edition.build

        def broken(*args):
            built, meta = build(*args)
            if len(built["articles"]) > 1:  # the whole edition, not one story tried alone
                built["front"]["lead"] = "ffffffffffff"
            return built, meta

        with mock.patch.object(edition, "build", broken):
            with self.assertRaises(RuntimeError) as raised:
                self.make()
        self.assertIn("front.lead", str(raised.exception))
        self.assertNothingSaved()

    def test_an_edition_saved_is_reported_and_a_state_not_written_is_a_warning(self):
        with mock.patch.object(self.store, "state_update",
                               side_effect=OSError("disk full: /var/lib/segreto")):
            out = self.make()
        self.assertEqual((out["changed"], out["left_out"]), (True, 0))
        self.assertEqual(out["warnings"], ["state_not_saved:OSError"])
        self.assertNotIn("segreto", repr(out))
        self.assertEqual(len(self.load(out)[0]["articles"]), 6)
        self.assertEqual(self.store.state_get(), {})
        self.assertEqual(self.folder("run"), [])

    def test_a_prune_that_fails_is_a_warning(self):
        with mock.patch.object(self.store, "prune",
                               side_effect=PermissionError("/var/lib/segreto")):
            out = self.make()
        self.assertEqual(out["warnings"], ["prune_failed:PermissionError"])
        self.assertNotIn("segreto", repr(out))
        self.assertEqual(len(self.load(out)[0]["articles"]), 6)
        self.assertEqual(sorted(self.store.state_get()), ["feeds", "last_urls", "tries"])

    def test_every_warning_in_the_order_it_happened(self):
        def broken(phase, done, total):
            raise KeyError(phase)

        with mock.patch.object(self.store, "state_update", side_effect=TypeError("x")), \
                mock.patch.object(self.store, "prune", side_effect=OSError("x")):
            out = self.make(progress=broken)
        self.assertEqual(out["warnings"], ["progress:KeyError", "state_not_saved:TypeError",
                                           "prune_failed:OSError"])
        self.assertEqual(len(self.load(out)[0]["articles"]), 6)


class ManySourcesTest(Case):
    """The day's main story is on every source there is. A writing run given all of them
    would not end in time, and without its answer in time there is no edition at all: a
    story is written from eight sources at most."""

    @staticmethod
    def link(n, k):
        return "https://www.f%02d.example/notizie/omega-%d" % (n, k)

    @staticmethod
    def headline(n, k):
        return "Omega, la notizia del giorno, pezzo %d del foglio %02d" % (k, n)

    def crowd(self, langs, counts):
        """(the sources file, every address) for sources f00, f01... of these languages that
        all tell the story `omega`, source n in `counts[n]` items. An item is the newer the
        lower its number, and among those of the same number the lower its source's. The
        choice puts them all in one story, the oldest first."""
        data = {"themes": THEMES, "sources": []}
        self.world.web = {}
        links = []
        for n, (lang, count) in enumerate(zip(langs, counts)):
            host = "https://www.f%02d.example" % n
            data["sources"].append({"id": "f%02d" % n, "name": "Foglio %02d" % n,
                                    "url": host + "/feed", "kind": "feed", "lang": lang,
                                    "theme": None, "own": False, "on": True})
            entries = []
            for k in range(count):
                entries.append((self.headline(n, k), self.link(n, k), "Un riassunto.",
                                NOW - 60 * (1 + n + len(langs) * k)))
                self.world.web[self.link(n, k)] = page(paragraphs("uno", "omega"),
                                                       host + "/foto/omega-%d.jpg" % k)
                self.world.web[host + "/foto/omega-%d.jpg" % k] = JPEG
            self.world.web[host + "/feed"] = rss(entries)
            links += [entry[1] for entry in entries]
        self.claude.choice = lambda: ok({"stories": [{
            "items": [item_id(url) for url in reversed(links)], "theme": "politica",
            "importance": 1}]})
        return data, links

    def test_a_story_on_twelve_sources_is_written_from_eight(self):
        italian = (2, 5, 8, 11)
        data, links = self.crowd(["it" if n in italian else "en" for n in range(12)],
                                 [3] * 6 + [2] * 6)
        self.assertEqual(len(links), 30)
        out = self.make(data=data)
        # One item for each source, its most recent; the Italian sources first, then the
        # others, the most recent first; eight.
        used = [2, 5, 8, 11, 0, 1, 3, 4]
        pages = [url for url in self.world.addresses() if "/notizie/" in url]
        self.assertEqual(sorted(pages), sorted(self.link(n, 0) for n in used))
        self.assertEqual([step[1:3] for step in self.progress if step[0] == "texts"],
                         [(done, 8) for done in range(9)])
        self.assertEqual(self.claude.wrote, ["omega"])
        files = self.claude.files[0]
        self.assertEqual(sorted(files), ["%02d.md" % number for number in range(1, 9)])
        self.assertEqual(sorted(text.splitlines()[0] for text in files.values()),
                         sorted("Outlet: Foglio %02d" % n for n in used))

        made, articles = self.load(out)
        omega = articles["omega"]
        self.assertEqual(omega["sources"], [{"outlet": "Foglio %02d" % n,
                                             "title": self.headline(n, 0)} for n in used])
        # The article is kept under the addresses it was written from; every address of
        # the story is in the meta.
        written_from = [self.link(n, 0) for n in used]
        self.assertEqual(omega["id"],
                         edition.key(written_from, "haiku", pipeline.PROMPT_VERSION)[:12])
        self.assertEqual(self.folder("cache", "articles"),
                         [edition.key(written_from, "haiku", pipeline.PROMPT_VERSION) + ".json"])
        self.assertEqual(sorted(self.store.meta(out["edition"])["articles"][omega["id"]]["urls"]),
                         sorted(links))
        # The photo is one of a source that was used, and nothing else was asked for.
        self.assertEqual(omega["photo"]["credit"], "Foglio 02")
        asked = [url for url in self.world.addresses() if not url.endswith("/feed")]
        self.assertEqual(sorted(asked), sorted([self.link(n, 0) for n in used]
                                               + ["https://www.f02.example/foto/omega-0.jpg"]))
        self.from_scratch()
        self.make(data=data)
        self.assertEqual(self.claude.wrote, ["omega"])  # kept: written from the same eight

    def test_an_item_grouped_differently_does_not_write_the_article_again(self):
        data, links = self.crowd(["it"] * 3, [3, 2, 2])
        first = self.make(data=data)
        self.assertEqual(self.claude.wrote, ["omega"])

        def choice(left_out):
            return lambda: ok({"stories": [{
                "items": [item_id(url) for url in reversed(links) if url not in left_out],
                "theme": "politica", "importance": 1}]})

        # The next choice leaves out of the story two older items of sources it still has:
        # the article is the one written from the same three, and is not written again.
        self.claude.choice = choice([self.link(0, 2), self.link(1, 1)])
        self.from_scratch()
        second = self.make(data=data)
        self.assertEqual(self.claude.wrote, ["omega"])
        before, after = self.load(first)[1]["omega"], self.load(second)[1]["omega"]
        self.assertEqual((after["id"], after["paragraphs"]), (before["id"], before["paragraphs"]))
        told = self.store.meta(second["edition"])["articles"][after["id"]]
        self.assertEqual(sorted(told["urls"]),
                         sorted(set(links) - {self.link(0, 2), self.link(1, 1)}))
        # Without the item one of its sources was read from, it is another article.
        self.claude.choice = choice([self.link(2, 0)])
        self.from_scratch()
        third = self.make(data=data)
        self.assertEqual(self.claude.wrote, ["omega", "omega"])
        self.assertNotEqual(self.load(third)[1]["omega"]["id"], before["id"])

    def test_three_items_of_one_source_are_one_source(self):
        data, links = self.crowd(["en"], [3])
        out = self.make(data=data)
        pages = [url for url in self.world.addresses() if "/notizie/" in url]
        self.assertEqual(pages, [self.link(0, 0)])  # its most recent
        self.assertEqual(sorted(self.claude.files[0]), ["01.md"])
        omega = self.load(out)[1]["omega"]
        self.assertEqual(omega["sources"], [{"outlet": "Foglio 00",
                                             "title": self.headline(0, 0)}])
        self.assertEqual(omega["time"], NOW - 60)
        self.assertEqual(sorted(self.store.meta(out["edition"])["articles"][omega["id"]]["urls"]),
                         sorted(links))


class UsedTest(unittest.TestCase):
    @staticmethod
    def item(name, source, lang, time=NOW):
        return {"url": name, "source": source, "lang": lang, "time": time}

    def names(self, items):
        return [item["url"] for item in pipeline._used(items)]

    def test_equal_times_keep_the_storys_order(self):
        items = [self.item("a", "x", "en"), self.item("b", "y", "it"), self.item("c", "x", "en"),
                 self.item("d", "z", "it"), self.item("e", "w", "en"), self.item("f", "y", "it")]
        self.assertEqual(self.names(items), ["b", "d", "a", "e"])
        self.assertEqual(self.names(items), self.names([dict(item) for item in items]))

    def test_the_most_recent_of_a_source_and_the_most_recent_sources_first(self):
        items = [self.item("a", "x", "en", NOW - 30), self.item("b", "x", "en", NOW - 10),
                 self.item("c", "y", "en", NOW - 5), self.item("d", "z", "it", NOW - 90),
                 self.item("e", "x", "en", NOW - 20), self.item("f", "w", "it", NOW - 80)]
        self.assertEqual(self.names(items), ["f", "d", "c", "b"])

    def test_never_more_than_eight(self):
        self.assertEqual(pipeline.MAX_SOURCES, 8)
        items = [self.item("n%02d" % n, "s%02d" % n, "it" if n >= 20 else "nl", NOW - n)
                 for n in range(30)]
        self.assertEqual(self.names(items), ["n%02d" % n for n in range(20, 28)])
        self.assertEqual(self.names(items[:20]), ["n%02d" % n for n in range(8)])
        self.assertEqual(self.names(items[:3]), ["n00", "n01", "n02"])
        self.assertEqual(self.names([]), [])


class SourcesTest(Case):
    def failing(self, code):
        self.world.web[FEED % "due"] = FetchError(code)
        out = self.make()
        self.assertEqual(out["failures"], [{"source": "due", "error": code}])
        self.assertEqual((out["changed"], out["left_out"]), (True, 0))
        # `delta` was only there; the others are written from the sources that answered.
        made, articles = self.load(out)
        self.assertEqual(sorted(articles), ["alfa", "beta", "epsilon", "gamma", "zeta"])
        self.assertEqual([source["outlet"] for source in articles["beta"]["sources"]],
                         ["Gazzetta Uno"])
        self.assertNotIn("due", self.store.state_get()["feeds"])

    def test_a_source_that_answers_500(self):
        self.failing("http_500")

    def test_a_source_at_a_private_address(self):
        self.failing("private_address")

    def test_every_source_empty(self):
        for name in OUTLETS:
            self.world.web[FEED % name] = feed(name, stories=())
        with self.assertRaises(pipeline.NoItems):
            self.make()
        self.assertEqual(self.claude.offered, [])
        self.assertNothingSaved()

    def test_every_source_failing_or_off(self):
        data = copy.deepcopy(DATA)
        data["sources"][0]["on"] = False
        self.world.web[FEED % "due"] = FetchError("network")
        self.world.web[FEED % "tre"] = b"<html>not a feed</html>"
        with self.assertRaises(pipeline.NoItems):
            self.make(data=data)
        self.assertEqual(self.world.addresses(), [FEED % "due", FEED % "tre"])
        self.assertEqual([step[:3] for step in self.progress],
                         [("collect", 0, 2), ("collect", 1, 2), ("collect", 2, 2)])


class TextsTest(Case):
    def only(self, story):
        self.claude.choice = lambda: ok({"stories": [chosen(story)]})

    def body(self, story, file="01.md"):
        """The text Claude Code was given for a source of a story."""
        return self.claude.files[self.claude.wrote.index(story)][file].split("\n\n", 1)[1]

    def test_only_the_pages_of_the_chosen_stories(self):
        self.only("zeta")
        self.make()
        pages = [url for url in self.world.addresses() if "/notizie/" in url]
        self.assertEqual(sorted(pages), sorted(urls("zeta")))

    def test_a_page_that_times_out_is_written_from_the_feed_summary(self):
        self.only("gamma")
        self.world.web[PAGE % ("uno", "gamma")] = FetchError("timeout")
        out = self.make()
        self.assertEqual(self.body("gamma"), summary("uno", "gamma") + "\n")
        made, articles = self.load(out)
        self.assertEqual(articles["gamma"]["paragraphs"], article("gamma")["paragraphs"])
        self.assertNotIn("photo", articles["gamma"])
        # So little text never leads the front page.
        self.assertEqual(made["front"], {"lead": None, "secondary": [],
                                         "briefs": [articles["gamma"]["id"]]})
        # A page that failed is not kept: an edition from scratch asks for it again.
        self.from_scratch()
        asked = len(self.world.asked)
        self.make()
        self.assertIn(PAGE % ("uno", "gamma"), self.world.addresses(asked))

    def test_a_page_with_its_text_can_lead(self):
        self.only("gamma")
        made, articles = self.load(self.make())
        self.assertEqual(made["front"]["lead"], articles["gamma"]["id"])

    def test_a_page_without_text_is_written_from_the_feed_summary(self):
        self.only("gamma")
        self.world.web[PAGE % ("uno", "gamma")] = page([], PHOTO % ("uno", "gamma"))
        made, articles = self.load(self.make())
        self.assertEqual(self.body("gamma"), summary("uno", "gamma") + "\n")
        self.assertEqual(articles["gamma"]["photo"]["credit"], "Gazzetta Uno")  # its photo stays

    def test_a_notice_in_place_of_the_article_does_not_replace_the_feed_summary(self):
        self.only("gamma")
        notice = "Abbonati per continuare a leggere questo articolo."
        self.assertLess(len(notice), len(summary("uno", "gamma")))
        self.world.web[PAGE % ("uno", "gamma")] = page([notice], PHOTO % ("uno", "gamma"))
        made, articles = self.load(self.make())
        self.assertEqual(self.body("gamma"), summary("uno", "gamma") + "\n")
        self.assertEqual(articles["gamma"]["photo"]["credit"], "Gazzetta Uno")  # its photo stays

    def test_one_page_failing_leaves_the_other_sources_their_text(self):
        self.only("alfa")
        self.world.web[PAGE % ("uno", "alfa")] = FetchError("http_403")
        self.make()
        self.assertEqual(self.body("alfa", "01.md"), "\n\n".join(paragraphs("due", "alfa")) + "\n")
        self.assertEqual(self.body("alfa", "03.md"), summary("uno", "alfa") + "\n")

    def test_a_summary_that_signs_itself_loses_its_last_sentence(self):
        # As WordPress feeds end every summary. The outlet's name must not be in the text
        # Claude Code works from: an article that repeats it is refused.
        self.only("gamma")
        signed = ("Il fatto del giorno in una frase. L'articolo Gamma, la notizia del giorno "
                  "proviene da Gazzetta Uno.")
        self.world.web[FEED % "uno"] = feed("uno", {"gamma": signed})
        self.world.web[PAGE % ("uno", "gamma")] = FetchError("timeout")
        self.make()
        self.assertEqual(self.body("gamma"), "Il fatto del giorno in una frase.\n")

    def test_the_summary_of_an_outlet_that_tells_its_own_news_stays_whole(self):
        self.only("gamma")
        about = "Un annuncio in una frase. Lo ha dato oggi Gazzetta Uno."
        data = copy.deepcopy(DATA)
        data["sources"][0]["own"] = True
        self.world.web[FEED % "uno"] = feed("uno", {"gamma": about})
        self.world.web[PAGE % ("uno", "gamma")] = FetchError("timeout")
        self.make(data=data)
        self.assertEqual(self.body("gamma"), about + "\n")

    def test_a_summary_that_is_only_its_signature_is_no_text(self):
        self.only("gamma")
        signed = "L'articolo Gamma, la notizia del giorno proviene da Gazzetta Uno."
        self.world.web[FEED % "uno"] = feed("uno", {"gamma": signed})
        self.world.web[PAGE % ("uno", "gamma")] = FetchError("timeout")
        with self.assertRaises(pipeline.NoArticles):  # nothing to write from, and no run
            self.make()
        self.assertEqual(self.claude.wrote, [])

    def test_two_pages_of_one_site_start_a_second_apart(self):
        self.claude.choice = lambda: ok({"stories": [chosen("beta"), chosen("gamma"),
                                                     chosen("epsilon")]})
        for url in list(self.world.web):
            if "/foto/" in url:
                del self.world.web[url]  # no photo: only the pages are counted here
        self.make()
        # The clock stands still, so every request to a site after its first has a whole
        # second to wait: `uno` has two pages here, `due` and `tre` one each.
        waited = {}
        last = {}  # thread -> what it did last
        for thread, what, value in self.world.events:
            if what == "get" and "/notizie/" in value:
                site = value.split("/")[2]
                waited.setdefault(site, []).append(last.get(thread) == ("sleep", pipeline.SPACING))
            last[thread] = (what, value)
        self.assertEqual({site: sorted(waits) for site, waits in waited.items()},
                         {"www.uno.example": [False, True], "www.due.example": [False],
                          "www.tre.example": [False]})

    def test_the_photos_of_one_site_start_a_second_apart_too(self):
        self.make()
        sleeps = [value for _, what, value in self.world.events if what == "sleep"]
        # Pages: 4 of `uno`, 3 of `due`, 3 of `tre`; photos: 4 of `uno`, 1 and 1.
        self.assertEqual(sleeps, [pipeline.SPACING] * (3 + 2 + 2 + 3))


class PhotosTest(Case):
    def only(self, story):
        self.claude.choice = lambda: ok({"stories": [chosen(story)]})

    def test_a_logo_is_not_downloaded(self):
        self.only("gamma")
        logo = "https://img.uno.example/foto/logo.png"
        self.world.web[PAGE % ("uno", "gamma")] = page(paragraphs("uno", "gamma"), logo)
        self.world.web[logo] = JPEG
        articles = self.load(self.make())[1]
        self.assertNotIn(logo, self.world.addresses())
        self.assertNotIn("photo", articles["gamma"])
        self.assertEqual(self.folder("editions", self.store.latest_id()),
                         ["edition.json", "meta.json"])

    def test_the_next_source_when_a_photo_cannot_be_used(self):
        self.only("alfa")
        self.world.web[PHOTO % ("uno", "alfa")] = b"not a picture"
        articles = self.load(self.make())[1]
        self.assertEqual(articles["alfa"]["photo"]["credit"], "Corriere Due")
        photos = [url for url in self.world.addresses() if "/foto/" in url]
        self.assertEqual(photos, [PHOTO % ("uno", "alfa"), PHOTO % ("due", "alfa")])

    def no_photo(self, answer):
        self.only("gamma")
        self.world.web[PHOTO % ("uno", "gamma")] = answer
        out = self.make()
        self.assertEqual(out["left_out"], 0)
        self.assertNotIn("photo", self.load(out)[1]["gamma"])
        self.assertIn((PHOTO % ("uno", "gamma"), 10_000_000), self.world.asked)

    def test_a_photo_that_times_out_is_no_photo(self):
        self.no_photo(FetchError("timeout"))

    def test_a_photo_at_a_private_address_is_no_photo(self):
        self.no_photo(FetchError("private_address"))

    def test_a_photo_too_small_is_no_photo(self):
        self.no_photo(picture(300, 200))

    def test_a_photo_over_ten_megabytes_is_no_photo(self):
        self.no_photo(b"x" * 10_000_001)


class SourceTextTest(unittest.TestCase):
    """A source's text: its page's, or its feed's summary when the page has little and the
    summary has more."""

    SUMMARY = "Il riassunto del feed, che dice il fatto in una frase di una certa lunghezza."

    def text(self, paragraphs, summary=SUMMARY, min_text=600, outlet="Gazzetta Uno", own=False):
        item = {"outlet": outlet, "lang": "it", "own": own, "title": "Un titolo", "time": NOW,
                "summary": summary, "url": "https://www.uno.example/notizie/x"}
        page = None if paragraphs is None else {"paragraphs": paragraphs, "photo": "p.jpg"}
        source = pipeline._source(item, page, {"min_text": min_text})
        self.assertEqual(source["text"], "\n\n".join(source["paragraphs"]))
        self.assertEqual(source["photo"], None if paragraphs is None else "p.jpg")
        return source["paragraphs"]

    def test_a_short_page_and_a_longer_summary(self):
        for notice in (["Abbonati per continuare a leggere."],
                       ["Verifica di essere una persona.", "Attendi qualche secondo."],
                       ["x" * (len(self.SUMMARY) - 1)], ["  "], [""], [], None):
            self.assertEqual(self.text(notice), [self.SUMMARY], notice)

    def test_a_short_page_with_more_than_the_summary(self):
        page = ["Un primo paragrafo breve, ma che dice più del riassunto del feed.",
                "E un secondo paragrafo, che aggiunge un fatto."]
        self.assertEqual(self.text(page), page)
        self.assertEqual(self.text(["x" * len(self.SUMMARY)]), ["x" * len(self.SUMMARY)])
        self.assertEqual(self.text(page, summary=""), page)

    def test_a_page_with_enough_text_wins_whatever_the_summary(self):
        page = ["Dieci parole."]
        self.assertEqual(self.text(page, min_text=13), page)  # as long as `min_text`
        self.assertEqual(self.text(page, min_text=14), [self.SUMMARY])
        self.assertEqual(self.text(page, min_text=0), page)
        long = ["x" * 600]
        self.assertEqual(self.text(long, summary="y" * 5000), long)

    def test_nothing_on_either_side_is_no_text(self):
        for page in (None, [], [""], [" ", "\n"]):
            self.assertEqual(self.text(page, summary=""), [])

    def test_the_summary_is_compared_without_its_signature(self):
        signed = "Il fatto. L'articolo Un titolo proviene da Gazzetta Uno."
        self.assertEqual(self.text(["Abbonati."], summary=signed), ["Abbonati."])  # "Il fatto."
        self.assertEqual(self.text(["Abb."], summary=signed), ["Il fatto."])
        self.assertEqual(self.text(["Abbonati."], summary=signed, own=True), [signed])


class UnsignedTest(unittest.TestCase):
    def test_the_last_sentence_goes_when_it_names_the_outlet(self):
        for outlet, summary_, left in (
                ("Open", "Il governo ha approvato il testo. L'articolo Il governo approva "
                         "proviene da Open.", "Il governo ha approvato il testo."),
                ("Galileo", "Una scoperta. Due conferme. L'articolo Una scoperta sembra essere "
                            "il primo su Galileo.", "Una scoperta. Due conferme."),
                ("TechCrunch", "A startup raised money. The post A startup raises appeared "
                               "first on TechCrunch.", "A startup raised money."),
                ("Il Post", "Che cosa è successo? Ne parla un articolo del Post.",
                 "Che cosa è successo?"),
                ("Open", "L'articolo Il governo approva proviene da Open.", "")):
            self.assertEqual(pipeline._unsigned(summary_, outlet), left, summary_)

    def test_everything_else_stays(self):
        for outlet, summary_ in (
                ("Open", "Il governo ha approvato il testo. Ora tocca al Senato."),
                ("Open", "Open ha visto il documento. Il governo non commenta."),  # not the last
                ("Open", "Una licenza open source per il nuovo modello."),  # not the name
                ("Open", "Una frase sola, senza punto alla fine"),
                ("Open", ""),
                ("", "Il governo ha approvato il testo."),
                (LONE, "Il governo ha approvato il testo.")):
            self.assertEqual(pipeline._unsigned(summary_, outlet), summary_, summary_)

    def test_an_outlet_that_tells_its_own_news_may_be_named(self):
        # Its name may be in the article too (checks.py), and its summaries are about itself.
        for summary_ in ("Un nuovo modello. OpenAI lo ha presentato oggi.",
                         "OpenAI presenta un nuovo modello."):
            self.assertEqual(pipeline._unsigned(summary_, "OpenAI", own=True), summary_)
            self.assertNotEqual(pipeline._unsigned(summary_, "OpenAI"), summary_)


class SpacingTest(unittest.TestCase):
    def setUp(self):
        self.now = 100.0
        self.sleeps = []
        self.spacing = pipeline._Spacing(lambda: self.now, self.sleep)

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.now += seconds

    def test_one_site(self):
        self.spacing.wait("https://www.sito.it/a")
        self.assertEqual(self.sleeps, [])  # the first goes at once
        self.now += 0.25
        self.spacing.wait("https://www.sito.it/b")
        self.assertEqual(self.sleeps, [0.75])  # what is left of the second
        self.spacing.wait("https://www.sito.it/c")
        self.assertEqual(self.sleeps, [0.75, 1])
        self.now += 5
        self.spacing.wait("https://www.sito.it/d")
        self.assertEqual(self.sleeps, [0.75, 1])  # more than a second has passed

    def test_a_site_is_a_host_name_in_any_case(self):
        self.spacing.wait("https://www.sito.it/a")
        self.spacing.wait("http://WWW.Sito.IT:8080/b?c=d")
        self.assertEqual(self.sleeps, [1])

    def test_another_site_does_not_wait(self):
        self.spacing.wait("https://www.sito.it/a")
        self.spacing.wait("https://img.sito.it/a")
        self.spacing.wait("https://www.altro.it/a")
        self.assertEqual(self.sleeps, [])

    def test_what_is_not_an_address(self):
        for url in ("", "non un indirizzo", "http://[::1/x", None):
            self.spacing.wait(url)
        self.assertEqual(self.sleeps, [1, 1, 1])  # all one site, and none raises


class EachTest(unittest.TestCase):
    def setUp(self):
        threads = threading.active_count()
        self.addCleanup(lambda: self.assertEqual(threading.active_count(), threads))

    def test_results_in_the_entries_order_and_a_count_in_this_thread(self):
        counts = []
        out = pipeline._each(lambda entry, stop: entry * 2, list(range(20)), 6,
                             lambda count: counts.append((count, threading.get_ident())))
        self.assertEqual(out, [entry * 2 for entry in range(20)])
        self.assertEqual(counts, [(n, threading.get_ident()) for n in range(1, 21)])

    def test_nothing_to_do(self):
        self.assertEqual(pipeline._each(lambda entry, stop: 1 / 0, [], 6, None), [])

    def test_as_many_at_a_time_as_asked_and_no_more(self):
        lock, together, most = threading.Lock(), [0], [0]
        gate = threading.Barrier(3)

        def work(entry, stop):
            with lock:
                together[0] += 1
                most[0] = max(most[0], together[0])
            gate.wait(10)  # passes only when three are here at once
            with lock:
                together[0] -= 1

        pipeline._each(work, list(range(6)), 3, lambda count: None)
        self.assertEqual(most[0], 3)

    def test_an_exception_stops_what_has_not_started_and_waits_for_the_rest(self):
        started, finished, flying = [], [], threading.Semaphore(0)

        def work(entry, stop):
            started.append(entry)
            if entry == 2:
                self.assertTrue(flying.acquire(timeout=10) and flying.acquire(timeout=10))
                raise KeyError("boom")
            flying.release()
            self.assertTrue(stop.wait(10))  # still running when the other fails
            finished.append(entry)

        counts = []
        with self.assertRaises(KeyError):
            pipeline._each(work, list(range(8)), 3, counts.append)
        self.assertEqual(sorted(started), [0, 1, 2])  # nothing new after the failure
        self.assertEqual(sorted(finished), [0, 1])  # and those running were waited for
        self.assertEqual(counts, [])

    def test_an_exception_from_the_count_stops_the_works_too(self):
        started = []

        def work(entry, stop):
            started.append(entry)
            if entry:
                self.assertTrue(stop.wait(10))

        def report(count):
            raise KeyError("boom")

        with self.assertRaises(KeyError):
            pipeline._each(work, list(range(50)), 1, report)
        self.assertLessEqual(set(started), {0, 1})  # at most the one already running


if __name__ == "__main__":
    unittest.main()
