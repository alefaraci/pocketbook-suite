--[[--
KOReader's settings, laid out as the firmware's Settings app: the status bar, a "SETTINGS"
header, a breadcrumb bar on pages below the first, and rows with an icon, a label and, on
the right, "..." for a page of its own, a switch, or the current value.

The first page has a row for each of KOReader's main menu tabs; the pages under them are
that menu's items, so every one of KOReader's settings is here. The firmware's header has a
home button and no way back to the book; this one has a back chevron that returns to it. The
status bar's handle opens the system panel, as everywhere (main.lua's showPanel).

The Settings app isn't Qt, so its layout was measured from the firmware's captures.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local Choice = require("pockobook/choice")
local DragScroll = require("pockobook/dragscroll")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local PageButtons = require("pockobook/pagebuttons")
local StatusBar = require("pockobook/statusbar")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

-- KOReader's main menu tabs, by their icons, as rows of the first page
local TABS = {
    ["appbar.navigation"] = { title = _("Navigation"), icon = "list_menu" },
    ["appbar.typeset"] = { title = _("Document"), icon = "ci_font_settings" },
    ["appbar.settings"] = { title = _("Settings"), icon = "ci_panel_config" },
    ["appbar.tools"] = { title = _("Tools"), icon = "ci_widget_settings" },
    ["appbar.search"] = { title = _("Search"), icon = "search" },
    ["appbar.menu"] = { title = _("KOReader"), icon = "ci_menu" },
}

local SettingsScreen = Overlay:extend{
    name = "pockobook_settings",
    ui = nil,
    -- Opens the system panel; without it, no handle
    open_panel = nil,
}

function SettingsScreen:init()
    self.covers_fullscreen = true
    self:keys{ Back = "Back", NextPage = "PgFwd", PrevPage = "PgBack" }
    self.pages = { self:rootPage() }
    -- What KOReader's menu callbacks are given as their menu, to refresh or close it
    self.touchmenu = self:makeTouchMenu()
    self:place()
    -- The list follows the finger (see dragscroll.lua); each page keeps its own place
    self.scroll = DragScroll:new{
        area = function() return self:listArea() end,
        height = function() return self:contentHeight() end,
        redraw = function(mode)
            self:page().offset = self.scroll.offset
            self:redraw(self:listArea(), mode)
        end,
    }
end

function SettingsScreen:rootPage()
    local menu = self.ui.menu
    if not menu.tab_item_table then menu:setUpdateItemTable() end
    local items = {}
    for _i, tab in ipairs(menu.tab_item_table) do
        -- Without KOReader's file browser (the user, 2026-12-14): books are opened from the
        -- PocketBook's library
        if tab.icon ~= "appbar.filebrowser" then
            local info = TABS[tab.icon] or { title = tab.icon }
            local item = { text = info.title, pockobook_icon = info.icon }
            if tab.callback then
                -- A tab that is an action, not a page
                item.callback = tab.callback
            else
                item.sub_item_table = tab
            end
            table.insert(items, item)
        end
    end
    -- Magic Lens' own page, last, under the firmware's rabbit in a hat (replaysettings.lua)
    if Features.replay and self.ui.rolling then
        table.insert(items, {
            text = "Magic Lens",
            pockobook_icon = "ci_hidden_network",
            sub_item_table_func = function() return require("pockobook/replaysettings").items(self.ui) end,
        })
    end
    return { title = _("Settings"), items = items, offset = 0 }
end

-- The screen as large as the screen is now, as it opens and after a turn of the device
function SettingsScreen:place()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self:listen{ "tap", "hold", "swipe", "pan", "pan_release", "hold_pan", "hold_release" }
    -- The panel's handle, as the firmware's Settings shows it: the system panel (open_panel),
    -- whose own gear is the way to the device's Settings
    self.status_bar = StatusBar:new{ width = w, show_handle = self.open_panel ~= nil, owner = self }
    self:layout()
end

function SettingsScreen:layout()
    local w = self.dimen.w
    local header_y = Theme.status_bar_height + Theme.line
    -- The Settings app's header is the shared controls' height, a pixel less than the reader's
    self.header = Geom:new{ x = 0, y = header_y, w = w, h = Theme.status_bar_height_panel }
    self.back_rect = Theme.headerIconRect(fd(18), header_y)
    self.header_line_y = header_y + self.header.h
    self.crumb_h = dp(46) -- with its line; a pixel's gap follows it
    self.row_h = fd(103)
end

function SettingsScreen:page()
    return self.pages[#self.pages]
end

function SettingsScreen:listArea()
    local top = self.header_line_y + 1
    if #self.pages > 1 then top = top + self.crumb_h + 1 end
    return Geom:new{ x = 0, y = top, w = self.dimen.w, h = self.dimen.h - top }
end

-- Menu items --------------------------------------------------------------------------------

local function itemText(item)
    local text = item.text_func and item.text_func() or item.text
    return text or ""
end

local function itemEnabled(item)
    if item.enabled_func then return item.enabled_func() ~= false end
    return item.enabled ~= false
end

local function itemChecked(item)
    if item.checked_func then return item.checked_func() and true or false end
    return item.checked and true or false
end

local function hasPage(item)
    return item.sub_item_table ~= nil or item.sub_item_table_func ~= nil
end

local function itemValue(item)
    local v = item.mandatory_func and item.mandatory_func() or item.mandatory
    if v ~= nil then return tostring(v) end
end

-- KOReader's menus hide items it marks as hidden for this device or state
local function visibleItems(items)
    local list = {}
    for _i, item in ipairs(items) do
        local hidden = item.hidden_func and item.hidden_func() or item.hidden
        if not hidden and (item.text or item.text_func) then table.insert(list, item) end
    end
    return list
end

-- The page's items as shown, and whether any has an icon: worked out at each paint (a
-- setting's callback can hide or show others), and read in between, as at every move
-- of a drag
function SettingsScreen:updateVisible()
    local page = self:page()
    -- Each item's place in its list, as KOReader's menu notes it: some of its items' own
    -- callbacks go by it
    for i, item in ipairs(page.items) do item.idx = i end
    page.visible = visibleItems(page.items)
    page.has_icons = false
    for _i, item in ipairs(page.visible) do
        if item.pockobook_icon then page.has_icons = true end
    end
    -- Each row's top in the list, and the list's height after the last
    page.tops = {}
    local y = 0
    for i in ipairs(page.visible) do
        page.tops[i] = y
        y = y + self.row_h
    end
    page.rows_h = y
    return page.visible
end

function SettingsScreen:visibleCount()
    return #(self:page().visible or self:updateVisible())
end

-- A row's text starts here, after the icons' column when the page has one
function SettingsScreen:textX(has_icons)
    return has_icons and fd(152) or fd(76)
end

-- The space a row keeps on the right, past its switch, "..." or value
local RIGHT_MARGIN = fd(70)

-- The rows, and when they don't fit, room after them for the page buttons, so the last row
-- can scroll clear of them
function SettingsScreen:contentHeight()
    self:visibleCount()
    local rows = self:page().rows_h
    if rows > self:listArea().h then rows = rows + PageButtons.height() end
    return rows
end

function SettingsScreen:paintHeader(bb)
    local w = self.dimen.w
    self.status_bar:paintTo(bb, 0, 0)
    Draw.fill(bb, 0, self.header.y, w, self.header.h, Theme.WHITE)
    Draw.icon(bb, self.pressed == "back" and "back_inv" or "back", self.back_rect)
    Draw.text(bb, _("Settings"):upper(), Theme.face("body"), self.header)
    Draw.fill(bb, 0, self.header_line_y, w, Theme.line, Theme.BLACK)
end

-- "··· › Page › Page ›": the dots go back a page, as the arrow up of KOReader's own menu
-- does, the others to their page. When they don't all fit, the nearest ones show: deep
-- down, only the page shown, and the dots, which went to the first page until 2026-12-10,
-- were no way back to the page before (the user).
function SettingsScreen:paintCrumbs(bb)
    local y = self.header_line_y + 1
    local h = self.crumb_h - 1
    local w = self.dimen.w
    Draw.fill(bb, 0, y, w, h, Theme.WHITE)
    Draw.fill(bb, 0, y + h, w, Theme.line, Theme.BLACK)
    -- And the pixel's gap under the line: nothing else draws it, so rows scrolled up past
    -- the list's top would leave their marks there
    Draw.fill(bb, 0, y + h + Theme.line, w, 1, Theme.WHITE)
    self.crumbs = {}
    local divider = Icons.widget("pockobook_crumb_divider")
    local divider_w = divider and divider:getSize().w or dp(9)
    local face = Theme.face("body")
    local root_w = fd(117) -- the dots' area, up to the first divider
    local x = 0
    local function addDivider()
        if divider then divider:paintTo(bb, x, y + math.floor((h - divider:getSize().h) / 2)) end
        x = x + divider_w
    end
    Draw.icon(bb, "pockobook_crumb_root", Geom:new{ x = 0, y = y, w = root_w, h = h })
    table.insert(self.crumbs, { level = #self.pages - 1, rect = Geom:new{ x = 0, y = y, w = root_w, h = h } })
    x = root_w
    addDivider()
    -- Which pages fit, from the current one back
    local pad_l, pad_r = dp(18), fd(24)
    local avail = w - x
    local first = #self.pages
    local used = 0
    for i = #self.pages, 2, -1 do
        local tw = Draw.textWidth(self.pages[i].title, face) + pad_l + pad_r + divider_w
        if used + tw > avail and i < #self.pages then break end
        used = used + tw
        first = i
    end
    for i = first, #self.pages do
        local title = self.pages[i].title
        local tw = math.min(Draw.textWidth(title, face), w - x - pad_l - pad_r - divider_w)
        local rect = Geom:new{ x = x + pad_l, y = y, w = tw, h = h }
        Draw.text(bb, title, face, rect, "left")
        table.insert(self.crumbs, { level = i, rect = Geom:new{ x = x, y = y, w = tw + pad_l + pad_r, h = h } })
        x = x + pad_l + tw + pad_r
        addDivider()
    end
end

function SettingsScreen:rowRects()
    local area = self:listArea()
    local page = self:page()
    local rows = {}
    local off = self.scroll.offset
    for i, item in ipairs(page.visible or self:updateVisible()) do
        local y = area.y + page.tops[i] - off
        if y >= area.y + area.h then break end
        local h = (page.tops[i + 1] or page.rows_h) - page.tops[i]
        if y + h > area.y then
            table.insert(rows, { item = item, index = i, rect = Geom:new{ x = 0, y = y, w = area.w, h = h } })
        end
    end
    return rows
end

function SettingsScreen:paintRow(bb, row, has_icons)
    local item, r = row.item, row.rect
    local w = r.w
    local body_h = r.h - 1
    local enabled = itemEnabled(item)
    local color = enabled and Theme.BLACK or Theme.GREY
    local icon = Theme.icon_size
    if item.pockobook_icon then
        Draw.icon(bb, item.pockobook_icon, Geom:new{ x = fd(51), y = r.y, w = icon, h = body_h })
    end
    local text_x = self:textX(has_icons)
    local right = w - RIGHT_MARGIN

    -- On the right: the page's "...", a switch or the value
    local right_w = 0
    if hasPage(item) then
        right_w = Draw.text(bb, "…", Theme.face("body"), Geom:new{ x = right - dp(40), y = r.y, w = dp(40) + dp(1.8), h = body_h }, "right", color).w
    elseif (item.checked_func or item.checked ~= nil) and not item.radio then
        local name = itemChecked(item) and (enabled and "switch_on" or "switch_on_disabled") or "switch_off"
        local sw = Icons.widget(name)
        if sw then
            local s = sw:getSize()
            sw:paintTo(bb, right - s.w, r.y + math.floor((body_h - s.h) / 2))
            right_w = s.w
        end
    elseif item.radio then
        local name = itemChecked(item) and "radiobtn_checked" or "radiobtn"
        Draw.icon(bb, name, Geom:new{ x = right - icon, y = r.y, w = icon, h = body_h })
        right_w = icon
    end
    local value = itemValue(item)
    if value and right_w == 0 then
        right_w = Draw.text(bb, value, Theme.face("body_small"), Geom:new{ x = text_x, y = r.y, w = right - text_x, h = body_h }, "right", color).w
    end

    local gap = right_w > 0 and dp(10) or 0
    local text_w = right - right_w - gap - text_x
    Draw.text(bb, itemText(item), Theme.face("body"), Geom:new{ x = text_x, y = r.y, w = text_w, h = body_h }, "left", color)

    local side = dp(25.3)
    Draw.dottedLine(bb, side, r.y + body_h, w - 2 * side, Theme.BLACK)

    if self.pressed_row == row.index then
        -- Only while pressed, redrawn a moment later (draw.lua, "Two device pitfalls", 2)
        bb:invertRect(0, r.y, w, body_h)
    end
end

function SettingsScreen:paintList(bb)
    local area = self:listArea()
    Draw.fill(bb, area.x, area.y, area.w, area.h, Theme.WHITE)
    local page = self:page()
    for _i, row in ipairs(self:rowRects()) do
        self:paintRow(bb, row, page.has_icons)
    end
    -- Page buttons and the scroll bar, when the rows don't all fit. The bar stops above
    -- the buttons.
    self.page_buttons = nil
    if self:contentHeight() > area.h then
        self.page_buttons = PageButtons:new(area)
        self.page_buttons:paintTo(bb, self.pressed_page)
        local bar_area = Geom:new{ x = area.x, y = area.y, w = area.w, h = area.h - self.page_buttons.h }
        self.scroll:paintBar(bb, bar_area)
    end
end

function SettingsScreen:paintTo(bb, x, y)
    -- A list taken off the stack lent to one of KOReader's callbacks (it put a new list in
    -- the page's place and went up a level, as after a profile is renamed): the pages follow
    local stack = self.lent_stack
    self.lent_stack = nil
    local went_up = false
    while stack and #self.pages > 1 and #stack < #self.pages - 1 do
        local top = table.remove(self.pages)
        self.pages[#self.pages].items = top.items
        went_up = true
    end
    self:updateVisible()
    if went_up then self.scroll.offset = self.scroll:clamp(self:page().offset or 0) end
    -- The list first: rows scrolled up past its top go under the header
    self:paintList(bb)
    self:paintHeader(bb)
    if #self.pages > 1 then self:paintCrumbs(bb) end
end

function SettingsScreen:show()
    UIManager:show(self, "ui")
end

--- Back to the book.
function SettingsScreen:close()
    self.scroll:cancel()
    UIManager:close(self, "ui")
end

function SettingsScreen:openPage(item, sub)
    sub = sub or (item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table)
    if not sub or #sub == 0 then return end
    self:switchPage(function()
        table.insert(self.pages, { title = itemText(item), items = sub, offset = 0 })
    end)
    self:redraw()
end

function SettingsScreen:goToLevel(level)
    self:switchPage(function()
        while #self.pages > math.max(1, level) do table.remove(self.pages) end
    end)
    self:redraw()
end

-- The menu KOReader's callbacks expect (TouchMenu's), as far as they use it. Some change
-- their own list through it (a shortcut or a profile deleted, a preset added): its
-- item_table is the page's list, read and set as the pages are at that moment, and
-- item_table_stack the lists of the pages above: lent as one table until the next
-- drawing, which takes up what was taken off it (paintTo). updateItems(1) is the list
-- from its top.
function SettingsScreen:makeTouchMenu()
    local settings = self
    return setmetatable({
        show_parent = self,
        updateItems = function(_menu, from_page)
            -- The list may be shorter now: not left scrolled past its end
            settings:updateVisible()
            settings.scroll.offset = settings.scroll:clamp(from_page == 1 and 0 or settings.scroll.offset)
            settings:redraw()
        end,
        closeMenu = function() settings:close() end,
        backToUpperMenu = function() settings:goToLevel(#settings.pages - 1) end,
        onClose = function() settings:close() end,
        page = 1,
    }, {
        __index = function(_menu, key)
            if key == "item_table" then return settings:page().items end
            if key == "item_table_stack" then
                if not settings.lent_stack then
                    local stack = {}
                    for i = 1, #settings.pages - 1 do stack[i] = settings.pages[i].items end
                    settings.lent_stack = stack
                end
                return settings.lent_stack
            end
        end,
        __newindex = function(menu, key, value)
            if key == "item_table" then
                settings:page().items = value
            else
                rawset(menu, key, value)
            end
        end,
    })
end

-- A screenful, from the page buttons or the device's page keys
function SettingsScreen:scrollPage(direction)
    local area = self:listArea()
    local step = area.h - PageButtons.height()
    self.scroll:scrollTo(self.scroll.offset + direction * step, "partial")
end

-- Leaving a page for another: the drag ended, its place kept, the other's taken up
function SettingsScreen:switchPage(change)
    self.scroll:cancel()
    self:page().offset = self.scroll.offset
    change()
    self.scroll.offset = self:page().offset or 0
end

function SettingsScreen:onTap(_, ges)
    if self.scroll.dragging then return true end
    local pos = ges.pos
    if self.open_panel and pos:intersectWith(self.status_bar:getHandleArea()) then
        self.open_panel()
        return true
    end
    if pos:intersectWith(self.back_rect) then
        self:pressWith(function(on) self.pressed = on and "back" or nil end, self.back_rect, function() self:close() end)
        return true
    end
    if #self.pages > 1 and self.crumbs then
        for _i, c in ipairs(self.crumbs) do
            if pos:intersectWith(c.rect) then
                self:goToLevel(c.level)
                return true
            end
        end
    end
    local area = self:listArea()
    if not pos:intersectWith(area) then return true end
    if self.page_buttons then
        local which = self.page_buttons:hit(pos)
        if which then
            self:pressWith(function(on) self.pressed_page = on and which or nil end,
                which == "up" and self.page_buttons.up or self.page_buttons.down,
                function() self:scrollPage(which == "up" and -1 or 1) end)
            return true
        end
    end
    for _i, row in ipairs(self:rowRects()) do
        if pos:intersectWith(row.rect) and pos.y >= area.y then
            if not itemEnabled(row.item) then return true end
            self:pressWith(function(on) self.pressed_row = on and row.index or nil end, row.rect,
                function() self:select(row.item, row.rect) end)
            return true
        end
    end
    return true
end

-- A page of radio items, few enough, is a choice of values: the firmware's popup
local function choiceItems(sub)
    local items = visibleItems(sub)
    if #items == 0 or not Choice.fits(#items) then return nil end
    for _i, item in ipairs(items) do
        if not item.radio or hasPage(item) then return nil end
    end
    return items
end

-- As KOReader's TouchMenu runs an item. row: where it is on screen, for a choice's popup.
function SettingsScreen:select(item, row)
    if item.tap_input or item.tap_input_func then
        if not item.keep_menu_open then self:close() end
        -- InputContainer's, as TouchMenu uses
        self:onInput(item.tap_input or item.tap_input_func())
        return
    end
    if hasPage(item) then
        local sub = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
        local items = row and sub and choiceItems(sub)
        if items then
            local choices = {}
            for _i, c in ipairs(items) do
                table.insert(choices, { text = itemText(c), checked = itemChecked(c) })
            end
            -- Redraw the row unpressed first: the popup fades what it finds on screen
            self.scroll:cancel() -- a drag begun since the tap ends here, not under the popup
            UIManager:setDirty(self, function() return "ui", row end)
            Choice:new{
                choices = choices,
                row = row,
                on_choose = function(i) self:select(items[i]) end,
            }:show()
            return
        end
        self:openPage(item, sub)
        return
    end
    local callback = item.callback_func and item.callback_func() or item.callback
    if not callback then
        self:redraw()
        return
    end
    local ok, err = pcall(callback, self.touchmenu)
    if not ok then logger.warn("PocKoBook: menu item failed:", err) end
    if item.checked or item.checked_func then
        if not item.check_callback_closes_menu then self:redraw() end
    elseif not item.keep_menu_open then
        self:close()
    else
        self:redraw()
    end
end

function SettingsScreen:onHold(_, ges)
    for _i, row in ipairs(self:rowRects()) do
        if ges.pos:intersectWith(row.rect) and ges.pos.y >= self:listArea().y then
            local item = row.item
            -- KOReader's own code, written for its own menu: an error in it is noted
            local ok, err = pcall(function()
                local hold = item.hold_callback_func and item.hold_callback_func() or item.hold_callback
                if hold then
                    if item.hold_keep_menu_open == false then self:close() end
                    hold(self.touchmenu, item)
                else
                    local help = item.help_text_func and item.help_text_func(self.touchmenu) or item.help_text
                    if help then UIManager:show(InfoMessage:new{ text = help }) end
                end
            end)
            if not ok then logger.warn("PocKoBook: menu item's long press failed:", err) end
            return true
        end
    end
    return true
end

function SettingsScreen:onSwipe(_, ges)
    if ges.direction == "east" and #self.pages > 1 and not self.scroll.dragging then
        self:goToLevel(#self.pages - 1)
    else
        self.scroll:onSwipe(ges)
    end
    return true
end

function SettingsScreen:onPan(_, ges) self.scroll:onPan(ges) return true end
function SettingsScreen:onPanRelease() self.scroll:onPanRelease() return true end
SettingsScreen.onHoldPan = SettingsScreen.onPan
function SettingsScreen:onHoldRelease(_, ges)
    if self.scroll.dragging then self.scroll:onPanRelease() end
    return true
end

function SettingsScreen:onNextPage() self:scrollPage(1) return true end
function SettingsScreen:onPrevPage() self:scrollPage(-1) return true end

function SettingsScreen:onBack()
    if #self.pages > 1 then
        self:goToLevel(#self.pages - 1)
    else
        self:close()
    end
    return true
end

-- KOReader asks its menu to close at times (opening a book, say); this is that menu here
function SettingsScreen:onCloseReaderMenu()
    self:close()
end

-- The screen's shape has changed (a turn of the device: turns.lua): laid out again for it,
-- on the page it was on (until 2026-12-14 it closed)
function SettingsScreen:onSetDimensions()
    self:letGoTouch()
    self.scroll:cancel()
    self:place()
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
    self:page().offset = self.scroll.offset
    self:redraw(self.dimen, "full")
end

return SettingsScreen
