--[[--
The notes of every book, for the app "Quotes" (quotesscreen.lua): what KOReader keeps of
each book's highlights and notes, read from the books' own settings files, with no book
opened.

KOReader writes a book's settings (its "sidecar", metadata.<type>.lua) when the book goes
behind or closes; among them `annotations`, a list with for each one its text, its note,
its chapter, its page (`pageno`, and `page`: the place in the book), where it starts and
ends (`pos0`, `pos1`), how it's drawn (`drawer`: a highlight has one, a page bookmark
hasn't) and when it was made (`datetime`, "2026-12-07 22:16:50"). The book's title and
author are in the same file (`doc_props`), and its path (`doc_path`).

The books looked at are those of KOReader's history and every settings file under
KOReader's own folder for them (a book taken out of the history keeps its notes). A note
here is an annotation with a drawer; page bookmarks aren't listed.

Deleting a note (the app's own; the rest is changed in KOReader):
- of a book that isn't open in KOReader: the note is taken out of the book's settings
  file, written again as KOReader writes it (its own code: a copy of the file as it was is
  left beside it, ".old", and the new one put in its place whole);
- of the book that is open in KOReader, which may be running behind the app: KOReader has
  the notes in its memory and writes the file itself, so the file isn't touched. The
  deletion is written down as a request (settings/pockobook-quotes-richieste.lua) and
  KOReader does it when it next comes to the front (quotesreader.lua); meanwhile the note
  isn't listed. A request KOReader never got to (it was closed first) is done on the file
  the next time the notes are read (settle).

Which book is open: KOReader's side writes its path in a file in /tmp as a book opens and
takes it away as it closes (quotesreader.lua); it counts only while KOReader's own start
script is still running (/tmp/koreader.pid).

A note is known by when it was made and where it is (QuotesDb.same).

env is what this reads and writes through, so that it can be tried off the reader
(prove/prova-quotes.lua): history, a list of book files; sidecar(file), the path of a
book's settings file or nil; sidecars(), the paths of every settings file under KOReader's
folder; read(path), a settings file as a table or nil; write(path, data), true if written;
exists(file); open_book(), the book open in a running KOReader or nil; requests(), the
list of requests; save_requests(list); words(), the words of KOReader's vocabulary, each
{ word, highlight, prev_context, next_context, time, title }; delete_words(list of words),
true if done. QuotesDb.env() is the reader's.

The vocabulary (KOReader's Vocabulary builder, settings/vocabulary_builder.sqlite3) keeps
for each word the title of the book it was first looked up in, when, and the words around
it; not its page, nor its definition. Its words are listed among their book's notes.
]]

local logger = require("logger")

local QuotesDb = {}

-- KOReader's side notes the open book here, and the app the note to go to
QuotesDb.OPEN_MARK = "/tmp/pockobook-libro-aperto"
QuotesDb.GOTO = "/tmp/pockobook-quotes-vai"
-- The deletions asked of KOReader, in its settings folder
QuotesDb.REQUESTS = "pockobook-quotes-richieste.lua"

local function text(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- Where a note starts or ends, as far as it tells two notes apart: its place as text (in a
-- book in pages it's a table, other each time the file is read: the page tells there)
local function place(pos)
    return type(pos) == "string" and pos or nil
end

--- Whether two notes are the same one: made at the same moment, at the same place.
function QuotesDb.same(a, b)
    return a.datetime == b.datetime and a.page == b.page and a.word == b.word
        and place(a.pos0) == place(b.pos0) and place(a.pos1) == place(b.pos1)
end

--- What a note is known by, for a request: { file, datetime, page, pos0, pos1 }.
function QuotesDb.key(file, item)
    return { file = file, datetime = item.datetime, page = item.page, pos0 = place(item.pos0), pos1 = place(item.pos1) }
end

--- Whether a note has the text looked for, in what was highlighted, in its comment or, a
--- word of the vocabulary, in its sentence. query: in small letters already; lower(text):
--- a text in small letters.
function QuotesDb.matches(item, query, lower)
    for _i, field in ipairs{ "text", "note", "sentence" } do
        local value = item[field]
        if type(value) == "string" and lower(value):find(query, 1, true) then return true end
    end
    return false
end

-- Where a note is in a list, or nil
local function indexOf(list, item)
    for i, other in ipairs(list) do
        if type(other) == "table" and QuotesDb.same(other, item) then return i end
    end
end

-- A word of KOReader's vocabulary as a note of its book, to be listed, looked for and
-- deleted with the notes: the word on its row's line, and under it the sentence it was
-- looked up in, as KOReader kept it (some words before and after; the word as the book
-- has it, where that isn't the dictionary's form)
-- Whether a text starts, or ends, with a letter or a digit: ASCII's, or a character of two
-- bytes from U+00C0 on (accented Latin, Greek, Cyrillic...), which leaves out the quotes,
-- dashes and dots of three bytes
local function startsWithLetter(s)
    local first = s:byte(1)
    return first ~= nil and (s:find("^%w") ~= nil or (first >= 0xC3 and first <= 0xDF))
end

local function endsWithLetter(s)
    if s:find("%w$") then return true end
    -- The last character's first byte, before its continuation bytes
    local i = #s
    while i > 1 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    local first = s:byte(i)
    return first ~= nil and first >= 0xC3 and first <= 0xDF
end

local function wordNote(word)
    local shown = text(word.highlight) or word.word
    -- What came before and after it, their runs of spaces and line breaks made one space
    -- (the no-break space too, which a book's empty lines are made of)
    local before = (word.prev_context or ""):gsub("\194\160", " "):gsub("%s+", " "):gsub("^ ", "")
    local after = (word.next_context or ""):gsub("\194\160", " "):gsub("%s+", " "):gsub(" $", "")
    -- A word that ends its line in the book (an item of a list, a heading) has what follows
    -- right against it in what KOReader keeps, the line break lost: a whole word with a
    -- letter against it has lost one, and gets a space (seen on the reader, 2026-12-10:
    -- "Pension fundsPolitical parties")
    if startsWithLetter(after) then after = " " .. after end
    if endsWithLetter(before) then before = before .. " " end
    local note = {
        vocab = true,
        word = word.word,
        text = word.word,
        datetime = os.date("%Y-%m-%d %H:%M:%S", tonumber(word.time) or 0),
    }
    if before ~= "" or after ~= "" then
        -- The sentence in its three parts, for the word to be picked out in it, and whole
        note.before, note.shown, note.after = "… " .. before, shown, after .. " …"
        note.sentence = note.before .. shown .. note.after
    end
    return note
end

-- A book's file's name without its type, as KOReader titles a book that has no title
local function fileTitle(file)
    local name = file:match("([^/]+)$") or file
    return (name:gsub("%.[^.]*$", ""))
end

-- When the last of some notes was made or changed, "" for none
local function latestOf(notes)
    local latest = ""
    for _i, item in ipairs(notes) do
        local when = text(item.datetime_updated) or text(item.datetime)
        if when and when > latest then latest = when end
    end
    return latest
end

-- How far into a book its settings say it's been read, from 0 to 1: all of it if marked as
-- finished; nil for a book KOReader has no place in yet
local function percentOf(data)
    local summary = type(data.summary) == "table" and data.summary or {}
    if summary.status == "complete" then return 1 end
    local percent = tonumber(data.percent_finished)
    return percent and math.max(0, math.min(1, percent)) or nil
end

-- A book from its settings: its notes, less those asked to be deleted, and the words of
-- the vocabulary looked up in it (words: by book title; a book's are taken from there);
-- nil with neither
local function bookOf(env, file, path, data, requests, words)
    local notes = {}
    for _i, item in ipairs(type(data.annotations) == "table" and data.annotations or {}) do
        if type(item) == "table" and item.drawer ~= nil then
            local asked = false
            for _j, request in ipairs(requests) do
                if request.file == file and QuotesDb.same(request, item) then asked = true end
            end
            if not asked then
                -- The page as a number, or none to show: a book in pages has it as its
                -- place too
                item.pageno = tonumber(item.pageno) or tonumber(item.page)
                notes[#notes + 1] = item
            end
        end
    end
    local props = type(data.doc_props) == "table" and data.doc_props or {}
    -- The vocabulary knows a book by the title KOReader shows for it
    local shown_title = text(props.title) or fileTitle(file)
    for _i, word in ipairs(words[shown_title] or {}) do notes[#notes + 1] = word end
    words[shown_title] = nil
    if #notes == 0 then return nil end
    return {
        key = file,
        file = file,
        sidecar = path,
        title = text(props.title) or file:match("([^/]+)$") or file,
        authors = ((text(props.authors) or ""):gsub("\n", ", ")),
        notes = notes,
        latest = latestOf(notes),
        exists = env.exists(file) == true,
        md5 = text(data.partial_md5_checksum),
        percent = percentOf(data),
    }
end

--- Every book with notes: a list of { key (what the book is known by), file, sidecar,
--- title, authors, notes, latest (when its last note was made or changed), exists (the
--- book's file is there), md5 (its file's checksum, KOReader's), percent (how far it's been
--- read, 0 to 1, or nil) }. Among a book's notes are the words of KOReader's vocabulary
--- looked up in it (vocab = true: word, text, datetime, and with the words around it kept:
--- sentence, and its parts before, shown, the word as the book has it, and after). A title of the
--- vocabulary's that is no known book's is listed too, with its words and no file.
function QuotesDb.load(env)
    QuotesDb.settle(env)
    local requests = env.requests() or {}
    local words, titles = {}, {}
    local read, list = pcall(function() return env.words and env.words() or {} end)
    if not read then logger.warn("PocKoBook quotes: the vocabulary wasn't read:", list) end
    for _i, word in ipairs(read and type(list) == "table" and list or {}) do
        if type(word) == "table" and text(word.word) then
            local title = text(word.title) or ""
            if not words[title] then
                words[title] = {}
                titles[#titles + 1] = title
            end
            table.insert(words[title], wordNote(word))
        end
    end
    local books, seen = {}, {}
    local function take(file, path)
        if not path or seen[path] then return end
        seen[path] = true
        local data = env.read(path)
        if type(data) ~= "table" then return end
        file = file or text(data.doc_path)
        -- (a book found by its settings file too, under another spelling of its path)
        if not file or seen[file] then return end
        seen[file] = true
        local book = bookOf(env, file, path, data, requests, words)
        if book then books[#books + 1] = book end
    end
    for _i, file in ipairs(env.history or {}) do
        local ok, path = pcall(env.sidecar, file)
        if ok then take(file, path) end
    end
    for _i, path in ipairs(env.sidecars and env.sidecars() or {}) do take(nil, path) end
    -- The vocabulary's words whose book wasn't found
    for _i, title in ipairs(titles) do
        local left = words[title]
        if left then
            books[#books + 1] = {
                key = "title:" .. title,
                title = title ~= "" and title or "?",
                authors = "",
                notes = left,
                latest = latestOf(left),
                exists = false,
            }
        end
    end
    return books
end

-- Notes taken out of a book's settings file, written once; true if the file was written
-- without them, or had none of them any more
local function deleteFromFile(env, path, items)
    local data = env.read(path)
    if type(data) ~= "table" or type(data.annotations) ~= "table" then return false end
    local found = false
    for _i, item in ipairs(items) do
        local index = indexOf(data.annotations, item)
        if index then
            table.remove(data.annotations, index)
            found = true
        end
    end
    if not found then return true end
    return env.write(path, data) == true
end

--- The requests KOReader never got to, for books that aren't open in it: done on the
--- books' files. Those of the open book stay, for KOReader.
function QuotesDb.settle(env)
    local requests = env.requests() or {}
    if #requests == 0 then return end
    local open = env.open_book()
    local left, by_file, files = {}, {}, {}
    for _i, request in ipairs(requests) do
        if type(request) == "table" and text(request.file) then
            if request.file == open then
                left[#left + 1] = request
            else
                if not by_file[request.file] then
                    by_file[request.file] = {}
                    files[#files + 1] = request.file
                end
                table.insert(by_file[request.file], request)
            end
        end
    end
    for _i, file in ipairs(files) do
        local ok, path = pcall(env.sidecar, file)
        -- A book whose settings are gone has no note left to delete
        local done = not (ok and path) or deleteFromFile(env, path, by_file[file])
        if not done then
            for _j, request in ipairs(by_file[file]) do left[#left + 1] = request end
        end
    end
    if #left ~= #requests then env.save_requests(left) end
end

--- Deletes notes of a book (one of load's; items: a list of its notes). Returns "deleted"
--- (the book's file was written without them), "asked" (the book is open in KOReader,
--- which will do it), or false if it couldn't be. The vocabulary's words among them are
--- deleted from KOReader's vocabulary, whatever book is open.
function QuotesDb.delete(env, book, items)
    -- The vocabulary's words among them: taken out of KOReader's vocabulary
    local notes, vocab = {}, {}
    for _i, item in ipairs(items) do
        if item.vocab then vocab[#vocab + 1] = item.word else notes[#notes + 1] = item end
    end
    if #vocab > 0 then
        local ok, done = pcall(env.delete_words, vocab)
        if not (ok and done) then
            logger.warn("PocKoBook quotes: the words weren't deleted:", ok and "the vocabulary wasn't written" or done)
            return false
        end
    end
    items = notes
    if #items == 0 then return "deleted" end
    if env.open_book() == book.file then
        local requests = env.requests() or {}
        for _i, item in ipairs(items) do requests[#requests + 1] = QuotesDb.key(book.file, item) end
        if not env.save_requests(requests) then return false end
        return "asked"
    end
    local ok, done = pcall(deleteFromFile, env, book.sidecar, items)
    if not (ok and done) then
        logger.warn("PocKoBook quotes: the notes weren't deleted:", ok and "the file wasn't written" or done)
        return false
    end
    return "deleted"
end

--- The note to go to, for KOReader's side (quotesreader.lua): the book's file, and the
--- note's place with what it is (a number in a book in pages), as three lines of text.
function QuotesDb.writeGoto(file, page)
    local out = io.open(QuotesDb.GOTO, "w")
    if not out then return false end
    out:write(file, "\n", type(page), "\n", tostring(page), "\n")
    out:close()
    return true
end

--- What writeGoto wrote: the file and the place; nil without one.
function QuotesDb.readGoto()
    local f = io.open(QuotesDb.GOTO, "r")
    if not f then return nil end
    local file, kind, page = f:read("*l"), f:read("*l"), f:read("*l")
    f:close()
    if not (text(file) and text(page)) then return nil end
    if kind == "number" then page = tonumber(page) end
    return file, page
end

-- A file as a Lua table, or nil
local function readTable(path)
    local ok, data = pcall(dofile, path)
    return ok and type(data) == "table" and data or nil
end

--- The requests file's path, for KOReader's side too.
function QuotesDb.requestsPath()
    return require("datastorage"):getSettingsDir() .. "/" .. QuotesDb.REQUESTS
end

--- The requests, read from their file, and written to it (taken away when there are
--- none): the reader's env's, and KOReader's side's.
function QuotesDb.readRequests()
    local data = readTable(QuotesDb.requestsPath())
    return data and type(data.requests) == "table" and data.requests or {}
end

function QuotesDb.writeRequests(list)
    local path = QuotesDb.requestsPath()
    if #list == 0 then
        os.remove(path)
        os.remove(path .. ".old")
        return true
    end
    local ok, err = pcall(function()
        local settings = require("luasettings"):extend{ file = path }
        settings.data = { requests = list }
        settings:flush()
    end)
    if not ok then logger.warn("PocKoBook quotes: the requests weren't written:", err) end
    return ok
end

--- The file of the book KOReader shows with a title (the vocabulary and the lookups know a
--- book by that alone), among those of the history and of KOReader's own settings folder;
--- nil if none of them is there.
function QuotesDb.fileOfTitle(env, title)
    if not text(title) then return nil end
    local function titled(file, path)
        local data = path and env.read(path)
        if type(data) ~= "table" then return nil end
        file = file or text(data.doc_path)
        local props = type(data.doc_props) == "table" and data.doc_props or {}
        if file and (text(props.title) or fileTitle(file)) == title and env.exists(file) then return file end
    end
    for _i, file in ipairs(env.history or {}) do
        local ok, path = pcall(env.sidecar, file)
        local found = ok and titled(file, path)
        if found then return found end
    end
    for _i, path in ipairs(env.sidecars and env.sidecars() or {}) do
        local found = titled(nil, path)
        if found then return found end
    end
end

--- What load and delete go through on the reader.
function QuotesDb.env()
    local DataStorage = require("datastorage")
    local DocSettings = require("docsettings")
    local lfs = require("libs/libkoreader-lfs")

    local vocabulary = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    local history = {}
    -- KOReader's history, read from its file each time (as statsdb.lua does)
    for _i, item in ipairs(readTable(DataStorage:getDataDir() .. "/history.lua") or {}) do
        if type(item) == "table" and type(item.file) == "string" then history[#history + 1] = item.file end
    end

    return {
        history = history,
        sidecar = function(file) return DocSettings:findSidecarFile(file) end,
        -- Every settings file under KOReader's own folder for them
        sidecars = function()
            local found = {}
            local function walk(dir, depth)
                if depth > 12 or lfs.attributes(dir, "mode") ~= "directory" then return end
                for name in lfs.dir(dir) do
                    if name ~= "." and name ~= ".." then
                        local path = dir .. "/" .. name
                        local mode = lfs.attributes(path, "mode")
                        if mode == "directory" then
                            walk(path, depth + 1)
                        elseif mode == "file" and name:match("^metadata%..+%.lua$") then
                            found[#found + 1] = path
                        end
                    end
                end
            end
            pcall(walk, DataStorage:getDocSettingsDir(), 0)
            return found
        end,
        -- Read as a plain file, never through KOReader's own opening of it (statsdb.lua)
        read = readTable,
        -- Written as KOReader writes it: a copy of the file as it was left beside it, the
        -- new one put in its place whole
        write = function(path, data)
            local ok, err = pcall(function()
                local settings = require("luasettings"):extend{ file = path }
                settings.data = data
                settings:flush()
            end)
            if not ok then logger.warn("PocKoBook quotes: a book's settings weren't written:", err) end
            return ok
        end,
        exists = function(file) return lfs.attributes(file, "mode") == "file" end,
        -- The book KOReader has open, while KOReader's start script is running
        open_book = function()
            local pid_file = io.open("/tmp/koreader.pid", "r")
            if not pid_file then return nil end
            local pid = pid_file:read("*l")
            pid_file:close()
            if not (pid and pid:match("^%d+$") and lfs.attributes("/proc/" .. pid, "mode") == "directory") then
                return nil
            end
            local mark = io.open(QuotesDb.OPEN_MARK, "r")
            if not mark then return nil end
            local file = mark:read("*l")
            mark:close()
            return text(file)
        end,
        requests = QuotesDb.readRequests,
        save_requests = QuotesDb.writeRequests,
        -- KOReader's vocabulary (its Vocabulary builder's database): the words, each with
        -- the title of the book it was looked up in; read only, and never made
        words = function()
            if lfs.attributes(vocabulary, "mode") ~= "file" then return {} end
            local conn = require("lua-ljsqlite3/init").open(vocabulary, "ro")
            -- KOReader may be writing to it this moment: waited for, not given up on
            pcall(conn.set_busy_timeout, conn, 3000)
            local ok, columns, count = pcall(conn.exec, conn, [[
                SELECT v.word, v.highlight, v.prev_context, v.next_context, v.create_time, t.name
                FROM vocabulary v LEFT JOIN title t ON t.id = v.title_id
                ORDER BY v.create_time;]])
            conn:close()
            if not ok then error(columns, 0) end
            local list = {}
            for i = 1, tonumber(count) or 0 do
                local time = columns[5][i]
                list[i] = {
                    word = columns[1][i], highlight = columns[2][i],
                    prev_context = columns[3][i], next_context = columns[4][i],
                    time = type(time) == "cdata" and tonumber(time) or time,
                    title = columns[6][i],
                }
            end
            return list
        end,
        -- Words taken out of it, as its own Remove does
        delete_words = function(list) return require("pockobook/vocabulary").delete(list) end,
    }
end

return QuotesDb
