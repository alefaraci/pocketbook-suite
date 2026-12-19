"""Nothing here leaves the machine: a server on 127.0.0.1 plays the public sites (with
`fetch.is_public` replaced so that it may be reached), and names are answered by a resolver
made for the test, which fails for any name it was not given."""
import gzip
import http.server
import os
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import tracemalloc
import unittest
import zlib
from unittest import mock

from news import fetch

UA = "Mozilla/5.0 (compatible; NewsReader/1.0)"
LOCAL = "127.0.0.1"
HOME = "192.168.1.2"
PUBLIC = "93.184.216.34"
PUBLIC6 = "2606:2800:220:1:248:1893:25c8:1946"
OPENSSL = shutil.which("openssl")
REAL_GETADDRINFO = socket.getaddrinfo
REAL_SOCKET = socket.socket
# The names of the headers a request has when it carries no ETag and no date.
SENT = ["accept", "accept-encoding", "connection", "host", "user-agent"]


def resolver(names):
    """A stand-in for socket.getaddrinfo that knows `names` ({name: [address, ...]}) and
    addresses written as numbers, and fails for every other name: no test reaches a DNS."""
    def numeric(address, port):
        return REAL_GETADDRINFO(address, port, type=socket.SOCK_STREAM,
                                flags=socket.AI_NUMERICHOST)

    def getaddrinfo(host, port, *args, **kwargs):
        if host in names:
            return [row for address in names[host] for row in numeric(address, port)]
        return numeric(host, port)
    return getaddrinfo


class LocalOnly(fetch._Socket):
    """The sockets of a test with the server running, `fetch`'s own and everybody's: a
    mistake in `fetch` must fail the test, not knock at a real machine."""

    def connect(self, address):
        if address[0] not in (LOCAL, "::1"):
            raise AssertionError("a test tried to leave the machine")
        return super().connect(address)


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        site = self.server
        site.seen.append((self.path, {name.lower(): value for name, value in self.headers.items()}))
        page = site.pages.get(self.path.partition("?")[0], (404, {}, b"not here"))
        if callable(page):
            page = page(self)
        if page is None:  # the page wrote by itself, or keeps silent
            return
        status, headers, body = page
        try:
            self.send_response_only(status)
            for name, value in headers.items():
                self.send_header(name, value)
            if "Content-Length" not in headers:
                self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except OSError:  # the client had read enough
            pass

    def log_message(self, *args):
        pass


class Site(http.server.ThreadingHTTPServer):
    """`pages` maps a path to (status, headers, body) or to a function of the handler that
    returns one, or None; `seen` lists (path, headers) of every request, in order."""

    def __init__(self):
        super().__init__((LOCAL, 0), Handler)
        self.pages = {}
        self.seen = []
        self.release = threading.Event()  # set when the test ends: lets go the pages that wait


class Refusals(unittest.TestCase):
    def refused(self, code, call, *args, **kwargs):
        with self.assertRaises(fetch.FetchError) as caught:
            call(*args, **kwargs)
        self.assertEqual(caught.exception.code, code)
        self.assertEqual(str(caught.exception), code)  # the message carries no address


class IsPublicTest(unittest.TestCase):
    def test_private_and_home_addresses_are_not_public(self):
        for address in ("127.0.0.1", "192.168.1.2", "192.168.1.113", "10.0.0.1", "172.16.0.1",
                        "169.254.169.254", "100.64.0.1", "100.101.102.103", "100.127.255.254",
                        "0.0.0.0", "255.255.255.255", "224.0.0.251", "240.0.0.1", "198.18.0.1",
                        "::1", "::", "fe80::1", "fe80::1%eth0", "fc00::1", "fd7a:115c:a1e0::1",
                        "ff02::1", "ff0e::1", "2001:db8::1"):
            self.assertIs(fetch.is_public(address), False, address)

    def test_public_addresses_are_public(self):
        for address in (PUBLIC, PUBLIC6, "100.63.255.255", "100.128.0.1", "8.8.8.8"):
            self.assertIs(fetch.is_public(address), True, address)

    def test_an_ipv4_address_inside_an_ipv6_one_is_judged_as_itself(self):
        for address in ("::ffff:192.168.1.2", "::ffff:127.0.0.1", "::ffff:100.64.0.1",
                        "::192.168.1.2", "::127.0.0.1", "64:ff9b::c0a8:102", "64:ff9b::7f00:1",
                        "2002:c0a8:102::1",
                        # the translated form (::ffff:0:a.b.c.d)
                        "::ffff:0:192.168.1.2", "::ffff:0:127.0.0.1", "::ffff:0:10.0.0.1",
                        "::ffff:0:100.64.0.1", "::ffff:0:c0a8:102", "::ffff:0:169.254.169.254"):
            self.assertIs(fetch.is_public(address), False, address)
        for address in ("::ffff:93.184.216.34", "64:ff9b::5db8:d822", "::ffff:0:93.184.216.34",
                        "::ffff:0:5db8:d822"):
            self.assertIs(fetch.is_public(address), True, address)

    def test_what_is_not_an_address_is_not_public(self):
        for address in ("", "example.com", "localhost", "93.184.216.34:80", "93.184.216", None):
            self.assertIs(fetch.is_public(address), False, address)


