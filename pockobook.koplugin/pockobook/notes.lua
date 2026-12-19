--[[--
The Contents screen's notes tab: the book's highlights and notes, as the firmware's reader
lists them. KOReader's highlights are the firmware's markers; a highlight with a note is
its comment.

Layout from the firmware's notes library (/ebrmain/qml/com/pocketbook/notes:
common/TouchNoteView.qml, custom/DefaultNoteView.qml, common/Comment.qml, LocalValues.qml)
and its reader's tabs/NotesTab.qml, checked against the captures (`contents-notes`,
`contents-notes-expanded`):

- A row: the highlight's colour down its left edge, dp(13) wide (colour screens only);
  then, dp(24) in, ▶ (▼ when open), the kind of note's icon and one line of text, faded
  at its end over dp(44); "→ 7", the page, on the right. A dotted line under it.
  Closed, the line is the highlighted text; open, it's the date, a size smaller, and
  the whole text follows, then the note in a rounded box with a pointer.
- The rows start closed. A tap on a row opens or closes it; a tap on its page goes there.
  EXPAND ALL / COLLAPSE ALL between the page buttons.
- It scrolls with the finger, with a scroll bar and the page buttons.

What's under an open row's line is noterows.lua's: the text and the comment.

A long press on a row flashes its pressed frame, then opens the firmware's popup beside it
(`stock-notes-row-menu`), with the firmware's items for its kind (Notes:rowChoices): Add
comment, Edit and Delete comment, Delete note. Rename quote and Select Multiple are left
out (see rowChoices).

The header's filter (NotesFilterPopup.qml, filterpopup.lua): All Notes, Highlights (and,
on colour screens, by colour: All, then KOReader's four) and Comments, each with its
count, the chosen one ticked; the header's icon shows it (empik_filter,
filtered_highlights with the colour's spot, filtered_comment). It starts at All Notes each
time the list is shown, as the firmware's (its Reseter).
Nothing to show: the firmware's message for the filter, under its icon.

The header's sort (NotesComplexSortReceipt.qml), kept between books: by page 1-99 or 99-1,
newest or oldest first, or by chapter: by page, under a heading for each chapter (the shared
controls' SectionHeader: listElementHeight, Heading5 grey in capitals, centred a little
low, its start faded when cut short, a line under it, dp(15) in).

The header's text size (NotesFontSizeSettingsPanel.qml, the `stock-notes-textsize`
capture): Contents' size panel over the header and tabs, its slider one of five sizes
(Notes.TEXT_SIZES), the list following it; ✓ keeps it, × goes back.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local Annotations = require("pockobook/annotations")
local Choice = require("pockobook/choice")
local DragScroll = require("pockobook/dragscroll")
local FilterPopup = require("pockobook/filterpopup")
local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local NoteKinds = require("pockobook/notekinds")
local NoteRows = require("pockobook/noterows")
local ScrollList = require("pockobook/scrolllist")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local MAIN_PT = 8      -- GlobalValues.defaultFontSize: the page, whatever the text size
local FADE = 44        -- appHeaderFadeSize, in dp

local Notes = ScrollList.into({})
Notes.__index = Notes

-- The header's text size (NotesFontSizeSettingsPanel.qml): five sizes, in points from its
-- design pixels (x 72 / 300), for the text and for the line of an open row. The firmware's
-- first is its default. Kept between books, as its SynchronizedSettings are.
Notes.TEXT_SIZE_SETTING = "pockobook_notes_text_size"
Notes.TEXT_SIZES = {
    { main = 7.2, header = 6.24 },
    { main = 7.68, header = 6.72 },
    { main = 8.16, header = 7.2 },
    { main = 9.6, header = 8.64 },
    { main = 11.04, header = 9.6 },
}

function Notes:new(o)
    o = setmetatable(o, self)
    o.open = {}
    return o
end

-- The notes ------------------------------------------------------------------------------

-- The header's sort, kept between books
Notes.SORT_SETTING = "pockobook_notes_sort"
Notes.SORTS = {
    { "page_asc", _("By page: 1-99") },
    { "page_desc", _("By page: 99-1") },
    { "newest", _("Newest first") },
    { "oldest", _("Oldest first") },
    { "chapter", _("By chapter") },
}

-- Where the sort and the text size are kept: KOReader's settings. (The app Quotes, which
-- never writes those, keeps them in a file of its own: quotesscreen.lua.)
function Notes:setting(key)
    return G_reader_settings:readSetting(key)
end

