--[[--
PocKoBook: the way the device is held, asked of the firmware rather than waited for, and
taken even while the program is behind.

KOReader turns the screen when it's told of a turn of the device, and it's only told while
it is in front. Behind (the home screen or another program in front), nothing reaches it;
back in front, on this reader, it asks the firmware once how the device is held
(PocketBookPowerD:afterResume). But the firmware, bringing a program back in front, first
shows that program's own memory of the screen as it was left: turned the old way, for a
moment, before the program has drawn anything (the user, 2026-12-10, of KOReader, Stats and
Quotes alike; what the firmware shows first was found on 2026-12-08, see the guide's
"Cambio di libro dalla home").

So while a program of the plugin's is behind, the way the device is held is looked at
every second, and a turn is taken there and then: the screen is turned and drawn again
into the program's memory, with nothing sent to the screen, which is another program's
meanwhile (KOReader's refreshes are held back for that drawing alone). Back in front the
firmware finds the page already the right way up.

- Held.now(): the way the device is held, as KOReader's input names a turn of it.
- Held.give(): that, given to KOReader as a turn of the device, as its own asking does:
  KOReader drops it with its turning off and keeps to its lock of the orientation.
- Held.setTurning(on): KOReader's turning with the device put on or off.
- Held.watch(take) and Held.stop(): the looking every second, from going behind to coming
  back; take() does the taking and says whether anything is to be drawn.
- Held.quietly(fn): fn, and what it left to be drawn, without the screen being asked.
- Held.keepQuiet(): nothing more is sent to the screen until Held.stop().

Behind, KOReader holds its input back (Device:_beforeSuspend, Input:inhibitInput): its
handler of a turn of the device is put aside (Input._gyro_ev_handler) and one that does
nothing stands in its place until KOReader is back in front. So behind, a turn is given to
the handler put aside, and the turning is put on or off there: given to the one standing in,
the page never turned behind, and came back the old way for a moment (the user, 2026-12-14);
and a turning switched on behind was undone on the way back, when KOReader puts back what it
had put aside. On a KOReader that keeps it elsewhere, both go to the handler in place, as
before.

GetGSensorOrientation is the firmware's function KOReader itself calls on this reader each
time it comes back in front. What the looking costs the battery isn't measured.
]]

local Device = require("device")
local InkView = require("pockobook/inkview")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Held = {}

-- Seconds between looks at the way the device is held, while behind
Held.WATCH_S = 1

--- The way the device is held now, as KOReader's input names a turn of it; nil where it
--- can't be asked.
function Held.now()
    local held
    pcall(function()
        if not Device:hasGSensor() then return end
        local iv = InkView.load("orientation", "int GetGSensorOrientation();", { "GetGSensorOrientation" })
        local translate = Device.input.input and Device.input.input.translateInkViewOrientation
        if iv and translate then held = translate(iv.GetGSensorOrientation()) end
    end)
    return held
end

-- KOReader's handler of a turn of the device: the one in place or, while KOReader holds
-- its input back, the one it has put aside
local function handler(input)
    return input._gyro_ev_handler or input.handleGyroEv
end

local giving = false

--- The way the device is held now, given to KOReader as a turn of the device. Returns the
--- event KOReader wants sent for it: none when there's no turn to take, or when KOReader
--- has seen to it by itself (its lock of the orientation).
function Held.give()
    local held = Held.now()
    if held == nil then return nil end
    local input = Device.input
    giving = true
    local ok, event = pcall(handler(input), input, { value = held })
    giving = false
    if not ok then error(event, 0) end
    return event
end

--- Whether a turn is being given by Held.give (its caller takes the event), not told by
--- the sensor: for what takes the sensor's turns where they are read (turns.lua).
function Held.giving()
    return giving
end

--- KOReader's turning with the device put on or off (Device:toggleGSensor), behind too:
--- there it's what KOReader has put aside that is set, which is what it puts back.
function Held.setTurning(on)
    local input = Device.input
    if input._gyro_ev_handler ~= nil then
        input._gyro_ev_handler = on and input.handleMiscGyroEv or input.voidEv
    else
        Device:toggleGSensor(on)
    end
end

-- What KOReader's framebuffer sends the screen through (ffi/framebuffer.lua)
local REFRESHES = { "refreshFullImp", "refreshPartialImp", "refreshNoMergePartialImp", "refreshFlashPartialImp",
    "refreshUIImp", "refreshNoMergeUIImp", "refreshFlashUIImp", "refreshFastImp", "refreshA2Imp",
    "refreshWaitForLastImp" }
local function nothing() end

-- KOReader's own refreshes while they are held back, and whether they stay so past the
-- drawing that held them back (Held.keepQuiet)
local kept, stay

local function hush()
    if kept then return false end
    local screen = Device.screen
    kept = {}
    for _i, name in ipairs(REFRESHES) do
        kept[name] = rawget(screen, name)
        screen[name] = nothing
    end
    return true
end

local function unhush()
    if not kept then return end
    local screen = Device.screen
    for _i, name in ipairs(REFRESHES) do screen[name] = kept[name] end
    kept, stay = nil, nil
end

--- Runs fn; if it returns true, what it left to be drawn is drawn at once. Nothing is sent
--- to the screen for either: KOReader's refreshes are held back meanwhile, and are its own
--- again afterwards, whatever happens in fn (unless fn asked for more: Held.keepQuiet).
--- Returns false if fn failed (it's logged).
function Held.quietly(fn)
    local mine = hush()
    local ok, err = pcall(function()
        if fn() then UIManager:forceRePaint() end
    end)
    if mine and not stay then unhush() end
    if not ok then logger.warn("PocKoBook: drawing while behind failed:", err) end
    return ok
end

--- From now until Held.stop(), nothing is sent to the screen. For a turn of the book's page
--- taken behind: KOReader goes on drawing for it a while after (the chapter laid out
--- again, then the whole book and the book opened anew), and the screen is another
--- program's all that time. It's all drawn into KOReader's memory of the screen, which is
--- what the firmware shows first on the way back.
function Held.keepQuiet()
    hush()
    stay = true
end

local tick

--- From now until Held.stop(): every Held.WATCH_S, take() is run quietly (it returns true
--- when it has left something to be drawn).
function Held.watch(take)
    Held.stop()
    local mine
    mine = function()
        if tick ~= mine then return end
        Held.quietly(take)
        if tick == mine then UIManager:scheduleIn(Held.WATCH_S, mine) end
    end
    tick = mine
    UIManager:scheduleIn(Held.WATCH_S, mine)
end

--- Whether the looking is on: the program is behind.
function Held.watching()
    return tick ~= nil
end

function Held.stop()
    if tick then
        UIManager:unschedule(tick)
        tick = nil
    end
    unhush()
end

return Held
