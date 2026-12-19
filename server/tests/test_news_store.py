import json
import os
import shutil
import stat
import tempfile
import threading
import time
import unittest
from unittest import mock

from news import edition, store

DAY = 86400
NOW = 1797312600  # 2026-12-15 06:30 in Amsterdam
THEMES = [{"id": "politica", "name": "Politica"}, {"id": "estero", "name": "Estero"}]
PARAGRAPH = ("Un paragrafo di prova abbastanza lungo da sembrare quello di un articolo vero, "
             "con un fatto e una data.")


def written(name, theme, photo=True):
    urls = ["https://example.org/" + name]
    key = edition.key(urls, "haiku", 1)
    return {"key": key, "theme": theme, "importance": 1,
            "article": {"title": "Titolo " + name, "summary": "Sommario «" + name + "» & <b>.",
                        "paragraphs": [PARAGRAPH]},
            "written": True, "short": False,
            "photo": {"file": key[:12] + ".jpg", "w": 1200, "h": 675, "credit": "Il Post"}
            if photo else None,
            "urls": urls, "time": NOW - 600, "sources": [{"outlet": "Il Post", "title": name}]}


def make_edition(edition_id, made=NOW, kind="morning"):
    """An edition with two articles, one with a photo; and its meta and photos."""
    built, meta = edition.build(edition_id, made, kind, THEMES,
                                [written("a" + edition_id, "politica"),
                                 written("b" + edition_id, "estero", photo=False)],
                                None, None, {"theme_articles": 15, "max_briefs": 12})
    photos = {a["photo"]["file"]: b"\xff\xd8jpeg " + a["id"].encode()
              for a in built["articles"] if "photo" in a}
    return built, meta, photos


class Zone:
    """The process's local time zone set to `name` for a while, as on the server."""

    def __init__(self, name):
        self.name = name

    def __enter__(self):
        self.old = os.environ.get("TZ")
        os.environ["TZ"] = self.name
        time.tzset()

    def __exit__(self, *exc):
        if self.old is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = self.old
        time.tzset()


