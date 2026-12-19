# prove/dati

`Italian.pattern` contiene le regole di sillabazione italiane nel formato di KOReader. È una copia, identica byte per byte, di `data/hyph/Italian.pattern` di KOReader v2026.07.1. KOReader l'ha ricavato il 2018-06-19 dal file `hyph-it.tex` di tex-hyphen (hyph-utf8): <https://github.com/hyphenation/tex-hyphen/blob/master/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-it.tex>. Oggi quel file è alla versione 4.9 del 2014-04-22. L'intestazione è quella di KOReader e resta com'è, perché il file deve restare identico; per questo la nota sulla licenza sta qui accanto.

Lo usano solo le prove (`prove/prova-news-sillabe.lua`, `prove/prova-news-righe.lua`). Sul lettore l'app News legge la copia di KOReader stesso (`data/hyph/Italian.pattern` nella cartella di KOReader), non questa.

## Licenza

Copyright (C) 2008-2011 Claudio Beccari

Il file originale si può usare con una a scelta di queste due licenze:

- LaTeX Project Public License (LPPL), versione 1.3 o successiva: <http://www.latex-project.org/lppl.txt>
- MIT: <https://opensource.org/licenses/MIT>, con il testo che segue, riportato come è scritto nel file originale:

> Permission is hereby granted, free of charge, to any person
> obtaining a copy of this software and associated documentation
> files (the "Software"), to deal in the Software without
> restriction, including without limitation the rights to use,
> copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the
> Software is furnished to do so, subject to the following
> conditions:
>
> The above copyright notice and this permission notice shall be
> included in all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
> EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
> OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
> NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
> HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
> WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
> FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
> OTHER DEALINGS IN THE SOFTWARE.
