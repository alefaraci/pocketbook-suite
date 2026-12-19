"""The collection of the articles saved from Safari: the links sent, the one thread that makes
them articles, one at a time (clean.make), and the KEEP ready ones that came last.

    <data_dir>/saved/links.json              {"links": [link]}, in the order they came
    <data_dir>/saved/<id>/article.json       a ready link's article, as clean.py describes it
    <data_dir>/saved/<id>/<12 hex>.jpg       its pictures
    <data_dir>/saved/run/                    the folders Claude Code works in

A link is {"id", "url", "at", "state", "tries", "failed_at", "also"?}: `at` when it came, in
seconds, `state` waiting, ready or failed, `failed_at` when it failed, or 0, `also` the addresses
its page was found to have. The order is the list's: it does not depend on the clock.

A link that does not work is failed at once, whatever the reason. Two things are not its fault.
Claude Code that cannot be used (clean.Wait) puts the whole queue on hold for HOLD seconds; the
link then goes after those that waited less, so that none can stop the others. A stop of the
service in the middle: a try is written in links.json before it begins and taken back by a Wait
alone, so one that was interrupted is still there at the next start. The link is made again, but
after TRIES of them it is failed: it may be what brings the service down.

As in store.py, files appear whole or not at all, links are not followed and what is read back
is not trusted. `add`, `listing` and `image` are called by the HTTP threads: the lock is for the
links, in memory and in their file, and is never held while a link is worked. The log has ids
and codes, never an address, a title or a site.
"""
import collections
import hashlib
import ipaddress
import json
import logging
import os
import stat
import tempfile
import threading
import time
from urllib.parse import unquote, urlsplit

from . import clean, claude, feeds, fetch, store
from .edition import ARTICLE_ID, PHOTO_FILE

log = logging.getLogger(__name__)

KEEP = 15  # ready articles; and failed links, which are kept
KEEP_FAILED = 7 * 86400  # seconds at most
MAX_WAITING = 50
TRIES = 2
HOLD = 15 * 60  # seconds before any link is worked, when Claude Code or the disk cannot be used
TICK_SECONDS = 30  # how often the thread looks for a link to work
JOIN_SECONDS = 10  # how long `close` waits for a link being worked, which it does not interrupt
STATES = ("waiting", "ready", "failed")
# What sites and newsletters add to an address, beside what feeds.clean_url takes away
TAILS = ("homepageposition", "mc_cid", "mc_eid", "igshid", "igsh", "ref_src", "ref_url", "_ga",
         "_gl", "msclkid", "cmpid")


def _key(url):
    """What two cleaned addresses of the same page have in common."""
    parts = urlsplit(url)
    query = "&".join(pair for pair in parts.query.split("&")
                     if unquote(pair.partition("=")[0]).lower() not in TAILS)
    return (parts.netloc.removeprefix("www.") + parts.path.removesuffix("/")
            + ("?" + query if query else ""))


def _private(host):
    """Whether a host is private to the eye. A name is not looked up here: fetch.get does it,
    and refuses the rest."""
    try:
        ipaddress.ip_address(host)
    except ValueError:
        return "." not in host.strip(".")
    return not fetch.is_public(host)


def _whole(value):
    return type(value) is int and value >= 0


def _cleaned(url):
    return isinstance(url, str) and feeds.clean_url(url, None) == url


def _link_ok(link):
    return (isinstance(link, dict) and store._named(link.get("id"), ARTICLE_ID)
            and _cleaned(link.get("url")) and link.get("state") in STATES
            and all(_whole(link.get(field)) for field in ("at", "tries", "failed_at")))


