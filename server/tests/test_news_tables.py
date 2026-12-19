"""Tables as pictures of at most 1200x1500, or as lines of text: the pictures are opened again
here, and none of the cells is trusted."""
import io
import random
import time
import unittest

from PIL import Image

from news import tables
from news.tables import as_text, draw


def opened(part):
    """The picture of one part, after checking that it is the size `draw` says."""
    jpeg, width, height = part
    image = Image.open(io.BytesIO(jpeg))
    image.load()
    assert (image.format, image.mode, image.size) == ("JPEG", "L", (width, height)), image
    return image


def ink(image, box=None):
    """The box around what is dark enough to be a letter, not a thin line."""
    return image.crop(box).point(lambda value: 255 if value < 100 else 0).getbbox()


class DrawTest(unittest.TestCase):
    def test_small_table_is_one_picture(self):
        part, = draw([["Anno", "Voti"], ["2025", "120"]])
        image = opened(part)
        self.assertLess(image.width, 400)  # as wide as it needs, not stretched
        self.assertLess(image.height, 200)
        self.assertEqual(image.getpixel((1, 1)), 255)

    def test_cells_wrap_and_the_width_is_kept(self):
        long = "una cella con molte parole che da sola non sta su una riga della tabella " * 3
        for width in (1200, 800):
            part, = draw([["Voce", "Testo", "Nota"], ["uno", long, long]], width)
            image = opened(part)
            self.assertLessEqual(image.width, width)
            self.assertGreater(image.width, width * 0.9)
            left, _, right, _ = ink(image, (0, 70, image.width, image.height - 4))
            self.assertGreater(left, 5)  # no letter is cut at the edges
            self.assertLess(right, image.width - 5)

    def test_a_short_column_is_not_squeezed_by_a_long_one(self):
        rows = [["Nome", "Testo"], ["Giovanni Battista Rossi", "parola " * 200]]
        _, lines, _, _ = tables._layout(rows, 1200)
        self.assertEqual(lines[1][0], ["Giovanni Battista Rossi"])
        self.assertGreater(len(lines[1][1]), 5)

    def test_numbers_are_on_the_right(self):
        part, = draw([["Un titolo lungo", "Altro"], ["7", "x"]])
        image = opened(part)
        row = (0, image.height - 50, image.width - 120, image.height - 6)
        self.assertGreater(ink(image, row)[0], 150)
        part, = draw([["Un titolo lungo", "Altro"], ["a", "x"]])
        self.assertLess(ink(opened(part), row)[0], 50)

    def test_long_table_is_split_with_its_header(self):
        rows = [["Numero", "Valore"]] + [[str(i), "x"] for i in range(120)]
        parts = draw(rows)
        self.assertGreater(len(parts), 1)
        self.assertTrue(all(h <= 1500 for _, _, h in parts))
        heads = [opened(part).crop((0, 0, part[1], 50)) for part in parts]
        self.assertIsNotNone(ink(heads[0]))
        for head in heads[1:]:
            self.assertEqual(ink(head), ink(heads[0]))
        # 120 rows and a header for each part, none lost and none twice
        split = tables._layout(rows, 1200)[3]
        self.assertEqual([n for part in split for n in part[1:]], list(range(1, 121)))
        self.assertEqual([part[0] for part in split], [0] * len(parts))

    def test_too_wide_is_text(self):
        rows = [["colonnalunghissima%d" % i for i in range(14)], ["1"] * 14]
        self.assertIsNone(draw(rows))
        self.assertTrue(as_text(rows)[0].startswith("colonnalunghissima0: 1; "))

    def test_a_row_taller_than_a_picture_is_text(self):
        self.assertIsNone(draw([["a", "b"], ["c", "parola " * 3000]]))
        self.assertIsNone(draw([["a", "parola " * 3000], ["c", "d"]]))

    def test_a_header_alone(self):
        self.assertEqual(len(draw([["a", "b"]])), 1)
        self.assertIsNone(draw([["parola " * 14_000]]))

    def test_empty_cells(self):
        part, = draw([["", "2025"], ["Voti", ""], ["", ""]])
        opened(part)


class HostileCellsTest(unittest.TestCase):
    def test_a_word_of_thousands_of_characters(self):
        self.assertIsNone(draw([["a", "b"], ["c", "x" * 50_000]]))

    def test_too_much_text_is_not_even_measured(self):
        start = time.monotonic()
        self.assertIsNone(draw([["a", "b"], ["c", "x" * 20_000_000]]))
        self.assertLess(time.monotonic() - start, 1)

    def test_a_tall_header_does_not_make_a_thousand_pictures(self):
        head = "parola " * 250
        self.assertIsNone(draw([[head, head]] + [["1", "2"]] * 2499))

    def test_the_largest_table_of_a_page(self):
        start = time.monotonic()
        parts = draw([["n", "v"]] + [["parola %d" % i, "altra cosa"] for i in range(2499)])
        self.assertLess(time.monotonic() - start, 20)
        self.assertLessEqual(len(parts), tables.MAX_PARTS)

    def test_a_character_the_typeface_lacks_is_text(self):
        # Drawn, they would all be the same empty box
        for text in ("★★★★★", "★☆☆☆☆", "✔", "✘", "■", "ℝ", "😀", "表", "\ue000", "\ud800"):
            for rows in ([["a", "b"], ["c", text]], [["a", text], ["c", "d"]]):
                self.assertIsNone(draw(rows), ascii(text))
        self.assertEqual(len(draw([["a", "b"], ["→ × ≤ μ ² è", "« » — € …"]])), 1)

    def test_invisible_characters_are_not_drawn(self):
        plain = draw([["a", "b"], ["parola", "altra cosa"]])
        rows = [["\u200ba", "b\ufe0f"],
                ["pa\u00adro\x00la\U000e0100", "\u202ealtra\n\u2060cosa\x07"]]
        self.assertEqual(draw(rows), plain)

    def test_any_character(self):
        for text in ("\u200b" * 3000, "e" + "\u0301" * 500):
            for part in draw([["a", "b"], [text, text]]):
                opened(part)
        rng = random.Random(1)
        for _ in range(20):
            cells = ["".join(chr(rng.randrange(0x250)) for _ in range(12)) for _ in range(4)]
            for part in draw([cells[:2], cells[2:]]) or []:
                opened(part)


class AsTextTest(unittest.TestCase):
    def test_a_line_for_each_row(self):
        rows = [["", "2024", "2025"], ["Voti", "100", "120"], ["Seggi", "", "7"]]
        self.assertEqual(as_text(rows), ["Voti; 2024: 100; 2025: 120", "Seggi; 2025: 7"])

    def test_a_header_with_nothing_under_it_is_kept(self):
        self.assertEqual(as_text([["Nome", "Note", "", "Firma"], ["Anna", "", "x", ""]]),
                         ["Note; Firma", "Nome: Anna; x"])
        self.assertEqual(as_text([["Nome", "Note"]]), ["Nome; Note"])

    def test_a_long_header_is_not_repeated(self):
        head = "x" * 30_000
        lines = as_text([[head, "b"]] + [["1", "2"]] * 2000)
        self.assertEqual(lines[:2], [head + "; b", "1; 2"])
        self.assertEqual(len(lines), 2001)


if __name__ == "__main__":
    unittest.main()
