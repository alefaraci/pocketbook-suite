--[[--
KOReader's night mode kept the same as the PocketBook's own dark mode (the system panel's
DARKmode, `screen_mode_inverted` in global.cfg), both ways:
- as KOReader starts (2-pocketbook-dark-mode.lua (PocketBook.KOReader.patches), before anything is drawn),
  when a book opens, and when the device wakes, KOReader takes the system's setting;
- whenever KOReader's night mode changes (its menu, the plugin's panel, auto warmth's
  schedule), the system's is set the same, so going back to the system isn't a sudden
  change.

While the system's panel is open over KOReader, its dark mode is checked a few times a
second and taken at once (watch), rather than only when KOReader is back in front.

libinkview exports the system's setting, though its headers don't (6.10, from its
disassembly), as it does the light's Auto flags (light.lua):
- `int hw_is_screen_mode_inverted(void)`: non-zero when dark, from the shared state InkView
  maps for its apps;
- `void hw_set_screen_mode_inverted(int)`: sets it there and tells the firmware's daemon
  (IPC 0x115), which saves it.
Like those, they only work inside an InkView app such as KOReader. Elsewhere, or on firmware
without them, nothing is synced.

KOReader's side goes through its own DeviceListener: every change of night mode ends in
onToggleNightMode (onSetNightMode and auto warmth go through it), which is wrapped to set
the system's after it; taking the system's setting calls the reader's onSetNightMode
directly, not the SetNightMode event, which auto warmth answers with a warning dialog.
]]

local InkView = require("pockobook/inkview")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local SystemNight = {}

-- The firmware's functions, or false
local function getSystem()
    -- Tests give a stand-in for the firmware's functions
    if SystemNight.stand_in then return SystemNight.stand_in end
    return InkView.load("dark mode", [[
        int hw_is_screen_mode_inverted(void);
        void hw_set_screen_mode_inverted(int);
    ]], { "hw_is_screen_mode_inverted", "hw_set_screen_mode_inverted" })
end

--- The system's dark mode, or nil where there's none to read
function SystemNight.system()
    local iv = getSystem()
    if not iv then return nil end
    return iv.hw_is_screen_mode_inverted() ~= 0
end

--- The night mode a screen is to have: the system's dark mode, or where there's none to
--- read (kept), what KOReader's settings say
function SystemNight.wanted(kept)
    local dark = SystemNight.system()
    if dark == nil then return kept == true end
    return dark
end

--- The screen (KOReader's Device.screen) turned to that, before anything is drawn on it: as
--- KOReader starts (2-pocketbook-dark-mode.lua (PocketBook.KOReader.patches)) and in the Stats app, which
--- have no reader to tell. True if it was turned.
function SystemNight.match(screen, kept)
    if SystemNight.wanted(kept) == (screen.night_mode == true) then return false end
    screen:toggleNightMode()
    return true
end

-- The firmware's own inversion --------------------------------------------------------------
--
-- How the firmware's apps are dark (read in libinkview, firmware 6.11, 2026-12-09): they
-- always draw light, and libinkview's hw_update asks the display to invert each update when
-- the system's dark mode is on AND the app has the capability for it (bit 0 of a word
-- OpenScreen sets: on for programs under /ebrmain, or for all with the global setting
-- screen_invertion_mode_allowed_for_all_apps). So their dark mode changes at once, whether
-- they are in front or not, and what the task manager shows of them (drawn by an app that is
-- itself inverted) is right. KOReader hasn't the capability and darkens its own screen
-- memory instead: its picture in the task manager came out light, and so did its last
-- picture when it came back in front, until it drew again.
--
-- libinkview exports the capability word (IvGetAppCapability, IvSetAppCapability; not in its
-- headers). An app that sets bit 0 and draws light is treated as the firmware's own.

local CAN_INVERT = 1 -- APP_CAPABILITY_SUPPORT_SCREEN_INVERSION

local function getCapability()
    if SystemNight.stand_in then return SystemNight.stand_in.IvSetAppCapability and SystemNight.stand_in or false end
    return InkView.load("screen inversion", [[
        int IvGetAppCapability(void);
        void IvSetAppCapability(int);
    ]], { "IvGetAppCapability", "IvSetAppCapability" })
end

--- Has the firmware invert what this app draws while the system is dark, as it does for its
--- own apps, and leaves the screen's memory (KOReader's Device.screen) plain: a night mode
--- KOReader's settings turned on in it as the device started is turned off again. For the
--- Stats app, before anything is drawn. True if the firmware does; false where it can't,
--- with the screen left alone (SystemNight.match is then the way).
function SystemNight.native(screen)
    local iv = getCapability()
    if not iv or SystemNight.system() == nil then
        SystemNight.is_native = false
        return false
    end
    iv.IvSetAppCapability(require("bit").bor(iv.IvGetAppCapability(), CAN_INVERT))
    if screen.night_mode then screen:toggleNightMode() end
    SystemNight.is_native = true
    return true
end

