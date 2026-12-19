"""Tables as pictures for the reader, which has no tables of its own: in News's typeface, black
on white, with a bold header and thin lines between the rows.

draw(rows, width=1200) -> [(jpeg, width, height)], or None for a table no picture suits.
as_text(rows) -> [str]: such a table as lines of text.

`rows` are lists of cells (str), all as long, at least one; the first is the header. The cells
come from pages nobody vouches for: how much text is measured and how many pictures are drawn
is limited, and a picture has at most `width` x HEIGHT pixels, one byte each, one at a time.
"""
import unicodedata
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from .images import jpeg

SIZE = 34  # of the letters; like everything below, in the reader's pixels (300 an inch)
LINE = 44  # from a line to the next
RISE = 34  # from the top of a line to the foot of its letters
SIDE = 12  # white at each side of a column
GAP = 9  # white above and below a row
THIN, THICK = 2, 4  # the lines under a row and under the header
GREY = 150  # of the thin lines
HEIGHT = 1500  # a taller table is split: the reader never divides a picture between two pages
MAX_PARTS = 120  # page.py's longest table, of rows of one line, makes 114
MAX_CHARACTERS = 100_000  # as many as the longest article kept


def _font(name):
    # BASIC: the same letters in the same places whatever libraries the machine has
    return ImageFont.truetype(Path(__file__).parent / "fonts" / name, SIZE,
                              layout_engine=ImageFont.Layout.BASIC)


REGULAR = _font("GentiumBookPlus-Regular.ttf")
BOLD = _font("GentiumBookPlus-Bold.ttf")  # has the same characters as the regular one


def _glyph(character):
    mask, offset = REGULAR.getmask2(character)
    return mask.size, offset, bytes(mask)


MISSING = _glyph("\uffff")  # what stands for every character the typeface lacks: an empty box


def _invisible(character):
    """Whether it is a control or format character, or chooses a variant of the one before."""
    return not character.isspace() and (
        unicodedata.category(character) in ("Cc", "Cf")
        or "\ufe00" <= character <= "\ufe0f" or "\U000e0100" <= character <= "\U000e01ef")


def _visible(rows):
    """The rows without their invisible characters, which may have a glyph (a soft hyphen has);
    None if the typeface lacks one of the others."""
    used = {c for row in rows for cell in row for c in cell}
    hidden = {c for c in used if _invisible(c)}
    if any(_glyph(c) == MISSING for c in used - hidden if not c.isspace()):
        return None
    dropped = dict.fromkeys(map(ord, hidden))
    return [[cell.translate(dropped) for cell in row] for row in rows]


def _wrap(words, width):
    """The lines that `words`, each with its length, make in `width`."""
    lines, line, used = [], [], 0
    for word, length in words:
        if line and used + length > width:
            lines.append(" ".join(line))
            line, used = [], 0
        line.append(word)
        used += length
    return lines + [" ".join(line)]


def _layout(rows, width):
    """(the columns' widths, each cell's lines, the rows' heights, the numbers of the rows in
    each picture), or None."""
    if sum(len(cell) for row in rows for cell in row) > MAX_CHARACTERS:
        return None
    rows = _visible(rows)
    if rows is None:
        return None
    # Each word with its length, a space after it included
    words = [[[(word, int(font.getlength(word + " "))) for word in cell.split()] for cell in row]
             for font, row in zip([BOLD] + [REGULAR] * (len(rows) - 1), rows)]
    columns = [[[length for _, length in cell] for cell in column] for column in zip(*words)]
    least = [max(max(cell, default=0) for cell in column) for column in columns]
    whole = [max(sum(cell) for cell in column) for column in columns]
    room = width - 2 * SIDE * len(columns)
    if sum(least) > room:
        return None

    def fitted(most):
        """Each column as wide as its longest cell, but not above `most` if it can wrap."""
        return [max(low, min(high, most)) for low, high in zip(least, whole)]

    widths = fitted(max(most for most in range(room + 1) if sum(fitted(most)) <= room))
    lines = [[_wrap(cell, w) for cell, w in zip(row, widths)] for row in words]
    heights = [max(map(len, row)) * LINE + 2 * GAP + THIN for row in lines]
    heights[0] += THICK - THIN
    parts, height = [[0]], heights[0]
    for n in range(1, len(rows)):
        if height + heights[n] > HEIGHT:
            parts.append([0])
            height = heights[0]
        parts[-1].append(n)
        height += heights[n]
    if len(parts) > MAX_PARTS or any(sum(heights[n] for n in part) > HEIGHT for part in parts):
        return None
    return widths, lines, heights, parts


def _numbers(column):
    """Whether what is under a column's header is figures, to be set on the right."""
    text = "".join(column[1:])
    return any(map(str.isdigit, text)) and not any(map(str.isalpha, text))


def draw(rows, width=1200):
    """The table as JPEGs in grey, as wide as it needs and at most `width`, and at most 1500
    high: a longer one goes on in the next, under the same header. Cells wrap between words; a
    column of figures is set on the right. None, with nothing cut and nothing drawn, if the
    typeface lacks a character (all those would be the same empty box; invisible ones are left
    out), if the longest words of the columns do not fit side by side (so a word of thousands
    of characters is never drawn), if a row is taller than a picture with its header, if it
    would take more than 120 pictures, or if it has more than 100 000 characters, which are
    then not even looked at."""
    layout = _layout(rows, width)
    if layout is None:
        return None
    widths, lines, heights, parts = layout
    numbers = [_numbers(column) for column in zip(*rows)]
    pictures = []
    for part in parts:
        size = (sum(widths) + 2 * SIDE * len(widths), sum(heights[n] for n in part))
        image = Image.new("L", size, 255)
        pen = ImageDraw.Draw(image)
        top = 0
        for n in part:
            left = SIDE
            for cell, column, right in zip(lines[n], widths, numbers):
                for k, line in enumerate(cell):
                    pen.text((left + column if right else left, top + GAP + RISE + k * LINE),
                             line, 0, REGULAR if n else BOLD, "rs" if right else "ls")
                left += column + 2 * SIDE
            top += heights[n]
            pen.rectangle((0, top - (THIN if n else THICK), size[0], top - 1), GREY if n else 0)
        pictures.append((jpeg(image), *size))
    return pictures


def as_text(rows):
    """A line for each row under the header, "header: cell; header: cell", without the empty
    cells; before them, one with the headers that have nothing under them, if any. A header so
    long that repeating it would make more than 100 000 characters is a line of its own
    instead."""
    heads, body = rows[0], rows[1:]
    alone = [head for n, head in enumerate(heads) if head and not any(row[n] for row in body)]
    if sum(map(len, heads)) * len(body) > MAX_CHARACTERS:
        heads, body, alone = [""] * len(heads), rows, []
    lines = ["; ".join("%s: %s" % (head, cell) if head else cell
                       for head, cell in zip(heads, row) if cell) for row in body]
    return ["; ".join(alone)] * bool(alone) + lines
