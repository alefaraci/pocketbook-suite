# tests/data

`Italian.pattern` holds the Italian hyphenation patterns in KOReader's format. It is a byte-for-byte copy of `data/hyph/Italian.pattern` from KOReader v2026.07.1, which KOReader made on 2018-06-19 from tex-hyphen's (hyph-utf8) `hyph-it.tex`: <https://github.com/hyphenation/tex-hyphen/blob/master/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-it.tex>. That file is now at version 4.9, of 2014-04-22. The header is KOReader's and is left as it is, since the file has to stay identical; that is why the licence note sits here beside it.

Only the tests use it (`tests/test-news-hyphenation.lua`, `tests/test-news-lines.lua`). On the reader the News app reads KOReader's own copy (`data/hyph/Italian.pattern` in KOReader's folder), not this one.

## Licence

Copyright (C) 2008-2011 Claudio Beccari

The original file may be used under either of these two licences:

- LaTeX Project Public License (LPPL), version 1.3 or later: <http://www.latex-project.org/lppl.txt>
- MIT: <https://opensource.org/licenses/MIT>, with the following text, as written in the original file:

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
