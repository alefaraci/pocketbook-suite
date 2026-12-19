-- PocKoBook: the Wi-Fi kept connected while KOReader is open (pockobook/wifialive.lua): a
-- ping to the firmware's network agent every 30 seconds while the network is connected, a
-- round that starts again at each return in front, and the network's state in the log.
-- From the repository's root:   luajit prove/prova-wifialive.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local scheduled = {} -- what UIManager was asked to run later: { seconds, fn }
package.loaded["device"] = { isPocketBook = function() return false end }
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, seconds, fn) scheduled[#scheduled + 1] = { seconds, fn } end,
    unschedule = function(_self, fn)
        for i = #scheduled, 1, -1 do
            if scheduled[i][2] == fn then table.remove(scheduled, i) end
        end
    end,
}
local said = {} -- the log's lines
package.loaded["logger"] = {
    info = function(...) said[#said + 1] = table.concat({ ... }, " ") end,
    warn = function() end,
}
local on, route, switch = false, false, nil
package.loaded["ui/network/manager"] = {
    isWifiOn = function() return on end,
    isConnected = function() return on and route end,
}
package.loaded["pockobook/netagent"] = { switchKnown = function() return switch end }

local WifiAlive = require("pockobook/wifialive")

-- The scheduled look run, as UIManager would once its time has come
local function later()
    assert(#scheduled == 1, "one look scheduled, not " .. #scheduled)
    local entry = table.remove(scheduled, 1)
    assert(entry[1] == WifiAlive.every, "the look is " .. WifiAlive.every .. " seconds away")
    entry[2]()
end
local function last() return said[#said] or "" end

-- No firmware to ping: nothing is scheduled, nothing is said
WifiAlive.start("book opened")
WifiAlive.behind()
WifiAlive.front()
assert(#scheduled == 0 and #said == 0, "no firmware: nothing done")

local pings, now = 0, 1000
WifiAlive.stand_in = { NetMgrPing = function() pings = pings + 1 return 0 end }
WifiAlive.clock = function() return now end

-- Wi-Fi off as the book opens: looked at, not pinged, and the round ends after its patience
WifiAlive.start("book opened")
assert(pings == 0 and #scheduled == 1, "off: no ping, one look scheduled")
assert(last():find("book opened", 1, true) and last():find("network off", 1, true), "the start is said: " .. last())
for _i = 1, WifiAlive.patience do now = now + 30 later() end
assert(#scheduled == 0, "off for the whole patience: the round ends")
assert(last():find("round ended", 1, true), "the end is said: " .. last())

-- Connected when KOReader starts (nobody asked KOReader to turn the Wi-Fi on): pinged at
-- once, then every 30 seconds for as long as it's connected
on, route, switch = true, true, true
local lines = #said
WifiAlive.start("book opened")
assert(pings == 1 and #scheduled == 1, "connected: pinged at once, the next look scheduled")
assert(last():find("network on", 1, true) and last():find("route yes", 1, true)
    and last():find("switch on", 1, true), "the state is said: " .. last())
lines = #said
for _i = 1, 10 do now = now + 30 later() end
assert(pings == 11 and #scheduled == 1, "a ping at every look")
assert(#said == lines, "nothing is said while nothing changes")

-- Started twice (the book opened again, a second return in front): still one round
WifiAlive.start("book opened")
assert(#scheduled == 1, "one round, however often it's started")
pings = 0

-- The network goes while KOReader is in front: said once, with how the pings stood, and
-- the round goes on looking for its patience
on, route = false, false
now = now + 30
later()
assert(pings == 0, "not connected: no ping")
assert(last():find("lost", 1, true) and last():find("last ping 30 s ago", 1, true), "the loss is said: " .. last())
lines = #said
now = now + 30
later()
assert(#said == lines, "still off: not said again")

-- It comes back by itself within the patience: said, and pinged again
on, route = true, true
now = now + 30
later()
assert(pings == 1 and last():find("connected", 1, true), "back: said and pinged: " .. last())

-- Behind (the screen locked, the panel, the home): the state is said; the round isn't stopped
lines = #said
WifiAlive.behind()
assert(#said == lines + 1 and last():find("behind", 1, true), "behind is said: " .. last())
assert(#scheduled == 1, "behind: the round is left running")

-- Back in front after a sleep that took the network away and the round with it: the time
-- behind and the state are said, and a new round looks for the network
on, route = false, false
for _i = 1, WifiAlive.patience + 1 do now = now + 30 later() end
assert(#scheduled == 0, "asleep past the patience: the round ended")
now = now + 600
WifiAlive.front()
assert(last():find("front after 7%d%d s") and last():find("network off", 1, true), "the return is said: " .. last())
assert(#scheduled == 1, "back in front: a new round")

-- The firmware connects a little after the return (the panel's switch): caught by the round
on, route = true, true
pings = 0
now = now + 30
later()
assert(pings == 1 and last():find("connected", 1, true), "connected after the return: pinged")

-- KOReader says the network is connected (its own "turn on Wi-Fi?"): a round, if none runs
on, route = false, false
for _i = 1, WifiAlive.patience + 1 do now = now + 30 later() end
assert(#scheduled == 0)
on, route = true, true
pings = 0
WifiAlive.start("network connected")
assert(pings == 1 and #scheduled == 1, "KOReader's own connection starts the round")

-- A firmware call that fails isn't the plugin's end: the round goes on
WifiAlive.stand_in = { NetMgrPing = function() error("no agent") end }
now = now + 30
later()
assert(#scheduled == 1, "a failed ping: the round goes on")

print("prova-wifialive: tutto bene")
