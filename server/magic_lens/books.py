"""One folder per book on disk, and a scratch copy of it for each `claude` run.

Layout under data_dir:
  books/<id>/   requests/, results/, previous.json, latest.json
  run/<id>/     a fresh copy of the book's history for one `claude` run, removed after it
  meta/<id>.json  title, authors, dates (the only place the title is kept)
  titoli/<clean title> - <id>  relative symlink to ../books/<id>, for people

The folder names are the book's id only, and nothing inside books/<id>/ may contain the
title or the authors: the `claude` engine runs in run/<id>/, a copy of the history in
books/<id>/, and Claude Code can read every file there and sends its path to Anthropic.
Claude Code never runs inside books/<id>/: what the model writes stays in the copy, and
only the validated result reaches the book's folder.
Timestamps are ISO 8601 in UTC.
"""
import glob
import json
import logging
import os
import re
import shutil
import stat
import tempfile
from datetime import datetime, timezone

log = logging.getLogger(__name__)

BOOK_ID = re.compile(r"^[0-9a-f]{32}$")
MAX_TITLE = 80
MAX_TITLE_BYTES = 200  # link name = title + " - " + 32 hex, must stay under 255 bytes
NO_TITLE = "Senza titolo"
RUN_MODE = 0o750
# What a run folder gets from the book's folder: the earlier texts, results and previous replay
RUN_COPY = (("requests", re.compile(r"^\d+-text\.md$")), ("results", re.compile(r"^\d+\.json$")),
            ("", re.compile(r"^previous\.json$")))


def clean_title(title):
    """A title safe to use as a file name: no separators, control characters or leading dots."""
    title = (title or "").replace("/", "").replace("\\", "")
    title = "".join(c for c in title if c >= " " and c != "\x7f" and not 0x80 <= ord(c) < 0xa0)
    title = title.lstrip(".")
    title = title[:MAX_TITLE]
    title = title.encode("utf-8")[:MAX_TITLE_BYTES].decode("utf-8", "ignore")  # never half a character
    title = title.rstrip().lstrip(".")
    return title or NO_TITLE


def _now():
    return datetime.now(timezone.utc).isoformat()


def _write_atomic(path, text):
    folder = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".tmp-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def _write_json(path, data):
    _write_atomic(path, json.dumps(data, ensure_ascii=False, indent=2))


def _remove(path):
    """Remove a file or a whole folder at path; a symlink is unlinked, never followed."""
    try:
        mode = os.lstat(path).st_mode
    except FileNotFoundError:
        return
    if stat.S_ISDIR(mode):
        shutil.rmtree(path)
    else:
        os.unlink(path)


def _copy_regular(src, dst):
    """Copy src to a new file dst if src is a regular file (never through a link)."""
    try:
        if not stat.S_ISREG(os.lstat(src).st_mode):
            return
        fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return  # gone, or turned into a link since: not copied
    with os.fdopen(fd, "rb") as fin:
        if not stat.S_ISREG(os.fstat(fin.fileno()).st_mode):
            return
        out = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o640)
        with os.fdopen(out, "wb") as fout:
            shutil.copyfileobj(fin, fout)


