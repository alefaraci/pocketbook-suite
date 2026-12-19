--[[--
PocKoBook: the reading statistics' second page (statsscreen.lua): the books one by one, as
the user approved it on 2026-12-08 (immagini/statistiche/bozza-due-pagine.png).

- The cover flow (coverflow.lua): the books with statistics, the last one read first. A
  swipe over the covers moves to the next book or the one before; a tap on a cover at the
  side chooses it; a tap on the chosen one opens the book, if its file is still there. A
  long press on a cover chooses it and opens a menu under it (the user, 2026-12-17): Reset
  statistics, Delete statistics (statsscreen.lua does them).
- Under it the chosen book's title, then its author and which book of how many it is.
- "Book": the bar of how far into it, the percentage, and when it was last read. (The
  chapter's bar is the Book info screen's alone: only the open book has a chapter.)
- The Book info screen's nine boxes, with statsmath.lua's numbers from what the database
  holds.
- "Reading by day": a bar for every day from the first one the book was read on to the
  last, as high as was read; with more days than bars fit, whole days together.

All of it is drawn again, at once, when the book changes.
]]

local Geom = require("ui/geometry")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("pockobook/l10n")
local N_ = _.ngettext

local CoverFlow = require("pockobook/coverflow")
local Draw = require("pockobook/draw")
local FilterPopup = require("pockobook/filterpopup")
local StatsMath = require("pockobook/statsmath")
local Theme = require("pockobook/theme")
local W = require("pockobook/statswidgets")

local dp = Theme.dp

local StatsPageBooks = {}
StatsPageBooks.__index = StatsPageBooks

--- screen: the statistics' screen (now, dimen, redraw(), openBook(file)); books:
--- statsdb.lua's, the last one read first.
function StatsPageBooks:new(o)
    setmetatable(o, self)
    o.numbers = {} -- by the book's place in books
    -- A cover made after the page was drawn: drawn again, if the page is still the one shown
    o.flow = CoverFlow:new{ books = o.books, index = 1, on_ready = function()
        if o.screen.page ~= 1 then o.screen:redraw() end
    end }
    return o
end

function StatsPageBooks:layout(body)
    self.body = body
    self.months = W.shortMonths()
    local side = dp(26)
    local x, w = body.x + side, body.w - 2 * side
    self.x, self.w = x, w
    local gap = dp(9)
    self.title_h = Theme.faceLineHeight(Theme.face("body", true))
    self.row_h = Theme.lineHeight("body_small")
    self.small_h = Theme.faceLineHeight(W.smallFace())

    local y = body.y + gap
    self.strip = Geom:new{ x = body.x, y = y, w = body.w, h = CoverFlow.stripHeight(self.screen.dimen.h) }
    self.flow:layout(self.strip)
    y = y + self.strip.h + dp(5)
    self.title_y = y
    y = y + self.title_h
    self.author_y = y
    y = y + self.row_h + dp(3)
    self.bar_y = y
    y = y + self.row_h + gap
    self.cells_y = y
    local cell_h = W.cellSizes()
    y = y + 3 * (cell_h - Theme.line) + Theme.line + gap
    self.days_y = y
    -- The days' bars take what's left, over a line of small text
    local bottom = body.y + body.h - dp(4)
    local bars_y = y + self.title_h
    self.bars = Geom:new{ x = x, y = bars_y, w = w, h = math.max(dp(12), bottom - self.small_h - bars_y) }
end

