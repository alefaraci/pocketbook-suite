import copy
import json
import os
import shutil
import stat
import tempfile
import unittest
from unittest import mock

from news import sources

HERE = os.path.dirname(os.path.abspath(__file__))
STARTING = os.path.join(HERE, "..", "deploy", "starting-sources.json")

STARTING_THEMES = ["politica", "estero", "cronaca", "economia", "tecnologia", "ai", "scienza",
                   "spazio", "auto-elettriche", "cultura", "libri", "formula-1",
                   "eventi-ad-amsterdam"]
STARTING_OWN = {"apple-newsroom", "apple-newsroom-italia", "anthropic", "claude", "openai", "esa",
                "youtrend", "ispi", "the-world-economic-forum"}


def good():
    return {
        "themes": [{"id": "politica", "name": "Politica"},
                   {"id": "economia", "name": "Economia"},
                   {"id": "ai", "name": "AI"}],
        "sources": [
            {"id": "il-post", "name": "Il Post", "url": "https://www.ilpost.it", "kind": "site",
             "lang": "it", "theme": None, "own": False, "on": True},
            {"id": "il-sole-24-ore", "name": "Il Sole 24 Ore",
             "url": "https://www.ilsole24ore.com/rss/economia.xml", "kind": "feed", "lang": "it",
             "theme": "economia", "own": False, "on": False},
            {"id": "anthropic", "name": "Anthropic", "url": "http://anthropic.com/news",
             "kind": "site", "lang": "en", "theme": "ai", "own": True, "on": False},
        ],
    }


class ValidateTest(unittest.TestCase):
    def bad(self, data, why):
        before = copy.deepcopy(data)
        self.assertEqual(sources.validate(data), (None, why))
        self.assertEqual(data, before)  # never mutated

    def with_source(self, i, **fields):
        data = good()
        data["sources"][i].update(fields)
        return data

    def with_theme(self, i, **fields):
        data = good()
        data["themes"][i].update(fields)
        return data

    def test_good_data_comes_back_equal(self):
        data = good()
        clean, why = sources.validate(data)
        self.assertIsNone(why)
        self.assertEqual(clean, good())
        self.assertIsNot(clean, data)
        self.assertIsNot(clean["sources"][0], data["sources"][0])

    def test_empty_lists(self):
        self.assertEqual(sources.validate({"themes": [], "sources": []}),
                         ({"themes": [], "sources": []}, None))

    def test_unknown_keys_are_dropped_from_the_copy(self):
        data = good()
        data["extra"] = 1
        data["themes"][0]["extra"] = 2
        data["sources"][0]["extra"] = 3
        clean, why = sources.validate(data)
        self.assertIsNone(why)
        self.assertEqual(clean, good())
        self.assertIn("extra", data["sources"][0])  # the argument keeps them

    def test_file_url(self):
        self.bad(self.with_source(0, url="file:///etc/passwd"), "sources[0].url")

    def test_bad_urls(self):
        for url in ("ftp://example.com", "javascript:alert(1)", "https://", "//example.com",
                    "example.com", "https://exa mple.com", "https://example.com/\n",
                    "https://" + "a" * 493, None, 5, ""):
            self.bad(self.with_source(2, url=url), "sources[2].url")

    def test_longest_url(self):
        url = "https://" + "a" * 492  # 500 characters
        clean, why = sources.validate(self.with_source(0, url=url))
        self.assertIsNone(why)
        self.assertEqual(clean["sources"][0]["url"], url)

    def test_same_source_id_twice(self):
        self.bad(self.with_source(2, id="il-post"), "sources[2].id")

    def test_theme_not_in_the_list(self):
        self.bad(self.with_source(0, theme="sport"), "sources[0].theme")
        self.bad(self.with_source(0, theme=""), "sources[0].theme")
        self.bad(self.with_source(0, theme=["ai"]), "sources[0].theme")
        self.bad(self.with_source(0, theme={"id": "ai"}), "sources[0].theme")

    def test_bad_source_fields(self):
        cases = [
            ("id", "Il Post"), ("id", ""), ("id", "a" * 41), ("id", "il_post"), ("id", "città"),
            ("id", "il-post\n"), ("id", None),
            ("name", ""), ("name", "   "), ("name", "x" * 81), ("name", 3), ("name", "a\x00b"),
            ("kind", "rss"), ("kind", None),
            ("lang", "ita"), ("lang", "IT"), ("lang", "i"), ("lang", None),
            ("own", "yes"), ("own", 1), ("own", None),
            ("on", 0), ("on", "false"),
        ]
        for field, value in cases:
            self.bad(self.with_source(1, **{field: value}), "sources[1].%s" % field)

    def test_missing_source_field(self):
        for field in ("id", "name", "url", "kind", "lang", "theme", "own", "on"):
            data = good()
            del data["sources"][1][field]
            self.bad(data, "sources[1].%s" % field)

    def test_longest_id_and_name(self):
        data = self.with_source(0, id="a" * 40, name="n" * 80)
        clean, why = sources.validate(data)
        self.assertIsNone(why)
        self.assertEqual((clean["sources"][0]["id"], clean["sources"][0]["name"]),
                         ("a" * 40, "n" * 80))

    def test_name_is_trimmed(self):
        clean, why = sources.validate(self.with_source(0, name="  Il Post "))
        self.assertIsNone(why)
        self.assertEqual(clean["sources"][0]["name"], "Il Post")

    def test_html_and_quotes_in_a_name_are_kept_as_text(self):
        name = '<b>"Il" Post</b> & \'co\''
        clean, why = sources.validate(self.with_source(0, name=name))
        self.assertIsNone(why)
        self.assertEqual(clean["sources"][0]["name"], name)

    def test_bad_themes(self):
        for field, value in (("id", "Politica"), ("id", ""), ("id", "a" * 41), ("name", ""),
                             ("name", "x" * 81), ("name", None)):
            self.bad(self.with_theme(1, **{field: value}), "themes[1].%s" % field)
        self.bad(self.with_theme(2, id="politica"), "themes[2].id")
        data = good()
        data["themes"][1] = "economia"
        self.bad(data, "themes[1]")
        data = good()
        data["sources"][0] = ["il-post"]
        self.bad(data, "sources[0]")

    def test_bad_shape(self):
        self.bad([], "data")
        self.bad(None, "data")
        self.bad({"sources": []}, "themes")
        self.bad({"themes": [], "sources": {}}, "sources")


