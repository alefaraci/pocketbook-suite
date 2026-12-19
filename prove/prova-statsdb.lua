-- PocKoBook: the reading of all the books' statistics (pockobook/statsdb.lua), tried off the
-- reader on a made-up database with KOReader's tables, through the sqlite3 command.
-- From the repository's root:   TZ=Europe/Rome luajit prove/prova-statsdb.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
local StatsDb = require("pockobook/statsdb")

local function T(y, m, d, h, mi)
    return os.time{ year = y, month = m, day = d, hour = h or 0, min = mi or 0, sec = 0 }
end
local function quoted(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

local db = os.tmpname()
local function sqlite(sql, readonly)
    -- (-list with a tab between the values: -tabs puts quotes around a value with a space)
    local pipe = io.popen("sqlite3 -list -separator '\t' " .. (readonly and "-readonly " or "") .. quoted(db)
        .. " " .. quoted(sql) .. " 2>&1")
    local out = pipe:read("*a")
    local ok = pipe:close()
    return out, ok
end

-- KOReader's tables and view (plugins/statistics.koplugin), as on the reader
sqlite([[
CREATE TABLE book (id integer PRIMARY KEY autoincrement, title text, authors text, notes integer,
    last_open integer, highlights integer, pages integer, series text, language text, md5 text,
    total_read_time integer, total_read_pages integer);
CREATE TABLE page_stat_data (id_book integer, page integer NOT NULL DEFAULT 0,
    start_time integer NOT NULL DEFAULT 0, duration integer NOT NULL DEFAULT 0,
    total_pages integer NOT NULL DEFAULT 0, UNIQUE (id_book, page, start_time));
CREATE TABLE numbers (number INTEGER PRIMARY KEY);
WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 1000) INSERT INTO numbers SELECT x FROM n;
CREATE VIEW page_stat AS
    SELECT id_book, first_page + idx - 1 AS page, start_time, duration / (last_page - first_page + 1) AS duration
    FROM (
        SELECT id_book, page, total_pages, pages, start_time, duration,
            ((page - 1) * pages) / total_pages + 1 AS first_page,
            max(((page - 1) * pages) / total_pages + 1, (page * pages) / total_pages) AS last_page,
            idx
        FROM page_stat_data
        JOIN book ON book.id = id_book
        JOIN (SELECT number as idx FROM numbers) AS N ON idx <= (last_page - first_page + 1)
    );
]])

local function fill()
    sqlite(string.format([[
INSERT INTO book (id, title, authors, pages, md5) VALUES
    (1, 'Libro A', 'Autore A', 100, 'aa'), (2, 'Libro B', 'Autore B', 50, 'bb'),
    (3, 'Libro C', 'Autore C', 10, 'cc'), (4, 'KOReader Quickstart Guide', NULL, 8, 'gg'),
    (5, 'Mai letto', NULL, 30, 'ee'), (6, 'Libro F', 'Autore F', 20, 'ff');
INSERT INTO page_stat_data (id_book, page, start_time, duration, total_pages) VALUES
    (1, 1, %d, 100, 100), (1, 2, %d, 200, 100), (1, 5, 1000, 500, 100), (1, 6, 4102444800, 700, 100),
    (2, 50, %d, 300, 50),
    (3, 3, %d, 150, 10), (3, 3, %d, 100, 10),
    (4, 1, %d, 11, 8),
    (6, 20, %d, 60, 20);
]], T(2026, 12, 5, 10, 0), T(2026, 12, 6, 10, 0), T(2026, 11, 30, 9, 0), T(2026, 12, 7, 8, 0), T(2026, 12, 7, 9, 0),
    T(2026, 12, 1, 1, 0), T(2026, 11, 1, 12, 0)))
end

