--[[--
PocKoBook: every book's reading statistics, for the statistics' pages (statsscreen.lua):
what KOReader's Statistics plugin has in its database (settings/statistics.sqlite3, only
read but for StatsDb.erase), with what each book's own settings say of it.

StatsDb.load(env) gives { books, rows }:

- books: the books with something read, the last one opened first, as the PocketBook's
  home screen has them. Each: id, title, authors, pages, md5 (the database's own); reading
  (seconds), read_pages (different pages), first (when the first page was read), days (read
  on), last_read, opened (when it was last opened: KOReader's history has that, and the
  plugin's own list of openings; never earlier than last_read); capped_time and capped_pages
  (the same with a page's time capped, as KOReader's own estimates have it); rows, its
  { start, duration } in the order of time; and from its settings, where they are found:
  file (only if it's still there), percent (0 to 1), status, openings (the plugin's list
  of when it was opened, for the sessions: bookstats.lua), finished and finished_at.
- rows: all those books' rows together, in the order of time.

or { error = "off" } with KOReader's statistics off, "empty" with nothing read yet,
"unreadable" when the database can't be read (logged).

The database knows a book by its title, authors and a checksum of the file, not by where
the file is. So the books of KOReader's history are asked for their settings, which keep
that checksum: a book of the database found that way has its file and settings. One that
isn't (renamed, moved, deleted, dropped from the history) is still counted and listed, with
no file. KOReader's own guide (under its help folder) is left out of everything.

A book is finished when its status says so in KOReader ("complete"), or it is at its last
page; when: the day the status was set, or else when it was last read. That is noted once,
by the file's checksum (env.finished, a table from checksum to time; env.remember and
env.forget keep it): KOReader moves the status' day at every change of it, and a finished
book deleted from the reader has no settings left to say it was. A noted book stays
finished, on the day first noted, until its own settings say it's being read again. (The
need for such a note was seen in Simple UI and Aleph, which keep one.)

A book the user took out of the list (env.hidden, a table from StatsDb.key(book) to when;
kept by the screen, and dropped through env.unhide) is given with hidden = true: the totals
count it, the list leaves it out. Opened or read again after that moment, it is back.

StatsDb.erase(env, book) deletes what was read of a book (the user, 2026-12-17): its rows, and
the sums KOReader keeps beside the book's title. The title's own row stays, as that of a book
opened and not read yet: KOReader may have the book open behind the app, with that row's
number in its memory, and goes on writing under it. (KOReader writes what it has in memory as
it leaves the screen, so nothing from before comes back.)

A row from before 2015 is from a reader whose clock was at zero, and one later than now
(env.now, or the clock's) from one that was ahead: counted nowhere.

The database is given three seconds if KOReader is writing to it just then.

env is what this reads through, so that it can be tried off the reader
(prove/prova-statsdb.lua): query(sql) giving a list of rows, each a list of values;
enabled, max_sec (KOReader's statistics settings); history, a list of files;
settings(file) giving a book's settings as a table, or nil; exists(file);
excluded(file); write(sql), running statements all together or none; opened(file), when the history says it was last opened, if it does;
close(), if the database is to be closed after. StatsDb.env() is the reader's.
]]

local logger = require("logger")

local StatsDb = {}

-- The books' own, then what was read of each as bookstats.lua counts it for the open one
-- (the view page_stat has the rows rescaled to the book's pages as they are now), the same
-- with each page's time capped (KOReader's STATISTICS_SQL_BOOK_CAPPED_TOTALS_QUERY, for
-- every book at once), and the rows as they were written.
-- (+start_time, in the two that read the view: the plus keeps SQLite from using the index
-- on start_time there. With it, it walked the view's table of numbers, a thousand rows,
-- and searched the index for each: a second for ten thousand rows on a desk computer,
-- against a few thousandths of one, for the same sums. Found by the review, 2026-12-09.)
local BOOKS = "SELECT id, title, authors, pages, md5 FROM book;"
local READ = [[
SELECT id_book, sum(duration), count(DISTINCT page), min(start_time),
       count(DISTINCT strftime('%Y-%m-%d', start_time, 'unixepoch', 'localtime'))
FROM page_stat WHERE +start_time >= SINCE AND +start_time <= UNTIL GROUP BY id_book;]]
local CAPPED = [[
SELECT id_book, count(*), sum(durations)
FROM (SELECT id_book, min(sum(duration), MAX_SEC) AS durations FROM page_stat
      WHERE +start_time >= SINCE AND +start_time <= UNTIL GROUP BY id_book, page)
GROUP BY id_book;]]
local ROWS = "SELECT id_book, start_time, duration FROM page_stat_data WHERE start_time >= SINCE AND start_time <= UNTIL ORDER BY start_time;"

-- Rows from before this are from a clock that was at zero; rows later than now from one
-- that was ahead
local SINCE = os.time{ year = 2015, month = 1, day = 1, hour = 0 }
local function since(sql, now)
    return (sql:gsub("SINCE", tostring(SINCE)):gsub("UNTIL", tostring(math.floor(now))))
end

local function text(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- What the books of the history say of themselves, by the file's checksum
local function settingsByChecksum(env)
    local found = {}
    for _i, file in ipairs(env.history or {}) do
        local ok, settings = pcall(env.settings, file)
        local md5 = ok and type(settings) == "table" and text(settings.partial_md5_checksum)
        if md5 and not found[md5] then
            found[md5] = { file = file, settings = settings, excluded = env.excluded(file) == true }
        end
    end
    return found
end

-- The midnight of a day written as "2026-12-02" (KOReader's summary.modified)
local function dayOf(date)
    local y, m, d = tostring(date or ""):match("^(%d+)-(%d+)-(%d+)")
    if not y then return nil end
    return os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0, min = 0, sec = 0 }
end

-- A book taken out of the list: marked, or back if it was opened or read since
local function markHidden(env, book)
    local key = StatsDb.key(book)
    local at = type(env.hidden) == "table" and tonumber(env.hidden[key])
    if not at then return end
    if book.opened <= at then
        book.hidden = true
    elseif env.unhide then
        env.unhide(key)
    end
end

--- What a book of the database is known by in the note of those taken out of the list.
function StatsDb.key(book)
    return tostring(book.id) .. ":" .. (book.md5 or "")
end

local function read(env)
    local known = settingsByChecksum(env)
    local now = tonumber(env.now) or os.time()
    local by_id = {}
    for _i, row in ipairs(env.query(BOOKS)) do
        local md5 = text(row[5])
        local own = md5 and known[md5]
        if not (own and own.excluded) then
            local book = {
                id = tonumber(row[1]), title = text(row[2]) or "", authors = text(row[3]) or "",
                pages = tonumber(row[4]) or 0, md5 = md5,
                reading = 0, read_pages = 0, days = 0, capped_time = 0, capped_pages = 0, rows = {},
                finished = false, has_settings = own ~= nil,
            }
            if own then
                local settings = own.settings
                if env.exists(own.file) then book.file = own.file end
                book.percent = tonumber(settings.percent_finished)
                local summary = type(settings.summary) == "table" and settings.summary or {}
                book.status = text(summary.status)
                book.openings = type(settings.pockobook_openings) == "table" and settings.pockobook_openings or nil
                -- When it was last opened: the history's time, or the last of the plugin's own
                book.opened = env.opened and tonumber(env.opened(own.file)) or nil
                for _j, time in ipairs(book.openings or {}) do
                    if type(time) == "number" and time > (book.opened or 0) then book.opened = time end
                end
                if book.status == "complete" then
                    book.finished, book.finished_on = true, dayOf(summary.modified)
                elseif book.percent and book.percent >= 1 then
                    book.finished = true
                end
            end
            if book.id then by_id[book.id] = book end
        end
    end

    for _i, row in ipairs(env.query(since(READ, now))) do
        local book = by_id[tonumber(row[1])]
        if book then
            book.reading, book.read_pages = tonumber(row[2]) or 0, tonumber(row[3]) or 0
            book.first, book.days = tonumber(row[4]), tonumber(row[5]) or 0
        end
    end
    local capped = since(CAPPED, now):gsub("MAX_SEC", tostring(math.floor(tonumber(env.max_sec) or 120)))
    for _i, row in ipairs(env.query(capped)) do
        local book = by_id[tonumber(row[1])]
        if book then book.capped_pages, book.capped_time = tonumber(row[2]) or 0, tonumber(row[3]) or 0 end
    end
    local rows = {}
    for _i, row in ipairs(env.query(since(ROWS, now))) do
        local book = by_id[tonumber(row[1])]
        local start, duration = tonumber(row[2]), tonumber(row[3])
        if book and start and duration then
            local pair = { start, duration }
            book.rows[#book.rows + 1] = pair
            rows[#rows + 1] = pair
            book.last_read = start
        end
    end

    local books = {}
    for _id, book in pairs(by_id) do
        if #book.rows == 0 and book.has_settings and book.file and book.opened then
            -- Opened in KOReader, no page of it counted yet (KOReader counts a page after
            -- five seconds on it and writes it down when it leaves the screen): it shows
            -- among the books at once, by when it was opened, and is counted nowhere
            book.unread, book.finished, book.finished_on, book.has_settings = true, false, nil, nil
            books[#books + 1] = book
            markHidden(env, book)
        elseif #book.rows > 0 and book.first then
            if book.finished then book.finished_at = book.finished_on or book.last_read end
            book.finished_on = nil
            -- The note of when it was finished: kept, made, or dropped (see the top)
            local noted = book.md5 and type(env.finished) == "table" and tonumber(env.finished[book.md5])
            if book.has_settings then
                if book.finished and noted then
                    book.finished_at = noted
                elseif book.finished and book.md5 and env.remember then
                    env.remember(book.md5, book.finished_at)
                elseif noted and env.forget then
                    env.forget(book.md5)
                end
            elseif noted then
                book.finished, book.finished_at = true, noted
            end
            book.has_settings = nil
            book.opened = math.max(book.opened or 0, book.last_read)
            books[#books + 1] = book
            markHidden(env, book)
        end
    end
    if #books == 0 then return { error = "empty" } end
    table.sort(books, function(a, b)
        if a.opened ~= b.opened then return a.opened > b.opened end
        return a.id > b.id
    end)
    return { books = books, rows = rows }
end

--- Every book's statistics: { books, rows }, or { error = "off" | "empty" | "unreadable" }.
function StatsDb.load(env)
    if not env.enabled then
        if env.close then pcall(env.close) end
        return { error = "off" }
    end
    local ok, result = pcall(read, env)
    if env.close then pcall(env.close) end
    if not ok then
        logger.warn("PocKoBook stats: the statistics weren't read:", result)
        return { error = "unreadable" }
    end
    return result
end

--- Deletes what was read of a book (one of load's). True if done.
function StatsDb.erase(env, book)
    local id = math.floor(tonumber(book.id))
    local ok, err = pcall(env.write, string.format([[
DELETE FROM page_stat_data WHERE id_book = %d;
UPDATE book SET total_read_time = 0, total_read_pages = 0 WHERE id = %d;]], id, id))
    if env.close then pcall(env.close) end
    if not ok then logger.warn("PocKoBook stats: a book's statistics weren't deleted:", err) end
    return ok
end

--- What load reads through on the reader: KOReader's database, history and book settings.
function StatsDb.env()
    local DataStorage = require("datastorage")
    local DocSettings = require("docsettings")
    local lfs = require("libs/libkoreader-lfs")
    local settings = rawget(_G, "G_reader_settings") and G_reader_settings:readSetting("statistics") or {}

    local history, opened = {}, {}
    -- KOReader's history, read from its file each time, never through KOReader's own module:
    -- that reads it once a start (the app stays running for days) and may write it again
    -- (found by the review of the app, 2026-12-09)
    local hist_ok, list = pcall(dofile, DataStorage:getDataDir() .. "/history.lua")
    for _i, item in ipairs(hist_ok and type(list) == "table" and list or {}) do
        if type(item.file) == "string" then
            history[#history + 1] = item.file
            opened[item.file] = tonumber(item.time)
        end
    end

    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    local conn
    return {
        enabled = settings.is_enabled == true,
        max_sec = settings.max_sec,
        history = history,
        query = function(sql)
            if not conn then
                if lfs.attributes(path, "mode") ~= "file" then return {} end
                conn = require("lua-ljsqlite3/init").open(path, "ro")
                -- KOReader may be writing to it this moment: waited for, not given up on
                pcall(conn.set_busy_timeout, conn, 3000)
            end
            -- Columns of values, turned into rows
            local columns, count = conn:exec(sql)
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
        end,
        write = function(sql)
            if lfs.attributes(path, "mode") ~= "file" then return end
            local out = require("lua-ljsqlite3/init").open(path, "rw")
            local ok, err = pcall(function()
                pcall(out.set_busy_timeout, out, 3000)
                out:exec("BEGIN IMMEDIATE;")
                out:exec(sql)
                out:exec("COMMIT;")
            end)
            -- (closed before its COMMIT, nothing of it is done)
            out:close()
            if not ok then error(err, 0) end
        end,
        close = function()
            if conn then conn:close() end
            conn = nil
        end,
        settings = function(file)
            -- Read as a plain file, never through KOReader's own opening of it, which deletes
            -- a file it finds empty: KOReader empties and writes it as it leaves the screen,
            -- which is just when the app reads (the same review). One caught half written is
            -- left alone: the book is as one with no settings, until the next reading
            local path = DocSettings:findSidecarFile(file)
            if not path then return nil end
            local read, data = pcall(dofile, path)
            return read and type(data) == "table" and data or nil
        end,
        exists = function(file) return lfs.attributes(file, "mode") == "file" end,
        opened = function(file) return opened[file] end,
        excluded = function(file) return file:find("/koreader/help/", 1, true) ~= nil end,
    }
end

return StatsDb
