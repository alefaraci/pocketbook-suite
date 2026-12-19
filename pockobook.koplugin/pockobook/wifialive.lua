--[[--
PocKoBook: the Wi-Fi kept connected while KOReader is open, and the network's state written
in the log (the user, 2026-12-14: every now and then the Wi-Fi icon is left empty and the
network is gone, until the network's name is tapped again in the PocketBook's settings).

The firmware's network agent is pinged by the apps that use the network: KOReader does it
every 30 seconds (NetMgrPing, frontend/device/pocketbook/device.lua). Two things were read
in that code and seen in the reader's log (crash.log, 2026-12-10 to 14):
- KOReader's round of pings only starts from its own "turn on Wi-Fi?". A Wi-Fi already
  connected as KOReader starts is never pinged.
- The round ends for good the first time it finds the network not connected, and nothing
  starts it again: in the log it stops at every lock of the screen and every time KOReader
  goes behind (four times out of four).

So the plugin keeps a round of its own: a look at the network every 30 seconds, with a ping
while it's connected, started as a book opens, at each return in front and when KOReader
says the network is connected. With no network the round goes on looking for two minutes
(the firmware connects a few seconds after the panel's switch is turned on), then ends
until the next start: with the Wi-Fi off nothing is left running.

Nothing here turns the Wi-Fi on, connects or disconnects: a network that is gone stays gone
until the user, KOReader or the firmware brings it back, or, since 2026-12-19, the plugin's
wifirecover.lua does (told of a network found gone through on_lost).

Not known yet (2026-12-14): whether it's the missing pings that make the firmware drop the
network, and what a lock of the screen does to it. The lines written in the log are there
to tell, all starting with "PocKoBook wifi:":
  book opened / network connected   a round started, and what the network was
  behind / front after N s          KOReader gone behind (lock, panel, home) and back
  lost / connected                  the network found changed at a look
  round ended                       no network for two minutes
each with the network (on/off), the route, the panel's switch as last answered
(netagent.lua), the pings sent since the network was last found connected and how long
ago the last one went. A "lost" with a ping 30 seconds before it says the pings don't
keep the network; a "front" with the network off says the lock took it.
]]

local InkView = require("pockobook/inkview")
local NetAgent = require("pockobook/netagent")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local WifiAlive = {
    every = 30,   -- seconds between two looks: KOReader's own period
    patience = 4, -- looks with no network before the round ends
    -- on_lost: called when a look finds the network gone (main.lua: wifirecover.lua)
    -- stand_in: the firmware's library, and clock: the time in seconds, for tests/
}

-- The firmware's ping, or false. KOReader's header declares it from firmware 5.8; said
-- again here, the same, for a KOReader that left it out
local function agent()
    if WifiAlive.stand_in then return WifiAlive.stand_in end
    return InkView.load("Wi-Fi keep-alive", [[
        int NetMgrPing(void);
    ]], { "NetMgrPing" })
end

local function now()
    return (WifiAlive.clock or os.time)()
end

local connected    -- the network at the last look: true, false, or nil before any
local misses = 0   -- looks in a row with no network
local pings = 0    -- sent since the network was last found connected
local last_ping    -- when the last one went
local behind_since -- when KOReader went behind

-- The network as KOReader tells it: connected to an access point, and with a way out
local function network()
    local ok, on, route = pcall(function()
        local NetworkMgr = require("ui/network/manager")
        local wifi = NetworkMgr:isWifiOn() and true or false
        return wifi, wifi and NetworkMgr:isConnected() and true or false
    end)
    if not ok then return false, false end
    return on, route
end

local function say(event, on, route)
    local switch = NetAgent.switchKnown()
    local text = "PocKoBook wifi: " .. event .. ": network " .. (on and "on" or "off")
        .. ", route " .. (route and "yes" or "no")
        .. ", switch " .. (switch == nil and "unknown" or switch and "on" or "off")
        .. ", " .. pings .. " pings"
    if last_ping then text = text .. ", last ping " .. (now() - last_ping) .. " s ago" end
    logger.info(text)
end

-- A look at the network: pinged if it's there, and the next look in 30 seconds unless
-- there has been none for the whole patience
local look
look = function()
    local on, route = network()
    if on ~= connected then
        say(on and "connected" or "lost", on, route)
        if on then pings = 0 end
        connected = on
        if not on and WifiAlive.on_lost then pcall(WifiAlive.on_lost) end
    end
    if on then
        misses = 0
        if pcall(function() agent().NetMgrPing() end) then
            pings = pings + 1
            last_ping = now()
        end
    else
        misses = misses + 1
        if misses > WifiAlive.patience then
            say("round ended", on, route)
            return
        end
    end
    UIManager:scheduleIn(WifiAlive.every, look)
end

-- One round, from now, with the network as just found (already said by the caller)
local function begin(on)
    UIManager:unschedule(look)
    if on and not connected then pings = 0 end
    connected = on
    misses = 0
    look()
end

--- A round started (or started over): as a book opens, and when KOReader says the network
--- is connected. why is for the log.
function WifiAlive.start(why)
    if not agent() then return end
    local on, route = network()
    say(why or "start", on, route)
    begin(on)
end

--- KOReader gone behind: the screen locked, the PocketBook's panel or its home in front.
--- Only said; the round is left as it is.
function WifiAlive.behind()
    if not agent() then return end
    behind_since = now()
    say("behind", network())
end

--- KOReader back in front: said, with how long it was behind, and a round started.
function WifiAlive.front()
    if not agent() then return end
    local on, route = network()
    local event = "front"
    if behind_since then event = "front after " .. (now() - behind_since) .. " s" end
    behind_since = nil
    say(event, on, route)
    begin(on)
end

return WifiAlive
