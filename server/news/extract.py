"""The text of an article and the address of its photo, from a page `fetch` downloaded.

article(html, url) -> {"title", "paragraphs", "text", "photo"}.

Pages come from sites nobody vouches for. This module never touches the network and never
opens a file: the page is decoded by `feeds.decode`, with a charset taken from a short list
of text encodings and never a codec named by the page, and trafilatura is handed the text,
which it can only parse (given bytes, it would also unpack them if they looked compressed).
The text comes out plain, without links, images, tables or comments; the photo is only the
one the page names as its own in og:image or twitter:image, never a picture from the body,
and only as a whole http(s) address.
"""
import warnings
from html.parser import HTMLParser

from urllib3.exceptions import DependencyWarning

with warnings.catch_warnings():
    # trafilatura's download module, never used here, asks urllib3 for SOCKS support, and
    # urllib3 warns when PySocks is not installed.
    warnings.simplefilter("ignore", DependencyWarning)
    import trafilatura

from .feeds import _squeeze, _title as _as_title, clean_url, decode
from .titles import without_hour

PHOTO_KEYS = ("og:image", "twitter:image")  # in order of preference
TITLE_KEY = "og:title"
# Where the title and the photo are looked for: the head of any page, and a bound on the
# time html.parser can take over a hostile one.
HEAD_ZONE = 512 * 1024  # bytes
EXTRACT_OPTIONS = {
    "include_links": False,
    "include_images": False,
    "include_tables": False,
    "include_comments": False,
    "favor_precision": True,
    "output_format": "txt",
}


class _Head(HTMLParser):
    """The <meta> values the module reads ({key: [values]}, keys in lowercase, from
    `property` or `name`) and the text of the first <title>."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.meta = {}
        self.title = None
        self.in_title = False
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if tag == "meta":
            attrs = dict(attrs)
            key = (attrs.get("property") or attrs.get("name") or "").strip().lower()
            content = attrs.get("content")
            if key in PHOTO_KEYS + (TITLE_KEY,) and content is not None:
                self.meta.setdefault(key, []).append(content)
        elif tag == "title" and self.title is None:
            self.in_title = True

    def handle_startendtag(self, tag, attrs):
        if tag == "meta":
            self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag == "title" and self.in_title:
            self.in_title = False
            self.title = "".join(self.parts)

    def handle_data(self, data):
        if self.in_title:
            self.parts.append(data)


def _head(text):
    """What _Head finds in `text`; nothing if html.parser fails on it (older versions of
    html.parser raise on some markup, such as "<![x")."""
    parser = _Head()
    try:
        parser.feed(text)
        parser.close()
    except Exception:
        return _Head()
    return parser


def _title(head):
    """The page's og:title, else its <title>, without an hour before it; None if it has
    neither."""
    for value in head.meta.get(TITLE_KEY, []) + [head.title or ""]:
        title = _as_title(_squeeze(value))
        if title:
            return title
    return None


def _photo(head, url):
    """The first og:image, else twitter:image, that is a whole http(s) address once made
    whole against `url`."""
    for key in PHOTO_KEYS:
        for value in head.meta.get(key, []):
            photo = clean_url(value, url)
            if photo:
                return photo
    return None


def _paragraphs(text, title):
    """The lines of trafilatura's text, without runs of white space and without a first
    line that only repeats the title, with or without an hour before it (`title` has none)."""
    paragraphs = [_squeeze(line) for line in (text or "").splitlines()]
    paragraphs = [p for p in paragraphs if p]
    if paragraphs and title and without_hour(paragraphs[0]).casefold() == title.casefold():
        paragraphs = paragraphs[1:]
    return paragraphs


def article(html, url):
    """{"title": str or None, "paragraphs": [str], "text": str, "photo": str or None} of
    the page `html` (bytes) found at `url`. `text` is the paragraphs joined by blank lines;
    a page without an article has no paragraphs and an empty text. Anything but bytes is a
    page without anything."""
    if not isinstance(html, bytes):
        html = b""
    text, encoding = decode(html)
    # A character cut in two at the end is replaced: the head is read in the page's encoding.
    head = _head(html[:HEAD_ZONE].decode(encoding, "replace"))
    title = _title(head)
    try:
        found = trafilatura.extract(text, **EXTRACT_OPTIONS) if text else None
    except Exception:  # a page trafilatura cannot read is a page without an article
        found = None
    paragraphs = _paragraphs(found, title)
    return {
        "title": title,
        "paragraphs": paragraphs,
        "text": "\n\n".join(paragraphs),
        "photo": _photo(head, url),
    }
