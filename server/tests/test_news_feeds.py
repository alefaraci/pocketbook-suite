"""Feeds and pages are read from bytes only: no test here reaches the network, and `collect`
downloads through the `get` it is given, which here is a dictionary of answers."""
import calendar
import hashlib
import os
import tempfile
import unittest
from unittest import mock

from news import feeds
from news.fetch import FetchError, Response

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "news_fixtures")
NOW = calendar.timegm((2026, 12, 15, 12, 0, 0))
CONFIG = {"window_hours": 24, "max_per_source": 30,
          "user_agent": "Mozilla/5.0 (compatible; NewsReader/1.0)"}
FIELDS = {"id", "source", "outlet", "lang", "hint", "own", "url", "title", "summary", "time"}


def fixture(name):
    with open(os.path.join(FIXTURES, name), "rb") as f:
        return f.read()


def utc(*when):
    return calendar.timegm(when + (0,) * (6 - len(when)))


def source(id="esempio", url="https://www.esempio.it/feed/", kind="feed", **more):
    out = {"id": id, "name": id.capitalize(), "url": url, "kind": kind, "lang": "it",
           "theme": "economia", "own": False, "on": True}
    out.update(more)
    return out


def rss(items):
    """An RSS feed of (title, link, date) items."""
    body = "".join("<item><title>%s</title><link>%s</link><pubDate>%s</pubDate></item>" % item
                   for item in items)
    return ('<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>T</title>'
            "%s</channel></rss>" % body).encode("utf-8")


class CleanUrlTest(unittest.TestCase):
    def test_the_example_of_the_plan(self):
        self.assertEqual(feeds.clean_url("/a?utm_source=x&id=3#top", "https://s.it/"),
                         "https://s.it/a?id=3")

    def test_tracking_parameters_go_and_the_others_stay_as_written(self):
        self.assertEqual(
            feeds.clean_url("https://s.it/a?UTM_Medium=x&fbclid=1&q=caff%C3%A8+latte&gclid=2&p=",
                            None),
            "https://s.it/a?q=caff%C3%A8+latte&p=")
        self.assertEqual(feeds.clean_url("https://s.it/a?utm_source=x&fbclid=y", ""), "https://s.it/a")

    def test_relative_addresses_are_made_whole(self):
        self.assertEqual(feeds.clean_url("b/c", "https://s.it/a/"), "https://s.it/a/b/c")
        self.assertEqual(feeds.clean_url("//altro.it/x", "https://s.it/"), "https://altro.it/x")
        self.assertEqual(feeds.clean_url("  https://S.IT/x  ", None), "https://s.it/x")
        self.assertEqual(feeds.clean_url("https://s.it", None), "https://s.it/")

    def test_only_whole_http_addresses(self):
        for url in ("javascript:alert(1)", "file:///etc/passwd", "mailto:a@s.it", "data:text/html,x",
                    "ftp://s.it/x", "", "   ", "#top", "/relativo", "https://", "http://:80/x",
                    "https://utente:pw@s.it/x", "https://s.it/a b", "https://s.it/a\nb",
                    "http://[::1/x", "https://s.it:porta/", None, 42, "https://s.it/" + "a" * 2100):
            self.assertIsNone(feeds.clean_url(url, None), url)
        # A base that is not http does not make a relative address whole.
        self.assertIsNone(feeds.clean_url("/a", "file:///etc/"))
        self.assertIsNone(feeds.clean_url("#top", "https://s.it/pagina"))


