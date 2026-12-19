--[[--
PocKoBook: the light follows the finger.

KOReader sets the brightness and the warmth with a swipe up or down an edge of the page
(Gestures plugin; DeviceListener's calculateGestureDelta). It changes them once, as the
finger lifts, by the square of the swipe's length, and not at all if the swipe took longer
than GestureDetector's swipe interval. The firmware's reader changes them while the finger
moves. This does as the firmware: a drag up or down an edge changes the light at every
step, for as long as the finger is down, and the firmware's box shows the level.

Which edge sets what is read from KOReader's gesture settings as a drag starts: an edge
whose swipe up or down has a brightness action sets the brightness, one with a warmth
action the warmth, and an edge with neither is left alone. Up is always more. Those swipes
are what a drag ends as, so they're taken here before the Gestures plugin sees them
(main.lua's zones override its own); KOReader's gesture settings aren't changed, and
outside a book the swipes are KOReader's (but in the app News: newsscreen.lua).

Left to KOReader: a drag that starts sideways (a page turn), two fingers, and a long press
(text selection), wherever they start.

A pan's `pos` is where the finger is, a swipe's where it started (GestureDetector), so the
zones are the whole screen and where the drag started is checked here.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local Awake = require("pockobook/awake")
local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")
local Throttle = require("pockobook/throttle")

local dp = Theme.dp

local LightDrag = {
    -- How much of the screen's height takes the light from one end of its range to the
    -- other. Smaller is quicker and coarser.
    SPAN = 1,
    -- How long the box stays once the finger is up (seconds)
    LINGER = 1,
    -- The box's redraws while the finger moves, at most one each (seconds). The light
    -- itself changes at once.
    REDRAW = 0.15,
}

-- Dispatcher's actions on an edge's swipes, and what they set
local KINDS = {
    increase_frontlight = "brightness",
    decrease_frontlight = "brightness",
    increase_frontlight_warmth = "warmth",
    decrease_frontlight_warmth = "warmth",
}

local LABELS = {
    brightness = _("Brightness"),
    warmth = _("Warmth"),
}

-- The level's box ---------------------------------------------------------------------------

-- A toast: UIManager keeps it on top and never gives it the gestures, which go on to the
-- reader beneath (and so to the drag's own zones)
-- As the firmware's reader shows it (measured from a video of an Era: no capture of it, and
-- it isn't in the QML the rest was laid out from): a rounded frame six tenths of the screen
-- wide, a fifth of the way down; the light's "less" icon at the left and its "more" at the
-- right, each in a square the frame's height; between them the name and the level in
-- percent, and under them a bar, a thin track with a thick line as far as the level.
local Box = WidgetContainer:extend{
    name = "pockobook_light_drag",
    toast = true,
    kind = nil,
    value = 0,
    fraction = 0, -- of the light's range, 0 to 1
}

-- The theme's icons, as the system panel's controls name them: with "_minus" and "_plus"
local ICONS = {
    brightness = "frontlight",
    warmth = "smartlight",
}

function Box:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local w = math.floor(math.min(sw, sh) * 0.6)
    local h = dp(53)
    local r = Geom:new{ x = math.floor((sw - w) / 2), y = math.floor(sh * 0.2), w = w, h = h }
    self.dimen = r
    -- The frame's line, thicker than the video's (3 pixels on the Era Lite), as asked, and
    -- its corners as the plugin's dialogs have them (Draw.dialogFrame's own radius)
    self.border = math.max(3, dp(2.3))
    self.radius = math.floor(dp(5.3) + self.border / 2)
    -- The icons' squares, inside the frame's line and clear of its corners: the theme's
    -- icons are drawn with their white background, which over the corners' inner curve
    -- left them looking cut off. A square this far in stays inside the curve.
    local inner_radius = math.max(0, self.radius - self.border)
    local inset = self.border + math.ceil(inner_radius * 0.3) + 1
    local cell = h - 2 * inset
    self.minus = Geom:new{ x = r.x + inset, y = r.y + inset, w = cell, h = cell }
    self.plus = Geom:new{ x = r.x + r.w - inset - cell, y = r.y + inset, w = cell, h = cell }
    local x0, x1 = r.x + h, r.x + r.w - h
    local line_h = Theme.lineHeight("body_small")
    self.label = Geom:new{ x = x0, y = r.y + math.floor(h * 0.35 - line_h / 2), w = x1 - x0, h = line_h }
    self.track_h = math.max(3, math.floor(dp(2) + 0.5))
    self.bar_h = math.max(self.track_h + 2, math.floor(dp(4) + 0.5))
    self.bar = Geom:new{ x = x0, y = r.y + math.floor(h * 0.74 - self.bar_h / 2), w = x1 - x0, h = self.bar_h }
end

function Box:paintTo(bb)
    Draw.dialogFrame(bb, self.dimen, self.border, self.radius)
    local icons = ICONS[self.kind]
    -- Clipped to their squares: the theme's icons come with a white background of their own
    Draw.iconClipped(bb, icons .. "_minus", self.minus)
    Draw.iconClipped(bb, icons .. "_plus", self.plus)
    Draw.text(bb, LABELS[self.kind] .. " " .. self.value .. " %", Theme.face("body_small"), self.label, "left")
    -- The track: a grey outline, and the thick line over it from its start
    local bar = self.bar
    local ty = bar.y + math.floor((bar.h - self.track_h) / 2)
    Draw.roundedRect(bb, bar.x, ty, bar.w, self.track_h, Theme.GREY, math.floor(self.track_h / 2))
    Draw.roundedRect(bb, bar.x + 1, ty + 1, bar.w - 2, self.track_h - 2, Theme.WHITE, math.floor((self.track_h - 2) / 2))
    if self.fraction > 0 then
        local w = math.max(bar.h, math.floor(bar.w * self.fraction + 0.5))
        Draw.roundedRect(bb, bar.x, bar.y, w, bar.h, Theme.BLACK, math.floor(bar.h / 2))
    end
end

local box        -- on screen, or nil
local redraw     -- its throttle

local function closeBox()
    if not box then return end
    redraw:cancel()
    UIManager:close(box, "ui", box.dimen)
    box = nil
end

-- fraction: the level as a part of the light's range, 0 to 1
local function showBox(kind, value, fraction)
    UIManager:unschedule(closeBox)
    if not box then
        box = Box:new{ kind = kind, value = value, fraction = fraction }
        redraw = Throttle.new(function()
            if box then UIManager:setDirty(box, "fast", box.dimen) end
        end, LightDrag.REDRAW)
        UIManager:show(box, "ui", box.dimen)
    elseif box.kind ~= kind or box.value ~= value then
        box.kind, box.value, box.fraction = kind, value, fraction
        redraw:poke()
    end
end

-- The light ---------------------------------------------------------------------------------

local function available(kind)
    if kind == "warmth" then return Device:hasNaturalLight() end
    return Device:hasFrontlight()
end

local function range(kind, powerd)
    -- KOReader's warmth is 0 to 100 whatever the device's own steps
    if kind == "warmth" then return 0, 100 end
    return powerd.fl_min, powerd.fl_max
end

local function current(kind, powerd)
    -- The PocketBook's brightness is asked of the firmware each time, and its warmth with it
    local brightness = powerd:frontlightIntensity()
    if kind == "warmth" then return powerd:frontlightWarmth() end
    return brightness
end

-- As DeviceListener sets them: the lowest brightness is the light off
local function set(kind, value, powerd)
    if kind == "warmth" then
        powerd:setWarmth(value)
    elseif value <= powerd.fl_min then
        powerd:turnOffFrontlight()
    else
        powerd:setIntensity(value)
    end
end

-- The drag ----------------------------------------------------------------------------------

local drag       -- { kind, x, y (where it started), from, value }
local refused    -- where a drag that isn't the light's started

-- A drag whose end never comes (a second finger put down makes it another gesture, whose
-- end isn't the light's): ended by itself after this long without a move (seconds)
LightDrag.IDLE = 10
local finish
local function endIdle() finish() end
local function stayAwake()
    UIManager:unschedule(endIdle)
    UIManager:scheduleIn(LightDrag.IDLE, endIdle)
end

--- Which edge a point is on, "left" or "right": the zones of KOReader's edge swipes.
function LightDrag.side(pos)
    local w = Screen:getWidth()
    local left = G_defaults:readSetting("DSWIPE_ZONE_LEFT_EDGE") or { x = 0, w = 1/8 }
    local right = G_defaults:readSetting("DSWIPE_ZONE_RIGHT_EDGE") or { x = 7/8, w = 1/8 }
    if pos.x >= left.x * w and pos.x < (left.x + left.w) * w then return "left" end
    if pos.x >= right.x * w and pos.x <= (right.x + right.w) * w then return "right" end
end

--- What a drag on that edge sets, "brightness" or "warmth", by KOReader's gesture settings
--- (without the Gestures plugin, its defaults: brightness on the left, warmth on the right);
--- nil if neither, or the device hasn't that light.
function LightDrag.kind(ui, side)
    local kind
    local gestures = ui.gestures and ui.gestures.gestures
    if gestures then
        for _i, way in ipairs{ "up", "down" } do
            local actions = gestures["one_finger_swipe_" .. side .. "_edge_" .. way]
            if type(actions) == "table" then
                for action in pairs(actions) do
                    kind = kind or KINDS[action]
                end
            end
        end
    else
        kind = side == "left" and "brightness" or "warmth"
    end
    if kind and available(kind) then return kind end
end

-- The level, as the box shows it
local function show(kind, value, powerd)
    local lo, hi = range(kind, powerd)
    showBox(kind, value, hi > lo and (value - lo) / (hi - lo) or 0)
end

local function begin(kind, pos)
    local powerd = Device:getPowerDevice()
    local from = current(kind, powerd)
    drag = { kind = kind, x = pos.x, y = pos.y, from = from, value = from }
    show(kind, from, powerd)
    stayAwake()
end

-- dy: how far the finger is below where it started
local function move(dy)
    local powerd = Device:getPowerDevice()
    local lo, hi = range(drag.kind, powerd)
    local span = Screen:getHeight() * LightDrag.SPAN
    local value = math.floor(drag.from - dy / span * (hi - lo) + 0.5)
    value = math.max(lo, math.min(hi, value))
    stayAwake()
    if value == drag.value then return end
    drag.value = value
    set(drag.kind, value, powerd)
    show(drag.kind, value, powerd)
end

finish = function()
    UIManager:unschedule(endIdle)
    if not drag then return end
    -- As DeviceListener after it sets the brightness: whether the light was on, for a resume
    if drag.kind == "brightness" then Device:getPowerDevice():updateResumeFrontlightState() end
    drag = nil
    if box then
        -- Drawn properly, after the quick updates
        redraw:cancel()
        UIManager:setDirty(box, "ui", box.dimen)
        UIManager:scheduleIn(LightDrag.LINGER, closeBox)
        -- In an app the reader may fall asleep first, and the box stay until a touch
        Awake.during(LightDrag.LINGER + 1)
    end
end

local function sameStart(a, pos)
    return a ~= nil and a.x == pos.x and a.y == pos.y
end

--- A pan anywhere on the page. True if it's the light's.
function LightDrag.onPan(ui, ges)
    local start, rel = ges.start_pos, ges.relative
    if not start or not rel then return false end
    if drag then
        if sameStart(drag, start) then
            move(rel.y)
            return true
        end
        -- Another drag, the last one's end never seen
        finish()
    end
    if sameStart(refused, start) then return false end
    local side = LightDrag.side(start)
    -- Up or down more than sideways, as it starts
    local kind = side and math.abs(rel.y) > math.abs(rel.x) and LightDrag.kind(ui, side)
    if not kind then
        refused = { x = start.x, y = start.y }
        return false
    end
    refused = nil
    begin(kind, start)
    move(rel.y)
    return true
end

--- The finger lifted after a slow drag.
function LightDrag.onPanRelease(ui, ges)
    refused = nil
    if not drag then return false end
    move(ges.pos.y - drag.y)
    finish()
    return true
end

--- The finger lifted after a quick drag: a swipe, or a multiswipe if it went up and down.
function LightDrag.onSwipe(ui, ges)
    local was_refused = refused ~= nil
    refused = nil
    if drag then
        if ges.end_pos then move(ges.end_pos.y - drag.y) end
        finish()
        return true
    end
    -- A flick so quick that no pan came before it
    if was_refused or ges.ges ~= "swipe" or not ges.end_pos then return false end
    if ges.direction ~= "north" and ges.direction ~= "south" then return false end
    local side = LightDrag.side(ges.pos)
    local kind = side and LightDrag.kind(ui, side)
    if not kind then return false end
    begin(kind, ges.pos)
    move(ges.end_pos.y - ges.pos.y)
    finish()
    return true
end

--- The book closing, or the screen turning: no drag, no box.
function LightDrag.cancel()
    drag, refused = nil, nil
    UIManager:unschedule(endIdle)
    UIManager:unschedule(closeBox)
    closeBox()
end

return LightDrag
