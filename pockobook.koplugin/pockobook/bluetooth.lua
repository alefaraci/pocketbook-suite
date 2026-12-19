--[[--
PocKoBook: whether the PocketBook's Bluetooth is on, for the status bar's icon
(statusbar.lua).

libinkview has the public SDK's
- `int GetBluetoothMode(void)`: 0 with Bluetooth off, 1 with it on (2, by the SDK, on and
  visible to other devices),
which KOReader's own declarations leave out. Checked on this reader by a temporary patch
that wrote its answer down every few seconds while Bluetooth was switched off and on in the
PocketBook's panel (2026-12-08): 1, then 0, then 1 again.

Whether something is connected (headphones, a speaker) isn't asked of the firmware, whose
functions for it aren't known: Linux lists each Bluetooth connection beside the adapter in
/sys/class/bluetooth, as "hci0:<a number>", and one there is a device connected.

It only works inside an InkView app such as KOReader. Elsewhere, or on firmware without it,
there's no answer and the status bar is as it was.
]]

local InkView = require("pockobook/inkview")

local Bluetooth = {}

-- The firmware's function, or false
local function getSystem()
    return InkView.load("Bluetooth", [[
        int GetBluetoothMode(void);
    ]], { "GetBluetoothMode" })
end

--- Whether Bluetooth is on: true, false, or nil where there's no telling.
function Bluetooth.on()
    local iv = getSystem()
    if not iv then return nil end
    return iv.GetBluetoothMode() ~= 0
end

-- Where Linux lists the adapter and its connections
Bluetooth.SYS = "/sys/class/bluetooth"

--- Whether a device is connected over Bluetooth: true or false.
function Bluetooth.connected()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(Bluetooth.SYS, "mode") ~= "directory" then return false end
    local ok, found = pcall(function()
        for name in lfs.dir(Bluetooth.SYS) do
            if name:match("^hci%d+:%d+$") then return true end
        end
        return false
    end)
    return ok and found or false
end

return Bluetooth
