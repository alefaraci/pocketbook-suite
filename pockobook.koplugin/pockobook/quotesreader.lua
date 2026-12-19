--[[--
KOReader's side of the app "Quotes" (quotesscreen.lua, quotesdb.lua), which runs beside
KOReader and lists every book's notes from the books' settings files.

- Which book is open: its path is written in a file in /tmp as it opens and taken away as
  it closes. KOReader has that book's notes in its memory and writes them itself, so the
  app leaves that book's file alone.
- The notes of the open book that the app was asked to delete meanwhile are written down
  as requests: they are deleted here, KOReader's own way, as KOReader comes back in front,
  as a book opens, and before one closes.
- The note the app asks to be shown: the app leaves the book's path and the note's place
  in a file and has the firmware open the book. Once the book is up (or, if it was open
  already, as KOReader comes back in front) the place is gone to, the place read until
  then kept in KOReader's way back.

Called by main.lua; nothing here may stop a book from opening or closing.
]]

local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local QuotesDb = require("pockobook/quotesdb")

local QuotesReader = {}

-- A note to go to that no book came for isn't kept longer than this (seconds)
local STALE = 120

local function fileOf(ui)
    return ui and ui.document and ui.document.file
end

-- The deletions asked of this book's notes: done, the others' left
local function deleteAsked(ui)
    local file = fileOf(ui)
    if not (file and ui.annotation and ui.highlight) then return end
    local requests = QuotesDb.readRequests()
    if #requests == 0 then return end
    local left = {}
    for _i, request in ipairs(requests) do
        if type(request) == "table" and request.file == file then
            -- A note that isn't there any more, or was changed since, has nothing to delete
            for index, item in ipairs(ui.annotation.annotations or {}) do
                if QuotesDb.same(item, request) then
                    ui.highlight:deleteHighlight(index)
                    break
                end
            end
        else
            left[#left + 1] = request
        end
    end
    if #left ~= #requests then QuotesDb.writeRequests(left) end
end

-- The note asked to be shown, if it's this book's: gone to
local function goToAsked(ui)
    local file, page = QuotesDb.readGoto()
    if not file then return end
    if file ~= fileOf(ui) or not ui.bookmark then
        local at = lfs.attributes(QuotesDb.GOTO, "modification")
        if not at or os.time() - at > STALE then os.remove(QuotesDb.GOTO) end
        return
    end
    os.remove(QuotesDb.GOTO)
    if ui.link then ui.link:addCurrentLocationToStack() end
    -- No marker: KOReader's (a black box at the line, a second) isn't the firmware's
    ui.bookmark:gotoBookmark(page)
end

local function try(what, fn, ui)
    local ok, err = pcall(fn, ui)
    if not ok then logger.warn("PocKoBook quotes:", what, "failed:", err) end
end

--- A book is up (main.lua's onReaderReady).
function QuotesReader.opened(ui)
    local file = fileOf(ui)
    if not file then return end
    local mark = io.open(QuotesDb.OPEN_MARK, "w")
    if mark then
        mark:write(file, "\n")
        mark:close()
    end
    try("deleting the notes asked", deleteAsked, ui)
    -- Once the book has gone to the page it was left on
    UIManager:nextTick(function()
        if fileOf(ui) == file then try("going to the note asked", goToAsked, ui) end
    end)
end

--- KOReader is back in front with a book open (main.lua's onResume).
function QuotesReader.resumed(ui)
    try("deleting the notes asked", deleteAsked, ui)
    try("going to the note asked", goToAsked, ui)
end

--- The book is closing (main.lua's onCloseDocument, before its settings are saved).
function QuotesReader.closed(ui)
    try("deleting the notes asked", deleteAsked, ui)
    os.remove(QuotesDb.OPEN_MARK)
end

return QuotesReader
