"""Everything the service keeps on disk, under one data folder:

    sources.json                   the sources and themes (sources.py)
    state.json                     what the pipeline and the scheduler remember
    editions/<id>/edition.json     an edition, as the app reads it (edition.py)
    editions/<id>/meta.json        its articles' addresses (edition.py)
    editions/<id>/<12 hex>.jpg     its photos
    cache/pages/<sha256>.json      pages fetched, by the hash of their address
    cache/articles/<key>.json      articles written, by their key (edition.key)
    run/<random>/                  the folders Claude Code works in
    saved/                         the articles saved from Safari (saved.py, which writes it)

The state is one JSON object. The pipeline's keys are `feeds` (the addresses each source has
given, feeds.collect), `last_urls` (those of the items of the last run) and `tries` (in how
many runs the story of an address could not be written: pipeline.py); the scheduler's are
`done_slots`, `attempt`, `last_failure` and `source_failures` (jobs.py). Each reads back its
own without trusting it.

Every write goes to a temporary name and is renamed into place, so a reader finds the old
file or the new one, whole; an edition is written in `editions/.tmp-<id>/` and the folder is
renamed, so it appears all at once or not at all.

An edition grows out of the one before, and its folder holds every photo it names: that of
an article kept is the same file as in the folder before, a hard link (a copy where links
cannot be made), so it outlives that folder. Two editions can so share a photo: a file in an
edition's folder is never written again, only created and deleted. Its meta alone is replaced,
by a new file, when a run that saves no edition has addresses to remember (`save_meta`).

What is read back is not trusted: a file cut short by a power loss, a JSON value of the wrong
shape, a folder left behind, a link someone put in the data folder. A read gives None (the
state: an empty dict) and never raises. Names come from fixed patterns, checked with
`fullmatch` before any path is built, or from a hash; a link is never followed.

Threads: the pipeline's three writers call `page_put`, `article_put` and `run_folder` at the
same time, the HTTP threads call `list`, `load`, `meta` and `photo_path`, and the pipeline
and the scheduler both change the state. The state is read and written under one lock
(`state_update` for a change made of both); a cache file or a run folder has a name of its
own; editions and their metas are written, and pruned, by one thread at a time, and read
without a lock.
"""
import hashlib
import json
import os
import re
import shutil
import stat
import tempfile
import threading
import time

from . import edition as editions

DAY = 86400
FOLDER_MODE = 0o750
FILE_MODE = 0o640  # of the files in an edition's folder
MAX_FILE = 64 * 1024 * 1024  # bytes of a file read back
MAX_TRIES = 7 * 24 * 60  # minutes `new_id` looks through for a free one
KEY = re.compile(r"[0-9a-f]{64}")
TMP = ".tmp-"  # what a folder or file being written is called until it is renamed
GONE = ".del-"  # what an edition folder is renamed to before it is deleted
ID_FORMAT = "%Y-%m-%d-%H%M"


def _refuse(name):
    raise ValueError("not JSON: " + name)


def _read_file(path):
    """The bytes of the regular file at `path`, or None: no file, a link (never followed),
    not a regular file, over MAX_FILE."""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(path, flags)  # O_NONBLOCK: a FIFO in the way must not hang the read
    except (OSError, ValueError):
        return None
    try:
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                return None
            data = f.read(MAX_FILE + 1)
    except OSError:
        return None
    return data if len(data) <= MAX_FILE else None


def _read_json(path):
    """The JSON value in the file at `path`, or None: what `_read_file` does not read, not
    UTF-8, not JSON (NaN and Infinity are not JSON either)."""
    data = _read_file(path)
    if data is None:
        return None
    try:
        return json.loads(data.decode("utf-8"), parse_constant=_refuse)
    except (ValueError, RecursionError):
        return None


def _json_bytes(obj):
    """JSON as ASCII: a lone surrogate in text from the web is kept as an escape, and comes
    back as it went in. ValueError for NaN or Infinity."""
    return json.dumps(obj, ensure_ascii=True, allow_nan=False).encode("ascii")


