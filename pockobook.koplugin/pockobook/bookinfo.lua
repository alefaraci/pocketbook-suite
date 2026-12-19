--[[--
The Contents screen's book info: from the firmware's Book info page, as PBookOrbit
reproduces it (its BookInfoPage.qml, InfoField.qml, InfoCells.qml and InfoPage.qml),
checked against the reader's capture (`contents-info`), and changed as the user had it
(2026-12-08).

- The cover on the left, dp(197) x dp(297); beside it, dp(15) on, the favourites heart,
  then Title, Author and Series (only for a book in one): a bold label over the value (a
  size smaller), with a dotted line under each (spaced to match the capture; see
  BookInfo:layout). Then Progress, where the firmware has File name: a bar as far as the
  book has been read and the percentage after it, as KOReader's status bar counts it, and
  under it the same for the chapter being read; each after its name on the same row,
  "Book" and "Chap.", the two bars starting at the same place.
- dp(18) on, how the book has been read, from KOReader's reading statistics (bookstats.lua,
  with features.lua's book_info_stats): three rows of boxes between dotted lines, grey
  capital labels over the values: SESSIONS, PAGES READ and AVG. SESSION; DAYS READ (the
  days it was read on), PAGES/MIN and TIME LEFT; STARTED (the days since), READING TIME
  and EST. FINISH (the day it would be finished at this pace). Nothing of this for a book
  with no statistics yet, or with KOReader's Statistics off. The firmware's row of ADDED,
  SIZE and FORMAT isn't there.
- dp(16) on, the book's annotation, under a bold label, aligned left, at four fifths of
  the firmware's larger body text.
- Margins dp(26) at the sides and dp(20) at the top. It scrolls with the finger, with a
  scroll bar when it doesn't fit; the firmware's CHOOSE ACTION and page buttons aren't
  there.

The heart is KOReader's favorites collection.
]]

local Geom = require("ui/geometry")
local ReadCollection = require("readcollection")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local util = require("util")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local Book = require("pockobook/book")
local BookStats = require("pockobook/bookstats")
local DragScroll = require("pockobook/dragscroll")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local HomeSync = require("pockobook/homesync")
local ScrollList = require("pockobook/scrolllist")
local SystemNight = require("pockobook/systemnight")
local Theme = require("pockobook/theme")
local Widgets = require("pockobook/statswidgets") -- the boxes and the bar, shared with the statistics' pages

local dp = Theme.dp

local BookInfo = ScrollList.into({})
BookInfo.__index = BookInfo

--- ui; screen is set by the Contents screen.
function BookInfo:new(o)
    return setmetatable(o, self)
end

-- The book's details ---------------------------------------------------------------------

function BookInfo:details()
    local ui = self.ui
    local props = ui.doc_props or {}
    local authors = props.authors and props.authors:gsub("\n", ", ") or ""
    local series = props.series or ""
    if series ~= "" and props.series_index then series = series .. " - " .. props.series_index end
    local description = props.description or ""
    if util.htmlToPlainTextIfHtml then description = util.htmlToPlainTextIfHtml(description) end
    return {
        title = Book.title(ui),
        authors = authors,
        series = series,
        description = description,
        progress = self:progress(),
        chapter = self:chapterProgress(),
        stats = Features.book_info_stats and BookStats.get(ui) or nil,
    }
end

-- How far into the book, from 0 to 1, as KOReader's status bar counts it (the
-- page among the pages; with hidden flows, among its flow's)
function BookInfo:progress()
    local ui = self.ui
    local ok, fraction = pcall(function() return ui.view.footer:getBookProgress() end)
    if not (ok and type(fraction) == "number") then
        ok, fraction = pcall(function() return ui:getCurrentPage() / ui.document:getPageCount() end)
    end
    if not (ok and type(fraction) == "number") or fraction ~= fraction then return 0 end
    return math.max(0, math.min(1, fraction))
end

-- How far into the chapter being read, from 0 to 1, as the bottom bar counts it
-- (bottombar.lua): the page among the chapter's; before the first chapter (the cover, the
-- title page), the page among those before it. nil where the book has no chapters.
function BookInfo:chapterProgress()
    local ui = self.ui
    local ok, fraction = pcall(function()
        local toc = ui.toc
        if #toc:getTocTicksFlattened(true) == 0 then return nil end
        local page = ui:getCurrentPage()
        local done = toc:getChapterPagesDone(page)
        return (done and (done + 1) or page) / toc:getChapterPageCount(page)
    end)
    if not (ok and type(fraction) == "number") or fraction ~= fraction then return nil end
    return math.max(0, math.min(1, fraction))
end

function BookInfo:isFavorite()
    local file = self.ui.document and self.ui.document.file
    return file and ReadCollection:isFileInCollection(file, ReadCollection.default_collection_name) or false
end

