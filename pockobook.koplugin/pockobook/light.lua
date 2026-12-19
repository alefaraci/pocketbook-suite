--[[--
The frontlight's Auto setting, for the status bar's lamp (statusbar.lua).

On a PocketBook the Auto flags are the firmware's own, the ones its control panel sets.
libinkview exports them, though its headers don't (6.10, from its disassembly):

- `int hw_is_frontlight_auto_supported(void)`: 1 if the device has a light sensor, else 2
  with device.cfg's support_fl_time (brightness by the time of day), else 0.
- `int hw_is_frontlight_auto(void)`: non-zero when on.

They read the shared state InkView maps for its apps (as GetFrontlightEnabled, which
KOReader calls, does), so they only work inside an InkView app like KOReader.
]]

local InkView = require("pockobook/inkview")

local Light = {}

-- The firmware's functions, or false
local function getSystem()
    return InkView.load("frontlight Auto", [[
        int hw_is_frontlight_auto_supported(void);
        int hw_is_frontlight_auto(void);
    ]], { "hw_is_frontlight_auto_supported", "hw_is_frontlight_auto" })
end

-- hw_is_frontlight_auto_supported()'s value for brightness by the time of day
local AUTO_BY_TIME = 2

--- Whether the status bar's lamp shows its A (the theme's panel_lamp_auto), as InkView's
--- own bar decides it (6.11's iv_update_panel): brightness on Auto by the time of day. Auto
--- by a light sensor, or warmth's, keeps the plain lamp.
function Light.isStatusAuto()
    local iv = getSystem()
    return iv and iv.hw_is_frontlight_auto_supported() == AUTO_BY_TIME
        and iv.hw_is_frontlight_auto() ~= 0 or false
end

return Light
