--[[--
PocKoBook: Italian hyphenation for the News app's pages (Liang's algorithm).

The article text is justified, and an Italian column without hyphens is full of wide spaces.
The app runs without KOReader, so it can't ask crengine; it reads the same rules crengine
uses, KOReader's data/hyph/Italian.pattern (tex-hyphen's hyph-it.tex): one <pattern>
element a line, letters with digits between them, a space where TeX writes the dot of a
word's start or end. load builds from them, once, a tree keyed by letters, so that a word
costs a walk from each of its letters as deep as the longest pattern, never more.

points gives after how many characters (UTF-8's, not bytes: "città" has five) a word may be
cut, with at least 2 letters before a cut and 2 after (the file doesn't give its own; these
are tex-hyphen's for Italian). A word gets none when it has fewer than 5 letters, is all in
capitals (an acronym), or is not a plain word: a figure, an apostrophe, a hyphen, any other
mark (the caller cuts at those itself), a letter outside the Latin ones Italian text carries
(ASCII's and Latin-1's: à è é ì ò ó ù, and ç, ñ, ü, ö...) or bytes that aren't UTF-8.
Capitals count as small letters. The patterns know a-z only: around a letter they don't know
they simply don't match, and the rest of the word is cut where they allow. For a vowel that
is right (Má-la-ga, Schrö-der); for a consonant it isn't: "2rc" keeps r with c, but can't
see ç, and "1r" alone cuts Ba-rça, Fra-nçois. So a cut is dropped where a Latin-1 consonant
the patterns' own letters don't hold (ç ñ ß ð þ, for these) is the letter before it or one of
the two after it: François is not cut, Fe-ner-bahçe is. Which letters the patterns hold is
read from them; which Latin-1 letters are consonants is CONSONANTS, below.

The file is KOReader's, not the app's: load reads at most MAX_BYTES of it (the real one is
8 KB), leaves out a pattern over LONGEST bytes (the real ones have 9 characters at most; a
long one would cost a node of the tree for each of its letters) and refuses a file with no pattern in it, rather than
give something that never cuts, or one cut short (a <pattern> never closed, or no
</HyphenationDescription> after the patterns), rather than cut where the missing patterns
would have kept a word whole. Without the file the app uses NewsHyphen.none, which never
cuts. Neither ever raises, whatever it is given.
]]

local NewsHyphen = {}

NewsHyphen.MAX_BYTES = 1024 * 1024

local LEFT, RIGHT = 2, 2 -- letters at least before and after a cut
local SHORTEST = 5 -- fewer letters than this: no cut
local EDGE = " " -- a word's start or end, in the patterns as in the walk
local VALUES = 1 -- a node's values; its other keys are letters, all strings
local LONGEST = 64 -- bytes of one pattern, at most
local OPEN, CLOSE = "<pattern>", "</pattern>"
local END = "</HyphenationDescription>"
-- Latin-1's consonants, as small letters (the capitals are folded to these); its other
-- letters are vowels
local CONSONANTS = { "ç", "ð", "ñ", "þ", "ß" }
-- A character of a pattern: a byte below 128, or a UTF-8 lead and its continuations
local CHAR = "[%z\1-\127\194-\244][\128-\191]*"

-- A word's letters, by byte: ASCII's small and capital letters, and the second byte of
-- Latin-1's after \195 (U+00C0..U+00FF but for × and ÷), each to its small letter
local SMALL, CAPITAL = {}, {}
for b = 97, 122 do SMALL[b] = string.char(b) end
for b = 65, 90 do CAPITAL[b] = string.char(b + 32) end
local LATIN_SMALL, LATIN_CAPITAL = {}, {}
for b = 0x80, 0x9E do
    if b ~= 0x97 then LATIN_CAPITAL[b] = "\195" .. string.char(b + 0x20) end
end
for b = 0x9F, 0xBF do
    if b ~= 0xB7 then LATIN_SMALL[b] = "\195" .. string.char(b) end
end

