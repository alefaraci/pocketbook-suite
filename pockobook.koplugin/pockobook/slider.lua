--[[--
The firmware's slider: a thin track between two end dots, a thick line from the start to
the pointer, and the pointer, an image. The reader's page slider (its Scroller.qml) and the
shared controls' slider (com.pocketbook.controls' Scroller, used by the frontlight) are
drawn the same way at different sizes.

    local slider = Slider:new{ rect = ..., pointer = "fw2_slider_icon", dot = dp(4), thin = 1 }
    slider:paintTo(bb, fraction)       -- fraction of the way along, 0 to 1
    slider:fractionAt(x)               -- the fraction under a point

With steps (a number of steps between the ends), a tick across the track at each step
between them, as the shared controls' GradationScroller: pixelsFromDesign(21) high, the
track's thickness wide.
]]


local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Theme = require("pockobook/theme")

local fd = Theme.fromDesign

local Slider = {}
Slider.__index = Slider

--- rect: the slider's area; its height is the pointer's.
--- pointer: a theme icon. dot: the end dots' diameter.
--- thin: the track's thickness; the thick line is 2 x thin + (thin % 2), as the firmware's.
function Slider:new(o)
    o = setmetatable(o, self)
    o.thin = o.thin or 1
    o.pointer_size = Icons.size(o.pointer, Theme.dp(32))
    return o
end

-- The track runs between the pointer's centres at either end
function Slider:ends()
    local half = math.floor(self.pointer_size.w / 2)
    return self.rect.x + half, self.rect.x + self.rect.w - half
end

--- A finger's x, to the nearest pixel, held between the pointer's ends.
function Slider:clampX(x)
    local x0, x1 = self:ends()
    return math.max(x0, math.min(x1, math.floor(x + 0.5)))
end

function Slider:fractionAt(x)
    local x0, x1 = self:ends()
    return math.max(0, math.min(1, (x - x0) / (x1 - x0)))
end

function Slider:xAt(fraction)
    local x0, x1 = self:ends()
    return math.floor(x0 + fraction * (x1 - x0) + 0.5)
end

--- Draws the slider with its pointer at fraction, or at pointer_x if given. With
--- hide_pointer, only the track and the thick line, as while the firmware's is dragged.
function Slider:paintTo(bb, fraction, pointer_x, hide_pointer)
    local r = self.rect
    local color = Theme.BLACK
    local cy = r.y + math.floor((r.h - 1) / 2)
    local x0, x1 = self:ends()
    local radius = math.floor(self.dot / 2)
    local thin = self.thin
    local thick = 2 * thin + (thin % 2)
    Draw.circle(bb, x0 + radius, cy, radius, color)
    Draw.circle(bb, x1 - radius, cy, radius, color)
    local inset = Theme.dp(2)
    Draw.fill(bb, x0 + inset, cy - math.floor(thin / 2), x1 - x0 - 2 * inset, thin, color)
    local px = pointer_x or self:xAt(fraction)
    if px > x0 + inset then
        Draw.fill(bb, x0 + inset, cy - math.floor(thick / 2), px - x0 - inset, thick, color)
    end
    if self.steps and self.steps > 1 then
        local tick_h = fd(21)
        for i = 1, self.steps - 1 do
            local tx = self:xAt(i / self.steps)
            Draw.fill(bb, tx - math.floor(thin / 2), cy - math.floor(tick_h / 2), thin, tick_h, color)
        end
    end
    if not hide_pointer then
        local icon = Icons.widget(self.pointer)
        if icon then
            icon:paintTo(bb, px - math.floor(self.pointer_size.w / 2), r.y)
        end
    end
end

return Slider
