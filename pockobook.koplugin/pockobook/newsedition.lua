--[[--
PocKoBook: an edition of the News app, read and checked, and the labels made of its times.

An edition is the JSON file the home server makes (its shape is in the server's
news/edition.py, at the top). What comes from the server is not trusted for its shape: an
edition that is cut short, of a newer version or wrong in any place is refused whole, so that
the screens after this never meet a missing field, an id that leads nowhere or a file name
that could become a path. The checks are the server's own (its `validate`), but for four
things:

- a field the app doesn't know is let through and left out (a newer server may add some);
- the front page may have up to six secondaries (MAX_SECONDARY), also where the server's
  `validate` takes fewer: the app reads the editions of a server that makes more;
- an empty string is let through: the pages cope with one, and refusing a whole edition for
  an empty summary would be worse;
- text is bounded rather than refused: control characters (ASCII's and U+0080..U+009F)
  become spaces, and a string over its cap (a title 400 characters, a summary 1,200, a
  paragraph 6,000; the other short ones, names, credits, outlets, 400) is cut, whole
  characters only, with "…" as its last one. Characters are UTF-8's, not bytes.

And for two things it is stricter: a string that isn't valid UTF-8 is refused (neither json
checks it, and the server's are always valid), and `made` and `time` must fit the reader's
32-bit clock (up to 2^31 - 1, in 2038), so that os.date can always show them. Every check
takes a time in proportion to the text, never more: a file built to be slow is not.

NewsEdition.read gives the edition, made of new tables, or nil and why: too_big (over
MAX_BYTES, not decoded), bad_json (not a JSON object), bad_version (a `v` that is a whole
number other than 1), bad_shape (anything else wrong). A JSON null is nil, whichever json is
in use: KOReader's (LuaJSON) decodes it to a function, json.util.null, the trials' dkjson to
nil. NewsEdition.cut is the cut of text to a cap that read uses, safe on any bytes.

The labels show the reader's local time (os.date without "!"): `made` and `time` are seconds
since the epoch, UTC. The reader's clock may be wrong (back in 1970 after a flat battery, or
a day ahead): `when` then gives the date rather than "today" or "yesterday", never a time to
come. The edition's line (`title`) says the day (`day`) and the time it was made, not its
kind. Words go through _(), with the Italian in l10n_it.lua; the short names of days and
months are the first three letters of the whole ones, which holds for Italian and English.
NewsEdition.upper is the app's one way to put text in capitals (the labels, the themes' names
in newsfonts and newsindex), Italian's accented letters too; NewsEdition.isArticleId says
whether a string has an article's id's shape (the store's read marks). NewsEdition.parse and
NewsEdition.checks are read's own steps, for the articles saved from Safari (newssaved.lua).

Nothing here reads files or the network.
]]

local JSON = require("json")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")

local NewsEdition = {}

NewsEdition.MAX_BYTES = 4 * 1024 * 1024
NewsEdition.ID = "^%d%d%d%d%-%d%d%-%d%d%-%d%d%d%d$"
-- Small letters only, as the server's: on the reader's FAT volume a name in capitals would
-- be the same file
NewsEdition.PHOTO = "^" .. ("[0-9a-f]"):rep(12) .. "%.jpg$"

local VERSION = 1
local ARTICLE_ID = "^" .. ("[0-9a-f]"):rep(12) .. "$"
local THEME_ID = "^[a-z0-9-]+$"
local MAX_THEME_ID = 40
local MAX_ARTICLES = 600
local MAX_PARAGRAPHS = 80
local MAX_SECONDARY = 6
local MAX_INT = 2 ^ 53 -- above it a double no longer holds every integer
local MAX_TIME = 2 ^ 31 - 1 -- the most a 32-bit time_t holds, as the reader's has
local CAP = { title = 400, summary = 1200, paragraph = 6000, name = 400 }
local KINDS = { morning = true, evening = true, extra = true }
-- Before it the reader's clock is surely wrong
local CLOCK_SET = os.time{ year = 2026, month = 1, day = 1, hour = 0 }

-- Checking -----------------------------------------------------------------------------------

-- Raised on the first thing wrong; read turns it into bad_shape
local function need(ok)
    if not ok then error("bad shape", 0) end
end