class Saved:
    def __init__(self, config, prompts, make=clean.make, clock=time.time, threads=True):
        """`prompts` is what pipeline.load_prompts returns, `clock` gives seconds since the
        epoch. With threads=False nothing runs by itself: the caller calls `step`."""
        self.config = config
        self.prompts = prompts
        self._make = make
        self._clock = clock
        self._folder = os.path.join(config["data_dir"], "saved")
        self._file = os.path.join(self._folder, "links.json")
        self._runs = os.path.join(self._folder, "run")
        os.makedirs(self._folder, mode=store.FOLDER_MODE, exist_ok=True)
        self._lock = threading.Lock()
        self._hold = 0  # no link is worked before this time
        self._waits = collections.Counter()  # link's id -> how many times it was put off
        self._load()
        self._stop = threading.Event()
        self._wake = threading.Event()
        self._thread = None
        if threads:
            self._thread = threading.Thread(target=self._work, name="news-saved", daemon=True)
            self._thread.start()

    def close(self):
        """Stop the thread. A link being worked is not interrupted: it is waited for, at most
        JOIN_SECONDS. Can be called more than once."""
        self._stop.set()
        self._wake.set()
        if self._thread is not None:
            self._thread.join(JOIN_SECONDS)

    # --- for the HTTP threads --------------------------------------------------------------

    def add(self, url):
        """Queue a link, without a look at the network: "new"; "known" if it is one that waits
        or is ready; "bad" if it is not a public http(s) address of at most feeds.MAX_URL
        characters; "full", and it is not taken, if MAX_WAITING wait already. OSError, and it
        is not taken, if it cannot be written to the disk."""
        url = feeds.clean_url(url, None)
        if (url is None or _private(urlsplit(url).hostname)
                or any("\ud800" <= c <= "\udfff" for c in url)):  # nothing can send these
            return "bad"
        now = self._clock()
        name = hashlib.sha256(("%s %r" % (url, now)).encode("utf-8"))
        link = {"id": name.hexdigest()[:12], "url": url, "at": int(now), "state": "waiting",
                "tries": 0, "failed_at": 0}
        with self._lock:
            if self._has(url):
                return "known"
            if sum(other["state"] == "waiting" for other in self._links) >= MAX_WAITING:
                return "full"
            before = self._links
            self._links = [other for other in before if other["state"] != "failed"
                           or _key(other["url"]) != _key(url)] + [link]
            try:
                self._save()
            except OSError:
                self._links = before
                raise
        self._wake.set()
        return "new"

    def listing(self):
        """The collection as JSON: {"version": 1, "articles": [{"id", "saved": when its link
        came, and the article's fields}], the last that came first, "pending": how many links
        wait, the one being worked too, "failed": [{"id", "name": the site}]}. An article that
        cannot be read is left out. In UTF-8, a lone surrogate as "?": the app's JSON reader
        does not join the two escapes of a character past U+FFFF, such as an emoji."""
        with self._lock:
            self._prune()
            links = [dict(link) for link in reversed(self._links)]
        articles = []
        for link in links:
            article = self._article(link["id"]) if link["state"] == "ready" else None
            if article is not None:
                articles.append({**article, "id": link["id"], "saved": link["at"]})
        return json.dumps({
            "version": 1, "articles": articles,
            "pending": sum(link["state"] == "waiting" for link in links),
            "failed": [{"id": link["id"], "name": feeds._site(urlsplit(link["url"]).hostname)}
                       for link in links if link["state"] == "failed"]},
            ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8", "replace")

    def image(self, article_id, file):
        """The path of a picture of an article, or None. The article can go out of the
        collection after it is given: opening it may then fail."""
        if not store._named(article_id, ARTICLE_ID) or not store._named(file, PHOTO_FILE):
            return None
        folder = os.path.join(self._folder, article_id)
        path = os.path.join(folder, file)
        try:
            regular = store._is_dir(folder) and stat.S_ISREG(os.lstat(path).st_mode)
        except OSError:
            return None
        return path if regular else None

    # --- the links ---------------------------------------------------------------------------

    def _load(self):
        """The links as the last process left them, and nothing else in the folder. A ready one
        without its article waits again. Not written here: the next change does it."""
        kept = store._read_json(self._file)
        kept = kept.get("links") if isinstance(kept, dict) else None
        links = {}
        for link in filter(_link_ok, kept if isinstance(kept, list) else ()):
            also = link.get("also")
            if not isinstance(also, list) or not all(map(_cleaned, also)):
                link.pop("also", None)
            if link["state"] == "ready" and self._article(link["id"]) is None:
                link.update(state="waiting", tries=0)
            elif link["state"] == "waiting" and link["tries"] >= TRIES:
                link.update(state="failed", failed_at=int(self._clock()))
                log.warning("saved=%s outcome=failed:interrupted", link["id"])
            links.setdefault(link["id"], link)
        self._links = list(links.values())
        self._prune()
        ready = {link["id"] for link in self._links if link["state"] == "ready"}
        for name in os.listdir(self._folder):
            if name not in ready and name != "links.json":
                store._remove(os.path.join(self._folder, name))

    def _save(self):
        """Under the lock."""
        store._replace(self._file, store._json_bytes({"links": self._links}), sync=True)

    def _prune(self):
        """Under the lock. Forget the ready links but the last KEEP, and the failed ones but the
        last KEEP of KEEP_FAILED seconds."""
        now = self._clock()
        kept = [link for link in self._links if link["state"] == "ready"][-KEEP:]
        kept += [link for link in self._links
                 if link["state"] == "failed" and now < link["failed_at"] + KEEP_FAILED][-KEEP:]
        self._links = [link for link in self._links
                       if link["state"] == "waiting" or link in kept]

    def _has(self, url, but=None):
        """Under the lock. Whether a link that waits or is ready, other than `but`, is this
        cleaned address or had it as its page's."""
        key = _key(url)
        return any(key in map(_key, [link["url"]] + link.get("also", []))
                   for link in self._links if link is not but and link["state"] != "failed")

    def _article(self, name):
        """The article in the folder `name`, or None."""
        folder = os.path.join(self._folder, name)
        article = (store._read_json(os.path.join(folder, "article.json"))
                   if store._is_dir(folder) else None)
        good = isinstance(article, dict) and isinstance(article.get("blocks"), list)
        return article if good else None

    # --- the work ------------------------------------------------------------------------------

    def _work(self):
        while not self._stop.is_set():
            try:
                worked = self.step()
            except BaseException as e:  # a bug in `step`: the thread must never die
                log.error("saved links: %s", type(e).__name__)
                worked = False
            if not worked:
                self._wake.wait(TICK_SECONDS)
                self._wake.clear()  # what woke it is looked at now

    def step(self):
        """Work a link, whatever comes of it; False if there is none to work now."""
        link = self._due()
        if link is None:
            return False
        started = time.monotonic()
        also = []

        def known(address):
            if "/" not in _key(address) and "?" not in _key(address):
                return False  # some sites give their front page as the address of every article
            also.append(address)
            with self._lock:
                return self._has(address, but=link)

        try:
            os.makedirs(self._runs, mode=store.FOLDER_MODE, exist_ok=True)
            article, files = self._make(
                self.config, self.prompts, link["url"], fetch.get, claude.run,
                lambda: tempfile.mkdtemp(dir=self._runs), known)
            self._put(link["id"], article, files)
            outcome = "ok"
        except clean.Known:
            outcome = "known"
        except clean.Wait:
            outcome = "wait"
        except clean.Interrupted:
            outcome = "interrupted"
        except clean.Failed as e:
            outcome = "failed:" + e.code
        except BaseException as e:  # its text can carry an address: the class only
            log.error("saved=%s crashed: %s", link["id"], type(e).__name__)
            outcome = "failed:failed"
        if outcome.startswith("failed:") and self._stop.is_set():
            outcome = "interrupted"  # the stop can be what made it fail
        store._remove(self._runs)
        self._end(link, outcome, also)
        log.info("saved=%s outcome=%s seconds=%.1f", link["id"], outcome,
                 time.monotonic() - started)
        return True

    def _due(self):
        """The link to work now, its try counted, or None. If the try cannot be written nothing
        is worked: an article could not be either."""
        with self._lock:
            now = self._clock()
            if now < self._hold <= now + HOLD:  # further ahead, the clock went back since
                return None
            link = min((link for link in self._links if link["state"] == "waiting"),
                       key=lambda link: self._waits[link["id"]], default=None)
            if link is None:
                return None
            link["tries"] += 1
            try:
                self._save()
            except OSError as e:
                log.error("saved links not written: %s", type(e).__name__)
                link["tries"] -= 1
                self._hold = now + HOLD
                return None
            return link

    def _put(self, name, article, files):
        """The article's folder, all at once."""
        folder = os.path.join(self._folder, name)
        tmp = os.path.join(self._folder, store.TMP + name)
        os.mkdir(tmp, store.FOLDER_MODE)
        try:
            for file, data in files.items():
                store._write_file(os.path.join(tmp, file), data)
            store._write_file(os.path.join(tmp, "article.json"), store._json_bytes(article))
            store._sync_folder(tmp)
            os.rename(tmp, folder)
        except BaseException:
            store._remove(tmp)
            raise
        store._sync_folder(self._folder)

    def _end(self, link, outcome, also):
        """Note how a try ended. A link that cannot be written is right in memory, and is
        written with the next change."""
        with self._lock:
            now = int(self._clock())
            if outcome == "ok":
                link.update(state="ready", also=also)
            elif outcome == "known":
                self._links.remove(link)
            elif outcome in ("wait", "interrupted"):
                link["tries"] -= outcome == "wait"
                self._waits[link["id"]] += 1
                self._hold = now + HOLD
            else:
                link.update(state="failed", failed_at=now)
            before = self._links
            self._prune()
            try:
                self._save()
            except OSError as e:
                log.error("saved links not written: %s", type(e).__name__)
            gone = [old["id"] for old in before if old not in self._links]
        for name in gone:
            store._remove(os.path.join(self._folder, name))