-- What each book's own settings say (KOReader's metadata files)
local SETTINGS = {
    ["/lib/a.epub"] = { partial_md5_checksum = "aa", percent_finished = 0.5, summary = { status = "reading" },
        pockobook_openings = { 123 } },
    ["/lib/b.epub"] = { partial_md5_checksum = "bb", percent_finished = 0.9,
        summary = { status = "complete", modified = "2026-12-02" } },
    ["/x/koreader/help/q.html"] = { partial_md5_checksum = "gg", percent_finished = 1 },
    ["/lib/f.epub"] = { partial_md5_checksum = "ff", percent_finished = 1 },
    ["/lib/new.epub"] = {}, -- in the history, never opened far enough to have a checksum
}
local function env()
    return {
        query = function(sql)
            local out, ok = sqlite(sql, true)
            if not ok then error(out) end
            local rows = {}
            for line in out:gmatch("[^\n]+") do
                local row = {}
                for value in (line .. "\t"):gmatch("(.-)\t") do row[#row + 1] = value end
                rows[#rows + 1] = row
            end
            return rows
        end,
        enabled = true,
        max_sec = 120,
        history = { "/lib/a.epub", "/lib/b.epub", "/x/koreader/help/q.html", "/lib/f.epub", "/lib/new.epub", "/lib/gone.epub" },
        settings = function(file) return SETTINGS[file] end,
        exists = function(file) return file ~= "/lib/f.epub" end,
        -- When KOReader's history says each was last opened: B today, without reading on
        opened = function(file) return file == "/lib/b.epub" and T(2026, 12, 8, 12, 0) or nil end,
        excluded = function(file) return file:find("/koreader/help/", 1, true) ~= nil end,
    }
end

-- An empty database: no books read yet
assert(StatsDb.load(env()).error == "empty", "nothing read yet")

fill()
local data = StatsDb.load(env())
assert(data.error == nil, "read")
local books = data.books
assert(#books == 4, "A, B, C and F: not the guide, not the book never read")
assert(books[1].md5 == "bb" and books[2].md5 == "cc" and books[3].md5 == "aa" and books[4].md5 == "ff",
    "the last one opened first, as the home screen has them: B was opened today, though read last in November")
assert(books[1].opened == T(2026, 12, 8, 12, 0) and books[2].opened == books[2].last_read, "opened: the later of the two")

local a, b, c, f = books[3], books[1], books[2], books[4]
assert(a.title == "Libro A" and a.authors == "Autore A" and a.pages == 100 and a.id == 1, "the book's own")
assert(a.file == "/lib/a.epub" and a.percent == 0.5 and a.status == "reading" and a.finished == false, "A is being read")
assert(a.finished_at == nil and a.openings[1] == 123, "A's openings come with it")
assert(a.reading == 300 and a.read_pages == 2 and a.days == 2, "A's numbers")
assert(a.first == T(2026, 12, 5, 10, 0) and a.last_read == T(2026, 12, 6, 10, 0), "A's first and last")
assert(#a.rows == 2 and a.rows[1][1] == a.first and a.rows[2][2] == 200, "A's rows, in the order of time")

assert(b.finished == true and b.finished_at == T(2026, 12, 2, 0, 0), "B was marked finished on the 2nd")

-- A book of the statistics with no file to be found (review focus 2)
assert(c.file == nil and c.percent == nil and c.finished == false, "C has no file: still listed")
assert(c.reading == 250 and c.read_pages == 1, "C read one page twice")
assert(c.capped_time == 120 and c.capped_pages == 1, "a page's time capped as KOReader caps it")
assert(c.authors == "Autore C", "C's author")

-- A book whose file is gone but whose settings are still there
assert(f.file == nil and f.finished == true and f.finished_at == f.last_read, "F reached its last page, when last read")

for _i, book in ipairs(books) do
    assert(book.capped_time <= book.reading, "capped is never more")
end

-- A row from when the reader's clock was at zero (1970) is counted nowhere: A's numbers
-- above are without it, and so are the rows below

-- Finished books are written down once, by the file's checksum (env.finished, remember,
-- forget), so that one whose file and settings are gone later is still counted, on the day
-- it was finished
local noted, forgotten = {}, {}
local keeping = env()
keeping.finished = { cc = T(2026, 10, 1, 0, 0), aa = T(2026, 9, 9, 0, 0), bb = T(2026, 11, 30, 0, 0) }
keeping.remember = function(md5, time) noted[md5] = time end
keeping.forget = function(md5) forgotten[md5] = true end
local kept = StatsDb.load(keeping)
local by = {}
for _i, book in ipairs(kept.books) do by[book.md5] = book end
assert(by.cc.finished == true and by.cc.finished_at == T(2026, 10, 1, 0, 0), "C has no settings left: the note says it was finished, and when")
assert(by.bb.finished_at == T(2026, 11, 30, 0, 0) and noted.bb == nil, "B's day is the one first noted, not a later change of its status")
assert(by.aa.finished == false and forgotten.aa == true, "A's settings say it is being read again: the note goes")
assert(noted.ff == by.ff.last_read and noted.cc == nil, "F is noted now, as finished when last read")
noted = {}
local first = env()
first.remember = function(md5, time) noted[md5] = time end
StatsDb.load(first)
assert(noted.bb == T(2026, 12, 2, 0, 0) and noted.aa == nil and noted.cc == nil, "with nothing noted yet, the finished ones are")

-- All the counted books' rows, in the order of time, the guide's not among them
assert(#data.rows == 6, "six rows")
local sum, last = 0, 0
for _i, row in ipairs(data.rows) do
    assert(row[1] >= last, "in the order of time")
    last = row[1]
    sum = sum + row[2]
end
assert(sum == 100 + 200 + 300 + 150 + 100 + 60, "the guide's seconds aren't counted")

-- A book opened in KOReader with no page counted yet (KOReader counts a page after five
-- seconds on it, and writes it when it leaves the screen): listed all the same, by when it
-- was opened, so that it shows at once; counted nowhere, and not as finished
SETTINGS["/lib/e.epub"] = { partial_md5_checksum = "ee", percent_finished = 1, summary = { status = "complete" } }
local opening = env()
opening.history[#opening.history + 1] = "/lib/e.epub"
opening.opened = function(file) return file == "/lib/e.epub" and T(2026, 12, 9, 8, 0) or nil end
local noted_unread = {}
opening.remember = function(md5, time) noted_unread[md5] = time or true end
local with_new = StatsDb.load(opening)
assert(#with_new.books == 5 and with_new.books[1].md5 == "ee", "the book just opened comes first")
local e = with_new.books[1]
assert(e.unread == true and e.reading == 0 and #e.rows == 0 and e.last_read == nil, "nothing read of it yet")
assert(e.file == "/lib/e.epub" and e.opened == T(2026, 12, 9, 8, 0), "its file and when it was opened")
assert(e.finished == false and e.finished_at == nil and noted_unread.ee == nil, "not counted as finished, nor noted")
assert(#with_new.rows == 6, "the rows are the read books'")
SETTINGS["/lib/e.epub"] = nil
assert(#StatsDb.load(env()).books == 4, "never opened: not listed")

-- Books taken out of the list: marked, still counted; back once opened or read again
local taking = env()
taking.hidden = { ["2:bb"] = T(2026, 12, 8, 12, 0), ["3:cc"] = T(2026, 12, 7, 8, 30), ["9:zz"] = 1 }
local back = {}
taking.unhide = function(key) back[#back + 1] = key end
local taken = {}
local out = StatsDb.load(taking)
for _i, book in ipairs(out.books) do taken[book.md5] = book.hidden or false end
assert(taken.bb == true and taken.aa == false and taken.cc == false, "B is out; C was read after it was taken out")
assert(#back == 1 and back[1] == "3:cc" and StatsDb.key(out.books[1]) == "2:bb", "C's note goes")
assert(#out.rows == 6 and #out.books == 4, "the totals still have them all")

-- What was read of a book deleted (StatsDb.erase), everything else as it was; a database
-- that can't be written says so
local erasing = env()
erasing.write = function(sql)
    local said, ok = sqlite("BEGIN IMMEDIATE;" .. sql .. "COMMIT;")
    assert(ok and said == "", said)
end
sqlite("UPDATE book SET total_read_time = 300, total_read_pages = 2;")
assert(StatsDb.erase(erasing, { id = 1, md5 = "aa" }) == true)
local after = StatsDb.load(env())
assert(#after.books == 4 and #after.rows == 4, "A's rows are gone, the others' aren't")
assert(sqlite("SELECT total_read_time, total_read_pages FROM book WHERE id IN (1, 2) ORDER BY id;", true) == "0\t0\n300\t2\n",
    "A's title stays, with nothing read; B's sums aren't touched")
local reopened = env()
reopened.opened = function(file) return file == "/lib/a.epub" and T(2026, 12, 9, 8, 0) or nil end
local first_again = StatsDb.load(reopened).books[1]
assert(first_again.md5 == "aa" and first_again.unread and first_again.reading == 0, "as a book opened and not read yet")
erasing.write = function() error("locked") end
assert(StatsDb.erase(erasing, { id = 2 }) == false)

-- Statistics off in KOReader; a database that can't be read (review focus 3)
local off = env()
off.enabled = false
assert(StatsDb.load(off).error == "off", "statistics off")
local broken = env()
broken.query = function() error("database is locked") end
local ok, result = pcall(StatsDb.load, broken)
assert(ok and result.error == "unreadable", "an unreadable database is told, not thrown")
local closed = false
local closing = env()
closing.close = function() closed = true end
StatsDb.load(closing)
assert(closed, "the database is closed after reading")

os.remove(db)
print("ok")
