--[[--
PocKoBook: the app Stats' question of Delete statistics (statsscreen.lua, from a long press on
a cover): whether the book leaves the list alone, with its statistics kept in the totals, or
its statistics are deleted too.

A frame in the middle of the screen, as a goal's (goaldialog.lua): the title and the book's;
the two choices, each a radio button, its name and under it what it does; Cancel and Delete.
It opens on the one that deletes nothing. A tap outside cancels.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("pockobook/l10n")

local Draw = require("pockobook/draw")
local Overlay = require("pockobook/overlay")
local Theme = require("pockobook/theme")

local Screen = Device.screen
local dp = Theme.dp

local StatsDelete = Overlay:extend{
    name = "pockobook_stats_delete",
    -- The book's title; on_done(everything) on Delete: true with the statistics
    title = nil,
    on_done = nil,
    -- The choice: 1, from the list alone; 2, the statistics too
    chosen = 1,
}

function StatsDelete:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self:listen{ "tap" }
    self:keys{ Close = "Back" }
    self.border = math.max(2, math.floor(dp(1.6) + 0.5))
    local w = math.min(sw - 2 * dp(20), dp(480))
    local side, gap = dp(18), dp(12)
    local radio = Theme.icon_size
    self.head_h = Theme.faceLineHeight(Theme.face("body", true)) + dp(22)
    self.buttons_h = dp(60)

    -- Each text as wide as the frame leaves it, and as high as it needs; places from the
    -- frame's corner until it's known where that is
    local function box(text, face, width, align)
        return TextBoxWidget:new{ text = text, face = face, width = width, alignment = align or "left" }
    end
    self.name = box(self.title or "", Theme.face("body"), w - 2 * side, "center")
    local y = self.head_h + gap
    self.name_y = y
    y = y + self.name:getSize().h + gap
    self.choices = {}
    local texts = {
        { _("From the list only"), _("Its statistics stay in the totals. The book comes back if you read it again.") },
        { _("From the list and the totals"), _("All of its statistics are deleted for good.") },
    }
    local text_x = side + radio + dp(8)
    for i, text in ipairs(texts) do
        local what = box(text[1], Theme.face("body"), w - text_x - side)
        local why = box(text[2], Theme.face("body_small"), w - text_x - side)
        local h = gap + what:getSize().h + dp(2) + why:getSize().h + gap
        self.choices[i] = { what = what, why = why, rect = Geom:new{ x = 0, y = y, w = w, h = h } }
        y = y + h
    end
    y = y + gap
    local h = y + self.buttons_h
    local d = Geom:new{ x = math.floor((sw - w) / 2), y = math.floor((sh - h) / 2), w = w, h = h }
    self.dialog = d
    self.side, self.gap, self.radio, self.text_x = side, gap, radio, text_x
    self.name_y = self.name_y + d.y
    for _i, choice in ipairs(self.choices) do
        choice.rect.x, choice.rect.y = d.x, d.y + choice.rect.y
    end
    local half = math.floor(w / 2)
    self.cancel = Geom:new{ x = d.x, y = d.y + y, w = half, h = self.buttons_h }
    self.ok = Geom:new{ x = d.x + half, y = d.y + y, w = w - half, h = self.buttons_h }
end

-- Only the frame is this dialog's to draw: the page stays beneath it
function StatsDelete:redrawArea()
    return self.dialog
end

function StatsDelete:paintTo(bb)
    local d, border = self.dialog, self.border
    Draw.dialogFrame(bb, d, border)
    Draw.text(bb, _("Delete statistics"), Theme.face("body", true), Geom:new{ x = d.x, y = d.y, w = d.w, h = self.head_h })
    Draw.fill(bb, d.x + border, d.y + self.head_h - Theme.line, d.w - 2 * border, Theme.line, Theme.BLACK)
    self.name:paintTo(bb, d.x + self.side, self.name_y)
    for i, choice in ipairs(self.choices) do
        local r = choice.rect
        local y = r.y + self.gap
        local line_h = choice.what:getSize().h
        Draw.icon(bb, i == self.chosen and "radiobtn_checked" or "radiobtn",
            Geom:new{ x = d.x + self.side, y = y, w = self.radio, h = line_h })
        choice.what:paintTo(bb, d.x + self.text_x, y)
        choice.why:paintTo(bb, d.x + self.text_x, y + line_h + dp(2))
    end
    Draw.fill(bb, d.x + border, self.cancel.y, d.w - 2 * border, Theme.line, Theme.BLACK)
    Draw.fill(bb, self.ok.x, self.ok.y, Theme.line, self.buttons_h - border, Theme.BLACK)
    Draw.text(bb, _("Cancel"):upper(), Theme.face("body"), self.cancel)
    Draw.text(bb, _("Delete"):upper(), Theme.face("body", true), self.ok)
end

function StatsDelete:show()
    UIManager:show(self, "ui", self.dialog)
end

function StatsDelete:onClose()
    if self.closed then return true end
    self.closed = true
    UIManager:close(self, "ui", self.dialog)
    self.name:free()
    for _i, choice in ipairs(self.choices) do
        choice.what:free()
        choice.why:free()
    end
    return true
end

function StatsDelete:onTap(_arg, ges)
    local pos = ges.pos
    for i, choice in ipairs(self.choices) do
        if pos:intersectWith(choice.rect) then
            if i ~= self.chosen then
                self.chosen = i
                self:redraw()
            end
            return true
        end
    end
    if pos:intersectWith(self.ok) then
        self:onClose()
        if self.on_done then self.on_done(self.chosen == 2) end
        return true
    end
    -- Cancel, or anywhere outside the frame
    if pos:intersectWith(self.cancel) or not pos:intersectWith(self.dialog) then return self:onClose() end
    return true
end

return StatsDelete
