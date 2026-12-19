"""A saved page's pieces, in the page's order, and its formulas as plain symbols: no test here
reaches the network, and none of the pages is trusted."""
import socket
import time
import unittest
from unittest import mock

from news.formulas import plain
from news.page import read

URL = "https://www.sito.test/scienza/2026/processi-gaussiani"
FIELDS = {"title", "outlet", "photo", "canonical", "pieces"}
# Long enough for trafilatura to take it for an article's text.
LONG = ("Il comune ha contato le biciclette che passano sul ponte ogni mattina, e quest'anno sono "
        "più di quelle dell'anno scorso, anche nei mesi freddi.")


def html(body, head=""):
    return ('<!DOCTYPE html><html lang="it"><head><meta charset="utf-8"><title>Titolo</title>%s'
            "</head><body><article><p>%s</p>%s<p>%s</p></article></body></html>"
            % (head, LONG, body, LONG)).encode("utf-8")


def pieces(body):
    """The pieces `body` becomes, without the two paragraphs `html` puts around it."""
    found = read(html(body), URL)["pieces"]
    assert found[0] == found[-1] == {"kind": "text", "text": LONG}, found
    return found[1:-1]


def text(value, kind="text"):
    return {"kind": kind, "text": value}


PAGE = ("""<html lang="it"><body><article><h2>Le biciclette sul ponte</h2><p>%s</p>
<figure><img src="/a.png" alt="un grafico"></figure><p>%s</p>
<ul><li>una voce dell'elenco</li><li>un'altra voce</li></ul>
<table><tr><th>Anno</th><th>Biciclette</th></tr><tr><td>2025</td><td>120</td></tr></table>
<p>%s</p></article></body></html>""" % (LONG, LONG, LONG)).encode("utf-8")


