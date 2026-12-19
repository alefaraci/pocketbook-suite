"""A link made an article. The network and Claude Code are never used: `get` answers from a table
of addresses, and Claude from a list, taking note of what it was given and of what the folder
held at that moment. The page's pieces are given too, but where the whole chain is tried."""
import hashlib
import io
import os
import re
import shutil
import tempfile
import time
import unittest
from unittest import mock

from PIL import Image

from news import claude, clean, config, pipeline
from news.fetch import FetchError, Response

PROMPTS_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                           "news", "prompts")
URL = "https://www.sito.test/articolo?utm_source=x"
SITE = "https://www.sito.test/"
LINE = re.compile(r"\[([0-9]+)\] (.*)")


def text(value, kind="text"):
    return {"kind": kind, "text": value}


def image(name):
    return {"kind": "image", "src": SITE + name}


def picture(shade, size=(640, 400)):
    out = io.BytesIO()
    Image.new("L", size, shade).save(out, "PNG")
    return out.getvalue()


def ok(data):
    return {"ok": True, "data": data}


def fail(code, detail="what Claude Code said"):
    return {"ok": False, "error": code, "detail": detail}


def pick(keep, language="it", charts=(), complete=True):
    return ok({"complete": complete, "language": language, "keep": list(keep),
               "charts": [{"image": n, "caption": caption} for n, caption in charts]})


def translate(change=lambda n, words: "IT " + words):
    """An answer that gives every piece of part.md as `change` makes it, without those it makes
    None."""
    def answer(files):
        found = {n: change(int(n), words) for n, words in
                 LINE.findall(files["part.md"].decode("utf-8"))}
        return ok({"pieces": {n: words for n, words in found.items() if words is not None}})
    return answer


class Claude:
    def __init__(self, *answers):
        self.answers = list(answers)
        self.runs = []  # (system, user, {file: bytes})
        self.folders = []

    def __call__(self, config, folder, system, user):
        files = {}
        for root, _, names in os.walk(folder):
            for name in names:
                path = os.path.join(root, name)
                with open(path, "rb") as f:
                    files[os.path.relpath(path, folder)] = f.read()
        self.runs.append((system, user, files))
        self.folders.append(folder)
        answer = self.answers.pop(0)
        return answer(files) if callable(answer) else answer


class Case(unittest.TestCase):
    def setUp(self):
        self.folder = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.config = dict(config.DEFAULTS)
        self.prompts = pipeline.load_prompts(PROMPTS_DIR)
        self.site = {URL: b"the page"}
        self.asked = []  # (address, limits)
        self.now = 0
        self.slow = 0  # seconds each download takes
        self.page = {"title": "Il titolo", "outlet": "Il Sito", "language": "it", "photo": None,
                     "canonical": None, "pieces": []}

    def get(self, url, user_agent, **limits):
        self.asked.append((url, limits))
        self.now += self.slow
        body = self.site.get(url, FetchError("http_404"))
        if isinstance(body, Exception):
            raise body
        return Response(200, url, {}, body)

    def sleep(self, seconds):
        self.now += seconds

    def make(self, *answers, pieces=None, known=lambda url: False, **about):
        self.claude = Claude(*answers)
        about = dict(self.page, **about)
        if pieces is not None:
            about["pieces"] = pieces
        with mock.patch.object(clean.page, "read", return_value=about):
            return self.whole(known)

    def whole(self, known=lambda url: False):
        made = clean.make(self.config, self.prompts, URL, self.get, self.claude,
                          lambda: tempfile.mkdtemp(dir=self.folder), known,
                          clock=lambda: self.now, sleep=self.sleep)
        self.assertEqual(self.claude.answers, [])  # every answer was asked for
        return made

    def failed(self, *answers, **more):
        """The code of the Failed that `make` raises, which is its message too."""
        with self.assertRaises(clean.Failed) as caught:
            self.make(*answers, **more)
        self.assertEqual(str(caught.exception), caught.exception.code)
        self.assertEqual(self.claude.answers, [])
        return caught.exception.code


