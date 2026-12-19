import copy
import json
import os
import random
import unittest

from news import edition

HERE = os.path.dirname(os.path.abspath(__file__))
GOLDEN = os.path.join(HERE, "news_fixtures", "edizione-esempio.json")

NOW = 1797312600  # 2026-12-15 06:30 in Amsterdam
THEMES = [{"id": "politica", "name": "Politica"}, {"id": "estero", "name": "Estero"},
          {"id": "economia", "name": "Economia"}, {"id": "scienza", "name": "Scienza"}]
CONFIG = {"theme_articles": 15, "max_briefs": 12}
PARAGRAPH = ("Un paragrafo di prova abbastanza lungo da sembrare quello di un articolo vero, "
             "con un fatto e una data.")


def entry(name, theme, importance, short=False, photo=True, time=100, sources=1, urls=None,
          written=True):
    """One written story, as the pipeline hands it to build; `name` is its title."""
    urls = urls or ["https://example.org/" + name]
    key = edition.key(urls, "haiku", 1)
    return {
        "key": key, "theme": theme, "importance": importance,
        "article": {"title": name, "summary": "Il sommario di " + name + ".",
                    "paragraphs": [PARAGRAPH]},
        "written": written, "short": short,
        "photo": ({"file": key[:12] + ".jpg", "w": 1200, "h": 675, "credit": "Il Post"}
                  if photo else None),
        "urls": urls, "time": time,
        "sources": [{"outlet": "Testata %d" % i, "title": "Titolo della fonte %d" % i}
                    for i in range(sources)],
    }


def build(written, previous=None, previous_meta=None, config=CONFIG, themes=THEMES):
    """What edition.build makes, which must always be an edition the reader can open."""
    built, meta = edition.build("2026-12-15-0630", NOW, "morning", themes, written, previous,
                                previous_meta, config)
    why = edition.validate(built)[1]
    if why:
        raise AssertionError("the edition built is not valid: " + why)
    if set(meta["articles"]) != {article["id"] for article in built["articles"]}:
        raise AssertionError("the meta is not about the articles of the edition")
    return built, meta


def entries(prefix, theme, count, newest=10000, **more):
    """`count` written stories of a theme, prefix0 the most recent, a second apart."""
    return [entry("%s%d" % (prefix, i), theme, 2, time=newest - i, **more)
            for i in range(count)]


def page(built, theme):
    """The titles on a theme's page, or None if it has none."""
    for found in built["pages"]:
        if found["theme"] == theme:
            return titles(built, found["articles"])
    return None


def new(built):
    return {article["title"]: article["new"] for article in built["articles"]}


def titles(built, ids):
    by_id = {article["id"]: article["title"] for article in built["articles"]}
    return [by_id[i] for i in ids]


def front(built):
    f = built["front"]
    lead = titles(built, [f["lead"]])[0] if f["lead"] else None
    return lead, titles(built, f["secondary"]), titles(built, f["briefs"])


def strict_loads(data):
    """JSON as a strict parser reads it: UTF-8 only, no NaN or Infinity."""
    def refuse(name):
        raise ValueError("not JSON: " + name)
    return json.loads(data.decode("utf-8"), parse_constant=refuse)


class KeyTest(unittest.TestCase):
    def test_hex_digest_of_sorted_addresses_model_and_version(self):
        k = edition.key(["https://b.org/1", "https://a.org/2"], "haiku", 1)
        self.assertRegex(k, r"^[0-9a-f]{64}$")
        self.assertEqual(k, edition.key(["https://a.org/2", "https://b.org/1"], "haiku", 1))
        self.assertNotEqual(k, edition.key(["https://a.org/2", "https://b.org/1"], "sonnet", 1))
        self.assertNotEqual(k, edition.key(["https://a.org/2", "https://b.org/1"], "haiku", 2))
        self.assertNotEqual(k, edition.key(["https://a.org/2"], "haiku", 1))

    def test_article_id_is_the_first_twelve_digits(self):
        built, meta = build([entry("Uno", "politica", 1)])
        k = edition.key(["https://example.org/Uno"], "haiku", 1)
        self.assertEqual(built["articles"][0]["id"], k[:12])
        self.assertEqual(meta, {"articles": {k[:12]: {"urls": ["https://example.org/Uno"],
                                                      "short": False, "waiting": [], "base": 1}}})


class BuildTest(unittest.TestCase):
    def test_order_inside_each_theme(self):
        written = [
            entry("p1", "politica", 2, time=100),
            entry("p2", "politica", 1, short=True, time=300),
            entry("p3", "politica", 1, time=200),
            entry("p4", "politica", 1, time=250),
            entry("e1", "estero", 3, time=500),
            entry("e2", "estero", 2, time=100),
            entry("c1", "economia", 2, short=True, time=900),
            entry("c2", "economia", 2, time=100),
        ]
        built, _ = build(written)
        pages = [(page["theme"], titles(built, page["articles"])) for page in built["pages"]]
        self.assertEqual(pages, [("politica", ["p2", "p4", "p3", "p1"]),
                                 ("estero", ["e1", "e2"]),
                                 ("economia", ["c1", "c2"])])
        self.assertEqual([a["title"] for a in built["articles"]],
                         ["p2", "p4", "p3", "p1", "e1", "e2", "c1", "c2"])

    def test_lead_has_a_photo_even_if_one_without_is_more_recent(self):
        built, _ = build([entry("senza", "politica", 1, photo=False, time=999),
                          entry("con", "estero", 1, time=1),
                          entry("minore", "economia", 2, time=5000)])
        self.assertEqual(front(built)[0], "con")

    def test_lead_then_more_sources_then_more_recent(self):
        built, _ = build([entry("una", "politica", 1, sources=1, time=900),
                          entry("tre", "estero", 1, sources=3, time=100)])
        self.assertEqual(front(built)[0], "tre")
        built, _ = build([entry("vecchia", "politica", 1, time=100),
                          entry("recente", "estero", 1, time=900)])
        self.assertEqual(front(built)[0], "recente")

    def test_short_story_is_never_lead_or_secondary_but_can_be_brief(self):
        built, _ = build([entry("breve", "politica", 1, short=True, sources=5, time=999),
                          entry("a", "estero", 2), entry("b", "economia", 2),
                          entry("c", "scienza", 2), entry("d", "politica", 3)])
        lead, secondary, briefs = front(built)
        self.assertNotEqual(lead, "breve")
        self.assertNotIn("breve", secondary)
        self.assertEqual(briefs[0], "breve")

    def test_secondaries_prefer_other_themes(self):
        built, _ = build([entry("lead", "politica", 1, time=900),
                          entry("p2", "politica", 1, time=800),
                          entry("p3", "politica", 1, time=700),
                          entry("e1", "estero", 2), entry("c1", "economia", 3),
                          entry("s1", "scienza", 3, photo=False)])
        self.assertEqual(front(built), ("lead", ["e1", "c1", "s1", "p2", "p3"], []))

    def test_six_secondaries_of_six_themes_when_there_are(self):
        themes = THEMES + [{"id": i, "name": i.title()} for i in ("spazio", "sport", "cultura")]
        built, _ = build([entry("lead", "politica", 1), entry("p2", "politica", 2),
                          entry("e1", "estero", 2), entry("e2", "estero", 2, photo=False),
                          entry("c1", "economia", 3), entry("s1", "scienza", 3),
                          entry("z1", "spazio", 3, photo=False),
                          entry("t1", "sport", 4), entry("u1", "cultura", 5)], themes=themes)
        self.assertEqual(front(built), ("lead", ["e1", "c1", "s1", "z1", "t1", "u1"],
                                        ["p2", "e2"]))

    def test_secondaries_prefer_themes_different_from_each_other(self):
        built, _ = build([entry("lead", "politica", 1, sources=2),
                          entry("e1", "estero", 1, time=900), entry("e2", "estero", 1, time=800),
                          entry("c1", "economia", 3)])
        self.assertEqual(front(built)[1], ["e1", "c1", "e2"])

    def test_secondaries_from_the_same_theme_when_there_is_no_other(self):
        built, _ = build([entry("a", "politica", 1, time=900), entry("b", "politica", 2),
                          entry("c", "politica", 3)])
        self.assertEqual(front(built), ("a", ["b", "c"], []))

    def test_one_article_alone(self):
        built, _ = build([entry("solo", "politica", 2)])
        self.assertEqual(front(built), ("solo", [], []))

    def test_briefs_stop_at_max_briefs(self):
        written = entries("n", "politica", 8) + [
            entry(theme, theme, 3, short=True, time=time)
            for theme, time in (("estero", 30), ("economia", 20), ("scienza", 10))]
        built, _ = build(written)
        self.assertEqual(front(built), ("n0", ["n%d" % i for i in range(1, 7)],
                                        ["n7", "estero", "economia", "scienza"]))
        built, _ = build(written, config=dict(CONFIG, max_briefs=2))
        self.assertEqual(front(built)[2], ["n7", "estero"])
        built, _ = build(written, config=dict(CONFIG, max_briefs=0))
        self.assertEqual(front(built)[2], [])

    def test_each_brief_is_of_a_different_theme_the_first_by_rank(self):
        # The lead and the boxes take the first seven; of each theme one brief is left.
        top = [entry("t%d" % i, "estero", 1, time=900 - i) for i in range(7)]
        rest = [entry("e1", "estero", 2, time=800), entry("e2", "estero", 2, time=700),
                entry("p2", "politica", 3, short=True), entry("p1", "politica", 2, short=True),
                entry("s1", "scienza", 2, short=True, photo=False, time=999)]
        built, _ = build(rest + top)
        self.assertEqual(front(built), ("t0", ["t%d" % i for i in range(1, 7)],
                                        ["e1", "p1", "s1"]))

    def test_only_short_stories_leave_no_lead(self):
        built, _ = build([entry("a", "politica", 1, short=True),
                          entry("c", "politica", 2, short=True),
                          entry("b", "estero", 2, short=True)])
        self.assertEqual(front(built), (None, [], ["a", "b"]))
        self.assertEqual(edition.validate(built), (built, None))

    def test_theme_without_articles_has_no_page(self):
        built, _ = build([entry("a", "economia", 1), entry("b", "politica", 2)])
        self.assertEqual(built["themes"], [{"id": "politica", "name": "Politica"},
                                           {"id": "economia", "name": "Economia"}])
        self.assertEqual([page["theme"] for page in built["pages"]], ["politica", "economia"])

    def test_story_of_an_unknown_theme_or_twice_is_left_out(self):
        built, meta = build([entry("a", "politica", 1), entry("a", "politica", 2),
                             entry("x", "sport", 1)])
        self.assertEqual([a["title"] for a in built["articles"]], ["a"])
        self.assertEqual(len(meta["articles"]), 1)

    def test_fields_of_an_article(self):
        built, _ = build([entry("con", "politica", 1, sources=2, time=1234),
                          entry("senza", "estero", 2, photo=False, written=False)])
        first, second = built["articles"]
        self.assertEqual(first["photo"], {"file": first["id"] + ".jpg", "w": 1200, "h": 675,
                                          "caption": None, "credit": "Il Post"})
        self.assertEqual(first["sources"], [{"outlet": "Testata 0", "title": "Titolo della fonte 0"},
                                            {"outlet": "Testata 1", "title": "Titolo della fonte 1"}])
        self.assertEqual((first["time"], first["written"]), (1234, True))
        self.assertNotIn("photo", second)
        self.assertFalse(second["written"])
        self.assertEqual((built["v"], built["id"], built["made"], built["kind"]),
                         (1, "2026-12-15-0630", NOW, "morning"))

    def test_build_passes_validate(self):
        written = [entry("n%d" % i, THEMES[i % 4]["id"], 1 + i % 3, short=i == 3,
                         photo=i % 2 == 0, sources=1 + i % 2, time=100 * i) for i in range(10)]
        built, _ = build(written)
        self.assertEqual(edition.validate(built), (built, None))
        self.assertEqual(edition.validate(strict_loads(edition.dumps(built)))[1], None)

    def test_lone_surrogates_and_control_characters_are_cleaned(self):
        bad = entry("Titolo \ud800rotto", "politica", 1)
        bad["article"]["paragraphs"] = ["Un paragrafo\x00 con \udfffdentro\nuna riga."]
        bad["sources"] = [{"outlet": "Testata\udc80", "title": "Titolo\tdella fonte"}]
        built, _ = build([bad])
        article = built["articles"][0]
        self.assertEqual(article["title"], "Titolo rotto")
        self.assertEqual(article["paragraphs"], ["Un paragrafo con dentro una riga."])
        self.assertEqual(article["sources"], [{"outlet": "Testata", "title": "Titolo della fonte"}])
        self.assertEqual(edition.validate(built)[1], None)
        strict_loads(edition.dumps(built))

    def test_the_hour_before_a_title_is_taken_off(self):
        story = entry("20:13Quattro stati fanno causa", "politica", 1, written=False)
        story["sources"] = [{"outlet": "Uno", "title": "20:13\n\tQuattro stati fanno causa"},
                            {"outlet": "Due", "title": "20:30, la finale si gioca a Roma"}]
        built, meta = build([story])
        article = built["articles"][0]
        self.assertEqual(article["title"], "Quattro stati fanno causa")
        self.assertEqual([source["title"] for source in article["sources"]],
                         ["Quattro stati fanno causa", "20:30, la finale si gioca a Roma"])
        self.assertEqual(article["id"], story["key"][:12])
        self.assertEqual(list(meta["articles"]), [story["key"][:12]])


