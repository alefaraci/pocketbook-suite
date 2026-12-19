"""A link made one clean article in Italian, for the collection of saved ones.

make(config, prompts, url, get, claude_run, folder_maker, known) -> (article, {file: jpeg})

An article is {"title", "outlet", "photo"?: {"file", "w", "h"}, "blocks": [block]}, a block
{"kind": "text" | "head" | "item", "text"} or {"kind": "chart" | "table", "file", "w", "h",
"caption"?}, in the page's order. `file` is the first 12 hex digits of the JPEG's sha256, and
".jpg".

    the page      downloaded, and taken apart into numbered pieces       page.read
    pictures      downloaded one at a time, on numbered sheets           images.prepare, .sheet
    the choice    one Claude Code run says which pieces are the article,
                  which pictures are charts, the language                prompts/pick.md
    translation   of an article not in Italian, a run for each part      prompts/translate.md
    the blocks    tables drawn                                           tables.draw

Claude chooses by number and the program copies: an article in Italian has the page's words,
character for character but for the spaces inside « », and takes one run. A translation counts,
piece by piece, only when it says as much as the original with the same numbers (`_faithful`);
the pieces that do not are asked for once more, all together, and then stay in their language.

Pages, pictures and answers are not trusted. Pieces go in files, each on one line, that the
instructions call material; numbers that are no piece's are passed over, and an answer with
nothing to use is asked for once more, in a new folder. Downloads go through the `get` given
(fetch.get's signature). Nothing here writes to the log, and no exception carries more than a
short code.
"""
import functools
import hashlib
import os
import re
import time

from . import checks, claude, feeds, fetch, images, page, tables, write
from .choose import COMMENT
from .pipeline import PHOTO_BYTES, _fetch

PAGE_BYTES = 8_000_000  # an article saved to be read can be a long page
PAGE_SECONDS = 30

MAX_PICTURES = 60  # a page
PICTURE_SECONDS = 120  # for all the pictures of a page, and
ONE_PICTURE = 15  # for one
PAUSE = 0.2  # seconds before each: one reader's visit, far slower than a browser's
GIF = re.compile(r"\.gif(?=\?|$)", re.IGNORECASE)
PER_SHEET = 9

MAX_ARTICLE = 100_000  # characters kept, before they are translated
MAX_FINISHED = 120_000  # and of the blocks made of them: Italian is longer than English
MAX_BLOCKS = 10_000  # the app refuses the whole collection for an article of more (newssaved.lua)
MAX_PAGE = 400_000  # characters of pieces.md: more than Claude can look at
MAX_PART = 12_000  # characters of part.md, unless one piece alone is longer
MAX_TABLES = 20  # pictures of tables in an article; a table that needs more than are left is text
TABLE_ROWS = tables.HEIGHT // (tables.LINE + 2 * tables.GAP)  # a picture never holds more
UNCHANGED = 200  # characters: a longer text given back as it was may not have been translated
ROWS_SHOWN = 3  # of a table, for the choice
WORDS = ("text", "item")  # the kinds an article cannot do without
# What Claude Code says when it cannot be used now, beside a limit; and when it is what it was
# given that is too much for it or refused, which can name a limit or the usage too
BUSY = re.compile(r"\b(?:429|529)\b|usage|credit balance|overloaded", re.IGNORECASE)
TOO_MUCH = re.compile(r"too (?:long|large)|context (?:limit|window)|long context|usage polic"
                      r"|(?:size|dimension|token|MB) limit", re.IGNORECASE)
# The space inside « », one at most in a text on one line; not those outside » «, as German has them
INSIDE = re.compile(r"(?<=«)(?<![\w.,!?…]«)\s|\s(?=»(?!\w))")
# A century's number, which in Italian is in words or in Roman numerals
ORDINAL = r"[0-9]{1,2}(?:st|nd|rd|th|ste|de|e)"
CENTURY = re.compile(
    r"\b%s(?:(?:-|-?,?\s+(?:and|or|to|en|of)\s+)%s){0,3}[-\s]+(?:century|centuries|eeuw)"
    r"|\b[0-9]{1,2}\.(?:\s+(?:und|oder|bis)\s+[0-9]{1,2}\.)?\s+jahrhundert" % (ORDINAL, ORDINAL),
    re.IGNORECASE)
