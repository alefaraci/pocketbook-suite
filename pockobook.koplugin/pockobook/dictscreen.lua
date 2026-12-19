--[[--
PocKoBook: the Dictionaries screen, from the reader menu's Dictionary button.

KOReader's vocabulary builder and its dictionary lookup history (the user's, 2026-12-09),
on a screen made as the plugin's Contents screen is (contents.lua), and so as the
firmware's: full screen, the system status bar, a header with back, DICTIONARY and, at
its right, a filter; then the list the filter chooses (the user, 2026-12-14; until then two
tabs sharing the width under the header, Personal vocabulary and History):

- Book: the vocabulary's words that came from the open book, newest first, each with the
  day it was added. The screen opens on it;
- All books: all of the vocabulary's words, the same way;
- History: the words looked up in the dictionaries, newest first, each with the day and
  time.

The filter is the notes' (filterpopup.lua, as in the app Quotes): the header's icon is the
firmware's filter, the same whatever is chosen, white on black while its popup is open; the
popup has a row a list, with its icon, its name and how many words it has. The icons: an
open book, the plugin's own; the firmware's Library's; the firmware's clock, as the app
Stats has.

A row: the firmware's dictionary icon, the word with a capital first letter (looked up as
it is), and at the right its day and, small after it, the icon of the list it's in.

The lists scroll with the finger alone, without page buttons, as Book info does
(rowlist.lua's no_pager). A tap on a word looks it up in the dictionaries, in KOReader's
own window over this screen; when that closes the list is read again, a lookup being
itself noted in the history.

A long press on a word opens the firmware's menu beside it, as on a word in the app Quotes
(the user, 2026-12-17): Dictionary, as the tap; Open book, for a word of a book that isn't
the open one; Delete word (in the history, the lookup); Select multiple…. Selecting, a tap on
a row selects it or not, a circle in place of the row's icon; the header counts them, with
the circles for all in place of the filter; Delete is along the bottom; back ends it.

Both lists are read each time one is shown (dictlists.lua). Words get into the vocabulary
from KOReader's dictionary window, by its "Add to vocabulary builder" button or by themselves
at every lookup, as its plugin is set; they're taken out of it here or by the window's button
(dictlite.lua), and reviewed in the plugin's own screen (top menu, Search, Vocabulary
builder). The history is kept unless turned off in KOReader's Dictionary settings, where it's
also cleaned. KOReader has it in memory and writes it itself: a lookup is taken out through
its own list.

(The first make of it, the same day, was a window as KOReader's for a full Wikipedia
article, with the tabs as its two bottom buttons and KOReader's paged list: the user had
it changed for this, for the look of the plugin's other screens.)
]]

local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local N_ = _.ngettext
local Screen = Device.screen

local Choice = require("pockobook/choice")
local DictLists = require("pockobook/dictlists")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local FilterPopup = require("pockobook/filterpopup")
local Overlay = require("pockobook/overlay")
local PbMessage = require("pockobook/pbmessage")
local RowList = require("pockobook/rowlist")
local StatusBar = require("pockobook/statusbar")
local Theme = require("pockobook/theme")
local Vocabulary = require("pockobook/vocabulary")

local dp, fd = Theme.dp, Theme.fromDesign