class CheckUrlTest(Refusals):
    NAMES = {
        "localhost": [LOCAL, "::1"],
        "pubblico.example": [PUBLIC, PUBLIC6],
        "casa.example": [HOME],
        "tailscale.example": ["100.101.102.103"],
        "mappato.example": ["::ffff:" + HOME],
        "misto.example": [PUBLIC, HOME],
        "misto-al-contrario.example": [HOME, PUBLIC],
        "misto-ipv6.example": [PUBLIC, "fe80::1"],
        "xn--bcher-kva.example": [PUBLIC],
    }

    def setUp(self):
        patch = mock.patch.object(fetch.socket, "getaddrinfo", resolver(self.NAMES))
        patch.start()
        self.addCleanup(patch.stop)

    def test_public_addresses_pass(self):
        for url in ("http://pubblico.example/", "https://pubblico.example/feed.xml?a=1#top",
                    "HTTPS://PUBBLICO.EXAMPLE:8443/", "http://93.184.216.34/",
                    "http://[2606:2800:220:1:248:1893:25c8:1946]/", "https://bücher.example/"):
            self.assertIsNone(fetch.check_url(url), url)

    def test_only_http_and_https(self):
        for url in ("ftp://x", "file:///etc/passwd", "javascript:alert(1)", "gopher://pubblico.example/",
                    "data:text/plain,ciao", "//pubblico.example/", "pubblico.example", "/etc/passwd", ""):
            self.refused("bad_url", fetch.check_url, url)

    def test_no_user_or_password(self):
        for url in ("http://utente:pw@esempio.it/", "http://utente@pubblico.example/",
                    "https://example.com@192.168.1.2/", "http://@pubblico.example/",
                    "http://pubblico.example\\@192.168.1.2/"):
            self.refused("bad_url", fetch.check_url, url)

    def test_no_host_or_a_broken_address(self):
        for url in ("https://:80", "http://", "http:///feed", "http://pubblico.example:porta/",
                    "http://pubblico.example:99999/", "http://[::1/", "http://[192.168.1.2]/",
                    "http://pubbl ico.example/", "http://pubblico.example/a b",
                    "http://pubblico.example/a\nb", "http://pubblico.example/\x00",
                    " http://pubblico.example/", "http://a..example/",
                    "http://" + "a" * 64 + ".example/", None, 42, b"http://pubblico.example/"):
            self.refused("bad_url", fetch.check_url, url)

    def test_home_and_private_addresses(self):
        for url in ("http://localhost/", "http://192.168.1.2:8006/", "https://192.168.1.113/",
                    "http://127.0.0.1/", "http://10.0.0.1/", "http://100.64.0.1/", "http://0.0.0.0/",
                    "http://169.254.169.254/latest/meta-data/", "http://[::1]/", "http://[fe80::1]/",
                    "http://[::ffff:192.168.1.2]:8006/", "http://[::ffff:c0a8:102]/"):
            self.refused("private_address", fetch.check_url, url)

    def test_names_that_resolve_into_the_home(self):
        for url in ("http://casa.example/", "https://casa.example:8006/", "http://tailscale.example/",
                    "http://mappato.example/", "http://CASA.example/"):
            self.refused("private_address", fetch.check_url, url)

    def test_one_private_address_among_several_refuses_the_name(self):
        for url in ("http://misto.example/", "http://misto-al-contrario.example/",
                    "http://misto-ipv6.example/"):
            self.refused("private_address", fetch.check_url, url)

    def test_other_ways_to_write_an_address(self):
        # 127.0.0.1 as one number, in hexadecimal, shortened, in full-width digits; and the
        # home address in hexadecimal. The resolver's answer is judged, not the spelling.
        for url in ("http://2130706433/", "http://0x7f.1/", "http://127.1/", "http://0x7f000001/",
                    "http://\uff11\uff12\uff17.\uff10.\uff10.\uff11/", "http://0xc0a80102:8006/",
                    "http://3232235778/"):
            self.refused("private_address", fetch.check_url, url)

    def test_a_name_that_does_not_resolve_cannot_be_checked(self):
        self.refused("network", fetch.check_url, "http://nessuno.example/")

    def test_nothing_is_connected(self):
        with mock.patch.object(fetch.socket, "socket", side_effect=AssertionError("connected")):
            fetch.check_url("https://pubblico.example/")
            self.refused("private_address", fetch.check_url, "http://casa.example/")