class EntriesTest(unittest.TestCase):
    def test_rss(self):
        items = feeds.entries(source(), fixture("feed-rss.xml"), NOW, CONFIG)
        self.assertEqual([item["url"] for item in items], [
            "https://www.esempio.it/economia/bce-tassi-fermi",
            "https://www.esempio.it/scienza/nuovo-telescopio-in-cile",
            "https://www.esempio.it/cronaca/sciopero-dei-treni-venerdi",
        ])  # the most recent first
        first = items[0]
        self.assertEqual(first, {
            "id": hashlib.sha256(first["url"].encode("utf-8")).hexdigest()[:16],
            "source": "esempio", "outlet": "Esempio", "lang": "it", "hint": "economia",
            "own": False, "url": "https://www.esempio.it/economia/bce-tassi-fermi",
            "title": "La Bce lascia i tassi fermi",
            "summary": "La banca centrale ha deciso oggi di non toccare i tassi.",
            "time": utc(2026, 12, 15, 9, 30)})
        self.assertEqual([item["time"] for item in items[1:]],
                         [utc(2026, 12, 15, 8), utc(2026, 12, 14, 18)])
        self.assertEqual(items[2]["title"], "Sciopero dei treni venerdì")
        long = items[1]["summary"]
        self.assertTrue(long.startswith("Il telescopio più grande del mondo vede la prima luce"))
        self.assertLessEqual(len(long), 300)
        self.assertNotIn("  ", long)
        self.assertNotIn("\n", long)

    def test_atom(self):
        src = source("spazio", "https://www.spazio.it/atom.xml", theme=None, own=True, lang="en")
        items = feeds.entries(src, fixture("feed-atom.xml"), NOW, CONFIG)
        self.assertEqual(len(items), 2)
        launch, comet = items
        self.assertEqual(launch["url"], "https://www.spazio.it/notizie/lancio-riuscito-ariane-6")
        self.assertEqual(launch["title"], "Lancio riuscito per Ariane 6")
        self.assertEqual(launch["summary"], "Il razzo europeo ha portato in orbita due satelliti.")
        self.assertEqual(launch["time"], utc(2026, 12, 15, 7))  # published, not updated
        self.assertEqual(comet["time"], utc(2026, 12, 15, 4))  # updated, when not published
        self.assertEqual(comet["summary"], "Si vedrà a sud-ovest dopo il tramonto.")
        self.assertEqual((launch["hint"], launch["own"], launch["lang"]), (None, True, "en"))
        self.assertEqual(set(launch), FIELDS)

    def test_relative_links_follow_the_address_the_feed_came_from(self):
        src = source("spazio", "https://vecchio.example/atom.xml")
        items = feeds.entries(src, fixture("feed-atom.xml"), NOW, CONFIG,
                              base_url="https://www.spazio.it/atom.xml")
        self.assertEqual(items[0]["url"], "https://www.spazio.it/notizie/lancio-riuscito-ariane-6")
        items = feeds.entries(src, fixture("feed-atom.xml"), NOW, CONFIG)
        self.assertEqual(items[0]["url"], "https://vecchio.example/notizie/lancio-riuscito-ariane-6")

    def test_a_badly_made_feed(self):
        src = source("strano", "https://www.strano.it/feed/")
        items = feeds.entries(src, fixture("feed-strano.xml"), NOW, CONFIG)
        by_url = {item["url"]: item for item in items}
        self.assertEqual(len(items), len(by_url))  # the same article twice is there once
        self.assertEqual(set(by_url), {
            "https://www.strano.it/2026/12/15/notizia-senza-data",  # relative link made whole
            "https://www.strano.it/2026/12/15/borse-in-rialzo",
            "https://www.strano.it/2026/12/15/doppione",
            "https://www.strano.it/2026/12/31/notizia-dal-futuro",
            "https://www.strano.it/2026/12/15/data-sbagliata",
        })  # not the old one, not javascript: or file:, not without link or title
        self.assertEqual(by_url["https://www.strano.it/2026/12/15/notizia-senza-data"]["time"], NOW)
        self.assertEqual(by_url["https://www.strano.it/2026/12/15/data-sbagliata"]["time"], NOW)
        self.assertEqual(by_url["https://www.strano.it/2026/12/31/notizia-dal-futuro"]["time"], NOW)
        markets = by_url["https://www.strano.it/2026/12/15/borse-in-rialzo"]
        self.assertEqual(markets["title"], "Borse & mercati in rialzo")
        self.assertEqual(markets["summary"], "Milano chiude a +1,2%")
        self.assertEqual(markets["time"], utc(2026, 12, 15, 11))
        self.assertEqual(by_url["https://www.strano.it/2026/12/15/doppione"]["summary"],
                         "La prima copia.")
        for item in items:
            for field in ("title", "summary"):
                self.assertNotIn("<", item[field])
                self.assertNotIn("&amp;", item[field])

    def test_only_the_window(self):
        items = feeds.entries(source(), rss([
            ("Dentro per un minuto", "https://s.it/a", "Mon, 14 Dec 2026 12:01:00 GMT"),
            ("Fuori per un minuto", "https://s.it/b", "Mon, 14 Dec 2026 11:59:00 GMT"),
        ]), NOW, CONFIG)
        self.assertEqual([item["url"] for item in items], ["https://s.it/a"])
        items = feeds.entries(source(), rss([
            ("Tre ore fa", "https://s.it/a", "Tue, 15 Dec 2026 09:00:00 GMT"),
            ("Cinque ore fa", "https://s.it/b", "Tue, 15 Dec 2026 07:00:00 GMT"),
        ]), NOW, dict(CONFIG, window_hours=4))
        self.assertEqual([item["url"] for item in items], ["https://s.it/a"])

    def test_at_most_max_per_source_the_most_recent(self):
        body = rss([("Notizia numero %d" % i, "https://s.it/n/%d" % i,
                     "Tue, 15 Dec 2026 %02d:%02d:00 GMT" % (i // 60, i % 60)) for i in range(40)])
        items = feeds.entries(source(), body, NOW, CONFIG)
        self.assertEqual(len(items), 30)
        self.assertEqual([item["url"] for item in items],
                         ["https://s.it/n/%d" % i for i in range(39, 9, -1)])
        self.assertEqual(len(feeds.entries(source(), body, NOW, dict(CONFIG, max_per_source=5))), 5)

    def test_duplicates_are_counted_once_before_the_limit(self):
        body = rss([("Notizia %d" % (i // 2), "https://s.it/n/%d?utm_source=x" % (i // 2),
                     "Tue, 15 Dec 2026 10:%02d:00 GMT" % i) for i in range(10)])
        items = feeds.entries(source(), body, NOW, dict(CONFIG, max_per_source=4))
        self.assertEqual([item["url"] for item in items],
                         ["https://s.it/n/4", "https://s.it/n/3", "https://s.it/n/2", "https://s.it/n/1"])

    def test_a_long_title_is_cut(self):
        items = feeds.entries(source(), rss([("parola " * 200, "https://s.it/a",
                                              "Tue, 15 Dec 2026 10:00:00 GMT")]), NOW, CONFIG)
        self.assertLessEqual(len(items[0]["title"]), 300)
        self.assertTrue(items[0]["title"].startswith("parola parola"))

    def test_the_hour_before_a_title_is_taken_off(self):
        day = "Tue, 15 Dec 2026 10:00:00 GMT"
        items = feeds.entries(source(), rss([
            ("20:13Quattro stati fanno causa", "https://s.it/a", day),
            ("20:30, la finale si gioca a Roma", "https://s.it/b", day),
            ("20:13" + "Parola " * 60, "https://s.it/c", day)]), NOW, CONFIG)
        self.assertEqual([item["title"] for item in items[:2]],
                         ["Quattro stati fanno causa", "20:30, la finale si gioca a Roma"])
        # Taken off before the title is cut: the hour takes no room.
        self.assertEqual(items[2]["title"], " ".join(["Parola"] * 42) + "…")
        self.assertEqual(items[0]["id"], hashlib.sha256(b"https://s.it/a").hexdigest()[:16])

    def test_a_page_is_not_a_feed(self):
        for body in (fixture("sito.html"), b"", b"{\"items\": []}", b"\x00\xff\xfe nonsense",
                     b"just some words"):
            with self.assertRaises(feeds.NotAFeed, msg=body[:20]):
                feeds.entries(source(), body, NOW, CONFIG)

    def test_an_empty_feed_is_a_feed(self):
        self.assertEqual(feeds.entries(source(), rss([]), NOW, CONFIG), [])

    def test_the_body_is_never_taken_for_a_file_name(self):
        # feedparser opens a file when it is handed bytes that name one: a site answering
        # with the path of a file on the server must not make it read that file.
        with tempfile.NamedTemporaryFile(suffix=".xml", delete=False) as f:
            f.write(rss([("Dal disco del server", "https://s.it/segreto",
                          "Tue, 15 Dec 2026 10:00:00 GMT")]))
        self.addCleanup(os.unlink, f.name)
        with self.assertRaises(feeds.NotAFeed):
            feeds.entries(source(), f.name.encode(), NOW, CONFIG)

    def test_hostile_feeds_do_not_raise(self):
        laughs = ('<?xml version="1.0"?><!DOCTYPE rss [<!ENTITY a "aaaaaaaaaa">'
                  + "".join('<!ENTITY %s "%s">' % (chr(98 + i), ("&%s;" % chr(97 + i)) * 10)
                            for i in range(9))
                  + ']><rss version="2.0"><channel><item><title>Risata &j;</title>'
                  "<link>https://s.it/risata</link></item></channel></rss>").encode()
        outside = (b'<?xml version="1.0"?><!DOCTYPE rss [<!ENTITY x SYSTEM "file:///etc/passwd">]>'
                   b'<rss version="2.0"><channel><item><title>Fuori &x; qui</title>'
                   b"<link>https://s.it/fuori</link></item></channel></rss>")
        wrong_encoding = ('<?xml version="1.0" encoding="utf-16"?><rss version="2.0"><channel>'
                          "<item><title>Perché sì</title><link>https://s.it/a</link></item>"
                          "</channel></rss>").encode("utf-8")
        latin = ('<?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel>'
                 "<item><title>Perché sì</title><link>https://s.it/b</link></item>"
                 "</channel></rss>").encode("latin-1")
        cut = fixture("feed-rss.xml")[:700]
        deep = b'<rss version="2.0"><channel><item><title>' + b"<b>" * 50_000 + b"x"
        no_codec = b'<?xml version="1.0" encoding="no-such-codec"?><rss/>'
        expected = [
            (laughs, [("https://s.it/risata", "Risata &j;")]),  # the bomb is not expanded
            (outside, [("https://s.it/fuori", "Fuori qui")]),  # the file is not read
            (wrong_encoding, [("https://s.it/a", "Perché sì")]),
            (latin, [("https://s.it/b", "Perché sì")]),
            (cut, [("https://www.esempio.it/economia/bce-tassi-fermi", "La Bce lascia i tassi fermi"),
                   ("https://www.esempio.it/cronaca/sciopero-dei-treni-venerdi",
                    "Sciopero dei treni venerdì")]),
            (deep, []),  # an item with no link
            (no_codec, []),
        ]
        for body, pairs in expected:
            items = feeds.entries(source(), body, NOW, CONFIG)
            self.assertEqual([(item["url"], item["title"]) for item in items], pairs, body[:60])
            for item in items:
                self.assertEqual(set(item), FIELDS)


class LinksTest(unittest.TestCase):
    BASE = "https://www.sito.it/"

    def links(self, seen=(), **config):
        src = source("sito", self.BASE, kind="site", theme=None)
        return feeds.links(src, fixture("sito.html"), self.BASE, set(seen), NOW,
                           dict(CONFIG, **config))

    def test_the_articles_of_the_same_site(self):
        items = self.links(seen={"https://www.sito.it/2026/12/14/gia-vista-ieri-sul-sito"})
        self.assertEqual([(item["url"], item["title"]) for item in items], [
            ("https://www.sito.it/2026/12/15/il-governo-approva-la-manovra",
             "Il governo approva la manovra di bilancio"),
            ("https://www.sito.it/esteri/elezioni-in-francia-risultati.html",
             "Elezioni in Francia, i risultati del primo turno"),
            ("https://roma.sito.it/cronaca/nuova-linea-della-metro-c",
             "Roma, apre la nuova linea della metro C"),
            ("https://sito.it/economia/borsa-chiude-in-rialzo", "La Borsa di Milano chiude in rialzo"),
            ("https://www.sito.it/scuola/scuola-e-universita-cosa-cambia?id=7",
             "Scuola & università: cosa cambia dal 2027"),
        ])
        for item in items:
            self.assertEqual(set(item), FIELDS)
            self.assertEqual((item["summary"], item["time"], item["source"], item["outlet"]),
                             ("", NOW, "sito", "Sito"))

    def test_the_hour_before_a_title_is_taken_off(self):
        # As a page of latest news has it: the hour and the title in two elements of one link.
        body = ('<a href="/2026/12/15/uno"><span>20:13</span><h3>Quattro stati degli Stati Uniti '
                'hanno fatto causa</h3></a>'
                '<a href="/2026/12/15/due"><span>20:05</span><h3>Il Papa torna a Roma</h3></a>'
                '<a href="/2026/12/15/tre"><span>19:58</span><h3>Meteo</h3></a>').encode("utf-8")
        src = source("sito", self.BASE, kind="site")
        # What is taken for an article is decided on all the text of the link, hour included.
        self.assertEqual([item["title"] for item in
                          feeds.links(src, body, self.BASE, set(), NOW, CONFIG)],
                         ["Quattro stati degli Stati Uniti hanno fatto causa",
                          "Il Papa torna a Roma"])

    def test_what_was_seen_before_is_left_out(self):
        urls = [item["url"] for item in self.links()]
        self.assertIn("https://www.sito.it/2026/12/14/gia-vista-ieri-sul-sito", urls)
        self.assertEqual(self.links(seen=urls), [])

    def test_at_most_max_per_source(self):
        self.assertEqual(len(self.links(max_per_source=2)), 2)

    def test_a_page_of_nothing(self):
        src = source("sito", self.BASE, kind="site")
        for body in (b"", b"\x00\xff", b"<a href='/2026/12/15/x-y-z'>" + b"<b>" * 50_000,
                     fixture("feed-rss.xml")):
            self.assertEqual(feeds.links(src, body, self.BASE, set(), NOW, CONFIG), [])

    def test_the_declared_charset_is_used(self):
        body = ('<html><head><meta charset="windows-1252"></head><body>'
                '<a href="/2026/12/15/perche-cosi">Perché il governo ha deciso così</a>'
                "</body></html>").encode("cp1252")
        src = source("sito", self.BASE, kind="site")
        items = feeds.links(src, body, self.BASE, set(), NOW, CONFIG)
        self.assertEqual(items[0]["title"], "Perché il governo ha deciso così")

    def test_a_charset_that_cannot_be_used_falls_back_to_utf8(self):
        # Unknown names, names Python knows but cannot decode with "replace", and codecs
        # that are not for text: none of them raises, in links or in feed_links.
        src = source("sito", self.BASE, kind="site")
        for charset in ("undefined", "idna", "punycode", "utf-7", "base64", "rot13", "zlib",
                        "no-such-codec"):
            body = ('<meta charset="%s"><link rel="alternate" type="application/rss+xml" '
                    'href="/feed/"><a href="/2026/12/15/perche-cosi">Perché il governo ha deciso '
                    "così</a>" % charset).encode("utf-8")
            items = feeds.links(src, body, self.BASE, set(), NOW, CONFIG)
            self.assertEqual([item["title"] for item in items],
                             ["Perché il governo ha deciso così"], charset)
            self.assertEqual(feeds.feed_links(body, self.BASE), ["https://www.sito.it/feed/"], charset)


class DecodeTest(unittest.TestCase):
    """A page's bytes as text: the one function `links`, `feed_links` and `extract` share."""

    TEXT = "Perché il governo ha deciso così: più città, più università, già da lunedì."

    def page(self, charset, text=TEXT, encoding="utf-8"):
        meta = '<meta charset="%s">' % charset if charset else ""
        return ("<html><head>%s</head><body><p>" % meta).encode("ascii") + (
            text.encode(encoding) if isinstance(text, str) else text) + b"</p></body></html>"

    def test_utf8_whatever_the_page_declares(self):
        for charset in (None, "utf-8", "iso-8859-1", "windows-1252", "shift_jis", "punycode"):
            text, encoding = feeds.decode(self.page(charset))
            self.assertEqual(encoding, "utf-8", charset)
            self.assertIn(self.TEXT, text)
        self.assertEqual(feeds.decode(b""), ("", "utf-8"))
        self.assertEqual(feeds.decode(b"solo ascii"), ("solo ascii", "utf-8"))

    def test_a_stray_byte_does_not_spoil_a_page_in_utf8(self):
        # One byte that is not UTF-8 (a cut character, a pasted Windows quote) in a page
        # of accented letters: every other letter is read as it is.
        for stray in (b"\x93", b"\xe8", b"\xc3", b"\xff"):
            for charset in (None, "utf-8", "iso-8859-1"):
                body = self.page(charset, self.TEXT.encode("utf-8") + b" citt" + stray + b" fine")
                text, encoding = feeds.decode(body)
                self.assertEqual(encoding, "utf-8", (stray, charset))
                self.assertIn(self.TEXT + " citt\ufffd fine", text)
                self.assertNotIn("Ã", text)

    def test_a_page_that_is_not_utf8_is_not_read_as_utf8(self):
        for charset in (None, "windows-1252", "iso-8859-15", "utf-8"):
            text, encoding = feeds.decode(self.page(charset, encoding="cp1252"))
            self.assertEqual(encoding, {"utf-8": "utf-8", "iso-8859-15": "iso8859-15"}.get(
                charset, "cp1252"), charset)
            self.assertEqual(self.TEXT in text, charset != "utf-8", charset)
        # one accented letter in a long page of plain letters: Windows-1252, not a stray byte
        text, encoding = feeds.decode(self.page(None, "parole " * 5000 + "è", "cp1252"))
        self.assertEqual((encoding, text.count("è"), text.count("\ufffd")), ("cp1252", 1, 0))
        # a real "\ufffd" written in the page is a character like the others, not a broken byte
        real = ("\ufffd" * 8).encode("utf-8")
        self.assertEqual(feeds.decode(self.page(None, real + b" citt\xe8"))[1], "utf-8")
        self.assertEqual(feeds.decode(self.page(None, real + b" citt\xe8" * 3))[1], "cp1252")

    def test_latin_1_and_ascii_are_read_as_windows_1252(self):
        # As browsers do: the curly quotes and the dash of Windows-1252 are what such a
        # page has in it, and in ISO-8859-1 they are control characters that vanish.
        written = "Il ministro: “Non c’è fretta” – e l’aula applaude, perché così è deciso."
        for charset in ("iso-8859-1", "ISO-8859-1", "latin1", "us-ascii", "ascii", "cp819"):
            text, encoding = feeds.decode(self.page(charset, written, "cp1252"))
            self.assertEqual(encoding, "cp1252", charset)
            self.assertIn(written, text)

    def test_the_other_encodings_of_the_list(self):
        for charset, written, name in (
                ("iso-8859-15", "Costa 12 € al chilo, perché così è deciso dal più alto.", None),
                ("windows-1251", "Привет, мир: это русский текст страницы.", "cp1251"),
                ("koi8-r", "Привет, мир: это русский текст страницы.", "koi8-r"),
                ("shift_jis", "日本語のページです。ニュースの本文。", "shift_jis"),
                ("gbk", "这是一个中文页面的新闻正文内容。", "gbk"),
                ("euc-kr", "한국어 페이지의 뉴스 본문입니다.", "euc_kr")):
            text, encoding = feeds.decode(self.page(charset, written, charset))
            self.assertEqual(encoding, name or "iso8859-15", charset)
            self.assertIn(written, text)
            self.assertIn(encoding, feeds.TEXT_ENCODINGS)

    def test_a_codec_the_page_names_is_never_used(self):
        # Names Python knows that are not text encodings, or take minutes over a page
        # (punycode on 640 kB: 8.6 seconds), or cannot decode at all: Windows-1252 instead.
        body = self.TEXT.encode("cp1252")
        for charset in ("punycode", "idna", "undefined", "utf-7", "utf-16", "utf-32", "rot13",
                        "base64", "hex", "zlib", "bz2", "uu", "quopri", "unicode_escape",
                        "raw_unicode_escape", "mbcs", "oem", "no-such-codec", "x" * 40):
            page = self.page(charset, body)
            with mock.patch.object(feeds.codecs, "lookup", wraps=feeds.codecs.lookup) as lookup:
                text, encoding = feeds.decode(page)
            self.assertEqual((text, encoding), (page.decode("cp1252"), "cp1252"), charset)
            self.assertEqual(lookup.call_count, 1)  # the name was looked up, nothing decoded
            self.assertNotIn(encoding, ("punycode", charset))

    def test_a_page_that_declares_punycode_gives_its_links(self):
        src = source("sito", "https://www.sito.it/", kind="site")
        body = ('<meta charset="punycode"><a href="/2026/12/15/perche-cosi">Perché il governo '
                "ha deciso così</a>").encode("cp1252")
        items = feeds.links(src, body, "https://www.sito.it/", set(), NOW, CONFIG)
        self.assertEqual([item["title"] for item in items], ["Perché il governo ha deciso così"])

    def test_any_bytes_are_text(self):
        for body in (b"\x00\xff" * 50, b"\xff" * 10, bytes(range(256)) * 4, b"\xc3", b"\xe2\x82",
                     b'<meta charset="shift_jis">' + bytes(range(128, 256)),
                     b'<meta charset="utf-8">' + bytes(range(128, 256))):
            text, encoding = feeds.decode(body)
            self.assertIsInstance(text, str)
            self.assertIn(encoding, feeds.TEXT_ENCODINGS)


class FeedLinksTest(unittest.TestCase):
    def test_the_declared_feeds(self):
        self.assertEqual(feeds.feed_links(fixture("sito.html"), "https://www.sito.it/"),
                         ["https://www.sito.it/feed/", "https://www.sito.it/atom.xml"])

    def test_none(self):
        self.assertEqual(feeds.feed_links(b"<html><head></head></html>", "https://s.it/"), [])
        self.assertEqual(feeds.feed_links(b"", "https://s.it/"), [])
        self.assertEqual(feeds.feed_links(
            b'<link rel="alternate" type="application/rss+xml" href="javascript:x()">',
            "https://s.it/"), [])


class FakeGet:
    """Stands in for fetch.get: `answers` maps an address to a Response or a FetchError;
    `calls` lists what was asked."""

    def __init__(self, answers):
        self.answers = answers
        self.calls = []

    def __call__(self, url, user_agent, etag=None, modified=None, **kwargs):
        self.calls.append({"url": url, "user_agent": user_agent, "etag": etag, "modified": modified})
        answer = self.answers[url]
        if isinstance(answer, FetchError):
            raise answer
        return answer

    def urls(self):
        return [call["url"] for call in self.calls]


def ok(url, body, **headers):
    return Response(200, url, headers, body)


class CollectTest(unittest.TestCase):
    RSS = "https://www.esempio.it/feed/"
    ATOM = "https://www.spazio.it/atom.xml"
    SITE = "https://www.sito.it/"

    def sources(self):
        return [source("esempio", self.RSS),
                source("rotta", "https://www.rotta.it/feed/"),
                source("spenta", "https://www.spenta.it/feed/", on=False),
                source("spazio", self.ATOM, theme=None),
                source("sito", self.SITE, kind="site", theme=None)]

    def answers(self):
        return {self.RSS: ok(self.RSS, fixture("feed-rss.xml")),
                "https://www.rotta.it/feed/": FetchError("http_500"),
                self.ATOM: ok(self.ATOM, fixture("feed-atom.xml")),
                self.SITE: ok(self.SITE, fixture("sito.html"))}

    def test_a_failing_source_does_not_stop_the_others(self):
        get = FakeGet(self.answers())
        items, failures, state = feeds.collect(self.sources(), CONFIG, get, {}, NOW)
        self.assertEqual(failures, [{"source": "rotta", "error": "http_500"}])
        counts = {}
        for item in items:
            counts[item["source"]] = counts.get(item["source"], 0) + 1
        self.assertEqual(counts, {"esempio": 3, "spazio": 2, "sito": 5})  # a site's first read
        self.assertEqual([item["source"] for item in items[:3]], ["esempio"] * 3)
        self.assertNotIn("https://www.spenta.it/feed/", get.urls())  # a source that is off
        self.assertEqual(get.urls(), [self.RSS, "https://www.rotta.it/feed/", self.ATOM, self.SITE])
        for call in get.calls:
            self.assertEqual(call["user_agent"], CONFIG["user_agent"])
        self.assertNotIn("rotta", state)  # nothing learned from a failure

    def test_every_failure_code_is_recorded(self):
        srcs = [source("a", "https://a.it/"), source("b", "https://b.it/"),
                source("c", "https://c.it/"), source("d", "https://d.it/", kind="site")]
        get = FakeGet({"https://a.it/": FetchError("private_address"),
                       "https://b.it/": FetchError("too_big"),
                       "https://c.it/": FetchError("timeout"),
                       "https://d.it/": FetchError("bad_url")})
        items, failures, _ = feeds.collect(srcs, CONFIG, get, {}, NOW)
        self.assertEqual(items, [])
        self.assertEqual(failures, [{"source": "a", "error": "private_address"},
                                    {"source": "b", "error": "too_big"},
                                    {"source": "c", "error": "timeout"},
                                    {"source": "d", "error": "bad_url"}])

    def test_a_page_given_as_a_feed(self):
        srcs = [source("finta", self.SITE), source("esempio", self.RSS)]
        get = FakeGet({self.SITE: ok(self.SITE, fixture("sito.html")),
                       self.RSS: ok(self.RSS, fixture("feed-rss.xml"))})
        items, failures, state = feeds.collect(srcs, CONFIG, get, {}, NOW)
        self.assertEqual(failures, [{"source": "finta", "error": "not_a_feed"}])
        self.assertEqual({item["source"] for item in items}, {"esempio"})
        self.assertNotIn("finta", state)

    def test_no_conditional_request_and_the_same_items_again(self):
        # Every run downloads every source: an unchanged feed still gives its last 24 hours.
        get = FakeGet({self.RSS: ok(self.RSS, fixture("feed-rss.xml"), etag='"v1"',
                                    **{"last-modified": "Tue, 15 Dec 2026 10:00:00 GMT"})})
        srcs = [source("esempio", self.RSS)]
        first, failures, state = feeds.collect(srcs, CONFIG, get, {}, NOW)
        self.assertEqual((len(first), failures), (3, []))
        self.assertEqual(state, {"esempio": {"seen": [item["url"] for item in first]}})
        second, failures, state = feeds.collect(srcs, CONFIG, get, state, NOW + 3600)
        self.assertEqual((second, failures), (first, []))
        for call in get.calls:
            self.assertEqual((call["etag"], call["modified"]), (None, None))

    def test_an_old_state_with_etag_and_date_is_read_and_they_are_not_kept(self):
        get = FakeGet({self.RSS: ok(self.RSS, fixture("feed-rss.xml"))})
        before = {"esempio": {"etag": '"v1"', "modified": "Tue, 15 Dec 2026 10:00:00 GMT",
                              "seen": ["https://www.esempio.it/vecchia"]}}
        items, failures, state = feeds.collect([source("esempio", self.RSS)], CONFIG, get,
                                               before, NOW)
        self.assertEqual((len(items), failures), (3, []))
        self.assertEqual((get.calls[0]["etag"], get.calls[0]["modified"]), (None, None))
        self.assertEqual(state, {"esempio": {"seen": ["https://www.esempio.it/vecchia"]
                                             + [item["url"] for item in items]}})

    def test_a_304_nobody_asked_for_is_a_failure(self):
        get = FakeGet({self.RSS: Response(304, self.RSS, {}, b""),
                       self.ATOM: ok(self.ATOM, fixture("feed-atom.xml"))})
        items, failures, state = feeds.collect(
            [source("esempio", self.RSS), source("spazio", self.ATOM)], CONFIG, get, {}, NOW)
        self.assertEqual(failures, [{"source": "esempio", "error": "http_304"}])
        self.assertEqual({item["source"] for item in items}, {"spazio"})
        self.assertNotIn("esempio", state)

    def test_a_parser_that_gives_up_is_a_parse_error_named_by_its_class(self):
        get = FakeGet(self.answers())
        srcs = [source("esempio", self.RSS), source("sito", self.SITE, kind="site"),
                source("spazio", self.ATOM)]
        with mock.patch.object(feeds.feedparser, "parse", side_effect=RecursionError("deep")), \
                mock.patch.object(feeds, "_page", side_effect=KeyError("https://www.sito.it/x")):
            items, failures, state = feeds.collect(srcs, CONFIG, get, {}, NOW)
        self.assertEqual(items, [])
        self.assertEqual(failures, [
            {"source": "esempio", "error": "parse_error", "what": "RecursionError"},
            {"source": "sito", "error": "parse_error", "what": "KeyError"},
            {"source": "spazio", "error": "parse_error", "what": "RecursionError"},
        ])  # the class only: a message can carry an address or the page's text
        self.assertEqual(state, {})

    def test_a_site_is_not_read_twice(self):
        get = FakeGet({self.SITE: ok(self.SITE, fixture("sito.html"))})
        srcs = [source("sito", self.SITE, kind="site")]
        items, _, state = feeds.collect(srcs, CONFIG, get, {}, NOW)
        self.assertEqual(len(items), 5)
        self.assertEqual(len(state["sito"]["seen"]), 6)  # the sixth is seen too
        items, failures, state = feeds.collect(srcs, CONFIG, get, state, NOW + 3600)
        self.assertEqual((items, failures), ([], []))
        self.assertEqual(len(state["sito"]["seen"]), 6)

    def test_seen_keeps_the_last_500(self):
        old = ["https://www.sito.it/vecchia/%d" % i for i in range(600)]
        get = FakeGet({self.SITE: ok(self.SITE, fixture("sito.html"))})
        srcs = [source("sito", self.SITE, kind="site")]
        items, _, state = feeds.collect(srcs, CONFIG, get,
                                        {"sito": {"etag": None, "modified": None, "seen": old}}, NOW)
        seen = state["sito"]["seen"]
        self.assertEqual(len(seen), 500)
        self.assertEqual(set(state["sito"]), {"seen"})
        self.assertEqual(seen[-6:], [item["url"] for item in items])
        self.assertEqual(seen[0], "https://www.sito.it/vecchia/106")

    def test_the_same_address_from_two_sources_stays_with_the_first(self):
        other = "https://www.copia.it/feed/"
        get = FakeGet({self.RSS: ok(self.RSS, fixture("feed-rss.xml")),
                       other: ok(other, fixture("feed-rss.xml"))})
        items, failures, state = feeds.collect(
            [source("esempio", self.RSS), source("copia", other)], CONFIG, get, {}, NOW)
        self.assertEqual(len(items), 3)
        self.assertEqual({item["source"] for item in items}, {"esempio"})
        self.assertEqual(failures, [])

    def test_the_address_after_redirects_is_the_base(self):
        moved = "https://www.spazio.it/atom.xml"
        get = FakeGet({"https://vecchio.example/atom.xml": ok(moved, fixture("feed-atom.xml"))})
        items, _, _ = feeds.collect([source("spazio", "https://vecchio.example/atom.xml")],
                                    CONFIG, get, {}, NOW)
        self.assertEqual(items[0]["url"], "https://www.spazio.it/notizie/lancio-riuscito-ariane-6")

    def test_state_is_kept_for_sources_that_are_off_and_dropped_for_those_removed(self):
        before = {"spenta": {"etag": '"x"', "modified": None, "seen": ["https://www.spenta.it/a"]},
                  "tolta": {"etag": '"y"', "modified": None, "seen": []}}
        get = FakeGet({})
        _, _, state = feeds.collect([source("spenta", "https://www.spenta.it/feed/", on=False)],
                                    CONFIG, get, before, NOW)
        self.assertEqual(state, {"spenta": {"seen": ["https://www.spenta.it/a"]}})
        self.assertEqual(get.calls, [])
        self.assertIn("tolta", before)  # the argument is left as it was

    def test_a_broken_state_is_read_as_no_state(self):
        get = FakeGet({self.RSS: ok(self.RSS, fixture("feed-rss.xml"))})
        for bad in ({"esempio": "rotto"}, {"esempio": {"etag": 3, "modified": [], "seen": "x"}},
                    {"esempio": {"seen": [None, 5, "https://www.esempio.it/a"]}}, None, []):
            get.calls.clear()
            items, failures, state = feeds.collect([source("esempio", self.RSS)], CONFIG, get, bad, NOW)
            self.assertEqual((len(items), failures), (3, []))
            self.assertEqual((get.calls[0]["etag"], get.calls[0]["modified"]), (None, None))
            self.assertTrue(all(isinstance(url, str) for url in state["esempio"]["seen"]))

    def test_hostile_bodies_never_raise_out_of_collect(self):
        bodies = [b"", b"\x00" * 100, b"<rss><channel><item><title>" + b"<b>" * 50_000,
                  b'<?xml version="1.0" encoding="no-such-codec"?><rss/>', os.devnull.encode()]
        srcs, answers = [], {}
        for i, body in enumerate(bodies):
            for kind in ("feed", "site"):
                url = "https://s%d-%s.it/" % (i, kind)
                srcs.append(source("s%d-%s" % (i, kind), url, kind=kind))
                answers[url] = ok(url, body)
        items, failures, state = feeds.collect(srcs, CONFIG, FakeGet(answers), {}, NOW)
        self.assertEqual(items, [])
        # Feeds: no feed at all, or a feed with nothing usable in it (no link, no item).
        # Pages: nothing that looks like an article. Nothing crashed: no parse_error.
        self.assertEqual(failures, [{"source": "s0-feed", "error": "not_a_feed"},
                                    {"source": "s1-feed", "error": "not_a_feed"},
                                    {"source": "s4-feed", "error": "not_a_feed"}])
        self.assertEqual(sorted(state), ["s0-site", "s1-site", "s2-feed", "s2-site", "s3-feed",
                                         "s3-site", "s4-site"])


def page(numbers, host="www.sito.it"):
    """A site's page that links to the articles of these numbers, in this order."""
    return ("<html><body>" + "".join(
        '<a href="/2026/12/%d-una-notizia">La notizia numero %d raccontata dal sito</a>' % (n, n)
        for n in numbers) + "</body></html>").encode("utf-8")


def address(n, host="www.sito.it"):
    return "https://%s/2026/12/%d-una-notizia" % (host, n)


class SeenTest(unittest.TestCase):
    """What a source gives at each read, and what is remembered of it."""

    SITE = "https://www.sito.it/"
    FEED = "https://www.sito.it/feed/"

    def read(self, body, state, kind="site", now=NOW, **config):
        """(the numbers of the articles given, the state after) for one read of the source."""
        url = self.SITE if kind == "site" else self.FEED
        get = FakeGet({url: ok(url, body)})
        items, failures, state = feeds.collect([source("sito", url, kind=kind)],
                                               dict(CONFIG, **config), get, state, now)
        self.assertEqual(failures, [])
        self.assertTrue(all(item["time"] <= now for item in items))
        return [int(item["url"].rsplit("/", 1)[1].split("-")[0]) for item in items], state

    def feed(self, numbers):
        """A feed of these articles, number n published n minutes before NOW."""
        return rss([("La notizia numero %d" % n, address(n),
                     "Tue, 15 Dec 2026 %02d:%02d:00 GMT" % (11 - n // 60, 59 - n % 60))
                    for n in numbers])

    def test_the_first_read_of_a_site_gives_its_first_five_links(self):
        # The page of a site read for the first time: seventy links, some of them weeks old.
        body = page(range(70))
        given, state = self.read(body, {})
        self.assertEqual(given, [0, 1, 2, 3, 4])
        self.assertEqual(state["sito"]["seen"], [address(n) for n in range(70)])
        for _ in range(3):  # and the others never come out as news of a later day
            given, state = self.read(body, state, now=NOW + 86400)
            self.assertEqual(given, [])
        self.assertEqual(state["sito"]["seen"], [address(n) for n in range(70)])

    def test_a_site_with_nothing_remembered_is_read_as_the_first_time(self):
        for state in ({"sito": {"seen": []}}, {"sito": {}}, {"sito": "rotto"}, {"altra": {}}):
            self.assertEqual(self.read(page(range(70)), state)[0], [0, 1, 2, 3, 4])

    def test_a_site_read_before_gives_what_is_new_up_to_the_limit(self):
        state = {"sito": {"seen": [address(1000)]}}
        given, state = self.read(page(range(70)), state)
        self.assertEqual(given, list(range(30)))  # the page's order
        self.assertEqual(len(state["sito"]["seen"]), 71)
        # What was over the limit is seen as well: it is not news at the next read.
        given, state = self.read(page([70] + list(range(70))), state)
        self.assertEqual(given, [70])
        given, state = self.read(page([70] + list(range(70))), state, max_per_source=0)
        self.assertEqual(given, [])

    def test_a_link_still_on_the_page_is_never_forgotten(self):
        # One link stays at the top of the page while 700 others pass under it.
        state = {"sito": {"seen": [address(0)]}}
        for n in range(1, 701):
            given, state = self.read(page([0, n]), state)
            self.assertEqual(given, [n])
        seen = state["sito"]["seen"]
        self.assertEqual(len(seen), feeds.MAX_SEEN)
        self.assertEqual(seen[-2:], [address(0), address(700)])
        self.assertEqual(seen[0], address(202))  # the oldest that are gone from the page go

    def test_only_the_first_500_articles_of_a_page_are_looked_at(self):
        given, state = self.read(page(range(650)), {"sito": {"seen": [address(1000)]}})
        self.assertEqual(given, list(range(30)))
        self.assertEqual(state["sito"]["seen"], [address(n) for n in range(500)])

    def test_a_feed_gives_its_most_recent_at_every_read_and_remembers_all_of_them(self):
        body = self.feed(range(70))
        given, state = self.read(body, {}, kind="feed")
        self.assertEqual(given, list(range(30)))  # the first read is like the others
        self.assertEqual(state["sito"]["seen"], [address(n) for n in range(70)])
        given, state = self.read(body, state, kind="feed")
        self.assertEqual(given, list(range(30)))
        self.assertEqual(state["sito"]["seen"], [address(n) for n in range(70)])

    def test_a_feed_that_becomes_a_site_is_not_read_as_the_first_time(self):
        _, state = self.read(self.feed(range(10)), {}, kind="feed")
        given, _ = self.read(page(range(70)), state)
        self.assertEqual(given, list(range(10, 40)))

    def test_links_shows_what_the_page_has_whatever_was_given(self):
        # What the sources' page uses to try a source: it is not a read, nothing is seen.
        src = source("sito", self.SITE, kind="site")
        found = feeds.links(src, page(range(70)), self.SITE, set(), NOW, CONFIG)
        self.assertEqual(len(found), 30)
        self.assertEqual(found, feeds.links(src, page(range(70)), self.SITE, set(), NOW, CONFIG))


if __name__ == "__main__":
    unittest.main()
