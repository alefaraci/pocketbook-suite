"""The "nothing invented" check: what it lets through and what it reports, in both
directions. Where the rule is known to be wrong the case is pinned too, under a name that
says so, so that a change of rule shows up here."""
import os
import re
import unittest

from news import checks

PROMPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "news",
                      "prompts", "write.md")

TITLE = "Un titolo senza cifre né nomi"
SUMMARY = "Un sommario senza cifre né nomi, di una frase sola."


def art(*paragraphs, title=TITLE, summary=SUMMARY):
    return {"title": title, "summary": summary, "paragraphs": list(paragraphs)}


def src(text="", outlet="Esempio Notizie", lang="it", own=False, title="Titolo della fonte"):
    return {"outlet": outlet, "lang": lang, "own": own, "title": title, "time": 1797336000,
            "text": text, "paragraphs": [p for p in text.split("\n\n") if p],
            "url": "https://www.esempio.it/1", "photo": None}


def check(written, *source_texts, **source_fields):
    """The problems of an article of one paragraph against sources with these texts."""
    return checks.invented(art(written), [src(text, **source_fields) for text in source_texts])


class NumbersTest(unittest.TestCase):
    def test_same_number_written_differently(self):
        self.assertEqual(check("In piazza c'erano 1300 persone.", "In piazza 1.300 persone."), [])

    def test_a_number_no_source_has(self):
        self.assertEqual(check("In piazza c'erano 2.400 persone.", "In piazza 1.300 persone."),
                         ["number:2400"])

    def test_small_numbers_may_be_words_in_the_source(self):
        self.assertEqual(check("I feriti sono 3.", "I feriti sono tre."), [])
        self.assertEqual(check("Da 0 a 12, poi 7 e 08 e 012.", "Niente cifre qui."), [])
        self.assertEqual(check("Erano in 13.", "Erano in tredici."), ["number:13"])

    def test_separators(self):
        """Dots, commas and spaces between digits are dropped on both sides: 1.300, 1,300
        and 1 300 are 1300, and 1,5 is 15."""
        same = [
            ("1.300 persone", "1,300 people"),
            ("1,300 persone", "1.300 persone"),
            ("1 300 persone", "1.300 persone"),
            ("1.300 persone", "1 300 persone"),
            ("1\u00a0300 persone", "1300 persone"),  # no-break space
            ("1\u202f300 persone", "1300 persone"),  # narrow no-break space
            ("1\u2009300 persone", "1300 persone"),  # thin space
            ("1300 persone", "1\u00a0300 persone"),
            ("2 500 000 euro", "2.500.000 euro"),
            ("1,5 milioni", "1.5 million"),
            ("cresce dell'1,5%", "up 1.5%"),
            ("cresce dell'1,5 %", "cresce dell'1,5%"),
            ("€ 2,4 miliardi", "2.4 billion euros"),
            ("2,4 miliardi di euro", "€ 2,4 miliardi"),
            ("1.234.567,89 euro", "1,234,567.89 euros"),
            ("１３００ persone", "1300 persone"),  # full-width digits
        ]
        for written, source in same:
            with self.subTest(written=written, source=source):
                self.assertEqual(check(written, source), [])

    def test_years_times_dates_ordinals(self):
        same = [
            ("Nel 2026 il voto.", "The vote is in 2026."),
            ("Alle 17:30 la conferenza.", "Conferenza alle 17:30."),
            ("Alle 17.30 la conferenza.", "Conferenza alle 17.30."),
            ("Il 15 dicembre 2026.", "On 15/12/2026."),
            ("Il 15 dicembre 2026.", "Published 2026-12-15."),
            ("Il 5 marzo 2026.", "Il 05/03/2026."),
            ("Al 15º giro.", "On the 15th lap."),
            ("Al 15° giro, il 21esimo.", "Il 15º giro e il 21º."),
            ("Tra il 2025 e il 2026.", "Nel 2025-2026."),
            ("Tra 24.000 e 25.000.", "24.000-25.000 persone."),
        ]
        for written, source in same:
            with self.subTest(written=written, source=source):
                self.assertEqual(check(written, source), [])
        self.assertEqual(check("Alle 18:45 la conferenza.", "Conferenza alle 17:30."),
                         ["number:18", "number:45"])
        self.assertEqual(check("Nel 2026 il voto.", "Si vota l'anno prossimo."),
                         ["number:2026"])

    def test_glued_to_letters(self):
        same = [
            ("La rete 5G e la F1.", "Niente cifre qui."),  # up to 12: exempt
            ("Il Covid-19.", "Covid-19 cases."),
            ("Il nuovo iPhone 17 e l'A320.", "The iPhone 17, an A320."),
            ("Il G20 di Roma.", "The G20 summit."),
            ("Pesa 300kg.", "It weighs 300 kg."),
        ]
        for written, source in same:
            with self.subTest(written=written, source=source):
                self.assertEqual(check(written, source), [])
        self.assertEqual(check("Il Covid-19.", "I casi di Covid."), ["number:19"])
        self.assertEqual(check("Il G20 di Roma.", "Il vertice di Roma."), ["number:20"])

    def test_whole_numbers_not_substrings(self):
        self.assertEqual(check("Erano 1300.", "Erano 13000."), ["number:1300"])
        self.assertEqual(check("Erano 13000.", "Erano 1300."), ["number:13000"])
        self.assertEqual(check("Erano 1.300.", "Erano 13.000."), ["number:1300"])
        # a part of a longer number is not that number
        self.assertEqual(check("Erano 300.", "Erano 1.300."), ["number:300"])
        self.assertEqual(check("Il 45 per cento.", "Il 2,45 per cento."), ["number:45"])

    def test_two_numbers_side_by_side_are_not_one(self):
        """A space joins digits only as a thousands separator (groups of three after one to
        three digits). In a source, where that reading is doubtful, the two readings both
        count; in the article a group is the joined number and nothing else."""
        self.assertEqual(check("Nel 2025 300 persone.", "300 persone nel 2025."), [])
        self.assertEqual(check("Erano 2025300.", "Nel 2025 300 persone."), ["number:2025300"])
        # "15 300": the 15th and 300 people, or 15,300
        self.assertEqual(check("Il 15, in 300.", "Il 15 300 persone in piazza."), [])
        self.assertEqual(check("Erano 15.300.", "Il 15 300 persone in piazza."), [])
        self.assertEqual(check("Il 15 300 persone in piazza.", "Il 15 dicembre, 300 persone."),
                         ["number:15300"])
        self.assertEqual(check("Erano 15 300.", "Erano 15 400."), ["number:15300"])
        self.assertEqual(check("Erano 1 300.", "Erano 13000."), ["number:1300"])
        self.assertEqual(check("Erano 1 300.", "Erano 300."), ["number:1300"])

    def test_a_round_number_written_with_a_space(self):
        """Its parts are small or zero, and it is still a number no source has."""
        for written, number in (("Erano 12 000.", "12000"), ("Erano 5 000.", "5000"),
                                ("Erano 10 000 000.", "10000000"),
                                ("Erano 12\u00a0000.", "12000")):
            with self.subTest(written=written):
                self.assertEqual(check(written, "Niente cifre qui."), ["number:" + number])
                self.assertEqual(check(written, "Erano 12, poi 5, poi 10."), ["number:" + number])
        self.assertEqual(check("Erano 12 000.", "Erano 12.000."), [])

    def test_known_limits(self):
        """Pinned, not wanted: what the reduction to digits costs."""
        # a decimal and the integer with the same digits are the same number
        self.assertEqual(check("Erano 15.", "Cresce dell'1,5%."), [])
        self.assertEqual(check("Cresce dello 0,5% e dell'1,2%.", "Niente cifre qui."), [])
        # a time or a date written with other separators is another number
        self.assertEqual(check("Alle 17.30.", "Alle 17:30."), ["number:1730"])
        self.assertEqual(check("Alle 17:30.", "Alle 17.30."), ["number:17", "number:30"])
        self.assertEqual(check("Il 15 dicembre 2026.", "Am 15.12.2026."),
                         ["number:15", "number:2026"])
        # a number over twelve that the source writes in words
        self.assertEqual(check("Erano 20.", "There were twenty."), ["number:20"])

    def test_a_trillion_is_a_thousand_miliardi(self):
        # The one conversion: Italian has no other right way to say an English trillion.
        for source, written in (("1.5 trillion", "1.500 miliardi"),
                                ("2 trillion", "2.000 miliardi"),
                                ("$1.25 trillion", "1.250 miliardi"),
                                ("0.5 trillion", "500 miliardi"),
                                ("1.5 TRILLION", "1.500 Miliardi"),
                                ("1.5\u00a0trillion", "1.500\u00a0miliardi"),
                                ("1.5  trillion", "1.500 miliardi"),
                                ("1.3 trillion", "1.300 miliardi")):
            text = "The fund is worth %s dollars." % source
            self.assertEqual(check("Il fondo vale %s di dollari." % written, text, lang="en"),
                             [], source)
            self.assertEqual(checks.invented(art("Niente.", title="Un fondo da %s" % written),
                                             [src(title="A fund of %s" % source, lang="en")]),
                             [], source)

    def test_only_that_number_and_only_before_that_word(self):
        source = "The fund is worth 1.5 trillion dollars."
        for written, problem in (("Vale 1.500 milioni.", "number:1500"),
                                 ("Vale 1.500 dollari.", "number:1500"),
                                 ("Vale 1.500.", "number:1500"),
                                 ("Vale 15.000 miliardi.", "number:15000"),
                                 ("Vale 150 miliardi.", "number:150"),
                                 ("Vale 1.500,5 miliardi.", "number:15005"),
                                 ("Vale 1 500 miliardi.", "number:1500"),
                                 ("Vale 1.500miliardi.", "number:1500"),
                                 ("Vale 1.500 miliardini.", "number:1500"),
                                 # the same number somewhere else is still nobody's
                                 ("Vale 1.500 miliardi, per 1.500 persone.", "number:1500")):
            self.assertEqual(check(written, source), [problem], written)
        # a billion is no trillion, and a number the program cannot read is none either
        for source in ("It is worth 1.5 billion.", "It is worth 1.5 million.",
                       "It is worth 1,5 trillion.", "It is worth 1.5trillion.",
                       "It is worth 1.5 trillionaires.", "It is worth one trillion."):
            self.assertEqual(check("Vale 1.500 miliardi.", source), ["number:1500"], source)
        self.assertEqual(check("Vale 1.200.000 miliardi.", "It is worth 1,200 trillion."),
                         ["number:1200000"])

    def test_known_limit_a_trillion_left_as_it_is(self):
        """Pinned, not wanted: "trilioni" is another number in Italian, with the same
        digits as the source's."""
        self.assertEqual(check("Vale 1,5 trilioni.", "It is worth 1.5 trillion."), [])

    def test_title_and_summary_are_checked(self):
        sources = [src("In piazza 1.300 persone.")]
        article = art("In piazza 1.300 persone.", title="In piazza 2.400 persone",
                      summary="Erano 5.000 secondo gli organizzatori.")
        self.assertEqual(checks.invented(article, sources), ["number:2400", "number:5000"])

    def test_any_source_and_its_title_count(self):
        sources = [src("Niente cifre qui."), src("Erano 2.400.", title="Sciopero del 17"),
                   src("In piazza 1.300 persone.", lang="en")]
        self.assertEqual(checks.invented(art("Il 17 erano 2400, poi 1300."), sources), [])

    def test_each_number_once_and_only_a_few(self):
        self.assertEqual(check("Erano 99, poi 99, poi ancora 99.", "Niente cifre qui."),
                         ["number:99"])
        many = " ".join("%d," % n for n in range(100, 160))
        problems = check("Le cifre: " + many, "Niente cifre qui.")
        self.assertEqual(problems, ["number:%d" % n for n in range(100, 100 + checks.PER_KIND)])

    def test_endless_number(self):
        problems = check("Il numero " + "7" * 6000 + " non esiste.", "Niente cifre qui.")
        self.assertEqual(len(problems), 1)
        self.assertTrue(problems[0].startswith("number:7777"))
        self.assertLessEqual(len(problems[0]), len("number:") + checks.MAX_SHOWN + 1)
        self.assertEqual(check("Il numero " + "7" * 6000 + ".", "Ed ecco " + "7" * 6000 + "."),
                         [])