class SiteTest(Refusals):
    """A test with the server running: only its address counts as public."""

    def setUp(self):
        self.site = self.start_site()
        self.port = self.site.server_address[1]
        self.public = {LOCAL}
        self.names = {}
        for patch in (mock.patch.object(fetch, "is_public", lambda address: address in self.public),
                      mock.patch.object(fetch.socket, "getaddrinfo", resolver(self.names)),
                      mock.patch.object(fetch.socket, "socket", LocalOnly),
                      mock.patch.object(fetch, "_Socket", LocalOnly)):
            patch.start()
            self.addCleanup(patch.stop)

    def start_site(self, wrap=None):
        site = Site()
        if wrap:
            site.socket = wrap(site.socket)
        thread = threading.Thread(target=site.serve_forever, kwargs={"poll_interval": 0.02},
                                  daemon=True)
        thread.start()

        def stop():
            site.release.set()
            site.shutdown()
            site.server_close()
            thread.join(5)
        self.addCleanup(stop)
        return site

    def url(self, path, host=LOCAL, scheme="http"):
        return "%s://%s:%d%s" % (scheme, host, self.port, path)

    def get(self, path, **kwargs):
        return fetch.get(self.url(path), UA, **kwargs)

    def paths(self):
        return [path for path, _ in self.site.seen]

    def redirect_to(self, location, status=302):
        self.site.pages["/via"] = (status, {"Location": location}, b"")

    def hops(self, handler):
        """A page that redirects to itself `n` times before answering: /salti?n=6."""
        n = int(handler.path.partition("?n=")[2])
        if n == 0:
            return 200, {}, b"arrivato"
        return 302, {"Location": "/salti?n=%d" % (n - 1)}, b""


