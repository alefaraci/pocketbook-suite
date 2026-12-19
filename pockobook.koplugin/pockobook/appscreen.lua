--[[--
What the screens of the plugin's own apps share (Stats, statsscreen.lua; Quotes,
quotesscreen.lua): each is a small program of its own beside KOReader (app.lua), with the
firmware's status bar on top, and neither has the plugin's main.lua to do these for it.

- The way up: with the device, Stats upright or upside down only, Quotes every way.
- The PocketBook's panel, from the status bar, and the dark mode switched there.
- KOReader's settings as they are now, its gestures' among them, read and never written.
- The Wi-Fi switch, for the status bar's icon.
- KOReader's dictionary, for a word looked up in an app.
- Leaving for the home screen with the app still running behind (the firmware's
  GoToBackground, which KOReader's own FFI doesn't declare), and asking the firmware to
  open a book (its OpenBook, as in PocketBook's published inkview.h): it opens with what
  reads such books, KOReader where that is set.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Held = require("pockobook/held")
local InkView = require("pockobook/inkview")

local Screen = Device.screen

local AppScreen = {}

-- The way up -----------------------------------------------------------------------------
-- With the PocketBook's G-Sensor on, an app turns with the device (the user, 2026-12-10):
-- - Stats upright or upside down only, as the PocketBook's home screen: held on its side
--   it stays as it is. Its pages are drawn for the screen upright.
-- - Quotes every way, laid out again for the screen on its side.
-- With the G-Sensor off an app is upright.
--
-- KOReader starts the screen the way KOReader itself was last closed (Device:init, its
-- closed_rotation_mode): on its side, if a book was last read so. An app starts upright,
-- then takes the way the device is held.

local on_turn -- what takes a turn of the device, for an app that turns every way

-- Every turn the sensor tells of is given to on_turn, whatever window is on top. KOReader
-- sends a turn as an event to the window on top alone (a menu or the keyboard over the
-- page would keep it from the screen), so it's taken where the sensor's word is read
-- (Input:handleMiscGyroEv, which also has KOReader's rules: the turning off, the lock)
local function watchTurns()
    local input = Device.input
    if input.pockobook_turns then return end
    input.pockobook_turns = true
    local own = input.handleMiscGyroEv
    local function watched(this, ev)
        local event = own(this, ev)
        if event and event.handler == "onSetRotationMode" and on_turn then
            on_turn(event.args and event.args[1])
            return nil
        end
        return event
    end
    if input.handleGyroEv == own then input.handleGyroEv = watched end
    input.handleMiscGyroEv = watched
end

--- The app turns with the device only while the PocketBook's own G-Sensor is on, as its
--- home screen: asked of the firmware (systemgsensor.lua) as the app opens and each time
--- it's back in front (the panel's shortcut may have changed it meanwhile; KOReader's
--- setting, which the app started with, follows it only once KOReader is in front). On a
--- firmware that can't be asked, KOReader's setting.
function AppScreen.followSensor()
    pcall(function()
        if not Device:hasGSensor() then return end
        local on
        if require("pockobook/features").system_gsensor then on = require("pockobook/systemgsensor").system() end
        if on == nil then on = not G_reader_settings:isTrue("input_ignore_gsensor") end
        -- (behind too, where KOReader holds its input back: held.lua)
        Held.setTurning(on)
    end)
end

--- For a screen being made: upright, then the way the device is held now.
--- turn: for a screen that turns every way, what takes a later turn (it's given the way
--- up to take, KOReader's Screen.DEVICE_ROTATED_...); the turn held at the start is taken
--- here, before the screen is laid out. Without it the screen is upright or upside down
--- only: KOReader's own lock of the orientation, this program's alone and never saved
--- (Device:lockGSensor: Input:handleMiscGyroEv then turns the screen between the two by
--- itself and has everything on it drawn again, and drops a turn onto a side).
--- The way the device is held is asked of the firmware and given to KOReader as a turn of
--- the device (held.lua), as KOReader does coming back in front on this reader
--- (PocketBookPowerD:afterResume); behind, AppScreen.behind sees to it.
function AppScreen.settle(turn)
    on_turn = nil
    local ok, err = pcall(function()
        if Screen:getRotationMode() ~= Screen.DEVICE_ROTATED_UPRIGHT then
            Screen:setRotationMode(Screen.DEVICE_ROTATED_UPRIGHT)
        end
        if not Device:hasGSensor() then return end
        Device:lockGSensor(not turn)
        if turn then
            watchTurns()
            on_turn = function(mode) if mode then Screen:setRotationMode(mode) end end
        end
        AppScreen.followSensor()
        Held.give()
        -- For the log, should an app be found the wrong way up: how it started
        logger.info("PocKoBook app: starts", turn and "turning every way" or "upright or upside down",
            "held", tostring(Held.now()), "screen", tostring(Screen:getRotationMode()))
    end)
    on_turn = turn
    if not ok then logger.warn("PocKoBook app: the way the device is held wasn't taken:", err) end
end

--- The app has gone behind (its screen's onSuspend): until it's back in front, its screen
--- is kept the way the device is held, by the same rules (held.lua), so that the firmware,
--- bringing the app back, finds it already turned, and Stats is upright or upside down
--- as the home screen has become meanwhile. The G-Sensor is asked of the firmware at each
--- look: its switch may be changed in the meantime.
function AppScreen.behind()
    if not Device:hasGSensor() then return end
    Held.watch(function()
        local before = Screen:getRotationMode()
        AppScreen.followSensor()
        Held.give()
        return Screen:getRotationMode() ~= before
    end)
end

--- The app is back in front (its screen's onResume).
function AppScreen.front()
    Held.stop()
    AppScreen.followSensor()
end

-- The dark mode while the PocketBook's panel is open over the app: looked at every so often
-- (seconds) and taken at once, as the plugin does inside KOReader (systemnight.lua's watch):
-- taken only once the panel had closed, the page showed the old way for a moment first
local NIGHT_WATCH_S = 0.25
local NIGHT_WATCH_MAX_S = 300
local night_watch

function AppScreen.stopNightWatch()
    if night_watch then
        UIManager:unschedule(night_watch)
        night_watch = nil
    end
end

-- up(): whether the app's screen is still shown
local function watchNight(up)
    AppScreen.stopNightWatch()
    -- Inverted by the firmware, the page changes with the switch by itself
    if require("pockobook/systemnight").is_native then return end
    local checks = math.floor(NIGHT_WATCH_MAX_S / NIGHT_WATCH_S)
    night_watch = function()
        local ok, turned = pcall(function()
            return require("pockobook/systemnight").match(Screen, G_reader_settings:isTrue("night_mode"))
        end)
        if ok and turned and up() then UIManager:setDirty("all", "full") end
        checks = checks - 1
        if ok and up() and checks > 0 then UIManager:scheduleIn(NIGHT_WATCH_S, night_watch) else night_watch = nil end
    end
    UIManager:scheduleIn(NIGHT_WATCH_S, night_watch)
end

--- Opens the PocketBook's panel over the app. up(): whether the app's screen is still shown.
function AppScreen.openPanel(up)
    local ok, SystemPanel = pcall(require, "pockobook/systempanel")
    if ok and SystemPanel.open() then watchNight(up) end
    return true
end

--- The Wi-Fi switch of the PocketBook's panel, for the status bar's icon (on but idle):
--- asked as inside KOReader the plugin asks it (main.lua's checkWifiSwitch). The screen's
--- bar is drawn again only if the answer isn't the one it showed, and the screen is up().
function AppScreen.checkWifiSwitch(screen, up)
    pcall(function()
        local NetAgent = require("pockobook/netagent")
        if not NetAgent.available() then return end
        local before = NetAgent.switchKnown()
        NetAgent.checkSwitch(function(on)
            if up() and on ~= nil and on ~= before then screen:redraw(screen.status_bar.dimen) end
        end)
    end)
end

--- KOReader's settings as they are now, read and never written (app.lua read them once, as
--- the app started), and the screen's night mode: the PocketBook's own dark mode, whether
--- KOReader is running or not, or on a firmware that doesn't tell it KOReader's.
function AppScreen.readSettings()
    pcall(function()
        local fresh = require("luasettings"):open(require("datastorage"):getDataDir() .. "/settings.reader.lua")
        if type(fresh.data) ~= "table" or next(fresh.data) == nil then return end
        G_reader_settings.data = fresh.data
    end)
    pcall(function()
        local SystemNight = require("pockobook/systemnight")
        -- Inverted by the firmware (app.lua), there's nothing to turn
        if not SystemNight.is_native then SystemNight.match(Screen, G_reader_settings:isTrue("night_mode")) end
    end)
end

--- KOReader's gesture settings for a book, as its Gestures plugin keeps them
--- (settings/gestures.lua), read and never written: { [gesture] = its actions }, for
--- lightdrag.lua's edges. Missing or broken, the warmth at the left and the brightness at the
--- right, as the user has them.
function AppScreen.gestures()
    local ok, gestures = pcall(function()
        local file = require("datastorage"):getSettingsDir() .. "/gestures.lua"
        return require("luasettings"):open(file):readSetting("gesture_reader")
    end)
    if ok and type(gestures) == "table" and next(gestures) ~= nil then return gestures end
    return { one_finger_swipe_left_edge_up = { increase_frontlight_warmth = true },
             one_finger_swipe_right_edge_up = { increase_frontlight = true } }
end

--- The plugin's keyboard in the app too, if the plugin has it on (keyboard.lua tells its
--- place by an open book, and an app has none).
function AppScreen.keyboard()
    local ok, err = pcall(function()
        if not require("pockobook/features").keyboard then return end
        local Keyboard = require("pockobook/keyboard")
        Keyboard.everywhere()
        Keyboard.install()
    end)
    if not ok then logger.warn("PocKoBook app: the keyboard keeps KOReader's look:", err) end
end

--- KOReader's dictionary, for looking a word up in an app as in a book: its own module,
--- with in place of the open book just what it and its window ask of one. Made once.
--- settings: the settings of the book the word is of (a table, as its file has them), for
--- the dictionaries chosen for that book; none without. Then dictionary:onLookupWord(word, true).
--- KOReader's own list of the words looked up isn't added to, and nothing is added to
--- its vocabulary (its plugin for that isn't here). The window is as the plugin has it in
--- KOReader (dictlite.lua), less Wikipedia's W: there is no Wikipedia to ask here.
local dictionary
function AppScreen.dictionary(settings)
    if not dictionary then
        local ui = { menu = { registerToMainMenu = function() end } }
        local dict = require("apps/reader/modules/readerdictionary"):new{ ui = ui }
        dict.disable_lookup_history = true
        ui.dictionary = dict
        -- What the window asks of the book: another word looked up, a dictionary preferred
        function ui:handleEvent(event) return dict:handleEvent(event) end
        pcall(function()
            local Features = require("pockobook/features")
            if Features.dictionary_wikipedia and Features.dictionary_hide_pencil then
                require("pockobook/dictlite").install(nil, true, false, true,
                    Features.dictionary_hide_query)
            end
        end)
        dictionary = dict
    end
    settings = type(settings) == "table" and settings or {}
    dictionary:onReadSettings{
        readSetting = function(_self, key) return settings[key] end,
        has = function(_self, key) return settings[key] ~= nil end,
        isTrue = function(_self, key) return settings[key] == true end,
        delSetting = function() end,
    }
    -- The order of the dictionaries for these settings, the last book's forgotten
    dictionary:updateSdcvDictNamesOptions()
    return dictionary
end

--- Asks the firmware to open a book; true if it was asked.
function AppScreen.openBook(file)
    local iv = InkView.load("open book", "int OpenBook(const char *path, const char *parameters, int flags);", { "OpenBook" })
    local ok, result = pcall(function() return iv.OpenBook(file, "", 0) end)
    logger.info("PocKoBook app: the firmware asked to open", file, iv and ok and tostring(result) or "(it can't be)")
    return iv and ok or false
end

--- Leaves for the PocketBook's home screen, the app still running behind; false on a
--- firmware that can't do that.
function AppScreen.goBehind()
    local iv = InkView.load("app background", "void GoToBackground(void);", { "GoToBackground" })
    local ok, err = pcall(function() iv.GoToBackground() end)
    if iv and ok then return true end
    logger.warn("PocKoBook app: no GoToBackground:", iv and err or "not in the firmware")
    return false
end

return AppScreen
