"""The shape of an edition, how it grows out of the one before, and how its front page and
theme pages are laid out.

An edition is the contract with the reader app, which reads it in Lua on the e-reader:

{"v": 1, "id": "2026-12-15-0630", "made": 1797312600, "kind": "morning",
 "themes": [{"id", "name"}],
 "articles": [{"id", "theme", "title", "summary", "paragraphs": [str], "time", "new",
               "written", "photo": {"file", "w", "h", "caption", "credit"},
               "sources": [{"outlet", "title"}]}],
 "front": {"lead": id|null, "secondary": [id], "briefs": [id]},
 "pages": [{"theme", "articles": [id]}]}

`kind` is morning, evening or extra. `photo` is left out when there is none; `caption` is
null or text. `themes` and `pages` hold only the themes with at least one article, in the
paper's order, one page each; every article is on its theme's page, once, the most recent
first. `new` says that the article was written for this edition, not kept from the one before.
`secondary` has at most six ids; `lead` is null only when no article can lead (none, or all
of them short). `briefs` may be empty, and no two are of the same theme, though one may be of
a theme the lead or `secondary` have: so `build` makes them, but `validate` does not ask for
it, because an edition made before can have many of one theme. An edition has at most 600
articles: the app refuses a longer one. `made` and `time` are seconds since the epoch, UTC.

Every string is plain text, on one line: no control characters and no lone surrogates, so
that the file is UTF-8 any strict parser reads. It may hold <, >, & and quotes: the app draws
text, it does not interpret it. `build` cleans what it is given; `validate` refuses what is
not so. `build` also takes off an hour left before a title (titles.py); `validate` lets it be.

Beside an edition goes its meta, which the app never sees: for each article the addresses it
covers, and whether it is short (too little text to lead the front page):

{"articles": {id: {"urls": [url], "short": bool, "waiting": [url], "base": int}}}

`urls` are what the article counts as made from: the addresses of its sources, then those it
inherited from the articles it took the place of, edition after edition. A source of an old
article that is not among those of the new one is covered all the same, and does not come
back as a story of its own.

`base` is how many of `urls` were the story's own when it was written. The new sources are
measured against these alone (`classify`): were the inherited ones counted too, a story that
goes on for days would need more sources each time it is written again.

`waiting` are the addresses that came later about the same story and were too few for the
article to be written again (`enough`). They are kept so that they add up, run after run,
and so that none of them becomes an article of its own beside the one it is about. When a
story takes the article's place they are among the `urls` it inherits, whether it was given
them or not: nothing waits there, and the count starts again from the new one's `base`.

An address is in one article only, and there in one of the two lists: two articles with one
in common would both go when either of them is written again.

The next run is told by it what each story is to the edition (`classify`), adds to it what
is to wait (`remember`), and learns from it which articles a new one takes the place of
(`build`). It is read back from the disk, and an older edition's has no `base`, or no
`waiting` either, or is {"articles": {id: [url]}}: all are read, and what is none of them is
passed over. Without a sound `base` all of `urls` count as the article's own.
"""
import hashlib
import json
import re
import unicodedata

from .sources import ID as THEME_ID
from .titles import without_hour

VERSION = 1
KINDS = ("morning", "evening", "extra")
EDITION_ID = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}")  # \d would take any digit
ARTICLE_ID = re.compile(r"[0-9a-f]{12}")
PHOTO_FILE = re.compile(r"[0-9a-f]{12}\.jpg")
MAX_SECONDARY = 6
MAX_ARTICLES = 600  # the most the app accepts
MAX_INT = 2 ** 53  # above it a Lua number (a double) no longer holds every integer

EDITION_FIELDS = {"v", "id", "made", "kind", "themes", "articles", "front", "pages"}
ARTICLE_FIELDS = {"id", "theme", "title", "summary", "paragraphs", "time", "new", "written",
                  "sources"}
PHOTO_FIELDS = {"file", "w", "h", "caption", "credit"}
# What counts for an article the meta says nothing about
UNTOLD = {"urls": (), "short": False, "waiting": (), "base": 0}


