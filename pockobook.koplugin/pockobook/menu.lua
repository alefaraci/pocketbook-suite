--[[--
The reader's menu, as PocketBook's reader shows it after a tap in the middle of the page
(here after a double tap, and closed by a double tap on the page: main.lua, onTap):
the status bar and a toolbar at the top, a panel of buttons and a page slider at the
bottom, all drawn over the page, which doesn't move.

Layout from the firmware's MainMenu.qml, MainMenuTopPanel.qml, MainMenuBottomPanel.qml,
Scroller.qml and Pager.qml, checked against the firmware's captures, and changed as the
user had it (2026-12-08): the toolbar's last button is KOReader's settings, where Add
bookmark was (a page is still bookmarked with a tap on its top right corner, KOReader's);
the panel's buttons are their icons alone, without names; the page number ("181 / 2475")
is at the right of the slider, on its line.

While the slider is dragged, the buttons give way to the chapter it would go to, the number
is the page it would go to, and the page only turns when it's let go.
]]

local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Screen = Device.screen

local A2 = require("pockobook/a2")
local Book = require("pockobook/book")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local Overlay = require("pockobook/overlay")
local Slider = require("pockobook/slider")
local StatusBar = require("pockobook/statusbar")
local Theme = require("pockobook/theme")
local Throttle = require("pockobook/throttle")

local dp = Theme.dp

local Menu = Overlay:extend{
    name = "pockobook_menu",
    ui = nil,
    -- Opens the Contents screen on a list ("contents", "bookmarks", "notes", "info" or "replay")
    open_contents = nil,
    -- Opens the system panel
    open_panel = nil,
    -- Opens the Settings screen (KOReader's top menu)
    open_settings = nil,
    -- Opens the Dictionaries screen (dictscreen.lua)
    open_dictionaries = nil,
}

-- Two taps within this long are a double tap, where KOReader isn't telling them from taps:
-- on the page with the menu up (below), and in main.lua
Menu.DOUBLE_TAP_S = 0.5

-- The bottom panel's buttons. The theme has a pressed look for some; for the others it's
-- made from the icon
local BUTTONS = {
    -- KOReader's bottom menu
    { id = "settings", icon = "font_settings", pressed = "font_settings_inv" },
    -- The Contents screen's other lists
    { id = "bookmarks", icon = "audio_book_bookmark_white" },
    { id = "notes", icon = "note" },
    -- The Dictionaries screen, with the firmware's icon for its Dictionary app
    { id = "dictionaries", icon = "desktop_app_dictionary", pressed = "desktop_app_dictionary_f" },
}
-- The Magic Lens (Replay) screen: the firmware's rabbit in a hat (its Settings, Wi-Fi,
-- "Connect to a hidden network"; the user, 2026-12-14; until then a key of our own drawing)
if Features.replay then BUTTONS[#BUTTONS + 1] = { id = "replay", icon = "ci_hidden_network" } end
-- Book info, last (the user, 2026-12-14; until then before the hat)
BUTTONS[#BUTTONS + 1] = { id = "info", icon = "info" }

-- The firmware's panel has four buttons across; they only narrow if more show
local COLUMNS = 4

function Menu:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }

    -- A drag that starts with a pause comes as a hold, hold_pans and a hold_release
    self:listen{ "tap", "pan", "pan_release", "swipe", "hold", "hold_pan", "hold_release" }
    self:keys{ Close = "Back" }

    self.status_bar = StatusBar:new{ width = w, owner = self }
    -- Pans come faster than the screen can show them: the panel is redrawn at most every
    -- Throttle.INTERVAL while the slider is dragged
    self.drag_throttle = Throttle.new(function()
        if self.drag_x then self:drawDrag() end
    end)
    self.page_count = self.ui.document:getPageCount()
    self:layout(w, h)
    self:readPages()
end

function Menu:layout(w, h)
    local icon = Theme.icon_size

    -- Top: the status bar and its line, then the toolbar between two lines
    local header_y = Theme.status_bar_height + Theme.line
    local body_y = header_y + Theme.line
    local body_h = Theme.header_height
    self.top_rect = Geom:new{ x = 0, y = 0, w = w, h = body_y + body_h + Theme.line }
    self.header = { line_y = header_y, body_y = body_y, body_h = body_h, bottom_line_y = body_y + body_h }

    local icon_y = body_y + math.floor((body_h - icon) / 2 + 0.5)
    -- The back chevron where the book menu's is (Contents, the firmware's AppHeader), so it
    -- doesn't jump between them as the firmware's does (dp(8) in here, MainMenuTopPanel.qml)
    local back = Theme.headerIconRect(dp(10), Theme.status_bar_height + Theme.line)
    local contents = Geom:new{ x = dp(8) + icon + dp(10), y = icon_y, w = icon, h = icon }
    local last = Geom:new{ x = w - dp(4) - icon, y = icon_y, w = icon, h = icon }
    local search = Geom:new{ x = last.x - dp(10) - icon, y = icon_y, w = icon, h = icon }
    self.top_buttons = {
        { id = "back", icon = "back", pressed = "back_inv", rect = back },
        { id = "contents", icon = "list_menu", pressed = "list_menu_inv", rect = contents },
        { id = "search", icon = "search", pressed = "search_inv", rect = search },
        { id = "koreader", icon = "desktop_app_settings", pressed = "desktop_app_settings_f", rect = last },
    }
    self.title_rect = Geom:new{ x = contents.x + contents.w, y = body_y, w = search.x - contents.x - contents.w, h = body_h }

    -- Bottom, from the screen's edge up: the slider with the page number at its right, the
    -- buttons. The slider is the panel's last row, with under it the room the buttons have
    -- under them; the number in a column as wide as the longest there can be (the last
    -- page's), so the slider doesn't change with the page
    self.slider = Slider:new{ pointer = "fw2_slider_icon", dot = dp(4), thin = 1, rect = Geom:new{} }
    local pointer_h = self.slider.pointer_size.h
    self.pager_count = self.page_count
    local widest = string.rep("8", #tostring(self.page_count))
    local number_w = Draw.textWidth(widest .. " / " .. widest, Theme.face("body_small"))
    local slider_y = h - math.floor(dp(21.2)) - pointer_h
    self.pager_rect = Geom:new{ x = w - dp(30) - number_w, y = slider_y, w = number_w, h = pointer_h }
    self.slider_rect = Geom:new{ x = dp(30), y = slider_y, w = self.pager_rect.x - dp(8) - dp(30), h = pointer_h }
    self.slider.rect = self.slider_rect
    -- The buttons' row: the icon with the same room under it as over
    local row_h = icon + 2 * math.floor(dp(21.2))
    local row_y = self.slider_rect.y - row_h
    self.bottom_line_y = row_y - Theme.line
    self.bottom_rect = Geom:new{ x = 0, y = self.bottom_line_y, w = w, h = h - self.bottom_line_y }
    self.row_rect = Geom:new{ x = dp(33), y = row_y, w = w - 2 * dp(33), h = row_h }

    -- The buttons, from the left, each a column of the firmware's four wide
    local button_w = math.floor(self.row_rect.w / math.max(COLUMNS, #BUTTONS))
    local button_icon_y = row_y + dp(21.2)
    self.bottom_buttons = {}
    for i, b in ipairs(BUTTONS) do
        local cell = Geom:new{ x = self.row_rect.x + (i - 1) * button_w, y = row_y, w = button_w, h = row_h }
        self.bottom_buttons[i] = {
            id = b.id, icon = b.icon, pressed = b.pressed, cell = cell,
            rect = Geom:new{ x = cell.x + math.floor((button_w - icon) / 2), y = button_icon_y, w = icon, h = icon },
        }
    end
end

-- Page numbers ---------------------------------------------------------------------------

function Menu:readPages()
    self.page = self.ui:getCurrentPage()
    self.page_count = self.ui.document:getPageCount()
    -- The number's column is as wide as the last page's number; laid out again if the book
    -- has got another count of pages (KOReader laying it out in the background)
    if self.page_count ~= self.pager_count then
        self:layout(self.dimen.w, self.dimen.h)
    end
end

function Menu:pageAt(x)
    if self.page_count <= 1 then return 1 end
    return math.floor(1 + self.slider:fractionAt(x) * (self.page_count - 1) + 0.5)
end

function Menu:pageFraction(page)
    if self.page_count <= 1 then return 0 end
    return (page - 1) / (self.page_count - 1)
end

-- A button's icon, or pressed, its pressed look: the theme's, or where the button or the
-- theme hasn't one, made from the icon
local function paintButton(bb, b, pressed)
    if not pressed then
        Draw.icon(bb, b.icon, b.rect)
    elseif not (b.pressed and Draw.icon(bb, b.pressed, b.rect)) then
        Draw.iconInvertedCircle(bb, b.icon, b.rect)
    end
end

function Menu:paintTop(bb)
    local w = self.dimen.w
    self.status_bar:paintTo(bb, 0, 0)
    local hd = self.header
    Draw.fill(bb, 0, hd.line_y, w, Theme.line, Theme.BLACK)
    Draw.fill(bb, 0, hd.body_y, w, hd.body_h, Theme.WHITE)
    Draw.fill(bb, 0, hd.bottom_line_y, w, Theme.line, Theme.BLACK)
    for _, b in ipairs(self.top_buttons) do
        paintButton(bb, b, self.pressed == b.id)
    end
    local tr = self.title_rect
    Draw.text(bb, Book.title(self.ui), Theme.face("body"), tr)
    -- Pressed, the firmware's TextButton: white on black across the toolbar's height
    if self.pressed == "title" then Draw.invertRegion(bb, tr.x, tr.y, tr.w, tr.h) end
end

function Menu:paintBottom(bb)
    local w, h = self.dimen.w, self.dimen.h
    Draw.fill(bb, 0, self.bottom_line_y, w, Theme.line, Theme.BLACK)
    Draw.fill(bb, 0, self.bottom_line_y + Theme.line, w, h - self.bottom_line_y - Theme.line, Theme.WHITE)

    if self.drag_page then
        -- The chapter in place of the buttons, in the middle of their row
        local chapter = self.ui.toc and self.ui.toc:getTocTitleByPage(self.drag_page) or ""
        if chapter ~= "" then Draw.text(bb, chapter, Theme.facePoints(9), self.row_rect) end
    else
        for _, b in ipairs(self.bottom_buttons) do
            paintButton(bb, b, self.pressed == b.id)
        end
    end

    -- While it's dragged the bar follows the finger exactly, not the page's position, and
    -- the pointer hides
    self.slider:paintTo(bb, self:pageFraction(self.page), self.drag_x, self.drag_page ~= nil)
    -- The number at the slider's right, its middle on the slider's line; while the slider
    -- is dragged, the page it would go to
    Draw.text(bb, string.format("%d / %d", self.drag_page or self.page, self.page_count),
        Theme.face("body_small"), self.pager_rect, "right")
end

function Menu:paintTo(bb, x, y)
    -- While the slider is dragged only the bottom panel changes; the top is already on
    -- screen, and nothing beneath has been redrawn
    if not self.bottom_only then self:paintTop(bb) end
    self.bottom_only = nil
    self:paintBottom(bb)
end

function Menu:show()
    UIManager:show(self)
    UIManager:setDirty(nil, "ui", self.top_rect)
    UIManager:setDirty(nil, "ui", self.bottom_rect)
end

function Menu:onClose()
    self:cancelDrag()
    UIManager:close(self)
    -- One refresh over both panels, so they go together: KOReader only merges refreshes
    -- that overlap, and the panels' don't, so two would go to the screen one after the other
    UIManager:setDirty(nil, "ui", self.top_rect:combine(self.bottom_rect))
    return true
end

-- A turn of the device (the G-Sensor's): KOReader sends it to the window on top alone, and
-- the menu, up over the page, kept it from the reader beneath, which only turned once the
-- menu was closed (the user, 2026-12-10). Passed on, the page turns with the menu up: turned
-- upside down the menu is drawn again with the page; turned on its side or back, main.lua
-- puts it up again laid out for the screen as it is (its onSetDimensions).
function Menu:onSetRotationMode(mode)
    self:cancelDrag()
    self.ui:handleEvent(Event:new("SetRotationMode", mode))
    return true
end

-- The menu turns with the page (turns.lua, which asks this of a window over the page): it's
-- main.lua that closes it as the page is laid out again and puts it up anew, so there's
-- nothing to do here
function Menu:onSetDimensions() end

-- Whether a point is on the slider's row, which is easier to hit than its pointer
local function inSliderRow(self, pos)
    local r = self.slider_rect
    return pos.y >= r.y - dp(10) and pos.y < r.y + r.h + dp(10)
end

-- The slider: its row, but for the page number at its right
function Menu:inSlider(pos)
    local r = self.slider_rect
    return pos.x < r.x + r.w and inSliderRow(self, pos)
end

-- The page number, which asks for a page to go to: all of the row from where the slider ends
function Menu:inPager(pos)
    local r = self.slider_rect
    return pos.x >= r.x + r.w and inSliderRow(self, pos)
end

-- The toolbar's buttons and title, and the panel's buttons (Overlay:controlAt)
function Menu:controlAt(pos)
    local function control(id, rect)
        return Overlay.control(self, "pressed", id, rect, function() self:runAction(id) end)
    end
    for _, b in ipairs(self.top_buttons) do
        if pos:intersectWith(b.rect) then return control(b.id, b.rect) end
    end
    if pos:intersectWith(self.title_rect) then return control("title", self.title_rect) end
    if self.drag_page then return nil end
    for _, b in ipairs(self.bottom_buttons) do
        if pos:intersectWith(b.cell) then return control(b.id, b.rect) end
    end
end

function Menu:onTap(_, ges)
    local pos = ges.pos
    -- The first of two taps on the page, if it was one: a tap anywhere else isn't the second
    local page_tapped = self.page_tapped
    self.page_tapped = nil
    if pos:intersectWith(self.status_bar:getHandleArea()) then
        self:runAction("panel")
        return true
    end
    if self:tapControl(pos) then return true end
    if pos:intersectWith(self.top_rect) then return true end
    if self:inSlider(pos) then
        self:goToPage(self:pageAt(pos.x))
        return true
    end
    if self:inPager(pos) then
        self:runAction("go_to")
        return true
    end
    if pos:intersectWith(self.bottom_rect) then return true end

    -- A double tap anywhere on the page closes the menu, as one opens it (the user,
    -- 2026-12-10; a tap did until then). With a window up KOReader sends no double taps,
    -- only taps as they're made: the second of two close together is the double tap, and
    -- a tap alone does nothing
    local at = ges.time or time.now()
    if page_tapped and at >= page_tapped and time.to_s(at - page_tapped) <= Menu.DOUBLE_TAP_S then
        return self:onClose()
    end
    self.page_tapped = at
    return true
end

function Menu:onPan(_, ges)
    -- A drag of the slider is one that starts on it: not one that only passes over its row
    -- (a flick down the page ending there went to the page under the finger)
    if not self.drag_page and not self:inSlider(ges.start_pos or ges.pos) then return true end
    local x = self.slider:clampX(ges.pos.x)
    if x == self.drag_x then return true end
    local first = self.drag_page == nil
    self.drag_x = x
    self.drag_page = self:pageAt(x)
    -- Each pan only moves the bar; the panel is redrawn by the throttle, at the latest
    -- position
    if first then
        A2.begin()
        self:drawDrag("ui")
    else
        self.drag_throttle:poke()
    end
    return true
end

-- The panel changes in black and white while it's dragged, as the firmware's does
function Menu:drawDrag(mode)
    self.bottom_only = true
    self:redraw(self.bottom_rect, mode or "a2")
end

function Menu:endDrag(x)
    self:cancelDrag()
    self:goToPage(self:pageAt(x))
end

function Menu:cancelDrag()
    self.drag_throttle:cancel()
    self.drag_page, self.drag_x, self.bottom_only = nil, nil, nil
    A2.finish()
end

function Menu:onPanRelease(_, ges)
    if self.drag_page then self:endDrag(ges.pos.x) end
    return true
end

-- A quick drag ends as a swipe (sometimes after some pans), whose pos is where it started;
-- the page is where it was let go
function Menu:onSwipe(_, ges)
    -- A swipe down from the top bars opens the PocketBook's panel, as a tap on the status
    -- bar's handle does
    if Features.panel_swipe and ges.direction == "south" and ges.pos:intersectWith(self.top_rect) then
        self:cancelDrag()
        self:runAction("panel")
        return true
    end
    if self.drag_page or self:inSlider(ges.pos) then
        self:endDrag((ges.end_pos or ges.pos).x)
    end
    return true
end

function Menu:onHold()
    return true
end

Menu.onHoldPan = Menu.onPan
Menu.onHoldRelease = Menu.onPanRelease

function Menu:goToPage(page)
    if page ~= self.page then
        if self.ui.link then self.ui.link:addCurrentLocationToStack() end
        self.ui:handleEvent(Event:new("GotoPage", page))
    end
    self:readPages()
    self:redraw(self.bottom_rect)
end

-- What a button sends KOReader, the menu closed
local EVENTS = {
    -- Leaves KOReader for the device's own library, as the firmware's reader does
    back = "Exit",
    search = "ShowFulltextSearchInput",
    go_to = "ShowGotoDialog",
    -- KOReader's bottom menu (ReaderConfig's ShowConfigMenu, as its own gesture action)
    settings = "ShowConfigMenu",
}

-- What the menu's own buttons open, through the callbacks it's given: { callback, its
-- argument }
local OPENS = {
    contents = { "open_contents" },
    -- The book's title: the plugin's Book info, as the firmware's
    title = { "open_contents", "info" },
    info = { "open_contents", "info" },
    bookmarks = { "open_contents", "bookmarks" },
    notes = { "open_contents", "notes" },
    koreader = { "open_settings" },
    dictionaries = { "open_dictionaries" },
    replay = { "open_contents", "replay" },
}

function Menu:runAction(id)
    -- The panel opens over the menu
    if id == "panel" then
        if self.open_panel then self.open_panel() end
        return
    end
    self:onClose()
    local open = OPENS[id]
    if open then
        if self[open[1]] then self[open[1]](open[2]) end
    else
        self.ui:handleEvent(Event:new(EVENTS[id]))
    end
end

return Menu
