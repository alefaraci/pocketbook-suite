--[[--
KOReader's vocabulary (its Vocabulary builder's database, settings/vocabulary_builder.sqlite3)
as the plugin uses it: asked questions, read only (the Dictionary screen, dictscreen.lua;
whether a word is in it, dictlite.lua), and words taken out of it as its own Remove does.
The file is never made here: without it there are no words.
]]

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")

local Vocabulary = {}

-- KOReader may be writing to it this moment: waited for, not given up on (milliseconds)
local PATIENCE = 3000

local function open(mode)
    local path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local conn = require("lua-ljsqlite3/init").open(path, mode)
    pcall(conn.exec, conn, "PRAGMA busy_timeout = " .. PATIENCE .. ";")
    return conn
end

--- The database asked an SQL question: the rows, each a list of values.
function Vocabulary.ask(sql)
    local conn = open("ro")
    if not conn then return {} end
    local ok, columns, count = pcall(conn.exec, conn, sql)
    conn:close()
    if not ok then error(columns, 0) end
    -- Columns of values, turned into rows
    local rows = {}
    for i = 1, tonumber(count) or 0 do
        local row = {}
        for c = 1, #columns do
            local value = columns[c][i]
            row[c] = type(value) == "cdata" and tonumber(value) or value
        end
        rows[i] = row
    end
    return rows
end

--- Whether a word is in it, written just so (as KOReader's own hasWord).
function Vocabulary.has(word)
    if type(word) ~= "string" then return false end
    return #Vocabulary.ask("SELECT 1 FROM vocabulary WHERE word = '" .. word:gsub("'", "''") .. "' LIMIT 1;") > 0
end

--- Words taken out of it. True if done; an error if it couldn't be written.
function Vocabulary.delete(words)
    local conn = open("rw")
    if not conn then return true end
    local ok, err = pcall(function()
        local stmt = conn:prepare("DELETE FROM vocabulary WHERE word = ?;")
        for _i, word in ipairs(words) do stmt:reset():bind(word):step() end
        stmt:close()
    end)
    conn:close()
    if not ok then error(err, 0) end
    return true
end

return Vocabulary