function BookInfo:toggleFavorite()
    local file = self.ui.document.file
    local name = ReadCollection.default_collection_name
    if self:isFavorite() then
        ReadCollection:removeItem(file, name)
    else
        ReadCollection:addItem(file, name)
        ReadCollection:write({ [name] = true })
    end
    -- and in the PocketBook's library (homesync.lua)
    if Features.home_sync and Features.favorite_sync then HomeSync.favorite(self.ui) end
end

-- Text wrapped to a width; freed by BookInfo:free()
function BookInfo:textBox(text, face, w)
    local tb = TextBoxWidget:new{ text = text ~= "" and text or " ", face = face, width = w }
    table.insert(self.boxes, tb)
    return tb
end

function BookInfo:free()
    for _, tb in ipairs(self.boxes or {}) do tb:free() end
    self.boxes = {}
    if self.cover_bb then
        self.cover_bb:free()
        self.cover_bb = nil
    end
end

function BookInfo:layout(body)
    self.body = body
    self:free()
    local d = self:details()
    local side = dp(26)
    local w = body.w - 2 * side
    local blocks = {}
    self.blocks = blocks
    local y = dp(20)

    -- The cover, and the fields beside it
    self.cover = Geom:new{ x = side, y = y, w = dp(197), h = dp(297) }
    local fx = side + self.cover.w + dp(15)
    local fw = body.w - side - fx
    local icon = Theme.icon_size
    -- The heart's own image has room around it: its box sits a little left of the fields
    self.heart = Geom:new{ x = fx - dp(9), y = y - dp(4), w = icon, h = icon }
    local fy = self.heart.y + self.heart.h + dp(8)
    -- Measured on the capture: bold labels in the body size, values a size smaller
    local label_face, value_face = Theme.face("body", true), Theme.face("body_small")
    -- As on the captures: Author even when empty or there are several, Series only when
    -- the book is in one
    local fields = { { _("Title"), d.title }, { _("Author"), d.authors } }
    if d.series ~= "" then table.insert(fields, { _("Series"), d.series }) end
    for _i, f in ipairs(fields) do
        local label = self:textBox(f[1], label_face, fw)
        local value = self:textBox(f[2], value_face, fw)
        local block = { kind = "field", x = fx, y = fy, w = fw, label = label, value = value }
        -- KOReader's text boxes are taller than Qt's lines (the space is under the text),
        -- so the gaps here are smaller than the firmware's dp(6) and dp(9) to come out the
        -- same as the capture
        block.value_y = fy + label:getSize().h
        local value_h = f[2] ~= "" and value:getSize().h or value.line_height_px
        block.line_y = block.value_y + value_h + dp(3)
        block.h = block.line_y + dp(14) - fy
        table.insert(blocks, block)
        fy = fy + block.h
    end
    -- Progress: under the label, the book's bar and the chapter's, a row as high as a
    -- value's line each: the bar's name in the values' face (the author's name's), the bar,
    -- its percentage. The names in a column as wide as the wider, so the bars start at the
    -- same place. With the book's alone (a book without chapters), no name. No line under
    -- them: the boxes' top line follows.
    do
        local label = self:textBox(_("Progress"), label_face, fw)
        local function percent(fraction) return string.format("%d%%", math.floor(fraction * 100 + 0.5)) end
        local bars = { { name = _("Book"), fraction = d.progress, text = percent(d.progress) } }
        if d.chapter then
            table.insert(bars, { name = _("Chap."), fraction = d.chapter, text = percent(d.chapter) })
        end
        local row_h = Theme.lineHeight("body_small")
        local block = { kind = "progress", x = fx, y = fy, w = fw, label = label, row_h = row_h, bars = bars,
            name_w = 0 }
        local bottom = fy + label:getSize().h
        for _j, bar in ipairs(bars) do
            if #bars > 1 then
                block.name_w = math.max(block.name_w, Draw.textWidth(bar.name, value_face) + dp(10))
            end
            bar.bar_y = bottom
            bottom = bottom + row_h
        end
        block.h = bottom - fy
        table.insert(blocks, block)
        fy = fy + block.h
    end
    -- The rows of boxes dp(18) under the cover, or the progress
    y = math.max(self.cover.y + self.cover.h, fy) + dp(18)

    -- Three rows of boxes on how the book has been read, each sharing its bottom line with
    -- the next row's top
    if d.stats then
        local rows = Widgets.bookCells(d.stats)
        local cell_h, cell_gap = Widgets.cellSizes()
        for _i, cells in ipairs(rows) do
            table.insert(blocks, { kind = "cells", x = side, y = y, w = w, h = cell_h, gap = cell_gap, cells = cells })
            y = y + cell_h - Theme.line
        end
        if #rows > 0 then y = y + Theme.line + dp(16) end
    end

    if d.description ~= "" then
        local label = self:textBox(_("Annotation"), label_face, w)
        -- At four fifths of the firmware's size, aligned left
        local value = self:textBox(d.description, Theme.facePoints(Theme.font_size.body_large * 0.8), w)
        local block = { kind = "field", x = side, y = y, w = w, label = label, value = value, no_line = true }
        block.value_y = y + label:getSize().h
        block.h = block.value_y + value:getSize().h - y
        table.insert(blocks, block)
        y = y + block.h
    end

    self.content_h = y + dp(26)
    if not self.scroll then
        self.scroll = DragScroll:new{
            area = function() return self.body end,
            height = function() return self.content_h end,
            redraw = function(mode) self.screen:redraw(self.body, mode) end,
        }
    end
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
end