def key(urls, model, prompt_version):
    """The key of an article: the sha256, in hex, of its sources' addresses (sorted, each
    once), the model and the version of the instructions. The same story written by the same
    model under the same instructions has the same key; the article's id is its first 12
    digits."""
    data = json.dumps([sorted(set(urls)), model, prompt_version], ensure_ascii=True)
    return hashlib.sha256(data.encode("ascii")).hexdigest()


def dumps(obj):
    """The edition as the file the app reads: UTF-8 JSON, compact. ValueError for NaN or
    Infinity, UnicodeEncodeError for a lone surrogate: `validate` refuses both first."""
    text = json.dumps(obj, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
    return text.encode("utf-8")


# --- build ---------------------------------------------------------------------------------

def _text(value):
    """Plain text on one line: lone surrogates out, control characters as spaces, runs of
    white space as one. Anything that is not a string is empty."""
    if not isinstance(value, str):
        return ""
    out = []
    for c in value:
        category = unicodedata.category(c)
        if category == "Cc":
            out.append(" ")
        elif category != "Cs":
            out.append(c)
    return " ".join("".join(out).split())


def _title(value):
    """A title as `_text` cleans it, without an hour before it."""
    return without_hour(_text(value))


def _addresses(value):
    """The strings of a list; none if it is not a list."""
    return [url for url in value if isinstance(url, str)] if isinstance(value, list) else []


def _base(value, urls):
    """How many of the addresses an article is made from are its own: `value`, if it is a
    number from 1 to as many as they are; all of them for anything else."""
    return value if type(value) is int and 1 <= value <= len(urls) else len(urls)


def _told(meta):
    """{article id: {"urls": [url], "short": bool, "waiting": [url], "base": int}}: what can
    be read of a meta, of any shape (the module's docstring), as new lists. Never raises: what
    is not an article's entry, or not an address, is passed over; an entry that does not say
    it is short is not; for `base` see `_base`. `urls` has each address once. An address waits
    once, in the first article that has it waiting, and not at all if some article is made
    from it."""
    articles = meta.get("articles") if isinstance(meta, dict) else None
    if not isinstance(articles, dict):
        return {}
    told = {}
    for article_id, entry in articles.items():
        if not isinstance(entry, dict):
            entry = {"urls": entry}
        if isinstance(entry.get("urls"), list):
            urls = list(dict.fromkeys(_addresses(entry["urls"])))
            told[article_id] = {"urls": urls, "short": entry.get("short") is True,
                                "waiting": _addresses(entry.get("waiting")),
                                "base": _base(entry.get("base"), urls)}
    taken = {url for entry in told.values() for url in entry["urls"]}
    for entry in told.values():
        entry["waiting"] = [url for url in dict.fromkeys(entry["waiting"]) if url not in taken]
        taken.update(entry["waiting"])
    return told


def known(meta):
    """{address: id of the article that covers it, made from it or with it waiting}, from an
    edition's meta of any shape; empty for anything else."""
    return {url: article_id for article_id, entry in _told(meta).items()
            for url in entry["urls"] + entry["waiting"]}


def made_from(meta):
    """The addresses the articles are made from, without those that wait, from a meta of any
    shape."""
    return {url for entry in _told(meta).values() for url in entry["urls"]}


def enough(fresh, base, percent):
    """Whether `fresh` new sources are enough to write again what was made from `base`: at
    least `percent` in a hundred of `base`, the new ones not counted in it (at 35, three for
    an article made from seven). In integers, so that the threshold itself is always enough.
    Zero are never enough: `base` and `percent` are at least 1."""
    return 100 * fresh >= percent * base


def classify(urls, meta, percent):
    """(verdict, ids, unknown): what a story with these addresses is to the edition `meta` is
    about. `ids` are the articles it touches, those with an address of it in either list: the
    one it shares most with first, then in the edition's order. `unknown` are its addresses
    that no article has, each once.

    - "new": it touches none. An article to add.
    - "update": the new sources, those of the story and those waiting in the articles it
      touches, are `enough` for the ones these articles had of their own (the sum of their
      `base`). To be written, and `build` puts it in the place of all of them. An address an
      article inherited is neither new nor counted.
    - "waiting": they are not. Nothing to write; `unknown` is to be remembered with the
      first of `ids` (`remember`).
    - "same": nothing to write and nothing to remember.

    A story with nothing but what the articles are made from is always "same", however many
    addresses wait there: it has none of them to write from. An "update" that does not
    become an article is remembered like a "waiting": its sources are then not lost, and the
    next story that has one of them is an "update" again."""
    told, covered = _told(meta), known(meta)
    mine = dict.fromkeys(urls)  # each once, in order
    shared = {article_id: len(mine.keys() & {*entry["urls"], *entry["waiting"]})
              for article_id, entry in told.items()}
    ids = sorted((i for i in told if shared[i]), key=lambda i: -shared[i])
    unknown = [url for url in mine if url not in covered]
    if not ids:
        return ("new" if unknown else "same"), ids, unknown
    made = {url for i in ids for url in told[i]["urls"]}
    fresh = {*mine, *(url for i in ids for url in told[i]["waiting"])} - made
    base = sum(told[i]["base"] for i in ids)
    if not mine.keys() <= made and enough(len(fresh), base, percent):
        return "update", ids, unknown
    return ("waiting" if unknown else "same"), ids, unknown


def remember(meta, article_id, urls):
    """The meta with these addresses waiting in that article, after those that waited before;
    one that some article already has, in either list, stays where it is. `article_id` is one
    that `classify` gave for this meta, which is not changed."""
    told, covered = _told(meta), known(meta)
    told[article_id]["waiting"].extend(url for url in urls if url not in covered)
    return {"articles": _told({"articles": told})}


def _article(entry):
    """One article of the edition from one written story."""
    article = entry["article"]
    out = {
        "id": entry["key"][:12],
        "theme": entry["theme"],
        "title": _title(article.get("title")),
        "summary": _text(article.get("summary")),
        "paragraphs": [_text(p) for p in article.get("paragraphs") or ()],
        "time": int(entry["time"]),
        "new": True,
        "written": bool(entry["written"]),
    }
    photo = entry.get("photo")
    if photo:
        out["photo"] = {"file": photo["file"], "w": photo["w"], "h": photo["h"],
                        "caption": None, "credit": _text(photo.get("credit"))}
    out["sources"] = [{"outlet": _text(s.get("outlet")), "title": _title(s.get("title"))}
                      for s in entry["sources"]]
    return out


def _kept(article):
    """An article of the edition before as the new one has it: not new, and without an hour
    before its title or its sources' (a new article: the one given is not changed)."""
    return dict(article, new=False, title=_title(article["title"]),
                sources=[dict(source, title=_title(source["title"]))
                         for source in article["sources"]])


def _rank(entry):
    """How the front page orders stories: importance, then with a photo, then with more
    sources, then the most recent."""
    return (entry["importance"], not entry.get("photo"), -len(entry["sources"]),
            -entry["time"])


def _secondary(lead, candidates):
    """Up to MAX_SECONDARY stories after the lead, by rank, each time preferring the one
    whose theme the fewest of the stories already chosen have."""
    chosen = [lead]
    candidates = list(candidates)
    while candidates and len(chosen) <= MAX_SECONDARY:
        pick = min(candidates,  # min keeps the first of equals: the best ranked
                   key=lambda e: sum(c["theme"] == e["theme"] for c in chosen))
        candidates.remove(pick)
        chosen.append(pick)
    return chosen[1:]


def _settle(previous, told, themes, stories):
    """(kept, replaced): the articles of the edition before that stay, in its order, and for
    each one a story takes the place of, (the article, what the meta says of it, the ids of
    those stories in order).

    Those of a theme the paper no longer has go, and are in neither. Of the others, one is
    replaced by every story that has its id or one of its addresses, waiting or not. One the
    meta says nothing about can only be replaced by its id."""
    takers = {}  # address -> the ids of the stories that have it
    for entry in stories:
        for url in entry["urls"]:
            takers.setdefault(url, set()).add(entry["key"][:12])
    ids = list(dict.fromkeys(entry["key"][:12] for entry in stories))
    kept, replaced = [], []
    for article in previous["articles"] if previous else ():
        if article["theme"] not in themes:
            continue
        about = told.get(article["id"], UNTOLD)
        found = {article["id"]}.union(*(takers.get(url, ())
                                        for url in (*about["urls"], *about["waiting"])))
        heirs = [i for i in ids if i in found]
        if heirs:
            replaced.append((article, about, heirs))
        else:
            kept.append(_kept(article))
    return kept, replaced


def _inherit(about, replaced):
    """The meta's articles: `about` each article of the edition (the story written now, or
    what the meta before said), what it has of its own, then what it inherits. The addresses
    of a replaced article that nobody has, those that waited there after the others, go into
    the `urls` of the first of the stories in its place that is in the edition; to nobody if
    none is. So nothing waits in a story written now, whose `base` is what it has of its own;
    a kept article has the one it had."""
    articles = {}
    for article_id, entry in about.items():
        urls = list(dict.fromkeys(entry["urls"]))
        articles[article_id] = {"urls": urls, "short": bool(entry["short"]),
                                "waiting": list(entry.get("waiting", ())),
                                "base": entry.get("base", len(urls))}
    taken = {url for entry in articles.values() for url in entry["urls"] + entry["waiting"]}
    for _, old, heirs in replaced:
        heir = next((i for i in heirs if i in articles), None)
        for url in (*old["urls"], *old["waiting"]) if heir else ():
            if url not in taken:
                taken.add(url)
                articles[heir]["urls"].append(url)
    return articles


def _no_older(articles, replaced):
    """The articles written now, each as recent as the latest of those it takes the place of.
    A story can be told from older sources than its article was: were it older than that one,
    a limit could drop it, and the story would be in the edition no more."""
    least = {}
    for old, _, heirs in replaced:
        for heir in heirs:
            least[heir] = max(old["time"], least.get(heir, 0))
    return [dict(article, time=max(article["time"], least.get(article["id"], 0)))
            for article in articles]


def _most_recent(articles, per_theme):
    """The articles that fit, the most recent first: `per_theme` of each theme, then
    MAX_ARTICLES in all. At the same time, the order they are given in."""
    count, fit = {}, []
    for article in sorted(articles, key=lambda a: -a["time"]):
        count[article["theme"]] = count.get(article["theme"], 0) + 1
        if count[article["theme"]] <= per_theme:
            fit.append(article)
    return fit[:MAX_ARTICLES]


def _front(written, older, told, max_briefs):
    """The front page: the stories `written` now first, by `_rank`, then the articles in
    `older` (the kept ones, the most recent first) where those are not enough. The briefs are
    the first of each theme, in that order, that is not higher up."""
    ranked = sorted(written, key=_rank)
    leads = [e for e in ranked if not e["short"]]
    top = [leads[0]] + _secondary(leads[0], leads[1:]) if leads else []
    top = [e["key"][:12] for e in top]
    top += [a["id"] for a in older if not told.get(a["id"], UNTOLD)["short"]]
    top = top[:1 + MAX_SECONDARY]
    briefs = {}  # theme -> its brief
    for article_id, theme in ([(e["key"][:12], e["theme"]) for e in ranked]
                              + [(a["id"], a["theme"]) for a in older]):
        if article_id not in top:
            briefs.setdefault(theme, article_id)
    return {"lead": top[0] if top else None, "secondary": top[1:],
            "briefs": list(briefs.values())[:max_briefs]}


def build(edition_id, now, kind, themes, written, previous, previous_meta, config):
    """(edition, meta): the edition before with the stories written now added to it.

    `themes` are the paper's themes in order ([{"id", "name"}]); `written` the stories,
    [{"key", "theme", "importance", "article": {"title", "summary", "paragraphs"}, "written",
    "short", "photo": {"file", "w", "h", "credit"}|None, "urls", "time",
    "sources": [{"outlet", "title"}]}]; `previous` the edition before, as `validate` accepts
    it, or None for an edition from scratch; `previous_meta` its meta, of any shape (`_told`),
    with what this run found and did not write already in it (`remember`). Neither is changed.

    A story whose theme is not among `themes` is left out, and so is one whose id an earlier
    story already has. A story takes the place of every article of `previous` it has an address
    in common with, waiting ones included, or the id, even when a limit then drops the story
    itself; its `time` is then at least the latest of theirs (`_no_older`). The other articles
    stay as they are, with `new` False and no hour before a title (`_kept`). Of written and kept together, each theme
    keeps the `config["theme_articles"]` most recent, and the edition the MAX_ARTICLES most
    recent. In the meta a story has its own addresses first, then those it inherits from the
    articles it took the place of, and nothing waiting (`_inherit`); its `base` counts only
    the first.

    The front page is made of the stories written now that are still in the edition. Lead:
    among those that are not short, the first by `_rank`; secondary: the next ones,
    preferring themes the lead and each other do not have. Where they are not enough come the
    kept articles that are not short, the most recent first. Briefs: of what is left, short
    ones included, the first of each theme, the stories by `_rank` and then the kept articles,
    up to `config["max_briefs"]`.

    The text of the stories is cleaned as `_text` says, and their titles, with those of their
    sources, as `_title` does; the shape is not checked here: what comes out is for
    `validate`."""
    names = {theme["id"]: theme["name"] for theme in themes}
    stories = [e for e in written if e["theme"] in names]
    entries = {}  # article id -> the story written now
    for entry in stories:
        entries.setdefault(entry["key"][:12], entry)
    told = _told(previous_meta)
    kept, replaced = _settle(previous, told, names, stories)
    fresh = _no_older([_article(e) for e in entries.values()], replaced)
    recent = _most_recent(fresh + kept, config["theme_articles"])

    ordered, pages = [], []
    for theme in themes:
        mine = [article for article in recent if article["theme"] == theme["id"]]
        if mine:
            pages.append({"theme": theme["id"], "articles": [a["id"] for a in mine]})
            ordered.extend(mine)

    edition = {
        "v": VERSION, "id": edition_id, "made": int(now), "kind": kind,
        "themes": [{"id": page["theme"], "name": _text(names[page["theme"]])}
                   for page in pages],
        "articles": ordered,
        "front": _front([entries[a["id"]] for a in ordered if a["id"] in entries],
                        [a for a in recent if a["id"] not in entries],
                        told, config["max_briefs"]),
        "pages": pages,
    }
    about = {a["id"]: entries.get(a["id"]) or told.get(a["id"], UNTOLD) for a in ordered}
    return edition, {"articles": _inherit(about, replaced)}


# --- validate ------------------------------------------------------------------------------

class _Bad(Exception):
    """Where an edition is wrong, as a path ("articles[3].photo.file")."""


def _plain(value, where, empty=False):
    """A string with no control character and no lone surrogate; not empty unless `empty`."""
    if not isinstance(value, str) or (not value and not empty):
        raise _Bad(where)
    if any(unicodedata.category(c) in ("Cc", "Cs") for c in value):
        raise _Bad(where)


def _int(value, where, least=0):
    if isinstance(value, bool) or not isinstance(value, int) or not least <= value < MAX_INT:
        raise _Bad(where)


def _bool(value, where):
    if not isinstance(value, bool):
        raise _Bad(where)


def _id(value, pattern, where):
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise _Bad(where)


def _object(value, fields, where):
    """A dict with exactly these keys."""
    if not isinstance(value, dict) or set(value) != fields:
        raise _Bad(where)


def _list(value, where, empty=True):
    if not isinstance(value, list) or (not value and not empty):
        raise _Bad(where)


def _check_photo(photo, where):
    _object(photo, PHOTO_FIELDS, where)
    _id(photo["file"], PHOTO_FILE, where + ".file")
    _int(photo["w"], where + ".w", 1)
    _int(photo["h"], where + ".h", 1)
    if photo["caption"] is not None:
        _plain(photo["caption"], where + ".caption")
    _plain(photo["credit"], where + ".credit")


def _check_article(article, where, theme_ids):
    if not isinstance(article, dict):
        raise _Bad(where)
    fields = ARTICLE_FIELDS | ({"photo"} if "photo" in article else set())
    _object(article, fields, where)
    _id(article["id"], ARTICLE_ID, where + ".id")
    if not isinstance(article["theme"], str) or article["theme"] not in theme_ids:
        raise _Bad(where + ".theme")
    _plain(article["title"], where + ".title")
    _plain(article["summary"], where + ".summary")
    _list(article["paragraphs"], where + ".paragraphs", empty=False)
    for i, paragraph in enumerate(article["paragraphs"]):
        _plain(paragraph, "%s.paragraphs[%d]" % (where, i))
    _int(article["time"], where + ".time")
    _bool(article["new"], where + ".new")
    _bool(article["written"], where + ".written")
    if "photo" in article:
        _check_photo(article["photo"], where + ".photo")
    _list(article["sources"], where + ".sources", empty=False)
    for i, source in enumerate(article["sources"]):
        at = "%s.sources[%d]" % (where, i)
        _object(source, {"outlet", "title"}, at)
        _plain(source["outlet"], at + ".outlet")
        _plain(source["title"], at + ".title", empty=True)


def _ids(value, where, known):
    """A list of article ids, each one of `known`."""
    _list(value, where)
    for i, article_id in enumerate(value):
        if not isinstance(article_id, str) or article_id not in known:
            raise _Bad("%s[%d]" % (where, i))


def _check(obj):
    _object(obj, EDITION_FIELDS, "edition")
    if obj["v"] != VERSION or isinstance(obj["v"], bool) or not isinstance(obj["v"], int):
        raise _Bad("v")
    _id(obj["id"], EDITION_ID, "id")
    _int(obj["made"], "made")
    if not isinstance(obj["kind"], str) or obj["kind"] not in KINDS:
        raise _Bad("kind")

    _list(obj["themes"], "themes")
    theme_ids = []
    for i, theme in enumerate(obj["themes"]):
        where = "themes[%d]" % i
        _object(theme, {"id", "name"}, where)
        _id(theme["id"], THEME_ID, where + ".id")
        if theme["id"] in theme_ids:
            raise _Bad(where + ".id")
        _plain(theme["name"], where + ".name")
        theme_ids.append(theme["id"])

    _list(obj["articles"], "articles")
    if len(obj["articles"]) > MAX_ARTICLES:
        raise _Bad("articles")
    themes_of = {}
    for i, article in enumerate(obj["articles"]):
        where = "articles[%d]" % i
        _check_article(article, where, theme_ids)
        if article["id"] in themes_of:
            raise _Bad(where + ".id")
        themes_of[article["id"]] = article["theme"]

    _list(obj["pages"], "pages")
    if len(obj["pages"]) != len(theme_ids):
        raise _Bad("pages")
    placed = set()
    for i, page in enumerate(obj["pages"]):
        where = "pages[%d]" % i
        _object(page, {"theme", "articles"}, where)
        if page["theme"] != theme_ids[i]:  # one page per theme, in the themes' order
            raise _Bad(where + ".theme")
        _list(page["articles"], where + ".articles", empty=False)
        _ids(page["articles"], where + ".articles", themes_of)
        for j, article_id in enumerate(page["articles"]):
            if article_id in placed or themes_of[article_id] != page["theme"]:
                raise _Bad("%s.articles[%d]" % (where, j))
            placed.add(article_id)
    if len(placed) != len(themes_of):
        raise _Bad("pages")  # an article on no page

    front = obj["front"]
    _object(front, {"lead", "secondary", "briefs"}, "front")
    used = []
    if front["lead"] is not None:
        if not isinstance(front["lead"], str) or front["lead"] not in themes_of:
            raise _Bad("front.lead")
        used.append(front["lead"])
    for name in ("secondary", "briefs"):
        _ids(front[name], "front." + name, themes_of)
        used.extend(front[name])
    if len(front["secondary"]) > MAX_SECONDARY:
        raise _Bad("front.secondary")
    if front["lead"] is None and front["secondary"]:
        raise _Bad("front.secondary")
    if len(set(used)) != len(used):
        raise _Bad("front")  # an article twice on the front page


def validate(obj):
    """(obj, None) if `obj` is an edition as the module's docstring describes, with every id
    in `front` and `pages` among the articles; else (None, where it is wrong, as
    "articles[3].photo.file"). Types are strict (True is not an integer, 1.0 is not 1), the
    keys of every object are exactly the documented ones, and no JSON value makes it raise.
    `obj` is never changed."""
    try:
        _check(obj)
    except _Bad as e:
        return None, str(e)
    return obj, None