class ItalianTest(Case):
    def test_italian_words_are_the_page_s(self):
        pieces = [text("Il titolo", "head"), text("Le parole  dell’autore, «così» com’erano."),
                  text("Abbonati!"), text("Perché", "head"), text("uno", "item"),
                  text("La fine.​")]
        article, files = self.make(pick([6, 2, 4, 5, 2]), pieces=pieces)
        self.assertEqual(article, {"title": "Il titolo", "outlet": "Il Sito",
                                   "blocks": [pieces[1], pieces[3], pieces[4], pieces[5]]})
        self.assertEqual(files, {})
        self.assertEqual(len(self.claude.runs), 1)

    def test_what_claude_is_given(self):
        rows = [["Anno", "Voti"], ["2024", "1"], ["2025", "2"], ["2026", "3"]]
        self.site[SITE + "a.png"] = picture(90)
        self.make(pick([1]), title="Un\ntitolo", pieces=[
            text("Prima [9] text | falso"), {"kind": "table", "rows": rows},
            image("a.png"), image("manca.png"), text("voce", "item")])
        system, user, files = self.claude.runs[0]
        self.assertEqual(files["pieces.md"].decode("utf-8").splitlines(), [
            "[0] title | Un titolo",
            "[1] text | Prima [9] text | falso",
            "[2] table | Anno, Voti / 2024, 1 / 2025, 2",
            "[3] image",
            "[4] image | missing",
            "[5] item | voce"])
        self.assertEqual(sorted(files), ["pieces.md", "sheets/01.jpg"])
        self.assertTrue(system.endswith(claude.RULES))
        self.assertNotIn("<!--", system)
        self.assertIn("`sheets/`", user)
        self.assertIn("`result.json`", user)

    def test_no_pictures_no_sheets(self):
        self.make(pick([1]), pieces=[text("Prima")])
        self.assertEqual(list(self.claude.runs[0][2]), ["pieces.md"])
        self.assertNotIn("`sheets/`", self.claude.runs[0][1])

    def test_no_space_inside_the_quotation_marks(self):
        for given, wanted in (
                ("Disse: « Non accettiamo utenti ».", "Disse: «Non accettiamo utenti»."),
                ("«\xa0uno\xa0», l'«\u202fdue\u202f» (« tre »)", "«uno», l'«due» («tre»)"),
                ("«così» e « qui", "«così» e «qui"),
                ("sagte »Hallo« und »Welt« dann", "sagte »Hallo« und »Welt« dann")):
            self.site[SITE + "a.png"] = picture(90)
            pieces = [text(given), image("a.png"), text(given)]
            article, _ = self.make(pick([1], charts=[(2, 3)]), title=given, pieces=pieces)
            self.assertEqual((article["title"], article["blocks"][0]["text"],
                              article["blocks"][1]["caption"]), (wanted,) * 3)
        article, _ = self.make(pick([1], "en"), translate(lambda n, words: "« Sì »"),
                               pieces=[text("“Yes”")])
        self.assertEqual(article["blocks"], [text("«Sì»")])

    def test_the_whole_chain(self):
        long = "Il comune ha contato le biciclette che passano sul ponte ogni mattina. " * 3
        self.site[URL] = ("""<html lang="it"><head><title>Il ponte</title>
            <meta property="og:image" content="/foto.jpg"></head><body><article><p>%s</p>
            <figure><img src="/a.png"><figcaption>I passaggi al giorno</figcaption></figure>
            <p>%s</p></article></body></html>""" % (long, long)).encode("utf-8")
        self.site[SITE + "a.png"] = picture(90)
        self.site[SITE + "foto.jpg"] = picture(200)
        self.claude = Claude(pick([1, 4], charts=[(2, 3)]))
        article, files = self.whole()
        self.assertEqual([block["kind"] for block in article["blocks"]],
                         ["text", "chart", "text"])
        self.assertEqual(article["blocks"][1]["caption"], "I passaggi al giorno")
        self.assertEqual(set(files), {article["photo"]["file"], article["blocks"][1]["file"]})


