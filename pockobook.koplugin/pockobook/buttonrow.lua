--[[--
The firmware's row of buttons along a dialog's bottom: a 1 px line across the inside of
the border, then the buttons, a 1 px line between each two, each label in capitals,
centred, wrapping when it's too long for its button ("DELETE SCREENSHOT"); the row as high
as min_h or as the tallest label needs. A pressed button is inverted. The line is above
the buttons, and the box is split as its width divides (two meet at its middle; the native
question's, pbmessage.lua, and the `eraser-dialog-*` captures).

Positions are relative to the dialog's box, as its dialog's other parts are.
]]

local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")

local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local ButtonRow = {}
ButtonRow.__index = ButtonRow

--- A row for a box `w` wide with a border `border` thick: the line at `y`, the buttons
--- under it. args: labels, face (Body by default), min_h (dp(56) by default). row.h is its
--- height, line included; row.cells[i] = { label, rel }.
function ButtonRow.new(args)
    local self = setmetatable({}, ButtonRow)
    local w, border, y = args.w, args.border, args.y
    local face = args.face or Theme.face("body")
    local n = #args.labels
    self.border, self.y, self.w = border, y, w
    self.cells = {}
    local h = args.min_h or dp(56)
    -- Where the line after the i-th button is
    local function divider(i)
        return math.floor(w * i / n)
    end
    for i, label in ipairs(args.labels) do
        -- Its share of the box, inside the border, between the lines
        local x0 = i == 1 and border or divider(i - 1) + 1
        local x1 = i == n and w - border or divider(i)
        local text = TextBoxWidget:new{ text = label:upper(), face = face, width = x1 - x0 - 2 * dp(10),
                                        alignment = "center" }
        h = math.max(h, text:getSize().h + dp(8))
        self.cells[i] = { label = label, x = x0, w = x1 - x0, text = text }
    end
    for _, c in ipairs(self.cells) do
        c.rel = Geom:new{ x = c.x, y = y + 1, w = c.w, h = h }
    end
    self.h = h + 1
    return self
end

--- Drawn in the dialog at d (its box on the screen); pressed: the button's number, if any
function ButtonRow:paint(bb, d, pressed)
    Draw.fill(bb, d.x + self.border, d.y + self.y, self.w - 2 * self.border, 1, Theme.BLACK)
    for i, c in ipairs(self.cells) do
        local r = c.rel
        local x, y = d.x + r.x, d.y + r.y
        if i > 1 then Draw.fill(bb, x - 1, y, 1, r.h, Theme.BLACK) end
        local th = c.text:getSize().h
        c.text:paintTo(bb, x + dp(10), y + math.floor((r.h - th) / 2))
        if pressed == i then Draw.invertRegion(bb, x, y, r.w, r.h) end
    end
end

--- The button at pos (on the screen) in the dialog at d: its number and rect, if any
function ButtonRow:at(d, pos)
    for i, c in ipairs(self.cells) do
        local r = Geom:new{ x = d.x + c.rel.x, y = d.y + c.rel.y, w = c.rel.w, h = c.rel.h }
        if pos:intersectWith(r) then return i, r end
    end
end

function ButtonRow:free()
    for _, c in ipairs(self.cells) do c.text:free() end
end

return ButtonRow
