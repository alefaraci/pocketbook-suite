"""The chain of one run, from the sources to the edition the reader downloads.

There is one edition, and it grows: a run starts from the latest, writes only the stories that
are new to it or have moved on enough, carries the rest over as it is, and saves the whole
under a new name. When nothing is new, nothing is saved and the edition stays the one there is.

make(config, store, prompts, sources_data, kind, now, get, claude_run, progress)
    -> {"edition": id, "changed": True, "left_out": int, "failures": [...], "warnings": [...]}
     | {"edition": id, "changed": False, "warnings": [...]}

Five phases, each the work of the module that knows how:

    collect   every source that is on is read                           feeds.collect
    choose    one Claude Code run groups the items into stories;        choose.run,
              those there is something to write about go on             edition.classify
    texts     the pages of the stories to write, six at a time          extract.article
    write     one Claude Code run a story, `writers` at a time          write.run
    layout    a photo for each story, then the edition before           images.prepare,
              with them in it                                           edition.build

A run ends after `collect` when the sources gave nothing that was not there at the last run,
and after `choose` when no story is to be written.

Nothing here touches the network, a parser or a picture: every download goes through the
`get` it is given (fetch.get's signature), a page goes to `extract` and a photo to `images`
as the bytes that came back, and Claude Code is the `claude_run` it is given (claude.run's).

Everything that comes in is untrusted (what the sites publish, what Claude Code answers,
what the cache holds), and the parts defend themselves; what this module adds:

- An edition is saved whole, once, at the end, or not at all. An exception out of `make`
  means no edition was saved; once one is saved, nothing is raised any more. The edition
  before stays as it is, but for the addresses that wait in its meta.
- The edition before is read back from the disk: what cannot be read of it is done without,
  down to starting from nothing, and never costs the run.
- Without Claude Code there is no edition (choose.ClaudeUnavailable), but the articles
  written before it went missing are kept, and the next attempt starts from them.
- A source, a page or a photo that fails costs that source, page or photo. A story that
  cannot be written, or that the edition's format refuses, is left out and counted; when that
  is all there was to write, the edition there is stays, and the run is not a failure.
- A source's own words stand in for an article nobody wrote, never for one that was written:
  that one stays, and the next run tries again.
- A story on every source there is is written from MAX_SOURCES of them, so that its
  writing run can end in time. A writing run that does not is that story's failure, like
  an article refused twice: the story comes out in a source's own words or is left out.
  Only when MAX_TIMEOUTS stories of one edition have timed out is it Claude Code missing.
- What goes wrong without costing the edition is not silent: `warnings` in the result names
  it, by a short code and the class of the exception, never its message.
- What the next run needs to know (the links a site has already given, the items of this
  one) is remembered when the run saved an edition or had nothing to put in one: after a
  failure, or when nothing could be written, the next attempt finds what this one found.
- A story that could not be written is tried again at the next run: its items do not count as
  seen. But not for ever, or it would cost a Claude Code run each time and keep its place
  among the few links a site gives: its items are given up after MAX_TRIES runs, or at once
  those whose pages were opened and have no text. When all of them are, only a source more
  brings it back; until then it is written from the others.
- The sources a story brings to an article that is not written again, because they are too few
  or because writing it failed, wait in the edition's meta (edition.py): they add up, and
  never become an article of their own.
- No thread outlives the call, whether it returns or raises.
"""
import concurrent.futures
import os
import threading
import time
from urllib.parse import urlsplit

from . import checks, choose, edition, extract, feeds, fetch, images, write

PROMPT_VERSION = 3  # raised when the instructions change: the articles kept no longer count
MAX_SOURCES = 8  # the sources one story is written from
MAX_TRIES = 3  # runs a story fails in before its items are given up
MAX_TIMEOUTS = 3  # stories whose writing times out before the edition stops for that
FETCHERS = 6  # pages downloaded at the same time
SPACING = 1  # seconds between two requests to the same site
PHOTO_BYTES = 10_000_000  # the largest photo downloaded
PROBE_ID = "0000-00-00-0000"  # the name of the edition a story is tried in, alone


class NoItems(Exception):
    """No source gave any item: there is nothing to make an edition of."""


class NoArticles(Exception):
    """There were stories to write, none became an article, and there is no edition before to
    keep: an empty edition is never saved."""


