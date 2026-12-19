--[[--
PocKoBook: the News app's lines: text broken into lines that fit a column (the pages are
newslayout.lua's and newsarticle.lua's).

The app draws its own pages, without crengine, so it has to decide itself where a line ends.
This decides only that: it draws nothing and knows the font only through `measure(string)`,
the width in pixels of a string (whole pixels; anything else is rounded up, and a width that
isn't a number counts as 0). measure is costly on the reader (it shapes the text), so within
one call each string is measured once, the space once, a line never as it grows: a line is
the widths of its words and spaces added up.

NewsText.justified(text, width, measure, hyphen) -> lines, for an article's paragraphs: each
line { words = { { text, x, w, broken }... }, width }, x from the column's left edge, w the
word's width, width where the line's last word ends. `width` is the room of every line, or a
function width(i) -> the room of line i (from 1), for a text that runs beside a photo and then
across the whole column: it is asked once a line, as the line opens, in order, and an answer
that isn't a positive number counts as 1 pixel. Every line but the last reaches its own room
exactly (the spaces widened in equal parts, the pixels left over one each to the first
spaces); the last stays on the left, and so does a line with one word, or whose spaces would
be wider than three normal ones while its words with normal spaces fill less than three
quarters of its room (a fuller line is justified whatever its spaces: left short in the middle
of a paragraph it would read as the paragraph's end). A word that doesn't fit what is left
of a line is cut at its last hyphenation point that fits with the hyphen, and its rest goes
on in the next line's room: the "-" is in the first part's text (and its width), and that
part's `broken` is the text added at the cut ("-", or "" where nothing was), nil on every
word that isn't cut. Where a word holds a hyphen or a dash of its own (italo-francese,
1990-2026, pace—guerra) it may also be cut just after it, adding nothing. An apostrophe is
never a cut.

NewsText.left(text, width, measure, max_lines, indent) -> lines, cut, for titles, summaries,
captions and the index, width a number only: the same lines, all on the left, with no hyphenation
(but the cuts after a hyphen or a dash of the word's own). With more than max_lines lines
(nil: no cap) only those are given, the last ending with "…" within width (words dropped
from its end, then characters, until it fits; "…" alone if nothing else does), and cut is
true; max_lines 0 gives no lines, cut true if there was any text. With an indent (pixels; nil
or not above 0: none) the first line's words start that far in, for a text that follows
something set in another type (a brief's theme): x still counts from the column's left edge,
and the other lines start there. The first word is then as one in the middle of a line: where
it doesn't fit it goes whole to the second line (never cut between characters beside the
indent), and the first is a line with no words, its width 0; so it is too if it is also the
last allowed and not even "…" fits after the indent.

Both: lines break only at spaces, and punctuation stays with its word. What a space is is
decided here, once, for every caller (WHITE below). Taken out of the text before anything
else: the soft hyphen U+00AD and the invisible U+200B, U+200C, U+200D, U+2060, U+FEFF (the
patterns cut the word instead). Spaces: ASCII's white space (a tab, a newline...), U+2002 to
U+2006, U+2009, U+200A, U+2028, U+2029, U+3000; a run of them is one space, and none is kept
at a line's ends. Never a break: U+00A0, U+202F, U+2007 ("10 km" stays together). Text with
nothing but spaces, or nothing but what is taken out, gives no lines. A word wider than the
whole line where no cut fits is cut between characters, as many as fit, at least one: a
column narrower than a character gets one a line. Characters are UTF-8's, never cut inside;
a byte that isn't part of one is a character of its own. Nothing raises or runs without end,
whatever the text.

What hyphen:points (pockobook/newshyphen) is asked: plain words only. The marks at both ends
of a piece of text between spaces come off («governo,» asks governo), and what is left is
parted at every mark in it (apostrophes, hyphens, quotes, a slash, a full stop...) and at a
space that never breaks: italo-francese asks italo and francese, l’«intelligenza» and
presidente/ministro the words in them. Those marks part words for the patterns only; a line
is cut after none of them but a hyphen or a dash. What comes before an apostrophe is never
asked (KOReader's patterns have lost the Italian ones for elided forms: quest would be
que-st'anno), nor a word with an apostrophe after it (quell’, po'), unless the piece opened
with a single quote: then that is a closing quote, and ‘intelligenza’ or 'governo', asks the
word. The points it gives are put back where they are in the whole piece, and a hyphen is
never added after a single character (as when a word cut between characters goes on). A
hyphen of nil is NewsHyphen.none: no points.

Where a word must be cut, its characters are measured one by one (each once in a call) and
added up to find the cut that fits; the part is then measured whole, and the cut moved back
if it doesn't fit after all. So a word of thousands of characters costs a few measures a
line, never one of its whole rest a line. A piece longer than LONGEST characters is no word:
it isn't hyphenated, nor cut at a dash, only between characters, as many as fit (its cuts,
looked for again at each line, would take seconds on the reader).
]]

