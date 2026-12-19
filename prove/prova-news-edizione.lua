-- PocKoBook: reading an edition of the News app (pockobook/newsedition.lua) off the reader:
-- the server's own example edition (server/tests/news_fixtures/edizione-esempio.json, the
-- file its tests check), and from it editions that are broken, of a newer version, at the
-- edges of what the server sends or with fields the app doesn't know. Then the labels made
-- from an edition's times, in the plugin's Italian.
--
-- The labels show the reader's local time, so they depend on the time zone of the machine
-- this runs on. To check them literally whatever that zone is, the instants are built from
-- wall-clock times with os.time{...}, which reads a table as local time: os.date gives the
-- same wall clock back in any zone. Only the example's own `made` (05:30 UTC) is checked
-- against the labels os.date makes of it here, its words and figures written out.
-- From the repository's root:   luajit prove/prova-news-edizione.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
Fake.install()
local json = package.loaded["json"]

local NewsEdition = require("pockobook/newsedition")

local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
local example = file:read("*a")
file:close()

-- The example as a Lua table, new each time, to break in one place
local function sample() return json.decode(example) end
local function array(t) return setmetatable(t, { __jsontype = "array" }) end
local function read(obj) return NewsEdition.read(json.encode(obj)) end
local function why(obj) return select(2, read(obj)) end

-- The example as it is ------------------------------------------------------------------
local edition, err = NewsEdition.read(example)
check(edition and err == nil, "the example is read: " .. tostring(err))
check(edition.id == "2026-12-15-0630" and edition.made == 1797312600 and edition.kind == "morning", "id, made, kind")
check(edition.count == 9, "count is the number of articles")
check(#edition.themes == 4 and edition.themes[1].id == "politica" and edition.themes[1].name == "Politica"
    and edition.themes[4].id == "scienza", "themes in order")
