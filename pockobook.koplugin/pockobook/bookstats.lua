--[[--
PocKoBook: how a book has been read, for the Book info screen (bookinfo.lua): the numbers
of KOReader's reading statistics for the open book.

They come from KOReader's own Statistics plugin (ui.statistics) and its database
(settings/statistics.sqlite3), which is only read here. For each page shown long enough the
plugin keeps a row: the page, when, and for how many seconds (page_stat_data; the view
page_stat has the same rescaled to the book's pages as they are now). From those:

- reading: all the seconds, added up (the plugin's "Total time spent on this book");
- pages: how many different pages have been read (its "Pages read");
- started: the first row's time, and the days since;
- days: on how many days the book was read (its "Days reading this book");
- sessions: KOReader doesn't keep sittings, so they're told apart here, as the user asked
  after a look at how others do it (SimpleUI and Reading Insights: a pause of ten minutes;
  the CrossInk firmware: each opening of the book, with a least time read). The rows in the
  order of time; a new session at each opening of the book, and wherever more than
  SESSION_GAP passes between the end of one page and the start of the next; a session is
  counted only if SESSION_MIN was read in it, so that opening the book for a look isn't
  one. Their average is over the counted ones.
  KOReader's database doesn't say when a book was opened: the plugin writes each opening
  down in the book's own settings (BookStats.opened, from main.lua as the book's settings
  are read, which is before its first page is timed), but for KOReader reloading the book
  by itself (after a change of font or a turn of the screen: BookStats.reloading). What was
  read before this was written has no openings: there, the pauses alone;
- pages a minute: from the plugin's average time a page, the one its estimates use;
- left, and the day the book would be finished: as the plugin's own "Estimated reading time
  left" and "Estimated finish date": the pages still to read at its average time a page,
  and that time at the pace of the days the book was read on.

Before reading, the plugin is asked to write down what it still holds in memory (its
insertDB, as its own statistics screen does first).

Nothing here when the Statistics plugin is off or the book isn't in its database yet: the
Book info screen is then as it was without these.
]]

local logger = require("logger")

local BookStats = {}

-- More than this between two pages read is another session (seconds)
BookStats.SESSION_GAP = 10 * 60
-- A session with less than this read in it isn't counted (seconds)
BookStats.SESSION_MIN = 3 * 60
-- The book's openings, a list of times, are kept under this name in its settings
BookStats.OPENINGS = "pockobook_openings"

-- The file KOReader is about to reload by itself, if any
local reloading

--- KOReader is about to close this book and open it again by itself (its
--- PreserveCurrentSession): that isn't an opening.
function BookStats.reloading(ui)
    reloading = ui and ui.document and ui.document.file or nil
end

--- A book is being opened (settings: its own, as ReadSettings hands them): the time is
--- written down among its openings.
function BookStats.opened(ui, settings)
    local file = ui and ui.document and ui.document.file
    local reloaded = reloading ~= nil and reloading == file
    reloading = nil
    if reloaded or not settings then return end
    local ok, err = pcall(function()
        local list = settings:readSetting(BookStats.OPENINGS)
        if type(list) ~= "table" then list = {} end
        list[#list + 1] = os.time()
        settings:saveSetting(BookStats.OPENINGS, list)
    end)
    if not ok then logger.warn("PocKoBook: the book's opening wasn't written down:", err) end
end

--- The sessions a list of { start, duration } in the order of time makes, with the times
--- the book was opened at (or none): how many, and the seconds read in them all.
function BookStats.sessions(rows, openings)
    local opened = {}
    for _i, time in ipairs(type(openings) == "table" and openings or {}) do
        if type(time) == "number" then opened[#opened + 1] = time end
    end
    table.sort(opened)
    local next_opening = 1 -- the first one no page has come after yet
    local count, seconds = 0, 0
    local last_end, length = nil, 0
    local function close()
        if length >= BookStats.SESSION_MIN then count, seconds = count + 1, seconds + length end
    end
    for _i, row in ipairs(rows) do
        local reopened = false
        while opened[next_opening] and opened[next_opening] <= row[1] do
            next_opening, reopened = next_opening + 1, true
        end
        if last_end and (reopened or row[1] - last_end > BookStats.SESSION_GAP) then
            close()
            length = 0
        end
        length = length + row[2]
        last_end = math.max(last_end or 0, row[1] + row[2])
    end
    close()
    return count, seconds
end

--- The open book's numbers, or nil when there are none to give:
--- { sessions, pages, reading (seconds), session_average (seconds, or nil), started (a time), days_since,
---   days (read on), pages_per_minute (or nil), left (seconds, or nil), finish (a time, or nil),
---   finished (true once read) }
function BookStats.get(ui)
    local stats = ui and ui.statistics
    if type(stats) ~= "table" or not (stats.settings and stats.settings.is_enabled) then return nil end
    local ok, result = pcall(function()
        if stats.insertDB then stats:insertDB() end
        local id = tonumber(stats.id_curr_book)
        if not id then return nil end
        local path = require("datastorage"):getSettingsDir() .. "/statistics.sqlite3"
        local conn = require("lua-ljsqlite3/init").open(path, "ro")
        local read_ok, data = pcall(function()
            local reading, pages, first = conn:rowexec(string.format(
                "SELECT sum(duration), count(DISTINCT page), min(start_time) FROM page_stat WHERE id_book = %d;", id))
            local days = conn:rowexec(string.format([[
                SELECT count(*) FROM (
                    SELECT strftime('%%Y-%%m-%%d', start_time, 'unixepoch', 'localtime') AS dates
                    FROM page_stat WHERE id_book = %d GROUP BY dates
                );]], id))
            local rows = {}
            local stmt = conn:prepare(string.format(
                "SELECT start_time, duration FROM page_stat_data WHERE id_book = %d ORDER BY start_time;", id))
            local row = stmt:step()
            while row do
                rows[#rows + 1] = { tonumber(row[1]), tonumber(row[2]) }
                row = stmt:step()
            end
            stmt:close()
            return { reading = tonumber(reading) or 0, pages = tonumber(pages) or 0, first = tonumber(first),
                days = tonumber(days) or 0, rows = rows }
        end)
        conn:close()
        if not read_ok then error(data, 0) end
        if not data.first or data.reading <= 0 then return nil end -- nothing read yet

        local now = os.time()
        local sessions, in_sessions = BookStats.sessions(data.rows,
            ui.doc_settings and ui.doc_settings:readSetting(BookStats.OPENINGS))
        local out = {
            sessions = sessions,
            pages = data.pages,
            reading = data.reading,
            session_average = sessions > 0 and in_sessions / sessions or nil,
            started = data.first,
            days_since = math.max(0, math.floor((now - data.first) / 86400)),
            days = math.max(1, data.days),
        }
        -- What's left, as the plugin's own estimates
        local page = ui:getCurrentPage()
        local total = ui.document:getPageCount()
        if ui.document.hasHiddenFlows and ui.document:hasHiddenFlows() then
            local flow = ui.document:getPageFlow(page)
            page, total = ui.document:getPageNumberInFlow(page), ui.document:getTotalPagesInFlow(flow)
        end
        local summary = ui.doc_settings and ui.doc_settings:readSetting("summary")
        out.finished = (type(summary) == "table" and summary.status == "complete") or page >= total
        local average = tonumber(stats.avg_time)
        if average and average == average and average > 0 then out.pages_per_minute = 60 / average end
        if not out.finished and average and average == average and average > 0 then
            local left = (total - page) * average
            local _pages, capped = stats:getPageTimeTotalStats(id)
            capped = tonumber(capped) or 0
            if left > 0 then
                out.left = left
                if capped > 0 then
                    local days_to_read = math.ceil(left / (capped / out.days))
                    out.finish = now + days_to_read * 86400
                end
            end
        end
        return out
    end)
    if not ok then
        logger.warn("PocKoBook: the book's statistics weren't read:", result)
        return nil
    end
    return result
end

--- A length of time as the firmware's short ones: "3h 13m", "1m".
function BookStats.duration(seconds)
    local minutes = math.floor((seconds or 0) / 60 + 0.5)
    if minutes >= 60 then return string.format("%dh %dm", math.floor(minutes / 60), minutes % 60) end
    return string.format("%dm", minutes)
end

return BookStats
