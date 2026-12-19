"""The whole service, from the reader's request to the edition it downloads.

Everything between the two ends is the real thing: `jobs.Jobs` (threads=False, each job run
by hand), `pipeline.make` with the parts it calls, `saved.Saved` (the same) with `clean.make`, a
`store.Store` in a temporary folder, the `app` on 127.0.0.1 port 0 and the sources page. The two
ends are fakes: the web is `get`, a dictionary of answers with the signature of `fetch.get`, and
Claude Code is `claude_run`, with the shape of `claude.run`. Nothing reaches the network and no
process is started.
"""
import base64
import calendar
import datetime
import email.utils
import hashlib
import http.client
import io
import json
import logging
import os
import shutil
import tempfile
import threading
import unittest
from unittest import mock

from PIL import Image

from news import app, clean, config, sources_page, pipeline, saved, sources, store
from news.fetch import FetchError, Response
from news.jobs import Jobs

HERE = os.path.dirname(os.path.abspath(__file__))
PROMPTS_DIR = os.path.join(os.path.dirname(HERE), "news", "prompts")
TOKEN = "test-token-" + "x" * 29  # 40 characters, obviously fake
ADD_TOKEN = "test-add-token-" + "a" * 25  # the Shortcut's, the same
NOW = calendar.timegm((2026, 12, 15, 12, 0, 0))
FEED = "https://www.%s.example/feed"
PAGE = "https://www.%s.example/notizie/%s"
PHOTO = "https://img.%s.example/foto/%s.jpg"
OUTLETS = {"uno": "Gazzetta Uno", "due": "Corriere Due", "chiusa": "Porta Chiusa"}
STORIES = {"alfa": ("politica", ("uno", "due")), "beta": ("economia", ("uno",))}
DATA = {"themes": [{"id": "politica", "name": "Politica"},
                   {"id": "economia", "name": "Economia"}],
        "sources": [{"id": name, "name": outlet, "url": FEED % name, "kind": "feed",
                     "lang": "it", "theme": None, "own": False, "on": True}
                    for name, outlet in OUTLETS.items()]}
LINK = "https://www.sito.example/lungo/ponte"  # an article sent from Safari
REFUSED = "il sito ha risposto con un errore (http_403)"  # the page's words for that code


def picture():
    out = io.BytesIO()
    Image.new("RGB", (1600, 900), (200, 30, 30)).save(out, "JPEG")
    return out.getvalue()


def feed(name, stories=tuple(STORIES)):
    items = "".join(
        "<item><title>%s, la notizia del giorno secondo la fonte %s</title><link>%s</link>"
        "<description>Il riassunto della notizia %s nel feed della fonte %s.</description>"
        "<pubDate>%s</pubDate></item>"
        % (story.capitalize(), name, PAGE % (name, story), story, name,
           email.utils.formatdate(NOW - 600, usegmt=True))
        for story, (_, tellers) in STORIES.items() if name in tellers and story in stories)
    return ('<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>T</title>'
            "%s</channel></rss>" % items).encode("utf-8")


def page(name, story):
    text = "".join(
        "<p>Il %s paragrafo della notizia %s come la racconta la fonte %s: un periodo lungo "
        "abbastanza da sembrare il testo di un articolo vero, con i fatti in ordine, chi li ha "
        "compiuti, dove sono accaduti e che cosa ne pensano le persone che li hanno visti da "
        "vicino.</p>" % (which, story, name) for which in ("primo", "secondo", "terzo"))
    return ('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Titolo</title>'
            '<meta property="og:image" content="%s"></head><body><article>%s</article></body>'
            "</html>" % (PHOTO % (name, story), text)).encode("utf-8")


def linked_page():
    words = "Il comune ha contato le biciclette che passano sul ponte ogni mattina. " * 3
    return ("""<html lang="it"><head><title>Il ponte</title>
        <meta property="og:image" content="/foto.jpg"></head><body><article><p>%s</p>
        <figure><img src="/grafico.png"><figcaption>I passaggi al giorno</figcaption></figure>
        <p>%s</p></article></body></html>""" % (words, words)).encode("utf-8")


