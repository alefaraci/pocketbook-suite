"""An article's text and photo come only from the bytes `fetch` downloaded: no test here
reaches the network, and none of the pages is trusted."""
import os
import socket
import tempfile
import unittest
from unittest import mock

from news import extract

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "news_fixtures")
URL = "https://www.esempio.it/economia/2026/12/15/bce-tassi-fermi"
FIELDS = {"title", "paragraphs", "text", "photo"}
PARAGRAPHS = [
    "La Banca centrale europea ha lasciato fermi i tassi di interesse per la terza riunione di "
    "fila: il tasso sui depositi resta al due per cento, come si aspettavano quasi tutti gli "
    "economisti sentiti nei giorni scorsi.",
    "La presidente ha detto in conferenza stampa che l'inflazione nell'area dell'euro è vicina "
    "all'obiettivo e che i dati di novembre confermano un rallentamento dei prezzi, soprattutto "
    "di quelli dell'energia.",
    "I mercati hanno reagito con calma: lo spread tra i titoli di Stato italiani e quelli "
    "tedeschi è rimasto stabile, e la Borsa di Milano ha chiuso la giornata in leggero rialzo "
    "dopo una mattinata incerta.",
]
# Long enough for trafilatura to take it for an article.
BODY = "".join("<p>%s</p>" % p for p in PARAGRAPHS)


def fixture(name):
    with open(os.path.join(FIXTURES, name), "rb") as f:
        return f.read()


def page(head="", body=BODY, charset="utf-8", encoding="utf-8"):
    return ('<!DOCTYPE html><html><head><meta charset="%s"><title>Titolo</title>%s</head>'
            "<body><article>%s</article></body></html>" % (charset, head, body)).encode(encoding)


def meta(key, value, attribute="property"):
    return '<meta %s="%s" content="%s">' % (attribute, key, value)


class ArticleTest(unittest.TestCase):
    def test_the_article_of_the_fixture(self):
        result = extract.article(fixture("articolo.html"), URL)
        self.assertEqual(set(result), FIELDS)
        self.assertEqual(result["title"], "La Bce lascia i tassi fermi")
        self.assertEqual(result["paragraphs"], PARAGRAPHS)
        self.assertEqual(result["text"], "\n\n".join(PARAGRAPHS))
        for unwanted in ("Iscriviti", "Leggi anche", "http", "Pubblicità", "offerta", "Privacy",
                         "Prima pagina", "script"):
            self.assertNotIn(unwanted, result["text"])

    def test_the_photo_is_og_image_made_whole(self):
        result = extract.article(fixture("articolo.html"), URL)
        self.assertEqual(result["photo"], "https://www.esempio.it/immagini/2026/12/bce-apertura.jpg")

    def test_a_page_without_an_article(self):
        # A site's front page: titles that are links, and pictures in the body only.
        result = extract.article(fixture("sito.html"), "https://www.sito.it/")
        self.assertEqual(result, {"title": "Sito: le notizie di oggi", "paragraphs": [], "text": "",
                                  "photo": None})

    def test_nothing_usable(self):
        for body in (b"", b"\x00\xff" * 50, b"<html", "solo testo, è tutto".encode("utf-8"), None,
                     "<p>x</p>"):
            result = extract.article(body, URL)
            self.assertEqual(result["paragraphs"], [], body)
            self.assertEqual(result["text"], "", body)
            self.assertIsNone(result["photo"], body)

    def test_the_title(self):
        self.assertEqual(extract.article(page(), URL)["title"], "Titolo")
        self.assertEqual(extract.article(page(meta("og:title", "Tassi &quot;fermi&quot; &amp; altro")),
                                         URL)["title"], 'Tassi "fermi" & altro')
        self.assertEqual(extract.article(page(meta("og:title", "  Uno\n\tdue  ")), URL)["title"],
                         "Uno due")
        no_title = b"<html><body><article>" + BODY.encode("utf-8") + b"</article></body></html>"
        self.assertIsNone(extract.article(no_title, URL)["title"])

    def test_a_heading_with_the_title_is_not_a_paragraph(self):
        body = "<h1>La Bce lascia i tassi fermi</h1>" + BODY
        result = extract.article(page(meta("og:title", "La Bce lascia i tassi fermi"), body), URL)
        self.assertEqual(result["paragraphs"], PARAGRAPHS)

    def test_the_hour_before_the_title_is_taken_off(self):
        wanted = "La Bce lascia i tassi fermi"
        self.assertEqual(extract.article(page(meta("og:title", "20:13" + wanted)), URL)["title"],
                         wanted)
        head = "<title>20:13 | %s</title>" % wanted
        html = page().replace(b"<title>Titolo</title>", head.encode("utf-8"))
        self.assertEqual(extract.article(html, URL)["title"], wanted)

    def test_a_heading_with_the_title_is_not_a_paragraph_whichever_has_the_hour(self):
        bare = "La Bce lascia i tassi fermi"
        for title in (bare, "20:13" + bare):
            for heading in (bare, "20:13" + bare, "20:13 " + bare.upper()):
                with self.subTest(title=title, heading=heading):
                    result = extract.article(
                        page(meta("og:title", title), "<h1>%s</h1>%s" % (heading, BODY)), URL)
                    self.assertEqual(result["title"], bare)
                    self.assertEqual(result["paragraphs"], PARAGRAPHS)

    def test_html_and_quotes_in_the_text_come_out_as_plain_text(self):
        body = BODY + ("<p>Il ministro ha scritto &lt;b&gt;«basta»&lt;/b&gt; e poi \"vedremo\" &amp; "
                       "<b>nient'altro</b>, in una nota di poche righe diffusa nel pomeriggio.</p>")
        text = extract.article(page(body=body), URL)["text"]
        self.assertIn("Il ministro ha scritto <b>«basta»</b> e poi \"vedremo\" & nient'altro,", text)

    def test_paragraphs_have_no_runs_of_white_space(self):
        body = "<p>Uno   due  tre\tquattro<br>cinque " + "parole " * 40 + "</p>" + BODY
        for paragraph in extract.article(page(body=body), URL)["paragraphs"]:
            self.assertEqual(paragraph, " ".join(paragraph.split()))
            self.assertTrue(paragraph)


