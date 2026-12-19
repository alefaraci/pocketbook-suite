--[[--
PocKoBook: the front page of a News edition, the one page the app shows before its index. The
edition's front composed into blocks a tap opens (the lead, the boxes, the briefs of «IN
BREVE»), the rules between them, which article is under a tap, and the page painted. It puts
together the lines of pockobook/newstext and the type of pockobook/newsfonts; it has no screen
of its own, and no photos.

NewsLayout.compose{ edition, box } -> page. `box` is { x, y, w, h } in screen pixels: the room
for the page only (the header and the band with the date are the screen's, above it):

    { box, blocks = { { rect, article = id, parts = { part... } }... }, rules = { rect... },
      heads = { part... } }

A rect is { x, y, w, h }; a block's rect holds its parts and the gaps between them, all one
target for a tap. A part is a rect with its kind: theme_name, title, summary, bullet, brief,
each with its `lines` (NewsText's) and `role` (NewsFonts'). heads are the parts that belong to
no article, kind heading: «IN BREVE». Rules are Theme.line thick, but the two of a double rule:
one THIN and one THICK (a half more), the white between them DOUBLE, never less than THICK.

From the top:

- the lead (edition.front.lead) across the width: its theme's name (spaced capitals), its
  title in at most LINES.lead.title lines, its summary in at most LINES.lead.summary, ending
  with "…" where it is longer;
- a double rule across, its lower line the thick one;
- the boxes (edition.front.secondary, at most BOXES: three rows), two to a row, with a rule
  between the columns and one across between the rows: each its theme's name and its title in
  at most LINES.box.title lines, nothing else. The two of a row are as high as the higher; a
  box alone in its row takes its half, at the left;
- a double rule across, its upper line the thick one;
- «IN BREVE» and the briefs across the width, each a bullet, its theme's name and its title
  in at most LINES.brief lines. The name is as the edition writes it, in italics, with a full
  stop and a space of the title's after it («Estero. Titolo»), on the title's first line and on
  its baseline; the title's second line starts under the name. A first word that doesn't fit
  after the name goes to the second line, and so does the whole title after a name wider than
  the line (cut to it, with "…"). A brief goes on the page only if it fits whole; after the
  first that doesn't, none does.

A part that is missing (no lead, no box, no brief that fits) is left out with the rule before
it; nothing grows to fill the page, which may end short of its box. Where even the lead and
the boxes don't fit the box (a screen far smaller than the reader's), a step at a time until
they do: the titles lose lines (the lead's and the boxes' together, down to one), then the
boxes go from the last, then the lead's summary loses lines, then the lead goes. A block
whose article has neither title nor theme name still opens it: it is at least a line of its
title high.

Whatever the edition NewsEdition.read accepted and whatever the box, compose neither raises
nor runs without end, and gives a page; nothing on it is outside the box. Widths are asked of
the fonts in compose only, each distinct string once (measure shapes the text, costly on the
reader); paint and at measure nothing.

NewsLayout.at(page, pos) is the article whose block holds pos, or nil.
NewsLayout.paint(bb, page) paints the page over its box (white first: NewsFonts draws glyphs
only), in the theme's colours, so that in night mode it is inverted as the rest of the screen.
]]

local Draw = require("pockobook/draw")
local NewsFonts = require("pockobook/newsfonts")
local NewsText = require("pockobook/newstext")
local Theme = require("pockobook/theme")
local _ = require("pockobook/l10n")

local NewsLayout = {}

