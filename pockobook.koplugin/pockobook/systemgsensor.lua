--[[--
PocKoBook: KOReader's turning of the screen with the device kept the same as the
PocketBook's own "G-Sensor" (the panel's shortcut), both ways, as systemnight.lua keeps the
night mode the same as the system's dark mode:
- when a book opens, when KOReader is back in front, and all the while the PocketBook's
  panel is open over it, KOReader takes the system's setting;
- whenever KOReader's own changes (the Auto switch of the plugin's Rotate sheet, KOReader's
  menu or a gesture), the system's is set the same.

Before this the two were apart: the Rotate sheet's Auto changed KOReader's setting alone
(input_ignore_gsensor), the panel's shortcut the PocketBook's alone (user, 2026-12-08).

The firmware's side is the pair of functions its own panel uses (control_panel_mgr.app),
which libinkview exports though its headers don't:
- `int IsGSensorEnabled(void)`: non-zero while the G-Sensor is on;
- `void SetGSensorEnabled(int)`: turns it on or off.
Their names were found on this reader's firmware by a look through the library's and the
panel's names (a temporary patch, 2026-12-08). Their arguments and results aren't
documented, and that patch didn't get to see them at work: taken to be as IsBluetoothEnabled
and its like. So each is tried with care the first time it's called in a start of KOReader:
a small file is made in KOReader's settings folder before the call and removed after it. If
KOReader doesn't come back from the call, the file is still there at the next start, and
nothing here is tried again (and it's logged) until the file is deleted:
settings/pockobook-sensore-in-prova.

KOReader's side: every change goes through DeviceListener:onToggleGSensor, which is wrapped
to set the system's after it. Taking the system's setting does what that function does
(the setting, then Device:toggleGSensor) without its message on the screen; behind, where
KOReader holds its input back, through held.lua's setTurning, or the change would be undone
on the way back (the user, 2026-12-14: the page didn't always turn with the G-Sensor on).

The page itself is kept the way the device is held (takeHeld, watchHeld): as a book opens,
back in front, and all the while KOReader is behind. The turn is taken by turns.lua, with
the plugin's screens over the page.

Only inside an InkView app such as KOReader, and on a device with the sensor. Elsewhere, or
on firmware without the functions, nothing is synced.
]]

local Device = require("device")
local Held = require("pockobook/held")
local InkView = require("pockobook/inkview")
local Turns = require("pockobook/turns")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local SystemGSensor = {}

-- The file that is there while a firmware function is first called (see above)
function SystemGSensor.guardFile()
    return require("datastorage"):getSettingsDir() .. "/pockobook-sensore-in-prova"
end

-- The firmware's functions, or false
local function getSystem()
    return InkView.load("G-Sensor", [[
        int IsGSensorEnabled(void);
        void SetGSensorEnabled(int);
    ]], { "IsGSensorEnabled", "SetGSensorEnabled" })
end

local proven = {} -- the functions that have come back from a call, this start
local given_up = false

-- A firmware function called; its result (true for none), or nil when it can't be
local function call(name, ...)
    if given_up then return nil end
    local iv = getSystem()
    if not iv then return nil end
    local guard = not proven[name] and SystemGSensor.guardFile()
    if guard then
        local left = io.open(guard, "r")
        if left then
            left:close()
            given_up = true
            logger.warn("PocKoBook: the G-Sensor isn't synced: KOReader didn't come back from a call of the firmware's last time. Delete", guard, "to try again")
            return nil
        end
        local f = io.open(guard, "w")
        if f then f:write(name, "\n") f:close() end
    end
    local args = { ... }
    local ok, value = pcall(function() return iv[name](unpack(args)) end)
    if guard then
        os.remove(guard)
        proven[name] = true
    end
    if not ok then
        logger.warn("PocKoBook: the firmware's", name, "failed:", value)
        return nil
    end
    return value == nil and true or value
end

--- The system's G-Sensor: true, false, or nil where there's none to read
function SystemGSensor.system()
    if not Device:hasGSensor() then return nil end
    local value = call("IsGSensorEnabled")
    if value == nil then return nil end
    return value ~= 0 and value ~= false
end

-- KOReader's own: whether it turns the screen with the device
local function koreader()
    return not G_reader_settings:isTrue("input_ignore_gsensor")
end

-- The system's set as KOReader's is now
local function tellSystem()
    local on = koreader()
    local system = SystemGSensor.system()
    if system == nil or system == on then return end
    if call("SetGSensorEnabled", on and 1 or 0) then
        logger.info("PocKoBook: system G-Sensor set", on)
    end
end