-- The word as small letters between two EDGEs, its number of letters and whether any of
-- them is small; nil if it isn't a plain word
local function letters(word)
    if type(word) ~= "string" then return nil end
    local out, n, small, i, len = { EDGE }, 0, false, 1, #word
    while i <= len do
        local b, char = word:byte(i), nil
        if SMALL[b] then
            char, small = SMALL[b], true
        elseif CAPITAL[b] then
            char = CAPITAL[b]
        elseif b == 195 then
            i = i + 1
            local c = word:byte(i)
            if LATIN_SMALL[c] then
                char, small = LATIN_SMALL[c], true
            else
                char = LATIN_CAPITAL[c]
            end
        end
        if not char then return nil end
        n = n + 1
        out[n + 1] = char
        i = i + 1
    end
    out[n + 2] = EDGE
    return out, n, small
end

-- One pattern into the tree: its characters as the path, its digits as the values at its
-- end (values[k] is the one before its k-th character, the last one after them all). A
-- pattern that isn't UTF-8 or has no letter is left out; known gets the letters of the others.
local function add(tree, known, pattern)
    local chars, values, seen = {}, { 0 }, 0
    for char in pattern:gmatch(CHAR) do
        seen = seen + #char
        local digit = char:match("^%d$")
        if digit then
            values[#chars + 1] = tonumber(digit)
        else
            chars[#chars + 1] = char
            values[#chars + 1] = 0
        end
    end
    if seen ~= #pattern or #chars == 0 or (#chars == 1 and chars[1] == EDGE) then return false end
    local node = tree
    for _i, char in ipairs(chars) do
        known[char] = true
        local next_node = node[char]
        if not next_node then
            next_node = {}
            node[char] = next_node
        end
        node = next_node
    end
    local old = node[VALUES]
    if old then -- the same letters twice: the higher value of each
        for k = 1, #values do values[k] = math.max(values[k], old[k]) end
    end
    node[VALUES] = values
    return true
end

local Hyphen = {}
Hyphen.__index = Hyphen

function Hyphen:points(word)
    local padded, n, small = letters(word)
    if not padded or n < SHORTEST or not small then return {} end
    -- best[j]: the highest value found between padded[j - 1] and padded[j]
    local best, last = {}, n + 2
    for start = 1, last do
        local node = self.tree
        for j = start, last do
            node = node[padded[j]]
            if not node then break end
            local values = node[VALUES]
            if values then
                for k = 1, #values do
                    local at = start + k - 1
                    if values[k] > (best[at] or 0) then best[at] = values[k] end
                end
            end
        end
    end
    -- A cut after m letters is between padded[m + 1] and padded[m + 2]; odd values cut
    local points = {}
    -- and none beside a consonant the patterns don't know: m's letter, and the next two
    local unknown = self.unknown
    for m = LEFT, n - RIGHT do
        if (best[m + 2] or 0) % 2 == 1
                and not (unknown[padded[m + 1]] or unknown[padded[m + 2]] or unknown[padded[m + 3]]) then
            points[#points + 1] = m
        end
    end
    return points
end

-- The patterns in the file at path, as something to hyphenate with; nil and why if the file
-- can't be read, is over MAX_BYTES, is cut short or has no pattern
function NewsHyphen.load(path)
    if type(path) ~= "string" then return nil, "no path" end
    local file, err = io.open(path, "rb")
    if not file then return nil, "can't open: " .. tostring(err) end
    local ok, text, read_err = pcall(file.read, file, NewsHyphen.MAX_BYTES + 1)
    file:close()
    if not ok or (text == nil and read_err) then return nil, "can't read: " .. tostring(read_err or text) end
    text = text or ""
    if #text > NewsHyphen.MAX_BYTES then return nil, "over " .. NewsHyphen.MAX_BYTES .. " bytes" end
    local tree, known, count, pos = {}, {}, 0, 1
    while true do
        local open = text:find(OPEN, pos, true)
        if not open then break end
        local close = text:find(CLOSE, open + #OPEN, true)
        if not close then return nil, "cut short: a <pattern> never closed" end
        if close - open - #OPEN <= LONGEST and add(tree, known, text:sub(open + #OPEN, close - 1)) then
            count = count + 1
        end
        pos = close + #CLOSE
    end
    if not text:find(END, pos, true) then return nil, "cut short: no " .. END .. " after the patterns" end
    if count == 0 then return nil, "no <pattern> with letters" end
    local unknown = {}
    for _i, char in ipairs(CONSONANTS) do
        if not known[char] then unknown[char] = true end
    end
    return setmetatable({ tree = tree, unknown = unknown }, Hyphen)
end

-- For when the file isn't there: the text is justified, never cut
NewsHyphen.none = { points = function() return {} end }

return NewsHyphen
