--[[--
Scrolling for a list that follows the finger, as the firmware's lists do: while it's
dragged it moves with the finger, redrawn in A2 at most every Throttle.INTERVAL; let go, it's drawn
properly where it stopped; a quick flick carries it on FLICK times as far.

    local scroll = DragScroll:new{
        area = function() return rect end,          -- where the list is
        height = function() return content_h end,   -- how tall its content is
        redraw = function(mode) ... end,            -- redraw the list's area
    }
    scroll.offset                                    -- pixels scrolled
    scroll:onPan(ges)  scroll:onPanRelease()  scroll:onSwipe(ges)  scroll:cancel()
    scroll.dragging                                  -- a drag is under way (ignore taps)
    scroll:paintBar(bb, rect)                        -- where the list is, at its right edge
                                                     -- (of rect, if not the whole list)
]]


local A2 = require("pockobook/a2")
local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")
local Throttle = require("pockobook/throttle")

local DragScroll = {}
DragScroll.__index = DragScroll

-- The shortest time between redraws while dragged (seconds)
-- How much further than the finger a quick flick carries the list
DragScroll.FLICK = 2

function DragScroll:new(o)
    o = setmetatable(o, self)
    o.offset = o.offset or 0
    o.throttle = Throttle.new(function()
        if o.dragging then o.redraw("a2") end
    end)
    return o
end

function DragScroll:max()
    return math.max(0, self.height() - self.area().h)
end

function DragScroll:clamp(offset)
    return math.max(0, math.min(self:max(), math.floor(offset + 0.5)))
end

--- Where the list is, as the firmware's lists show it: a short thick bar at the right
--- edge of the list, its length the part of the list in view. Nothing if it all fits.
--- rect: where the bar runs, if not the whole list (to keep clear of page buttons).
function DragScroll:paintBar(bb, rect)
    local max = self:max()
    if max == 0 then return end
    local a = rect or self.area()
    local dp = Theme.dp
    local bar_w = dp(4)
    local bar_h = math.max(dp(20), math.floor(a.h * self.area().h / self.height()))
    local bar_y = a.y + dp(4) + math.floor((a.h - dp(8) - bar_h) * self.offset / max)
    Draw.roundedRect(bb, a.x + a.w - dp(4) - bar_w, bar_y, bar_w, bar_h, Theme.BLACK, math.floor(bar_w / 2))
end

--- Moves to offset and redraws in mode ("ui" redraws even if it didn't move).
function DragScroll:scrollTo(offset, mode)
    offset = self:clamp(offset)
    if offset == self.offset and mode ~= "ui" then return end
    self.offset = offset
    self.redraw(mode)
end

--- Returns true if the pan was the list's.
function DragScroll:onPan(ges)
    if not self.dragging then
        if self:max() == 0 or not (ges.start_pos or ges.pos):intersectWith(self.area()) then return false end
        self.dragging = { from = self.offset }
        A2.begin()
    end
    local offset = self:clamp(self.dragging.from - (ges.relative and ges.relative.y or 0))
    if offset ~= self.offset then
        self.offset = offset
        self.throttle:poke()
    end
    return true
end

function DragScroll:cancel()
    self.throttle:cancel()
    self.dragging = nil
    A2.finish()
end

function DragScroll:onPanRelease()
    if not self.dragging then return false end
    self:cancel()
    self:scrollTo(self.offset, "ui")
    return true
end

--- A quick flick, perhaps after some pans. Returns true if it was the list's.
function DragScroll:onSwipe(ges)
    local from = self.dragging and self.dragging.from or self.offset
    if not self.dragging and (self:max() == 0 or not ges.pos:intersectWith(self.area())) then return false end
    self:cancel()
    if ges.direction ~= "north" and ges.direction ~= "south" then
        self:scrollTo(self.offset, "ui")
        return true
    end
    local dy = ges.end_pos and (ges.end_pos.y - ges.pos.y)
        or (ges.direction == "north" and -1 or 1) * (ges.distance or self.area().h)
    self:scrollTo(from - DragScroll.FLICK * dy, "ui")
    return true
end

return DragScroll