class Books:
    def __init__(self, data_dir):
        self.data_dir = data_dir
        self.run_dir = os.path.join(data_dir, "run")
        os.makedirs(self.run_dir, mode=RUN_MODE, exist_ok=True)
        for name in os.listdir(self.run_dir):  # leftovers of a run cut short
            try:
                _remove(os.path.join(self.run_dir, name))
            except OSError as e:
                log.warning("cannot remove a leftover run folder (%s)", type(e).__name__)

    def _check(self, book_id):
        if not isinstance(book_id, str) or not BOOK_ID.fullmatch(book_id):
            raise ValueError("invalid book id")
        return book_id

    def _folder(self, book_id):
        return os.path.join(self.data_dir, "books", self._check(book_id))

    def prepare(self, book):
        book_id = self._check(book.get("id"))
        folder = self._folder(book_id)
        os.makedirs(os.path.join(folder, "requests"), exist_ok=True)
        os.makedirs(os.path.join(folder, "results"), exist_ok=True)
        meta_dir = os.path.join(self.data_dir, "meta")
        titoli = os.path.join(self.data_dir, "titoli")
        os.makedirs(meta_dir, exist_ok=True)
        os.makedirs(titoli, exist_ok=True)

        now = _now()
        meta_path = os.path.join(meta_dir, book_id + ".json")
        first = now
        try:
            with open(meta_path, encoding="utf-8") as f:
                first = json.load(f).get("first_request") or now
        except (OSError, ValueError):
            pass
        _write_json(meta_path, {
            "title": book.get("title"), "authors": book.get("authors"),
            "first_request": first, "last_request": now,
        })

        try:
            for old in glob.glob(os.path.join(glob.escape(titoli), "* - " + book_id)):
                if os.path.islink(old):
                    os.unlink(old)
            os.symlink("../books/" + book_id,
                       os.path.join(titoli, "%s - %s" % (clean_title(book.get("title")), book_id)))
        except OSError as e:
            # The link is only a convenience for people: never fail the request for it.
            log.warning("titoli link failed for %s: %s", book_id, e.strerror or type(e).__name__)
        return folder

    def save_request(self, book_id, text_block, request, previous):
        folder = self._folder(book_id)
        requests = os.path.join(folder, "requests")
        os.makedirs(requests, exist_ok=True)
        n = 1
        for name in os.listdir(requests):
            m = re.match(r"^(\d+)-", name)
            if m:
                n = max(n, int(m.group(1)) + 1)
        text_name = "requests/%03d-text.md" % n
        _write_atomic(os.path.join(folder, text_name), text_block)
        _write_json(os.path.join(requests, "%03d-request.json" % n), request)
        previous_name = None
        if previous:
            previous_name = "previous.json"
            _write_json(os.path.join(folder, previous_name), previous)
        try:
            os.unlink(os.path.join(folder, "result.json"))  # left by older versions
        except OSError:
            pass
        return n, text_name, previous_name

    def save_result(self, book_id, n, result, position, engine):
        folder = self._folder(book_id)
        os.makedirs(os.path.join(folder, "results"), exist_ok=True)
        _write_json(os.path.join(folder, "results", "%03d.json" % n), result)
        _write_json(os.path.join(folder, "latest.json"), {
            "result": result, "position": position, "made": _now(), "engine": engine})

    def run_folder(self, book_id):
        """A fresh run/<id>/ for one `claude` run: any previous one removed, then requests/,
        results/ and plain copies of the book's earlier texts, results and previous replay
        (regular files only, never through a link). Raises OSError if it cannot be made."""
        book = self._folder(book_id)
        run = os.path.join(self.run_dir, book_id)
        _remove(run)
        os.mkdir(run, RUN_MODE)
        for sub in ("requests", "results"):
            os.mkdir(os.path.join(run, sub), RUN_MODE)
        for sub, pattern in RUN_COPY:
            src_dir = os.path.join(book, sub) if sub else book
            try:
                if not stat.S_ISDIR(os.lstat(src_dir).st_mode):
                    continue
                names = os.listdir(src_dir)
            except FileNotFoundError:
                continue
            for name in names:
                if pattern.fullmatch(name):
                    _copy_regular(os.path.join(src_dir, name), os.path.join(run, sub, name))
        return run

    def clear_run(self, book_id):
        """Remove run/<id>/; True when it is gone (or was never there)."""
        try:
            _remove(os.path.join(self.run_dir, self._check(book_id)))
        except OSError as e:
            log.warning("cannot remove the run folder of book %s (%s)", book_id, type(e).__name__)
            return False
        return True

    def forget(self, book_id):
        """Everything kept about a book goes: its folder (texts, results, latest.json), its
        line in meta/, its link in titoli/, a run folder left over. True if the book had a
        folder. Raises OSError if the folder cannot be removed (the rest is then left)."""
        book_id = self._check(book_id)
        folder = self._folder(book_id)
        had = os.path.lexists(folder)
        _remove(folder)
        try:
            _remove(os.path.join(self.data_dir, "meta", book_id + ".json"))
        except OSError as e:
            log.warning("cannot remove the meta file of book %s (%s)", book_id, type(e).__name__)
        titoli = os.path.join(self.data_dir, "titoli")
        for old in glob.glob(os.path.join(glob.escape(titoli), "* - " + book_id)):
            try:
                if os.path.islink(old):
                    os.unlink(old)
            except OSError as e:
                log.warning("cannot remove the titoli link of book %s (%s)", book_id, type(e).__name__)
        self.clear_run(book_id)
        return had

    def latest(self, book_id):
        """The saved latest.json, or None: never raises for what is (or is not) on disk."""
        path = os.path.join(self._folder(book_id), "latest.json")
        try:
            with open(path, encoding="utf-8") as f:
                latest = json.load(f)
        except FileNotFoundError:
            return None
        except (OSError, ValueError, RecursionError) as e:
            log.warning("latest.json of book %s cannot be read (%s)", book_id, type(e).__name__)
            return None
        if not isinstance(latest, dict):
            log.warning("latest.json of book %s is not an object", book_id)
            return None
        return latest