class _Stopped(Exception):
    """Raised in a worker that must not start anything more; it never leaves `_each`."""


def load_prompts(prompts_dir):
    """{"choose": str, "write": str, "pick": str, "translate": str}: the instructions for each
    kind of Claude Code run (the last two are clean.py's), from the files of those names.
    OSError if one cannot be read."""
    prompts = {}
    for name in ("choose", "write", "pick", "translate"):
        with open(os.path.join(prompts_dir, name + ".md"), encoding="utf-8") as f:
            prompts[name] = f.read()
    return prompts


# --- threads -------------------------------------------------------------------------------

def _each(work, entries, threads, report):
    """work(entry, stop) for every entry, up to `threads` at a time: the results, in the
    entries' order. `report(count)` is called in this thread each time one more is done.

    When a work raises, or `report` does, nothing more is started: `stop`, a threading.Event
    every work is given to look at before a long step, is set, the works already running are
    waited for, and the exception (of the works', the first) is raised here. No thread is
    left when this returns or raises."""
    if not entries:
        return []
    stop = threading.Event()
    results = [None] * len(entries)
    errors = []

    def one(number):
        if stop.is_set():
            return
        try:
            results[number] = work(entries[number], stop)
        except _Stopped:
            pass
        except BaseException as e:
            errors.append(e)
            # Set here, not by the thread that collects the results: this thread takes its
            # next entry at once, and must find the event set.
            stop.set()

    workers = min(threads, len(entries))
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        try:
            futures = [pool.submit(one, number) for number in range(len(entries))]
            for count, _ in enumerate(concurrent.futures.as_completed(futures), 1):
                if stop.is_set():
                    break
                report(count)
        finally:
            stop.set()  # leaving the pool then waits only for what is already running
    if errors:
        raise errors[0]
    return results


class _Spacing:
    """Keeps the requests to one site at least SPACING seconds apart, whichever threads
    make them. A site is the host name of an address, in any case."""

    def __init__(self, clock, sleep):
        self._clock = clock
        self._sleep = sleep
        self._lock = threading.Lock()
        self._sites = {}  # host -> [its lock, when its last request started]

    def wait(self, url):
        """Return when a request for `url` may start: at once for the first to its site,
        SPACING seconds after the one before for the others, one at a time."""
        try:
            host = urlsplit(url).hostname if isinstance(url, str) else None
        except ValueError:
            host = None
        with self._lock:
            site = self._sites.setdefault(host or "", [threading.Lock(), None])
        with site[0]:
            if site[1] is not None:
                left = site[1] + SPACING - self._clock()
                if left > 0:
                    self._sleep(min(left, SPACING))
            site[1] = self._clock()


def _warn(warnings, what, error):
    """Note in `warnings` something that went wrong and was contained: `what` and the class
    of the exception. Its message stays out: it can carry a path, an address or a page's
    text."""
    warnings.append("%s:%s" % (what, type(error).__name__))


def _quiet(progress, warnings):
    """`progress` as a call that never fails. What it does is the caller's business (it
    shows how far the work is); an exception from it is contained here, so that it cannot
    cost an edition, pass for a source's failure inside `feeds.collect`, or come after the
    edition is saved. The first one is noted in `warnings`, once."""
    noted = []

    def report(phase, done, total):
        try:
            progress(phase, done, total)
        except Exception as e:
            if not noted:
                noted.append(True)
                _warn(warnings, "progress", e)
    return report


def _fetch(get, url, config, **limits):
    """The answer to a download, or None: a FetchError, whatever its code, costs a page or a
    photo, never the edition."""
    try:
        response = get(url, config["user_agent"], **limits)
    except fetch.FetchError:
        return None
    return response if response.status == 200 else None


# --- collect -------------------------------------------------------------------------------

def _collect(sources, config, get, state, now, report):
    """feeds.collect, with `report` called after each source that is on."""
    total = sum(1 for source in sources if source["on"])
    asked = 0

    def counted(*args, **more):
        nonlocal asked
        try:
            return get(*args, **more)
        finally:
            asked += 1
            report("collect", asked, total)

    report("collect", 0, total)
    return feeds.collect(sources, config, counted, state, now)


