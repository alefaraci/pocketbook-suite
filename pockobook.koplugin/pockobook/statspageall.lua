--[[--
PocKoBook: the reading statistics' first page (statsscreen.lua): all the books together.
What the numbers are is statsmath.lua's; here they're laid out, top to bottom, as the
user approved it on 2026-12-08 (immagini/statistiche/bozza-due-pagine.png):

- nine boxes, as the Book info screen's: reading time, pages read, books finished (with a
  ring for their share of the books read); today, this week (with a ring for the weekly
  change: the last seven days against the seven before, with its sign, the ring filled the
  other way round when it's less), this month; current streak, best streak, average
  session;
- Goals: today's minutes, the week's days read, the month's and the year's books finished,
  each a row with its name, a bar, the percentage and "done/goal". goal_rects has each
  row's place, for a tap to change the goal;
- Reading history: a square a day for the last 26 weeks, with the best day ever under it
  and the key of its shades.

The squares are as large as the page's width gives; what height is left over goes between
the three parts. (The first design also had the time read by day of the week and by part
of the day: taken out on the user's word after seeing the page on the reader, 2026-12-08,
with the weekly change moved into the week's box.)

With KOReader's statistics off, or nothing read yet, the boxes have dashes and a line
says which.
]]

local Geom = require("ui/geometry")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")

local BookStats = require("pockobook/bookstats")
local Draw = require("pockobook/draw")
local StatsMath = require("pockobook/statsmath")
local Theme = require("pockobook/theme")
local W = require("pockobook/statswidgets")

local dp = Theme.dp

local StatsPageAll = {}
StatsPageAll.__index = StatsPageAll

--- screen: the statistics' screen, which has summary (statsmath.lua's) or error.
function StatsPageAll:new(o)
    return setmetatable(o, self)
end

-- A length of time: "19 min" under the hour, then as the firmware's short ones, "5h 14m"
local function timeText(seconds)
    local minutes = math.floor((seconds or 0) / 60 + 0.5)
    if minutes < 60 then return T(_("%1 min"), minutes) end
    return BookStats.duration(seconds)
end

local days = W.days

local function percent(fraction)
    return string.format("%d%%", math.floor(fraction * 100 + 0.5))
end

-- A month's name with a capital, in KOReader's language ("Dicembre")
local function monthName(time)
    return (_(os.date("%B", time)):gsub("^%l", string.upper))
end

function StatsPageAll:layout(body)
    self.body = body
    self.days = W.shortDays()
    self.months = W.shortMonths()
    -- Beside the history they're in capitals (the user's, 2026-12-08): LUN, MAR... LUG, AGO...
    self.day_labels, self.month_labels = {}, {}
    for i, name in ipairs(self.days) do self.day_labels[i] = name:upper() end
    for i, name in ipairs(self.months) do self.month_labels[i] = name:upper() end
    local side = dp(26)
    local x, w = body.x + side, body.w - 2 * side
    self.x, self.w = x, w
    local label_h = Theme.faceLineHeight(Theme.face("body", true))
    local row_h = Theme.lineHeight("body_small")
    local small_h = Theme.faceLineHeight(W.smallFace())
    self.label_h, self.row_h, self.small_h = label_h, row_h, small_h

    -- What has its own height: the boxes, the goals, the history's title and its foot. The
    -- history's squares take the width, or less if the height is short; what's left over
    -- goes between the parts, no more than dp(22) each
    local cell_h = W.cellSizes()
    local cells_h = 3 * (cell_h - Theme.line) + Theme.line
    local goals_h = label_h + 4 * row_h
    local foot_h = dp(6) + small_h
    local least, most = dp(9), dp(22)
    local room = body.h - dp(4)
    self.heat = W.heatLayout(w, room - cells_h - goals_h - label_h - foot_h - 3 * least, self.day_labels, StatsMath.WEEKS)
    local used = cells_h + goals_h + label_h + self.heat.h + foot_h
    local gap = math.max(least, math.min(most, math.floor((room - used) / 3)))

    local y = body.y + gap
    self.cells_y = y
    y = y + cells_h + gap
    self.goals_y = y
    y = y + goals_h + gap
    self.history_y = y
    self.foot_y = y + label_h + self.heat.h + dp(6)
    self.goal_rects = {}
end

local function label(bb, x, y, w, h, text, aside)
    Draw.text(bb, text, Theme.face("body", true), Geom:new{ x = x, y = y, w = w, h = h }, "left")
    if aside then
        Draw.text(bb, aside, W.smallFace(), Geom:new{ x = x, y = y, w = w, h = h }, "right", W.GREY)
    end
end