class GrowTest(unittest.TestCase):
    """An edition made from the one before."""

    def test_the_most_recent_of_each_theme_stay(self):
        previous, meta = build(entries("v", "politica", 20) + entries("e", "estero", 3),
                               config=dict(CONFIG, theme_articles=20))
        built, _ = build(entries("n", "politica", 3, newest=20000), previous, meta)
        self.assertEqual(page(built, "politica"),
                         ["n0", "n1", "n2"] + ["v%d" % i for i in range(12)])
        self.assertEqual(page(built, "estero"), ["e0", "e1", "e2"])
        self.assertEqual({title for title, fresh in new(built).items() if fresh},
                         {"n0", "n1", "n2"})

    def test_a_kept_article_is_as_it_was_but_for_new(self):
        previous, meta = build([entry("a", "politica", 1, sources=2),
                                entry("b", "estero", 1, photo=False, written=False)])
        before = copy.deepcopy((previous, meta))
        built, after = build([entry("n", "politica", 1, time=200)], previous, meta)
        kept = {article["id"]: article for article in built["articles"]}
        for article in previous["articles"]:
            self.assertTrue(article["new"])
            self.assertEqual(kept[article["id"]], dict(article, new=False))
            self.assertEqual(after["articles"][article["id"]], meta["articles"][article["id"]])
        self.assertEqual((previous, meta), before)  # what it is given is never changed

    def test_the_hour_before_the_title_of_a_kept_article_is_taken_off(self):
        # As the editions made before have it: `build` itself would not leave it there.
        previous, meta = build([entry("a", "politica", 1, sources=2)])
        old = previous["articles"][0]
        old["title"] = "20:13Quattro stati fanno causa"
        old["sources"][1]["title"] = "20:13 Quattro stati fanno causa"
        self.assertEqual(edition.validate(previous), (previous, None))
        before = copy.deepcopy((previous, meta))
        built, after = build([entry("n", "politica", 1, time=200)], previous, meta)
        kept = built["articles"][1]
        bare = "Quattro stati fanno causa"
        self.assertEqual(kept, dict(old, new=False, title=bare, sources=[
            old["sources"][0], dict(old["sources"][1], title=bare)]))
        self.assertEqual(after["articles"][old["id"]], meta["articles"][old["id"]])
        self.assertEqual((previous, meta), before)  # what it is given is never changed

    def test_an_old_story_written_now_does_not_push_out_a_more_recent_one(self):
        previous, meta = build(entries("v", "politica", 15))
        built, after = build([entry("n", "politica", 1, time=5)], previous, meta)
        self.assertEqual(page(built, "politica"), ["v%d" % i for i in range(15)])
        lead, secondary, briefs = front(built)  # it is on no page, so not on the front either
        self.assertNotIn("n", [lead] + secondary + briefs)

    def test_at_the_same_time_the_written_come_first_then_the_order_of_arrival(self):
        previous, meta = build([entry("v%d" % i, "politica", 3 - i) for i in range(3)])
        built, _ = build([entry("n0", "politica", 3), entry("n1", "politica", 1)],
                         previous, meta, config=dict(CONFIG, theme_articles=4))
        self.assertEqual(page(built, "politica"), ["n0", "n1", "v0", "v1"])

    def test_a_story_takes_the_place_of_every_article_it_shares_an_address_with(self):
        previous, meta = build([
            entry("a", "politica", 1, urls=["https://a.example/1", "https://b.example/1"]),
            entry("b", "estero", 1, urls=["https://c.example/1"]),
            entry("c", "estero", 1, urls=["https://d.example/1"])])
        grown = entry("ab", "economia", 1, urls=["https://b.example/1", "https://c.example/1",
                                                 "https://e.example/1"])
        for before in (meta, old_shape(meta)):
            built, after = build([grown], previous, before)
            self.assertEqual(new(built), {"ab": True, "c": False})
            # its own addresses first, then those of the two it replaced, each once
            self.assertEqual(after["articles"][grown["key"][:12]],
                             {"urls": grown["urls"] + ["https://a.example/1"], "short": False,
                              "waiting": [], "base": 3})

    def test_half_of_a_replaced_article_does_not_come_back_as_a_new_story(self):
        a1, a2, n = "https://a.example/1", "https://a.example/2", "https://n.example/1"
        previous, meta = build([entry("a", "politica", 1, urls=[a1, a2])])
        for before in (meta, old_shape(meta)):
            # The sources of `a` are in two groups now, and one has something new.
            self.assertEqual(edition.classify([a2], before, 1)[0], "same")
            self.assertEqual(edition.classify([a1, n], before, 1)[0], "update")
            built, after = build([entry("grown", "politica", 1, urls=[a1, n])], previous, before)
            self.assertEqual(new(built), {"grown": True})
            self.assertEqual(edition.classify([a2], after, 1)[0], "same")

    def test_the_addresses_go_down_a_chain_of_editions(self):
        urls = ["https://a.example/%d" % i for i in range(4)]
        first = build([entry("one", "politica", 1, urls=urls[:2])])
        second = build([entry("two", "politica", 1, urls=urls[1:3])], *first)
        third, meta = build([entry("three", "politica", 1, urls=urls[2:])], *second)
        self.assertEqual(new(third), {"three": True})
        self.assertEqual(list(meta["articles"].values()),
                         [{"urls": [urls[2], urls[3], urls[1], urls[0]], "short": False,
                           "waiting": [], "base": 2}])
        self.assertEqual(edition.classify(urls, meta, 1)[0], "same")
        kept, after = build([], third, meta)  # kept, it still has them all
        self.assertEqual(after, meta)
        self.assertEqual(new(kept), {"three": False})

    def test_a_story_with_the_id_of_an_old_article_has_its_addresses_too(self):
        story = entry("a", "politica", 1)
        previous, _ = build([story])
        article_id = story["key"][:12]
        before = {"articles": {article_id: {"urls": ["https://old.example/1"], "short": True}}}
        _, after = build([story], previous, before)
        self.assertEqual(after["articles"], {article_id: {
            "urls": story["urls"] + ["https://old.example/1"], "short": False, "waiting": [],
            "base": 1}})

    def test_an_article_in_two_stories_leaves_the_first_what_neither_has(self):
        a1, a2, a3 = ("https://a.example/%d" % i for i in (1, 2, 3))
        n1, n2, n3, n4 = ("https://n.example/%d" % i for i in (1, 2, 3, 4))
        before = build([entry("a", "politica", 1, urls=[a1, a2, a3])])
        one = entry("one", "politica", 1, urls=[a1, n1])
        two = entry("two", "estero", 1, urls=[a2, n2])
        built, meta = build([one, two], *before)
        one_id, two_id = one["key"][:12], two["key"][:12]
        self.assertEqual({i: told["urls"] for i, told in meta["articles"].items()},
                         {one_id: [a1, n1, a3], two_id: [a2, n2]})
        self.assertEqual(edition.classify([a3], meta, 1), ("same", [one_id], []))
        self.assertEqual(edition.classify([a3, n4], meta, 1), ("update", [one_id], [n4]))

        later, _ = build([entry("later", "politica", 1, urls=[a3, n4])], built, meta)
        self.assertEqual(new(later), {"later": True, "two": False})

        # One goes on: Two, which has nothing to do with it any more, is not touched.
        grown = entry("grown", "politica", 1, urls=[a1, n1, n3])
        third, after = build([grown], built, meta)
        self.assertEqual(new(third), {"grown": True, "two": False})
        self.assertEqual({i: told["urls"] for i, told in after["articles"].items()},
                         {grown["key"][:12]: [a1, n1, n3, a3], two_id: [a2, n2]})

    def test_the_first_story_still_in_the_edition_is_the_one_that_inherits(self):
        a1, a2, a3 = ("https://a.example/%d" % i for i in (1, 2, 3))
        before = build([entry("a", "politica", 1, urls=[a1, a2, a3]),
                        entry("b", "politica", 1, time=900)])
        one = entry("one", "politica", 1, time=1, urls=[a1])  # the limit drops it
        two = entry("two", "estero", 1, urls=[a2])
        built, meta = build([one, two], *before, config=dict(CONFIG, theme_articles=1))
        self.assertEqual(new(built), {"b": False, "two": True})
        self.assertEqual(meta["articles"][two["key"][:12]]["urls"], [a2, a1, a3])

    def test_an_address_is_inherited_once_and_never_from_a_kept_article(self):
        # Only a meta `build` did not make gives one address to more than one article.
        a1, b1, shared, held = ("https://a.example/%s" % i for i in ("1", "2", "s", "h"))
        previous, _ = build([entry(name, "politica", 1) for name in "abc"])
        a, b, c = (article["id"] for article in previous["articles"])
        before = {"articles": {a: [a1, shared, held], b: [b1, shared], c: [held]}}
        one = entry("one", "politica", 1, urls=[a1])
        two = entry("two", "politica", 1, urls=[b1])
        built, meta = build([one, two], previous, before)
        self.assertEqual(new(built), {"one": True, "two": True, "c": False})
        self.assertEqual({i: told["urls"] for i, told in meta["articles"].items()},
                         {one["key"][:12]: [a1, shared], two["key"][:12]: [b1], c: [held]})

    def test_a_story_a_limit_drops_has_taken_its_place_all_the_same(self):
        previous, meta = build([entry("a", "politica", 1, time=2, urls=["https://a.example/1"]),
                                entry("b", "politica", 1, time=3)])
        story = entry("n", "politica", 1, time=1, urls=["https://a.example/1"])
        built, after = build([story], previous, meta, config=dict(CONFIG, theme_articles=1))
        self.assertEqual(new(built), {"b": False})
        self.assertEqual(set(edition.known(after)), {"https://example.org/b"})

    def test_a_story_is_as_recent_as_the_latest_article_it_replaces(self):
        previous, meta = build([entry("a", "politica", 1, time=50, urls=["https://a.example/1"]),
                                entry("b", "estero", 1, time=80, urls=["https://b.example/1"]),
                                entry("c", "politica", 1, time=60)])
        before = copy.deepcopy(previous)

        def time(of, *urls, themes=THEMES):
            story = entry("n", "politica", 1, time=of, urls=list(urls))
            built, _ = build([story], previous, meta, themes=themes)
            self.assertEqual(story["time"], of)
            return next(a["time"] for a in built["articles"] if a["title"] == "n")

        self.assertEqual(time(10, "https://a.example/1"), 50)
        self.assertEqual(time(10, "https://a.example/1", "https://b.example/1"), 80)
        self.assertEqual(time(90, "https://a.example/1", "https://b.example/1"), 90)
        self.assertEqual(time(10, "https://n.example/1"), 10)
        self.assertEqual(time(10, "https://b.example/1", themes=[t for t in THEMES
                                                                 if t["id"] != "estero"]), 10)
        self.assertEqual(previous, before)
        # So a newer story does not push out both.
        built, _ = build([entry("n", "politica", 1, time=10, urls=["https://a.example/1"]),
                          entry("m", "politica", 1, time=99)], previous, meta,
                         config=dict(CONFIG, theme_articles=3))
        self.assertEqual(page(built, "politica"), ["m", "c", "n"])

    def test_the_addresses_of_what_goes_away_by_itself_are_nobody_s(self):
        previous, meta = build([
            entry("gone", "estero", 1, urls=["https://a.example/1", "https://a.example/2"]),
            entry("old", "politica", 1, time=1), entry("recent", "politica", 1, time=2)])
        built, after = build([entry("n", "politica", 1, time=3, urls=["https://a.example/1"])],
                             previous, meta, config=dict(CONFIG, theme_articles=2),
                             themes=THEMES[:1])
        self.assertEqual(new(built), {"n": True, "recent": False})
        self.assertEqual(set(edition.known(after)),
                         {"https://a.example/1", "https://example.org/recent"})

    def test_a_story_left_out_takes_no_place(self):
        previous, meta = build([entry("a", "politica", 1, urls=["https://a.example/1"])])
        built, _ = build([entry("x", "sport", 1, urls=["https://a.example/1"])], previous, meta)
        self.assertEqual(new(built), {"a": False})

    def test_an_id_both_kept_and_written_is_the_written_one_once(self):
        previous, _ = build([entry("a", "politica", 1)])
        again = entry("a", "estero", 1)
        again["article"]["summary"] = "Riscritto."
        built, _ = build([again], previous, None)  # without a meta only the id tells
        self.assertEqual([(a["id"], a["theme"], a["summary"], a["new"])
                          for a in built["articles"]],
                         [(again["key"][:12], "estero", "Riscritto.", True)])

    def test_the_themes_are_those_of_now(self):
        previous, meta = build([entry("a", "politica", 1), entry("b", "estero", 1),
                                entry("c", "economia", 1)])
        themes = [{"id": "economia", "name": "Soldi"}, {"id": "scienza", "name": "Scienza"},
                  {"id": "politica", "name": "Politica"}]
        built, _ = build([], previous, meta, themes=themes)
        self.assertEqual(built["themes"], [{"id": "economia", "name": "Soldi"},
                                           {"id": "politica", "name": "Politica"}])
        self.assertEqual([a["title"] for a in built["articles"]], ["c", "a"])

    def test_without_an_edition_before_the_meta_counts_for_nothing(self):
        written = [entry("a", "politica", 1), entry("b", "estero", 2)]
        _, meta = build(written)
        self.assertEqual(build(written, None, meta), build(written))
        self.assertEqual(new(build(written, None, meta)[0]), {"a": True, "b": True})

    def test_nothing_before_and_nothing_written(self):
        built, meta = build([])
        self.assertEqual((built["articles"], built["pages"], front(built)),
                         ([], [], (None, [], [])))
        self.assertEqual(meta, {"articles": {}})

    def test_no_shape_of_the_meta_before_makes_it_fail(self):
        previous, meta = build([entry("a", "politica", 1, urls=["https://a.example/1"]),
                                entry("b", "estero", 1, urls=["https://b.example/1"])])
        a, b = (article["id"] for article in previous["articles"])
        story = entry("n", "politica", 1, urls=["https://a.example/1", "https://n.example/1"])
        for junk in (None, [], "x", 3, {}, {"articles": None}, {"articles": [a]},
                     {"articles": {}}, {"articles": {a: None, b: 3}},
                     {"articles": {a: "https://a.example/1", b: {}}},
                     {"articles": {a: {"urls": "https://a.example/1"}}},
                     {"articles": {a: {"urls": None, "short": "no"}}},
                     {"articles": {a: [None, 1, ["https://a.example/1"], {}]}}):
            with self.subTest(junk):
                # Nothing says what the story takes the place of: both articles stay.
                built, after = build([story], previous, junk)
                self.assertEqual(new(built), {"n": True, "a": False, "b": False})
                self.assertEqual(after["articles"][a],
                                 {"urls": [], "short": False, "waiting": [], "base": 0})
        for partial in ({"articles": {a: ["https://a.example/1", None], b: 3}},
                        {"articles": {a: {"urls": [7, "https://a.example/1"]}}}):
            with self.subTest(partial):  # what can be read of it counts
                self.assertEqual(new(build([story], previous, partial)[0]),
                                 {"n": True, "b": False})

    def test_the_front_page_is_filled_with_the_most_recent_of_the_kept(self):
        previous, meta = build(entries("p", "politica", 15, newest=9000)
                               + entries("e", "estero", 15, newest=8000))
        built, _ = build([entry("n1", "scienza", 3, time=1),
                          entry("n2", "politica", 1, time=2),  # the 16th of its theme: out
                          entry("n3", "scienza", 1, time=3, short=True)], previous, meta)
        self.assertEqual(front(built), ("n1", ["p%d" % i for i in range(6)],
                                        ["n3", "p6", "e0"]))
        built, _ = build([entry("n1", "scienza", 3), entry("n2", "economia", 1)],
                         previous, meta)
        self.assertEqual(front(built), ("n2", ["n1"] + ["p%d" % i for i in range(5)],
                                        ["p5", "e0"]))

    def test_a_kept_article_is_no_brief_of_a_theme_that_has_one_written_now(self):
        previous, meta = build(entries("p", "politica", 8) + entries("e", "estero", 3, newest=9))
        built, _ = build([entry("n1", "politica", 1), entry("n2", "politica", 5, short=True)],
                         previous, meta)
        self.assertEqual(front(built), ("n1", ["p%d" % i for i in range(6)], ["n2", "e0"]))

    def test_a_short_kept_article_is_a_brief_only(self):
        previous, meta = build([entry("a", "politica", 1, time=300, short=True),
                                entry("b", "estero", 1, time=200)])
        written = [entry("n", "scienza", 1, short=True)]
        built, after = build(written, previous, meta)
        self.assertEqual(front(built), ("b", [], ["n", "a"]))
        short = {a["title"]: after["articles"][a["id"]]["short"] for a in built["articles"]}
        self.assertEqual(short, {"a": True, "b": False, "n": True})
        # The older shape does not say it: not short.
        self.assertEqual(front(build(written, previous, old_shape(meta))[0]),
                         ("a", ["b"], ["n"]))

    def test_six_hundred_articles_at_most_the_most_recent(self):
        themes = [{"id": "t%d" % i, "name": "Tema %d" % i} for i in range(50)]
        stories = [entry("a%d" % i, "t%d" % (i % 50), 2, time=10000 - i) for i in range(700)]
        previous, meta = build(stories[350:], themes=themes)
        for before in ((None, None), (previous, meta)):
            written = stories[:350] if before[0] else stories
            built, _ = build(written, *before, themes=themes)
            self.assertEqual({a["title"] for a in built["articles"]},
                             {"a%d" % i for i in range(600)})

    def test_from_an_edition_made_under_the_older_limits(self):
        previous, meta = build(entries("p", "politica", 6) + entries("e", "estero", 6))
        ids = [article["id"] for article in previous["articles"]]
        previous["front"] = {"lead": ids[0], "secondary": ids[1:3], "briefs": ids[3:9]}
        # many briefs of one theme, as they were: the edition is good, and is grown from
        self.assertEqual(edition.validate(previous), (previous, None))
        story = entry("n", "estero", 1, time=20000,
                      urls=["https://example.org/e5", "https://n.example/1"])
        built, _ = build([story], previous, old_shape(meta))
        self.assertEqual(page(built, "estero"), ["n", "e0", "e1", "e2", "e3", "e4"])
        self.assertEqual(len(built["articles"]), 12)
        self.assertEqual(front(built), ("n", ["p0", "e0", "p1", "e1", "p2", "e2"], ["p3", "e3"]))


