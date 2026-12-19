--[[--
PocKoBook: the PocketBook's library told which book is being read in KOReader and where,
and KOReader told where the PocketBook's own reader left a book.

The home screen's books (the last one opened, large at the left, and the others after it,
each with a bar of how far it's read) come from the firmware's library database,
system/explorer-3/explorer-3.db: each book's row in books_settings has the time it was last
opened (opentime), how far it's been read (cpage of npage, completed), and the place the
firmware's own reader left it at (position, with the time, position_ts). The firmware's
reader keeps them; for a book opened in KOReader the firmware only wrote the time, when the
book was tapped in the home screen, and on 2026-12-08 it stopped doing that too (why wasn't
found), so the home screen went on showing the book of the night before. KOReader's
progress it never had.

Here KOReader writes them itself, as the pocketbooksync plugin does
(github.com/ckilb/pocketbooksync.koplugin, which this follows):
- as a book opens, and whenever KOReader goes behind (the home screen, the system's panel,
  sleep): the time, now, and the page;
- a second after a page is turned: the page. The home screen reads the database as it
  comes to the front, before KOReader hears it has gone behind: written only then, the
  bar was a step late (user, 2026-12-08);
- whenever KOReader saves the book's settings (going behind, and every so often), and as a
  book closes: the page, and the place in the firmware reader's own form (readerpos.lua),
  so that reader opens the book where KOReader left it. As a book closes the time isn't
  written, so that the book opened after it, in the same second, is the later of the two.

And as a book opens, the other way: if the row's place isn't the one KOReader last saw
there, the firmware's reader has read on, and KOReader goes to that place (the page it was
on is kept, to go back to). The place last seen is kept in the book's own settings
("pockobook_library_position"). A book KOReader has read and never compared keeps
KOReader's place the first time. The place is found from the firmware's form
(readerpos.lua), or failing that from its page counts.

The heart (favorite_sync, on the user's say, 2026-12-08): the book's row has the library's
favourite mark too (favorite, with the time it changed, favorite_ts), and KOReader has its
own favorites collection, the one the Book info screen's heart puts the book in. The two
are made the same (HomeSync.favorite) as a book opens, as KOReader comes back to the front
and when the heart is tapped: whichever changed since they were last compared is taken (the
mark as it then was is kept in the book's settings, "pockobook_library_favorite"); the
first time, a heart on either side stays. Only the open book's.

Read (finished_sync, on the user's say, 2026-12-09): the row's completed says the book is
marked as read in the library, and KOReader has its own "finished" status in the book's
settings. KOReader's goes to the library with the page (a finished book, or one on its
last page, is completed). The other way (HomeSync.finished), as a book opens and as
KOReader comes back to the front: if the library's mark isn't the one last seen there
("pockobook_library_completed", kept up at each write of it too), it was changed in the
library, and KOReader's status follows it, finished or being read again; the first time,
a book finished on either side is finished on both.

Unlike that plugin's, the row is updated, not replaced: its other columns stay. A book
with no row yet gets one. A book the library hasn't
(outside the folders it scans) is left alone. The place is only written for an EPUB, in
the form the row already has, or the firmware's usual one.

The page is the page of the book's pages; with KOReader's hidden flows on, the page in
the book's main flow, of the pages in it, and a page of another flow (a footnotes file read
apart) updates the time alone. As the firmware has it, the first
page is written as 0, which shows no progress bar, and a book is completed on its last page
or when KOReader has it as finished.

The database is opened for each write and closed after it, waiting a second at most if the
firmware is writing; nothing is written twice for the same page, and a book the library
hasn't isn't looked up again at each page; anything that fails is logged and nothing else
happens, and after three failures in a row nothing is tried again until KOReader restarts.
Only on a PocketBook, and only with the database there.

This row is the one thing PocKoBook writes under system/ besides fonts (CLAUDE.md), on the
user's say (2026-12-08).
]]

local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local ReaderPos = require("pockobook/readerpos")

local HomeSync = {}

-- The firmware's library database
HomeSync.DB = "/mnt/ext1/system/explorer-3/explorer-3.db"
-- How long to wait for the firmware to finish a write of its own (milliseconds)
HomeSync.BUSY_MS = 1000
-- After this many failures in a row, no more tries
HomeSync.MAX_FAILURES = 3
-- How long after a page is turned its number is written (seconds): not at each of several
-- turned in a row
HomeSync.PAGE_DELAY = 1
-- What the firmware's reader puts before an EPUB's place
HomeSync.PREFIX = "pbr:/webkit?##"
-- The book's setting with the row's place as KOReader last wrote or saw it
HomeSync.SEEN = "pockobook_library_position"
-- The book's setting with the row's favourite mark as it was when last compared
HomeSync.FAVORITE_SEEN = "pockobook_library_favorite"
-- The book's setting with the row's read mark as last seen there, or written
HomeSync.COMPLETED_SEEN = "pockobook_library_completed"