NewsLayout.SIDE = 26 -- dp, the margin on each side, as Stats' pages and the article's
NewsLayout.GUTTER = 26 -- dp, between two columns, their rule in the middle
-- A double rule: its two lines in pixels (of a pixel, half as thick again can't be drawn), and
-- the white between them in dp
NewsLayout.THIN, NewsLayout.THICK = 2, 3
NewsLayout.DOUBLE = 1.5
NewsLayout.BOXES = 6 -- at most
-- The lines of a title, a summary and a brief, at most
NewsLayout.LINES = {
    lead = { title = 4, summary = 2 },
    box = { title = 4 },
    brief = 2,
}
NewsLayout.BULLET_GAP = 0.3 -- from the bullet to a brief's text, in the brief's line heights
-- Space, in the article text's line heights: first guesses, to retouch on the reader
NewsLayout.SPACE = {
    edge = 0.25, -- inside the box, above the first block and below the last
    after_theme = 0.15, -- from a block's theme name to its title
    title_summary = 0.15,
    section = 0.5, -- from a block to a rule across, and from the rule to the next block
    heading = 0.25, -- from «IN BREVE» to the first brief
    brief = 0.3, -- between two briefs
}

local BULLET = "•"

local function trimmed(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- A whole number of pixels: anything that isn't a finite number is 0
local function pixels(v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return 0 end
    return math.floor(v)
end

-- Spaced capitals as one line, or cut to the width if they're wider (NewsText would take
-- their thin spaces for spaces); no lines for a name of nothing but spaces
local function spacedLines(name, width, measure)
    local text = NewsFonts.spaced(name)
    if text == "" then return {} end
    local w = measure(text)
    if w <= width then return { { words = { { text = text, x = 0, w = w } }, width = w } } end
    return (NewsText.left(text, width, measure, 1))
end

-- Composing blocks ----------------------------------------------------------------------------
--
-- A block is made at its x, from y = 0 down, of items: an item is a band of the block, its
-- kind, its height and its parts. place() moves it to its y.

local Composer = {}
Composer.__index = Composer

function Composer:space(name)
    return math.floor(NewsLayout.SPACE[name] * self.text_h + 0.5)
end

-- From a block to a rule across and on to the next block
function Composer:between()
    return 2 * self:space("section") + Theme.line
end

-- From a block to a double rule and on to what is under it
function Composer:betweenDouble()
    return 2 * self:space("section") + self.double_h
end

-- Text in at most max_lines lines; nil if there's none
function Composer:textItem(kind, role, text, x, width, max_lines)
    local lines = NewsText.left(text, width, self.measure(role), max_lines)
    if #lines == 0 then return nil end
    local h = #lines * NewsFonts.lineHeight(role)
    return { kind = kind, h = h,
             parts = { { kind = kind, x = x, y = 0, w = width, h = h, lines = lines, role = role } } }
end

function Composer:themeItem(article, x, width)
    local lines = spacedLines(self.edition.theme_name[article.theme] or "", width, self.measure("theme"))
    if #lines == 0 then return nil end
    local h = #lines * NewsFonts.lineHeight("theme")
    return { kind = "theme_name", h = h,
             parts = { { kind = "theme_name", x = x, y = 0, w = width, h = h, lines = lines, role = "theme" } } }
end

-- The items, one under the other, as a block; at least min_h high
function Composer:stack(article, x, width, items, min_h)
    local parts, y, before = {}, 0, nil
    for _i, item in ipairs(items) do
        if before then y = y + self:space(before == "theme_name" and "after_theme" or "title_summary") end
        for _j, part in ipairs(item.parts) do
            part.y = y + part.y
            parts[#parts + 1] = part
        end
        y = y + item.h
        before = item.kind
    end
    return { rect = { x = x, y = 0, w = width, h = math.max(y, min_h) }, article = article.id, parts = parts }
end

-- The lead, or a box: its theme's name, its title in title_role and at most title_lines, and
-- (the lead's) its summary in at most summary_lines
function Composer:block(article, x, width, title_role, title_lines, summary_lines)
    local items = {}
    local function add(item) if item then items[#items + 1] = item end end
    add(self:themeItem(article, x, width))
    add(self:textItem("title", title_role, article.title, x, width, title_lines))
    if summary_lines then add(self:textItem("summary", "summary", article.summary, x, width, summary_lines)) end
    return self:stack(article, x, width, items, NewsFonts.lineHeight(title_role))
end

-- The bullet, the theme's name and the title, all from one line and on one baseline: where the
-- name's face has another (the plugin's font in the place of a cut that isn't there), the
-- higher of the two is lowered to it
function Composer:briefItem(article, x, width)
    local lh, measure = NewsFonts.lineHeight("brief"), self.measure("brief")
    local bullet_w = measure(BULLET)
    local hang = math.min(bullet_w + math.floor(NewsLayout.BULLET_GAP * lh + 0.5), math.max(0, width - 1))
    local text_x, room = x + hang, width - hang
    local written, name, cut = trimmed(self.edition.theme_name[article.theme] or ""), {}, false
    if written ~= "" then name, cut = NewsText.left(written .. ".", room, self.measure("brief_theme"), 1) end
    local text_y, h = 0, lh
    local indent = 0 -- where the title starts on its first line
    local name_part
    if #name > 0 then
        local name_w, name_h = name[1].width, NewsFonts.lineHeight("brief_theme")
        local lower = NewsFonts.baseline("brief") - NewsFonts.baseline("brief_theme")
        text_y = math.max(0, -lower)
        name_part = { kind = "theme_name", x = text_x, y = math.max(0, lower), w = name_w, h = name_h, lines = name,
                      role = "brief_theme" }
        h = math.max(text_y + lh, name_part.y + name_h)
        indent = cut and room or name_w + measure(" ")
    end
    local parts = { { kind = "bullet", x = x, y = text_y, w = math.min(bullet_w, width), h = lh, role = "brief",
                      lines = { { words = { { text = BULLET, x = 0, w = bullet_w } }, width = bullet_w } } } }
    parts[#parts + 1] = name_part
    local lines = NewsText.left(article.title, room, measure, NewsLayout.LINES.brief, indent)
    if #lines > 0 then
        parts[#parts + 1] = { kind = "brief", x = text_x, y = text_y, w = room, h = #lines * lh, lines = lines,
                              role = "brief" }
    end
    return { kind = "brief", h = math.max(h, text_y + #lines * lh), parts = parts }
end

function Composer:briefBlock(article, x, width)
    return self:stack(article, x, width, { self:briefItem(article, x, width) }, NewsFonts.lineHeight("brief"))
end

-- The page --------------------------------------------------------------------------------------

local function place(page, block, y)
    block.rect.y = y
    for _i, part in ipairs(block.parts) do part.y = y + part.y end
    page.blocks[#page.blocks + 1] = block
end

function Composer:ruleAcross(y, thick)
    local rules = self.page.rules
    rules[#rules + 1] = { x = self.x, y = y, w = self.width, h = thick or Theme.line }
end

-- A double rule across under a block that ends at y, its lines `upper` and `lower` thick
function Composer:doubleAcross(y, upper, lower)
    y = y + self:space("section")
    self:ruleAcross(y, upper)
    self:ruleAcross(y + upper + self.double_gap, lower)
end

function Composer:ruleDown(y, h)
    local rules = self.page.rules
    rules[#rules + 1] = { x = self.x + self.col_w + math.floor((self.gutter - Theme.line) / 2), y = y, w = Theme.line, h = h }
end

-- The lead and the boxes made with the caps in o (lead_title, box_title, summary, boxes:
-- how many of them, lead: false for none): { h, place(y) }
function Composer:leadAndBoxes(o)
    local by_id, front = self.edition.by_id, self.edition.front
    local lead = o.lead and self:block(by_id[front.lead], self.x, self.width, "title", o.lead_title, o.summary)
    local rows = {}
    for i = 1, o.boxes, 2 do
        local row = { self:block(by_id[front.secondary[i]], self.x, self.col_w, "box_title", o.box_title) }
        local id = front.secondary[i + 1]
        if id and i + 1 <= o.boxes then
            row[2] = self:block(by_id[id], self.right_x, self.col_w, "box_title", o.box_title)
        end
        row.h = row[1].rect.h
        if row[2] then row.h = math.max(row.h, row[2].rect.h) end
        rows[#rows + 1] = row
    end
    local h = lead and lead.rect.h or 0
    for i, row in ipairs(rows) do
        h = h + row.h + (i > 1 and self:between() or lead and self:betweenDouble() or 0)
    end
    return { h = h, empty = not lead and #rows == 0, place = function(y)
        local page = self.page
        if lead then
            place(page, lead, y)
            y = y + lead.rect.h
        end
        local down_top, down_bottom -- the rule between the columns, over the rows of two
        for i, row in ipairs(rows) do
            if i > 1 then
                self:ruleAcross(y + self:space("section"))
                y = y + self:between()
            elseif lead then
                self:doubleAcross(y, NewsLayout.THIN, NewsLayout.THICK)
                y = y + self:betweenDouble()
            end
            for _j, block in ipairs(row) do
                block.rect.h = row.h -- the two of a row as high as each other
                place(page, block, y)
            end
            if row[2] then
                down_top = down_top or y
                down_bottom = y + row.h
            end
            y = y + row.h
        end
        if down_top then self:ruleDown(down_top, down_bottom - down_top) end
        return y
    end }
end

-- The lead and the boxes, made smaller a step at a time until they fit the room
function Composer:fittedLeadAndBoxes(room)
    local front = self.edition.front
    local lines = NewsLayout.LINES
    local o = { lead = front.lead ~= nil, lead_title = lines.lead.title, box_title = lines.box.title,
                summary = lines.lead.summary, boxes = math.min(#front.secondary, NewsLayout.BOXES) }
    local steps = {}
    for t = math.max(lines.lead.title, lines.box.title) - 1, 1, -1 do
        steps[#steps + 1] = function()
            o.lead_title, o.box_title = math.min(o.lead_title, t), math.min(o.box_title, t)
        end
    end
    for _i = 1, o.boxes do steps[#steps + 1] = function() o.boxes = o.boxes - 1 end end
    for s = lines.lead.summary - 1, 0, -1 do steps[#steps + 1] = function() o.summary = s end end
    steps[#steps + 1] = function() o.lead = false end
    local made = self:leadAndBoxes(o)
    for _i, step in ipairs(steps) do
        if made.h <= room then break end
        step()
        made = self:leadAndBoxes(o)
    end
    return made
end

-- «IN BREVE» from y (after the double rule if `after`), and the briefs that fit whole; nothing
-- if none does
function Composer:briefs(y, after)
    local ids, by_id = self.edition.front.briefs, self.edition.by_id
    if #ids == 0 then return end
    local top = after and y + self:betweenDouble() or y
    local heading = spacedLines(_("In brief"), self.width, self.measure("theme"))
    local heading_h = #heading * NewsFonts.lineHeight("theme")
    local at = top + (heading_h > 0 and heading_h + self:space("heading") or 0)
    local gap, placed = self:space("brief"), 0
    for i, id in ipairs(ids) do
        local block = self:briefBlock(by_id[id], self.x, self.width)
        local block_y = i > 1 and at + gap or at
        if block_y + block.rect.h > self.bottom then break end
        place(self.page, block, block_y)
        at, placed = block_y + block.rect.h, placed + 1
    end
    if placed == 0 then return end
    if after then self:doubleAcross(y, NewsLayout.THICK, NewsLayout.THIN) end
    if heading_h > 0 then
        local heads = self.page.heads
        heads[#heads + 1] = { kind = "heading", x = self.x, y = top, w = self.width, h = heading_h, lines = heading,
                              role = "theme" }
    end
end

function NewsLayout.compose(args)
    local given = type(args.box) == "table" and args.box or {}
    local box = { x = pixels(given.x), y = pixels(given.y),
                  w = math.max(0, pixels(given.w)), h = math.max(0, pixels(given.h)) }
    local page = { box = box, blocks = {}, rules = {}, heads = {} }
    local self = setmetatable({ edition = args.edition, box = box, page = page, measure = NewsFonts.measures(),
                                text_h = NewsFonts.lineHeight("space") }, Composer)
    local side = math.min(Theme.dp(NewsLayout.SIDE), math.floor(box.w / 4))
    self.x, self.width = box.x + side, box.w - 2 * side
    self.gutter = Theme.dp(NewsLayout.GUTTER)
    self.col_w = math.floor((self.width - self.gutter) / 2)
    self.right_x = self.x + self.width - self.col_w
    self.double_gap = math.max(NewsLayout.THICK, Theme.dp(NewsLayout.DOUBLE))
    self.double_h = NewsLayout.THIN + NewsLayout.THICK + self.double_gap
    local edge = self:space("edge")
    self.top, self.bottom = box.y + edge, box.y + box.h - edge

    -- Text narrower than a line of it is high would hold a character or two a line, some wider
    -- than that: the page, with nothing on it
    if self.width < NewsFonts.lineHeight("title") or self.col_w < NewsFonts.lineHeight("box_title")
        or self.bottom <= self.top then
        return page
    end

    local made = self:fittedLeadAndBoxes(self.bottom - self.top)
    local y = self.top
    if not made.empty and made.h <= self.bottom - self.top then y = made.place(y) end
    self:briefs(y, #page.blocks > 0)
    return page
end

-- Asking about a page ---------------------------------------------------------------------------

--- The article whose block holds pos ({ x, y }), or nil.
function NewsLayout.at(page, pos)
    if type(page) ~= "table" or type(pos) ~= "table" then return nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if not x or not y then return nil end
    for _i, block in ipairs(page.blocks or {}) do
        local r = block.rect
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return block.article end
    end
end

-- Painting --------------------------------------------------------------------------------------

function NewsLayout.paint(bb, page)
    if type(page) ~= "table" or not page.box then return end
    local box = page.box
    Draw.fill(bb, box.x, box.y, box.w, box.h, Theme.WHITE)
    for _i, rule in ipairs(page.rules) do Draw.fill(bb, rule.x, rule.y, rule.w, rule.h, Theme.BLACK) end
    for _i, head in ipairs(page.heads) do NewsFonts.paint(bb, head.lines, head.role, head.x, head.y) end
    for _i, block in ipairs(page.blocks) do
        for _j, part in ipairs(block.parts) do NewsFonts.paint(bb, part.lines, part.role, part.x, part.y) end
    end
end

return NewsLayout
