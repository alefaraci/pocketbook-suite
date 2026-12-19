--[[--
PocKoBook: the reading statistics' screen, the whole of the app "Stats" (statsapp.lua
starts it; launchers/Stats.app is its icon in the PocketBook's home screen). An app of
its own, not KOReader: it reads what KOReader has written of the reading.

The firmware's status bar and a header as the Contents screen's (with a house for the back
chevron: it leads to the home screen, the user's, 2026-12-17; the title, a line), then the page, and at the bottom a dot for each of the two pages: all the
books together (statspageall.lua), and the books one by one under their covers
(statspagebooks.lua).

- From the first page a swipe to the left, as turning a page, shows the second; from the
  second a swipe to the right anywhere but over the covers (where it changes book) shows
  the first. The page keys: forward from the first page to the second, then along the
  books; back along the books and, from the first book, to the first page. Back on the
  first page and forward on the last book do nothing: the keys never leave the screen.
- A tap on the chosen book's cover asks the firmware to open the book (its OpenBook, as in
  PocketBook's published inkview.h): it opens with what reads such books, KOReader where
  that's set, and this app stays behind.
- A long press on a cover opens a menu: Reset statistics, after a question, deletes what was
  read of the book; Delete statistics asks (statsdelete.lua) whether to take the book out of
  the list alone, its statistics still in the totals, or to delete them too. These write
  KOReader's database (statsdb.lua's erase) and the note of the books taken out of the list.
- A tap on a goal's row of the first page changes the goal (goaldialog.lua).
- The status bar's handle, a swipe down from the top and the Menu key (the one that lowers
  the panel on the home screen) open the PocketBook's own panel (systempanel.lua).
- Along the edges the light and the warmth, and a diagonal swipe for a full refresh, as in a
  book (appgestures.lua).
- Upright only, as the home screen: a turn of the device is taken and dropped.
- The house sends the app behind (the firmware's GoToBackground, which KOReader's
  own declarations don't have), so that the next tap on its icon finds it at once. Each
  time it comes back in front the statistics are read anew: KOReader writes them each time
  it leaves the screen. Closed from the task manager, the app ends.

Until 2026-12-09 the screen was shown inside KOReader, by a patch and a set of rules for
when to show and hide it: for the firmware a KOReader started from the statistics' icon was
the statistics' app, and it never says why it brings an app back. As an app of its own none
of that is needed. That version is in the repository's history under the tag
statistiche-dentro-koreader.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")

local AppGestures = require("pockobook/appgestures")
local AppScreen = require("pockobook/appscreen")
local Draw = require("pockobook/draw")
local LightDrag = require("pockobook/lightdrag")
local Overlay = require("pockobook/overlay")
local PbMessage = require("pockobook/pbmessage")
local StatsDb = require("pockobook/statsdb")
local StatsMath = require("pockobook/statsmath")
local StatsPageAll = require("pockobook/statspageall")
local StatsPageBooks = require("pockobook/statspagebooks")
local StatusBar = require("pockobook/statusbar")
local Theme = require("pockobook/theme")
local Widgets = require("pockobook/statswidgets")

local Screen = Device.screen
local dp = Theme.dp

local StatsScreen = Overlay:extend{
    name = "pockobook_stats",
    -- The page shown: 1, all the books; 2, the books one by one
    page = 1,
    pages = 2,
}

-- The one on the screen, if any
local shown

local function targets()
    local ok, Goals = pcall(require, "pockobook/statsgoals")
    return ok and Goals.get() or { day = 30, week = 5, month = 2, year = 12 }
end

-- The plugin's own file for the statistics (settings/pockobook-statistiche.lua): the note
-- of the books finished and when (statsdb.lua), that of the books taken out of the list
-- (hidden), and the goals
local function store()
    return require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/pockobook-statistiche.lua")
end

function StatsScreen:init()
    self.covers_fullscreen = true
    AppScreen.settle()
    self:load()
    self.page_all = StatsPageAll:new{ screen = self }
    self.page_books = StatsPageBooks:new{ screen = self, books = self:listed() }
    self:keys{ NextPage = "PgFwd", PrevPage = "PgBack" }
    if self.key_events then self.key_events.OpenPanel = { { "Menu" } } end
    self:layout()
    self:checkWifiSwitch()
end

-- The statistics as they are now: data (statsdb.lua's), summary (statsmath.lua's, all the
-- books together), or error with nothing to show
function StatsScreen:load()
    self.now = os.time()
    local ok, data = pcall(function()
        local env = StatsDb.env()
        env.now = self.now
        -- The finished books' note, kept up as the books are read through
        local stored, settings = pcall(store)
        local finished = stored and settings:readSetting("finished")
        if type(finished) ~= "table" then finished = {} end
        local changed = false
        env.finished = finished
        env.remember = function(md5, time) finished[md5], changed = time, true end
        env.forget = function(md5) finished[md5], changed = nil, true end
        -- The books taken out of the list, dropped from the note as they're read again
        local hidden = stored and settings:readSetting("hidden")
        if type(hidden) ~= "table" then hidden = {} end
        env.hidden = hidden
        env.unhide = function(key) hidden[key], changed = nil, true end
        local read = StatsDb.load(env)
        if stored and changed and not read.error then
            settings:saveSetting("finished", finished)
            settings:saveSetting("hidden", next(hidden) and hidden or nil)
            settings:flush()
        end
        return read
    end)
    if not ok then
        logger.warn("PocKoBook stats: the statistics weren't read:", data)
        data = { error = "unreadable" }
    end
    self.data, self.error, self.summary = data, data.error, nil
    if not data.error then
        local summed, summary = pcall(StatsMath.summary, data, targets(), self.now)
        if summed then
            self.summary = summary
        else
            logger.warn("PocKoBook stats: the statistics weren't summed:", summary)
            self.error = "unreadable"
        end
    end
end

-- The books of the second page: all but those taken out of the list
function StatsScreen:listed()
    local books = {}
    for _i, book in ipairs(self.data.books or {}) do
        if not book.hidden then books[#books + 1] = book end
    end
    return books
end

-- A book's statistics changed: erase deletes what was read of it, hide takes it out of the
-- list. Then everything is read and counted again.
function StatsScreen:change(book, erase, hide)
    local ok, done = pcall(function()
        if erase and not StatsDb.erase(StatsDb.env(), book) then return false end
        local settings = store()
        local finished, hidden = settings:readSetting("finished"), settings:readSetting("hidden")
        if erase and book.md5 and type(finished) == "table" then finished[book.md5] = nil end
        if hide then
            if type(hidden) ~= "table" then hidden = {} end
            hidden[StatsDb.key(book)] = os.time()
            settings:saveSetting("hidden", hidden)
        end
        settings:flush()
        return true
    end)
    if not ok then logger.warn("PocKoBook stats: a book's statistics weren't changed:", done) end
    StatsScreen.refresh()
    if not (ok and done) then PbMessage.info{ text = _("The statistics couldn't be changed.") } end
end

-- A title short enough for a dialog: sixty characters at most
local function shortTitle(book)
    local title = book.title ~= "" and book.title or "–"
    local short = title:match("^" .. ("[%z\1-\127\194-\244][\128-\191]*"):rep(60))
    return short and short ~= title and short .. "…" or title
end

--- Reset statistics, from a cover's menu: asked first.
function StatsScreen:askReset(book)
    local text = T(_("Reset the statistics of “%1”, as if it had never been read?"), shortTitle(book))
    if not book.file then text = text .. "\n" .. _("The book isn't on the reader any more: it leaves the list too.") end
    PbMessage.question{
        text = text, no_text = _("Cancel"), yes_text = _("Reset"),
        on_yes = function() self:change(book, true, false) end,
    }
end

--- Delete statistics, from a cover's menu: from the list alone, or from the totals too.
function StatsScreen:askDelete(book)
    self.delete_dialog = require("pockobook/statsdelete"):new{
        title = shortTitle(book),
        on_done = function(everything) self:change(book, everything, true) end,
    }
    self.delete_dialog:show()
end

function StatsScreen:layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self:listen{ "tap", "hold", "swipe" }
    if not self.status_bar or self.status_bar.width ~= w then
        self.status_bar = StatusBar:new{ width = w, owner = self }
    end
    local header_y = Theme.status_bar_height + Theme.line
    self.header = Geom:new{ x = 0, y = header_y, w = w, h = Theme.status_bar_height_panel }
    self.back_rect = Theme.headerIconRect(dp(10), header_y)
    self.header_line_y = header_y + self.header.h - Theme.line
    -- The two pages' dots, in a strip at the bottom
    local dots_h = dp(26)
    self.dots = Geom:new{ x = 0, y = h - dots_h, w = w, h = dots_h }
    local body_y = self.header_line_y + Theme.line
    self.body = Geom:new{ x = 0, y = body_y, w = w, h = self.dots.y - body_y }
    self.page_all:layout(self.body)
    self.page_books:layout(self.body)
end

-- The page shown
function StatsScreen:shownPage()
    return self.page == 2 and self.page_books or self.page_all
end

-- Shows page 1 or 2. The second has pictures: its refreshes are dithered, as KOReader's
-- own of a picture (and as the Contents screen's Book info)
function StatsScreen:showPage(page)
    if page == self.page then return end
    self.page = page
    self.dithered = page == 2 or nil
    self:redraw()
end

--- A tap on the chosen book's cover: the firmware is asked to open the book.
function StatsScreen:openBook(file)
    AppScreen.openBook(file)
end

--- A goal is changed (a tap on its row of the first page): the little window for it, then
--- the goals counted again and the page drawn.
function StatsScreen:editGoal(id)
    local ok, err = pcall(function()
        local Goals = require("pockobook/statsgoals")
        -- Kept, to be closed with the screen if that goes first
        self.goal_dialog = require("pockobook/goaldialog"):new{
            id = id,
            value = Goals.get()[id],
            on_done = function(value)
                Goals.set(id, value)
                local s = self.summary
                if s then s.goals = StatsMath.goals(Goals.get(), s.by_day, s.finished_times, self.now) end
                self:redraw()
            end,
        }
        self.goal_dialog:show()
    end)
    if not ok then logger.warn("PocKoBook stats: the goal wasn't changed:", err) end
end

function StatsScreen:openPanel()
    return AppScreen.openPanel(function() return shown ~= nil end)
end
StatsScreen.onOpenPanel = StatsScreen.openPanel

function StatsScreen:paintTo(bb, x, y)
    local w = self.dimen.w
    Draw.fill(bb, 0, 0, w, self.dimen.h, Theme.WHITE)
    -- A page that can't be drawn leaves the way out in place, and says why in the log
    local page = self:shownPage()
    local ok, err = pcall(page.paintTo, page, bb)
    if not ok then logger.warn("PocKoBook stats: the page wasn't drawn:", err) end
    self.status_bar:paintTo(bb, 0, 0)
    Draw.icon(bb, self.pressed_back and "home_inv" or "home", self.back_rect)
    Draw.text(bb, _("Reading statistics"):upper(), Theme.face("body"),
        Geom:new{ x = 0, y = self.header.y, w = w, h = self.header.h - Theme.line })
    Draw.fill(bb, 0, self.header_line_y, w, Theme.line, Theme.BLACK)

    -- A dot for each page, the shown one's filled: the size, the line and the spacing of
    -- the dots under the books of the PocketBook's home screen, measured on a screenshot
    -- of it (17 pixels across, a line of 3, 39 from one's middle to the next's), with
    -- smooth edges as there (the user's, 2026-12-08)
    local across = math.floor(dp(7.8) + 0.5)
    local line = math.max(2, math.floor(dp(1.4) + 0.5))
    local apart = dp(18)
    local cx = math.floor(w / 2 - (self.pages - 1) * apart / 2)
    local cy = self.dots.y + math.floor(self.dots.h / 2)
    for i = 1, self.pages do
        Widgets.dot(bb, cx + (i - 1) * apart, cy, across, line, i == self.page)
    end
end

function StatsScreen:controlAt(pos)
    if pos:intersectWith(self.back_rect) then
        return Overlay.control(self, "pressed_back", true, self.back_rect, function() self:leave() end)
    end
end

function StatsScreen:onTap(_arg, ges)
    if ges.pos:intersectWith(self.status_bar:getHandleArea()) then return self:openPanel() end
    if self:tapControl(ges.pos) then return true end
    self:shownPage():onTap(ges.pos)
    return true
end

function StatsScreen:onHold(_arg, ges)
    if self.page == 2 then self.page_books:onHold(ges.pos) end
    return true
end

function StatsScreen:onSwipe(_arg, ges)
    -- Down from the status bar or the header: the PocketBook's panel, as in a book
    if ges.direction == "south" and ges.pos.y < self.body.y then return self:openPanel() end
    if self.page == 1 then
        if ges.direction == "west" then self:showPage(2) end
    elseif not self.page_books:onSwipe(ges) and ges.direction == "east" then
        self:showPage(1)
    end
    return true
end

function StatsScreen:onNextPage()
    if self.page == 1 then
        self:showPage(2)
    elseif self.page_books:step(1) then
        self:redraw()
    end
    return true
end

function StatsScreen:onPrevPage()
    if self.page == 2 then
        if self.page_books:step(-1) then self:redraw() else self:showPage(1) end
    end
    return true
end

-- The screen is upright or upside down, as the device is held, by itself (AppScreen.settle),
-- and never on its side; anything else that asks for a turn is taken and dropped
function StatsScreen:onSetRotationMode()
    return true
end
StatsScreen.onSwapRotation = StatsScreen.onSetRotationMode
StatsScreen.onIterateRotation = StatsScreen.onSetRotationMode
StatsScreen.onInvertRotation = StatsScreen.onSetRotationMode

-- (Behind, the app stays until it's closed from the task manager. For a day, 2026-12-09, it
-- ended by itself after a few minutes behind: on the reader it didn't, and the user closes
-- the apps himself.)

-- Behind: the status bar's icons aren't looked at every few seconds meanwhile
function StatsScreen:onSuspend()
    StatusBar.pause()
    AppScreen.behind()
end

-- Back in front: what KOReader has read meanwhile is read anew
function StatsScreen:onResume()
    AppScreen.front()
    AppScreen.stopNightWatch()
    StatsScreen.refresh()
end

-- The Wi-Fi switch of the PocketBook's panel, for the status bar's icon
function StatsScreen:checkWifiSwitch()
    AppScreen.checkWifiSwitch(self, function() return shown == self end)
end

--- Leaves for the PocketBook's home screen, the app still running behind. On a firmware
--- that can't do that, the app ends.
function StatsScreen:leave()
    if not AppScreen.goBehind() then StatsScreen.close() end
end

-- The light along the edges, and the full refresh
AppGestures.add(StatsScreen)

--- Shows the screen, unless it's shown already. Returns it.
function StatsScreen.open()
    if shown then return shown end
    shown = StatsScreen:new{}
    UIManager:show(shown, "ui")
    return shown
end

--- Closes the screen: with nothing else shown, the app ends.
function StatsScreen.close()
    local screen = shown
    if not screen then return end
    shown = nil
    LightDrag.cancel()
    screen:letGoTouch()
    -- A goal's little window goes with the page
    if screen.goal_dialog then
        pcall(screen.goal_dialog.onClose, screen.goal_dialog)
        screen.goal_dialog = nil
    end
    if screen.delete_dialog then
        pcall(screen.delete_dialog.onClose, screen.delete_dialog)
        screen.delete_dialog = nil
    end
    if screen.page_books then screen.page_books:free() end
    AppScreen.stopNightWatch()
    UIManager:close(screen, "ui")
end

--- Reads the statistics again and draws the page shown.
function StatsScreen.refresh()
    local screen = shown
    if not screen then return end
    AppScreen.readSettings()
    -- The book chosen in the cover flow stays the chosen one, and the covers already read
    -- and turned are kept for the books still there
    local before = screen.page_books
    local chosen = before.books[before.flow.index]
    local place = before.flow.index
    screen:load()
    screen.page_books = StatsPageBooks:new{ screen = screen, books = screen:listed() }
    -- (one that has left the list: the book now in its place)
    screen.page_books.flow.index = math.max(1, math.min(place, #screen.page_books.books))
    for i, book in ipairs(screen.page_books.books) do
        if chosen and book.md5 ~= nil and book.md5 == chosen.md5 then screen.page_books.flow.index = i end
    end
    screen:layout()
    screen.page_books.flow:adopt(before.flow)
    screen:checkWifiSwitch()
    -- Without the screen's flash: coming back in front the firmware has just shown the page
    -- with one of its own, as it does for its apps, and a second one here was one too many
    screen:redraw(screen.dimen, "ui")
end

return StatsScreen