class ChoiceTest(Case):
    def test_incomplete_page_fails(self):
        self.assertEqual(self.failed(ok({"complete": False}), pieces=[text("L'inizio")]),
                         "incomplete")

    def test_pick_answers_nothing_known(self):
        pieces = [text("uno"), image("a.png")]
        self.assertEqual(self.failed(pick([7, 0, -1]), pick([2]), pieces=pieces),
                         "bad_answer")
        self.assertNotIn("rejected", self.claude.runs[0][1])
        self.assertIn("rejected", self.claude.runs[1][1])
        self.assertIn("`keep`", self.claude.runs[1][1])
        self.assertNotEqual(*self.claude.folders)

    def test_a_page_without_an_article_is_not_asked_twice(self):
        for charts in ((), [(2, None)]):
            self.assertEqual(self.failed(pick([], charts=charts), pieces=[text("uno"), image("a")]),
                             "no_article")

    def test_bad_answers_get_a_second_attempt(self):
        good = {"complete": True, "language": "it", "keep": [1], "charts": []}
        for bad in (ok([]), ok({}), ok(dict(good, complete="yes")), ok(dict(good, language=None)),
                    ok(dict(good, language="Italian")), ok(dict(good, keep=1)),
                    ok(dict(good, keep=["1", True, 1.0, [1], None])), fail("bad_json"),
                    fail("no_result"), fail("too_big"), fail("something_new"), fail(None)):
            article, _ = self.make(bad, ok(good), pieces=[text("uno")])
            self.assertEqual(article["blocks"], [text("uno")], bad)

    def test_languages(self):
        for language in ("it", "IT", "it-IT", "it_CH"):
            self.make(pick([1], language), pieces=[text("uno")])
            self.assertEqual(len(self.claude.runs), 1, language)

    def test_a_hostile_language_takes_no_time(self):
        for language in ("en" + "_" * 100_000 + "!", "en" + "-a" * 50_000 + "!", " " * 100_000):
            start = time.perf_counter()
            with self.assertRaises(clean._BadAnswer):
                clean._choice([text("uno")], {}, pick([1], language)["data"])
            self.assertLess(time.perf_counter() - start, 1)

    def test_no_text_is_no_article(self):
        pieces = [text("Un titoletto", "head"), {"kind": "table", "rows": [["a", "b"]] * 2},
                  text("didascalia"), image("a.png")]
        self.site[SITE + "a.png"] = picture(90)
        self.assertEqual(self.failed(pick([1, 2, 3], charts=[(4, 3)]), pieces=pieces),
                         "no_article")

    def test_too_long(self):
        pieces = [text("a" * 60_000), text("b" * 40_000), text("c")]
        article, _ = self.make(pick([1, 2]), pieces=pieces)
        self.assertEqual(len(article["blocks"]), 2)
        self.assertEqual(self.failed(pick([1, 2, 3], "en"), pieces=pieces), "too_long")

    def test_too_long_with_the_headers_repeated(self):
        rows = [["x" * 300, "Voti"]] + [["a", "b"]] * 300  # about 90 000 characters as text
        table = {"kind": "table", "rows": rows}
        article, _ = self.make(pick([1, 2]), pieces=[text("uno"), table])
        self.assertEqual(len(article["blocks"]), 301)
        self.assertEqual(self.failed(pick([1, 2, 3]), pieces=[text("uno"), table, table]),
                         "too_long")

    def test_a_translation_can_be_longer_than_what_was_kept(self):
        """Near the limit, the blocks have room for the Italian, which is longer."""
        pieces = [text("a" * 60_000), text("b" * 40_000)]

        def longer(characters):
            return translate(lambda n, words: words + "o" * characters)
        article, _ = self.make(pick([1, 2], "en"), longer(10_000), longer(10_000),
                               title="1", pieces=pieces)
        self.assertEqual(sum(len(block["text"]) for block in article["blocks"]), 120_000)
        self.assertEqual(self.failed(pick([1, 2], "en"), longer(10_000), longer(10_001),
                                     title="1", pieces=pieces), "too_long")

    def test_too_many_blocks(self):
        """The reader refuses the whole collection for one article of more."""
        pieces = [text("x")] * 10_001
        article, _ = self.make(pick(list(range(1, 10_001))), pieces=pieces)
        self.assertEqual(len(article["blocks"]), 10_000)
        self.assertEqual(self.failed(pick(list(range(1, 10_002))), pieces=pieces), "too_long")

    def test_a_page_too_long_to_be_read_is_not_given(self):
        pieces = [text("parola " * 100)] * 1000
        self.assertEqual(self.failed(pieces=pieces), "too_long")