def _sync_folder(path):
    """Make a rename in `path` last through a power loss, where the system allows it."""
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        return
    try:
        os.fsync(fd)
    except OSError:
        pass
    finally:
        os.close(fd)


def _write_file(path, data):
    """A new file with `data`, flushed to the disk."""
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)
    fd = os.open(path, flags, FILE_MODE)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def _carry_file(source, path):
    """The file at `source` at `path` too, where nothing is: a hard link or, where one cannot
    be made, a copy. A link in the place of `source` is never followed."""
    try:
        os.link(source, path, follow_symlinks=False)
        return
    except (OSError, NotImplementedError):
        data = _read_file(source)
    if data is None:
        raise OSError("cannot carry " + os.path.basename(source))
    _write_file(path, data)


def _replace(path, data, sync=False, mode=None):
    """`data` into `path` through a temporary file beside it and a rename. Only the service
    can read it, unless `mode` says otherwise."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=TMP)
    try:
        with os.fdopen(fd, "wb") as f:
            if mode is not None:
                os.fchmod(f.fileno(), mode)
            f.write(data)
            if sync:
                f.flush()
                os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    if sync:
        _sync_folder(os.path.dirname(path))


def _unlock(func, path, exc):
    """rmtree's onexc: a folder a run left without permissions is opened up, and the step
    is tried once more."""
    if not isinstance(exc, PermissionError):
        raise exc
    os.chmod(os.path.dirname(path), stat.S_IRWXU)
    if stat.S_ISDIR(os.lstat(path).st_mode):
        os.chmod(path, stat.S_IRWXU)
        shutil.rmtree(path)  # without a handler: a second failure is the last
    else:
        func(path)


def _remove(path):
    """Take away a file, a link (never followed) or a folder with what is in it; what cannot
    be taken away is left, for the next time."""
    try:
        mode = os.lstat(path).st_mode
        if stat.S_ISDIR(mode):
            shutil.rmtree(path, onexc=_unlock)
        else:
            os.unlink(path)
    except OSError:
        pass


def _is_dir(path):
    """Whether `path` is a folder itself, not a link to one."""
    try:
        return stat.S_ISDIR(os.lstat(path).st_mode)
    except OSError:
        return False


def _named(value, pattern):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _meta_entry_ok(entry):
    """Whether `entry` is {"urls": [url], "short": bool, "waiting": [url], "base": int} or, as
    in older editions, the same without `base` or `waiting`, or [url]. What `base` is does not
    matter: edition.py does without one it cannot use, and the rest is not to be lost for it."""
    lists = [entry]
    if isinstance(entry, dict):
        if (set(entry) - {"waiting", "base"} != {"urls", "short"}
                or not isinstance(entry["short"], bool)):
            return False
        lists = [entry["urls"], entry.get("waiting", [])]
    return all(isinstance(urls, list) and all(isinstance(url, str) for url in urls)
               for urls in lists)


def _meta_ok(meta):
    """Whether `meta` is an edition's, of any shape edition.py describes."""
    if not isinstance(meta, dict) or set(meta) != {"articles"}:
        return False
    articles = meta["articles"]
    return isinstance(articles, dict) and all(
        _named(article_id, editions.ARTICLE_ID) and _meta_entry_ok(entry)
        for article_id, entry in articles.items())


