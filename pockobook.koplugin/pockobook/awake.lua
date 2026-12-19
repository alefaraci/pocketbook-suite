--[[--
The reader kept awake for a moment in the plugin's own apps (app.lua), for something that is
to go from the screen by itself.

Waiting for a touch, KOReader lets the reader go to sleep (its Input's waitForEvent: the
firmware's GoSleep, for up to three minutes, or ProcessEventLoop's own, while the firmware's
sleep mode is on, as KOReader sets it at the start). Asleep, a thing to be done in a second
isn't done until a touch wakes the reader. That is, by KOReader's code, why in the apps the
light's box stayed on the screen until a tap (the user, 2026-12-17; inside a book it goes by
itself). The messages that close after two seconds are made the same way.

So what shows such a box asks for the seconds it needs (Awake.during), and the waits begun
meanwhile are made with the sleep mode off. Asked for by name and not guessed from what is
due: the status bar looks at its icons every three seconds, and a reader awake for that would
never sleep.

In KOReader itself nothing is installed, and asking does nothing.
]]

local Awake = {}

local time -- KOReader's, once installed
local till -- its time until which the reader stays awake

--- The reader is kept awake for the next seconds.
function Awake.during(seconds)
    if not time then return end
    local wanted = time.now() + time.s(seconds)
    if not till or wanted > till then till = wanted end
end

--- From now on (app.lua). Device and UIManager: KOReader's.
function Awake.install(Device, UIManager)
    local input = Device.input
    if input.pockobook_awake then return end
    input.pockobook_awake = true
    time = require("ui/time")
    local own = input.waitEvent
    input.waitEvent = function(self, now, deadline)
        if till and time.now() >= till then till = nil end
        -- (with a standby already forbidden by KOReader, the mode is its own to put back)
        if not till or not deadline or (UIManager._prevent_standby_count or 0) > 0 then
            return own(self, now, deadline)
        end
        Device:setAutoStandby(false)
        local ok, events = pcall(own, self, now, deadline)
        Device:setAutoStandby(true)
        if not ok then error(events, 0) end
        return events
    end
end

return Awake