class PicturesTest(Case):
    def test_only_charts_stay(self):
        pieces = [text("Prima"), image("a.png"), text("crediti"), image("b.png"),
                  text("Fig. 1"), text("Dopo"), image("c.png")]
        for shade, name in enumerate("abc"):
            self.site[SITE + name + ".png"] = picture(60 * shade, (1600, 800))
        article, files = self.make(pick([1, 5, 6], charts=[(4, 5)]), pieces=pieces)
        chart = article["blocks"][1]
        self.assertEqual(article["blocks"], [text("Prima"), chart, text("Dopo")])
        jpeg, = files.values()
        self.assertEqual(chart, {
            "kind": "chart", "file": hashlib.sha256(jpeg).hexdigest()[:12] + ".jpg",
            "w": 1200, "h": 600, "caption": "Fig. 1"})
        self.assertEqual(list(files), [chart["file"]])
        self.assertEqual(Image.open(io.BytesIO(jpeg)).size, (1200, 600))

    def test_charts_are_not_trusted(self):
        pieces = [text("uno"), image("a.png"), image("b.png"), text("didascalia"),
                  text("titoletto", "head"), image("manca.png")]
        self.site[SITE + "a.png"], self.site[SITE + "b.png"] = picture(1), picture(99)
        answer = pick([1, 2, 5], charts=[(2, 4), (3, 4), (2, 1), (1, None), (6, None), ("3", 1)])
        answer["data"]["charts"] += [7, None, {}, {"image": [2]}]
        article, files = self.make(answer, pieces=pieces)
        self.assertEqual([(block["kind"], block.get("caption")) for block in article["blocks"]],
                         [("text", None), ("chart", "didascalia"), ("chart", None),
                          ("head", None)])
        self.assertEqual(len(files), 2)

    def test_no_caption_vanishes(self):
        """The text of a caption that cannot be one, or of a chart that cannot be had, stays."""
        pieces = [text("uno"), image("a.png"), text("titoletto", "head"), image("manca.png"),
                  text("didascalia"), text("altro")]
        self.site[SITE + "a.png"] = picture(1)
        article, _ = self.make(pick([1], charts=[(2, 3), (4, 5), (2, 4), (2, 99)]), pieces=pieces)
        chart = article["blocks"][1]
        self.assertEqual(article["blocks"],
                         [text("uno"), chart, text("titoletto", "head"), text("didascalia")])
        self.assertNotIn("caption", chart)
        article, _ = self.make(pick([1], charts=[(1, 2)]), pieces=[text("uno"), text("due")])
        self.assertEqual(article["blocks"], [text("uno"), text("due")])  # no picture at all

    def test_missing_image_is_skipped(self):
        for error in (FetchError("http_404"), FetchError("timeout"), b"not a picture"):
            self.site[SITE + "a.png"] = error
            article, files = self.make(pick([1], charts=[(2, None)]),
                                       pieces=[text("uno"), image("a.png")])
            self.assertEqual((article["blocks"], files), ([text("uno")], {}))

    def test_sixty_at_most_and_not_the_logos(self):
        names = ["logo.png", "animata.gif", "animata.gif?x=1", "banner.gif"] + [
            "%d.png" % n for n in range(70)]
        for n, name in enumerate(names):
            self.site[SITE + name] = picture(n)
        self.make(pick([1]), pieces=[text("uno")] + [image(name) for name in names])
        asked = [url[len(SITE):] for url, _ in self.asked[1:]]
        self.assertEqual(asked[:3], ["animata.gif", "animata.gif?x=1", "0.png"])
        self.assertEqual(len(asked), 60)
        sheets = [name for name in self.claude.runs[0][2] if name.startswith("sheets/")]
        self.assertEqual(sorted(sheets), ["sheets/%02d.jpg" % n for n in range(1, 8)])

    def test_the_same_picture_comes_once(self):
        self.site[SITE + "a.png"] = self.site[SITE + "b.png"] = picture(5)
        pieces = [text("uno"), image("a.png"), image("a.png"), image("b.png")]
        article, files = self.make(pick([1], charts=[(2, None), (3, None), (4, None)]),
                                   pieces=pieces)
        self.assertEqual(len(article["blocks"]), 2)
        self.assertEqual([url for url, _ in self.asked[1:]], [SITE + "a.png", SITE + "b.png"])
        self.assertEqual(self.claude.runs[0][2]["pieces.md"].decode("utf-8").splitlines()[2:],
                         ["[2] image", "[3] image | same as [2]", "[4] image | same as [2]"])

    def test_the_same_picture_counts_where_it_comes_first(self):
        """Also when the page's photo, downloaded before the rest, is a later piece."""
        photo = SITE + "b.png"
        self.site[SITE + "a.png"] = self.site[photo] = picture(5)
        self.site[SITE + "c.png"] = picture(90)
        pieces = [text("uno"), image("a.png"), image("c.png"), image("b.png")]
        article, _ = self.make(pick([1], charts=[(2, None)]), photo=photo, pieces=pieces)
        self.assertEqual(self.claude.runs[0][2]["pieces.md"].decode("utf-8").splitlines()[2:],
                         ["[2] image", "[3] image", "[4] image | same as [2]"])
        self.assertEqual([block["kind"] for block in article["blocks"]], ["text", "chart"])

    def test_pictures_take_two_minutes_at_most(self):
        names = ["%d.png" % n for n in range(30)]
        for n, name in enumerate(names):
            self.site[SITE + name] = picture(n)
        self.slow = 14
        article, _ = self.make(pick([1], charts=[(n, None) for n in range(2, 32)]),
                               pieces=[text("uno")] + [image(name) for name in names])
        self.assertEqual(len(article["blocks"]), 10)  # nine pictures: the last had 6 s left
        self.assertLess(self.asked[-1][1]["timeout"], 10)
        self.assertEqual({limits["max_bytes"] for _, limits in self.asked[1:]},
                         {pipeline.PHOTO_BYTES})

    def test_photo(self):
        photo = SITE + "foto.jpg"
        self.site[photo] = picture(7, (1000, 500))
        article, files = self.make(pick([1]), pieces=[text("uno")], photo=photo)
        self.assertEqual({k: article["photo"][k] for k in ("w", "h")}, {"w": 1000, "h": 500})
        self.assertEqual(list(files), [article["photo"]["file"]])
        self.site[photo] = picture(7, (300, 150))  # a chart can be as small, a photo cannot
        article, files = self.make(pick([1]), pieces=[text("uno")], photo=photo)
        self.assertNotIn("photo", article)
        self.assertEqual(files, {})

    def test_photo_is_not_a_chart_too(self):
        photo = SITE + "a.png"
        self.site[photo] = picture(7)
        article, files = self.make(pick([1], charts=[(2, None)]), photo=photo,
                                   pieces=[text("uno"), image("a.png")])
        self.assertNotIn("photo", article)
        self.assertEqual(list(files), [article["blocks"][1]["file"]])
        self.assertEqual(len(self.asked), 2)  # downloaded once
        article, _ = self.make(pick([1]), photo=photo, pieces=[text("uno"), image("a.png")])
        self.assertIn("photo", article)