--- KOReader's set as the system's is, if they differ. Returns true if it changed.
function SystemGSensor.follow()
    local system = SystemGSensor.system()
    if system == nil or system == koreader() then return false end
    logger.info("PocKoBook: screen turning follows the system's G-Sensor", system)
    -- As DeviceListener:onToggleGSensor, without its message
    if system then
        G_reader_settings:delSetting("input_ignore_gsensor")
    else
        G_reader_settings:saveSetting("input_ignore_gsensor", true)
    end
    Held.setTurning(system)
    return true
end

--- The page turned the way the device is held now, where KOReader turns it with the device.
--- KOReader opens a book the way it was when it was last closed, and its own start the way
--- it was last closed itself, and only turns either when the device is next turned: held
--- another way meanwhile, the page stayed wrong until the device was turned away and back
--- (the user, 2026-12-10). The firmware is asked how the device is held, and that is taken
--- as a turn of the device (held.lua, turns.lua), which KOReader drops with the turning off.
--- With a screen of the plugin's over the page, that is laid out again too; under a window
--- that can't be, a turn onto a side or back waits for it to close.
--- Returns true if the screen was turned.
function SystemGSensor.takeHeld(ui)
    if not Device:hasGSensor() then return false end
    local ok, turned = pcall(Turns.takeHeld, ui)
    if not ok then logger.warn("PocKoBook: the way the device is held wasn't taken:", turned) end
    return ok and turned or false
end

--- KOReader has gone behind: until it's back (stopHeld), the page is kept the way the
--- device is held (held.lua), so that the firmware, bringing KOReader back in front, finds
--- it already turned. The book is whichever is open at each look (another may be opened
--- meanwhile, from the home screen). The system's G-Sensor is followed first, as it may be
--- switched in the meantime. Without KOReader's passing message for the turn: closing by
--- itself two seconds on, it would be drawn to a screen that is another program's by then.
--- After a turn, nothing more is sent to the screen until KOReader is back: it goes on
--- drawing for the turn a while (held.lua's keepQuiet).
--- Not with the PocketBook's panel over the page: the page shows under it, and is turned
--- once the panel has closed (main.lua's onResume).
function SystemGSensor.watchHeld()
    if not Device:hasGSensor() then return end
    Turns.forget()
    Held.watch(function()
        local ui = require("apps/reader/readerui").instance
        if not (ui and ui.document) then return false end
        if require("pockobook/systempanel").isOpen() then return false end
        SystemGSensor.follow()
        local Notification = require("ui/widget/notification")
        local notify = Notification.notify
        Notification.notify = function() end
        local turned = SystemGSensor.takeHeld(ui)
        Notification.notify = notify
        if turned then Held.keepQuiet() end
        return turned
    end)
end

--- KOReader is back in front.
function SystemGSensor.stopHeld()
    Held.stop()
end

--- KOReader is back in front from the PocketBook's panel: its turning with the device is
--- set once more as it is. Turned on from the panel, with KOReader behind it (follow, from
--- watch), it didn't turn the page until the Rotate sheet's switch was put off and on by
--- hand (the user, 2026-12-08); set again once KOReader has the screen, it may. Not yet
--- seen to on the reader.
function SystemGSensor.reapply()
    if SystemGSensor.system() == nil then return end
    Held.setTurning(koreader())
end

-- While the system's panel is open over KOReader, checked this often, for no longer than
-- this, as the dark mode is (systemnight.lua)
SystemGSensor.WATCH_S = 0.5
SystemGSensor.WATCH_MAX_S = 300

local watch

--- Watches the system's G-Sensor while its panel is open, until KOReader's back (stop)
function SystemGSensor.watch()
    if SystemGSensor.system() == nil then return end
    SystemGSensor.stop()
    local checks = math.floor(SystemGSensor.WATCH_MAX_S / SystemGSensor.WATCH_S)
    watch = function()
        SystemGSensor.follow()
        checks = checks - 1
        if checks > 0 then UIManager:scheduleIn(SystemGSensor.WATCH_S, watch) else watch = nil end
    end
    UIManager:scheduleIn(SystemGSensor.WATCH_S, watch)
end

function SystemGSensor.stop()
    if watch then
        UIManager:unschedule(watch)
        watch = nil
    end
end

--- Wraps KOReader's change of its setting (once), and takes the system's
function SystemGSensor.install()
    if SystemGSensor.system() == nil then return end
    local DeviceListener = require("device/devicelistener")
    if type(DeviceListener.onToggleGSensor) == "function" and not DeviceListener.pockobook_system_gsensor then
        DeviceListener.pockobook_system_gsensor = true
        local own = DeviceListener.onToggleGSensor
        DeviceListener.onToggleGSensor = function(...)
            local r = own(...)
            tellSystem()
            return r
        end
    end
    SystemGSensor.follow()
end

return SystemGSensor