def old_shape(meta):
    """The same meta as editions had it before: the addresses alone."""
    return {"articles": {article_id: told["urls"]
                         for article_id, told in meta["articles"].items()}}


class KnownTest(unittest.TestCase):
    A, B = "aaaaaaaaaaaa", "bbbbbbbbbbbb"

    def test_both_shapes(self):
        expected = {"https://a.example/1": self.A, "https://a.example/2": self.A,
                    "https://b.example/1": self.B}
        meta = {"articles": {
            self.A: {"urls": ["https://a.example/1", "https://a.example/2"], "short": True},
            self.B: {"urls": ["https://b.example/1"], "short": False}}}
        self.assertEqual(edition.known(meta), expected)
        self.assertEqual(edition.known(old_shape(meta)), expected)

    def test_what_waits_is_not_what_an_article_is_made_from(self):
        meta = {"articles": {self.A: {"urls": ["https://a.example/1"], "short": False,
                                      "waiting": ["https://n.example/1"]},
                             self.B: ["https://b.example/1"]}}
        self.assertEqual(edition.made_from(meta), {"https://a.example/1", "https://b.example/1"})
        self.assertEqual(edition.made_from(None), set())

    def test_anything_else_is_nothing(self):
        for junk in (None, True, 3, "x", [], ["articles"], {}, {"articles": None},
                     {"articles": [self.A]}, {"articles": "x"}, {"articles": {self.A: None}},
                     {"articles": {self.A: "https://a.example/1"}},
                     {"articles": {self.A: {"urls": {"https://a.example/1": 1}}}},
                     {"articles": {self.A: [None, 3, ["https://a.example/1"]]}}):
            with self.subTest(junk):
                self.assertEqual(edition.known(junk), {})


