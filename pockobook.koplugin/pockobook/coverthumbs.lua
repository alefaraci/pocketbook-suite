--[[--
PocKoBook: small covers for a list of books (the app Quotes' first page, quotesscreen.lua),
the size the PocketBook's own library shows them in its list.

They are made from the covers the statistics keep (coverflow.lua: KOReader's cache folder,
cache/pockobook-copertine), so each book's file is opened once for the two apps. A cover
not kept yet is made as there: in a process of its own, at the statistics' size, the page
not held meanwhile; on_ready is called when some have arrived. What is kept here in memory
is only the small ones, by the files' checksums: they outlive setBooks, the books read anew
each time the app comes back in front.
]]

local Geom = require("ui/geometry")
local Device = require("device")
local logger = require("logger")

local CoverFlow = require("pockobook/coverflow")
local Draw = require("pockobook/draw")
local SystemNight = require("pockobook/systemnight")
local Theme = require("pockobook/theme")

local Screen = Device.screen

local CoverThumbs = {}
CoverThumbs.__index = CoverThumbs

--- w, h: a small cover's size; on_ready(): called when covers that weren't there have been
--- made.
function CoverThumbs:new(o)
    o.small = {} -- by the file's checksum: { bb, negative }
    return setmetatable(o, self)
end

--- The books whose covers may be asked for: each { md5, file (nil if it isn't there) }.
function CoverThumbs:setBooks(books)
    if self.flow then self.flow:free() end
    self.place, self.asking = {}, {}
    self.flow = CoverFlow:new{ books = books, on_ready = function() self.on_ready() end }
    -- The statistics' size, whichever way the screen is turned: theirs is upright
    local tall, wide = math.max(Screen:getWidth(), Screen:getHeight()), math.min(Screen:getWidth(), Screen:getHeight())
    self.flow:layout(Geom:new{ x = 0, y = 0, w = wide, h = CoverFlow.stripHeight(tall) })
    for i, book in ipairs(books) do self.place[book] = i end
end

-- A book's small cover, or nil with none (yet): one not made yet is noted, to be asked for
function CoverThumbs:get(book)
    local small = book.md5 and self.small[book.md5]
    if small then return small end
    local i = self.place and self.place[book]
    local have = i and self.flow:picture(i)
    if not have then return nil end
    if have.blank then
        if not have.asked and book.md5 and book.file then
            have.asked = true
            self.asking[#self.asking + 1] = i
        end
        return nil
    end
    local ok, bb = pcall(function()
        return require("ui/renderimage"):scaleBlitBuffer(have.middle, self.w, self.h, false)
    end)
    -- The large one isn't needed any more
    self.flow:freeOne(i)
    if not (ok and bb) then
        logger.warn("PocKoBook: a small cover wasn't made:", bb)
        return nil
    end
    small = { bb = bb }
    self.small[book.md5] = small
    return small
end

--- Draws a book's cover with its top left corner at x, y, in its own colours in dark mode
--- too, with a thin frame; without a cover, the frame with the firmware's note icon in it.
function CoverThumbs:paint(bb, book, x, y)
    local small = self:get(book)
    if small then
        SystemNight.pictures(small, { small.bb })
        Draw.copyRaw(bb, small.bb, x, y, 0, 0, self.w, self.h)
    else
        Draw.icon(bb, "note", Geom:new{ x = x, y = y, w = self.w, h = self.h })
    end
    bb:paintBorder(x, y, self.w, self.h, Theme.line, Theme.BLACK)
end

--- Asks for the covers found missing while drawing. To be called once the list is drawn.
function CoverThumbs:ask()
    local asking = self.asking
    if not asking or #asking == 0 then return end
    self.asking = {}
    self.flow:makeCovers(asking)
end

function CoverThumbs:free()
    if self.flow then self.flow:free() end
    for _md5, small in pairs(self.small) do small.bb:free() end
    self.small, self.flow, self.place = {}, nil, nil
end

return CoverThumbs