local NewsHyphen = require("pockobook/newshyphen")

local NewsText = {}

local HYPHEN = "-"
local ELLIPSIS = "…"
local PIECE = "[^ \t\n\r\v\f]+" -- once WHITE.spaces are " "
local WIDEST_GAP = 3 -- a justified line's spaces at most this many normal ones...
local FULL = 0.75 -- ...unless its words and normal spaces already fill this much of its room
local LONGEST = 400 -- characters of a piece whose hyphenation points are looked for
local MAX_PIXELS = 2 ^ 30 -- above it a measure or a height is taken as this

-- White space, for every caller: taken out of the text first, read as a space, never a break
local WHITE = {
    removed = {
        "\194\173", -- U+00AD soft hyphen
        "\226\128\139", "\226\128\140", "\226\128\141", -- U+200B, U+200C, U+200D
        "\226\129\160", "\239\187\191", -- U+2060, U+FEFF
    },
    spaces = {
        "\226\128\130", "\226\128\131", "\226\128\132", "\226\128\133", "\226\128\134", -- U+2002..U+2006
        "\226\128\137", "\226\128\138", -- U+2009, U+200A
        "\226\128\168", "\226\128\169", -- U+2028, U+2029
        "\227\128\128", -- U+3000
    },
    no_break = {
        "\194\160", "\226\128\175", "\226\128\135", -- U+00A0, U+202F, U+2007
    },
}
local NO_BREAK = {}
for _i, char in ipairs(WHITE.no_break) do NO_BREAK[char] = true end

-- A word's own hyphens and dashes: a cut after one adds nothing
local DASHES = { ["-"] = true, ["‐"] = true, ["‒"] = true, ["–"] = true, ["—"] = true, ["―"] = true }
local APOSTROPHES = { ["'"] = true, ["’"] = true, ["‘"] = true, ["ʼ"] = true }
-- Before a word, these open a quote that an apostrophe after it closes
local OPENING_QUOTES = { ["'"] = true, ["‘"] = true }
-- Marks that come off the ends of a piece before it is asked for points (with ASCII's
-- punctuation); the no-break hyphen parts a word but is never a cut
local NO_BREAK_HYPHEN = "‑"
local MARKS = { [NO_BREAK_HYPHEN] = true }
for _i, mark in ipairs({ "«", "»", "‹", "›", "“", "”", "„", "‟", "‚", "‛", "…", "¡", "¿", "·", "•", "′", "″" }) do
    MARKS[mark] = true
end
for mark in pairs(DASHES) do MARKS[mark] = true end
for mark in pairs(APOSTROPHES) do MARKS[mark] = true end