def _known(urls):
    """The addresses of the items of the last run, whatever the state file held."""
    return {url for url in urls if isinstance(url, str)} if isinstance(urls, list) else set()


def _tries(kept):
    """{address: how many runs a story with it has failed in, from 1 to MAX_TRIES}, from what
    the state file holds, whatever it is; an address without a sound count has none."""
    return {url: count for url, count in kept.items()
            if type(count) is int and 1 <= count <= MAX_TRIES} if isinstance(kept, dict) else {}


# --- what there is to write ----------------------------------------------------------------

def _before(store, latest, lost, themes, warnings):
    """(the edition the run starts from, what it covers): the `latest`, or None, and its meta,
    empty without one. `lost` says that a later one cannot be read. What is missing is noted
    in `warnings`.

    Both are cut to the articles `edition.build` will keep, those of a theme the paper still
    has: another is in no edition from now on, and a story about it is new."""
    previous = store.load(latest)
    if lost or (previous is None and latest is not None):
        warnings.append("previous_unreadable")
    if previous is None:
        return None, {"articles": {}}
    names = {theme["id"] for theme in themes}
    previous = dict(previous, articles=[article for article in previous["articles"]
                                        if article["theme"] in names])
    meta = store.meta(latest)
    if meta is None:
        warnings.append("previous_meta_unreadable")
        return previous, {"articles": {}}
    kept = {article["id"] for article in previous["articles"]}
    return previous, {"articles": {article_id: entry
                                   for article_id, entry in meta["articles"].items()
                                   if article_id in kept}}


def _outline(chosen, items, tries):
    """A chosen story before its pages are read. `items` are all those the choice put in it:
    their addresses (`urls`) say what it is to the edition. `used` are the ones it is written
    from, and its time is the most recent of theirs. One given up (`tries`) is not used when
    there are others: it would keep out an older item of its source, which can have a text."""
    used = _used([item for item in items if tries.get(item["url"], 0) < MAX_TRIES] or items)
    return {"theme": chosen["theme"], "importance": chosen["importance"],
            "urls": [item["url"] for item in items], "used": used,
            "time": max(item["time"] for item in used)}


def _too_old(story, ids, previous, config):
    """Whether `edition.build` would drop the story at once: its theme is full of articles
    more recent than it. Those it would take the place of (`ids`) do not count, and it is as
    recent as the latest of them."""
    articles = previous["articles"] if previous else ()
    when = max([story["time"], *(a["time"] for a in articles if a["id"] in ids)])
    newer = sum(article["theme"] == story["theme"] and article["time"] > when
                and article["id"] not in ids for article in articles)
    return newer >= config["theme_articles"]


def _waiting(meta, story):
    """The meta with the addresses of the story that no article has waiting in the one it
    touches most; the same when it touches none or has none."""
    if not story["ids"] or not story["unknown"]:
        return meta
    return edition.remember(meta, story["ids"][0], story["unknown"])


def _to_write(stories, previous, meta, tries, config):
    """(the stories to write, the meta): of those chosen, the ones that are new to the
    edition or bring one of its articles enough sources, that are not too old to be in it,
    and that bring something not given up yet (`tries`). Each has the articles it touches
    (`ids`), its addresses that none of them has (`unknown`), and those that none is made
    from, though one may have them waiting (`brought`). What the others bring to an article
    waits in the meta at once, so that two stories about the same one add up."""
    sources = edition.made_from(meta)  # `_waiting` adds none
    out = []
    for story in stories:
        verdict, ids, unknown = edition.classify(story["urls"], meta, config["rewrite_percent"])
        brought = [url for url in story["urls"] if url not in sources]
        story = dict(story, ids=ids, unknown=unknown, brought=brought)
        if (verdict in ("new", "update") and not _too_old(story, ids, previous, config)
                and any(tries.get(url, 0) < MAX_TRIES for url in brought)):
            out.append(story)
        else:
            meta = _waiting(meta, story)
    return out, meta


# --- texts ---------------------------------------------------------------------------------

