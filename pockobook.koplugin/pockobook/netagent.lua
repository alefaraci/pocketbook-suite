--[[--
The PocketBook firmware's network agent (/ebrmain/bin/netagent), asked for the system
panel's Wi-Fi switch. Its commands come from strings(1) on the binary; none are documented.

It runs in the background and is never waited on. `status`'s output goes to a file in /tmp
(RAM, and out of the firmware library's sight), polled until it's written.

The system panel's Wi-Fi switch: off stops the agent (`status` says `nagtpid=0`); on, the
agent stays running while the radio idles (driver unloaded, eth0 gone, QueryNetwork the
same as off).

The switch is only changed in the panel or a stock app, both of which KOReader comes back
from through Resume. So its last answer is kept: main.lua asks again on each Resume, and
the status bar's Wi-Fi icon reads it (statusbar.lua). Nothing here changes it.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local NetAgent = {
    switch_timeout = 5, -- seconds, for the agent's status
}

local PATH = "/ebrmain/bin/netagent"
local STATUS = "/tmp/pockobook-netagent-status"

-- The agent's status asked for, written to the file once the agent answers
local function askStatus()
    os.execute(PATH .. " status >" .. STATUS .. " 2>&1 &")
end

local available
--- A PocketBook with the agent
function NetAgent.available()
    if available == nil then
        available = Device:isPocketBook() and Device:hasWifiToggle()
            and require("libs/libkoreader-lfs").attributes(PATH, "mode") == "file"
    end
    return available
end

-- The status asked for: the switch, or nil while it isn't written yet
local function readStatus()
    local f = io.open(STATUS, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local pid = text:match("nagtpid=(%d+)")
    if not pid or not text:find("wifiready=") then return nil end -- still writing
    return pid ~= "0"
end

local known   -- the switch, as last answered
local waiting -- the callbacks of the check under way

--- The panel's Wi-Fi switch as last answered: true, false, or nil before any answer
function NetAgent.switchKnown()
    return known
end

--- Asks the agent for the panel's Wi-Fi switch; callback(on), if given, once it answers:
--- true, false, or nil if it doesn't within switch_timeout. A check already under way is
--- shared.
function NetAgent.checkSwitch(callback)
    if waiting then
        if callback then table.insert(waiting, callback) end
        return
    end
    waiting = { callback }
    os.remove(STATUS)
    askStatus()
    local started = time.now()
    local function tick()
        local on = readStatus()
        if on == nil and time.to_s(time.now() - started) < NetAgent.switch_timeout then
            UIManager:scheduleIn(0.2, tick)
            return
        end
        if on ~= nil then known = on end
        require("logger").dbg("PocKoBook: netagent: the panel's Wi-Fi is",
            on == nil and "unknown (no answer)" or on and "on" or "off")
        local callbacks = waiting
        waiting = nil
        for _, cb in ipairs(callbacks) do cb(on) end
    end
    UIManager:scheduleIn(0.2, tick)
end

return NetAgent
