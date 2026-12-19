--[[--
PocKoBook: the index of a News edition, in two columns as a periodical's on a Kindle: the
edition's themes at the left, the chosen theme's titles at the right. The screen
(newsscreen.lua) opens it from the icon in its header and keeps which theme is chosen and how
far each column is scrolled; everything else of the index is here: composing it for a box,
painting it, what a tap hits and where an arrow scrolls to. It puts together the lines of
pockobook/newstext and the type of pockobook/newsfonts; it has no screen of its own.

NewsIndex.compose{ edition, box, theme, left_from, right_from, show_chosen, is_read } -> view.
`box` is { x, y, w, h } in screen pixels, the room under the header and the band with the date
(both the screen's). `theme` is the chosen theme's id (one not of the edition: the first
theme). is_read(article_id) says whether an article has been read (the screen's, from the
store); without it nothing is. left_from and right_from are the first row shown in each column:
a number out of range is brought back in it; one not given, or not a number, is the first row
at the right and, at the left, the screenful that holds the chosen theme, so that it shows.
With show_chosen, a left_from that would leave the chosen theme's row out (the box lower than
when it was given, the chosen name longer in bold) gives way to that screenful too; without it,
left_from is kept, so the left column's arrows can scroll the chosen theme out of view.
The view:

    { box, theme = id, rules = { rect... },
      left = column, right = column }
    column: { x, y, w, h, count = rows in all, from, last = the first and last row shown,
              rows = { { x, y, w, h, theme = id | article = id,
                         text = { x, y, w, h, lines, role } }... },
              bar = { x, y, w, h, up = rect, down = rect, count = { x, y, w, h, lines }? }?,
              up_from, down_from = where an arrow scrolls to, nil if it can't }

A rect is { x, y, w, h }. The left column is as wide as the widest theme's name set in bold
on one line (a line height at least), never more than half the room the two columns have: a
longer name goes on more lines. The page's margin (NewsLayout.SIDE) is outside it at the
left, the gutter (NewsLayout.GUTTER) at its right with the rule between the columns in it;
the right column takes the rest. Under each row a thin rule, as wide as its column: so there is
as much white before the rule between the columns as after it. That rule is RULE thick and
interrupted at the chosen theme's row, and the rules under that row and under the theme before
it are as thick and reach it: the chosen theme opens onto its titles. Every theme's row has
RULE under it, whatever its rule, so that choosing another moves none. The themes' names are
in capitals (NewsEdition.upper), in NewsFonts' index_title, the chosen one in
index_title_bold. The titles are the edition's, newest first (the greater `time` first;
between equals the edition's order), in index_article_bold until read and in index_article
after. Both on the left, at most LINES lines, three (cut with "…"). A
row is its lines and a line's room (half above, half below), so it is from two lines high (a
finger hits it) to four.

Under a column whose rows don't all fit: an up and a down arrow, BAR lines high and as wide
(narrower, to half of it, under a column too narrow for what is between them), and between
them «1 - 8 di 12», the rows shown and the rows in all. An arrow scrolls by one screenful of
rows (down: from the row after the last shown; up: as many rows before as fit) and stops at
the ends; one that can't scroll is grey and nothing to a tap. Under a column that fits,
nothing. Every row drawn is whole, inside its column; in a box far smaller than the reader's
a row higher than the column isn't drawn, and the arrows go past it to the others; a column
narrower than a line of text is high has none (it would hold a character or two a line).

NewsIndex.at(view, pos) -> { theme = id } on a theme's row (the chosen one too), { article =
id } on a title's, { scroll = "left" | "right", by = 1 | -1 } on an arrow that scrolls; nil
anywhere else. NewsIndex.side(view, pos) -> "left" or "right", the column pos is in (its
rows and its arrows), or nil: where a swipe that scrolls starts. NewsIndex.scroll(view, side,
by) -> the first row after that arrow's scroll, or nil. NewsIndex.paint(bb, view) paints it
over its box, white first.

Whatever the edition and the box, compose neither raises nor runs without end. Widths are
asked of the fonts in compose only, each distinct string once; paint and at measure nothing.
]]

local Draw = require("pockobook/draw")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsLayout = require("pockobook/newslayout")
local NewsText = require("pockobook/newstext")
local Theme = require("pockobook/theme")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")

local NewsIndex = {}

