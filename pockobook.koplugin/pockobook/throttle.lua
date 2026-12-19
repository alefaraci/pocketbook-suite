--[[--
A drag's redraws, at most one an interval. Pans come faster than an e-ink screen can show
them: each only records where the finger is, and poke() asks for a redraw, run INTERVAL
later at the latest position, so a backlog never plays out after the finger stops.
]]

local UIManager = require("ui/uimanager")

local Throttle = {
    INTERVAL = 0.05, -- seconds
}
Throttle.__index = Throttle

--- Runs fn at most every interval (by default INTERVAL), when poked.
function Throttle.new(fn, interval)
    local t = setmetatable({ interval = interval or Throttle.INTERVAL, scheduled = false }, Throttle)
    t.run = function()
        t.scheduled = false
        fn()
    end
    return t
end

--- fn soon, unless it's already waiting.
function Throttle:poke()
    if self.scheduled then return end
    self.scheduled = true
    UIManager:scheduleIn(self.interval, self.run)
end

--- Not after all: the drag's over.
function Throttle:cancel()
    if not self.scheduled then return end
    UIManager:unschedule(self.run)
    self.scheduled = false
end

return Throttle
