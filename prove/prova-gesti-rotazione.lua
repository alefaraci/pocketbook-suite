-- PocKoBook: what was changed on 2026-12-10 about the reader menu's gesture, the Settings
-- screen's dots and the turning of the screen, tried off the reader with stand-ins for
-- KOReader:
-- - the menu opens on a double tap in the middle of the page, not on a tap; with KOReader's
--   own double tap off, on two taps close together (main.lua); and closes on a double tap
--   on the page, not on a tap (menu.lua);
-- - a turn of the device with the menu up is passed on to the reader, and the menu is put
--   up again where the screen's shape changed (menu.lua, main.lua);
-- - the dots of the Settings screen's path go back a page, however deep (settings.lua);
-- - of the plugin's apps Stats is upright or upside down only and Quotes turns every way,
--   while the PocketBook's G-Sensor is on, and both start upright whatever way KOReader
--   was last closed (appscreen.lua; Quotes' own laying out is in prova-quotes-schermata.lua);
-- - a book opens the way the device is held (systemgsensor.lua); behind, KOReader and the
--   apps look at the way the device is held every second and draw the turn into their own
--   memory of the screen, with nothing sent to the screen (held.lua); the reader menu is
--   closed as KOReader goes behind (main.lua);
-- - a page's highlight boxes are forgotten when a chapter is laid out again (highlightboxes.lua).
-- Not what the reader's screen shows: that is seen on the reader.
-- From the repository's root:   luajit prove/prova-gesti-rotazione.lua
local Fake = dofile("prove/finto-koreader.lua")
local fake = Fake.install()
local loaded = package.loaded

loaded["ui/event"] = { new = function(_class, name, ...) return { name = name, handler = "on" .. name, args = { ... } } end }
local clock = 0 -- KOReader's time, in millionths of a second
loaded["ui/time"] = { now = function() return clock end, to_s = function(t) return t / 1e6 end }
local function class() -- as KOReader's widgets: extend gives a table whose instances look into it
    local c = {}
    function c:extend(o)
        o = o or {}
        setmetatable(o, { __index = self })
        return o
    end
    function c:new(o) return setmetatable(o or {}, { __index = self }) end
    return c
end

-- The Settings screen's dots ---------------------------------------------------------------
fake.Theme.fromDesign = function(px) return fake.Theme.dp(px * 160 / 300) end
loaded["ui/widget/infomessage"] = class()
loaded["pockobook/icons"] = { widget = function() return nil end }
loaded["pockobook/overlay"] = class()
for _i, name in ipairs{ "choice", "dragscroll", "pagebuttons", "statusbar" } do
    loaded["pockobook/" .. name] = class()
end
local SettingsScreen = require("pockobook/settings")

local function crumbsOf(titles)
    local pages = {}
    for i, title in ipairs(titles) do pages[i] = { title = title, items = {} } end
    local screen = setmetatable({ header_line_y = 244, crumb_h = 100, dimen = { w = Fake.width }, pages = pages },
        { __index = SettingsScreen })
    screen:paintCrumbs(Fake.bb())
    return screen.crumbs
end

-- The first page: KOReader's tabs, without its file browser, and Magic Lens' own page last,
-- under the firmware's rabbit in a hat (the user, 2026-12-14)
do
    local Features = loaded["pockobook/features"]
    local was = Features.replay
    local function firstPage(book)
        book.menu = { tab_item_table = {
            { icon = "appbar.navigation" }, { icon = "appbar.filebrowser", callback = function() end },
            { icon = "appbar.settings" },
        } }
        return setmetatable({ ui = book }, { __index = SettingsScreen }):rootPage()
    end
    Features.replay = true
    local page = firstPage({ rolling = {} })
    assert(#page.items == 3 and page.items[3].text == "Magic Lens" and page.items[3].pockobook_icon == "ci_hidden_network")
    assert(type(page.items[3].sub_item_table_func) == "function" and page.items[3].callback == nil)
    for _i, item in ipairs(page.items) do
        assert(item.pockobook_icon ~= "e3_menu_file" and item.callback == nil, "KOReader's file browser is among the rows")
    end
    -- a book without flowing text has no Magic Lens, nor has the plugin with the switch off
    assert(#firstPage({}).items == 2)
    Features.replay = false
    assert(#firstPage({ rolling = {} }).items == 2)
    Features.replay = was
end

-- Deep down, where only the page shown has room (the user's photo): the dots are the one
-- way back, to the page before
local deep = crumbsOf{ "Impostazioni", "Strumenti", "Sincronizzare la posizione di lettura",
    "Comportamento di sincronizzazione" }
assert(#deep == 2, "deep down the path shows the dots and the page: " .. #deep)
assert(deep[1].level == 3, "the dots go back a page, not to the first: " .. tostring(deep[1].level))
assert(deep[2].level == 4)
-- Where the pages all show, the dots are the page before too
local two = crumbsOf{ "Impostazioni", "Strumenti", "Sincronizzare la posizione di lettura" }
assert(#two == 3 and two[1].level == 2 and two[2].level == 2 and two[3].level == 3)
-- A page under the first: the dots are the first
local one = crumbsOf{ "Impostazioni", "Strumenti" }
assert(#one == 2 and one[1].level == 1)

-- A turn of the device with the reader menu up ---------------------------------------------
loaded["device"].screen = { getWidth = function() return Fake.width end, getHeight = function() return Fake.height end }
for _i, name in ipairs{ "a2", "book", "slider", "throttle" } do
    loaded["pockobook/" .. name] = class()
end
local Menu = require("pockobook/menu")
local sent, drags = {}, 0
local menu = setmetatable({
    ui = { handleEvent = function(_ui, event) sent[#sent + 1] = event end },
    cancelDrag = function() drags = drags + 1 end,
}, { __index = Menu })
assert(menu:onSetRotationMode(2) == true, "the menu takes the turn")
assert(#sent == 1 and sent[1].name == "SetRotationMode" and sent[1].args[1] == 2,
    "and passes it on to the reader as it came")
assert(drags == 1, "a drag of the slider ends with the turn")

-- The menu closes on a double tap on the page: a tap alone, or two far apart, leave it up
local function point(x, y)
    return { x = x, y = y, intersectWith = function(pos, r) return pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end }
end
local closed, pressed = 0, 0
local up = setmetatable({
    status_bar = { getHandleArea = function() return { x = 600, y = 0, w = 64, h = 100 } end },
    top_rect = { x = 0, y = 0, w = 1264, h = 250 }, bottom_rect = { x = 0, y = 1400, w = 1264, h = 280 },
    slider_rect = { x = 60, y = 1550, w = 900, h = 60 },
    tapControl = function(_menu, pos) if pos.y >= 1400 and pos.y < 1500 then pressed = pressed + 1 return true end end,
    onClose = function() closed = closed + 1 return true end,
}, { __index = Menu })
local function tapAt(x, y, after)
    clock = clock + after * 1e6
    return up:onTap(nil, { pos = point(x, y), time = clock })
end
assert(tapAt(600, 800, 5) == true and closed == 0, "a tap on the page leaves the menu up")
assert(tapAt(620, 820, 2) == true and closed == 0, "and so does another, later")
assert(tapAt(600, 800, 0.2) == true and closed == 1, "a second one soon after closes it")
closed = 0
tapAt(600, 800, 5)
assert(tapAt(300, 1450, 0.1) == true and pressed == 1 and closed == 0, "a tap on a button is the button's")
assert(tapAt(600, 800, 0.1) == true and closed == 0, "and the tap on the page before it is no longer the first of two")
assert(tapAt(600, 800, 0.1) == true and closed == 1)

-- The apps' way up -------------------------------------------------------------------------
-- KOReader's device as far as the turning goes: the screen's way up (0 upright, 1 and 3 on
-- a side, 2 upside down), the sensor's word turned into a turn of the screen, the lock that
-- keeps it upright or upside down, the turning on and off
local Device = loaded["device"]
local Screen = Device.screen
Screen.DEVICE_ROTATED_UPRIGHT = 0
local rotation, locked, has_sensor, system_on, held = 1, false, true, true, 2
function Screen:getRotationMode() return rotation end
function Screen:setRotationMode(mode) rotation = mode end
function Device:hasGSensor() return has_sensor end
function Device:lockGSensor(on) locked = on end
local Input = {}
function Input:voidEv() end
function Input:handleMiscGyroEv(ev)
    local to = ev.value
    if locked then
        if to ~= rotation and to % 2 == rotation % 2 then rotation = to end
    elseif to ~= rotation then
        return loaded["ui/event"]:new("SetRotationMode", to)
    end
end
Device.input = setmetatable({ input = { translateInkViewOrientation = function(v) return v end } }, { __index = Input })
Device.input.handleGyroEv = Input.handleMiscGyroEv
function Device:toggleGSensor(on)
    self.input.handleGyroEv = on and self.input.handleMiscGyroEv or self.input.voidEv
end
G_reader_settings = { isTrue = function() return false end }
loaded["pockobook/features"].system_gsensor = true
loaded["pockobook/systemgsensor"] = { system = function() return system_on end }
loaded["pockobook/inkview"] = { load = function() return { GetGSensorOrientation = function() return held end } end }
-- KOReader's timers and drawing, as far as the looking behind goes
local UIManager = loaded["ui/uimanager"]
local timers, repaints, sent = {}, 0, 0
function UIManager:scheduleIn(_seconds, fn) timers[#timers + 1] = fn end
function UIManager:unschedule(fn)
    for i = #timers, 1, -1 do if timers[i] == fn then table.remove(timers, i) end end
end
function UIManager:forceRePaint()
    repaints = repaints + 1
    Screen:refreshFullImp() -- KOReader sends what it has drawn to the screen
end
function Screen:refreshFullImp() sent = sent + 1 end
local function second() -- a second passes: the timers due run
    local due = timers
    timers = {}
    for _i, fn in ipairs(due) do fn() end
end
local AppScreen = require("pockobook/appscreen")
local Held = require("pockobook/held")

-- Stats: KOReader last closed on its side, the device held upside down: upside down
AppScreen.settle()
assert(locked == true and rotation == 2, "upright first, then upside down as it's held: " .. rotation)
-- turned onto a side it stays as it is; turned upright it follows
Device.input:handleGyroEv({ value = 3 })
assert(rotation == 2)
Device.input:handleGyroEv({ value = 0 })
assert(rotation == 0)
-- held on a side as it opens: upright, never on its side
rotation, held = 3, 1
AppScreen.settle()
assert(rotation == 0, "Stats never opens on its side: " .. rotation)
-- the G-Sensor off in the PocketBook's panel: upright, and no turn is taken
rotation, held, system_on = 1, 2, false
AppScreen.settle()
assert(rotation == 0)
Device.input:handleGyroEv({ value = 2 })
assert(rotation == 0, "with the G-Sensor off nothing turns")
-- on again when the app is back in front
system_on = true
AppScreen.followSensor()
Device.input:handleGyroEv({ value = 2 })
assert(rotation == 2)

-- Quotes: every way. As it opens, the way it's held is taken at once; later turns are the
-- screen's own to take, whatever window is on top
local turns = {}
rotation, held = 2, 3
AppScreen.settle(function(mode) turns[#turns + 1] = mode end)
assert(locked == false and rotation == 3 and #turns == 0, "opened on the side it's held on: " .. rotation)
Device.input:handleGyroEv({ value = 0 })
assert(#turns == 1 and turns[1] == 0 and rotation == 3, "a later turn is given to the screen, which sets it")
assert(Device.input:handleGyroEv({ value = 3 }) == nil and #turns == 1, "the way it is already is no turn")
-- off in the panel: no turn reaches the screen
system_on = false
AppScreen.followSensor()
Device.input:handleGyroEv({ value = 0 })
assert(#turns == 1)
system_on = true
AppScreen.followSensor()
Device.input:handleGyroEv({ value = 0 })
assert(#turns == 2, "and on again, through the same watch")
-- No sensor: upright, nothing else
rotation, has_sensor, locked = 1, false, "untouched"
AppScreen.settle()
assert(rotation == 0 and locked == "untouched")
has_sensor = true

-- Behind: the way the device is held is looked at every second, and a turn is drawn into
-- the app's own memory of the screen with nothing sent to the screen
rotation, held, system_on = 1, 0, true
AppScreen.settle() -- Stats, upright
UIManager:forceRePaint()
assert(sent == 1, "in front, what is drawn is sent to the screen")
repaints, sent = 0, 0
AppScreen.behind()
second()
assert(rotation == 0 and repaints == 0, "held as it was: nothing is drawn")
held = 2
second()
assert(rotation == 2 and repaints == 1 and sent == 0, "turned upside down behind: drawn, and not sent to the screen")
held = 1
second()
assert(rotation == 2 and repaints == 1, "onto a side: Stats stays as it is, as the home screen")
-- the G-Sensor switched off meanwhile: no more turns
system_on, held = false, 0
second()
assert(rotation == 2 and repaints == 1)
-- back in front: the looking ends, and the screen's refreshes are KOReader's own again
system_on = true
AppScreen.front()
assert(#timers == 0, "no look is left waiting")
second()
UIManager:forceRePaint()
assert(sent == 1 and rawget(Screen, "refreshFullImp") ~= nil and rawget(Screen, "refreshUIImp") == nil,
    "what was the screen's own is its own again, and nothing else is left on it")
-- a failure in the taking doesn't leave the screen's refreshes held back
assert(Held.quietly(function() error("failed") end) == false)
sent = 0
UIManager:forceRePaint()
assert(sent == 1)

-- A book opens the way the device is held ---------------------------------------------------
loaded["pockobook/inkview"].load = function() return { GetGSensorOrientation = function() return held end } end
loaded["pockobook/systemgsensor"] = nil
local SystemGSensor = require("pockobook/systemgsensor")
Device.input = setmetatable({ input = { translateInkViewOrientation = function(v) return v end } }, { __index = Input })
Device.input.handleGyroEv = Input.handleMiscGyroEv
local to_reader = {}
local reader = { handleEvent = function(_ui, event) to_reader[#to_reader + 1] = event end }
rotation, locked, held = 1, false, 0
-- (the windows on the screen, the topmost first: the book's alone)
local windows = { reader }
function UIManager:topdown_widgets_iter()
    local i = 0
    return function() i = i + 1 return windows[i] end
end
function UIManager:isWidgetShown(widget)
    for _i, w in ipairs(windows) do if w == widget then return true end end
    return false
end
local dirtied = 0
function UIManager:setDirty() dirtied = dirtied + 1 end
-- (the reader turns the screen when it's told to)
reader.handleEvent = function(_ui, event)
    to_reader[#to_reader + 1] = event
    rotation = event.args[1]
end
assert(SystemGSensor.takeHeld(reader) == true and #to_reader == 1 and to_reader[1].name == "SetRotationMode"
    and to_reader[1].args[1] == 0, "last closed on its side, held upright: the reader is told to turn upright")
assert(SystemGSensor.takeHeld(reader) == false and #to_reader == 1, "held as the page is: nothing")
-- KOReader's turning off: nothing
rotation = 1
Device.input.handleGyroEv = Input.voidEv
assert(SystemGSensor.takeHeld(reader) == false and #to_reader == 1)
Device.input.handleGyroEv = Input.handleMiscGyroEv

-- Behind, the book open at each look is turned; KOReader's message for the turn isn't shown
local Notification = { notify = function() error("a message for a turn made behind") end }
loaded["ui/widget/notification"] = Notification
loaded["apps/reader/readerui"] = { instance = reader }
loaded["pockobook/systempanel"] = { isOpen = function() return false end }
reader.document = {}
SystemGSensor.follow = function() end
rotation, held, repaints, sent, to_reader = 0, 3, 0, 0, {}
reader.handleEvent = function(_ui, event)
    Notification.notify()
    rotation = event.args[1]
end
-- KOReader, going behind, holds its input back: its handler of a turn is put aside and
-- one that does nothing is in its place until it's back in front (Input:inhibitInput).
-- The look behind goes by the one put aside (the user, 2026-12-14: back from the home
-- screen the page showed the old way, then turned)
local function inhibit(on)
    local input = Device.input
    if on then
        if not input._gyro_ev_handler then
            input._gyro_ev_handler = input.handleGyroEv
            input.handleGyroEv = input.voidEv
        end
    elseif input._gyro_ev_handler then
        input.handleGyroEv = input._gyro_ev_handler
        input._gyro_ev_handler = nil
    end
end
SystemGSensor.watchHeld()
inhibit(true)
second()
assert(rotation == 3 and repaints == 1 and sent == 0, "turned and drawn behind, nothing sent to the screen")
assert(pcall(Notification.notify) == false, "KOReader's message is its own again")
-- what KOReader draws later for that turn (the chapter laid out again, the book loaded
-- anew) isn't sent to the screen either, until KOReader is back in front
UIManager:forceRePaint()
assert(sent == 0, "after a turn behind nothing is sent to the screen until KOReader is back")
-- a passing message of KOReader's over the page doesn't keep the page from turning
windows = { { toast = true }, reader }
held = 0
second()
assert(rotation == 0)
-- with the PocketBook's panel over the page (the page shows under it) nothing is turned
loaded["pockobook/systempanel"].isOpen = function() return true end
held = 3
second()
assert(rotation == 0, "under the PocketBook's panel the page isn't turned")
loaded["pockobook/systempanel"].isOpen = function() return false end
held = 0
-- back in front: the screen's refreshes are KOReader's own again
SystemGSensor.stopHeld()
inhibit(false)
assert(#timers == 0)
UIManager:forceRePaint()
assert(sent == 1, "back in front, what is drawn is sent to the screen")
-- KOReader's turning off: nothing is turned behind
Device.input.handleGyroEv = Input.voidEv
SystemGSensor.watchHeld()
inhibit(true)
held = 3
second()
assert(rotation == 0, "with KOReader's turning off the page stays as it is")
SystemGSensor.stopHeld()
inhibit(false)
Device.input.handleGyroEv = Input.handleMiscGyroEv

-- The G-Sensor switched while KOReader is behind: what KOReader put aside is set too, so
-- that back in front it turns (or doesn't) as the switch says, not as it was on leaving
loaded["pockobook/systemgsensor"] = nil
SystemGSensor = require("pockobook/systemgsensor")
local ignore = true -- KOReader's own setting: it doesn't turn with the device
G_reader_settings = {
    isTrue = function(_s, key) return key == "input_ignore_gsensor" and ignore end,
    delSetting = function() ignore = false end,
    saveSetting = function() ignore = true end,
}
Device.input.handleGyroEv = Input.voidEv
system_on = true
loaded["pockobook/inkview"].load = function()
    return { GetGSensorOrientation = function() return held end, IsGSensorEnabled = function() return system_on and 1 or 0 end,
        SetGSensorEnabled = function() end }
end
loaded["datastorage"] = { getSettingsDir = function() return os.getenv("TMPDIR") or "/tmp" end }
inhibit(true)
assert(SystemGSensor.follow() == true and ignore == false, "switched on in the panel: KOReader's setting follows")
inhibit(false)
assert(Device.input.handleGyroEv == Device.input.handleMiscGyroEv, "and back in front KOReader takes the sensor's turns")
system_on = false
inhibit(true)
assert(SystemGSensor.follow() == true and ignore == true)
inhibit(false)
assert(Device.input.handleGyroEv == Device.input.voidEv, "switched off behind: back in front it takes none")
system_on = true
SystemGSensor.follow()
assert(Device.input.handleGyroEv == Device.input.handleMiscGyroEv)

-- A turn with the plugin's screens over the page ---------------------------------------------
-- KOReader sends the sensor's turn to the window on top alone: a screen of the plugin's
-- over the page kept it (the user, 2026-12-14: the contents, bookmarks, notes,
-- dictionaries, book info and replay didn't turn). Now every turn is taken where the
-- sensor's word is read, as in the app Quotes: the page is told, and each screen of the
-- plugin's over it is laid out again
local Turns = require("pockobook/turns")
if not Screen.getSize then function Screen:getSize() return { w = Fake.width } end end
Turns.install()
Turns.install() -- once
local laid = 0
local screen = { pockobook_overlay = true, onSetDimensions = function() laid = laid + 1 end }
reader.handleEvent = function(_ui, event) rotation = event.args[1] end
rotation, held, windows, timers = 0, 0, { screen, reader }, {}
assert(Device.input:handleGyroEv({ value = 3 }) == nil and rotation == 3 and laid == 1,
    "onto a side under the Contents screen: the page turns and the screen is laid out again")
assert(Device.input:handleGyroEv({ value = 1 }) == nil and rotation == 1 and laid == 1,
    "side to side the shape is the same: turned, nothing laid out again")
-- a window that can't be laid out again (a popup, KOReader's dictionary): turned upside
-- down at once, onto a side or back once it has closed
local popup = {}
windows = { popup, screen, reader }
Device.input:handleGyroEv({ value = 3 })
assert(rotation == 3, "between the sides, at once, whatever is on top")
held = 0
Device.input:handleGyroEv({ value = 0 })
assert(rotation == 3 and laid == 1 and #timers == 1, "back upright waits for the popup to close")
second()
assert(rotation == 3 and #timers == 1, "still up: still waiting")
windows = { screen, reader }
second()
assert(rotation == 0 and laid == 2 and #timers == 0, "closed: the turn is taken")
-- held back the way the screen is before the popup closes: nothing left to take
windows = { popup, screen, reader }
held = 3
Device.input:handleGyroEv({ value = 3 })
assert(rotation == 0 and #timers == 1)
held = 0
second()
assert(rotation == 0 and #timers == 0, "held as the screen is again: no more waiting")
-- a screen closed by the reader's own turning (the reader menu, main.lua) isn't laid out
windows = { screen, reader }
reader.handleEvent = function(_ui, event)
    rotation = event.args[1]
    windows = { reader }
end
Device.input:handleGyroEv({ value = 3 })
assert(rotation == 3 and laid == 2)
reader.handleEvent = function(_ui, event) rotation = event.args[1] end
-- a window of KOReader's own that takes a turn by itself (its lists, its text editor) is
-- sent it as KOReader does
windows = { { onSetRotationMode = function() end }, reader }
held = 0
local own_way = Device.input:handleGyroEv({ value = 0 })
assert(own_way and own_way.name == "SetRotationMode" and rotation == 3, "KOReader's own window takes its turn itself")
windows = { reader }
assert(Device.input:handleGyroEv({ value = 0 }) == nil and rotation == 0, "the page alone: turned, as ever")
rotation = 3
-- the book being opened isn't on the screen yet: nothing is over it
windows = { popup }
held = 0
assert(SystemGSensor.takeHeld(reader) == true and rotation == 0, "a book opens the way the device is held")
-- no book open (KOReader's file browser): the turn is KOReader's own to send
loaded["apps/reader/readerui"].instance = nil
local event = Device.input:handleGyroEv({ value = 3 })
assert(event and event.name == "SetRotationMode" and rotation == 0)
loaded["apps/reader/readerui"].instance = reader
Turns.forget()
timers = {}

-- Highlights after a chapter is laid out again ----------------------------------------------
local HighlightBoxes = require("pockobook/highlightboxes")
local resets, layouts = 0, 0
local book = {
    rolling = { nb_partial_rerenderings = 0, handlePartialRerendering = function(this)
        if layouts == this.nb_partial_rerenderings then return end
        this.nb_partial_rerenderings = layouts
        return "repaint"
    end },
    view = { resetHighlightBoxesCache = function() resets = resets + 1 end },
}
HighlightBoxes.install(book)
assert(book.rolling:handlePartialRerendering() == nil and resets == 0, "nothing laid out again: the boxes are kept")
layouts = 1
assert(book.rolling:handlePartialRerendering() == "repaint" and resets == 1, "a chapter laid out again: forgotten")
assert(book.rolling:handlePartialRerendering() == nil and resets == 1)
HighlightBoxes.install({ view = {} }) -- a PDF: no reader to wrap

-- The double tap that opens the reader menu ------------------------------------------------
-- main.lua, with a stand-in for all it requires but what the gesture goes through
local stand_in
stand_in = setmetatable({}, {
    __index = function(_t, key)
        if key == "extend" or key == "new" then
            return function(_self, o) return setmetatable(o or {}, { __index = stand_in }) end
        end
        return stand_in
    end,
    __call = function() return stand_in end,
})
local shown_widgets, ticks = {}, {}
loaded["ui/uimanager"] = {
    isWidgetShown = function(_m, widget) return shown_widgets[widget] == true end,
    nextTick = function(_m, fn) ticks[#ticks + 1] = fn end,
}
local menus = 0
loaded["pockobook/menu"] = {
    DOUBLE_TAP_S = Menu.DOUBLE_TAP_S,
    new = function(_class, o)
        menus = menus + 1
        function o:show() shown_widgets[self] = true end
        function o:onClose() shown_widgets[self] = nil end
        return o
    end,
}
for name in pairs(loaded) do
    if name:match("^pockobook/") and name ~= "pockobook/menu" and name ~= "pockobook/l10n" then loaded[name] = nil end
end
-- Drawing while behind as far as main.lua asks it: the drawing done, quietly or not
local quiet = 0
loaded["pockobook/held"] = { quietly = function(fn) quiet = quiet + 1 return fn() end }
-- No replay is being waited for (replayrun.lua), as the stand-in would answer yes
loaded["pockobook/replayrun"] = { isWaiting = function() return false end }
local panel_open = false
loaded["pockobook/systempanel"] = setmetatable({ isOpen = function() return panel_open end }, { __index = function() return function() end end })
table.insert(package.loaders, 2, function(name)
    if name == "main" then return nil end
    return function() return stand_in end
end)
Device.input.disable_double_tap = false
local PocKoBook = require("main")

local zones = {}
-- The plugin's own functions alone: what it hasn't set is nil, as in KOReader, not the stand-in
local plugin = setmetatable({
    ui = { document = {}, registerTouchZones = function(_ui, list) for _i, z in ipairs(list) do zones[z.id] = z end end },
}, { __index = function(_t, key) return rawget(PocKoBook, key) end })
-- KOReader's zone for the tap at the top (its defaults.lua), which the plugin takes over
G_defaults = { readSetting = function(_s, key)
    if key == "DTAP_ZONE_MENU_EXT" then return { x = 0, y = 0, w = 1, h = 1/8 } end
end }
plugin:registerZones()
local tap, double = zones.readermenu_tap, zones.pockobook_menu_double_tap
-- The tap at the top no longer opens KOReader's top menu: taken over, and left to fall
-- through to the page's turn
local top = zones.readermenu_ext_tap
assert(top and top.ges == "tap" and top.handler() == false, "the tap at the top is the plugin's, and does nothing")
assert(top.screen_zone.ratio_y == 0 and top.screen_zone.ratio_w == 1 and top.screen_zone.ratio_h == 1/8,
    "the tap at the top keeps KOReader's zone")
assert(top.overrides[1] == "readermenu_tap", "ahead of the middle's tap, as KOReader's was")
assert(tap and tap.ges == "tap", "the middle's tap is still the plugin's (links and highlights go ahead of it)")
assert(double and double.ges == "double_tap", "the menu's own zone is a double tap")
-- (the double tap anywhere on the page, the user, 2026-12-14; the tap that stands in for it
-- while KOReader tells no double taps stays in the middle, where a tap does nothing else)
assert(double.screen_zone.ratio_x == 0 and double.screen_zone.ratio_y == 0 and double.screen_zone.ratio_w == 1
    and double.screen_zone.ratio_h == 1, "the double tap is the whole page's")
assert(tap.screen_zone.ratio_w == 1/2, "the tap's zone is still the middle")
do
    local ahead = {}
    for _i, id in ipairs(double.overrides) do ahead[id] = true end
    for _i, id in ipairs({ "double_tap_left_side", "double_tap_right_side", "double_tap_top_left_corner",
        "double_tap_top_right_corner", "double_tap_bottom_left_corner", "double_tap_bottom_right_corner" }) do
        assert(ahead[id], "ahead of the Gestures plugin's " .. id)
    end
end

-- The plugin's screens as actions of KOReader's, for its gestures (the user, 2026-12-14):
-- told to its dispatcher by name, each opening the Contents screen at its tab
do
    local told = {}
    local Dispatcher = { registerAction = function(_d, name, value) told[name] = value return true end }
    local kept_dispatcher = package.loaded["dispatcher"]
    package.loaded["dispatcher"] = Dispatcher
    -- (main.lua took its dispatcher as it loaded: the function is given ours through its upvalue)
    local i = 1
    while true do
        local name = debug.getupvalue(PocKoBook.onDispatcherRegisterActions, i)
        if not name then break end
        if name == "Dispatcher" then debug.setupvalue(PocKoBook.onDispatcherRegisterActions, i, Dispatcher) end
        i = i + 1
    end
    plugin:onDispatcherRegisterActions()
    local want = { pockobook_contents = "contents", pockobook_bookmarks = "bookmarks", pockobook_notes = "notes",
        pockobook_magic_lens = "replay" }
    local n = 0
    for name, value in pairs(told) do
        n = n + 1
        assert(want[name] == value.arg and value.event == "PockobookShow" and value.category == "none"
            and value.reader == true and type(value.title) == "string" and value.title:find("^PocKoBook: "), name)
    end
    assert(n == 4, n)
    -- the event an action sends: the screen at its tab; an unknown tab opens nothing
    local shown = {}
    local UIManager = require("ui/uimanager")
    local kept_top, top = rawget(UIManager, "getTopmostVisibleWidget"), nil
    UIManager.getTopmostVisibleWidget = function() return top end
    local kept_show = rawget(plugin, "showContents")
    plugin.showContents = function(_p, tab) shown[#shown + 1] = tab end
    for _name, tab in pairs(want) do assert(plugin:onPockobookShow(tab) == true) end
    table.sort(shown)
    assert(table.concat(shown, ",") == "bookmarks,contents,notes,replay", table.concat(shown, ","))
    assert(plugin:onPockobookShow("info") == true and plugin:onPockobookShow(nil) == true and #shown == 4)
    -- (not over the reader menu or another of the plugin's screens; over a window of KOReader's, yes)
    top = { pockobook_overlay = true }
    assert(plugin:onPockobookShow("notes") == true and #shown == 4)
    top = {}
    assert(plugin:onPockobookShow("notes") == true and #shown == 5)
    UIManager.getTopmostVisibleWidget = kept_top
    plugin.showContents = kept_show
    package.loaded["dispatcher"] = kept_dispatcher
end

-- KOReader telling double taps from taps: a tap does nothing and is taken (no page turns
-- from the middle), a double tap opens the menu
assert(tap.handler({ time = clock }) == true and menus == 0, "a tap in the middle opens nothing")
clock = clock + 0.2e6
assert(tap.handler({ time = clock }) == true and menus == 0, "nor a second one KOReader sent as a tap")
assert(double.handler({ time = clock }) == true and menus == 1, "a double tap opens the menu")

-- KOReader not telling them apart: two taps close together are the double tap
Device.input.disable_double_tap = true
menus = 0
clock = clock + 10e6
assert(tap.handler({ time = clock }) == true and menus == 0, "the first tap opens nothing")
clock = clock + 0.3e6
assert(tap.handler({ time = clock }) == true and menus == 1, "the second, soon after, opens the menu")
clock = clock + 0.3e6
assert(tap.handler({ time = clock }) == true and menus == 1, "a third isn't the second of another pair")
clock = clock + 0.9e6
assert(tap.handler({ time = clock }) == true and menus == 1, "two taps far apart aren't a double tap")
clock = clock + 0.2e6
assert(tap.handler({ time = clock }) == true and menus == 2)
-- A tap made while KOReader was telling them apart isn't the first of a pair afterwards
clock = clock + 10e6
tap.handler({ time = clock })
Device.input.disable_double_tap = false
clock = clock + 0.1e6
tap.handler({ time = clock })
Device.input.disable_double_tap = true
clock = clock + 0.1e6
assert(tap.handler({ time = clock }) == true and menus == 2)

-- The screen's shape changed with the menu up: it's put up again once KOReader is done
menus, ticks = 0, {}
plugin:showMenu()
local first = plugin.menu
assert(menus == 1 and shown_widgets[first])
plugin:onSetDimensions()
assert(not shown_widgets[first] and plugin.menu == nil, "the menu laid out for the old shape is closed")
assert(#ticks == 1, "and one for the new shape asked for")
ticks[1]()
assert(menus == 2 and plugin.menu ~= first and shown_widgets[plugin.menu], "which is then up")
-- Without the menu up, none is put up
ticks = {}
plugin.menu:onClose()
plugin:onSetDimensions()
assert(#ticks == 0 and plugin.menu == nil)

-- KOReader goes behind with the menu up: it's closed, drawn without it quietly; unless the
-- PocketBook's panel, opened from the menu, is what is over it
plugin:showMenu()
local up_menu = plugin.menu
panel_open = true
plugin:onSuspend()
assert(shown_widgets[up_menu] and plugin.menu == up_menu, "under the panel the menu stays")
panel_open, quiet = false, 0
plugin:onSuspend()
assert(not shown_widgets[up_menu] and plugin.menu == nil and quiet == 1, "behind, the menu is closed")
plugin:onSuspend()
assert(quiet == 1, "with no menu up there's nothing to draw")

print("ok")