class TablesTest(Case):
    ROWS = [["Year", "Votes"], ["2025", "1,200"], ["2026", "two"]]

    def test_a_table_is_a_picture(self):
        article, files = self.make(pick([1, 2]),
                                   pieces=[text("uno"), {"kind": "table", "rows": self.ROWS}])
        block = article["blocks"][1]
        self.assertEqual(set(block), {"kind", "file", "w", "h"})
        self.assertEqual((block["kind"], list(files)), ("table", [block["file"]]))

    def test_a_table_is_translated_by_cells(self):
        with mock.patch.object(clean.tables, "draw", return_value=None) as draw:
            article, _ = self.make(
                pick([1, 2], "en"), translate(),
                pieces=[text("one"), {"kind": "table", "rows": self.ROWS + [["Year", "—"]]}])
        rows = [["IT Year", "IT Votes"], ["2025", "1,200"], ["2026", "IT two"], ["IT Year", "—"]]
        self.assertEqual(draw.call_args.args[0], rows)
        self.assertEqual(article["blocks"][1:], [
            text("IT Year: 2025; IT Votes: 1,200"), text("IT Year: 2026; IT Votes: IT two"),
            text("IT Year: IT Year; IT Votes: —")])
        # what has no words is not sent, what comes twice is sent once
        self.assertEqual(self.claude.runs[1][2]["part.md"].decode("utf-8").splitlines(),
                         ["[1] Il titolo", "[2] one", "[3] Year", "[4] Votes", "[5] two"])

    def test_twenty_pictures_of_tables(self):
        pieces = [text("uno")] + [{"kind": "table", "rows": [["a", "b"], [str(n), "c"]]}
                                  for n in range(22)]
        article, files = self.make(pick(range(1, 24)), pieces=pieces)
        self.assertEqual([block["kind"] for block in article["blocks"]],
                         ["text"] + ["table"] * 20 + ["text"] * 2)
        self.assertEqual(article["blocks"][-1], text("a: 21; b: c"))
        self.assertEqual(len(files), 20)

    def test_no_table_is_drawn_in_vain(self):
        long = {"kind": "table", "rows": [["a", "b"]] + [[str(n), "c"] for n in range(600)]}
        short = {"kind": "table", "rows": [["a", "b"], ["1", "c"]]}
        with mock.patch.object(clean.tables, "draw", wraps=clean.tables.draw) as draw:
            article, _ = self.make(pick(range(1, 25)), pieces=[text("uno"), long] + [short] * 22)
        self.assertEqual(draw.call_count, 20)  # neither the long one nor those after the 20th
        self.assertEqual([block["kind"] for block in article["blocks"]],
                         ["text"] * 601 + ["table"] * 20 + ["text"] * 2)

    def test_a_table_that_needs_more_pictures_than_are_left(self):
        two = {"kind": "table", "rows": [["a", "b"]] + [[str(n), "c"] for n in range(23)]}
        short = {"kind": "table", "rows": [["a", "b"], ["1", "c"]]}
        article, _ = self.make(pick(range(1, 23)),
                               pieces=[text("uno")] + [short] * 19 + [two, short])
        self.assertEqual([block["kind"] for block in article["blocks"]],
                         ["text"] + ["table"] * 19 + ["text"] * 23 + ["table"])


