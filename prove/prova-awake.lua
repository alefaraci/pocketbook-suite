-- PocKoBook: the reader kept awake in the plugin's apps for what goes from the screen by
-- itself (pockobook/awake.lua), off the reader.
-- From the repository's root:   luajit prove/prova-awake.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
local now = 100
package.loaded["ui/time"] = { now = function() return now end, s = function(s) return s end }
local Awake = require("pockobook/awake")

-- In KOReader, where it isn't installed, asking does nothing
Awake.during(2)

local sleep, waits, fail = true, {}, false
local Device = { setAutoStandby = function(_s, on) sleep = on end, input = {} }
function Device.input.waitEvent(self, at, deadline)
    assert(self == Device.input and at == now)
    waits[#waits + 1] = sleep and "asleep" or "awake"
    if fail then error("broken") end
    return { deadline }
end
local UIManager = {}
Awake.install(Device, UIManager)
Awake.install(Device, UIManager) -- once
local function wait(deadline)
    local events = Device.input:waitEvent(now, deadline)
    assert(sleep == true, "the sleep mode is put back")
    assert(deadline == nil or events[1] == deadline, "what came is passed on")
    return waits[#waits]
end

assert(wait(103) == "asleep", "the status bar's look every three seconds keeps nothing awake")
Awake.during(2)
Awake.during(1) -- a shorter one doesn't cut the longer
assert(wait(101) == "awake", "the box's second passes awake")
now = 101.5
assert(wait(103) == "awake")
assert(wait(nil) == "asleep", "a wait with no end is never made awake")
UIManager._prevent_standby_count = 1
assert(wait(103) == "asleep", "KOReader's own forbidding is left alone")
UIManager._prevent_standby_count = 0
fail = true
assert(not pcall(wait, 103) and sleep == true, "an error leaves the sleep mode as it was")
fail = false
now = 102
assert(wait(103) == "asleep", "the time is over")
assert(#waits == 7)
print("ok")
