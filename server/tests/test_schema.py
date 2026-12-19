import json
import os
import shutil
import subprocess
import unittest

from magic_lens import schema

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

GOOD = {
    "recap": {"so_far": "A story.", "where_you_left_off": "Chapter 3."},
    "xray": {
        "characters": [
            {"name": "Anna", "aliases": ["A."], "summary": "s", "details": "d",
             "links": [{"name": "Bob", "relation": "friend"}]}
        ],
        "places": [],
        "themes": [],
        "timeline": [{"event": "Arrival", "where": "Rome"}],
    },
}


def copy(obj):
    return json.loads(json.dumps(obj))


class ValidateTest(unittest.TestCase):
    def test_good_object_comes_back_equal(self):
        result, err = schema.validate(copy(GOOD))
        self.assertIsNone(err)
        self.assertEqual(result, GOOD)

    def test_missing_so_far(self):
        obj = copy(GOOD)
        del obj["recap"]["so_far"]
        self.assertEqual(schema.validate(obj), (None, "missing_so_far"))

    def test_missing_where_you_left_off(self):
        obj = copy(GOOD)
        obj["recap"]["where_you_left_off"] = "   "
        self.assertEqual(schema.validate(obj), (None, "missing_where_you_left_off"))

    def test_section_not_a_list(self):
        obj = copy(GOOD)
        obj["xray"]["places"] = "nowhere"
        self.assertEqual(schema.validate(obj), (None, "missing_places"))

    def test_empty_object_section_is_empty_list(self):
        # Lua's JSON encoders write an empty table as {}
        obj = copy(GOOD)
        obj["xray"]["places"] = {}
        obj["xray"]["timeline"] = {}
        result, err = schema.validate(obj)
        self.assertIsNone(err)
        self.assertEqual(result["xray"]["places"], [])
        self.assertEqual(result["xray"]["timeline"], [])
        obj["xray"]["themes"] = {"name": "x"}
        self.assertEqual(schema.validate(obj), (None, "missing_themes"))

    def test_not_a_dict(self):
        self.assertEqual(schema.validate("x"), (None, "missing_so_far"))

    def test_entry_without_name_dropped_and_defaults(self):
        obj = copy(GOOD)
        obj["xray"]["characters"] = [{"summary": "x"}, {"name": "  Carl "}]
        obj["xray"]["timeline"].append({"where": "x"})
        result, err = schema.validate(obj)
        self.assertIsNone(err)
        self.assertEqual(result["xray"]["characters"],
                         [{"name": "Carl", "aliases": [], "summary": "", "details": "", "links": []}])
        self.assertEqual(len(result["xray"]["timeline"]), 1)


class ExtractTest(unittest.TestCase):
    def test_extract_from_text(self):
        text = "Ecco:\n" + json.dumps(GOOD) + "\nFine"
        self.assertEqual(schema.extract(text), (GOOD, None))

    def test_extract_no_json(self):
        self.assertEqual(schema.extract("niente"), (None, "bad_json"))

    def test_extract_broken_json(self):
        self.assertEqual(schema.extract("{oops}"), (None, "bad_json"))


class SchemaTest(unittest.TestCase):
    def test_timeline_items_closed(self):
        s = schema.schema()
        items = s["properties"]["xray"]["properties"]["timeline"]["items"]
        self.assertIs(items["additionalProperties"], False)

    def test_extract_non_string(self):
        self.assertEqual(schema.extract(None), (None, "bad_json"))
        self.assertEqual(schema.extract(b"{}"), (None, "bad_json"))

    def test_extract_deep_nesting(self):
        self.assertEqual(schema.extract("{" + '"a":{' * 100000 + "}" * 100001),
                         (None, "bad_json"))

    @unittest.skipUnless(shutil.which("luajit"), "luajit not available")
    def test_parity_with_plugin(self):
        code = (
            'package.path = "pockobook.koplugin/?.lua;prove/?.lua;" .. package.path\n'
            'local R = require("pockobook/replayresult")\n'
            'local json = dofile("prove/dkjson.lua")\n'
            "io.write(json.encode(R.schema()))"
        )
        out = subprocess.run(["luajit", "-e", code], cwd=REPO, check=True,
                             capture_output=True, text=True).stdout
        self.assertEqual(json.loads(out), schema.schema())


if __name__ == "__main__":
    unittest.main()
