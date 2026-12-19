-- PocKoBook: the reading statistics' sums (pockobook/statsmath.lua), tried off the reader.
-- From the repository's root:   TZ=Europe/Rome luajit prove/prova-statsmath.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
local M = require("pockobook/statsmath")

local function T(y, m, d, h, mi)
    return os.time{ year = y, month = m, day = d, hour = h or 0, min = mi or 0, sec = 0 }
end

-- A Tuesday evening; the last row is in the future, as after the reader's clock was wrong
local now = T(2026, 12, 8, 20, 0)
local rows = { { T(2026, 12, 8, 9, 0), 1140 }, { T(2026, 12, 7, 23, 50), 1200 }, { T(2026, 12, 6, 10, 0), 30 },
               { T(2026, 12, 5, 15, 0), 7200 }, { T(2026, 12, 1, 2, 0), 600 }, { T(2027, 1, 1, 0, 0), 999 } }

-- Days: by the hour a page was started at, never past now
local d = M.byDay(rows, now)
assert(d[M.dayStart(T(2026, 12, 7, 0, 0))] == 1200, "a page started before midnight is that day's")
assert(d[M.dayStart(T(2027, 1, 1, 0, 0))] == nil, "a row in the future is left out")

local t = M.totals(d, now)
assert(t.today == 1140 and t.week == 2340 and t.month == 10170 and t.all == 10170, "totals")
assert(t.best.seconds == 7200 and t.best.day == M.dayStart(T(2026, 12, 5, 12, 0)), "the best day")
assert(M.totals({}, now).best == nil and M.totals({}, now).all == 0, "totals of nothing")

-- Streaks: a day counts with a minute read
local cur, best = M.streaks(d, now)
assert(cur == 2 and best == 2, "the 6th has 30 seconds: not a day read")
assert(select(1, M.streaks(d, T(2026, 12, 9, 8, 0))) == 2, "nothing read yet today: as far as yesterday")
assert(select(1, M.streaks(d, T(2026, 12, 10, 8, 0))) == 0, "a day missed ends it")
local c0, b0 = M.streaks({}, now)
assert(c0 == 0 and b0 == 0, "streaks of nothing")

-- The history's shades
assert(M.heatLevel(0) == 0 and M.heatLevel(60) == 1 and M.heatLevel(15 * 60) == 2
    and M.heatLevel(30 * 60) == 3 and M.heatLevel(60 * 60) == 4, "shades")