def web(site, *numbers):
    """Addresses of a site: web("a", 1, 2) is a.example/1 and a.example/2."""
    return ["https://%s.example/%d" % (site, number) for number in numbers]


def told(urls, waiting=(), short=False, base=None):
    """An article's entry in the meta; all its addresses are its own, unless `base` says how
    many are."""
    return {"urls": list(urls), "short": short, "waiting": list(waiting),
            "base": len(urls) if base is None else base}


class WaitingTest(unittest.TestCase):
    """What the meta says of the addresses that came later and did not reach the threshold."""
    A, B = "aaaaaaaaaaaa", "bbbbbbbbbbbb"

    def test_a_waiting_address_is_known(self):
        meta = {"articles": {self.A: told(web("a", 1), web("n", 1)), self.B: told(web("b", 1))}}
        self.assertEqual(edition.known(meta), {"https://a.example/1": self.A,
                                               "https://n.example/1": self.A,
                                               "https://b.example/1": self.B})

    def test_remember_puts_them_after_those_that_waited(self):
        meta = {"articles": {self.A: told(web("a", 1), web("n", 1), short=True),
                             self.B: told(web("b", 1, 2, 3), base=2)}}
        before = copy.deepcopy(meta)
        self.assertEqual(edition.remember(meta, self.A, web("n", 3, 2)), {"articles": {
            self.A: told(web("a", 1), web("n", 1, 3, 2), short=True),
            self.B: told(web("b", 1, 2, 3), base=2)}})
        self.assertEqual(meta, before)

    def test_remember_keeps_each_address_once_and_in_one_article(self):
        meta = {"articles": {self.A: told(web("a", 1), web("n", 1)),
                             self.B: told(web("b", 1), web("m", 1))}}
        before = copy.deepcopy(meta)
        every = web("n", 1, 2, 2) + web("a", 1) + web("b", 1) + web("m", 1)
        # What an article has stays there, whichever list it is in and whichever comes first.
        self.assertEqual(edition.remember(meta, self.A, every), {"articles": {
            self.A: told(web("a", 1), web("n", 1, 2)), self.B: told(web("b", 1), web("m", 1))}})
        self.assertEqual(edition.remember(meta, self.B, every), {"articles": {
            self.A: told(web("a", 1), web("n", 1)),
            self.B: told(web("b", 1), web("m", 1) + web("n", 2))}})
        self.assertEqual(meta, before)

    def test_remember_in_a_meta_of_the_older_shapes(self):
        for entry in (web("a", 1), {"urls": web("a", 1), "short": False}):
            self.assertEqual(edition.remember({"articles": {self.A: entry}}, self.A, web("n", 1)),
                             {"articles": {self.A: told(web("a", 1), web("n", 1))}})

    def test_junk_in_waiting_is_passed_over(self):
        for junk in (None, 3, "https://n.example/1", {"https://n.example/1": 1}, [None, 3, []]):
            with self.subTest(junk):
                meta = {"articles": {self.A: {"urls": web("a", 1), "short": True,
                                              "waiting": junk}}}
                self.assertEqual(edition.known(meta), {"https://a.example/1": self.A})
                self.assertEqual(edition.classify(web("a", 1), meta, 35), ("same", [self.A], []))

    def test_an_address_some_article_is_made_from_does_not_wait(self):
        # Only a meta `build` did not make says so. B's comes after: the order is no matter.
        meta = {"articles": {self.A: told(web("a", 1, 2), web("b", 1) + web("a", 1)),
                             self.B: told(web("b", 1))}}
        self.assertEqual(edition.known(meta)["https://b.example/1"], self.B)
        self.assertEqual(edition.classify(web("b", 1) + web("n", 1), meta, 35),
                         ("update", [self.B], web("n", 1)))