class GetTest(SiteTest):
    def test_body_and_headers_come_back(self):
        self.site.pages["/feed.xml"] = (200, {"Content-Type": "application/rss+xml", "ETag": '"v1"',
                                              "Last-Modified": "Tue, 15 Dec 2026 06:00:00 GMT"}, b"<rss/>")
        response = self.get("/feed.xml")
        self.assertEqual(response.status, 200)
        self.assertEqual(response.url, self.url("/feed.xml"))
        self.assertEqual(response.body, b"<rss/>")
        self.assertEqual(response.headers, {"content-type": "application/rss+xml", "etag": '"v1"',
                                            "last-modified": "Tue, 15 Dec 2026 06:00:00 GMT",
                                            "content-length": "6"})
        self.assertEqual(response, fetch.Response(200, response.url, response.headers, b"<rss/>"))

    def test_the_request_says_who_it_is_with_the_user_agent_only(self):
        self.site.pages["/pagina"] = (200, {}, b"ok")
        self.get("/pagina?a=1&b=due")
        (path, headers), = self.site.seen
        self.assertEqual(path, "/pagina?a=1&b=due")
        self.assertEqual(headers, {"host": "%s:%d" % (LOCAL, self.port), "user-agent": UA,
                                   "accept": "*/*", "accept-encoding": "gzip", "connection": "close"})

    def test_etag_and_date_are_sent_and_a_304_comes_back_empty(self):
        def page(handler):
            if handler.headers.get("If-None-Match") == '"v1"':
                return 304, {"ETag": '"v1"'}, b""
            return 200, {"ETag": '"v1"'}, b"nuovo"
        self.site.pages["/feed"] = page
        self.assertEqual(self.get("/feed").body, b"nuovo")
        response = self.get("/feed", etag='"v1"', modified="Tue, 15 Dec 2026 06:00:00 GMT")
        self.assertEqual((response.status, response.body, response.url), (304, b"", self.url("/feed")))
        self.assertEqual(response.headers["etag"], '"v1"')
        first, second = (headers for _, headers in self.site.seen)
        self.assertNotIn("if-none-match", first)
        self.assertNotIn("if-modified-since", first)
        self.assertEqual(second["if-none-match"], '"v1"')
        self.assertEqual(second["if-modified-since"], "Tue, 15 Dec 2026 06:00:00 GMT")

    def test_a_stored_etag_with_a_line_break_is_left_out(self):
        self.site.pages["/feed"] = (200, {}, b"ok")
        self.assertEqual(self.get("/feed", etag='"v1"\r\nX-Altro: 1', modified="ieri\n").body, b"ok")
        (_, headers), = self.site.seen
        self.assertEqual(sorted(headers), SENT)

    def test_a_body_over_the_limit_is_too_big(self):
        self.site.pages["/grande"] = (200, {}, b"x" * 3_000_000)
        self.refused("too_big", self.get, "/grande")

    def test_the_limit_is_exact(self):
        self.site.pages["/mille"] = (200, {}, b"x" * 1000)
        self.assertEqual(len(self.get("/mille", max_bytes=1000).body), 1000)
        self.refused("too_big", self.get, "/mille", max_bytes=999)

    def test_a_body_without_a_length_is_limited_too(self):
        def page(handler):
            handler.send_response_only(200)
            handler.end_headers()
            try:
                handler.wfile.write(b"x" * 5000)
            except OSError:
                pass
        self.site.pages["/senza"] = page
        self.assertEqual(len(self.get("/senza", max_bytes=5000).body), 5000)
        self.refused("too_big", self.get, "/senza", max_bytes=4999)

    def test_gzip_is_unpacked(self):
        text = b"<rss>" + b"notizia " * 500 + b"</rss>"
        self.site.pages["/feed"] = (200, {"Content-Encoding": "gzip", "ETag": '"z"'}, gzip.compress(text))
        response = self.get("/feed")
        self.assertEqual(response.body, text)
        self.assertEqual(response.headers, {"etag": '"z"'})  # what described the packed body is gone

    def test_gzip_is_unpacked_within_the_same_limit(self):
        self.site.pages["/bomba"] = (200, {"Content-Encoding": "gzip"}, gzip.compress(b"\0" * 3_000_000))
        self.refused("too_big", self.get, "/bomba")
        self.site.pages["/mille"] = (200, {"Content-Encoding": "gzip"}, gzip.compress(b"x" * 1000))
        self.assertEqual(len(self.get("/mille", max_bytes=1000).body), 1000)
        self.refused("too_big", self.get, "/mille", max_bytes=999)

    def test_a_gzip_bomb_is_not_unpacked_in_memory(self):
        packer = zlib.compressobj(wbits=31)
        packed = b"".join(packer.compress(b"\0" * 1_000_000) for _ in range(50)) + packer.flush()
        self.site.pages["/bomba"] = (200, {"Content-Encoding": "gzip"}, packed)
        tracemalloc.start()
        self.addCleanup(tracemalloc.stop)
        self.refused("too_big", self.get, "/bomba", max_bytes=100_000)
        self.assertLess(tracemalloc.get_traced_memory()[1], 5_000_000)  # the most held at once

    def test_a_broken_or_unknown_packing_is_a_network_error(self):
        packed = gzip.compress(b"notizia " * 500)
        self.site.pages["/finto"] = (200, {"Content-Encoding": "gzip"}, b"this is not gzip")
        self.site.pages["/tronco"] = (200, {"Content-Encoding": "gzip"}, packed[:-12])
        self.site.pages["/altro"] = (200, {"Content-Encoding": "br"}, b"\x0b\x02\x80ciao\x03")
        for path in ("/finto", "/tronco", "/altro"):
            self.refused("network", self.get, path)

    def test_five_redirects_are_followed(self):
        self.site.pages["/salti"] = self.hops
        response = self.get("/salti?n=5")
        self.assertEqual((response.status, response.body), (200, b"arrivato"))
        self.assertEqual(response.url, self.url("/salti?n=0"))
        self.assertEqual(len(self.site.seen), 6)
        for _, headers in self.site.seen:  # nothing is added on the way: no Referer, no cookie
            self.assertEqual(sorted(headers), SENT)

    def test_six_redirects_are_too_many(self):
        self.site.pages["/salti"] = self.hops
        self.refused("too_many_redirects", self.get, "/salti?n=6")
        self.assertEqual(len(self.site.seen), 6)  # the sixth is not followed

    def test_every_kind_of_redirect_and_a_relative_one(self):
        self.site.pages["/nuovo/feed"] = (200, {}, b"qui")
        for status in (301, 302, 303, 307, 308):
            self.redirect_to("nuovo/feed", status)
            response = self.get("/via")
            self.assertEqual((response.url, response.body), (self.url("/nuovo/feed"), b"qui"))

    def test_the_validators_go_with_the_redirect(self):
        self.site.pages["/nuovo"] = (304, {}, b"")
        self.redirect_to("/nuovo", 301)
        self.assertEqual(self.get("/via", etag='"v1"').status, 304)
        self.assertEqual(self.site.seen[1][1]["if-none-match"], '"v1"')

    def test_other_statuses_are_errors(self):
        self.site.pages["/errore"] = (500, {}, b"no")
        self.site.pages["/parziale"] = (206, {}, b"no")
        self.site.pages["/via"] = (302, {}, b"no")  # a redirect to nowhere
        self.site.pages["/scelte"] = (300, {"Location": "/errore"}, b"no")
        self.refused("http_404", self.get, "/manca")
        self.refused("http_500", self.get, "/errore")
        self.refused("http_206", self.get, "/parziale")
        self.refused("http_302", self.get, "/via")
        self.refused("http_300", self.get, "/scelte")

    def test_a_server_that_does_not_answer_is_a_timeout(self):
        def page(handler):
            self.site.release.wait(30)
        self.site.pages["/muto"] = page
        start = time.monotonic()
        self.refused("timeout", self.get, "/muto", timeout=1)
        self.assertTrue(0.9 < time.monotonic() - start < 3)

    def test_the_time_is_for_the_whole_download(self):
        def page(handler):  # a byte now and then, for ever: no single wait is long
            handler.send_response_only(200)
            handler.send_header("Content-Length", "1000000")
            handler.end_headers()
            try:
                while not self.site.release.wait(0.1):
                    handler.wfile.write(b"x")
                    handler.wfile.flush()
            except OSError:
                pass
        self.site.pages["/goccia"] = page
        start = time.monotonic()
        self.refused("timeout", self.get, "/goccia", timeout=1)
        self.assertTrue(0.9 < time.monotonic() - start < 3)

    def test_failures_on_the_way_are_network_errors(self):
        self.site.pages["/chiude"] = lambda handler: None  # hangs up without a word

        def short(handler):
            handler.send_response_only(200)
            handler.send_header("Content-Length", "1000")
            handler.end_headers()
            handler.wfile.write(b"x" * 10)
        self.site.pages["/corto"] = short
        self.refused("network", self.get, "/chiude")
        self.refused("network", self.get, "/corto")
        self.refused("network", fetch.get, "http://nessuno.example/", UA)
        self.refused("network", fetch.get, self.url("/pagina", scheme="https"), UA)  # no TLS there
        with socket.socket() as closed:
            closed.bind((LOCAL, 0))
            port = closed.getsockname()[1]
        self.refused("network", fetch.get, "http://%s:%d/" % (LOCAL, port), UA)

    def test_bad_addresses_are_refused_before_anything_is_sent(self):
        for url in ("ftp://127.0.0.1:%d/pagina", "http://utente:pw@127.0.0.1:%d/pagina",
                    "file:///etc/passwd", "http://:%d/pagina"):
            self.refused("bad_url", fetch.get, url.replace("%d", str(self.port)), UA)
        self.assertEqual(self.site.seen, [])

    def test_a_private_address_is_never_connected(self):
        self.names.update({"casa.example": [HOME], "localhost": [LOCAL, "::1"]})
        with mock.patch.object(fetch.socket, "socket", side_effect=AssertionError("connected")):
            for url in ("http://casa.example/", "https://casa.example:8006/",
                        "http://192.168.1.2:8006/", "http://[::1]:%d/" % self.port,
                        "http://localhost:%d/" % self.port):
                self.refused("private_address", fetch.get, url, UA)
        self.assertEqual(self.site.seen, [])

    def test_a_redirect_into_the_home_is_refused_and_never_requested(self):
        # The test server plays both parts: the public site and, from the moment it has
        # answered with the redirect, the machine at home that "casa.example" names.
        self.names["casa.example"] = [LOCAL]

        def page(handler):
            self.public.discard(LOCAL)
            return 302, {"Location": self.url("/dentro", host="casa.example")}, b""
        self.site.pages["/via"] = page
        self.site.pages["/dentro"] = (200, {}, b"segreto")
        self.refused("private_address", self.get, "/via")
        self.assertEqual(self.paths(), ["/via"])

    def test_a_redirect_to_a_name_with_one_private_address_is_never_requested(self):
        # The public address comes first: a check of the first address only would let it go.
        self.names["misto.example"] = [LOCAL, HOME]
        self.redirect_to(self.url("/dentro", host="misto.example"))
        self.site.pages["/dentro"] = (200, {}, b"segreto")
        self.refused("private_address", self.get, "/via")
        self.assertEqual(self.paths(), ["/via"])

    def test_a_redirect_to_a_private_address_written_out(self):
        for location in ("http://192.168.1.2:8006/", "https://192.168.1.113/",
                         "//192.168.1.2/", "http://[::ffff:192.168.1.2]/", "http://0xc0a80102/"):
            self.redirect_to(location)
            self.refused("private_address", self.get, "/via")
        self.assertEqual(self.paths(), ["/via"] * 5)

    def test_a_redirect_to_another_scheme_or_with_a_password_is_refused(self):
        self.site.pages["/dentro"] = (200, {}, b"segreto")
        for location in ("file:///etc/passwd", "ftp://127.0.0.1:%d/dentro" % self.port,
                         "gopher://127.0.0.1:%d/dentro" % self.port, "javascript:alert(1)",
                         "http://utente:pw@127.0.0.1:%d/dentro" % self.port,
                         "http://127.0.0.1:porta/dentro", "http://[::1/dentro"):
            self.redirect_to(location)
            self.refused("bad_url", self.get, "/via")
        self.assertEqual(self.paths(), ["/via"] * 7)

    def test_the_address_checked_is_the_address_reached(self):
        # A name that answers with the test server once and with another machine ever after:
        # it is asked once for a request, and the request goes to that answer.
        asked = []
        known = resolver({})

        def getaddrinfo(host, port, *args, **kwargs):
            if host != "girevole.example":
                return known(host, port)
            asked.append(host)
            return known(LOCAL if len(asked) == 1 else "::1", port)
        self.site.pages["/pagina"] = (200, {}, b"ok")
        with mock.patch.object(fetch.socket, "getaddrinfo", getaddrinfo):
            response = fetch.get(self.url("/pagina", host="girevole.example"), UA)
        self.assertEqual(response.body, b"ok")
        self.assertEqual(asked, ["girevole.example"])
        self.assertEqual(self.site.seen[0][1]["host"], "girevole.example:%d" % self.port)

    def test_proxy_settings_are_not_used(self):
        self.site.pages["/pagina"] = (200, {}, b"ok")
        proxy = "http://192.168.1.2:3128"
        with mock.patch.dict(os.environ, {"http_proxy": proxy, "HTTP_PROXY": proxy, "all_proxy": proxy,
                                          "ALL_PROXY": proxy, "https_proxy": proxy}):
            self.assertEqual(self.get("/pagina").body, b"ok")
        self.assertEqual(self.paths(), ["/pagina"])

    def test_letters_outside_ascii_are_escaped(self):
        self.site.pages["/citt%C3%A0"] = (200, {}, b"ok")
        self.assertEqual(self.get("/citt\u00e0?q=perch\u00e9").body, b"ok")
        self.assertEqual(self.paths(), ["/citt%C3%A0?q=perch%C3%A9"])

    def test_a_redirect_with_raw_bytes_in_it_is_followed(self):
        def page(handler):  # the Location as some servers send it: UTF-8, not escaped
            handler.wfile.write("HTTP/1.0 302 Found\r\nLocation: /citt\u00e0 nuova\r\n\r\n".encode("utf-8"))
        self.site.pages["/via"] = page
        self.site.pages["/citt%C3%A0%20nuova"] = (200, {}, b"ok")
        response = self.get("/via")
        self.assertEqual((response.body, response.url), (b"ok", self.url("/citt%C3%A0%20nuova")))

    def test_the_fragment_is_not_sent_and_not_kept(self):
        self.site.pages["/pagina"] = (200, {}, b"ok")
        self.assertEqual(self.get("/pagina#commenti").url, self.url("/pagina"))
        self.assertEqual(self.paths(), ["/pagina"])

    def test_headers_sent_twice_are_joined(self):
        def page(handler):
            handler.send_response_only(200)
            handler.send_header("Link", "<a>")
            handler.send_header("link", "<b>")
            handler.send_header("Content-Length", "0")
            handler.end_headers()
        self.site.pages["/doppio"] = page
        self.assertEqual(self.get("/doppio").headers["link"], "<a>, <b>")


