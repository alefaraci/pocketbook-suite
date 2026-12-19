--[[--
The reader's Contents screen, from the firmware's: full screen, the system status bar, a
header with back and "<LIST> / <BOOK TITLE>" in capitals (the file's name when the book
has no title), then one list from the header's line down: the contents, the bookmarks, the
notes or the book's info, whichever the screen was opened on (`tab`). The firmware's row
of four tabs under the header isn't there (the user's, 2026-12-08): the contents open from
the reader menu's top bar, the others from its buttons.

Layout from the firmware's ContentRoot2.qml, tabs/BaseTab.qml, ContentTab.qml and
BookmarksTab.qml, and the shared controls' AppHeader.qml and GlobalValues.qml:

- Header: dp(55.46) high, back dp(10) in; a long title starts after it, cut short with "…".
- Rows: dp(54) and a dotted line, inset dp(18) each side. Contents rows indent dp(24) a
  level; the current chapter is white on black. A pressed row shows a frame inside it.
- Lists scroll with the finger (dragscroll.lua), with page buttons and a scroll bar when
  they don't fit, and room after the last row for the buttons.

Bookmarks: each "Bookmark" (or its name once renamed) and its page; a tap goes there. A long
press (`bookmarks-tab-hold`): the firmware's text menu beside the row, Open | Rename |
Delete. Rename is the firmware's input bar (inputbar.lua; `bookmarks-tab-rename`), the name
kept as KOReader's bookmark text, marked edited; Delete is KOReader's own (removeItem), with
nothing asked.

The notes' list is notes.lua, the book's info bookinfo.lua.

The notes' text size (its header's A+): the firmware's NotesFontSizeSettingsPanel, the
shared controls' TallScrollerSubmitPanel (`stock-notes-textsize`; textsizepanel.lua). It
lies over the header and the list's top, the list staying where it was: × at the left and
✓ at the right, dp(10) in as back is, FONT SIZE between them; under the header's line, a
row as high as the header with − and + dp(16) in and the shared controls' slider between
them (GradationScroller: five steps, a tick at each step between its ends). The list
follows the slider as it moves; ✓ keeps the size, × puts the kept one back.
]]

local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local Annotations = require("pockobook/annotations")
local BookInfo = require("pockobook/bookinfo")
local Replay = require("pockobook/replay")
local Choice = require("pockobook/choice")
local Notes = require("pockobook/notes")
local Draw = require("pockobook/draw")
local InputBar = require("pockobook/inputbar")
local Overlay = require("pockobook/overlay")
local RowList = require("pockobook/rowlist")
local StatusBar = require("pockobook/statusbar")
local TextSizePanel = require("pockobook/textsizepanel")
local Features = require("pockobook/features")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local SIDE = 18     -- separatorSideOffset
local INDENT = 24   -- a contents level
-- The pressed frame (Frame.qml): the shared controls' defaultBorderThickness, 6 pixels
local FRAME = 6

-- The screen ----------------------------------------------------------------------------

local Contents = Overlay:extend{
    name = "pockobook_contents",
    ui = nil,
    -- The list to show: "contents", "bookmarks", "notes" or "info"
    tab = "contents",
    -- Opens the system panel, from the status bar's handle
    open_panel = nil,
}