local failures = 0
-- What was last written, not to write it again: the file, its page, its xpointer; or
-- that the library hasn't the file (absent)
local written = {}

--- The name of the PocketBook's current profile, or nil for the default one.
function HomeSync.profileName()
    local ok, name = pcall(function()
        local ffi = require("ffi")
        local profile = require("ffi/inkview").GetCurrentProfile()
        return profile ~= nil and ffi.string(profile) or nil
    end)
    return ok and name or nil
end

--- Where the book is, as the firmware counts: the page, the pages and whether it's
--- completed (1 or 0); nothing for a page outside the main flow, or with nothing to count.
function HomeSync.progress(ui)
    local document = ui.document
    local page = ui:getCurrentPage()
    if type(page) ~= "number" then return nil end
    -- The flows' own counts only with hidden flows on, as KOReader itself asks for them:
    -- without, it doesn't count them again when the book is laid out anew (a change of font
    -- size), and the old count of pages would have made the book completed before its end
    local pages, number = document:getPageCount(), page
    if document.hasHiddenFlows and document:hasHiddenFlows() then
        if document:getPageFlow(page) ~= 0 then return nil end
        pages, number = document:getTotalPagesInFlow(0), document:getPageNumberInFlow(page)
    end
    if type(pages) ~= "number" or type(number) ~= "number" or pages < 1 then return nil end
    number = math.max(1, math.min(pages, number))
    local summary = ui.doc_settings and ui.doc_settings:readSetting("summary")
    local completed = (type(summary) == "table" and summary.status == "complete") or number == pages
    return number == 1 and 0 or number, pages, completed and 1 or 0
end

-- Whether the book has a place the firmware's reader could take: an EPUB KOReader lays out
local function hasPlace(ui, file)
    return ui.rolling ~= nil and file:lower():match("%.epub$") ~= nil
end

-- Whether there's a database to write, here and now
local function available()
    return failures < HomeSync.MAX_FAILURES and Device:isPocketBook()
        and require("libs/libkoreader-lfs").attributes(HomeSync.DB, "mode") == "file"
end

-- The database opened, the book's row looked up, and work(run, book, profile, row) called:
-- run(sql, values) runs a statement and gives its first row; row is the book's
-- { position = } or nil when it has none. Closed after it, whatever happens
local function withBook(file, work)
    local folder, name = file:match("^(.*)/([^/]+)$")
    if not folder then return "no folder" end
    local conn = require("lua-ljsqlite3/init").open(HomeSync.DB, "rw")
    local ok, result, extra = pcall(function()
        conn:set_busy_timeout(HomeSync.BUSY_MS)
        local function run(sql, values)
            local stmt = conn:prepare(sql)
            local done, row = pcall(function() return stmt:reset():bind(unpack(values)):step() end)
            stmt:close()
            if not done then error(row, 0) end
            return row
        end
        local found = run([[SELECT f.book_id FROM files f JOIN folders d ON d.id = f.folder_id
            WHERE d.name = ? AND f.filename = ? LIMIT 1]], { folder, name })
        if not found then return "not in the library" end
        local book = tonumber(found[1])
        local profile = 1
        local profile_name = HomeSync.profileName()
        if profile_name then
            local p = run("SELECT id FROM profiles WHERE name = ? LIMIT 1", { profile_name })
            if p then profile = tonumber(p[1]) end
        end
        local settings = run([[SELECT 1, position, cpage, npage, favorite, completed FROM books_settings
            WHERE bookid = ? AND profileid = ? LIMIT 1]], { book, profile })
        local row = settings and { position = settings[2], cpage = tonumber(settings[3]), npage = tonumber(settings[4]),
            favorite = tonumber(settings[5]), completed = tonumber(settings[6]) }
        return work(run, book, profile, row)
    end)
    conn:close()
    if not ok then error(result, 0) end
    return result, extra
end