class QuotesTest(unittest.TestCase):
    SOURCE = ("Il corteo è arrivato in piazza alle cinque. «Non ci fermeremo mai», ha detto "
              "il portavoce. “Vogliamo solo essere ascoltati”, ha aggiunto. Poi: "
              "\"Torneremo domani mattina\".")

    def test_invented_quote(self):
        problems = check("«Non ci fermeremo mai, ha detto» il portavoce.", self.SOURCE)
        self.assertEqual(problems, ["quote:Non ci fermeremo mai, ha detto"])

    def test_not_checked_when_a_source_is_not_italian(self):
        sources = [src(self.SOURCE), src("They will never stop.", lang="en")]
        article = art("«Non ci fermeremo mai, ha detto» il portavoce.")
        self.assertEqual(checks.invented(article, sources), [])

    def test_the_three_kinds_of_marks(self):
        for written in ("«Non ci fermeremo mai»", "“Non ci fermeremo mai”",
                        "\"Non ci fermeremo mai\"", "«Vogliamo solo essere ascoltati»",
                        "“Torneremo domani mattina”", "\"Vogliamo solo essere ascoltati\""):
            with self.subTest(written=written):
                self.assertEqual(check("Il portavoce: %s." % written, self.SOURCE), [])
        for written in ("«Non ci arrenderemo mai»", "“Non ci arrenderemo mai”",
                        "\"Non ci arrenderemo mai\""):
            with self.subTest(written=written):
                self.assertEqual(check("Il portavoce: %s." % written, self.SOURCE),
                                 ["quote:Non ci arrenderemo mai"])

    def test_case_spacing_and_punctuation_do_not_count(self):
        for written in ("«NON CI FERMEREMO MAI»", "« non ci  fermeremo\u00a0mai »",
                        "«Non ci fermeremo mai.»", "«Non ci fermeremo mai!»",
                        "“Vogliamo solo essere ascoltati,”",
                        "«Vogliamo solo: essere ascoltati»"):
            with self.subTest(written=written):
                self.assertEqual(check("Il portavoce: %s" % written, self.SOURCE), [])

    def test_apostrophes(self):
        source = "«L’accordo c’è, e lo firmeremo all’alba», ha detto."
        self.assertEqual(check("«L'accordo c'è, e lo firmeremo all'alba»", source), [])
        self.assertEqual(check("«L’accordo c’è, e lo firmeremo all’alba»",
                               source.replace("’", "'")), [])

    def test_short_passages_are_not_checked(self):
        self.assertEqual(check("Ha detto «basta così» e poi «mai più».", self.SOURCE), [])
        self.assertEqual(check("Il cosiddetto «decreto X».", self.SOURCE), [])
        self.assertEqual(check("Ha detto «basta così!!» due volte.", self.SOURCE),
                         ["quote:basta così!!"])  # twelve characters

    def test_nested_marks(self):
        source = "«Mi ha risposto: “non ci fermeremo mai” ed è uscito», racconta."
        self.assertEqual(check("«Mi ha risposto: \"non ci fermeremo mai\" ed è uscito»", source),
                         [])
        self.assertEqual(check("«Mi ha risposto: “non ci arrenderemo” ed è uscito»", source),
                         ["quote:Mi ha risposto: “non ci arrenderemo” ed è uscito"])

    def test_unbalanced_marks(self):
        # never closed: everything after the mark is the passage
        self.assertEqual(check("Il portavoce: «Non ci arrenderemo mai, è certo.", self.SOURCE),
                         ["quote:Non ci arrenderemo mai, è certo."])
        self.assertEqual(check("Il portavoce: «Non ci fermeremo mai", self.SOURCE), [])
        # a closing mark with nothing open is nothing
        self.assertEqual(check("Il portavoce non si arrende mai» e va via.", self.SOURCE), [])
        self.assertEqual(check("Finito» e poi «Non ci fermeremo mai».", self.SOURCE), [])

    def test_mixed_marks_close_each_other(self):
        self.assertEqual(check("Ha detto “Non ci fermeremo mai\" e basta.", self.SOURCE), [])
        self.assertEqual(check("Ha detto \"Non ci arrenderemo mai” e basta.", self.SOURCE),
                         ["quote:Non ci arrenderemo mai"])

    def test_the_passage_must_be_in_one_source(self):
        sources = [src("«Non ci fermeremo», ha detto."), src("«Mai più così», ha risposto.")]
        self.assertEqual(checks.invented(art("«Non ci fermeremo mai più così»"), sources),
                         ["quote:Non ci fermeremo mai più così"])
        self.assertEqual(checks.invented(art("«Non ci fermeremo» e «Mai più così»"), sources),
                         [])

    def test_a_source_title_counts(self):
        sources = [src("Il testo non lo ripete.", title="«Non ci fermeremo mai»: il corteo")]
        self.assertEqual(checks.invented(art("«Non ci fermeremo mai»"), sources), [])

    def test_title_and_summary_are_checked(self):
        article = art("Il corteo è arrivato in piazza.", title="«Non ci arrenderemo mai»",
                      summary="Il portavoce: “Siamo pronti a tutto”.")
        self.assertEqual(checks.invented(article, [src(self.SOURCE)]),
                         ["quote:Non ci arrenderemo mai", "quote:Siamo pronti a tutto"])

    def test_a_passage_is_one_unbroken_run_of_a_source(self):
        """What rule 6 of prompts/write.md tells the model: where a source interrupts a
        quotation, the parts are quoted one by one, or the break is kept."""
        source = "«Non ci fermeremo – ha detto il portavoce – finché non ci ascoltano»."
        self.assertEqual(check("«Non ci fermeremo finché non ci ascoltano»", source),
                         ["quote:Non ci fermeremo finché non ci ascoltano"])
        self.assertEqual(check("«Non ci fermeremo – ha detto il portavoce – finché non ci "
                               "ascoltano»", source), [])
        self.assertEqual(check("«Non ci fermeremo», ha detto, «finché non ci ascoltano»",
                               source), [])
        source = "«Andremo avanti», ha detto. «Fino alla fine»."
        self.assertEqual(check("«Andremo avanti. Fino alla fine»", source),
                         ["quote:Andremo avanti. Fino alla fine"])
        self.assertEqual(check("«Andremo avanti» e «Fino alla fine»", source), [])

    def test_a_long_passage_is_shown_short(self):
        passage = "Parole che nessuno ha detto " * 50
        problems = check("«%s»" % passage, self.SOURCE)
        self.assertEqual(len(problems), 1)
        self.assertTrue(problems[0].startswith("quote:Parole che nessuno ha detto"))
        self.assertLessEqual(len(problems[0]), len("quote:") + checks.MAX_SHOWN + 1)
        self.assertNotIn("\n", problems[0])

    def test_only_a_few(self):
        written = " ".join("«Frase inventata numero %s»" % word for word in
                           ("uno", "due", "tre", "quattro", "cinque", "sei", "sette", "otto"))
        self.assertEqual(len(check(written, self.SOURCE)), checks.PER_KIND)