local h = M.heat(d, now)
assert(#h.columns == 26, "26 weeks")
assert(h.columns[26][1] == 2 and h.columns[26][2] == 2, "this week's Monday and Tuesday")
assert(h.columns[26][3] == false, "Wednesday is still to come")
assert(h.columns[25][6] == 4 and h.columns[25][7] == 1, "last week's Saturday and Sunday")
assert(h.columns[25][2] == 1 and h.months[25] == 12, "December begins in last week's column")
assert(h.columns[1][1] == 0, "half a year ago, nothing")


-- The last seven days against the seven before
assert(math.abs(M.weeklyChange(d, now) - (9570 / 600 - 1)) < 1e-9, "weekly change")
assert(M.weeklyChange({}, now) == nil, "nothing before: no change to tell")

-- Goals
local g = M.goals({ day = 30, week = 5, month = 2, year = 12 }, d,
    { T(2026, 12, 2, 0, 0), T(2026, 3, 1, 0, 0), T(2025, 12, 30, 0, 0) }, now)
assert(g[1].id == "day" and g[1].done == 19 and g[1].target == 30 and g[1].fraction == 19 / 30, "today's minutes")
assert(g[2].id == "week" and g[2].done == 2, "days read since Monday")
assert(g[3].id == "month" and g[3].done == 1 and g[4].id == "year" and g[4].done == 2, "books finished")
assert(M.goals({ day = 10, week = 1, month = 1, year = 1 }, d, {}, now)[1].fraction == 1, "a goal passed fills the bar, no more")

-- Days by the calendar: over the change to summer time (29 March 2026) a day has 23 hours
assert(M.addDays(M.dayStart(T(2026, 3, 28, 12, 0)), 2) == M.dayStart(T(2026, 3, 30, 12, 0)), "two days over the clock change")
assert(M.addDays(M.dayStart(T(2026, 10, 24, 12, 0)), 2) == M.dayStart(T(2026, 10, 26, 12, 0)), "and over the change back")
-- A clock that was at zero
local old = M.byDay({ { 1000, 300 }, { T(2026, 12, 8, 9, 0), 1140 } }, now)
assert(select(1, M.streaks(old, now)) == 1 and #M.heat(old, now).columns == 26, "a row of 1970 harms nothing")
assert(M.totals(old, now).all == 1440, "and is still counted")

-- A book's numbers, as the Book info screen's (bookstats.lua)
local book = {
    pages = 100, read_pages = 50, percent = 0.5, capped_time = 3000, capped_pages = 50, reading = 3000,
    first = T(2026, 12, 1, 10, 0), days = 2, finished = false,
    rows = { { T(2026, 12, 1, 10, 0), 1500 }, { T(2026, 12, 3, 10, 0), 1500 } },
}
local s = M.book(book, now)
assert(s.pages_per_minute == 1 and s.left == 3000, "a minute a page, fifty pages left")
assert(s.sessions == 2 and s.session_average == 1500, "two sittings")
assert(s.pages == 50 and s.reading == 3000 and s.days == 2 and s.days_since == 7, "what was read")
assert(s.started == book.first and s.finished == false, "when")
assert(s.finish == now + 2 * 86400, "two more days at this pace")
assert(#s.per_day == 3 and s.per_day[2].seconds == 0 and s.per_day[3].seconds == 1500, "day by day, the empty one too")
assert(s.per_day[1].day == M.dayStart(book.first), "from the first day")
book.finished = true
s = M.book(book, now)
assert(s.finished == true and s.left == nil and s.finish == nil and s.pages_per_minute == 1, "a finished book has nothing left")
local none = M.book({ pages = 10, read_pages = 0, capped_time = 0, capped_pages = 0, reading = 0, days = 0, rows = {} }, now)
assert(none.pages_per_minute == nil and none.left == nil and #none.per_day == 0, "a book with nothing read")

-- The bars of a book's days: more days than bars that fit are put together, whole days in equal parts
local five = { { seconds = 1 }, { seconds = 2 }, { seconds = 3 }, { seconds = 4 }, { seconds = 5 } }
local same = M.buckets(five, 5)
assert(#same == 5 and same[1] == 1 and same[5] == 5, "a bar a day when they fit")
local fewer = M.buckets(five, 2)
assert(#fewer == 2 and fewer[1] == 6 and fewer[2] == 9, "three days a bar, the last with what's left")
assert(#M.buckets({}, 10) == 0 and #M.buckets(five, 0) == 0, "no days, or no room")

-- The weekly change in words, always with its sign
assert(M.signedPercent(-0.3) == "−30%" and M.signedPercent(0.12) == "+12%", "less and more")
assert(M.signedPercent(0) == "0%" and M.signedPercent(nil) == "–", "none, unknown")
assert(M.signedPercent(14.95) == "+999%" and M.signedPercent(-1) == "−100%", "no more than three figures")

-- All the books together, for the first page
local data = {
    books = {
        { read_pages = 10, finished = true, finished_at = T(2026, 12, 2, 0, 0),
          rows = { { T(2026, 12, 7, 23, 50), 1200 }, { T(2026, 12, 8, 9, 0), 1140 } } },
        { read_pages = 5, finished = false, rows = { { T(2026, 12, 5, 15, 0), 7200 } } },
    },
    rows = { { T(2026, 12, 5, 15, 0), 7200 }, { T(2026, 12, 7, 23, 50), 1200 }, { T(2026, 12, 8, 9, 0), 1140 } },
}
local sum = M.summary(data, { day = 30, week = 5, month = 2, year = 12 }, now)
assert(sum.totals.all == 9540 and sum.totals.today == 1140, "all the books' time")
assert(sum.pages == 15 and sum.books == 2 and sum.finished == 1, "pages and books")
assert(sum.current == 2 and sum.best == 2, "streaks")
assert(sum.sessions == 3 and sum.session_average == 3180, "three sittings over the two books")
assert(sum.goals[1].done == 19 and sum.goals[3].done == 1 and sum.goals[4].done == 1, "goals")
assert(#sum.heat.columns == 26 and sum.heat.columns[25][6] == 4, "history")
assert(sum.change == nil, "nothing in the seven days before: no change")
local lone = M.summary({ books = { { read_pages = 1, finished = false, rows = { { now - 30, 20 } } } },
    rows = { { now - 30, 20 } } }, { day = 30, week = 5, month = 2, year = 12 }, now)
assert(lone.sessions == 0 and lone.session_average == nil and lone.current == 0, "a look at a book is no sitting and no day read")

-- A book opened and not read yet (statsdb.lua's unread) is on the books' page, not among the
-- books read
local opened_only = M.summary({ books = {
    { read_pages = 1, finished = false, rows = { { now - 30, 20 } } },
    { unread = true, read_pages = 0, finished = false, rows = {} },
}, rows = { { now - 30, 20 } } }, { day = 30, week = 5, month = 2, year = 12 }, now)
assert(opened_only.books == 1, "one book read")
assert(M.book({ unread = true, pages = 10, rows = {}, days = 0 }, now).days == 0, "no day read of a book not read yet")

print("ok")