class DeadlineTest(SiteTest):
    """`timeout` is for the whole call, whatever the other side does: a server that sends a
    byte now and then never makes a single wait long, and is still given up in time. Each
    of these servers gives up by itself after LIMIT seconds, so that a `get` that waits for
    it fails its test instead of hanging the suite."""

    LIMIT = 6

    def drip(self, first=b"", piece=b"x", every=0.05):
        """The port of a server that takes one connection, reads what the client sends
        first, answers `first`, and then sends `piece` every `every` seconds (nothing more,
        if `piece` is empty)."""
        listener = REAL_SOCKET(socket.AF_INET, socket.SOCK_STREAM)
        listener.bind((LOCAL, 0))
        listener.listen(1)
        listener.settimeout(10)

        def serve():
            try:
                conn, _ = listener.accept()
            except OSError:
                return
            with conn:
                conn.settimeout(10)
                end = time.monotonic() + self.LIMIT
                try:
                    conn.recv(65536)
                    conn.sendall(first)
                    while time.monotonic() < end and not self.site.release.wait(every):
                        conn.sendall(piece)
                except OSError:  # the client has gone
                    pass

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()

        def stop():
            self.site.release.set()
            listener.close()
            thread.join(10)
        self.addCleanup(stop)
        return listener.getsockname()[1]

    def given_up(self, url, timeout=1):
        """`url` is a timeout, within `timeout` seconds and a margin, and leaves no thread."""
        threads = set(threading.enumerate())
        start = time.monotonic()
        self.refused("timeout", fetch.get, url, UA, timeout=timeout)
        took = time.monotonic() - start
        self.assertTrue(timeout - 0.1 < took < timeout + 1.5, took)
        self.assertEqual(set(threading.enumerate()) - threads, set())

    def test_a_status_line_a_byte_at_a_time(self):
        self.given_up("http://%s:%d/" % (LOCAL, self.drip(b"HTTP/1.1 200 ")))

    def test_headers_a_byte_at_a_time(self):
        self.given_up("http://%s:%d/" % (LOCAL, self.drip(b"HTTP/1.1 200 OK\r\nX-Lento: ")))

    def test_header_lines_one_at_a_time(self):
        self.given_up("http://%s:%d/" % (LOCAL, self.drip(b"HTTP/1.1 200 OK\r\n",
                                                           b"X-Lento: x\r\n", every=0.1)))

    def test_a_body_a_byte_at_a_time(self):
        head = b"HTTP/1.1 200 OK\r\nContent-Length: 1000000\r\n\r\n"
        self.given_up("http://%s:%d/" % (LOCAL, self.drip(head)))

    def test_a_body_in_pieces_a_byte_at_a_time(self):
        head = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nfffff\r\n"
        self.given_up("http://%s:%d/" % (LOCAL, self.drip(head)))

    def test_a_tls_handshake_that_never_answers(self):
        self.names["sicuro.example"] = [LOCAL]
        self.given_up("https://sicuro.example:%d/" % self.drip(piece=b""))

    def test_a_tls_handshake_a_byte_at_a_time(self):
        # The start of a TLS record of 16384 bytes that holds a ServerHello, then its bytes
        # one at a time: the handshake waits for the whole record.
        self.names["sicuro.example"] = [LOCAL]
        port = self.drip(b"\x16\x03\x03\x40\x00\x02\x00\x3f\xfc\x03\x03", b"\x00")
        self.given_up("https://sicuro.example:%d/" % port)

    def test_slow_redirects_share_the_one_deadline(self):
        def page(handler):  # every hop answers in time, and all together they do not
            self.site.release.wait(0.4)
            return self.hops(handler)
        self.site.pages["/salti"] = page
        start = time.monotonic()
        self.refused("timeout", self.get, "/salti?n=5", timeout=1)
        self.assertTrue(0.9 < time.monotonic() - start < 2.5)
        self.assertLess(len(self.paths()), 5)

    def test_a_fast_answer_is_not_touched(self):
        self.site.pages["/pagina"] = (200, {}, b"x" * 300000)
        self.assertEqual(len(self.get("/pagina", timeout=5).body), 300000)

    def test_the_time_already_gone_is_a_timeout_before_anything_is_sent(self):
        self.site.pages["/pagina"] = (200, {}, b"ok")
        for timeout in (0, -1):
            self.refused("timeout", self.get, "/pagina", timeout=timeout)
        self.assertEqual(self.site.seen, [])


