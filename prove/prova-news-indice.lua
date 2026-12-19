-- PocKoBook: the index of a News edition (pockobook/newsindex.lua) off the reader, on the
-- stand-in KOReader (prove/finto-koreader.lua): the themes at the left, the chosen theme's
-- titles at the right. The server's example edition (everything fits, no arrows), one of 20
-- themes built here (one with six titles of 300 characters, one with twenty, one with a long
-- name), titles of one to more than three lines, columns lower than a row of three lines, names and titles of one 400-character word, empty names and titles, an edition with
-- no themes, a theme with no articles, the first rows out of range or not numbers, boxes far
-- smaller than the reader's. For each: every row inside its column and the columns inside the
-- box, no two rows sharing a pixel, every line within its place, the themes' names in
-- capitals, the chosen theme bold and the rule between the columns open at its row, thick as the
-- rules over and under it that meet it, the other themes' rules as wide as their column, the
-- titles bold unless read and no dot before any, the left column never past the box's half,
-- the arrows and «1 - 12 di 20» only under a column that doesn't fit (the count whole in a
-- narrow one too), an arrow that can't
-- scroll grey and nothing under it, `at` on each row its theme or article and nil on rules,
-- margins, the count and dead arrows; in the reader's box every theme and every title reached
-- by the arrows, down and up again, the titles newest first; painted inside the box with no
-- word cut short and nothing measured. Then the left column as wide as its widest name in
-- bold, «Città» in capitals, the titles' order by their time and their type by what is read, and
-- the articles saved from Safari as the last theme.
-- The widths are the stand-in's rough ones: this says that nothing fails and nothing falls
-- outside its place, not how the index looks.
-- From the repository's root:   luajit prove/prova-news-indice.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()
local Theme = kit.Theme

-- Every width asked of the fonts, to see that paint asks none; every fill's colour, to see
-- the dead arrows grey
local textWidth, drawText, fill = kit.Draw.textWidth, kit.Draw.text, kit.Draw.fill
local widths_asked, drawing = 0, false
kit.Draw.textWidth = function(text, face)
    if not drawing then widths_asked = widths_asked + 1 end
    return textWidth(text, face)
end
kit.Draw.text = function(...)
    drawing = true
    local size = drawText(...)
    drawing = false
    return size