class PhotoTest(unittest.TestCase):
    def photo(self, head, url=URL):
        return extract.article(page(head), url)["photo"]

    def test_og_image_first_then_twitter_image(self):
        self.assertEqual(self.photo(meta("twitter:image", "https://s.it/t.jpg", "name")
                                    + meta("og:image", "https://s.it/o.jpg")), "https://s.it/o.jpg")
        self.assertEqual(self.photo(meta("twitter:image", "https://s.it/t.jpg", "name")),
                         "https://s.it/t.jpg")
        self.assertEqual(self.photo(meta("twitter:image", "https://s.it/t.jpg")),
                         "https://s.it/t.jpg")
        self.assertEqual(self.photo(meta("OG:Image", "https://s.it/o.jpg", "name")),
                         "https://s.it/o.jpg")

    def test_relative_addresses_are_made_whole(self):
        self.assertEqual(self.photo(meta("og:image", "foto/a.jpg")),
                         "https://www.esempio.it/economia/2026/12/15/foto/a.jpg")
        self.assertEqual(self.photo(meta("og:image", "//cdn.esempio.it/a.jpg?utm_source=x&w=1")),
                         "https://cdn.esempio.it/a.jpg?w=1")

    def test_only_whole_http_addresses(self):
        for value in ("javascript:alert(1)", "data:image/png;base64,iVBORw0KGgo=",
                      "file:///etc/passwd", "ftp://s.it/a.jpg", "", "   ", "#",
                      "https://utente:pw@s.it/a.jpg"):
            self.assertIsNone(self.photo(meta("og:image", value)), value)
        # A relative address with nothing to make it whole against.
        self.assertIsNone(self.photo(meta("og:image", "/a.jpg"), url=""))
        self.assertIsNone(self.photo(meta("og:image", "/a.jpg"), url="file:///etc/"))

    def test_an_unusable_og_image_gives_way_to_the_next(self):
        head = (meta("og:image", "javascript:alert(1)") + meta("og:image", "/b.jpg")
                + meta("twitter:image", "https://s.it/t.jpg", "name"))
        self.assertEqual(self.photo(head), "https://www.esempio.it/b.jpg")
        head = meta("og:image", "data:image/png;base64,x") + meta("twitter:image", "/t.jpg", "name")
        self.assertEqual(self.photo(head), "https://www.esempio.it/t.jpg")

    def test_never_from_the_body_of_the_page(self):
        body = '<img src="/foto.jpg"><meta itemprop="image" content="/x.jpg">' + BODY
        head = '<link rel="image_src" href="/l.jpg">' + meta("og:image:alt", "/alt.jpg")
        self.assertIsNone(extract.article(page(head, body), URL)["photo"])


