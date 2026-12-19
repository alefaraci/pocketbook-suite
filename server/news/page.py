"""A saved web page as the ordered pieces of its article, from the bytes `fetch` downloaded.

read(body, url) -> {"title", "outlet", "photo", "canonical", "pieces"} or None.

A piece is {"kind": "text" | "head" | "item", "text"}, {"kind": "table", "rows": [[str]]} or
{"kind": "image", "src"}. They are all trafilatura takes for the article, in the page's order:
what of it is not the article is for Claude to say (clean.py). Texts are on one line, links
are their words, formulas plain symbols (formulas.py); a picture's caption is the text after
it.

Pages come from sites nobody vouches for: as in extract.py nothing here touches the network or
opens a file, and a page that cannot be read is a page without text. Addresses come out only
as whole http(s) ones.
"""
import re
from urllib.parse import urlsplit

from lxml import etree

from .extract import article, trafilatura  # imported there without its warning
from .feeds import MAX_TITLE, _cut, _site, _squeeze, clean_url, decode
from .formulas import HIGH, LOW, plain
from .write import _without_outlet

OPTIONS = {
    "output_format": "xml",
    "include_tables": True,
    "include_images": True,
    "include_formatting": True,
    "include_comments": False,
    "include_links": False,
    "favor_recall": True,  # what is too much can be dropped later, what is missing is lost
    "with_metadata": True,
}
# trafilatura's elements that are paragraphs of their own, and the kind of piece they make
KINDS = {"p": "text", "quote": "text", "head": "head", "item": "item"}
MAX_CELLS = 5000  # a larger table is text: no one could read its picture
# What starts a formula, as private characters where it is in code, until `_text` has read it
CODE = str.maketrans("$\\", "\ue010\ue011")
NOT_CODE = str.maketrans("\ue010\ue011", "$\\")
SCRIPTS = {"#sup": HIGH, "#sub": LOW}  # how trafilatura marks <sup> and <sub>
FIGURES = re.compile(r"[-+−]?[0-9]+")
# What a page's title has after the article's: one part, the name of the site or of a section
TAIL = re.compile(r"\s+[-–—|·]\s+(?:(?!\s[-–—|·]\s).)+")

# What draws a formula in a page, the nearest element that holds every copy of it
# (Wikipedia's, KaTeX's, MathJax's), and where its LaTeX is
DRAWN = "//math | //img[contains(@class, 'mwe-math-fallback')]"
WHOLE = ("ancestor::*[self::mjx-container or self::span["
         "contains(concat(' ', @class, ' '), ' katex ')"
         " or contains(concat(' ', @class, ' '), ' mwe-math-element ')]][1]")
LATEX = ("descendant-or-self::annotation[@encoding='application/x-tex']/text()"
         " | descendant-or-self::math/@alttext")
ALT = "descendant-or-self::img/@alt"
# Whether a formula has a line of its own
ALONE = ("boolean(descendant-or-self::*[@display='block' or @display='true']"
         " | parent::*[contains(@class, 'katex-display')])")
# How LaTeX writes MathML's elements, with each of their parts in its place
SHAPES = {"msup": "%s^{%s}", "msub": "%s_{%s}", "msubsup": "%s_{%s}^{%s}", "mover": "%s^{%s}",
          "munder": "%s_{%s}", "munderover": "%s_{%s}^{%s}", "mfrac": r"\frac{%s}{%s}"}
# MathML's characters that LaTeX would not take for themselves; the others need a backslash
ESCAPED = {"\\": r"{\backslash}", "~": "∼"}
# The signs MathML puts over a letter, as characters that go on the one before them
ACCENTS = dict(zip("¯^~→˙\u0304\u0302\u0303",
                   "\u0304\u0302\u0303\u20d7\u0307\u0304\u0302\u0303"))
NOT_SHOWN = re.compile("[\u2061-\u2064]")  # "times" and the like, for who hears a formula

# The attributes trafilatura looks for a picture's address in, and what is put after one
# without an extension; `clean_url` takes it off again
SOURCES = ("data-src", "data-lazy-src", "data-original", "src", "data-srcset", "srcset")
MARK = "#.png"

# What `_walk` gives between two pieces
END = object()


def _scripted(parts, marks):
    """The indices and powers of a <mmultiscripts>, which come in pairs."""
    return "".join("%s{%s}" % (mark, part) for mark, part in zip(marks, parts) if part.strip())


