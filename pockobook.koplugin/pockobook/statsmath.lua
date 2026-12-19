--[[--
PocKoBook: the sums behind the reading statistics' pages (statsscreen.lua), from the rows
KOReader's Statistics plugin keeps: for each page shown long enough, when it was started
and for how many seconds. Nothing here reads a file or draws, and "now" is always handed
in, so all of it can be tried off the reader (prove/prova-statsmath.lua).

How things are counted, as the user and Claude settled them on 2026-12-08:

- a day is a day of the calendar, local time, from midnight; a page belongs to the day it
  was started on. Days are stepped by date, never by 86400 seconds: a day has 23 or 25
  hours when the clocks change. A row later than now (the reader's clock was wrong) is
  left out;
- a week starts on Monday;
- a day read is one with at least a minute read (READ_DAY), all books together: for the
  streaks and the week's goal;
- the current streak runs up to today, or up to yesterday while nothing is read yet today;
- the history's shades: nothing, under 15 minutes, under 30, under 60, 60 or more;
- the weekly change is the last seven days, today among them, against the seven before:
  the week since Monday would say "-95%" every Monday;
- a book's numbers are those of the Book info screen (bookstats.lua), made from what the
  database holds for a book that isn't open.
]]

local BookStats = require("pockobook/bookstats")

local M = {}

-- A day with less than this read isn't a day read (seconds)
M.READ_DAY = 60
-- The history's shades begin at these (seconds): 1 under the first, then 2, 3 and 4
M.HEAT = { 15 * 60, 30 * 60, 60 * 60 }
-- The weeks of the history, this one the last
M.WEEKS = 26

--- The midnight, local time, that t's day begins at.
function M.dayStart(t)
    local d = os.date("*t", t)
    return os.time{ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 }
end

--- The midnight n days of the calendar after day's (before, with n negative).
function M.addDays(day, n)
    local d = os.date("*t", day)
    return os.time{ year = d.year, month = d.month, day = d.day + n, hour = 0, min = 0, sec = 0 }
end

-- A day of the week from os.date's (1 is Sunday) to 1 for Monday .. 7 for Sunday
local function weekday(day)
    return (os.date("*t", day).wday + 5) % 7 + 1
end

-- The Monday that day's week begins with
local function weekStart(day)
    return M.addDays(day, 1 - weekday(day))
end

--- The seconds read on each day, { [the day's midnight] = seconds }, from rows of
--- { start, duration }, those later than now left out.
function M.byDay(rows, now)
    local by_day = {}
    local day, next_day -- the last row's day: rows mostly come in the order of time
    for _i, row in ipairs(rows) do
        local start = row[1]
        if start <= now then
            if not day or start < day or start >= next_day then
                day = M.dayStart(start)
                next_day = M.addDays(day, 1)
            end
            by_day[day] = (by_day[day] or 0) + row[2]
        end
    end
    return by_day
end

--- { all, today, week (since Monday), month, best = { day, seconds } or nil }, in seconds.
function M.totals(by_day, now)
    local today = M.dayStart(now)
    local monday = weekStart(today)
    local date = os.date("*t", now)
    local month = os.time{ year = date.year, month = date.month, day = 1, hour = 0, min = 0, sec = 0 }
    local out = { all = 0, today = by_day[today] or 0, week = 0, month = 0 }
    for day, seconds in pairs(by_day) do
        out.all = out.all + seconds
        if day >= monday then out.week = out.week + seconds end
        if day >= month then out.month = out.month + seconds end
        if seconds > 0 and (not out.best or seconds > out.best.seconds
            or (seconds == out.best.seconds and day > out.best.day)) then
            out.best = { day = day, seconds = seconds }
        end
    end
    return out
end

local function read(by_day, day)
    return (by_day[day] or 0) >= M.READ_DAY
end

--- The days read in a row up to now, and the most there have ever been.
function M.streaks(by_day, now)
    local days = {}
    for day in pairs(by_day) do
        if read(by_day, day) then days[#days + 1] = day end
    end
    table.sort(days)
    local best, run = 0, 0
    for i, day in ipairs(days) do
        run = (i > 1 and M.addDays(days[i - 1], 1) == day) and run + 1 or 1
        if run > best then best = run end
    end
    local day = M.dayStart(now)
    if not read(by_day, day) then day = M.addDays(day, -1) end
    local current = 0
    while read(by_day, day) do
        current = current + 1
        day = M.addDays(day, -1)
    end
    return current, best
end

--- The last seven days against the seven before them: -0.3 for 30% less. nil with nothing
--- read in the seven before.
function M.weeklyChange(by_day, now)
    local today = M.dayStart(now)
    local last, before = 0, 0
    for i = 0, 6 do
        last = last + (by_day[M.addDays(today, -i)] or 0)
        before = before + (by_day[M.addDays(today, -i - 7)] or 0)
    end
    if before <= 0 then return nil end
    return last / before - 1
end

--- A day's shade in the history, 0 (nothing) to 4.
function M.heatLevel(seconds)
    if not seconds or seconds <= 0 then return 0 end
    for level, from in ipairs(M.HEAT) do
        if seconds < from then return level end
    end
    return #M.HEAT + 1
end

--- The history: { columns = { [1..WEEKS] = { [1..7] = shade, or false for a day still to
--- come } }, months = { [column] = the month, 1 to 12, that begins in it } }. A column is
--- a week, Monday first; the last one is this week.
function M.heat(by_day, now)
    local today = M.dayStart(now)
    local first = M.addDays(weekStart(today), -7 * (M.WEEKS - 1))
    local columns, months = {}, {}
    for c = 1, M.WEEKS do
        local column = {}
        for r = 1, 7 do
            local day = M.addDays(first, (c - 1) * 7 + r - 1)
            column[r] = day <= today and M.heatLevel(by_day[day]) or false
            local date = os.date("*t", day)
            if date.day == 1 then months[c] = date.month end
        end
        columns[c] = column
    end
    return { columns = columns, months = months }
end

--- The four goals, in the order they're shown: { id = "day" | "week" | "month" | "year",
--- done, target, fraction (1 at most) }. targets: { day = minutes, week = days read,
--- month = books, year = books }; finished_times: when each finished book was finished.
function M.goals(targets, by_day, finished_times, now)
    local today = M.dayStart(now)
    local date = os.date("*t", now)
    local days = 0
    local day = weekStart(today)
    while day <= today do
        if read(by_day, day) then days = days + 1 end
        day = M.addDays(day, 1)
    end
    local in_month, in_year = 0, 0
    for _i, time in ipairs(finished_times or {}) do
        local finished = os.date("*t", time)
        if finished.year == date.year then
            in_year = in_year + 1
            if finished.month == date.month then in_month = in_month + 1 end
        end
    end
    local done = { day = math.floor((by_day[today] or 0) / 60), week = days, month = in_month, year = in_year }
    local out = {}
    for i, id in ipairs{ "day", "week", "month", "year" } do
        local target = tonumber(targets[id]) or 0
        out[i] = { id = id, done = done[id], target = target,
            fraction = target > 0 and math.min(1, done[id] / target) or 0 }
    end
    return out
end

--- A book's numbers, as BookStats.get gives the open book's, and per_day, a list of
--- { day, seconds } for every day from the first one read to the last. b is a book as
--- statsdb.lua gives them: pages, read_pages, percent (0 to 1, or nil), capped_time and
--- capped_pages (KOReader's, a page's time capped), reading, first, days, finished, rows,
--- openings.
function M.book(b, now)
    local rows = b.rows or {}
    local sessions, in_sessions = BookStats.sessions(rows, b.openings)
    local out = {
        sessions = sessions,
        pages = b.read_pages or 0,
        reading = b.reading or 0,
        session_average = sessions > 0 and in_sessions / sessions or nil,
        started = b.first,
        days_since = b.first and math.max(0, math.floor((now - b.first) / 86400)) or 0,
        days = b.unread and 0 or math.max(1, b.days or 0),
        finished = b.finished == true,
        per_day = {},
    }
    -- What's left, as KOReader's own estimates (and bookstats.lua's)
    local capped_time, capped_pages = tonumber(b.capped_time) or 0, tonumber(b.capped_pages) or 0
    local average = capped_pages > 0 and capped_time / capped_pages or nil
    if average and average > 0 then
        out.pages_per_minute = 60 / average
        if not out.finished and b.percent and b.pages then
            local left = math.floor((1 - b.percent) * b.pages + 0.5) * average
            if left > 0 then
                out.left = left
                out.finish = now + math.ceil(left / (capped_time / out.days)) * 86400
            end
        end
    end
    local by_day = M.byDay(rows, now)
    local first, last
    for day in pairs(by_day) do
        if not first or day < first then first = day end
        if not last or day > last then last = day end
    end
    local day = first
    while day and day <= last do
        out.per_day[#out.per_day + 1] = { day = day, seconds = by_day[day] or 0 }
        day = M.addDays(day, 1)
    end
    return out
end

--- The heights of a book's day bars: per_day's seconds, one bar a day while they fit in
--- max bars; with more days, whole days put together in equal parts (the last part has
--- what's left).
function M.buckets(per_day, max)
    local out = {}
    if #per_day == 0 or max < 1 then return out end
    local size = math.ceil(#per_day / max)
    for i, day in ipairs(per_day) do
        local bar = math.floor((i - 1) / size) + 1
        out[bar] = (out[bar] or 0) + day.seconds
    end
    return out
end

--- A change in words, always with its sign: "−30%", "+12%", "0%"; a dash for none to tell.
--- No more than three figures: it's shown in a small ring.
function M.signedPercent(fraction)
    if not fraction then return "–" end
    local percent = math.min(999, math.floor(math.abs(fraction) * 100 + 0.5))
    if percent == 0 then return "0%" end
    return (fraction < 0 and "−" or "+") .. percent .. "%"
end

--- All the books together, for the first page, from what statsdb.lua read (data: books
--- and rows) and the goals' targets: { totals, pages (different pages read, book by book),
--- books, finished, current and best (streaks), sessions, session_average (seconds, or
--- nil), goals, heat, change }.
function M.summary(data, targets, now)
    local by_day = M.byDay(data.rows, now)
    local out = {
        totals = M.totals(by_day, now),
        pages = 0, books = 0, finished = 0, sessions = 0,
        heat = M.heat(by_day, now),
        change = M.weeklyChange(by_day, now),
    }
    out.current, out.best = M.streaks(by_day, now)
    local finished_times, in_sessions = {}, 0
    for _i, book in ipairs(data.books) do
        -- (a book opened and not read yet, statsdb.lua's unread, isn't one of the books read)
        if not book.unread then out.books = out.books + 1 end
        out.pages = out.pages + (book.read_pages or 0)
        if book.finished then
            out.finished = out.finished + 1
            if book.finished_at then finished_times[#finished_times + 1] = book.finished_at end
        end
        local sessions, seconds = BookStats.sessions(book.rows or {}, book.openings)
        out.sessions, in_sessions = out.sessions + sessions, in_sessions + seconds
    end
    out.session_average = out.sessions > 0 and in_sessions / out.sessions or nil
    out.goals = M.goals(targets, by_day, finished_times, now)
    -- Kept for the goals to be counted again when one is changed
    out.by_day, out.finished_times = by_day, finished_times
    return out
end

return M