LANGUAGE = re.compile(r"([a-z]{2,3})(?:[-_][\w-]*)?", re.IGNORECASE)  # "it", "it-IT"

PICK = ("Say which pieces of this page are its article. Read all of `pieces.md`%s. Then write "
        "your answer to `result.json`.")
SHEETS = ", then look at every picture in `sheets/` (%d: `01.jpg` and so on)"
TRANSLATE = ("Translate every piece in `part.md`: all of them, each under its own number. Then "
             "write your answer to `result.json`.")
REFUSED = ("\n\nThe program refused an earlier translation of these pieces: one was missing, was "
           "given back untranslated, was much shorter or longer than the original, or did not "
           "have the same numbers. Translate each of them whole, and check that every number of "
           "the original is there, in the same digits and as many times, and that there is no "
           "other.")
AGAIN = "\n\nAn earlier attempt was rejected by the program: %s Do the task again from the files."
EXPLAINED = {
    "shape": "the answer was not an object of the shape described.",
    "complete": "`complete` was not `true` or `false`.",
    "language": "`language` was not a two-letter code such as `it` or `en`.",
    "keep": "`keep` was not a list with the numbers of pieces that are in `pieces.md`, written "
            "as numbers, without quotation marks.",
    "charts": "`charts` was not a list.",
    "pieces": "`pieces` had a text for none of the numbers in `part.md`.",
    **{code: write.EXPLAINED[code] for code in ("bad_json", "no_result", "too_big")},
}


class Failed(Exception):
    """There is no article. `code` (and the message) says why."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


class Wait(Exception):
    """Claude Code cannot be used now, which is not the link's fault. The message is
    claude.run's code."""


class Interrupted(Exception):
    """Claude Code was ended from outside, as it is when the service stops."""


class Known(Exception):
    """The page is one the caller already has."""


class _BadAnswer(Exception):
    """Claude's answer cannot be used. `why` is a short code."""

    def __init__(self, why):
        super().__init__(why)
        self.why = why


# --- the page and its pictures -------------------------------------------------------------

def _page(config, url, get, known):
    try:
        response = get(url, config["user_agent"], max_bytes=PAGE_BYTES, timeout=PAGE_SECONDS)
    except fetch.FetchError as e:
        raise Failed(e.code) from None

    def check(address):
        if address and known(address):
            raise Known

    check(feeds.clean_url(response.url, None))
    found = page.read(response.body, response.url)
    if found is None:
        raise Failed("no_article")
    check(found["canonical"])
    return found


def _pictures(found, config, get, clock, sleep):
    """(the page's photo or None, {piece number: picture}, {address: piece number}), each
    picture as `images.prepare` gives it. One that comes more than once is under the number of
    the first piece that has it, which the addresses of all of them lead to; one that cannot be
    had is in neither."""
    photo = found["photo"] if images.plausible(found["photo"]) else None
    numbers = {}  # address -> the first piece with it
    for number, piece in enumerate(found["pieces"], 1):
        if (piece["kind"] == "image" and len(numbers) < MAX_PICTURES
                and images.plausible(GIF.sub("", piece["src"]))):
            numbers.setdefault(piece["src"], number)
    made_photo, charts = None, {}
    end = clock() + PICTURE_SECONDS
    for url in dict.fromkeys(([photo] if photo else []) + list(numbers)):
        sleep(PAUSE)
        left = end - clock()
        if left <= 0:
            break
        response = _fetch(get, url, config, max_bytes=PHOTO_BYTES,
                          timeout=min(ONE_PICTURE, left))
        if response is None:
            continue
        if url == photo:
            made_photo = images.prepare(response.body, config["photo_width"])
        if url in numbers:
            charts[url] = images.prepare(response.body, config["photo_width"], chart=True)
    first, places = {}, {}
    for url, number in numbers.items():  # the page's order, in which the photo may not be first
        if charts.get(url):
            places[url] = first.setdefault(charts[url], number)
    return made_photo, {number: made for made, number in first.items()}, places