def _used(items):
    """The items a story is written from, of all those the choice put in it: one for each
    source, its most recent; the sources in the articles' language first (the language
    `write.fallback` wants of a source that stands in for the article), then the others; in
    each group the most recent first; MAX_SOURCES at most. Items of the same time stay in
    the story's order."""
    newest = {}  # source id -> its most recent item, in the order the sources come up
    for item in items:
        kept = newest.get(item["source"])
        if kept is None or item["time"] > kept["time"]:
            newest[item["source"]] = item
    ordered = sorted(newest.values(),
                     key=lambda item: (item["lang"] != write.FALLBACK_LANG, -item["time"]))
    return ordered[:MAX_SOURCES]


def _page(kept):
    """What the cache kept for a page, if it is what `_pages` puts there:
    {"paragraphs": [str], "photo": address or None}. None for anything else."""
    if not isinstance(kept, dict):
        return None
    paragraphs, photo = kept.get("paragraphs"), kept.get("photo")
    if not isinstance(paragraphs, list) or not all(isinstance(p, str) for p in paragraphs):
        return None
    if photo is not None and not isinstance(photo, str):
        return None
    return {"paragraphs": paragraphs, "photo": photo}


def _pages(items, config, store, get, spacing, report):
    """{address: page or None} for the items: from the cache, or downloaded (FETCHERS at a
    time, the same site never twice within SPACING seconds), read by `extract.article` and
    kept. None for a page that could not be downloaded, which is not kept."""
    def work(item, stop):
        url = item["url"]
        page = _page(store.page_get(url))
        if page is None:
            spacing.wait(url)
            if stop.is_set():
                raise _Stopped()
            response = _fetch(get, url, config)
            if response is None:
                return None
            found = extract.article(response.body, response.url)
            page = {"paragraphs": found["paragraphs"], "photo": found["photo"]}
            store.page_put(url, page)
        return page

    report("texts", 0, len(items))
    pages = _each(work, items, FETCHERS, lambda done: report("texts", done, len(items)))
    return {item["url"]: page for item, page in zip(items, pages)}


def _unsigned(summary, outlet, own=False):
    """A feed's summary without the sentence some feeds sign every entry with ("L'articolo
    ... proviene da Open.", "The post ... appeared first on ..."): its last sentence goes
    when it names the outlet, by the test `write` uses (`checks.mentions`, which lets an
    outlet that tells its own news be named). The summary is a source's text when its page
    gives none, and an article that repeats the outlet's name is refused."""
    sentences = write._sentences(summary)
    if not sentences:
        return summary
    named = checks.mentions(sentences[-1:], [{"outlet": outlet, "own": own}])
    if any(problem.startswith("outlet:") for problem in named):
        return " ".join(sentences[:-1])
    return summary


def _source(item, page, config):
    """An item as a source of its story (see write.py). Its text is the page's. When the
    page failed, gave none or gave less than `min_text` characters, it is the longer of
    that and the feed's summary: a page that shows a notice in place of its article (pay
    to read on, prove you are a person) has less to say than the summary.
    `paragraphs` and `text` always say the same."""
    paragraphs = page["paragraphs"] if page else []
    length = len("\n\n".join(paragraphs).strip())
    if length < config["min_text"]:
        summary = _unsigned(item["summary"], item["outlet"], item["own"])
        if len(summary) > length:
            paragraphs = [summary]
        elif not length:
            paragraphs = []
    return {"outlet": item["outlet"], "lang": item["lang"], "own": item["own"],
            "title": item["title"], "time": item["time"], "text": "\n\n".join(paragraphs),
            "paragraphs": paragraphs, "url": item["url"],
            "photo": page["photo"] if page else None}


def _story(outline, pages, config):
    """A story to write with what the writing and the layout need. The items it is written
    from give its sources and its photo, and their addresses make its key, so the article
    kept under it is the one written from these sources, whatever else the next choice groups
    with them. It is `short` when all the text of its sources together is under `min_text`:
    it can be read, never lead. It is `empty` when every page it is written from is there and
    nothing gave any text (a video, a gallery): no other run would find more in these."""
    sources = [_source(item, pages[item["url"]], config) for item in outline["used"]]
    written_from = [item["url"] for item in outline["used"]]
    return dict(outline, sources=sources,
                empty=(all(pages[item["url"]] for item in outline["used"])
                       and not any(source["text"].strip() for source in sources)),
                key=edition.key(written_from, config["claude"]["model"], PROMPT_VERSION),
                short=sum(len(source["text"]) for source in sources) < config["min_text"])


# --- write ---------------------------------------------------------------------------------

