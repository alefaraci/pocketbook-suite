--[[--
PocKoBook: the reading goals of the statistics' first page (statspageall.lua): minutes a
day, days read a week, books finished a month and a year. They start at 30, 5, 2 and 12
(the user's, 2026-12-08) and are changed with a tap on their row (goaldialog.lua).

Kept in the plugin's own file for the statistics' pages
(settings/pockobook-statistiche.lua, with the note of the finished books), under goal_day,
goal_week, goal_month and goal_year. What each may be, and its step, are LIMITS. clamp,
step and from need nothing of KOReader's and are tried off the reader
(prove/prova-statsgoals.lua).
]]

local Goals = {}

Goals.DEFAULTS = { day = 30, week = 5, month = 2, year = 12 }
-- The least, the most, and the step of each
Goals.LIMITS = { day = { 5, 240, 5 }, week = { 1, 7, 1 }, month = { 1, 30, 1 }, year = { 1, 200, 1 } }
Goals.KEYS = { day = "goal_day", week = "goal_week", month = "goal_month", year = "goal_year" }

--- value made a goal that id may have: within its range, at the nearest step; the goal a
--- reader starts with if it isn't a number.
function Goals.clamp(id, value)
    local least, most, step = unpack(Goals.LIMITS[id])
    value = tonumber(value)
    if not value then return Goals.DEFAULTS[id] end
    value = math.floor(value / step + 0.5) * step
    return math.max(least, math.min(most, value))
end

--- value a step up (by = 1) or down (-1), no further than the ends.
function Goals.step(id, value, by)
    return Goals.clamp(id, Goals.clamp(id, value) + by * Goals.LIMITS[id][3])
end

--- The four goals from what was kept (a table by KEYS' names, or nil).
function Goals.from(kept)
    local out = {}
    for id, key in pairs(Goals.KEYS) do
        local value = type(kept) == "table" and kept[key] or nil
        out[id] = value == nil and Goals.DEFAULTS[id] or Goals.clamp(id, value)
    end
    return out
end

local function store()
    return require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/pockobook-statistiche.lua")
end

--- The goals as they are: { day, week, month, year }.
function Goals.get()
    local ok, goals = pcall(function() return Goals.from(store().data) end)
    return ok and goals or Goals.from(nil)
end

--- Sets a goal, and keeps it at once. Returns the value kept.
function Goals.set(id, value)
    value = Goals.clamp(id, value)
    local settings = store()
    settings:saveSetting(Goals.KEYS[id], value)
    settings:flush()
    return value
end

return Goals