-- A JSON null: nil from dkjson, a function from LuaJSON (json.util.null, and its undefined)
local function value(v)
    if type(v) ~= "function" then return v end
end

local function object(v)
    need(type(v) == "table")
    return v
end

-- A JSON array: a table whose keys are 1..n, no hole (dkjson leaves one for a null)
local function list(v, least, most)
    need(type(v) == "table")
    local n, count = #v, 0
    for _k in pairs(v) do count = count + 1 end
    need(count == n and n >= (least or 0) and n <= (most or math.huge))
    for i = 1, n do need(v[i] ~= nil) end
    return v
end

local function whole(v, least, most)
    need(type(v) == "number" and v >= (least or 0) and v <= (most or MAX_INT - 1) and v == math.floor(v))
    return v
end

local function boolean(v)
    need(type(v) == "boolean")
    return v
end

local function id(v, pattern)
    need(type(v) == "string" and v:match(pattern) ~= nil)
    return v
end

-- Whether s is valid UTF-8: no stray or missing continuation byte, no overlong form, no
-- surrogate, nothing past U+10FFFF. ASCII is skipped a run at a time.
local function isUtf8(s)
    local i = 1
    while true do
        i = s:find("[\128-\255]", i)
        if not i then return true end
        local c = s:byte(i)
        local len, low, high = 0, 0x80, 0xBF -- the bytes after the first, and the second's range
        if c >= 0xC2 and c <= 0xDF then len = 2
        elseif c == 0xE0 then len, low = 3, 0xA0
        elseif c == 0xED then len, high = 3, 0x9F
        elseif c >= 0xE1 and c <= 0xEF then len = 3
        elseif c == 0xF0 then len, low = 4, 0x90
        elseif c >= 0xF1 and c <= 0xF3 then len = 4
        elseif c == 0xF4 then len, high = 4, 0x8F
        else return false end
        for k = 1, len - 1 do
            local b = s:byte(i + k)
            if not b or b < low or b > high then return false end
            low, high = 0x80, 0xBF
        end
        i = i + len
    end
end
-- newsclient.lua checks the server's other answers with it
NewsEdition.isUtf8 = isUtf8

-- Where the k-th character of s starts (UTF-8), or nil if s has fewer
local function charAt(s, k)
    local n = 0
    for start in s:gmatch("()[^\128-\191]") do
        n = n + 1
        if n == k then return start end
    end
end

-- s without the spaces at its end; a loop, as a pattern ending in "%s+$" takes a time that
-- grows as the square of a run of spaces followed by something else
local function trimEnd(s)
    local stop = #s
    while stop > 0 and s:byte(stop) == 32 do stop = stop - 1 end
    return s:sub(1, stop)
end

--- `text` in at most `cap` characters: over it, the first cap - 1 and "…", with no space
--- before it. Safe on any bytes: a string that isn't UTF-8 still comes out within 4 * cap
--- bytes (the most cap characters take), and "…"; one that is is never cut inside a character.
function NewsEdition.cut(text, cap)
    if #text <= cap then return text end
    local over = false
    if #text > 4 * cap then
        local stop = 4 * cap + 1 -- back to where a character starts
        while stop > 1 and text:byte(stop) >= 0x80 and text:byte(stop) <= 0xBF do stop = stop - 1 end
        text, over = text:sub(1, stop - 1), true
    end
    if over or charAt(text, cap + 1) then
        local stop = charAt(text, cap)
        return trimEnd(stop and text:sub(1, stop - 1) or text) .. "…"
    end
    return text
end

-- Text from the file: valid UTF-8, on one line (control characters as spaces), within `cap`
local function plain(v, cap)
    need(type(v) == "string" and isUtf8(v))
    v = v:gsub("%c", " "):gsub("\194[\128-\159]", " ")
    return NewsEdition.cut(v, cap)
end

-- A picture's file and size
local function picture(p)
    object(p)
    return { file = id(p.file, NewsEdition.PHOTO), w = whole(p.w, 1), h = whole(p.h, 1) }
end

local function photo(p)
    local out = picture(p)
    local caption = value(p.caption)
    out.caption = caption ~= nil and plain(caption, CAP.summary) or nil
    out.credit = plain(p.credit, CAP.name)
    return out
end