def _kept(obj, config):
    """The article the cache kept, if it still is one `write.validate` accepts."""
    try:
        return write.validate(obj, config)
    except write.BadArticle:
        return None


def _write(stories, config, store, prompt, claude_run, report):
    """[{"article", "written"} or None] for the stories, `writers` at a time. An article
    kept for a story's key is used as it is; one that Claude Code writes is kept at once,
    whatever becomes of the edition. A story that comes out in a source's own words
    (`written` False) is not kept here: that is what stands in for an article Claude Code
    got wrong twice, and when the story moves on it is written anew. None is a story that
    cannot be in the edition.

    A run that does not end in time costs its story (`write.run` makes no second attempt
    and falls back on a source), and is counted: at the MAX_TIMEOUTS-th of this edition,
    Claude Code is taken to be missing, and choose.ClaudeUnavailable("timeout") is raised
    from that run.

    When a run fails for good (choose.ClaudeUnavailable, or any exception), no other run is
    started, not even the second attempt of a story being written; the runs already going
    are waited for and what they wrote is kept; then the exception is raised."""
    lock = threading.Lock()
    timed_out = []  # one entry for each run that did not end in time

    def work(story, stop):
        article = _kept(store.article_get(story["key"]), config)
        if article is not None:
            return {"article": article, "written": True}

        def run(*args):
            if stop.is_set():
                raise _Stopped()
            out = claude_run(*args)
            if out.get("error") == write.TIMEOUT:
                with lock:
                    timed_out.append(story["key"])
                    if len(timed_out) >= MAX_TIMEOUTS:
                        raise choose.ClaudeUnavailable(write.TIMEOUT, out.get("detail"))
            return out

        out = write.run(config, prompt, store.run_folder, story["sources"], run)
        if out is None:
            return None
        if out["written"]:
            store.article_put(story["key"], out["article"])
        return {"article": out["article"], "written": out["written"]}

    report("write", 0, len(stories))
    return _each(work, stories, config["writers"],
                 lambda done: report("write", done, len(stories)))


def _worse(story, previous):
    """Whether the story is in a source's own words and would take the place of an article
    that was written: one of those it touches or, when no meta says what these are, the one
    with its id."""
    if story["written"] or previous is None:
        return False
    replaced = {*story["ids"], story["key"][:12]}
    return any(article["written"] and article["id"] in replaced
               for article in previous["articles"])


# --- layout --------------------------------------------------------------------------------

def _photo(story, config, get, spacing):
    """({"file", "w", "h", "credit"}, the JPEG) for a story, or (None, None). The photos its
    sources' pages name as theirs are tried from the source with the longest text to the one
    with the shortest: the first that looks like a photo by its address, can be downloaded
    and `images.prepare` accepts. The credit is that source's outlet."""
    tried = set()
    for source in sorted(story["sources"], key=lambda source: -len(source["text"])):
        url = source["photo"]
        if url in tried or not images.plausible(url):
            continue
        tried.add(url)
        spacing.wait(url)
        response = _fetch(get, url, config, max_bytes=PHOTO_BYTES)
        made = images.prepare(response.body, config["photo_width"]) if response else None
        if made:
            jpeg, width, height = made
            return {"file": story["key"][:12] + ".jpg", "w": width, "h": height,
                    "credit": source["outlet"]}, jpeg
    return None, None


def _alone(story, themes, config):
    """(the article of the edition this story makes by itself, whether `edition.validate`
    accepts that edition); (None, False) when the story's theme is not one of `themes`."""
    built, _ = edition.build(PROBE_ID, 0, "extra", themes, [story], None, None, config)
    if not built["articles"]:
        return None, False
    return built["articles"][0], edition.validate(built)[1] is None


def _fit(story, themes, config):
    """The story as an edition can carry it, or None. `edition.validate` refuses a whole
    edition for one paragraph left empty by the cleaning, one source or one photo's credit
    without a name, and the store does not save what it refuses: so each story is first
    built into an edition of its own, where what is refused costs that story only. A story
    that does not pass loses the paragraphs that came out empty, the sources that cannot be
    named and a photo that cannot be credited, and is tried once more."""
    cleaned, sound = _alone(story, themes, config)
    if sound or cleaned is None:
        return story if sound else None
    paragraphs = [paragraph for paragraph in cleaned["paragraphs"] if paragraph]
    sources = [source for source, shown in zip(story["sources"], cleaned["sources"])
               if shown["outlet"]]
    credited = cleaned.get("photo", {}).get("credit")
    fitted = dict(story, article=dict(story["article"], paragraphs=paragraphs),
                  sources=sources, photo=story["photo"] if credited else None)
    return fitted if _alone(fitted, themes, config)[1] else None