function StatsPageAll:paintCells(bb, s)
    local dash = "–"
    local rows = {
        {
            { _("Reading time"), s and timeText(s.totals.all) or dash },
            { _("Pages read"), s and tostring(s.pages) or dash },
            { _("Books finished"), s and T(_("%1 of %2"), s.finished, s.books) or dash,
                ring = s and (s.books > 0 and s.finished / s.books or 0) or nil },
        },
        {
            { _("Today"), s and timeText(s.totals.today) or dash },
            -- The week, with the last seven days against the seven before in a ring: as
            -- much of it as the change, the other way round when it's less
            { _("This week"), s and timeText(s.totals.week) or dash,
                ring = s and math.min(1, math.abs(s.change or 0)) or nil,
                ring_text = s and StatsMath.signedPercent(s.change) or nil,
                ring_backwards = s and (s.change or 0) < 0 or nil },
            { _("This month"), s and timeText(s.totals.month) or dash },
        },
        {
            { _("Current streak"), s and days(s.current) or dash },
            { _("Best streak"), s and days(s.best) or dash },
            { _("Avg. session"), s and s.session_average
                and T(_("%1 min"), math.max(1, math.floor(s.session_average / 60 + 0.5))) or dash },
        },
    }
    local cell_h, cell_gap = W.cellSizes()
    local y = self.cells_y
    for _i, cells in ipairs(rows) do
        W.cells(bb, self.x, y, self.w, cell_h, cell_gap, cells)
        y = y + cell_h - Theme.line
    end
end

function StatsPageAll:paintGoals(bb, s, now)
    local x, w, row_h = self.x, self.w, self.row_h
    label(bb, x, self.goals_y, w, self.label_h, _("Reading goals"))
    local names = { day = _("Today"), week = _("Week"), month = monthName(now), year = os.date("%Y", now) }
    local units = { day = _("%1/%2 min"), week = _("%1/%2 days"), month = _("%1/%2 books"), year = _("%1/%2 books") }
    local face, bold = Theme.face("body_small"), Theme.face("body_small", true)
    local name_w, detail_w = 0, 0
    local rows = {}
    for i, goal in ipairs(s.goals) do
        local row = { id = goal.id, name = names[goal.id], fraction = goal.fraction,
            detail = T(units[goal.id], goal.done, goal.target) }
        name_w = math.max(name_w, Draw.textWidth(row.name, face))
        detail_w = math.max(detail_w, Draw.textWidth(row.detail, face))
        rows[i] = row
    end
    name_w, detail_w = name_w + dp(12), detail_w + dp(12)
    local percent_w = Draw.textWidth("100%", bold) + dp(10)
    local bar_w = w - name_w - percent_w - detail_w
    for i, row in ipairs(rows) do
        local y = self.goals_y + self.label_h + (i - 1) * row_h
        self.goal_rects[row.id] = Geom:new{ x = x, y = y, w = w, h = row_h }
        Draw.text(bb, row.name, face, Geom:new{ x = x, y = y, w = name_w, h = row_h }, "left")
        W.bar(bb, x + name_w, y, bar_w, row_h, row.fraction)
        Draw.text(bb, percent(row.fraction), bold,
            Geom:new{ x = x + name_w + bar_w, y = y, w = percent_w, h = row_h }, "right")
        Draw.text(bb, row.detail, face,
            Geom:new{ x = x + w - detail_w, y = y, w = detail_w, h = row_h }, "right", W.GREY)
    end
end

function StatsPageAll:paintHistory(bb, s)
    local x, w, small_h = self.x, self.w, self.small_h
    label(bb, x, self.history_y, w, self.label_h, _("Reading history"), _("last 6 months"))
    W.heat(bb, x, self.history_y + self.label_h, self.heat, s.heat, self.day_labels, self.month_labels)
    -- Under it: the best day ever, and the shades' key
    local y = self.foot_y
    local best = s.totals.best
    if best then
        local date = os.date("*t", best.day)
        local parts = {
            { _("Best day") .. " ", W.smallFace() },
            { timeText(best.seconds), W.smallFace(true) },
            { ", " .. self.days[(date.wday + 5) % 7 + 1] .. " " .. date.day .. " " .. self.months[date.month], W.smallFace() },
        }
        local tx = x
        for _i, part in ipairs(parts) do
            local tw = Draw.textWidth(part[1], part[2])
            Draw.text(bb, part[1], part[2], Geom:new{ x = tx, y = y, w = tw, h = small_h }, "left")
            tx = tx + tw
        end
    end
    W.heatKey(bb, x + w, y, small_h, _("less"), _("more"))
end

function StatsPageAll:paintTo(bb)
    local screen = self.screen
    local s = screen.summary
    self:paintCells(bb, s)
    if not s then
        local text = screen.error == "off" and _("Reading statistics are off in KOReader")
            or screen.error == "unreadable" and _("The statistics can't be read right now")
            or _("No books read yet")
        Draw.text(bb, text, Theme.face("body"),
            Geom:new{ x = self.x, y = self.goals_y, w = self.w, h = 2 * self.label_h })
        return
    end
    self:paintGoals(bb, s, screen.now)
    self:paintHistory(bb, s)
end

--- A tap on the page: true if something here took it.
function StatsPageAll:onTap(pos)
    -- On a goal's row: the goal is changed (the screen's editGoal)
    for id, rect in pairs(self.goal_rects) do
        if pos:intersectWith(rect) then
            self.screen:editGoal(id)
            return true
        end
    end
    return false
end

return StatsPageAll
