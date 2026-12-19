--[[--
PocKoBook: the Wi-Fi never left "on but not connected" (the user, 2026-12-19: after a
standby the Wi-Fi's icon is empty, and that state gives trouble: it must connect again by
itself, or be turned off altogether, never stay on and not connected).

What the firmware does, from the reader's log (crash.log, 2026-12-14 to 19):
- A standby takes the network down and doesn't bring it back: at the wake the panel's
  switch is still on, the radio idle, the icon empty.
- From there KOReader's own "turn on Wi-Fi?" (NetConnect) runs the firmware's network
  agent twice, `netagent wifi on` then `netagent connect` (with `netagent net on` between
  the two when the switch was off), and is connected in 4 to 5 seconds: 13 times out of 14.
- The 14th, 2026-12-19 at 10:02, a minute after the wake from an hour's standby: the same
  two commands, no connection in 17 seconds, the firmware's own list of networks opened
  and the network's name chosen there, still nothing; the same name tapped in the
  PocketBook's settings: "connection timeout". Only the switch turned off and on again
  there brought the network back, 70 seconds later.

So, whenever KOReader is in front and finds the switch on and no network (a book opened,
a return in front, the network lost while reading), after a wait in which the firmware may
connect by itself (it does, a few seconds after the panel's switch is turned on):
  try 1   the two commands KOReader's NetConnect runs, but in the background: nothing is
          shown and KOReader doesn't stop
  try 2   the switch off and on again as the settings do it (`net off`, `net on`), and the
          two commands
  try 3   the same once more
and, with no network after the three, the switch turned off: no icon rather than the
empty one. A network found at any look ends it, and KOReader is told (NetworkConnected),
so the plugin's pings start (wifialive.lua).

Nothing is done while KOReader is behind (the screen locked, the PocketBook's panel or
home in front): a lock would be fought, and the panel's switch is the user's there. What
was under way is dropped as KOReader goes behind, and looked at again when it's back.

Not known, and what the log's lines ("PocKoBook wifi: recover: ...") are there to tell:
- whether `netagent connect` connects when it isn't the firmware's library that runs it;
- whether `netagent net off` is the switch's off (it was never seen in the log; `net on`
  was, and after the give-up the switch is asked again: if it still says on, KOReader's
  own turnOffWifi is tried);
- whether that morning the network needed the switch off and on, or only more time.
The agent's own lines ("netagent called with parameters < ... >") land in the same log.
]]

local NetAgent = require("pockobook/netagent")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local WifiRecover = {
    grace = 8,              -- seconds from the finding to the first try
    wait = { 20, 30, 30 },  -- seconds each try is given
    every = 1,              -- seconds between two looks at the network during a try
    settle = 3,             -- seconds from the turning off to the asking of the switch
    -- run: a command line run in the background, and clock: the time in seconds, for prove/
}

local AGENT = "/ebrmain/bin/netagent"
-- What the firmware's NetConnect runs with the switch on
local CONNECT = AGENT .. " wifi on; " .. AGENT .. " connect"
-- The switch off and on, then the same (the order NetConnect keeps with the switch off:
-- the radio, the agent, the connection)
local RESTART = AGENT .. " net off; sleep 2; " .. AGENT .. " wifi on; " .. AGENT .. " net on; "
    .. AGENT .. " connect"
local OFF = AGENT .. " net off"

local function now()
    return (WifiRecover.clock or os.time)()
end

-- In the background, one after the other; what the agent writes goes to KOReader's log
local function run(command)
    if WifiRecover.run then return WifiRecover.run(command) end
    os.execute("(" .. command .. ") &")
end

local function say(text)
    logger.info("PocKoBook wifi: recover: " .. text)
end

-- Connected to an access point, as KOReader tells it
local function network()
    local ok, on = pcall(function() return require("ui/network/manager"):isWifiOn() end)
    return ok and on and true or false
end

local in_front = false
local turn = 0 -- what is under way belongs to a turn; a new turn drops it
local next_step

-- One thing done later, unless the turn has changed meanwhile
local function later(seconds, mine, fn)
    if next_step then UIManager:unschedule(next_step) end
    next_step = function()
        next_step = nil
        if mine == turn then fn() end
    end
    UIManager:scheduleIn(seconds, next_step)
end

local function drop()
    turn = turn + 1
    if next_step then UIManager:unschedule(next_step) end
    next_step = nil
end

-- No network after the last try: the switch off, and asked again
local function giveUp(mine, why)
    say(why .. ": no network after " .. #WifiRecover.wait .. " tries, the Wi-Fi is turned off")
    run(OFF)
    later(WifiRecover.settle, mine, function()
        NetAgent.checkSwitch(function(on)
            if mine ~= turn then return end
            if on == true then
                say("the switch still says on: KOReader's own turning off")
                pcall(function() require("ui/network/manager"):turnOffWifi() end)
                NetAgent.checkSwitch(function(again)
                    say("the switch now says " .. (again == nil and "nothing" or again and "on" or "off"))
                end)
            else
                say("the switch says " .. (on == nil and "nothing" or "off"))
            end
        end)
    end)
end

local function try(mine, why, n, since)
    say(why .. ": try " .. n .. (n == 1 and ", connect" or ", switch off and on, connect"))
    run(n == 1 and CONNECT or RESTART)
    local started = now()
    local function look()
        if network() then
            say(why .. ": connected at try " .. n .. ", " .. (now() - started) .. " s into it, "
                .. (now() - since) .. " s from the finding")
            NetAgent.checkSwitch()
            pcall(function()
                UIManager:broadcastEvent(require("ui/event"):new("NetworkConnected"))
            end)
            return
        end
        if now() - started >= WifiRecover.wait[n] then
            if n < #WifiRecover.wait then return try(mine, why, n + 1, since) end
            return giveUp(mine, why)
        end
        later(WifiRecover.every, mine, look)
    end
    later(WifiRecover.every, mine, look)
end

-- The network looked at after the grace: the tries only with the switch on and no network
local function find(why)
    if not NetAgent.available() then return end
    drop()
    local mine = turn
    later(WifiRecover.grace, mine, function()
        if network() then return end
        NetAgent.checkSwitch(function(on)
            if mine ~= turn or on ~= true or network() then return end
            try(mine, why, 1, now())
        end)
    end)
end

--- KOReader is in front (a book opened, a return from the lock, the panel, the home): the
--- network looked at once the grace is over. why is for the log.
function WifiRecover.front(why)
    in_front = true
    find(why or "front")
end

--- The network found gone at one of the plugin's looks (wifialive.lua): looked at as in
--- front, if KOReader is.
function WifiRecover.lost()
    if in_front then find("lost") end
end

--- KOReader gone behind: whatever was under way is dropped. Commands already given to the
--- agent run to their end.
function WifiRecover.behind()
    in_front = false
    drop()
end

return WifiRecover
