"""A title without the hour that stood before it on the page it comes from.

A page of latest news has the hour and the title of each story in one link, and their text
comes out in one piece: "20:13Quattro stati degli Stati Uniti hanno fatto causa". The hour is
taken off where a title comes in (feeds.py, extract.py) and where it goes out (edition.py: so
the articles of an edition made before are put right too, when the next one is made).

An hour can also be what a title is about ("20:30, la finale si gioca a Roma"), and what looks
like one can be a price. Where there is a doubt the title stays as it is.
"""
import re

SHORTEST = 10  # characters: no title is made shorter than this (write.TITLE's least)

# 20:13, 7:05, 20.13, "ore 20:13", "h20.13": from 00:00 to 23:59, with nothing more to it
HOUR = re.compile(r"(?:(?i:ore|h)\s*)?([01]?[0-9]|2[0-3])([:.])[0-5][0-9](?![0-9])")
# What may stand between the hour and the title
GAP = re.compile(r"\s*([-–—|•·]?)\s*")
# After an hour that is part of what is said, or after a figure that is none: "20:30-22", "-5
# gradi", "10:30pm", "20.30 uur"
PART = re.compile(r"\s*(?:[-–—][0-9]|(?:[ap]\.?m|AM|PM|A\.M|P\.M|h|hrs?|u|uur|[Uu]hr)\b)")
# After a price or a quantity, which is written with a full stop like an hour: "19.30 Euro"
AMOUNT = re.compile(r"\s*(?:euro|dollar[io]|milion[ei]|miliard[oi]|million|billion|mila"
                    r"|per\s?cento)\b", re.IGNORECASE)
QUOTE = re.compile(r"[«‹“„‘’\"'](?=\S)")
# With nothing between, these signs are also those of minutes, seconds ("1:59'40") and of
# what is joined to a word: they open a quotation, or 'Ndrangheta, only before a capital.
STRAIGHT = "’\"'"


def _follows_colon(rest, glued):
    """Whether what comes after an hour with the colon can be a title."""
    first = rest[0]
    if QUOTE.match(rest):
        return not glued or first not in STRAIGHT or rest[1].isupper()
    return first.isalpha() if glued else first.isupper() or first.isdecimal()


def without_hour(title):
    """`title` (on one line) without an hour at its start, or as it is. The hour goes when it
    has:
    - the colon, and the title glued to it, from a letter or an opening quotation mark; or,
      after spaces or one of - – — | • ·, from a capital, a figure or an opening quotation mark;
    - the full stop and two figures before it, and the title from a capital, glued or after
      spaces; or anything after one of those signs.
    It stays when it is part of what the title says (PART), when it may be an amount (AMOUNT),
    when another hour follows, and when what is left would be shorter than SHORTEST. What comes
    out, given again, comes out the same."""
    hour = HOUR.match(title)
    if not hour or PART.match(title, hour.end()):
        return title
    gap = GAP.match(title, hour.end())
    rest = title[gap.end():]
    if len(rest) < SHORTEST or HOUR.match(rest):
        return title
    if hour.group(2) == ":":
        follows = _follows_colon(rest, glued=not gap.group())
    elif len(hour.group(1)) < 2 or AMOUNT.match(title, hour.end()):
        follows = False
    elif gap.group(1):
        follows = rest[0].isalnum() or bool(QUOTE.match(rest))
    else:
        follows = rest[0].isupper()
    return rest if follows else title