class HostHeaderTest(unittest.TestCase):
    """What a site is asked for by name: the port is said only when it is not the usual
    one, for https as for http (a site may answer `name:443` as a name it does not know)."""

    def sent(self, url):
        class Recorder:
            def __init__(self):
                self.data = b""

            def sendall(self, data):
                self.data += data

            def close(self):
                pass

        target = fetch._target(url)
        connection = (fetch._TLSConnection if target.tls else fetch._Connection)(
            target.host, target.port, timeout=5)
        recorder = Recorder()
        with mock.patch.object(type(connection), "connect",
                               lambda self: setattr(self, "sock", recorder)):
            connection.putrequest("GET", target.path)
            connection.endheaders()
        return recorder.data.split(b"\r\n")

    def test_the_usual_port_is_left_out(self):
        for url, host in (("https://www.esempio.it/feed", b"Host: www.esempio.it"),
                          ("https://www.esempio.it:443/feed", b"Host: www.esempio.it"),
                          ("http://www.esempio.it/feed", b"Host: www.esempio.it"),
                          ("http://www.esempio.it:80/feed", b"Host: www.esempio.it"),
                          ("https://www.esempio.it:8443/feed", b"Host: www.esempio.it:8443"),
                          ("https://www.esempio.it:80/feed", b"Host: www.esempio.it:80"),
                          ("http://www.esempio.it:443/feed", b"Host: www.esempio.it:443")):
            lines = self.sent(url)
            self.assertEqual(lines[0], b"GET /feed HTTP/1.1", url)
            self.assertIn(host, lines, url)


