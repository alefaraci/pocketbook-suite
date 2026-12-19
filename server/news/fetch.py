"""Downloads: the only module of the service that touches the network.

get(url, user_agent, ...) -> Response(status, url, headers, body), or a FetchError whose
`code` is one of: bad_url, private_address, too_big, timeout, too_many_redirects, network,
http_<status>.

The addresses come from a page a person fills in and from what public sites answer, so
none is trusted. Only http and https, no user or password, and a request leaves only if
every address its host name resolves to is public. The name is resolved once per request
and the socket is opened to what that lookup returned, so the address that was checked is
the address that is reached; with https the certificate must still be valid for the name.
Redirects are followed here, one request at a time, each through the same checks. No proxy
setting is read and no cookie is kept; beside the User-Agent it is given, a request carries
nothing that names the service.

A call has one deadline for everything it does on the network, however the other side
behaves: the sockets are of classes (`_Socket`, `_TLSSocket`) that give each wait what is
left until then, so bytes sent one at a time do not move it. No thread and no timer.
"""
import http.client
import ipaddress
import socket
import ssl
import string
import time
import zlib
from collections import namedtuple
from urllib.parse import quote, urldefrag, urljoin, urlsplit

MAX_REDIRECTS = 5
REDIRECTS = (301, 302, 303, 307, 308)
CHUNK = 64 * 1024
# IPv6 ranges whose last 32 bits are an IPv4 address (mapped, translated, the old
# "compatible" form, NAT64): an address in one of them is judged as that IPv4 address.
IPV4_INSIDE = tuple(ipaddress.ip_network(n) for n in (
    "::ffff:0:0/96", "::ffff:0:0:0/96", "::/96", "64:ff9b::/96"))

Response = namedtuple("Response", "status url headers body")
_Target = namedtuple("_Target", "tls host port path")


