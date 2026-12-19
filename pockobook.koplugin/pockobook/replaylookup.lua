--[[--
PocKoBook: looking a piece of selected text up in a book's X-Ray.

ReplayLookup.find(snapshot, text) returns the X-Ray entries (characters, places, themes, in
that order) the text refers to, as a list of { section = ..., entry = ... } where entry is the
snapshot's own table. Text and names are compared as lowercase words: split on spaces,
punctuation, quotes and apostrophes (so "Raskol’nikov" matches "Raskol'nikov").
  1. Equal: the selection's words are the same, in order, as those of the entry's name or of
     one of its aliases. If any entry passes, only those are returned.
  2. Part of a name: the selection has 1 to 6 words, all among the words of the name or of
     the same alias.
  3. Name inside the selection: the words of the name or of an alias appear in the selection
     one after the other, in order.
Without rule 1 the result is the union of rules 2 and 3, each entry once.
A selection without words, a snapshot without an xray table, or an entry without a name
give an empty list, never an error.

ReplayLookup.entry(snapshot, name) finds one entry by its name alone (case-insensitively,
not by aliases), for the links between entries.

ReplayLookup.available(ui) gives the snapshot to look names up in (ReplayStore.pick: the
one made furthest into the book, wherever the reader is now) and whether the reader has read
beyond it; nil when the Replay feature is off, the book is not reflowable, there is no
snapshot, or a call fails.

`find` and `entry` work on Lua tables alone; `available` reads the book's saved replays (through
ReplayStore). Nothing here writes files or touches the network.
]]

local Features = require("pockobook/features")
local ReplayStore = require("pockobook/replaystore")

local ReplayLookup = {}

ReplayLookup.SECTIONS = { "characters", "places", "themes" }

local MAX_PART_WORDS = 6

local lowercase = string.lower
do
    local ok, Utf8Proc = pcall(require, "ffi/utf8proc")
    local okUtil, util = pcall(require, "util")
    -- Utf8Proc.lowercase can return NULL on invalid UTF-8 and crash KOReader (a segfault, no
    -- pcall helps), so, as KOReader does, only on a string fixUtf8 made valid; saved X-Ray
    -- names are not checked. Without fixUtf8, string.lower.
    if ok and type(Utf8Proc) == "table" and type(Utf8Proc.lowercase) == "function"
        and okUtil and type(util) == "table" and type(util.fixUtf8) == "function" then
        local fixUtf8, utf8Lower = util.fixUtf8, Utf8Proc.lowercase
        lowercase = function(s) return utf8Lower(fixUtf8(s, "?")) end
    end
end

-- The lowercase words of a string; {} if there are none.
local function words(s)
    local out = {}
    if type(s) ~= "string" then return out end
    s = lowercase(s)
    s = s:gsub("\226\128[\128-\191]", " ")   -- general punctuation: ’ “ ” … and so on
    s = s:gsub("\194[\128-\191]", " ")       -- Latin-1 symbols: « » and so on
    s = s:gsub("[%c%s%p]", " ")
    for w in s:gmatch("%S+") do out[#out + 1] = w end
    return out
end

local function sameWords(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function setOf(list)
    local set = {}
    for _i, w in ipairs(list) do set[w] = true end
    return set
end

-- Do the words of `needle` appear in `haystack` one after the other, in order?
local function containsRun(haystack, needle)
    for start = 1, #haystack - #needle + 1 do
        local match = true
        for i = 1, #needle do
            if haystack[start + i - 1] ~= needle[i] then match = false break end
        end
        if match then return true end
    end
    return false
end

-- The word lists of an entry's name and aliases; nil for an entry without a usable name.
local function nameWords(entry)
    if type(entry) ~= "table" then return nil end
    local lists = {}
    local main = words(entry.name)
    if #main == 0 then return nil end
    lists[1] = main
    if type(entry.aliases) == "table" then
        for _i, alias in ipairs(entry.aliases) do
            local w = words(alias)
            if #w > 0 then lists[#lists + 1] = w end
        end
    end
    return lists
end

local function eachEntry(snapshot, fn)
    if type(snapshot) ~= "table" or type(snapshot.xray) ~= "table" then return end
    for _i, section in ipairs(ReplayLookup.SECTIONS) do
        local list = snapshot.xray[section]
        if type(list) == "table" then
            for _j, entry in ipairs(list) do
                local lists = nameWords(entry)
                if lists then fn(section, entry, lists) end
            end
        end
    end
end

function ReplayLookup.find(snapshot, text)
    local selection = words(text)
    if #selection == 0 then return {} end
    local selectionSet = setOf(selection)
    local equal, partial = {}, {}
    eachEntry(snapshot, function(section, entry, lists)
        local isEqual, isPartial = false, false
        for _i, list in ipairs(lists) do
            if sameWords(selection, list) then isEqual = true end
            if #selection <= MAX_PART_WORDS then
                local set = setOf(list)
                local all = true
                for _j, w in ipairs(selection) do
                    if not set[w] then all = false break end
                end
                if all then isPartial = true end
            end
            if containsRun(selection, list) then isPartial = true end
        end
        if isEqual then equal[#equal + 1] = { section = section, entry = entry } end
        if isEqual or isPartial then partial[#partial + 1] = { section = section, entry = entry } end
    end)
    if #equal > 0 then return equal end
    return partial
end

function ReplayLookup.entry(snapshot, name)
    local wanted = words(name)
    if #wanted == 0 then return nil end
    local found
    eachEntry(snapshot, function(section, entry, lists)
        if not found and sameWords(wanted, lists[1]) then found = { section = section, entry = entry } end
    end)
    return found
end

function ReplayLookup.available(ui)
    if not Features.replay or not ui or not ui.rolling then return nil end
    local ok, snapshot, outdated = pcall(function()
        local picked = ReplayStore.pick(ui)
        if not picked then return nil end
        return picked, ReplayStore.outdated(ui, picked)
    end)
    if ok and snapshot then return snapshot, outdated end
    return nil
end

return ReplayLookup
