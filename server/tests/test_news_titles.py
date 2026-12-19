import unittest

from news import titles, write

STATES = "Quattro stati degli Stati Uniti hanno fatto causa al governo"

# (the title, the same without its hour)
TAKEN_OFF = [
    # The colon, glued to the title
    ("20:13" + STATES, STATES),  # the one seen in the edition of 2026-12-17
    ("7:05" + STATES, STATES),
    ("07:05" + STATES, STATES),
    ("00:00" + STATES, STATES),
    ("23:59" + STATES, STATES),
    ("20:13È morto il regista Mario Rossi", "È morto il regista Mario Rossi"),
    ("20:13iPhone, le novità di quest'anno", "iPhone, le novità di quest'anno"),
    ("20:13«Quattro stati» contro il governo", "«Quattro stati» contro il governo"),
    ("20:13“Quattro stati” contro il governo", "“Quattro stati” contro il governo"),
    ('20:13"Quattro stati" contro il governo', '"Quattro stati" contro il governo'),
    ("20:13'Ndrangheta, dodici arresti", "'Ndrangheta, dodici arresti"),
    ("20:13’Ndrangheta, dodici arresti", "’Ndrangheta, dodici arresti"),
    ("16:45Pm chiede l'ergastolo per l'imputato", "Pm chiede l'ergastolo per l'imputato"),
    # The colon, then spaces or a separator
    ("20:13 " + STATES, STATES),
    ("20:13 " + STATES, STATES),
    ("20:13 12 arresti per droga a Milano", "12 arresti per droga a Milano"),
    ("20:13 «Quattro stati» contro il governo", "«Quattro stati» contro il governo"),
    ('20:13 "2001: Odissea nello spazio" al cinema', '"2001: Odissea nello spazio" al cinema'),
    ("20:13 - " + STATES, STATES),
    ("20:13 – " + STATES, STATES),
    ("20:13 — " + STATES, STATES),
    ("20:13 | " + STATES, STATES),
    ("20:13 • " + STATES, STATES),
    ("20:13 · " + STATES, STATES),
    ("20:13|" + STATES, STATES),
    ("20:13-" + STATES, STATES),
    ("20:13 - 12 arresti per droga a Milano", "12 arresti per droga a Milano"),
    # "ore" or "h" before it
    ("Ore 20:13 " + STATES, STATES),
    ("ore 20:13" + STATES, STATES),
    ("ORE 20.13 - " + STATES, STATES),
    ("h 20:13 " + STATES, STATES),
    ("h20.13 " + STATES, STATES),
    # The full stop
    ("20.13" + STATES, STATES),
    ("07.05" + STATES, STATES),
    ("20.13 " + STATES, STATES),
    ("20.13 - " + STATES, STATES),
    ("20.13 | quattro stati contro il governo", "quattro stati contro il governo"),
    # Ten characters left are enough
    ("20:13Abcdefghij", "Abcdefghij"),
]

LEFT = [
    STATES,
    "",
    "20:13",
    # The hour is the sense
    "20:30, la finale si gioca a Roma",
    "20.30, la finale si gioca a Roma",
    "20:30 la finale si gioca a Roma",
    "Ore 20:30, la finale si gioca a Roma",
    "20:30: la finale si gioca a Roma",
    "Alle 20:13 Quattro stati hanno fatto causa",
    "20:30-22:00 Concerto in piazza a Torino",
    "20:30 - 22:00 Concerto in piazza a Torino",
    "20.30-22 Concerto in piazza a Torino",
    "20:13 20:30 Finale a Roma, dove vederla",
    "20:13Ore 20:30 Finale a Roma, dove vederla",
    "10:30pm curfew for the whole city",
    "10:30 PM curfew for the whole city",
    "10:30 a.m. Eastern: the launch is on",
    "20:30h Finale a Roma, dove vederla",
    "20:30u Finale in Rotterdam, waar te zien",
    "20.30 uur Finale in Rotterdam",
    "20.15 Uhr Tagesschau mit neuem Studio",
    # It isn't an hour
    "19.30 euro per un biglietto del treno",
    "19.30 Euro per un biglietto del treno",
    "12.50-15 euro l'ora per i rider",
    "2.15 miliardi per le ferrovie",
    "12.15 Miliardi per le ferrovie",
    "2.15 Miliardi per le ferrovie",
    "9.30Quattro stati contro il governo",  # one figure and a full stop: a number first
    "20.13quattro stati contro il governo",
    "20.13 12 arresti per droga a Milano",
    "20.13 «Quattro stati» contro il governo",
    "10:1 Vittoria storica della nazionale",
    "24:00Quattro stati contro il governo",
    "24:00 Quattro stati contro il governo",
    "25:13Quattro stati contro il governo",
    "20:60Quattro stati contro il governo",
    "120:13Quattro stati contro il governo",
    "20:135 Quattro stati contro il governo",
    "20:13:45 Quattro stati contro il governo",
    "22.11.63 Torna in libreria il romanzo",
    "1:59'40\" Il record della maratona",
    "20:13 -5 gradi a Milano nella notte",
    "2026 L'anno dei record",
    # Too short without it
    "20:13Abcdefghi",
    "20:13 Meteo",
]


class WithoutHourTest(unittest.TestCase):
    def test_the_hour_is_taken_off(self):
        for title, expected in TAKEN_OFF:
            with self.subTest(title):
                self.assertEqual(titles.without_hour(title), expected)

    def test_the_title_is_left_as_it_is(self):
        for title in LEFT:
            with self.subTest(title):
                self.assertEqual(titles.without_hour(title), title)

    def test_once_is_enough(self):
        # An article kept from edition to edition goes through it every time.
        for title in [title for title, _ in TAKEN_OFF] + LEFT:
            with self.subTest(title):
                once = titles.without_hour(title)
                self.assertEqual(titles.without_hour(once), once)

    def test_what_is_left_is_long_enough_for_a_title(self):
        self.assertEqual(titles.SHORTEST, write.TITLE[0])


if __name__ == "__main__":
    unittest.main()