class ClassifyTest(unittest.TestCase):
    A, B = "aaaaaaaaaaaa", "bbbbbbbbbbbb"

    def meta(self, count, waiting=()):
        """The meta of an edition with A, made from `count` sources, and B, from one."""
        return {"articles": {self.A: told(web("a", *range(count)), waiting),
                             self.B: told(web("b", 1))}}

    def test_how_many_new_sources_are_enough(self):
        for base, needed in enumerate((1, 1, 2, 2, 2, 3, 3, 3, 4, 4), 1):
            with self.subTest(base):
                self.assertFalse(edition.enough(needed - 1, base, 35))
                self.assertTrue(edition.enough(needed, base, 35))
        for fresh, base, percent in ((7, 20, 35), (1, 100, 1), (7, 7, 100)):  # to the digit
            with self.subTest(fresh=fresh, base=base, percent=percent):
                self.assertTrue(edition.enough(fresh, base, percent))
                self.assertFalse(edition.enough(fresh - 1, base, percent))
                self.assertFalse(edition.enough(fresh, base + 1, percent))

    def test_no_new_source_is_never_enough(self):
        for percent in (1, 35, 100):
            for base in (1, 2, 7, 1000):
                self.assertFalse(edition.enough(0, base, percent), (base, percent))

    def test_below_the_threshold_they_wait_and_from_there_it_is_an_update(self):
        for base, fresh, verdict in ((7, 2, "waiting"), (7, 3, "update"), (1, 1, "update"),
                                     (2, 1, "update"), (3, 1, "waiting"), (3, 2, "update")):
            with self.subTest(base=base, fresh=fresh):
                new = web("n", *range(fresh))
                # One old source is enough to say which article the story is about.
                self.assertEqual(edition.classify(web("a", 0) + new, self.meta(base), 35),
                                 (verdict, [self.A], new))

    def test_those_that_waited_count_though_the_story_has_them_no_more(self):
        meta = self.meta(7, web("n", 1))
        self.assertEqual(edition.classify(web("a", 0) + web("n", 3), meta, 35),
                         ("waiting", [self.A], web("n", 3)))
        self.assertEqual(edition.classify(web("a", 0) + web("n", 3, 4), meta, 35),
                         ("update", [self.A], web("n", 3, 4)))

    def test_one_that_waited_is_counted_once(self):
        meta = self.meta(7, web("n", 1))
        self.assertEqual(edition.classify(web("a", 0) + web("n", 1, 2, 2), meta, 35),
                         ("waiting", [self.A], web("n", 2)))

    def test_a_story_of_waiting_addresses_alone_is_nothing_new(self):
        meta = self.meta(9, web("n", 1, 2))  # nine want four
        for urls in (web("n", 1), web("n", 1, 2), web("n", 2) + web("a", 0)):
            self.assertEqual(edition.classify(urls, meta, 35), ("same", [self.A], []))
        # Beside one nobody knows it is still about that article.
        self.assertEqual(edition.classify(web("n", 1, 5), meta, 35),
                         ("waiting", [self.A], web("n", 5)))

    def test_no_new_address_is_the_same_however_grouped(self):
        meta = self.meta(3)
        for urls in (web("a", 1), web("a", 0, 1, 2), web("a", 2) + web("b", 1)):
            self.assertEqual(edition.classify(urls, meta, 35)[0::2], ("same", []))
        self.assertEqual(edition.classify([], meta, 35), ("same", [], []))

    def test_enough_waiting_is_an_update_if_the_story_has_one_of_them(self):
        # As after a story that could not be written: it is tried again.
        meta = self.meta(7, web("n", 1, 2, 3))
        self.assertEqual(edition.classify(web("a", 0) + web("n", 1), meta, 35),
                         ("update", [self.A], []))
        # With nothing but what the article is made from there is nothing to write it with.
        self.assertEqual(edition.classify(web("a", 0, 1), meta, 35), ("same", [self.A], []))

    def test_a_story_about_two_articles(self):
        meta = {"articles": {self.A: told(web("a", 1, 2, 3), web("n", 1)),
                             self.B: told(web("b", *range(1, 7)), web("m", 1))}}
        # 9 sources, which want four, and 2 waiting: one more is three, two more are four.
        two = web("a", 1) + web("b", 1, 2)
        self.assertEqual(edition.classify(two + web("x", 1), meta, 35),
                         ("waiting", [self.B, self.A], web("x", 1)))
        self.assertEqual(edition.classify(two + web("x", 1, 2), meta, 35),
                         ("update", [self.B, self.A], web("x", 1, 2)))
        # As many of each: the first in the edition, whatever the order in the story. One
        # that waits says what the story is about as the others do.
        self.assertEqual(edition.classify(web("b", 1) + web("a", 1) + web("x", 1), meta, 35)[1],
                         [self.A, self.B])
        self.assertEqual(edition.classify(web("a", 1) + web("b", 1) + web("m", 1), meta, 35)[1],
                         [self.B, self.A])

    def test_what_an_article_inherited_does_not_weigh(self):
        for base, needed in ((11, 4), (5, 2), (1, 1)):
            meta = {"articles": {self.A: told(web("a", *range(11)), base=base)}}
            for fresh, verdict in ((needed - 1, "waiting"), (needed, "update")):
                with self.subTest(base=base, fresh=fresh):
                    new = web("n", *range(fresh))
                    if new:  # with any of the eleven, its own or not: none of them is new
                        self.assertEqual(
                            edition.classify(web("a", *range(11)) + new, meta, 35),
                            (verdict, [self.A], new))
            self.assertEqual(edition.classify(web("a", 10), meta, 35), ("same", [self.A], []))

    def test_the_own_sources_of_two_articles_are_added_up(self):
        meta = {"articles": {self.A: told(web("a", *range(11)), web("n", 1), base=5),
                             self.B: told(web("b", *range(6)), base=2)}}
        # 5 and 2 are seven, which want three: one waits, so two more.
        two = web("a", 10) + web("b", 5, 4)
        self.assertEqual(edition.classify(two + web("x", 1), meta, 35),
                         ("waiting", [self.B, self.A], web("x", 1)))
        self.assertEqual(edition.classify(two + web("x", 1, 2), meta, 35),
                         ("update", [self.B, self.A], web("x", 1, 2)))

    def test_a_base_that_is_no_sound_number_is_all_the_addresses(self):
        for junk in (None, 0, -1, 8, 10 ** 30, True, 2.0, "2", [2], {}, float("nan")):
            with self.subTest(junk):
                meta = {"articles": {self.A: dict(told(web("a", *range(7))), base=junk)}}
                for fresh, verdict in ((2, "waiting"), (3, "update")):
                    new = web("n", *range(fresh))
                    self.assertEqual(edition.classify(web("a", 0) + new, meta, 35),
                                     (verdict, [self.A], new))
                self.assertEqual(edition.remember(meta, self.A, []),
                                 {"articles": {self.A: told(web("a", *range(7)))}})
        # An address said twice, and what is no address, is not one more.
        meta = {"articles": {self.A: {"urls": [*web("a", 1, 2, 1), None], "short": False,
                                      "base": 3}}}
        self.assertEqual(edition.remember(meta, self.A, []),
                         {"articles": {self.A: told(web("a", 1, 2))}})

    def test_only_unknown_addresses_are_a_new_story(self):
        self.assertEqual(edition.classify(web("n", 1, 2, 1), self.meta(3), 35),
                         ("new", [], web("n", 1, 2)))
        for nothing in (None, {}, [], {"articles": None}, {"articles": {}}):
            self.assertEqual(edition.classify(web("a", 1), nothing, 35), ("new", [], web("a", 1)))

    def test_percent_one_and_a_hundred(self):
        for fresh, verdict in ((6, "waiting"), (7, "update")):  # as many as it had
            story = web("a", 0) + web("n", *range(fresh))
            self.assertEqual(edition.classify(story, self.meta(7), 100)[0], verdict)
        self.assertEqual(edition.classify(web("a", 0) + web("n", 1), self.meta(7), 1)[0],
                         "update")

    def test_a_meta_of_either_older_shape(self):
        meta = self.meta(7)
        for entries in ({i: entry["urls"] for i, entry in meta["articles"].items()},
                        {i: {"urls": entry["urls"], "short": False}
                         for i, entry in meta["articles"].items()}):
            for fresh, verdict in ((2, "waiting"), (3, "update")):
                new = web("n", *range(fresh))
                self.assertEqual(edition.classify(web("a", 0) + new, {"articles": entries}, 35),
                                 (verdict, [self.A], new))