# The outlets of the spec's starting list that are not `own`: how an Italian paper names
# each, and texts that only look like it.
STARTING = [
    ("Il Post", ["Lo scrive il Post.", "Secondo un articolo del Post.", "Si legge sul Post.",
                 "Il Post ha ricostruito la vicenda.", "Lo scrive IL POST."],
     ["Dopo il post su X del ministro.", "Il post di Trump sui dazi.", "Un post molto letto.",
      "Lo scrive il Washington Post."]),
    ("Open", ["Lo ha detto a Open.", "Secondo Open, no."],
     ["Un programma open source.", "OpenAI ha un nuovo modello.", "Un open day."]),
    ("Il Sole 24 Ore", ["Lo scrive il Sole 24 Ore.", "Un'analisi del Sole 24 Ore.",
                        "Si legge sul Sole 24 Ore.", "Lo scrive Il Sole 24 ORE."],
     ["C'è il sole 24 ore su 24.", "Aperto 24 ore."]),
    ("Sky TG24", ["Lo ha detto a Sky TG24.", "Ospite di Sky Tg24."],
     ["Lo ha detto a Sky.", "Su Sky Sport."]),
    ("Wall Street Italia", ["Secondo Wall Street Italia."], ["A Wall Street i titoli salgono."]),
    ("Galileo", ["Lo spiega Galileo.", "Un articolo di Galileo."], ["Un metodo galileiano."]),
    ("Astrospace", ["Lo scrive Astrospace.", "Secondo AstroSpace."], ["Un'azienda aerospaziale."]),
    ("Reuters", ["Lo riporta Reuters.", "Secondo la Reuters.", "Fonti citate da REUTERS."],
     ["Il Reutersgate."]),
    ("BBC", ["Lo ha detto alla BBC.", "Un'inchiesta della Bbc."], ["Una sigla minuscola, bbc."]),
    ("The New York Times", ["Lo scrive il New York Times.", "Un'inchiesta del New York Times.",
                            "Si legge sul New York Times.", "Lo scrive The New York Times."],
     ["Il sindaco di New York.", "A Times Square."]),
    ("The Economist", ["Lo scrive l'Economist.", "La copertina dell’Economist.",
                       "Si legge sull'Economist.", "Lo scrive The Economist."],
     ["Lo dice un economista."]),
    ("Bloomberg Europe", ["Secondo Bloomberg Europe."], ["I mercati in Europa."]),
    ("Forbes", ["La classifica di Forbes.", "Secondo Forbes."], []),
    ("Business Insider", ["Lo riporta Business Insider."], ["Un insider del business."]),
    ("Big Think", ["Un articolo di Big Think."], ["Un big della politica."]),
    ("MIT Technology Review", ["Lo scrive la MIT Technology Review.",
                               "Secondo Mit Technology Review."], ["I ricercatori del MIT."]),
    ("TechCrunch", ["Lo riporta TechCrunch.", "Secondo Techcrunch."], []),
    ("MacRumors", ["Secondo MacRumors.", "Lo anticipa Macrumors."], ["Il nuovo Mac."]),
    ("AppleInsider", ["Secondo AppleInsider."], ["Apple ha presentato il telefono."]),
    ("NOS", ["Lo riferisce la NOS.", "Secondo l'emittente Nos."], ["Lo dice un nostro lettore."]),
    ("NL Times", ["Lo riporta NL Times.", "Secondo Nl Times."], ["Lo scrive il Times."]),
    ("DutchNews.nl", ["Secondo DutchNews.nl.", "Lo riporta DutchNews.", "Secondo Dutchnews."],
     ["Le dutch news.", "Secondo DutchNewsXnl."]),
    ("Het Parool", ["Lo scrive Het Parool.", "Lo scrive il Parool.", "Un'intervista del Parool."],
     []),
    ("AT5", ["Lo riferisce AT5.", "L'emittente At5."], ["Sull'autostrada A5."]),
    ("I amsterdam", ["Il programma è su I amsterdam.", "Il sito I Amsterdam."],
     ["Una mostra ad Amsterdam.", "All'Amsterdam Dance Event.", "I musei di Amsterdam."]),
    ("Formula1.com", ["Secondo Formula1.com.", "Lo riporta Formula1."],
     ["Il mondiale di Formula 1."]),
    ("FormulaPassion", ["Secondo FormulaPassion.", "Lo scrive Formulapassion."],
     ["La passione per la Formula 1."]),
    ("Vaielettrico", ["Lo scrive Vaielettrico."], ["Un motore elettrico."]),
    ("Electrek", ["Lo riporta Electrek."], []),
    ("Il Libraio", ["Lo scrive il Libraio.", "La classifica del Libraio."],
     ["Lo racconta il libraio del paese.", "Il libraio di Kabul."]),
]
OWN = ["Youtrend", "ISPI", "The World Economic Forum", "Apple Newsroom", "Anthropic", "Claude",
       "OpenAI", "ESA"]


