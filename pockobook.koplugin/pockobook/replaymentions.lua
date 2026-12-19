--[[--
PocKoBook: how often a book's text names each character and place of its X-Ray.

The Replay screen shows "N mentions" beside a character or a place (the user, 2026-12-14).
The AI isn't asked for them: it can't count over a long text, and is often sent only part
of it. They are counted here, on the reader, over the text from the book's start to the
replay's point, when a replay is saved (replayrun.lua).

ReplayMentions.count(text, names) is how many times any of the names is in the text as a
whole word or run of words:
- the names are looked for as they are written, capitals and all, and a name that starts
  with a small letter also with a capital ("mister Davies" at the start of a sentence);
- a match counts only where the text before and after it isn't a letter or a digit ("Karl"
  isn't in "Karla"). Quotes, dashes and other punctuation end a word. A name that starts or
  ends in a script written without spaces (Chinese, Japanese) is counted wherever it is;
- the longest names first, and a stretch of text counted for one isn't counted again for a
  shorter one inside it ("Cyril Davies" and "Cyril" of the same entry).
- a name given as a description is also looked for with its article small, and without
  it when two words or more are left ("The senior vice president": "the senior vice
  president", "a senior vice president").
It's an estimate: pronouns aren't mentions, nor are other words for the same person. An
entry of the X-Ray is given one mention at least: it's there because the text has it, under
that name or another (the user, 2026-12-14: an entry shown without a count read as a fault).

ReplayMentions.of(xray, text) gives { characters = { [name] = n }, places = { [name] = n } }
for the entries of those two lists, each counted by its name and aliases. Themes and events
aren't counted: they have no name the text uses. The X-Ray's own tables aren't changed (the
previous replay is sent back to the AI as it is). Never an error: what can't be counted is
left out.

Lua strings alone: nothing here reads the book or writes anything.
]]

local ReplayMentions = {}

ReplayMentions.SECTIONS = { "characters", "places" }

-- Whether the character whose first byte is at i is a letter or a digit. Past ASCII: the
-- two-byte characters but Latin-1's signs (C2: « » and the no-break space) and the
-- three-byte ones but E2's (general punctuation, arrows, symbols) are taken as letters.
local function wordAt(text, i)
    local b = text:byte(i)
    if not b then return false end
    if b < 0x80 then
        return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
    end
    return b >= 0xC3 and b ~= 0xE2
end

-- The first byte of the character that ends at byte i
local function leadBefore(text, i)
    local from = math.max(1, i - 3)
    while i > from do
        local b = text:byte(i)
        if b < 0x80 or b > 0xBF then break end
        i = i - 1
    end
    return i
end

-- Whether a name's edge needs a word's end beside it: not in a script without spaces
local function spaced(byte)
    return byte ~= nil and byte < 0xE3
end

-- The words a name given as a description starts with ("The psychologist", "La padrona di
-- casa"): the text has them with a small letter, or another before the same words
local ARTICLES = {}
for word in ("the a an il lo la i gli le un uno una el los las les der die das ein eine"):gmatch("%S+") do
    ARTICLES[word] = true
end

-- The names to look for: trimmed, each once, the longest first. With each name:
-- - a small first letter also as a capital, and a capital article also small;
-- - what follows its article, when that is two words or more ("senior vice president" of
--   "The senior vice president": the text may say "a senior vice president").
local function variants(names)
    local out, seen = {}, {}
    local function add(name)
        if name ~= "" and not seen[name] then
            seen[name] = true
            out[#out + 1] = name
        end
    end
    local function withCapital(name)
        add(name)
        local first = name:byte(1)
        if first and first >= 97 and first <= 122 then add(name:sub(1, 1):upper() .. name:sub(2)) end
    end
    if type(names) ~= "table" then return out end
    for _i, name in ipairs(names) do
        if type(name) == "string" then
            name = name:gsub("^%s+", ""):gsub("%s+$", "")
            withCapital(name)
            local article, rest = name:match("^(%a+)%s+(.+)$")
            if not article then article, rest = name:match("^(%a+)['\226\128\153]+(.+)$"), nil end
            local elided = article and rest == nil and (article:lower() == "l" or article:lower() == "un")
            if article and (ARTICLES[article:lower()] or elided) then
                local first = name:byte(1)
                if first >= 65 and first <= 90 then add(name:sub(1, 1):lower() .. name:sub(2)) end
                if rest and rest:find("%S%s+%S") then withCapital(rest) end
            end
        end
    end
    table.sort(out, function(a, b) return #a > #b end)
    return out
end

function ReplayMentions.count(text, names)
    if type(text) ~= "string" or text == "" then return 0 end
    local taken = {} -- the stretches counted so far, { first byte, last byte }, in order
    for _i, name in ipairs(variants(names)) do
        local need_before, need_after = spaced(name:byte(1)), spaced(name:byte(leadBefore(name, #name)))
        -- This name's whole-word matches clear of the stretches taken, in order; both lists
        -- are walked once, side by side, then made one
        local found = {}
        local from, at = 1, 1
        while true do
            local s, e = text:find(name, from, true)
            if not s then break end
            local whole = true
            if need_before and s > 1 and wordAt(text, leadBefore(text, s - 1)) then whole = false end
            if whole and need_after and wordAt(text, e + 1) then whole = false end
            if whole then
                while taken[at] and taken[at][2] < s do at = at + 1 end
                if not (taken[at] and taken[at][1] <= e) then found[#found + 1] = { s, e } end
                from = e + 1
            else
                -- Not a whole word here: the next try starts a byte on, as the name may
                -- begin again inside this stretch ("xA A A" has "A A" from its fourth byte)
                from = s + 1
            end
        end
        if #found > 0 then
            local merged, i, j = {}, 1, 1
            while taken[i] or found[j] do
                if not found[j] or (taken[i] and taken[i][1] < found[j][1]) then
                    merged[#merged + 1] = taken[i]
                    i = i + 1
                else
                    merged[#merged + 1] = found[j]
                    j = j + 1
                end
            end
            taken = merged
        end
    end
    return #taken
end

function ReplayMentions.of(xray, text)
    local out = {}
    if type(xray) ~= "table" or type(text) ~= "string" then return out end
    for _i, section in ipairs(ReplayMentions.SECTIONS) do
        local list = xray[section]
        if type(list) == "table" then
            local counts = {}
            for _j, entry in ipairs(list) do
                if type(entry) == "table" and type(entry.name) == "string" and entry.name ~= "" then
                    local names = { entry.name }
                    if type(entry.aliases) == "table" then
                        for _k, alias in ipairs(entry.aliases) do names[#names + 1] = alias end
                    end
                    local ok, n = pcall(ReplayMentions.count, text, names)
                    -- At least one: an entry is in the X-Ray because the text has it, under
                    -- its name or not ("Adams's boss at the bank" is "my boss" there)
                    if ok then counts[entry.name] = math.max(1, n) end
                end
            end
            out[section] = counts
        end
    end
    return out
end

return ReplayMentions