--- The same for KOReader itself (2-pocketbook-dark-mode.lua (PocketBook.KOReader.patches), as it starts and
--- before anything is drawn; the plugin's switch native_dark). KOReader knows devices whose
--- hardware inverts the screen (Device:canHWInvert): its night mode is then only a flag, by
--- which it keeps pictures in their own colours, and its screen's memory stays plain. The
--- device is made one of those, with nothing to switch (the firmware goes by the system's
--- dark mode, which systemnight keeps the same as KOReader's night mode), and a night mode
--- KOReader already turned on in the memory is undone there, the flag kept. True if the
--- firmware inverts; false where it can't, with everything left as KOReader has it.
function SystemNight.nativeReader(device)
    local iv = getCapability()
    if not iv or SystemNight.system() == nil then
        SystemNight.is_native = false
        return false
    end
    iv.IvSetAppCapability(require("bit").bor(iv.IvGetAppCapability(), CAN_INVERT))
    if not device.pockobook_firmware_inverts then
        device.pockobook_firmware_inverts = true
        local screen = device.screen
        if screen.night_mode then screen.bb:invert() end
        device.canHWInvert = function() return true end
        screen.setHWNightmode = function() end
        screen.getHWNightmode = function() return false end
    end
    SystemNight.is_native = true
    return true
end

--- Pictures kept in memory (Blitbuffers) that are to show in their own colours, made what
--- the screen needs: their negatives while the firmware inverts a dark screen, themselves
--- otherwise. Inverted in their own memory, once per change (record.negative says which
--- they are now), not on the screen (draw.lua, on inverting part of the screen).
function SystemNight.pictures(record, pictures)
    local negative = SystemNight.negative()
    if (record.negative or false) == negative then return end
    for _i, picture in ipairs(pictures) do
        picture:invertRect(0, 0, picture:getWidth(), picture:getHeight())
    end
    record.negative = negative
end

--- Whether a picture that is to show in its own colours must be stored as its negative: the
--- firmware inverts this app's screen (native) and the system is dark.
function SystemNight.negative()
    return SystemNight.is_native == true and SystemNight.system() == true
end

-- The system's dark mode set as KOReader's night mode is now
local function tellSystem()
    local iv = getSystem()
    if not iv then return end
    local night = G_reader_settings:isTrue("night_mode")
    if (iv.hw_is_screen_mode_inverted() ~= 0) ~= night then
        iv.hw_set_screen_mode_inverted(night and 1 or 0)
        logger.info("PocKoBook: system dark mode set", night)
    end
end

--- KOReader's night mode set as the system's is, if they differ
function SystemNight.follow(ui)
    local dark = SystemNight.system()
    if dark == nil or dark == G_reader_settings:isTrue("night_mode") then return end
    logger.info("PocKoBook: night mode follows the system's dark mode", dark)
    if SystemNight.is_native then
        -- The firmware has inverted the screen already, with a flash of its own: KOReader's
        -- flag follows, for its pictures, and the page is drawn again without another flash
        -- (what KOReader's own onToggleNightMode does, less its flashing refresh)
        local screen = require("device").screen
        if (screen.night_mode == true) ~= dark then screen:toggleNightMode() end
        local document = ui and ui.document
        if document and document.resetCallCache then document:resetCallCache() end
        UIManager:setDirty("all", "ui")
        UIManager:ToggleNightMode(dark)
        G_reader_settings:saveSetting("night_mode", dark)
        return
    end
    local listener = ui and ui.devicelistener
    if listener then
        listener:onSetNightMode(dark)
    end
end

-- While the system's panel is open over KOReader (systempanel.lua), checked this often, so
-- a dark mode changed in it is KOReader's before the panel closes: taken only on coming
-- back, the page showed light for a moment first
SystemNight.WATCH_S = 0.25
-- And for no longer than this, should KOReader not hear that it's back
SystemNight.WATCH_MAX_S = 300

local watch

--- Watches the system's dark mode while its panel is open, until KOReader's back (stop)
function SystemNight.watch(ui)
    if not getSystem() then return end
    -- Inverted by the firmware, the page changes with the panel's switch by itself
    if SystemNight.is_native then return end
    SystemNight.stop()
    local checks = math.floor(SystemNight.WATCH_MAX_S / SystemNight.WATCH_S)
    watch = function()
        SystemNight.follow(ui)
        checks = checks - 1
        if checks > 0 then UIManager:scheduleIn(SystemNight.WATCH_S, watch) else watch = nil end
    end
    UIManager:scheduleIn(SystemNight.WATCH_S, watch)
end

function SystemNight.stop()
    if watch then
        UIManager:unschedule(watch)
        watch = nil
    end
end

--- Wraps KOReader's night mode changes (once), and takes the system's setting
function SystemNight.install(ui)
    if not getSystem() then return end
    local DeviceListener = require("device/devicelistener")
    if not DeviceListener.pockobook_system_night then
        DeviceListener.pockobook_system_night = true
        local own = DeviceListener.onToggleNightMode
        DeviceListener.onToggleNightMode = function(...)
            local r = own(...)
            tellSystem()
            return r
        end
    end
    SystemNight.follow(ui)
end

return SystemNight
