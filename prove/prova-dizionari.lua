-- PocKoBook: the Dictionaries screen (pockobook/dictscreen.lua) and what it lists
-- (pockobook/dictlists.lua): KOReader's dictionary lookup history and its vocabulary builder's
-- words, tried off the reader on made-up files and with stand-ins for KOReader.
-- From the repository's root:   luajit prove/prova-dizionari.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
local DictLists = require("pockobook/dictlists")

local function write(text)
    local path = os.tmpname()
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
    return path
end

-- The history as KOReader appends to it (LuaData): an entry a lookup, newest last
local path = write([[
LookupHistoryEntry{
    ["data"] = {
        [1] = {
            ["word"] = "appartamento",
            ["book_title"] = "Delitto e castigo",
            ["time"] = 1796662470,
        },
    },
    ["index"] = "lookup_history",
}
LookupHistoryEntry{
    ["index"] = "lookup_history",
    ["data"] = {
        [2] = {
            ["book_title"] = "Sherlock Holmes",
            ["time"] = 1796663354,
            ["word"] = "possessions",
        },
    },
}
LookupHistoryEntry{
    ["index"] = "lookup_history",
    ["data"] = {
        [3] = {
            ["time"] = 1796663400,
            ["word"] = "iniziale",
        },
    },
}
]])
local list = DictLists.history(path)
assert(#list == 3, "three lookups, not " .. #list)
assert(list[1].word == "iniziale" and list[1].time == 1796663400 and list[1].book == nil, "the newest first")
assert(list[2].word == "possessions" and list[2].book == "Sherlock Holmes")
assert(list[3].word == "appartamento" and list[3].book == "Delitto e castigo")
os.remove(path)

-- As KOReader rewrites it whole (LuaData's flush, after an entry is removed): a comment and
-- one table with every list in it, then lookups appended as before
path = write([[
-- we can read Lua syntax here!
LookupHistoryEntry{
    ["lookup_history"] = {
        [1] = { ["word"] = "uno", ["time"] = 10 },
        [2] = { ["word"] = "due", ["time"] = 20 },
    },
}
LookupHistoryEntry{
    ["index"] = "lookup_history",
    ["data"] = {
        [3] = { ["word"] = "tre", ["time"] = 30 },
    },
}
]])
list = DictLists.history(path)
assert(#list == 3 and list[1].word == "tre" and list[3].word == "uno")
os.remove(path)

-- An entry with several lookups takes the place of the list, as KOReader reads it
path = write([[
LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [1] = { ["word"] = "via", ["time"] = 1 } } }
LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [1] = { ["word"] = "a", ["time"] = 2 }, [2] = { ["word"] = "b", ["time"] = 3 } } }
]])
list = DictLists.history(path)
assert(#list == 2 and list[1].word == "b" and list[2].word == "a")
os.remove(path)

-- Cleaned in KOReader's menu and then one lookup more; an entry of another list; one
-- without a word
path = write([[
LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [1] = { ["word"] = "vecchia", ["time"] = 5 } } }
LookupHistoryEntry{}
LookupHistoryEntry{ ["index"] = "altro", ["data"] = { [1] = { ["word"] = "no", ["time"] = 6 } } }
LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [1] = { ["word"] = "nuova", ["time"] = 7 } } }
LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [2] = { ["time"] = 8 } } }
]])
list = DictLists.history(path)
assert(#list == 1 and list[1].word == "nuova", "only what's after the cleaning")
os.remove(path)

-- No file, a file that isn't Lua, a file that does something else: an empty list, nothing
-- run, nothing removed
assert(#DictLists.history(os.tmpname() .. "-che-non-esiste") == 0)
path = write("questo non e' Lua {")
assert(#DictLists.history(path) == 0)
assert(io.open(path), "the file is left where it is")
os.remove(path)
path = write("os.remove('" .. path .. "-x') LookupHistoryEntry{ index = 'lookup_history', data = { { word = 'a', time = 1 } } }")
assert(#DictLists.history(path) == 0, "a file that calls anything else isn't read")
os.remove(path)

-- The vocabulary: its rows, newest first as asked of the database, numbers as numbers
local asked
list = DictLists.vocabulary(function(sql)
    asked = sql
    return { { "serendipity", "Sherlock Holmes", 1796663354 }, { "fiaccola", nil, "1796662470" } }
end)
assert(asked:find("FROM vocabulary", 1, true) and asked:find("create_time DESC", 1, true))
assert(#list == 2 and list[1].word == "serendipity" and list[1].book == "Sherlock Holmes" and list[1].time == 1796663354)
assert(list[2].word == "fiaccola" and list[2].book == nil and list[2].time == 1796662470)
-- A database that can't be read: an empty list
assert(#DictLists.vocabulary(function() error("no such table") end) == 0)
assert(#DictLists.vocabulary(function() return nil end) == 0)

-- The query really asked of a database with KOReader's tables, where sqlite3 is at hand
local db = os.tmpname()
local function sqlite(sql)
    local pipe = io.popen("sqlite3 -list -separator '\t' '" .. db .. "' \"" .. sql .. "\" 2>&1")
    local out = pipe:read("*a")
    pipe:close()
    return out
end
if sqlite("SELECT 1;"):match("^1") then
    sqlite([[CREATE TABLE vocabulary (word TEXT NOT NULL UNIQUE, title_id INTEGER, create_time INTEGER NOT NULL,
        review_time INTEGER, due_time INTEGER NOT NULL, review_count INTEGER NOT NULL DEFAULT 0, prev_context TEXT,
        next_context TEXT, streak_count INTEGER NOT NULL DEFAULT 0, highlight TEXT, PRIMARY KEY(word));
        CREATE TABLE title (id INTEGER NOT NULL UNIQUE, name TEXT UNIQUE, filter INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(id));
        INSERT INTO title (id, name) VALUES (1, 'Libro A');
        INSERT INTO vocabulary (word, title_id, create_time, due_time) VALUES ('prima', 1, 100, 0), ('dopo', NULL, 200, 0);]])
    list = DictLists.vocabulary(function(sql)
        local rows = {}
        for line in sqlite(sql):gmatch("[^\n]+") do
            local word, book, time = line:match("^(.-)\t(.-)\t(.-)$")
            assert(word, "three columns a row: " .. line)
            rows[#rows + 1] = { word, book ~= "" and book or nil, time }
        end
        return rows
    end)
    assert(#list == 2 and list[1].word == "dopo" and list[1].book == nil and list[1].time == 200)
    assert(list[2].word == "prima" and list[2].book == "Libro A" and list[2].time == 100)
end
os.remove(db)

-- When a row says its word was looked up or added: to the minute, or to the day
local at = os.time{ year = 2026, month = 12, day = 9, hour = 14, min = 5 }
assert(DictLists.when({ word = "possessions", time = at }, true) == "09/12/2026 14:05")
assert(DictLists.when({ word = "possessions", time = at }, false) == "09/12/2026")
assert(DictLists.when({ word = "senza data" }, true) == "")

-- The screen itself (pockobook/dictscreen.lua), laid out and "painted" with the stand-in for the
-- plugin's drawing (prove/finto-koreader.lua) and the plugin's real scrolling list
-- (rowlist.lua, scrolllist.lua, dragscroll.lua)
local W, H = 1264, 1680
package.loaded["device"] = {
    screen = { getWidth = function() return W end, getHeight = function() return H end },
    isPocketBook = function() return false end,
    hasKeys = function() return true end,
}
local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()
local Geom, Theme, Draw = kit.Geom, kit.Theme, kit.Draw
Theme.fromDesign = Theme.dp
package.loaded["pockobook/features"].panel_swipe = true
-- Which texts are bold, kept with the rest
Draw.iconInvertedCircle = Draw.iconInvertedCircle or Draw.icon
local drawText = Draw.text
Draw.text = function(bb, text, face, rect, align, color)
    local size = drawText(bb, text, face, rect, align, color)
    Fake.calls[#Fake.calls].bold = face.bold
    return size
end

local shown, closed, redraws = nil, nil, {}
package.loaded["ui/uimanager"] = {
    show = function(_self, w) shown = w end,
    close = function(_self, w) closed = w end,
    isWidgetShown = function(_self, w) return shown == w and closed ~= w end,
}
package.loaded["ui/event"] = { new = function(_class, name, ...) return { name = name, args = { ... } } end }
local Overlay = {}
function Overlay:extend(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end
function Overlay:new(o)
    o = self:extend(o)
    if o.init then o:init() end
    return o
end
function Overlay:listen(gestures) self.listening = gestures end
function Overlay:keys(keys) self.key_names = keys end
function Overlay:redraw(rect, mode) redraws[#redraws + 1] = { rect = rect, mode = mode } end
function Overlay:letGoTouch() end
function Overlay.control(owner, field, value, rect, action)
    return { set = function(on) owner[field] = on and value or nil end, rect = rect, action = action }
end
function Overlay.tapOnly(c)
    c.tap_only = true
    return c
end
function Overlay:pressControl(c)
    c.action()
    return true
end
function Overlay:tapControl(pos)
    local c = self:controlAt(pos)
    return c ~= nil and self:pressControl(c)
end
package.loaded["pockobook/overlay"] = Overlay
package.loaded["pockobook/statusbar"] = {
    new = function(_class, o)
        o.paintTo = function(_self, _bb, x, y) Draw.fill(nil, x, y, o.width, Theme.status_bar_height) end
        o.getHandleArea = function() return Geom:new{ x = 500, y = 0, w = 264, h = Theme.status_bar_height } end
        return o
    end,
}
package.loaded["pockobook/a2"] = { begin = function() end, finish = function() end }
package.loaded["pockobook/throttle"] = { new = function(fn) return { poke = function() fn() end, cancel = function() end } end }
package.loaded["pockobook/icons"] = { size = function() return { w = 50, h = 50 } end }
-- No page buttons in these lists: making one is an error
package.loaded["pockobook/pagebuttons"] = {
    height = function() return 100 end,
    new = function() error("page buttons made for a list that scrolls with the finger alone") end,
}
package.loaded["ui/widget/textboxwidget"] = {
    new = function(_class, o)
        o.getSize = function() return { w = o.width, h = 40 } end
        o.paintTo = function(_self, bb, x, y) Draw.text(bb, o.text, o.face, Geom:new{ x = x, y = y, w = o.width, h = 40 }) end
        o.free = function() end
        return o
    end,
}
local settings = os.tmpname()
os.remove(settings)
os.execute("mkdir '" .. settings .. "'")
package.loaded["datastorage"] = { getSettingsDir = function() return settings end }
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(file)
        local f = io.open(file)
        if f then f:close() return "file" end
    end,
}
local function lookups(n)
    local file = assert(io.open(settings .. "/lookup_history.lua", "w"))
    for i = 1, n do
        file:write(string.format(
            'LookupHistoryEntry{ ["index"] = "lookup_history", ["data"] = { [%d] = { ["word"] = "parola %d", ["time"] = %d } } }\n',
            i, i, at + i * 60))
    end
    file:close()
end
lookups(2)

local events, panels = {}, 0
local book = { handleEvent = function(_self, event) events[#events + 1] = event end,
    doc_props = { display_title = "Libro A" } }
-- The filter's popup (filterpopup.lua), as far as the screen goes: what it's opened with
local popups = {}
package.loaded["pockobook/filterpopup"] = { new = function(_class, o)
    popups[#popups + 1] = o
    return { show = function() o.shown = true end }
end }
-- The vocabulary builder's database, read through KOReader's SQLite: three words, two of
-- them of the open book, one with no book. Until its file is there, no words at all
local vocabulary = { { "alfa", "beta", "gamma" }, { "Libro A", "Libro B", "Libro A" }, { 300, 200, 100 } }
local asked_database = 0
package.loaded["lua-ljsqlite3/init"] = { open = function(_path, mode)
    assert(mode == "ro", "the vocabulary is only read")
    return {
        exec = function(_conn, sql)
            if sql:find("^PRAGMA") then return end
            asked_database = asked_database + 1
            return vocabulary, 3
        end,
        close = function() end,
    }
end }
local function withVocabulary()
    local file = assert(io.open(settings .. "/vocabulary_builder.sqlite3", "w"))
    file:write("x")
    file:close()
end
-- The long press's menu and the questions (choice.lua, pbmessage.lua): what they're opened with
local menus, questions, infos = {}, {}, {}
package.loaded["pockobook/choice"] = { new = function(_class, o)
    menus[#menus + 1] = o
    return { show = function() end }
end }
package.loaded["pockobook/pbmessage"] = {
    question = function(o) questions[#questions + 1] = o end,
    info = function(o) infos[#infos + 1] = o.text end,
}
-- KOReader's own list of the lookups, a local its dictionary's init uses
local lookup_history = { flushed = 0, list = { { word = "x", time = 1 }, { word = "y", time = 2 }, { word = "x", time = 3 } } }
function lookup_history:readSetting() return self.list end
function lookup_history:flush() self.flushed = self.flushed + 1 end
function lookup_history:reset() self.list = nil self.flushed = self.flushed + 1 end
package.loaded["apps/reader/modules/readerdictionary"] = { init = function() return lookup_history end }
local DictScreen = require("pockobook/dictscreen")
local screen = DictScreen:new{ ui = book, open_panel = function() panels = panels + 1 end }
screen:show()
assert(shown == screen and screen.covers_fullscreen == true and screen.key_names.Back == "Back")

local function paint()
    Fake.reset()
    screen:paintTo(Fake.bb(), 0, 0)
    local texts = {}
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "text" then texts[call.text] = call end
    end
    return texts
end
local function icons()
    local names = {}
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "icon" then names[call.name] = call end
    end
    return names
end
local function point(rect) return Geom:new{ x = rect.x + math.floor(rect.w / 2), y = rect.y + math.floor(rect.h / 2), w = 0, h = 0 } end
local whole = Geom:new{ x = 0, y = 0, w = W, h = H }

-- The whole screen: the header with the title in capitals and the filter at its right, then
-- the list straight under it (the user, 2026-12-14; until then two tabs between them)
assert(screen.dimen.w == W and screen.dimen.h == H and screen.tabs == nil)
local filter = screen.filter_rect
assert(filter.y >= screen.header.y and filter.y + filter.h <= screen.header.y + screen.header.h, "the filter is in the header")
assert(filter.x > W / 2 and filter.x + filter.w <= W and filter.x > screen.back_rect.x + screen.back_rect.w)
assert(screen.body.y == screen.header_line_y + Theme.line and screen.body.y + screen.body.h == H)

-- It opens on the book's words: the filter shows the open book; no database, a line saying so
local texts = paint()
assert(screen.filter == "book" and texts["DIZIONARIO"] and not texts["DIZIONARI"], "the title")
assert(icons()["empik_filter"] and icons()["empik_filter"].x == filter.x, "the filter's own icon, in the header")
assert(not texts["Vocabolario Personale"] and not texts["Cronologia"], "no tabs any more")
assert(texts["NESSUNA PAROLA"], "the empty vocabulary says so")
assert(#Fake.outside(whole) == 0 and #Fake.cut() == 0, table.concat(Fake.cut(), "; "))

-- With a vocabulary: only the words that came from the open book, newest first, each with
-- its day
withVocabulary()
screen.list:refresh()
texts = paint()
assert(texts["Alfa"] and texts["Gamma"] and not texts["Beta"] and not texts["alfa"],
    "the open book's words alone, each with a capital first letter")
assert(texts["Alfa"].y < texts["Gamma"].y and texts["Alfa"].y >= screen.body.y)
do
    -- a row: the dictionary's icon before the word; after its day, small and level with the
    -- line's middle, the icon of the list it's in; the header's filter still its own icon
    local row, small, header
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "icon" and call.name == "desktop_app_dictionary" and not row then row = call end
        if call.kind == "icon" and call.name == "pockobook_open_book" and not small then small = call end
        if call.kind == "icon" and call.name == "empik_filter" then header = call end
    end
    local word, day = texts["Alfa"], texts["10/12/2026"] or texts["01/01/1970"]
    for text, call in pairs(texts) do if text:match("^%d%d/%d%d/%d%d%d%d$") and call.y == word.y then day = call end end
    assert(row and row.x + row.w <= word.x and row.y <= word.y and row.y + row.h >= word.y + word.h, "the dictionary's icon before the word")
    assert(small and small.factor == 0.6 and small.w < row.w and small.x >= day.x + day.w, "the list's icon, small, after the day")
    assert(small.y == row.y and small.h == row.h, "level with the middle of the row's line")
    assert(header and header.x == filter.x)
end
-- a book the vocabulary has nothing from, or no book's title to go by: none
book.doc_props = { display_title = "Libro C" }
assert(#screen:entries("book") == 0)
book.doc_props = nil
assert(#screen:entries("book") == 0 and #screen:entries("all") == 3)
book.doc_props = { display_title = "Libro A" }

-- A tap on the filter: its popup under it, a row a list with its icon, its name and how
-- many words it has, the chosen one marked; the icon white on black meanwhile
redraws = {}
screen:onTap(nil, { pos = point(filter) })
local popup = popups[#popups]
assert(#popups == 1 and popup.shown and popup.below == filter and popup.header == "Filtra per")
assert(#popup.choices == 3)
local want = {
    { "Libro", "pockobook_open_book", 2, true },
    { "Tutti i libri", "desktop_app_library", 3, false },
    { "Cronologia", "time", 2, false },
}
for i, w in ipairs(want) do
    local c = popup.choices[i]
    assert(c.text == w[1] and c.icon == w[2] and c.count == w[3] and c.checked == w[4], "choice " .. i)
end
assert(screen.popup_open == true)
-- closed without a choice: the list as it was, the icon as before
popup.on_cancel()
assert(screen.popup_open == nil and screen.filter == "book")
-- All books: every word of the vocabulary
screen:onTap(nil, { pos = point(filter) })
popups[#popups].choices[2].callback()
assert(screen.filter == "all" and screen.popup_open == nil)
texts = paint()
assert(texts["Alfa"] and texts["Beta"] and texts["Gamma"] and icons()["desktop_app_library"])
assert(texts["Alfa"].y < texts["Beta"].y and texts["Beta"].y < texts["Gamma"].y, "the newest on top")
assert(icons()["empik_filter"].x == filter.x, "the header's icon doesn't change with the list")
-- History: the lookups, newest first, each with its day and time
screen:onTap(nil, { pos = point(filter) })
assert(popups[#popups].choices[2].checked == true and popups[#popups].choices[1].checked == false)
popups[#popups].choices[3].callback()
assert(screen.filter == "history")
texts = paint()
assert(icons()["time"] and not texts["Alfa"])
assert(texts["Parola 2"] and texts["Parola 1"] and texts["Parola 2"].y < texts["Parola 1"].y, "the newest on top")
assert(texts["09/12/2026 14:07"] and texts["09/12/2026 14:06"], "when, at the right")
assert(texts["09/12/2026 14:07"].x > texts["Parola 2"].x and texts["09/12/2026 14:07"].y == texts["Parola 2"].y)
assert(texts["Parola 2"].y >= screen.body.y)
assert(#Fake.outside(whole) == 0 and #Fake.cut() == 0, table.concat(Fake.cut(), "; "))
-- the same list chosen again changes nothing
local before_same = #redraws
screen:choose("history")
screen:choose("nothing of the kind")
assert(#redraws == before_same and screen.filter == "history")

-- A tap on a word looks it up as it is; the list is read again when the dictionary closes
screen:onTap(nil, { pos = Geom:new{ x = 300, y = texts["Parola 2"].y + 10, w = 0, h = 0 } })
assert(#events == 1 and events[1].name == "LookupWord" and events[1].args[1] == "parola 2" and events[1].args[2] == true,
    "the word is looked up as it is, not as it's shown")
assert(closed == nil, "the screen stays under the dictionary")
lookups(3)
local before = #redraws
events[1].args[6]()
assert(#redraws == before + 1 and paint()["Parola 3"], "the lookup just made is in the list")

-- More words than fit: the list follows the finger, all the way and no further, without
-- page buttons (and none made: the stand-in would stop the trial)
lookups(80)
screen:choose("all")
screen:choose("history")
local list = screen.list
texts = paint()
assert(texts["Parola 80"] and not texts["Parola 1"])
local start = Geom:new{ x = 600, y = screen.body.y + 400, w = 0, h = 0 }
screen:onPan(nil, { pos = start, start_pos = start, relative = { x = 0, y = -300 } })
assert(list.scroll.offset == 300, "dragged up by 300: " .. list.scroll.offset)
screen:onPanRelease(nil, { pos = start })
screen:onPan(nil, { pos = start, start_pos = start, relative = { x = 0, y = -1000000 } })
screen:onPanRelease(nil, { pos = start })
assert(list.scroll.offset == 80 * list.row_h - screen.body.h, "the last row ends at the screen's bottom")
texts = paint()
assert(texts["Parola 1"] and not texts["Parola 80"])
assert(texts["Parola 1"].y + texts["Parola 1"].h <= H)

-- A long press on a word: the menu beside its row --------------------------------------------
screen:choose("all")
local Vocabulary = require("pockobook/vocabulary")
local gone = {}
Vocabulary.delete = function(words) gone[#gone + 1] = table.concat(words, ",") return true end
local function at(word) return Geom:new{ x = 300, y = paint()[word].y + 10, w = 0, h = 0 } end
local function names(menu)
    local out = {}
    for i, c in ipairs(menu.choices) do out[i] = c.text end
    return table.concat(out, " | ")
end
screen:onHold(nil, { pos = at("Alfa") })
assert(#menus == 1 and names(menus[1]) == "Dizionario | Elimina vocabolo | Seleziona più elementi…",
    "a word of the open book: no Open book: " .. names(menus[1]))
assert(screen.list.pressed and menus[1].row.y == screen.list:rowRect(1).y, "its row framed, the menu beside it")
menus[1].on_cancel()
assert(screen.list.pressed == nil)
screen:onHold(nil, { pos = at("Beta") })
assert(names(menus[2]) == "Dizionario | Apri libro | Elimina vocabolo | Seleziona più elementi…", names(menus[2]))
local icon_names = {}
for i, c in ipairs(menus[2].choices) do icon_names[i] = c.icon end
assert(table.concat(icon_names, " ") == "desktop_app_dictionary pockobook_open_book trash pockobook_select")
local n = #events
menus[2].choices[1].callback()
assert(events[n + 1].name == "LookupWord" and events[n + 1].args[1] == "beta", "Dictionary: as the tap")
-- Open book: the file is looked for by the title; gone, it says so; there, KOReader opens it
package.loaded["pockobook/quotesdb"] = { env = function() return "env" end, fileOfTitle = function(env, title)
    assert(env == "env" and title == "Libro B")
    return book.there
end }
function book:switchDocument(file) self.opened = file end
menus[2].choices[2].callback()
assert(infos[1] == "Il libro non è più sul lettore." and closed == nil and not book.opened)
book.there = "/lib/b.epub"
menus[2].choices[2].callback()
assert(book.opened == "/lib/b.epub" and closed == screen)
closed = nil
-- Delete word: asked first
menus[2].choices[3].callback()
assert(#questions == 1 and #gone == 0)
questions[1].on_yes()
assert(gone[1] == "beta")

-- Select multiple…: circles, the count, all, the button along the bottom, back
menus[2].choices[4].callback()
texts = paint()
assert(texts["SELEZIONARE I VOCABOLI (1)"] and not texts["DIZIONARIO"])
assert(icons()["pockobook_check_on"] and icons()["pockobook_check_off"] and icons()["pockobook_select_all"])
assert(texts["ELIMINA (1)"] or texts["DELETE (1)"], "the button along the bottom")
n = #events
screen:onTap(nil, { pos = at("Alfa") })
assert(#events == n and paint()["SELEZIONARE I VOCABOLI (2)"], "a tap selects, and looks nothing up")
screen:onTap(nil, { pos = at("Alfa") })
screen:onHold(nil, { pos = at("Alfa") })
assert(paint()["SELEZIONARE I VOCABOLI (1)"] and #menus == 2)
screen:onTap(nil, { pos = point(screen.filter_rect) })
assert(paint()["SELEZIONARE I VOCABOLI (3)"] and #popups > 0 and screen:allSelected())
screen:onTap(nil, { pos = point((screen.list:buttonRect())) })
assert(#questions == 2 and questions[2].text:find("3 vocaboli", 1, true), questions[2].text)
questions[2].on_yes()
assert(gone[2] == "alfa,beta,gamma" and screen.selecting == nil and paint()["DIZIONARIO"])
menus[2].choices[4].callback()
assert(screen:onBack() == true and closed == nil and screen.selecting == nil, "back: out of the selection alone")
Vocabulary.delete = function() error("locked") end
screen:delete({ { word = "alfa" } })
assert(infos[2] == "Non è stato possibile eliminare i vocaboli.")

-- In the history it's the lookup that goes, out of KOReader's own list
screen:choose("history")
screen:onHold(nil, { pos = at("Parola 1") })
assert(names(menus[3]) == "Dizionario | Elimina dalla cronologia | Seleziona più elementi…", names(menus[3]))
screen:delete({ { word = "x", time = 3 }, { word = "z", time = 9 } })
assert(#lookup_history.list == 2 and lookup_history.list[1].time == 1 and lookup_history.flushed == 1, "that one alone")
screen:delete({ { word = "x", time = 1 }, { word = "y", time = 2 } })
assert(lookup_history.list == nil and lookup_history.flushed == 2 and #infos == 2, "the last one: the list emptied as KOReader does")

-- The screen's shape changes (a turn of the device): laid out again, the filter still at
-- the header's right
W, H = 1680, 1264
screen:onSetDimensions()
assert(screen.dimen.w == 1680 and screen.filter_rect.x + screen.filter_rect.w <= 1680 and screen.filter_rect.x > 840)
W, H = 1264, 1680
screen:onSetDimensions()

-- The status bar's handle and a swipe down from the top open the PocketBook's panel
screen:onTap(nil, { pos = Geom:new{ x = 600, y = 10, w = 0, h = 0 } })
screen:onSwipe(nil, { pos = Geom:new{ x = 300, y = 20, w = 0, h = 0 }, direction = "south" })
assert(panels == 2)

-- Back: the chevron, and the Back key's event
assert(closed == nil)
screen:onTap(nil, { pos = point(screen.back_rect) })
assert(closed == screen)
closed = nil
assert(screen:onClose() == true and closed == screen)
os.remove(settings .. "/lookup_history.lua")
os.remove(settings .. "/vocabulary_builder.sqlite3")
os.execute("rmdir '" .. settings .. "'")

print("ok")