class PiecesTest(unittest.TestCase):
    def setUp(self):
        patch = mock.patch.object(socket, "socket", side_effect=AssertionError("network"))
        patch.start()
        self.addCleanup(patch.stop)

    def test_order_is_the_page_s(self):
        result = read(PAGE, URL)
        self.assertEqual(set(result), FIELDS)
        self.assertEqual([p["kind"] for p in result["pieces"]],
                         ["head", "text", "image", "text", "item", "item", "table", "text"])
        self.assertEqual(result["pieces"][0], text("Le biciclette sul ponte", "head"))
        self.assertEqual(result["pieces"][2],
                         {"kind": "image", "src": "https://www.sito.test/a.png"})
        self.assertEqual(result["pieces"][6],
                         {"kind": "table", "rows": [["Anno", "Biciclette"], ["2025", "120"]]})

    def test_the_beginning_is_there_when_it_is_marked_up_otherwise(self):
        """As the Corriere's: the first paragraph is the text of a <div>, the others are <p>."""
        chapter = '<div class="chapter"><div class="chapter-paragraph">%s</div></div>'
        words = ["%s %s" % (word, LONG) for word in ("Prima.", "Seconda.", "Terza.", "Quarta.")]
        body = chapter % words[0] + "".join(
            chapter % '<p class="chapter-paragraph">%s</p>' % more for more in words[1:])
        page = '<html><body><div class="articolo">%s</div></body></html>' % body
        self.assertEqual(read(page.encode("utf-8"), URL)["pieces"], [text(p) for p in words])

    def test_distill_s_article(self):
        found = read(PAGE.replace(b"article>", b"d-article>"), URL)["pieces"]
        self.assertEqual(found, read(PAGE, URL)["pieces"])

    def test_links_are_text(self):
        self.assertEqual(pieces('<p>Una <a href="/x">parola</a>, e <b>altre</b> due.</p>'),
                         [text("Una parola, e altre due.")])

    def test_sources_are_whole_and_pictures_the_server_can_open(self):
        self.assertEqual(
            pieces('<p>uno</p><img src="/a.png"><img src="data:image/png;base64,AAAA">'
                   '<img src="b.svg"><img src="c.svg.png?utm_source=x"><p>due</p>'),
            [text("uno"), {"kind": "image", "src": "https://www.sito.test/a.png"},
             {"kind": "image", "src": "https://www.sito.test/scienza/2026/c.svg.png"},
             text("due")])

    def test_a_picture_splits_its_paragraph(self):
        self.assertEqual(pieces('<p>Prima <img src="/a.png"> dopo.</p>'),
                         [text("Prima"), {"kind": "image", "src": "https://www.sito.test/a.png"},
                          text("dopo.")])

    def test_the_words_after_a_picture_that_cannot_be_had_stay(self):
        for image in ('<img src="/a.svg">', '<span><img src="data:image/png;base64,AA"></span>',
                      '<img src="https://conta.test/p?id=1" width="1" height="1">',
                      '<img src="/conta.gif" width="1" height="1">', "<img>"):
            self.assertEqual(pieces("<p>Prima %s dopo.</p>" % image), [text("Prima dopo.")])

    def test_a_picture_s_address_is_the_real_one(self):
        blank = 'src="data:image/gif;base64,R0"'
        for image, src in (
                ('<img src="https://cdn.test/i/5f3a?w=800">', "https://cdn.test/i/5f3a?w=800"),
                ('<img src="/i/5f3a">', "https://www.sito.test/i/5f3a"),
                ('<img %s data-src="/i/5f3a">' % blank, "https://www.sito.test/i/5f3a"),
                ('<img src="/blank.gif" data-src="/i/5f3a">', "https://www.sito.test/i/5f3a"),
                ('<img %s srcset="/i/5f3a 1x, /i/5f3b 2x">' % blank,
                 "https://www.sito.test/i/5f3a"),
                ('<img %s data-src="/a.jpg">' % blank, "https://www.sito.test/a.jpg"),
                ('<img src="/blank.gif" data-srcset="/a.jpg 1x">', "https://www.sito.test/a.jpg"),
                ('<picture><source srcset="/a.webp 2x"><img %s></picture>' % blank,
                 "https://www.sito.test/a.webp")):
            with self.subTest(image):
                self.assertEqual(pieces("<p>Prima</p><figure>%s</figure>" % image),
                                 [text("Prima"), {"kind": "image", "src": src}])

    def test_formulas_drawn_by_the_page_come_out_once(self):
        latex = '<annotation encoding="application/x-tex">%s</annotation>'
        mathml = "<math%s><semantics><mrow><mi>σ</mi></mrow>%s</semantics></math>"
        for formula in (
                mathml % ("", latex % r"\sigma"),
                mathml % (' alttext="\\sigma"', ""),
                mathml % ("", ""),
                # Wikipedia, with and without MathML
                '<span class="mwe-math-element"><span style="display: none;">%s</span><img alt="'
                r'{\displaystyle \sigma }" class="mwe-math-fallback-image-inline" src="/svg/5f">'
                "</span>" % (mathml % ("", latex % r"{\displaystyle \sigma }")),
                '<span class="mwe-math-element"><img class="mwe-math-fallback-image-inline" '
                r'alt="{\displaystyle \sigma }" src="/svg/5f"></span>',
                '<span class="katex"><span class="katex-mathml">%s</span>'
                '<span class="katex-html"><span>σ</span></span></span>'
                % (mathml % ("", latex % r"\sigma")),
                "<mjx-container><svg></svg><mjx-assistive-mml>%s</mjx-assistive-mml>"
                "</mjx-container>" % (mathml % ("", ""))):
            with self.subTest(formula):
                self.assertEqual(pieces("<p>La media %s è <b>nota</b>.</p>" % formula),
                                 [text("La media σ è nota.")])

    def test_a_formula_on_its_own_line_is_a_piece(self):
        latex = '<annotation encoding="application/x-tex">x=1</annotation></semantics></math>'
        for formula in ('<math display="block"><semantics>' + latex,
                        '<span class="katex-display"><span class="katex"><math><semantics>%s'
                        "</span></span>" % latex,
                        '<mjx-container display="true"><math><semantics>%s</mjx-container>'
                        % latex):
            for body in ("<p>Vale:</p><span>%s</span><p>dove x è <i>uno</i>.</p>",
                         "<p>Vale: %s dove x è <i>uno</i>.</p>"):
                with self.subTest(body % formula):
                    self.assertEqual(pieces(body % formula),
                                     [text("Vale:"), text("x=1"), text("dove x è uno.")])

    def test_mathml_matrices_and_accents(self):
        cell = "<mtd><mn>%d</mn></mtd>"
        self.assertEqual(
            pieces("<p>Vale <math><mo>[</mo><mtable><mtr>%s%s</mtr><mtr></mtr>"
                   "<mtr>%s%s</mtr></mtable><mo>]</mo></math> e <math><msub><mover><mi>x</mi>"
                   "<mo>¯</mo></mover><mi>i</mi></msub>"
                   "</math>.</p>" % tuple(cell % n for n in (1, 2, 3, 4))),
            [text("Vale [1 2; 3 4] e x\u0304ᵢ.")])

    def test_mathml_keeps_every_part(self):
        x, n = "<mi>x</mi>", "<mn>3</mn>"
        for mathml, wanted in (
                ("<mroot>%s%s</mroot>" % (x, n), r"\(\sqrt[3]{x}\)"),
                ("<mmultiscripts><mi>C</mi><mn>1</mn><none></none><mprescripts></mprescripts>"
                 "<mn>6</mn><mn>14</mn></mmultiscripts>", "₆¹⁴C₁"),
                ("<mfenced>%s%s</mfenced>" % (x, n), "(x,3)"),
                ('<mfenced open="[" close="]">%s</mfenced>' % x, "[x]"),
                ('<mfrac linethickness="0">%s%s</mfrac>' % (x, n), r"\(\binom{x}{3}\)"),
                ("<mi>A</mi><mo>\\</mo><mi>B</mi><mo>~</mo><mi>C</mi>", "A\\B∼C")):
            with self.subTest(mathml):
                self.assertEqual(pieces("<p>Vale <math>%s</math>.</p>" % mathml),
                                 [text("Vale %s." % wanted)])

    def test_a_class_s_name_is_not_a_formula(self):
        for tag in ("div", "section"):
            self.assertEqual(
                pieces('<%s class="katex"><p>uno</p><p>vale <math alttext="x"></math></p>'
                       "<p>due</p></%s>" % (tag, tag)),
                [text("uno"), text("vale x"), text("due")])

    def test_mathml_alone_keeps_its_shape(self):
        self.assertEqual(
            pieces("<p>Vale <math><msup><mi>σ</mi><mn>2</mn></msup><mo>=</mo><mfrac><mn>1</mn>"
                   "<mrow><mn>2</mn><msub><mi>x</mi><mi>i</mi></msub></mrow></mfrac><mo>&#x2062;"
                   "</mo><msqrt><mi>n</mi></msqrt><mo>{</mo><mn>5</mn><mo>%</mo><mo>}</mo></math>"
                   ".</p>"),
            [text("Vale σ²=1/(2xᵢ)√(n){5%}.")])

    def test_a_caption_follows_its_picture(self):
        for caption in ("Fonte: <a href='/i'>Istat</a>, <i>dati</i> del 2025.",
                        "<p>Fonte: Istat, dati del 2025.</p>"):
            self.assertEqual(
                pieces('<figure><img src="/a.png"><figcaption class="credit caption">%s'
                       "</figcaption></figure>" % caption),
                [{"kind": "image", "src": "https://www.sito.test/a.png"},
                 text("Fonte: Istat, dati del 2025.")])

    def test_a_line_break_ends_a_paragraph_not_an_item(self):
        self.assertEqual(pieces("<p>Prima riga.<br>Seconda riga.</p>"),
                         [text("Prima riga."), text("Seconda riga.")])
        self.assertEqual(pieces("<ul><li>Prima riga.<br>Seconda riga.</li><li>due</li></ul>"),
                         [text("Prima riga. Seconda riga.", "item"), text("due", "item")])

    def test_lists_inside_lists(self):
        self.assertEqual(
            pieces("<ul><li>uno<ul><li>uno a</li><li>uno b</li></ul></li>"
                   "<li><p>due,</p><p>ancora due</p></li></ul>"),
            [text("uno", "item"), text("uno a", "item"), text("uno b", "item"),
             text("due, ancora due", "item")])

    def test_raised_and_lowered_figures_are_not_other_numbers(self):
        self.assertEqual(
            pieces("<p>Sono 10<sup>6</sup> e 10<sup>-3</sup> m<sup>2</sup> di H<sub>2</sub>O"
                   "<sup>[1]</sup>, il 19<sup>th</sup>.</p>"),
            [text("Sono 10⁶ e 10⁻³ m² di H₂O[1], il 19th.")])

    def test_quotes_and_loose_text(self):
        self.assertEqual(
            pieces("<blockquote><p>Prima.</p><p>Seconda.</p></blockquote>sciolto<p>terza</p>"),
            [text("Prima."), text("Seconda."), text("sciolto"), text("terza")])

    def test_code_keeps_its_lines_and_its_dollars(self):
        self.assertEqual(pieces("<pre><code>cd $HOME\necho $a$ b</code></pre>"),
                         [text("cd $HOME"), text("echo $a$ b")])
        for body, kind in (("<p>%s</p>", "text"), ("<ul><li>%s</li></ul>", "item")):
            self.assertEqual(
                pieces(body % r"Con <code>$a$ \(b\)</code> si va, $\mu$."),
                [text(r"Con $a$ \(b\) si va, μ.", kind)])

    def test_formulas_everywhere_there_is_text(self):
        self.assertEqual(
            pieces(r"<h2>La media $\mu$</h2><p>dove $\sigma<b>^2</b>$ è</p>"
                   r"<ul><li>\(y_1\)</li></ul>"
                   r"<table><tr><td>$\mu$</td><td>0</td></tr><tr><td>$\Sigma$</td><td>1</td></tr>"
                   "</table>"),
            [text("La media μ", "head"), text("dove σ² è"), text("y₁", "item"),
             {"kind": "table", "rows": [["μ", "0"], ["Σ", "1"]]}])

    def test_a_table_of_one_row_or_column_is_text(self):
        for rows in ("<tr><td>uno</td></tr><tr><td>due</td></tr>",
                     "<tr><td>uno</td><td>due</td></tr>",
                     "<tr><td>uno</td><td></td></tr><tr><td>due</td><td></td></tr>"):
            self.assertEqual(pieces("<table>%s</table>" % rows), [text("uno"), text("due")])

    def test_rows_are_as_long_as_the_longest(self):
        self.assertEqual(
            pieces("<table><tr><td>a</td><td>b<br>c</td></tr><tr><td>d</td></tr></table>"),
            [{"kind": "table", "rows": [["a", "b c"], ["d", ""]]}])

    def test_a_table_no_one_could_draw_is_text(self):
        rows = "<tr>%s</tr>%s" % ("<td>x</td>" * 100, "<tr><td>y</td></tr>" * 100)
        self.assertEqual({p["kind"] for p in pieces("<table>%s</table>" % rows)}, {"text"})