--- The checks newssaved.lua makes too: each raises on what doesn't fit, inside parse.
NewsEdition.checks = { need = need, value = value, object = object, list = list, whole = whole, id = id,
    plain = plain, picture = picture, ARTICLE_ID = ARTICLE_ID, MAX_TIME = MAX_TIME, CAP = CAP }

local function article(a, theme_name)
    object(a)
    local out = {
        id = id(a.id, ARTICLE_ID),
        theme = a.theme,
        title = plain(a.title, CAP.title),
        summary = plain(a.summary, CAP.summary),
        paragraphs = {},
        time = whole(a.time, 0, MAX_TIME),
        new = boolean(a.new),
        written = boolean(a.written),
        sources = {},
    }
    need(type(a.theme) == "string" and theme_name[a.theme] ~= nil)
    for i, paragraph in ipairs(list(a.paragraphs, 1, MAX_PARAGRAPHS)) do
        out.paragraphs[i] = plain(paragraph, CAP.paragraph)
    end
    local p = value(a.photo)
    if p ~= nil then out.photo = photo(p) end
    for i, source in ipairs(list(a.sources, 1)) do
        object(source)
        out.sources[i] = { outlet = plain(source.outlet, CAP.name), title = plain(source.title, CAP.name) }
    end
    return out
end

-- Ids of articles, each one known
local function ids(v, by_id, most)
    local out = {}
    for i, article_id in ipairs(list(v, 0, most)) do
        need(type(article_id) == "string" and by_id[article_id] ~= nil)
        out[i] = article_id
    end
    return out
end

