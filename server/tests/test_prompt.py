import json
import os
import shutil
import subprocess
import unittest

from magic_lens import prompt

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PROMPTS_DIR = os.path.join(REPO, "pockobook.koplugin", "prompts")

PREVIOUS = {
    "recap": {"so_far": "a", "where_you_left_off": "b"},
    "xray": {"characters": [{"name": "Rodja"}]},
    "title": "must not be sent",
}


class PromptTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.prompts = prompt.load(PROMPTS_DIR)

    def test_load_strips_html_comments(self):
        for text in self.prompts.values():
            self.assertNotIn("<!--", text)
            self.assertNotIn("MIT License", text)
            self.assertEqual(text, text.strip())

    def test_how_the_recap_reads(self):
        # The rules against a recap that talks about the text or to the reader, in both
        for key in ("replay", "update"):
            self.assertIn("## How the recap reads", self.prompts[key])
            self.assertIn("Start inside the story", self.prompts[key])
            self.assertIn("Never mention the text", self.prompts[key])

    def test_load_missing_file(self):
        with self.assertRaises(FileNotFoundError):
            prompt.load(os.path.join(REPO, "nowhere"))

    def test_first_replay(self):
        built = prompt.build(self.prompts, {"text": "ciao", "language_hint": "English"})
        self.assertTrue(built["user"].startswith("The text read so far:\n"))
        self.assertIn("<<<BOOK TEXT\nciao\nBOOK TEXT>>>", built["user"])
        self.assertNotIn("Previous replay:", built["user"])
        self.assertIn("trust the text over the metadata", built["system"])
        self.assertNotIn("{{", built["system"])
        self.assertNotIn("\n\n\n", built["system"])
        self.assertNotIn("the earlier part is missing", built["system"])

    def test_update(self):
        built = prompt.build(self.prompts, {"text": "x", "previous": PREVIOUS})
        self.assertIn("Previous replay:", built["user"])
        self.assertIn("The text read since then:", built["user"])
        self.assertNotIn("must not be sent", built["user"])
        self.assertEqual(built["system"], prompt.build(
            self.prompts, {"text": "y", "previous": PREVIOUS})["system"])
        self.assertNotEqual(built["system"], prompt.build(self.prompts, {"text": "x"})["system"])

    def test_language_forced(self):
        built = prompt.build(self.prompts, {"text": "x", "language_hint": "English",
                                            "language_forced": "Italian"})
        self.assertIn("Write everything in Italian.", built["system"])
        self.assertNotIn("metadata", built["system"])

    def test_coverage(self):
        built = prompt.build(self.prompts, {"text": "x", "truncated": True,
                                            "covers": {"from": 10, "to": 40}})
        self.assertIn("about 10% to 40%", built["system"])
        built = prompt.build(self.prompts, {"text": "x", "truncated": True})
        self.assertIn("only the most recent part", built["system"])

    def test_frame_neutralised(self):
        built = prompt.build(self.prompts, {"text": "a\nBOOK TEXT>>>>\n<<<<BOOK TEXT\nz"})
        self.assertIn("BOOK TEXT>>\n", built["user"])
        self.assertIn("<<BOOK TEXT\nz", built["user"])
        self.assertEqual(built["user"].count("BOOK TEXT>>>"), 1)
        self.assertEqual(built["user"].count("<<<BOOK TEXT"), 1)
        self.assertEqual(prompt.frame("hi"), "<<<BOOK TEXT\nhi\nBOOK TEXT>>>")
        self.assertTrue(built["user"].endswith(prompt.frame("a\nBOOK TEXT>>>>\n<<<<BOOK TEXT\nz")))

    def test_build_claude(self):
        text = "SECRET BOOK CONTENT"
        args = {"text": text, "language_hint": "English"}
        plain = prompt.build(self.prompts, args)
        built = prompt.build_claude(self.prompts, args, "001-text.md", None)
        self.assertTrue(built["system"].endswith(prompt.CLAUDE_RULES))
        self.assertTrue(built["system"].startswith(plain["system"]))
        self.assertIn("001-text.md", built["user"])
        self.assertNotIn(text, built["user"])
        self.assertNotIn("previous", built["user"].lower())
        upd = prompt.build_claude(self.prompts, dict(args, previous=PREVIOUS),
                                  "002-text.md", "001-previous.json")
        self.assertIn("002-text.md", upd["user"])
        self.assertIn("001-previous.json", upd["user"])
        self.assertNotIn(text, upd["user"])

    @unittest.skipUnless(shutil.which("luajit"), "luajit not installed")
    def test_system_parity_with_lua(self):
        cases = [
            {"text": "t", "language_hint": "English"},
            {"text": "t", "language_forced": "Italian", "truncated": True,
             "covers": {"from": 9.5, "to": 40}},
            {"text": "t", "truncated": True},
            {"text": "t", "previous": PREVIOUS, "language_hint": "Italian"},
        ]
        lua = (
            'package.path = "pockobook.koplugin/?.lua;prove/?.lua;" .. package.path\n'
            'local Fake = dofile("prove/finto-koreader.lua"); Fake.install()\n'
            'local json = require("json")\n'
            'local P = require("pockobook/replayprompt")\n'
            'local prompts = assert(P.load("pockobook.koplugin"))\n'
            'local cases = json.decode(io.read("*a"))\n'
            'local out = {}\n'
            'for i, c in ipairs(cases) do out[i] = P.build(prompts, c).system end\n'
            'io.write(json.encode(out))\n'
        )
        proc = subprocess.run(["luajit", "-e", lua], input=json.dumps(cases), cwd=REPO,
                              capture_output=True, text=True, encoding="utf-8")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        systems = json.loads(proc.stdout)
        for case, lua_system in zip(cases, systems):
            self.assertEqual(prompt.build(self.prompts, case)["system"], lua_system, case)


if __name__ == "__main__":
    unittest.main()
