--[[--
The base of the plugin's own screens and dialogs, drawn over the reader: an InputContainer
that doesn't cover the whole screen (KOReader still draws what's beneath) unless a
subclass says so.
]]

local Device = require("device")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local Overlay = InputContainer:extend{
    covers_fullscreen = false,
    press_delay = 0.1, -- seconds the pressed look shows before the action
    -- What Overlay.closeAll knows the plugin's own windows by
    pockobook_overlay = true,
}

--- Closes every overlay of the plugin's that is up, the topmost first. For when the book
--- closes (main.lua): KOReader closes its own reader then, not what the plugin has shown
--- over it, which would stay on the screen over the next book as it loads (the reader
--- menu) or come back in sight each time a book closes (a full-screen list, left under the
--- next book's window).
function Overlay.closeAll()
    local up = {}
    for widget in UIManager:topdown_widgets_iter() do
        if widget.pockobook_overlay then up[#up + 1] = widget end
    end
    for _i, overlay in ipairs(up) do
        -- Its own way of closing (a drag ended, a keyboard put away), then for sure
        pcall(function()
            if overlay.onClose then overlay:onClose() elseif overlay.close then overlay:close() end
        end)
        if UIManager:isWidgetShown(overlay) then UIManager:close(overlay) end
    end
end

--- Shows an overlay that covers the screen over the page (a popup menu, a dialog).
function Overlay:showOver()
    UIManager:show(self)
    UIManager:setDirty(self, "ui", self.dimen)
end

-- "hold_pan" -> "HoldPan"
local function eventName(gesture)
    return (gesture:gsub("^%l", string.upper):gsub("_(%l)", string.upper))
end

--- Takes the named gestures ("tap", "hold_pan"...) anywhere over self.dimen, each as its
--- event (onTap, onHoldPan...). An overlay with a controlAt also takes "touch", to show
--- a press as the finger comes down.
function Overlay:listen(gestures)
    local events = {}
    for _i, gesture in ipairs(gestures) do
        events[eventName(gesture)] = { GestureRange:new{ ges = gesture, range = self.dimen } }
    end
    if self.controlAt then
        events.Touch = { GestureRange:new{ ges = "touch", range = self.dimen } }
    end
    self.ges_events = events
end

--- On devices with keys, sends each event for its group of keys: keys{ Close = "Back",
--- NextPage = "PgFwd" } (the groups are Device.input.group's).
function Overlay:keys(events)
    if not Device:hasKeys() then return end
    local key_events = {}
    for event, group in pairs(events) do
        key_events[event] = { { Device.input.group[group] } }
    end
    self.key_events = key_events
end

--- What the overlay draws on, redrawn by default: the whole widget, unless a subclass
--- covers less.
function Overlay:redrawArea()
    return self.dimen
end

--- Redraws rect (by default the overlay's area) with refresh mode (by default "ui").
function Overlay:redraw(rect, mode)
    UIManager:setDirty(self, function() return mode or "ui", rect or self:redrawArea() end)
end

-- Controls, pressed on touch ------------------------------------------------------------
-- KOReader only knows a tap once the finger is lifted; the firmware's buttons show the
-- press as the finger comes down. An overlay that defines controlAt(pos), giving the
-- control under pos (Overlay.control) or nil, has that control drawn pressed on touch,
-- and tapControl(pos) presses it through pressWith, without drawing the press again. Any
-- other gesture (a drag, a swipe, a hold) lets it go. The overlay's parts (a tab's list,
-- say) give their controls the same way, for the overlay's controlAt to ask. A list's
-- rows are tap only (Overlay.tapOnly): a drag to scroll so often starts on one that its
-- press on touch only flickers.

--- A pressable control: rect, the action, and its pressed look as owner[field] = value
--- while pressed.
function Overlay.control(owner, field, value, rect, action)
    return { set = function(on) owner[field] = on and value or nil end, rect = rect, action = action }
end

--- A control pressed on the tap only, not on touch.
function Overlay.tapOnly(c)
    c.tap_only = true
    return c
end

-- How long a press shown on touch waits for its gesture before letting go by itself
local TOUCH_LET_GO = 3

function Overlay:onTouch(_, ges)
    self:letGoTouch()
    local c = self:controlAt(ges.pos)
    if not c or c.tap_only then return false end
    local set, rect = c.set, c.rect
    local touched = { set = set, rect = rect, at = time.now() }
    touched.let_go = function() if self.touched == touched then self:letGoTouch() end end
    self.touched = touched
    set(true)
    UIManager:setDirty(self, function() return "fast", rect end)
    UIManager:scheduleIn(TOUCH_LET_GO, touched.let_go)
    return true
end

--- Lets go of the press shown on touch, if any, redrawn unless the overlay has closed.
function Overlay:letGoTouch()
    local touched = self.touched
    if not touched then return end
    self.touched = nil
    UIManager:unschedule(touched.let_go)
    touched.set(false)
    if UIManager:isWidgetShown(self) then
        UIManager:setDirty(self, function() return "fast", touched.rect end)
    end
end

-- Whatever comes after the touch ends its press: the tap through pressWith (or, tapping
-- no control, here), anything else at once
function Overlay:onGesture(ev)
    if self.touched and ev.ges ~= "touch" and ev.ges ~= "tap" then self:letGoTouch() end
    -- Looked up each time: KOReader swaps it for a filtered one to ignore touch input
    local handled = InputContainer.onGesture(self, ev)
    if ev.ges == "tap" then self:letGoTouch() end
    return handled
end

--- A control's pressed look, then its action: set(true) and rect drawn at once ("fast"),
--- then after press_delay, set(false) and the action, which may take a while. A control
--- already shown pressed since the touch isn't drawn again, and waits only what's left
--- of press_delay.
function Overlay:pressWith(set, rect, action)
    local delay = self.press_delay
    local touched = self.touched
    if touched and touched.rect == rect then
        self.touched = nil
        UIManager:unschedule(touched.let_go)
        delay = math.max(0, delay - time.to_s(time.since(touched.at)))
    else
        self:letGoTouch()
        set(true)
        UIManager:setDirty(self, function() return "fast", rect end)
        UIManager:forceRePaint()
    end
    UIManager:scheduleIn(delay, function()
        set(false)
        -- Closed meanwhile (Back, or another press that closed it): nothing left to act on
        if not UIManager:isWidgetShown(self) then return end
        action()
    end)
    return true
end

--- pressWith for a control (Overlay.control).
function Overlay:pressControl(c)
    return self:pressWith(c.set, c.rect, c.action)
end

--- Presses the control under pos (controlAt), if any. True if there was one.
function Overlay:tapControl(pos)
    local c = self.controlAt and self:controlAt(pos)
    if not c then return false end
    return self:pressControl(c)
end

--- pressWith, the pressed control's id in self.pressed meanwhile.
function Overlay:press(id, rect, action)
    return self:pressControl(Overlay.control(self, "pressed", id, rect, action))
end

-- Night mode draws the screen beneath again in the other colours: a fade kept of it
-- (pockobook/fade.lua) is out of date
function Overlay:onToggleNightMode()
    if self.fader then self.fader:free() end
end
Overlay.onSetNightMode = Overlay.onToggleNightMode

return Overlay