local SIDE = 18     -- the rows' inset, as the Contents screen's
-- The header's filter; a row's icon; how much of its size the small one after the day is
-- (as the dictionary's beside a word in the app Quotes: quotesscreen.lua)
local FILTER_ICON, ROW_ICON, SMALL = "empik_filter", "desktop_app_dictionary", 0.6

-- A word with its first letter a capital: ASCII, and the accented letters of Latin-1
local function capitalized(word)
    local first, second = word:byte(1, 2)
    if not first then return word end
    if first >= 97 and first <= 122 then return word:sub(1, 1):upper() .. word:sub(2) end
    if first == 0xC3 and second and second >= 0xA0 and second <= 0xBE and second ~= 0xB7 then
        return "\195" .. string.char(second - 0x20) .. word:sub(3)
    end
    return word
end
local FRAME = 6     -- a pressed row's frame, as there

local DictScreen = Overlay:extend{
    name = "pockobook_dictionaries",
    ui = nil,
    -- The list shown: "book", "all" or "history"
    filter = "book",
    -- Opens the system panel, from the status bar's handle
    open_panel = nil,
}

-- The lists, in the filter's order, each with its name and its icon
DictScreen.FILTERS = { "book", "all", "history" }
local KINDS = {
    book = { title = _("Book"), icon = "pockobook_open_book" },
    all = { title = _("All books"), icon = "desktop_app_library" },
    history = { title = _("History"), icon = "time" },
}

-- KOReader's own list of the lookups, which its dictionary keeps to itself (LuaData, a local
-- of readerdictionary.lua that its init uses); nil if it can't be had
local function lookupHistory()
    local init = require("apps/reader/modules/readerdictionary").init
    for i = 1, 60 do
        local name, value = debug.getupvalue(init, i)
        if not name then return nil end
        if name == "lookup_history" then return type(value) == "table" and value or nil end
    end
end

-- Lookups taken out of the history, KOReader's way: true if done
local function forget(entries)
    local history = lookupHistory()
    local list = history and history:readSetting("lookup_history")
    if type(list) ~= "table" then return false end
    for _i, entry in ipairs(entries) do
        for place = #list, 1, -1 do
            local lookup = list[place]
            if lookup.word == entry.word and tonumber(lookup.time) == entry.time then
                table.remove(list, place)
                break
            end
        end
    end
    if #list == 0 then history:reset{} else history:flush() end
    return true
end

-- What a row is known by while selecting: the list is made anew at each reading
local function keyOf(entry)
    return entry.word .. "\0" .. tostring(entry.time)
end

function DictScreen:init()
    self.covers_fullscreen = true
    self.status_bar = StatusBar:new{ width = Screen:getWidth(), owner = self }
    self:keys{ Back = "Back" }
    self.lists = {}
    for _i, kind in ipairs(DictScreen.FILTERS) do
        self.lists[kind] = self:wordList(kind)
        self.lists[kind].screen = self
    end
    if not self.lists[self.filter] then self.filter = "book" end
    self.list = self.lists[self.filter]
    self:layout()
end

-- The open book's title as the vocabulary builder notes it with a word (its doc_props'
-- display_title)
function DictScreen:bookTitle()
    local props = self.ui and self.ui.doc_props
    return type(props) == "table" and props.display_title or nil
end