-- Writes the row; gives "written" and the place written, if one was
local function write(file, values_to_set, place)
    return withBook(file, function(run, book, profile, row)
        local columns, values = {}, {}
        for _i, pair in ipairs(values_to_set) do
            columns[#columns + 1] = pair[1]
            values[#values + 1] = pair[2]
        end
        local position
        if place then
            -- In the form the row has, or the firmware's usual one; a row with a place of
            -- some other kind keeps it
            local old = row and row.position
            local prefix = HomeSync.PREFIX
            if type(old) == "string" and old ~= "" then prefix = old:match("^(.-)epubcfi%(") end
            if prefix then
                position = prefix .. "epubcfi(" .. place .. ")"
                columns[#columns + 1] = "position"
                values[#values + 1] = position
                columns[#columns + 1] = "position_ts"
                values[#values + 1] = os.time()
            end
        end
        if #columns == 0 then return "nothing to write" end
        values[#values + 1] = book
        values[#values + 1] = profile
        if row then
            run("UPDATE books_settings SET " .. table.concat(columns, " = ?, ") .. " = ? WHERE bookid = ? AND profileid = ?", values)
        else
            run("INSERT INTO books_settings (" .. table.concat(columns, ", ") .. ", bookid, profileid) VALUES ("
                .. string.rep("?, ", #values - 1) .. "?)", values)
        end
        return "written", position
    end)
end

-- A failure counted and logged
local function failed(err)
    failures = failures + 1
    logger.warn("PocKoBook: the library wasn't told of the book:", err)
    return false
end

--- Writes the open book's row in the library. what.opened: the time it was opened, now;
--- what.progress: its page; what.position: its place, for the firmware's reader. Returns
--- what was done, or false when nothing could be.
function HomeSync.sync(ui, what)
    what = what or {}
    local file = ui and ui.document and ui.document.file
    if type(file) ~= "string" or not available() then return false end
    -- A book the library hasn't: looked up again only when it's next opened or left
    if written.file == file and written.absent and not what.opened then return "not in the library" end

    local ok, result, position = pcall(function()
        local values = {}
        if what.opened then values[#values + 1] = { "opentime", os.time() } end
        local page, pages, completed
        if what.progress then page, pages, completed = HomeSync.progress(ui) end
        local xpointer, place
        if what.position and hasPlace(ui, file) then
            xpointer = ui.document:getXPointer()
        end
        -- The same page, and the same place, as last written: nothing to say
        local same_page = page == nil or (written.file == file and written.page == page and written.pages == pages
            and written.completed == completed)
        local same_place = xpointer == nil or (written.file == file and written.xpointer == xpointer)
        if not what.opened and same_page and same_place then return "nothing new" end
        if page and not same_page then
            values[#values + 1] = { "cpage", page }
            values[#values + 1] = { "npage", pages }
            values[#values + 1] = { "completed", completed }
        end
        if xpointer and not same_place then place = ReaderPos.cfi(ui.document, xpointer) end
        if #values == 0 and not place then
            -- A place that can't be put in the firmware's form isn't worked out again
            if xpointer and written.file == file then written.xpointer = xpointer end
            return "nothing to write"
        end
        local done, at = write(file, values, place)
        if done == "written" then
            if written.file ~= file or written.absent then written = { file = file } end
            if page then written.page, written.pages, written.completed = page, pages, completed end
            -- The read mark as the row now has it, for the next comparing (finished)
            if page and not same_page and ui.doc_settings then
                ui.doc_settings:saveSetting(HomeSync.COMPLETED_SEEN, completed == 1)
            end
            -- The place as tried, written or not (a row with a place of another kind keeps it)
            if xpointer then written.xpointer = xpointer end
        elseif done == "not in the library" then
            written = { file = file, absent = true }
        end
        return done, at
    end)
    if not ok then return failed(result) end
    -- The database answered: the failures in a row are over
    if result == "written" or result == "not in the library" then failures = 0 end
    -- The place as the row now has it, for the next time the book opens (take)
    if position and ui.doc_settings then ui.doc_settings:saveSetting(HomeSync.SEEN, position) end
    if result ~= "written" then logger.dbg("PocKoBook: the library not written:", result, file) end
    return result
end

local pending

--- Nothing left waiting to be written.
function HomeSync.cancel()
    if pending then
        UIManager:unschedule(pending)
        pending = nil
    end
end

--- The page written in a moment, once the pages have stopped turning.
function HomeSync.later(ui)
    HomeSync.cancel()
    pending = function()
        pending = nil
        HomeSync.sync(ui, { progress = true })
    end
    UIManager:scheduleIn(HomeSync.PAGE_DELAY, pending)
end

--- As a book opens: if the firmware's reader has left it at another place since KOReader
--- last looked, KOReader goes there. Returns true if it went.
function HomeSync.take(ui)
    local file = ui and ui.document and ui.document.file
    local settings = ui and ui.doc_settings
    if type(file) ~= "string" or not settings or not hasPlace(ui, file) or not available() then return false end
    local ok, row = pcall(withBook, file, function(_run, _book, _profile, row) return row or {} end)
    if not ok then return failed(row) end
    failures = 0
    if type(row) ~= "table" or type(row.position) ~= "string" or row.position == "" then return false end
    local seen = settings:readSetting(HomeSync.SEEN)
    if seen == row.position then return false end
    settings:saveSetting(HomeSync.SEEN, row.position)
    -- Never compared: a book KOReader has a place of its own in keeps it
    if seen == nil and settings:has("last_xpointer") then return false end

    local went = false
    local done, err = pcall(function()
        local xpointer = row.position:find("epubcfi(", 1, true) and ReaderPos.xpointer(ui.document, row.position)
        local percent = row.cpage and row.npage and row.npage > 0
            and math.max(0, math.min(100, 100 * row.cpage / row.npage))
        if not xpointer and not percent then return end
        if ui.link then ui.link:addCurrentLocationToStack() end
        if xpointer then
            ui:handleEvent(Event:new("GotoXPointer", xpointer))
        else
            ui:handleEvent(Event:new("GotoPercent", percent))
        end
        went = true
        logger.info("PocKoBook: place taken from the PocketBook's reader:", row.position, xpointer or percent)
        require("ui/widget/notification"):notify(_("Position taken from the PocketBook reader"))
    end)
    if not done then logger.warn("PocKoBook: the PocketBook reader's place wasn't taken:", err) end
    return went
end

--- Read: the library's read mark taken into KOReader's status for the open book, if it
--- changed in the library since it was last seen there (see the top). Nothing is written
--- in the library here: the page's next writing takes KOReader's status there. Returns
--- whether the book is now finished in KOReader, or nil when nothing could be compared.
function HomeSync.finished(ui)
    local file = ui and ui.document and ui.document.file
    local settings = ui and ui.doc_settings
    if type(file) ~= "string" or not settings or not available() then return nil end
    local ok, row = pcall(withBook, file, function(_run, _book, _profile, row) return row or {} end)
    if not ok then
        failed(row)
        return nil
    end
    failures = 0
    if type(row) ~= "table" then -- a book the library hasn't
        logger.dbg("PocKoBook: the read mark not compared:", row, file)
        return nil
    end
    local mark = (row.completed or 0) ~= 0
    local summary = settings:readSetting("summary")
    if type(summary) ~= "table" then
        summary = {}
        settings:saveSetting("summary", summary)
    end
    local ours = summary.status == "complete"
    local seen = settings:readSetting(HomeSync.COMPLETED_SEEN)
    local now
    if type(seen) ~= "boolean" then
        now = ours or mark -- never compared: finished on either side stays
    elseif mark ~= seen then
        now = mark -- the library's changed since
    else
        now = ours
    end
    if now ~= ours then
        -- As KOReader's own marking of a book (ReaderStatus:markBook)
        summary.status = now and "complete" or "reading"
        summary.modified = os.date("%Y-%m-%d", os.time())
        pcall(function() require("ui/widget/booklist").setBookInfoCacheProperty(file, "status", summary.status) end)
        logger.info("PocKoBook: the book's status taken from the PocketBook's library:", summary.status, file)
    end
    if seen ~= mark then settings:saveSetting(HomeSync.COMPLETED_SEEN, mark) end
    return now
end

--- The heart: KOReader's favorites and the library's favourite mark made the same for the
--- open book, whichever changed since they were last compared. Returns whether the book
--- is now a favourite, or nil when nothing could be compared.
function HomeSync.favorite(ui)
    local file = ui and ui.document and ui.document.file
    local settings = ui and ui.doc_settings
    if type(file) ~= "string" or not settings or not available() then return nil end
    local ReadCollection = require("readcollection")
    local name = ReadCollection.default_collection_name
    local ours = ReadCollection:isFileInCollection(file, name) and true or false
    local seen = settings:readSetting(HomeSync.FAVORITE_SEEN)
    local ok, final, theirs = pcall(withBook, file, function(run, book, profile, row)
        local mark = row ~= nil and (row.favorite or 0) ~= 0
        local now
        if type(seen) ~= "boolean" then
            now = ours or mark -- never compared: a heart on either side stays
        elseif mark ~= seen then
            now = mark -- the library's changed since
        else
            now = ours
        end
        if now ~= mark then
            local values = { now and 1 or 0, os.time(), book, profile }
            if row then
                run("UPDATE books_settings SET favorite = ?, favorite_ts = ? WHERE bookid = ? AND profileid = ?", values)
            else
                run("INSERT INTO books_settings (favorite, favorite_ts, bookid, profileid) VALUES (?, ?, ?, ?)", values)
            end
        end
        return now, mark
    end)
    if not ok then
        failed(final)
        return nil
    end
    failures = 0
    if type(final) ~= "boolean" then -- a book the library hasn't
        logger.dbg("PocKoBook: the heart not compared:", final, file)
        return nil
    end
    if final ~= ours then
        if final then
            ReadCollection:addItem(file, name)
            ReadCollection:write({ [name] = true })
        else
            ReadCollection:removeItem(file, name)
        end
    end
    if final ~= ours or final ~= theirs then
        logger.info("PocKoBook: the heart made the same in KOReader and the library:", final, file)
    end
    if seen ~= final then settings:saveSetting(HomeSync.FAVORITE_SEEN, final) end
    return final
end

return HomeSync
