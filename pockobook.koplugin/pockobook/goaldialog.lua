--[[--
PocKoBook: the little window that changes a reading goal (statsgoals.lua), opened by a tap
on the goal's row of the statistics' first page (statspageall.lua, through the screen's
editGoal).

A frame in the middle of the screen, as the plugin's other dialogs': the goal's name; the
number with what it counts ("30 minutes"), a minus at its left and a plus at its right,
each a step (the page keys do the same); Cancel and OK. A tap outside it cancels.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("pockobook/l10n")
local N_ = _.ngettext

local Draw = require("pockobook/draw")
local Goals = require("pockobook/statsgoals")
local Overlay = require("pockobook/overlay")
local Theme = require("pockobook/theme")

local Screen = Device.screen
local dp = Theme.dp

local GoalDialog = Overlay:extend{
    name = "pockobook_goal",
    -- "day", "week", "month" or "year"; the goal as it is; on_done(value) on OK
    id = nil,
    value = nil,
    on_done = nil,
}

local function title(id)
    return ({ day = _("Daily goal"), week = _("Weekly goal"), month = _("Monthly goal"), year = _("Yearly goal") })[id]
end

-- The number with what it counts: "30 minutes", "1 day", "12 books"
local function counted(id, n)
    if id == "day" then return T(N_("%1 minute", "%1 minutes", n), n) end
    if id == "week" then return T(N_("%1 day", "%1 days", n), n) end
    return T(N_("%1 book", "%1 books", n), n)
end

function GoalDialog:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self:listen{ "tap" }
    self:keys{ Close = "Back", More = "PgFwd", Less = "PgBack" }
    self.value = Goals.clamp(self.id, self.value)
    self.border = math.max(2, math.floor(dp(1.6) + 0.5))
    local w = math.min(sw - 2 * dp(30), dp(340))
    self.title_h = Theme.faceLineHeight(Theme.face("body", true)) + dp(22)
    self.value_h = dp(96)
    self.buttons_h = dp(60)
    local h = self.title_h + self.value_h + self.buttons_h
    local d = Geom:new{ x = math.floor((sw - w) / 2), y = math.floor((sh - h) / 2), w = w, h = h }
    self.dialog = d
    local side = dp(90)
    local vy = d.y + self.title_h
    self.less = Geom:new{ x = d.x, y = vy, w = side, h = self.value_h }
    self.more = Geom:new{ x = d.x + w - side, y = vy, w = side, h = self.value_h }
    self.number = Geom:new{ x = d.x + side, y = vy, w = w - 2 * side, h = self.value_h }
    local by = vy + self.value_h
    local half = math.floor(w / 2)
    self.cancel = Geom:new{ x = d.x, y = by, w = half, h = self.buttons_h }
    self.ok = Geom:new{ x = d.x + half, y = by, w = w - half, h = self.buttons_h }
end

-- Only the frame is this dialog's to draw: the page stays beneath it
function GoalDialog:redrawArea()
    return self.dialog
end

function GoalDialog:paintTo(bb)
    local d, border = self.dialog, self.border
    Draw.dialogFrame(bb, d, border)
    Draw.text(bb, title(self.id), Theme.face("body", true), Geom:new{ x = d.x, y = d.y, w = d.w, h = self.title_h })
    Draw.fill(bb, d.x + border, d.y + self.title_h - Theme.line, d.w - 2 * border, Theme.line, Theme.BLACK)
    -- The steps, greyed at the ends of what the goal may be
    local least, most = Goals.LIMITS[self.id][1], Goals.LIMITS[self.id][2]
    local sign = Theme.face("heading", true)
    Draw.text(bb, "−", sign, self.less, nil, self.value <= least and Theme.GREY or Theme.BLACK)
    Draw.text(bb, "+", sign, self.more, nil, self.value >= most and Theme.GREY or Theme.BLACK)
    Draw.text(bb, counted(self.id, self.value), Theme.face("heading"), self.number)
    Draw.fill(bb, d.x + border, self.cancel.y, d.w - 2 * border, Theme.line, Theme.BLACK)
    Draw.fill(bb, self.ok.x, self.ok.y, Theme.line, self.buttons_h - border, Theme.BLACK)
    Draw.text(bb, _("Cancel"):upper(), Theme.face("body"), self.cancel)
    Draw.text(bb, _("OK"):upper(), Theme.face("body", true), self.ok)
end

function GoalDialog:show()
    UIManager:show(self, "ui", self.dialog)
end

function GoalDialog:step(by)
    local value = Goals.step(self.id, self.value, by)
    if value ~= self.value then
        self.value = value
        self:redraw()
    end
    return true
end
function GoalDialog:onMore() return self:step(1) end
function GoalDialog:onLess() return self:step(-1) end

function GoalDialog:onClose()
    UIManager:close(self, "ui", self.dialog)
    return true
end

function GoalDialog:onTap(_arg, ges)
    local pos = ges.pos
    if pos:intersectWith(self.less) then return self:step(-1) end
    if pos:intersectWith(self.more) then return self:step(1) end
    if pos:intersectWith(self.ok) then
        self:onClose()
        if self.on_done then self.on_done(self.value) end
        return true
    end
    -- Cancel, or anywhere outside the frame
    if pos:intersectWith(self.cancel) or not pos:intersectWith(self.dialog) then return self:onClose() end
    return true
end

return GoalDialog
