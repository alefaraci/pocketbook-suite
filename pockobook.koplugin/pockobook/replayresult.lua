--[[--
PocKoBook: the shape of the replay's results, and how updates merge into them.

A result is a table with a recap (so_far, where_you_left_off) and an xray: lists of
characters, places and themes (name, aliases, summary, details, links) and a timeline
(event, where). ReplayResult.schema() is the JSON Schema the AI's answer must follow, the
same for a first run and an update; it follows the structured-outputs rules (every object has
"additionalProperties" false and lists all its properties in "required").

ReplayResult.validate checks and cleans a decoded answer. Anything that isn't a string where
a string is wanted counts as missing, and anything that isn't a table where a list is wanted
too (a JSON null may decode to a sentinel rather than nil).

ReplayResult.merge folds an update into the previous result: the recap is the update's; an
entry of the update replaces the previous one with the same name (or whose aliases hold the
name), case-insensitively, in the same place; new ones go at the end; the timeline is the
previous one followed by the update's.

Nothing here reads or writes files, or needs JSON: it works on Lua tables.
]]

local ReplayResult = {}

ReplayResult.SECTIONS = { "characters", "places", "themes", "timeline" }

local ENTRY_SECTIONS = { "characters", "places", "themes" }

local function str() return { type = "string" } end

local function object(properties, order)
    local required = {}
    for _i, name in ipairs(order) do required[#required + 1] = name end
    return { type = "object", properties = properties, required = required, additionalProperties = false }
end

function ReplayResult.schema()
    local entry = object({
        name = str(),
        aliases = { type = "array", items = str() },
        summary = str(),
        details = str(),
        links = { type = "array", items = object({ name = str(), relation = str() }, { "name", "relation" }) },
    }, { "name", "aliases", "summary", "details", "links" })
    local list = { type = "array", items = entry }
    return object({
        recap = object({ so_far = str(), where_you_left_off = str() }, { "so_far", "where_you_left_off" }),
        xray = object({
            characters = list,
            places = list,
            themes = list,
            timeline = { type = "array", items = object({ event = str(), where = str() }, { "event", "where" }) },
        }, { "characters", "places", "themes", "timeline" }),
    }, { "recap", "xray" })
end

local function clean(s)
    if type(s) ~= "string" then return nil end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function text(s) return clean(s) or "" end

local function strings(list)
    local out = {}
    if type(list) == "table" then
        for _i, s in ipairs(list) do
            local c = clean(s)
            if c and c ~= "" then out[#out + 1] = c end
        end
    end
    return out
end

local function cleanEntry(e)
    if type(e) ~= "table" then return nil end
    local name = clean(e.name)
    if not name or name == "" then return nil end
    local links = {}
    if type(e.links) == "table" then
        for _i, l in ipairs(e.links) do
            local ln = type(l) == "table" and clean(l.name)
            if ln and ln ~= "" then links[#links + 1] = { name = ln, relation = text(l.relation) } end
        end
    end
    return { name = name, aliases = strings(e.aliases), summary = text(e.summary), details = text(e.details), links = links }
end

local function cleanEvent(e)
    if type(e) ~= "table" then return nil end
    local event = clean(e.event)
    if not event or event == "" then return nil end
    return { event = event, where = text(e.where) }
end

-- Returns the cleaned result, or nil and "missing_<field>"
function ReplayResult.validate(obj)
    local recap = type(obj) == "table" and obj.recap
    local xray = type(obj) == "table" and obj.xray
    local so_far = type(recap) == "table" and clean(recap.so_far)
    if not so_far or so_far == "" then return nil, "missing_so_far" end
    local where = clean(recap.where_you_left_off)
    if not where or where == "" then return nil, "missing_where_you_left_off" end
    local result = { recap = { so_far = so_far, where_you_left_off = where }, xray = {} }
    for _i, section in ipairs(ReplayResult.SECTIONS) do
        local list = type(xray) == "table" and xray[section]
        if type(list) ~= "table" then return nil, "missing_" .. section end
        local out = {}
        local convert = section == "timeline" and cleanEvent or cleanEntry
        for _j, item in ipairs(list) do
            local c = convert(item)
            if c then out[#out + 1] = c end
        end
        result.xray[section] = out
    end
    return result
end

local function key(s) return s:lower() end

-- Merges the update into the previous result (both in the validated shape)
function ReplayResult.merge(previous, update)
    local old = previous and previous.xray or {}
    local merged = { recap = update.recap, xray = {} }
    for _i, section in ipairs(ENTRY_SECTIONS) do
        local out, index = {}, {}
        local function register(position, e)
            index[key(e.name)] = position
            for _j, alias in ipairs(e.aliases or {}) do
                if index[key(alias)] == nil then index[key(alias)] = position end
            end
        end
        for _j, e in ipairs(old[section] or {}) do
            out[#out + 1] = e
            register(#out, e)
        end
        for _j, e in ipairs(update.xray[section] or {}) do
            local position = index[key(e.name)]
            if position then
                out[position] = e
            else
                out[#out + 1] = e
                position = #out
            end
            register(position, e)
        end
        merged.xray[section] = out
    end
    local timeline = {}
    for _i, e in ipairs(old.timeline or {}) do timeline[#timeline + 1] = e end
    for _i, e in ipairs(update.xray.timeline or {}) do timeline[#timeline + 1] = e end
    merged.xray.timeline = timeline
    return merged
end

return ReplayResult
