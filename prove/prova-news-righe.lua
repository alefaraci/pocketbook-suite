-- PocKoBook: the News app's lines (pockobook/newstext.lua), tried off the reader with
-- a measure of our own: every character 10 pixels, the space too (a character is UTF-8's, and
-- a byte that isn't part of one counts as one). Justified lines, hyphenation (the real Italian
-- patterns, prove/dati/Italian.pattern, and stand-ins with chosen points), lines on the left
-- with a cap and "…", words wider than the line, any bytes, how many times a long paragraph is
-- measured, justified lines whose width changes from one line to the next, a line three
-- quarters full justified whatever its spaces, lines on the left whose first starts further in.
-- From the repository's root:   luajit prove/prova-news-righe.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local NewsText = require("pockobook/newstext")
local NewsHyphen = require("pockobook/newshyphen")

local italian = assert(NewsHyphen.load("prove/dati/Italian.pattern"))

local CHAR = 10
local calls = 0
-- The characters of s, as the module counts them
local function chars_of(s)
    local out = {}
    local i, len = 1, #s
    while i <= len do -- the same characters as the module's: a valid sequence, or one byte
        local b, size = s:byte(i), 1
        if b >= 0xC2 and b <= 0xDF then size = 2
        elseif b >= 0xE0 and b <= 0xEF then size = 3
        elseif b >= 0xF0 and b <= 0xF4 then size = 4 end
        if size > 1 then
            local lo, hi = 0x80, 0xBF
            if b == 0xE0 then lo = 0xA0 elseif b == 0xED then hi = 0x9F
            elseif b == 0xF0 then lo = 0x90 elseif b == 0xF4 then hi = 0x8F end
            for k = 1, size - 1 do
                local c = s:byte(i + k)
                if not c or c < (k == 1 and lo or 0x80) or c > (k == 1 and hi or 0xBF) then
                    size = 1
                    break
                end
            end
        end
        out[#out + 1] = s:sub(i, i + size - 1)
        i = i + size
    end
    return out
end
local function measure(s)
    calls = calls + 1
    return #chars_of(s) * CHAR
end
-- A measure that isn't the sum of its characters, as a real font's: each pair of characters
-- side by side moves the second by -3 to +4 pixels, by a rule of our own
local function kerned(s)
    local chars = chars_of(s)
    local w = #chars * CHAR
    for i = 2, #chars do
        local a, b = chars[i - 1], chars[i]
        w = w + (a:byte(1) * 7 + b:byte(-1) * 3 + #a + #b) % 8 - 3
    end
    return w
end

-- A stand-in that cuts the words it knows where we say, and notes what it was asked
local function standin(known)
    local asked = {}
    return {
        asked = asked,
        points = function(_self, word)
            asked[#asked + 1] = word
            local points = {}
            for _i, p in ipairs(known[word] or {}) do points[#points + 1] = p end
            return points
        end,
    }
end

-- Removed: U+00AD, U+200B, U+200C, U+200D, U+2060, U+FEFF. Spaces: ASCII's, U+2002..U+2006,
-- U+2009, U+200A, U+2028, U+2029, U+3000. U+00A0, U+202F, U+2007 stay as they are.
local REMOVED = { "\194\173", "\226\128\139", "\226\128\140", "\226\128\141", "\226\129\160", "\239\187\191" }
local SPACES = { "\226\128\130", "\226\128\131", "\226\128\132", "\226\128\133", "\226\128\134",
                 "\226\128\137", "\226\128\138", "\226\128\168", "\226\128\169", "\227\128\128" }
local NO_BREAK = { "\194\160", "\226\128\175", "\226\128\135" }
local function normal(text)
    for _i, char in ipairs(REMOVED) do text = text:gsub(char, "") end
    for _i, char in ipairs(SPACES) do text = text:gsub(char, " ") end
    return (text:gsub("[ \t\n\r\v\f]+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- The lines read back as text: a word broken at a line's end loses what was added there and
-- joins the next line's first word; other words are parted by one space
local function rejoin(lines)
    local out, joined = {}, true
    for _i, line in ipairs(lines) do
        for _j, word in ipairs(line.words) do
            if not joined then out[#out + 1] = " " end
            local text = word.text
            if word.broken then
                check(text:sub(#text - #word.broken + 1) == word.broken, "a broken word ends with what was added")
                text = text:sub(1, #text - #word.broken)
            end
            out[#out + 1] = text
            joined = word.broken ~= nil
        end
    end
    return table.concat(out)
end

local function show(lines)
    local out = {}
    for _i, line in ipairs(lines) do
        local words = {}
        for _j, word in ipairs(line.words) do words[#words + 1] = word.text .. "@" .. word.x end
        out[#out + 1] = "[" .. table.concat(words, " ") .. "]"
    end
    return table.concat(out, " ")
end

local function texts(line)
    local out = {}
    for _i, word in ipairs(line.words) do out[#out + 1] = word.text end
    return table.concat(out, " ")
end

-- What holds for every result of justified: the text back whole, whole pixels, words in
-- order and apart, no line past width (but a lone character wider than it), every line but
-- the last at width exactly or on the left, the last on the left
local function sound(text, width, lines, what, m)
    m = m or measure
    check(rejoin(lines) == normal(text), what .. ": the text back whole, got " .. show(lines))
    for i, line in ipairs(lines) do
        local words = line.words
        check(#words > 0, what .. ": no empty line")
        local left = true
        for k, word in ipairs(words) do
            check(word.x == math.floor(word.x) and word.x >= 0, what .. ": x a whole pixel")
            check(word.w == m(word.text), what .. ": w is the word's width")
            if word.broken == "-" then
                check(#chars_of(word.text) >= 3, what .. ": two characters at least before a hyphen: " .. word.text)
            end
            if k > 1 then
                local gap = word.x - words[k - 1].x - words[k - 1].w
                check(gap >= CHAR, what .. ": a space at least between words")
                if gap ~= CHAR then left = false end
            end
            check(not word.broken or k == #words, what .. ": only a line's last word is broken")
        end
        local last = words[#words]
        check(line.width == last.x + last.w, what .. ": the line's width is where it ends")
        if i < #lines and #words > 1 then
            local sum = 0
            for _k, word in ipairs(words) do sum = sum + word.w end
            -- justified if its spaces grow at most three times, or it is three quarters full
            if math.ceil((width - sum) / (#words - 1)) <= 3 * CHAR or sum + (#words - 1) * CHAR >= 0.75 * width then
                check(line.width == width, what .. ": line " .. i .. " justified: " .. show({ line }))
            else
                check(left, what .. ": line " .. i .. " on the left: " .. show({ line }))
            end
        end
        check(line.width <= width or (#words == 1 and #chars_of(last.text) == 1),
            what .. ": line " .. i .. " within " .. width .. ": " .. show({ line }))
        if not left then
            check(i < #lines, what .. ": the last line on the left")
            check(line.width == width, what .. ": a justified line at width exactly")
        end
    end
end

-- Justified ----------------------------------------------------------------------------------
check(#NewsText.justified("", 100, measure) == 0, "empty text: no line")
check(#NewsText.justified(" \t\n  ", 100, measure) == 0, "spaces only: no line")
check(#NewsText.justified(nil, 100, measure) == 0, "no text: no line")

-- Spaces widened in equal parts, the pixels left over from the left: "aaa bbb ccc" is 110 of
-- 115, so 25 pixels for two gaps: 13 then 12
local lines = NewsText.justified("aaa bbb ccc ddd", 115, measure)
check(#lines == 2 and texts(lines[1]) == "aaa bbb ccc" and texts(lines[2]) == "ddd", "two lines: " .. show(lines))
check(lines[1].words[1].x == 0 and lines[1].words[2].x == 43 and lines[1].words[3].x == 85,
    "gaps 13 and 12: " .. show(lines))
check(lines[1].width == 115 and lines[1].words[3].x + measure("ccc") == 115, "the first line at width")
check(lines[2].words[1].x == 0 and lines[2].width == 30, "the last line on the left")
sound("aaa bbb ccc ddd", 115, lines, "equal gaps")

-- Spaces past three times the normal one: the line stays on the left
lines = NewsText.justified("aaaaa bbbbb ccccccccccccccc", 200, measure)
check(#lines == 2 and lines[1].words[2].x == 60 and lines[1].width == 110, "wide gaps: on the left, " .. show(lines))
-- Exactly three times: justified
lines = NewsText.justified("aaaaa bbbbb cccccccccccc", 130, measure)
check(#lines == 2 and lines[1].words[2].x == 80 and lines[1].width == 130, "gap of 30: justified, " .. show(lines))
-- A line already three quarters full is justified whatever its spaces: 540 of 600 with two
-- spaces that grow four times (40 each); one half full stays on the left
local full = ("a"):rep(25) .. " " .. ("b"):rep(25) .. " cc dddddddd"
lines = NewsText.justified(full, 600, measure)
check(#lines == 2 and texts(lines[1]) == ("a"):rep(25) .. " " .. ("b"):rep(25) .. " cc" and lines[1].width == 600
    and lines[1].words[2].x == 290 and lines[1].words[3].x == 580, "90% full, spaces of 4: justified, " .. show(lines))
sound(full, 600, lines, "90% full")
local half = ("a"):rep(14) .. " " .. ("b"):rep(14) .. " " .. ("c"):rep(32)
lines = NewsText.justified(half, 600, measure)
check(#lines == 2 and lines[1].width == 290 and lines[1].words[2].x == 150, "48% full: on the left, " .. show(lines))
sound(half, 600, lines, "48% full")
-- One word on a line: on the left
lines = NewsText.justified("aaa bbbbbbbbbb ccc", 100, measure)
check(#lines == 3 and texts(lines[1]) == "aaa" and lines[1].width == 30 and lines[1].words[1].x == 0,
    "a word alone stays on the left: " .. show(lines))
-- White space: tabs and newlines are spaces, a run of them one space, none at the ends
lines = NewsText.justified("  aaa\t\tbbb\n\nccc  \r\n ", 200, measure)
check(#lines == 1 and texts(lines[1]) == "aaa bbb ccc" and lines[1].words[2].x == 40, "white space: " .. show(lines))
-- The no-break space doesn't break; punctuation stays with its word
lines = NewsText.justified("aaaa 10\194\160km, bbb", 80, measure)
check(texts(lines[1]) == "aaaa" and lines[2].words[1].text == "10\194\160km,", "no-break space: " .. show(lines))
print("justified: ok")

-- Hyphenation -------------------------------------------------------------------------------
-- Chosen points: the last that fits with its hyphen, the hyphen in the first part's text
local h = standin({ abcdefghij = { 3, 6 } })
lines = NewsText.justified("xx abcdefghij", 100, measure, h)
check(#lines == 2 and lines[1].words[2].text == "abcdef-" and lines[1].words[2].broken == "-"
    and lines[2].words[1].text == "ghij" and lines[2].words[1].broken == nil, "the last point that fits: " .. show(lines))
check(lines[1].words[2].x + measure("abcdef-") == 100, "the hyphen counts in the line")
-- A point that doesn't fit with its hyphen is not taken: 7 characters of room
lines = NewsText.justified("xx abcdefghij", 99, measure, h)
check(lines[1].words[2].text == "abc-", "abcdef- doesn't fit 69 pixels: " .. show(lines))
-- What is asked: plain words only, without the marks at the ends, apart at hyphens; nothing
-- before an apostrophe
h = standin({})
NewsText.justified("«governo,» l'intelligenza italo-francese (1990-2026). quest’anno quell’ «quest'»", 10, measure, h)
local asked = table.concat(h.asked, " ")
check(asked:find("governo", 1, true) and asked:find("intelligenza", 1, true) and asked:find("italo", 1, true)
    and asked:find("francese", 1, true) and asked:find("anno", 1, true), "the words asked: " .. asked)
for _i, word in ipairs(h.asked) do
    check(not word:find("[%p\128-\255]") or word:find("^[%a\128-\255]+$"), "a plain word asked: " .. word)
    check(not word:find("«", 1, true) and not word:find("’", 1, true), "no mark asked: " .. word)
    check(word ~= "l" and word ~= "quest" and word ~= "quell", "nothing before an apostrophe is asked: " .. word)
end
-- An apostrophe is never a break
lines = NewsText.justified("xxxxx dell'articolo", 130, measure)
check(texts(lines[1]) == "xxxxx" and texts(lines[2]) == "dell'articolo", "no break at an apostrophe: " .. show(lines))
-- A hyphen or a dash inside: a break after it, no second hyphen
lines = NewsText.justified("xxx italo-francese", 100, measure)
check(#lines == 2 and lines[1].words[2].text == "italo-" and lines[1].words[2].broken == "" and lines[2].words[1].text == "francese",
    "after the hyphen: " .. show(lines))
lines = NewsText.justified("anni 1990-2026", 100, measure)
check(lines[1].words[2].text == "1990-" and lines[1].words[2].broken == "", "after the hyphen, figures: " .. show(lines))
lines = NewsText.justified("xxx pace—guerra", 90, measure)
check(lines[1].words[2].text == "pace—" and lines[1].words[2].broken == "", "after a dash: " .. show(lines))
-- The real patterns: points mapped back through the marks
lines = NewsText.justified("xxxxx «governo,»", 100, measure, italian)
check(lines[1].words[2].text == "«go-" and lines[2].words[1].text == "verno,»", "«go-verno,»: " .. show(lines))
lines = NewsText.justified("xx l'intelligenza", 130, measure, italian)
check(lines[1].words[2].text == "l'intelli-" and lines[2].words[1].text == "genza", "l'intelli-genza: " .. show(lines))
-- Elided forms: a hyphen is only ever added after the apostrophe (never que-st'anno, del-l'...)
for width = 10, 200, 10 do
    local piece = ""
    for _i, line in ipairs(NewsText.justified("xx quest'anno dell'intelligenza cinquant'anni all'università", width, measure, italian)) do
        for _j, word in ipairs(line.words) do
            local text = word.broken and word.text:sub(1, #word.text - #word.broken) or word.text
            piece = piece .. text
            if word.broken == "-" then
                check(piece:find("'", 1, true), "a hyphen only after the apostrophe, at " .. width .. ": " .. piece)
            end
            if not word.broken then piece = "" end
        end
    end
end
lines = NewsText.justified("xx dell'intelligenza", 160, measure, italian)
check(lines[1].words[2].text == "dell'intelli-" and lines[2].words[1].text == "genza", "dell'intelli-genza: " .. show(lines))
-- An Italian paragraph in many columns: sound everywhere
local paragraph = "Il presidente del Consiglio ha incontrato ieri a Bruxelles i ministri dell'economia "
    .. "dei paesi dell'Unione: «Sull'intelligenza artificiale serve una politica comune», ha detto, "
    .. "e l'accordo italo-francese del 1990-2026 resta il riferimento. Perché la città, con le sue "
    .. "attività, cresce ancora — più di quanto il governo avesse previsto nell'ultima legge di bilancio."
for width = 30, 400, 7 do
    sound(paragraph, width, NewsText.justified(paragraph, width, measure, italian), "paragraph at " .. width)
    sound(paragraph, width, NewsText.justified(paragraph, width, measure, NewsHyphen.none), "none at " .. width)
end
-- No hyphen: as NewsHyphen.none
check(show(NewsText.justified(paragraph, 200, measure)) == show(NewsText.justified(paragraph, 200, measure, NewsHyphen.none)),
    "no hyphen is NewsHyphen.none")
print("hyphenation: ok")

-- Marks inside a word part it for hyphenation, and are never a cut ----------------------------
-- Every hyphen added in `text` at any width is at one of the points of `word`, after `before`
local function cuts_only_in(text, before, word, hyphen)
    local allowed = {}
    local chars = chars_of(word)
    for _i, p in ipairs(hyphen:points(word)) do allowed[before .. table.concat(chars, "", 1, p)] = true end
    for width = 10, 300, 10 do
        local piece = ""
        for _i, line in ipairs(NewsText.justified(text, width, measure, hyphen)) do
            for _j, w in ipairs(line.words) do
                local part = w.broken and w.text:sub(1, #w.text - #w.broken) or w.text
                piece = piece .. part
                if w.broken == "-" then
                    check(allowed[piece], text .. " at " .. width .. ": a hyphen after " .. piece)
                end
                if not w.broken then piece = "" end
            end
        end
    end
end
lines = NewsText.justified("xx l’«intelligenza»", 140, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "l’«intelli-" and lines[2].words[1].text == "genza»", "l’«intelli-genza»: " .. show(lines))
cuts_only_in("l’«intelligenza»", "l’«", "intelligenza", italian)
lines = NewsText.justified("xx dell'“università”", 160, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "dell'“univer-" and lines[2].words[1].text == "sità”", "dell'“univer-sità”: " .. show(lines))
cuts_only_in("dell'“università”", "dell'“", "università", italian)
lines = NewsText.justified("xx presidente/ministro", 190, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "presidente/mini-", "presidente/mini-stro: " .. show(lines))
cuts_only_in("presidente/ministro", "presidente/", "ministro", standin({ ministro = { 2, 4 } }))
lines = NewsText.justified("xx governo.Il", 80, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "go-" and lines[2].words[1].text == "verno.Il", "go-verno.Il: " .. show(lines))
h = standin({})
NewsText.justified("l’«intelligenza» dell'“università” presidente/ministro governo.Il", 10, measure, h)
asked = " " .. table.concat(h.asked, " ") .. " "
for _i, word in ipairs({ "intelligenza", "università", "presidente", "ministro", "governo", "Il" }) do
    check(asked:find(" " .. word .. " ", 1, true), "asked: " .. word .. ", in" .. asked)
end
for _i, word in ipairs(h.asked) do
    check(word ~= "l" and word ~= "dell", "nothing before an apostrophe is asked: " .. word)
    for _j, c in ipairs(chars_of(word)) do
        check(not c:find("^%p$") and c ~= "«" and c ~= "»" and c ~= "“" and c ~= "”" and c ~= "’", "a plain word asked: " .. word)
    end
end
print("marks inside a word: ok")

-- A word in single quotes is asked; an elided one still not
lines = NewsText.justified("xx ‘intelligenza’", 130, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "‘intelli-" and lines[2].words[1].text == "genza’", "‘intelli-genza’: " .. show(lines))
lines = NewsText.justified("xxxxx 'governo',", 100, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "'go-" and lines[2].words[1].text == "verno',", "'go-verno',: " .. show(lines))
h = standin({})
NewsText.justified("‘intelligenza’ 'governo', quell’ po' «quest'»", 10, measure, h)
asked = " " .. table.concat(h.asked, " ") .. " "
check(asked:find(" intelligenza ", 1, true) and asked:find(" governo ", 1, true), "words in single quotes asked:" .. asked)
check(not asked:find(" quell ", 1, true) and not asked:find(" po ", 1, true) and not asked:find(" quest ", 1, true),
    "elided words not asked:" .. asked)
for width = 10, 200, 10 do
    for _i, line in ipairs(NewsText.justified("xx quell’ po' quest'anno", width, measure, italian)) do
        for _j, word in ipairs(line.words) do
            check(word.broken ~= "-", "elided words never hyphenated, at " .. width .. ": " .. word.text)
        end
    end
end
print("single quotes: ok")

-- Two characters at least before a hyphen, after a cut between characters too
for width = 10, 120, 5 do
    sound("(l'intelligenza)", width, NewsText.justified("(l'intelligenza)", width, measure, italian), "(l'intelligenza) at " .. width)
end
print("two characters before a hyphen: ok")

-- White space ----------------------------------------------------------------------------------
-- Removed before anything else
for _i, char in ipairs(REMOVED) do
    lines = NewsText.justified("aa intel" .. char .. "ligenza" .. char .. " " .. char .. "bb", 1000, measure)
    check(#lines == 1 and texts(lines[1]) == "aa intelligenza bb", "removed: " .. show(lines))
    lines = NewsText.left(char .. char, 1000, measure, 0)
    check(#lines == 0, "only removed characters: no text")
    local _l, cut = NewsText.left(char, 1000, measure, 0)
    check(cut == false, "only removed characters: nothing cut")
end
lines = NewsText.justified("xxxxx intel\194\173ligenza", 130, measure, italian)
check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "intel-" and lines[2].words[1].text == "ligenza", "a soft hyphen gone, the patterns' cut: " .. show(lines))
-- Spaces
for _i, char in ipairs(SPACES) do
    lines = NewsText.justified(char .. "aaa" .. char .. char .. "bbb" .. char, 1000, measure)
    check(#lines == 1 and texts(lines[1]) == "aaa bbb" and lines[1].words[2].x == 40, "a space: " .. show(lines))
    lines = NewsText.justified("aaa" .. char .. "bbb", 30, measure)
    check(#lines == 2, "a space breaks: " .. show(lines))
    check(#NewsText.justified(char .. " " .. char, 100, measure) == 0, "spaces only: no line")
end
-- No break
for _i, char in ipairs(NO_BREAK) do
    lines = NewsText.justified("aaaa 10" .. char .. "km bbb", 80, measure)
    check(#lines == 3 and lines[2].words[1].text == "10" .. char .. "km", "no break: " .. show(lines))
    lines = NewsText.justified("xx pre" .. char .. "intelligenza", 130, measure, italian)
    check(#lines > 1 and #lines[1].words > 1 and lines[1].words[2].text == "pre" .. char .. "intel-", "a no-break space parts a word for hyphenation: " .. show(lines))
end
print("white space: ok")

-- Words wider than the line ---------------------------------------------------------------
local long = ("abcdefghij"):rep(30)
lines = NewsText.justified(long, 40, measure)
check(#lines == 75, "300 characters in 40 pixels: 75 lines, got " .. #lines)
sound(long, 40, lines, "a word of 300 characters")
lines = NewsText.justified(long, 40, measure, italian)
sound(long, 40, lines, "a word of 300 characters, hyphenated")
-- Narrower than a character: one a line
lines = NewsText.justified("città ok", 5, measure, italian)
check(#lines == 7 and lines[5].words[1].text == "à", "a character a line: " .. show(lines))
sound("città ok", 5, lines, "narrower than a character")
check(#NewsText.justified("abc", 0, measure) == 3 and #NewsText.justified("abc", -10, measure) == 3,
    "no width: a character a line")
check(#NewsText.justified("abc", 0 / 0, measure) == 3 and #NewsText.justified("abc", nil, measure) == 3,
    "width not a number: a character a line")
-- Characters, not bytes
lines = NewsText.justified("àèìòùàèìòù", 30, measure)
check(#lines == 4 and lines[1].words[1].text == "àèì", "accented letters split whole: " .. show(lines))
-- Any bytes: never an error, the bytes back whole
local bad = { "gior\255nale \128\128\128 abc", "citt\195 \195\195\195\195 x", "\237\160\128\244\144\128\128 é",
              "\0\0\0 \1\2\3", ("\255"):rep(500), "a-", "-a", "--", "'", "' '", "a'-'b", "«»", "a -b- c" }
for _i, text in ipairs(bad) do
    for _j, width in ipairs({ 0, 10, 25, 40, 100 }) do
        local ok, result = pcall(NewsText.justified, text, width, measure, italian)
        check(ok, "bad bytes: no error, " .. tostring(result))
        sound(text, width, result, "bad bytes")
        ok, result = pcall(NewsText.left, text, width, measure, 1)
        check(ok, "bad bytes on the left: no error, " .. tostring(result))
    end
end
-- Random text: sound at any width
math.randomseed(16122026)
local alphabet = { "a", "b", "e", "i", "o", "r", "t", "à", "é", "'", "’", "-", "—", ",", ".", "«", "»", " ", " ",
                   " ", "\194\160", "\n", "\255", "1", "\194\173", "\226\128\137", "\226\128\175", "\239\187\191" }
for _round = 1, 300 do
    local parts = {}
    for _k = 1, math.random(0, 120) do parts[#parts + 1] = alphabet[math.random(#alphabet)] end
    local text, width = table.concat(parts), math.random(0, 160)
    sound(text, width, NewsText.justified(text, width, measure, italian), "random at " .. width .. ": " .. text)
end
-- A piece longer than any word: not hyphenated, cut where it fits; one of a few hundred
-- characters as ever
do
    local asked = 0
    local counting = { points = function(_self, word) asked = asked + 1 return italian:points(word) end }
    local huge = ("giornale"):rep(1000)
    local huge_lines = NewsText.justified("una " .. huge .. " fine", 420, measure, counting)
    sound("una " .. huge .. " fine", 420, huge_lines, "a huge word")
    local full = 0
    for _i, line in ipairs(huge_lines) do
        local word = line.words[#line.words]
        check(word.broken == nil or word.broken == "", "a huge word: no hyphen added")
        if word.broken and line.width == 420 then full = full + 1 end
    end
    check(full >= #huge_lines - 3, "a huge word: every line full")
    check(asked == 0, "a huge word: no points asked for it: " .. asked)
    local long_lines = NewsText.justified(("giornale"):rep(40), 420, measure, italian)
    check(long_lines[1].words[1].broken == "-", "320 characters: hyphenated")
end
print("long words and any bytes: ok")

-- A measure that isn't additive -----------------------------------------------------------
for width = 20, 400, 3 do
    sound(paragraph, width, NewsText.justified(paragraph, width, kerned, italian), "kerned at " .. width, kerned)
    sound(paragraph, width, NewsText.justified(paragraph, width, kerned), "kerned, none, at " .. width, kerned)
    for _i, line in ipairs(NewsText.left(paragraph, width, kerned)) do
        check(line.width <= width and line.width == line.words[#line.words].x + kerned(line.words[#line.words].text),
            "kerned on the left at " .. width)
    end
    local cut_lines, cut = NewsText.left(paragraph, width, kerned, 2)
    local last_word = cut_lines[2].words[#cut_lines[2].words]
    check(cut and last_word.x + kerned(last_word.text) <= width, "kerned, cut, … within " .. width)
end
for width = 10, 60, 7 do
    sound(long, width, NewsText.justified(long, width, kerned, italian), "kerned long word at " .. width, kerned)
    sound(long, width, NewsText.justified(long, width, kerned), "kerned long word, none, at " .. width, kerned)
end
for _round = 1, 300 do
    local parts = {}
    for _k = 1, math.random(0, 120) do parts[#parts + 1] = alphabet[math.random(#alphabet)] end
    local text, width = table.concat(parts), math.random(0, 160)
    sound(text, width, NewsText.justified(text, width, kerned, italian), "kerned random at " .. width .. ": " .. text, kerned)
end
print("a measure that isn't additive: ok")

-- How many times a paragraph of 6,000 characters is measured
local words = {}
for word in paragraph:gmatch("%S+") do words[#words + 1] = word end
local parts, size = {}, 0
while size < 6000 do
    local word = words[#parts % #words + 1]
    parts[#parts + 1] = word
    size = size + #word + 1
end
local big = table.concat(parts, " ")
big = big:sub(1, 6000):gsub("[\128-\191]+$", ""):gsub("[\192-\255]$", "")
calls = 0
local t0 = os.clock()
lines = NewsText.justified(big, 420, measure, italian)
local took = os.clock() - t0
local measured = calls
sound(big, 420, lines, "6,000 characters")
print(("6,000 characters, 420 pixels: %d lines, measure called %d times, %.3f s"):format(#lines, measured, took))
check(measured < 2 * #lines + 200, "a paragraph measured about once a word it has and a break: " .. measured)
check(took < 1, "6,000 characters in under a second")
-- The same with words that are all different (the one above repeats itself, and repeated
-- words are measured once): about one measure a word, a few a line
local syllables = { "ca", "pre", "si", "den", "te", "gior", "na", "le", "mi", "ni", "stro", "to", "ri", "la", "vo" }
parts, size = {}, 0
while true do
    local word = {}
    for _k = 1, math.random(1, 5) do word[#word + 1] = syllables[math.random(#syllables)] end
    word = table.concat(word) .. (math.random(8) == 1 and "," or "")
    if size + #word + 1 > 6000 then break end
    parts[#parts + 1] = word
    size = size + #word + 1
end
local varied = table.concat(parts, " ")
local distinct = {}
for _i, word in ipairs(parts) do distinct[word] = true end
local kinds = 0
for _word in pairs(distinct) do kinds = kinds + 1 end
calls = 0
lines = NewsText.justified(varied, 420, measure, italian)
measured = calls
sound(varied, 420, lines, "6,000 characters, varied")
print(("6,000 characters of %d words, %d different, 420 pixels: %d lines, measure called %d times"):format(
    #parts, kinds, #lines, measured))
check(measured <= kinds + 3 * #lines + 60, "about once a different word and a few times a line: " .. measured)
-- A word of 6,000 characters, all hyphen points, and one of dashes
for _i, word in ipairs({ ("giornale"):rep(750), ("a-"):rep(3000), ("x"):rep(6000) }) do
    calls = 0
    t0 = os.clock()
    lines = NewsText.justified(word, 420, measure, italian)
    check(os.clock() - t0 < 1, "a word of 6,000 characters in under a second")
    print(("a word of 6,000 characters (%s...): %d lines, measure called %d times"):format(word:sub(1, 8), #lines, calls))
    check(calls < 4 * #lines + 100, "a long word measured a few times a line: " .. calls)
    sound(word, 420, lines, "a word of 6,000 characters")
end
print("measures: ok")

-- Lines of different widths ------------------------------------------------------------------
-- Every line within its own width, every line but the last at it where its spaces allow, the
-- text back whole: sound() with the width of each line
local function sound_at(text, width_of, lines, what)
    check(rejoin(lines) == normal(text), what .. ": the text back whole, got " .. show(lines))
    for i, line in ipairs(lines) do
        local width = width_of(i)
        local words = line.words
        check(#words > 0, what .. ": no empty line")
        local last = words[#words]
        check(line.width == last.x + last.w, what .. ": the line's width is where it ends")
        check(line.width <= width or (#words == 1 and #chars_of(last.text) == 1),
            what .. ": line " .. i .. " within " .. width .. ": " .. show({ line }))
        if i < #lines and #words > 1 then
            local sum = 0
            for _k, word in ipairs(words) do sum = sum + word.w end
            if math.ceil((width - sum) / (#words - 1)) <= 3 * CHAR or sum + (#words - 1) * CHAR >= 0.75 * width then
                check(line.width == width, what .. ": line " .. i .. " at its width " .. width .. ": " .. show({ line }))
            else
                for k = 2, #words do
                    check(words[k].x == words[k - 1].x + words[k - 1].w + CHAR, what .. ": line " .. i .. " on the left")
                end
            end
        end
        if i == #lines then
            for k = 2, #words do
                check(words[k].x == words[k - 1].x + words[k - 1].w + CHAR, what .. ": the last line on the left")
            end
        end
    end
end

-- A line three quarters full of its own width (a function's): justified whatever its spaces;
-- one half full on the left
local own = function(i) return i == 1 and 600 or 900 end
lines = NewsText.justified(full .. " " .. half, own, measure)
check(lines[1].width == 600 and lines[1].words[3].x == 580, "90% of its own width: justified, " .. show({ lines[1] }))
sound_at(full .. " " .. half, own, lines, "90% of its own width")
lines = NewsText.justified(half .. " " .. full, own, measure)
check(lines[1].width == 290 and lines[1].words[2].x == 150, "48% of its own width: on the left, " .. show({ lines[1] }))
sound_at(half .. " " .. full, own, lines, "48% of its own width")
-- Three lines of 200, then 500: each at its own width, the words once and in order
local narrow_then_wide = function(i) return i <= 3 and 200 or 500 end
lines = NewsText.justified(paragraph, narrow_then_wide, measure, italian)
check(#lines > 5, "a paragraph on several lines: " .. #lines)
for i = 1, 3 do check(lines[i].width == 200, "line " .. i .. " ends at 200: " .. show({ lines[i] })) end
for i = 4, #lines - 1 do check(lines[i].width == 500, "line " .. i .. " ends at 500: " .. show({ lines[i] })) end
check(lines[#lines].width <= 500, "the last line within 500")
sound_at(paragraph, narrow_then_wide, lines, "200 then 500")
for _i, m in ipairs({ measure, kerned }) do
    for _j, hy in ipairs({ italian, NewsHyphen.none }) do
        for split = 1, 6 do
            for _k, pair in ipairs({ { 120, 400 }, { 400, 120 }, { 37, 260 } }) do
                local width_of = function(i) return i <= split and pair[1] or pair[2] end
                lines = NewsText.justified(paragraph, width_of, m, hy)
                check(rejoin(lines) == normal(paragraph), "words once and in order")
                for i, line in ipairs(lines) do
                    local last = line.words[#line.words]
                    check(line.width <= width_of(i) or (#line.words == 1 and #chars_of(last.text) == 1),
                        "within each line's width")
                end
            end
        end
    end
end
-- A word cut at line 3 goes on at line 4, with line 4's width: ghijklmnopqrst is 140, wider
-- than 100, so it would be cut again if line 4 were as narrow as line 3
local hundred_then_300 = function(i) return i <= 3 and 100 or 300 end
local text = "aaaaaaaaaa bbbbbbbbbb xx abcdefghijklmnopqrst cccc dddd eeee ffff gggg"
lines = NewsText.justified(text, hundred_then_300, measure, standin({ abcdefghijklmnopqrst = { 3, 6 } }))
check(#lines == 5, "five lines: " .. show(lines))
check(texts(lines[3]) == "xx abcdef-" and lines[3].words[2].broken == "-" and lines[3].width == 100,
    "cut at line 3: " .. show({ lines[3] }))
check(texts(lines[4]) == "ghijklmnopqrst cccc dddd eeee" and lines[4].words[1].broken == nil and lines[4].width == 300,
    "the rest at line 4, at 300: " .. show({ lines[4] }))
check(texts(lines[5]) == "ffff gggg" and lines[5].width == 90, "the last on the left: " .. show({ lines[5] }))
sound_at(text, hundred_then_300, lines, "a cut word goes on")
-- The width asked once a line, in order, from 1
local asked_lines = {}
lines = NewsText.justified(paragraph, function(i) asked_lines[#asked_lines + 1] = i; return 250 end, measure, italian)
check(#asked_lines == #lines, "the width asked once a line: " .. #asked_lines .. " for " .. #lines)
for i, n in ipairs(asked_lines) do check(n == i, "the width asked in order from 1") end

-- A width that doesn't change: the same lines as the number
local function same(a, b, path)
    if type(a) ~= "table" or type(b) ~= "table" then
        check(a == b, "the same as the number at " .. path .. ": " .. tostring(a) .. " ~= " .. tostring(b))
        return
    end
    for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
    for k in pairs(b) do check(a[k] ~= nil, "the same as the number: nothing more at " .. path .. "." .. tostring(k)) end
end
for _i, text_ in ipairs({ "aaa bbb ccc ddd", paragraph, long }) do
    for _j, width in ipairs({ 0, 5, 40, 115, 200, 333 }) do
        for _k, hy in ipairs({ italian, NewsHyphen.none }) do
            same(NewsText.justified(text_, function() return width end, measure, hy),
                NewsText.justified(text_, width, measure, hy), "width " .. width)
        end
    end
end

-- Widths that aren't positive numbers: 1 pixel, a character a line, no error, no end-less loop
for _i, case in ipairs({ { nil }, { 0 }, { -5 }, { "x" }, { 0 / 0 }, { -math.huge }, { 0.4 } }) do
    local bad_width = case[1]
    local ok, result = pcall(NewsText.justified, "città ok", function() return bad_width end, measure, italian)
    check(ok, "width " .. tostring(bad_width) .. ": no error, " .. tostring(result))
    check(#result == 7, "width " .. tostring(bad_width) .. ": a character a line, " .. show(result))
    for _j, line in ipairs(result) do
        check(#line.words == 1 and #chars_of(line.words[1].text) == 1, "one character a line: " .. show({ line }))
    end
    check(rejoin(result) == "città ok", "the text back whole")
end
-- Only some lines bad: the others still at their width
lines = NewsText.justified("aaa bbb ccc ddd eee fff", function(i) return i == 2 and -5 or 70 end, measure)
check(texts(lines[1]) == "aaa bbb" and lines[1].width == 70 and texts(lines[2]) == "c" and texts(lines[3]) == "cc ddd",
    "a bad line among good ones: " .. show(lines))
print("lines of different widths: ok")

-- On the left -------------------------------------------------------------------------------
local title = "Il governo approva la legge di bilancio dopo una lunga notte di trattative"
lines = NewsText.left(title, 200, measure)
check(#lines >= 3, "a title on lines: " .. show(lines))
for _i, line in ipairs(lines) do
    for k, word in ipairs(line.words) do
        check(k == 1 or word.x == line.words[k - 1].x + line.words[k - 1].w + CHAR, "on the left: one space")
        check(word.broken == nil, "no hyphenation on the left")
    end
    check(line.width <= 200, "within the width")
end
check(rejoin(lines) == title, "the title back whole")
local cut
lines, cut = NewsText.left(title, 200, measure, 2)
check(#lines == 2 and cut == true, "cut at two lines")
local last = lines[2].words[#lines[2].words]
check(last.text:sub(-3) == "…" and lines[2].width <= 200 and last.x + measure(last.text) <= 200,
    "the last line ends with … within the width: " .. show(lines))
check(lines[2].width == last.x + last.w and last.broken == nil, "the cut line's width and end")
check(texts(lines[1]) == "Il governo approva" and texts(lines[2]) == "la legge di…", "words dropped for …: " .. show(lines))
lines, cut = NewsText.left(title, 200, measure, #NewsText.left(title, 200, measure))
check(not cut and rejoin(lines) == title, "a cap that holds the text: not cut")
lines, cut = NewsText.left(title, 200, measure, nil)
check(not cut and rejoin(lines) == title, "no cap")
lines, cut = NewsText.left(title, 200, measure, 0)
check(#lines == 0 and cut == true, "a cap of 0: no lines, cut")
lines, cut = NewsText.left("   ", 200, measure, 0)
check(#lines == 0 and cut == false, "a cap of 0, no text: not cut")
lines, cut = NewsText.left("", 200, measure, 3)
check(#lines == 0 and cut == false, "no text")
-- Words dropped until … fits: "aaaa bbbb" fills 90 of 90; then characters of a single word
lines, cut = NewsText.left("aaaa bbbb cccc", 90, measure, 1)
check(cut and texts(lines[1]) == "aaaa…" and lines[1].width == 50, "a word dropped for …: " .. show(lines))
lines, cut = NewsText.left("abcdefghijklmnop", 50, measure, 1)
check(cut and texts(lines[1]) == "abcd…" and lines[1].width == 50, "characters dropped for …: " .. show(lines))
lines, cut = NewsText.left("abcdefghijklmnop", 5, measure, 2)
check(cut and #lines == 2 and lines[2].words[1].text == "…", "only … left: " .. show(lines))
-- A word wider than the line: split by characters, no hyphen
lines = NewsText.left(long, 40, measure)
check(#lines == 75 and rejoin(lines) == long, "a long word on the left: split by characters")
-- A 300-character title, three lines at most
local title300 = ("parola "):rep(43):sub(1, 300)
lines, cut = NewsText.left(title300, 400, measure, 3)
check(#lines == 3 and cut and lines[3].width <= 400, "a title of 300 characters in three lines")
print("left: ok")

-- On the left, the first line starting further in (something else is set before it) ------------
for _i, none in ipairs{ 0, -5, 0 / 0, "x" } do
    check(show(NewsText.left(title, 200, measure, 2, none)) == show(NewsText.left(title, 200, measure, 2)),
        "no indent: the same lines")
end
lines, cut = NewsText.left("aaa bbb ccc ddd", 100, measure, nil, 30)
check(show(lines) == "[aaa@30 bbb@70] [ccc@0 ddd@40]" and not cut, "only the first line further in: " .. show(lines))
check(lines[1].width == 100 and lines[2].width == 70, "each line's width, from the column's left edge")
-- To the pixel, and a pixel less: the first word goes whole to the second line
lines = NewsText.left("aaaaaaa bb", 100, measure, nil, 30)
check(show(lines) == "[aaaaaaa@30] [bb@0]", "a first word that just fits: " .. show(lines))
lines = NewsText.left("aaaaaaa bb", 100, measure, nil, 31)
check(show(lines) == "[] [aaaaaaa@0 bb@80]" and lines[1].width == 0, "one that doesn't: whole, below: " .. show(lines))
lines = NewsText.left("aaaaaaaaaaaa", 100, measure, nil, 30)
check(show(lines) == "[] [aaaaaaaaaa@0] [aa@0]", "a word wider than the column isn't cut beside the indent: " .. show(lines))
-- A dash of the word's own is a break there as anywhere
lines = NewsText.left("italo-francese", 100, measure, nil, 30)
check(show(lines) == "[italo-@30] [francese@0]", "a word's own hyphen: " .. show(lines))
-- No room at all, less than none
for _i, indent in ipairs{ 100, 101, 5000, math.huge } do
    lines = NewsText.left("aaa bbb", 100, measure, 2, indent)
    check(show(lines) == "[] [aaa@0 bbb@40]", "an indent of " .. indent .. ": " .. show(lines))
end
-- With a cap
lines, cut = NewsText.left("aaa bbb ccc ddd eee", 100, measure, 2, 30)
check(cut and show(lines) == "[aaa@30 bbb@70] [ccc@0 ddd…@40]", "the second line ends with …: " .. show(lines))
lines, cut = NewsText.left("aaa bbb ccc", 100, measure, 1, 30)
check(cut and show(lines) == "[aaa…@30]" and lines[1].width == 70, "a cap of one: … on the first: " .. show(lines))
lines, cut = NewsText.left("aaaaaaaaa", 100, measure, 1, 80)
check(cut and show(lines) == "[…@80]", "a cap of one, the word not fitting: … alone: " .. show(lines))
lines, cut = NewsText.left("aaaaaaaaa", 100, measure, 1, 95)
check(cut and show(lines) == "[]" and lines[1].width == 0, "no room even for …: an empty line: " .. show(lines))
for _i, text in ipairs{ "", "   " } do
    lines, cut = NewsText.left(text, 100, measure, 2, 30)
    check(#lines == 0 and cut == false, "no text, an indent: no lines")
end
-- Whatever the text, the width and the indent: nothing past the width, the text back whole
for width = 10, 130, 7 do
    for indent = 0, 140, 9 do
        lines = NewsText.left(title, width, measure, nil, indent)
        check(rejoin(lines) == title, "an indent: the title back whole")
        for k, line in ipairs(lines) do
            check(line.width <= width, "an indent: within the width")
            check(#line.words > 0 or k == 1, "an indent: only the first line may be empty")
            check(#line.words == 0 or line.words[1].x == (k == 1 and indent or 0), "an indent: the first line's alone")
        end
    end
end
print("left, the first line further in: ok")
