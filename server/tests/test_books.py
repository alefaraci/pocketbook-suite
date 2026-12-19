import json
import os
import tempfile
import unittest
from unittest import mock

from magic_lens.books import Books, clean_title

ID = "0123456789abcdef0123456789abcdef"
ID2 = "fedcba9876543210fedcba9876543210"
TITLE = "Delitto e castigo \U0001F4DA"
AUTHORS = "Fedor Dostoevskij"


def book(title=TITLE, id=ID):
    return {"id": id, "title": title, "authors": AUTHORS}


class BooksTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = os.path.realpath(self._tmp.name)
        self.books = Books(self.dir)

    def test_clean_title(self):
        self.assertEqual(clean_title(""), "Senza titolo")
        self.assertEqual(clean_title("a/b\\c"), "abc")
        self.assertEqual(clean_title("..hidden  "), "hidden")
        self.assertEqual(clean_title("a\x00b\nc"), "abc")
        self.assertEqual(len(clean_title("x" * 300)), 80)
        self.assertEqual(clean_title("../.."), "Senza titolo")

    def test_link_stays_inside_titoli(self):
        titoli = os.path.join(self.dir, "titoli")
        for i, title in enumerate(["../../etc/x", "a/b", "", "y" * 300, TITLE]):
            id = "%032x" % (i + 1)
            path = self.books.prepare(book(title, id))
            self.assertEqual(path, os.path.join(self.dir, "books", id))
            names = [n for n in os.listdir(titoli) if n.endswith(" - " + id)]
            self.assertEqual(len(names), 1)
            link = os.path.join(titoli, names[0])
            self.assertTrue(os.path.islink(link))
            self.assertEqual(os.readlink(link), "../books/" + id)
            self.assertEqual(os.path.realpath(os.path.dirname(link)), titoli)
            self.assertEqual(os.path.realpath(link), os.path.join(self.dir, "books", id))

    def test_long_multibyte_titles_fit_filename_limit(self):
        titoli = os.path.join(self.dir, "titoli")
        for i, title in enumerate(["\u6f22" * 80, "\U0001F4DA" * 80]):
            id = "%032x" % (i + 100)
            self.books.prepare(book(title, id))
            names = [n for n in os.listdir(titoli) if n.endswith(" - " + id)]
            self.assertEqual(len(names), 1)
            self.assertLessEqual(len(os.fsencode(names[0])), 255)
            names[0].encode("utf-8").decode("utf-8")
            self.assertTrue(os.path.islink(os.path.join(titoli, names[0])))

    def test_link_failure_does_not_abort_prepare(self):
        with mock.patch("os.symlink", side_effect=OSError(36, "File name too long")):
            with self.assertLogs("magic_lens.books", "WARNING") as logs:
                path = self.books.prepare(book())
        self.assertEqual(path, os.path.join(self.dir, "books", ID))
        self.assertTrue(os.path.exists(os.path.join(self.dir, "meta", ID + ".json")))
        self.assertNotIn("Delitto", "".join(logs.output))

    def test_changed_title_replaces_link(self):
        self.books.prepare(book("Vecchio"))
        self.books.prepare(book("Nuovo"))
        self.assertEqual(os.listdir(os.path.join(self.dir, "titoli")), ["Nuovo - " + ID])

    def test_meta_keeps_first_request_date(self):
        self.books.prepare(book())
        meta_path = os.path.join(self.dir, "meta", ID + ".json")
        with open(meta_path, encoding="utf-8") as f:
            first = json.load(f)
        self.assertEqual(first["title"], TITLE)
        self.assertEqual(first["authors"], AUTHORS)
        self.assertEqual(first["first_request"], first["last_request"])
        first["first_request"] = "2000-01-01T00:00:00+00:00"
        with open(meta_path, "w", encoding="utf-8") as f:
            json.dump(first, f)
        self.books.prepare(book())
        with open(meta_path, encoding="utf-8") as f:
            second = json.load(f)
        self.assertEqual(second["first_request"], "2000-01-01T00:00:00+00:00")
        self.assertNotEqual(second["last_request"], second["first_request"])

    def test_bad_id(self):
        for bad in ["ABC", ID + "\n", "../x", ID.upper(), ID + "0", ""]:
            with self.assertRaises(ValueError):
                self.books.prepare(book(id=bad))
            with self.assertRaises(ValueError):
                self.books.latest(bad)
            with self.assertRaises(ValueError):
                self.books.save_request(bad, "t", {}, None)
            with self.assertRaises(ValueError):
                self.books.save_result(bad, 1, {}, {}, "x")

    def test_save_request_numbers_and_files(self):
        folder = self.books.prepare(book())
        n, text, prev = self.books.save_request(ID, "FRAMED ONE", {"position": 0.1}, None)
        self.assertEqual((n, text, prev), (1, "requests/001-text.md", None))
        n, text, prev = self.books.save_request(
            ID, "FRAMED TWO", {"position": 0.2, "truncated": False, "covers": [0, 5], "language": "it"},
            {"summary": "x"})
        self.assertEqual((n, text, prev), (2, "requests/002-text.md", "previous.json"))
        with open(os.path.join(folder, "requests", "002-text.md"), encoding="utf-8") as f:
            self.assertEqual(f.read(), "FRAMED TWO")
        with open(os.path.join(folder, "requests", "002-request.json"), encoding="utf-8") as f:
            self.assertEqual(json.load(f)["language"], "it")
        with open(os.path.join(folder, "previous.json"), encoding="utf-8") as f:
            self.assertEqual(json.load(f), {"summary": "x"})

    def test_stale_result_removed(self):
        folder = self.books.prepare(book())
        stale = os.path.join(folder, "result.json")
        with open(stale, "w") as f:
            f.write("{}")
        self.books.save_request(ID, "t", {}, None)
        self.assertFalse(os.path.exists(stale))
        os.makedirs(os.path.join(stale, "x"))
        self.assertEqual(self.books.save_request(ID, "t", {}, None)[0], 2)  # left there, no error

    def test_latest(self):
        self.books.prepare(book())
        self.assertIsNone(self.books.latest(ID))
        self.books.save_request(ID, "t", {}, None)
        self.books.save_result(ID, 1, {"s": 1}, {"p": 2}, "claude")
        latest = self.books.latest(ID)
        self.assertEqual(latest["result"], {"s": 1})
        self.assertEqual(latest["position"], {"p": 2})
        self.assertEqual(latest["engine"], "claude")
        self.assertRegex(latest["made"], r"^\d{4}-\d\d-\d\dT.*(\+00:00|Z)$")
        self.assertTrue(os.path.exists(os.path.join(self.dir, "books", ID, "results", "001.json")))

    def test_latest_never_raises(self):
        folder = self.books.prepare(book())
        path = os.path.join(folder, "latest.json")

        def check(setup):
            setup()
            with self.assertLogs("magic_lens.books", "WARNING") as logs:
                self.assertIsNone(self.books.latest(ID))
            self.assertEqual(len(logs.output), 1)
            self.assertIn(ID, logs.output[0])
            self.assertNotIn("Delitto", logs.output[0])
            if os.path.isdir(path):
                os.rmdir(path)
            elif os.path.lexists(path):
                os.chmod(path, 0o600)
                os.unlink(path)

        def write(data):
            def setup():
                with open(path, "wb") as f:
                    f.write(data)
            return setup

        check(lambda: os.mkdir(path))
        check(write(b"[" * 100000 + b"]" * 100000))
        check(write(b"{not json"))
        check(write(b"[1, 2]"))
        check(write(b"\xff\xfe"))
        if os.geteuid() != 0:
            def unreadable():
                write(b"{}")()
                os.chmod(path, 0)
            check(unreadable)

    def test_latest_missing_is_quiet(self):
        self.books.prepare(book())
        with mock.patch("magic_lens.books.log") as log:
            self.assertIsNone(self.books.latest(ID))
        log.warning.assert_not_called()

    def _files(self, top):
        out = []
        for root, dirs, files in os.walk(top):
            for name in dirs + files:
                out.append(os.path.relpath(os.path.join(root, name), top))
        return sorted(out)

    def test_init_makes_run_and_wipes_leftovers(self):
        run = os.path.join(self.dir, "run")
        self.assertTrue(os.path.isdir(run))
        self.assertEqual(os.stat(run).st_mode & 0o027, 0)
        outside = os.path.join(self.dir, "outside")
        os.makedirs(outside)
        open(os.path.join(outside, "keep"), "w").close()
        os.makedirs(os.path.join(run, ID, "requests"))
        open(os.path.join(run, "stray"), "w").close()
        os.symlink(outside, os.path.join(run, "link"))
        Books(self.dir)
        self.assertEqual(os.listdir(run), [])
        self.assertTrue(os.path.exists(os.path.join(outside, "keep")))

    def test_run_folder_copies_only_history(self):
        folder = self.books.prepare(book())
        self.books.save_request(ID, "ONE", {"position": 1}, None)
        self.books.save_result(ID, 1, {"k": 1}, {"p": 1}, "claude")
        self.books.save_request(ID, "TWO", {"position": 2}, {"k": 1})
        outside = os.path.join(self.dir, "outside.md")
        with open(outside, "w") as f:
            f.write("SECRET")
        # Things that must never be copied
        os.symlink(outside, os.path.join(folder, "requests", "005-text.md"))
        os.symlink(outside, os.path.join(folder, "results", "006.json"))
        os.mkdir(os.path.join(folder, "requests", "007-text.md"))
        for name in ("CLAUDE.md", "result.json", "requests/CLAUDE.md", "requests/x-text.md",
                     "results/latest.json", "notes.md"):
            with open(os.path.join(folder, name), "w") as f:
                f.write("x")
        os.makedirs(os.path.join(folder, ".claude"))
        os.makedirs(os.path.join(folder, ".git"))

        run = self.books.run_folder(ID)
        self.assertEqual(run, os.path.join(self.dir, "run", ID))
        self.assertEqual(self._files(run), [
            "previous.json", "requests", "requests/001-text.md", "requests/002-text.md",
            "results", "results/001.json"])
        self.assertEqual(os.stat(run).st_mode & 0o027, 0)
        for root, dirs, files in os.walk(run):
            for name in dirs + files:
                self.assertFalse(os.path.islink(os.path.join(root, name)))
        with open(os.path.join(run, "requests", "002-text.md")) as f:
            self.assertEqual(f.read(), "TWO")
        # A copy, not a link: writing in the run folder leaves the book's folder alone
        with open(os.path.join(run, "requests", "001-text.md"), "w") as f:
            f.write("HACKED")
        with open(os.path.join(folder, "requests", "001-text.md")) as f:
            self.assertEqual(f.read(), "ONE")

    def test_run_folder_starts_fresh(self):
        self.books.prepare(book())
        run = self.books.run_folder(ID)
        open(os.path.join(run, "CLAUDE.md"), "w").close()
        os.makedirs(os.path.join(run, "result.json", "deep"))
        run = self.books.run_folder(ID)
        self.assertEqual(self._files(run), ["requests", "results"])

    def test_run_folder_symlink_is_unlinked_not_followed(self):
        self.books.prepare(book())
        target = os.path.join(self.dir, "target")
        os.makedirs(target)
        open(os.path.join(target, "keep"), "w").close()
        os.symlink(target, os.path.join(self.dir, "run", ID))
        run = self.books.run_folder(ID)
        self.assertFalse(os.path.islink(run))
        self.assertEqual(os.listdir(target), ["keep"])
        self.assertTrue(self.books.clear_run(ID))
        os.symlink(target, os.path.join(self.dir, "run", ID))
        self.assertTrue(self.books.clear_run(ID))
        self.assertFalse(os.path.lexists(os.path.join(self.dir, "run", ID)))
        self.assertEqual(os.listdir(target), ["keep"])

    def test_forget(self):
        b = self.books
        for book_id, title in ((ID, "Uno"), (ID2, "Due")):
            b.prepare({"id": book_id, "title": title, "authors": "A"})
            n = b.save_request(book_id, "text", {}, None)[0]
            b.save_result(book_id, n, {"recap": {}}, None, "claude")
        b.run_folder(ID)
        self.assertTrue(b.forget(ID))
        root = b.data_dir
        self.assertFalse(os.path.lexists(os.path.join(root, "books", ID)))
        self.assertFalse(os.path.lexists(os.path.join(root, "meta", ID + ".json")))
        self.assertFalse(os.path.lexists(os.path.join(root, "run", ID)))
        self.assertEqual(os.listdir(os.path.join(root, "titoli")), ["Due - " + ID2])
        self.assertIsNotNone(b.latest(ID2))
        self.assertIsNone(b.latest(ID))
        # nothing left of it: said, and no error; a name that is no book's is refused
        self.assertFalse(b.forget(ID))
        for bad in ("..", "../" + ID2, "", None, ID2 + "/x"):
            with self.assertRaises(ValueError):
                b.forget(bad)
        self.assertIsNotNone(b.latest(ID2))

    def test_forget_unlinks_a_link_never_follows_it(self):
        b = self.books
        outside = os.path.join(self.dir, "outside")
        os.makedirs(outside)
        with open(os.path.join(outside, "keep"), "w") as f:
            f.write("x")
        os.makedirs(os.path.join(b.data_dir, "books"), exist_ok=True)
        os.symlink(outside, os.path.join(b.data_dir, "books", ID))
        self.assertTrue(b.forget(ID))
        self.assertFalse(os.path.lexists(os.path.join(b.data_dir, "books", ID)))
        self.assertTrue(os.path.exists(os.path.join(outside, "keep")))

    def test_clear_run(self):
        self.books.prepare(book())
        self.assertTrue(self.books.clear_run(ID))  # nothing there is fine
        run = self.books.run_folder(ID)
        self.assertTrue(self.books.clear_run(ID))
        self.assertFalse(os.path.lexists(run))
        with mock.patch("shutil.rmtree", side_effect=OSError(13, "Permission denied")):
            os.makedirs(run)
            with self.assertLogs("magic_lens.books", "WARNING"):
                self.assertFalse(self.books.clear_run(ID))
            with self.assertRaises(OSError):
                self.books.run_folder(ID)
        with self.assertRaises(ValueError):
            self.books.run_folder("../x")
        with self.assertRaises(ValueError):
            self.books.clear_run("../x")

    def test_no_title_or_authors_inside_book_folder(self):
        folder = self.books.prepare(book())
        self.books.save_request(ID, "FRAMED", {"position": 0.5, "truncated": True}, {"k": 1})
        self.books.save_result(ID, 1, {"k": 2}, {"p": 1}, "claude")
        self.books.save_request(ID, "FRAMED", {"position": 0.6}, {"k": 2})
        seen = 0
        for root, dirs, files in os.walk(folder):
            for name in dirs + files:
                self.assertNotIn("Delitto", name)
            for name in files:
                seen += 1
                with open(os.path.join(root, name), "rb") as f:
                    data = f.read()
                self.assertNotIn(b"Delitto", data)
                self.assertNotIn(b"Dostoevskij", data)
        self.assertGreater(seen, 3)


if __name__ == "__main__":
    unittest.main()
