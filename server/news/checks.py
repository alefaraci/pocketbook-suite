"""The "nothing invented" check on an article, done by the program and not by the model.

invented(article, sources) -> [problem]
mentions(texts, sources) -> [problem], the `outlet:` and `url` ones alone
outlet(name) -> the pattern that finds an outlet's name in a text, or None

`article` is {"title", "summary", "paragraphs"} as `write.validate` returns it; `sources` are
the story's sources ({"outlet", "lang", "own", "title", "text", ...}). A problem is a short
string, and all of them together are few:

- `number:1300`: a number of the article that no source has. Numbers are compared reduced to
  their digits, whole number against whole number: `1.300`, `1,300` and `1 300` are 1300, and
  `1,5` is 15. Numbers up to 12 are exempt: a source may have written them in words. Where a
  source has digits in groups of three after a space, which may be one number or two side
  by side, both readings are numbers it has; in the article such a group is one number.
  One conversion is accepted, because Italian has no other way to say it: where a source
  has `1.5 trillion` (digits, at most two decimals after a dot, then the word), the article
  may have that number times a thousand right before the word `miliardi`: `1.500 miliardi`.
- `quote:...`: a passage of at least 12 characters between « », “ ” or " " that no source
  has. Letters and digits must be the same and in the same order; case, spaces, punctuation
  and the kind of quotation marks do not count, but where the marks fall does. Checked only
  when every source is in Italian: a translated quotation cannot be compared by a program.
- `outlet:Reuters`: the name of one of the story's outlets, in one of the forms `outlet`
  looks for. The outlets marked `own` (a company or an institute publishing its own news)
  may be named.
- `url`: a web address (`http://`, `https://`, `www.`).

What a source says came from the web and what the article says came from the model: nothing
here trusts either, and a problem carries at most MAX_SHOWN characters of the article's text.
"""
import functools
import re
import unicodedata

EXEMPT = 12  # numbers up to this one are not checked
QUOTE_MIN = 12  # the shortest quoted passage that is checked
QUOTE_LANG = "it"  # quotations are checked when every source is in this language
PER_KIND = 5  # at most this many problems of each kind
MAX_SHOWN = 60  # characters of the article shown in a problem

# One number: digits, with dots and commas between them
NUMBER = re.compile(r"[0-9]+(?:[.,][0-9]+)*")
# Digits in groups of three after a space, as in "1 300" or "2 500 000,5": most likely one
# number, but "the 15th, 300 people" can be written the same way
GROUPED = re.compile(r"(?<![0-9.,])[0-9]{1,3}(?: [0-9]{3})+(?![0-9])(?:[.,][0-9]+)*")
# An English "trillion" is a thousand "miliardi" (prompts/write.md, rule 5): "1.5 trillion"
# in a source, and in the article the number it becomes, right before the word
TRILLION = re.compile(r"(?<![0-9.,])([0-9]+)(?:\.([0-9]{1,2}))?\s+trillion(?!\w)", re.IGNORECASE)
MILIARDI = re.compile(r"(?<![0-9.,])[0-9]+(?:[.,][0-9]+)*(?=\s+miliardi(?!\w))", re.IGNORECASE)
# What opens a quoted passage, and what closes it
CLOSERS = {"«": "»", "“": "”\"", "\"": "\"”"}
MARKS = str.maketrans({mark: "\"" for mark in "«»“”„‟"})
NOT_QUOTED = re.compile(r"[^\w\"]+|_+")
ADDRESS = re.compile(r"https?://|(?<!\w)www\.(?=\w)", re.IGNORECASE)
APOSTROPHES = "'’‘ʼ"  # typed or typographic: the same
APOSTROPHE = "[%s]" % APOSTROPHES
# The article an outlet's name may begin with (Il Post, L'Espresso, The Economist, Het Parool)
NAME_ARTICLE = re.compile(r"(?:(?:il|lo|la|i|gli|le|the|het|de)\s+|l%s\s*)" % APOSTROPHE,
                          re.IGNORECASE)
# What Italian puts in its place: an article, alone or joined to a preposition (del, sullo,
# nella, dai, agli, colle; l', dell', sull')
ITALIAN_ARTICLE = (r"(?i:(?:il|lo|la|i|gli|le|(?:de|da|a|su|ne|co)(?:l|llo|lla|i|gli|lle))\s+"
                   r"|(?:l|(?:de|da|a|su|ne|co)ll)%s\s*)" % APOSTROPHE)
SITE_ENDING = re.compile(r"\.[A-Za-z]{2,4}$")  # DutchNews.nl, Formula1.com


def _text(value):
    """A field as text in one form (NFKC: every kind of space is a space, full-width digits
    are digits); anything that is not a string is empty."""
    return unicodedata.normalize("NFKC", value) if isinstance(value, str) else ""


def _texts(article):
    return [_text(article.get("title")), _text(article.get("summary"))] + [
        _text(paragraph) for paragraph in article.get("paragraphs") or []]


def _shown(text):
    """A piece of the article for a problem: on one line, at most MAX_SHOWN characters."""
    text = " ".join(text.split())
    return text if len(text) <= MAX_SHOWN else text[:MAX_SHOWN].rstrip() + "…"


def _add(problems, problem):
    if problem not in problems and len(problems) < PER_KIND:
        problems.append(problem)


def _digits(token):
    return re.sub(r"[^0-9]", "", token).lstrip("0") or "0"


def _numbers(text):
    """[(number, parts)]: every number of `text` reduced to its digits. `parts` is None, or
    for digits grouped by spaces the numbers they are when read one by one (which only
    counts for a source)."""
    found = []

    def grouped(match):
        token = match.group()
        found.append((_digits(token), [_digits(part) for part in NUMBER.findall(token)]))
        return " "

    rest = GROUPED.sub(grouped, text)
    found += [(_digits(token), None) for token in NUMBER.findall(rest)]
    return found