function Notes:keep(key, value)
    G_reader_settings:saveSetting(key, value)
end

function Notes:sortMode()
    return self:setting(Notes.SORT_SETTING) or "page_asc"
end

-- A note's kind (notekinds.lua), nil for what isn't listed
function Notes:kindOf(item)
    return NoteKinds.of(item)
end

-- A note's page as a number: KOReader's own for it, or asked of the book
function Notes:pageOf(item)
    local ui = self.ui
    return item.pageno or (ui.rolling and ui.document:getPageFromXPointer(item.page) or item.page)
end

-- What the filter shows: "all", "highlight" or "comment"; for highlights, a colour or nil
-- for all of them
function Notes:matches(row)
    local f = self.filter or "all"
    if f == "all" then return true end
    if row.kind.group ~= f then return false end
    return not (f == "highlight" and self.filter_color) or row.item.color == self.filter_color
end

function Notes:collectRows()
    local ui = self.ui
    local all = {}
    if ui.annotation and ui.bookmark then
        for i, item in ipairs(ui.annotation.annotations or {}) do
            -- Its kind (notekinds.lua): page bookmarks have none
            local kind = self:kindOf(item)
            if kind then
                table.insert(all, { item = item, kind = kind, pageno = self:pageOf(item), index = i })
            end
        end
    end
    local counts = { all = #all, highlight = 0, comment = 0, colors = {} }
    for _i, row in ipairs(all) do
        local g = row.kind.group
        counts[g] = (counts[g] or 0) + 1
        if g == "highlight" and row.item.color then
            counts.colors[row.item.color] = (counts.colors[row.item.color] or 0) + 1
        end
    end
    self.counts, self.total = counts, #all
    local rows = {}
    for _i, row in ipairs(all) do
        if self:matches(row) then table.insert(rows, row) end
    end
    local mode = self:sortMode()
    local function byPage(a, b)
        if (a.pageno or 0) ~= (b.pageno or 0) then return (a.pageno or 0) < (b.pageno or 0) end
        return a.index < b.index
    end
    local cmp = byPage
    if mode == "page_desc" then
        cmp = function(a, b) return byPage(b, a) end
    elseif mode == "newest" or mode == "oldest" then
        cmp = function(a, b)
            local da, db = a.item.datetime or "", b.item.datetime or ""
            if da == db then return byPage(a, b) end
            if mode == "newest" then return da > db end
            return da < db
        end
    end
    table.sort(rows, cmp)
    -- By chapter: a heading before each chapter's notes
    if mode == "chapter" then
        local with = {}
        local last
        for _i, row in ipairs(rows) do
            local chapter = row.item.chapter or ""
            if chapter ~= last then
                table.insert(with, { header = chapter })
                last = chapter
            end
            table.insert(with, row)
        end
        rows = with
    end
    self.rows = rows
end

--- Called when the tab is shown: the filter starts at All Notes, as the firmware's
function Notes:onShown()
    self.filter, self.filter_color = "all", nil
end

-- "November 25, 2026, 11:57", from KOReader's "2026-11-25 11:57:03"
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August",
    "September", "October", "November", "December" }
local function noteDate(datetime)
    local y, m, d, hh, mm = (datetime or ""):match("^(%d+)-(%d+)-(%d+) (%d+):(%d+)")
    if not y then return datetime or "" end
    return string.format("%s %d, %s, %s:%s", _(MONTHS[tonumber(m)]), tonumber(d), y, hh, mm)
end

function Notes:free()
    for _, row in ipairs(self.rows or {}) do
        if row.item then NoteRows.free(row) end
    end
end

function Notes:metrics()
    local w = self.body.w
    local col_x = dp(24)
    local col_r = w - dp(24) - fd(26)
    local arrow = Icons.widget("desktop_arrow_right")
    local arrow_w = arrow and arrow:getSize().w or dp(25)
    local icon = Icons.widget("note_highlight")
    local icon_w = icon and icon:getSize().w or dp(34)
    local type_x = col_x + arrow_w + fd(12)
    return {
        col_x = col_x, col_r = col_r, arrow_x = col_x, arrow_w = arrow_w,
        type_x = type_x, icon_w = icon_w, text_x = type_x + icon_w,
        header_h = dp(54) + Theme.line,
    }
end

-- A row's height: its line, and when it's open, what shows under it (noterows.lua)
function Notes:rowHeight(row)
    if row.header then return dp(56) end -- listElementHeight
    if not self.open[row.item] then return self.m.header_h end
    return NoteRows.height(self, row)