class RunsTest(unittest.TestCase):
    """Several runs, one after the other, each from what the one before left."""

    def setUp(self):
        self.edition, self.meta = None, None

    def run_once(self, *stories, fail=(), config=CONFIG):
        """A run as the pipeline makes it: what each story is (its title: the verdict). Those
        in `fail` could not be written."""
        meta, verdicts, write = self.meta, {}, []
        for story in stories:
            name = story["article"]["title"]
            verdict, ids, unknown = edition.classify(story["urls"], meta, 35)
            verdicts[name] = verdict
            if verdict == "waiting" or (verdict == "update" and name in fail):
                meta = edition.remember(meta, ids[0], unknown)
            elif verdict != "same" and name not in fail:
                write.append(story)
        if write:
            self.edition, meta = build(write, self.edition, meta, config)
        self.meta = json.loads(json.dumps(meta))
        return verdicts

    def told(self):
        """{title: (the addresses it is made from, those that wait)}, both sorted."""
        about = {a["id"]: a["title"] for a in self.edition["articles"]}
        return {about[i]: (sorted(entry["urls"]), sorted(entry["waiting"]))
                for i, entry in self.meta["articles"].items()}

    def story(self, name, *urls, theme="politica", **more):
        return entry(name, theme, 1, urls=[url for some in urls for url in some], **more)

    def test_two_now_and_two_later_make_four(self):
        self.run_once(self.story("old", web("a", *range(7))))
        before = self.edition
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1, 2))),
                         {"s": "waiting"})
        self.assertIs(self.edition, before)
        self.assertEqual(self.told(), {"old": (web("a", *range(7)), web("n", 1, 2))})
        # The first two are in no feed any more.
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 3, 4))),
                         {"s": "update"})
        # Those the story was not given are its own all the same: the count starts again.
        self.assertEqual(self.told(), {"s": (web("a", *range(7)) + web("n", 1, 2, 3, 4), [])})
        (entry,) = self.meta["articles"].values()  # its own first, then what it inherits
        self.assertEqual(entry["urls"], web("a", 1) + web("n", 3, 4)
                         + web("a", 0, 2, 3, 4, 5, 6) + web("n", 1, 2))
        # Of the eleven three are its own: the first two are nothing new, though they do not
        # weigh; one more waits, and with another they are enough.
        self.assertEqual(entry["base"], 3)
        self.assertEqual(self.run_once(self.story("t", web("n", 1, 2))), {"t": "same"})
        self.assertEqual(self.run_once(self.story("t", web("n", 1), web("x", 1))),
                         {"t": "waiting"})
        self.assertEqual(self.run_once(self.story("t", web("n", 1), web("x", 2))),
                         {"t": "update"})

    def test_the_next_count_is_of_the_story_as_it_was_given(self):
        for given, base, needed in ((web("a", *range(7)), 11, 4), (web("a", 0), 5, 2)):
            with self.subTest(base):
                self.setUp()
                self.run_once(self.story("old", web("a", *range(7))))
                self.assertEqual(self.run_once(self.story("s", given, web("n", 1, 2, 3, 4))),
                                 {"s": "update"})
                (entry,) = self.meta["articles"].values()
                self.assertEqual((len(entry["urls"]), entry["base"]), (11, base))
                # Kept in an edition made for something else, it stays as it is.
                self.run_once(self.story("b", web("b", 1)))
                self.assertIn(entry, self.meta["articles"].values())
                more = web("x", *range(needed))
                self.assertEqual(self.run_once(self.story("t", web("n", 1), more[:-1])),
                                 {"t": "waiting"})
                self.assertEqual(self.run_once(self.story("t", web("n", 1), more[-1:])),
                                 {"t": "update"})

    def test_a_story_that_goes_on_for_days_never_needs_more_sources(self):
        # At each run the feeds have the last sources of the article and what came after them:
        # five in all, which want two new ones however many the article has gathered.
        self.run_once(self.story("0", web("n", *range(5))))
        for turn in range(1, 8):
            count = 3 + 2 * turn  # those it has
            self.assertEqual(
                self.run_once(self.story(str(turn), web("n", *range(count - 3, count + 1)))),
                {str(turn): "waiting"})
            self.assertEqual(
                self.run_once(self.story(str(turn), web("n", *range(count - 3, count + 2)))),
                {str(turn): "update"})
            (entry,) = self.meta["articles"].values()
            self.assertEqual((entry["base"], len(entry["urls"])), (5, count + 2))

    def test_the_same_sources_at_every_run_are_counted_once(self):
        self.run_once(self.story("old", web("a", *range(10))))  # ten want four
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1, 2, 3))),
                         {"s": "waiting"})
        meta = self.meta
        for stories in ([self.story("s", web("a", 1), web("n", 1, 2, 3))],  # together
                        [self.story("s", web("n", 1, 2, 3))],  # without the old ones
                        [self.story("s", web("n", 3)), self.story("t", web("n", 1, 2))],
                        [self.story("s", web("a", *range(10)))]):
            self.assertEqual(set(self.run_once(*stories).values()), {"same"})
            self.assertEqual(self.meta, meta)
        self.assertEqual(self.run_once(self.story("s", web("n", 1, 4))), {"s": "update"})
        self.assertEqual(self.told(), {"s": (web("a", *range(10)) + web("n", 1, 2, 3, 4), [])})

    def test_the_count_starts_again_from_the_article_written(self):
        self.run_once(self.story("old", web("a", 1, 2, 3)))
        self.run_once(self.story("s", web("a", 1), web("n", 1)))
        self.assertEqual(self.run_once(self.story("s", web("a", 1, 2, 3), web("n", 1, 2))),
                         {"s": "update"})
        self.assertEqual(self.told(), {"s": (web("a", 1, 2, 3) + web("n", 1, 2), [])})
        # It is made from five now: one is not enough, two are.
        self.assertEqual(self.run_once(self.story("t", web("n", 1, 2, 3))), {"t": "waiting"})
        self.assertEqual(self.run_once(self.story("t", web("n", 1, 4))), {"t": "update"})

    def test_two_stories_of_one_run_about_the_same_article_add_up(self):
        self.run_once(self.story("old", web("a", *range(7))))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1, 2)),
                                       self.story("t", web("a", 2), web("n", 3))),
                         {"s": "waiting", "t": "update"})
        self.assertEqual(self.told(), {"t": (web("a", *range(7)) + web("n", 1, 2, 3), [])})

    def test_what_waits_passes_to_a_story_written_in_the_same_run(self):
        self.run_once(self.story("old", web("a", *range(7))))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1, 2, 3, 4)),
                                       self.story("t", web("a", 2), web("m", 1))),
                         {"s": "update", "t": "waiting"})
        self.assertEqual(self.told(), {"s": (web("a", *range(7)) + web("m", 1)
                                             + web("n", 1, 2, 3, 4), [])})
        self.assertEqual(self.run_once(self.story("m", web("m", 1))), {"m": "same"})

    def test_a_story_with_only_a_waiting_address_takes_the_place_of_its_article(self):
        self.run_once(self.story("old", web("a", 1, 2, 3), time=1), self.story("b", web("b", 1)))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1))),
                         {"s": "waiting"})
        self.assertEqual(self.run_once(self.story("s", web("n", 1, 2))), {"s": "update"})
        self.assertEqual(self.told(), {"s": (web("a", 1, 2, 3) + web("n", 1, 2), []),
                                       "b": (web("b", 1), [])})

    def test_two_heirs_share_nothing_that_waits(self):
        self.run_once(self.story("old", web("a", *range(7))))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1, 2))),
                         {"s": "waiting"})
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("m", 1, 2)),
                                       self.story("t", web("a", 2), web("n", 2), web("x", 1, 2))),
                         {"s": "update", "t": "update"})
        self.assertEqual(self.told(), {
            "s": (web("a", 0, 1, 3, 4, 5, 6) + web("m", 1, 2) + web("n", 1), []),
            "t": (web("a", 2) + web("n", 2) + web("x", 1, 2), [])})

    def test_two_articles_in_one(self):
        # Three and six are nine, which want four.
        b = web("b", *range(1, 7))
        self.run_once(self.story("a", web("a", 1, 2, 3)), self.story("b", b))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1)),
                                       self.story("t", web("b", 1), web("m", 1))),
                         {"s": "waiting", "t": "waiting"})
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("b", 1, 2), web("x", 1))),
                         {"s": "waiting"})
        self.assertEqual(self.told(), {"a": (web("a", 1, 2, 3), web("n", 1)),
                                       "b": (b, web("m", 1) + web("x", 1))})
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("b", 1), web("x", 2))),
                         {"s": "update"})
        self.assertEqual(self.told(), {"s": (web("a", 1, 2, 3) + b + web("m", 1) + web("n", 1)
                                             + web("x", 1, 2), [])})

    def test_an_update_that_could_not_be_written_is_tried_again(self):
        self.run_once(self.story("old", web("a", *range(7))))
        grown = self.story("s", web("a", 1), web("n", 1, 2, 3, 4))
        self.assertEqual(self.run_once(grown, fail=["s"]), {"s": "update"})
        self.assertEqual(self.told(), {"old": (web("a", *range(7)), web("n", 1, 2, 3, 4))})
        self.assertEqual(self.run_once(self.story("o", web("a", 1, 2))), {"o": "same"})
        self.assertEqual(self.run_once(grown), {"s": "update"})
        self.assertEqual(self.told(), {"s": (web("a", *range(7)) + web("n", 1, 2, 3, 4), [])})

    def test_what_waits_goes_when_its_article_does(self):
        self.run_once(self.story("old", web("a", 1, 2, 3), time=1))
        self.assertEqual(self.run_once(self.story("s", web("a", 1), web("n", 1))),
                         {"s": "waiting"})
        self.run_once(self.story("b", web("b", 1), time=2), config=dict(CONFIG, theme_articles=1))
        self.assertEqual(self.told(), {"b": (web("b", 1), [])})

    def test_no_address_is_lost_or_in_two_articles_whatever_the_groups(self):
        for seed in range(150):
            chance = random.Random(seed)
            self.setUp()
            for turn in range(10):
                # The feeds of now: a window that moves on, in groups made anew each time.
                urls = web("a", *range(turn * 4, turn * 4 + 16))
                chance.shuffle(urls)
                stories = []
                while urls:
                    size = chance.randint(1, 6)
                    stories.append(self.story("%d-%d" % (turn, len(stories)), urls[:size]))
                    urls = urls[size:]
                before = edition.known(self.meta)
                fail = {"%d-%d" % (turn, i) for i in range(16) if chance.random() < 0.2}
                verdicts = self.run_once(*stories, fail=fail, config=dict(CONFIG,
                                                                          theme_articles=600))
                with self.subTest(seed=seed, turn=turn):
                    articles = (self.meta or {"articles": {}})["articles"].values()
                    placed = [url for told in articles for url in told["urls"] + told["waiting"]]
                    self.assertEqual(len(placed), len(set(placed)))
                    self.assertLessEqual(set(before), set(placed))
                    for story in stories:
                        verdict = verdicts[story["article"]["title"]]
                        self.assertEqual(verdict == "new", not set(story["urls"]) & set(before))
                        if verdict != "new" or story["article"]["title"] not in fail:
                            self.assertLessEqual(set(story["urls"]), set(placed))


