-- PocKoBook: the Wi-Fi never left on but not connected (pockobook/wifirecover.lua): with
-- KOReader in front, a switch found on with no network is connected again in the
-- background, at the third failed try turned off.
-- From the repository's root:   luajit prove/prova-wifirecover.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local now = 1000
local scheduled = {} -- what UIManager was asked to run later: { at, fn }
local events = {}    -- the events broadcast
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, seconds, fn) scheduled[#scheduled + 1] = { at = now + seconds, fn = fn } end,
    unschedule = function(_self, fn)
        for i = #scheduled, 1, -1 do
            if scheduled[i].fn == fn then table.remove(scheduled, i) end
        end
    end,
    broadcastEvent = function(_self, event) events[#events + 1] = event.name end,
}
package.loaded["ui/event"] = { new = function(_self, name) return { name = name } end }
local said = {} -- the log's lines
package.loaded["logger"] = {
    info = function(...) said[#said + 1] = table.concat({ ... }, " ") end,
    warn = function() end,
}
local on, switch, available = false, true, true
local turned_off = 0
package.loaded["ui/network/manager"] = {
    isWifiOn = function() return on end,
    isConnected = function() return on end,
    turnOffWifi = function() turned_off = turned_off + 1 end,
}
local asked = 0
package.loaded["pockobook/netagent"] = {
    available = function() return available end,
    checkSwitch = function(callback)
        asked = asked + 1
        if callback then callback(switch) end
    end,
}

local WifiRecover = require("pockobook/wifirecover")
WifiRecover.clock = function() return now end
local ran = {}  -- the command lines given to the agent
local effect    -- what a command does to the reader, if anything: function(command)
WifiRecover.run = function(command)
    ran[#ran + 1] = command
    if effect then effect(command) end
end

-- The time goes on by `seconds`, a second at a time, and what is due is run
local function pass(seconds)
    for _s = 1, seconds do
        now = now + 1
        local due = {}
        for i = #scheduled, 1, -1 do
            if scheduled[i].at <= now then table.insert(due, 1, table.remove(scheduled, i)) end
        end
        for _i, entry in ipairs(due) do entry.fn() end
    end
end
local function fresh()
    WifiRecover.behind()
    ran, said, events, scheduled = {}, {}, {}, {}
    on, switch, available, effect, turned_off, asked = false, true, true, nil, 0, 0
end
local function last() return said[#said] or "" end
local function isConnect(c) return c == "/ebrmain/bin/netagent wifi on; /ebrmain/bin/netagent connect" end
local function isRestart(c)
    return c == "/ebrmain/bin/netagent net off; sleep 2; /ebrmain/bin/netagent wifi on; "
        .. "/ebrmain/bin/netagent net on; /ebrmain/bin/netagent connect"
end
local function isOff(c) return c == "/ebrmain/bin/netagent net off" end
local whole = WifiRecover.grace + WifiRecover.wait[1] + WifiRecover.wait[2] + WifiRecover.wait[3]
    + WifiRecover.settle + 10

-- Not a PocketBook with the agent: nothing at all
fresh()
available = false
WifiRecover.front("book opened")
pass(whole)
assert(#ran == 0 and #said == 0 and #scheduled == 0, "no agent: nothing done")

-- Connected: looked at once the grace is over, nothing done, nothing left running
fresh()
on = true
WifiRecover.front("book opened")
assert(#scheduled == 1, "one look scheduled")
pass(whole)
assert(#ran == 0 and #said == 0 and #scheduled == 0 and asked == 0, "connected: nothing done")

-- The switch off: the Wi-Fi is off, and stays
fresh()
switch = false
WifiRecover.front("front")
pass(whole)
assert(#ran == 0 and #said == 0 and #scheduled == 0, "switch off: nothing done")

-- The switch not answered: nothing done
fresh()
switch = nil
WifiRecover.front("front")
pass(whole)
assert(#ran == 0 and #scheduled == 0, "switch unknown: nothing done")

-- The firmware connects by itself in the grace (the panel's switch just turned on): left to it
fresh()
WifiRecover.front("front")
pass(WifiRecover.grace - 2)
assert(#ran == 0, "nothing before the grace is over")
on = true
pass(whole)
assert(#ran == 0 and #said == 0 and #scheduled == 0, "connected in the grace: nothing done")

-- On and not connected, as after a standby: the first try connects it, 5 seconds on
fresh()
effect = function() local at = now + 5; scheduled[#scheduled + 1] = { at = at, fn = function() on = true end } end
WifiRecover.front("front")
pass(WifiRecover.grace)
assert(#ran == 1 and isConnect(ran[1]), "try 1: the two commands of NetConnect: " .. tostring(ran[1]))
assert(last():find("front: try 1, connect", 1, true), "the try is said: " .. last())
effect = nil
pass(whole)
assert(#ran == 1, "connected: no other command")
assert(last():find("connected at try 1, 5 s into it, 5 s from the finding", 1, true), "the outcome is said: " .. last())
assert(#events == 1 and events[1] == "NetworkConnected", "KOReader is told")
assert(#scheduled == 0, "nothing left running")

-- The first try fails (2026-12-19): the switch off and on, and connected
fresh()
effect = function(command)
    if isRestart(command) then
        scheduled[#scheduled + 1] = { at = now + 9, fn = function() on = true end }
    end
end
WifiRecover.front("book opened")
pass(WifiRecover.grace + WifiRecover.wait[1] - 1)
assert(#ran == 1, "try 1 is given its whole time")
pass(1)
assert(#ran == 2 and isRestart(ran[2]), "try 2: the switch off and on: " .. tostring(ran[2]))
pass(whole)
assert(#ran == 2 and #events == 1 and #scheduled == 0, "connected at try 2, nothing more")
assert(last():find("connected at try 2, 9 s into it, 29 s from the finding", 1, true), "the outcome is said: " .. last())

-- No network at all: three tries, then the switch off, asked again and found off
fresh()
effect = function(command) if isOff(command) then switch = false end end
WifiRecover.front("front")
pass(whole)
assert(#ran == 4 and isConnect(ran[1]) and isRestart(ran[2]) and isRestart(ran[3]) and isOff(ran[4]),
    "three tries and the off: " .. table.concat(ran, " | "))
assert(turned_off == 0, "the agent turned it off: KOReader's turning off isn't needed")
assert(last():find("the switch says off", 1, true), "the outcome is said: " .. last())
assert(#events == 0 and #scheduled == 0, "nothing told, nothing left running")
-- and from then on the switch is off: nothing more at the next return in front
ran = {}
WifiRecover.behind()
WifiRecover.front("front")
pass(whole)
assert(#ran == 0, "off after the give-up: left off")

-- The agent's off doesn't turn the switch off: KOReader's own turning off
fresh()
WifiRecover.front("front")
pass(whole)
assert(#ran == 4 and turned_off == 1, "KOReader's turning off, once")
assert(#scheduled == 0, "nothing left running")

-- KOReader goes behind during a try (the screen locked): nothing more is done
fresh()
WifiRecover.front("front")
pass(WifiRecover.grace + 5)
assert(#ran == 1, "try 1 under way")
WifiRecover.behind()
assert(#scheduled == 0, "behind: nothing left scheduled")
pass(whole)
assert(#ran == 1, "behind: no other command")
-- and back in front it starts over, after the grace
WifiRecover.front("front")
pass(WifiRecover.grace)
assert(#ran == 2 and isConnect(ran[2]), "in front again: try 1 again")

-- Behind in the grace: nothing at all
fresh()
WifiRecover.front("front")
pass(3)
WifiRecover.behind()
pass(whole)
assert(#ran == 0 and #scheduled == 0, "behind in the grace: nothing done")

-- The network lost at a look: as in front, if KOReader is; nothing if it's behind
fresh()
WifiRecover.lost()
pass(whole)
assert(#ran == 0 and #scheduled == 0, "lost while behind: nothing done")
WifiRecover.front("front")
on = true
pass(whole)
assert(#ran == 0, "connected: nothing done")
on = false
effect = function() on = true end
WifiRecover.lost()
pass(WifiRecover.grace + 1)
assert(#ran == 1 and isConnect(ran[1]), "lost in front: try 1")
assert(last():find("lost: connected at try 1", 1, true), "said with its reason: " .. last())

-- wifialive.lua tells of a network found gone, and of nothing else
package.loaded["pockobook/netagent"].switchKnown = function() return switch end
package.loaded["device"] = { isPocketBook = function() return false end }
local WifiAlive = require("pockobook/wifialive")
local lost = 0
WifiAlive.on_lost = function() lost = lost + 1 end
WifiAlive.stand_in = { NetMgrPing = function() return 0 end }
WifiAlive.clock = function() return now end
fresh()
on = true
WifiAlive.start("book opened")
pass(60)
assert(lost == 0, "connected: not told")
on = false
pass(30)
assert(lost == 1, "gone at a look: told once")
pass(60)
assert(lost == 1, "still gone: not told again")
WifiAlive.on_lost = function() error("broken") end
on = true
pass(30)
on = false
pass(30) -- (a hook that fails doesn't end the round)
assert(#scheduled == 1, "the round goes on after a hook that failed")

print("ok")