# --- Claude --------------------------------------------------------------------------------

def _run(config, claude_run, folder_maker, prompt, files, user):
    """What one run of Claude Code answers, in a new folder with `files` ({name: bytes})."""
    folder = folder_maker()
    for name, data in files.items():
        path = os.path.join(folder, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
    system = re.sub(r"\n\n\n+", "\n\n", COMMENT.sub("", prompt)).strip()
    system = system.replace("{language}", config["language"])
    out = claude_run(config, folder, system + "\n\n" + claude.RULES, user)
    if out.get("ok"):
        return out.get("data")
    code, detail = out.get("error"), out.get("detail") or ""
    if out.get("stopped"):
        raise Interrupted
    if code in ("no_token", "cannot_start", "claude_auth") or not TOO_MUCH.search(detail) and (
            code == "claude_limit" or BUSY.search(detail)):
        raise Wait(code)
    if code in claude.UNAVAILABLE:
        raise Failed("claude_timeout" if code == write.TIMEOUT else code)
    raise _BadAnswer(code)


def _ask(run, user, read):
    """What `read` makes of the answer to `user`, asked for once more if it is a bad one."""
    problem = ""
    for _ in (1, 2):
        try:
            return read(run(user + problem))
        except _BadAnswer as e:
            problem = AGAIN % EXPLAINED.get(e.why, write.UNEXPLAINED)
    raise Failed("bad_answer")


def _file(lines):
    return "".join(line + "\n" for line in lines).encode("utf-8", "replace")


# --- the choice ----------------------------------------------------------------------------

def _line(number, piece, places):
    kind = piece["kind"]
    if kind == "image":
        place = places.get(piece["src"])
        if place == number:
            return "[%d] image" % number
        return "[%d] image | %s" % (number, "same as [%d]" % place if place else "missing")
    words = piece["text"] if kind != "table" else " / ".join(
        ", ".join(row) for row in piece["rows"][:ROWS_SHOWN])
    return "[%d] %s | %s" % (number, kind, write._plain(words))


def _choice(pieces, pictures, answer):
    """(language, the numbers of the pieces kept, {number of a chart: its caption's or None})
    from an answer. A caption is a piece of text that no chart before has; it is not kept as
    text too. Any other piece named as one is kept, for no text to be lost."""
    if not isinstance(answer, dict):
        raise _BadAnswer("shape")
    complete, language = answer.get("complete"), answer.get("language")
    if complete is False:
        raise Failed("incomplete")
    if complete is not True:
        raise _BadAnswer("complete")
    language = LANGUAGE.fullmatch(language.strip()) if isinstance(language, str) else None
    if not language:
        raise _BadAnswer("language")
    if answer.get("keep") == []:
        raise Failed("no_article")
    kinds = {number: piece["kind"] for number, piece in enumerate(pieces, 1)}

    def kind(number):
        return kinds.get(number) if type(number) is int else None

    keep = answer.get("keep")
    keep = {n for n in keep if kind(n) not in (None, "image")} if isinstance(keep, list) else None
    if not keep:
        raise _BadAnswer("keep")
    listed = answer.get("charts")
    if not isinstance(listed, list):
        if pictures:
            raise _BadAnswer("charts")
        listed = []
    charts = {}
    for chart in filter(lambda chart: isinstance(chart, dict), listed):
        number, caption = chart.get("image"), chart.get("caption")
        if kind(caption) not in (None, "image"):
            keep.add(caption)
        if kind(number) == "image" and number in pictures and number not in charts:
            free = kind(caption) == "text" and caption not in charts.values()
            charts[number] = caption if free else None
    keep -= set(charts.values())
    if not any(kinds[number] in WORDS for number in keep):
        raise Failed("no_article")
    return language.group(1).lower(), keep, charts


def _pick(run, found, pictures, places):
    lines = ["[0] title | " + write._plain(found["title"])] + [
        _line(number, piece, places) for number, piece in enumerate(found["pieces"], 1)]
    if sum(map(len, lines)) > MAX_PAGE:
        raise Failed("too_long")
    files = {"pieces.md": _file(lines)}
    shown = [(number, made[0]) for number, made in pictures.items()]
    for start in range(0, len(shown), PER_SHEET):
        files["sheets/%02d.jpg" % (start // PER_SHEET + 1)] = images.sheet(
            shown[start:start + PER_SHEET])
    user = PICK % (SHEETS % (len(files) - 1) if shown else "")
    return _ask(functools.partial(run, files), user,
                functools.partial(_choice, found["pieces"], pictures))


# --- the translation -----------------------------------------------------------------------

def _texts(piece):
    return [cell for row in piece["rows"] for cell in row] if "rows" in piece else [piece["text"]]


def _figures(text):
    """The numbers of two digits or more in a text, in order of size: where digits are in
    groups of three after a space, read as one number and read one by one."""
    found = checks._numbers(checks._text(text))
    whole = [number for number, _ in found]
    apart = [part for number, parts in found for part in parts or (number,)]
    return [sorted(number for number in reading if len(number) > 1) for reading in (whole, apart)]


def _faithful(text, translation):
    """Whether a translation can be one of `text`, as far as a program can tell:
    - its numbers are the same, each as many times, in any order. They are compared as
      `checks` does, reduced to their digits without separators ("1,300" and "1.300" are
      1300, "1.5" is 15); those that are then of one digit do not count, which in a
      translation may be in words; "12 300" counts as 12300 or as 12 and 300; a century's
      number can be missing, for "nel Novecento" or "nel XX secolo";
    - it is not a summary or something else: at least half as long as the original, 40
      characters aside, and at most eight times (Chinese takes a quarter of the characters)."""
    return (len(text) <= 2 * len(translation) + 40 and len(translation) <= 8 * len(text) + 100
            and any(reading in _figures(translation)
                    for original in (text, CENTURY.sub(" ", text))
                    for reading in _figures(original)))


def _parts(texts):
    """{number: text} divided in parts of at most MAX_PART characters of part.md; a text is
    never divided."""
    parts, room = [], 0
    for number, text in texts.items():
        size = len(_numbered(number, text)) + 1
        if not parts or size > room:
            parts.append({})
            room = MAX_PART
        parts[-1][number] = text
        room -= size
    return parts


def _numbered(number, text):
    return "[%d] %s" % (number, write._plain(text))


def _answered(part, answer):
    """{number: translation} for the texts of `part` the answer has one for."""
    given = answer.get("pieces") if isinstance(answer, dict) else None
    if not isinstance(given, dict):
        raise _BadAnswer("shape")
    found = {number: write._plain(given.get(str(number))) for number in part}
    found = {number: text for number, text in found.items() if text}
    if not found:
        raise _BadAnswer("pieces")
    return found


def _translate(run, texts):
    """{text: its translation} for the texts that have one; the same text is translated once,
    and one without a letter not at all. A long one that comes back as it was is asked for
    again, and then taken: it can be code, or a quotation."""
    texts = dict(enumerate((text for text in dict.fromkeys(texts)
                            if any(map(str.isalpha, text))), 1))
    done = {}

    def take(answered, again):
        for number, translation in answered.items():
            text = texts[number]
            same = len(text) > UNCHANGED and translation == write._plain(text)
            if _faithful(text, translation) and (again or not same):
                done[text] = translation

    def asker(part):
        return functools.partial(run, {"part.md": _file(
            _numbered(number, text) for number, text in part.items())})

    for part in _parts(texts):
        take(_ask(asker(part), TRANSLATE, functools.partial(_answered, part)), False)
    for part in _parts({number: text for number, text in texts.items() if text not in done}):
        try:
            take(_answered(part, asker(part)(TRANSLATE + REFUSED)), True)
        except _BadAnswer:
            pass  # they stay as the page has them
    if texts and not done:
        raise Failed("bad_answer")
    return done


# --- the article ---------------------------------------------------------------------------

def make(config, prompts, url, get, claude_run, folder_maker, known=lambda url: False,
         clock=time.monotonic, sleep=time.sleep):
    """The article at `url` and its pictures. `prompts` is what pipeline.load_prompts returns,
    `get` has the signature of fetch.get and `claude_run` that of claude.run; `folder_maker`
    makes a new folder for each run, and the caller clears them. `known(address)` is asked of
    the address the page came from, after the redirects, then of the one it gives as its own,
    both as feeds.clean_url makes them. The first is often `url` itself: `known` must not count
    the link being made. `clock` and `sleep` time the pictures.

    Raises:
    - Known: `known` is true of either address;
    - Failed: a download's code (fetch.py); "no_article" (no text on the page, or none that is
      an article's), "incomplete" (only the beginning is there), "too_long" (more than
      MAX_ARTICLE characters kept, or MAX_FINISHED in the article once it is translated and has
      tables as text, or MAX_BLOCKS, or a page of more than MAX_PAGE), "bad_answer" (twice for
      the same files, or a translation with nothing to use), "claude_timeout", claude.SECRET,
      "claude_failed", and "claude_limit" for a limit of length or size;
    - Wait: Claude Code is missing, not signed in, at a limit of use or its service overloaded;
    - Interrupted: Claude Code was ended from outside;
    - an OSError from the disk or from starting Claude Code goes through."""
    found = _page(config, url, get, known)
    photo, pictures, places = _pictures(found, config, get, clock, sleep)

    def runner(name):
        return functools.partial(_run, config, claude_run, folder_maker, prompts[name])

    language, keep, charts = _pick(runner("pick"), found, pictures, places)
    pieces = dict(enumerate(found["pieces"], 1))
    kept = [pieces[number] for number in sorted(keep.union(filter(None, charts.values())))]
    texts = [text for piece in kept for text in _texts(piece)]
    if sum(map(len, texts)) > MAX_ARTICLE:
        raise Failed("too_long")
    done = {}
    if language != write.FALLBACK_LANG:
        done = _translate(runner("translate"), [found["title"]] + texts)

    files, blocks, drawn = {}, [], 0

    def saved(made):
        jpeg, width, height = made
        name = hashlib.sha256(jpeg).hexdigest()[:12] + ".jpg"
        files[name] = jpeg
        return {"file": name, "w": width, "h": height}

    def say(text):
        return INSIDE.sub("", done.get(text, text))

    for number, piece in pieces.items():
        if number in charts:
            block = {"kind": "chart", **saved(pictures[number])}
            if charts[number]:
                block["caption"] = say(pieces[charts[number]]["text"])
            blocks.append(block)
        elif number in keep and piece["kind"] == "table":
            rows = [[say(cell) for cell in row] for row in piece["rows"]]
            parts, room = None, MAX_TABLES - drawn
            if len(rows) <= room * TABLE_ROWS:
                parts = tables.draw(rows, config["photo_width"])
            if parts and len(parts) <= room:
                drawn += len(parts)
                blocks += [{"kind": "table", **saved(part)} for part in parts]
            else:
                blocks += [{"kind": "text", "text": line} for line in tables.as_text(rows)]
        elif number in keep:
            blocks.append({"kind": piece["kind"], "text": say(piece["text"])})

    if (len(blocks) > MAX_BLOCKS or sum(
            len(block.get("text") or block.get("caption", "")) for block in blocks) > MAX_FINISHED):
        raise Failed("too_long")
    article = {"title": say(found["title"]), "outlet": found["outlet"], "blocks": blocks}
    if photo and photo[0] not in files.values():
        article["photo"] = saved(photo)
    return article, files
