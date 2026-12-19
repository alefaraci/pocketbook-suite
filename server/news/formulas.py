r"""The formulas in a text, written in LaTeX, as plain symbols: "$\sigma_i^2$" is "σᵢ²".

plain(text) -> the text, with each formula it understands converted and the rest as it was.

A formula is what stands between \( and \), \[ and \], $$ and $$, or two single dollars that
are not prices or a program's (FORMULA, _is_prose). pylatexenc reads it; the indices, the
powers and the fractions are written here, because it drops the braces that say how far each
one goes. A formula with an error in it, or of which a part would be lost, stays as the page
has it: one with a piece missing would say something else.

The text comes from pages nobody vouches for: no file is read (\input gives nothing), and the
time taken grows with the length of the text only.
"""
import re
import unicodedata

from pylatexenc.latex2text import LatexNodes2Text
from pylatexenc.latexwalker import LatexCharsNode

LONGEST = 2000  # characters: more than this between two signs is not one formula
FORMULA = re.compile(
    r"(?<!\\)\\\(((?:[^\\]|\\[^()])++)\\\)"
    r"|(?<!\\)\\\[((?:[^\\]|\\[^\[\]])++)\\\]"
    r"|(?<!\$)\$\$([^$]+)\$\$(?!\$)"
    # No space inside the dollars, no letter or figure outside them ("US$", "10$", "$5")
    r"|(?<![\w\\$])\$(?!\s)([^$\n]*[^\s$])\$(?![\w$])")
# Commands that are others by another name, or nearly
RENAMED = {"dfrac": "frac", "tfrac": "frac", "nicefrac": "frac", "overline": "bar",
           "widehat": "hat", "widetilde": "tilde", "overrightarrow": "vec"}
ALIAS = re.compile(r"\\(%s)(?![A-Za-z])" % "|".join(RENAMED))
# Commands of which pylatexenc gives only a part, or something else, with those that start
# with one of LOSSY_STARTS; and the environments it does not know that lose nothing
LOSSY = {"input", "include", "includegraphics", "ref", "autoref", "cref", "Cref", "eqref",
         "cite", "citet", "citep", "title", "author", "date", "texorpdfstring"}
LOSSY_STARTS = ("over", "under", "wide")
ENVIRONMENTS = {"aligned", "split", "gathered", "matrix", "cases"}
# Commands a formula can do without, or with these signs: pylatexenc knows few of them. Of
# those that take an argument in braces, the argument stays.
COMMANDS = dict.fromkeys(
    ["left", "right", "middle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr",
     "limits", "nolimits", "displaystyle", "textstyle", "nonumber", "operatorname",
     "boldsymbol", "bm", "mbox"], "")
COMMANDS.update({"ne": "≠", "iff": "⇔", "implies": "⇒", "gets": "←", "mid": " | ", "arg": "arg",
                 "det": "det", "Pr": "Pr", "\\": "; "})
# The letters of mathematics, which the reader's fonts do not have: 𝒩, 𝑥, ℒ, ℝ
MATH_LETTER = re.compile("[\U0001d400-\U0001d7ffℂℊ-ℓℕℙ-ℝℤℨℬℭℯ-ℱℳℴ]")
LOW = str.maketrans("0123456789+-−=()aehijklmnoprstuvxβγρφχ",
                    "₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓᵦᵧᵨᵩᵪ")
HIGH = str.maketrans("0123456789+-−=()abcdefghijklmnoprstuvwxyzABDEGHIJKLMNOPRTUW⊤∗∘'",
                     "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻᴬᴮᴰᴱᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾᴿᵀᵁᵂᵀ*°'")
WORD = re.compile(r"[^\W\d_]{3}")  # "lin", "max": read better as they are
# What is read as one thing after a "/": a number, or a letter with its index and power
SINGLE = re.compile(r"[0-9.]+|(?:[d∂] ?)?[^\W\d_][%s]*"
                    % re.escape("".join(map(chr, {**LOW, **HIGH}.values()))))

