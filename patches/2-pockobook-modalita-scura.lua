--[[--
PocKoBook: KOReader starts in the PocketBook's dark mode as it is now.

Goes in koreader/patches/. KOReader runs it at each start, after the device is set up and
before the file manager or the reader is built (priority 2, see frontend/userpatch.lua), so
before anything is drawn.

KOReader starts in the night mode its settings kept from the last time (device/generic/
device.lua). The PocketBook's dark mode may have been changed since, with KOReader closed:
the plugin's own syncing (pockobook/systemnight.lua) only starts once a book is open, so the
book's first page was drawn the old way and then drawn again (found by the user,
2026-12-09). Here the system's setting is read before that, the screen is turned to it, and
KOReader's own setting is made the same, so the rest of KOReader agrees with the screen.

Since the same day, with the plugin's switch native_dark on, KOReader is also made dark the
way the firmware's own apps are (pockobook/systemnight.lua's nativeReader): it draws light and
the firmware inverts the screen. That has to be set before anything is drawn, so it's here.

It uses the plugin's module, so it does nothing without the plugin, with the plugin's
switch system_night off (pockobook/features.lua), or on a firmware that doesn't tell its dark
mode.

To undo: delete this file and restart KOReader.
]]

local Device = require("device")
local logger = require("logger")

if not Device:isPocketBook() then return end

-- The plugin's modules are found only while they're being asked for here
local path = package.path
package.path = "plugins/pockobook.koplugin/?.lua;" .. path
local ok, err = pcall(function()
    local Features = require("pockobook/features")
    if not Features.system_night then return end
    local SystemNight = require("pockobook/systemnight")
    -- Dark as the firmware's own apps are: KOReader draws light, the firmware inverts
    if Features.native_dark then
        logger.info("PocKoBook: the firmware inverts the screen in dark mode:", SystemNight.nativeReader(Device))
    end
    local night = G_reader_settings:isTrue("night_mode")
    if SystemNight.match(Device.screen, night) then
        G_reader_settings:saveSetting("night_mode", not night)
        require("ui/uimanager"):ToggleNightMode(not night)
        logger.info("PocKoBook: started in the system's dark mode:", not night)
    end
end)
package.path = path
if not ok then logger.warn("PocKoBook: the system's dark mode wasn't read at the start:", err) end