class OutletsTest(unittest.TestCase):
    def named(self, written, outlet, own=False):
        """The `outlet:` problems of a text against one source."""
        problems = checks.invented(art(written), [src("Un testo.", outlet=outlet, own=own)])
        return [problem for problem in problems if problem.startswith("outlet:")]

    def test_outlet_named(self):
        self.assertEqual(checks.invented(art("Lo riporta Reuters."),
                                         [src("Un testo.", outlet="Reuters")]),
                         ["outlet:Reuters"])

    def test_own_outlet_may_be_named(self):
        self.assertEqual(self.named("Apple ha presentato il telefono.", "Apple Newsroom", True),
                         [])
        self.assertEqual(self.named("Lo dice Apple Newsroom.", "Apple Newsroom", True), [])
        self.assertEqual(self.named("Lo dice Apple Newsroom.", "Apple Newsroom", False),
                         ["outlet:Apple Newsroom"])

    def test_every_starting_outlet(self):
        for outlet, found, not_found in STARTING:
            for written in found:
                with self.subTest(outlet=outlet, written=written):
                    self.assertEqual(self.named(written, outlet), ["outlet:" + outlet])
            for written in not_found:
                with self.subTest(outlet=outlet, written=written):
                    self.assertEqual(self.named(written, outlet), [])
        for outlet in OWN:
            with self.subTest(outlet=outlet):
                self.assertEqual(self.named("Lo ha annunciato %s." % outlet, outlet, True), [])
                self.assertEqual(self.named("Lo ha annunciato %s." % outlet, outlet),
                                 ["outlet:" + outlet])

    def test_whole_words(self):
        for written in ("Secondo REUTERS, no.", "(Reuters)", "Reuters: no",
                        "L'agenzia «Reuters»", "Reuters"):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, "Reuters"), ["outlet:Reuters"])
        for written in ("Il Reutersgate.", "PreReuters", "Reuters2", "Reuters_it"):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, "Reuters"), [])

    def test_a_capital_in_the_name_is_a_capital_in_the_text(self):
        """The rest is compared without minding the case."""
        for outlet, written in (("Reuters", "Secondo REUTERS."), ("BBC", "La Bbc."),
                                ("TechCrunch", "Secondo TECHCRUNCH."),
                                ("astrospace", "Secondo Astrospace e ASTROSPACE."),
                                ("iPhone Italia", "Secondo Iphone Italia.")):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, outlet), ["outlet:" + outlet])
        for outlet, written in (("Reuters", "Secondo reuters."), ("BBC", "La bbc."),
                                ("Open", "Il software open source."),
                                ("iPhone Italia", "Secondo iPhone italia.")):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, outlet), [])

    def test_names_of_several_words_or_with_punctuation(self):
        cases = [
            ("Il Sole 24 Ore", "Lo scrive Il Sole 24 Ore."),
            ("Il Sole 24 Ore", "Lo scrive IL SOLE  24\u00a0ORE."),
            ("DutchNews.nl", "Secondo DutchNews.nl, no."),
            ("Sky TG24", "Lo ha detto a Sky\u00a0TG24."),
            ("C++ (Notizie)", "Lo scrive C++ (Notizie)."),
            ("[Notizie] Oggi", "Lo scrive [Notizie] Oggi."),
            ("L'Espresso", "Lo scrive L’Espresso."),
            ("Barron's", "Lo riporta Barron’s."),
            ("Barron’s", "Lo riporta Barron's."),
        ]
        for outlet, written in cases:
            with self.subTest(written=written):
                self.assertEqual(self.named(written, outlet), ["outlet:" + outlet])
        self.assertEqual(self.named("Secondo DutchNewsXnl.", "DutchNews.nl"), [])
        self.assertEqual(self.named("Lo scrive 'Notizie' Oggi.", "[Notizie] Oggi"), [])

    def test_without_its_article_after_an_italian_one(self):
        """A name that begins with an article is also its rest, when an Italian article or
        an article joined to a preposition stands right before it."""
        found = [
            ("Il Post", ["il Post", "Il Post", "del Post", "dal Post", "al Post", "sul Post",
                         "nel Post", "col Post", "Dal Post"]),
            ("The Economist", ["l'Economist", "l’Economist", "dell'Economist", "dall’Economist",
                               "all'Economist", "sull'Economist", "nell'Economist",
                               "L'Economist", "l' Economist"]),
            ("La Stampa", ["la Stampa", "della Stampa", "dalla Stampa", "alla Stampa",
                           "sulla Stampa", "nella Stampa"]),
            ("Lo Spazio", ["lo Spazio", "dello Spazio", "sullo Spazio"]),
            ("I Siciliani", ["i Siciliani", "dei Siciliani", "sui Siciliani", "nei Siciliani"]),
            ("Gli Stati Generali", ["gli Stati Generali", "degli Stati Generali"]),
            ("Le Scienze", ["le Scienze", "delle Scienze", "sulle Scienze"]),
            ("L'Espresso", ["l'Espresso", "dell’Espresso", "sull'Espresso", "L’Espresso"]),
            ("Het Parool", ["il Parool", "del Parool"]),
            ("De Volkskrant", ["il Volkskrant", "del Volkskrant", "De Volkskrant"]),
            ("il Foglio", ["del Foglio", "sul Foglio", "Il Foglio", "il Foglio"]),
            ("THE Verge", ["il Verge", "del Verge"]),
        ]
        for outlet, forms in found:
            for form in forms:
                with self.subTest(outlet=outlet, form=form):
                    self.assertEqual(self.named("Si legge %s di oggi." % form, outlet),
                                     ["outlet:" + outlet])
        not_found = [
            ("Il Post", ["Washington Post", "un Post", "ogni Post", "di Post", "il post",
                         "del post", "ilPost", "sulPost"]),
            ("The Economist", ["un Economist", "l'economist", "Economist"]),
            ("La Stampa", ["la stampa", "della stampa", "una Stampa"]),
            ("L'Espresso", ["l'espresso", "L'espresso", "un Espresso", "dell'espresso"]),
            ("I amsterdam", ["l'Amsterdam", "la Amsterdam", "dell'Amsterdam"]),
        ]
        for outlet, forms in not_found:
            for form in forms:
                with self.subTest(outlet=outlet, form=form):
                    self.assertEqual(self.named("Si legge %s di oggi." % form, outlet), [])

    def test_a_name_typed_with_spaces_around(self):
        self.assertEqual(self.named("Si legge sul Post.", "  Il \t Post \n"),
                         ["outlet:Il Post"])
        self.assertEqual(self.named("Lo riporta DutchNews.", " DutchNews.nl "),
                         ["outlet:DutchNews.nl"])

    def test_without_its_site_ending(self):
        for outlet, written in (("DutchNews.nl", "Lo riporta DutchNews."),
                                ("Formula1.com", "Lo riporta Formula1."),
                                ("Il Foglio.it", "Si legge sul Foglio."),
                                ("Notizie.info", "Lo riporta Notizie.")):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, outlet), ["outlet:" + outlet])
        for outlet, written in (("Formula1.com", "Il mondiale di Formula 1."),
                                ("Notizie.online", "Lo riporta Notizie."),  # not an ending
                                ("U.S. News", "Lo riporta U."), (".com", "Lo riporta com.")):
            with self.subTest(written=written):
                self.assertEqual(self.named(written, outlet), [])

    def test_ordinary_words_are_not_names(self):
        self.assertEqual(self.named("Un programma open source.", "Open"), [])
        self.assertEqual(self.named("Dopo il post pubblicato dal ministro.", "Il Post"), [])
        self.assertEqual(self.named("Il post di Trump sui dazi.", "Il Post"), [])
        self.assertEqual(self.named("Il libraio di Kabul.", "Il Libraio"), [])
        self.assertEqual(self.named("OpenAI e gli openspace.", "Open"), [])

    def test_known_limit_part_of_a_name(self):
        """Pinned, not wanted: a name shortened in another way than by its article or its
        site ending is not found."""
        self.assertEqual(self.named("Lo scrive il Sole.", "Il Sole 24 Ore"), [])
        self.assertEqual(self.named("Lo scrive Il Sole.", "Il Sole 24 Ore"), [])
        self.assertEqual(self.named("Secondo Bloomberg.", "Bloomberg Europe"), [])
        self.assertEqual(self.named("Lo scrive il Times.", "The New York Times"), [])

    def test_known_limit_ordinary_word_with_a_capital(self):
        """Pinned, not wanted: a name that is also a word, or another name, is found where
        that one has a capital."""
        self.assertEqual(self.named("Open source è la parola d'ordine.", "Open"), ["outlet:Open"])
        self.assertEqual(self.named("La nave di Open Arms.", "Open"), ["outlet:Open"])
        self.assertEqual(self.named("I satelliti del sistema Galileo.", "Galileo"),
                         ["outlet:Galileo"])
        self.assertEqual(self.named("Scrive sul Post di Washington.", "Il Post"),
                         ["outlet:Il Post"])

    def test_title_and_summary_are_checked(self):
        sources = [src("Un testo.", outlet="Reuters"), src("Un altro.", outlet="BBC", lang="en")]
        article = art("Niente nomi.", title="Lo dice la BBC", summary="Lo conferma Reuters.")
        self.assertEqual(checks.invented(article, sources), ["outlet:Reuters", "outlet:BBC"])

    def test_each_outlet_once(self):
        sources = [src("Uno.", outlet="Reuters"), src("Due.", outlet="reuters")]
        self.assertEqual(checks.invented(art("Reuters, ancora Reuters."), sources),
                         ["outlet:Reuters"])

    def test_own_in_one_source_is_own(self):
        sources = [src("Uno.", outlet="ESA", lang="en", own=True), src("Due.", outlet="ESA")]
        self.assertEqual(checks.invented(art("L'ESA ha lanciato il satellite."), sources), [])

    def test_names_that_are_not_names(self):
        for outlet in ("", "   ", None, 7, "...", "«»", "'", "L'"):
            with self.subTest(outlet=outlet):
                self.assertEqual(self.named("Un testo qualsiasi... «» 7 l'altro", outlet), [])

    def test_outlet_pattern(self):
        self.assertIsNone(checks.outlet("..."))
        self.assertIsNone(checks.outlet(None))
        found = checks.outlet("Il Post").search("Lo scrive il Post, oggi")
        self.assertEqual(found.group(), "il Post")
        self.assertIsNotNone(checks.outlet("  Il \t Post ").search("Si legge sul Post."))
        self.assertIsNotNone(checks.outlet(" DutchNews.nl\n").search("Lo riporta DutchNews."))