class TranslationTest(Case):
    def test_translation_by_parts(self):
        pieces = [text("Heading %d" % n, "head") if n % 10 == 0 else text("word " * 220 + str(n))
                  for n in range(30)]
        article, _ = self.make(pick(range(1, 31), "en"), translate(), translate(), translate(),
                               title="The title", pieces=pieces)
        self.assertEqual((article["title"], article["outlet"]), ("IT The title", "Il Sito"))
        self.assertEqual(article["blocks"], [
            text("IT " + " ".join(piece["text"].split()), piece["kind"]) for piece in pieces])
        for system, user, files in self.claude.runs[1:]:
            self.assertEqual(list(files), ["part.md"])
            self.assertLessEqual(len(files["part.md"]), 12_000)
            self.assertIn("Italian", system)
            self.assertNotIn("{language}", system)
            self.assertTrue(system.endswith(claude.RULES))
            self.assertIn("`part.md`", user)

    def test_a_piece_is_never_divided(self):
        long = "word " * 4000
        article, _ = self.make(pick([1, 2], "en"), translate(), translate(), translate(),
                               pieces=[text(long), text("end")])
        self.assertEqual(article["blocks"], [text("IT " + long.strip()), text("IT end")])

    def test_captions_are_translated(self):
        self.site[SITE + "a.png"] = picture(90)
        article, _ = self.make(pick([1], "en", charts=[(2, 3)]), translate(),
                               pieces=[text("one"), image("a.png"), text("Figure 1")])
        self.assertEqual(article["blocks"][1]["caption"], "IT Figure 1")

    def test_wrong_number_is_translated_again_then_left(self):
        pieces = [text("It was 1990."), text("It was 1,300."), text("The end.")]
        wrong = translate(lambda n, words: "Era il 1909." if "1990" in words else "IT " + words)
        article, _ = self.make(pick([1, 2, 3], "en"), wrong, wrong, pieces=pieces)
        self.assertEqual(article["blocks"],
                         [text("It was 1990."), text("IT It was 1,300."), text("IT The end.")])
        again = self.claude.runs[2]
        self.assertEqual(again[2]["part.md"], b"[2] It was 1990.\n")
        self.assertIn("refused", again[1])
        self.assertNotIn("refused", self.claude.runs[1][1])
        article, _ = self.make(pick([1, 2, 3], "en"), wrong,
                               translate(lambda n, words: "Era il 1990."), pieces=pieces)
        self.assertEqual(article["blocks"][0], text("Era il 1990."))

    def test_pieces_not_given_are_asked_again_together(self):
        def some(n, words):
            return {1: "Titolo", 3: "", 4: 7, 5: None}.get(n, "IT " + words)
        pieces = [text(words) for words in ("one", "two", "three", "four", "five")]
        for second in (translate(lambda n, words: None), fail("bad_json"), ok({"pieces": []})):
            article, _ = self.make(pick(range(1, 6), "en"), translate(some), second,
                                   pieces=pieces)
            self.assertEqual([block["text"] for block in article["blocks"]],
                             ["IT one", "two", "three", "four", "IT five"])
        self.assertEqual(self.claude.runs[2][2]["part.md"], b"[3] two\n[4] three\n[5] four\n")

    def test_an_answer_for_other_pieces_counts_for_nothing(self):
        other = ok({"pieces": {"9": "altro", "0": "altro", "x": "altro"}})
        article, _ = self.make(pick([1], "en"), other, translate(), pieces=[text("one")])
        self.assertEqual(article["blocks"], [text("IT one")])
        self.assertIn("rejected", self.claude.runs[2][1])
        self.assertEqual(self.failed(pick([1], "en"), other, other, pieces=[text("one")]),
                         "bad_answer")
        self.assertEqual(self.failed(pick([1], "en"), ok({}), fail("no_result"),
                                     pieces=[text("one")]), "bad_answer")

    def test_a_long_piece_given_back_as_it_was_is_asked_again(self):
        long, short = "word " * 50 + "end", "print(x)"
        pieces = [text(long), text(short), text("one")]
        same = translate(lambda n, words: "IT one" if words == "one" else words)
        article, _ = self.make(pick([1, 2, 3], "en"), same, translate(), pieces=pieces)
        self.assertEqual(article["blocks"], [text("IT " + long), text(short), text("IT one")])
        self.assertEqual(self.claude.runs[2][2]["part.md"].decode("utf-8"), "[2] %s\n" % long)
        article, _ = self.make(pick([1, 2, 3], "en"), same, same, pieces=pieces)
        self.assertEqual(article["blocks"][0], text(long))
        article, _ = self.make(pick([1], "en"), translate(lambda n, words: words),
                               translate(lambda n, words: words), title=long, pieces=[text(long)])
        self.assertEqual(article["blocks"], [text(long)])

    def test_nothing_translated_is_a_bad_answer(self):
        wrong = translate(lambda n, words: "77")
        self.assertEqual(self.failed(pick([1], "en"), wrong, wrong, pieces=[text("one")]),
                         "bad_answer")

    def test_faithful(self):
        for original, translation in (
                ("in the 1990s", "negli anni 1990"), ("3 pm, 1,300 people", "le 3, 1.300 persone"),
                ("1.5 trillion", "1,5 mila miliardi"), ("2 500 000 euros", "2.500.000 euro"),
                ("On the 12 300 people", "Il 12, 300 persone"), ("The 15th, 300", "Il 15 300"),
                ("United States of America and the Soviet Union", "USA e URSS"),
                ("The study was carried out over the course of a number of years, and what it "
                 "found was that people who are in the habit of getting up early are not any "
                 "happier than those who are not.",
                 "Secondo lo studio, durato anni, chi si alza presto non è più felice di chi non "
                 "lo fa."),
                ("Die Bundesregierung hat angesichts der gestiegenen Lebenshaltungskosten eine "
                 "Erhöhung der Grundsicherungsleistungen für Arbeitssuchende beschlossen.",
                 "Visto il rincaro della vita, il governo tedesco ha deciso di aumentare i sussidi "
                 "di disoccupazione."),
                ("De gemeente heeft besloten om de werkzaamheden aan de brug met ingang van "
                 "volgende week maandag voor onbepaalde tijd stil te leggen.",
                 "Da lunedì prossimo il comune sospende a tempo indeterminato i lavori al ponte."),
                ("Il n'en reste pas moins que c'est à la suite de cette décision que les "
                 "habitants du quartier se sont mis à se réunir toutes les semaines.",
                 "Resta che dopo questa decisione gli abitanti del quartiere si riuniscono ogni "
                 "settimana."),
                ("It took 5 days", "Ci vollero cinque giorni"), ("ten", "dieci"),
                ("in the early 20th century, in 1905", "nel primo Novecento, nel 1905"),
                ("19th- and 20th-century art", "l'arte dell'Ottocento e del Novecento"),
                ("the 12th and 13th centuries", "il XII e il XIII secolo"),
                ("in de 20e eeuw", "nel XX secolo"), ("im 19. Jahrhundert", "nell'Ottocento"),
                ("im 18. und 19. Jahrhundert", "nel Sette e nell'Ottocento"),
                ("He won 45. 20th century records fell.",
                 "Vinse 45. Caddero i primati del Novecento."),
                ("On March 12th, 19th-century art", "Il 12 marzo, l'arte dell'Ottocento"),
                ("the 20th century", "il 20° secolo"),
                ("中国经济增长放缓" * 20, "L'economia cinese rallenta la sua crescita. " * 20)):
            self.assertTrue(clean._faithful(original, translation), original)
        for original, translation in (
                ("in 1990", "nel 1909"), ("in 1990", "allora"), ("then", "nel 1990"),
                ("the 20th century, 1905", "il Novecento"), ("the 20th time", "la volta"),
                ("over 20 centuries", "per secoli"), ("the 19th century", "il 18° secolo"),
                ("He won 45. 20th century records fell.",
                 "Vinse. Caddero i primati del Novecento."),
                ("On March 12th, 19th-century art", "A marzo, l'arte dell'Ottocento"),
                ("from 20 to 20", "fino a 20"), ("1.5 trillion", "1.500 miliardi"),
                ("word " * 200, "Un riassunto."), ("word " * 200, "parola " * 60), ("word", "parola " * 100)):
            self.assertFalse(clean._faithful(original, translation), original)

    def test_the_answer_is_one_line_of_plain_characters(self):
        article, _ = self.make(pick([1], "en"), translate(lambda n, words: " uno\ndue​\x00 "),
                               pieces=[text("one")])
        self.assertEqual(article["blocks"], [text("uno due")])


