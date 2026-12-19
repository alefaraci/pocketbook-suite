-- PocKoBook: the front page of a News edition (pockobook/newslayout.lua) off the reader, on
-- the stand-in KOReader (prove/finto-koreader.lua): the server's example edition (six boxes,
-- two briefs), the same with two boxes and the rest briefs, one of tomorrow's (six boxes,
-- twelve long briefs), long texts (a summary that doesn't fit two lines, a title of 400
-- characters in a box), the fullest page the reader must hold (a lead of four title lines and
-- six boxes of four each, with the status line too), one to six boxes, briefs that fit to the
-- pixel or not, a brief's theme in italics before its title, with its full stop, on its baseline
-- (a long name, one that nearly fills the line, none, no title), the double rules, no lead, no brief, no box, nothing at all, empty strings, and boxes smaller
-- than the reader's (600x800, 300x300, nonsense). For each: one page, every block inside the
-- box and none touching another, rules and heading inside it and over no block, `at` giving
-- each block's article on it and nil between them, the page painted inside the box with no
-- word cut short and nothing measured. The widths are the stand-in's rough ones: this says
-- that nothing fails and nothing falls outside its place, not how the page looks.
-- From the repository's root:   luajit prove/prova-news-pagine.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()

-- Every width asked of the fonts, to see that paint asks none (not those the stand-in's
-- Draw.text asks for itself, to note whether a word has room)
local textWidth, drawText = kit.Draw.textWidth, kit.Draw.text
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

-- KOReader's TextWidget as Draw.text centres it in a line, as far as where its baseline is: its
-- height and baseline from the face, each weight its own
package.loaded["ui/widget/textwidget"] = {
    new = function(_self, o)
        local bold = o.face.bold
        function o:getSize() return { w = 10, h = math.ceil(self.face.px * (bold and 1.4 or 1.5)) + 10 } end
        function o:getBaseline() return math.floor(self.face.px * (bold and 1.02 or 1.1) + 0.5) + 5 end
        function o:free() end
        return o
    end,
}

local json = require("json")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsLayout = require("pockobook/newslayout")
local Theme = kit.Theme

local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
local example_text = file:read("*a")
file:close()
local example = assert(NewsEdition.read(example_text))
-- The example with two boxes: its other four the first of the briefs
local two_boxes = (function()
    local e = json.decode(example_text)
    local front = e.front
    while #front.secondary > 2 do table.insert(front.briefs, 1, table.remove(front.secondary)) end
    return assert(NewsEdition.read(json.encode(e)))
end)()

-- The page's room as the screen gives it on the reader (1264 x 1680): under the firmware's
-- status bar, the header and the band with the date, down to the screen's foot
local BOX_Y = Theme.status_bar_height + Theme.line + Theme.status_bar_height_panel + 2 * Theme.dp(6)
    + NewsFonts.lineHeight("band")
local BOX = { x = 0, y = BOX_Y, w = Fake.width, h = Fake.height - BOX_Y }
local PARTS = { theme_name = true, title = true, summary = true, bullet = true, brief = true }

local function compose(edition, box) return NewsLayout.compose{ edition = edition, box = box or BOX } end

-- Editions built here ----------------------------------------------------------------------

local function array(t) return setmetatable(t, { __jsontype = "array" }) end
local function hex(n) return string.format("%012x", n) end

-- An article; o may change its title and summary
local function article(n, theme, o)
    o = o or {}
    return {
        id = hex(n), theme = theme,
        title = o.title or ("Il titolo dell'articolo numero " .. n .. " sul tema " .. theme),
        summary = o.summary or ("Il sommario dell'articolo " .. n .. ", in due o tre righe, con quello che serve "
            .. "sapere prima di aprirlo."),
        paragraphs = array{ "Il testo." }, time = 1797305000, written = true, new = n % 2 == 0,
        sources = array{ { outlet = "Ansa", title = "Un titolo" } },
        photo = { file = hex(n) .. ".jpg", w = 1200, h = 675, credit = "Ansa" },
    }
end