class Web:
    """`get` with fetch.get's signature: the two feeds, their pages and photos; the third
    source refuses every request (403), and what is not there is a 404."""

    def __init__(self):
        self.lock = threading.Lock()
        self.asked = []
        self.answers = {FEED % "chiusa": FetchError("http_403")}
        jpeg = picture()
        for name in ("uno", "due"):
            self.answers[FEED % name] = feed(name)
        for story, (_, tellers) in STORIES.items():
            for name in tellers:
                self.answers[PAGE % (name, story)] = page(name, story)
                self.answers[PHOTO % (name, story)] = jpeg

    def get(self, url, user_agent, etag=None, modified=None, max_bytes=2_000_000, timeout=15):
        with self.lock:
            self.asked.append(url)
        answer = self.answers.get(url, FetchError("http_404"))
        if isinstance(answer, Exception):
            raise answer
        return Response(200, url, {}, answer)


class Claude:
    """A fake claude.run: the choice (a folder with items/) puts together the items whose
    titles start with the same word; a writing run (sources/) answers a plain article; the
    choice of a saved page's pieces (pieces.md) keeps its text and its chart."""

    def __init__(self):
        self.lock = threading.Lock()
        self.runs = []  # "choose", or the story written
        self.refused = ()  # the stories whose answer is no article

    def __call__(self, config, folder, system, user):
        if os.path.exists(os.path.join(folder, "pieces.md")):
            return {"ok": True, "data": {"complete": True, "language": "it", "keep": [1, 4],
                                         "charts": [{"image": 2, "caption": 3}]}}
        items_dir = os.path.join(folder, "items")
        if os.path.isdir(items_dir):
            stories = {}
            for name in sorted(os.listdir(items_dir)):
                with open(os.path.join(items_dir, name), encoding="utf-8") as f:
                    for line in f.read().splitlines():
                        fields = line.split(" | ")
                        stories.setdefault(fields[5].split(",")[0].lower(), []).append(fields[0])
            with self.lock:
                self.runs.append("choose")
            return {"ok": True, "data": {"stories": [
                {"items": ids, "theme": STORIES[story][0], "importance": 1}
                for story, ids in sorted(stories.items())]}}
        with open(os.path.join(folder, "sources", "01.md"), encoding="utf-8") as f:
            story = f.read().splitlines()[3].split(": ", 1)[1].split(",")[0].lower()
        with self.lock:
            self.runs.append(story)
        if story in self.refused:
            return {"ok": False, "error": "bad_json", "detail": None}
        return {"ok": True, "data": {
            "title": "%s: che cosa è successo" % story.capitalize(),
            "summary": "Il sommario dell'articolo su %s, in una frase sola." % story,
            "paragraphs": ["Il primo paragrafo dell'articolo su %s, scritto dal modello con "
                           "parole sue." % story,
                           "Il secondo paragrafo dell'articolo su %s, che chiude il racconto "
                           "dei fatti." % story]}}


class EndToEndTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.store = store.Store(os.path.join(self.dir, "data"))
        sources.save(self.store.sources_path, DATA)
        self.config = dict(config.DEFAULTS, token=TOKEN, add_token=ADD_TOKEN,
                           data_dir=os.path.join(self.dir, "data"), listen="127.0.0.1", port=0,
                           schedule=[], claude={"command": "claude", "home": "/nonexistent",
                                                "model": "haiku", "effort": "high",
                                                "timeout": 600})
        self.web = Web()
        self.claude = Claude()

        def make(config, store_, prompts, data, kind, now, get, claude_run, progress):
            # the real chain; only the web and Claude Code are the test's
            return pipeline.make(config, store_, prompts, data, kind, now, self.web.get,
                                 self.claude, progress, clock=lambda: 1000.0,
                                 sleep=lambda seconds: None)

        def make_saved(config, prompts, url, get, claude_run, folder_maker, known):
            return clean.make(config, prompts, url, self.web.get, self.claude, folder_maker,
                              known, sleep=lambda seconds: None)

        prompts = pipeline.load_prompts(PROMPTS_DIR)
        self.jobs = Jobs(self.config, self.store, prompts, make=make, clock=lambda: self.now,
                         threads=False, zone=datetime.timezone.utc)
        self.now = NOW
        self.addCleanup(self.jobs.close)
        pages = sources_page.SourcesPage(
            self.config, self.store.sources_path, get=self.web.get, clock=lambda: NOW,
            last_failures=lambda: self.store.state_get().get("source_failures"))
        self.server = app.make_server(self.config, self.jobs, self.store, pages)
        self.server.saved = saved.Saved(self.config, prompts, make=make_saved,
                                        clock=lambda: self.now, threads=False)
        self.addCleanup(self.server.saved.close)
        thread = threading.Thread(target=self.server.serve_forever, args=(0.05,), daemon=True)
        thread.start()

        def stop():
            self.server.shutdown()
            self.server.server_close()
            thread.join(5)
        self.addCleanup(stop)

    def call(self, method, path, auth="Bearer " + TOKEN, body=None):
        """(status, body, Content-Type) of one request to the service."""
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1],
                                          timeout=10)
        try:
            conn.request(method, path, body=body, headers={"Authorization": auth})
            resp = conn.getresponse()
            return resp.status, resp.read(), resp.getheader("Content-Type")
        finally:
            conn.close()

    def json(self, method, path):
        status, body, kind = self.call(method, path)
        self.assertEqual(kind, "application/json; charset=utf-8")
        return status, json.loads(body.decode("utf-8"))

    def refresh(self):
        """Ask for an edition and run the job: (the job as the reader sees it at the end,
        the job's line in the log)."""
        status, asked = self.json("POST", "/v1/refresh")
        self.assertEqual(status, 202)
        self.assertEqual(self.json("GET", "/v1/jobs/" + asked["job"])[1]["state"], "queued")
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            self.assertTrue(self.jobs.run_queued())
        self.assertEqual(len(logs.output), 1, logs.output)
        status, job = self.json("GET", "/v1/jobs/" + asked["job"])
        self.assertEqual(status, 200)
        return job, logs.output[0]

    def test_from_a_refresh_to_the_edition_and_back(self):
        self.assertEqual(self.json("GET", "/v1/health")[1], {
            "ok": True, "model": "haiku", "effort": "high", "latest": None,
            "last_failure": None, "running": False, "source_failures": None})

        # A refresh: the job ends well, and says which source did not answer.
        job, line = self.refresh()
        self.assertEqual({key: job[key] for key in job if key != "edition"}, {
            "state": "done", "kind": "extra", "phase": "layout", "done": 2, "total": 2,
            "changed": True, "left_out": 0,
            "failures": [{"source": "chiusa", "error": "http_403"}], "warnings": [],
            "error": None, "detail": None})
        self.assertIn(" left_out=0 failures=chiusa:http_403 ", line)
        self.assertEqual(self.claude.runs[0], "choose")
        self.assertEqual(sorted(self.claude.runs[1:]), ["alfa", "beta"])

        # The edition the reader downloads, as the file it is stored as.
        status, body, _ = self.call("GET", "/v1/editions/latest")
        self.assertEqual(status, 200)
        made = json.loads(body.decode("utf-8"))
        self.assertEqual((made["id"], made["kind"], made["made"]), (job["edition"], "extra", NOW))
        articles = {article["title"].split(":")[0].lower(): article
                    for article in made["articles"]}
        self.assertEqual(sorted(articles), ["alfa", "beta"])
        self.assertEqual([source["outlet"] for source in articles["alfa"]["sources"]],
                         ["Gazzetta Uno", "Corriere Due"])
        self.assertEqual(self.json("GET", "/v1/editions")[1], {"editions": [
            {"id": made["id"], "made": NOW, "kind": "extra", "articles": 2}]})

        # One of its photos: grey, and no wider than the reader's screen.
        photo = articles["alfa"]["photo"]
        status, body, kind = self.call("GET", "/v1/editions/%s/img/%s" % (made["id"],
                                                                         photo["file"]))
        self.assertEqual((status, kind), (200, "image/jpeg"))
        image = Image.open(io.BytesIO(body))
        self.assertEqual((image.format, image.mode, image.size),
                         ("JPEG", "L", (photo["w"], photo["h"])))
        self.assertEqual(photo["w"], self.config["photo_width"])

        # The health says the same, and the sources page shows it next to that source.
        failures = {"at": NOW, "sources": {"chiusa": "http_403"}}
        self.assertEqual(self.json("GET", "/v1/health")[1], {
            "ok": True, "model": "haiku", "effort": "high", "latest": made["id"],
            "last_failure": None, "running": False, "source_failures": failures})
        self.assertEqual(self.store.state_get()["source_failures"], failures)
        basic = "Basic " + base64.b64encode(("x:" + TOKEN).encode()).decode()
        status, body, _ = self.call("GET", "/fonti", auth=basic)
        html = body.decode("utf-8")
        self.assertEqual(status, 200)
        self.assertEqual(html.count(REFUSED), 1)
        shown = html[html.index(">Porta Chiusa</b>"):]
        self.assertLess(shown.index(REFUSED), shown.index("Modifica"))  # in that source's item

        # A second refresh finds nothing new: the same edition, and no Claude Code run.
        runs, asked = len(self.claude.runs), len(self.web.asked)
        job, line = self.refresh()
        self.assertEqual({key: job[key] for key in ("state", "edition", "changed", "left_out",
                                                    "failures", "warnings", "error")},
                         {"state": "done", "edition": made["id"], "changed": False,
                          "left_out": None, "warnings": [], "error": None,
                          "failures": [{"source": "chiusa", "error": "http_403"}]})
        self.assertIn(" changed=False left_out=- failures=chiusa:http_403 ", line)
        self.assertEqual(len(self.claude.runs), runs)
        self.assertEqual(self.web.asked[asked:], [FEED % name for name in OUTLETS])
        self.assertEqual(len(self.json("GET", "/v1/editions")[1]["editions"]), 1)
        self.assertEqual(self.json("GET", "/v1/health")[1]["source_failures"], failures)
        # A source that answers again is no longer said to be failing, edition or not.
        self.web.answers[FEED % "chiusa"] = feed("chiusa")
        self.assertFalse(self.refresh()[0]["changed"])
        self.assertEqual(self.json("GET", "/v1/health")[1]["source_failures"],
                         {"at": NOW, "sources": {}})
        self.assertEqual(hashlib.sha256(self.call("GET", "/v1/editions/latest")[1]).hexdigest(),
                         hashlib.sha256(json.dumps(made, ensure_ascii=False,
                                                   separators=(",", ":")).encode()).hexdigest())

    def test_a_scheduled_run_with_nothing_new_and_one_with_a_story_more(self):
        self.web.answers[FEED % "uno"] = feed("uno", ("alfa",))
        job, _ = self.refresh()
        first = job["edition"]
        self.config["schedule"] = ["12:30", "17:30"]

        def tick(at):
            self.now = at
            self.jobs.tick()
            return self.json("GET", "/v1/health")[1]["running"]

        self.assertTrue(tick(NOW + 30 * 60))
        with self.assertLogs("news.jobs", logging.INFO) as logs:
            self.assertTrue(self.jobs.run_queued())
        self.assertEqual(len(logs.output), 1, logs.output)
        self.assertIn(" kind=evening outcome=ok edition=%s changed=False " % first, logs.output[0])
        self.assertEqual(self.claude.runs, ["choose", "alfa"])
        health = self.json("GET", "/v1/health")[1]
        self.assertEqual((health["latest"], health["last_failure"]), (first, None))
        self.assertEqual(self.store.state_get()["done_slots"], ["2026-12-15 12:30"])
        for minutes in (31, 61, 120):  # it is done: not tried again
            self.assertFalse(tick(NOW + minutes * 60))

        self.web.answers[FEED % "uno"] = feed("uno")  # beta is out
        self.assertTrue(tick(NOW + 5 * 3600 + 30 * 60))
        with self.assertLogs("news.jobs", logging.INFO):
            self.assertTrue(self.jobs.run_queued())
        self.assertEqual(self.claude.runs, ["choose", "alfa", "choose", "beta"])
        made = json.loads(self.call("GET", "/v1/editions/latest")[1].decode("utf-8"))
        self.assertNotEqual(made["id"], first)
        self.assertEqual({a["title"].split(":")[0]: a["new"] for a in made["articles"]},
                         {"Alfa": False, "Beta": True})
        for article in made["articles"]:  # the photo of the article kept is there too
            status, _, kind = self.call("GET", "/v1/editions/%s/img/%s" % (
                made["id"], article["photo"]["file"]))
            self.assertEqual((status, kind), (200, "image/jpeg"))

    def test_from_a_link_to_the_article(self):
        self.web.answers[LINK] = linked_page()
        self.web.answers["https://www.sito.example/foto.jpg"] = picture()
        chart = io.BytesIO()
        Image.new("L", (640, 400), 90).save(chart, "PNG")
        self.web.answers["https://www.sito.example/grafico.png"] = chart.getvalue()

        def add(url):
            status, body, kind = self.call("POST", "/v1/add", "Bearer " + ADD_TOKEN,
                                           json.dumps({"url": url}))
            self.assertEqual(kind, "text/plain; charset=utf-8")
            return status, body.decode("utf-8")

        self.assertEqual(add(LINK + "?utm_source=x#top"), (200, "Articolo inviato alle News di PocketBook"))
        self.assertEqual(self.web.asked, [])  # answered before the page is opened
        self.assertEqual(self.json("GET", "/v1/saved"), (200, {
            "version": 1, "articles": [], "pending": 1, "failed": []}))
        with self.assertLogs("news.saved", logging.INFO) as logs:
            self.assertTrue(self.server.saved.step())
        self.assertNotIn("sito.example", "".join(logs.output))
        self.assertEqual(add(LINK), (200, "Articolo già presente nelle News di PocketBook"))

        status, listed = self.json("GET", "/v1/saved")
        self.assertEqual((status, listed["pending"], listed["failed"]), (200, 0, []))
        article, = listed["articles"]
        self.assertEqual((article["title"], article["saved"]), ("Il ponte", NOW))
        self.assertEqual([block["kind"] for block in article["blocks"]],
                         ["text", "chart", "text"])
        for shown in (article["photo"], article["blocks"][1]):
            status, body, kind = self.call("GET", "/v1/saved/%s/img/%s" % (article["id"],
                                                                           shown["file"]))
            self.assertEqual((status, kind), (200, "image/jpeg"))
            self.assertEqual(Image.open(io.BytesIO(body)).size, (shown["w"], shown["h"]))

        # It is no news; and the Shortcut's key opens neither the collection nor the sources
        self.assertEqual(self.json("GET", "/v1/editions"), (200, {"editions": []}))
        self.assertEqual(self.call("GET", "/v1/saved", "Bearer " + ADD_TOKEN)[0], 401)
        basic = "Basic " + base64.b64encode(("x:" + ADD_TOKEN).encode()).decode()
        self.assertEqual(self.call("GET", "/fonti", basic)[0], 401)

    def test_one_story_that_cannot_be_written_is_no_error(self):
        self.web.answers[FEED % "uno"] = feed("uno", ("alfa",))
        first = self.refresh()[0]["edition"]
        self.web.answers[FEED % "uno"] = feed("uno")  # beta is out
        self.claude.refused = ("beta",)
        self.config["schedule"] = ["12:30"]
        with mock.patch.object(pipeline.write, "fallback", return_value=None):
            job, _ = self.refresh()  # asked for by the reader
            self.assertEqual((job["state"], job["edition"], job["changed"], job["warnings"],
                              job["error"]), ("done", first, False, ["nothing_written"], None))
            self.now = NOW + 30 * 60  # and at its time
            self.jobs.tick()
            with self.assertLogs("news.jobs", logging.INFO) as logs:
                self.assertTrue(self.jobs.run_queued())
            self.assertIn(" kind=evening outcome=ok edition=%s changed=False " % first,
                          logs.output[0])
        health = self.json("GET", "/v1/health")[1]
        self.assertEqual((health["latest"], health["last_failure"]), (first, None))
        self.now += 31 * 60
        self.jobs.tick()
        self.assertFalse(self.jobs.run_queued())  # no second try in half an hour
        self.claude.refused = ()
        job, _ = self.refresh()  # the next run writes it, with the same items
        self.assertEqual((job["changed"], job["warnings"]), (True, []))
        self.assertEqual(self.json("GET", "/v1/editions")[1]["editions"][0]["articles"], 2)


if __name__ == "__main__":
    unittest.main()
