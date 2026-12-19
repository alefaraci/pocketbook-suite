--[[--
The notes' text size panel (NotesTab.qml's font size): over the Contents screen's header
and the list's top, × and ✓ either side of "Font size", and below, − and + either side of
a slider of the sizes. The notes show each size as it's chosen; ✓ keeps it, × goes back to
the one kept.

Made by Contents (screen) for a list with textSize() and setTextSize(step, keep): the
notes'. It reads the screen's header, header_line_y, panel_line_y and panel_bottom, and
draws and presses through it.
]]

local Geom = require("ui/geometry")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local Notes = require("pockobook/notes")
local Slider = require("pockobook/slider")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local TextSizePanel = {}
TextSizePanel.__index = TextSizePanel

function TextSizePanel:new(o)
    o = setmetatable(o, self)
    o:layout()
    return o
end

local function iconRect(name, x, cy)
    local size = Icons.size(name)
    return Geom:new{ x = x, y = cy - math.floor(size.h / 2), w = size.w, h = size.h }
end

--- Lays the panel out over the screen as it now is.
function TextSizePanel:layout()
    local screen = self.screen
    local w, hd = screen.dimen.w, screen.header
    local cy = hd.y + math.floor((hd.h - Theme.line) / 2)
    self.close_rect = iconRect("close", dp(10), cy)
    local done = iconRect("done", 0, cy)
    done.x = w - dp(10) - done.w
    self.done_rect = done
    -- The slider's row, under the header's line
    local row_y = screen.header_line_y + Theme.line
    self.row = Geom:new{ x = 0, y = row_y, w = w, h = screen.panel_line_y - row_y }
    local rcy = row_y + math.floor(self.row.h / 2)
    self.minus_rect = iconRect("minus", dp(16), rcy)
    local plus = iconRect("plus", 0, rcy)
    plus.x = w - dp(16) - plus.w
    self.plus_rect = plus
    local slider = Slider:new{
        pointer = "fw2_slider_icon", dot = fd(10), thin = math.floor(dp(1.6) + 0.5),
        steps = #Notes.TEXT_SIZES - 1, rect = Geom:new{},
    }
    local ph = slider.pointer_size.h
    local sx = self.minus_rect.x + self.minus_rect.w
    slider.rect = Geom:new{ x = sx, y = rcy - math.floor(ph / 2), w = plus.x - sx, h = ph }
    self.slider = slider
end

--- What the panel covers: the header and its own row under it.
function TextSizePanel:area()
    local screen = self.screen
    local hd = screen.header
    return Geom:new{ x = 0, y = hd.y, w = screen.dimen.w, h = screen.panel_bottom - hd.y }
end

--- Closes the panel: keep, the size shown is kept; else the kept one comes back.
function TextSizePanel:close(keep)
    local screen = self.screen
    screen.size_panel = nil
    if keep then
        self.list:setTextSize(self.list:textSize(), true)
    else
        self.list:setTextSize(nil)
    end
    screen:redraw(self:area())
end

-- The step under a point on the slider, 1 to the number of sizes
function TextSizePanel:stepAt(x)
    local steps = self.slider.steps
    return math.floor(self.slider:fractionAt(x) * steps + 0.5) + 1
end

function TextSizePanel:trySize(step)
    step = math.max(1, math.min(#Notes.TEXT_SIZES, step))
    if step == self.list:textSize() then return end
    self.list:setTextSize(step)
    self.screen:redraw(self.row)
end

function TextSizePanel:paintTo(bb)
    local screen = self.screen
    local w, hd = screen.dimen.w, screen.header
    Draw.fill(bb, 0, hd.y, w, screen.panel_bottom - hd.y, Theme.WHITE)
    for _i, b in ipairs({ { "close", self.close_rect }, { "done", self.done_rect } }) do
        if self.pressed == b[1] then
            Draw.iconInvertedCircle(bb, b[1], b[2])
        else
            Draw.icon(bb, b[1], b[2])
        end
    end
    Draw.text(bb, _("Font size"):upper(), Theme.face("body"), Geom:new{ x = 0, y = hd.y, w = w, h = hd.h - Theme.line })
    Draw.fill(bb, 0, screen.header_line_y, w, Theme.line, Theme.BLACK)
    Draw.icon(bb, self.pressed == "minus" and "minus_inv" or "minus", self.minus_rect)
    Draw.icon(bb, self.pressed == "plus" and "plus_inv" or "plus", self.plus_rect)
    self.slider:paintTo(bb, (self.list:textSize() - 1) / self.slider.steps)
    Draw.fill(bb, 0, screen.panel_line_y, w, Theme.line, Theme.BLACK)
end

--- The button under pos (Overlay.control), if any: close, done, minus, plus.
function TextSizePanel:controlAt(pos)
    local screen = self.screen
    local function step(by, rect)
        return function() self:trySize(self.list:textSize() + by) screen:redraw(rect) end
    end
    for _i, b in ipairs({
        { "close", self.close_rect, function() self:close(false) end },
        { "done", self.done_rect, function() self:close(true) end },
        { "minus", self.minus_rect, step(-1, self.minus_rect) },
        { "plus", self.plus_rect, step(1, self.plus_rect) },
    }) do
        if pos:intersectWith(b[2]) then return Overlay.control(self, "pressed", b[1], b[2], b[3]) end
    end
end

--- A tap anywhere over the panel but its buttons (controlAt). Returns true if it took it.
function TextSizePanel:onTap(pos)
    if pos:intersectWith(self.row) then
        self:trySize(self:stepAt(pos.x))
        return true
    end
    return pos:intersectWith(self:area())
end

--- A drag that starts on the slider's row moves it, a step at a time. True if it took it.
function TextSizePanel:onPan(ges)
    if not (self.dragging or (ges.start_pos or ges.pos):intersectWith(self.row)) then return false end
    self.dragging = true
    self:trySize(self:stepAt(ges.pos.x))
    return true
end

function TextSizePanel:onPanRelease()
    if not self.dragging then return false end
    self.dragging = nil
    return true
end

return TextSizePanel