class Store:
    def __init__(self, data_dir):
        self.data_dir = data_dir
        self.sources_path = os.path.join(data_dir, "sources.json")
        self._state_path = os.path.join(data_dir, "state.json")
        self._editions = os.path.join(data_dir, "editions")
        self._pages = os.path.join(data_dir, "cache", "pages")
        self._articles = os.path.join(data_dir, "cache", "articles")
        self._runs = os.path.join(data_dir, "run")
        for folder in (self._editions, self._pages, self._articles, self._runs):
            os.makedirs(folder, mode=FOLDER_MODE, exist_ok=True)
        self._state_lock = threading.RLock()
        self._editions_lock = threading.Lock()  # writing and pruning editions
        self._last_saved = ()  # the last edition saved and the one it was carried from
        self._summaries_lock = threading.Lock()
        self._summaries = {}  # edition id -> (what its file was, its summary or None)

    # --- editions ------------------------------------------------------------------------

    def new_id(self, now):
        """The name of a new edition: the local time of `now` as YYYY-MM-DD-HHMM or, if that
        name is taken (by anything), the first free minute after."""
        when = now
        for _ in range(MAX_TRIES):
            name = time.strftime(ID_FORMAT, time.localtime(when))
            if not os.path.lexists(os.path.join(self._editions, name)):
                return name
            when += 60
        raise RuntimeError("no free edition name")

    def save_edition(self, edition, meta, photos, carry_from=None):
        """Write an edition, its meta and the photos it names in `editions/.tmp-<id>/`, then
        rename the folder. A photo comes from `photos` ({file: bytes}; those the edition does
        not name are not written) or, if it is not there, from the folder of the edition
        `carry_from`, which stays as it is.

        ValueError, before anything is written, for an edition `edition.validate` refuses, a
        meta `_meta_ok` refuses, or a photo it names that is not bytes in `photos`, or is in
        neither place (`carried_photos`). FileExistsError if an edition of that name is
        there already."""
        _, why = editions.validate(edition)
        if why:
            raise ValueError("bad edition: " + why)
        if not _meta_ok(meta):
            raise ValueError("bad meta")
        files = {"edition.json": editions.dumps(edition), "meta.json": _json_bytes(meta)}
        carried = {}  # file -> its path in the folder of `carry_from`
        for article in edition["articles"]:
            if "photo" not in article:
                continue
            name = article["photo"]["file"]
            if name in photos:
                if not isinstance(photos[name], (bytes, bytearray)):
                    raise ValueError("missing photo: " + name)
                files[name] = bytes(photos[name])
            else:
                carried[name] = self.photo_path(carry_from, name)
                if carried[name] is None:
                    raise ValueError("missing photo: " + name)

        edition_id = edition["id"]
        final = os.path.join(self._editions, edition_id)
        tmp = os.path.join(self._editions, TMP + edition_id)
        with self._editions_lock:
            if os.path.lexists(final):
                raise FileExistsError("edition " + edition_id)
            _remove(tmp)  # left by a crash
            os.mkdir(tmp, FOLDER_MODE)
            try:
                for name, data in files.items():
                    _write_file(os.path.join(tmp, name), data)
                for name, source in carried.items():
                    _carry_file(source, os.path.join(tmp, name))
                _sync_folder(tmp)
                os.rename(tmp, final)
            except BaseException:
                _remove(tmp)
                raise
            self._last_saved = (edition_id, carry_from)
            _sync_folder(self._editions)

    def save_meta(self, edition_id, meta):
        """Put `meta` in the place of that edition's, whole or not at all; the rest of the
        edition stays as it is. ValueError, before anything is written, for a meta `_meta_ok`
        refuses; FileNotFoundError if there is no such edition."""
        if not _meta_ok(meta):
            raise ValueError("bad meta")
        data = _json_bytes(meta)
        with self._editions_lock:  # `prune` must not take the folder away meanwhile
            folder = self._folder(edition_id)
            if folder is None:
                raise FileNotFoundError("no such edition")
            _replace(os.path.join(folder, "meta.json"), data, sync=True, mode=FILE_MODE)

    def _folder(self, edition_id):
        """The folder of an edition, if the name is one and the folder is there."""
        if not _named(edition_id, editions.EDITION_ID):
            return None
        folder = os.path.join(self._editions, edition_id)
        return folder if _is_dir(folder) else None

    def load(self, edition_id):
        """The edition, or None: a name that is not an edition's, no such edition, or a file
        that is not one `edition.validate` accepts."""
        folder = self._folder(edition_id)
        if folder is None:
            return None
        obj, _ = editions.validate(_read_json(os.path.join(folder, "edition.json")))
        return obj

    def meta(self, edition_id):
        """The meta of the edition, of any shape edition.py describes, or None."""
        folder = self._folder(edition_id)
        if folder is None:
            return None
        meta = _read_json(os.path.join(folder, "meta.json"))
        return meta if _meta_ok(meta) else None

    def photo_path(self, edition_id, file):
        """The path of a photo of the edition, if both names are of the right shape and it
        is a regular file in that edition's folder (not a link); else None. A photo of an
        old edition can be pruned after its path is given: opening it may then fail."""
        if not _named(file, editions.PHOTO_FILE):
            return None
        folder = self._folder(edition_id)
        if folder is None:
            return None
        path = os.path.join(folder, file)
        try:
            return path if stat.S_ISREG(os.lstat(path).st_mode) else None
        except OSError:
            return None

    def carried_photos(self, edition_id, files):
        """Which of these photos `save_edition` can carry from that edition: the set of those
        that are regular files in its folder."""
        return {file for file in files if self.photo_path(edition_id, file) is not None}

    def _summary(self, edition_id):
        """{"id", "made", "kind", "articles"} of an edition, or None if it cannot be loaded.
        Kept in memory while the file stays the same: `list` is asked often, and loading
        means reading and checking every edition."""
        folder = self._folder(edition_id)
        if folder is None:
            return None
        try:
            info = os.lstat(os.path.join(folder, "edition.json"))
        except OSError:
            return None
        mark = (info.st_ino, info.st_mtime_ns, info.st_size)
        with self._summaries_lock:
            kept = self._summaries.get(edition_id)
        if kept and kept[0] == mark:
            return kept[1]
        obj = self.load(edition_id)
        summary = None if obj is None else {"id": obj["id"], "made": obj["made"],
                                            "kind": obj["kind"],
                                            "articles": len(obj["articles"])}
        with self._summaries_lock:
            self._summaries[edition_id] = (mark, summary)
        return summary

    def list(self):
        """[{"id", "made", "kind", "articles"}] of the editions that can be loaded, the
        most recently made first; `articles` is how many."""
        try:
            names = os.listdir(self._editions)
        except OSError:
            return []
        found = {}
        for name in names:
            if editions.EDITION_ID.fullmatch(name):
                summary = self._summary(name)
                if summary is not None:
                    found[name] = summary
        with self._summaries_lock:  # forget the editions that are gone
            for name in [n for n in self._summaries if n not in names]:
                del self._summaries[name]
        ordered = sorted(found.values(), key=lambda s: (s["made"], s["id"]), reverse=True)
        return [dict(summary) for summary in ordered]

    def latest_id(self):
        listed = self.list()
        return listed[0]["id"] if listed else None

    def damaged_after(self, edition_id):
        """Whether there is an edition with a later name than this one (with any, for None)
        that cannot be loaded, and that `latest_id` has so passed over."""
        try:
            names = os.listdir(self._editions)
        except OSError:
            return False
        return any(name > (edition_id or "") and self._folder(name) is not None
                   and self._summary(name) is None for name in names)

    # --- cache ---------------------------------------------------------------------------

    def _page_file(self, url):
        name = hashlib.sha256(url.encode("utf-8", "surrogatepass")).hexdigest()
        return os.path.join(self._pages, name + ".json")

    def _article_file(self, key):
        return os.path.join(self._articles, key + ".json")

    def page_get(self, url):
        """What `page_put` kept for this address, or None."""
        if not isinstance(url, str):
            return None
        kept = _read_json(self._page_file(url))
        if not isinstance(kept, dict) or kept.get("url") != url or "obj" not in kept:
            return None
        return kept["obj"]

    def page_put(self, url, obj):
        """Keep `obj` (any JSON value) for this address. ValueError for NaN or Infinity in
        it, TypeError for what is not JSON."""
        if not isinstance(url, str):
            raise ValueError("a page's address must be a string")
        _replace(self._page_file(url), _json_bytes({"url": url, "obj": obj}))

    def article_get(self, key):
        """What `article_put` kept for this key, or None; a key that is not 64 hex digits
        is None without a look at the disk."""
        if not _named(key, KEY):
            return None
        kept = _read_json(self._article_file(key))
        if not isinstance(kept, dict) or kept.get("key") != key or "obj" not in kept:
            return None
        return kept["obj"]

    def article_put(self, key, obj):
        """Keep `obj` for this key (edition.key). ValueError for a key that is not 64 hex
        digits or for NaN or Infinity in `obj`."""
        if not _named(key, KEY):
            raise ValueError("an article's key must be 64 hex digits")
        _replace(self._article_file(key), _json_bytes({"key": key, "obj": obj}))

    # --- pruning -------------------------------------------------------------------------

    def prune(self, now, keep_editions, cache_days):
        """Delete all the editions but `keep_editions`; the folders left by a save or a prune
        that did not finish; and the pages and articles kept more than `cache_days` days.

        The editions that stay are the last by name, however old. Names follow the local
        time, which goes back when daylight saving ends or the clock is set right: so the
        last edition this process saved, and the one it was carried from, come before any
        name and always stay. An edition that cannot be loaded counts as the others.

        An edition is renamed out of the way before it is deleted, so a reader finds it whole
        or not at all. Other names, and links, are left alone."""
        with self._editions_lock:
            try:
                names = os.listdir(self._editions)
            except OSError:
                names = []
            for name in names:
                if name.startswith((TMP, GONE)):
                    _remove(os.path.join(self._editions, name))
            found = sorted((name for name in names if self._folder(name)),
                           key=lambda name: (name in self._last_saved, name), reverse=True)
            for name in found[keep_editions:]:
                if name in self._last_saved:
                    continue
                gone = os.path.join(self._editions, GONE + name)
                try:
                    os.rename(os.path.join(self._editions, name), gone)
                except OSError:
                    continue
                _remove(gone)

        limit = now - cache_days * DAY
        for folder in (self._pages, self._articles):
            try:
                names = os.listdir(folder)
            except OSError:
                continue
            for name in names:
                path = os.path.join(folder, name)
                try:
                    old = os.lstat(path).st_mtime < limit
                except OSError:
                    continue
                if old:
                    _remove(path)

    # --- state ---------------------------------------------------------------------------

    def state_get(self):
        """The state: a dict, empty when there is none or the file is not a JSON object."""
        with self._state_lock:
            state = _read_json(self._state_path)
        return state if isinstance(state, dict) else {}

    def state_put(self, obj):
        """Write the whole state. TypeError if `obj` is not a dict."""
        if not isinstance(obj, dict):
            raise TypeError("the state must be a dict")
        data = _json_bytes(obj)
        with self._state_lock:
            _replace(self._state_path, data, sync=True)

    def state_update(self, fn):
        """Read the state, let `fn` change it, write it and return it, all under the state's
        lock, so that two threads changing different keys do not lose each other's writes.
        `fn(state)` either changes the dict it is given and returns None, or returns a new
        dict, which is then the state. TypeError, and nothing written, if it returns
        something else."""
        with self._state_lock:
            state = self.state_get()
            changed = fn(state)
            if changed is not None:
                state = changed
            self.state_put(state)
            return state

    # --- run folders ---------------------------------------------------------------------

    def run_folder(self):
        """A new, empty folder under run/, mode 0750, for one Claude Code run."""
        folder = tempfile.mkdtemp(dir=self._runs, prefix="run-")
        os.chmod(folder, FOLDER_MODE)
        return folder

    def clear_runs(self):
        """Delete everything under run/; a link is deleted, never followed."""
        try:
            names = os.listdir(self._runs)
        except OSError:
            return
        for name in names:
            _remove(os.path.join(self._runs, name))
