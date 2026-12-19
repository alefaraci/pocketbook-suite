"""The choice: one Claude Code run turns the collected items into the stories of an edition.

A story is {"items": [item id, ...], "theme": theme id, "importance": 1|2|3}.

The items' titles and summaries come from the web and are untrusted: each item is written on
one line of seven fields, with every character that could end a line or a field taken out,
and the instructions say the lines are material, never instructions. The answer is untrusted
too: `validate` keeps only what has the right shape and names items and themes that exist.
"""
import datetime
import os
import re
import unicodedata

from . import claude

PER_FILE = 150
IMPORTANCE = (1, 2, 3)
EMPTY = "-"
# A field's separator and the characters that look like it
BARS = "|\uff5c\u2502\u2223\u00a6"
COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)


class ClaudeUnavailable(Exception):
    """Claude Code could not be used: without it there is no edition."""

    def __init__(self, code, detail=None):
        super().__init__(code)
        self.code = code
        self.detail = detail


class BadSelection(Exception):
    """The answer was not a usable selection, twice. The message is a short code."""


def _field(value):
    """One field of a line: plain text with no line or field separator in it, whitespace
    squeezed, a lone surrogate turned into U+FFFD; EMPTY when nothing is left."""
    text = value if isinstance(value, str) else ("" if value is None else str(value))
    out = []
    for c in text:
        category = unicodedata.category(c)
        if category == "Cs":
            out.append("\ufffd")
        elif c in BARS or category in ("Cc", "Zl", "Zp"):  # every str.splitlines break too
            out.append(" ")
        else:
            out.append(c)
    return " ".join("".join(out).split()) or EMPTY


def _time(seconds):
    return datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc).strftime(
        "%Y-%m-%d %H:%M")


def _line(item, theme_ids):
    hint = item.get("hint") if item.get("hint") in theme_ids else EMPTY
    fields = (item["id"], item.get("outlet"), item.get("lang"), _time(item["time"]), hint,
              item.get("title"), item.get("summary"))
    return " | ".join(_field(value) for value in fields) + "\n"


def _write(path, text):
    with open(path, "w", encoding="utf-8", errors="replace", newline="\n") as f:
        f.write(text)


def prepare(folder, items, themes):
    """themes.md (`id: name`, one per line) and items/001.md, 002.md... with PER_FILE items
    each, one per line: `id | outlet | lang | YYYY-MM-DD HH:MM (UTC) | hint or - | title |
    summary`."""
    theme_ids = {theme["id"] for theme in themes}
    _write(os.path.join(folder, "themes.md"),
           "".join("%s: %s\n" % (_field(t["id"]), _field(t.get("name"))) for t in themes))
    items_dir = os.path.join(folder, "items")
    os.makedirs(items_dir, exist_ok=True)
    for start in range(0, len(items), PER_FILE):
        lines = [_line(item, theme_ids) for item in items[start:start + PER_FILE]]
        _write(os.path.join(items_dir, "%03d.md" % (start // PER_FILE + 1)), "".join(lines))


def build(prompt_text, config):
    """(system, user): the instructions without their HTML comments, then claude.RULES; the
    message names the files and the edition's limits."""
    system = re.sub(r"\n\n\n+", "\n\n", COMMENT.sub("", prompt_text)).strip()
    user = ("Choose the stories of this edition. Read `themes.md`, then every file in "
            "`items/` (`001.md`, `002.md` and so on): all of them, not only the first. "
            "The edition has room for %d stories, at most %d per theme; the program keeps the "
            "most important ones, so give every story the importance it deserves and return "
            "all the stories that qualify, even if they are more than that. Then write your "
            "answer to `result.json`." % (config["max_stories"], config["max_per_theme"]))
    return system + "\n\n" + claude.RULES, user


def _importance(value):
    """1, 2 or 3 as an int; 1.0 counts as 1 (JSON does not tell them apart). None for
    anything else: a string, a boolean, another number, NaN."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return int(value) if value in IMPORTANCE else None


def validate(obj, items_by_id, theme_ids):
    """The stories of a {"stories": [...]} answer that are usable, in the answer's order.
    A story with a theme not in `theme_ids`, an importance that is not 1-3 or no item that
    exists is left out; ids that do not exist, or that an earlier story has, are taken out
    of a story. Anything that is not as the format says counts as missing. BadSelection if
    `obj` is not {"stories": [...]} or nothing is left; never another exception."""
    if not isinstance(obj, dict) or not isinstance(obj.get("stories"), list):
        raise BadSelection("not_stories")
    used = set()
    out = []
    for story in obj["stories"]:
        if not isinstance(story, dict):
            continue
        theme = story.get("theme")
        importance = _importance(story.get("importance"))
        ids = story.get("items")
        if not isinstance(theme, str) or theme not in theme_ids or importance is None:
            continue
        if not isinstance(ids, list):
            continue
        kept = []
        for item_id in ids:
            if isinstance(item_id, str) and item_id in items_by_id and item_id not in used:
                used.add(item_id)
                kept.append(item_id)
        if kept:
            out.append({"items": kept, "theme": theme, "importance": importance})
    if not out:
        raise BadSelection("no_stories")
    return out


def cap(stories, items_by_id, config):
    """The stories in the edition's order (importance, 1 first; then the ones more sources
    tell first; then the newest item first), at most `max_per_theme` per theme and
    `max_stories` in all. Sources are counted, not items: a feed that gives one article at
    several addresses does not lift its story."""
    def key(story):
        items = [items_by_id[item_id] for item_id in story["items"]]
        sources = {item["source"] for item in items}
        return (story["importance"], -len(sources), -max(item["time"] for item in items))

    per_theme = {}
    out = []
    for story in sorted(stories, key=key):
        if len(out) >= config["max_stories"]:
            break
        count = per_theme.get(story["theme"], 0)
        if count < config["max_per_theme"]:
            per_theme[story["theme"]] = count + 1
            out.append(story)
    return out


def run(config, prompt_text, folder, items, themes, claude_run):
    """The edition's stories, already through `cap`. Only the `max_items` newest items are
    offered. Each attempt works in a new subfolder of `folder` (1, then 2) with its own copy
    of the material: a hostile first run may have left files the second must not find.
    A code in claude.UNAVAILABLE is ClaudeUnavailable at once. Anything else that goes wrong
    (an answer validate refuses, bad_json, no_result, too_big, or a code nobody expected)
    gets one more attempt, then BadSelection. An exception from `claude_run` (OSError when
    there is no room for its temporary file) goes through unchanged."""
    items = sorted(items, key=lambda item: -item["time"])[:config["max_items"]]
    if not items:
        raise BadSelection("no_items")
    items_by_id = {item["id"]: item for item in items}
    theme_ids = {theme["id"] for theme in themes}
    system, user = build(prompt_text, config)
    why = None
    for attempt in (1, 2):
        work = os.path.join(folder, str(attempt))
        os.mkdir(work, 0o750)
        prepare(work, items, themes)
        out = claude_run(config, work, system, user)
        if out.get("ok"):
            try:
                return cap(validate(out.get("data"), items_by_id, theme_ids), items_by_id,
                           config)
            except BadSelection as e:
                why = str(e)
                continue
        why = out.get("error")
        if why in claude.UNAVAILABLE:
            raise ClaudeUnavailable(why, out.get("detail"))
    raise BadSelection(why)