class SharesTest(SiteTest):
    """A name with several addresses: each is tried for a share of the time, so one that
    lets the packets fall does not use it all, and each is one that passed the check."""

    OTHERS = [PUBLIC, "93.184.216.35", "93.184.216.36"]

    def setUp(self):
        super().setUp()
        self.public.update(self.OTHERS)
        tried = self.tried = []

        class Dropping(LocalOnly):
            def connect(self, address):
                tried.append((address[0], self.gettimeout()))
                if address[0] != LOCAL:
                    raise TimeoutError("timed out")  # as after waiting for the share
                return super().connect(address)

        patch = mock.patch.object(fetch, "_Socket", Dropping)
        patch.start()
        self.addCleanup(patch.stop)
        self.site.pages["/pagina"] = (200, {}, b"ok")

    def shares(self):
        return [round(share, 1) for _, share in self.tried]

    def test_the_last_address_answers(self):
        self.names["molti.example"] = self.OTHERS + [LOCAL]
        response = fetch.get(self.url("/pagina", host="molti.example"), UA, timeout=8)
        self.assertEqual(response.body, b"ok")
        self.assertEqual([address for address, _ in self.tried], self.OTHERS + [LOCAL])
        # nothing was waited for here, so: a quarter, a third, a half and all of 8 seconds
        self.assertEqual(self.shares(), [2.0, 2.7, 4.0, 8.0])

    def test_no_address_answers(self):
        self.names["molti.example"] = self.OTHERS
        self.refused("timeout", fetch.get, self.url("/pagina", host="molti.example"), UA,
                     timeout=6)
        self.assertEqual([address for address, _ in self.tried], self.OTHERS)
        self.assertEqual(self.shares(), [2.0, 3.0, 6.0])
        self.assertEqual(self.site.seen, [])

    def test_one_address_has_all_the_time(self):
        response = fetch.get(self.url("/pagina"), UA, timeout=8)
        self.assertEqual(response.body, b"ok")
        self.assertEqual(self.shares(), [8.0])

    def test_one_address_that_is_not_public_and_none_is_tried(self):
        self.names["molti.example"] = self.OTHERS + [HOME, LOCAL]
        self.refused("private_address", fetch.get, self.url("/pagina", host="molti.example"),
                     UA, timeout=8)
        self.assertEqual(self.tried, [])