class FailuresTest(Case):
    PIECES = [text("one")]

    def runs(self, answer):
        """The answers of a link whose first, second or third run ends with `answer`."""
        english = pick([1], "en")
        return [answer], [english, answer], [english, translate(lambda n, words: "77"), answer]

    def test_claude_that_cannot_be_used_is_wait(self):
        for code, detail in (
                ("claude_auth", "OAuth token has expired"), ("no_token", None),
                ("cannot_start", None),
                ("claude_limit", "Claude AI usage limit reached|1765810800"),
                ("claude_limit", "You've hit your limit · resets 3pm"),
                ("claude_limit", "You've reached your Opus limit for this week."),
                ("claude_limit", "5-hour limit reached ∙ resets 3pm"),
                ("claude_limit", 'API Error: 429 {"error":{"type":"rate_limit_error"}}'),
                ("claude_limit", "Weekly limit reached"),
                ("claude_limit", "A limit nobody has seen yet"),
                ("claude_limit", "This request would exceed your organization's rate limit of "
                                 "8,000 output tokens per minute"),
                ("claude_failed", "You're out of extra usage · resets 3pm"),
                ("claude_failed", "API Error: Request rejected (429)"),
                ("claude_failed", "Credit balance is too low"),
                ("claude_failed", "You've used your included Fable usage for this week."),
                ("claude_failed", "Usage is paused for your organization."),
                ("claude_failed", 'API Error: 529 {"error":{"type":"overloaded_error"}}'),
                ("claude_failed", "API Error: Overloaded")):
            for answers in self.runs(fail(code, detail)):
                with self.assertRaises(clean.Wait) as caught:
                    self.make(*answers, pieces=self.PIECES)
                self.assertEqual(str(caught.exception), code)
                self.assertEqual(self.claude.answers, [])

    def test_any_other_error_is_failed(self):
        for code, detail, wanted in (
                ("timeout", None, "claude_timeout"), (claude.SECRET, None, claude.SECRET),
                ("claude_failed", "API Error: 500", "claude_failed"),
                ("claude_failed", None, "claude_failed"),
                ("claude_limit", "Context limit reached · /compact to continue", "claude_limit"),
                ("claude_limit", "input length and `max_tokens` exceed context limit: 9 + 9 > 10",
                 "claude_limit"),
                ("claude_limit", "Image exceeds the size limit", "claude_limit"),
                ("claude_limit", "An image exceeds the dimension limit for many-image requests",
                 "claude_limit"),
                ("claude_limit", "image exceeds 5 MB limit", "claude_limit"),
                ("claude_limit", "The model has reached its context window limit.", "claude_limit"),
                ("claude_limit", "exceeded model token limit", "claude_limit"),
                ("claude_failed", "Prompt is too long", "claude_failed"),
                ("claude_failed", "prompt is too long: 429 tokens > 200 maximum", "claude_failed"),
                ("claude_failed", "Request too large.", "claude_failed"),
                ("claude_failed", "Extra usage is required for long context", "claude_failed"),
                ("claude_failed", "Usage credits are required for long context", "claude_failed"),
                ("claude_failed", "API Error: Claude Code is unable to respond to this request, "
                                  "which appears to violate our Usage Policy", "claude_failed")):
            for answers in self.runs(fail(code, detail)):
                self.assertEqual(self.failed(*answers, pieces=self.PIECES), wanted)

    def test_claude_stopped_is_interrupted(self):
        for answers in self.runs(dict(fail("claude_failed", None), stopped=True)):
            with self.assertRaises(clean.Interrupted):
                self.make(*answers, pieces=self.PIECES)
            self.assertEqual(self.claude.answers, [])

    def test_http_errors(self):
        for code in ("http_404", "private_address", "timeout", "network", "http_503"):
            self.site[URL] = FetchError(code)
            self.assertEqual(self.failed(), code)

    def test_a_page_without_text(self):
        self.claude = Claude()
        self.site[URL] = b"<html><body></body></html>"
        with self.assertRaises(clean.Failed) as caught:
            self.whole()
        self.assertEqual(caught.exception.code, "no_article")

    def test_known_pages(self):
        asked = []
        for address in (SITE + "articolo", SITE + "ufficiale"):
            with self.assertRaises(clean.Known):
                self.make(pieces=self.PIECES, canonical=SITE + "ufficiale",
                          known=lambda url: asked.append(url) or url == address)
        # first the address the answer came from, cleaned, then the page's own
        self.assertEqual(asked, [SITE + "articolo"] * 2 + [SITE + "ufficiale"])
        self.assertEqual([url for url, _ in self.asked], [URL, URL])  # no picture


if __name__ == "__main__":
    unittest.main()