-- The numbers of book i (statsmath.lua's), made once
function StatsPageBooks:numbersOf(i)
    local have = self.numbers[i]
    if not have then
        have = StatsMath.book(self.books[i], self.screen.now)
        self.numbers[i] = have
    end
    return have
end

-- How far into the book, 0 to 1: its settings' place, or with none found the share of its
-- pages that were read
local function progress(book)
    local fraction = book.percent
    if not fraction then fraction = (book.pages or 0) > 0 and (book.read_pages or 0) / book.pages or 0 end
    return math.max(0, math.min(1, fraction))
end

-- A day in few words: "8 dic", with the year when it isn't this one
function StatsPageBooks:shortDay(time)
    local date = os.date("*t", time)
    local text = date.day .. " " .. self.months[date.month]
    if date.year ~= os.date("*t", self.screen.now).year then text = text .. " " .. date.year end
    return text
end

function StatsPageBooks:paintBook(bb, i)
    local book = self.books[i]
    local x, w, row_h = self.x, self.w, self.row_h
    Draw.text(bb, book.title ~= "" and book.title or "–", Theme.face("body", true),
        Geom:new{ x = x, y = self.title_y, w = w, h = self.title_h })

    -- The author and which book this is, as one centred line: the author cut short if long
    local face = Theme.face("body_small")
    local authors = (book.authors or ""):gsub("\n", ", ")
    local which = T(_("%1 of %2"), i, #self.books)
    if authors ~= "" then which = "  ·  " .. which end
    local which_w = Draw.textWidth(which, face)
    local authors_w = authors ~= "" and math.min(Draw.textWidth(authors, face), w - which_w) or 0
    local lx = x + math.floor((w - authors_w - which_w) / 2)
    if authors_w > 0 then
        Draw.text(bb, authors, face, Geom:new{ x = lx, y = self.author_y, w = authors_w, h = row_h }, "left")
    end
    Draw.text(bb, which, face, Geom:new{ x = lx + authors_w, y = self.author_y, w = which_w, h = row_h }, "left")

    -- How far into it, and when it was last read
    local fraction = progress(book)
    local bold = Theme.face("body_small", true)
    local name = _("Book")
    local name_w = Draw.textWidth(name, face) + dp(12)
    local today = StatsMath.dayStart(self.screen.now)
    local last = book.last_read and (StatsMath.dayStart(book.last_read) == today and _("read today")
        or T(_("read %1"), self:shortDay(book.last_read))) or ""
    local last_w = Draw.textWidth(last, face) + dp(12)
    local percent_w = Draw.textWidth("100%", bold) + dp(10)
    local bar_w = w - name_w - percent_w - last_w
    local y = self.bar_y
    Draw.text(bb, name, face, Geom:new{ x = x, y = y, w = name_w, h = row_h }, "left")
    W.bar(bb, x + name_w, y, bar_w, row_h, fraction)
    Draw.text(bb, string.format("%d%%", math.floor(fraction * 100 + 0.5)), bold,
        Geom:new{ x = x + name_w + bar_w, y = y, w = percent_w, h = row_h }, "right")
    Draw.text(bb, last, face, Geom:new{ x = x + w - last_w, y = y, w = last_w, h = row_h }, "right", W.GREY)

    -- The nine boxes
    local numbers = self:numbersOf(i)
    local cell_h, cell_gap = W.cellSizes()
    y = self.cells_y
    for _i, cells in ipairs(W.bookCells(numbers)) do
        W.cells(bb, x, y, w, cell_h, cell_gap, cells)
        y = y + cell_h - Theme.line
    end

    -- Day by day
    local per_day = numbers.per_day or {}
    Draw.text(bb, _("Reading by day"), Theme.face("body", true),
        Geom:new{ x = x, y = self.days_y, w = w, h = self.title_h }, "left")
    Draw.text(bb, T(N_("%1 reading day", "%1 reading days", numbers.days), numbers.days), W.smallFace(),
        Geom:new{ x = x, y = self.days_y, w = w, h = self.title_h }, "right", W.GREY)
    local bars = self.bars
    W.dayBars(bb, bars.x, bars.y, bars.w, bars.h, StatsMath.buckets(per_day, W.dayBarsRoom(bars.w)))
    if #per_day > 0 then
        local fy = bars.y + bars.h
        Draw.text(bb, self:shortDay(per_day[1].day), W.smallFace(),
            Geom:new{ x = x, y = fy, w = math.floor(w / 2), h = self.small_h }, "left", W.GREY)
        Draw.text(bb, self:shortDay(per_day[#per_day].day), W.smallFace(),
            Geom:new{ x = x + math.floor(w / 2), y = fy, w = w - math.floor(w / 2), h = self.small_h }, "right", W.GREY)
    end
end

function StatsPageBooks:paintTo(bb)
    if #self.books == 0 then
        Draw.text(bb, _("No books read yet"), Theme.face("body"),
            Geom:new{ x = self.x, y = self.body.y, w = self.w, h = math.floor(self.body.h / 3) })
        return
    end
    self.flow:paintTo(bb)
    self:paintBook(bb, self.flow.index)
end

--- Moves by delta books (the page keys). True if the book changed.
function StatsPageBooks:step(delta)
    if #self.books == 0 then return false end
    return self.flow:move(delta)
end

--- A tap: on a cover at the side, that book is chosen; on the chosen one, the book is
--- opened. True if the page took it.
function StatsPageBooks:onTap(pos)
    if #self.books == 0 then return false end
    local i = self.flow:hit(pos)
    if not i then return false end
    if i == self.flow.index then
        local file = self.books[i].file
        if file then self.screen:openBook(file) end
    elseif self.flow:move(i - self.flow.index) then
        self.screen:redraw()
    end
    return true
end

--- A long press on a cover: that book chosen, and its menu. True if it was on one.
function StatsPageBooks:onHold(pos)
    if #self.books == 0 then return false end
    local i = self.flow:hit(pos)
    if not i then return false end
    if self.flow:move(i - self.flow.index) then
        self.screen:redraw()
        -- Drawn before the menu, which covers the screen: what's beneath isn't drawn under it
        UIManager:forceRePaint()
    end
    local book = self.books[i]
    FilterPopup:new{
        plain = true,
        centred = true,
        below = self.flow.spots[0],
        choices = {
            { text = _("Reset statistics"), icon = "ci_demo_timer", callback = function() self.screen:askReset(book) end },
            { text = _("Delete statistics"), icon = "trash", callback = function() self.screen:askDelete(book) end },
        },
    }:show()
    return true
end

--- A swipe over the covers: to the left, the next book; to the right, the one before.
--- True if it was over them (whether or not there was a book to move to).
function StatsPageBooks:onSwipe(ges)
    if #self.books == 0 or not ges.pos:intersectWith(self.strip) then return false end
    local delta = ges.direction == "west" and 1 or ges.direction == "east" and -1 or 0
    if delta ~= 0 and self.flow:move(delta) then self.screen:redraw() end
    return true
end

function StatsPageBooks:free()
    self.flow:free()
end

return StatsPageBooks