def _invented_numbers(texts, sources):
    known, thousands = set(), set()
    for source in sources:
        for field in ("title", "text"):
            text = _text(source.get(field))
            for number, parts in _numbers(text):
                known.add(number)
                known.update(parts or ())  # a source has either reading of a doubtful group
            for whole, decimals in TRILLION.findall(text):
                thousands.add(_digits(whole + decimals.ljust(3, "0")))

    problems = []
    for text in texts:
        if thousands:  # "1.500 miliardi" for a source's "1.5 trillion": that number is known
            text = MILIARDI.sub(
                lambda found: " " if _digits(found.group()) in thousands else found.group(),
                text)
        for number, _ in _numbers(text):
            exempt = len(number) <= 2 and int(number) <= EXEMPT
            if not exempt and number not in known:
                _add(problems, "number:" + _shown(number))
    return problems


def _quoted(text):
    """The passages between quotation marks, without the marks. Marks inside a passage are
    part of it; a passage never closed runs to the end of the text."""
    passages = []
    start, closers = None, ""
    for index, char in enumerate(text):
        if start is None:
            if char in CLOSERS:
                start, closers = index + 1, CLOSERS[char]
        elif char in closers:
            passages.append(text[start:index])
            start = None
    if start is not None:
        passages.append(text[start:])
    return passages


def _letters(text):
    """`text` for comparing quotations: lowercase letters and digits, and one sign for every
    kind of quotation mark."""
    return NOT_QUOTED.sub("", text.casefold().translate(MARKS))


def _invented_quotes(texts, sources):
    if not all(source.get("lang") == QUOTE_LANG for source in sources):
        return []
    said = None
    problems = []
    for text in texts:
        for passage in _quoted(text):
            passage = " ".join(passage.split())
            wanted = _letters(passage).strip("\"")
            if len(passage) < QUOTE_MIN or not wanted:
                continue
            if said is None:
                said = [_letters(_text(source.get("title"))) + "\n"
                        + _letters(_text(source.get("text"))) for source in sources]
            if not any(wanted in source for source in said):
                _add(problems, "quote:" + _shown(passage))
    return problems


def _name(value):
    """An outlet's name as typed, with its white space squeezed."""
    return " ".join(_text(value).split())


def _piece(piece):
    """A piece of a name as a pattern: a capital it starts with must be that capital in the
    text, everything else is in any case; an apostrophe is any apostrophe."""
    def chars(text):
        return "".join(APOSTROPHE if char in APOSTROPHES else re.escape(char) for char in text)

    capital = 1 if piece[:1].isupper() else 0
    return chars(piece[:capital]) + "(?i:" + chars(piece[capital:]) + ")"


def _words(text):
    """The words of a name as a pattern, any white space between them. What follows an
    apostrophe inside a word starts a piece of its own (L'Espresso: `L'`, `Espresso`)."""
    return r"\s+".join("".join(_piece(piece) for piece in re.split("(?<=%s)" % APOSTROPHE, word)
                               if piece) for word in text.split())


def outlet(name):
    """The pattern that finds an outlet's name in a text, or None when the name has no letter
    or digit. The name is found, always as whole words, in three forms:
    - as it was typed;
    - when it begins with an article (Il, Lo, La, L', I, Gli, Le, The, Het, De) and goes on
      with a capital or a digit: what follows the article, right after an Italian article
      or an article joined to a preposition (`del Post`, `l'Economist`, `il Parool`; not
      `Washington Post`);
    - when it ends like a site (a dot and two to four letters): without that ending, in
      either of the forms above (`DutchNews`).
    A word that has a capital in the name has it in the text (`REUTERS` and `Bbc` are found;
    for Il Post and Open, `il post di ieri` and `open source` are not)."""
    return _pattern(_name(name))


@functools.lru_cache(maxsize=256)  # asked again for every paragraph of every source
def _pattern(name):
    forms = []
    for base in dict.fromkeys((name, SITE_ENDING.sub("", name))):
        if not any(char.isalnum() for char in base):
            continue
        forms.append(_words(base))
        article = NAME_ARTICLE.match(base)
        rest = base[article.end():] if article else ""
        if rest[:1].isupper() or rest[:1].isdigit():
            forms.append(ITALIAN_ARTICLE + _words(rest))
    return re.compile(r"(?<!\w)(?:%s)(?!\w)" % "|".join(forms)) if forms else None


def _named_outlets(texts, sources):
    names = [(_name(source.get("outlet")), source.get("own")) for source in sources]
    own = {name.casefold() for name, is_own in names if is_own}
    seen = set()
    problems = []
    for name, _ in names:
        key = name.casefold()
        if key in own or key in seen:
            continue
        seen.add(key)
        named = outlet(name)
        if named and any(named.search(text) for text in texts):
            _add(problems, "outlet:" + _shown(name))
    return problems


def _addresses(texts):
    return ["url"] if any(ADDRESS.search(text) for text in texts) else []


def mentions(texts, sources):
    """The `outlet:` and `url` problems of these texts: what no text shown to the reader may
    carry, whoever wrote it."""
    texts = [_text(text) for text in texts]
    return _named_outlets(texts, sources) + _addresses(texts)


def invented(article, sources):
    """The problems of `article` against `sources`, numbers first, then quotations, outlets
    and addresses; empty when the article passes. Never an exception, whatever the fields of
    a source hold."""
    texts = _texts(article)
    return (_invented_numbers(texts, sources) + _invented_quotes(texts, sources)
            + _named_outlets(texts, sources) + _addresses(texts))