check(edition.theme_name.estero == "Estero" and edition.theme_name.economia == "Economia", "theme_name")
local listed = 0
for _id in pairs(edition.by_id) do listed = listed + 1 end
check(listed == edition.count, "by_id has every article")
local front = edition.front
check(front.lead == "1a22ffeee0ad" and #front.secondary == 6 and #front.briefs == 2, "the front page")
local placed = {}
for _i, id in ipairs({ front.lead, unpack(front.secondary) }) do check(edition.by_id[id], "front id " .. id) end
for _i, id in ipairs(front.briefs) do check(edition.by_id[id], "brief " .. id) end
check(#edition.pages == 4, "one page a theme")
for i, page in ipairs(edition.pages) do
    check(page.theme == edition.themes[i].id, "pages in the themes' order")
    for _j, id in ipairs(page.articles) do
        local article = edition.by_id[id]
        check(article and article.theme == page.theme, "page id " .. id)
        placed[id] = true
    end
end
for id in pairs(edition.by_id) do check(placed[id], "every article on a page: " .. id) end
local lead = edition.by_id["1a22ffeee0ad"]
check(lead.id == "1a22ffeee0ad" and lead.title:match("^Il vertice sul clima") and #lead.paragraphs == 2
    and lead.time == 1797305000 and lead.new == true and lead.written == true, "an article's fields")
check(lead.photo and lead.photo.file == "1a22ffeee0ad.jpg" and lead.photo.w == 1200 and lead.photo.h == 675
    and lead.photo.caption == nil and lead.photo.credit == "Reuters", "its photo, a null caption as nil")
check(#lead.sources == 2 and lead.sources[1].outlet == "Reuters" and lead.sources[2].title:match("^Clima"), "its sources")
check(edition.by_id["816520ca3fdc"].photo == nil, "no photo: nil")
check(edition.by_id["75a5b069646b"].written == false, "written false")
print("example: ok")

-- Broken, newer or too big ------------------------------------------------------------------
check(select(2, NewsEdition.read(example:sub(1, #example - 40))) == "bad_json", "cut short: bad_json")
check(select(2, NewsEdition.read("")) == "bad_json", "empty: bad_json")
check(select(2, NewsEdition.read(nil)) == "bad_json", "nothing: bad_json")
check(select(2, NewsEdition.read("[1, 2")) == "bad_json", "not closed: bad_json")
check(select(2, NewsEdition.read(("x"):rep(NewsEdition.MAX_BYTES + 1))) == "too_big", "over MAX_BYTES: too_big")
check(NewsEdition.MAX_BYTES == 4 * 1024 * 1024, "MAX_BYTES")
local e = sample()
e.v = 2
check(why(e) == "bad_version", "v 2: bad_version")
e.v = nil
check(why(e) == "bad_shape", "no v: bad_shape")
print("broken: ok")

-- Wrong shape -------------------------------------------------------------------------------
local function broken(what, change)
    local obj = sample()
    change(obj)
    local result, reason = read(obj)
    check(result == nil and reason == "bad_shape", what .. ": " .. tostring(reason))
end
broken("an article without paragraphs", function(o) o.articles[2].paragraphs = nil end)
broken("no paragraph", function(o) o.articles[2].paragraphs = array{} end)
broken("a photo's file out of its folder", function(o) o.articles[1].photo.file = "../x.jpg" end)
broken("a photo's file of another kind", function(o) o.articles[1].photo.file = "6ede8938e054.png" end)
broken("a photo's file in capitals", function(o) o.articles[1].photo.file = "6EDE8938E054.jpg" end)
broken("a photo's file .JPG", function(o) o.articles[1].photo.file = "6ede8938e054.JPG" end)
broken("made past a 32-bit clock", function(o) o.made = 2 ^ 31 end)
broken("a time past a 32-bit clock", function(o) o.articles[1].time = 2 ^ 31 end)
broken("a photo without its width", function(o) o.articles[1].photo.w = nil end)
broken("a photo of no height", function(o) o.articles[1].photo.h = 0 end)
broken("a photo that's a string", function(o) o.articles[1].photo = "6ede8938e054.jpg" end)
broken("a lead that isn't an article", function(o) o.front.lead = "000000000000" end)
broken("a brief that isn't an article", function(o) o.front.briefs[1] = "000000000000" end)
broken("an article twice on the front page", function(o) o.front.briefs[1] = o.front.lead end)
-- The example grown to n articles, copies of its second on its first theme's page
local function grow(o, n)
    for i = #o.articles + 1, n do
        local copy = json.decode(json.encode(o.articles[2]))
        copy.id = string.format("%012x", i)
        o.articles[i] = copy
        o.pages[1].articles[#o.pages[1].articles + 1] = copy.id
    end
    return o
end
-- The front page made of the grown example's articles: a lead, then secondaries, then briefs
local function front(o, secondaries, briefs)
    local next_one = 1
    local function take()
        next_one = next_one + 1
        return o.articles[next_one].id
    end
    o.front = { lead = o.articles[1].id, secondary = array{}, briefs = array{} }
    for i = 1, secondaries do o.front.secondary[i] = take() end
    for i = 1, briefs do o.front.briefs[i] = take() end
    return o
end
broken("seven secondary", function(o) front(grow(o, 20), 7, 12) end)
broken("secondary with no lead", function(o) o.front.lead = json.null end)
broken("a theme not among the themes", function(o) o.articles[3].theme = "sport" end)
broken("a number among the paragraphs", function(o) o.articles[1].paragraphs[2] = 42 end)
broken("a title that isn't text", function(o) o.articles[1].title = { "x" } end)
broken("time not a whole number", function(o) o.articles[1].time = 1.5 end)
broken("new not true or false", function(o) o.articles[1].new = "yes" end)
broken("a source without its outlet", function(o) o.articles[1].sources[1].outlet = nil end)
broken("an article's id in capitals", function(o)
    o.articles[1].id = "6EDE8938E054"
    o.pages[1].articles[1] = "6EDE8938E054"
    o.front.secondary[1] = "6EDE8938E054"
end)
broken("an article id twice", function(o) o.articles[2].id = o.articles[1].id end)
broken("an article on no page", function(o) table.remove(o.pages[1].articles, 2) end)
broken("an article on its theme's page twice", function(o) o.pages[1].articles[2] = o.pages[1].articles[1] end)
broken("an article on another theme's page", function(o)
    o.pages[1].articles[3] = table.remove(o.pages[2].articles, 2)
end)
broken("a page for no theme", function(o) o.pages[5] = { theme = "sport", articles = array{ "816520ca3fdc" } } end)
broken("pages out of the themes' order", function(o) o.pages[1], o.pages[2] = o.pages[2], o.pages[1] end)
broken("a theme twice", function(o) o.themes[2].id = "politica" end)
broken("an edition id that isn't one", function(o) o.id = "2026-12-15-06:30" end)
broken("an unknown kind", function(o) o.kind = "noon" end)
broken("made before 1970", function(o) o.made = -1 end)
broken("a list with a hole", function(o) o.front.briefs = { [1] = "816520ca3fdc", [3] = "e9638f487213" } end)
broken("601 articles", function(o)
    local first = o.articles[1]
    for i = 1, 601 - #o.articles do
        local copy = json.decode(json.encode(first))
        copy.id = string.format("%012x", i)
        copy.theme = "politica"
        o.articles[#o.articles + 1] = copy
        o.pages[1].articles[#o.pages[1].articles + 1] = copy.id
    end
    check(#o.articles == 601, "601 built")
end)
broken("81 paragraphs", function(o)
    for i = #o.articles[2].paragraphs + 1, 81 do o.articles[2].paragraphs[i] = "p" end
end)
broken("an edition that's a list", function(o)
    for k in pairs(o) do o[k] = nil end
    o[1] = 1
end)
print("shape: ok")

-- Good, at the edges --------------------------------------------------------------------
-- No lead (none could lead) and no briefs
e = sample()
e.front.lead = json.null
e.front.secondary = array{}
e.front.briefs = array{}
edition, err = read(e)
check(edition and edition.front.lead == nil and #edition.front.secondary == 0 and #edition.front.briefs == 0,
    "null lead and no briefs: good, " .. tostring(err))
-- 600 articles of 80 paragraphs: the most there may be
e = grow(sample(), 600)
for i = #e.articles[2].paragraphs + 1, 80 do e.articles[2].paragraphs[i] = "p" end
edition, err = read(e)
check(edition and edition.count == 600 and #edition.by_id["816520ca3fdc"].paragraphs == 80, "600 articles, 80 paragraphs: " .. tostring(err))
-- The front page at its fullest: six secondaries and twelve briefs
e = front(grow(sample(), 19), 6, 12)
edition, err = read(e)
check(edition and #edition.front.secondary == 6 and #edition.front.briefs == 12, "6 secondaries, 12 briefs: " .. tostring(err))
check(edition.front.secondary[6] == e.articles[7].id and edition.front.briefs[12] == e.articles[19].id,
    "the front page's ids in their order")
-- Fields the app doesn't know, at every level: the server may add some
e = sample()
e.extra = { nested = true }
e.themes[1].colour = "red"
e.articles[1].mood = 3
e.articles[1].photo.alt = "x"
e.articles[1].sources[1].url = "https://news.example/a"
e.front.highlight = "x"
e.pages[1].layout = "grid"
edition, err = read(e)
check(edition and edition.count == 9, "unknown fields: good, " .. tostring(err))
check(edition.extra == nil and edition.by_id["6ede8938e054"].mood == nil and edition.by_id["6ede8938e054"].photo.alt == nil,
    "unknown fields left out")
-- A caption, an empty source title, a theme whose name is empty
e = sample()
e.articles[1].photo.caption = "La Camera"
e.articles[1].sources[1].title = ""
e.themes[2].name = ""
edition = assert(read(e))
check(edition.by_id["6ede8938e054"].photo.caption == "La Camera" and edition.by_id["6ede8938e054"].sources[1].title == "", "caption and empty source title")
check(edition.theme_name.estero == "" and edition.themes[2].name == "", "a theme whose name is empty")
-- Times at the edge of the reader's clock (a 32-bit time_t)
e = sample()
e.made, e.articles[1].time = 2 ^ 31 - 1, 0
edition = assert(read(e))
check(edition.made == 2 ^ 31 - 1 and edition.by_id["6ede8938e054"].time == 0, "times 0 and 2^31 - 1: good")
print("good: ok")

-- Text cut to its cap ---------------------------------------------------------------------------
local function chars(s)
    local n = 0
    for _c in s:gmatch("[^\128-\191][\128-\191]*") do n = n + 1 end
    return n
end
local function whole(s) -- every character whole: no lead byte without its continuation
    return not s:find("[\192-\255]$") and not s:find("[\224-\255][\128-\191]$")
end
e = sample()
e.articles[1].title = ("è"):rep(500)
e.articles[1].summary = ("a"):rep(1200)
e.articles[1].paragraphs[1] = ("parola "):rep(1000) .. "fine"
e.articles[1].paragraphs[2] = ("€"):rep(6001)
e.articles[1].sources[1].outlet = ("ò"):rep(401)
e.themes[1].name = ("T"):rep(400)
e.articles[1].photo.caption = "riga\none\ttwo"
edition, err = read(e)
check(edition, "long strings: good, " .. tostring(err))
local a = edition.by_id["6ede8938e054"]
check(chars(a.title) == 400 and a.title:sub(-3) == "…" and a.title:sub(1, -4) == ("è"):rep(399), "title cut to 400 characters")
check(a.summary == ("a"):rep(1200), "a summary of 1,200 characters stays whole")
check(chars(a.paragraphs[1]) <= 6000 and a.paragraphs[1]:sub(-3) == "…" and not a.paragraphs[1]:find(" …$"),
    "a paragraph cut, no space before the ellipsis")
check(chars(a.paragraphs[2]) == 6000 and whole(a.paragraphs[2]:sub(1, -4)) and a.paragraphs[2]:sub(-6, -4) == "€",
    "a paragraph of 3-byte characters cut whole")
check(chars(a.sources[1].outlet) == 400 and a.sources[1].outlet:sub(-3) == "…", "an outlet cut")
check(edition.theme_name.politica == ("T"):rep(400), "a theme's name of 400 stays whole")
check(a.photo.caption == "riga one two", "control characters as spaces")
e = sample()
e.articles[1].summary = ("a"):rep(1201)
a = assert(read(e)).by_id["6ede8938e054"]
check(chars(a.summary) == 1200 and a.summary:sub(-3) == "…", "summary cut to 1,200")
print("caps: ok")

-- Bytes that aren't UTF-8, and text built to be slow ---------------------------------------------
local function invalid(what, bytes)
    local obj = sample()
    obj.articles[1].title = bytes
    local result, reason = read(obj)
    check(result == nil and reason == "bad_shape", what .. ": " .. tostring(reason))
end
invalid("a lone continuation byte", "a\128b")
invalid("a million continuation bytes", ("\128"):rep(1000000))
invalid("a lead byte and a million continuation bytes", "\226" .. ("\128"):rep(1000000))
invalid("\\255", "\255\128")
invalid("an overlong slash", "\192\175")
invalid("an overlong 3-byte", "\224\128\175")
invalid("a surrogate", "\237\160\128")
invalid("past U+10FFFF", "\244\144\128\128")
invalid("cut short at the end", "abc\226\130")
invalid("cut short before ASCII", "\226\130abc")
for _i, where in ipairs{ "summary", "theme name", "outlet", "credit", "caption", "paragraph" } do
    local obj = sample()
    local bad = "x\255"
    if where == "summary" then obj.articles[1].summary = bad
    elseif where == "theme name" then obj.themes[1].name = bad
    elseif where == "outlet" then obj.articles[1].sources[1].outlet = bad
    elseif where == "credit" then obj.articles[1].photo.credit = bad
    elseif where == "caption" then obj.articles[1].photo.caption = bad
    else obj.articles[1].paragraphs[1] = bad end
    check(why(obj) == "bad_shape", "invalid UTF-8 in a " .. where)
end
e = sample()
e.articles[1].title = "Emoji 😀, ñ, € e 𝄞"
check(assert(read(e)).by_id["6ede8938e054"].title == "Emoji 😀, ñ, € e 𝄞", "valid 2-, 3- and 4-byte characters")
-- C1 controls (U+0080..U+009F) as spaces, as the ASCII ones
e = sample()
e.articles[1].title = "a\194\133b\194\159c\194\160d"
check(assert(read(e)).by_id["6ede8938e054"].title == "a b c\194\160d", "C1 controls as spaces, a no-break space kept")
-- The cut on its own: any bytes in, at most cap characters and 4 * cap bytes (and "…") out
local cut = NewsEdition.cut
check(cut("abc", 3) == "abc" and cut("abcd", 3) == "ab…" and cut("ab   cd", 4) == "ab…", "cut")
local out = cut(("\128"):rep(1000000), 400)
check(#out <= 4 * 400 + 3 and out:sub(-3) == "…", "a million continuation bytes cut to " .. #out .. " bytes")
out = cut("\226" .. ("\128"):rep(1000000), 400)
check(#out <= 4 * 400 + 3 and out:sub(-3) == "…", "one lead byte and a million continuation bytes cut to " .. #out .. " bytes")
out = cut(("è"):rep(2000), 400)
check(out == ("è"):rep(399) .. "…", "valid text cut as before")
-- White space then a word, over the cap: trimming it must not take a time that grows as its
-- square (33 s for this edition with a pattern ending in "%s+$"). Runs of NUL and new lines
-- become spaces first, so they count too.
local function slow(runs)
    local obj = sample()
    for i = 1, 7 do -- (as many as fit in MAX_BYTES at 80 paragraphs of 6,000 each)
        local article = obj.articles[i]
        local run, count = runs(i)
        article.paragraphs = array{}
        for j = 1, count do article.paragraphs[j] = run .. "xyy" end
    end
    local text = json.encode(obj)
    check(#text < NewsEdition.MAX_BYTES, "the slow edition fits")
    local started = os.clock()
    local result, reason = NewsEdition.read(text)
    return result, reason, os.clock() - started
end
local took
edition, err, took = slow(function() return (" "):rep(5998), 80 end)
local kept = (" "):rep(5998) .. "x…"
check(edition and edition.by_id["6ede8938e054"].paragraphs[80] == kept, "runs of spaces cut: " .. tostring(err))
check(took < 0.5, string.format("560 paragraphs of spaces read in %.2f s", took))
edition, err, took = slow(function(i)
    if i == 1 then return ("\n"):rep(5998), 40 elseif i == 2 then return ("\0"):rep(5998), 10 end
    return (" "):rep(5998), 1
end)
check(edition and edition.by_id["6ede8938e054"].paragraphs[40] == kept and edition.by_id["816520ca3fdc"].paragraphs[10] == kept,
    "runs of new lines and NUL cut: " .. tostring(err))
check(took < 0.5, string.format("runs of new lines and NUL read in %.2f s", took))
-- Deep nesting: refused or read, never stuck; deep inside a field the app doesn't know, read
local deep = {}
for _i = 1, 1000 do deep = { deep } end
e = sample()
e.extra = deep
check(read(e), "deep nesting in an unknown field")
local started = os.clock()
local nested, reason = NewsEdition.read(("["):rep(200000) .. ("]"):rep(200000))
check(nested == nil and (reason == "bad_json" or reason == "bad_shape") and os.clock() - started < 1,
    "200,000 nested lists: " .. tostring(reason))
print("bytes: ok")

-- With KOReader's own json, a null is a function (json.util.null), not nil -------------------
local NULL = function() end
package.loaded["json"] = { decode = function(text) return json.decode(text, 1, NULL) end }
package.loaded["pockobook/newsedition"] = nil
local WithLuaJSON = require("pockobook/newsedition")
edition = assert(WithLuaJSON.read(example))
check(edition.by_id["1a22ffeee0ad"].photo.caption == nil, "LuaJSON: a null caption is nil")
e = sample()
e.front.lead = json.null
e.front.secondary = array{}
edition = assert(WithLuaJSON.read(json.encode(e)))
check(edition.front.lead == nil, "LuaJSON: a null lead is nil")
e = sample()
e.articles[1].title = json.null
check(select(2, WithLuaJSON.read(json.encode(e))) == "bad_shape", "LuaJSON: a null title is bad_shape")
package.loaded["json"] = { decode = function() error("unexpected end") end }
package.loaded["pockobook/newsedition"] = nil
check(select(2, require("pockobook/newsedition").read("{")) == "bad_json", "a decoder that raises: bad_json")
-- LuaJSON reads NaN and Infinity, which dkjson doesn't: a decoder that gives the table as built
local given
package.loaded["json"] = { decode = function() return given end }
package.loaded["pockobook/newsedition"] = nil
local Given = require("pockobook/newsedition")
local function refused(what, change)
    given = sample()
    change(given)
    local result, reason = Given.read("{}")
    check(result == nil and reason == "bad_shape", what .. ": " .. tostring(reason))
end
given = sample()
check(Given.read("{}"), "the given table as it is")
refused("made NaN", function(o) o.made = 0 / 0 end)
refused("made Infinity", function(o) o.made = 1 / 0 end)
refused("a time of -Infinity", function(o) o.articles[1].time = -1 / 0 end)
refused("a time of 2^53", function(o) o.articles[1].time = 2 ^ 53 end)
refused("a photo width NaN", function(o) o.articles[1].photo.w = 0 / 0 end)
refused("a photo height Infinity", function(o) o.articles[1].photo.h = 1 / 0 end)
refused("a photo width 2^53", function(o) o.articles[1].photo.w = 2 ^ 53 end)
refused("v NaN", function(o) o.v = 0 / 0 end)
refused("an article id that's a number", function(o) o.articles[1].id = 6 end)
refused("an edition id that's a number", function(o) o.id = 202612150630 end)
refused("a lead that's a number", function(o) o.front.lead = 1 end)
refused("a lead that's a table", function(o) o.front.lead = { "1a22ffeee0ad" } end)
refused("a page's id that's a table", function(o) o.pages[1].articles[1] = {} end)
refused("a theme id that's a number", function(o) o.themes[1].id = 1 end)
refused("a theme id of 41 letters", function(o) o.themes[1].id = ("a"):rep(41) end)
refused("a photo file that's a number", function(o) o.articles[1].photo.file = 1 end)
refused("a page theme that's a number", function(o) o.pages[1].theme = 1 end)
package.loaded["json"] = json
package.loaded["pockobook/newsedition"] = NewsEdition
print("luajson: ok")

-- Names -------------------------------------------------------------------------------------
check(NewsEdition.ID == "^%d%d%d%d%-%d%d%-%d%d%-%d%d%d%d$", "ID")
check(NewsEdition.PHOTO == "^" .. ("[0-9a-f]"):rep(12) .. "%.jpg$", "PHOTO: the server's, small letters only")
check(("6ede8938e054.jpg"):match(NewsEdition.PHOTO) and not ("6EDE8938E054.jpg"):match(NewsEdition.PHOTO)
    and not ("6ede8938e054.jpg.x"):match(NewsEdition.PHOTO), "PHOTO matches")
check(NewsEdition.isId("2026-12-15-0630") and not NewsEdition.isId("2026-12-15-0630.parziale")
    and not NewsEdition.isId("2026-12-15") and not NewsEdition.isId(nil) and not NewsEdition.isId(20261215),
    "isId")
print("names: ok")

-- Labels --------------------------------------------------------------------------------------
local function at(y, mo, d, h, mi) return os.time{ year = y, month = mo, day = d, hour = h, min = mi, sec = 0 } end
e = sample()
e.made = at(2026, 12, 16, 17, 30)
edition = assert(read(e))
check(NewsEdition.title(edition) == "MERCOLEDÌ 16 DICEMBRE 2026 · AGGIORNATO ALLE 17:30", NewsEdition.title(edition))
check(NewsEdition.short(edition) == "17:30", "short")
e.made = at(2026, 12, 15, 6, 30)
check(NewsEdition.title(assert(read(e))) == "MARTEDÌ 15 DICEMBRE 2026 · AGGIORNATO ALLE 06:30", "morning")
-- The kind isn't said: the same words whatever it is
e.kind, e.made = "evening", at(2026, 12, 14, 18, 40)
check(NewsEdition.title(assert(read(e))) == "LUNEDÌ 14 DICEMBRE 2026 · AGGIORNATO ALLE 18:40", "evening")
e.kind, e.made = "extra", at(2027, 1, 3, 9, 5)
check(NewsEdition.title(assert(read(e))) == "DOMENICA 3 GENNAIO 2027 · AGGIORNATO ALLE 09:05", "extra")
e.kind, e.made = "morning", at(2027, 5, 7, 7, 0)
check(NewsEdition.title(assert(read(e))) == "VENERDÌ 7 MAGGIO 2027 · AGGIORNATO ALLE 07:00", "May")
-- The day alone, as the edition's line begins; no name for a kind (the line never says it)
check(NewsEdition.day(at(2026, 12, 16, 17, 30)) == "MERCOLEDÌ 16 DICEMBRE 2026", "day")
check(NewsEdition.kindName == nil, "no kind's name")
-- The example's own made, in whatever zone this runs
local DAYS = { "DOMENICA", "LUNEDÌ", "MARTEDÌ", "MERCOLEDÌ", "GIOVEDÌ", "VENERDÌ", "SABATO" }
local MONTHS = { "GENNAIO", "FEBBRAIO", "MARZO", "APRILE", "MAGGIO", "GIUGNO", "LUGLIO", "AGOSTO",
    "SETTEMBRE", "OTTOBRE", "NOVEMBRE", "DICEMBRE" }
local t = os.date("*t", 1797312600)
edition = assert(NewsEdition.read(example))
check(NewsEdition.title(edition) == string.format("%s %d %s %d · AGGIORNATO ALLE %s", DAYS[t.wday], t.day,
    MONTHS[t.month], t.year, os.date("%H:%M", 1797312600)), "the example's title here: " .. NewsEdition.title(edition))
check(NewsEdition.short(edition) == os.date("%H:%M", 1797312600), "the example's short here")

local now = at(2026, 12, 15, 12, 0)
check(NewsEdition.when(at(2026, 12, 15, 10, 7), now) == "oggi, 10:07", "today")
check(NewsEdition.when(at(2026, 12, 15, 0, 0), now) == "oggi, 00:00", "today at midnight")
check(NewsEdition.when(at(2026, 12, 14, 18, 40), now) == "ieri, 18:40", "yesterday")
check(NewsEdition.when(at(2026, 12, 14, 9, 12), at(2026, 12, 16, 8, 0)) == "lun 14 dic, 09:12",
    NewsEdition.when(at(2026, 12, 14, 9, 12), at(2026, 12, 16, 8, 0)))
check(NewsEdition.when(at(2026, 12, 31, 22, 0), at(2027, 1, 1, 8, 0)) == "ieri, 22:00", "yesterday across the year")
check(NewsEdition.when(at(2027, 3, 1, 7, 30), at(2027, 3, 2, 7, 0)) == "ieri, 07:30", "yesterday across a month")
check(NewsEdition.when(at(2026, 9, 2, 6, 30), now) == "mer 2 set, 06:30", "a day further back")
check(NewsEdition.when(at(2026, 12, 15, 12, 1), now) == "mar 15 dic, 12:01", "after now: with its date")
check(NewsEdition.when(at(2026, 12, 16, 6, 30), now) == "mer 16 dic, 06:30", "tomorrow: with its date")
check(NewsEdition.when(at(2026, 12, 15, 6, 30), 0) == "mar 15 dic, 06:30", "the clock at 1970: with its date")
check(NewsEdition.when(at(2026, 12, 15, 6, 30), at(1970, 1, 2, 6, 30)) == "mar 15 dic, 06:30", "the clock in 1970")
check(NewsEdition.when(at(2025, 12, 31, 6, 30), at(2025, 12, 31, 8, 0)) == "mer 31 dic, 06:30", "the clock before 2026")
-- Whatever os.date gives back (nil for a time a 32-bit time_t can't hold, or an error), a
-- label and no error
local real_date = os.date
for _i, fake in ipairs{ function() return nil end, function() error("time out of range") end,
                       function(format) return format == "*t" and nil or "06:30" end,
                       function(format) return format == "*t" and real_date("*t", 0) or nil end } do
    os.date = fake
    edition = assert(NewsEdition.read(example))
    local ok, title, label, when = pcall(function()
        return NewsEdition.title(edition), NewsEdition.short(edition), NewsEdition.when(1797312600, 1797400000)
    end)
    os.date = real_date
    check(ok and type(title) == "string" and type(label) == "string" and type(when) == "string",
        "labels with an os.date that fails: " .. tostring(title))
end
os.date = function() return nil end
local title = NewsEdition.title(assert(NewsEdition.read(example)))
local day = NewsEdition.day(1797312600)
os.date = real_date
check(title == "" and day == nil, "no date: no words, " .. title)
os.date = function(format) return format ~= "*t" and "06:30" or nil end
title = NewsEdition.title(assert(NewsEdition.read(example)))
os.date = real_date
check(title == "AGGIORNATO ALLE 06:30", "no day: the hour alone, " .. title)
print("labels: ok")