# Private characters around an index, a power or a part of a fraction until _group has
# written it, and before each part of a fraction
OPEN, CLOSE, PART = "\ue000", "\ue001", "\ue002"
BARE = re.compile("([_^])\\s*([^\\s%s%s%s])" % (OPEN, CLOSE, PART))
GROUP = re.compile("([_^%s]?)\\s*%s([^%s%s]*)%s" % (PART, OPEN, OPEN, CLOSE, CLOSE))
ACCENT = re.compile("[_^][\u0300-\u036f\u20d7]")  # put on an index's sign: \hat{x_i}


class _Text(LatexNodes2Text):
    """pylatexenc's converter, with the indices, the powers and the fractions marked, the
    spaces as written and an error for what it would drop without a word."""

    def nodelist_to_text(self, nodelist):
        text = ""
        for node in nodelist:
            part = self.node_to_text(node)
            if text.rstrip()[-1:] in ("_", "^") and not node.isNodeType(LatexCharsNode):
                part = OPEN + part + CLOSE
            text += part + (getattr(node, "macro_post_space", None) or "")
        return text

    def macro_node_to_text(self, node):
        name = node.macroname
        if name in COMMANDS:
            return COMMANDS[name]
        if name == "frac":
            return "/".join(PART + OPEN + self.nodelist_to_text([part]) + CLOSE
                            for part in node.nodeargd.argnlist)
        if (self.latex_context.get_macro_spec(name) is None or name in LOSSY
                or name.startswith(LOSSY_STARTS)
                or name == "sqrt" and node.nodeargd.argnlist[0] is not None):  # a cube root
            raise ValueError("command")
        return super().macro_node_to_text(node)

    def environment_node_to_text(self, node):
        name = node.environmentname
        if self.latex_context.get_environment_spec(name) is None and name not in ENVIRONMENTS:
            raise ValueError("environment")
        return super().environment_node_to_text(node)

    def comment_node_to_text(self, node):  # a "%" with no backslash, and all that follows
        raise ValueError("comment")


_converter = _Text(math_mode="text", strict_latex_spaces=True)


def _group(match):
    """A group as it is written once its braces are gone: a fraction's part, or an index or a
    power in brackets where without them it would be read as ending sooner."""
    sign, text = match.group(1), match.group(2).strip()
    if sign == PART:
        return text if SINGLE.fullmatch(text) else "(%s)" % text
    if not sign or not text:
        return text
    table, small = LOW if sign == "_" else HIGH, text.replace(" ", "")
    if all(ord(c) in table for c in small) and not WORD.search(small):
        return small.translate(table)
    return sign + (text if text.isalpha() or len(text) == 1 else "(%s)" % text)


def _is_prose(formula):
    r"""Whether what stands between two dollars is words, or an amount and what follows it:
    "AAPL", "5+tasse a 6", "5 (R". In doubt it is: a formula left as written can be read."""
    if re.search(r"[\\{]", formula):
        return False
    if WORD.search(formula):
        return True
    return not re.search(r"[\^_=+<>|]", formula) and bool(
        re.search(r"[^\W\d_](?:[^\W\d_]|/)|/[^\W\d_]", formula) or re.match(r"[\d\s].*\s", formula))


def _symbols(match):
    formula = next(group for group in match.groups() if group is not None)
    dollars = match.group().startswith("$")
    if len(formula) > LONGEST or dollars and _is_prose(formula):
        return match.group()
    formula = ALIAS.sub(lambda m: "\\" + RENAMED[m.group(1)], formula)
    formula = re.sub("'{2,}", lambda m: "′" * len(m.group()), formula)  # not a quotation mark
    try:
        text = _converter.latex_to_text(formula, tolerant_parsing=False)
    except Exception:  # not LaTeX, or not all of it understood
        return match.group()
    if ACCENT.search(text):
        return match.group()
    text, more = BARE.sub(r"\1%s\2%s" % (OPEN, CLOSE), text), 1
    while more:
        text, more = GROUP.subn(_group, text)
    return " ".join(text.split()) or match.group()


def plain(text):
    """`text` with its formulas as plain symbols, and the letters of mathematics as letters."""
    text = FORMULA.sub(_symbols, text)
    return MATH_LETTER.sub(lambda match: unicodedata.normalize("NFKC", match.group()), text)
