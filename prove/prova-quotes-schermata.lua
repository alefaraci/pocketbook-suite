-- PocKoBook: the app Quotes' screen (pockobook/quotesscreen.lua) and KOReader's side of it
-- (pockobook/quotesreader.lua) go through their motions off the reader: the list of books,
-- a book's notes, the header's buttons, a row's menu, deleting, going to a note, coming back
-- in front, back and out. KOReader is prova-caricamento.lua's stand-ins, with for real what
-- the screens' own logic rests on: the widgets' class (a field that isn't there is nil),
-- rectangles, text with sizes, the app's settings. Nothing is drawn: what this catches is a
-- step that fails, or ends up somewhere else, not how it looks.
-- From the repository's root:   luajit prove/prova-quotes-schermata.lua
-- KOReader's widget class for real: extend, and new calling init; fields not there are nil
local Base = {}
Base.__index = Base
function Base:extend(o) o = o or {} setmetatable(o, self) self.__index = self return o end
function Base:new(o) o = self:extend(o) if o.init then o:init() end return o end
package.loaded["ui/widget/container/inputcontainer"] = Base
-- Geometry for real too
local Geom = {}
Geom.__index = Geom
function Geom:new(o) return setmetatable(o or {}, self) end
function Geom:intersectWith(r) return self.x < r.x + (r.w or 0) and r.x < self.x + (self.w or 0) and self.y < r.y + (r.h or 0) and r.y < self.y + (self.h or 0) end
function Geom:copy() local c = {} for k, v in pairs(self) do c[k] = v end return setmetatable(c, Geom) end
package.loaded["ui/geometry"] = Geom
local kept_settings = {}
package.loaded["luasettings"] = { open = function() return {
    readSetting = function(_s, k) return kept_settings[k] end,
    saveSetting = function(_s, k, v) kept_settings[k] = v end,
    flush = function() end } end }
-- Text with sizes that are numbers
local Text = {}
Text.__index = Text
function Text:new(o) return setmetatable(o or {}, self) end
function Text:getSize() return Geom:new{ w = 12 * #(self.text or ""), h = 30 } end
function Text:paintTo() end
function Text:free() end
function Text:getText() return self.text end
function Text:getBaseline() return 24 end
package.loaded["ui/widget/textwidget"] = Text
package.loaded["ui/widget/textboxwidget"] = Text
-- The plugin's text as written (English), with its numbers put in
package.loaded["gettext"] = setmetatable({ ngettext = function(one, many, n) return n == 1 and one or many end },
    { __call = function(_self, text) return text end,
      __index = function() return function(...) return (select(select("#", ...), ...)) end end })
package.loaded["ffi/util"] = setmetatable({
    template = function(str, ...)
        local args = { ... }
        return (str:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end,
}, { __index = function() return function() end end })
-- (the stand-ins, and every module loaded on them; its "ok" isn't this trial's)
local say = print
print = function() end
dofile("prove/prova-caricamento.lua")
print = say
local Device = require("device")
Device.screen.getWidth = function() return 1264 end
Device.screen.getHeight = function() return 1680 end
Device.hasColorScreen = function() return false end
Device.hasKeys = function() return false end
local Draw = require("pockobook/draw")
for name in pairs(Draw) do
    if name ~= "textWidth" then Draw[name] = function() end end
end
local Icons = require("pockobook/icons")
Icons.widget = function() return nil end
Icons.invertedWidget = function() return nil end
local QuotesDb = require("pockobook/quotesdb")
local function note(datetime, page, text, comment)
    return { datetime = datetime, page = page, pos0 = page, pos1 = page .. ".9", drawer = "lighten",
             text = text, note = comment, pageno = 7, chapter = "One" }
end
local function books()
    return {
        { key = "/b/a.epub", file = "/b/a.epub", sidecar = "/s/a.lua", title = "Alpha", authors = "Ann", latest = "2026-12-03", exists = true,
          notes = { note("2026-12-01 10:00:00", "/a[1]", "first"), note("2026-12-03 10:00:00", "/a[3]", "third", "a comment") } },
        { key = "/b/b.epub", file = "/b/b.epub", sidecar = "/s/b.lua", title = "Beta", authors = "", latest = "2026-12-05", exists = false,
          notes = { note("2026-12-05 10:00:00", "/b[1]", "only") } },
    }
end
local asked = {}
QuotesDb.env = function() return {} end
QuotesDb.load = function() return books() end
QuotesDb.delete = function(_env, book, items) asked[#asked + 1] = { book.file, #items } return "deleted" end
QuotesDb.writeGoto = function(file, page) asked[#asked + 1] = { "goto", file, page } return true end

local QuotesScreen = require("pockobook/quotesscreen")
local screen = QuotesScreen.open()
assert(QuotesScreen.open() == screen, "opened once")
assert(screen.list == screen.books_list and #screen.books == 2)
local bb = setmetatable({ getHeight = function() return 1680 end, getWidth = function() return 1264 end },
    { __index = function() return function() end end })
screen:paintTo(bb, 0, 0)
assert(screen:headerTitle() == "QUOTES")
-- The way out: a house on the books, a chevron in a book; inverted while pressed
local function wayOut()
    local icon
    local real = Draw.icon
    Draw.icon = function(_bb, name) icon = name end
    screen:paintBack(bb)
    Draw.icon = real
    return icon
end
assert(wayOut() == "home")
screen.pressed_back = true
assert(wayOut() == "home_inv")
screen.pressed_back = nil
-- A book's row: its cover (here none: the note icon), title, author and the part read; the
-- book with neither author nor a place in it has its title alone
do
    local texts, drawn = {}, {}
    local real_paint, real_icon = Text.paintTo, Draw.icon
    Text.paintTo = function(t, _bb, x, y) texts[#texts + 1] = t.text .. "@" .. x .. "," .. y end
    Draw.icon = function(_bb, name, r) drawn[#drawn + 1] = name .. "@" .. r.x .. "," .. r.y .. " " .. r.w .. "x" .. r.h end
    local list, dp = screen.list, require("pockobook/theme").dp
    local r = Geom:new{ x = 0, y = 1000, w = 1264, h = 180 }
    local shown_books = list.rows()
    shown_books[2].percent = 0.694
    list.paintRow(bb, shown_books[2], r)
    local x = dp(87)
    -- (the stand-in's baseline is 24 down its text)
    assert(table.concat(texts, " ") == ("Alpha@%d,%d Ann@%d,%d 69%% read@%d,%d"):format(
        x, 1000 + dp(24.4) - 24, x, 1000 + dp(47.8) - 24, x, 1000 + dp(72.6) - 24), table.concat(texts, " "))
    assert(drawn[1] == ("note@%d,%d %dx%d"):format(dp(32.6), 1000 + dp(8.75), dp(43.2), dp(65.3)), drawn[1])
    texts = {}
    list.paintRow(bb, shown_books[1], r)
    assert(#texts == 1 and texts[1]:find("^Beta@"), "no author and no place: the title alone")
    Text.paintTo, Draw.icon = real_paint, real_icon
end
-- Most recent first, until the header's sort says otherwise
local rows = screen.list.rows()
assert(rows[1].title == "Beta" and rows[2].title == "Alpha")
local buttons = screen:headerButtons()
assert(#buttons == 2 and buttons[1].id == "search" and buttons[2].id == "sort")
screen:headerButton(buttons[2])
kept_settings.books_sort = "title"
rows = screen.list.rows()
assert(rows[1].title == "Alpha" and rows[2].title == "Beta")
kept_settings.books_sort = "count"
assert(screen.list.rows()[1].title == "Alpha")

-- A book's notes: the reader's list, with its three header buttons
screen.list.select(rows[1])
assert(screen.book == rows[1] and screen:headerTitle() == "ALPHA")
assert(wayOut() == "back", "in a book: back to the books")
screen:paintTo(bb, 0, 0)
local list = screen.list
assert(#list.rows == 2 and #screen:headerButtons() == 4)
for _i, b in ipairs(screen:headerButtons()) do
    if b.id ~= "search" then screen:headerButton(b) end
end
assert(screen.size_panel, "the text size's panel is open")
-- A row opened; its menu; going to it; deleting it
local row = list.rows[2]
list.open[row.item] = true
list:refresh()
screen:paintTo(bb, 0, 0)
assert(#list:rowChoices(row) == 3)
list:goTo(row)
assert(asked[1][1] == "goto" and asked[1][2] == "/b/a.epub" and asked[1][3] == row.item.page)
list:delete(row) -- asks first: nothing deleted yet
assert(#asked == 1)
screen:deleteNotes(screen.book, { list.rows[1].item })
assert(asked[2][1] == "/b/a.epub" and asked[2][2] == 1)
-- The notes read again: the same book's, the open row still open though its table is another
assert(screen.book and screen.book.title == "Alpha" and screen.book ~= rows[1])
local open_item = next(screen.list.open)
assert(open_item and open_item ~= row.item and open_item.text == "third")
screen:onSuspend()
screen:onResume()
assert(screen.book.title == "Alpha" and next(screen.list.open))

-- Several notes selected: from one, all, none; back leaves the selection, not the book
list = screen.list
list:startSelecting(list.rows[1])
screen:paintTo(bb, 0, 0)
assert(screen:headerTitle() == "SELECT NOTES (1)" and list:buttonText() == "Delete (1)")
local all = screen:headerButtons()
assert(#all == 1 and all[1].id == "all" and not all[1].inverted)
screen:headerButton(all[1])
assert(#list:selected() == #list.rows and screen:headerButtons()[1].inverted)
screen:headerButton(all[1])
assert(#list:selected() == 0 and list:buttonText() == "Delete")
list:deleteSelected() -- none: nothing asked
list.selecting[list.rows[1].item] = true
list:deleteSelected() -- asks first
assert(#asked == 2)
screen:onClose()
assert(screen.book and not list.selecting and #screen:headerButtons() == 4)

-- The search: the notes that have the text, here and in the list of books; ended by its button
screen:setQuery("  COMMENT ")
assert(screen.query == "comment" and #screen.list.rows == 1 and screen.list.rows[1].item.note == "a comment")
assert(screen:headerButtons()[1].inverted)
screen:paintTo(bb, 0, 0)
screen:setQuery("nowhere")
assert(#screen.list.rows == 0)
screen:paintTo(bb, 0, 0)
screen:setQuery("comment")
screen:onClose()
rows = screen.list.rows()
assert(screen.book == nil and #rows == 1 and rows[1].title == "Alpha" and rows[1].found == 1)
screen:paintTo(bb, 0, 0)
screen:search()
assert(screen.query == nil and #screen.list.rows() == 2 and screen.list.rows()[1].found == nil)
screen.list.select(screen.list.rows()[1])
screen:headerButton(screen:headerButtons()[3]) -- the text size's panel again

-- A word of the vocabulary among the notes: its row, its filter, the dictionary on a tap
local with_word = books()
table.insert(with_word[1].notes, { vocab = true, word = "trounce", text = "trounce", sentence = "… they trounce us …",
                                   before = "… they ", shown = "trounce", after = " us …",
                                   datetime = "2026-12-09 22:00:00" })
QuotesDb.load = function() return with_word end
QuotesDb.env = function() return { read = function() return { preferred_dictionaries = { "English" } } end } end
screen:reload()
list = screen.list
assert(#list.rows == 3 and list.counts.word == 1 and list.rows[3].item.vocab and list.rows[3].kind.no_page)
assert(list.rows[3].item.chapter == "Vocabulary")
list.open[list.rows[3].item] = true
list:refresh()
screen:paintTo(bb, 0, 0)
assert(#list:rowChoices(list.rows[3]) == 4)
-- Open, its sentence is laid out word by word, the word in its own face; wrapped when narrow
local sentence = list.rows[3].text_box
assert(sentence and sentence.paintTo and sentence:getSize().h > 0 and not sentence.text, "the sentence's own box")
local made = list.rows[3].kind.box
local face = { size = 20 }
local one = made({ before = "… a b ", shown = "cc", after = "’s d …" }, face, 100000, 8):getSize().h
local many = made({ before = "… a b ", shown = "cc", after = "’s d …" }, face, 40, 8):getSize().h
assert(one == 26 and many == 26 * 5, "one line, then a line for each word but the two with no space between: " .. one .. " " .. many)
assert(made({ text = "alone" }, face, 100, 8) == nil, "a word with no sentence has the plain text box")
-- A tap on the word's row opens and closes it; on the arrow and the dictionary's icon, the dictionary
local word_row = list.rows[3]
local at = word_row.page_rect
assert(at and at.w >= word_row.kind.page_w and word_row.kind.page_w > 0)
local looked_up
list.lookUp = function(_self, row) looked_up = row.item.word end
-- (on the row's line, which the stand-ins' sizes leave a pixel high, and its page's place none)
at.h = 1
local tap = Geom:new{ x = at.x + 5, y = at.y, w = 1, h = 1 }
local control = list:controlAt(tap)
assert(control and list.pressed == nil)
control.action()
assert(looked_up == "trounce" and list.open[word_row.item], "the dictionary, the row left open")
control = list:controlAt(Geom:new{ x = at.x - 200, y = at.y, w = 1, h = 1 })
control.action()
assert(not list.open[word_row.item], "a tap on the word closes its row")
list.lookUp = nil
list:lookUp(word_row)
list:setFilter("word")
assert(#list.rows == 1 and list.rows[1].item.word == "trounce")
screen:paintTo(bb, 0, 0)
list:setFilter("comment")
assert(#list.rows == 1 and not list.rows[1].item.vocab)
list:setFilter("all")
screen:setQuery("TROUNCE us")
assert(#screen.list.rows == 1 and screen.list.rows[1].item.vocab)
screen:setQuery(nil)
QuotesDb.load = function() return books() end
screen:reload()

-- Back: to the books, the text size's panel closed; the books' own menu; out
screen:onClose()
assert(screen.book == nil and screen.list == screen.books_list and not screen.size_panel)
rows = screen.list.rows()
screen.list.hold(rows[2], Geom:new{ x = 0, y = 300, w = 1264, h = 150 }, function() end)
screen:openBook(rows[2]) -- its file is gone: said, nothing asked
screen:askDeleteAll(rows[1])
assert(#asked == 2)
screen:onClose()
-- A book that has no notes left when they are read again: back to the books
screen.list.select(rows[1])
QuotesDb.load = function() return { books()[2] } end
screen:reload()
assert(screen.book == nil and screen.list == screen.books_list and #screen.list.rows() == 1)

-- A turn of the device: upside down at once; onto a side the screen is laid out again for
-- its new shape, unless a window is over the page, when the turn waits for that to close
local rotation, top, ticks = 0, screen, {}
Device.screen.getRotationMode = function() return rotation end
Device.screen.setRotationMode = function(_screen, mode) rotation = mode end
Device.screen.getWidth = function() return rotation % 2 == 1 and 1680 or 1264 end
Device.screen.getHeight = function() return rotation % 2 == 1 and 1264 or 1680 end
local UIManager = require("ui/uimanager")
UIManager.getTopmostVisibleWidget = function() return top end
UIManager.nextTick = function(_manager, fn) ticks[#ticks + 1] = fn end
screen:turnTo(2)
assert(rotation == 2 and screen.dimen.w == 1264 and screen.turn_wanted == nil, "upside down at once")
top = {} -- a menu over the page
screen:turnTo(1)
assert(rotation == 2 and screen.turn_wanted == 1, "onto its side under a window: not yet")
screen:turnTo(0)
assert(rotation == 0 and screen.turn_wanted == nil, "but upright from upside down, at once, with the window")
screen:turnTo(1)
screen:paintTo(bb, 0, 0)
screen:paintTo(bb, 0, 0)
assert(#ticks == 1, "asked for once, as the page is drawn again")
ticks[1]()
assert(rotation == 0 and screen.turn_wanted == 1, "the window still up: still waiting")
top = screen
screen:paintTo(bb, 0, 0)
ticks[2]()
assert(rotation == 1 and screen.turn_wanted == nil, "the window closed: turned")
assert(screen.dimen.w == 1680 and screen.dimen.h == 1264 and screen.status_bar.width == 1680 and screen.body.w == 1680,
    "and laid out for the screen on its side")
screen:paintTo(bb, 0, 0)
assert(#ticks == 2, "nothing more is asked for")
screen:turnTo(0)
assert(rotation == 0 and screen.dimen.w == 1264 and screen.status_bar.width == 1264, "and back")
QuotesScreen.close()

-- KOReader's side: the notes asked to be deleted, the note asked to be shown
local QuotesReader = require("pockobook/quotesreader")
local did = {}
local ui = {
    document = { file = "/b/a.epub" },
    annotation = { annotations = books()[1].notes },
    highlight = { deleteHighlight = function(_s, i) did[#did + 1] = "delete " .. i end },
    bookmark = { gotoBookmark = function(_s, p) did[#did + 1] = "goto " .. p end },
}
local requests = { QuotesDb.key("/b/a.epub", ui.annotation.annotations[2]), { file = "/b/other.epub" } }
QuotesDb.readRequests = function() return requests end
QuotesDb.writeRequests = function(left) requests = left end
local going = { "/b/a.epub", "/a[3]" }
QuotesDb.readGoto = function() return going[1], going[2] end
QuotesDb.GOTO = os.tmpname()
QuotesReader.resumed(ui)
assert(table.concat(did, ", ") == "delete 2, goto /a[3]", table.concat(did, ", "))
assert(#requests == 1 and requests[1].file == "/b/other.epub", "another book's request is left")
-- Another book's note to go to: not gone to here
going, did = { "/b/other.epub", "/o[1]" }, {}
QuotesReader.resumed(ui)
QuotesReader.closed(ui)
assert(#did == 0 and #requests == 1)
os.remove(QuotesDb.GOTO)

print("ok")