end

function Notes:layout(body)
    self.body = body
    self:free()
    self:collectRows()
    self.m = self:metrics()
    self:measure()
    if not self.scroll then
        self.scroll = DragScroll:new{
            area = function() return self.body end,
            height = function() return self.content_h end,
            redraw = function(mode) self.screen:redraw(self.body, mode) end,
        }
    end
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
end

function Notes:measure()
    local y = 0
    for _, row in ipairs(self.rows) do
        row.y = y
        row.h = self:rowHeight(row)
        y = y + row.h
    end
    -- Room after the last row for the page buttons, as the firmware's list has
    self.content_h = y + fd(105)
end

--- After a row opens or closes, or all do: measured again, the list where it was.
function Notes:refresh()
    self:measure()
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
    self.screen:redraw(self.body)
end

-- Fades out the end of a line over FADE: lighter column by column, to white
local function fadeEnd(bb, x, y, w, h)
    local f = math.min(dp(FADE), w)
    Draw.fadeColumns(bb, x + w - f, y, f, h, true)
end

-- The firmware colours the notes' bars on colour screens only; elsewhere they're the background
local function inColour()
    return Device:hasColorScreen() and Screen.isColorEnabled and Screen:isColorEnabled()
end

-- A note's colour, or nil
function Notes:barColor(row)
    return self.ui.highlight and self.ui.highlight:getHighlightColor(row.item.color)
end

-- Whether a note shows a colour bar, for dithered refreshes (Contents:layout), as Book
-- info's cover: the colour PocketBooks' saturation boost, as the firmware's colours
function Notes:hasPicture()
    if not inColour() then return false end
    for _, row in ipairs(self.rows or {}) do
        if row.item and self:barColor(row) then return true end
    end
    return false
end

function Notes:paintBar(bb, row, x, y, h)
    if not inColour() then return end
    local color = self:barColor(row)
    if not color then return end
    if Blitbuffer.isColor8(color) then
        Draw.fill(bb, x, y, dp(13), h, color)
    else
        bb:paintRectRGB32(x, y, dp(13), h, Screen.night_mode and color:invert() or color)
    end
end

-- A chapter's heading (the shared controls' SectionHeader)
function Notes:paintHeading(bb, row, ry)
    local b = self.body
    local side = dp(15)
    Draw.fill(bb, b.x, ry, b.w, row.h, Theme.WHITE)
    local face = Theme.facePoints(8.16) -- Heading5
    local text = (row.header ~= "" and row.header or _("Without a chapter")):upper()
    local t = TextWidget:new{ text = text, face = face, fgcolor = Theme.GREY }
    local size = t:getSize()
    local w = b.w - 2 * side
    local ty = ry + math.floor((row.h - size.h) / 2) + fd(10)
    if size.w <= w then
        t:paintTo(bb, b.x + side + math.floor((w - size.w) / 2), ty)
    else
        -- Cut short at its start, which fades in
        t:paintTo(bb, b.x + side + w - size.w, ty)
        Draw.fill(bb, b.x, ry, side, row.h - 1, Theme.WHITE)
        Draw.fadeColumns(bb, b.x + side, ry, math.min(dp(FADE), w), row.h - 1, false)
    end
    t:free()
    Draw.fill(bb, b.x + side, ry + row.h - 1, w, 1, Theme.BLACK)
end