class AboutThePageTest(unittest.TestCase):
    def test_what_the_page_says_of_itself(self):
        result = read(html("", """<meta property="og:title" content="20:13Le biciclette sul ponte">
<meta property="og:site_name" content=" La  Gazzetta "><meta property="og:image" content="/f.jpg">
<link rel="canonical" href="/scienza/ponte?utm_source=x#su">"""), URL)
        result.pop("pieces")
        self.assertEqual(result, {
            "title": "Le biciclette sul ponte", "outlet": "La Gazzetta",
            "photo": "https://www.sito.test/f.jpg",
            "canonical": "https://www.sito.test/scienza/ponte"})

    def test_what_it_does_not_say(self):
        result = read(html(""), URL)
        self.assertEqual((result["title"], result["outlet"], result["photo"],
                          result["canonical"]), ("Titolo", "sito.test", None, None))

    def test_og_url_is_the_address_without_a_usable_link(self):
        head = ('<link rel="canonical" href="javascript:x">'
                '<meta property="og:url" content="https://sito.test/a">')
        self.assertEqual(read(html("", head), URL)["canonical"], "https://sito.test/a")

    def test_the_title_is_without_the_site_s_name(self):
        site = '<meta property="og:site_name" content="Quanta Magazine">'
        for title, heads, wanted in (
                ("Le biciclette | Milena Gabanelli", ["Le biciclette"], "Le biciclette"),
                ("Distribuzione normale - Wikipedia", ["Distribuzione normale", "Distribuzione"],
                 "Distribuzione normale"),
                ("Dune: parte due — Cinema", ["Dune", "Dune: parte due"], "Dune: parte due"),
                ("Dune: parte due", ["Dune: parte due", "Dune"], "Dune: parte due"),
                ("Covid-19 in Italia", ["Covid"], "Covid-19 in Italia"),
                ("Covid: i dati della settimana", ["Covid"], "Covid: i dati della settimana"),
                ("Covid - i dati | Il Sito", ["Covid"], "Covid - i dati | Il Sito"),
                ("Covid - i dati | Il Sito", ["Covid", "Covid - i dati"], "Covid - i dati"),
                ("Le biciclette · Cinema", ["Le biciclette"], "Le biciclette"),
                ("Le biciclette sul ponte", ["Le biciclette"], "Le biciclette sul ponte"),
                ("Le biciclette | Quanta Magazine", [], "Le biciclette"),
                ("| Quanta Magazine", [], "| Quanta Magazine"),
                ("Le biciclette | Milena Gabanelli", ["Altro"],
                 "Le biciclette | Milena Gabanelli")):
            page = html("".join("<h2>%s</h2><p>%s %s</p>" % (head, head, LONG) for head in heads),
                        site).replace(b"<title>Titolo<", b"<title>%s<" % title.encode("utf-8"))
            with self.subTest(title, heads=heads):
                self.assertEqual(read(page, URL)["title"], wanted)

    def test_there_is_always_a_title(self):
        page = html("").replace(b"<title>Titolo</title>", b"")
        self.assertEqual(read(page, URL)["title"], "sito.test")


