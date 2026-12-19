--[[--
The firmware's popup for choosing a setting's value: a list with radio buttons beside the
setting's row, pointing at it, with everything but the row faded.

Given an area instead of a row, it's the firmware's popup menu instead (Book info's
CHOOSE ACTION): centred in the area, which alone is faded, with no pointer, at least
dp(280) wide; or centred on `center` (kept in the area). Choices with an icon show it where
the radio button would be; with `plain`, choices are text alone, from the left margin
(TreePopup's internalLeftMargin).

A choice with a `sublist` opens it in its place, under the choice's text as a title, as the
firmware's TreePopup does (placingMethod Substitute, DictionaryMorePopup.qml): the title
in BodySBold, pixelsFromDesign(95) high with its text 20 from the bottom. A choice's own
`callback` is called instead of on_choose. A choice with a sublist shows the firmware's arrow
(desktop_arrow_right) at its row's end, dp(12) after the text (ListPopup.qml's arrowImage,
with DictionaryMorePopup's internalSpacing), pixelsFromDesign(28) in from the edge.

Measured from the firmware's Settings (Complete Page Refresh): a border of the firmware's
dialogs (defaultDialogBorderThickness, dp(4.32), with defaultDialogBorderRadius), dp(6.9)
inside it above and below, rows dp(51) high split by thin lines, the radio's centre
dp(44.6) and the text dp(71.3) from the left edge, and what's beneath faded from black to grey 176.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local Draw = require("pockobook/draw")
local Fade = require("pockobook/fade")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local Choice = Overlay:extend{
    name = "pockobook_choice",
    -- The choices: { text = ..., checked = bool } or { text = ..., icon = name }; with
    -- `callback`, called when it's chosen (else on_choose)
    choices = nil,
    -- The row it's for, kept unfaded, which it points at
    row = nil,
    -- Or, for a menu: the area it's centred in, the only part faded
    area = nil,
    -- And, optionally, a rect to centre it on instead
    center = nil,
    -- Text alone, no radio buttons or icons
    plain = false,
    -- With plain: as wide as its text needs, the firmware's text-only row menu (the
    -- `bookmarks-tab-hold` capture: the text dp(29) in, dp(57) after the longest; from the
    -- screen's middle)
    fit = false,
    -- A title above the choices (a sublist's)
    title = nil,
    -- Called with a choice's index
    on_choose = nil,
    -- Called when it's closed without a choice
    on_cancel = nil,
}

local BORDER = 4.32           -- defaultDialogBorderThickness, in dp
local ITEM_H = 51             -- ttsPopupMenuItemHeight, in dp
local FADE = 176 / 255        -- black beneath shows as grey 176

--- How many choices fit on the screen, for deciding between this and a page.
function Choice.fits(count)
    local border = dp(BORDER)
    local avail = Screen:getHeight() - 2 * dp(2.3) - 2 * border - 2 * dp(6.9)
    return count <= math.floor(avail / dp(ITEM_H))
end

function Choice:init()
    -- A sublist may be handed its popup's fade (FilterPopup)
    self.fader = self.fader or Fade.new(FADE)
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    -- Not pointing at a row: centred over the whole screen, all of it faded
    if not self.row and not self.area then self.area = self.dimen:copy() end
    self:listen{ "tap" }
    self:keys{ Cancel = "Back" }

    local border = dp(BORDER)
    local pad = dp(6.9)
    self.border, self.pad, self.item_h = border, pad, dp(ITEM_H)
    self.radio_x, self.text_x = dp(44.6), dp(71.3) -- the radio's centre, the text, from the left
    if self.plain then self.text_x = self.fit and dp(29) or border + fd(28) end
    local face = Theme.face("body")
    local text_w = 0
    self.arrow_w = Icons.size("desktop_arrow_right", dp(25)).w
    for _i, c in ipairs(self.choices) do
        text_w = math.max(text_w, Draw.textWidth(c.text, face) + (c.sublist and dp(12) + self.arrow_w + fd(28) - dp(27) or 0))
    end
    local right_pad = dp(27)
    local min_w = self.area and dp(280) or dp(235)
    if self.fit then right_pad, min_w = dp(57) - border, 0 end
    local pw = math.min(w - dp(30), math.max(min_w, self.text_x + text_w + right_pad + border))
    -- The text_w check below may widen it for a title
    self.title_h = self.title and fd(95) or 0
    if self.title then
        text_w = math.max(text_w, Draw.textWidth(self.title, Theme.face("body_small", true)) - self.text_x + border + dp(10))
        pw = math.min(w - dp(30), math.max(min_w, self.text_x + text_w + right_pad + border))
    end
    local ph = 2 * border + 2 * pad + self.title_h + #self.choices * self.item_h
    if self.area then
        local a = self.area
        local c = self.center or a
        local px = c.x + math.floor((c.w - pw) / 2)
        local py = c.y + math.floor((c.h - ph) / 2)
        px = math.max(a.x + dp(8), math.min(a.x + a.w - dp(8) - pw, px))
        py = math.max(a.y + dp(8), math.min(a.y + a.h - dp(8) - ph, py))
        self.popup = Geom:new{ x = px, y = py, w = pw, h = ph }
        return
    end
    local margin = dp(2.3)
    -- Beside the row at the screen's right, centred on it, kept on screen; a fitted one
    -- from the screen's middle (the `bookmarks-tab-hold` capture)
    local px = w - dp(5) - pw
    if self.fit then px = math.min(px, math.floor(w / 2)) end
    local center = self.row.y + math.floor(self.row.h / 2)
    local py = math.max(margin, math.min(h - margin - ph, center - math.floor(ph / 2)))
    self.popup = Geom:new{ x = px, y = py, w = pw, h = ph }
    self.pointer_y = math.max(py + dp(16), math.min(py + ph - dp(16), center))
end

function Choice:itemRect(i)
    local p = self.popup
    return Geom:new{
        x = p.x + self.border, y = p.y + self.border + self.pad + self.title_h + (i - 1) * self.item_h,
        w = p.w - 2 * self.border, h = self.item_h,
    }
end

-- The given area faded, or everything but the row it's for; once, and kept (fade.lua)
function Choice:paintFade(bb)
    if self.area then
        self.fader:paint(bb, self.area, nil, self.dimen)
    else
        local r = self.row
        self.fader:paint(bb, self.dimen, Geom:new{ x = 0, y = r.y, w = self.dimen.w, h = r.h })
    end
end

function Choice:paintTo(bb, x, y)
    self:paintFade(bb)
    local p = self.popup
    local border = self.border
    Draw.dialogFrame(bb, p, border)
    -- The pointer: a notch out of the left edge at the row
    if self.pointer_y then
        local tip = dp(7.4)
        local half = dp(7.4)
        for i = 0, tip do
            local span = math.floor(half * (tip - i) / tip)
            Draw.fill(bb, p.x - i, self.pointer_y - span, 1, 2 * span + 1, Theme.BLACK)
        end
    end
    local face = Theme.face("body")
    local radio = Theme.icon_size
    if self.title then
        local tf = Theme.face("body_small", true)
        local tx = p.x + border + dp(10)
        local th = math.floor(tf.size * 1.4)
        Draw.text(bb, self.title, tf, Geom:new{ x = tx, y = p.y + border + self.pad + self.title_h - fd(20) - th,
            w = p.x + p.w - border - dp(10) - tx, h = th }, "left")
    end
    for i, c in ipairs(self.choices) do
        local r = self:itemRect(i)
        if not self.plain then
            Draw.icon(bb, c.icon or (c.checked and "radiobtn_checked" or "radiobtn"),
                Geom:new{ x = p.x + self.radio_x - math.floor(radio / 2), y = r.y, w = radio, h = r.h })
        end
        local text_r = p.x + p.w - border - dp(10)
        if c.sublist then
            local ax = p.x + p.w - border - fd(28) - self.arrow_w
            Draw.icon(bb, "desktop_arrow_right", Geom:new{ x = ax, y = r.y, w = self.arrow_w, h = r.h })
            text_r = ax - dp(12)
        end
        Draw.text(bb, c.text, face, Geom:new{ x = p.x + self.text_x, y = r.y, w = text_r - (p.x + self.text_x), h = r.h }, "left")
        if i < #self.choices then
            Draw.fill(bb, r.x + dp(15), r.y + r.h - 1, r.w - 2 * dp(15), 1, Theme.BLACK)
        end
        -- Only while pressed, redrawn a moment later (draw.lua, "Two device pitfalls", 2)
        if self.pressed == i then bb:invertRect(r.x, r.y, r.w, r.h - 1) end
    end
end

function Choice:show()
    self:showOver()
end

function Choice:onClose()
    self.closed = true
    UIManager:close(self)
    UIManager:setDirty(nil, "ui", self.dimen)
    if self.fader then self.fader:free() end
    return true
end

function Choice:onTap(_, ges)
    if self.pressed then return true end -- a choice is pressed already: it's on its way
    local pos = ges.pos
    for i = 1, #self.choices do
        local r = self:itemRect(i)
        if pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h then
            self.pressed = i
            UIManager:setDirty(self, function() return "fast", r end)
            UIManager:forceRePaint()
            UIManager:scheduleIn(0.1, function() self:choose(i) end)
            return true
        end
    end
    -- Anywhere else closes it unchanged
    return self:onCancel()
end

--- The i-th choice taken, as a tap on it takes it once it has shown pressed: its sublist
--- opened, or the popup closed and its callback (or on_choose) called
function Choice:choose(i)
    if self.closed then return end
    local c = self.choices[i]
    if c.sublist then
        -- Shown before this closes, so a popup covering the screen keeps what's beneath
        -- from being drawn again in between
        self:openSublist(c)
        self:onClose()
        return
    end
    self:onClose()
    if c.callback then
        c.callback()
    elseif self.on_choose then
        self.on_choose(i)
    end
end

-- A choice's sublist, in the popup's place
function Choice:openSublist(c)
    Choice:new{
        choices = c.sublist,
        title = c.text,
        plain = c.plain_sublist,
        row = self.row,
        area = self.area,
        center = self.popup,
        on_choose = self.on_choose,
        on_cancel = self.on_cancel,
    }:show()
end

function Choice:onCancel()
    self:onClose()
    if self.on_cancel then self.on_cancel() end
    return true
end

-- The screen turned: laid out for the screen as it was, it goes
Choice.onSetDimensions = Choice.onCancel

return Choice