class HostilePageTest(unittest.TestCase):
    def test_bytes_that_name_a_file_are_not_opened(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "articolo.html")
            with open(path, "wb") as f:
                f.write(fixture("articolo.html"))
            written = extract.article(fixture("articolo.html"), URL)["paragraphs"]
            self.assertTrue(written)
            for body in (path.encode("utf-8"), ("file://" + path).encode("utf-8")):
                result = extract.article(body, URL)
                # The bytes are read as a page of one line, which is its only text if it has
                # any (trafilatura keeps a short path and drops a long one, so what comes
                # out depends on where the system puts its temporary folders): never
                # anything of the file they name.
                self.assertIn(result["paragraphs"], ([], [body.decode("utf-8")]), body)
                self.assertFalse(set(result["paragraphs"]) & set(written), body)
                self.assertIsNone(result["title"], body)
                self.assertIsNone(result["photo"], body)

    def test_bytes_that_are_an_address_are_not_fetched(self):
        with mock.patch.object(socket, "getaddrinfo") as lookup, \
                mock.patch.object(socket.socket, "connect") as connect:
            result = extract.article(b"https://www.esempio.it/economia/2026/12/15/bce", URL)
        self.assertEqual(result["text"], "")
        lookup.assert_not_called()
        connect.assert_not_called()

    def test_declared_charsets(self):
        latin = page(charset="iso-8859-1", encoding="latin-1")
        self.assertEqual(extract.article(latin, URL)["paragraphs"], PARAGRAPHS)
        http_equiv = page(charset="x").replace(
            b'<meta charset="x">', b'<meta http-equiv="Content-Type" content="text/html; charset=windows-1252">')
        self.assertEqual(extract.article(http_equiv.decode("utf-8").encode("cp1252"), URL)["paragraphs"],
                         PARAGRAPHS)
        # Not UTF-8, and nothing declared: Windows-1252, as browsers do.
        bare = page().replace(b'<meta charset="utf-8">', b"").decode("utf-8").encode("cp1252")
        self.assertEqual(extract.article(bare, URL)["paragraphs"], PARAGRAPHS)
        # UTF-8 wins over a declaration that does not fit the bytes.
        self.assertEqual(extract.article(page(charset="iso-8859-1"), URL)["paragraphs"], PARAGRAPHS)

    def test_latin_1_is_read_as_windows_1252_and_a_stray_byte_spoils_nothing(self):
        quoted = BODY.replace("</p>", " Il ministro: “non c’è fretta” – e basta.</p>", 1)
        latin = page(charset="iso-8859-1", encoding="cp1252", body=quoted)
        self.assertIn("“non c’è fretta” – e basta.", extract.article(latin, URL)["text"])
        stray = page(body=BODY).replace(b"</article>", b"<p>citt\xe0</p></article>")
        result = extract.article(stray, URL)
        self.assertEqual(result["paragraphs"][:len(PARAGRAPHS)], PARAGRAPHS)
        self.assertNotIn("Ã", result["text"])

    def test_hostile_charsets(self):
        for charset in ("undefined", "idna", "punycode", "utf-7", "rot13", "base64", "zlib",
                        "unicode_escape", "nessuno", "utf-16"):
            body = page(charset=charset, encoding="latin-1", body=BODY * 30)
            result = extract.article(body, URL)
            self.assertTrue(result["text"], charset)
            self.assertIn("Banca centrale europea", result["text"], charset)

    def test_malformed_huge_and_deeply_nested_pages(self):
        pages = [
            b"<html><body>" + b"<div>" * 100_000 + BODY.encode("utf-8") + b"</div>" * 100_000,
            b"<html><body>" + b"<div><span>" * 100_000,
            b"<html><head><!--" + b"x" * 1_000_000,
            b"<html>" + b"<" * 1_000_000,
            b"<html><body><p a='" + b"x" * 1_000_000,
            b"<html><head>" + meta("og:image", "javascript:x").encode("ascii") * 20_000,
            b"<html><body><table><tr><td>" * 20_000,
            b"\x1f\x8b\x08" + b"\x00" * 1000,  # gzip's magic number: not unpacked
            # Markup older versions of html.parser raised on, or scanned in quadratic time.
            b"<html><head><![foo bar[" + b"x" * 100_000,
            b"<html><head><![ x" + b"<a x='" * 20_000,
            b"<html><head><!x" * 20_000,
            b"<html><head><?x" * 20_000,
            b"<html><head></" * 20_000,
            b"<html><head><![CDATA[" + b"x" * 100_000,
            b"<html><head><a x='" * 20_000,
        ]
        for body in pages:
            result = extract.article(body, URL)
            self.assertEqual(set(result), FIELDS)
            self.assertIsInstance(result["text"], str)
            self.assertIsNone(result["photo"])

    def test_an_error_inside_html_parser_is_no_title_and_no_photo(self):
        with mock.patch.object(extract._Head, "feed", side_effect=AssertionError("<![")):
            result = extract.article(fixture("articolo.html"), URL)
        self.assertIsNone(result["title"])
        self.assertIsNone(result["photo"])
        # The text comes from trafilatura, which does not depend on it; with no title known,
        # the heading stays.
        self.assertEqual(result["paragraphs"], ["La Bce lascia i tassi fermi"] + PARAGRAPHS)

    def test_only_the_beginning_of_the_page_is_searched_for_title_and_photo(self):
        self.assertEqual(extract.HEAD_ZONE, 512 * 1024)
        filler = "<p>è</p>" * (extract.HEAD_ZONE // len("<p>è</p>".encode("utf-8")) + 1000)
        after = (meta("og:image", "/dopo.jpg") + meta("og:title", "Dopo")).encode("ascii")
        for pad in range(len("<p>è</p>".encode("utf-8"))):  # until the cut splits an "è"
            body = page(meta("og:image", "/prima.jpg"), BODY + " " * pad + filler)
            body = body.replace(b"</body>", after + b"</body>")
            if body[extract.HEAD_ZONE - 1:extract.HEAD_ZONE] == "è".encode("utf-8")[:1]:
                break
        else:
            self.fail("no cut inside an è")
        self.assertGreater(len(body), extract.HEAD_ZONE + 1000)
        fed = []
        real_feed = extract._Head.feed
        def feed(parser, text):
            fed.append(text)
            return real_feed(parser, text)
        with mock.patch.object(extract._Head, "feed", feed):
            result = extract.article(body, URL)
        self.assertEqual(result["photo"], "https://www.esempio.it/prima.jpg")
        self.assertEqual(result["title"], "Titolo")
        self.assertEqual(len(fed), 1)
        self.assertLessEqual(len(fed[0].encode("utf-8")), extract.HEAD_ZONE + 3)  # + one "�"
        self.assertNotIn("dopo.jpg", fed[0])
        # The cut, in the middle of an "è", leaves the rest of the page as it was.
        self.assertEqual(result["paragraphs"][:3], PARAGRAPHS)

    def test_an_error_inside_trafilatura_is_no_article(self):
        with mock.patch("trafilatura.extract", side_effect=RecursionError("deep")):
            result = extract.article(fixture("articolo.html"), URL)
        self.assertEqual(result["paragraphs"], [])
        self.assertEqual(result["text"], "")
        # The photo and the title come from the page's head, not from trafilatura.
        self.assertEqual(result["photo"], "https://www.esempio.it/immagini/2026/12/bce-apertura.jpg")


if __name__ == "__main__":
    unittest.main()