def _layout(written, themes, config, get, spacing, report):
    """(the stories as the edition can carry them, {file: JPEG} of their photos); a story it
    cannot carry is left out. One photo at a time: a single picture can take hundreds of
    megabytes to decode."""
    report("layout", 0, len(written))
    fitted, photos = [], {}
    for count, story in enumerate(written, 1):
        photo, jpeg = _photo(story, config, get, spacing)
        story = _fit(dict(story, photo=photo), themes, config)
        if story is not None:
            fitted.append(story)
            if story["photo"]:
                photos.setdefault(story["photo"]["file"], jpeg)
        report("layout", count, len(written))
    return fitted, photos


def _with_its_photos(previous, store):
    """The edition before, where an article whose photo is no longer in its folder has none:
    the new edition could not carry it."""
    if previous is None:
        return None
    named = [article["photo"]["file"] for article in previous["articles"] if "photo" in article]
    there = store.carried_photos(previous["id"], named)
    return dict(previous, articles=[
        {field: value for field, value in article.items()
         if field != "photo" or value["file"] in there} for article in previous["articles"]])


# --- what the next run needs to know ---------------------------------------------------------

def _housekeeping(warnings, what, call, *args):
    """A step after the run has its outcome. The edition is out and the reader can download
    it, or there was none to save: a failure here must not report the run as failed (the
    scheduler would make it again). It is noted in `warnings` as `what`."""
    try:
        call(*args)
    except Exception as e:
        _warn(warnings, what, e)


def _counted(tries, failed, done, collected):
    """The counts after a run: one more for what each story in `failed` brought, but all at
    once for the pages of an `empty` one, not for its items nobody opened (`_used` takes one
    for each source). The addresses of the stories in `done` have no count any more, nor those
    the sources did not give at this run, so that there are never more than these."""
    tries = dict(tries)
    for story in failed:
        opened = {item["url"] for item in story["used"]} if story["empty"] else ()
        for url in story["brought"]:
            tries[url] = MAX_TRIES if url in opened else min(tries.get(url, 0) + 1, MAX_TRIES)
    there = set(collected) - {url for story in done for url in story["urls"]}
    return {url: count for url, count in tries.items() if url in there}


def _sorted_out(failed, tries):
    """(the addresses the stories in `failed` brought that the next run must be given again,
    those that are given up)."""
    brought = {url for story in failed for url in story["brought"]}
    given_up = {url for url in brought if tries.get(url, 0) >= MAX_TRIES}
    return brought - given_up, given_up


def _save_seen(store, feeds_state, collected, failed, tries, warnings):
    """Remember what the sources gave at this run, for `feeds.collect` and for the next run to
    know whether there is anything new; but not what the next run must be given again."""
    again, _ = _sorted_out(failed, tries)

    def change(state):
        state["feeds"] = {source: {"seen": [url for url in kept["seen"] if url not in again]}
                          for source, kept in feeds_state.items()}
        state["last_urls"] = [url for url in collected if url not in again]
        state["tries"] = tries

    _housekeeping(warnings, "state_not_saved", store.state_update, change)


def _with_given_up(before, now, given_up, collected):
    """What a source has given, from what it had `before` a run that could write nothing and
    what `feeds.collect` says `now`: only what is given up is added. A site read for the first
    time gives a few links, and the rest of its page counts as seen, as it can be weeks old:
    so it does here, or the next run, for which the site is no longer new, would be given all
    of it as news."""
    if before:
        return (before + [url for url in now if url in given_up and url not in before]
                )[-feeds.MAX_SEEN:]
    return [url for url in now if url in given_up or url not in collected]


