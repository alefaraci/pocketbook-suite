-- PocKoBook: the reading goals' numbers (pockobook/statsgoals.lua): what each may be.
-- From the repository's root:   luajit prove/prova-statsgoals.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
local Goals = require("pockobook/statsgoals")

assert(Goals.DEFAULTS.day == 30 and Goals.DEFAULTS.week == 5 and Goals.DEFAULTS.month == 2 and Goals.DEFAULTS.year == 12,
    "the goals a reader starts with")
assert(Goals.clamp("day", 3) == 5 and Goals.clamp("day", 1000) == 240, "minutes a day: from 5 to 240")
assert(Goals.clamp("day", 33) == 35 and Goals.clamp("day", 32) == 30, "by fives, the nearest")
assert(Goals.clamp("week", 9) == 7 and Goals.clamp("week", 0) == 1, "days a week: 1 to 7")
assert(Goals.clamp("month", 31) == 30 and Goals.clamp("year", 0) == 1 and Goals.clamp("year", 500) == 200, "books")
assert(Goals.clamp("month", "x") == 2 and Goals.clamp("year", nil) == 12, "not a number: the goal a reader starts with")
-- A step up and down, never past the ends
assert(Goals.step("day", 30, 1) == 35 and Goals.step("day", 30, -1) == 25, "five minutes a step")
assert(Goals.step("day", 240, 1) == 240 and Goals.step("week", 1, -1) == 1 and Goals.step("week", 6, 1) == 7, "no further than the ends")
-- What was kept, made sound: a goal missing or out of its range is put right
local goals = Goals.from{ goal_day = 45, goal_week = 99, goal_year = "many" }
assert(goals.day == 45 and goals.week == 7 and goals.month == 2 and goals.year == 12, "from what was kept")
assert(Goals.from(nil).day == 30, "nothing kept: the first goals")
assert(Goals.KEYS.day == "goal_day" and Goals.KEYS.year == "goal_year", "under these names")

print("ok")