class FetchError(Exception):
    """`code` says what went wrong. The message is the code and nothing more, and the error
    behind it is not shown with it: no address reaches a log through this."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


def is_public(address):
    """True for an IP address of the public internet. False for a private, loopback,
    link-local, shared (100.64.0.0/10, where Tailscale lives), multicast or reserved one,
    and for anything that is not an IP address."""
    try:
        ip = ipaddress.ip_address(address)
    except ValueError:
        return False
    if ip.version == 6 and any(ip in network for network in IPV4_INSIDE):
        ip = ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)
    return ip.is_global and not ip.is_multicast


def _plain(text):
    """No space, no control character."""
    return not any(c <= " " or c == "\x7f" for c in text)


def _target(url):
    """Where a request for `url` goes: (tls, host, port, path with query), the host in
    ASCII and the path with %XX for what is not. FetchError("bad_url") for anything but a
    whole http or https address with no user and no password."""
    try:
        if not isinstance(url, str) or not _plain(url):
            raise ValueError
        parts = urlsplit(url)
        host, port = parts.hostname, parts.port
        if parts.scheme not in ("http", "https") or not host or "@" in parts.netloc:
            raise ValueError
        host = host.encode("idna").decode("ascii")
    except ValueError:  # from urlsplit, the port or the name as well
        raise FetchError("bad_url") from None
    tls = parts.scheme == "https"
    if port is None:
        port = 443 if tls else 80
    path = quote(parts.path or "/", safe=string.punctuation)
    if parts.query:
        path += "?" + quote(parts.query, safe=string.punctuation)
    return _Target(tls, host, port, path)


def _resolve(host, port):
    """The addresses of `host`, as socket.getaddrinfo gives them, every one of them public:
    a single private address among several refuses the name. Whatever way the host is
    written (a name, an IP address, one in decimal or hexadecimal), what is judged is what
    the resolver makes of it."""
    try:
        rows = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except (OSError, ValueError):
        rows = []
    if not rows:
        raise FetchError("network")
    if not all(is_public(row[4][0]) for row in rows):
        raise FetchError("private_address")
    return rows


def check_url(url):
    """Raise FetchError unless `url` could be fetched: "bad_url" if it is not a plain http
    or https address, "private_address" if its host has an address that is not public,
    "network" if the name does not resolve, so that nothing could be checked. Connects to
    nothing. `get` does not rely on this having been called: it checks again by itself."""
    target = _target(url)
    _resolve(target.host, target.port)


def _left(deadline):
    """The seconds until `deadline`; TimeoutError when it has passed."""
    left = deadline - time.monotonic()
    if left <= 0:
        raise TimeoutError
    return left


class _Bounded:
    """For a socket class: once `deadline` (a time.monotonic() value) is set, every wait
    for the other side lasts at most until then, and after it is TimeoutError. A socket's
    own timeout is for one wait, so a peer that sends a byte now and then never runs into
    it: here each wait is given what is left."""

    deadline = None

    def _bound(self):
        if self.deadline is not None:
            self.settimeout(_left(self.deadline))

    def recv(self, *args, **kwargs):
        self._bound()
        return super().recv(*args, **kwargs)

    def recv_into(self, *args, **kwargs):
        self._bound()
        return super().recv_into(*args, **kwargs)

    def send(self, *args, **kwargs):
        self._bound()
        return super().send(*args, **kwargs)

    def sendall(self, *args, **kwargs):
        self._bound()
        return super().sendall(*args, **kwargs)


class _Socket(_Bounded, socket.socket):
    pass


class _TLSSocket(_Bounded, ssl.SSLSocket):
    pass


_TLS = ssl.create_default_context()  # certificates checked, against the host's name
_TLS.set_alpn_protocols(["http/1.1"])


def _connect(host, port, deadline):
    """A socket connected to `host`, its waits bounded by `deadline`: to an address that
    `_resolve` has just checked, never to the name, which would be a second lookup free to
    answer differently. The addresses are tried in turn, each for an equal share of the
    time that is left (the last for all of it): one that lets the packets fall without a
    word does not use up the time of the others."""
    rows = _resolve(host, port)
    error = None
    for tried, (family, kind, proto, _, address) in enumerate(rows):
        sock = None
        try:
            share = _left(deadline) / (len(rows) - tried)
            sock = _Socket(family, kind, proto)
            sock.settimeout(share)
            sock.connect(address)
            sock.deadline = deadline
            return sock
        except OSError as e:
            error = e
            if sock is not None:
                sock.close()
    raise error


class _Connection(http.client.HTTPConnection):
    """Its socket comes from `_connect`: it goes to a checked address, and waits no longer
    than until `deadline`."""

    deadline = None

    def connect(self):
        self.sock = _connect(self.host, self.port, self.deadline)


class _TLSConnection(_Connection):
    """The same, then TLS: the certificate is checked against the name, not the address.
    The handshake is one wait, bounded like the others."""

    default_port = http.client.HTTPS_PORT  # the port a Host header leaves out

    def connect(self):
        sock = _connect(self.host, self.port, self.deadline)
        try:
            sock.deadline = None  # the wrapped socket takes its place, and its timeout
            sock.settimeout(_left(self.deadline))
            context = _TLS
            context.sslsocket_class = _TLSSocket
            self.sock = context.wrap_socket(sock, server_hostname=self.host)
        except BaseException:
            sock.close()
            raise
        self.sock.deadline = self.deadline


def _read(response, max_bytes, deadline):
    """The body, FetchError("too_big") if it is longer than `max_bytes`."""
    chunks, size = [], 0
    while size <= max_bytes:
        _left(deadline)
        chunk = response.read1(min(CHUNK, max_bytes + 1 - size))
        if not chunk:
            break
        chunks.append(chunk)
        size += len(chunk)
    if size > max_bytes:
        raise FetchError("too_big")
    return b"".join(chunks)


def _gunzip(data, max_bytes):
    """`data` unpacked, never producing more than `max_bytes`: FetchError("too_big")."""
    unpacker = zlib.decompressobj(16 + zlib.MAX_WBITS)
    body = unpacker.decompress(data, max_bytes + 1)
    if len(body) > max_bytes:
        raise FetchError("too_big")
    if not unpacker.eof:
        raise FetchError("network")
    return body


def _exchange(url, sent, max_bytes, deadline):
    """One request, following nothing: (status, headers, body). The body is read for a 200
    only."""
    target = _target(url)
    connection = (_TLSConnection if target.tls else _Connection)(
        target.host, target.port, timeout=_left(deadline))
    connection.deadline = deadline
    try:
        connection.request("GET", target.path, headers=sent)
        with connection.getresponse() as response:
            status = response.status
            headers = {}
            for name, value in response.getheaders():
                name = name.lower()
                headers[name] = headers[name] + ", " + value if name in headers else value
            body = _read(response, max_bytes, deadline) if status == 200 else b""
        if status != 200:
            return status, headers, b""
        length = headers.get("content-length", "")
        if length.isdecimal() and len(body) < int(length) and "transfer-encoding" not in headers:
            raise FetchError("network")  # cut short
        packing = headers.get("content-encoding", "identity").strip().lower()
        if packing in ("gzip", "x-gzip"):
            body = _gunzip(body, max_bytes)
            del headers["content-encoding"]  # they described the packed body
            headers.pop("content-length", None)
        elif packing != "identity":
            raise FetchError("network")  # not asked for, cannot be read
        return 200, headers, body
    finally:
        connection.close()


def get(url, user_agent, etag=None, modified=None, max_bytes=2_000_000, timeout=15):
    """Download `url`, following at most 5 redirects. `etag` and `modified` are an earlier
    answer's ETag and Last-Modified: with them a page that has not changed comes back as
    status 304 with an empty body. A 200 comes back with its body, at most `max_bytes` long
    (as sent and as unpacked from gzip); any other status is FetchError("http_<status>").
    `url` in the Response is the address the answer came from, without fragment; `headers`
    has lowercase names.

    `timeout` seconds are for the whole call, every redirect included: connecting, the TLS
    handshake, sending the request, the status line, the headers and the body all end by
    then, however slowly and in however many pieces the site answers, and past it the call
    is FetchError("timeout"). A name with several addresses gives each an equal share of
    what is left. The one wait this does not cut short is the resolver's: the time a name
    look-up takes counts, but the look-up itself is not interrupted."""
    deadline = time.monotonic() + timeout
    sent = {"User-Agent": user_agent, "Accept": "*/*", "Accept-Encoding": "gzip",
            "Connection": "close"}
    for name, value in (("If-None-Match", etag), ("If-Modified-Since", modified)):
        if value and not any(c < " " or c == "\x7f" for c in value):  # they come from a site
            sent[name] = value
    try:
        for _ in range(MAX_REDIRECTS + 1):
            status, headers, body = _exchange(url, sent, max_bytes, deadline)
            if status in REDIRECTS and "location" in headers:
                # Bytes outside ASCII arrive as Latin-1 characters: back to %XX.
                location = quote(headers["location"], safe=string.punctuation,
                                 encoding="iso-8859-1")
                try:
                    url = urljoin(url, location)
                except ValueError:
                    raise FetchError("bad_url") from None
                continue
            if status not in (200, 304):
                raise FetchError("http_%d" % status)
            return Response(status, urldefrag(url).url, headers, body)
        raise FetchError("too_many_redirects")
    except FetchError:
        raise
    except TimeoutError:
        raise FetchError("timeout") from None
    except (OSError, http.client.HTTPException, ValueError, zlib.error):
        # ValueError: http.client raises it for some of what a server can send wrong.
        raise FetchError("network") from None