def _save_tries(store, feeds_state, collected, failed, tries, warnings):
    """For a run that could write nothing: remember the counts and, as seen, only what is
    given up. Everything else is as it was before the run, for the next one to find."""
    _, given_up = _sorted_out(failed, tries)

    def change(state):
        state["tries"] = tries
        if not given_up:
            return
        known = _known(state.get("last_urls")) | given_up
        state["last_urls"] = [url for url in collected if url in known]
        kept = state.get("feeds") if isinstance(state.get("feeds"), dict) else {}
        state["feeds"] = {**kept, **{
            source: {"seen": _with_given_up(feeds.seen_before(kept, source), now["seen"],
                                            given_up, collected)}
            for source, now in feeds_state.items() if not given_up.isdisjoint(now["seen"])}}

    _housekeeping(warnings, "state_not_saved", store.state_update, change)


def _save_waiting(store, latest, covered, meta, warnings):
    """For a run that saves no edition: write in the latest one's meta what waits in `meta`,
    if the run added anything to what it started from (`covered`). These may say nothing of
    the articles of a theme that was taken away: they are still in that edition, and so stay
    in its meta."""
    if meta is covered:
        return

    def save():
        whole = store.meta(latest) or meta
        store.save_meta(latest, {"articles": {**whole["articles"], **meta["articles"]}})

    _housekeeping(warnings, "meta_not_saved", save)


# --- the chain -----------------------------------------------------------------------------

