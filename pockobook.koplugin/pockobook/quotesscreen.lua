--[[--
PocKoBook: the screen of the app "Quotes" (quotesapp.lua): KOReader's highlights and notes
of every book in one place, as the PocketBook's own Notes app shows the notes of its
reader (the user's, 2026-12-09, with screenshots of that app: the look is taken from them).

Two lists under the firmware's status bar and a header, in the Contents screen's frame
(contents.lua, which this is one of):

- The books that have notes: for each its cover, its title in bold, its author and how far
  it's been read one under the other, as the PocketBook's own library lists its books (the
  user's, 2026-12-17: the sizes and the places are measured on a screenshot of it; the note
  icon stood for the cover until then), and how many notes it has. The header has a house at
  the left, which sends the app behind (as Stats'), QUOTES in its middle,
  and at the right the search and the sort: most recent first (by each book's last note),
  by title, by author, by number of notes. A tap on a book shows its notes; a long press,
  the firmware's menu beside the row: Open book, Delete notes (all of them, asked first).
- A book's notes: the reader's own notes list (notes.lua), with the search and the list's
  filter, sort and text size. The header has back, to the books, and the book's title. A tap on a row opens or closes it; a tap on its page, or Open in the book from a
  long press, has the firmware open the book (in KOReader, where that reads such books)
  at the note; Delete note from a long press, asked first; Select multiple, below. A
  note's comment is changed in KOReader.
- Along the edges the light and the warmth, and a diagonal swipe for a full refresh, as in a
  book (appgestures.lua).
- The search (the header's magnifier, on either list): the firmware's one-line bar over
  the keyboard (inputbar.lua); Enter takes the text. Then the books are those with notes
  that have the text, in what was highlighted or in the comment, whatever the capitals,
  each with how many; a book's notes are those; and the magnifier stays white on black. A
  tap on it then ends the search.
- Select multiple (from a note's long press, that note selected): each row has a circle
  in place of its arrow, ticked when selected, and a tap on a row selects it or not. The
  header: back leaves the selection, SELECT NOTES and how many, and at the right the
  circles that select them all, or none. The button along the bottom: DELETE and how many
  (the PocketBook's app has CHOOSE AN ACTION there, for deleting and exporting; deleting
  is the only one here), asked first.

- The words of KOReader's vocabulary (its Vocabulary builder) are among the notes of the
  book they were looked up in (the user's, 2026-12-10; the PocketBook's app lists its
  reader's translations so): a row with the translation's icon and the word, no page
  (KOReader keeps none for a word); open, when it was added and the sentence it was in,
  the word in bold italic.
  A tap on the row opens and closes it, as a note's. Where a note has "→ 118", a word has
  the arrow and the dictionary's icon: a tap there opens KOReader's dictionary window on
  the word, as selecting it in the book does (appscreen.lua), with the dictionaries
  chosen for that book (the user's, 2026-12-10; for a day the tap on the word did that,
  and the row's arrow alone opened it). They have their filter (Vocabulary), are counted with the book's notes,
  are looked for by the search, in the word and in its sentence, and deleting one takes
  it out of KOReader's vocabulary. A book with words and no notes is listed too.

Left out of the PocketBook's app: the export, the selection of several books, and the
kinds of note KOReader hasn't (screenshots, pencil, translations).

What is read and written, and how a note of a book open in KOReader is deleted:
quotesdb.lua. Going to a note: the note's place is left in a file and the book asked of
the firmware; KOReader's side (quotesreader.lua) goes there once the book is up.

The notes are read anew each time the app comes back in front: KOReader writes a book's
notes whenever it leaves the screen. The app's own settings (the two sorts and the text
size) are in settings/pockobook-quotes.lua; nothing of KOReader's own settings is written.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")
local N_ = _.ngettext

local AppGestures = require("pockobook/appgestures")
local AppScreen = require("pockobook/appscreen")
local Choice = require("pockobook/choice")
local Contents = require("pockobook/contents")
local CoverThumbs = require("pockobook/coverthumbs")
local Draw = require("pockobook/draw")
local FilterPopup = require("pockobook/filterpopup")
local Icons = require("pockobook/icons")
local InputBar = require("pockobook/inputbar")
local LightDrag = require("pockobook/lightdrag")
local Notes = require("pockobook/notes")
local Overlay = require("pockobook/overlay")
local PbMessage = require("pockobook/pbmessage")
local QuotesDb = require("pockobook/quotesdb")
local RowList = require("pockobook/rowlist")
local ScrollList = require("pockobook/scrolllist")
local StatusBar = require("pockobook/statusbar")
local Theme = require("pockobook/theme")

local Screen = Device.screen
local dp = Theme.dp

local NAME = "Quotes"  -- the app's name, the same in every language
local SIDE = 24        -- the rows' side margin, as the notes list's
local FRAME = 6        -- a pressed row's frame (contents.lua)
local FADE = 44        -- a long title's faded end (notes.lua)

-- A book's row, as in the PocketBook's library shown as a list (scr0001.bmp of 2026-12-17,
-- in pixels there): 180 high with its line; the cover 94 x 142, 71 in and 19 down; the text
-- 189 in, the title 48 high in bold, the author and the part read, in italic, 36 high, on
-- the lines 53, 104 and 158 down
local BOOK = {
    row = 82.3, cover_x = 32.6, cover_y = 8.75, cover_w = 43.2, cover_h = 65.3,
    text_x = 87, title = 22, small = 16.5, title_y = 24.4, author_y = 47.8, read_y = 72.6,
}

-- The app's own settings ---------------------------------------------------------------------

local kept
local function store()
    if not kept then
        kept = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/pockobook-quotes.lua")
    end
    return kept
end

local function setting(key)
    local ok, value = pcall(function() return store():readSetting(key) end)
    if ok then return value end
end

local function keep(key, value)
    local ok, err = pcall(function()
        local settings = store()
        settings:saveSetting(key, value)
        settings:flush()
    end)
    if not ok then logger.warn("PocKoBook quotes: a setting wasn't kept:", err) end
end

-- A text in small letters, for the search: whatever its alphabet, with KOReader's own
local function lower(text)
    local ok, small = pcall(function() return require("ffi/utf8proc").lowercase(text) end)
    return ok and type(small) == "string" and small or text:lower()
end

-- A book's notes: the reader's list, off the reader --------------------------------------------

local BookNotes = setmetatable({}, { __index = Notes })
BookNotes.__index = BookNotes

function BookNotes:setting(key) return setting(key) end
function BookNotes:keep(key, value) keep(key, value) end

-- A word's sentence, under its open row: set as a note's text is (the same face, the lines
-- as far apart, wrapped at the row's width), with the word as the book has it in bold
-- italic (the user's, 2026-12-10). KOReader's text box has one face for all its text, so
-- the lines are made here, word by word. It stands where the note's text box does
-- (noterows.lua): getSize, paintTo, free. nil for a word with no sentence kept.
local LINE_GAP = 0.3 -- of the font's size, between lines: KOReader's text box's own

local function sentenceBox(item, face, width, pt)
    if not item.shown then return nil end
    local strong = Theme.faceBoldItalic(pt)
    local space = Draw.textWidth("n n", face) - Draw.textWidth("nn", face)
    -- The words in order, each with its face and whether a space comes before it
    local words = {}
    local spaced = false
    for _i, part in ipairs{ { item.before, face }, { item.shown, strong }, { item.after, face } } do
        local text = part[1] or ""
        for gap, word in text:gmatch("(%s*)(%S+)") do
            words[#words + 1] = { text = word, face = part[2], spaced = spaced or gap ~= "",
                                  w = Draw.textWidth(word, part[2]) }
            spaced = false
        end
        if text:match("%s$") then spaced = true end
    end
    -- Onto lines: a word and those that follow it with no space between stay together
    local lines = { { w = 0 } }
    local i = 1
    while i <= #words do
        local j, together = i, 0
        repeat
            together = together + words[j].w
            j = j + 1
        until j > #words or words[j].spaced
        local line = lines[#lines]
        local gap = (#line > 0 and words[i].spaced) and space or 0
        if #line > 0 and line.w + gap + together > width then
            line = { w = 0 }
            lines[#lines + 1] = line
            gap = 0
        end
        local x = line.w + gap
        for k = i, j - 1 do
            line[#line + 1] = { text = words[k].text, face = words[k].face, x = x }
            x = x + words[k].w
        end
        line.w = x
        i = j
    end
    -- Every word on its line's baseline, whichever its face: the plain face's
    local probe = TextWidget:new{ text = "Ag", face = face }
    local text_h, baseline = probe:getSize().h, probe:getBaseline()
    probe:free()
    local line_h = math.floor((1 + LINE_GAP) * face.size + 0.5)
    local pad = math.floor((line_h - text_h) / 2)
    local box = {}
    function box:getSize() return Geom:new{ w = width, h = #lines * line_h } end
    function box:paintTo(bb, x, y)
        for n, line in ipairs(lines) do
            for _k, word in ipairs(line) do
                -- A word's widget is made at the first drawing and kept until free(): the
                -- box is drawn again at every step of a drag (2026-12-19)
                local t = word.widget
                if not t then
                    t = TextWidget:new{ text = word.text, face = word.face,
                                        forced_height = text_h, forced_baseline = baseline }
                    word.widget = t
                end
                t:paintTo(bb, x + word.x, y + (n - 1) * line_h + pad)
            end
        end
    end
    function box:free()
        for _n, line in ipairs(lines) do
            for _k, word in ipairs(line) do
                if word.widget then word.widget:free() end
                word.widget = nil
            end
        end
    end
    return box
end

-- A word of KOReader's vocabulary, among a book's notes (quotesdb.lua): its kind, as
-- notekinds.lua's are. No page: in its place the arrow and the dictionary's icon, page_w
-- wide (BookNotes:metrics); open, its sentence
local WORD = {
    list_icon = "note_translation",
    group = "word",
    no_page = true,
    box = sentenceBox,
}

-- The dictionary's icon beside the arrow: the theme's, at six tenths of its size, about as
-- high as the page's number it stands for
local DICTIONARY, DICTIONARY_SIZE = "desktop_app_dictionary", 0.6

local function dictionaryIcon()
    local icon = Icons.widget(DICTIONARY, nil, nil, DICTIONARY_SIZE)
    local side = math.floor(Theme.icon_size * DICTIONARY_SIZE)
    return icon, icon and icon:getSize().w or side, icon and icon:getSize().h or side
end

function BookNotes:metrics()
    local _icon, icon_w = dictionaryIcon()
    WORD.page_w = Draw.textWidth("→", Theme.facePoints(8, true)) + dp(4) + icon_w
    return Notes.metrics(self)
end

function BookNotes:kindOf(item)
    if item.vocab then return WORD end
    return Notes.kindOf(self, item)
end

-- The filter's choices: the notes', and the vocabulary
BookNotes.FILTER_ORDER = { "all", "highlight", "comment", "word" }
BookNotes.FILTERS = setmetatable({
    word = { title = _("Vocabulary"), icon = "translation", header = "filtered_translations",
        empty = _("There are no words in this book yet.") },
}, { __index = Notes.FILTERS })

-- The page KOReader wrote with the note: there is no book open to ask. A word has none:
-- by page, the words come after the notes
function BookNotes:pageOf(item) return item.vocab and math.huge or item.pageno end

-- No book open to ask the highlights' colours of either
function BookNotes:barColor() return nil end
function BookNotes:colorOf() return Theme.BLACK end

function BookNotes:rowChoices(row)
    if row.item.vocab then
        return {
            { text = _("Dictionary"), icon = "desktop_app_dictionary", callback = function() self:lookUp(row) end },
            { text = _("Open book"), icon = "pockobook_open_book", callback = function() self.screen:openBook(self.book) end },
            { text = _("Delete word"), icon = "trash", callback = function() self:delete(row) end },
            { text = _("Select multiple…"), icon = "pockobook_select", callback = function() self:startSelecting(row) end },
        }
    end
    return {
        { text = _("Open in the book"), icon = "pockobook_open_book", callback = function() self:goTo(row) end },
        { text = _("Delete note"), icon = "trash", callback = function() self:delete(row) end },
        { text = _("Select multiple…"), icon = "pockobook_select", callback = function() self:startSelecting(row) end },
    }
end

-- The screen's search: only the notes that have the text
function BookNotes:matches(row)
    if not Notes.matches(self, row) then return false end
    local query = self.screen and self.screen.query
    return not query or QuotesDb.matches(row.item, query, lower)
end

function BookNotes:paintEmpty(bb)
    if self.screen.query then return ScrollList.paintEmpty(self, bb, _("No notes found.")) end
    return Notes.paintEmpty(self, bb)
end

-- The header's buttons: the search before the list's own; selecting, the circles for all
function BookNotes:headerButtons()
    if self.selecting then
        return { { id = "all", icon = "pockobook_select_all", inverted = self:allSelected() } }
    end
    local buttons = Notes.headerButtons(self)
    table.insert(buttons, 1, { id = "search", icon = "search", inverted = self.screen.query ~= nil })
    return buttons
end

function BookNotes:onHeaderButton(id, rect)
    if id == "search" then return self.screen:search() end
    if id == "all" then
        local all = not self:allSelected()
        self.selecting = {}
        for _i, row in ipairs(self.rows) do
            if all and row.item then self.selecting[row.item] = true end
        end
        return self.screen:redraw()
    end
    return Notes.onHeaderButton(self, id, rect)
end

-- Selecting several notes: self.selecting has the selected ones, by their tables

function BookNotes:startSelecting(row)
    self.selecting = { [row.item] = true }
    self.screen:redraw()
end

function BookNotes:stopSelecting()
    self.selecting = nil
    self.screen:redraw()
end

-- The selected notes, among those listed, in the list's order
function BookNotes:selected()
    local items = {}
    for _i, row in ipairs(self.rows) do
        if row.item and self.selecting[row.item] then items[#items + 1] = row.item end
    end
    return items
end

function BookNotes:allSelected()
    local some = false
    for _i, row in ipairs(self.rows) do
        if row.item then
            if not self.selecting[row.item] then return false end
            some = true
        end
    end
    return some
end

-- A word's row: the arrow and the dictionary's icon where a note's page is, the arrow in
-- bold while pressed, as a page. Selecting: a circle over the row's arrow, ticked on a
-- selected note
function BookNotes:paintRow(bb, row, ry)
    Notes.paintRow(self, bb, row, ry)
    if row.item and row.item.vocab and row.page_rect then
        local at = row.page_rect
        local icon, icon_w, icon_h = dictionaryIcon()
        if icon then icon:paintTo(bb, at.x + at.w - icon_w, at.y + math.floor((at.h - icon_h) / 2)) end
        local pressed = self.pressed and self.pressed.row == row and self.pressed.part == "page"
        Draw.text(bb, "→", Theme.facePoints(8, pressed),
            Geom:new{ x = at.x, y = at.y, w = at.w - icon_w - dp(4), h = at.h }, "right")
    end
    if not self.selecting or row.header then return end
    local m = self.m
    -- (not over the pressed frame's left side, three pixels wide)
    local area = Geom:new{ x = self.body.x + m.arrow_x + 3, y = ry, w = m.arrow_w - 3, h = m.header_h - Theme.line }
    Draw.fill(bb, area.x, area.y, area.w, area.h, Theme.WHITE)
    Draw.icon(bb, self.selecting[row.item] and "pockobook_check_on" or "pockobook_check_off", area)
end

-- Selecting: the button along the bottom deletes, a tap on a row selects it or not
function BookNotes:buttonText()
    if not self.selecting then return Notes.buttonText(self) end
    local n = #self:selected()
    return n > 0 and T(_("Delete (%1)"), n) or _("Delete")
end

-- A tap on the arrow and the dictionary's icon of a word's row: the dictionary (the rest
-- of the row opens and closes it, as any other's)
function BookNotes:wordAt(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return nil end
    local button = self:buttonRect()
    if (button and pos:intersectWith(button)) or self:pagerAt(pos) then return nil end
    local row, r = self:rowAt(pos)
    if not (row and row.item and row.item.vocab and row.page_rect) then return nil end
    if pos.y >= r.y + self.m.header_h or not pos:intersectWith(row.page_rect) then return nil end
    return Overlay.tapOnly(Overlay.control(self, "pressed", { row = row, part = "page" }, row.page_rect, function()
        self:lookUp(row)
    end))
end

function BookNotes:controlAt(pos)
    if not self.selecting then return self:wordAt(pos) or Notes.controlAt(self, pos) end
    if self.scroll.dragging or not pos:intersectWith(self.body) then return nil end
    local c = self:buttonAt(pos, function() self:deleteSelected() end) or self:pagerAt(pos)
    if c then return c end
    local row, r = self:rowAt(pos)
    if not row or row.header then return nil end
    return Overlay.tapOnly(Overlay.control(self, "pressed", { row = row, part = "row" }, r, function()
        self.selecting[row.item] = not self.selecting[row.item] or nil
        self.screen:redraw() -- the header's count too
    end))
end

function BookNotes:onHold(pos)
    if self.selecting then return end
    return Notes.onHold(self, pos)
end

function BookNotes:deleteSelected()
    local items = self:selected()
    local n = #items
    if n == 0 then return end
    PbMessage.question{
        text = T(N_("Delete the selected note?", "Delete the %1 selected notes?", n), n),
        no_text = _("Cancel"), yes_text = _("OK"),
        on_yes = function()
            self.selecting = nil
            self.screen:deleteNotes(self.book, items)
        end,
    }
end

function BookNotes:lookUp(row)
    self.screen:lookUp(self.book, row.item)
end

function BookNotes:delete(row)
    PbMessage.question{
        text = row.item.vocab and _("Delete this word from the vocabulary?") or _("Delete this note?"),
        no_text = _("Cancel"), yes_text = _("OK"),
        on_yes = function() self.screen:deleteNotes(self.book, { row.item }) end,
    }
end

function BookNotes:goTo(row)
    self.screen:openBook(self.book, row.item)
end

-- The screen ---------------------------------------------------------------------------------

local QuotesScreen = Contents:extend{
    name = "pockobook_quotes",
    -- The book whose notes are shown; nil on the list of books
    book = nil,
}

-- The one on the screen, if any
local shown

function QuotesScreen:init()
    self.covers_fullscreen = true
    AppScreen.settle(function(mode) self:turnTo(mode) end)
    self.status_bar = StatusBar:new{ width = Screen:getWidth(), owner = self }
    self:keys{ Close = "Back" }
    if self.key_events then self.key_events.OpenPanel = { { "Menu" } } end
    self.open_panel = function() self:onOpenPanel() end
    AppScreen.keyboard()
    self:load()
    self.books_list = self:booksList()
    self.list = self.books_list
    self.list.screen = self
    self:layout()
    self:checkWifiSwitch()
end

-- The books with notes as they are now (quotesdb.lua); none if they can't be read
function QuotesScreen:load()
    local ok, books = pcall(function()
        self.env = QuotesDb.env()
        return QuotesDb.load(self.env)
    end)
    if not ok then
        logger.warn("PocKoBook quotes: the notes weren't read:", books)
        books = {}
    end
    -- Sorted by chapter, the vocabulary's words are under a heading of their own
    for _i, book in ipairs(books) do
        for _j, item in ipairs(book.notes) do
            if item.vocab then item.chapter = _("Vocabulary") end
        end
    end
    self.books = books
    if not self.covers then
        self.covers = CoverThumbs:new{ w = dp(BOOK.cover_w), h = dp(BOOK.cover_h), on_ready = function()
            -- Covers made after the list was drawn: drawn again, if it's still the one shown
            if shown == self and not self.book then self:redraw(self.body) end
        end }
    end
    local wanted = {}
    for i, book in ipairs(books) do
        book.cover = { md5 = book.md5, file = book.exists and book.file or nil, title = book.title }
        wanted[i] = book.cover
    end
    self.covers:setBooks(wanted)
end

-- The status bar's handle, a swipe down from the top and the Menu key: the PocketBook's panel
function QuotesScreen:onOpenPanel()
    return AppScreen.openPanel(function() return shown == self end)
end

function QuotesScreen:checkWifiSwitch()
    AppScreen.checkWifiSwitch(self, function() return shown == self end)
end

-- The header's way out: a house on the list of books, from where it leads to the home
-- screen; the chevron in a book, back to the books (the user's, 2026-12-17, as in News)
function QuotesScreen:paintBack(bb)
    local icon = self.book and "back" or "home"
    Draw.icon(bb, self.pressed_back and icon .. "_inv" or icon, self.back_rect)
end

function QuotesScreen:headerTitle()
    if not self.book then return NAME:upper() end
    if self.list.selecting then return T(_("Select notes (%1)"), #self.list:selected()):upper() end
    return self.book.title:upper()
end

-- The search ---------------------------------------------------------------------------------

--- The header's magnifier: asks for the text to look for; with a search on, ends it.
function QuotesScreen:search()
    if self.query then return self:setQuery(nil) end
    InputBar.search{ on_enter = function(text) self:setQuery(text) end }
end

--- Looks for a text in the notes (nil or blank: for none), and shows the list from its top.
function QuotesScreen:setQuery(text)
    text = text and text:match("^%s*(.-)%s*$") or ""
    self.query = text ~= "" and lower(text) or nil
    for _i, list in ipairs{ self.books_list, self.list } do
        if list.scroll then list.scroll.offset = 0 end
    end
    self:layout()
    self:redraw()
end

-- The books to list: all, or with a search on those with notes that have the text, each
-- with how many (book.found)
function QuotesScreen:foundBooks()
    local query = self.query
    local found = {}
    for _i, book in ipairs(self.books) do
        book.found = nil
        if query then
            local n = 0
            for _j, item in ipairs(book.notes) do
                if QuotesDb.matches(item, query, lower) then n = n + 1 end
            end
            book.found = n
        end
        if not query or book.found > 0 then found[#found + 1] = book end
    end
    return found
end

-- The list of books ---------------------------------------------------------------------------

local BOOK_SORTS = {
    { "recent", _("Most recent first") },
    { "title", _("By title: A→Z") },
    { "author", _("By author: A→Z") },
    { "count", _("By number of notes") },
}

local function sorted(books)
    local mode = setting("books_sort") or "recent"
    local rows = {}
    for i, book in ipairs(books) do
        rows[i] = book
        book.order = i
    end
    local function byTitle(a, b)
        local ta, tb = a.title:lower(), b.title:lower()
        if ta ~= tb then return ta < tb end
        return a.order < b.order
    end
    local cmp = byTitle
    if mode == "recent" then
        cmp = function(a, b)
            if a.latest ~= b.latest then return a.latest > b.latest end
            return byTitle(a, b)
        end
    elseif mode == "author" then
        cmp = function(a, b)
            local aa, ab = a.authors:lower(), b.authors:lower()
            if aa ~= ab then return aa < ab end
            return byTitle(a, b)
        end
    elseif mode == "count" then
        cmp = function(a, b)
            if #a.notes ~= #b.notes then return #a.notes > #b.notes end
            return byTitle(a, b)
        end
    end
    table.sort(rows, cmp)
    return rows
end

-- A book's row's text on its line: base is how far down the line is (BOOK)
local function rowText(text, face, base)
    local widget = TextWidget:new{ text = text, face = face }
    return { widget = widget, y = dp(base) - widget:getBaseline() }
end

-- One line of a book's row at x, y, no wider than w: a longer one fades out at its end
-- (cut_to: where the row's space for it ends)
local function paintLine(bb, widget, x, y, w, cut_to)
    local size = widget:getSize()
    widget:paintTo(bb, x, y)
    if size.w > w then
        Draw.fill(bb, x + w, y, cut_to - (x + w), size.h, Theme.WHITE)
        local fade = math.min(dp(FADE), w)
        Draw.fadeColumns(bb, x + w - fade, y, fade, size.h, true)
    end
end

function QuotesScreen:booksList()
    local list
    list = RowList:new{
        row_dp = BOOK.row,
        side_dp = SIDE,
        rows = function()
            list.empty.header = self.query and _("No notes found.") or _("There are no notes yet.")
            return sorted(self:foundBooks())
        end,
        empty = {},
        paintRow = function(bb, book, r, pressed)
            local body_h = r.h - Theme.line
            self.covers:paint(bb, book.cover, dp(BOOK.cover_x), r.y + dp(BOOK.cover_y))
            -- How many notes, in bold at the right
            local n = book.found or #book.notes
            local count = T(N_("%1 note", "%1 notes", n), n)
            local bold = Theme.face("body", true)
            local count_w = Draw.textWidth(count, bold)
            local count_x = r.w - dp(37) - count_w
            -- The title in bold, the author and how far it's been read (said only of a book
            -- begun, as the library does), each on its own line whichever of them there are
            local x = dp(BOOK.text_x)
            local w = count_x - dp(16) - x
            local small = dp(BOOK.small)
            local lines = { rowText(book.title, Theme.facePixels(dp(BOOK.title), true), BOOK.title_y) }
            if book.authors ~= "" then
                lines[#lines + 1] = rowText(book.authors, Theme.facePixels(small), BOOK.author_y)
            end
            local read = math.floor((book.percent or 0) * 100 + 0.5)
            if read > 0 then
                lines[#lines + 1] = rowText(T(_("%1% read"), read),
                    Theme.faceItalic(small * 72 / (160 * Theme.dp_scale)), BOOK.read_y)
            end
            for _i, line in ipairs(lines) do
                paintLine(bb, line.widget, x, r.y + line.y, w, r.w)
                line.widget:free()
            end
            Draw.text(bb, count, bold, Geom:new{ x = count_x, y = r.y, w = count_w, h = body_h }, "right")
            if pressed then
                bb:paintBorder(dp(SIDE), r.y, r.w - 2 * dp(SIDE), body_h, FRAME, Theme.BLACK)
            end
        end,
        select = function(book) self:showBook(book) end,
        -- A long press: the firmware's menu beside the row
        hold = function(book, rect, done)
            Choice:new{
                row = rect,
                choices = {
                    { text = _("Open book"), icon = "pockobook_open_book", callback = function()
                        done()
                        self:openBook(book)
                    end },
                    { text = _("Delete notes"), icon = "trash", callback = function()
                        done()
                        self:askDeleteAll(book)
                    end },
                },
                on_cancel = done,
            }:show()
        end,
    }
    -- The covers: refreshed dithered (Contents:layout); those missing are asked for once the
    -- rows in sight are drawn
    list.hasPicture = function() return #self.books > 0 end
    list.paintTo = function(this, bb)
        RowList.paintTo(this, bb)
        self.covers:ask()
    end
    -- The header's search, and its sort, as the notes' (notes.lua)
    list.headerButtons = function()
        return {
            { id = "search", icon = "search", inverted = self.query ~= nil },
            { id = "sort", icon = "bookstore_change_sort_order", inverted = list.popup_open },
        }
    end
    list.onHeaderButton = function(_list, id, rect)
        if id == "search" then return self:search() end
        local function closed()
            list.popup_open = nil
            self:redraw(rect)
        end
        list.popup_open = true
        list.scroll:cancel()
        self:redraw(rect)
        local choices = {}
        local mode = setting("books_sort") or "recent"
        for _i, sort in ipairs(BOOK_SORTS) do
            table.insert(choices, { text = sort[2], checked = sort[1] == mode, callback = function()
                closed()
                keep("books_sort", sort[1])
                list.scroll.offset = 0
                list:refresh()
            end })
        end
        FilterPopup:new{ choices = choices, plain = true, below = rect, on_cancel = closed }:show()
    end
    return list
end

-- From one list to the other -------------------------------------------------------------------

function QuotesScreen:closeSizePanel()
    if self.size_panel then
        self.size_panel.list:setTextSize(nil)
        self.size_panel = nil
    end
end

function QuotesScreen:setList(list, book)
    self:closeSizePanel()
    local old = self.list
    old:cancel()
    if old ~= self.books_list and old.free then old:free() end
    self.book, self.list = book, list
    list.screen = self
    if list.onShown then list:onShown() end
    self:layout()
    self:redraw()
end

function QuotesScreen:showBook(book)
    self:setList(BookNotes:new{
        -- What the reader's list asks of an open book: its notes
        ui = { annotation = { annotations = book.notes }, bookmark = true },
        book = book,
    }, book)
end

function QuotesScreen:showBooks()
    self:setList(self.books_list, nil)
end

-- Back, on a book's notes: to the books (selecting: out of the selection). On the books:
-- the app goes behind
function QuotesScreen:onClose()
    if self.book and self.list.selecting then
        self.list:stopSelecting()
    elseif self.book then
        self:showBooks()
    else
        self:closeSizePanel()
        self:leave()
    end
    return true
end

--- Leaves for the PocketBook's home screen, the app still running behind. On a firmware
--- that can't do that, the app ends.
function QuotesScreen:leave()
    if not AppScreen.goBehind() then QuotesScreen.close() end
end

-- What the lists do ----------------------------------------------------------------------------

--- Has the firmware open a book, at a note of it if one is given.
function QuotesScreen:openBook(book, item)
    if not book.exists then
        PbMessage.info{ text = _("The book isn't on the reader any more.") }
        return
    end
    os.remove(QuotesDb.GOTO)
    if item then QuotesDb.writeGoto(book.file, item.page) end
    if not AppScreen.openBook(book.file) then
        os.remove(QuotesDb.GOTO)
        PbMessage.info{ text = _("The book couldn't be opened.") }
    end
end

--- KOReader's dictionary window on a word of the vocabulary, with the dictionaries chosen
--- for its book (the book's settings, read as they are now).
function QuotesScreen:lookUp(book, item)
    local ok, err = pcall(function()
        local settings = book.sidecar and self.env.read(book.sidecar) or nil
        AppScreen.dictionary(settings):onLookupWord(item.word, true)
    end)
    if not ok then
        logger.warn("PocKoBook quotes: the dictionary didn't open:", err)
        PbMessage.info{ text = _("The dictionary couldn't be opened.") }
    end
end

--- Deletes notes of a book (quotesdb.lua), and shows the lists without them.
function QuotesScreen:deleteNotes(book, items)
    local ok, done = pcall(QuotesDb.delete, self.env, book, items)
    if not ok then logger.warn("PocKoBook quotes: deleting failed:", done) end
    self:reload()
    if not (ok and done) then PbMessage.info{ text = _("The notes couldn't be deleted.") } end
end

function QuotesScreen:askDeleteAll(book)
    local n = #book.notes
    PbMessage.question{
        text = T(N_("Delete this book's note?", "Delete this book's %1 notes?", n), n),
        no_text = _("Cancel"), yes_text = _("OK"),
        on_yes = function() self:deleteNotes(book, book.notes) end,
    }
end

--- Reads the notes again and draws the list shown: the same book's, if it still has notes,
--- with the rows that were open still open.
function QuotesScreen:reload(mode)
    local book, list = self.book, self.list
    self:load()
    if book then
        local again
        for _i, other in ipairs(self.books) do
            if other.key == book.key then again = other end
        end
        if not again then return self:showBooks() end
        -- The notes are other tables now: the open rows are found again by what they are
        local open = {}
        for _i, item in ipairs(again.notes) do
            for old in pairs(list.open) do
                if QuotesDb.same(old, item) then open[item] = true end
            end
        end
        list.open, list.book = open, again
        -- (a selection was of the old tables: it ends)
        list.selecting = nil
        list.ui.annotation.annotations = again.notes
        self.book = again
    end
    self:layout()
    self:redraw(self.dimen, mode)
end

-- A turn of the device --------------------------------------------------------------------
-- The screen turns every way with the device and is laid out again for its new shape (the
-- user, 2026-12-10, having seen it open on its side by a fault and found it good). The
-- sensor's turns come through AppScreen.settle, whatever window is on top.

--- The way up to take (KOReader's Screen.DEVICE_ROTATED_...).
function QuotesScreen:turnTo(mode)
    self.turn_wanted = mode
    self:takeTurn()
end

-- Takes the turn asked for. Upside down from upright, or between the two sides, the screen
-- keeps its shape: turned at once, with what is over it. Onto a side or back the shape
-- changes, and a window over the page (a menu, the search's bar and keyboard, the
-- dictionary's) is laid out for the shape as it is: the turn waits for it to close
-- (paintTo).
function QuotesScreen:takeTurn()
    local mode = self.turn_wanted
    if mode == nil or shown ~= self then return end
    local now = Screen:getRotationMode()
    if mode == now then
        self.turn_wanted = nil
        return
    end
    local reshaped = mode % 2 ~= now % 2
    if reshaped and UIManager:getTopmostVisibleWidget() ~= self then return end
    self.turn_wanted = nil
    LightDrag.cancel()
    Screen:setRotationMode(mode)
    if reshaped then
        self:letGoTouch()
        Theme.reset()
        self.list:cancel()
        self:layout()
    end
    UIManager:setDirty("all", "full")
end

function QuotesScreen:paintTo(bb, x, y)
    Contents.paintTo(self, bb, x, y)
    -- A turn that waited for a window over the page: this is drawn again as that closes
    if self.turn_wanted ~= nil and not self.turn_asked then
        self.turn_asked = true
        UIManager:nextTick(function()
            self.turn_asked = nil
            self:takeTurn()
        end)
    end
end

-- Anything else that asks for a turn (KOReader's own events) is taken and dropped
function QuotesScreen:onSetRotationMode()
    return true
end
QuotesScreen.onSwapRotation = QuotesScreen.onSetRotationMode
QuotesScreen.onIterateRotation = QuotesScreen.onSetRotationMode
QuotesScreen.onInvertRotation = QuotesScreen.onSetRotationMode

-- Behind: the status bar's icons aren't looked at every few seconds meanwhile
function QuotesScreen:onSuspend()
    StatusBar.pause()
    AppScreen.behind()
end

-- Back in front: what KOReader has written meanwhile is read anew. Without the screen's
-- flash: the firmware has just shown the page with one of its own (statsscreen.lua)
function QuotesScreen:onResume()
    AppScreen.front()
    AppScreen.stopNightWatch()
    AppScreen.readSettings()
    self:reload("ui")
    self:checkWifiSwitch()
end

--- A drag of the list that turned out to be a diagonal swipe: the list back where it was
--- (appgestures.lua, which then draws the whole screen).
function QuotesScreen:undoDrag()
    local scroll = self.list.scroll
    local dragging = scroll and scroll.dragging
    if not dragging then return end
    scroll:cancel()
    scroll.offset = dragging.from
end

-- The light along the edges, and the full refresh
AppGestures.add(QuotesScreen)

--- Shows the screen, unless it's shown already. Returns it.
function QuotesScreen.open()
    if shown then return shown end
    shown = QuotesScreen:new{}
    UIManager:show(shown, "ui")
    return shown
end

--- Closes the screen: with nothing else shown, the app ends.
function QuotesScreen.close()
    local screen = shown
    if not screen then return end
    shown = nil
    LightDrag.cancel()
    screen:letGoTouch()
    screen.size_panel = nil
    screen.list:cancel()
    if screen.list.free then screen.list:free() end
    screen.covers:free()
    AppScreen.stopNightWatch()
    UIManager:close(screen, "ui")
end

return QuotesScreen