def good():
    built, _ = build([entry("a", "politica", 1), entry("b", "estero", 2, photo=False),
                      entry("c", "politica", 3, short=True)])
    return built


class ValidateTest(unittest.TestCase):
    def refused(self, obj):
        before = copy.deepcopy(obj)
        out, why = edition.validate(obj)
        self.assertIsNone(out)
        self.assertIsInstance(why, str)
        self.assertEqual(repr(obj), repr(before))  # never changed (repr: NaN != NaN)
        return why

    def changed(self, fn):
        obj = good()
        fn(obj)
        return self.refused(obj)

    def test_good_edition(self):
        obj = good()
        self.assertEqual(edition.validate(obj), (obj, None))

    def test_id_in_front_that_does_not_exist(self):
        why = self.changed(lambda e: e["front"].__setitem__("lead", "ffffffffffff"))
        self.assertEqual(why, "front.lead")
        self.changed(lambda e: e["front"]["secondary"].append("ffffffffffff"))
        self.changed(lambda e: e["front"]["briefs"].append("ffffffffffff"))

    def test_six_secondaries_at_most(self):
        obj, _ = build(entries("n", "politica", 8))
        self.assertEqual(len(obj["front"]["secondary"]), 6)
        obj["front"]["secondary"].append(obj["front"]["briefs"].pop())
        self.assertEqual(self.refused(obj), "front.secondary")

    def test_six_hundred_articles_at_most(self):
        obj, _ = build(entries("n", "politica", 600), config=dict(CONFIG, theme_articles=700))
        self.assertEqual(len(obj["articles"]), 600)
        obj["articles"].append(dict(obj["articles"][0], id="ffffffffffff"))
        obj["pages"][0]["articles"].append("ffffffffffff")
        self.assertEqual(self.refused(obj), "articles")

    def test_types_are_strict(self):
        art = lambda e: e["articles"][0]  # noqa: E731
        cases = [
            lambda e: e.__setitem__("v", True),
            lambda e: e.__setitem__("v", 2),
            lambda e: e.__setitem__("v", 1.0),
            lambda e: e.__setitem__("made", True),
            lambda e: e.__setitem__("made", float("nan")),
            lambda e: e.__setitem__("made", 1797312600.5),
            lambda e: e.__setitem__("made", -1),
            lambda e: e.__setitem__("made", 2 ** 60),
            lambda e: e.__setitem__("id", "2026-12-15-063"),
            lambda e: e.__setitem__("id", "../2026-12-15"),
            lambda e: e.__setitem__("kind", "night"),
            lambda e: e.__setitem__("kind", ["morning"]),
            lambda e: e.__setitem__("extra", 1),
            lambda e: e.pop("pages"),
            lambda e: art(e).__setitem__("id", "ABCDEF123456"),
            lambda e: art(e).__setitem__("id", "abc"),
            lambda e: art(e).__setitem__("time", True),
            lambda e: art(e).__setitem__("time", float("inf")),
            lambda e: art(e).__setitem__("new", 1),
            lambda e: art(e).__setitem__("written", "true"),
            lambda e: art(e).__setitem__("title", ""),
            lambda e: art(e).__setitem__("title", "a\ud800b"),
            lambda e: art(e).__setitem__("summary", "una\nriga"),
            lambda e: art(e).__setitem__("paragraphs", []),
            lambda e: art(e).__setitem__("paragraphs", "testo"),
            lambda e: art(e).__setitem__("paragraphs", ["ok", 3]),
            lambda e: art(e).__setitem__("sources", []),
            lambda e: art(e).__setitem__("sources", [{"outlet": "", "title": "x"}]),
            lambda e: art(e).__setitem__("sources", [{"outlet": "x"}]),
            lambda e: art(e)["photo"].__setitem__("file", "../../etc/passwd"),
            lambda e: art(e)["photo"].__setitem__("file", "0a1b2c3d4e5f.png"),
            lambda e: art(e)["photo"].__setitem__("w", 0),
            lambda e: art(e)["photo"].__setitem__("h", True),
            lambda e: art(e)["photo"].__setitem__("caption", 3),
            lambda e: art(e)["photo"].pop("credit"),
            lambda e: art(e).__setitem__("photo", None),
            lambda e: art(e).__setitem__("theme", "estero"),
            lambda e: art(e).__setitem__("theme", "sport"),
            lambda e: e["articles"].append(copy.deepcopy(art(e))),
            lambda e: e["themes"].append({"id": "scienza", "name": "Scienza"}),
            lambda e: e["themes"].reverse(),
            lambda e: e["themes"][0].__setitem__("name", ""),
            lambda e: e["themes"][0].__setitem__("id", "Politica!"),
            lambda e: e["pages"].reverse(),
            lambda e: e["pages"][0]["articles"].append(e["pages"][0]["articles"][0]),
            lambda e: e["pages"][1]["articles"].append(e["pages"][0]["articles"][0]),
            lambda e: e["pages"][0]["articles"].pop(),
            lambda e: e["front"]["secondary"].append(e["front"]["lead"]),
            lambda e: e["front"].__setitem__("secondary", e["front"]["secondary"] * 3),
            lambda e: e["front"].__setitem__("briefs", None),
            lambda e: e["front"].__setitem__("lead", ["x"]),
            lambda e: e["front"].__setitem__("lead", {"x": 1}),
        ]
        for i, fn in enumerate(cases):
            with self.subTest(i):
                self.changed(fn)

    def test_never_raises_on_any_json_value(self):
        junk = [None, True, False, 0, -1, 1.5, float("nan"), "", "x", "\ud800", [], [None],
                {}, {"x": []}, [[[]]], {"a": {"b": {}}}]
        for value in junk:
            self.refused(value)
        obj = good()
        paths = [(), ("front",), ("pages",), ("themes",), ("articles",), ("articles", 0),
                 ("articles", 0, "photo"), ("articles", 0, "sources"),
                 ("articles", 0, "sources", 0), ("articles", 0, "paragraphs"),
                 ("pages", 0), ("pages", 0, "articles"), ("themes", 0)]
        for path in paths:
            parent = obj
            for step in path:
                parent = parent[step]
            names = list(parent) if isinstance(parent, dict) else range(len(parent))
            for name in names:
                for value in junk:
                    broken = copy.deepcopy(obj)
                    target = broken
                    for step in path:
                        target = target[step]
                    target[name] = value
                    with self.subTest(path=path, name=name, value=value):
                        out, why = edition.validate(broken)  # must not raise
                        self.assertTrue(out is broken or isinstance(why, str))

    def test_dumps_refuses_what_a_strict_parser_cannot_read(self):
        obj = good()
        obj["made"] = float("nan")
        with self.assertRaises(ValueError):
            edition.dumps(obj)


# The example edition: what the reader app (part 2) is developed and tested against.
GOLDEN_THEMES = [
    {"id": "politica", "name": "Politica"}, {"id": "estero", "name": "Estero"},
    {"id": "cronaca", "name": "Cronaca"}, {"id": "economia", "name": "Economia"},
    {"id": "tecnologia", "name": "Tecnologia"}, {"id": "scienza", "name": "Scienza"},
    {"id": "spazio", "name": "Spazio"}, {"id": "formula-1", "name": "Formula 1"},
]

