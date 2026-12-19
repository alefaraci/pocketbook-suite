--[[--
PocKoBook: what the Dictionaries screen lists (dictscreen.lua): the words of KOReader's
vocabulary builder and its dictionary lookup history, each newest first.

Both are KOReader's own records, only read here:

- the history is settings/lookup_history.lua, which KOReader's dictionary appends to at
  every lookup (ReaderDictionary, unless "Enable dictionary lookup history" is off in its
  Dictionary settings): a file of calls, `LookupHistoryEntry{ index = "lookup_history",
  data = { [n] = { word, book_title, time } } }`, one a lookup, which KOReader's LuaData
  runs to put the list together. After an entry is removed or the history cleaned KOReader
  writes the file whole, as one call with every list in a table. It's run here the same
  way, but with nothing else within its reach, so a file that isn't what's expected gives an
  empty list; and not through LuaData itself, which deletes a file it can't read.
- the vocabulary is settings/vocabulary_builder.sqlite3, the Vocabulary builder plugin's
  database: a row a word, with when it was added and the book it came from. Asked through a
  function given here (dictscreen.lua opens the database read-only), so this file needs
  nothing of KOReader's.
]]

local DictLists = {}

local HISTORY = "lookup_history"

local VOCABULARY = [[
SELECT vocabulary.word, title.name, vocabulary.create_time
FROM vocabulary LEFT JOIN title ON title.id = vocabulary.title_id
ORDER BY vocabulary.create_time DESC, vocabulary.word;]]

local function count(t)
    local n = 0
    for _k in pairs(t) do n = n + 1 end
    return n
end

--- The lookups in KOReader's history file, newest first: a list of { word, book, time }.
--- Empty without the file, or with one that can't be read.
function DictLists.history(path)
    local entries = {}
    local env = {
        LookupHistoryEntry = function(t)
            if type(t) ~= "table" then return end
            if t.index == nil then
                -- The file written whole: every list, by its name
                entries = type(t[HISTORY]) == "table" and t[HISTORY] or {}
            elseif t.index == HISTORY then
                if type(t.data) ~= "table" then
                    entries = {} -- the list deleted
                elseif count(t.data) == 1 then
                    for place, lookup in pairs(t.data) do entries[place] = lookup end
                else
                    entries = t.data
                end
            end
        end,
    }
    local chunk = loadfile(path)
    if not chunk then return {} end
    setfenv(chunk, env)
    if not pcall(chunk) then return {} end

    -- In the order of their places, whatever places are missing
    local places = {}
    for place, lookup in pairs(entries) do
        if type(place) == "number" and type(lookup) == "table" and type(lookup.word) == "string" then
            places[#places + 1] = place
        end
    end
    table.sort(places, function(a, b) return a > b end)
    local list = {}
    for i, place in ipairs(places) do
        local lookup = entries[place]
        list[i] = {
            word = lookup.word,
            book = type(lookup.book_title) == "string" and lookup.book_title or nil,
            time = tonumber(lookup.time),
        }
    end
    return list
end

--- The vocabulary builder's words, newest first: a list of { word, book, time }. query:
--- a function that asks its database an SQL question and gives the rows, each a list of
--- values. Empty if it can't answer.
function DictLists.vocabulary(query)
    local ok, rows = pcall(query, VOCABULARY)
    local list = {}
    if not ok or type(rows) ~= "table" then return list end
    for _i, row in ipairs(rows) do
        if type(row[1]) == "string" then
            list[#list + 1] = {
                word = row[1],
                book = type(row[2]) == "string" and row[2] or nil,
                time = tonumber(row[3]),
            }
        end
    end
    return list
end

--- When one of those was looked up or added, as its row says it: to the minute (a lookup)
--- or to the day (a word added); "" if that isn't known.
function DictLists.when(entry, to_the_minute)
    if not entry.time then return "" end
    return os.date(to_the_minute and "%d/%m/%Y %H:%M" or "%d/%m/%Y", entry.time)
end

return DictLists