def make(config, store, prompts, sources_data, kind, now, get, claude_run, progress,
         clock=time.monotonic, sleep=time.sleep):
    """Make the run of `now` (seconds since the epoch): the latest edition of `store` with
    what is new in it, saved as a new one; or nothing, when there is nothing to put in it.

    `prompts` is what `load_prompts` returns, `sources_data` the sources file (sources.py),
    `kind` morning, evening or extra; `get` has the signature of fetch.get and `claude_run`
    that of claude.run. `progress(phase, done, total)` is called from the calling thread
    only, with the phases collect, choose, texts, write and layout in this order, the last
    three counting the stories to write only; what it raises is contained. `clock` and `sleep`
    time the second between two requests to a site.

    Of the stories chosen, those to write are the ones with nothing in common with the
    articles of the edition before, and the ones that bring one of them enough new sources
    (`rewrite_percent`), whose place they take; not those too old to find room in their theme.
    The other articles of the edition before are carried over, text and photo, for as long as
    their theme is in the paper and they are among its `theme_articles` most recent. The last
    `keep_editions` editions are then kept.

    Returns {"edition": id, "changed": True, "left_out": how many of the stories to write are
    not in the edition, "failures": [{"source", "error"}] as feeds.collect gives them,
    "warnings": [...]}. When no edition is saved, whatever the kind: {"edition": the latest
    edition's id, "changed": False, "failures": [...], "warnings": [...]}, and that edition is
    still the latest. It is so when
    - every item collected was already among those of the last run: no Claude Code run is made;
    - no story chosen is to be written: the choice was the only one;
    - none of those written stayed in the edition, for its limits;
    - there were stories to write and none became an article (`warnings` has
      "nothing_written").
    After a choice, the sources that came for an article and did not have it written again
    wait in that edition's meta, as they do in the new one when an edition is saved. The items
    count as seen, except in the last case: the next run finds them all again.

    What a story that failed brought is tried again at the next run, and given up, which is
    counted as seen, when it has failed in MAX_TRIES runs. When every page opened was there
    and nothing gave any text, these are given up at once, and the next run opens the others.
    A story with nothing but addresses given up is not written even if the sources still offer
    it, until it comes with one that is not.

    A story Claude Code could not write comes out in a source's own words (write.run), and is
    an article like the others; but one that would so take the place of an article that was
    written has failed, like one that comes to nothing.

    `warnings` is empty, or says what went wrong without costing the run, each as a code and,
    where there was an exception, its class: "progress:KeyError" (`progress` raised; said
    once), "previous_unreadable" (the edition before, or a later one, cannot be read: the run
    started from the last that can, or from nothing), "previous_meta_unreadable" (its articles
    were carried over, but nothing says what they are made from, and one may come twice),
    "nothing_written" (none of the stories to write became an article),
    "meta_not_saved:OSError" (what waits is not remembered), "state_not_saved:OSError" (what
    the next run needs to know is not: it will not see that nothing is new),
    "prune_failed:OSError".

    Raises, and then no edition was saved and nothing is remembered but the pages and the
    articles in the cache:
    - NoItems: no source gave any item;
    - choose.BadSelection: no usable choice, twice ("no_themes": the paper has no theme);
    - choose.ClaudeUnavailable: Claude Code could not be used, at the choice or while
      writing (the articles written until then are kept for the next attempt); with the
      code "timeout", the choice did not end in time, or the writing of MAX_TIMEOUTS
      stories did not;
    - NoArticles: there were stories to write, none became an article, and there is no
      edition before that can be read;
    - anything else a part raises that is not a failed download: an OSError from the disk or
      from starting Claude Code, a bug. A FetchError on a page or a photo is never raised.
    """
    warnings = []
    report = _quiet(progress, warnings)
    spacing = _Spacing(clock, sleep)
    try:
        if kind not in edition.KINDS:
            raise ValueError("not a kind of edition")
        themes = sources_data["themes"]
        if not themes:
            raise choose.BadSelection("no_themes")  # the choice could only fail, twice

        state = store.state_get()
        items, failures, feeds_state = _collect(sources_data["sources"], config, get,
                                                state.get("feeds"), now, report)
        if not items:
            raise NoItems("no_items")
        collected = [item["url"] for item in items]
        latest = store.latest_id()
        unchanged = {"edition": latest, "changed": False, "failures": failures,
                     "warnings": warnings}
        lost = store.damaged_after(latest)  # then the last run's items are not in `latest`
        if (latest is not None and not lost
                and _known(state.get("last_urls")).issuperset(collected)):
            return unchanged

        previous, covered = _before(store, latest, lost, themes, warnings)
        tries = _tries(state.get("tries"))

        report("choose", 0, 1)
        chosen = choose.run(config, prompts["choose"], store.run_folder(), items, themes,
                            claude_run)
        report("choose", 1, 1)

        by_id = {item["id"]: item for item in items}
        outlines = [_outline(story, [by_id[item_id] for item_id in story["items"]], tries)
                    for story in chosen]
        to_write, meta = _to_write(outlines, previous, covered, tries, config)

        def no_edition(save, meta, failed, tries):
            """The end of a run that saves no edition: what came for an article waits in the
            meta, and `save` (_save_seen or _save_tries) remembers what the sources gave."""
            _save_waiting(store, latest, covered, meta, warnings)
            save(store, feeds_state, collected, failed, tries, warnings)
            return unchanged

        if not to_write:
            return no_edition(_save_seen, meta, [], _counted(tries, [], [], collected))

        pages = _pages([item for story in to_write for item in story["used"]], config, store,
                       get, spacing, report)
        stories = [_story(story, pages, config) for story in to_write]
        outcomes = _write(stories, config, store, prompts["write"], claude_run, report)
        written = [dict(story, article=outcome["article"], written=outcome["written"])
                   for story, outcome in zip(stories, outcomes) if outcome is not None]
        written = [story for story in written if not _worse(story, previous)]
        fitted, photos = _layout(written, themes, config, get, spacing, report)
        done = {story["key"] for story in fitted}
        failed = [story for story in stories if story["key"] not in done]
        for story in failed:
            meta = _waiting(meta, story)
        tries = _counted(tries, failed, fitted, collected)
        if not fitted:
            if previous is None:
                raise NoArticles("no_articles")
            warnings.append("nothing_written")
            return no_edition(_save_tries, meta, failed, tries)

        built, new_meta = edition.build(store.new_id(now), now, kind, themes, fitted,
                                        _with_its_photos(previous, store), meta, config)
        fresh = sum(article["new"] for article in built["articles"])
        if not fresh:  # only new stories: one that takes an article's place has room there
            return no_edition(_save_seen, meta, failed, tries)
        why = edition.validate(built)[1]
        if why:  # every story passed alone: this is a bug here, not something a site did
            raise RuntimeError("the edition built is not valid: " + why)
        store.save_edition(built, new_meta, photos, carry_from=latest)

        _save_seen(store, feeds_state, collected, failed, tries, warnings)
        _housekeeping(warnings, "prune_failed", store.prune, now, config["keep_editions"],
                      config["cache_days"])
        return {"edition": built["id"], "changed": True, "left_out": len(to_write) - fresh,
                "failures": failures, "warnings": warnings}
    finally:
        store.clear_runs()
