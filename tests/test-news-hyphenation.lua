-- PocKoBook: the News app's Italian hyphenation (pockobook/newshyphen.lua), tried off the reader
-- on tests/data/Italian.pattern, a copy byte for byte of KOReader v2026.07.1's
-- data/hyph/Italian.pattern (the one the app reads on the reader). The breaks below are what
-- Liang's algorithm gives on those patterns; the points are counted in characters, not bytes.
-- Then the words that get none, the strings that are not a plain word (never an error), the
-- minimums on a small file of patterns of our own, the files load refuses, and the time.
-- From the repository's root:   luajit tests/test-news-hyphenation.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local NewsHyphen = require("pockobook/newshyphen")

local function same(a, b)
    if type(a) ~= "table" or #a ~= #b then return false end
    for i = 1, #b do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function show(points)
    if type(points) ~= "table" then return tostring(points) end
    return "{" .. table.concat(points, ",") .. "}"
end

-- The word cut at its points, to read a failure at a glance
local function cut(word, points)
    local chars = {}
    for c in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = c end
    local out, from = {}, 1
    for _i, n in ipairs(points) do
        out[#out + 1] = table.concat(chars, "", from, n)
        from = n + 1
    end
    out[#out + 1] = table.concat(chars, "", from)
    return table.concat(out, "-")
end

local hyphen, why = NewsHyphen.load("tests/data/Italian.pattern")
check(hyphen and why == nil, "the patterns load: " .. tostring(why))

local function expect(word, hyphenated)
    local points = hyphen:points(word)
    check(type(points) == "table" and cut(word, points) == hyphenated,
        word .. ": " .. hyphenated .. " expected, got " .. (type(points) == "table" and cut(word, points) or show(points)))
end

-- Liang on the real patterns ---------------------------------------------------------------
expect("giornale", "gior-na-le")
expect("presidente", "pre-si-den-te")
expect("intelligenza", "in-tel-li-gen-za")
expect("articolo", "ar-ti-co-lo")
expect("governo", "go-ver-no")
expect("ministro", "mi-ni-stro")
expect("acqua", "ac-qua")
check(same(hyphen:points("giornale"), { 4, 6 }), "giornale: after 4 and 6 characters")
print("words: ok")

-- Capitals and accented letters -----------------------------------------------------------
check(same(hyphen:points("Giornale"), hyphen:points("giornale")), "Giornale as giornale")
check(same(hyphen:points("GiOrNaLe"), hyphen:points("giornale")), "mixed case as small letters")
-- città: the accented letter is one character (6 bytes, 5 letters); not cut one letter from the end
check(same(hyphen:points("città"), { 3 }), "città: cit-tà, got " .. show(hyphen:points("città")))
check(same(hyphen:points("Città"), { 3 }), "Città as città")
expect("attività", "at-ti-vi-tà")
expect("perché", "per-ché")
expect("Perché", "Per-ché")
-- Latin-1 letters the patterns don't know: still a word, cut where the patterns allow. Around
-- such a letter none matches: "2rc" would keep r with c, but no pattern has ç, so "1r" alone
-- would cut before r (ga-rçon). So no cut leaves a consonant the patterns don't know (ç ñ ß ð
-- þ) first or second on the next line, or last on the line before; vowels they don't know
-- need nothing
local UNKNOWN = { ["ç"] = true, ["ñ"] = true, ["ß"] = true, ["ð"] = true, ["þ"] = true,
                  ["Ç"] = true, ["Ñ"] = true, ["Ð"] = true, ["Þ"] = true }
local function letters_of(word)
    local chars = {}
    for c in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = c end
    return chars
end
for _i, word in ipairs{ "François", "Françoise", "Barça", "Besançon", "Gonçalves", "Fenerbahçe", "garçonnière",
                        "compañero", "Señor", "Straße", "Müllerstraße", "Þórsdóttir", "Ðakovo" } do
    local chars = letters_of(word)
    for _j, m in ipairs(hyphen:points(word)) do
        check(not (UNKNOWN[chars[m]] or UNKNOWN[chars[m + 1]] or UNKNOWN[chars[m + 2]]),
            word .. ": no cut next to a consonant the patterns don't know, got " .. cut(word, hyphen:points(word)))
    end
end
expect("François", "François")
expect("Françoise", "Françoi-se")
expect("Barça", "Barça")
expect("Besançon", "Be-sançon")
expect("Gonçalves", "Gonçal-ves")
expect("Fenerbahçe", "Fe-ner-bahçe")
expect("garçonnière", "garçon-niè-re")
expect("compañero", "com-pañe-ro")
expect("Müllerstraße", "Mül-ler-straße")
-- Vowels the patterns don't know keep their cuts
expect("Málaga", "Má-la-ga")
expect("Schröder", "Schrö-der")
expect("Müller", "Mül-ler")
expect("università", "uni-ver-si-tà")
expect("perciò", "per-ciò")
print("capitals and accents: ok")

-- No points --------------------------------------------------------------------------------
for _i, word in ipairs{ "NASA", "2026", "G20", "casa", "GIORNALE", "CITTÀ", "ATTIVITÀ", "giornale2026",
                        "4giornale", "a", "", "ciao" } do
    check(same(hyphen:points(word), {}), "no points: " .. word .. ", got " .. show(hyphen:points(word)))
end
-- Not a plain word: an apostrophe, a hyphen or another mark inside, or a character outside the
-- Latin letters (the caller cuts at the marks itself)
for _i, word in ipairs{ "dell'articolo", "dell’articolo", "anti-age", "giornale.", "«giornale»", "gior nale",
                        "giornale\0", "gior\tnale", "λόγος", "Wałęsa", "giornale×", "giornale÷", "ªgiornale",
                        "cafe\204\129s", "\239\187\191giornale" } do
    check(same(hyphen:points(word), {}), "not a plain word: " .. word)
end
-- Not UTF-8, or not a string at all: an empty list, never an error
local bad = { "gior\255nale", "citt\195", "citt\195a", "\195\195giornale", "gior\192\128nale",
              "\237\160\128giornale", "giornal\128e", false, 42, true, {}, print }
for i = 1, #bad + 1 do -- the last one past the end: nil
    local word = bad[i]
    local ok, points = pcall(hyphen.points, hyphen, word)
    check(ok and same(points, {}), "bad input gives an empty list: " .. tostring(word) .. " " .. tostring(points))
end
local first, second = hyphen:points("giornale"), hyphen:points("giornale")
check(first ~= second, "a new list each time: the caller may change it")
check(same(NewsHyphen.none:points("giornale"), {}) and same(NewsHyphen.none:points(nil), {}), "none: no points")
check(NewsHyphen.none:points("x") ~= NewsHyphen.none:points("x"), "none: a new list each time")
print("no points: ok")

-- The minimums, on a file of our own -------------------------------------------------------
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir '" .. dir .. "'") == 0)
local function file(name, text)
    local path = dir .. "/" .. name
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
    return path
end
-- A file of patterns as KOReader writes them, closed
local function patterns(...)
    local out = { "<?xml version=\"1.0\" encoding=\"utf8\"?>\n<HyphenationDescription>\n" }
    for _i, p in ipairs{ ... } do out[#out + 1] = "<pattern>" .. p .. "</pattern>\n" end
    out[#out + 1] = "</HyphenationDescription>\n"
    return table.concat(out)
end
-- A break before every letter: the points left are those with 2 letters before and 2 after
local every = assert(NewsHyphen.load(file("ogni.pattern", "<?xml version=\"1.0\"?>\n<HyphenationDescription>\n"
    .. "<pattern>1a</pattern>\n<pattern>1b</pattern>\n</HyphenationDescription>\n")))
check(same(every:points("aaaaa"), { 2, 3 }), "two letters before and after: " .. show(every:points("aaaaa")))
check(same(every:points("ababab"), { 2, 3, 4 }), "ababab: " .. show(every:points("ababab")))
check(same(every:points("aaaa"), {}), "four letters: none")
check(same(every:points("aàaàa"), { 2 }), "a letter the patterns don't know stops them, not the word: "
    .. show(every:points("aàaàa")))
-- The edges: a space at the start or the end of a pattern is the word's edge, and only there;
-- where patterns overlap, the highest value wins (odd: a break, even: none)
local edges = assert(NewsHyphen.load(file("bordi.pattern", patterns("1b", " bb2", "2bb ", "1c", "c4c"))))
check(same(edges:points("bbbbbb"), { 3 }), "the edges: " .. show(edges:points("bbbbbb")))
check(same(edges:points("abbbbbba"), { 2, 3, 4, 5, 6 }), "edge patterns away from the edges: "
    .. show(edges:points("abbbbbba")))
check(same(edges:points("cccccc"), {}), "the highest value wins: " .. show(edges:points("cccccc")))
-- The consonants the patterns don't know come from the patterns: with ç in one, a cut beside it stays
local without = assert(NewsHyphen.load(file("senza.pattern", patterns("1b"))))
local with = assert(NewsHyphen.load(file("con.pattern", patterns("1b", "2çç"))))
check(same(without:points("aaabçaa"), {}), "ç not in the patterns: no cut before bç")
check(same(with:points("aaabçaa"), { 3 }), "ç in the patterns: the cut before bç stays, got " .. show(with:points("aaabçaa")))
check(same(without:points("aaabñaa"), {}) and same(with:points("aaabñaa"), {}), "ñ in neither: no cut")
check(same(without:points("aaabéaa"), { 3 }), "a vowel the patterns don't know: the cut stays")
-- A pattern over 64 bytes is left out: the real ones are 9 characters at most
local word = "aab" .. ("c"):rep(62)
check(same(assert(NewsHyphen.load(file("lunga64.pattern", patterns("1b" .. ("c"):rep(62))))):points(word), { 2 }),
    "a pattern of 64 bytes is read")
local long_one = assert(NewsHyphen.load(file("lunga65.pattern", patterns("1a", "1b" .. ("c"):rep(63)))))
check(same(long_one:points("aab" .. ("c"):rep(63)), {}) and same(long_one:points("caaaac"), { 2, 3, 4 }),
    "a pattern of 65 bytes is left out, the rest read")
print("minimums: ok")

-- Files load refuses -----------------------------------------------------------------------
local function refused(path, what)
    local h, reason = NewsHyphen.load(path)
    check(h == nil and type(reason) == "string" and reason ~= "", what .. ": refused with a reason")
end
refused(dir .. "/manca.pattern", "a file that isn't there")
refused(dir, "a folder")
refused(nil, "no path")
refused(42, "a number for a path")
refused(file("vuoto.pattern", ""), "an empty file")
refused(file("niente.pattern", "<?xml version=\"1.0\"?>\n<HyphenationDescription>\n</HyphenationDescription>\n"),
    "a file with no <pattern>")
refused(file("vuote.pattern", patterns("", "123", " ")), "a file whose patterns have no letters")
refused(file("aperto.pattern", "<pattern>1a"), "a <pattern> never closed")
refused(file("lunghe.pattern", patterns(("a"):rep(65), "1" .. ("b"):rep(64))), "a file whose patterns are all too long")
-- The real file cut short: in a pattern (città would be ci-t-tà without "2tt"), or between two
local f = assert(io.open("tests/data/Italian.pattern", "rb"))
local real = f:read("*a")
f:close()
local inside = real:find("<pattern>2tt</pattern>", 1, true)
check(inside, "the real file has 2tt")
refused(file("tagliato.pattern", real:sub(1, inside + #"<pattern>2tt" - 1)), "the real file cut in <pattern>2tt")
refused(file("tagliato2.pattern", real:sub(1, inside - 1)), "the real file cut between two patterns")
refused(file("chiuso.pattern", (patterns("1a"):gsub("</HyphenationDescription>\n$", ""))),
    "no </HyphenationDescription>")
refused(file("prima.pattern", "<HyphenationDescription>\n</HyphenationDescription>\n<pattern>1a</pattern>\n"),
    "a pattern after </HyphenationDescription>")
refused(file("grande.pattern", patterns("1a") .. (" "):rep(NewsHyphen.MAX_BYTES)), "over MAX_BYTES")
check(NewsHyphen.MAX_BYTES == 1024 * 1024, "MAX_BYTES is 1 MB")
local small = patterns("1a")
check(NewsHyphen.load(file("tetto.pattern", small .. (" "):rep(NewsHyphen.MAX_BYTES - #small))),
    "a file of MAX_BYTES exactly is read")
-- One pattern of 1 MB: left out, without building a tree of a million nodes
collectgarbage()
local before = collectgarbage("count")
local huge = NewsHyphen.load(file("enorme.pattern", patterns("1a", ("b"):rep(NewsHyphen.MAX_BYTES - 200))))
collectgarbage()
check(huge and same(huge:points("caaaac"), { 2, 3, 4 }), "a 1 MB pattern left out, the rest read")
check(collectgarbage("count") - before < 4 * 1024, "a 1 MB pattern: memory kept small, "
    .. math.floor(collectgarbage("count") - before) .. " KB")
-- Many openings never closed: read in a time in proportion to the file
local t0 = os.clock()
refused(file("aperti.pattern", ("<pattern>"):rep(math.floor(NewsHyphen.MAX_BYTES / 9))), "only openings")
check(os.clock() - t0 < 1, "openings never closed: quick")
os.execute("rm -rf '" .. dir .. "'")
print("load: ok")

-- Time -------------------------------------------------------------------------------------
local long = ("giornalepresidente"):rep(300):sub(1, 5000)
t0 = os.clock()
local points = hyphen:points(long)
local took = os.clock() - t0
check(took < 1, "5,000 letters in under a second: " .. took)
check(#points > 0 and points[1] >= 2 and points[#points] <= 4998, "5,000 letters: points within the minimums")
for i = 2, #points do check(points[i] > points[i - 1], "points in order") end
t0 = os.clock()
check(same(hyphen:points(("a"):rep(5000)), {}), "5,000 a: none")
check(#hyphen:points(("à"):rep(5000)) == 0, "5,000 à: none")
check(os.clock() - t0 < 1, "5,000 of one letter in under a second")
t0 = os.clock()
for _i = 1, 10000 do hyphen:points("intelligenza") end
check(os.clock() - t0 < 1, "ten thousand ordinary words in under a second")
print("time: ok")