-- Whether there's a cover, for dithered refreshes (Contents:layout)
function BookInfo:hasPicture()
    return self:coverImage() ~= nil
end

-- The cover, fitted into its box, made once
function BookInfo:coverImage()
    if self.cover_bb == nil then
        self.cover_bb = false
        local ok, bb = pcall(function() return self.ui.document:getCoverPageImage() end)
        if ok and bb then
            local bw, bh = bb:getWidth(), bb:getHeight()
            local scale = math.min(self.cover.w / bw, self.cover.h / bh)
            self.cover_bb = RenderImage:scaleBlitBuffer(bb, math.floor(bw * scale + 0.5), math.floor(bh * scale + 0.5), true)
        end
    end
    return self.cover_bb or nil
end

function BookInfo:paintField(bb, b, oy)
    b.label:paintTo(bb, self.body.x + b.x, oy + b.y)
    local vy = oy + b.value_y
    b.value:paintTo(bb, self.body.x + b.x, vy)
    if not b.no_line then
        Draw.dottedLine(bb, self.body.x + b.x, oy + b.line_y, b.w, Theme.BLACK)
    end
end

-- The Progress field: the book's bar and the chapter's. Each bar as the light's
-- box has it (lightdrag.lua): a thin track, and a thick line as far as it's been read; the
-- percentage at its right; before it, with the two, its name.
function BookInfo:paintProgress(bb, b, oy)
    local x = self.body.x + b.x
    b.label:paintTo(bb, x, oy + b.y)
    local face = Theme.face("body_small")
    local text_w = Draw.textWidth("100%", face)
    local bar_x = x + b.name_w
    local bar_w = b.w - b.name_w - text_w - dp(10)
    for _i, bar in ipairs(b.bars) do
        local vy = oy + bar.bar_y
        if b.name_w > 0 then
            Draw.text(bb, bar.name, face, Geom:new{ x = x, y = vy, w = b.name_w, h = b.row_h }, "left")
        end
        Widgets.bar(bb, bar_x, vy, bar_w, b.row_h, bar.fraction)
        Draw.text(bb, bar.text, face, Geom:new{ x = bar_x + bar_w + dp(10), y = vy, w = text_w, h = b.row_h }, "right")
    end
end

function BookInfo:paintCells(bb, b, oy)
    Widgets.cells(bb, self.body.x + b.x, oy + b.y, b.w, b.h, b.gap, b.cells)
end

function BookInfo:paintTo(bb)
    local b = self.body
    Draw.fill(bb, b.x, b.y, b.w, b.h, Theme.WHITE)
    local oy = b.y - self.scroll.offset

    -- The cover, with a thin frame
    local c = self.cover
    local cover = self:coverImage()
    if cover then
        local cw, ch = cover:getWidth(), cover:getHeight()
        local cx, cy = b.x + c.x + math.floor((c.w - cw) / 2), oy + c.y
        -- Its own colours in night mode too, as KOReader shows pictures (ImageWidget's
        -- original_in_nightmode): the raw pixels, not inverted with the screen; where the
        -- firmware inverts the screen (systemnight.lua), the cover's negative
        self.cover_kept = self.cover_kept ~= nil and self.cover_kept.bb == cover and self.cover_kept or { bb = cover }
        SystemNight.pictures(self.cover_kept, { cover })
        Draw.copyRaw(bb, cover, cx, cy, 0, 0, cw, ch)
        bb:paintBorder(cx, cy, cw, ch, Theme.line, Theme.BLACK)
    else
        bb:paintBorder(b.x + c.x, oy + c.y, c.w, c.h, Theme.line, Theme.BLACK)
    end

    local heart = Geom:new{ x = b.x + self.heart.x, y = oy + self.heart.y, w = self.heart.w, h = self.heart.h }
    self.heart_rect = heart
    Draw.icon(bb, self:isFavorite() and "sort_by_favorite_painted" or "sort_by_favorite", heart)

    for _, block in ipairs(self.blocks) do
        if block.kind == "field" then
            self:paintField(bb, block, oy)
        elseif block.kind == "progress" then
            self:paintProgress(bb, block, oy)
        else
            self:paintCells(bb, block, oy)
        end
    end

    -- The scroll bar, the whole height of the page
    if self.content_h > b.h then self.scroll:paintBar(bb, b) end
end

-- A tap on the heart, which shows no press, as the firmware's
function BookInfo:onTap(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return end
    if self.heart_rect and pos:intersectWith(self.heart_rect) then
        self:toggleFavorite()
        self.screen:redraw(self.heart_rect)
    end
end

return BookInfo
