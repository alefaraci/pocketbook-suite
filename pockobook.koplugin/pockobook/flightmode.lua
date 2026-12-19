--[[--
PocKoBook: whether the PocketBook's flight mode is on, for the status bar's aeroplane
(statusbar.lua).

libinkview exports the system's state, though its headers don't, as it does the dark
mode's (systemnight.lua):
- `int hw_is_flightmode(void)`: non-zero while flight mode is on.
Found on this reader's firmware by a look through the library's names (a temporary patch,
2026-12-08), with IsFlightModeEnabled and SetFlightMode, which aren't used here: the plugin
only reads it. The function's arguments and result aren't documented: taken to be as its
sibling hw_is_screen_mode_inverted's, which the plugin has used since before.

It only works inside an InkView app such as KOReader. Elsewhere, or on firmware without it,
there's no answer and the status bar is as it was.
]]

local InkView = require("pockobook/inkview")

local FlightMode = {}

-- The firmware's function, or false
local function getSystem()
    return InkView.load("flight mode", [[
        int hw_is_flightmode(void);
    ]], { "hw_is_flightmode" })
end

--- Whether flight mode is on: true, false, or nil where there's no telling.
function FlightMode.on()
    local iv = getSystem()
    if not iv then return nil end
    return iv.hw_is_flightmode() ~= 0
end

return FlightMode