end
kit.Draw.fill = function(bb, x, y, w, h, color)
    fill(bb, x, y, w, h, color)
    Fake.calls[#Fake.calls].color = color
end

local json = require("json")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsLayout = require("pockobook/newslayout")
local NewsText = require("pockobook/newstext")
local loaded, NewsIndex = pcall(require, "pockobook/newsindex")
check(loaded, "the index's module: " .. tostring(NewsIndex))

local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
local example = assert(NewsEdition.read(file:read("*a")))
file:close()

-- The reader's room for the index: under the firmware's status bar, the header and the band
-- with the date, down to the screen's foot
local BOX_Y = Theme.status_bar_height + Theme.line + Theme.status_bar_height_panel + 2 * Theme.dp(6)
    + NewsFonts.lineHeight("band")
local BOX = { x = 0, y = BOX_Y, w = Fake.width, h = Fake.height - BOX_Y }
local LH = NewsFonts.lineHeight("space")

-- Editions built here ----------------------------------------------------------------------

local function array(t) return setmetatable(t, { __jsontype = "array" }) end
local function hex(n) return string.format("%012x", n) end

-- themes: { { id, name, titles = { title... }, times = { time... }?, new = boolean? }... };
-- every third article new unless the theme says
local function edition(themes)
    local obj = { v = 1, id = "2026-12-16-0630", made = 1797312600, kind = "morning", themes = array{},
                  articles = array{}, pages = array{}, front = { secondary = array{}, briefs = array{} } }
    local n = 0
    for i, theme in ipairs(themes) do
        obj.themes[i] = { id = theme.id, name = theme.name }
        local ids = array{}
        for j, title in ipairs(theme.titles) do
            n = n + 1
            local new = n % 3 == 0
            if theme.new ~= nil then new = theme.new end
            obj.articles[#obj.articles + 1] = { id = hex(n), theme = theme.id, title = title, summary = "Un sommario.",
                paragraphs = array{ "Il testo." }, time = theme.times and theme.times[j] or 1797305000, written = true,
                new = new, sources = array{ { outlet = "Ansa", title = "Un titolo" } } }
            ids[#ids + 1] = hex(n)
        end
        obj.pages[i] = { theme = theme.id, articles = ids }
    end
    local ed, why = NewsEdition.read(json.encode(obj))
    check(ed, "a built edition is read: " .. tostring(why))
    return ed
end

local LONG_TITLE = ("Il governo e le regioni trovano un accordo sulla sanità dopo mesi di trattative, "
    .. "ma i sindacati chiedono garanzie sulle assunzioni e sui fondi per i pronto soccorso, "
    .. "mentre le opposizioni annunciano battaglia in aula e i medici di famiglia minacciano "
    .. "uno sciopero nazionale per la fine del mese prossimo"):sub(1, 300)

-- 20 themes: the first with six titles of 300 characters, the second with twenty, the
-- seventh with a long name, the others with two (more rows than the reader's box holds, 17 of one line)
local function twenty()
    local themes = {}
    for t = 1, 20 do
        local titles = {}
        local count = t == 1 and 6 or t == 2 and 20 or 2
        for k = 1, count do
            titles[k] = t == 1 and LONG_TITLE or ("Il titolo dell'articolo " .. k .. " del tema " .. t)
        end
        themes[t] = { id = "tema-" .. t, titles = titles,
                      name = t == 7 and "Politica interna, giustizia e affari costituzionali" or ("Tema " .. t) }
    end
    return edition(themes)
end

-- Reading a view ------------------------------------------------------------------------------

local function inside(r, box)
    return r.x >= box.x and r.y >= box.y and r.x + r.w <= box.x + box.w and r.y + r.h <= box.y + box.h
        and r.w >= 0 and r.h >= 0
end
local function overlap(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
local function rect(r) return string.format("%d,%d %dx%d", r.x, r.y, r.w, r.h) end
local function centre(r) return { x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2) } end
local function text(lines)
    local out = {}
    for _i, line in ipairs(lines or {}) do
        for _j, word in ipairs(line.words) do out[#out + 1] = word.text end
    end
    return table.concat(out, " ")
end
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

-- The row of a column naming `id` (key: "theme" or "article")
local function rowOf(col, key, id)
    for _i, row in ipairs(col.rows) do
        if row[key] == id then return row end
    end
end

-- The theme of the edition's page `entry` and its articles
local function entryOf(ed, theme)
    for _i, entry in ipairs(ed.pages) do
        if entry.theme == theme then return entry end
    end
end

-- A theme's articles newest first: the greater time first, the edition's order between equals
local function newestFirst(ed, entry)
    local list = {}
    for i, id in ipairs(entry.articles) do list[i] = { id = id, i = i, time = ed.by_id[id].time } end
    table.sort(list, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.i < b.i
    end)
    local out = {}
    for i, item in ipairs(list) do out[i] = item.id end
    return out
end

-- Checks every view must pass, and paints it. reader: the reader's box, where the arrows have
-- their full height; is_read: the one compose was given, if any
local function sound(view, ed, box, what, reader, is_read)
    check(type(view) == "table" and view.left and view.right and view.rules, what .. ": a view")
    local all = {}
    check(view.left.x + view.left.w <= box.x + box.w / 2, what .. ": the left column within the box's half")
    for _i, side in ipairs{ "left", "right" } do
        local col = view[side]
        local where = what .. ", " .. side
        check(inside(col, box), where .. ": the column inside the box: " .. rect(col))
        check(col.count >= #col.rows, where .. ": the count")
        if col.count > 0 then
            check(col.from >= 1 and col.from <= col.count and col.from == math.floor(col.from), where .. ": from in range "
                .. tostring(col.from))
        end
        check(col.last == col.from + #col.rows - 1, where .. ": last is the last row shown")
        for i, row in ipairs(col.rows) do
            local at = where .. " row " .. i
            check(inside(row, col), at .. ": inside its column: " .. rect(row) .. " in " .. rect(col))
            check(row.w == col.w and row.h > 0, at .. ": as wide as its column, not empty")
            local t = row.text
            check(inside(t, row), at .. ": its text inside it")
            check(#t.lines <= NewsIndex.LINES, at .. ": at most three lines")
            check(#t.lines * NewsFonts.lineHeight(t.role) == t.h, at .. ": h of its lines")
            for _k, line in ipairs(t.lines) do
                check(line.width <= t.w, at .. ": a line within its width: " .. line.width .. " in " .. t.w)
            end
            check(row.h >= (math.max(1, #t.lines) + 1) * NewsFonts.lineHeight(t.role), at .. ": its lines and a line's room")
            check(row.dot == nil and t.x == row.x, at .. ": no dot, the text at the row's left")
            if side == "left" then
                local entry = entryOf(ed, row.theme)
                check(entry, at .. ": a theme of the edition")
                check(t.role == (row.theme == view.theme and "index_title_bold" or "index_title"),
                    at .. ": the chosen one bold, the others not")
                local shown = text(t.lines)
                check(shown == NewsEdition.upper(shown), at .. ": the name in capitals: " .. shown)
            else
                local a = ed.by_id[row.article]
                check(a and a.theme == view.theme, at .. ": an article of the chosen theme")
                local read = is_read and is_read(row.article) == true
                check(t.role == (read and "index_article" or "index_article_bold"), at .. ": bold unless read")
            end
            for _k, other in ipairs(all) do check(not overlap(row, other), at .. ": shares no pixel with another row") end
            all[#all + 1] = row
        end
        if col.bar then
            local bar = col.bar
            check(col.count > 0, where .. ": arrows only with rows")
            check(inside(bar, col) and inside(bar.up, bar) and inside(bar.down, bar) and not overlap(bar.up, bar.down),
                where .. ": the arrows inside the column")
            if reader then check(bar.h >= 1.5 * LH and bar.up.h >= 1.5 * LH, where .. ": arrows a line and a half high") end
            for _k, row in ipairs(col.rows) do check(not overlap(row, bar), where .. ": rows above the arrows") end
            check((col.up_from ~= nil) == (col.from > 1), where .. ": up live unless at the first row")
            check((col.down_from ~= nil) == (math.max(col.last, col.from) < col.count), where .. ": down live unless at the last")
            if col.up_from then check(col.up_from >= 1 and col.up_from < col.from, where .. ": up goes up") end
            if col.down_from then check(col.down_from > col.from and col.down_from <= col.count, where .. ": down goes down") end
            if bar.count then
                check(inside(bar.count, bar) and not overlap(bar.count, bar.up) and not overlap(bar.count, bar.down),
                    where .. ": the count between the arrows")
                for _k, line in ipairs(bar.count.lines) do check(line.width <= bar.count.w, where .. ": the count fits") end
                all[#all + 1] = bar.count
            end
        else
            check(col.up_from == nil and col.down_from == nil, where .. ": no arrows, no scrolling")
            if reader then
                check(col.from == 1 and col.last == col.count, where .. ": no arrows in the reader's box: every row shown")
            end
        end
    end
    -- The rules: inside the box, on no row. Under a theme, as wide as its column and a pixel thick;
    -- under the chosen one and under the theme before it, 2 pixels and as far as the rule between
    -- the columns, thick as them and open at the chosen theme's row: the corners closed, nothing
    -- past them. Under a title, as wide as its column and a pixel thick
    local chosen_at
    for i, row in ipairs(view.left.rows) do
        if row.theme == view.theme then chosen_at = i end
    end
    local chosen = view.left.rows[chosen_at]
    local left_end = view.left.x + view.left.w
    local rule_x = left_end + math.floor((view.right.x - left_end - 2) / 2)
    local want = {}
    for i, row in ipairs(view.left.rows) do
        local thick = chosen and (i == chosen_at or i == chosen_at - 1)
        want[#want + 1] = { x = view.left.x, y = row.y + row.h, w = thick and rule_x + 2 - view.left.x or view.left.w,
                            h = thick and 2 or 1 }
        local after = view.left.rows[i + 1]
        check(not after or after.y == row.y + row.h + 2, what .. ": the themes' rows as far apart whatever the rule")
    end
    for i, row in ipairs(view.right.rows) do
        want[#want + 1] = { x = view.right.x, y = row.y + row.h, w = view.right.w, h = 1 }
        local after = view.right.rows[i + 1]
        check(not after or after.y == row.y + row.h + 1, what .. ": the titles' rows a pixel apart")
    end
    if #view.left.rows > 0 then
        local top, bottom = view.left.y, view.left.y + view.left.h
        if chosen then
            if chosen_at > 1 then want[#want + 1] = { x = rule_x, y = top, w = 2, h = chosen.y - top } end
            want[#want + 1] = { x = rule_x, y = chosen.y + chosen.h, w = 2, h = bottom - chosen.y - chosen.h }
        else
            want[#want + 1] = { x = rule_x, y = top, w = 2, h = bottom - top }
        end
    end
    local drawn, wanted = {}, {}
    for i, rule in ipairs(view.rules) do drawn[i] = rect(rule) end
    for i, rule in ipairs(want) do wanted[i] = rect(rule) end
    table.sort(drawn)
    table.sort(wanted)
    check(table.concat(drawn, "; ") == table.concat(wanted, "; "), what .. ": the rules: " .. table.concat(drawn, "; ")
        .. "\nnot " .. table.concat(wanted, "; "))
    for i, rule in ipairs(view.rules) do
        local at = what .. " rule " .. i
        check(inside(rule, box), at .. ": inside the box " .. rect(rule))
        for _k, r in ipairs(all) do check(not overlap(rule, r), at .. ": on no row: " .. rect(rule) .. " / " .. rect(r)) end
    end
    if reader and #view.left.rows > 0 then
        local before, after = rule_x - left_end, view.right.x - (rule_x + 2)
        check(before > 0 and after - before >= 0 and after - before <= 1, what .. ": as much white at both sides of the rule "
            .. "between the columns: " .. before .. ", " .. after)
    end
    -- at: a row's centre and its corners its theme or article; nil on rules, the count, dead
    -- arrows, outside, a position that isn't one
    for _i, side in ipairs{ "left", "right" } do
        local col = view[side]
        for _k, row in ipairs(col.rows) do
            local want = side == "left" and { theme = row.theme } or { article = row.article }
            check(same(NewsIndex.at(view, centre(row)), want), what .. ": at on a row's centre")
            check(same(NewsIndex.at(view, { x = row.x, y = row.y }), want), what .. ": at on its corner")
            check(same(NewsIndex.at(view, { x = row.x + row.w - 1, y = row.y + row.h - 1 }), want), what .. ": at on the other")
        end
        if col.bar then
            check(same(NewsIndex.at(view, centre(col.bar.up)), col.up_from and { scroll = side, by = -1 } or nil),
                what .. ": at on " .. side .. "'s up arrow")
            check(same(NewsIndex.at(view, centre(col.bar.down)), col.down_from and { scroll = side, by = 1 } or nil),
                what .. ": at on " .. side .. "'s down arrow")
            check(NewsIndex.scroll(view, side, -1) == col.up_from and NewsIndex.scroll(view, side, 1) == col.down_from,
                what .. ": scroll gives the arrows' rows")
            if col.bar.count then check(NewsIndex.at(view, centre(col.bar.count)) == nil, what .. ": at on the count: nil") end
        end
    end
    for i, rule in ipairs(view.rules) do
        check(NewsIndex.at(view, centre(rule)) == nil, what .. ": at on rule " .. i .. ": nil")
    end
    check(NewsIndex.at(view, { x = box.x, y = box.y }) == nil, what .. ": at in the margin: nil")
    check(NewsIndex.at(view, { x = -5, y = -5 }) == nil, what .. ": at outside: nil")
    check(NewsIndex.at(view, { x = "a", y = 3 }) == nil and NewsIndex.at(view, { x = 0 / 0, y = 0 / 0 }) == nil
        and NewsIndex.at(view, {}) == nil and NewsIndex.at(view, nil) == nil and NewsIndex.at(nil, { x = 1, y = 1 }) == nil,
        what .. ": at on no position: nil")
    -- Painted: inside the box, nothing cut, nothing measured; a dead arrow grey, a live one black
    Fake.reset()
    local before = widths_asked
    NewsIndex.paint(Fake.bb(), view)
    check(widths_asked == before, what .. ": paint measures nothing")
    local out = Fake.outside(box)
    check(#out == 0, what .. ": painted inside the box:\n" .. table.concat(out, "\n"))
    check(#Fake.cut() == 0, what .. ": no word cut short:\n" .. table.concat(Fake.cut(), "\n"))
    for _i, side in ipairs{ "left", "right" } do
        local col = view[side]
        if col.bar then
            for _k, arrow in ipairs{ { col.bar.up, col.up_from }, { col.bar.down, col.down_from } } do
                local marks = 0
                for _j, call in ipairs(Fake.calls) do
                    if call.kind == "fill" and inside(call, arrow[1]) then
                        marks = marks + 1
                        check(call.color == (arrow[2] and Theme.BLACK or Theme.GREY), what .. ": an arrow black if it "
                            .. "scrolls, grey if not")
                    end
                end
                check(marks > 0, what .. ": an arrow drawn")
            end
            if col.bar.count then
                local count = text(col.bar.count.lines)
                local a, b, c = count:match("^(%d+) %- (%d+) di (%d+)$")
                check(a and tonumber(a) == col.from and tonumber(b) == col.last and tonumber(c) == col.count,
                    what .. ": the count «" .. count .. "»")
            end
        end
    end
end

-- Every row of a column, by its arrows: down to the end, then up to the start
local function walk(ed, args, side, what)
    local seen, order, from = {}, {}, nil
    args[side .. "_from"] = 1
    local view = NewsIndex.compose(args)
    sound(view, ed, args.box, what .. " at the start", true, args.is_read)
    check(view[side].up_from == nil, what .. ": no way up from the first row")
    local screens = 0
    while true do
        screens = screens + 1
        check(screens < 100, what .. ": the arrows end")
        for _i, row in ipairs(view[side].rows) do
            local id = row.theme or row.article
            check(not seen[id], what .. ": a row shown once going down: " .. id)
            seen[id] = true
            order[#order + 1] = id
        end
        check(#view[side].rows > 0 or view[side].count == 0, what .. ": rows on every screenful")
        from = NewsIndex.scroll(view, side, 1)
        if not from then break end
        args[side .. "_from"] = from
        view = NewsIndex.compose(args)
        sound(view, ed, args.box, what .. " down to " .. from, true, args.is_read)
    end
    check(view[side].last == view[side].count, what .. ": down stops at the last row")
    -- And up again, to the first
    local up = 0
    while true do
        from = NewsIndex.scroll(view, side, -1)
        if not from then break end
        up = up + 1
        check(up < 100, what .. ": the arrows end, up")
        args[side .. "_from"] = from
        view = NewsIndex.compose(args)
        sound(view, ed, args.box, what .. " up to " .. from, true, args.is_read)
    end
    check(view[side].from == 1, what .. ": up stops at the first row")
    return seen, order, screens
end

-- The example edition: everything fits, no arrows ----------------------------------------------
for _i, entry in ipairs(example.pages) do
    local view = NewsIndex.compose{ edition = example, box = BOX, theme = entry.theme }
    sound(view, example, BOX, "example, " .. entry.theme, true)
    check(view.theme == entry.theme, "example: the theme chosen")
    check(#view.left.rows == #example.pages and not view.left.bar and not view.right.bar, "example: all fits, no arrows")
    local order = newestFirst(example, entry)
    for i, row in ipairs(view.right.rows) do
        check(row.article == order[i], "example: the titles newest first")
        local shown = text(row.text.lines)
        check(shown == example.by_id[row.article].title or (#row.text.lines == 3 and shown:find("…$")),
            "example: the whole title, or three lines and …: " .. shown)
    end
    for i, row in ipairs(view.left.rows) do
        check(row.theme == example.pages[i].theme and text(row.text.lines) == NewsEdition.upper(example.theme_name[row.theme]),
            "example: the themes in the edition's order, their names in capitals")
    end
end
-- No theme, or one that isn't the edition's: the first
for _i, theme in ipairs{ false, "nessuno", 42 } do
    local view = NewsIndex.compose{ edition = example, box = BOX, theme = theme or nil }
    check(view.theme == example.pages[1].theme, "a theme not of the edition: the first, not " .. tostring(theme))
end
print("example: ok")

-- 20 themes, six long titles, twenty titles: every theme and every title reached ---------------
local big = twenty()
local args = { edition = big, box = BOX, theme = big.pages[1].theme }
local themes_seen, theme_order, left_screens = walk(big, args, "left", "20 themes")
check(left_screens >= 2, "20 themes: more than a screenful")
for i, entry in ipairs(big.pages) do
    check(themes_seen[entry.theme] and theme_order[i] == entry.theme, "every theme reached, in order: " .. entry.theme)
end
local most_right = 0
for _i, entry in ipairs(big.pages) do
    local seen, order, screens = walk(big, { edition = big, box = BOX, theme = entry.theme }, "right", "titles of " .. entry.theme)
    most_right = math.max(most_right, screens)
    check(#order == #entry.articles, entry.theme .. ": every title reached")
    for k, id in ipairs(newestFirst(big, entry)) do
        check(seen[id] and order[k] == id, entry.theme .. ": " .. id .. " in order")
    end
end
check(most_right >= 2, "the theme of twenty: more than a screenful")
-- The long titles: three lines, the third ending with "…"; one that needs three whole on them
check(NewsIndex.LINES == 3, "three lines at most")
local view = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[1].theme }
for _i, row in ipairs(view.right.rows) do
    check(#row.text.lines == 3 and text(row.text.lines):find("…$"), "a title of 300 characters: three lines and …")
    check(row.h == 4 * NewsFonts.lineHeight(row.text.role), "a row of three lines: them and a line's room")
end
do
    -- A word more at a time: one, two, three lines whole, and only then "…"
    local words, seen = {}, {}
    for k = 1, 60 do
        words[k] = "parola"
        local title = table.concat(words, " ")
        local ed = edition{ { id = "a", name = "Sport", titles = { title } } }
        local v = NewsIndex.compose{ edition = ed, box = BOX }
        sound(v, ed, BOX, "a title of " .. k .. " words", true)
        local lines = v.right.rows[1].text.lines
        local whole = #NewsText.left(title, v.right.w, NewsFonts.measure("index_article_bold"))
        seen[whole] = true
        check(#lines == math.min(whole, 3), "a title of " .. k .. " words: " .. #lines .. " lines of " .. whole)
        check((text(lines) == title) == (whole <= 3) and (text(lines):find("…$") ~= nil) == (whole > 3),
            "a title of " .. k .. " words: whole up to three lines, then …")
    end
    check(seen[3] and seen[4], "titles of three and of four lines tried")
end
-- The count under the twenty
view = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[2].theme }
check(view.right.bar and view.right.bar.count and view.right.count == 20, "twenty titles: arrows and a count")
print(string.format("20 themes: ok (left: %d screenfuls, %d themes on the first; right: up to %d; the twenty: «%s»)",
    left_screens, #NewsIndex.compose(args).left.rows, most_right, text(view.right.bar.count.lines)))

-- The count whole also under a narrow column (the themes'): the arrows give it some of their
-- width, the two as wide as each other, at least half their height
do
    local themes = {}
    for t = 1, 20 do themes[t] = { id = "t" .. t, name = t == 1 and "Economia" or "Auto", titles = { "Un titolo" } } end
    local short = edition(themes)
    local from = 1
    while from do
        local v = NewsIndex.compose{ edition = short, box = BOX, theme = "t1", left_from = from }
        sound(v, short, BOX, "a narrow column from " .. from, true)
        local b = v.left.bar
        check(b.up.w < b.h, "a narrow column: the arrows give the count some of their width")
        check(b.up.w == b.down.w and 2 * b.up.w >= b.h, "a narrow column: the arrows: " .. b.up.w .. ", " .. b.down.w)
        check(text(b.count.lines) == v.left.from .. " - " .. v.left.last .. " di 20", "a narrow column: the count whole: "
            .. text(b.count.lines))
        from = v.left.down_from
    end
    check(view.right.bar.up.w == view.right.bar.h, "a wide column: the arrows as wide as high")
end
print("narrow count: ok")

-- Another theme chosen: the themes' words stay where they are
do
    local first = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[1].theme, left_from = 1 }
    for _i, entry in ipairs(big.pages) do
        local other = NewsIndex.compose{ edition = big, box = BOX, theme = entry.theme, left_from = 1 }
        check(#other.left.rows == #first.left.rows, "another theme chosen: the same rows")
        for k, row in ipairs(other.left.rows) do
            check(row.y == first.left.rows[k].y and row.text.y == first.left.rows[k].text.y,
                "another theme chosen: no row moves: " .. entry.theme)
        end
    end
end
print("choosing: ok")

-- The first rows: by default the left column's screenful with the chosen theme ------------------
local last_theme = big.pages[#big.pages].theme
view = NewsIndex.compose{ edition = big, box = BOX, theme = last_theme }
local found = false
for _i, row in ipairs(view.left.rows) do found = found or row.theme == last_theme end
check(found and view.left.from > 1, "the last theme chosen: its screenful shown")
check(view.right.from == 1, "the right column from its first row")
-- Given, they're kept; out of range or not numbers, brought back
view = NewsIndex.compose{ edition = big, box = BOX, theme = last_theme, left_from = 1 }
check(view.left.from == 1, "a left_from given is kept")
sound(view, big, BOX, "the chosen theme scrolled away", true)
for _i, from in ipairs{ 0, -3, 999, "x", 0 / 0, 2.5, {}, math.huge, -math.huge, "3" } do
    local what = "first rows " .. tostring(from)
    local ok, made = pcall(NewsIndex.compose, { edition = big, box = BOX, theme = big.pages[2].theme, left_from = from,
                                                right_from = from })
    check(ok, what .. ": compose doesn't raise: " .. tostring(made))
    sound(made, big, BOX, what, true)
end
view = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[2].theme, left_from = 999, right_from = 999 }
check(view.left.from == view.left.count and view.right.from == view.right.count, "999: the last row")
view = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[2].theme, right_from = "3" }
check(view.right.from == 3, "\"3\": the third")
-- Not a number: as not given (the chosen theme's screenful at the left, the first at the right)
view = NewsIndex.compose{ edition = big, box = BOX, theme = last_theme, left_from = "x", right_from = {} }
check(view.left.from == NewsIndex.compose{ edition = big, box = BOX, theme = last_theme }.left.from
    and view.right.from == 1, "a first row that isn't a number: as none given")
print("first rows: ok")

-- show_chosen: the chosen theme's row always shown, its screenful if left_from leaves it out ----
local function shows(v, theme)
    for _i, row in ipairs(v.left.rows) do
        if row.theme == theme then return true end
    end
    return false
end
-- A smaller box (the status line set): the chosen theme last on its screenful drops off unless asked
local first = NewsIndex.compose{ edition = big, box = BOX, theme = big.pages[1].theme, left_from = 1 }
local last_row = first.left.rows[#first.left.rows].theme
local SMALLER = { x = BOX.x, y = BOX.y + 120, w = BOX.w, h = BOX.h - 120 }
view = NewsIndex.compose{ edition = big, box = SMALLER, theme = last_row, left_from = 1 }
check(not shows(view, last_row), "the case: in a box 120 px lower the last row of the screenful drops off")
check(view.left.from == 1, "not asked: left_from kept (the arrows may scroll the chosen theme away)")
view = NewsIndex.compose{ edition = big, box = SMALLER, theme = last_row, left_from = 1, show_chosen = true }
check(shows(view, last_row), "show_chosen: the chosen theme shown in the lower box")
sound(view, big, SMALLER, "show_chosen in a lower box", true)
-- A name that fits a line in regular type and wraps in bold: the row grows when it's chosen.
-- Only in a column at its widest, half the box, held there by a longer name
local function lineWidth(role, s)
    local lines = NewsText.left(s, 100000, NewsFonts.measure(role), 1)
    return lines[1] and lines[1].width or 0
end
local LONG_NAME = ("Politica interna, giustizia e affari costituzionali "):rep(3)
local capped = NewsIndex.compose{ edition = edition{ { id = "t1", name = LONG_NAME, titles = { "Un titolo" } } }, box = BOX }
local left_w = capped.left.w
local wraps
for k = 1, 40 do
    for j = 0, 3 do
        local name = "Mondo " .. ("e"):rep(k) .. ("i"):rep(j)
        local upper = NewsEdition.upper(name)
        if not wraps and lineWidth("index_title", upper) <= left_w and lineWidth("index_title_bold", upper) > left_w then
            wraps = name
        end
    end
end
check(wraps, "a name that wraps in bold only")
local themes = { { id = "t1", name = LONG_NAME, titles = { "Un titolo" } } }
for t = 2, 20 do themes[t] = { id = "t" .. t, name = wraps, titles = { "Un titolo" } } end
local bold_ed = edition(themes)
local plain = NewsIndex.compose{ edition = bold_ed, box = BOX, theme = "t1", left_from = 1 }
check(plain.left.w == left_w and plain.left.bar, "the column at half the box, with arrows")
-- A box as much lower as the first screenful leaves free under its rows: they fill it
local col, last = plain.left, plain.left.rows[#plain.left.rows]
local TIGHT = { x = BOX.x, y = BOX.y, w = BOX.w, h = BOX.h - ((col.y + col.h - col.bar.h) - (last.y + last.h + 2)) }
plain = NewsIndex.compose{ edition = bold_ed, box = TIGHT, theme = "t1", left_from = 1 }
check(plain.left.rows[#plain.left.rows].theme == last.theme, "the same rows in the lower box")
local last_plain = last.theme
check(last_plain ~= "t1" and #plain.left.rows[2].text.lines == 1, "the name on one line in regular type")
view = NewsIndex.compose{ edition = bold_ed, box = TIGHT, theme = last_plain, left_from = 1 }
check(not shows(view, last_plain), "the case: chosen, its name in bold on two lines, the row drops off")
view = NewsIndex.compose{ edition = bold_ed, box = TIGHT, theme = last_plain, left_from = 1, show_chosen = true }
check(shows(view, last_plain), "show_chosen: the chosen theme in bold shown")
sound(view, bold_ed, TIGHT, "show_chosen, a name wrapping in bold", true)
-- Every theme chosen from every first row, in boxes of every height: shown whenever its row fits
for _i, entry in ipairs(bold_ed.pages) do
    for from = 1, #bold_ed.pages do
        for _j, h in ipairs{ 1355, 1235, 900, 400 } do
            local b = { x = 0, y = 260, w = 1264, h = h }
            local v = NewsIndex.compose{ edition = bold_ed, box = b, theme = entry.theme, left_from = from, show_chosen = true }
            check(shows(v, entry.theme), "show_chosen: " .. entry.theme .. " from " .. from .. " in " .. h)
            sound(v, bold_ed, b, "show_chosen " .. entry.theme .. " from " .. from .. " in " .. h, true)
        end
    end
end
print("show_chosen: ok")

-- The left column: as wide as its widest name in bold, the margins as they are; capitals ------
local SIDE, GUTTER = Theme.dp(NewsLayout.SIDE), Theme.dp(NewsLayout.GUTTER)
local function margins(v, what)
    check(v.left.x == BOX.x + SIDE and v.right.x == v.left.x + v.left.w + GUTTER
        and v.right.x + v.right.w == BOX.x + BOX.w - SIDE, what .. ": the margins at both sides as they are")
end
local wide = edition{ { id = "sport", name = "Sport", titles = { "Un titolo" } },
                      { id = "economia", name = "Economia e finanza", titles = { "Un altro titolo" } } }
view = NewsIndex.compose{ edition = wide, box = BOX, theme = "sport" }
sound(view, wide, BOX, "Sport and Economia e finanza", true)
check(view.left.w == lineWidth("index_title_bold", "ECONOMIA E FINANZA"),
    "as wide as «ECONOMIA E FINANZA» in bold: " .. view.left.w)
margins(view, "Sport and Economia e finanza")
check(#rowOf(view.left, "theme", "economia").text.lines == 1, "the widest name on one line")
local narrow = edition{ { id = "sport", name = "Sport", titles = { "Un titolo" } },
                        { id = "estero", name = "Estero", titles = { "Un altro titolo" } } }
local slim = NewsIndex.compose{ edition = narrow, box = BOX, theme = "sport" }
sound(slim, narrow, BOX, "Sport and Estero", true)
check(slim.left.w < view.left.w and slim.left.w == math.max(lineWidth("index_title_bold", "SPORT"),
    lineWidth("index_title_bold", "ESTERO")), "Sport and Estero: narrower, the wider of the two in bold")
margins(slim, "Sport and Estero")
check(slim.right.w > view.right.w, "the titles take the rest")
-- A name of 200 characters: half the box at most, the name on three lines
local huge_name = ("Intelligenza artificiale e "):rep(8):sub(1, 200)
local huge = edition{ { id = "sport", name = "Sport", titles = { "Un titolo" } },
                      { id = "lungo", name = huge_name, titles = { "Un altro titolo" } } }
view = NewsIndex.compose{ edition = huge, box = BOX, theme = "sport" }
sound(view, huge, BOX, "a name of 200 characters", true)
check(view.left.x + view.left.w <= BOX.x + BOX.w / 2, "a name of 200 characters: within half the box")
check(#rowOf(view.left, "theme", "lungo").text.lines == 3, "a name of 200 characters: on three lines")
-- Capitals, Italian's too
local city = edition{ { id = "citta", name = "Città", titles = { "Un titolo" } } }
view = NewsIndex.compose{ edition = city, box = BOX }
check(text(view.left.rows[1].text.lines) == "CITTÀ", "«Città»: " .. text(view.left.rows[1].text.lines))
print("left column: ok")

-- A column so low that a row of three lines doesn't fit in it, one of a line does: the row isn't
-- drawn, the arrows go past it both ways, and the chosen theme after it is still found ----------
do
    local low = edition{
        { id = "t1", name = huge_name, titles = { "Primo", LONG_TITLE, "Terzo", LONG_TITLE, LONG_TITLE, "Sesto" } },
        { id = "t2", name = "Sport", titles = { "Un titolo" } }, { id = "t3", name = huge_name, titles = { "Un titolo" } },
        { id = "t4", name = "Estero", titles = { "Un titolo" } } }
    local lh = NewsFonts.lineHeight("index_title_bold")
    local b = { x = 0, y = 260, w = 1264, h = 5 * lh }
    for _i, case in ipairs{ { "left", "theme", { t2 = true, t4 = true } },
                            { "right", "article", { [hex(1)] = true, [hex(3)] = true, [hex(6)] = true } } } do
        local side, key, short = case[1], case[2], case[3]
        local from, steps, shown = 1, 0, {}
        local v
        while from do
            steps = steps + 1
            check(steps < 20, "a low column, " .. side .. ": the arrows end")
            v = NewsIndex.compose{ edition = low, box = b, theme = "t1", [side .. "_from"] = from }
            sound(v, low, b, "a low column, " .. side .. " from " .. from)
            check(v[side].bar, "a low column, " .. side .. ": arrows")
            for _j, row in ipairs(v[side].rows) do shown[row[key]] = true end
            from = NewsIndex.scroll(v, side, 1)
        end
        for id in pairs(short) do check(shown[id], "a low column, " .. side .. ": reached past the high rows: " .. id) end
        for id in pairs(shown) do check(short[id], "a low column, " .. side .. ": a row that doesn't fit isn't drawn: " .. id) end
        steps = 0
        while NewsIndex.scroll(v, side, -1) do
            steps = steps + 1
            check(steps < 20, "a low column, " .. side .. ": the arrows end, up")
            v = NewsIndex.compose{ edition = low, box = b, theme = "t1", [side .. "_from"] = NewsIndex.scroll(v, side, -1) }
            sound(v, low, b, "a low column, " .. side .. " up " .. steps)
        end
        check(v[side].from == 1, "a low column, " .. side .. ": up to the first row")
    end
    for _i, theme in ipairs{ "t2", "t4" } do
        for _j, from in ipairs{ false, 1, 3 } do
            local v = NewsIndex.compose{ edition = low, box = b, theme = theme, left_from = from or nil, show_chosen = true }
            sound(v, low, b, "a low column, " .. theme .. " chosen")
            check(rowOf(v.left, "theme", theme), "a low column: the chosen " .. theme .. " shown, past the high rows")
        end
    end
    -- Chosen but too high to be drawn: its place in the column all the same
    local v = NewsIndex.compose{ edition = low, box = b, theme = "t3" }
    sound(v, low, b, "a low column, a high one chosen")
    check(v.left.from == 3, "a low column: from the chosen row that doesn't fit: " .. v.left.from)
end
print("low columns: ok")

-- The titles: newest first, bold unless read, no dot ------------------------------------------
local timed = edition{ { id = "a", name = "Sport", new = true, times = { 100, 300, 200, 300, 50 },
                         titles = { "Il primo", "Il secondo", "Il terzo", "Il quarto", "Il quinto" } } }
view = NewsIndex.compose{ edition = timed, box = BOX }
local got = {}
for i, row in ipairs(view.right.rows) do got[i] = text(row.text.lines) end
check(table.concat(got, ", ") == "Il secondo, Il quarto, Il terzo, Il primo, Il quinto",
    "newest first, the edition's order between equals: " .. table.concat(got, ", "))
for _i, row in ipairs(view.right.rows) do
    check(timed.by_id[row.article].new and row.dot == nil, "no dot, though new")
    check(row.text.role == "index_article_bold", "nothing read: all bold")
end
local read = { [hex(2)] = true, [hex(5)] = true }
local function is_read(id) return read[id] == true end
view = NewsIndex.compose{ edition = timed, box = BOX, is_read = is_read }
sound(view, timed, BOX, "some read", true, is_read)
for _i, row in ipairs(view.right.rows) do
    check(row.text.role == (read[row.article] and "index_article" or "index_article_bold"),
        "read in regular, not read in bold: " .. text(row.text.lines))
end
-- Read or not, the same rows in the same places
local unread = NewsIndex.compose{ edition = timed, box = BOX }
for i, row in ipairs(view.right.rows) do
    check(row.y == unread.right.rows[i].y and row.h == unread.right.rows[i].h, "the same places, read or not")
end
walk(big, { edition = big, box = BOX, theme = big.pages[2].theme, is_read = function(id) return id < hex(25) end },
    "right", "the twenty, some read")
print("titles: ok")

-- The articles saved from Safari, joined to the edition: its last theme, the last saved first, in
-- bold until read, the other themes as they were
do
    local NewsSaved = require("pockobook/newssaved")
    local before = NewsIndex.compose{ edition = example, box = BOX }
    local articles = {}
    for i = 1, 3 do
        articles[i] = { id = hex(0xa000 + i), saved = 1797312600 - i * 60, title = "Salvato " .. i, outlet = "Il Sito",
                        blocks = array{ { kind = "text", text = "Testo" } } }
    end
    NewsSaved.join(example, assert(NewsSaved.read(json.encode{ version = 1, pending = 0, failed = array{},
        articles = array(articles) })))
    local function read_one(id) return id == hex(0xa002) end
    local v = NewsIndex.compose{ edition = example, box = BOX, theme = NewsSaved.THEME, is_read = read_one }
    sound(v, example, BOX, "Safari", true, read_one)
    local rows = v.left.rows
    check(#rows == #before.left.rows + 1 and text(rows[#rows].text.lines) == "SAFARI" and v.theme == NewsSaved.THEME,
        "SAFARI last: " .. text(rows[#rows].text.lines))
    for i, row in ipairs(before.left.rows) do check(rows[i].theme == row.theme, "the other themes in their order") end
    for i, row in ipairs(v.right.rows) do
        check(row.article == articles[i].id and row.text.role == (i == 2 and "index_article" or "index_article_bold"),
            "the last saved first, in bold until read")
    end
    NewsSaved.join(example, nil)
end
print("safari: ok")

-- Hostile editions and boxes ---------------------------------------------------------------------
local WORD = ("x"):rep(400)
local hostile = {
    { "one word of 400 characters", edition{
        { id = "a", name = WORD, titles = { WORD, WORD, "Breve" } }, { id = "b", name = "Sport", titles = { WORD } } } },
    { "empty names and titles", edition{
        { id = "a", name = "", titles = { "", "", "Un titolo" } }, { id = "b", name = "", titles = { "" } } } },
    { "no themes", { id = "2026-12-16-0630", pages = {}, themes = {}, theme_name = {}, by_id = {},
                     front = { secondary = {}, briefs = {} } } },
    { "a theme with no articles", { id = "2026-12-16-0630", pages = { { theme = "a", articles = {} } },
        themes = { { id = "a", name = "Vuoto" } }, theme_name = { a = "Vuoto" }, by_id = {},
        front = { secondary = {}, briefs = {} } } },
    { "20 themes", big },
}
local boxes = {
    { "the reader's", BOX, true }, { "50 px high", { x = 0, y = 300, w = 1264, h = 50 } },
    { "80 px wide", { x = 0, y = 260, w = 80, h = 1355 } }, { "80 x 50", { x = 20, y = 30, w = 80, h = 50 } },
    { "nothing", { x = 0, y = 0, w = 0, h = 0 } }, { "300 x 300", { x = 10, y = 10, w = 300, h = 300 } },
    { "200 high", { x = 0, y = 0, w = 1264, h = 200 } },
}
local composed = 0
for _i, case in ipairs(hostile) do
    local ed = case[2]
    local choices = { false }
    for _j, entry in ipairs(ed.pages) do choices[#choices + 1] = entry.theme end
    for _j, b in ipairs(boxes) do
        for _k, theme in ipairs(choices) do
            for _l, from in ipairs{ false, 1, 2, 999 } do
                local what = string.format("%s, %s box, theme %s, from %s", case[1], b[1], tostring(theme), tostring(from))
                local ok, made = pcall(NewsIndex.compose, { edition = ed, box = b[2], theme = theme or nil,
                                                            left_from = from or nil, right_from = from or nil })
                check(ok, what .. ": compose doesn't raise: " .. tostring(made))
                sound(made, ed, b[2], what, b[3])
                composed = composed + 1
                -- Every arrow followed: nothing raises, nothing without end
                for _m, side in ipairs{ "left", "right" } do
                    local steps, v = 0, made
                    while NewsIndex.scroll(v, side, 1) and steps < 100 do
                        steps = steps + 1
                        v = NewsIndex.compose{ edition = ed, box = b[2], theme = theme or nil,
                                               [side .. "_from"] = NewsIndex.scroll(v, side, 1) }
                        sound(v, ed, b[2], what .. ", " .. side .. " down " .. steps, b[3])
                    end
                    check(steps < 100, what .. ": the arrows end")
                end
            end
        end
    end
end
-- In the reader's box the hostile editions still show every theme and title
for _i, case in ipairs(hostile) do
    local ed = case[2]
    if #ed.pages > 0 then
        local seen = walk(ed, { edition = ed, box = BOX }, "left", case[1] .. ", themes")
        for _j, entry in ipairs(ed.pages) do
            check(seen[entry.theme], case[1] .. ": theme reached")
            local titles = walk(ed, { edition = ed, box = BOX, theme = entry.theme }, "right", case[1] .. ", titles")
            for _k, id in ipairs(entry.articles) do check(titles[id], case[1] .. ": title reached") end
        end
    end
end
view = NewsIndex.compose{ edition = hostile[3][2], box = BOX }
check(view.theme == nil and #view.left.rows == 0 and #view.right.rows == 0 and #view.rules == 0, "no themes: an empty index")
view = NewsIndex.compose{ edition = hostile[4][2], box = BOX }
check(view.theme == "a" and #view.left.rows == 1 and #view.right.rows == 0, "a theme with no articles: its row, no titles")
-- Nothing given: nothing raised
for _i, bad in ipairs{ {}, { edition = example }, { edition = example, box = "x" }, { box = BOX } } do
    local ok, made = pcall(NewsIndex.compose, bad)
    check(ok and made and made.left and made.right, "compose with too little doesn't raise: " .. tostring(made))
    NewsIndex.paint(Fake.bb(), made)
end
check(pcall(NewsIndex.paint, Fake.bb(), nil) and pcall(NewsIndex.paint, Fake.bb(), {}), "paint with no view doesn't raise")
check(NewsIndex.scroll(nil, "left", 1) == nil and NewsIndex.scroll(view, "up", 1) == nil
    and NewsIndex.scroll(view, "left", 7) == nil, "scroll with nonsense: nil")
print("hostile: ok (" .. composed .. " indexes)")

print("ok")
