--[[--
The popup for selected text (selectionlite.lua): a bar under the selected text, and a
panel with one row of icons above the selection pointing at it, or below when there's no
room. From the firmware's TextSelectionColorPanel.qml and TextSelectionElements.qml, less
its colours, its bin and the handles at the selection's ends.

The panel is as high as the buttons' half of the firmware's (dp(163), made even), its
width from its buttons; its frame's line is as thick as KOReader's windows', and its
pointer is drawn with that line. The reader draws the selection's bar itself, not in QML:
dp(3.68) under the text on the firmware's captures.

The panel is placed as the firmware places its own (TextSelectionElements.qml's
setSelectionPanel), which goes by where the handles hang from the selection's ends: their
places are worked out (handleRect) though none is drawn.

A button can be off (the X-Ray's, when the book has none to use): its icon is drawn
lightened, and a tap in its share of the row does nothing, the popup staying open.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local Theme = require("pockobook/theme")

local dp = Theme.dp

-- How much a disabled button's icon is lightened: its black shows as the theme's grey for
-- disabled controls (Theme.GREY, #808080), as the page buttons' halved white does
local DISABLED_LIGHTEN = 0x80 / 0xFF

local SelectionPopup = Overlay:extend{
    name = "pockobook_selection_popup",
    -- The selection's boxes on the screen, in reading order
    boxes = nil,
    -- The row's buttons, each { action, icon, pressed, disabled }; one without a pressed
    -- icon is inverted while it's pressed; one disabled is drawn lightened and can't be
    -- pressed; one that `stays` leaves the popup open, its icon pressed, for on_action to
    -- close
    buttons = nil,
    -- Called with a button's action, the popup closed (but for a button that `stays`)
    on_action = nil,
    -- Called when it's closed without an action
    on_dismiss = nil,
}

--- The thickness of the bar under selected text, in pixels (selectionlite.lua draws the
--- same under a selection being made).
function SelectionPopup.barHeight()
    return math.max(1, dp(3.68))
end

--- The height of the buttons' row inside the frame's line: the half of the firmware's
--- panel (dp(163), made even) that had its buttons. A highlight's menu has its row of
--- icons as high (highlightlite.lua).
function SelectionPopup.rowHeight()
    local ph = dp(163)
    return (ph + ph % 2) / 2
end

function SelectionPopup:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    -- Every gesture over the page is the popup's while it's open
    self:listen{ "tap", "hold", "swipe", "pan", "pan_release", "hold_pan", "hold_release" }
    self:keys{ Close = "Back" }
    self.bar_h = SelectionPopup.barHeight()
    self:layoutPanel()
    self:placePanel()
end

-- Where the firmware's handle would hang from an end of the selection ("begin": the first
-- box's bottom left; "end": the last box's bottom right), facing as SelectionElements'
-- setHighlighterBegin/End would have it: inwards, unless it's too near the screen's side,
-- and up rather than down near the screen's bottom
local function handleRect(which, px, py, sw, sh)
    local size = Icons.size("social_highlighter_first", dp(24), dp(39))
    local leftwards
    if which == "begin" then leftwards = px >= size.w else leftwards = px > sw - size.w end
    local upwards = py >= sh - 2 * size.h
    return Geom:new{ x = leftwards and px - size.w or px, y = upwards and py - size.h or py, w = size.w, h = size.h }
end

function SelectionPopup:layoutPanel()
    local border = Size.border.window
    self.border = border
    local row_h = SelectionPopup.rowHeight()
    local icon = Theme.icon_size
    local n = #self.buttons
    local btns_w = n * icon
    local pw = btns_w + dp(21.33) * (n + 1) + 2 * border
    pw = math.min(pw, self.dimen.w - 2 * dp(8))
    -- The buttons' row alone, as high as it is in the firmware's panel (its half, and the
    -- border the other half would have had below)
    self.pw, self.ph = pw, row_h + border
    -- Offsets inside the panel
    local btn_margin = (pw - btns_w - 2 * border) / (n + 1)
    local top_margin = math.floor((row_h + border - icon) / 2)
    for i, b in ipairs(self.buttons) do
        b.dx = math.floor(border + i * btn_margin + (i - 1) * icon)
        b.dy = top_margin
        b.size = icon
    end
end

-- Where the panel goes (TextSelectionElements.qml's setSelectionPanel, TextSelectionView.qml's
-- centerChanged)
function SelectionPopup:placePanel()
    local sw, sh = self.dimen.w, self.dimen.h
    local ph, pw = self.ph, self.pw
    local first, last = self.boxes[1], self.boxes[#self.boxes]
    local b = handleRect("begin", first.x, first.y + first.h, sw, sh)
    local e = handleRect("end", last.x + last.w, last.y + last.h, sw, sh)
    local line_h = first.h
    -- The pointer below the panel reaches its length less the border past the panel's
    -- bottom: the panel goes that much higher, so its tip ends at the word's top, as on the
    -- firmware (the `highlight-hold` capture), rather than over it
    local base = Icons.size("context_menu_pointer", dp(12), dp(17))
    local reach = base.w - self.border
    local state, centered = "Bottom", false
    local center_y = b.y
    local y_shift = -ph - line_h - reach
    if center_y < ph + line_h + reach then
        -- Under the selection's bar
        state = "Top"
        y_shift = self.bar_h + dp(10.67)
        center_y = e.y
        if center_y > sh - 4 * ph / 3 - line_h then
            state, y_shift, centered = "Bottom", -ph, true
            center_y = (b.y + e.y) / 2
        end
    elseif center_y > sh - ph - line_h then
        center_y = (b.y + e.y) / 2
    end
    center_y = math.floor(center_y)
    center_y = center_y + center_y % 2
    local center_x = (b.x + b.w + e.x) / 2
    if b.y ~= e.y then
        if state == "Top" then
            center_x = e.x / 2
        elseif centered then
            center_x = sw / 2
        else
            center_x = (sw + b.x + b.w) / 2
        end
    end
    local panel_cx = math.max(pw / 2 + dp(8), math.min(sw - pw / 2 - dp(8), center_x))
    local px = math.floor(panel_cx - pw / 2)
    local py = math.max(0, math.min(sh - ph, center_y + y_shift))
    self.panel = Geom:new{ x = px, y = py, w = pw, h = ph }
    self.state = state
    -- The pointer: where the theme's context_menu_pointer would be, turned to point down
    -- (or up), as the QML's rotation about a corner leaves it
    local nose_cx = math.max(dp(36), math.min(pw - dp(36), center_x - px))
    local iw, ih = base.w, base.h
    if state == "Bottom" then
        self.pointer = Geom:new{ x = px + math.floor(nose_cx - ih / 2 - (ih - iw)), y = py + ph - self.border, w = ih, h = iw }
    else
        self.pointer = Geom:new{ x = px + math.floor(nose_cx - 3 * ih / 2), y = py - iw + self.border, w = ih, h = iw }
    end
end

-- Everything it draws: the bars under the selection, the panel and its pointer
function SelectionPopup:region()
    local r = self.panel:combine(self.pointer)
    for _, box in ipairs(self.boxes) do
        r = r:combine(Geom:new{ x = box.x, y = box.y, w = box.w, h = box.h + self.bar_h })
    end
    return r
end

function SelectionPopup:paintTo(bb, x, y)
    -- A bar under each line of the selection
    for _, box in ipairs(self.boxes) do
        Draw.fill(bb, box.x, box.y + box.h, box.w, self.bar_h, Theme.BLACK)
    end
    local p = self.panel
    Draw.dialogFrame(bb, p, self.border)
    for _, b in ipairs(self.buttons) do
        local w = Icons.widget(self.pressed == b and b.pressed or b.icon)
        if w then w:paintTo(bb, p.x + b.dx, p.y + b.dy) end
        -- An icon with no pressed one of its own, inverted where it is
        if self.pressed == b and not b.pressed then
            Draw.invertRegion(bb, p.x + b.dx, p.y + b.dy, b.size, b.size)
        end
        if b.disabled then
            Draw.lighten(bb, p.x + b.dx, p.y + b.dy, b.size, b.size, DISABLED_LIGHTEN)
        end
    end
    self:paintPointer(bb)
end

-- The pointer, over the border, drawn with the frame's own line: a triangle open onto the
-- panel, its base across the frame's line (which it interrupts), its tip away from it. A
-- row at a time, white between two black ends.
function SelectionPopup:paintPointer(bb)
    local r = self.pointer
    local half = math.floor(r.w / 2)
    local cx = r.x + half
    local rows = r.h
    -- The line's thickness measured across a sloping side
    local side = math.max(1, math.floor(self.border * math.sqrt(1 + (half / rows) ^ 2) + 0.5))
    for i = 0, rows - 1 do
        -- From the base (inside the frame's line) to the tip
        local y = self.state == "Bottom" and r.y + i or r.y + rows - 1 - i
        local w = math.floor(half * (rows - i) / rows)
        if w > 0 then
            local edge = math.min(side, w)
            Draw.fill(bb, cx - w, y, 2 * w, 1, Theme.WHITE)
            Draw.fill(bb, cx - w, y, edge, 1, Theme.BLACK)
            Draw.fill(bb, cx + w - edge, y, edge, 1, Theme.BLACK)
        end
    end
end

function SelectionPopup:show()
    UIManager:show(self, "ui", self:region())
end

function SelectionPopup:close()
    if self.closed then return end
    self.closed = true
    UIManager:close(self, "ui", self:region())
end

function SelectionPopup:dismiss()
    -- Not between an icon's press and its action, which is on its way
    if self.pressed then return true end
    self:close()
    if self.on_dismiss then self.on_dismiss() end
    return true
end

-- Back, a long press, a swipe or the screen turning close it; a drag does nothing
function SelectionPopup:onClose() return self:dismiss() end
function SelectionPopup:onHold() return self:dismiss() end
function SelectionPopup:onSwipe() return self:dismiss() end
function SelectionPopup:onSetDimensions() return self:dismiss() end
function SelectionPopup:onPan() return true end
SelectionPopup.onHoldPan = SelectionPopup.onPan
SelectionPopup.onPanRelease = SelectionPopup.onPan
SelectionPopup.onHoldRelease = SelectionPopup.onPan

function SelectionPopup:onTap(_, ges)
    if self.pressed then return true end -- an icon is pressed already: its action is on its way
    local pos = ges.pos
    local p = self.panel
    if not pos:intersectWith(p) then return self:dismiss() end
    -- Buttons answer across their share of the row
    for i, b in ipairs(self.buttons) do
        local prev, nb = self.buttons[i - 1], self.buttons[i + 1]
        local x0 = prev and p.x + math.floor((prev.dx + prev.size + b.dx) / 2) or p.x
        local x1 = nb and p.x + math.floor((b.dx + b.size + nb.dx) / 2) or p.x + p.w
        if pos:intersectWith(Geom:new{ x = x0, y = p.y, w = x1 - x0, h = p.h }) then
            -- Off: the tap is the popup's, and nothing happens
            if b.disabled then return true end
            -- The pressed look, drawn fast, then the action
            local rect = Geom:new{ x = p.x + b.dx, y = p.y + b.dy, w = b.size, h = b.size }
            return self:press(b, rect, function()
                if b.stays then
                    self.pressed = b -- nothing else is taken meanwhile
                else
                    self:close()
                end
                self.on_action(b.action)
            end)
        end
    end
    return true
end

return SelectionPopup
