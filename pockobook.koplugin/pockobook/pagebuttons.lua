--[[--
Page buttons over the bottom corners of a list, as in the firmware's lists: up on the
left, down on the right, each moving a screenful. They're half white, fading the rows
behind, with a 1 px line along the top and the inner side, rounded where they meet.
Measured for PBookOrbit (its PageButtons.qml): fromDesign(105) high, dp(82) wide, corner
radius dp(5.4), icons arrow_page_prev and arrow_page_next.
]]

local Geom = require("ui/geometry")

local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")

local fd = Theme.fromDesign

local PageButtons = {}
PageButtons.__index = PageButtons

--- area: the list's area; the buttons sit in its bottom corners.
--- The buttons' height, whatever the area.
function PageButtons.height()
    return fd(105)
end

function PageButtons:new(area)
    local o = setmetatable({}, self)
    o.h = PageButtons.height()
    o.w = Theme.dp(82)
    local y = area.y + area.h - o.h
    o.up = Geom:new{ x = area.x, y = y, w = o.w, h = o.h }
    o.down = Geom:new{ x = area.x + area.w - o.w, y = y, w = o.w, h = o.h }
    return o
end

local function paintButton(bb, rect, inner_left, icon, pressed)
    local r = Theme.dp(5.4)
    -- Half white over what's beneath (black shows as 128 grey), then the lines
    Draw.lighten(bb, rect.x, rect.y, rect.w, rect.h, 0x80 / 0xFF)
    -- The pressed look is redrawn a moment later, so inverting the screen here is fine
    -- (see draw.lua, "Two device pitfalls", 2)
    if pressed then bb:invertRect(rect.x, rect.y, rect.w, rect.h) end
    local color = Theme.BLACK
    Draw.fill(bb, rect.x, rect.y, rect.w, 1, color)
    local side_x = inner_left and rect.x or rect.x + rect.w - 1
    Draw.fill(bb, side_x, rect.y, 1, rect.h, color)
    -- Round the corner where they meet: the square corner cleared outside a quarter circle
    local n = r + 1
    Draw.corner(bb, inner_left and rect.x or rect.x + rect.w - n, rect.y, r, n, not inner_left, false,
        color, nil, Theme.WHITE)
    Draw.icon(bb, icon, rect)
end

function PageButtons:paintTo(bb, pressed)
    paintButton(bb, self.up, false, "arrow_page_prev", pressed == "up")
    paintButton(bb, self.down, true, "arrow_page_next", pressed == "down")
end

--- "up", "down" or nil for a point.
function PageButtons:hit(pos)
    if pos:intersectWith(self.up) then return "up" end
    if pos:intersectWith(self.down) then return "down" end
end

return PageButtons