local function edition(obj)
    local out = {
        id = id(obj.id, NewsEdition.ID),
        made = whole(obj.made, 0, MAX_TIME),
        kind = obj.kind,
        themes = {},
        pages = {},
        by_id = {},
        theme_name = {},
    }
    need(type(obj.kind) == "string" and KINDS[obj.kind] == true)

    for i, theme in ipairs(list(obj.themes)) do
        object(theme)
        need(type(theme.id) ~= "string" or #theme.id <= MAX_THEME_ID)
        local theme_id = id(theme.id, THEME_ID)
        need(out.theme_name[theme_id] == nil)
        out.themes[i] = { id = theme_id, name = plain(theme.name, CAP.name) }
        out.theme_name[theme_id] = out.themes[i].name
    end

    local articles = list(obj.articles, 0, MAX_ARTICLES)
    for _i, a in ipairs(articles) do
        local checked = article(a, out.theme_name)
        need(out.by_id[checked.id] == nil)
        out.by_id[checked.id] = checked
    end
    out.count = #articles

    -- One page a theme, in the themes' order; every article on its theme's page, once
    local placed = 0
    local on_page = {}
    need(#list(obj.pages) == #out.themes)
    for i, page in ipairs(obj.pages) do
        object(page)
        need(page.theme == out.themes[i].id)
        local page_ids = ids(page.articles, out.by_id)
        need(#page_ids > 0)
        for _j, article_id in ipairs(page_ids) do
            need(not on_page[article_id] and out.by_id[article_id].theme == page.theme)
            on_page[article_id] = true
            placed = placed + 1
        end
        out.pages[i] = { theme = page.theme, articles = page_ids }
    end
    need(placed == out.count)

    -- The front page: each article at most once; no secondary without a lead
    local front = object(obj.front)
    local lead = value(front.lead)
    if lead ~= nil then need(type(lead) == "string" and out.by_id[lead] ~= nil) end
    out.front = { lead = lead, secondary = ids(front.secondary, out.by_id, MAX_SECONDARY),
                  briefs = ids(front.briefs, out.by_id) }
    need(lead ~= nil or #out.front.secondary == 0)
    local used = { [lead or false] = true }
    for _i, name in ipairs{ "secondary", "briefs" } do
        for _j, article_id in ipairs(out.front[name]) do
            need(not used[article_id])
            used[article_id] = true
        end
    end
    return out
end

--- What shape(obj) makes of the JSON object in `text`, at most `max_bytes` of it, its version
--- under the name `version`; or nil and why: too_big, bad_json, bad_version, bad_shape
--- (whatever shape raises).
function NewsEdition.parse(text, max_bytes, version, shape)
    if type(text) ~= "string" then return nil, "bad_json" end
    if #text > max_bytes then return nil, "too_big" end
    local ok, obj = pcall(JSON.decode, text)
    if not ok or type(obj) ~= "table" then return nil, "bad_json" end
    local v = value(obj[version])
    -- a version is a whole number; NaN or Infinity (LuaJSON reads both) is not one
    if type(v) ~= "number" or v ~= math.floor(v) or v < 0 or v >= MAX_INT then return nil, "bad_shape" end
    if v ~= VERSION then return nil, "bad_version" end
    local checked, result = pcall(shape, obj)
    -- Anything raised while checking is a shape the checks didn't foresee: refused too, so
    -- that the screen never stops on an edition
    if not checked then return nil, "bad_shape" end
    return result
end

--- The edition in `text` (the file's bytes), or nil and why, as parse gives it.
function NewsEdition.read(text)
    return NewsEdition.parse(text, NewsEdition.MAX_BYTES, "v", edition)
end

--- Whether `name` is an edition's id ("2026-12-15-0630"), as its folder is named.
function NewsEdition.isId(name)
    return type(name) == "string" and name:match(NewsEdition.ID) ~= nil
end

--- Whether `id` has the shape of an article's id ("6ede8938e054").
function NewsEdition.isArticleId(id)
    return type(id) == "string" and id:match(ARTICLE_ID) ~= nil
end

-- Labels -------------------------------------------------------------------------------------

local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August",
    "September", "October", "November", "December" }

--- s in capitals, Italian's too: string.upper leaves à, è, é, ì, ò, ù as they are (the
--- Latin-1 letters' small forms are their capitals' plus 32, in UTF-8's second byte; not ÷).
function NewsEdition.upper(s)
    return (s:upper():gsub("\195([\160-\190])", function(c)
        if c ~= "\183" then return "\195" .. string.char(c:byte() - 32) end
    end))
end
local upper = NewsEdition.upper

-- The first three characters, small: "lun", "dic"
local function short(name)
    local stop = charAt(name, 4)
    return (stop and name:sub(1, stop - 1) or name):lower()
end

-- os.date that never raises: nil when it can't (on the reader a time_t is 32 bits)
local function date(format, time)
    local ok, result = pcall(os.date, format, time)
    if ok and type(result) == (format == "*t" and "table" or "string") then return result end
end

local function clock(time) return date("%H:%M", time) end

--- "MARTEDÌ 15 DICEMBRE 2026": the day of `time`, in the reader's time, as the edition's line
--- (title) begins; nil if os.date can't give it.
function NewsEdition.day(time)
    local d = date("*t", time)
    if d then return upper(string.format("%s %d %s %d", _(DAYS[d.wday]), d.day, _(MONTHS[d.month]), d.year)) end
end

--- "MERCOLEDÌ 16 DICEMBRE 2026 · AGGIORNATO ALLE 17:30": the day and time it was made, in
--- the reader's time; without the day or the time where os.date can't give them.
function NewsEdition.title(ed)
    local parts = {}
    parts[1] = NewsEdition.day(ed.made)
    local at = clock(ed.made)
    if at then parts[#parts + 1] = upper(T(_("updated at %1"), at)) end
    return table.concat(parts, " · ")
end

--- "06:30": the time it was made ("" if os.date can't say).
function NewsEdition.short(ed)
    return clock(ed.made) or ""
end

local function sameDay(a, b)
    return a.year == b.year and a.month == b.month and a.day == b.day
end

--- When `time` was, seen at `now`: "oggi, 10:07", "ieri, 18:40", "lun 14 dic, 09:12". The
--- date whenever `time` is after `now` or the clock is before 2026; the time alone if
--- os.date can't give the date.
function NewsEdition.when(time, now)
    local d, n = date("*t", time), date("*t", now)
    local at = clock(time) or ""
    if not d then return at end
    if n and time <= now and now >= CLOCK_SET then
        if sameDay(d, n) then return T(_("today, %1"), at) end
        -- noon, so that a change of the clock for summer time can't skip a day
        local ok, noon = pcall(os.time, { year = n.year, month = n.month, day = n.day - 1, hour = 12 })
        local yesterday = ok and noon and date("*t", noon)
        if yesterday and sameDay(d, yesterday) then return T(_("yesterday, %1"), at) end
    end
    return string.format("%s %d %s, %s", short(_(DAYS[d.wday])), d.day, short(_(MONTHS[d.month])), at)
end

return NewsEdition