function Notes:paintRow(bb, row, ry)
    if row.header then return self:paintHeading(bb, row, ry) end
    local metrics, b = self.m, self.body
    local x0 = b.x
    local open = self.open[row.item]
    Draw.fill(bb, x0, ry, b.w, row.h, Theme.WHITE)
    self:paintBar(bb, row, x0, ry, row.h)

    local hh = metrics.header_h - Theme.line
    local arrow = open and "desktop_arrow_down_joystick" or "desktop_arrow_right"
    if self.pressed and self.pressed.row == row and self.pressed.part == "arrow" then
        Draw.iconInverted(bb, arrow, Geom:new{ x = x0 + metrics.arrow_x, y = ry, w = metrics.arrow_w, h = hh })
    else
        Draw.icon(bb, arrow, Geom:new{ x = x0 + metrics.arrow_x, y = ry, w = metrics.arrow_w, h = hh })
    end
    Draw.icon(bb, row.kind.list_icon,
        Geom:new{ x = x0 + metrics.type_x, y = ry, w = metrics.icon_w, h = hh })

    -- The page on the right, bold while pressed
    local page_pressed = self.pressed and self.pressed.row == row and self.pressed.part == "page"
    -- (a kind with no page to go to, the app Quotes' words, shows none: what is drawn there
    -- instead, as wide as its page_w, is its list's)
    local page = row.kind.no_page and "" or (row.pageno and ("→ " .. row.pageno) or "→")
    local face = Theme.facePoints(MAIN_PT, page_pressed)
    local pw = math.max(fd(80), Draw.textWidth(page, face), row.kind.page_w or 0)
    row.page_rect = Geom:new{ x = x0 + metrics.col_r - pw, y = ry, w = pw, h = hh }

    -- The line: the text closed, the date open, faded at its end
    local tx = x0 + metrics.text_x
    local tw = row.page_rect.x - fd(22.5) - tx
    local line = open and noteDate(row.item.datetime) or NoteRows.line(row)
    local sizes = Notes.TEXT_SIZES[self:textSize()]
    local lface = Theme.facePoints(open and sizes.header or sizes.main)
    -- The line's widget is the row's until its text or face changes, or the row is freed
    -- (NoteRows.free): made again at every drawing, so at every step of a drag, a line of
    -- up to 400 bytes was shaped twice each time (2026-12-19)
    local t = row.line_widget
    if not t or row.line_drawn ~= line or row.line_face ~= lface then
        if t then t:free() end
        t = TextWidget:new{ text = line, face = lface }
        row.line_widget, row.line_drawn, row.line_face = t, line, lface
    end
    local size = t:getSize()
    -- Clipped to its space rather than cut short with "…": the end fades out
    t:paintTo(bb, tx, ry + math.floor((hh - size.h) / 2))
    -- Cut off where its space ends (it may have run on to the screen's edge)
    Draw.fill(bb, tx + tw, ry, x0 + self.body.w - tx - tw, hh, Theme.WHITE)
    if size.w > tw then fadeEnd(bb, tx, ry, tw, hh) end
    -- The page after the line, which may have run under it
    Draw.text(bb, page, face, row.page_rect, "right")

    if open then NoteRows.paint(self, bb, row, x0, ry) end

    -- The dotted line along the bottom of the row's column
    Draw.dottedLine(bb, x0 + metrics.col_x, ry + row.h - Theme.line, metrics.col_r - metrics.col_x, Theme.BLACK)
    if self.pressed and self.pressed.row == row and self.pressed.part == "row" then
        -- defaultPressedFrameBorderWidth: 3 pixels. The same side margin both
        -- sides (TouchNoteView.qml): only the column stops pixelsFromDesign(26) short
        bb:paintBorder(x0 + metrics.col_x, ry, self.body.w - 2 * metrics.col_x, row.h, 3, Theme.BLACK)
    end
end

-- No notes: the firmware's message; some, but none the filter shows: its message, under
-- its icon (NotesTab.qml's EmptyText)
function Notes:paintEmpty(bb)
    if (self.total or 0) > 0 then
        local f = self.FILTERS[self.filter or "all"]
        return ScrollList.paintEmpty(self, bb, f.empty, f.icon)
    end
    ScrollList.paintEmpty(self, bb, _("There are no notes yet."))
end

function Notes:anyClosed()
    for _, row in ipairs(self.rows) do
        if row.item and not self.open[row.item] then return true end
    end
    return false
end

function Notes:buttonText()
    if #self.rows == 0 then return nil end
    return self:anyClosed() and _("Expand all") or _("Collapse all")
end

-- The first row reaching below y (in the content's coordinates): rows run down in order
function Notes:firstRowBelow(y)
    local rows = self.rows
    local lo, hi = 1, #rows + 1
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if rows[mid].y + rows[mid].h > y then hi = mid else lo = mid + 1 end
    end
    return lo
end

-- The row under pos and its rect on the screen, if any
function Notes:rowAt(pos)
    local row = self.rows[self:firstRowBelow(pos.y - self.body.y + self.scroll.offset)]
    if not row then return nil end
    local r = Geom:new{ x = self.body.x, y = self.body.y - self.scroll.offset + row.y, w = self.body.w, h = row.h }
    if pos:intersectWith(r) then return row, r end
end

function Notes:paintTo(bb)
    local b = self.body
    Draw.fill(bb, b.x, b.y, b.w, b.h, Theme.WHITE)
    if #self.rows == 0 then
        self:paintEmpty(bb)
        return
    end
    -- Only the rows in sight
    local off = self.scroll.offset
    for i = self:firstRowBelow(off), #self.rows do
        local row = self.rows[i]
        if row.y >= off + b.h then break end
        self:paintRow(bb, row, b.y - off + row.y)
    end
    self:paintPager(bb, self.content_h)
    self:paintButton(bb)
end

--- The control under pos (Overlay.control), if any: Expand all / Collapse all, a page
--- button, a note's page (going to it), or the note (opening or closing it); the note's
--- on the tap only.
function Notes:controlAt(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return nil end
    local c = self:buttonAt(pos, function()
        local open = self:anyClosed()
        for _, row in ipairs(self.rows) do
            if row.item then self.open[row.item] = open or nil end
        end
        self:refresh()
    end) or self:pagerAt(pos)
    if c then return c end
    local row, r = self:rowAt(pos)
    if not row or row.header then return nil end
    if row.page_rect and not row.kind.no_page and pos:intersectWith(row.page_rect) and pos.y < r.y + self.m.header_h then
        return Overlay.tapOnly(Overlay.control(self, "pressed", { row = row, part = "page" }, row.page_rect,
            function() self:goTo(row) end))
    end
    local part = pos.x < self.body.x + self.m.type_x and pos.y < r.y + self.m.header_h and "arrow" or "row"
    return Overlay.tapOnly(Overlay.control(self, "pressed", { row = row, part = part }, r, function()
        self.open[row.item] = not self.open[row.item] or nil
        self:refresh()
    end))
end

-- The header's buttons -------------------------------------------------------------------

-- The filter's choices: title, icon in the list, icon in the header, message when empty
Notes.FILTERS = {
    all = { title = _("All Notes"), icon = "note", header = "empik_filter" },
    highlight = { title = _("Highlights"), icon = "marker_tr", header = "filtered_highlights",
        empty = _("There are no highlights in this book yet.") },
    comment = { title = _("Comments"), icon = "synopsis_notes_comment", header = "filtered_comment",
        empty = _("There are no comments in this book yet.") },
}
Notes.FILTER_ORDER = { "all", "highlight", "comment" }

function Notes:colorOf(name)
    local hl = self.ui.highlight
    return hl and hl:getHighlightColor(name) or Theme.BLACK
end

local COLOR_NAMES = { blue = _("Blue"), purple = _("Purple"), yellow = _("Yellow"), green = _("Green") }

-- The text size ---------------------------------------------------------------------------

--- The text size's step, 1 to 5: one being tried in the header's panel, else the kept one.
function Notes:textSize()
    if self.trying_size then return self.trying_size end
    local i = tonumber(self:setting(Notes.TEXT_SIZE_SETTING)) or 1
    return math.max(1, math.min(#Notes.TEXT_SIZES, i))
end

function Notes:mainPt()
    return Notes.TEXT_SIZES[self:textSize()].main
end

--- Shows the list at a step (the panel's slider), the list where it was. keep: kept as the
--- text size from now on (the panel's ✓); nil step: back to the kept one (its ×).
function Notes:setTextSize(step, keep)
    if keep then
        self:keep(Notes.TEXT_SIZE_SETTING, step)
        self.trying_size = nil
    else
        self.trying_size = step
    end
    self:free() -- the rows' text, made again at the size
    if self.body then self:refresh() end
end

--- The header's buttons: filter, sort, text size
function Notes:headerButtons()
    local f = self.FILTERS[self.filter or "all"]
    return {
        { id = "filter", icon = f.header, inverted = self.popup_open == "filter",
          badge = self.filter == "highlight" and self.filter_color and self:colorOf(self.filter_color) or nil },
        { id = "sort", icon = "bookstore_change_sort_order", inverted = self.popup_open == "sort" },
        { id = "font", icon = "font_size" },
    }
end

function Notes:setFilter(filter, color)
    self.filter, self.filter_color = filter, color
    self.scroll.offset = 0
    self:layout(self.body)
    self.screen:redraw()
end

-- The filter popup's choices, each calling closed() before it filters; highlights by
-- colour in a sublist on colour screens
function Notes:filterChoices(closed)
    local choices = {}
    local counts = self.counts or { colors = {} }
    for _i, key in ipairs(self.FILTER_ORDER) do
        local f = self.FILTERS[key]
        local c = { text = f.title, icon = f.icon, count = counts[key] or 0,
                    checked = (self.filter or "all") == key }
        if key == "all" then c.count = self.total or 0 end
        if key == "highlight" then
            if self.filter == "highlight" and self.filter_color then c.badge = self:colorOf(self.filter_color) end
            c.callback = function() closed(); self:setFilter("highlight", nil) end
            if Device:hasColorScreen() then
                -- By colour: all of them, then each
                local swatches = {}
                for _j, name in ipairs(Annotations.COLORS) do table.insert(swatches, self:colorOf(name)) end
                local sub = { { text = _("All"), swatches = swatches, count = counts.highlight,
                                checked = self.filter == "highlight" and not self.filter_color,
                                callback = function() closed(); self:setFilter("highlight", nil) end } }
                for _j, name in ipairs(Annotations.COLORS) do
                    table.insert(sub, { text = COLOR_NAMES[name], swatches = { self:colorOf(name) },
                        count = counts.colors[name] or 0,
                        checked = self.filter == "highlight" and self.filter_color == name,
                        callback = function() closed(); self:setFilter("highlight", name) end })
                end
                c.sublist = sub
            end
        else
            c.callback = function() closed(); self:setFilter(key, nil) end
        end
        table.insert(choices, c)
    end
    return choices
end

function Notes:onHeaderButton(id, rect)
    if id ~= "filter" and id ~= "sort" then return end
    local function closed()
        self.popup_open = nil
        self.screen:redraw(rect)
    end
    self.popup_open = id
    self.scroll:cancel() -- a drag begun since the tap ends here, not under the popup
    self.screen:redraw(rect)
    if id == "filter" then
        FilterPopup:new{ header = _("Filter by"), choices = self:filterChoices(closed), below = rect, on_cancel = closed }:show()
    else
        local choices = {}
        local mode = self:sortMode()
        for _i, sort in ipairs(Notes.SORTS) do
            table.insert(choices, { text = sort[2], checked = sort[1] == mode, callback = function()
                closed()
                self:keep(Notes.SORT_SETTING, sort[1])
                self.scroll.offset = 0
                self:layout(self.body)
                self.screen:redraw()
            end })
        end
        FilterPopup:new{ choices = choices, plain = true, below = rect, on_cancel = closed }:show()
    end
end

-- A long press on a row: the firmware's popup beside it, with Delete note
function Notes:onHold(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return end
    local row, r = self:rowAt(pos)
    if not row or row.header then return end
    -- Kept on the screen: a row taller than the list points at its part in sight
    local top = math.max(r.y, self.body.y)
    local bottom = math.min(r.y + r.h, self.body.y + self.body.h)
    -- The row's pressed frame flashes first, as on a tap (the firmware's)
    self.screen:pressControl(Overlay.control(self, "pressed", { row = row, part = "row" }, r, function()
        -- The finger moved on after the pause: a drag of the list, which goes on
        if self.scroll.dragging then return end
        self.screen:redraw(r)
        Choice:new{
            row = Geom:new{ x = r.x, y = top, w = r.w, h = bottom - top },
            choices = self:rowChoices(row),
        }:show()
    end))
end

-- A row's long-press choices: its kind's items (notekinds.lua), then Delete note.
-- The firmware's items left out:
-- - Rename quote (the `notes-highlight-row-menu` capture): it lets the quote say anything,
--   with no way to see the highlighted text short of its page (user, 2026-12-02);
-- - Select Multiple: KOReader has nothing it could act on.
function Notes:rowChoices(row)
    local item, hl = row.item, self.ui.highlight
    local args = { on_done = function() self:reload() end }
    local choices = {}
    for _i, entry in ipairs(row.kind.menu) do
        table.insert(choices, { text = entry.text, icon = entry.icon,
                                callback = function() entry.action(hl, item, args) end })
    end
    table.insert(choices, { text = _("Delete note"), icon = "trash", callback = function() self:delete(row) end })
    return choices
end

-- The list made again from the book's notes, and redrawn
function Notes:reload()
    self:layout(self.body)
    self.screen:redraw(self.body)
end

-- Delete note: asked first, as everywhere (NoteKinds.askDelete), then the list without it
function Notes:delete(row)
    NoteKinds.askDelete(self.ui.highlight, row.item, { on_done = function()
        self.open[row.item] = nil
        self:reload()
    end })
end

function Notes:goTo(row)
    local ui = self.ui
    self.screen:onClose()
    if ui.link then ui.link:addCurrentLocationToStack() end
    -- No marker_xp: KOReader's marker (a black box at the line, a second) isn't the
    -- firmware's
    ui.bookmark:gotoBookmark(row.item.page)
end

return Notes