class SlugTest(unittest.TestCase):
    def test_slug(self):
        self.assertEqual(sources.slug("Il Sole 24 Ore"), "il-sole-24-ore")
        self.assertEqual(sources.slug("  Città & Società!  "), "citta-societa")
        self.assertEqual(sources.slug("DutchNews.nl"), "dutchnews-nl")
        self.assertEqual(sources.slug("Formula 1"), "formula-1")
        self.assertEqual(sources.slug("Èco -- dell'Ö"), "eco-dell-o")

    def test_slug_is_a_valid_id_when_not_empty(self):
        long = sources.slug("Una fonte con un nome molto lungo, più lungo di quaranta lettere")
        self.assertLessEqual(len(long), 40)
        self.assertFalse(long.endswith("-"))
        self.assertTrue(sources.ID.fullmatch(long))
        self.assertEqual(sources.slug("«»"), "")


class EditTest(unittest.TestCase):
    def setUp(self):
        self.data = good()
        self.before = copy.deepcopy(self.data)

    def tearDown(self):
        self.assertEqual(self.data, self.before)  # the argument is never touched

    def ids(self, data, key):
        return [item["id"] for item in data[key]]

    def test_put_source_appends_a_new_one(self):
        new = {"id": "bbc", "name": "BBC", "url": "https://www.bbc.com/news", "kind": "site",
               "lang": "en", "theme": None, "own": False, "on": False}
        out = sources.put_source(self.data, new)
        self.assertEqual(self.ids(out, "sources"), ["il-post", "il-sole-24-ore", "anthropic", "bbc"])
        self.assertEqual(out["sources"][3], new)
        self.assertIsNot(out["sources"][3], new)

    def test_put_source_replaces_in_place(self):
        changed = dict(self.data["sources"][1], on=True, name="Sole")
        out = sources.put_source(self.data, changed)
        self.assertEqual(self.ids(out, "sources"), ["il-post", "il-sole-24-ore", "anthropic"])
        self.assertEqual(out["sources"][1], changed)

    def test_drop_source(self):
        out = sources.drop_source(self.data, "il-sole-24-ore")
        self.assertEqual(self.ids(out, "sources"), ["il-post", "anthropic"])
        self.assertEqual(sources.drop_source(self.data, "nessuna"), self.data)

    def test_put_theme(self):
        out = sources.put_theme(self.data, {"id": "ai", "name": "Intelligenza artificiale"})
        self.assertEqual(out["themes"][2], {"id": "ai", "name": "Intelligenza artificiale"})
        out = sources.put_theme(self.data, {"id": "libri", "name": "Libri"})
        self.assertEqual(self.ids(out, "themes"), ["politica", "economia", "ai", "libri"])

    def test_drop_theme_clears_it_from_its_sources(self):
        out = sources.drop_theme(self.data, "economia")
        self.assertEqual(self.ids(out, "themes"), ["politica", "ai"])
        self.assertEqual([s["theme"] for s in out["sources"]], [None, None, "ai"])
        self.assertEqual(self.ids(out, "sources"), ["il-post", "il-sole-24-ore", "anthropic"])
        self.assertEqual(sources.validate(out)[1], None)

    def test_move_theme(self):
        out = sources.move_theme(self.data, "ai", -1)
        self.assertEqual(self.ids(out, "themes"), ["politica", "ai", "economia"])
        out = sources.move_theme(self.data, "politica", 1)
        self.assertEqual(self.ids(out, "themes"), ["economia", "politica", "ai"])

    def test_move_theme_at_the_ends_does_nothing(self):
        self.assertEqual(sources.move_theme(self.data, "politica", -1), self.data)
        self.assertEqual(sources.move_theme(self.data, "ai", 1), self.data)
        self.assertEqual(sources.move_theme(self.data, "nessuno", -1), self.data)


class FileTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.path = os.path.join(self.dir, "sources.json")

    def test_missing_file_is_empty(self):
        self.assertEqual(sources.load(self.path), {"themes": [], "sources": []})

    def test_save_then_load(self):
        sources.save(self.path, good())
        self.assertEqual(sources.load(self.path), good())
        self.assertEqual(os.listdir(self.dir), ["sources.json"])  # no temporary file left

    def test_the_new_file_is_on_the_disk_before_it_takes_the_place_of_the_old(self):
        sources.save(self.path, good())
        steps = []
        fsync, replace = os.fsync, os.replace

        def spied_fsync(fd):
            if stat.S_ISDIR(os.fstat(fd).st_mode):
                steps.append(("folder", os.path.samestat(os.fstat(fd), os.stat(self.dir))))
            else:  # the temporary file: all of the new text is in it by now
                name, = [name for name in os.listdir(self.dir) if name.startswith(".tmp-")]
                with open(os.path.join(self.dir, name), encoding="utf-8") as f:
                    steps.append(("file", json.load(f)["sources"][0]["name"]))
            return fsync(fd)

        def spied_replace(source, target):
            steps.append(("replace", os.path.basename(target)))
            return replace(source, target)

        data = good()
        data["sources"][0]["name"] = "Un Altro Nome"
        with mock.patch.object(os, "fsync", spied_fsync), \
                mock.patch.object(os, "replace", spied_replace):
            sources.save(self.path, data)
        self.assertEqual(steps, [("file", "Un Altro Nome"), ("replace", "sources.json"),
                                 ("folder", True)])
        self.assertEqual(sources.load(self.path), data)
        self.assertEqual(os.listdir(self.dir), ["sources.json"])

    def test_a_folder_that_cannot_be_synced_does_not_undo_the_save(self):
        fsync = os.fsync

        def no_folders(fd):
            if stat.S_ISDIR(os.fstat(fd).st_mode):
                raise OSError(22, "Invalid argument")
            return fsync(fd)

        with mock.patch.object(os, "fsync", no_folders):
            sources.save(self.path, good())
        self.assertEqual(sources.load(self.path), good())

    def test_a_file_that_cannot_be_written_to_the_disk_leaves_the_old_one(self):
        sources.save(self.path, good())
        data = good()
        data["sources"][0]["name"] = "Un Altro Nome"
        with mock.patch.object(os, "fsync", side_effect=OSError(5, "Input/output error")):
            with self.assertRaises(OSError):
                sources.save(self.path, data)
        self.assertEqual(sources.load(self.path), good())
        self.assertEqual(os.listdir(self.dir), ["sources.json"])  # no temporary file left

    def test_saved_file_is_json_with_text_as_written(self):
        data = good()
        data["sources"][0]["name"] = '<i>"Città"</i>'
        sources.save(self.path, data)
        with open(self.path, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["sources"][0]["name"], '<i>"Città"</i>')

    def test_save_of_bad_data_leaves_the_file_as_it_was(self):
        sources.save(self.path, good())
        with open(self.path, "rb") as f:
            before = f.read()
        data = good()
        data["sources"][0]["url"] = "file:///etc/passwd"
        with self.assertRaises(ValueError) as cm:
            sources.save(self.path, data)
        self.assertIn("sources[0].url", str(cm.exception))
        with open(self.path, "rb") as f:
            self.assertEqual(f.read(), before)
        self.assertEqual(os.listdir(self.dir), ["sources.json"])

    def test_load_of_a_bad_file(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write("{ not json")
        with self.assertRaises(ValueError):
            sources.load(self.path)
        data = good()
        data["sources"][1]["lang"] = "ITA"
        with open(self.path, "w", encoding="utf-8") as f:
            json.dump(data, f)
        with self.assertRaises(ValueError) as cm:
            sources.load(self.path)
        self.assertIn("sources[1].lang", str(cm.exception))


class StartingListTest(unittest.TestCase):
    def setUp(self):
        with open(STARTING, encoding="utf-8") as f:
            self.raw = json.load(f)
        self.data, why = sources.validate(self.raw)
        self.assertIsNone(why)

    def test_is_clean(self):
        self.assertEqual(self.data, self.raw)

    def test_themes_in_order(self):
        self.assertEqual([t["id"] for t in self.data["themes"]], STARTING_THEMES)

    def test_every_source_is_off_and_a_site(self):
        self.assertGreater(len(self.data["sources"]), 30)
        for s in self.data["sources"]:
            self.assertIs(s["on"], False, s["id"])
            self.assertEqual(s["kind"], "site", s["id"])
            self.assertTrue(s["url"].startswith("https://"), s["id"])

    def test_own_sources(self):
        self.assertEqual({s["id"] for s in self.data["sources"] if s["own"]}, STARTING_OWN)

    def test_ids_come_from_the_names(self):
        for s in self.data["sources"]:
            self.assertEqual(s["id"], sources.slug(s["name"]))


if __name__ == "__main__":
    unittest.main()