class HostilePageTest(unittest.TestCase):
    def test_no_text_is_none(self):
        for body in (b"", b"<html><body></body></html>", b"\x00\xff" * 50, b"<html", b"<![x",
                     b'<html><body><img src="/a.png"></body></html>'):
            self.assertIsNone(read(body, URL), body)

    def test_characters_xml_does_not_take(self):
        page = html("<p>Prima\x0b&#1;&#xFFFE; dopo.</p>")
        self.assertIn("dopo.", read(page, URL)["pieces"][1]["text"])

    def test_entities_are_not_read(self):
        page = b'<!DOCTYPE html [<!ENTITY x SYSTEM "file:///etc/passwd">]>' + html("<p>&x; b</p>")
        self.assertNotIn("root:", str(read(page, URL)))

    def test_deep_markup(self):
        for tag in ("div", "b", "blockquote", "ul><li", "table><tr><td"):
            read(html("<%s>" % tag * 5000 + "x"), URL)  # whatever it gives, no exception


class FormulasTest(unittest.TestCase):
    def check(self, cases):
        for source, wanted in cases:
            with self.subTest(source):
                self.assertEqual(plain(source), wanted)

    def test_dollars_are_not_formulas(self):
        for prose in ("costa $5 e poi $10 in tutto", "da $5 a $10, o $ 12", "$5 (R$ 28) a testa",
                      "$5 million (R$ 28 million)", "US$100 o HK$ 780", "A$AP e Ke$ha", "solo 5$",
                      "$", "$$", "$$$", "due righe $a\nb$", "costa 10$, 20$ o 30$",
                      "il base (50$) e il pro (60$)", "50$/60$", "vale 10$; poi 20$.",
                      "da $5+tasse a 6$", "$HOME/bin:$PATH", "($AAPL/$TSLA)", "$HOME/bin:$ qui",
                      "$AAPL$", "$A/B$", "$first_name$", "da $$ a $$", "fascia $$ o $$$",
                      "2$y$", "$x$s"):
            self.assertEqual(plain(prose), prose)

    def test_symbols(self):
        self.check([
            (r"dove $\mu=0$ e \(y_1\)", "dove μ=0 e y₁"),
            (r"$\sigma^2$", "σ²"),
            (r"$k_{\text{lin}}$", "k_lin"),
            (r"$\mathcal{N}$", "N"),
            (r"$$a$$ e \[b\]", "a e b"),
            ("$2x + 1$, $0.7$, $N=25$, $K(x, x')$", "2x + 1, 0.7, N=25, K(x, x')"),
        ])

    def test_indices_and_powers(self):
        self.check([
            (r"$\sigma_i^2$", "σᵢ²"),
            (r"$\Sigma_{ij}$ e $x_{t-1}$", "Σᵢⱼ e xₜ₋₁"),
            ("$C^{-1}$ e $B^T$", "C⁻¹ e Bᵀ"),
            (r"$k^{\ast}$, $90^\circ$", "k*, 90°"),
            (r"$x_\mathrm{max}$", "x_max"),
            (r"$\int_0^{2\pi}e$", "∫₀^(2π)e"),
            (r"$\hat{x}_i$ e $\overline{\mu}^\top$", "x\u0302ᵢ e μ\u0305ᵀ"),
            (r"$f''(x)$ e $10\%$", "f′′(x) e 10%"),
            ("$P_{X,Y}$ e $P_X$", "P_(X,Y) e P_X"),
            (r"$e^{-\frac{1}{2l^2}(x_1 - x_2)^2}$", "e^(-1/(2l²)(x₁ - x₂)²)"),
        ])

    def test_spaces_and_fractions(self):
        self.check([
            (r"$N \times N$", "N × N"),
            (r"$y_2 \in \mathcal{N}(\mu, \sigma)$", "y₂ ∈ N(μ, σ)"),
            (r"$\frac{1}{2}$, $\dfrac{a+b}{n}$, $\tfrac12$, $\frac{dy}{dx}$",
             "1/2, (a+b)/n, 1/2, dy/dx"),
            (r"$\frac{\partial f}{\partial x}$ e $p(y\mid x)$", "∂ f/∂ x e p(y | x)"),
            (r"$\{a, b\}$", "{a, b}"),
            (r"\[\begin{bmatrix} 0 \\ 1 \end{bmatrix}\]", "[ 0; 1 ]"),
            (r"$$\left( a \ne b \right)$$", "( a ≠ b )"),
        ])

    def test_letters_written_as_mathematics(self):
        self.assertEqual(plain("ℒ, ℛ e 𝑥 ma ½ e ﬁ"), "L, R e x ma ½ e ﬁ")

    def test_what_is_not_understood_stays_as_written(self):
        for source in (r"$\frobnicate{x} + 1$", r"$\frac{1$", r"\(a", r"$x}$", r"$\hat{x_i}$",
                       "$" + "{" * 1500 + "}" * 1500 + "$", "$%s$" % ("x" * 5000)):
            self.assertEqual(plain(source), source)

    def test_a_formula_comes_out_whole_or_as_written(self):
        for source in ("$a % b$", r"$\sqrt[3]{x}$", r"$\underline{x}$", r"$x \ref{a}$",
                       r"$\widehat{x_i}$", r"$\begin{vmatrix} a & b \end{vmatrix}$",
                       r"$a \input{b}$"):
            with self.subTest(source):
                self.assertEqual(plain(source), source)

    def test_no_file_is_read(self):
        self.assertNotIn("root:", plain(r"$\input{/etc/passwd}$"))

    def test_text_made_to_be_slow(self):
        start = time.monotonic()
        for source in ("$", "$$", r"\(", r"\[", "$5 ", "$a ", r"\\("):
            plain(source * 100000)
        self.assertLess(time.monotonic() - start, 5)


if __name__ == "__main__":
    unittest.main()