class AddressesTest(unittest.TestCase):
    def test_addresses(self):
        for written in ("Su https://esempio.it la lista.", "Su http://esempio.it/a?b=1.",
                        "Su HTTPS://ESEMPIO.IT.", "Vedi www.esempio.it.", "Vedi WWW.Esempio.it",
                        "(www.esempio.it)"):
            with self.subTest(written=written):
                self.assertEqual(check(written, "Un testo."), ["url"])

    def test_once(self):
        article = art("Su https://esempio.it e www.esempio.it.", title="Su www.esempio.it")
        self.assertEqual(checks.invented(article, [src("Un testo.")]), ["url"])

    def test_names_with_a_dot_are_not_addresses(self):
        for written in ("Booking.com ha annunciato i conti.", "Scrivere a info@esempio.it.",
                        "Il sito esempio.it.", "Il protocollo http è vecchio.", "Awww.che bello"):
            with self.subTest(written=written):
                self.assertEqual(check(written, "Un testo."), [])


class PromptTest(unittest.TestCase):
    """Rule 5 of prompts/write.md and the check say the same thing: each example the rule
    gives as written right passes here, each one it says the program refuses is refused,
    and the rule has no example that is not tried here."""

    ACCEPTED = (("1,300", "1.300"), ("2.5", "2,5"), ("20.000", "20.000"),
                ("2.5 billion", "2,5 miliardi"), ("1.5 trillion", "1.500 miliardi"))
    REFUSED = (("20.000", "20mila", "number:20"), ("20.000", "20 mila", "number:20"))
    WORDS = {"Time:", "billion", "trillion", "miliardi"}  # in the rule, and not examples

    def rule(self, number):
        with open(PROMPT, encoding="utf-8") as f:
            line, = [line for line in f.read().splitlines() if line.startswith("%d. " % number)]
        return line

    def test_the_examples_of_rule_5_are_these(self):
        examples = {text for pair in self.ACCEPTED for text in pair}
        examples |= {text for case in self.REFUSED for text in case[:2]}
        self.assertEqual(set(re.findall("`([^`]*)`", self.rule(5))), examples | self.WORDS)

    def test_what_rule_5_gives_as_right_passes(self):
        for source, written in self.ACCEPTED:
            self.assertEqual(check("Il fondo vale %s di dollari." % written,
                                   "The fund is worth %s dollars." % source, lang="en"),
                             [], (source, written))

    def test_what_rule_5_says_is_refused_is_refused(self):
        for source, written, problem in self.REFUSED:
            self.assertEqual(check("In piazza c'erano %s persone." % written,
                                   "In piazza c'erano %s persone." % source),
                             [problem], (source, written))

    def test_rule_3_an_outlet_that_is_not_a_source_may_be_the_origin_of_a_claim(self):
        self.assertIn('"according to the Financial Times, ..."', self.rule(3))
        sources = [src("Secondo il Financial Times la banca tratta la vendita.", outlet="Il Post"),
                   src("The bank is in talks, the Financial Times reported.", outlet="Reuters",
                       lang="en")]
        written = "Secondo il Financial Times, la banca tratta la vendita."
        self.assertEqual(checks.mentions([written], sources), [])
        self.assertEqual(checks.invented(art(written), sources), [])
        # ... and never when it is one of the story's sources
        sources.append(src("The bank is in talks.", outlet="Financial Times", lang="en"))
        self.assertEqual(checks.mentions([written], sources), ["outlet:Financial Times"])
        self.assertEqual(checks.invented(art(written), sources), ["outlet:Financial Times"])

    def test_rule_3_the_name_of_a_source_is_refused_whatever_the_reason(self):
        self.assertIn("whatever the reason", self.rule(3))
        about = [src("Il giornale cambia direttore.", outlet="Il Manifesto")]
        for written in ("Il Manifesto cambia direttore.",  # the story is about the outlet
                        "Lo scrive Il Manifesto.", "Secondo il Manifesto, cambia tutto.",
                        "La redazione del Manifesto ha votato."):
            self.assertEqual(checks.invented(art(written), about), ["outlet:Il Manifesto"])
        self.assertEqual(checks.invented(art("Il giornale cambia direttore."), about), [])
        # a company or an institution that tells its own news is the one exception
        own = [src("Apple presenta il telefono.", outlet="Apple", own=True)]
        self.assertEqual(checks.invented(art("Apple ha presentato il telefono."), own), [])


