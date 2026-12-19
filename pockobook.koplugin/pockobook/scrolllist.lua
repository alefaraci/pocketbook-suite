--[[--
What the plugin's scrolling lists share, as the firmware's lists look: given to a list's
class by ScrollList.into(class).

A list has self.body (its rect), self.scroll (a DragScroll) and self.screen (the overlay
it's in, for pressWith and redraw). Then:

- onPan, onPanRelease, onSwipe and cancel go to the scroll;
- paintPager(bb, content_h) draws the page buttons and a scroll bar stopping above them, if
  the content is taller than the body; pagerAt(pos) is the one under pos, as a control
  (Overlay.control) scrolling a screenful;
- with buttonText() giving the text of the rounded button along the bottom (or nil),
  paintButton(bb) draws it and buttonAt(pos, action) is it under pos, as a control;
- paintEmpty(bb, header, icon) shows the message for no rows, as the firmware's EmptyText.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")

local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local PageButtons = require("pockobook/pagebuttons")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local ScrollList = {}

function ScrollList:onPan(ges) self.scroll:onPan(ges) end
function ScrollList:onPanRelease() self.scroll:onPanRelease() end
function ScrollList:onSwipe(ges) return self.scroll:onSwipe(ges) end
function ScrollList:cancel() if self.scroll then self.scroll:cancel() end end

--- The page buttons and the scroll bar, if the content (content_h high) overflows.
function ScrollList:paintPager(bb, content_h)
    local b = self.body
    self.page_buttons = nil
    if content_h <= b.h then return end
    self.page_buttons = PageButtons:new(b)
    self.page_buttons:paintTo(bb, self.pressed_page)
    self.scroll:paintBar(bb, Geom:new{ x = b.x, y = b.y, w = b.w, h = b.h - self.page_buttons.h - dp(2.16) })
end

--- The page button under pos, if any: a control scrolling a screenful up or down.
function ScrollList:pagerAt(pos)
    if not self.page_buttons then return nil end
    local which = self.page_buttons:hit(pos)
    if not which then return nil end
    local rect = which == "up" and self.page_buttons.up or self.page_buttons.down
    return Overlay.control(self, "pressed_page", which, rect, function()
        local step = self.body.h - self.page_buttons.h
        self.scroll:scrollTo(self.scroll.offset + (which == "up" and -1 or 1) * step, "partial")
    end)
end

function ScrollList:buttonText() return nil end

-- The button between the page buttons (RoundedCornerTextButton): as high as them, a
-- dp(27) gap each side, its top corners rounded, running off the bottom; its text in
-- capitals. White on black while pressed.
function ScrollList:buttonRect()
    local text = self:buttonText()
    if not text then return nil end
    local b = self.body
    local h = PageButtons.height()
    local w = b.w - 2 * dp(82) - 2 * dp(27)
    return Geom:new{ x = b.x + math.floor((b.w - w) / 2), y = b.y + b.h - h, w = w, h = h }, text
end

function ScrollList:paintButton(bb)
    local rect, text = self:buttonRect()
    if not rect then return end
    local pressed = self.pressed_button
    Draw.topRoundedBox(bb, rect, dp(5.4), Theme.BLACK, pressed and Theme.BLACK or Theme.WHITE)
    Draw.text(bb, text:upper(), Theme.face("body"), rect, nil, pressed and Theme.WHITE or Theme.BLACK)
end

--- The button along the bottom, if pos is on it: a control running action.
function ScrollList:buttonAt(pos, action)
    local rect = self:buttonRect()
    if not (rect and pos:intersectWith(rect)) then return nil end
    return Overlay.control(self, "pressed_button", true, rect, action)
end

--- The message for an empty list, as the firmware's EmptyText (the notes library's
--- EmptyText.qml; the `bookmarks-tab-empty` capture): the header in capitals, not bold,
--- centred across pixelsFromDesign(140) in from either side and down on the screen's
--- middle; icon (a theme icon's name), if given, dp(6.5) above it. Its second line (the
--- "Please, …" hint) shows only with the screen reader on, so never here.
function ScrollList:paintEmpty(bb, header, icon)
    local b = self.body
    local side = fd(140)
    local tb = TextBoxWidget:new{ text = (header or ""):upper(), face = Theme.face("body"),
                                  width = b.w - 2 * side, alignment = "center" }
    local y = math.floor((Device.screen:getHeight() - tb:getSize().h) / 2)
    tb:paintTo(bb, b.x + side, y)
    tb:free()
    if icon then
        local size = Icons.size(icon)
        Draw.icon(bb, icon, Geom:new{ x = b.x + math.floor((b.w - size.w) / 2), y = y - dp(6.5) - size.h,
                                      w = size.w, h = size.h })
    end
end

--- Gives class these, where it hasn't its own.
function ScrollList.into(class)
    for name, fn in pairs(ScrollList) do
        if name ~= "into" and class[name] == nil then class[name] = fn end
    end
    return class
end

return ScrollList