local function is_mark(char)
    return MARKS[char] or (#char == 1 and char:find("^%p$") ~= nil)
end

-- A number that can be added and compared: nil, NaN, below 0 -> 0
local function pixels(value)
    value = tonumber(value)
    if not value or value ~= value or value < 0 then return 0 end
    return math.min(value, MAX_PIXELS)
end

-- Where each character of s starts, and #s + 1 after the last: a valid UTF-8 sequence is a
-- character, any other byte one of its own
local function char_starts(s)
    local starts, i, len = {}, 1, #s
    while i <= len do
        starts[#starts + 1] = i
        local b, size = s:byte(i), 1
        if b >= 0xC2 and b <= 0xDF then size = 2
        elseif b >= 0xE0 and b <= 0xEF then size = 3
        elseif b >= 0xF0 and b <= 0xF4 then size = 4 end
        if size > 1 then
            -- no overlong forms, no surrogates, nothing past U+10FFFF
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
        i = i + size
    end
    starts[#starts + 1] = len + 1
    return starts
end

-- The points of the plain words in a piece, as cuts after its k-th character: cuts[k] is
-- what the cut adds (HYPHEN at a hyphenation point, "" after a dash of the word's own)
local function find_cuts(s, starts, n, hyphen)
    local function char(k) return s:sub(starts[k], starts[k + 1] - 1) end
    local first, last = 1, n
    while first <= last and is_mark(char(first)) do first = first + 1 end
    while last >= first and is_mark(char(last)) do last = last - 1 end
    -- An apostrophe just after the last word elides it ("quell’"), unless a single quote
    -- opened the piece: then it closes that ("‘intelligenza’")
    local opened = false
    for k = 1, first - 1 do
        if OPENING_QUOTES[char(k)] then opened = true end
    end
    local elided_end = last < n and APOSTROPHES[char(last + 1)] and not opened
    local cuts = {}
    local seg = first -- where the word being read starts
    for k = first, last + 1 do
        local c = k <= last and char(k)
        if DASHES[c] and k > first and k < last then cuts[k] = "" end
        if not c or is_mark(c) or NO_BREAK[c] then
            local elided = APOSTROPHES[c] or (not c and elided_end)
            if k > seg and not elided then
                local points = hyphen:points(s:sub(starts[seg], starts[k] - 1))
                local size = k - seg
                for _i, p in ipairs(type(points) == "table" and points or {}) do
                    if type(p) == "number" and p == math.floor(p) and p >= 1 and p < size then
                        cuts[seg - 1 + p] = cuts[seg - 1 + p] or HYPHEN
                    end
                end
            end
            seg = k + 1
        end
    end
    local list = {}
    for k = 1, n - 1 do
        if cuts[k] then list[#list + 1] = k end
    end
    return list, cuts
end

-- Lines in the making: each word's text, w and broken, x on the left, and the line's width.
-- width_of(i) is the room of line i, asked once as the line opens. With a limit, at most that
-- many lines; the second result is true if text was left out, the third the measure with its
-- cache, the fourth each line's room, for what is done to the lines after. With an indent, the
-- first line's words start there.
local function compose(text, width_of, measure, hyphen, limit, indent)
    for _i, char in ipairs(WHITE.removed) do text = text:gsub(char, "") end
    for _i, char in ipairs(WHITE.spaces) do text = text:gsub(char, " ") end
    local widths = {}
    local function W(s)
        local w = widths[s]
        if not w then
            w = math.ceil(pixels(measure(s)))
            widths[s] = w
        end
        return w
    end
    local space = W(" ")
    local lines, line = {}, nil
    local rooms, width = {}, 0 -- width: the room of the line being filled
    local start = 0 -- where its first word goes

    local function open()
        if limit and #lines >= limit then return false end
        line = { words = {}, width = 0 }
        lines[#lines + 1] = line
        width = width_of(#lines)
        rooms[#lines] = width
        start = #lines == 1 and indent or 0
        return true
    end
    local function put(word, w, broken)
        local words = line.words
        local x = #words > 0 and line.width + space or start
        words[#words + 1] = { text = word, x = x, w = w, broken = broken }
        line.width = x + w
        if broken then line = nil end
    end

    -- A piece known not to fit: its characters, their widths added up (sum[k], the first k),
    -- and its cuts, all worked out once
    local function study(piece)
        local starts = char_starts(piece)
        local n = #starts - 1
        local sum = { [0] = 0 }
        for k = 1, n do sum[k] = sum[k - 1] + W(piece:sub(starts[k], starts[k + 1] - 1)) end
        local list, cuts = {}, {}
        if n <= LONGEST then list, cuts = find_cuts(piece, starts, n, hyphen) end
        return { starts = starts, n = n, sum = sum, list = list, cuts = cuts }
    end
    local function part(piece, info, from, to)
        return piece:sub(info.starts[from], info.starts[to + 1] - 1)
    end

    -- The last cut from character `from` on that fits room, and the part with what it adds
    local function best_cut(piece, info, from, room)
        local list, cuts, sum = info.list, info.cuts, info.sum
        for i = #list, 1, -1 do
            local k = list[i]
            if k < from then break end
            local added = cuts[k]
            -- never one character alone before a hyphen (after a cut between characters)
            if (added == "" or k > from) and sum[k] - sum[from - 1] + (added == "" and 0 or W(added)) <= room then
                local text = part(piece, info, from, k) .. added
                local w = W(text)
                if w <= room then return k, text, w, added end
            end
        end
    end

    -- As many characters from `from` as fit room, at least one, fewer than all
    local function fit_chars(piece, info, from, room)
        local sum, k = info.sum, from
        while k + 1 < info.n and sum[k + 1] - sum[from - 1] <= room do k = k + 1 end
        local text = part(piece, info, from, k)
        local w = W(text)
        while w > room and k > from do
            k = k - 1
            text = part(piece, info, from, k)
            w = W(text)
        end
        return k, text, w
    end

    for piece in text:gmatch(PIECE) do
        local from, info = 1, nil
        while true do
            if not line and not open() then return lines, true, W, rooms end
            local empty = #line.words == 0
            local room = width - (empty and start or line.width + space)
            -- The rest of a cut word is measured only if its characters could fit a line
            local rest, w
            if from == 1 then
                rest = piece
            elseif info.sum[info.n] - info.sum[from - 1] <= 2 * width then
                rest = piece:sub(info.starts[from])
            end
            if rest then w = W(rest) end
            if w and w <= room then
                put(rest, w)
                break
            end
            info = info or study(piece)
            local k, cut_text, cut_w, added = best_cut(piece, info, from, room)
            if k then
                put(cut_text, cut_w, added)
                from = k + 1
            elseif not empty or start > 0 then
                line = nil
            elseif from == info.n then -- one character wider than the line: alone
                rest = rest or piece:sub(info.starts[from])
                put(rest, w or W(rest))
                break
            else
                k, cut_text, cut_w = fit_chars(piece, info, from, room)
                put(cut_text, cut_w, "")
                from = k + 1
            end
        end
    end
    return lines, false, W, rooms
end

-- Spaces widened so the line reaches width, if they stay within WIDEST_GAP normal ones or
-- the line is FULL already
local function justify(line, width, space)
    local words = line.words
    local gaps = #words - 1
    if gaps < 1 then return end
    local sum = 0
    for _i, word in ipairs(words) do sum = sum + word.w end
    local extra = width - sum
    local base = math.floor(extra / gaps)
    local more = extra - base * gaps
    if base + (more > 0 and 1 or 0) > WIDEST_GAP * space and sum + gaps * space < FULL * width then return end
    local x = 0
    for k, word in ipairs(words) do
        word.x = x
        x = x + word.w + base + (k <= more and 1 or 0)
    end
    line.width = width
end

local function column(width)
    return math.floor(pixels(width))
end

-- Every line's room: a number's for all, or a function's for each, at least a pixel
local function width_of(width)
    if type(width) == "function" then
        return function(i) return math.max(1, column(width(i))) end
    end
    width = column(width)
    return function() return width end
end

function NewsText.justified(text, width, measure, hyphen)
    if type(text) ~= "string" then return {} end
    hyphen = hyphen or NewsHyphen.none
    local lines, _cut, W, rooms = compose(text, width_of(width), measure, hyphen)
    for i = 1, #lines - 1 do justify(lines[i], rooms[i], W(" ")) end
    return lines
end

-- The last line of a cut text, ending with ELLIPSIS within width. indent: where its words start
local function ellipsize(line, width, W, indent)
    local words = line.words
    -- (none where the first word didn't fit after the indent)
    if #words == 0 then words[1] = { text = "", x = indent, w = 0 } end
    local word = words[#words]
    word.broken = nil
    local function try(text)
        local w = W(text .. ELLIPSIS)
        if word.x + w <= width then
            word.text, word.w = text .. ELLIPSIS, w
            return true
        end
    end
    while not try(word.text) do
        if #words > 1 then
            words[#words] = nil
            word = words[#words]
        else
            -- the most characters of the one word left that fit with ELLIPSIS, if any
            local starts = char_starts(word.text)
            local text, lo, hi = word.text, 0, #starts - 2
            while lo < hi do
                local mid = math.ceil((lo + hi) / 2)
                if try(text:sub(1, starts[mid + 1] - 1)) then lo = mid else hi = mid - 1 end
            end
            if not try(text:sub(1, starts[lo + 1] - 1)) then
                if indent > 0 then -- not past the column: nothing after the indent
                    words[1], line.width = nil, 0
                    return
                end
                word.text, word.w = ELLIPSIS, W(ELLIPSIS)
            end
            break
        end
    end
    line.width = word.x + word.w
end

function NewsText.left(text, width, measure, max_lines, indent)
    if type(text) ~= "string" then return {}, false end
    width = column(width)
    local limit = tonumber(max_lines)
    if limit and limit ~= limit then limit = nil end
    if limit then limit = math.max(0, math.floor(limit)) end
    indent = column(indent)
    local lines, cut, W = compose(text, function() return width end, measure, NewsHyphen.none, limit, indent)
    if cut and #lines > 0 then ellipsize(lines[#lines], width, W, #lines == 1 and indent or 0) end
    return lines, cut
end

return NewsText