NewsIndex.LINES = 3 -- a title or a theme's name, at most
NewsIndex.RULE = 2 -- pixels, the rule between the columns and the two that meet it
NewsIndex.BAR = 1.5 -- the arrows' height, in the article text's line heights
NewsIndex.ARROW = 0.4 -- an arrow's triangle, as a share of its place's side
NewsIndex.EDGE = 0.25 -- above the rows and below the arrows, in the same (the pages' edge)

-- A whole number of pixels: anything that isn't a finite number is 0
local function pixels(v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return 0 end
    return math.floor(v)
end

local function text(v) return type(v) == "string" and v or "" end

-- The rows of a column, not placed yet: { id, lines, role, h, step }, step a row's height with
-- the `rule` pixels under it. None if the column is narrower than a line of its text is high
local function rows(items, width, measure, rule)
    local out = {}
    for i, item in ipairs(items) do
        local lh = NewsFonts.lineHeight(item.role)
        if width < lh then return {} end
        local lines = NewsText.left(item.text, width, measure(item.role), NewsIndex.LINES)
        local h = (math.max(1, #lines) + 1) * lh
        out[i] = { id = item.id, lines = lines, role = item.role, h = h, step = h + rule }
    end
    return out
end

-- The left column's width: the widest of the names set in bold on one line, a line height at
-- least, `most` at most
local function leftWidth(names, most, measure)
    local role = "index_title_bold"
    local widest = NewsFonts.lineHeight(role)
    for _i, name in ipairs(names) do
        if widest >= most then break end
        local lines, cut = NewsText.left(name, most, measure(role), 1)
        widest = math.max(widest, cut and most or lines[1] and lines[1].width or 0)
    end
    return math.max(0, math.min(widest, most))
end

-- The titles of a theme's page newest first: the greater time first, the edition's order
-- between equals
local function newestFirst(entry, by_id, is_read)
    local list = {}
    for i, id in ipairs(type(entry.articles) == "table" and entry.articles or {}) do
        local article = type(by_id[id]) == "table" and by_id[id]
        if article then
            list[#list + 1] = { id = id, order = i, time = tonumber(article.time) or 0, text = text(article.title),
                                role = is_read(id) == true and "index_article" or "index_article_bold" }
        end
    end
    table.sort(list, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.order < b.order
    end)
    return list
end

-- The last row that fits in `room` from row `from` (from - 1 if none does)
local function lastFrom(list, from, room)
    local y, last = 0, from - 1
    for i = from, #list do
        y = y + list[i].step
        if y > room then break end
        last = i
    end
    return last
end

-- The first row of the screenful before row `from`: as many rows before it as fit, one at least
local function before(list, from, room)
    local k, y = from - 1, list[from - 1].step
    while k > 1 and y + list[k - 1].step <= room do
        k = k - 1
        y = y + list[k].step
    end
    return k
end

-- A first row given: a whole number in 1..count, else nil
local function firstRow(from, count)
    from = tonumber(from)
    if not from or from ~= from then return nil end
    return math.max(1, math.min(math.floor(math.max(-1e9, math.min(from, 1e9))), math.max(1, count)))
end

-- The arrows' bar at the column's foot, and the count between the arrows if it has room: the
-- arrows as wide as high, narrower (to half, no less) where the count needs it
local function bar(col, measure)
    local h = col.bar_h
    local b = { x = col.x, y = col.y + col.h - h, w = col.w, h = h }
    local count = T(_("%1 - %2 of %3"), col.from, col.last, col.count)
    local w = measure("meta")(count)
    local aw = math.min(h, math.floor(col.w / 2))
    aw = math.min(aw, math.max(math.ceil(h / 2), math.floor((col.w - w) / 2)))
    b.up = { x = col.x, y = b.y, w = aw, h = h }
    b.down = { x = col.x + col.w - aw, y = b.y, w = aw, h = h }
    if col.last < col.from then return b end
    local room, lh = col.w - 2 * aw, NewsFonts.lineHeight("meta")
    if room < lh or h < lh then return b end
    local lines = w <= room and { { words = { { text = count, x = 0, w = w } }, width = w } }
        or NewsText.left(count, room, measure("meta"), 1)
    w = lines[1] and lines[1].width or 0
    b.count = { x = b.up.x + aw + math.floor((room - w) / 2), y = b.y + math.floor((h - lh) / 2), w = w, h = lh,
                lines = lines }
    return b
end

-- The first row of the screenful that holds row `wanted` (1 if none is wanted): screenfuls
-- counted from the first, as the arrows go, a row too high for the room passed as they pass it.
-- If it's `wanted` that is too high, it is the first row all the same
local function screenfulOf(list, wanted, room)
    local from = 1
    while wanted do
        local last = lastFrom(list, from, room)
        if wanted <= math.max(last, from) or last >= #list then break end
        from = math.max(last + 1, from + 1)
    end
    return from
end

-- A column: its rows placed from `from` (nil: the screenful with row `wanted`, or the
-- first; with keep, also when from leaves row `wanted` out), the arrows if they don't all
-- fit. key: "theme" or "article", what a row names
local function column(col, list, from, wanted, key, measure, keep)
    col.count, col.rows = #list, {}
    local total = 0
    for _i, row in ipairs(list) do total = total + row.step end
    local scrolls = total > col.h and col.bar_h <= col.h
    local room = scrolls and col.h - col.bar_h or col.h
    if not scrolls then
        from = 1
    else
        from = firstRow(from, #list)
        if from and keep and wanted and (wanted < from or wanted > lastFrom(list, from, room)) then from = nil end
        from = from or screenfulOf(list, wanted, room)
    end
    col.from = from
    col.last = lastFrom(list, from, room)
    local y = col.y
    for i = from, col.last do
        local row = list[i]
        local lh = NewsFonts.lineHeight(row.role)
        local pad = math.floor(lh / 2)
        col.rows[#col.rows + 1] = { x = col.x, y = y, w = col.w, h = row.h, [key] = row.id,
                                    text = { x = col.x, y = y + pad, w = col.w, h = #row.lines * lh,
                                             lines = row.lines, role = row.role } }
        y = y + row.step
    end
    if scrolls then
        col.bar = bar(col, measure)
        if col.from > 1 then col.up_from = before(list, col.from, room) end
        local down = math.max(col.last + 1, col.from + 1)
        if down <= #list then col.down_from = down end
    end
    col.bar_h = nil
    return col
end

function NewsIndex.compose(args)
    args = type(args) == "table" and args or {}
    local given = type(args.box) == "table" and args.box or {}
    local box = { x = pixels(given.x), y = pixels(given.y),
                  w = math.max(0, pixels(given.w)), h = math.max(0, pixels(given.h)) }
    local edition = type(args.edition) == "table" and args.edition or {}
    local entries = type(edition.pages) == "table" and edition.pages or {}
    local names = type(edition.theme_name) == "table" and edition.theme_name or {}
    local by_id = type(edition.by_id) == "table" and edition.by_id or {}
    local is_read = type(args.is_read) == "function" and args.is_read or function() return false end
    local measure = NewsFonts.measures()
    local text_h = NewsFonts.lineHeight("space")

    -- The chosen theme: the one asked for, if it's the edition's, else the first
    local chosen, wanted
    for i, entry in ipairs(entries) do
        if entry.theme == args.theme then chosen, wanted = entry, i end
    end
    if not chosen and entries[1] then chosen, wanted = entries[1], 1 end

    -- Where the columns go
    local side = math.min(Theme.dp(NewsLayout.SIDE), math.floor(box.w / 4))
    local width = box.w - 2 * side
    local gutter = math.min(Theme.dp(NewsLayout.GUTTER), math.floor(width / 4))
    local edge = math.floor(NewsIndex.EDGE * text_h + 0.5)
    local top = box.y + math.min(edge, math.floor(box.h / 4))
    local h = math.max(0, box.y + box.h - top - (top - box.y))
    local themes, upper = {}, {}
    for i, entry in ipairs(entries) do
        upper[i] = NewsEdition.upper(text(names[entry.theme]))
        themes[i] = { id = entry.theme, text = upper[i],
                      role = entry == chosen and "index_title_bold" or "index_title" }
    end
    local left_w = leftWidth(upper, math.max(0, math.floor((width - gutter) / 2)), measure)
    local bar_h = math.floor(NewsIndex.BAR * text_h + 0.5)
    local left = { x = box.x + side, y = top, w = left_w, h = h, bar_h = bar_h }
    local right_x = left.x + left_w + gutter
    local right = { x = right_x, y = top, w = math.max(0, box.x + box.w - side - right_x), h = h, bar_h = bar_h }

    local titles = chosen and newestFirst(chosen, by_id, is_read) or {}
    column(left, rows(themes, left.w, measure, NewsIndex.RULE), args.left_from, wanted, "theme", measure, args.show_chosen)
    column(right, rows(titles, right.w, measure, Theme.line), args.right_from, nil, "article", measure)

    -- The rules: under each row, and between the columns, open at the chosen theme's row. Those
    -- over and under that row end where the one between the columns does: the corners closed
    local rules, thick = {}, NewsIndex.RULE
    local function rule(x, y, w, rule_h) rules[#rules + 1] = { x = x, y = y, w = w, h = rule_h } end
    local rule_x = left.x + left.w + math.floor((gutter - thick) / 2)
    local open -- the chosen theme's place among the rows shown, if it is
    for i, row in ipairs(left.rows) do
        if row.theme == chosen.theme then open = i end
    end
    for i, row in ipairs(left.rows) do
        if open and (i == open or i == open - 1) then
            rule(left.x, row.y + row.h, rule_x + thick - left.x, thick)
        else
            rule(left.x, row.y + row.h, left.w, Theme.line)
        end
    end
    for _i, row in ipairs(right.rows) do rule(right.x, row.y + row.h, right.w, Theme.line) end
    if #left.rows > 0 then
        local row = left.rows[open]
        local open_top, open_bottom = top + h, top + h
        if row then open_top, open_bottom = row.y, row.y + row.h end
        if open_top > top then rule(rule_x, top, thick, open_top - top) end
        if open_bottom < top + h then rule(rule_x, open_bottom, thick, top + h - open_bottom) end
    end
    return { box = box, theme = chosen and chosen.theme, left = left, right = right, rules = rules }
end

-- Asking about the index --------------------------------------------------------------------------

local function within(r, x, y)
    return type(r) == "table" and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

--- What is under pos ({ x, y }): { theme = id }, { article = id }, { scroll = side, by = ±1 },
--- or nil.
function NewsIndex.at(view, pos)
    if type(view) ~= "table" or type(pos) ~= "table" then return nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if not x or not y or x ~= x or y ~= y then return nil end
    for _i, side in ipairs{ "left", "right" } do
        local col = type(view[side]) == "table" and view[side] or {}
        for _j, row in ipairs(col.rows or {}) do
            if within(row, x, y) then
                if row.theme then return { theme = row.theme } end
                return { article = row.article }
            end
        end
        local b = col.bar
        if b then
            if col.up_from and within(b.up, x, y) then return { scroll = side, by = -1 } end
            if col.down_from and within(b.down, x, y) then return { scroll = side, by = 1 } end
        end
    end
end

--- The column ("left", "right") whose rows or arrows pos ({ x, y }) is on, or nil.
function NewsIndex.side(view, pos)
    if type(view) ~= "table" or type(pos) ~= "table" then return nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if not x or not y or x ~= x or y ~= y then return nil end
    for _i, side in ipairs{ "left", "right" } do
        if within(view[side], x, y) then return side end
    end
end

--- The first row of column `side` ("left", "right") after its arrow `by` (1 down, -1 up)
--- scrolls it, or nil if it can't.
function NewsIndex.scroll(view, side, by)
    local col = type(view) == "table" and (side == "left" or side == "right") and view[side]
    if type(col) ~= "table" then return nil end
    if by == 1 then return col.down_from end
    if by == -1 then return col.up_from end
end

-- Painting ---------------------------------------------------------------------------------------

-- A triangle pointing up or down, in the middle of r
local function arrow(bb, r, up, color)
    local half = math.floor(math.max(1, math.floor(math.min(r.w, r.h) * NewsIndex.ARROW)) / 2)
    local cx = r.x + math.floor(r.w / 2)
    local top = r.y + math.floor((r.h - (half + 1)) / 2)
    for i = 0, half do
        Draw.fill(bb, cx - i, up and top + i or top + half - i, 2 * i + 1, 1, color)
    end
end

function NewsIndex.paint(bb, view)
    if type(view) ~= "table" or type(view.box) ~= "table" then return end
    local box = view.box
    Draw.fill(bb, box.x, box.y, box.w, box.h, Theme.WHITE)
    for _i, rule in ipairs(view.rules or {}) do Draw.fill(bb, rule.x, rule.y, rule.w, rule.h, Theme.BLACK) end
    for _i, side in ipairs{ "left", "right" } do
        local col = view[side]
        for _j, row in ipairs(col and col.rows or {}) do
            NewsFonts.paint(bb, row.text.lines, row.text.role, row.text.x, row.text.y)
        end
        local b = col and col.bar
        if b then
            arrow(bb, b.up, true, col.up_from and Theme.BLACK or Theme.GREY)
            arrow(bb, b.down, false, col.down_from and Theme.BLACK or Theme.GREY)
            if b.count then NewsFonts.paint(bb, b.count.lines, "meta", b.count.x, b.count.y) end
        end
    end
end

return NewsIndex
