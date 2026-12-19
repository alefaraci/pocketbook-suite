--[[--
PocKoBook: what the reading statistics are drawn with, on the Book info screen
(bookinfo.lua) and on the statistics' pages (statspageall.lua, statspagebooks.lua).

- cells: the firmware's row of boxes (its InfoCells.qml, as bookinfo.lua had it): between
  dotted lines, dotted dividers, a grey label in capitals over its value. A cell may have
  a ring at its right: a share of the whole with its percentage in the middle, or a change
  with its sign, drawn the other way round when it's less.
- bar: the light box's bar (lightdrag.lua), as the Book info screen's progress: a thin
  track, and a thick line as far as it has come.
- heat: the reading history, a square a day in columns of weeks, darker for more read.
- dayBars: bars standing on a line.
- bookCells: a book's nine numbers in words, three rows of boxes, the same on the Book info
  screen and on the statistics' second page.

Everything is filled a run of pixels at a time, never pixel by pixel: see draw.lua on why.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")
local N_ = _.ngettext

local BookStats = require("pockobook/bookstats")
local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local W = {}

-- Labels (the firmware's #808080)
W.GREY = Blitbuffer.gray(0x80 / 0xFF)
-- A ring's or a bar's part still to come
local TRACK = Blitbuffer.gray(0.3)
-- The history's shades, 1 to 4
local SHADES = { Blitbuffer.gray(0.2), Blitbuffer.gray(0.4), Blitbuffer.gray(0.67), Theme.BLACK }
-- The edge of a day's square in the history: a little thicker than a hairline, in the grey
-- of the third shade, the key's fourth square from "less" (the user's, 2026-12-09; it was a
-- single grey pixel, then black)
local EDGE = SHADES[3]
local EDGE_W = math.max(2, math.floor(dp(0.9) + 0.5))

--- The small text of charts: names of days, months and bars.
function W.smallFace(bold)
    return Theme.facePoints(Theme.font_size.text_in_icons, bold)
end

--- A box's height, and the space between its label's line and its value's: the firmware's
--- dp(82) and dp(8), the two lines dp(9) nearer and the box that much lower (on the reader
--- the label's foot and the value's head were about 40 pixels apart, dp(18), most of it
--- the lines' own height: half of it).
function W.cellSizes()
    return dp(82) - dp(9), dp(8) - dp(9)
end

--- A ring round (cx, cy), r to its outer edge: black for fraction of the turn, clockwise
--- from the top (the other way with backwards), the rest grey; text in its middle, in the
--- largest of the small sizes that fits inside.
function W.ring(bb, cx, cy, r, thickness, fraction, text, backwards)
    fraction = math.max(0, math.min(1, fraction or 0))
    local inner = r - thickness
    local turn = 2 * math.pi * fraction
    local colors = { TRACK, Theme.BLACK }
    for dy = -r, r do
        local run_x, run_kind
        for dx = -r, r + 1 do
            local kind
            local d2 = dx * dx + dy * dy
            if dx <= r and d2 <= r * r and d2 >= inner * inner then
                kind = 1
                if fraction > 0 then
                    local angle = math.atan2(backwards and -dx or dx, -dy)
                    if angle < 0 then angle = angle + 2 * math.pi end
                    if fraction >= 1 or angle <= turn then kind = 2 end
                end
            end
            if kind ~= run_kind then
                if run_kind then Draw.fill(bb, cx + run_x, cy + dy, dx - run_x, 1, colors[run_kind]) end
                run_x, run_kind = dx, kind
            end
        end
    end
    if text then
        local room = 2 * inner - dp(2)
        local face
        for _i, points in ipairs{ Theme.font_size.text_in_icons, 5.2, 4.5 } do
            face = Theme.facePoints(points, true)
            if Draw.textWidth(text, face) <= room then break end
        end
        Draw.text(bb, text, face, Geom:new{ x = cx - r, y = cy - r, w = 2 * r, h = 2 * r })
    end
end

--- A row of boxes at (x, y), w wide and h high, gap between a box's two lines (cellSizes).
--- cells: a list of { label, value, ring = a share from 0 to 1, or nil; ring_text (by
--- default the share as a percentage); ring_backwards }.
function W.cells(bb, x, y, w, h, gap, cells)
    Draw.dottedLine(bb, x, y, w, Theme.BLACK)
    Draw.dottedLine(bb, x, y + h - Theme.line, w, Theme.BLACK)
    local cw = math.floor(w / #cells)
    local face = Theme.face("body")
    local lh = Theme.lineHeight("body")
    for i, cell in ipairs(cells) do
        local cx = x + (i - 1) * cw
        if i > 1 then
            Draw.dottedLineDown(bb, cx, y + dp(13), h - 2 * dp(13), Theme.BLACK)
        end
        local ty = y + math.floor((h - 2 * lh - gap) / 2)
        local tw = cw - 2 * dp(11)
        if cell.ring then
            -- As high as the two lines, but no wider than leaves the label its room, at the
            -- box's right
            local r = math.min(dp(21), math.floor(math.min(2 * lh + gap, h - 2 * dp(6)) / 2))
            local thickness = math.max(3, math.floor(r / 4 + 0.5))
            W.ring(bb, cx + cw - dp(11) - r, y + math.floor(h / 2), r, thickness, cell.ring,
                cell.ring_text or string.format("%d%%", math.floor(cell.ring * 100 + 0.5)), cell.ring_backwards)
            tw = tw - 2 * r - dp(6)
        end
        Draw.text(bb, cell[1]:upper(), face, Geom:new{ x = cx + dp(11), y = ty, w = tw, h = lh }, "left", W.GREY)
        Draw.text(bb, cell[2], face, Geom:new{ x = cx + dp(11), y = ty + lh + gap, w = tw, h = lh }, "left")
    end
end

--- A progress bar w wide in a row row_h high at (x, y): the thin track, and the thick line
--- as far as fraction (0 to 1).
function W.bar(bb, x, y, w, row_h, fraction)
    local track_h = math.max(3, math.floor(dp(2) + 0.5))
    local bar_h = math.max(track_h + 2, math.floor(dp(5) + 0.5))
    local ty = y + math.floor((row_h - track_h) / 2)
    Draw.roundedRect(bb, x, ty, w, track_h, Theme.GREY, math.floor(track_h / 2))
    Draw.roundedRect(bb, x + 1, ty + 1, w - 2, track_h - 2, Theme.WHITE, math.floor((track_h - 2) / 2))
    if fraction > 0 then
        local bw = math.max(bar_h, math.floor(w * fraction + 0.5))
        Draw.roundedRect(bb, x, y + math.floor((row_h - bar_h) / 2), bw, bar_h, Theme.BLACK, math.floor(bar_h / 2))
    end
end

--- How the history lies in a width w and at most max_h high, with days, the seven days'
--- short names: { label_w, month_h, pitch (a day's square and its gap), gap, box, w, h }.
--- The squares are as large as the width allows, or the height if that's less.
function W.heatLayout(w, max_h, days, weeks)
    local face = W.smallFace()
    local label_w = 0
    for _i, name in ipairs(days) do label_w = math.max(label_w, Draw.textWidth(name, face)) end
    label_w = label_w + dp(6)
    local month_h = Theme.faceLineHeight(face)
    local pitch = math.floor((w - label_w) / weeks)
    if max_h then pitch = math.min(pitch, math.floor((max_h - month_h) / 7)) end
    pitch = math.max(4, pitch)
    local gap = math.max(2, math.floor(pitch * 0.18 + 0.5))
    return { label_w = label_w, month_h = month_h, pitch = pitch, gap = gap, box = pitch - gap,
        w = label_w + weeks * pitch - gap, h = month_h + 7 * pitch - gap }
end

-- A day's square: its shade inside (none for nothing read) and a grey edge, the same for
-- every day so that the squares make one grid
local function square(bb, x, y, size, level)
    if not level then return end
    if level > 0 then Draw.fill(bb, x, y, size, size, SHADES[level]) end
    bb:paintBorder(x, y, size, size, math.min(EDGE_W, math.floor(size / 4)), EDGE)
end

--- The history (statsmath.lua's heat) at (x, y), laid out by heatLayout: the months'
--- names over the columns they begin in, the days' names at the left, and the squares; a
--- day still to come has none. days and months: their short names.
function W.heat(bb, x, y, layout, heat, days, months)
    local face = W.smallFace()
    local left = x + layout.label_w
    for c, column in ipairs(heat.columns) do
        local cx = left + (c - 1) * layout.pitch
        local month = heat.months[c]
        if month then
            -- Over its column; one that begins too near the right edge for its name ends
            -- there instead (the month just begun was left without one: the user, 2026-12-08)
            local name_w = Draw.textWidth(months[month], face)
            local tx = math.max(left, math.min(cx, x + layout.w - name_w))
            Draw.text(bb, months[month], face, Geom:new{ x = tx, y = y, w = name_w, h = layout.month_h }, "left", W.GREY)
        end
        for r = 1, 7 do
            square(bb, cx, y + layout.month_h + (r - 1) * layout.pitch, layout.box, column[r])
        end
    end
    -- Every day's name where its row is high enough for the text, every other one's if not
    local step = layout.pitch >= Theme.faceLineHeight(face) * 0.8 and 1 or 2
    for r = 1, 7, step do
        Draw.text(bb, days[r], face,
            Geom:new{ x = x, y = y + layout.month_h + (r - 1) * layout.pitch, w = layout.label_w, h = layout.box },
            "left", W.GREY)
    end
end

--- The history's key, ending at right in a row row_h high: less, the five shades, more.
function W.heatKey(bb, right, y, row_h, less, more)
    local face = W.smallFace()
    local size = math.max(6, math.floor(row_h * 0.5))
    local gap = math.max(2, math.floor(size / 4))
    local more_w = Draw.textWidth(more, face)
    local x = right - more_w
    Draw.text(bb, more, face, Geom:new{ x = x, y = y, w = more_w, h = row_h }, "left", W.GREY)
    x = x - gap
    for level = 4, 0, -1 do
        x = x - size
        square(bb, x, y + math.floor((row_h - size) / 2), size, level)
        x = x - gap
    end
    local less_w = Draw.textWidth(less, face)
    Draw.text(bb, less, face, Geom:new{ x = x - less_w, y = y, w = less_w, h = row_h }, "left", W.GREY)
end

--- How many bars dayBars has room for in a width w.
function W.dayBarsRoom(w)
    local gap = math.max(1, math.floor(dp(2)))
    return math.max(1, math.floor((w + gap) / (math.max(2, math.floor(dp(3))) + gap)))
end

--- Bars standing on a line at the foot of (x, y, w, h): values, their heights' shares of
--- the greatest; together they take the width.
function W.dayBars(bb, x, y, w, h, values)
    Draw.fill(bb, x, y + h - Theme.line, w, Theme.line, Theme.BLACK)
    local n = #values
    if n == 0 then return end
    local max = 0
    for _i, value in ipairs(values) do max = math.max(max, value) end
    if max <= 0 then return end
    local gap = math.max(1, math.floor(dp(2)))
    local room = h - Theme.line
    for i, value in ipairs(values) do
        if value > 0 then
            -- Each bar from its share of the width to the next one's, so that they end at w
            local x0 = x + math.floor((i - 1) * (w + gap) / n)
            local x1 = x + math.floor(i * (w + gap) / n) - gap
            local bh = math.max(1, math.floor(room * value / max + 0.5))
            Draw.fill(bb, x0, y + room - bh, math.max(1, x1 - x0), bh, Theme.BLACK)
        end
    end
end

-- A dot with smooth edges ---------------------------------------------------------------------

local coverages = {}

--- How much of each pixel of a square d across a dot covers, from 0 to 16: a disc
--- (filled), or a ring with a line stroke thick. A list of rows, each a list of columns.
--- Each pixel is looked at in sixteen places, so the edge comes out in greys, not in steps
--- (KOReader's own circles are black or white a pixel, which at this size looks rough: the
--- user, 2026-12-08).
function W.dotCoverage(d, stroke, filled)
    local key = d .. "|" .. stroke .. "|" .. tostring(filled)
    if coverages[key] then return coverages[key] end
    local radius = d / 2
    local hole = filled and -1 or radius - stroke
    local rows = {}
    for row = 1, d do
        local line = {}
        for col = 1, d do
            local inside = 0
            for sy = 0, 3 do
                for sx = 0, 3 do
                    local dx = col - 1 + (sx + 0.5) / 4 - radius
                    local dy = row - 1 + (sy + 0.5) / 4 - radius
                    local far = dx * dx + dy * dy
                    if far <= radius * radius and (hole < 0 or far >= hole * hole) then inside = inside + 1 end
                end
            end
            line[col] = inside
        end
        rows[row] = line
    end
    coverages[key] = rows
    return rows
end

--- A dot d across centred on (cx, cy): filled, or a ring with a line stroke thick. As the
--- PocketBook's home screen draws the dots of its pages. Runs of like pixels at a time.
function W.dot(bb, cx, cy, d, stroke, filled)
    local x0, y0 = cx - math.floor(d / 2), cy - math.floor(d / 2)
    for row, line in ipairs(W.dotCoverage(d, stroke, filled)) do
        local from, level
        for col = 1, d + 1 do
            local now = line[col] or 0
            if now ~= level then
                if level and level > 0 then
                    Draw.fill(bb, x0 + from - 1, y0 + row - 1, col - from, 1, Blitbuffer.gray(level / 16))
                end
                from, level = col, now
            end
        end
    end
end

-- Words -----------------------------------------------------------------------------------

-- The days' and months' short names, in KOReader's language where it has them, in small
-- letters: { "lun" .. "dom" } (Monday first) and { "gen" .. "dic" }
local EN_DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local EN_MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local function shortNames(list, field)
    local ok, datetime = pcall(require, "datetime")
    local said = ok and type(datetime) == "table" and type(datetime[field]) == "table" and datetime[field] or {}
    local out = {}
    for i, name in ipairs(list) do
        local own = said[name]
        out[i] = (type(own) == "string" and own ~= "" and own or name):lower()
    end
    return out
end
function W.shortDays() return shortNames(EN_DAYS, "shortDayOfWeekTranslation") end
function W.shortMonths() return shortNames(EN_MONTHS, "shortMonthTranslation") end

--- A number of days, in words: "1 day", "99 days".
function W.days(n)
    return T(N_("%1 day", "%1 days", n), n)
end

--- A day as "07 December 2026", in KOReader's language, the month with a capital.
function W.dayMonthYear(time)
    local month = _(os.date("%B", time)):gsub("^%l", string.upper)
    return os.date("%d", time) .. " " .. month .. " " .. os.date("%Y", time)
end

--- How a book has been read (s: bookstats.lua's numbers, or statsmath.lua's), as three
--- rows of boxes: SESSIONS, PAGES READ and AVG. SESSION; DAYS READ, PAGES/MIN and TIME
--- LEFT; STARTED (the days since), READING TIME and EST. FINISH.
function W.bookCells(s)
    local finish = s.finished and _("Finished") or (s.finish and W.dayMonthYear(s.finish) or "–")
    return {
        {
            { _("Sessions"), tostring(s.sessions) }, { _("Pages read"), tostring(s.pages) },
            { _("Avg. session"), s.session_average
                and T(_("%1 min"), math.max(1, math.floor(s.session_average / 60 + 0.5))) or "–" },
        },
        {
            { _("Days read"), tostring(s.days) },
            { _("Pages/min"), s.pages_per_minute and string.format("%.1f", s.pages_per_minute) or "–" },
            { _("Time left"), s.left and BookStats.duration(s.left) or "–" },
        },
        {
            { _("Started"), W.days(s.days_since) },
            { _("Reading time"), BookStats.duration(s.reading) }, { _("Est. finish"), finish },
        },
    }
end

return W
