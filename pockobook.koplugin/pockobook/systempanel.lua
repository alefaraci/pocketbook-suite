--[[--
The PocketBook's own system panel (control_panel_mgr.app, the pulldown), opened over
KOReader as the firmware's apps open it.

libinkview exports `void OpenControlPanel(void)` (6.10, from its disassembly): it makes the
panel's app the active task if it's running (it always is), or starts it. Changes made in it
are the system's own and persist, unlike those made through the same firmware functions
from KOReader, whose Auto settings the panel puts back on exit (light.lua). It opens over
KOReader and closes back to it, and KOReader's light and dark mode follow what's changed.

The status bar's handle opens it (main.lua's showPanel), as in the firmware's reader, and a
swipe down from the top of the screen.

Opening it sends KOReader to the background, which KOReader on a PocketBook takes for a
Suspend (it can't tell the two apart). While it's open that is noted here, so the Resume
handler can tell it wasn't a sleep (main.lua, which clears it).
]]

local InkView = require("pockobook/inkview")
local logger = require("logger")

local SystemPanel = {}

-- Whether the panel is open, as far as is known here
local is_open = false

local function inkview()
    return InkView.load("system panel", "void OpenControlPanel(void);", { "OpenControlPanel" })
end

--- Opens the system's panel over KOReader; false if it can't be
function SystemPanel.open()
    local l = inkview()
    if not l then return false end
    logger.info("PocKoBook: opening the system panel")
    is_open = true
    l.OpenControlPanel()
    return true
end

--- Whether it's open (KOReader's in the background behind it)
function SystemPanel.isOpen()
    return is_open
end

--- KOReader is back in front: the panel has closed
function SystemPanel.closed()
    is_open = false
end

return SystemPanel