def _mathml(node):
    """A formula that comes only as MathML, in LaTeX."""
    tag = node.tag
    if tag in ("annotation", "annotation-xml"):
        return ""
    children = list(node.iterchildren(etree.Element))
    parts = [_mathml(child) for child in children]
    if tag == "mover" and len(parts) == 2 and children[1].text_content().strip() in ACCENTS:
        return parts[0] + ACCENTS[children[1].text_content().strip()]
    if tag == "mfrac" and re.fullmatch("0[a-z]*", node.get("linethickness", "")):
        return r"\binom{%s}" % "}{".join(parts)
    if tag in SHAPES and len(parts) == SHAPES[tag].count("%s"):
        return SHAPES[tag] % tuple(parts)
    if tag == "mroot" and len(parts) == 2:
        return r"\sqrt[%s]{%s}" % (parts[1], parts[0])
    if tag == "mmultiscripts" and parts:
        tags = [child.tag for child in children]
        end = tags.index("mprescripts") if "mprescripts" in tags else len(tags)
        marks = "_^" * len(parts)
        return (_scripted(parts[end + 1:], marks) + parts[0] + _scripted(parts[1:end], marks))
    if tag == "mtable":
        return "; ".join(filter(str.strip, parts))
    if tag == "mtr":
        return " ".join(parts)
    if tag == "mfenced":
        return (_escape(node.get("open", "(")) + ",".join(parts)
                + _escape(node.get("close", ")")))
    text = _escape(node.text or "") + "".join(parts)
    return r"\sqrt{%s}" % text if tag == "msqrt" else text


def _escape(text):
    """The characters of a formula, as LaTeX writes them."""
    return re.sub(r"[\\~{}%#&$_]", lambda m: ESCAPED.get(m.group(), "\\" + m.group()),
                  NOT_SHOWN.sub("", text))


def _formulas(tree):
    r"""Puts the LaTeX of each formula the page draws, as \(...\), in the place of all that
    draws it: MathML, and the copies for eyes or for screen readers next to it."""
    for node in tree.xpath(DRAWN):
        if node.getroottree().getroot() is not tree:
            continue  # gone with the formula it was a copy of
        whole = (node.xpath(WHOLE) or [node])[0]
        latex = next(filter(str.strip, whole.xpath(LATEX) + whole.xpath(ALT)), None)
        latex = latex or _mathml(node)
        alone = whole.xpath(ALONE)
        whole.clear(keep_tail=True)
        whole.text = r"\(%s\)" % latex.strip() if latex.strip() else ""
        inside = whole.xpath("boolean(ancestor::p)")
        whole.tag = "p" if alone and not inside else "span"
        if alone and inside:  # a paragraph inside another would lose words
            end = whole.makeelement("br")
            end.tail, whole.tail = whole.tail, None
            whole.addprevious(whole.makeelement("br"))
            whole.addnext(end)


def _picture(address, url):
    """A picture's address made whole; None if it is not one, or one of an SVG."""
    src = clean_url(address, url)
    return None if src and urlsplit(src).path.lower().endswith(".svg") else src


def _prepare(tree, url):
    """Puts right what trafilatura would lose. A <figcaption>, which it drops whole or in
    part, becomes a paragraph. It knows a picture by the extension in its address: one
    without gets MARK. After a picture it has no use for it drops the rest of the paragraph:
    the picture goes."""
    _formulas(tree)
    for article in list(tree.iter("d-article")):  # Distill's
        article.tag = "article"
    for caption in list(tree.iter("figcaption")):
        caption.tag = "p"
        caption.attrib.clear()
    for image in list(tree.iter("img")):
        for name in SOURCES:
            address = image.get(name, "").split()[:1]  # a srcset has more than one
            src = _picture(address[0].rstrip(","), url) if address else None
            if src and not trafilatura.utils.is_image_file(src):
                image.set(name, src + MARK)
        counter = "1" in (image.get("width"), image.get("height"))  # of visits: no picture
        if counter or (trafilatura.utils.image_src(image) is None
                       and not image.xpath("ancestor::picture")):
            image.drop_tree()  # the text after it stays


def _scripts(main):
    """Writes raised and lowered figures as such: without their tag 10<sup>6</sup> is 106."""
    for node in main.iter("hi"):
        table = SCRIPTS.get(node.get("rend"))
        if table and FIGURES.fullmatch(node.text or ""):
            node.text = node.text.translate(table)


def _text(text):
    """Text on one line, with its formulas as symbols but not what is in code."""
    return plain(_squeeze(text)).translate(NOT_CODE)


def _meta(tree, key):
    return tree.xpath("//meta[@property=$key or @name=$key]/@content", key=key)


