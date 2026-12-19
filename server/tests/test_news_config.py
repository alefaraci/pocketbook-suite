import json
import os
import shutil
import tempfile
import unittest

from news.config import ConfigError, load_config, unknown

HERE = os.path.dirname(os.path.abspath(__file__))
EXAMPLE = os.path.join(HERE, "..", "deploy", "news-config.example.json")
TOKEN = "SECRET-" + "x" * 33
ADD_TOKEN = "SECRET-" + "a" * 25  # 32 characters, the shortest accepted

DEFAULTS = {
    "listen": "0.0.0.0", "port": 8791, "language": "Italian", "window_hours": 24,
    "max_per_source": 30, "max_items": 800, "max_stories": 30, "max_per_theme": 6,
    "theme_articles": 15, "max_briefs": 12, "writers": 3, "min_text": 600,
    "article_max_chars": 4500, "photo_width": 1200, "keep_editions": 2, "cache_days": 3,
    "rewrite_percent": 35, "schedule": ["06:30", "17:30"], "retry_minutes": 30,
    "user_agent": "Mozilla/5.0 (compatible; NewsReader/1.0)",
}
CLAUDE_DEFAULTS = {"model": "haiku", "effort": "medium", "timeout": 600}


class ConfigTest(unittest.TestCase):
    def write(self, data):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        path = os.path.join(d, "c.json")
        with open(path, "w", encoding="utf-8") as f:
            if isinstance(data, str):
                f.write(data)
            else:
                json.dump(data, f)
        return path

    def base(self):
        return {"token": TOKEN, "data_dir": "/d", "prompts_dir": "/p",
                "claude": {"command": "/c/claude", "home": "/h"}}

    def rejects(self, cfg, *names):
        """The config is refused; the message names each of `names` and never the token."""
        with self.assertRaises(ConfigError) as cm:
            load_config(self.write(cfg))
        message = str(cm.exception)
        for name in names:
            self.assertIn(name, message)
        self.assertNotIn(TOKEN, message)
        self.assertNotIn("SECRET", message)
        return message

    def test_minimal_file_gets_every_default(self):
        c = load_config(self.write(self.base()))
        for field, value in DEFAULTS.items():
            self.assertEqual(c[field], value, field)
        for field, value in CLAUDE_DEFAULTS.items():
            self.assertEqual(c["claude"][field], value, "claude." + field)
        self.assertEqual((c["token"], c["data_dir"], c["prompts_dir"]), (TOKEN, "/d", "/p"))
        self.assertEqual((c["claude"]["command"], c["claude"]["home"]), ("/c/claude", "/h"))

    def test_given_values_are_kept(self):
        cfg = self.base()
        cfg.update(port=9000, schedule=["07:00"], language="English")
        cfg["claude"].update(model="sonnet", effort="max", timeout=60)
        c = load_config(self.write(cfg))
        self.assertEqual((c["port"], c["schedule"], c["language"]), (9000, ["07:00"], "English"))
        self.assertEqual((c["claude"]["model"], c["claude"]["effort"], c["claude"]["timeout"]),
                         ("sonnet", "max", 60))

    def test_token_of_31_characters(self):
        cfg = self.base()
        cfg["token"] = "SECRET-" + "y" * 24  # 31 characters
        message = self.rejects(cfg, "token")
        self.assertNotIn(cfg["token"], message)

    def test_add_token(self):
        cfg = self.base()
        self.assertNotIn("add_token", load_config(self.write(cfg)))  # it can be left out
        cfg["add_token"] = ADD_TOKEN
        loaded = load_config(self.write(cfg))
        self.assertEqual((loaded["add_token"], unknown(loaded)), (ADD_TOKEN, ([], 0)))
        for wrong in (ADD_TOKEN[:-1], "", None, 7, TOKEN):
            cfg["add_token"] = wrong
            self.rejects(cfg, "'add_token'")

    def test_required_fields(self):
        for field in ("token", "data_dir", "prompts_dir"):
            cfg = self.base()
            del cfg[field]
            self.rejects(cfg, field)
        for field in ("command", "home"):
            cfg = self.base()
            del cfg["claude"][field]
            self.rejects(cfg, "claude." + field)
        cfg = self.base()
        del cfg["claude"]
        self.rejects(cfg, "claude")

    def test_bad_schedule(self):
        for schedule in (["25:00"], ["06:60"], ["6:30"], ["06:30:00"], "06:30", [630], ["٠٦:٣٠"]):
            cfg = self.base()
            cfg["schedule"] = schedule
            self.rejects(cfg, "schedule")

    def test_bad_effort(self):
        cfg = self.base()
        cfg["claude"]["effort"] = "enorme"
        self.rejects(cfg, "claude.effort")

    def test_bad_model(self):
        for model in ("Haiku Big", "", None, "--dangerous"):
            cfg = self.base()
            cfg["claude"]["model"] = model
            self.rejects(cfg, "claude.model")

    def test_bad_numbers(self):
        for field, value in (("port", "8791"), ("writers", 0), ("max_stories", True),
                             ("window_hours", 1.5), ("cache_days", -1)):
            cfg = self.base()
            cfg[field] = value
            self.rejects(cfg, field)
        cfg = self.base()
        cfg["claude"]["timeout"] = 0
        self.rejects(cfg, "claude.timeout")

    def test_smallest_edition_limits(self):
        for field, minimum in (("theme_articles", 1), ("keep_editions", 2)):
            cfg = self.base()
            cfg[field] = minimum
            self.assertEqual(load_config(self.write(cfg))[field], minimum)
            cfg[field] = minimum - 1
            message = self.rejects(cfg, "'%s'" % field)
            self.assertNotIn(str(minimum - 1), message)  # the field's name, never its value

    def test_rewrite_percent_is_from_1_to_100(self):
        for percent in (1, 100):
            cfg = self.base()
            cfg["rewrite_percent"] = percent
            self.assertEqual(load_config(self.write(cfg))["rewrite_percent"], percent)
        for percent in (0, 101, -35, 35.0, "35", True, None):
            cfg = self.base()
            cfg["rewrite_percent"] = percent
            self.assertEqual(self.rejects(cfg, "'rewrite_percent'"),
                             "config field 'rewrite_percent' must be an integer from 1 to 100")

    def test_bad_strings(self):
        for field in ("listen", "language", "user_agent"):
            cfg = self.base()
            cfg[field] = ""
            self.rejects(cfg, field)

    def test_not_json(self):
        self.rejects("{ not json", "JSON")
        self.rejects('{"token": "%s",' % TOKEN, "JSON")  # the token never comes back
        self.rejects([1, 2], "object")

    def test_missing_file(self):
        with self.assertRaises(ConfigError):
            load_config(os.path.join(tempfile.gettempdir(), "no-such-news-config.json"))

    def test_unknown_fields_are_named(self):
        cfg = self.base()
        self.assertEqual(unknown(load_config(self.write(cfg))), ([], 0))
        cfg.update(max_storie=12, Schedule=["06:30"], writer=1, tokens=TOKEN)
        cfg["claude"].update(timout=900, modello="opus")
        cfg[TOKEN] = "a value typed where the name goes"
        cfg["x" * 31] = 1
        cfg["due parole"] = 1
        cfg["claude"]["a.b"] = 1
        cfg["claude"][TOKEN] = 1
        loaded = load_config(self.write(cfg))
        names, others = unknown(loaded)
        self.assertEqual(names, ["claude.modello", "claude.timout", "max_storie", "tokens",
                                 "writer"])
        self.assertEqual(others, 6)  # shown by their number only
        self.assertNotIn("SECRET", repr((names, others)))
        self.assertEqual(loaded["max_stories"], 30)  # what the misspelt name meant
        self.assertEqual(loaded["claude"]["timeout"], 600)

    def test_a_file_that_still_has_keep_days_loads(self):
        cfg = self.base()
        cfg["keep_days"] = 14
        loaded = load_config(self.write(cfg))
        self.assertEqual(unknown(loaded), (["keep_days"], 0))
        self.assertEqual(loaded["keep_editions"], 2)

    def test_unknown_fields_are_bounded(self):
        cfg = self.base()
        cfg.update({"campo_%02d" % n: n for n in range(50)})
        names, others = unknown(load_config(self.write(cfg)))
        self.assertEqual((names, others), (["campo_%02d" % n for n in range(20)], 30))

    def test_every_field_of_the_example_is_known(self):
        with open(EXAMPLE, encoding="utf-8") as f:
            example = json.load(f)
        example.update(token="f" * 32, add_token="e" * 32)
        self.assertEqual(unknown(load_config(self.write(example))), ([], 0))

    def test_example_config(self):
        with open(EXAMPLE, encoding="utf-8") as f:
            example = json.load(f)
        self.assertEqual(example["token"], "CHANGE-ME")
        with self.assertRaises(ConfigError) as cm:  # the placeholder token is not accepted
            load_config(EXAMPLE)
        self.assertIn("token", str(cm.exception))
        example["token"] = "f" * 32
        self.rejects(example, "'add_token'")  # nor is the other
        example["add_token"] = "e" * 32
        c = load_config(self.write(example))
        self.assertEqual((c["data_dir"], c["prompts_dir"]), ("/var/lib/news", "/opt/news/prompts"))
        self.assertEqual(c["claude"]["command"], "/var/lib/news/home/.local/bin/claude")
        self.assertEqual(c["claude"]["home"], "/var/lib/news/home")


if __name__ == "__main__":
    unittest.main()