@unittest.skipUnless(OPENSSL, "the openssl command makes the test's certificate")
class TlsTest(SiteTest):
    """https against a server whose certificate is for "sicuro.example" and no other name."""

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.folder, True)
        cls.cert = os.path.join(cls.folder, "cert.pem")
        cls.key = os.path.join(cls.folder, "key.pem")
        made = subprocess.run(
            [OPENSSL, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
             "-keyout", cls.key, "-out", cls.cert, "-subj", "/CN=sicuro.example",
             "-addext", "subjectAltName=DNS:sicuro.example"], capture_output=True)
        if made.returncode != 0:
            raise unittest.SkipTest("this openssl cannot make the test's certificate")

    def start_site(self):
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(self.cert, self.key)
        return super().start_site(lambda sock: context.wrap_socket(sock, server_side=True))

    def setUp(self):
        super().setUp()
        self.names.update({"sicuro.example": [LOCAL], "altro.example": [LOCAL]})
        self.site.pages["/pagina"] = (200, {}, b"ok")

    def trust_the_test_certificate(self):
        patch = mock.patch.object(fetch, "_TLS", ssl.create_default_context(cafile=self.cert))
        patch.start()
        self.addCleanup(patch.stop)

    def test_https_reaches_the_checked_address_under_the_name(self):
        self.trust_the_test_certificate()
        response = fetch.get(self.url("/pagina", "sicuro.example", "https"), UA)
        self.assertEqual((response.status, response.body), (200, b"ok"))
        self.assertEqual(self.site.seen[0][1]["host"], "sicuro.example:%d" % self.port)

    def test_a_certificate_for_another_name_is_refused(self):
        self.trust_the_test_certificate()
        self.refused("network", fetch.get, self.url("/pagina", "altro.example", "https"), UA)
        self.refused("network", fetch.get, self.url("/pagina", scheme="https"), UA)  # by address
        self.assertEqual(self.site.seen, [])

    def test_a_certificate_nobody_vouches_for_is_refused(self):
        self.refused("network", fetch.get, self.url("/pagina", "sicuro.example", "https"), UA)
        self.assertEqual(self.site.seen, [])

    def test_a_redirect_from_https_into_the_home_is_refused(self):
        self.trust_the_test_certificate()
        self.names["casa.example"] = [HOME]
        self.redirect_to("http://casa.example:8006/")
        self.refused("private_address", fetch.get, self.url("/via", "sicuro.example", "https"), UA)
        self.assertEqual(self.paths(), ["/via"])


if __name__ == "__main__":
    unittest.main()