-- The lists: each one's name in the header, and what makes it
local LISTS = {
    contents = { title = _("Contents"), make = function(self) return self:contentsList() end },
    bookmarks = { title = _("Bookmarks"), make = function(self) return self:bookmarksList() end },
    notes = { title = _("Notes"), make = function(self) return Notes:new{ ui = self.ui } end },
    info = { title = _("Book info"), make = function(self) return BookInfo:new{ ui = self.ui } end },
    -- (the feature's name on the screen, from its icon; "Replay" is its first tab)
    replay = { title = _("Magic Lens"), make = function(self) return Replay:new{ ui = self.ui } end },
}

function Contents:init()
    self.covers_fullscreen = true
    self.status_bar = StatusBar:new{ width = Screen:getWidth(), owner = self }
    self:keys{ Close = "Back" }
    local kind = LISTS[self.tab] or LISTS.contents
    self.title = kind.title
    self.list = kind.make(self)
    self.list.screen = self
    if self.list.onShown then self.list:onShown() end
    self:layout()
end

function Contents:layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self:listen{ "tap", "hold", "pan", "pan_release", "swipe", "hold_pan", "hold_release" }
    if self.status_bar.width ~= w then self.status_bar = StatusBar:new{ width = w, owner = self } end
    local icon = Theme.icon_size
    local header_y = Theme.status_bar_height + Theme.line
    self.header = Geom:new{ x = 0, y = header_y, w = w, h = Theme.status_bar_height_panel }
    self.back_rect = Theme.headerIconRect(dp(10), header_y)
    self.header_line_y = header_y + self.header.h - Theme.line
    -- The list, from the header's line down
    local body_y = self.header_line_y + Theme.line
    self.body = Geom:new{ x = 0, y = body_y, w = w, h = h - body_y }
    -- The notes' text size panel's row, as high as the header, over the list's top while
    -- the panel is open: the line along its bottom, and where the panel ends
    self.panel_line_y = body_y + math.max(icon, Theme.status_bar_height_panel) - Theme.line
    self.panel_bottom = self.panel_line_y + Theme.line
    local list = self.list
    list:layout(self.body)
    -- A list showing a picture (Book info's cover) asks for dithered refreshes, as KOReader's
    -- ImageWidget does. On colour PocketBooks that hint is what has KOReader run InkView's
    -- adjustAreaDefault() over the screen before refreshing it: the saturation and
    -- brightness boost the firmware gives covers, without which they look washed out.
    self.dithered = (list.hasPicture and list:hasPicture()) or nil
    if self.size_panel then self.size_panel:layout() end
end

--- Opens the notes' text size panel over the header for a list with textSize() and
--- setTextSize(step, keep).
function Contents:openSizePanel(list)
    self.size_panel = TextSizePanel:new{ screen = self, list = list }
    self:redraw(self.size_panel:area())
end

-- The list's own buttons at the header's right (the notes' filter, sort and text size:
-- NotesTab.qml's headerRow, pixelsFromDesign(20) from the edge, 12 apart). Asked of the
-- list each time: their look follows its state
function Contents:headerButtons()
    local list = self.list
    if not list.headerButtons then return {} end
    local icon = Theme.icon_size
    local header_rect = self.header
    local buttons = list:headerButtons()
    local bx = self.dimen.w - fd(20)
    for i = #buttons, 1, -1 do
        bx = bx - icon
        buttons[i].rect = Geom:new{ x = bx, y = header_rect.y + math.floor((header_rect.h - icon) / 2), w = icon, h = icon }
        bx = bx - fd(12)
    end
    return buttons
end

function Contents:paintTo(bb, x, y)
    local w = self.dimen.w
    self.list:paintTo(bb)

    -- Over the list's rows scrolled up past its top: the status bar and the header
    self.status_bar:paintTo(bb, 0, 0)
    local header_rect = self.header
    Draw.fill(bb, 0, header_rect.y, w, self.body.y - header_rect.y, Theme.WHITE)
    self:paintBack(bb)
    local title = self:headerTitle()
    local face = Theme.face("body")
    local left = self.back_rect.x + self.back_rect.w
    local right = w - left
    local header_buttons = self:headerButtons()
    if header_buttons[1] then right = header_buttons[1].rect.x - fd(12) end
    local tw = Draw.textWidth(title, face)
    local cx = math.floor(w / 2)
    if tw <= 2 * math.min(cx - left, right - cx) then
        Draw.text(bb, title, face, Geom:new{ x = 0, y = header_rect.y, w = w, h = header_rect.h - Theme.line })
    else
        Draw.text(bb, title, face, Geom:new{ x = left, y = header_rect.y, w = right - left, h = header_rect.h - Theme.line }, "left")
    end
    -- The list's buttons: inverted in a black circle while their popup is open
    for _, b in ipairs(header_buttons) do
        local r = b.rect
        if b.inverted or self.pressed_header == b.id then
            Draw.iconInvertedCircle(bb, b.icon, r)
        else
            Draw.icon(bb, b.icon, r)
        end
        if b.badge then
            -- A colour's spot at the icon's top left (the firmware's small_circle)
            Draw.circle(bb, r.x + dp(14), r.y + dp(14), dp(7), b.badge)
        end
    end
    Draw.fill(bb, 0, self.header_line_y, w, Theme.line, Theme.BLACK)
    if self.size_panel then self.size_panel:paintTo(bb) end
end

-- The header's back chevron, and its text: the list's name and the book's (the app Quotes
-- has its own: quotesscreen.lua)
function Contents:paintBack(bb)
    Draw.icon(bb, self.pressed_back and "back_inv" or "back", self.back_rect)
end

-- The list's name alone, centred (the user, 2026-12-14; until then "<list> / <book's title>")
function Contents:headerTitle()
    return self.title:upper()
end

function Contents:show()
    UIManager:show(self, "ui")
end

function Contents:onClose()
    if self.size_panel then
        self.size_panel.list:setTextSize(nil)
        self.size_panel = nil
    end
    self.list:cancel()
    if self.list.free then self.list:free() end
    UIManager:close(self, "ui")
    return true
end

-- The screen's shape has changed (a turn of the device, with this over the page:
-- turns.lua): laid out again for it, its list too
function Contents:onSetDimensions()
    self:letGoTouch()
    self.list:cancel()
    self:layout()
    self:redraw(self.dimen, "full")
end

-- Leaves for a place in the book
function Contents:goTo(page, xpointer)
    self:onClose()
    if self.ui.link then self.ui.link:addCurrentLocationToStack() end
    if xpointer and self.ui.rolling then
        -- No marker_xp: KOReader's marker (a black box at the line, a second) isn't the
        -- firmware's
        self.ui:handleEvent(Event:new("GotoXPointer", xpointer))
    else
        self.ui:handleEvent(Event:new("GotoPage", page))
    end
end

-- A header button of the list's: the font size opens the size panel, the rest are the list's
function Contents:headerButton(b)
    local list = self.list
    if b.id == "font" and list.setTextSize then
        self:openSizePanel(list)
    elseif list.onHeaderButton then
        list:onHeaderButton(b.id, b.rect)
    end
end

-- The pressable controls (Overlay:controlAt): the size panel's while it's open over the
-- header, the back chevron, the list's header buttons, then the list's own
function Contents:controlAt(pos)
    local panel = self.size_panel
    if panel then
        local c = panel:controlAt(pos)
        if c or pos:intersectWith(panel:area()) then return c end
    end
    if pos:intersectWith(self.back_rect) then
        return Overlay.control(self, "pressed_back", true, self.back_rect, function() self:onClose() end)
    end
    for _, b in ipairs(self:headerButtons()) do
        if pos:intersectWith(b.rect) then
            return Overlay.control(self, "pressed_header", b.id, b.rect, function() self:headerButton(b) end)
        end
    end
    return self.list.controlAt and self.list:controlAt(pos) or nil
end

function Contents:onTap(_, ges)
    local pos = ges.pos
    if pos:intersectWith(self.status_bar:getHandleArea()) then
        if self.open_panel then self.open_panel() end
        return true
    end
    if self:tapControl(pos) then return true end
    if self.size_panel and self.size_panel:onTap(pos) then return true end
    if self.list.onTap then self.list:onTap(pos) end
    return true
end

local function forward(method)
    return function(self, _, ges)
        self.list[method](self.list, ges)
        return true
    end
end
local forwardPan, forwardRelease = forward("onPan"), forward("onPanRelease")

-- A drag that starts on the size panel's slider moves it (textsizepanel.lua)
function Contents:onPan(arg, ges)
    if self.size_panel and self.size_panel:onPan(ges) then return true end
    return forwardPan(self, arg, ges)
end

-- The end of a drag: the size panel's, and the list's too (neither does anything with one
-- that wasn't its own)
function Contents:onPanRelease(arg, ges)
    if self.size_panel then self.size_panel:onPanRelease() end
    return forwardRelease(self, arg, ges)
end
Contents.onHoldPan = Contents.onPan
Contents.onHoldRelease = Contents.onPanRelease

-- Whether a gesture is on the open text size panel, which lies over the list's top: the
-- list isn't to take what starts there
function Contents:onSizePanel(pos)
    return self.size_panel ~= nil and pos:intersectWith(self.size_panel:area())
end

function Contents:onSwipe(_, ges)
    -- A swipe down from the status bar or the header opens the PocketBook's panel, as a
    -- tap on the status bar's handle does
    if Features.panel_swipe and ges.direction == "south" and self.open_panel and not self.size_panel
        and ges.pos.y < self.body.y then
        self.open_panel()
        return true
    end
    -- A drag of the size panel's slider that ends as a swipe has no other end
    if self.size_panel then self.size_panel:onPanRelease() end
    if self:onSizePanel(ges.pos) then return true end
    self.list:onSwipe(ges)
    return true
end

-- A long press: the list's, if it has one for it (the notes' row menu)
function Contents:onHold(_, ges)
    if self:onSizePanel(ges.pos) then return true end
    if self.list.onHold then self.list:onHold(ges.pos) end
    return true
end

-- The lists -----------------------------------------------------------------------------

-- Text in a row: white on the current chapter's black
local function rowText(bb, text, rect, align, current)
    Draw.text(bb, text, Theme.face("body"), rect, align, current and Theme.WHITE or Theme.BLACK)
end

-- Chapters with sections under them open and close with the ＋/− before them (the theme's
-- plus and minus; their "_inv" while pressed; on the current chapter's black, inverted). They start closed, but for
-- those the current chapter is in, as in the firmware; the button along the bottom opens
-- them all, or once they're all open, closes them.
function Contents:contentsList()
    local ui = self.ui
    local entries, current, expanded
    local list

    -- The chapters once, each knowing whether it has sections and which is its parent
    local function load()
        entries = {}
        local toc = ui.toc
        if not toc then return end
        toc:fillToc()
        local parents = {}
        for i, item in ipairs(toc.toc or {}) do
            local depth = item.depth or 1
            local e = { index = i, title = item.title, page = item.page, xpointer = item.xpointer, depth = depth }
            parents[depth] = e
            e.parent = depth > 1 and parents[depth - 1] or nil
            if e.parent then e.parent.has_children = true end
            entries[i] = e
        end
        current = #entries > 0 and toc:getTocIndexByPage(ui:getCurrentPage()) or nil
        expanded = {}
        local e = current and entries[current] and entries[current].parent
        while e do
            expanded[e] = true
            e = e.parent
        end
    end

    local function visible(e)
        local p = e.parent
        while p do
            if not expanded[p] then return false end
            p = p.parent
        end
        return true
    end

    local function anyClosed()
        for _, e in ipairs(entries) do
            if e.has_children and not expanded[e] then return true end
        end
        return false
    end

    local function iconRect(row, r)
        local icon = Theme.icon_size
        return Geom:new{ x = dp(SIDE) + dp(10) + (row.depth - 1) * dp(INDENT), y = r.y, w = icon, h = r.h - Theme.line }
    end

    list = RowList:new{
        rows = function()
            if not entries then load() end
            local rows = {}
            for _, e in ipairs(entries) do
                -- (the page's label is asked of KOReader again after every layout)
                e.page_text = nil
                if visible(e) then table.insert(rows, e) end
            end
            return rows
        end,
        first = function()
            for i, row in ipairs(list.rows_cache) do
                if row.index == current then return i end
            end
            return 1
        end,
        empty = { header = _("This book doesn't have chapters") },
        part = function(row, pos, r)
            local icon = iconRect(row, r)
            if row.has_children and pos.x < icon.x + icon.w then return "icon" end
            return "row"
        end,
        paintRow = function(bb, row, r, pressed)
            local side = dp(SIDE)
            local is_current = current ~= nil and row.index == current
            if is_current then
                Draw.fill(bb, side, r.y, r.w - 2 * side, r.h, Theme.BLACK)
            end
            local body_h = r.h - Theme.line
            if row.has_children then
                local name = (expanded[row] and "minus" or "plus") .. (pressed == "icon" and "_inv" or "")
                if is_current then
                    Draw.iconInverted(bb, name, iconRect(row, r))
                else
                    Draw.icon(bb, name, iconRect(row, r))
                end
            end
            local text_x = side + side + dp(10) + dp(50) + (row.depth - 1) * dp(INDENT) + dp(8)
            local page_right = r.w - side - side - dp(24)
            -- The page's label, with the publisher's page numbers on, is looked up in the
            -- book by KOReader: once for a layout of the rows, not at every paint (2026-12-19)
            local page = row.page_text
            if not page then
                page = tostring(row.page or "")
                if ui.pagemap and ui.pagemap:wantsPageLabels() and row.xpointer then
                    page = ui.pagemap:getXPointerPageLabel(row.xpointer, true) or page
                end
                row.page_text = page
            end
            local pw = Draw.textWidth(page, Theme.face("body"))
            rowText(bb, page, Geom:new{ x = page_right - pw, y = r.y, w = pw, h = body_h }, "right", is_current)
            local title_w = page_right - pw - dp(8) - text_x
            rowText(bb, row.title or "", Geom:new{ x = text_x, y = r.y, w = title_w, h = body_h }, "left", is_current)
            if pressed == "row" then
                local t = FRAME
                bb:paintBorder(side, r.y, r.w - 2 * side, body_h, t, is_current and Theme.WHITE or Theme.BLACK)
            end
        end,
        select = function(row, part)
            if part == "icon" then
                expanded[row] = not expanded[row] or nil
                list:refresh()
            else
                self:goTo(row.page, row.xpointer)
            end
        end,
        button = function()
            if not entries then return nil end
            local nested = false
            for _, e in ipairs(entries) do
                if e.has_children then nested = true break end
            end
            if not nested then return nil end
            return anyClosed() and _("Expand all") or _("Collapse all")
        end,
        press_button = function()
            local open = anyClosed()
            for _, e in ipairs(entries) do
                if e.has_children then expanded[e] = open or nil end
            end
            list:refresh()
        end,
    }
    return list
end

-- A bookmark's name: "Bookmark" until it's renamed (KOReader keeps the name as its text,
-- marked edited, as its own Edit highlighted text does)
local function bookmarkName(item)
    return item.text_edited and item.text or _("Bookmark")
end

-- Rename (the `bookmarks-tab-rename` capture): the firmware's input bar with the name, all
-- selected
function Contents:renameBookmark(item, list)
    InputBar.rename{
        text = bookmarkName(item),
        on_enter = function(text)
            -- Enter on the name as it was changes nothing (and "Bookmark", what one never
            -- renamed shows, isn't made its name)
            if text == bookmarkName(item) then return end
            Annotations.renameBookmark(self.ui, item, text)
            list:refresh()
        end,
    }
end

function Contents:bookmarksList()
    local ui = self.ui
    return RowList:new{
        rows = function()
            local rows = {}
            local annotation = ui.annotation
            if not annotation or not ui.bookmark then return rows end
            for _, item in ipairs(annotation.annotations or {}) do
                if ui.bookmark.getBookmarkType(item) == "bookmark" then
                    local pageno = item.pageno
                        or (ui.rolling and ui.document:getPageFromXPointer(item.page) or item.page)
                    table.insert(rows, { item = item, pageno = pageno, label = ui.bookmark:getBookmarkPageString(item.page) })
                end
            end
            table.sort(rows, function(a, b) return (a.pageno or 0) < (b.pageno or 0) end)
            return rows
        end,
        -- The firmware's message (the `bookmarks-tab-empty` capture)
        empty = { header = _("There are no bookmarks yet.") },
        paintRow = function(bb, row, r, pressed)
            local side = dp(SIDE)
            local icon = Theme.icon_size
            local body_h = r.h - Theme.line
            local icon_rect = Geom:new{ x = side + dp(10), y = r.y, w = icon, h = body_h }
            Draw.icon(bb, "bookmark_on", icon_rect)
            local page = tostring(row.label or row.pageno or "")
            local page_right = r.w - side - dp(24)
            local pw = Draw.textWidth(page, Theme.face("body"))
            rowText(bb, page, Geom:new{ x = page_right - pw, y = r.y, w = pw, h = body_h }, "right")
            local tx = icon_rect.x + icon + dp(8)
            rowText(bb, bookmarkName(row.item), Geom:new{ x = tx, y = r.y, w = page_right - pw - dp(8) - tx, h = body_h }, "left")
            if pressed then
                bb:paintBorder(side, r.y, r.w - 2 * side, body_h, FRAME, Theme.BLACK)
            end
        end,
        -- A long press (the `bookmarks-tab-hold` capture): the firmware's text menu beside
        -- the row, Open | Rename | Delete; its Delete asks nothing first (user, 2026-12-02)
        hold = function(row, rect, done)
            local list = self.list
            Choice:new{
                row = rect,
                plain = true,
                fit = true,
                choices = {
                    { text = _("Open"), callback = function()
                        done()
                        list.select(row)
                    end },
                    { text = _("Rename"), callback = function()
                        done()
                        self:renameBookmark(row.item, list)
                    end },
                    { text = _("Delete"), callback = function()
                        done()
                        local index = Annotations.indexOf(ui.highlight, row.item)
                        if index then ui.bookmark:removeItem(row.item, index) end
                        list:refresh()
                    end },
                },
                on_cancel = done,
            }:show()
        end,
        select = function(row)
            if ui.bookmark.gotoBookmark then
                self:onClose()
                if ui.link then ui.link:addCurrentLocationToStack() end
                ui.bookmark:gotoBookmark(row.item.page) -- no marker (see goTo)
            else
                self:goTo(row.pageno)
            end
        end,
    }
end

return Contents