class MentionsTest(unittest.TestCase):
    def test_outlets_and_addresses_only(self):
        sources = [src("Un testo.", outlet="Reuters")]
        self.assertEqual(checks.mentions(["Erano 9.000, «parole mai dette da nessuno»."],
                                         sources), [])
        self.assertEqual(checks.mentions(["Niente.", "Reuters, su www.reuters.com"], sources),
                         ["outlet:Reuters", "url"])


class InventedTest(unittest.TestCase):
    def test_order_of_the_problems(self):
        article = art("Erano 9.000, ha scritto Reuters su www.reuters.com: «parole mai dette».")
        self.assertEqual(checks.invented(article, [src("Un testo.", outlet="Reuters")]),
                         ["number:9000", "quote:parole mai dette", "outlet:Reuters", "url"])

    def test_nothing_wrong(self):
        source = src("Il decreto vale 1.300 milioni. «Non ci fermeremo mai», ha detto.")
        article = art("Il decreto vale 1.300 milioni.", "Il ministro: «Non ci fermeremo mai».")
        self.assertEqual(checks.invented(article, [source]), [])

    def test_no_sources_nothing_is_known(self):
        self.assertEqual(checks.invented(art("Erano 9.000: «parole mai dette da nessuno»."), []),
                         ["number:9000", "quote:parole mai dette da nessuno"])

    def test_odd_sources_never_raise(self):
        lone = chr(0xD800)
        sources = [
            {}, {"outlet": None, "lang": None, "own": None, "title": None, "text": None},
            {"outlet": 7, "lang": "it", "own": "yes", "title": ["x"], "text": {"a": 1}},
            src("Testo con " + lone + " e \x00\x1b\u2028 dentro, 1.300.", outlet="A" + lone),
            src("x" * 200000 + " 77 " + "«" * 5000),
        ]
        article = art("Erano 1300 e 77, " + lone + " «parole mai dette da nessuno».")
        self.assertEqual(checks.invented(article, sources), [])  # a source has no language
        problems = checks.invented(article, sources[3:])
        self.assertEqual(problems, ["quote:parole mai dette da nessuno"])


if __name__ == "__main__":
    unittest.main()
