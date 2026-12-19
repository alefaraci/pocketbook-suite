--[[--
PocKoBook: the cover flow of the reading statistics' second page (statspagebooks.lua): the
chosen book's cover in the middle, upright, and five covers each side of it turned in
perspective (coverwarp.lua), their outer edges the higher, each behind the one before; the
first book has none at its left.

The look and its proportions are Simple UI's cover deck (its "flow" style), which the user
pointed to on 2026-12-08: the method and the numbers, the code written anew. With the
chosen cover's width as 1 (it is two thirds of its height):

- a side cover's slot is 0.55 wide and 0.92 of the height, its inner edge three quarters
  of its outer (RHO);
- the first one each side shows 0.30 beyond the chosen cover's edge, the rest of it
  behind; the second 0.30 beyond the first, and so on (five a side since 2026-12-09, the
  user's: with 0.30 a step that is as many as the reader's screen is wide; Simple UI's and
  the first version here had two);
- all on one line across the middle, drawn the farther first and the chosen one last;
- every cover is made the chosen cover's shape, two by three, whatever its own, so that
  the turned ones are all alike.

Which books show (slots), which covers are kept in memory (keep) and where each lies
(places, flatSize) are plain sums, tried off the reader (prove/prova-coverflow.lua).

The covers. Each book's is kept as a picture in KOReader's cache folder
(cache/pockobook-copertine/<the file's checksum>.png), the chosen cover's size, made once:

- as the book is opened in the reader (CoverFlow.remember, from main.lua): the document is
  open then, and its cover costs nothing more;
- or, for a book not opened since, when it first shows here: in a process of its own
  (KOReader's runInSubProcess, as its own cover browser does it, and Aleph), which opens the
  book's file, writes the picture and ends. So no second document is ever opened beside
  the one being read, and the page isn't held meanwhile. A book with no cover gets a mark
  (<checksum>.none) so that it isn't asked again; so does one whose making never ended
  (it left its <checksum>.trying behind: the process was stopped for taking too long, or
  fell over), so that one bad file isn't tried again at every return to the page.

Until its picture is there, and for a book with none or whose file isn't found, a cover is
a grey one with the book's title, turned as the others. on_ready is called when pictures
have arrived, for the page to be drawn again. Out of the books kept (keep), pictures are
freed as the flow moves.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local logger = require("logger")

local Draw = require("pockobook/draw")
local SystemNight = require("pockobook/systemnight")
local Theme = require("pockobook/theme")
local W = require("pockobook/statswidgets")
local Warp = require("pockobook/coverwarp")

local dp = Theme.dp

local CoverFlow = {}
CoverFlow.__index = CoverFlow

-- A book with no cover to show
local BLANK = Blitbuffer.gray(0.12)

-- The strip's height as a share of the screen's; the chosen cover is as high, and two
-- thirds as wide. The rest in shares of that width, or of the height (see the top)
local STRIP = 0.28
local SIDE_W, SIDE_H = 0.55, 0.92
local STEP = 0.30
local RHO = 0.75
-- The covers that show each side of the chosen one
local SIDES = 5

-- Looks at the process making covers this often, and gives it this long (seconds)
local JOB_EVERY, JOB_FOR = 0.5, 120

--- books: the books (statsdb.lua's), the last one opened first; index: the chosen one;
--- on_ready(): called when covers that weren't there have been made.
function CoverFlow:new(o)
    o.index = o.index or 1
    o.pictures = {} -- by the book's place in books: { middle, left, right, blank }
    return setmetatable(o, self)
end

--- The strip's height on a screen screen_h high.
function CoverFlow.stripHeight(screen_h)
    return math.floor(screen_h * STRIP + 0.5)
end

--- The chosen cover's width and height in a strip strip_h high.
function CoverFlow.middleSize(strip_h)
    return math.floor(strip_h / 1.5 + 0.5), strip_h
end

--- The books that show with the one at index chosen, of count: a list of { book, offset },
--- offset from -5 (far left) to 5, in the order of the books.
function CoverFlow.slots(index, count)
    local out = {}
    for offset = -SIDES, SIDES do
        local book = index + offset
        if book >= 1 and book <= count then out[#out + 1] = { book = book, offset = offset } end
    end
    return out
end

--- The books whose covers are kept in memory: those that show, and one more each side.
function CoverFlow.keep(index, count)
    local out = {}
    for book = math.max(1, index - SIDES - 1), math.min(count, index + SIDES + 1) do out[book] = true end
    return out
end

--- Where the covers lie in rect, by offset (-5 to 5): the chosen one in the middle, as
--- high as rect; the others' slots each side.
function CoverFlow.places(rect)
    local cw, ch = CoverFlow.middleSize(rect.h)
    local left = rect.x + math.floor(rect.w / 2) - math.floor(cw / 2)
    local out = { [0] = Geom:new{ x = left, y = rect.y, w = cw, h = ch } }
    local sw, sh = math.floor(SIDE_W * cw + 0.5), math.floor(SIDE_H * ch + 0.5)
    local sy = rect.y + math.floor((ch - sh) / 2)
    local step = math.floor(STEP * cw + 0.5)
    for away = 1, SIDES do
        out[away] = Geom:new{ x = left + cw + away * step - sw, y = sy, w = sw, h = sh }
        out[-away] = Geom:new{ x = left - away * step, y = sy, w = sw, h = sh }
    end
    return out
end

--- The size of the flat cover a side slot's turned one is made from: as high as the slot
--- and the cover's own shape, wider than the slot, into which the turning squeezes it.
function CoverFlow.flatSize(slot)
    return math.ceil(slot.h / 1.5), slot.h
end

--- Moves the choice by delta books, no further than the ends. True if it changed.
function CoverFlow:move(delta)
    local index = math.max(1, math.min(#self.books, self.index + delta))
    if index == self.index then return false end
    self.index = index
    self:trim()
    return true
end

function CoverFlow:layout(rect)
    self.rect = rect
    self.spots = CoverFlow.places(rect)
end

-- The covers' pictures, kept ----------------------------------------------------------------

local function cacheDir()
    return require("datastorage"):getDataDir() .. "/cache/pockobook-copertine"
end

local function isFile(path)
    return require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
end

-- Makes a book's cover the chosen cover's size (w by h) and writes it in the cache, or the
-- mark that it has none. document: the open one, when the cover is its own; otherwise the
-- file is opened for it, which is for a process of its own to do. True if a cover was kept.
local function keepCover(md5, file, document, w, h)
    local dir = cacheDir()
    require("util").makePath(dir)
    local cover = require("apps/filemanager/filemanagerbookinfo"):getCoverImage(document, file)
    if not cover then
        local mark = io.open(dir .. "/" .. md5 .. ".none", "w")
        if mark then mark:close() end
        return false
    end
    local picture = require("ui/renderimage"):scaleBlitBuffer(cover, w, h, true)
    -- Written beside its place and moved there whole: a process stopped half way through
    -- leaves no picture cut short. The reader's (the open document's) and the app's each
    -- under a name of its own, should the two make the same book's at once
    local path = dir .. "/" .. md5 .. ".png"
    local making = path .. (document and ".reader.tmp" or ".app.tmp")
    local written = picture:writeToFile(making, "png")
    picture:free()
    if not (written and os.rename(making, path)) then
        os.remove(making)
        return false
    end
    return true
end

--- A book is open in the reader (ui): its cover is kept for the statistics' page, unless
--- it's kept already. From main.lua, a while after the reader is ready.
function CoverFlow.remember(ui)
    local ok, err = pcall(function()
        local md5 = ui.doc_settings and ui.doc_settings:readSetting("partial_md5_checksum")
        if type(md5) ~= "string" or md5 == "" then return end
        local dir = cacheDir()
        if isFile(dir .. "/" .. md5 .. ".png") or isFile(dir .. "/" .. md5 .. ".none") then return end
        local Screen = require("device").screen
        local w, h = CoverFlow.middleSize(CoverFlow.stripHeight(math.max(Screen:getWidth(), Screen:getHeight())))
        keepCover(md5, ui.document.file, ui.document, w, h)
    end)
    if not ok then logger.warn("PocKoBook stats: the open book's cover wasn't kept:", err) end
end

-- A book's kept cover: a picture; false if the book is marked as having none; nil if it
-- hasn't been made yet
local function keptCover(book)
    if not book.md5 then return false end
    local ok, picture = pcall(function()
        local dir = cacheDir()
        if isFile(dir .. "/" .. book.md5 .. ".png") then
            return require("ui/renderimage"):renderImageFile(dir .. "/" .. book.md5 .. ".png", false)
        end
        if isFile(dir .. "/" .. book.md5 .. ".none") then return false end
        return nil
    end)
    if ok then return picture end
    return false
end

-- The one process making covers, whoever asked: { pid, waited, flows }
local job

local function watchJob()
    local UIManager = require("ui/uimanager")
    local FFIUtil = require("ffi/util")
    if not job then return end
    job.waited = job.waited + JOB_EVERY
    local done = FFIUtil.isSubProcessDone(job.pid)
    if not done and job.waited >= JOB_FOR then
        logger.warn("PocKoBook stats: the covers took too long, their process is stopped")
        FFIUtil.terminateSubProcess(job.pid)
        job.waited = -JOB_FOR -- still to be collected once it has ended
    end
    if not done then return UIManager:scheduleIn(JOB_EVERY, watchJob) end
    local flows = job.flows
    job = nil
    for _i, flow in ipairs(flows) do flow:coversMade() end
end

-- Asks for the covers of the books in asking (their places in books) to be made, in a
-- process of its own; coversMade is called when it has ended
function CoverFlow:makeCovers(asking)
    if #asking == 0 or self.freed then return end
    if job then
        -- One at a time: these are asked for again when the running one has ended
        job.flows[#job.flows + 1] = self
        return
    end
    local ok, err = pcall(function()
        local FFIUtil = require("ffi/util")
        local UIManager = require("ui/uimanager")
        local w, h = self.spots[0].w, self.spots[0].h
        local wanted = {}
        for _i, i in ipairs(asking) do
            local book = self.books[i]
            wanted[#wanted + 1] = { md5 = book.md5, file = book.file }
        end
        local dir = cacheDir()
        require("util").makePath(dir)
        local pid = FFIUtil.runInSubProcess(function()
            for _i, want in ipairs(wanted) do
                -- The book being made is noted while it is: found after the process has
                -- ended, the note says its making didn't (coversMade)
                local trying = dir .. "/" .. want.md5 .. ".trying"
                local note = io.open(trying, "w")
                if note then note:close() end
                pcall(keepCover, want.md5, want.file, nil, w, h)
                os.remove(trying)
            end
        end)
        if not pid then error("no process could be started") end
        job = { pid = pid, waited = 0, flows = { self } }
        UIManager:scheduleIn(JOB_EVERY, watchJob)
    end)
    if not ok then logger.warn("PocKoBook stats: the covers weren't asked for:", err) end
end

-- The process making covers has ended: the books still with a blank are looked at again
function CoverFlow:coversMade()
    if self.freed then return end
    local arrived = false
    local again = false
    for i, have in pairs(self.pictures) do
        if have.blank and have.asked then
            -- A making that never ended: the book is marked as having no cover
            local book = self.books[i]
            local trying = book.md5 and cacheDir() .. "/" .. book.md5 .. ".trying"
            if trying and isFile(trying) then os.rename(trying, cacheDir() .. "/" .. book.md5 .. ".none") end
            local kept = keptCover(book)
            if kept then
                self:freeOne(i)
                self.pictures[i] = { middle = self:sized(kept) }
                arrived = true
            elseif kept == nil and (have.tries or 0) < 2 then
                -- Neither made nor marked as having none (it was asked while another lot was
                -- being made, or its making failed): asked once more, at the next drawing
                have.asked, have.tries = false, (have.tries or 0) + 1
                again = true
            end
        end
    end
    if (arrived or again) and self.on_ready then self.on_ready() end
end

-- The covers' pictures, in memory -----------------------------------------------------------

-- A picture made the chosen cover's size, if it isn't
function CoverFlow:sized(picture)
    local place = self.spots[0]
    if picture:getWidth() == place.w and picture:getHeight() == place.h then return picture end
    return require("ui/renderimage"):scaleBlitBuffer(picture, place.w, place.h, true)
end

-- A grey cover with the book's title, the chosen cover's size
function CoverFlow:blank(book)
    local place = self.spots[0]
    local picture = Blitbuffer.new(place.w, place.h, Blitbuffer.TYPE_BB8)
    picture:fill(BLANK)
    local inset = dp(10)
    Draw.text(picture, book.title or "", W.smallFace(true),
        Geom:new{ x = inset, y = 0, w = place.w - 2 * inset, h = place.h })
    return picture
end

-- The pictures of book i: { middle, left, right (turned, made when first drawn), blank },
-- or nil where no picture can be made at all (off the reader). A kept cover is read at
-- once; one to be made is asked for and a blank stands in meanwhile.
function CoverFlow:picture(i)
    local have = self.pictures[i]
    if have then return have end
    local book = self.books[i]
    local kept = keptCover(book)
    local ok, made = pcall(function()
        if kept then return { middle = self:sized(kept) } end
        -- A book marked as having no cover (false) isn't asked for one again
        return { middle = self:blank(book), blank = true, asked = kept == false }
    end)
    if not ok then return nil end
    self.pictures[i] = made
    return made
end

-- The cover of book i turned for a side ("left": at the left of the chosen one, its left
-- edge the nearer)
function CoverFlow:turned(have, side)
    if have[side] ~= nil then return have[side] or nil end
    local slot = self.spots[1]
    local ok, turned = pcall(function()
        local flat_w, flat_h = CoverFlow.flatSize(slot)
        local flat = require("ui/renderimage"):scaleBlitBuffer(have.middle, flat_w, flat_h, false)
        local out = Warp.warp(flat, slot.w, RHO, side == "left")
        flat:free()
        return out
    end)
    if not ok then logger.warn("PocKoBook stats: a cover wasn't turned:", turned) end
    have[side] = ok and turned or false
    return have[side] or nil
end

function CoverFlow:freeOne(i)
    local have = self.pictures[i]
    if not have then return end
    for _i, side in ipairs{ "left", "right" } do
        if have[side] then have[side].bb:free() end
    end
    if have.middle then have.middle:free() end
    self.pictures[i] = nil
end

-- Frees the pictures of the books no longer near the chosen one
function CoverFlow:trim()
    local keep = CoverFlow.keep(self.index, #self.books)
    for i in pairs(self.pictures) do
        if not keep[i] then self:freeOne(i) end
    end
end

function CoverFlow:free()
    self.freed = true
    for i in pairs(self.pictures) do self:freeOne(i) end
end

--- Takes over the pictures another flow has made of the same books (the statistics read
--- anew: statsscreen.lua's refresh), by the books' checksums, so they aren't read and
--- turned again; the other flow is freed. Both are laid out for the same screen.
function CoverFlow:adopt(other)
    local place = {}
    for i, book in ipairs(self.books) do
        if book.md5 then place[book.md5] = i end
    end
    for i, have in pairs(other.pictures) do
        local book = other.books[i]
        local now = book and book.md5 and place[book.md5]
        if now and not have.blank and not self.pictures[now] then
            self.pictures[now] = have
            other.pictures[i] = nil
        end
    end
    other:free()
    self:trim()
end

-- Drawing --------------------------------------------------------------------------------

-- A real cover shows in its own colours in dark mode too. Where KOReader darkens the
-- screen's memory itself, copying the cover's pixels as they are does it (Draw.copyRaw).
-- Where the firmware inverts the whole screen (the Stats app, systemnight.lua's native), the
-- cover's negative is what must be stored: its pictures are inverted in their own memory,
-- once per change of mode, not on the screen (draw.lua, on inverting part of the screen).
-- The grey stand-in for a book with no cover goes with the page, as its text does.
local function ownColours(have)
    if have.blank then return end
    local negative = SystemNight.negative()
    if (have.negative or false) == negative then return end
    for _i, side in ipairs{ "left", "right" } do
        local turned = have[side]
        if turned and turned.bb then turned.bb:invertRect(0, 0, turned.bb:getWidth(), turned.bb:getHeight()) end
    end
    if have.middle then have.middle:invertRect(0, 0, have.middle:getWidth(), have.middle:getHeight()) end
    have.negative = negative
end

-- A book's cover in its place: upright in the middle, turned at the sides. Where pictures
-- can't be made, a grey rectangle with the title.
function CoverFlow:paintCover(bb, i, offset)
    local place = self.spots[offset]
    local have = self:picture(i)
    if have then ownColours(have) end
    if have and offset == 0 then
        -- Its own colours in night mode too, as the Book info screen's cover
        Draw.copyRaw(bb, have.middle, place.x, place.y, 0, 0, place.w, place.h)
        bb:paintBorder(place.x, place.y, place.w, place.h, Theme.line, Theme.BLACK)
        return
    end
    local turned = have and self:turned(have, offset < 0 and "left" or "right")
    if turned then
        -- The trapezoid alone, a run of like columns at a time: its corners aren't drawn
        for _i, run in ipairs(turned.runs) do
            Draw.copyRaw(bb, turned.bb, place.x + run.col, place.y + run.top, run.col, run.top, run.count, run.height)
        end
        return
    end
    Draw.fill(bb, place.x, place.y, place.w, place.h, BLANK)
    bb:paintBorder(place.x, place.y, place.w, place.h, Theme.line, Theme.BLACK)
    local inset = dp(8)
    Draw.text(bb, self.books[i].title or "", W.smallFace(offset == 0),
        Geom:new{ x = place.x + inset, y = place.y, w = place.w - 2 * inset, h = place.h })
end

function CoverFlow:paintTo(bb)
    local slots = CoverFlow.slots(self.index, #self.books)
    -- The farther ones first, the chosen one last, over them
    for away = SIDES, 0, -1 do
        for _i, slot in ipairs(slots) do
            if math.abs(slot.offset) == away then self:paintCover(bb, slot.book, slot.offset) end
        end
    end
    -- The covers still to be made, of the books that show and have a file to make them from
    local asking = {}
    for _i, slot in ipairs(slots) do
        local have = self.pictures[slot.book]
        local book = self.books[slot.book]
        if have and have.blank and not have.asked and book.md5 and book.file then
            have.asked = true
            asking[#asking + 1] = slot.book
        end
    end
    self:makeCovers(asking)
end

--- The book whose cover is at pos, the one on top where they overlap; nil for none.
function CoverFlow:hit(pos)
    local slots = CoverFlow.slots(self.index, #self.books)
    for away = 0, SIDES do
        for _i, slot in ipairs(slots) do
            if math.abs(slot.offset) == away and pos:intersectWith(self.spots[slot.offset]) then return slot.book end
        end
    end
    return nil
end

return CoverFlow
