--[[--
PocKoBook: the pages of a News article. One article of an edition composed into pages (its
title, the line with its time and sources, its photo and caption, its text justified and
hyphenated, the list of its sources at the end), or one saved from Safari (newssaved.lua),
whose text has headings, lists, charts and tables too; and a page painted. It puts together the
lines of pockobook/newstext and the type of pockobook/newsfonts; it has no screen of its own.

NewsArticle.compose{ article, edition, box, hyphen, now, has_photo, has_image } -> view. `box` is
{ x, y, w, h } in screen pixels: all the article may use, below the screen's header and above
its footer (the page number, view.label(n), is the screen's to draw). `has_photo` is the
screen's answer, before composing, to whether the photo could be read and decoded: if not,
the article has neither photo nor caption; has_image(file) is the same for a saved article's
charts and tables, asked of each once: one that can't be shown is as if it weren't in the
article. `edition` is taken as the plan's interface has it; the pages need nothing of it.
`now` is the time the meta line's label is seen from.

view.pages is a list of pages, at least one; a page is a list of pieces in reading order,
{ kind, x, y, w, h, ... } in screen pixels, kind one of title, meta, photo, caption, text,
sources_head, source, and a saved article's head, item, chart, table (the text beside the
photo with its own x and w). A piece with text has its `lines` (as NewsText makes them) and
their `role` (NewsFonts'); a source has its outlet's name too, `name` in `name_role`, over its
title's lines. A photo, a chart and a table have `file`, the picture's file name, and their w
and h are the size it must be scaled to; view.photo is the photo's piece, or nil if there is
none. view.box is the box as composed for; view.label(n) "n / total".
Each piece has `from` and `to`, where its first and last lines are in the article's reading
order whatever the box (title, meta line, photo and caption, each paragraph, each source):
NewsArticle.anchor(view, n) is what page n starts with, and NewsArticle.pageWith(view, mark)
the page of another composition holding it, or what followed it if it is no longer there
(the screen keeps the reader's page so when the status line comes or goes, or a photo).

The first page, from the top: the title (at most TITLE_LINES lines, "…" at the end of a
longer one), the meta line ("oggi, 10:07 · 3 fonti", " · testo della fonte" after it when
the article is the source's own text; one line, "…" if it's wider), then the photo with its
caption under it, as wide as the photo ("Caption · Credit", or the credit alone; at most
CAPTION_LINES lines, "…" at the end of a longer one), and the text: each paragraph justified
and hyphenated, half a line between them. «FONTI» and the sources follow the text: for each,
the outlet's name in bold and the original title on the left, at most SOURCE_LINES lines.

The photo is at the column's right, PHOTO_WIDTH of it wide, narrower if that would make it
higher than PHOTO_SHARE of the box, wider if that would make it lower than PHOTO_FLOOR lines
of the text; the text runs at its left, GUTTER apart, from the height of its top edge: every
line whose top is above SPACE.photo under the caption's bottom (the photo's, without one) is
beside it, the lines after those across the whole column again, each a line under the one
before as anywhere in a paragraph. A paragraph that ends beside the photo is followed beside
it, the usual space between them. If the text beside the photo would be narrower than a
third of the column (a very wide photo), the photo is across the column, at most
PHOTO_SHARE of the box high (narrower and centred then), and the text under its caption.
The photo is on the first page, after the title and the meta line, or nowhere: if it and
its caption don't fit under them, the photo is made lower, down to PHOTO_FLOOR lines, and
if they still don't fit (or the title and the meta line already go past the first page)
the article has neither photo nor caption. A photo thinner than PROPORTIONS.narrowest (width over height) or wider than
PROPORTIONS.widest counts as no photo either: it would be a sliver on the page.

A saved article has the outlet and when it was saved in its meta line ("Il Sito · salvato
oggi, 10:07") and no sources. Its blocks follow one another in their order: the text as above;
a heading in the text's bold, on the left; a list's item ITEM_INDENT in, after a bullet; a
chart or a table at its own pixels, never larger, as wide as the column at most, in its middle,
its caption (CAPTION_LINES lines at most) under it. Only the text before the first block of
another kind goes beside the photo; if it is too short to fill the photo's side (more than
three lines of white) the photo is across the column, as a very wide one.

How pages are made. Pieces go top to bottom, page after page, the text beside the photo at
its side; the space between two pieces (SPACE, in fractions of the text's line height) is
left out at the top of a page. The text may be divided between pages at any line; the photo
with its caption never. When what comes before the text leaves room for fewer than three of
its lines on the page (fewer if it has fewer), those beside the photo counted, with the space
between paragraphs among them, the text starts on the next page, across the column. A source
is never divided, «FONTI» never apart from the first source; the list goes on to a page of
its own if it doesn't fit after the text, and starts below the photo's caption. A heading is
never apart from what follows it: two lines of text at least, or a picture. A chart or a
table is never divided either: one that doesn't fit in what is left of the page is made
smaller to fit, if it stays at least PICTURE_LEAST of the width it would have on a page of its
own and the white left would be more than PICTURE_HOLE of the page; else it goes to the next
page (made as low as a page, if higher), with its heading. Only where headings in a row, or a
very long one, would leave it less than PICTURE_LEAST even on a new page is it apart from them,
on the page after. An empty piece (a title, a paragraph, a caption, a source of nothing but
spaces) takes no room and leaves no gap.

Every piece stays inside the box: SIDE (dp) at the sides, SPACE.edge of the text's line height
above the first piece and below the last, for the ink that crosses a line's box (accents over
a page's first line, descenders under its last); a piece taller than the whole page (only in a
box too small for it) is left out. A box narrower than a line of text is high gets one empty
page. Whatever the article that NewsEdition.read accepted and whatever the box, compose
neither raises nor runs without end.

Widths are asked of the fonts once a distinct string in compose (measure shapes the text,
costly on the reader); paint measures nothing.

NewsArticle.paint(bb, view, n, photos) paints page n over the box (white first: NewsFonts
draws glyphs only). photos has a BlitBuffer by piece, already at its piece's size; the place of
a piece without one stays empty (nil: of all). They're copied by Draw.blitFrom: which of them
keep their colours in dark mode is the screen's to see to.
]]

local Draw = require("pockobook/draw")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsText = require("pockobook/newstext")
local T = require("ffi/util").template
local Theme = require("pockobook/theme")
local _ = require("pockobook/l10n")
local N_ = _.ngettext

local NewsArticle = {}

NewsArticle.SIDE = 26 -- dp, the column's margin on each side, as Stats' pages
NewsArticle.TITLE_LINES = 5
NewsArticle.SOURCE_LINES = 2 -- a source's original title
NewsArticle.CAPTION_LINES = 4
NewsArticle.PHOTO_WIDTH = 0.55 -- of the column, beside the text
NewsArticle.PHOTO_SHARE = 0.38 -- of the box's height, at most
NewsArticle.PHOTO_FLOOR = 3 -- lines of the text, the lowest a photo is
NewsArticle.GUTTER = 15 -- dp, between the photo and the text beside it: about the text's em
-- A photo whose width over height is under narrowest or over widest is no photo
NewsArticle.PROPORTIONS = { narrowest = 1 / 3, widest = 8 }
-- Space between pieces, in the text's line heights: first guesses, to retouch on the reader
NewsArticle.SPACE = {
    edge = 0.25, -- inside the box, above the first piece and below the last
    title_meta = 0.3,
    meta_photo = 0.6,
    photo_caption = 0.25,
    photo = 0.6, -- under the caption beside the text, before the text across the column again
    caption_text = 0.9, -- from the caption (or the photo) across the column to the text under it
    meta_text = 0.9, -- from the meta line to the text, with no photo
    paragraph = 0.5,
    text_sources = 1.5, -- from the text to «FONTI»
    head_source = 0.35, -- from «FONTI» to the first source
    source_source = 0.6,
    text_head = 0.9, -- above a heading
    head_text = 0.3, -- from a heading to what it is of
    item = 0.25, -- between a list's items
    text_picture = 0.9, -- above a chart or a table
}
NewsArticle.ITEM_INDENT = 15 -- dp, a list's items in from the column's edge, the bullet in it
-- How much narrower than its whole size a chart or a table may be to stay on the page it falls
-- on: a table's letters, the server's, are 34 pixels high at 1
NewsArticle.PICTURE_LEAST = { chart = 2 / 3, table = 3 / 4 }
NewsArticle.PICTURE_HOLE = 0.25 -- of the page: less than this is left white rather than reduce one

local PICTURE = NewsArticle.PICTURE_LEAST -- the blocks that are pictures

local SEPARATOR = " · "

-- A whole number of pixels: anything that isn't a finite number is 0
local function pixels(v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return 0 end
    return math.floor(v)
end

-- Items i to j of list, as a list of their own
local function slice(list, i, j)
    local out = {}
    for k = i, j do out[#out + 1] = list[k] end
    return out
end

-- Whether text has nothing NewsText would put on a line (no lines at all, max_lines 0, asks
-- only for the space's width)
local function blank(text, measure)
    local _lines, cut = NewsText.left(text, 1, measure, 0)
    return not cut
end

-- The flow of pieces down the pages ---------------------------------------------------------

local Flow = {}
Flow.__index = Flow

local function newFlow(top, height)
    return setmetatable({ top = top, height = height, pages = {}, page = nil, y = 0 }, Flow)
end

-- Room left on the page being filled, after gap; a whole page if none is
function Flow:room(gap)
    if not self.page then return self.height end
    return self.height - self.y - gap
end

-- The next piece on a new page
function Flow:breakPage()
    self.page = nil
end

-- Where something h high goes after gap: on this page if it fits, else at the next one's top
function Flow:place(gap, h)
    if not self.page then gap = 0 end
    if self.page and self.y + gap + h > self.height then
        self.page, gap = nil, 0
    end
    if not self.page then
        self.page, self.y = {}, 0
        self.pages[#self.pages + 1] = self.page
    end
    local y = self.top + self.y + gap
    self.y = self.y + gap + h
    return y
end

-- Where a piece is in the article's reading order, whatever the box: a number for its part
-- of the article (UNIT apart) and its first line in it; `to`, its last
local UNIT = 100000
local function mark(piece, unit, first, last)
    piece.from, piece.to = unit * UNIT + first, unit * UNIT + (last or first)
end

-- Pieces never divided, each with its y from the unit's top; false if taller than a page
function Flow:unit(gap, h, pieces)
    if h > self.height then return false end
    local y = self:place(gap, h)
    for _i, piece in ipairs(pieces) do
        piece.y = y + piece.y
        self.page[#self.page + 1] = piece
    end
    return true
end

-- Pieces never divided, h high in all, with what follows at their side: placed as unit places
-- them (the caller has made sure they fit the page), the next piece at their top, which is
-- returned
function Flow:beside(gap, h, pieces)
    local y = self:place(gap, h)
    for _i, piece in ipairs(pieces) do
        piece.y = y + piece.y
        self.page[#self.page + 1] = piece
    end
    self.y = y - self.top
    return y
end

-- Lines lh high, divided between pages where they must: a piece for each page's part, made
-- by piece(lines); false if a line is taller than a page. The lines are those after the
-- first `skip` of their part of the article (for the marks)
function Flow:lines(gap, lh, lines, piece, skip)
    if lh > self.height then return false end
    local i, n = 1, #lines
    while i <= n do
        local y = self:place(i == 1 and gap or 0, lh)
        local j = i
        while j < n and self.y + lh <= self.height do
            j = j + 1
            self.y = self.y + lh
        end
        local part = {}
        for k = i, j do part[#part + 1] = lines[k] end
        local p = piece(part)
        p.y, p.h = y, (j - i + 1) * lh
        mark(p, p.unit, (skip or 0) + i, (skip or 0) + j)
        p.unit = nil
        self.page[#self.page + 1] = p
        i = j + 1
    end
    return true
end

-- Composing -----------------------------------------------------------------------------------

-- The name of the space between a piece of kind `before` and one of kind `kind`
local function spaceName(before, kind)
    if kind == "meta" then return "title_meta" end
    if kind == "photo" then return "meta_photo" end
    if kind == "sources_head" then return "text_sources" end
    if kind == "source" then return "source_source" end
    -- The text, and a saved article's other blocks
    if before == "title" or before == "meta" then return "meta_text" end
    if before == "head" then return "head_text" end
    if kind == "head" then return "text_head" end
    if before == "photo" or before == "caption" or PICTURE[before] then return "caption_text" end
    if PICTURE[kind] then return "text_picture" end
    if before == "item" and kind == "item" then return "item" end
    return "paragraph"
end

-- "oggi, 10:07 · 3 fonti · testo della fonte"; "Il Sito · salvato oggi, 10:07" of a saved one
local function metaText(article, sources, now)
    local parts = {}
    local label = NewsEdition.when(article.time, now)
    if article.saved then
        parts[1] = article.outlet
        parts[#parts + 1] = T(_("saved %1"), label)
        return table.concat(parts, SEPARATOR)
    end
    if label ~= "" then parts[#parts + 1] = label end
    if sources > 0 then parts[#parts + 1] = T(N_("%1 source", "%1 sources", sources), sources) end
    if not article.written then parts[#parts + 1] = _("source text") end
    return table.concat(parts, SEPARATOR)
end

-- The photo's size in a column `width` wide, at most `most` and at least `least` pixels high,
-- and whether the text goes beside it: PHOTO_WIDTH of the column, narrower if that is higher
-- than most, wider if lower than least; across the column (at most most high) if the text
-- beside it would be narrower than a third of the column, or if `across`. nil if its
-- proportions are beyond PROPORTIONS, or it can't be least high
local function photoSize(photo, width, gutter, most, least, across)
    local ratio, proportions = photo.w / photo.h, NewsArticle.PROPORTIONS
    if ratio < proportions.narrowest or ratio > proportions.widest or most < least then return nil end
    local function within(w)
        local h = w / ratio
        if h > most then return most * ratio, most end
        return w, h
    end
    local w, h = within(math.floor(NewsArticle.PHOTO_WIDTH * width))
    if h < least then w, h = least * ratio, least end
    local beside = not across and width - w - gutter >= width / 3
    if not beside then
        w, h = within(width)
        if h < least then return nil end
    end
    w, h = math.min(width, math.floor(w + 0.5)), math.floor(h + 0.5)
    if w < 1 or h < 1 then return nil end
    return w, h, beside
end

-- How high the text's first three lines are (all of it if fewer), with the space between
-- paragraphs among them: beside the photo or across the column, one line under another
local function firstLines(paragraphs, lh, between)
    local h, count = 0, 0
    for i, p in ipairs(paragraphs) do
        if i > 1 then h = h + between end
        local take = math.min(#p.lines, 3 - count)
        h, count = h + take * lh, count + take
        if count == 3 then break end
    end
    return h
end

-- A chart's or a table's size in a column `width` wide, at most `most` pixels high: its own
-- pixels, or less; nil if there is no room
local function pictureSize(picture, width, most)
    local scale = math.min(1, width / picture.w, most / picture.h)
    if scale <= 0 then return nil end
    return math.max(1, math.floor(picture.w * scale)), math.max(1, math.floor(picture.h * scale))
end

-- «FONTI» as one word of spaced capitals, or cut to the column if it's wider
local function sourcesHead(width, measure)
    local text = NewsFonts.spaced(_("Sources"))
    local w = measure(text)
    if w <= width then return { { words = { { text = text, x = 0, w = w } }, width = w } } end
    return (NewsText.left(text, width, measure, 1))
end

function NewsArticle.compose(args)
    local article = args.article
    local given = type(args.box) == "table" and args.box or {}
    local box = { x = pixels(given.x), y = pixels(given.y),
                  w = math.max(0, pixels(given.w)), h = math.max(0, pixels(given.h)) }
    local now = tonumber(args.now) or os.time()
    local measure = NewsFonts.measures()
    local text_h = NewsFonts.lineHeight("text")
    local function space(name) return math.floor(NewsArticle.SPACE[name] * text_h + 0.5) end
    local side = math.min(Theme.dp(NewsArticle.SIDE), math.floor(box.w / 4))
    local x, width = box.x + side, box.w - 2 * side
    local edge = space("edge")
    local flow = newFlow(box.y + edge, math.max(0, box.h - 2 * edge))
    local view = { pages = flow.pages, box = box }
    view.label = function(n) return string.format("%d / %d", n, #view.pages) end

    -- Narrower than a line of text is high, a line would hold a character or two
    if width < text_h then
        view.pages[1] = {}
        return view
    end

    -- The article's parts in reading order, for the marks: the title, the meta line, the photo
    -- (its caption its second line), each paragraph or block, each source («FONTI» the first's line 0)
    local blocks = article.blocks
    if not blocks then
        blocks = {}
        for i, paragraph in ipairs(article.paragraphs or {}) do blocks[i] = { kind = "text", text = paragraph } end
    end
    local PHOTO = 3
    local function sourceUnit(i) return PHOTO + #blocks + i end
    local before -- the last piece's kind
    local function gap(kind) return before and space(spaceName(before, kind)) or 0 end
    -- A piece of lines across the column, or at px, pw wide
    local function textPiece(kind, role, unit, px, pw)
        return function(lines)
            return { kind = kind, x = px or x, w = pw or width, lines = lines, role = role, unit = unit }
        end
    end
    local function flowLines(kind, role, lines, unit)
        if #lines == 0 then return end
        if flow:lines(gap(kind), NewsFonts.lineHeight(role), lines, textPiece(kind, role, unit)) then before = kind end
    end
    local gutter = Theme.dp(NewsArticle.GUTTER)

    -- A picture's piece of `kind` and its caption's ({ picture, caption, h = in all, beside = whether
    -- the text goes at their side }), made to fit `room` pixels: lower and narrower as needed (each
    -- round lower by what was over, the caption perhaps a line longer for it); nil if they don't
    -- fit. size(most) is its w, h and beside at most `most` pixels high, or nil. The caption is as
    -- wide as the picture, or if that is narrower than `least_w`, in the middle under it
    local function pictureUnit(kind, number, file, text, room, most, size, least_w)
        local meta, meta_h, after = measure("meta"), NewsFonts.lineHeight("meta"), space("photo_caption")
        for _round = 1, NewsArticle.CAPTION_LINES + 3 do
            local w, h, beside = size(most)
            if not w then return nil end
            local px = beside and x + width - w or x + math.floor((width - w) / 2)
            local unit = { { kind = kind, x = px, y = 0, w = w, h = h, file = file }, h = h, beside = beside }
            mark(unit[1], number, 1)
            local caption_w = math.max(w, least_w)
            local lines = NewsText.left(text, caption_w, meta, NewsArticle.CAPTION_LINES)
            if #lines > 0 then
                if caption_w > w then
                    caption_w = 0
                    for _i, line in ipairs(lines) do caption_w = math.max(caption_w, line.width) end
                    px = x + math.floor((width - caption_w) / 2)
                end
                unit[2] = { kind = "caption", x = px, y = h + after, w = caption_w, h = #lines * meta_h, lines = lines,
                            role = "meta" }
                mark(unit[2], number, 2)
                unit.h = h + after + #lines * meta_h
            end
            if unit.h <= room then return unit end
            most = h - (unit.h - room)
        end
        return nil
    end

    -- The photo's, not under PHOTO_FLOOR lines, with the text beside it unless `across`; nil also
    -- if the photo can't be shown
    local function photoUnit(photo, room, across)
        local parts = {}
        if not blank(photo.caption, measure("meta")) then parts[#parts + 1] = photo.caption end
        if not blank(photo.credit, measure("meta")) then parts[#parts + 1] = photo.credit end
        local most = math.min(math.floor(NewsArticle.PHOTO_SHARE * box.h), room)
        local least = math.ceil(NewsArticle.PHOTO_FLOOR * text_h)
        return pictureUnit("photo", PHOTO, photo.file, table.concat(parts, SEPARATOR), room, most, function(high)
            return photoSize(photo, width, gutter, high, least, across)
        end, 0)
    end

    -- A chart's or a table's, as large as `room` allows
    local function blockUnit(block, room)
        return pictureUnit(block.kind, block.unit, block.file, block.caption, room, room, function(high)
            return pictureSize(block, width, high)
        end, math.floor(NewsArticle.PHOTO_WIDTH * width))
    end

    -- The paragraphs' lines ({ lines, unit, beside = how many of the first go beside the
    -- photo }): with the photo's zone, from its top, a line beside it while its top is in the
    -- zone (and it fits the page); then across the column. And where they end, if beside it
    local function linesOf(paragraphs, beside_photo)
        local out, y = {}, beside_photo and beside_photo.top -- the next line's top, while beside
        for n, p in ipairs(paragraphs) do
            local beside = 0
            if y then
                if n > 1 then y = y + space("paragraph") end
                beside = math.max(0, math.min(math.ceil((beside_photo.bottom - y) / text_h),
                    math.floor((beside_photo.limit - y) / text_h)))
            end
            local room = width
            if beside > 0 then room = function(k) return k <= beside and beside_photo.w or width end end
            local lines = NewsText.justified(p.text, room, measure("text"), args.hyphen)
            beside = math.min(beside, #lines)
            out[#out + 1] = { lines = lines, unit = p.unit, beside = beside }
            y = y and beside > 0 and beside == #lines and y + beside * text_h or nil
        end
        return out, y
    end

    flowLines("title", "title", (NewsText.left(article.title, width, measure("title"), NewsArticle.TITLE_LINES)), 1)

    local sources = {}
    for i, source in ipairs(article.sources or {}) do
        local name = NewsText.left(source.outlet, width, measure("source_name"), 1)
        local lines = NewsText.left(source.title, width, measure("meta"), NewsArticle.SOURCE_LINES)
        if #name + #lines > 0 then
            sources[#sources + 1] = { kind = "source", x = x, y = 0, w = width, name = name, name_role = "source_name",
                lines = lines, role = "meta",
                h = #name * NewsFonts.lineHeight("source_name") + #lines * NewsFonts.lineHeight("meta") }
            sources[#sources].order = i
        end
    end

    flowLines("meta", "meta", (NewsText.left(metaText(article, #sources, now), width, measure("meta"), 1)), 2)

    -- What there is to show, and how many blocks of text come before any other (an edition's
    -- article has no other): they are the ones that go beside the photo
    local shown, first_n = {}, 0
    for i, block in ipairs(blocks) do
        local there
        if block.file then
            there = args.has_image and args.has_image(block.file)
        else
            there = not blank(block.text, measure("text"))
        end
        if there then
            if block.kind == "text" and first_n == #shown then first_n = first_n + 1 end
            shown[#shown + 1] = { kind = block.kind, text = block.text, unit = PHOTO + i, file = block.file,
                                  w = block.w, h = block.h, caption = block.caption }
        end
    end
    local paragraphs = slice(shown, 1, first_n)

    -- The photo and its caption on this page, or none; with the text beside it, its zone, from the
    -- photo's top: where the text beside it ends, where the page does, and how wide it is there
    local zone
    -- (never past the first page: in a box lower than the title and the meta line, none)
    local room = flow:room(gap("photo"))
    local unit = args.has_photo and article.photo and #flow.pages <= 1 and photoUnit(article.photo, room)
    if unit and unit.beside then
        zone = { top = 0, w = width - unit[1].w - gutter, bottom = unit.h + space("photo"), limit = room }
    end
    local composed, ends = linesOf(paragraphs, zone)
    -- Another block comes before the text has filled the photo's side: the photo across the column
    if zone and #shown > first_n and ends and ends + 3 * text_h < unit.h then
        local across = photoUnit(article.photo, room, true)
        if across then
            unit, zone = across, nil
            composed = linesOf(paragraphs, nil)
        end
    end
    if unit then
        view.photo = unit[1]
        if zone then
            flow:beside(gap("photo"), unit.h, unit)
            zone.page, zone.foot = flow.page, flow.y + zone.bottom
        else
            flow:unit(gap("photo"), unit.h, unit)
        end
        before = unit[2] and "caption" or "photo"
    end

    if #composed > 0 then
        if zone then
            -- Beside the photo, from its top; if not even three lines fit on its page, the text
            -- starts on the next, across the column
            if firstLines(composed, text_h, space("paragraph")) > zone.limit then
                zone = nil
                composed = linesOf(paragraphs, nil)
                flow:breakPage()
            end
        elseif flow:room(gap("text")) < firstLines(composed, text_h, space("paragraph")) then
            flow:breakPage()
        end
    end
    for n, p in ipairs(composed) do
        -- The first paragraph beside the photo starts at its top
        local first_gap = (n == 1 and zone) and 0 or gap("text")
        if p.beside > 0 then
            flow:lines(first_gap, text_h, slice(p.lines, 1, p.beside), textPiece("text", "text", p.unit, x, zone.w))
            first_gap = 0
        end
        local across = slice(p.lines, p.beside + 1, #p.lines)
        if #across == 0 or flow:lines(first_gap, text_h, across, textPiece("text", "text", p.unit), p.beside) then
            before = "text"
        end
    end
    -- What follows the text, across the column, starts below the photo's caption
    if zone and flow.page == zone.page then flow.y = math.max(flow.y, zone.foot) end

    -- The blocks after them: a heading is held until what follows it is placed, with it
    local held, head_h = {}, NewsFonts.lineHeight("heading")
    -- How far down the page (a new one, if `fresh`) a piece of `kind` would start after them
    local function start(kind, fresh)
        fresh = fresh or not flow.page
        local y = fresh and 0 or flow.y
        if #held == 0 then return y + (fresh and 0 or gap(kind)) end
        if not fresh then y = y + gap("head") end
        for _i, head in ipairs(held) do y = y + #head.lines * head_h + space("head_text") end
        return y
    end
    local function placeHeld()
        for _i, head in ipairs(held) do flowLines("head", "heading", head.lines, head.unit) end
        held = {}
    end
    for n = first_n + 1, #shown do
        local block = shown[n]
        if block.kind == "head" then
            held[#held + 1] = { lines = (NewsText.left(block.text, width, measure("heading"))), unit = block.unit }
        elseif block.file then
            local whole = blockUnit(block, flow.height)
            local function legible(unit) return unit and unit[1].w >= PICTURE[block.kind] * whole[1].w end
            -- As large as a new page leaves it under the headings held; too small there, apart from them
            local picture = whole and blockUnit(block, flow.height - start(block.kind, true))
            if whole and not legible(picture) then
                placeHeld()
                picture = whole
            end
            local left = flow.height - start(block.kind)
            if picture and picture.h > left then
                local lower = flow.height - flow.y > NewsArticle.PICTURE_HOLE * flow.height and blockUnit(block, left)
                if legible(lower) then
                    picture = lower
                else
                    flow:breakPage()
                end
            end
            placeHeld()
            if picture and flow:unit(gap(block.kind), picture.h, picture) then
                before = picture[2] and "caption" or block.kind
            end
        else
            local indent = 0
            if block.kind == "item" then indent = math.min(Theme.dp(NewsArticle.ITEM_INDENT), math.floor(width / 4)) end
            local lines = NewsText.justified(block.text, width - indent, measure("text"), args.hyphen)
            if indent > 0 then
                table.insert(lines[1].words, 1, { text = "•", x = -indent, w = measure("text")("•") })
            end
            if #held > 0 and start(block.kind) + math.min(2, #lines) * text_h > flow.height then flow:breakPage() end
            placeHeld()
            if flow:lines(gap(block.kind), text_h, lines, textPiece(block.kind, "text", block.unit, x + indent, width - indent)) then
                before = block.kind
            end
        end
    end
    placeHeld() -- (the article's end)

    if #sources > 0 then
        local lh = NewsFonts.lineHeight("theme")
        local head = { kind = "sources_head", x = x, y = 0, w = width, h = lh,
                       lines = sourcesHead(width, measure("theme")), role = "theme" }
        local first = sources[1]
        for _i, source in ipairs(sources) do
            mark(source, sourceUnit(source.order), 1)
            source.order = nil
        end
        mark(head, math.floor(first.from / UNIT), 0) -- the first source's line 0
        first.y = lh + space("head_source")
        if flow:unit(gap("sources_head"), first.y + first.h, { head, first }) then
            before = "source"
            for i = 2, #sources do flow:unit(gap("source"), sources[i].h, { sources[i] }) end
        end
    end

    if #view.pages == 0 then view.pages[1] = {} end
    return view
end

--- The mark of what page n of `view` starts with (its first line), to find the page holding
--- it in another composition of the same article (pageWith); nil for an empty page.
function NewsArticle.anchor(view, n)
    local page = view.pages[n]
    local first = page and page[1]
    return first and first.from
end

--- The page of `view` holding what `mark` (anchor's) names: the first page with anything at
--- it or after it in the article's reading order (so, if that line is no longer there, the
--- page with what followed it); past the end, the last page; without a mark, the first.
function NewsArticle.pageWith(view, mark)
    if not mark then return 1 end
    for n, page in ipairs(view.pages) do
        for _i, piece in ipairs(page) do
            if piece.to and piece.to >= mark then return n end
        end
    end
    return #view.pages
end

function NewsArticle.paint(bb, view, n, photos)
    local page = type(view) == "table" and type(view.pages) == "table" and view.pages[n]
    if not page then return end
    local box = view.box
    Draw.fill(bb, box.x, box.y, box.w, box.h, Theme.WHITE)
    for _i, piece in ipairs(page) do
        if piece.file then
            local photo = photos and photos[piece]
            if photo then
                Draw.blitFrom(bb, photo, piece.x, piece.y, 0, 0,
                    math.min(piece.w, photo:getWidth()), math.min(piece.h, photo:getHeight()))
            end
        elseif piece.kind == "source" then
            local y = NewsFonts.paint(bb, piece.name, piece.name_role, piece.x, piece.y)
            NewsFonts.paint(bb, piece.lines, piece.role, piece.x, y)
        else
            NewsFonts.paint(bb, piece.lines, piece.role, piece.x, piece.y)
        end
    end
end

return NewsArticle