GOLDEN_STORIES = [
    ("politica", 1, False, 1797300000, ["https://esempio-uno.it/politica/legge-bilancio",
                                               "https://esempio-due.it/legge-di-bilancio"],
     [("Il Post", "Approvata alla Camera la legge di bilancio"),
      ("ANSA", "Manovra, via libera della Camera con 201 sì")],
     "La Camera approva la legge di bilancio, ora tocca al Senato",
     "Il testo è passato con 201 voti favorevoli e 112 contrari. Il Senato dovrà approvarlo "
     "senza modifiche entro la fine del mese.",
     ["La Camera dei deputati ha approvato nella notte la legge di bilancio per il 2027, con "
      "201 voti favorevoli, 112 contrari e 4 astenuti. Il voto è arrivato dopo tre giorni di "
      "discussione in aula e due voti di fiducia chiesti dal governo.",
      "Il testo passa ora al Senato, che dovrà approvarlo senza modifiche entro il 31 "
      "dicembre per evitare l'esercizio provvisorio. La manovra vale complessivamente circa "
      "28 miliardi di euro.",
      "Tra le misure principali ci sono la conferma del taglio del cuneo fiscale per i "
      "redditi più bassi, un fondo per la sanità aumentato di 2 miliardi e nuove regole per "
      "le pensioni anticipate."]),
    ("politica", 3, True, 1797290000, ["https://esempio-uno.it/politica/comuni"],
     [("Il Post", "Nuove regole per i piccoli comuni")],
     "Nuove regole per le fusioni tra piccoli comuni",
     "Una proposta di legge prevede incentivi per i comuni sotto i mille abitanti che "
     "decidono di unirsi.",
     ["Una proposta di legge presentata in commissione prevede incentivi economici per i "
      "comuni con meno di mille abitanti che decidono di unirsi a un comune vicino."]),
    ("estero", 1, False, 1797305000, ["https://example-news.com/world/summit-climate",
                                            "https://esempio-tre.it/esteri/vertice-clima"],
     [("Reuters", "Climate summit ends with agreement on adaptation fund"),
      ("Corriere della Sera", "Clima, accordo al vertice sul fondo per l'adattamento")],
     "Il vertice sul clima si chiude con un accordo sul fondo per l'adattamento",
     "I paesi partecipanti hanno concordato un fondo da 40 miliardi di dollari l'anno per i "
     "paesi più esposti.",
     ["Il vertice delle Nazioni Unite sul clima si è chiuso ieri sera con un accordo sul "
      "fondo per l'adattamento: i paesi più ricchi si impegnano a versare 40 miliardi di "
      "dollari l'anno, a partire dal 2028, ai paesi più esposti agli effetti del "
      "riscaldamento globale.",
      "Non c'è invece un accordo sull'abbandono dei combustibili fossili, che diversi paesi "
      "europei chiedevano di inserire nel testo finale. Le delegazioni torneranno a "
      "discuterne nella prossima sessione, prevista a giugno."]),
    ("estero", 2, False, 1797200000, ["https://example-news.com/world/elections-chile"],
     [("Reuters", "Chile holds runoff vote")],
     "In Cile si vota per il ballottaggio delle presidenziali",
     "Gli elettori scelgono tra i due candidati arrivati in testa al primo turno; i "
     "risultati sono attesi in serata.",
     ["In Cile si vota oggi per il ballottaggio delle elezioni presidenziali. I seggi "
      "resteranno aperti fino alle 18 ora locale e i primi risultati sono attesi in serata.",
      "Al primo turno nessuno dei candidati aveva superato il 50 per cento dei voti."]),
    ("economia", 2, False, 1797295000, ["https://esempio-due.it/economia/inflazione"],
     [("ANSA", "Istat, a novembre inflazione all'1,4 per cento")],
     "L'inflazione di novembre scende all'1,4 per cento",
     "Secondo la stima preliminare dell'Istat i prezzi sono saliti meno che a ottobre, "
     "soprattutto per il calo dell'energia.",
     ["Secondo la stima preliminare dell'Istat, a novembre i prezzi al consumo sono "
      "aumentati dell'1,4 per cento rispetto a un anno prima, contro l'1,7 per cento di "
      "ottobre.",
      "Il rallentamento si deve soprattutto ai prezzi dell'energia, scesi del 3,2 per cento "
      "su base annua, mentre gli alimentari sono aumentati del 2,1 per cento."]),
    ("scienza", 2, False, 1797280000, ["https://example-science.org/news/glacier-study"],
     [("Nature", "Alpine glaciers lost a tenth of their volume in two years")],
     "I ghiacciai alpini hanno perso un decimo del volume in due anni",
     "Uno studio basato su misure satellitari stima la perdita tra il 2024 e il 2026.",
     ["Uno studio pubblicato questa settimana stima che i ghiacciai delle Alpi abbiano perso "
      "circa il 10 per cento del loro volume tra il 2024 e il 2026, secondo misure fatte "
      "con i satelliti.",
      "Gli autori indicano come cause principali le estati molto calde e la scarsità di "
      "neve negli inverni dello stesso periodo."]),
    ("scienza", 3, False, 1797270000, ["https://esempio-quattro.it/spazio/lancio"],
     [("ESA", "Lanciato il nuovo satellite per l'osservazione degli oceani")],
     "Lanciato il satellite europeo per lo studio degli oceani",
     "Il satellite misurerà la temperatura e l'altezza della superficie del mare per almeno "
     "sette anni.",
     ["Il nuovo satellite dell'Agenzia spaziale europea per lo studio degli oceani è stato "
      "lanciato ieri dalla Guyana francese. Misurerà la temperatura e l'altezza della "
      "superficie del mare per almeno sette anni."]),
    ("economia", 3, False, 1797302000, ["https://news.example/economia/biglietto-unico"],
     [("Il Post", "Il biglietto unico per i treni regionali")],
     "Un biglietto unico per i treni regionali dal prossimo autunno",
     "Varrà in tutte le regioni e su tutte le compagnie; il prezzo dipenderà solo dalla "
     "distanza.",
     ["Dal prossimo autunno per i treni regionali ci sarà un biglietto unico, valido in tutte "
      "le regioni e su tutte le compagnie. Il prezzo dipenderà solo dalla distanza.",
      "Le associazioni dei pendolari parlano di «un primo passo», ma chiedono che valga anche "
      "per gli abbonamenti."]),
    ("scienza", 2, False, 1797285000, ["https://news.example/scienza/orchidea"],
     [("Nature", "A new orchid species from Sardinia")],
     "Trovata in Sardegna una nuova specie di orchidea",
     "Cresce in due sole valli: i ricercatori ne hanno contate meno di trecento piante.",
     ["Un gruppo di ricercatori ha descritto una nuova specie di orchidea, trovata in due "
      "valli della Sardegna. Le piante contate finora sono meno di trecento.",
      "Fiorisce per una decina di giorni all'anno: è uno dei motivi per cui nessuno l'aveva "
      "notata prima."]),
]
GOLDEN_NO_PHOTO = 3  # the stories, by place in GOLDEN_STORIES, without a photo
GOLDEN_NOT_WRITTEN = 4  # written False: a source's own words
GOLDEN_KEPT = 5  # kept from the edition before: the glacier story


def golden_written():
    written = []
    for i, (theme, importance, short, time, urls, sources, title, summary,
            paragraphs) in enumerate(GOLDEN_STORIES):
        key = edition.key(urls, "haiku", 1)
        photo = None
        if i != GOLDEN_NO_PHOTO and not short:
            photo = {"file": key[:12] + ".jpg", "w": 1200, "h": 800 if i % 2 else 675,
                     "credit": sources[0][0]}
        written.append({
            "key": key, "theme": theme, "importance": importance,
            "article": {"title": title, "summary": summary, "paragraphs": paragraphs},
            "written": i != GOLDEN_NOT_WRITTEN, "short": short, "photo": photo, "urls": urls,
            "time": time, "sources": [{"outlet": o, "title": t} for o, t in sources],
        })
    return written


class GoldenTest(unittest.TestCase):
    """edizione-esempio.json is what `build` makes of the golden stories, front page included.

    To make it again, after a change to the stories or to what `build` makes: delete the file
    and run this test, which writes it and fails once; read the difference, run the test again
    and then the app's trials (prove/prova-news-*.lua), which open the same file."""

    def test_example_edition(self):
        written = golden_written()
        previous, meta = build([written.pop(GOLDEN_KEPT)], themes=GOLDEN_THEMES)
        built, _ = build(written, previous, meta, themes=GOLDEN_THEMES)
        if not os.path.exists(GOLDEN):
            with open(GOLDEN, "w", encoding="utf-8", newline="\n") as f:
                f.write(json.dumps(built, ensure_ascii=False, allow_nan=False, indent=2) + "\n")
            self.fail("edizione-esempio.json was missing: written now from the fixed data; "
                      "check it, commit it and run the tests again")
        with open(GOLDEN, "rb") as f:
            saved = strict_loads(f.read())
        self.assertEqual(saved, built)
        self.assertEqual(edition.validate(saved), (saved, None))
        # what the app's screens are developed against
        articles = saved["articles"]
        self.assertTrue(3 <= len(saved["themes"]) <= 4)
        self.assertTrue(8 <= len(articles) <= 10)
        self.assertTrue(any("photo" not in a for a in articles))
        self.assertTrue(any(not a["written"] for a in articles))
        self.assertTrue(any(len(a["sources"]) > 1 for a in articles))
        # a full front page, with a short article and a kept one among the briefs
        self.assertIsNotNone(saved["front"]["lead"])
        self.assertEqual(len(saved["front"]["secondary"]), edition.MAX_SECONDARY)
        briefs = [a for a in articles if a["id"] in saved["front"]["briefs"]]
        self.assertTrue(any(a["title"].startswith("Nuove regole") for a in briefs))
        self.assertTrue(any(not a["new"] for a in briefs))
        # a page where the most recent is not the most important: it comes first all the same
        self.assertEqual([title.split()[0] for title in page(saved, "economia")],
                         ["Un", "L'inflazione"])


if __name__ == "__main__":
    unittest.main()