-- A list's words, newest first: { word, book, time } each. The history's lookups, or the
-- vocabulary's words, all of them or those of the open book.
function DictScreen:entries(kind)
    local ok, entries = pcall(function()
        if kind == "history" then
            return DictLists.history(DataStorage:getSettingsDir() .. "/lookup_history.lua")
        end
        local words = DictLists.vocabulary(Vocabulary.ask)
        if kind ~= "book" then return words end
        local title, mine = self:bookTitle(), {}
        for _i, entry in ipairs(words) do
            if title ~= nil and entry.book == title then mine[#mine + 1] = entry end
        end
        return mine
    end)
    if not ok then
        logger.warn("PocKoBook: the Dictionaries screen's list wasn't read:", entries)
        return {}
    end
    return entries
end

-- A list: its words, a row each
function DictScreen:wordList(kind)
    local history = kind == "history"
    local list
    list = RowList:new{
        no_pager = true,
        rows = function()
            local rows = {}
            for i, entry in ipairs(self:entries(kind)) do
                rows[i] = { word = entry.word, when = DictLists.when(entry, history), entry = entry }
            end
            return rows
        end,
        empty = { header = history and _("No lookups yet") or _("No words yet") },
        paintRow = function(bb, row, r, pressed)
            local side = dp(SIDE)
            local body_h = r.h - Theme.line
            local icon = Theme.icon_size
            -- At the right: the list's icon, small, level with the middle of the line; before
            -- it when, smaller than the word
            local small = math.floor(icon * SMALL)
            local right = r.w - side - dp(12) - small
            Draw.iconScaled(bb, KINDS[kind].icon, Geom:new{ x = right, y = r.y, w = small, h = body_h }, SMALL)
            right = right - dp(10)
            local when_face = Theme.face("body_small")
            local when_w = row.when ~= "" and Draw.textWidth(row.when, when_face) or 0
            if when_w > 0 then
                Draw.text(bb, row.when, when_face, Geom:new{ x = right - when_w, y = r.y, w = when_w, h = body_h }, "right")
            end
            -- At the left: the dictionary's icon, then the word as far as when
            local x = side + dp(6)
            local mark = ROW_ICON
            if self.selecting then
                mark = self.selecting[keyOf(row.entry)] and "pockobook_check_on" or "pockobook_check_off"
            end
            Draw.icon(bb, mark, Geom:new{ x = x, y = r.y, w = icon, h = body_h })
            x = x + icon + dp(10)
            Draw.text(bb, capitalized(row.word), Theme.face("body"), Geom:new{ x = x, y = r.y, w = right - when_w - dp(8) - x, h = body_h }, "left")
            if pressed then
                bb:paintBorder(side, r.y, r.w - 2 * side, body_h, FRAME, Theme.BLACK)
            end
        end,
        select = function(row)
            if not self.selecting then return self:lookUp(row.word, list) end
            local key = keyOf(row.entry)
            self.selecting[key] = not self.selecting[key] or nil
            self:redraw() -- the header's count too
        end,
        hold = function(row, rect, done)
            if self.selecting then return done() end
            Choice:new{ row = rect, choices = self:rowChoices(row, list, done), on_cancel = done }:show()
        end,
        -- Selecting: the button along the bottom, which deletes
        button = function()
            if not self.selecting then return nil end
            local n = #self:selected()
            return n > 0 and T(_("Delete (%1)"), n) or _("Delete")
        end,
        press_button = function() self:deleteSelected() end,
    }
    return list
end

function DictScreen:layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self:listen{ "tap", "hold", "pan", "pan_release", "swipe", "hold_pan", "hold_release" }
    if self.status_bar.width ~= w then self.status_bar = StatusBar:new{ width = w, owner = self } end
    -- The header, as the Contents screen's, the filter at its right as the notes' buttons
    local icon = Theme.icon_size
    local header_y = Theme.status_bar_height + Theme.line
    self.header = Geom:new{ x = 0, y = header_y, w = w, h = Theme.status_bar_height_panel }
    self.back_rect = Theme.headerIconRect(dp(10), header_y)
    self.filter_rect = Geom:new{ x = w - fd(20) - icon, y = header_y + math.floor((self.header.h - icon) / 2), w = icon, h = icon }
    self.header_line_y = header_y + self.header.h - Theme.line
    -- The list, from the header's line down
    local body_y = self.header_line_y + Theme.line
    self.body = Geom:new{ x = 0, y = body_y, w = w, h = h - body_y }
    self.list:layout(self.body)
end

function DictScreen:paintTo(bb, _x, _y)
    local w = self.dimen.w
    self.list:paintTo(bb)

    -- Over the list's rows scrolled up past its top: the status bar and the header
    self.status_bar:paintTo(bb, 0, 0)
    local header = self.header
    Draw.fill(bb, 0, header.y, w, self.body.y - header.y, Theme.WHITE)
    Draw.icon(bb, self.pressed_back and "back_inv" or "back", self.back_rect)
    local title = self.selecting and T(_("Select words (%1)"), #self:selected()) or _("Dictionary")
    Draw.text(bb, title:upper(), Theme.face("body"),
        Geom:new{ x = 0, y = header.y, w = w, h = header.h - Theme.line })
    -- The filter: the same icon whatever is chosen (the user, 2026-12-14; until then the
    -- chosen list's), white on black while pressed or its popup is open
    -- Selecting, the circles for all in its place, white on black with all selected
    local at_right, inverted = FILTER_ICON, self.popup_open or self.pressed_filter
    if self.selecting then
        at_right, inverted = "pockobook_select_all", self.pressed_filter or self:allSelected()
    end
    if inverted then
        Draw.iconInvertedCircle(bb, at_right, self.filter_rect)
    else
        Draw.icon(bb, at_right, self.filter_rect)
    end
    Draw.fill(bb, 0, self.header_line_y, w, Theme.line, Theme.BLACK)
end

function DictScreen:show()
    UIManager:show(self, "ui")
end

-- Back, by the chevron or the key: out of the selection first
function DictScreen:back()
    if self.selecting then return self:stopSelecting() end
    return self:onClose()
end
DictScreen.onBack = DictScreen.back

function DictScreen:onClose()
    for _kind, list in pairs(self.lists) do list:cancel() end
    UIManager:close(self, "ui")
    return true
end

-- The screen's shape has changed (a turn of the device: turns.lua)
function DictScreen:onSetDimensions()
    self:letGoTouch()
    for _kind, list in pairs(self.lists) do list:cancel() end
    self:layout()
    self:redraw(self.dimen, "full")
end

-- Another list, read as it's shown
function DictScreen:choose(kind)
    if kind == self.filter or not self.lists[kind] then return end
    self.list:cancel()
    self.filter = kind
    self.list = self.lists[kind]
    self:layout()
    self:redraw()
end

-- The filter's popup under its icon: a row a list, with its icon, its name and how many
-- words it has; the chosen one marked
function DictScreen:openFilter()
    local rect = self.filter_rect
    local function closed()
        self.popup_open = nil
        self:redraw(rect)
    end
    self.popup_open = true
    self.list:cancel() -- a drag begun since the tap ends here, not under the popup
    self:redraw(rect)
    local choices = {}
    for i, kind in ipairs(DictScreen.FILTERS) do
        choices[i] = { text = KINDS[kind].title, icon = KINDS[kind].icon, checked = kind == self.filter,
            count = #self:entries(kind), callback = function()
                closed()
                self:choose(kind)
            end }
    end
    FilterPopup:new{ header = _("Filter by"), choices = choices, below = rect, on_cancel = closed }:show()
end

-- The word looked up in the dictionaries, as from KOReader's own lookup history (the word
-- is as it was looked up or added: not cleaned again). When the dictionary's window
-- closes, the list is read again: the lookup is in the history now.
function DictScreen:lookUp(word, list)
    if not self.ui then return end
    self.ui:handleEvent(Event:new("LookupWord", word, true, nil, nil, nil, function()
        if UIManager:isWidgetShown(self) and self.list == list then list:refresh() end
    end))
end

-- A row's long press --------------------------------------------------------------------

-- done(): the row's frame let go
function DictScreen:rowChoices(row, list, done)
    local entry, history = row.entry, self.filter == "history"
    local choices = {
        { text = _("Dictionary"), icon = ROW_ICON, callback = function()
            done()
            self:lookUp(row.word, list)
        end },
    }
    if entry.book and entry.book ~= self:bookTitle() then
        table.insert(choices, { text = _("Open book"), icon = "pockobook_open_book", callback = function()
            done()
            self:openBook(entry.book)
        end })
    end
    table.insert(choices, { text = history and _("Delete from the history") or _("Delete word"), icon = "trash",
        callback = function()
            done()
            PbMessage.question{
                text = history and _("Delete this lookup from the history?") or _("Delete this word from the vocabulary?"),
                no_text = _("Cancel"), yes_text = _("OK"),
                on_yes = function() self:delete({ entry }) end,
            }
        end })
    table.insert(choices, { text = _("Select multiple…"), icon = "pockobook_select", callback = function()
        done()
        self.list:cancel()
        self.selecting = { [keyOf(entry)] = true }
        self:redraw()
    end })
    return choices
end

-- The book a word came from, opened in KOReader in place of this one
function DictScreen:openBook(title)
    local ok, file = pcall(function()
        local QuotesDb = require("pockobook/quotesdb")
        return QuotesDb.fileOfTitle(QuotesDb.env(), title)
    end)
    if not ok then logger.warn("PocKoBook: a word's book wasn't looked for:", file) end
    if not (ok and file) then
        PbMessage.info{ text = _("The book isn't on the reader any more.") }
        return
    end
    local ui = self.ui
    self:onClose()
    ui:switchDocument(file)
end

-- Words deleted from the vocabulary, or lookups from the history, by the list shown
function DictScreen:delete(entries)
    local ok, done = pcall(function()
        if self.filter == "history" then return forget(entries) end
        local words = {}
        for i, entry in ipairs(entries) do words[i] = entry.word end
        return Vocabulary.delete(words)
    end)
    self.selecting = nil
    self.list:refresh()
    self:redraw()
    if not (ok and done) then
        logger.warn("PocKoBook: the Dictionary's words weren't deleted:", done)
        PbMessage.info{ text = _("The words couldn't be deleted.") }
    end
end

-- The entries selected, in the list's order
function DictScreen:selected()
    local entries = {}
    for _i, row in ipairs(self.list.rows_cache) do
        if self.selecting[keyOf(row.entry)] then entries[#entries + 1] = row.entry end
    end
    return entries
end

function DictScreen:allSelected()
    local all = #self.list.rows_cache
    return all > 0 and #self:selected() == all
end

function DictScreen:selectAll()
    local all = not self:allSelected()
    self.selecting = {}
    for _i, row in ipairs(self.list.rows_cache) do
        if all then self.selecting[keyOf(row.entry)] = true end
    end
    self:redraw()
end

function DictScreen:stopSelecting()
    self.selecting = nil
    self.list:cancel()
    self.list:layout(self.body) -- the room for the button is gone
    self:redraw()
    return true
end

function DictScreen:deleteSelected()
    local entries = self:selected()
    local n = #entries
    if n == 0 then return end
    PbMessage.question{
        text = self.filter == "history"
            and T(N_("Delete the selected lookup?", "Delete the %1 selected lookups?", n), n)
            or T(N_("Delete the selected word?", "Delete the %1 selected words?", n), n),
        no_text = _("Cancel"), yes_text = _("OK"),
        on_yes = function() self:delete(entries) end,
    }
end

-- The pressable controls (Overlay:controlAt): the back chevron, the filter, then the
-- list's rows
function DictScreen:controlAt(pos)
    if pos:intersectWith(self.back_rect) then
        return Overlay.control(self, "pressed_back", true, self.back_rect, function() self:back() end)
    end
    if pos:intersectWith(self.filter_rect) then
        return Overlay.control(self, "pressed_filter", true, self.filter_rect, function()
            if self.selecting then self:selectAll() else self:openFilter() end
        end)
    end
    return self.list:controlAt(pos)
end

function DictScreen:onTap(_, ges)
    local pos = ges.pos
    if pos:intersectWith(self.status_bar:getHandleArea()) then
        if self.open_panel then self.open_panel() end
        return true
    end
    self:tapControl(pos)
    return true
end

function DictScreen:onPan(_, ges)
    self.list:onPan(ges)
    return true
end

function DictScreen:onPanRelease(_, ges)
    self.list:onPanRelease(ges)
    return true
end
DictScreen.onHoldPan = DictScreen.onPan
DictScreen.onHoldRelease = DictScreen.onPanRelease

function DictScreen:onSwipe(_, ges)
    -- A swipe down from the status bar or the header opens the PocketBook's
    -- panel, as a tap on the status bar's handle does
    if Features.panel_swipe and ges.direction == "south" and self.open_panel and ges.pos.y < self.body.y then
        self.open_panel()
        return true
    end
    self.list:onSwipe(ges)
    return true
end

function DictScreen:onHold(_, ges)
    if not self.selecting then self.list:onHold(ges.pos) end
    return true
end

return DictScreen