def _walk(node, kind, url):
    """What is inside `node`, in order: (kind, text) for each run of text, END where a piece
    ends, and the pieces that are not text. `kind` is that of the text found there."""
    yield kind, node.text or ""
    for child in node:
        tag = child.tag
        if tag == "graphic":
            src = _picture(child.get("src"), url)
            if src:
                yield {"kind": "image", "src": src}
        elif tag == "table":
            yield from _table(child, url)
        elif tag == "lb":
            yield END if kind == "text" else (kind, " ")
        elif tag == "code" and node.tag in ("main", "quote", "cell"):
            for line in "".join(child.itertext()).splitlines():
                if line.strip():
                    yield {"kind": "text", "text": _text(line)}
        elif tag == "p" and kind != "text":  # an item's paragraphs are one piece
            yield kind, " "
            yield from _walk(child, kind, url)
            yield kind, " "
        elif tag in KINDS:
            yield END
            yield from _walk(child, KINDS[tag], url)
            yield END
        else:  # bold, italics, a list: no piece of their own
            yield from _walk(child, kind, url)
        yield kind, child.tail or ""


def _cell(cell):
    """A cell's text, on one line."""
    parts = []
    for event, node in etree.iterwalk(cell, events=("start", "end")):
        if node.tag != "hi":  # bold and the like are inside a word, the rest is not
            parts.append(" ")
        if event == "start":
            parts.append(node.text or "")
        elif node is not cell:
            parts.append(node.tail or "")
    return _text("".join(parts))


def _table(table, url):
    """A table, with rows all as long and without its empty rows and columns; or what is in
    its cells, one after the other, when it has one row or one column, as those that only
    place things on the page, or too many cells."""
    rows = [[_cell(cell) for cell in row.iterfind("cell")] for row in table.iterfind("row")]
    rows = [row for row in rows if any(row)]
    used = sorted({n for row in rows for n, text in enumerate(row) if text})
    if len(rows) > 1 and len(used) > 1 and len(rows) * len(used) <= MAX_CELLS:
        yield {"kind": "table",
               "rows": [[row[n] if n < len(row) else "" for n in used] for row in rows]}
        return
    for cell in table.iterfind("row/cell"):
        yield END
        yield from _walk(cell, "text", url)
    yield END


def _pieces(main, url):
    _scripts(main)
    for code in main.iterfind(".//code"):
        for part in code.iter(etree.Element):
            part.text = (part.text or "").translate(CODE)
            if part is not code:
                part.tail = (part.tail or "").translate(CODE)
    pieces, kind, parts = [], None, []

    def close():
        text = _text("".join(parts))
        if text:
            pieces.append({"kind": kind, "text": text})
        parts.clear()

    for found in _walk(main, "text", url):
        if isinstance(found, tuple):
            if found[0] != kind:
                close()
                kind = found[0]
            parts.append(found[1])
        else:
            close()
            if found is not END:
                pieces.append(found)
    close()
    return pieces


def _bare(title, pieces, outlet):
    """`title` without the site's name at its end. Where the page has the title as a heading
    too, that says where it ends."""
    heads = [piece["text"] for piece in pieces if piece["kind"] == "head"
             and title.startswith(piece["text"])
             and (title == piece["text"] or TAIL.fullmatch(title, len(piece["text"])))]
    return max(heads, key=len, default=None) or _without_outlet(title, outlet) or title


def read(body, url):
    """The page `body` (bytes) found at `url`; None if there is no text in it. The title and
    the photo are those `extract.article` gives, the title without the site's name; a page
    that has no title has its outlet's name. The outlet is og:site_name, else the site's name;
    `canonical` the address the page gives as its own."""
    try:
        tree = trafilatura.load_html(decode(body)[0])
        names = _meta(tree, "og:site_name")
        addresses = tree.xpath("//link[@rel='canonical']/@href") + _meta(tree, "og:url")
        _prepare(tree, url)
        doc = etree.fromstring(trafilatura.extract(tree, url=url, **OPTIONS),
                               etree.XMLParser(resolve_entities=False, no_network=True))
        pieces = _pieces(doc.find("main"), url)
    except Exception:  # a page trafilatura or lxml cannot read is a page without text
        return None
    if all(piece["kind"] == "image" for piece in pieces):
        return None
    about = article(body, url)
    outlet = next(filter(None, map(_squeeze, names)), None) or _site(urlsplit(url).hostname)
    outlet = _cut(outlet, MAX_TITLE)
    return {
        "title": _bare(about["title"] or outlet, pieces, outlet),
        "outlet": outlet,
        "photo": about["photo"],
        "canonical": next(filter(None, (clean_url(a, url) for a in addresses)), None),
        "pieces": pieces,
    }