-- themes: { { id, name, articles = { article... } }... }; front: { lead, secondary, briefs }
local function edition(themes, front)
    local obj = { v = 1, id = "2026-12-16-0630", made = 1797312600, kind = "morning", themes = array{},
                  articles = array{}, pages = array{},
                  front = { lead = front.lead, secondary = array(front.secondary or {}),
                            briefs = array(front.briefs or {}) } }
    for i, theme in ipairs(themes) do
        obj.themes[i] = { id = theme.id, name = theme.name }
        local ids = array{}
        for _j, a in ipairs(theme.articles) do
            obj.articles[#obj.articles + 1] = a
            ids[#ids + 1] = a.id
        end
        obj.pages[i] = { theme = theme.id, articles = ids }
    end
    local ed, why = NewsEdition.read(json.encode(obj))
    check(ed, "a built edition is read: " .. tostring(why))
    return ed
end

local LONG_TITLE = ("Un titolo molto lungo che occupa molte righe "):rep(10):sub(1, 400)
local LONG = ("Una frase lunga per il sommario che non finisce mai e va avanti ancora "):rep(12)
local BRIEF_TITLE = "La notizia breve di oggi raccontata in un titolo lungo che va su due righe e anche "
    .. "oltre, se la pagina fosse stretta come una colonna di giornale di una volta"
check(#LONG_TITLE == 400, "400 characters")

-- Tomorrow's edition: 13 themes of 15 articles, the lead, `boxes` boxes and `briefs` briefs;
-- o may change the lead's and the boxes' articles (lead: false for none)
local function tomorrow(boxes, briefs, o)
    o = o or {}
    local themes, n = {}, 0
    for t = 1, 13 do
        local theme = { id = "tema-" .. t, name = "Tema " .. t, articles = {} }
        for k = 1, 15 do
            n = n + 1
            local opt
            if t == 1 and k == 1 then opt = o.lead_o end
            if t >= 2 and t <= 7 and k == 1 then opt = o.box_o end
            if k >= 2 then opt = { title = BRIEF_TITLE } end
            theme.articles[k] = article(n, theme.id, opt)
        end
        themes[t] = theme
    end
    local secondary, brief_ids = {}, {}
    for b = 1, boxes do secondary[b] = hex((b) * 15 + 1) end
    for b = 1, briefs do brief_ids[b] = hex((b % 13) * 15 + 1 + 1 + math.floor(b / 13)) end
    return edition(themes, { lead = o.lead ~= false and hex(1) or nil, secondary = secondary, briefs = brief_ids })
end

-- Reading a page --------------------------------------------------------------------------------

-- A list of lines as its words' text, joined by spaces
local function text(lines)
    local out = {}
    for _i, line in ipairs(lines or {}) do
        for _j, word in ipairs(line.words) do out[#out + 1] = word.text end
    end
    return table.concat(out, " ")
end

local function partsOf(block, kind)
    local out = {}
    for _i, part in ipairs(block.parts) do
        if part.kind == kind then out[#out + 1] = part end
    end
    return out
end

local function lines(block, kind) return #(partsOf(block, kind)[1] or { lines = {} }).lines end

local function kindsOf(block)
    local out = {}
    for _i, part in ipairs(block.parts) do out[#out + 1] = part.kind end
    return table.concat(out, " ")
end

local function lastWord(part)
    local l = part.lines[#part.lines]
    return l.words[#l.words].text
end
local function ellipsis(part) return lastWord(part):sub(-#"…") == "…" end

-- Where the baseline of a part's first line is, as Draw.text sets it
local function baseline(part)
    local tw = require("ui/widget/textwidget"):new{ text = "Ag", face = NewsFonts.face(part.role) }
    return part.y + math.floor((NewsFonts.lineHeight(part.role) - tw:getSize().h) / 2) + tw:getBaseline()
end

local function inside(r, box)
    return r.x >= box.x and r.y >= box.y and r.x + r.w <= box.x + box.w and r.y + r.h <= box.y + box.h
        and r.w >= 0 and r.h >= 0
end

-- Whether two rects share a pixel or touch
local function touch(a, b)
    return a.x <= b.x + b.w and b.x <= a.x + a.w and a.y <= b.y + b.h and b.y <= a.y + a.h
end
-- Whether they share a pixel
local function overlap(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function rect(r) return string.format("%d,%d %dx%d", r.x, r.y, r.w, r.h) end

local function ids(page)
    local out = {}
    for _i, block in ipairs(page.blocks) do out[#out + 1] = block.article end
    return table.concat(out, " ")
end

-- The blocks by what they are: the briefs (a bullet), the lead (across the width), the boxes
-- (less than half of it)
local function sorted(page)
    local out = { boxes = {}, briefs = {} }
    local widest = 0
    for _i, block in ipairs(page.blocks) do widest = math.max(widest, block.rect.w) end
    for _i, block in ipairs(page.blocks) do
        if #partsOf(block, "bullet") > 0 then
            out.briefs[#out.briefs + 1] = block
        elseif 2 * block.rect.w < widest then
            check((partsOf(block, "title")[1] or { role = "box_title" }).role == "box_title", "a box's title role")
            out.boxes[#out.boxes + 1] = block
        else
            check(not out.lead, "one lead at most")
            out.lead = block
        end
    end
    return out
end

-- Rules: across and down (a line thick, as the rows' across; the double ones' are thicker)
local function rules(page)
    local across, down = {}, {}
    for _i, rule in ipairs(page.rules) do
        if rule.w > rule.h and rule.h <= NewsLayout.THICK then across[#across + 1] = rule else down[#down + 1] = rule end
    end
    table.sort(across, function(a, b) return a.y < b.y end)
    return across, down
end

-- The checks every page must pass, and the page painted
local function sound(page, ed, box, what)
    box = box or BOX
    check(type(page) == "table" and page.box and page.blocks and page.rules and page.heads, what .. ": a page")
    local all, seen = {}, {}
    for i, block in ipairs(page.blocks) do
        local at = what .. ": block " .. i
        check(ed.by_id[block.article], at .. ": an article of the edition")
        check(not seen[block.article], at .. ": once on the page")
        seen[block.article] = true
        check(inside(block.rect, box), at .. ": inside the box: " .. rect(block.rect))
        check(block.rect.h > 0 and block.rect.w > 0, at .. ": not empty, so it can be tapped")
        for j, part in ipairs(block.parts) do
            check(PARTS[part.kind], at .. " part " .. j .. ": a known kind " .. tostring(part.kind))
            check(inside(part, block.rect), at .. " part " .. j .. " (" .. part.kind .. ") inside its block: "
                .. rect(part) .. " in " .. rect(block.rect))
            for _k, line in ipairs(part.lines) do
                check(line.width <= part.w, at .. " (" .. part.kind .. "): a line within its part: " .. line.width
                    .. " in " .. part.w)
            end
            check(#part.lines * NewsFonts.lineHeight(part.role) == part.h, at .. ": h of its lines")
        end
        for _k, other in ipairs(all) do
            check(not touch(block.rect, other), at .. ": touches no other block: " .. rect(block.rect) .. " / "
                .. rect(other))
        end
        all[#all + 1] = block.rect
    end
    for i, rule in ipairs(page.rules) do
        check(inside(rule, box), what .. ": rule " .. i .. " inside the box")
        check(rule.w == Theme.line or rule.h == Theme.line or rule.h == NewsLayout.THIN or rule.h == NewsLayout.THICK,
            what .. ": rule " .. i .. " a line thin, or one of a double rule's")
        for _k, r in ipairs(all) do check(not overlap(rule, r), what .. ": rule " .. i .. " over no block") end
    end
    for i, head in ipairs(page.heads) do
        check(head.kind == "heading" and inside(head, box), what .. ": heading " .. i .. " inside the box")
        for _k, line in ipairs(head.lines) do check(line.width <= head.w, what .. ": a heading within its width") end
        for _k, r in ipairs(all) do check(not touch(head, r), what .. ": heading " .. i .. " touches no block") end
        for _k, rule in ipairs(page.rules) do check(not overlap(head, rule), what .. ": heading " .. i .. " over no rule") end
    end
    -- The front's articles in their order: the lead, the boxes, a first run of the briefs
    local parts = sorted(page)
    local want = {}
    if parts.lead then want[1] = ed.front.lead end
    for i = 1, #parts.boxes do want[#want + 1] = ed.front.secondary[i] end
    for i = 1, #parts.briefs do want[#want + 1] = ed.front.briefs[i] end
    check(ids(page) == table.concat(want, " "), what .. ": the lead, the boxes, the briefs in order: " .. ids(page))
    -- at: a block's centre and corners are its article; every other point of the box nothing
    for _i, block in ipairs(page.blocks) do
        local r = block.rect
        for _j, p in ipairs{ { r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2) }, { r.x, r.y },
                             { r.x + r.w - 1, r.y + r.h - 1 } } do
            check(NewsLayout.at(page, { x = p[1], y = p[2] }) == block.article, what .. ": at on a block")
        end
    end
    local step = math.max(1, math.floor(math.min(box.w, box.h) / 97))
    for y = box.y, box.y + box.h - 1, step do
        for x = box.x, box.x + box.w - 1, step do
            local under
            for _i, block in ipairs(page.blocks) do
                local r = block.rect
                if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then under = block.article end
            end
            if NewsLayout.at(page, { x = x, y = y }) ~= under then
                check(false, what .. string.format(": at %d,%d gives %s, not %s", x, y,
                    tostring(NewsLayout.at(page, { x = x, y = y })), tostring(under)))
            end
        end
    end
    check(NewsLayout.at(page, { x = -5, y = -5 }) == nil, what .. ": at outside: nil")
    -- Painted: inside the box, nothing cut, nothing measured, no picture, no dot
    Fake.reset()
    local before = widths_asked
    NewsLayout.paint(Fake.bb(), page)
    check(widths_asked == before, what .. ": paint measures nothing")
    local out = Fake.outside(box)
    check(#out == 0, what .. ": painted inside the box:\n" .. table.concat(out, "\n"))
    check(#Fake.cut() == 0, what .. ": no word cut short:\n" .. table.concat(Fake.cut(), "\n"))
    for _i, call in ipairs(Fake.calls) do
        check(call.kind ~= "picture" and call.kind ~= "circle", what .. ": no photo, no dot: " .. call.kind)
    end
    return parts
end

-- Whether a double rule, and no other, is between what ends at `top` and what starts at `bottom`:
-- the upper line `upper` thick and the lower `lower`, the white between them DOUBLE and never
-- thinner than the thick one, as far from what is above as from what is below
check(NewsLayout.THIN == 2 and NewsLayout.THICK == 3, "a double rule's lines: 2 and 3 pixels")
local function double(page, top, bottom, upper, lower)
    local between = {}
    for _i, rule in ipairs((rules(page))) do
        if rule.y >= top and rule.y < bottom then between[#between + 1] = rule end
    end
    local a, b = between[1], between[2]
    if #between ~= 2 or a.h ~= upper or b.h ~= lower or a.x ~= b.x or a.w ~= b.w then return false end
    local white = b.y - (a.y + a.h)
    return white == math.max(Theme.dp(NewsLayout.DOUBLE), NewsLayout.THICK) and a.y - top == bottom - (b.y + b.h)
end
-- The one before the boxes: the thick line below; the one before «IN BREVE»: above
local function doubleUnderLead(page, parts)
    return double(page, parts.lead.rect.y + parts.lead.rect.h, parts.boxes[1].rect.y, 2, 3)
end
local function doubleAbove(page)
    local top = 0
    for _i, block in ipairs(page.blocks) do
        if block.rect.y < page.heads[1].y then top = math.max(top, block.rect.y + block.rect.h) end
    end
    return double(page, top, page.heads[1].y, 3, 2)
end

-- The example edition, in the reader's box: the lead, the boxes two to a row, every brief -----------
local function bottom(p)
    local y = p.box.y
    for _i, block in ipairs(p.blocks) do y = math.max(y, block.rect.y + block.rect.h) end
    return y
end
-- The page of `ed`, the example's articles with `count` boxes (two to a row, none alone), checked
local function examplePage(ed, count, what)
    local page = compose(ed)
    local parts = sound(page, ed, nil, what)
    local lead, b = parts.lead, parts.boxes
    check(lead and lead.article == ed.front.lead, what .. ": the lead first")
    check(lead.rect.x == BOX.x + Theme.dp(26) and lead.rect.w == BOX.w - 2 * Theme.dp(26), what .. ": the lead across the box")
    check(kindsOf(lead) == "theme_name title summary", what .. ": the lead's parts: " .. kindsOf(lead))
    check(text(partsOf(lead, "theme_name")[1].lines) == NewsFonts.spaced("Estero"), what .. ": the lead's theme, spaced")
    check(partsOf(lead, "theme_name")[1].role == "theme" and partsOf(lead, "title")[1].role == "title"
        and partsOf(lead, "summary")[1].role == "summary", what .. ": the lead's roles")
    check(lines(lead, "title") <= 4 and lines(lead, "summary") <= 2, what .. ": the lead: at most 4 and 2 lines")
    check(#b == count and #ed.front.secondary == count, what .. ": its boxes: " .. #b)
    for i, block in ipairs(b) do
        check(kindsOf(block) == "theme_name title", what .. ": a box: theme and title only")
        check(partsOf(block, "title")[1].role == "box_title" and partsOf(block, "theme_name")[1].role == "theme",
            what .. ": a box's roles")
        if i % 2 == 0 then
            local left = b[i - 1].rect
            check(left.y == block.rect.y and left.h == block.rect.h and left.x + left.w < block.rect.x,
                what .. ": a row of two, as high")
        end
    end
    local across, down = rules(page)
    local first, last = b[1].rect, b[count].rect
    check(#down == 1 and down[1].x > first.x + first.w and down[1].x + down[1].w <= last.x
        and down[1].y == first.y and down[1].y + down[1].h == last.y + last.h,
        what .. ": the rule between the columns, as high as the rows")
    check(doubleUnderLead(page, parts), what .. ": a double rule under the lead, the lower line thicker")
    check(#page.heads == 1 and text(page.heads[1].lines) == NewsFonts.spaced("In breve") and page.heads[1].role == "theme",
        what .. ": the heading IN BREVE")
    -- (two under the lead, one between each two rows, two before IN BREVE)
    check(doubleAbove(page) and #across == count / 2 + 3, what .. ": a double rule before IN BREVE, the upper line "
        .. "thicker: " .. #across .. " rules across")
    check(page.heads[1].y > last.y + last.h, what .. ": IN BREVE under the boxes")
    check(#parts.briefs == #ed.front.briefs, what .. ": every brief: " .. #parts.briefs)
    for i, block in ipairs(parts.briefs) do
        local a = ed.by_id[ed.front.briefs[i]]
        local brief, bullet, name = partsOf(block, "brief")[1], partsOf(block, "bullet")[1], partsOf(block, "theme_name")[1]
        check(kindsOf(block) == "bullet theme_name brief", what .. ": a brief: bullet, theme, title: " .. kindsOf(block))
        check(text(bullet.lines) == "•" and bullet.role == "brief" and brief.role == "brief", what .. ": the bullet, the role")
        check(text(name.lines) == ed.theme_name[a.theme] .. "." and name.role == "brief_theme",
            what .. ": a brief's theme as it is written, with a full stop, in italics: " .. text(name.lines))
        check(text(brief.lines) == a.title, what .. ": a brief's title, its theme apart: " .. text(brief.lines))
        check(baseline(name) == baseline(brief) and name.x == brief.x, what .. ": the theme on the title's baseline")
        check(#brief.lines <= 2, what .. ": a brief in at most 2 lines")
        check(block.rect.x == lead.rect.x and block.rect.w == lead.rect.w, what .. ": a brief across the width")
        check(brief.x > bullet.x + bullet.w and brief.x == partsOf(parts.briefs[1], "brief")[1].x,
            what .. ": the text after the bullet")
        check(block.rect.y > page.heads[1].y, what .. ": under the heading")
    end
    print(string.format("%s: ok (lead %d px: title %d, summary %d lines; boxes %d px; %d briefs; %d px left of %d)", what,
        lead.rect.h, lines(lead, "title"), lines(lead, "summary"), first.h, #parts.briefs, BOX.y + BOX.h - bottom(page), BOX.h))
end
examplePage(example, 6, "example")
check(#two_boxes.front.briefs == 6, "the example with two boxes: six briefs")
examplePage(two_boxes, 2, "example, two boxes")
local page, parts, across, down

-- The lead's summary: two lines at most, "…" when it is longer -----------------------------------
do
    local ed = tomorrow(4, 0, { lead_o = { title = "Un titolo corto", summary = LONG } })
    page = compose(ed)
    parts = sound(page, ed, nil, "a long summary")
    local summary = partsOf(parts.lead, "summary")[1]
    check(#summary.lines == 2 and ellipsis(summary), "a long summary: 2 lines and …")
    check(lines(parts.lead, "title") == 1, "a short title: one line")
    ed = tomorrow(4, 0, { lead_o = { title = LONG_TITLE, summary = "Un sommario corto." } })
    page = compose(ed)
    parts = sound(page, ed, nil, "a long lead's title")
    local title = partsOf(parts.lead, "title")[1]
    check(#title.lines == 4 and ellipsis(title), "the lead's title: 4 lines and …")
    check(lines(parts.lead, "summary") == 1 and not ellipsis(partsOf(parts.lead, "summary")[1]), "a short summary: whole")
end
print("lead: ok")

-- Tomorrow's: six boxes in three rows, twelve long briefs, as many as fit whole ------------------------
check(NewsLayout.BOXES == 6, "six boxes at most")
do
    local ed = tomorrow(6, 12)
    check(#ed.front.secondary == 6 and #ed.front.briefs == 12, "six boxes and twelve briefs read")
    page = compose(ed)
    parts = sound(page, ed, nil, "tomorrow's")
    check(parts.lead and #parts.boxes == 6, "the lead and six boxes")
    local b = parts.boxes
    for i = 1, 5, 2 do
        check(b[i].rect.y == b[i + 1].rect.y and b[i].rect.h == b[i + 1].rect.h, "the two of a row level, as high")
        check(b[i].rect.x == b[1].rect.x and b[i + 1].rect.x == b[2].rect.x and b[i].rect.w == b[i + 1].rect.w, "two columns")
        check(i == 1 or b[i].rect.y > b[i - 2].rect.y + b[i - 2].rect.h, "three rows of two")
    end
    for _i, block in ipairs(b) do
        check(#partsOf(block, "summary") == 0 and #partsOf(block, "photo") == 0, "no summary, no photo in a box")
    end
    across, down = rules(page)
    check(#across == 6, "rules across: two under the lead, two between the rows, two before IN BREVE: " .. #across)
    for r = 1, 2 do
        local above, below = b[2 * r - 1].rect, b[2 * r + 1].rect
        local rule = across[r + 2]
        check(rule.y > above.y + above.h and rule.y + 1 < below.y and rule.h == 1, "a rule of a pixel between rows " .. r)
    end
    check(#down == 1 and down[1].w == 1 and down[1].y == b[1].rect.y and down[1].y + down[1].h == b[5].rect.y + b[5].rect.h,
        "the rule between the columns down the three rows, across the rules between them")
    check(doubleUnderLead(page, parts) and doubleAbove(page), "the double rules under the lead and before IN BREVE")
    local n = #parts.briefs
    check(n >= 1 and n < 12, "some of the twelve briefs, not all: " .. n)
    local last = parts.briefs[n]
    check(last.rect.y + last.rect.h <= BOX.y + BOX.h, "the last brief whole inside the box")
    check(lines(last, "brief") == 2, "a long brief: its two lines")
    -- The next one wouldn't have fitted whole
    local next_brief = NewsLayout.compose{ edition = ed, box = { x = BOX.x, y = BOX.y, w = BOX.w, h = 5000 } }
    local more = sorted(next_brief).briefs[n + 1]
    check(more and last.rect.y + last.rect.h + (more.rect.y - (sorted(next_brief).briefs[n].rect.y
        + sorted(next_brief).briefs[n].rect.h)) + more.rect.h > BOX.y + BOX.h, "the next one wouldn't fit whole")
    check(#sorted(next_brief).briefs == 12, "in a taller box all twelve")
    print(string.format("tomorrow's: ok (boxes %d, %d and %d px high; %d briefs of 12; %d px left)", b[1].rect.h,
        b[3].rect.h, b[5].rect.h, n, BOX.y + BOX.h - bottom(page)))
end

-- Fewer: the rows there are, an odd last one its half -----------------------------------------------
for _i, count in ipairs{ 1, 2, 3, 4, 5 } do
    local ed = tomorrow(count, 3)
    page = compose(ed)
    parts = sound(page, ed, nil, count .. " boxes")
    local b = parts.boxes
    check(#b == count, count .. " boxes: all there")
    across, down = rules(page)
    local in_rows, what = math.ceil(count / 2), count .. " boxes"
    -- (two under the lead, one between each two rows, two before IN BREVE)
    check(doubleUnderLead(page, parts) and doubleAbove(page), what .. ": the double rules")
    check(#across == in_rows + 3, what .. ": " .. in_rows .. " rows: " .. #across .. " rules across")
    for k = 2, count, 2 do check(b[k].rect.y == b[k - 1].rect.y, what .. ": two to a row") end
    if count % 2 == 1 then
        check(b[count].rect.x == b[1].rect.x and b[count].rect.w < parts.lead.rect.w / 2,
            what .. ": the last at the left, its half")
        check(count == 1 or b[count].rect.y > b[count - 1].rect.y, what .. ": the last in a row of its own")
    end
    -- The rule down: beside the rows of two, none beside a box alone
    local paired = count - count % 2
    check(#down == (paired > 0 and 1 or 0), what .. ": the rule down")
    if paired > 0 then
        check(down[1].y == b[1].rect.y and down[1].y + down[1].h == b[paired].rect.y + b[paired].rect.h,
            what .. ": the rule down the rows of two only")
    end
end
print("boxes: ok")

-- A title of 400 characters in a box: four lines and … -------------------------------------------
do
    local ed = tomorrow(6, 12, { box_o = { title = LONG_TITLE } })
    page = compose(ed)
    parts = sound(page, ed, nil, "400 characters in a box")
    check(#parts.boxes == 6, "400 characters in a box: six boxes")
    for _i, block in ipairs(parts.boxes) do
        local title = partsOf(block, "title")[1]
        check(#title.lines == 4 and ellipsis(title), "a box's title: 4 lines and …")
    end
end
print("long box titles: ok")

-- The fullest page: a lead of four title lines and its summary, six boxes of four lines each: on
-- the page as they are, with the status line too ------------------------------------------------
do
    local ed = tomorrow(6, 12, { lead_o = { title = LONG_TITLE, summary = LONG }, box_o = { title = LONG_TITLE } })
    local status_h = Theme.lineHeight("body_small") + 2 * Theme.dp(8) + Theme.line
    local under = { x = BOX.x, y = BOX.y + status_h, w = BOX.w, h = BOX.h - status_h }
    for what, box in pairs{ ["the fullest page"] = BOX, ["the fullest page under the status line"] = under } do
        page = compose(ed, box)
        parts = sound(page, ed, box, what)
        check(parts.lead and lines(parts.lead, "title") == 4 and lines(parts.lead, "summary") == 2,
            what .. ": the lead's four lines and two")
        check(#parts.boxes == 6, what .. ": six boxes: " .. #parts.boxes)
        for _i, block in ipairs(parts.boxes) do check(lines(block, "title") == 4, what .. ": four lines a box") end
        print(string.format("%s: ok (%d briefs, %d px left)", what, #parts.briefs, box.y + box.h - bottom(page)))
    end
end

-- The briefs: one that fits to the pixel is there; a pixel less and, with none, the page is the
-- one of an edition without briefs ----------------------------------------------------------------
do
    local ed, none = tomorrow(6, 12), tomorrow(6, 0)
    local edge = math.floor(NewsLayout.SPACE.edge * NewsFonts.lineHeight("space") + 0.5)
    local second = sorted(compose(ed)).briefs[2]
    local function boxTo(y) return { x = BOX.x, y = BOX.y, w = BOX.w, h = y + edge - BOX.y } end
    local box = boxTo(second.rect.y + second.rect.h)
    check(#sound(compose(ed, box), ed, box, "two briefs to the pixel").briefs == 2, "two briefs to the pixel: both")
    box.h = box.h - 1
    check(#sound(compose(ed, box), ed, box, "a pixel less").briefs == 1, "a pixel less: one")
    local first = sorted(compose(ed)).briefs[1]
    box = boxTo(first.rect.y + first.rect.h - 1)
    page = compose(ed, box)
    parts = sound(page, ed, box, "no brief fits")
    local without = compose(none, box)
    check(#parts.briefs == 0 and #page.heads == 0 and #parts.boxes == 6, "no brief fits: no IN BREVE, the six boxes")
    check(#page.rules == #without.rules and ids(page) == ids(without), "no brief fits: the page of no briefs")
end
print("briefs: ok")

-- A brief's theme: as it is written, with a full stop, in italics, on the first line of the title
-- and on its baseline; the title after a space, its second line back under the theme ---------------
do
    -- The one brief of an edition whose theme is `name`, its title `title`
    local function brief(name, title, box, what)
        local ed = edition({ { id = "a", name = name, articles = { article(1, "a", { title = title }) } } },
            { briefs = { hex(1) } })
        page = compose(ed, box)
        parts = sound(page, ed, box, what)
        check(#parts.briefs == 1, what .. ": the brief there")
        local block = parts.briefs[1]
        return { block = block, kinds = kindsOf(block), bullet = partsOf(block, "bullet")[1],
                 name = partsOf(block, "theme_name")[1], title = partsOf(block, "brief")[1] }
    end
    local LH = NewsFonts.lineHeight("brief")
    local GAP = NewsFonts.measure("brief")(" ")
    check(NewsLayout.THEME_GAP == nil, "the gap: the title's own word space")
    local function placed(b, what)
        check(b.kinds == "bullet theme_name brief", what .. ": " .. b.kinds)
        check(b.name.role == "brief_theme" and b.title.role == "brief" and #b.name.lines == 1, what .. ": the roles, the name on a line")
        check(baseline(b.name) == baseline(b.title) and baseline(b.bullet) == baseline(b.title), what .. ": one baseline")
        check(b.name.x == b.title.x and b.name.lines[1].words[1].x == 0 and b.name.x > b.bullet.x + b.bullet.w,
            what .. ": the name where the text starts")
        check(#b.title.lines <= 2 and b.block.rect.h == #b.title.lines * LH, what .. ": as high as its lines")
    end

    local b = brief("Estero", LONG_TITLE, nil, "a long brief")
    placed(b, "a long brief")
    check(text(b.name.lines) == "Estero." and text(page.heads[1].lines) == NewsFonts.spaced("In breve"),
        "a long brief: the theme's name with a full stop, not as the heading")
    check(b.title.lines[1].words[1].text == "Un" and b.title.lines[1].words[1].x == b.name.lines[1].width + GAP,
        "a long brief: the title after the name and a space")
    check(#b.title.lines == 2 and b.title.lines[2].words[1].x == 0 and ellipsis(b.title),
        "a long brief: the second line under the name, ending with …")
    b = brief("Estero", "Un titolo corto", nil, "a short brief")
    placed(b, "a short brief")
    check(text(b.title.lines) == "Un titolo corto" and #b.title.lines == 1, "a short brief: whole, on a line")
    b = brief("  Città e società ", "Un titolo corto", nil, "a name of three words")
    placed(b, "a name of three words")
    check(text(b.name.lines) == "Città e società.", "a name of three words, its ends trimmed: " .. text(b.name.lines))

    -- A name wider than the line: cut to it, the title from the second line
    b = brief(("Politica interna "):rep(20), "A noi " .. BRIEF_TITLE .. BRIEF_TITLE, nil, "a long name")
    placed(b, "a long name")
    check(ellipsis(b.name) and b.name.lines[1].width <= b.title.w, "a long name: cut to the line")
    check(#b.title.lines == 2 and #b.title.lines[1].words == 0 and b.title.lines[2].words[1].text == "A"
        and b.title.lines[2].words[1].x == 0 and ellipsis(b.title), "a long name: the title from the second line")
    -- (also where the cut leaves room for a narrow first word)
    for k = 1, 12 do
        b = brief(("i"):rep(k) .. ("w"):rep(200), "I due paesi", nil, "a long name, " .. k)
        check(ellipsis(b.name) and #b.title.lines[1].words == 0 and text(b.title.lines) == "I due paesi",
            "a long name, " .. k .. ": the title from the second line")
    end

    -- A name that leaves less than the title's first word: the word whole on the second line
    local room, full = b.title.w, nil
    for k = 1, 200 do
        local w = NewsFonts.measure("brief_theme")(("i"):rep(k) .. ".")
        if w <= room - GAP then full = ("i"):rep(k) end
    end
    b = brief(full, "Straordinariamente lunga la seduta", nil, "a name filling the line")
    placed(b, "a name filling the line")
    check(not ellipsis(b.name) and #b.title.lines[1].words == 0 and b.title.lines[2].words[1].text == "Straordinariamente"
        and text(b.title.lines) == "Straordinariamente lunga la seduta", "a name filling the line: the first word whole, below")

    -- No name, no title, neither
    for _i, none in ipairs{ "", "   " } do
        b = brief(none, "Un titolo corto", nil, "no name")
        check(b.kinds == "bullet brief" and b.title.lines[1].words[1].x == 0 and text(b.title.lines) == "Un titolo corto",
            "no name: the bullet and the title, as it starts")
        b = brief("Estero", none, nil, "no title")
        check(b.kinds == "bullet theme_name" and b.block.rect.h == LH and text(b.name.lines) == "Estero.",
            "no title: the bullet and the name, a line high")
        check(baseline(b.name) == baseline(b.bullet), "no title: the name on the bullet's baseline")
        check(brief(none, none, nil, "nothing").kinds == "bullet", "neither: the bullet")
    end

    -- Faces whose baselines differ (the plugin's font in place of a cut that isn't there): the
    -- higher lowered to the other, all of it in the block
    local real_baseline = NewsFonts.baseline
    for _i, off in ipairs{ 3, -3 } do
        NewsFonts.baseline = function(role) return real_baseline(role) + (role == "brief_theme" and off or 0) end
        b = brief("Estero", BRIEF_TITLE, nil, "baselines " .. off .. " apart")
        check(b.name.y + off == b.title.y and b.bullet.y == b.title.y, "baselines " .. off .. " apart: on one")
        check(math.min(b.name.y, b.title.y) == b.block.rect.y and b.block.rect.h == #b.title.lines * LH + math.max(0, off),
            "baselines " .. off .. " apart: the block as high as both")
    end
    NewsFonts.baseline = real_baseline

    -- Narrow boxes (narrower still, a page has nothing on it)
    for w = 260, 720, 23 do
        for _i, name in ipairs{ "Estero", "Intelligenza artificiale" } do
            local what = "a box " .. w .. " wide, " .. name
            placed(brief(name, BRIEF_TITLE, { x = 0, y = 100, w = w, h = 600 }, what), what)
        end
    end
end
print("briefs' themes: ok")

-- Parts missing: no lead, no briefs, no boxes, nothing -------------------------------------------
-- (no box without a lead: NewsEdition.read refuses one)
do
    local ed = tomorrow(4, 0)
    page = compose(ed)
    parts = sound(page, ed, nil, "no briefs")
    across = rules(page)
    check(#parts.briefs == 0 and #page.heads == 0 and #across == 3 and doubleUnderLead(page, parts),
        "no briefs: no IN BREVE, no double rule before it")
    ed = tomorrow(0, 4)
    page = compose(ed)
    parts = sound(page, ed, nil, "no boxes")
    across, down = rules(page)
    check(#parts.boxes == 0 and #down == 0 and #across == 2 and doubleAbove(page), "no boxes: the lead, the double, the briefs")
    -- (an edition NewsEdition.read would refuse)
    ed = tomorrow(4, 4)
    ed.front.lead = nil
    page = compose(ed)
    across = rules(page)
    check(#sorted(page).boxes == 4 and #across == 3 and across[1].h == 1 and doubleAbove(page),
        "boxes and no lead: no rule over the boxes")
    ed = tomorrow(0, 4, { lead = false })
    page = compose(ed)
    parts = sound(page, ed, nil, "briefs alone")
    check(#page.rules == 0 and #parts.briefs == 4 and page.heads[1].y < BOX.y + NewsFonts.lineHeight("space"),
        "briefs alone: IN BREVE on top, no rule")
    ed = tomorrow(0, 0, { lead = false })
    page = compose(ed)
    sound(page, ed, nil, "only the index's")
    check(#page.blocks == 0 and #page.rules == 0 and #page.heads == 0, "nothing on the front: an empty page")
    ed = edition({}, {})
    page = compose(ed)
    sound(page, ed, nil, "an empty edition")
    check(#page.blocks == 0 and #page.rules == 0 and #page.heads == 0, "an empty edition: an empty page")
    ed = edition({ { id = "solo", name = "Cronaca", articles = { article(9, "solo") } } }, { lead = hex(9) })
    page = compose(ed)
    parts = sound(page, ed, nil, "the lead alone")
    check(parts.lead and #page.rules == 0 and #page.blocks == 1, "the lead alone: no rule")
end
print("missing parts: ok")

-- Empty strings: an empty part takes no room; a block with nothing still opens its article ------------
do
    local function empty(n, o)
        local x = article(n, "a", o)
        x.photo = nil
        return x
    end
    local ed = edition({ { id = "a", name = "", articles = { empty(1, { title = "", summary = "   " }),
        empty(2, { title = "  ", summary = "" }), empty(3, { title = "", summary = "" }) } } },
        { lead = hex(1), secondary = { hex(2) }, briefs = { hex(3) } })
    page = compose(ed)
    parts = sound(page, ed, nil, "empty strings")
    check(#page.blocks == 3, "empty strings: every block still there")
    check(#partsOf(parts.lead, "title") == 0 and #partsOf(parts.lead, "summary") == 0
        and #partsOf(parts.lead, "theme_name") == 0, "an empty lead: no part")
    check(parts.lead.rect.h == NewsFonts.lineHeight("title"), "an empty lead: a line of its title high")
    check(kindsOf(parts.briefs[1]) == "bullet", "a brief of nothing: the bullet")
end
print("empty: ok")

-- Smaller boxes, and nonsense: never a raise, never a loop, never outside --------------------------
do
    local word = ("x"):rep(400)
    local themes = {}
    for t = 1, 3 do
        themes[t] = { id = "t" .. t, name = word, articles = {} }
        for k = 1, 6 do themes[t].articles[k] = article(t * 10 + k, "t" .. t, { title = word, summary = word }) end
    end
    local hard = edition(themes, { lead = hex(11), secondary = { hex(12), hex(21), hex(22), hex(31), hex(15), hex(34) },
                                   briefs = { hex(13), hex(14), hex(23), hex(24), hex(32), hex(33) } })
    local cases = { hard, example, two_boxes, tomorrow(6, 12), tomorrow(5, 12, { lead_o = { title = LONG_TITLE, summary = LONG },
        box_o = { title = LONG_TITLE } }), tomorrow(0, 12, { lead = false }), edition({}, {}) }
    for _i, box in ipairs{
        BOX, { x = 0, y = 100, w = 600, h = 800 }, { x = 0, y = 100, w = 300, h = 300 },
        { x = 0, y = 100, w = 1264, h = 50 }, { x = 0, y = 100, w = 80, h = 1400 }, { x = 0, y = 100, w = 1264, h = 300 },
        { x = 20, y = 300, w = 500, h = 700 },
    } do
        for k, ed in ipairs(cases) do
            local clock = os.clock()
            local ok, got = pcall(compose, ed, box)
            check(ok, "a small box doesn't raise: " .. tostring(got))
            check(os.clock() - clock < 2, "a small box: quick")
            sound(got, ed, box, "case " .. k .. " in a box " .. box.w .. "x" .. box.h)
        end
    end
    -- In 600x800 the lead stays, the boxes made to fit, nothing cut in the middle of the page
    local small = compose(tomorrow(6, 12), { x = 0, y = 0, w = 600, h = 800 })
    check(sorted(small).lead, "600x800: the lead stays")
    -- Nonsense: no raise, a page
    for _i, box in ipairs{
        { x = 0, y = 100, w = 1264, h = 0 }, { x = 0, y = 100, w = 0, h = 1400 }, { x = 0, y = 100, w = 10, h = 10 },
        { x = 0, y = 100, w = -50, h = -50 }, { x = 0 / 0, y = 0 / 0, w = 0 / 0, h = 0 / 0 }, {},
    } do
        local ok, got = pcall(compose, hard, box)
        check(ok and type(got) == "table" and got.blocks, "nonsense: no raise, a page: " .. tostring(got))
    end
end
print("small boxes: ok")

-- What the old pages had is gone -----------------------------------------------------------------
check(NewsLayout.footer == nil and NewsLayout.PHOTO_SHARE == nil and NewsLayout.SHRINK == nil
    and NewsLayout.PHOTO_FLOOR == nil and NewsLayout.DOT == nil, "no footer, no photos' shares, no dot")
print("ok")