class StoreCase(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.data = os.path.join(self.dir, "data")
        self.store = store.Store(self.data)

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def save(self, edition_id, made=NOW, kind="morning"):
        built, meta, photos = make_edition(edition_id, made, kind)
        self.store.save_edition(built, meta, photos)
        return built, meta, photos

    def editions(self, *parts):
        return os.path.join(self.data, "editions", *parts)

    def content(self, *parts):
        with open(self.editions(*parts), "rb") as f:
            return f.read()


class EditionsTest(StoreCase):
    def test_sources_path_is_in_the_data_folder(self):
        self.assertEqual(self.store.sources_path, os.path.join(self.data, "sources.json"))

    def test_saved_edition_comes_back(self):
        built, meta, photos = self.save("2026-12-15-0630")
        self.assertEqual(self.store.load("2026-12-15-0630"), built)
        self.assertEqual(self.store.meta("2026-12-15-0630"), meta)
        self.assertEqual(self.store.latest_id(), "2026-12-15-0630")
        self.assertEqual(self.store.list(), [{"id": "2026-12-15-0630", "made": NOW,
                                              "kind": "morning", "articles": 2}])
        (name, data), = photos.items()
        path = self.store.photo_path("2026-12-15-0630", name)
        with open(path, "rb") as f:
            self.assertEqual(f.read(), data)
        self.assertEqual(os.path.dirname(path), self.editions("2026-12-15-0630"))

    def test_edition_file_is_utf8_json_a_strict_parser_reads(self):
        built, _, _ = self.save("2026-12-15-0630")
        with open(self.editions("2026-12-15-0630", "edition.json"), "rb") as f:
            raw = f.read()
        self.assertIn("«".encode("utf-8"), raw)
        self.assertEqual(json.loads(raw.decode("utf-8"), parse_constant=self.fail), built)

    def test_list_is_newest_first(self):
        self.save("2026-12-14-1730", made=NOW - 13 * 3600, kind="evening")
        self.save("2026-12-15-0630")
        self.save("2026-12-15-0645", made=NOW + 900, kind="extra")
        self.assertEqual([e["id"] for e in self.store.list()],
                         ["2026-12-15-0645", "2026-12-15-0630", "2026-12-14-1730"])
        self.assertEqual(self.store.latest_id(), "2026-12-15-0645")

    def test_list_orders_by_when_made_not_by_name(self):
        # the hour that repeats when daylight saving ends: the later edition has the
        # smaller name
        self.save("2026-10-25-0245", made=1792889100)  # 00:45 UTC, 02:45 summer time
        self.save("2026-10-25-0231", made=1792891860)  # 01:31 UTC, 02:31 winter time
        self.assertEqual(self.store.latest_id(), "2026-10-25-0231")

    def test_nothing_saved(self):
        self.assertEqual(self.store.list(), [])
        self.assertIsNone(self.store.latest_id())
        self.assertIsNone(self.store.load("2026-12-15-0630"))
        self.assertIsNone(self.store.meta("2026-12-15-0630"))

    def test_left_over_and_broken_folders_are_not_listed(self):
        self.save("2026-12-15-0630")
        os.makedirs(self.editions(".tmp-2026-12-15-0700"))
        with open(self.editions(".tmp-2026-12-15-0700", "edition.json"), "w") as f:
            f.write("{}")
        os.makedirs(self.editions("2026-12-15-0800"))  # no edition.json
        os.makedirs(self.editions("2026-12-15-0900"))
        with open(self.editions("2026-12-15-0900", "edition.json"), "w") as f:
            f.write('{"v": 1, "id": "2026-12-15-0900", "made"')  # cut short
        os.makedirs(self.editions("2026-12-15-1000"))
        with open(self.editions("2026-12-15-1000", "edition.json"), "w") as f:
            f.write("[1, 2]")
        os.makedirs(self.editions("2026-12-15-1100"))
        with open(self.editions("2026-12-15-1100", "edition.json"), "wb") as f:
            f.write(b'{"v": "\xff"}')
        self.assertEqual([e["id"] for e in self.store.list()], ["2026-12-15-0630"])
        self.assertEqual(self.store.latest_id(), "2026-12-15-0630")
        for name in ("2026-12-15-0800", "2026-12-15-0900", "2026-12-15-1000", "2026-12-15-1100"):
            self.assertIsNone(self.store.load(name))
            self.assertIsNone(self.store.meta(name))

    def test_edition_that_is_json_but_not_an_edition_is_none(self):
        built, _, _ = self.save("2026-12-15-0630")
        path = self.editions("2026-12-15-0630", "edition.json")
        built["front"]["lead"] = "ffffffffffff"
        with open(path, "w") as f:
            json.dump(built, f)
        self.assertIsNone(self.store.load("2026-12-15-0630"))
        self.assertEqual(self.store.list(), [])

    def test_broken_meta_is_none(self):
        self.save("2026-12-15-0630")
        path = self.editions("2026-12-15-0630", "meta.json")
        for text in ('{"articles": [', "[]", '{"articles": {"x": "https://a"}}',
                     '{"articles": {"x": [1]}}', '{"articles": []}'):
            with open(path, "w") as f:
                f.write(text)
            self.assertIsNone(self.store.meta("2026-12-15-0630"), text)

    def test_meta_of_each_shape_is_read_back_and_nothing_else(self):
        self.save("2026-12-15-0630")
        path = self.editions("2026-12-15-0630", "meta.json")

        def read(entry):
            with open(path, "w") as f:
                json.dump({"articles": {"0123456789ab": entry}}, f)
            return self.store.meta("2026-12-15-0630")

        for entry in (["https://a.example/1"], {"urls": ["https://a.example/1"], "short": True},
                      {"urls": ["https://a.example/1"], "short": True,
                       "waiting": ["https://n.example/1"]},
                      {"urls": ["https://a.example/1"], "short": True, "waiting": [], "base": 1},
                      # edition.py passes over a number it cannot use: not a meta lost
                      {"urls": [], "short": True, "waiting": [], "base": "x"}):
            self.assertEqual(read(entry), {"articles": {"0123456789ab": entry}})
        for entry in (None, [1], {}, {"urls": []}, {"urls": "x", "short": True},
                      {"urls": [1], "short": True}, {"urls": [], "short": 1},
                      {"urls": [], "short": True, "more": 1}, {"urls": [], "waiting": []},
                      {"urls": [], "base": 0},
                      {"urls": [], "short": True, "waiting": None},
                      {"urls": [], "short": True, "waiting": [1]},
                      {"urls": [], "short": True, "waiting": "https://n.example/1"}):
            self.assertIsNone(read(entry), entry)

    def test_names_outside_the_patterns_are_none_without_touching_the_disk(self):
        built, _, photos = self.save("2026-12-15-0630")
        name = next(iter(photos))
        with mock.patch("os.open", side_effect=AssertionError("disk")), \
                mock.patch("os.lstat", side_effect=AssertionError("disk")), \
                mock.patch("os.stat", side_effect=AssertionError("disk")):
            for bad in ("../x", "..", "", "2026-12-15-0630/..", "2026-12-15-06300",
                        " 2026-12-15-0630", "2026-12-15-0630\n", None, 3, ["x"]):
                self.assertIsNone(self.store.load(bad))
                self.assertIsNone(self.store.meta(bad))
                self.assertIsNone(self.store.photo_path(bad, name))
            for bad in ("../../etc/passwd", "edition.json", "meta.json",
                        name.upper(), name + "\n", name[:-4] + ".png", "/" + name, None):
                self.assertIsNone(self.store.photo_path("2026-12-15-0630", bad))

    def test_photo_path_only_gives_a_regular_file_of_that_edition(self):
        _, _, photos = self.save("2026-12-15-0630")
        name = next(iter(photos))
        self.assertIsNone(self.store.photo_path("2026-12-15-0630", "0123456789ab.jpg"))
        self.assertIsNone(self.store.photo_path("2026-12-15-0700", name))
        outside = os.path.join(self.dir, "secret")
        with open(outside, "w") as f:
            f.write("secret")
        os.symlink(outside, self.editions("2026-12-15-0630", "0123456789ab.jpg"))
        self.assertIsNone(self.store.photo_path("2026-12-15-0630", "0123456789ab.jpg"))
        os.makedirs(self.editions("2026-12-15-0630", "fedcba987654.jpg"))
        self.assertIsNone(self.store.photo_path("2026-12-15-0630", "fedcba987654.jpg"))

    def test_symlinked_edition_folder_is_not_followed(self):
        self.save("2026-12-15-0630")
        os.symlink(self.editions("2026-12-15-0630"), self.editions("2026-12-15-0700"))
        self.assertIsNone(self.store.load("2026-12-15-0700"))
        self.assertIsNone(self.store.meta("2026-12-15-0700"))
        self.assertEqual([e["id"] for e in self.store.list()], ["2026-12-15-0630"])
        os.unlink(self.editions("2026-12-15-0630", "edition.json"))
        target = os.path.join(self.dir, "elsewhere.json")
        built, _, _ = make_edition("2026-12-15-0630")
        with open(target, "w") as f:
            json.dump(built, f)
        os.symlink(target, self.editions("2026-12-15-0630", "edition.json"))
        self.assertIsNone(self.store.load("2026-12-15-0630"))

    def test_bad_edition_is_refused_and_nothing_is_written(self):
        built, meta, photos = make_edition("2026-12-15-0630")
        built["front"]["lead"] = "ffffffffffff"
        with self.assertRaises(ValueError):
            self.store.save_edition(built, meta, photos)
        built, meta, photos = make_edition("2026-12-15-0630")
        with self.assertRaises(ValueError):
            self.store.save_edition(built, meta, {})  # a photo it names is missing
        with self.assertRaises(ValueError):
            self.store.save_edition(built, {"articles": []}, photos)
        with self.assertRaises(ValueError):
            self.store.save_edition(built, meta, {name: "text" for name in photos})
        self.assertEqual(os.listdir(self.editions()), [])

    def test_photos_the_edition_does_not_name_are_not_written(self):
        built, meta, photos = make_edition("2026-12-15-0630")
        named = list(photos)
        photos["0123456789ab.jpg"] = b"x"
        photos["../../x.jpg"] = b"x"
        self.store.save_edition(built, meta, photos)
        self.assertEqual(sorted(os.listdir(self.editions("2026-12-15-0630"))),
                         sorted(["edition.json", "meta.json"] + named))
        self.assertFalse(os.path.lexists(os.path.join(self.dir, "x.jpg")))

    def test_saving_over_an_edition_is_refused(self):
        built, _, _ = self.save("2026-12-15-0630")
        with self.assertRaises(FileExistsError):
            self.save("2026-12-15-0630", kind="extra")
        self.assertEqual(self.store.load("2026-12-15-0630"), built)
        self.assertEqual(os.listdir(self.editions()), ["2026-12-15-0630"])

    def test_tmp_folder_left_by_a_crash_does_not_stop_the_next_save(self):
        os.makedirs(self.editions(".tmp-2026-12-15-0630", "sub"))
        built, _, _ = self.save("2026-12-15-0630")
        self.assertEqual(self.store.load("2026-12-15-0630"), built)
        self.assertEqual(os.listdir(self.editions()), ["2026-12-15-0630"])


class DamagedAfterTest(StoreCase):
    def damage(self, name):
        with open(self.editions(name, "edition.json"), "w") as f:
            f.write('{"v": 1')

    def test_only_a_later_one_that_cannot_be_loaded(self):
        self.assertFalse(self.store.damaged_after(None))  # there is none at all
        names = ["2026-12-15-0630", "2026-12-15-1730", "2026-12-16-0630"]
        for name in names:
            self.save(name)
        os.makedirs(self.editions(".tmp-2026-12-17-0630"))  # not an edition
        self.assertFalse(self.store.damaged_after(None))
        self.damage(names[0])
        self.assertFalse(self.store.damaged_after(names[2]))  # an earlier one
        self.assertTrue(self.store.damaged_after(None))
        self.damage(names[2])
        self.assertTrue(self.store.damaged_after(self.store.latest_id()))
        self.damage(names[1])
        self.assertIsNone(self.store.latest_id())
        self.assertTrue(self.store.damaged_after(None))


class SaveMetaTest(StoreCase):
    ID = "2026-12-15-0630"

    def setUp(self):
        super().setUp()
        self.built, self.before, _ = self.save(self.ID)
        self.files = sorted(os.listdir(self.editions(self.ID)))

    def grown(self):
        """The edition's meta with an address that waits."""
        return edition.remember(self.before, self.built["articles"][0]["id"],
                                ["https://n.example/1"])

    def test_the_meta_is_replaced_and_nothing_else(self):
        edition_file = self.content(self.ID, "edition.json")
        self.store.save_meta(self.ID, self.grown())
        self.assertNotEqual(self.grown(), self.before)
        self.assertEqual(self.store.meta(self.ID), self.grown())
        self.assertEqual(self.content(self.ID, "edition.json"), edition_file)
        self.assertEqual(sorted(os.listdir(self.editions(self.ID))), self.files)

    def test_the_new_file_can_be_read_by_whom_the_old_one_could(self):
        def mode():
            return stat.S_IMODE(os.stat(self.editions(self.ID, "meta.json")).st_mode)

        before = mode()
        self.store.save_meta(self.ID, self.grown())
        self.assertEqual((mode(), before), (0o640, 0o640))

    def test_a_meta_that_is_not_one_is_refused(self):
        for bad in (None, [], {}, {"articles": []}, {"articles": {"x": []}},
                    {"articles": {"0123456789ab": {"urls": [], "short": True, "more": 1}}}):
            with self.subTest(bad), self.assertRaisesRegex(ValueError, "^bad meta$"):
                self.store.save_meta(self.ID, bad)
        self.assertEqual(self.store.meta(self.ID), self.before)

    def test_an_edition_that_is_not_there(self):
        os.symlink(self.editions(self.ID), self.editions("2026-12-15-0700"))
        for name in ("2026-12-15-0800", "2026-12-15-0700", "../" + self.ID, "", None):
            with self.subTest(name), self.assertRaisesRegex(FileNotFoundError,
                                                            "^no such edition$"):
                self.store.save_meta(name, self.grown())
        self.assertEqual(sorted(os.listdir(self.editions())), [self.ID, "2026-12-15-0700"])
        self.assertEqual(self.store.meta(self.ID), self.before)

    def test_a_failure_half_way_leaves_the_old_file(self):
        for step in ("os.fsync", "os.replace"):
            with self.subTest(step):
                with mock.patch(step, side_effect=OSError("disk")), self.assertRaises(OSError):
                    self.store.save_meta(self.ID, self.grown())
                self.assertEqual(self.store.meta(self.ID), self.before)
                self.assertEqual(sorted(os.listdir(self.editions(self.ID))), self.files)


class CarriedPhotosTest(StoreCase):
    OLD, NEW = "2026-12-15-0630", "2026-12-15-1730"

    def setUp(self):
        super().setUp()
        self.first, self.first_meta, photos = self.save(self.OLD)
        (self.kept, self.kept_data), = photos.items()

    def grown(self):
        """The edition NEW, with a story of its own and the two of OLD; its meta, and its own
        story's photo alone."""
        story = written("n", "politica")
        built, meta = edition.build(self.NEW, NOW + 11 * 3600, "evening", THEMES, [story],
                                    self.first, self.first_meta,
                                    {"theme_articles": 15, "max_briefs": 12})
        return built, meta, {story["photo"]["file"]: b"\xff\xd8jpeg nuova"}

    def refused(self, carry_from, photos=None):
        """Saving NEW is refused for its missing photo, and nothing is left of it."""
        before = sorted(os.listdir(self.editions()))
        built, meta, own = self.grown()
        with self.assertRaisesRegex(ValueError, "^missing photo: " + self.kept):
            self.store.save_edition(built, meta, dict(own, **photos or {}), carry_from)
        self.assertEqual(sorted(os.listdir(self.editions())), before)

    def check_saved(self, built, meta, photos):
        self.assertEqual(self.store.load(self.NEW), built)
        self.assertEqual(self.store.meta(self.NEW), meta)
        expected = dict(photos, **{self.kept: self.kept_data})
        self.assertEqual(sorted(os.listdir(self.editions(self.NEW))),
                         sorted(["edition.json", "meta.json", *expected]))
        for name, data in expected.items():
            self.assertEqual(self.content(self.NEW, name), data)

    def test_a_kept_photo_comes_from_the_edition_before_and_outlives_it(self):
        built, meta, photos = self.grown()
        self.store.save_edition(built, meta, photos, carry_from=self.OLD)
        self.check_saved(built, meta, photos)
        self.assertTrue(os.path.samefile(self.editions(self.OLD, self.kept),
                                         self.editions(self.NEW, self.kept)))
        shutil.rmtree(self.editions(self.OLD))
        self.check_saved(built, meta, photos)

    def test_where_there_are_no_hard_links_it_is_copied(self):
        for error in (PermissionError("link"), NotImplementedError("link")):
            with self.subTest(error), mock.patch("os.link", side_effect=error):
                built, meta, photos = self.grown()
                self.store.save_edition(built, meta, photos, carry_from=self.OLD)
                self.check_saved(built, meta, photos)
                self.assertFalse(os.path.samefile(self.editions(self.OLD, self.kept),
                                                  self.editions(self.NEW, self.kept)))
                shutil.rmtree(self.editions(self.NEW))

    def test_a_photo_given_is_the_one_written_and_leaves_the_old_one_alone(self):
        built, meta, photos = self.grown()
        photos[self.kept] = b"un'altra"
        self.store.save_edition(built, meta, photos, carry_from=self.OLD)
        self.assertEqual(self.content(self.NEW, self.kept), b"un'altra")
        self.assertEqual(self.content(self.OLD, self.kept), self.kept_data)

    def test_a_photo_that_is_nowhere_is_refused(self):
        self.refused(None)
        os.unlink(self.editions(self.OLD, self.kept))
        self.refused(self.OLD)

    def test_a_photo_given_as_something_else_is_not_looked_for(self):
        self.refused(self.OLD, {self.kept: "text"})

    def test_an_edition_to_carry_from_that_is_not_there_is_refused(self):
        os.symlink(self.editions(self.OLD), self.editions("2026-12-15-0700"))
        for name in ("2026-12-14-0630", "2026-12-15-0700", "../editions/" + self.OLD, "", 3):
            with self.subTest(name):
                self.refused(name)

    def test_a_link_in_the_place_of_a_photo_is_refused(self):
        path = self.editions(self.OLD, self.kept)
        os.rename(path, os.path.join(self.dir, "elsewhere.jpg"))
        os.symlink(os.path.join(self.dir, "elsewhere.jpg"), path)
        self.refused(self.OLD)

    def test_a_photo_that_cannot_be_linked_or_read_leaves_nothing(self):
        built, meta, photos = self.grown()
        with mock.patch("os.link", side_effect=PermissionError("link")), \
                mock.patch.object(store, "_read_file", return_value=None):
            with self.assertRaises(OSError):
                self.store.save_edition(built, meta, photos, carry_from=self.OLD)
        self.assertEqual(os.listdir(self.editions()), [self.OLD])

    def test_carried_photos_are_the_regular_files_of_that_edition(self):
        os.symlink(self.editions(self.OLD, self.kept),
                   self.editions(self.OLD, "0123456789ab.jpg"))
        os.makedirs(self.editions(self.OLD, "fedcba987654.jpg"))
        files = [self.kept, self.kept, "0123456789ab.jpg", "fedcba987654.jpg",
                 "aaaaaaaaaaaa.jpg", "edition.json", "../" + self.OLD + "/" + self.kept, None]
        self.assertEqual(self.store.carried_photos(self.OLD, files), {self.kept})
        self.assertEqual(self.store.carried_photos(self.OLD, []), set())
        for name in ("2026-12-14-0630", "..", None):
            self.assertEqual(self.store.carried_photos(name, files), set())


class NewIdTest(StoreCase):
    def test_local_time_of_the_server(self):
        with Zone("Europe/Amsterdam"):
            self.assertEqual(self.store.new_id(NOW), "2026-12-15-0630")
            self.assertEqual(self.store.new_id(NOW + 59), "2026-12-15-0630")
        with Zone("UTC"):
            self.assertEqual(self.store.new_id(NOW), "2026-12-15-0530")

    def test_minute_taken_gives_the_next_free_one(self):
        with Zone("Europe/Amsterdam"):
            first = self.store.new_id(NOW)
            self.save(first)
            self.assertEqual(self.store.new_id(NOW + 20), "2026-12-15-0631")
            self.save("2026-12-15-0631", made=NOW + 20)
            self.assertEqual(self.store.new_id(NOW + 30), "2026-12-15-0632")

    def test_any_name_in_the_way_counts_as_taken(self):
        with Zone("Europe/Amsterdam"):
            os.makedirs(self.editions("2026-12-15-0630"))  # broken, but there
            self.assertEqual(self.store.new_id(NOW), "2026-12-15-0631")

    def test_daylight_saving_ends(self):
        with Zone("Europe/Amsterdam"):
            # 2026-10-25: 02:30 comes twice, at 00:30 and at 01:30 UTC
            first = self.store.new_id(1792888200)
            self.assertEqual(first, "2026-10-25-0230")
            self.save(first, made=1792888200)
            self.assertEqual(self.store.new_id(1792891800), "2026-10-25-0231")

    def test_daylight_saving_starts(self):
        with Zone("Europe/Amsterdam"):
            # 2026-03-29: after 01:59 comes 03:00
            first = self.store.new_id(1774745970)  # 00:59:30 UTC
            self.assertEqual(first, "2026-03-29-0159")
            self.save(first, made=1774745970)
            self.assertEqual(self.store.new_id(1774745990), "2026-03-29-0300")


class PruneTest(StoreCase):
    def age(self, path, seconds):
        when = NOW - seconds
        os.utime(path, (when, when))

    def names(self):
        return sorted(os.listdir(self.editions()))

    def test_the_last_editions_by_name_stay_however_old(self):
        names = ["2026-11-%d-0630" % day for day in range(21, 26)]
        for i, name in enumerate(names):
            self.save(name, made=NOW - (24 - i) * DAY)  # the last one 20 days ago
        store.Store(self.data).prune(NOW, 2, 3)  # as after a restart: the names alone
        self.assertEqual(self.names(), names[3:])
        self.store.prune(NOW, 2, 3)
        self.assertEqual(self.names(), names[3:])
        self.assertEqual(self.store.latest_id(), names[4])

    def test_fewer_editions_than_those_kept(self):
        self.store.prune(NOW, 2, 3)
        self.save("2026-11-30-0630", made=NOW - 15 * DAY)
        self.store.prune(NOW, 2, 3)
        self.assertEqual(self.names(), ["2026-11-30-0630"])

    def test_the_edition_saved_and_the_one_before_it_stay_whatever_their_names(self):
        # The hour that repeats when daylight saving ends, then a clock that had gone ahead:
        # the edition just saved has the smallest name of all.
        for name in ("2026-10-25-0230", "2026-10-25-0245", "2026-10-25-0250"):
            self.save(name)
        built, meta, photos = make_edition("2026-10-25-0231", NOW + 60)
        self.store.save_edition(built, meta, photos, carry_from="2026-10-25-0230")
        self.store.prune(NOW, 2, 3)
        self.assertEqual(self.names(), ["2026-10-25-0230", "2026-10-25-0231"])
        self.store.prune(NOW, 1, 3)
        self.assertEqual(self.names(), ["2026-10-25-0230", "2026-10-25-0231"])
        self.save("2026-10-24-0630")
        self.save("2026-10-26-0630")
        self.save("2026-10-23-0630")
        self.store.prune(NOW, 2, 3)  # saved from scratch: the rest is by name
        self.assertEqual(self.names(), ["2026-10-23-0630", "2026-10-26-0630"])

    def test_a_save_that_fails_does_not_change_what_stays(self):
        self.save("2026-12-13-0630")
        built, meta, photos = make_edition("2026-12-14-0630")
        self.store.save_edition(built, meta, photos, carry_from="2026-12-13-0630")
        self.save("2026-12-15-0630")
        with self.assertRaises(FileExistsError):
            self.store.save_edition(built, meta, photos, carry_from="2026-12-13-0630")
        self.store.prune(NOW, 2, 3)
        self.assertEqual(self.names(), ["2026-12-14-0630", "2026-12-15-0630"])

    def test_old_pages_and_articles_go_recent_ones_stay(self):
        self.store.page_put("https://a.org/old", {"text": "vecchia"})
        self.store.page_put("https://a.org/new", {"text": "nuova"})
        self.store.article_put("a" * 64, {"title": "vecchio"})
        self.store.article_put("b" * 64, {"title": "nuovo"})
        cache = os.path.join(self.data, "cache")
        for folder in ("pages", "articles"):
            for name in os.listdir(os.path.join(cache, folder)):
                self.age(os.path.join(cache, folder, name), DAY)
        self.age(self.store._page_file("https://a.org/old"), 4 * DAY)
        self.age(self.store._article_file("a" * 64), 4 * DAY)
        self.store.prune(NOW, 2, 3)
        self.assertIsNone(self.store.page_get("https://a.org/old"))
        self.assertEqual(self.store.page_get("https://a.org/new"), {"text": "nuova"})
        self.assertIsNone(self.store.article_get("a" * 64))
        self.assertEqual(self.store.article_get("b" * 64), {"title": "nuovo"})

    def test_left_over_folders_go_and_what_is_not_an_edition_stays(self):
        for name in ("2026-12-13-0630", "2026-12-14-0630", "2026-12-15-0630"):
            self.save(name)
        os.makedirs(self.editions(".tmp-2026-12-15-0700", "x"))
        os.makedirs(self.editions(".del-2026-12-01-0630", "x"))
        os.makedirs(self.editions("2026-11-01-0630"))  # no edition.json
        os.makedirs(self.editions("appunti"))
        with open(self.editions("2026-12-31-0630"), "w") as f:  # a file, not a folder
            f.write("x")
        outside = os.path.join(self.dir, "outside")
        os.makedirs(outside)
        with open(os.path.join(outside, "keep"), "w") as f:
            f.write("x")
        os.symlink(outside, self.editions("2026-12-30-0630"))
        self.store.prune(NOW, 2, 3)
        self.assertEqual(self.names(),
                         ["2026-12-14-0630", "2026-12-15-0630", "2026-12-30-0630",
                          "2026-12-31-0630", "appunti"])
        self.assertTrue(os.path.exists(os.path.join(outside, "keep")))


class CacheTest(StoreCase):
    def test_page_round_trip_keyed_by_a_hash(self):
        url = "https://example.org/a/../../etc/passwd?x=<1>"
        self.assertIsNone(self.store.page_get(url))
        self.store.page_put(url, {"text": "testo \ud800", "n": 1})
        self.assertEqual(self.store.page_get(url), {"text": "testo \ud800", "n": 1})
        self.assertIsNone(self.store.page_get(url + "#"))
        names = os.listdir(os.path.join(self.data, "cache", "pages"))
        self.assertEqual(len(names), 1)
        self.assertRegex(names[0], r"^[0-9a-f]{64}\.json$")

    def test_broken_page_file_is_none(self):
        self.store.page_put("https://a.org/1", {"x": 1})
        with open(self.store._page_file("https://a.org/1"), "w") as f:
            f.write('{"url": "https://a.org/1", "obj"')
        self.assertIsNone(self.store.page_get("https://a.org/1"))
        self.assertIsNone(self.store.page_get(None))

    def test_article_round_trip(self):
        key = edition.key(["https://a.org/1"], "haiku", 1)
        self.assertIsNone(self.store.article_get(key))
        self.store.article_put(key, {"article": {"title": "t"}, "written": True})
        self.assertEqual(self.store.article_get(key), {"article": {"title": "t"}, "written": True})

    def test_article_key_that_is_not_hex_is_none_without_touching_the_disk(self):
        with mock.patch("os.open", side_effect=AssertionError("disk")), \
                mock.patch("os.lstat", side_effect=AssertionError("disk")):
            for bad in ("../" + "a" * 61, "A" * 64, "a" * 63, "a" * 65, "", None, 7,
                        "a" * 64 + "\n"):
                self.assertIsNone(self.store.article_get(bad))
        with self.assertRaises(ValueError):
            self.store.article_put("../x", {})

    def test_values_a_strict_parser_cannot_read_are_refused(self):
        with self.assertRaises(ValueError):
            self.store.page_put("https://a.org/1", {"x": float("nan")})
        self.assertIsNone(self.store.page_get("https://a.org/1"))

    def test_parallel_writers(self):
        errors = []

        def work(n):
            try:
                for i in range(30):
                    self.store.page_put("https://a.org/%d" % (i % 5), {"n": n, "i": i})
                    self.store.article_put("%064x" % (i % 5), {"n": n})
                    self.store.page_get("https://a.org/%d" % (i % 5))
            except Exception as e:  # pragma: no cover - reported below
                errors.append(e)

        threads = [threading.Thread(target=work, args=(n,)) for n in range(3)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(errors, [])
        for i in range(5):
            self.assertIsNotNone(self.store.page_get("https://a.org/%d" % i))
        leftovers = [n for d in ("pages", "articles")
                     for n in os.listdir(os.path.join(self.data, "cache", d))
                     if not n.endswith(".json")]
        self.assertEqual(leftovers, [])


class StateTest(StoreCase):
    def state_file(self):
        return os.path.join(self.data, "state.json")

    def test_empty_then_round_trip(self):
        self.assertEqual(self.store.state_get(), {})
        self.store.state_put({"last_urls": ["https://a.org/1"], "done_slots": []})
        self.assertEqual(self.store.state_get(),
                         {"last_urls": ["https://a.org/1"], "done_slots": []})

    def test_state_that_is_not_an_object_is_empty(self):
        for text in ("[1, 2]", '{"a": ', "null", "\xff"):
            with open(self.state_file(), "w", encoding="latin-1") as f:
                f.write(text)
            self.assertEqual(self.store.state_get(), {}, text)

    def test_state_put_refuses_what_is_not_an_object(self):
        with self.assertRaises(TypeError):
            self.store.state_put([1])

    def test_update_in_place_or_by_returning(self):
        self.store.state_put({"a": 1})

        def in_place(state):
            state["b"] = 2

        self.assertEqual(self.store.state_update(in_place), {"a": 1, "b": 2})
        self.assertEqual(self.store.state_update(lambda state: {"c": 3}), {"c": 3})
        self.assertEqual(self.store.state_get(), {"c": 3})
        with self.assertRaises(TypeError):
            self.store.state_update(lambda state: [1])
        self.assertEqual(self.store.state_get(), {"c": 3})

    def test_update_from_two_threads_loses_nothing(self):
        def add(key, n):
            for i in range(n):
                def step(state, i=i):
                    state.setdefault(key, []).append(i)
                self.store.state_update(step)

        threads = [threading.Thread(target=add, args=("feeds", 60)),
                   threading.Thread(target=add, args=("done_slots", 60))]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        state = self.store.state_get()
        self.assertEqual(state["feeds"], list(range(60)))
        self.assertEqual(state["done_slots"], list(range(60)))


class RunFolderTest(StoreCase):
    def test_new_folders_and_clearing_them(self):
        first, second = self.store.run_folder(), self.store.run_folder()
        self.assertNotEqual(first, second)
        run = os.path.join(self.data, "run")
        for folder in (first, second):
            self.assertEqual(os.path.dirname(folder), run)
            self.assertEqual(stat.S_IMODE(os.stat(folder).st_mode), 0o750)
            self.assertEqual(os.listdir(folder), [])
        os.makedirs(os.path.join(first, "sources", "deep"))
        with open(os.path.join(first, "result.json"), "w") as f:
            f.write("{}")
        os.chmod(os.path.join(first, "sources"), 0o500)  # as a hostile run might leave it
        outside = os.path.join(self.dir, "outside")
        os.makedirs(outside)
        os.symlink(outside, os.path.join(second, "link"))
        self.store.clear_runs()
        self.assertEqual(os.listdir(run), [])
        self.assertTrue(os.path.isdir(outside))


if __name__ == "__main__":
    unittest.main()
