-- PocKoBook: the pages of a News article (pockobook/newsarticle.lua) off the reader, on the
-- stand-in KOReader (prove/finto-koreader.lua) and the Italian hyphenation patterns
-- (prove/dati/Italian.pattern): every article of the server's example edition, and articles
-- built for the edges (a one-line article, a title of 300 characters, 80 long paragraphs, an
-- empty paragraph, no photo, no sources, a photo with only its floor's room or less under the
-- title or a box lower than the title and the meta line, a box too small for a line), in the
-- box the screen gives an article. For each: every
-- piece inside the box and none over another, every page painted inside the box with no word
-- cut short, the text of the pages the article's paragraphs again, the sources whole on the
-- last pages. The photo at the right with the text beside it (1200x800, a portrait, a
-- paragraph ending beside it, one going on across the column a line height down), or across
-- the column with the text under it (3000x400); never
-- anywhere but on the first page. The page holding a page's first line, found in a
-- composition with less room and back, and with the photo gone. An article saved from Safari:
-- its headings, items, charts and tables in their order, a heading never at a page's end, a
-- picture never divided and reduced only as it must, with its caption, one not there left out.
-- The widths are the stand-in's rough ones: this says that nothing fails and nothing falls
-- outside its place, not how a page looks.
-- From the repository's root:   luajit prove/prova-news-articolo.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()

-- Draw.blitFrom, as the article's photo is drawn: noted as a picture
kit.Draw.blitFrom = function(bb, _src, x, y, _ox, _oy, w, h) kit.Draw.copyRaw(bb, nil, x, y, 0, 0, w, h) end
-- Every width asked of the fonts, to count them; not those the stand-in's Draw.text asks
-- for itself, to note whether a word has room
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

local NewsArticle = require("pockobook/newsarticle")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsHyphen = require("pockobook/newshyphen")

local italian = assert(NewsHyphen.load("prove/dati/Italian.pattern"))
local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
local example = file:read("*a")
file:close()
local edition = assert(NewsEdition.read(example))

-- The box the screen gives an article (pockobook/newsscreen.lua's layout, no status line):
-- under the status bar, its line, the header; above the footer (its rule, a row as high as
-- the footer's taller type, 8 dp above and below it)
local Theme = kit.Theme
local BOX_Y = Theme.status_bar_height + Theme.line + Theme.status_bar_height_panel
local FOOTER_H = Theme.line + 2 * Theme.dp(8) + math.max(NewsFonts.lineHeight("meta"), NewsFonts.lineHeight("foot_title"))
local BOX = { x = 0, y = BOX_Y, w = Fake.width, h = Fake.height - FOOTER_H - BOX_Y }
local NOW = edition.made + 3600
local TEXT_H = NewsFonts.lineHeight("text")
local EDGE = math.floor(0.25 * TEXT_H + 0.5) -- SPACE.edge, above the first piece of a page
local PARAGRAPH_GAP = math.floor(0.5 * TEXT_H + 0.5) -- half a line
local KINDS = { title = true, meta = true, photo = true, caption = true, text = true, sources_head = true, source = true,
                head = true, item = true, chart = true, table = true }
local SIDE = Theme.dp(26) -- the column's margin
local COLUMN = BOX.w - 2 * SIDE
local W2 = BOX.x + BOX.w / 2 -- the column's middle
local GUTTER = Theme.dp(NewsArticle.GUTTER)
local FLOOR = math.ceil(NewsArticle.PHOTO_FLOOR * TEXT_H) -- the lowest a photo is

local function compose(article, box, has_photo, has_image)
    return NewsArticle.compose{ article = article, edition = edition, box = box or BOX, hyphen = italian, now = NOW,
                                has_photo = has_photo ~= false, has_image = has_image or function() return true end }
end

-- An article of the example, new each time, to change in one place
local function article(id)
    return assert(NewsEdition.read(example)).by_id[id or edition.front.lead]
end

-- A line's words as text: a word cut with a hyphen joins the next without it
local function words(lines, out)
    out = out or {}
    for _i, line in ipairs(lines) do
        for _j, word in ipairs(line.words) do
            local text = word.text
            if word.broken then text = text:sub(1, #text - #word.broken) end
            if out.joined then
                out[#out] = out[#out] .. text
            else
                out[#out + 1] = text
            end
            out.joined = word.broken ~= nil
        end
    end
    return out
end

local function spaces(text) return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

local function kinds(view, kind)
    local found = {}
    for n, page in ipairs(view.pages) do
        for _i, piece in ipairs(page) do
            if piece.kind == kind then found[#found + 1] = { page = n, piece = piece } end
        end
    end
    return found
end

-- Checks every article's view must pass, and paints each of its pages
local function sound(view, a, box, what)
    box = box or BOX
    check(type(view) == "table" and type(view.pages) == "table" and #view.pages >= 1, what .. ": at least a page")
    check(view.label(1) == "1 / " .. #view.pages, what .. ": the label " .. view.label(1))
    for n, page in ipairs(view.pages) do
        for i, piece in ipairs(page) do
            local where = string.format("%s: page %d piece %d (%s)", what, n, i, tostring(piece.kind))
            check(KINDS[piece.kind], where .. ": a known kind")
            local before = page[i - 1]
            if i == 1 then
                check(piece.y == box.y + EDGE, where .. ": at the top of the box's inner area, not " .. piece.y)
            elseif piece.kind == "text" and before.kind == "text" and piece.w == before.w
                and math.floor(piece.from / 100000) ~= math.floor(before.from / 100000) then
                -- two paragraphs in the same column: half a line apart (one is divided only
                -- between pages, and where the text beside the photo goes across the column)
                check(piece.y - (before.y + before.h) == PARAGRAPH_GAP, where .. ": half a line between paragraphs, not "
                    .. (piece.y - (before.y + before.h)))
            end
            check(piece.x >= box.x and piece.y >= box.y and piece.x + piece.w <= box.x + box.w
                and piece.y + piece.h <= box.y + box.h and piece.w >= 0 and piece.h >= 0,
                string.format("%s inside the box: %d,%d %dx%d", where, piece.x, piece.y, piece.w, piece.h))
            -- none over another (the text beside the photo comes after its caption, higher up)
            for j = 1, i - 1 do
                local o = page[j]
                check(not (piece.x < o.x + o.w and o.x < piece.x + piece.w and piece.y < o.y + o.h and o.y < piece.y + piece.h),
                    string.format("%s over piece %d (%s)", where, j, o.kind))
            end
            for _j, line in ipairs(piece.lines or {}) do
                check(line.width <= piece.w, where .. ": a line within its piece")
            end
        end
    end
    -- Painted: inside the box, nothing cut, and no width asked again
    for n = 1, #view.pages do
        Fake.reset()
        local before = widths_asked
        NewsArticle.paint(Fake.bb(), view, n, nil)
        check(widths_asked == before, what .. ": paint measures nothing, page " .. n)
        local out = Fake.outside(box)
        check(#out == 0, what .. ": painted inside the box, page " .. n .. ":\n" .. table.concat(out, "\n"))
        check(#Fake.cut() == 0, what .. ": no word cut short:\n" .. table.concat(Fake.cut(), "\n"))
        for _i, call in ipairs(Fake.calls) do check(call.kind ~= "picture", what .. ": no photo given, none drawn") end
    end
    -- The text of the pages is the paragraphs'
    if a and not a.saved then
        local got = {}
        for _i, found in ipairs(kinds(view, "text")) do words(found.piece.lines, got) end
        got.joined = nil
        local want = {}
        for _i, p in ipairs(a.paragraphs) do
            if spaces(p) ~= "" then want[#want + 1] = spaces(p) end
        end
        check(table.concat(got, " ") == table.concat(want, " "), what .. ": the pages' text is the paragraphs'")
    end
end

-- The example edition ------------------------------------------------------------------------
for id, a in pairs(edition.by_id) do
    local view = compose(a)
    sound(view, a, nil, "article " .. id)
    -- title, meta, then (if any) the photo and its caption, then text, on the first page
    local first = view.pages[1]
    check(first[1].kind == "title" and first[2].kind == "meta", id .. ": title and meta first")
    local meta = table.concat(words(first[2].lines), " ")
    local count = #a.sources == 1 and "1 fonte" or (#a.sources .. " fonti")
    check(meta == NewsEdition.when(a.time, NOW) .. " · " .. count .. (a.written and "" or " · testo della fonte"),
        id .. ": the meta line: " .. meta)
    local photos, captions = kinds(view, "photo"), kinds(view, "caption")
    if a.photo then
        check(#photos == 1 and photos[1].page == 1 and first[3] == photos[1].piece, id .. ": the photo under the meta")
        local photo = photos[1].piece
        check(view.photo == photo and photo.file == a.photo.file, id .. ": view.photo, with its file")
        check(photo.h <= math.floor(0.38 * BOX.h) and photo.w <= BOX.w, id .. ": the photo at most 38% of the box")
        check(math.abs(photo.w / photo.h - a.photo.w / a.photo.h) < 0.02, id .. ": the photo's proportions")
        check(#captions == 1 and first[4] == captions[1].piece, id .. ": the caption under the photo")
        check(table.concat(words(captions[1].piece.lines), " ") == a.photo.credit, id .. ": the caption is the credit")
    else
        check(#photos == 0 and #captions == 0 and view.photo == nil, id .. ": no photo, no caption")
    end
    -- The sources, at the end, whole
    local last = view.pages[#view.pages]
    check(last[#last].kind == "source", id .. ": the last page ends with the sources")
    local heads, sources = kinds(view, "sources_head"), kinds(view, "source")
    check(#heads == 1 and #sources == #a.sources, id .. ": FONTI and every source")
    check(table.concat(words(heads[1].piece.lines), " ") == NewsFonts.spaced("Fonti"), id .. ": FONTI spaced")
    check(heads[1].page == sources[1].page, id .. ": FONTI with its first source")
    for i, found in ipairs(sources) do
        check(table.concat(words(found.piece.name), " ") == a.sources[i].outlet, id .. ": the outlet")
        check(#found.piece.lines <= 2, id .. ": a source's title in at most two lines")
    end
    -- Without the photo
    view = compose(a, nil, false)
    sound(view, a, nil, "article " .. id .. " without its photo")
    check(#kinds(view, "photo") == 0 and #kinds(view, "caption") == 0 and view.photo == nil,
        id .. ": has_photo false, no photo nor caption")
end
print("example: ok")

-- A caption: "Caption · Credit"; nothing when both are empty --------------------------------
local a = article()
a.photo.caption = "Il porto di Rotterdam all'alba"
local view = compose(a)
local caption = kinds(view, "caption")[1].piece
check(table.concat(words(caption.lines), " ") == "Il porto di Rotterdam all'alba · " .. a.photo.credit,
    "caption and credit")
-- A caption as long as the edition allows: 4 lines, the last with "…"
a.photo.caption = ("Una didascalia lunga quanto l'edizione la lascia arrivare, con il nome del porto "):rep(15):sub(1, 1200)
a.photo.credit = ("Agenzia "):rep(50):sub(1, 400)
view = compose(a)
sound(view, a, nil, "long caption")
caption = kinds(view, "caption")[1].piece
check(#caption.lines == 4, "the caption in 4 lines, not " .. #caption.lines)
local cw = caption.lines[4].words
check(cw[#cw].text:sub(-#"…") == "…", "the caption cut with …: " .. cw[#cw].text)
a.photo.caption, a.photo.credit = "  ", ""
view = compose(a)
check(#kinds(view, "caption") == 0 and view.photo, "empty caption and credit: no caption, the photo still there")
sound(view, a, nil, "no caption")
print("caption: ok")

-- One line of text: one page with the text and the sources -----------------------------------
a = article()
a.paragraphs = { "Una riga." }
view = compose(a, nil, false)
sound(view, a, nil, "one line")
check(#view.pages == 1 and #kinds(view, "text") == 1 and #kinds(view, "source") == #a.sources,
    "one line: one page, its text and its sources")
-- With the photo too: one page, the line beside it, «FONTI» under its caption
view = compose(a)
sound(view, a, nil, "one line with a photo")
check(#view.pages == 1 and view.photo and kinds(view, "text")[1].page == 1, "one line with a photo: one page")
local one_caption = kinds(view, "caption")[1].piece
check(kinds(view, "text")[1].piece.y == view.photo.y, "the line beside the photo, at its top")
check(kinds(view, "sources_head")[1].piece.y >= one_caption.y + one_caption.h, "FONTI under the caption")
print("one line: ok")

-- The photo at the right, the text beside it and then across the column ------------------------
-- Each line of a text piece as { x, y, right, last = whether it ends its paragraph }
local function textLines(view, n)
    local out = {}
    for _i, piece in ipairs(view.pages[n]) do
        if piece.kind == "text" then
            for k, line in ipairs(piece.lines) do
                out[#out + 1] = { x = piece.x, y = piece.y + (k - 1) * TEXT_H, right = piece.x + line.width,
                                  w = piece.w, line = line }
            end
        end
    end
    return out
end
local function intersects(p, q) return p.x < q.x + q.w and q.x < p.x + p.w and p.y < q.y + q.h and q.y < p.y + p.h end
-- The photo of `shape` (w x h): its view, the photo and its caption
local function withPhoto(w, h, box)
    local p = article()
    p.photo.w, p.photo.h, p.photo.caption = w, h, "Il porto di Rotterdam all'alba"
    for _i = 1, 4 do p.paragraphs[#p.paragraphs + 1] = p.paragraphs[1] end
    local v = compose(p, box)
    sound(v, p, box, "photo " .. w .. "x" .. h)
    local photo, caption = v.photo, kinds(v, "caption")[1]
    check(photo and #kinds(v, "photo") == 1 and kinds(v, "photo")[1].page == 1, w .. "x" .. h .. ": the photo on page 1")
    check(caption and caption.page == 1 and caption.piece.x == photo.x and caption.piece.w == photo.w,
        w .. "x" .. h .. ": the caption as wide as the photo, under it")
    return v, photo, caption.piece
end
local RIGHT = BOX.x + SIDE + COLUMN -- the column's right edge
do
    local v, photo, caption = withPhoto(1200, 800)
    local meta = v.pages[1][2]
    check(meta.kind == "meta" and photo.y >= meta.y + meta.h, "1200x800: the photo under the meta line")
    check(photo.x + photo.w == RIGHT, "1200x800: at the right margin, " .. (photo.x + photo.w) .. " not " .. RIGHT)
    check(math.abs(photo.w - 0.55 * COLUMN) <= 1, "1200x800: 55% of the column, " .. photo.w .. " of " .. COLUMN)
    local lines = textLines(v, 1)
    check(lines[1].y == photo.y, "the first paragraph at the photo's top")
    -- The zone: down to SPACE.photo under the caption; a line whose top is in it is beside
    -- the photo, every other across the column
    local zone_bottom = caption.y + caption.h + math.floor(NewsArticle.SPACE.photo * TEXT_H + 0.5)
    check((zone_bottom - photo.y) % TEXT_H ~= 0, "1200x800: the zone ends between two lines")
    local beside, below
    for _i, l in ipairs(lines) do
        if l.y < zone_bottom then
            beside = (beside or 0) + 1
            check(l.right <= photo.x - GUTTER and l.x + l.w <= photo.x - GUTTER,
                "a line beside the photo ends before it, its gutter apart: " .. l.right .. " > " .. (photo.x - GUTTER))
        elseif not below then
            below = l
        end
    end
    check(beside and beside >= 3, "lines beside the photo: " .. tostring(beside))
    check(below and below.x == BOX.x + SIDE and below.w == COLUMN and below.y >= zone_bottom,
        "the first line under the caption across the column")
    -- A paragraph going on from beside the photo to across the column: no white between its
    -- lines, every one a line height under the one before
    local passing
    for i = 2, #v.pages[1] do
        local before, piece = v.pages[1][i - 1], v.pages[1][i]
        if before.kind == "text" and piece.kind == "text" and math.floor(before.from / 100000) == math.floor(piece.from / 100000) then
            passing = true
            check(before.w < COLUMN and piece.w == COLUMN, "a paragraph divided where it goes across the column")
            check(piece.y == before.y + before.h, "no white in a paragraph going across: " .. (piece.y - before.y - before.h))
            check(piece.y >= zone_bottom and before.y + before.h - TEXT_H < zone_bottom,
                "its last line beside the photo starts in the zone, its first across under it")
        end
    end
    check(passing, "1200x800: a paragraph going on from beside the photo to across the column")
    for _i, piece in ipairs(v.pages[1]) do
        if piece.kind == "text" then
            check(not intersects(piece, photo) and not intersects(piece, caption), "no text over the photo or its caption")
        end
    end
    -- A portrait photo: as high as PHOTO_SHARE of the box, narrower, the text beside wider
    local tall_v, tall = withPhoto(400, 1200)
    check(tall.h == math.floor(0.38 * BOX.h) and tall.w < photo.w and tall.x + tall.w == RIGHT,
        "400x1200: 38% of the box high, narrower than 55%: " .. tall.w .. "x" .. tall.h)
    check(textLines(tall_v, 1)[1].w == tall.x - GUTTER - BOX.x - SIDE and textLines(tall_v, 1)[1].w > lines[1].w,
        "400x1200: the text beside it wider")
    -- A very wide photo: across the column, the text under its caption
    local wide_v, wide, wide_caption = withPhoto(3000, 400)
    check(wide.w == COLUMN and wide.x == BOX.x + SIDE, "3000x400: across the column, " .. wide.w)
    for _i, l in ipairs(textLines(wide_v, 1)) do
        check(l.y >= wide_caption.y + wide_caption.h and l.w == COLUMN, "3000x400: the text under it, across")
    end
    -- A paragraph ending beside the photo: the next beside it too, half a line down
    local p = article()
    p.photo.w, p.photo.h = 1200, 800
    table.insert(p.paragraphs, 1, "Una riga.")
    local short = compose(p)
    sound(short, p, nil, "a one-line paragraph beside the photo")
    local first, second = kinds(short, "text")[1].piece, kinds(short, "text")[2].piece
    check(#first.lines == 1 and second.w == first.w and second.y == first.y + TEXT_H + PARAGRAPH_GAP
        and second.x + second.w <= short.photo.x - GUTTER, "the next paragraph beside the photo, half a line down")
    -- Every shape on the edges of the rule: beside it wider than a third of the column
    for _i, shape in ipairs{ { 1200, 675 }, { 1, 1 }, { 1000, 3000 }, { 3000, 1000 }, { 6000, 1000 }, { 8000, 1000 } } do
        local sv, sp = withPhoto(shape[1], shape[2])
        local what = shape[1] .. "x" .. shape[2]
        check(sp.h >= FLOOR and sp.h <= math.floor(0.38 * BOX.h), what .. ": between the floor and 38% of the box")
        local first_line = textLines(sv, 1)[1]
        if sp.w < COLUMN then
            check(sp.x + sp.w == RIGHT and first_line.y == sp.y and first_line.w >= COLUMN / 3,
                what .. ": at the right, the text beside wider than a third of the column")
        else
            check(first_line.y > sp.y + sp.h, what .. ": across, the text under it")
        end
    end
end
print("beside the photo: ok")

-- A title of 300 characters: 5 lines, the last with "…" ---------------------------------------
a = article()
a.title = ("Il governo approva la riforma delle province dopo una lunga notte di trattative "):rep(4):sub(1, 300)
view = compose(a)
sound(view, a, nil, "long title")
local title = kinds(view, "title")[1].piece
check(#title.lines == 5, "the title in 5 lines: " .. #title.lines)
local last_word = title.lines[5].words[#title.lines[5].words].text
check(last_word:sub(-#"…") == "…", "the title ends with …: " .. last_word)
print("long title: ok")

-- written false: the meta line says so ---------------------------------------------------------
a = article()
a.written = false
view = compose(a)
check(table.concat(words(view.pages[1][2].lines), " "):find(" · testo della fonte$"), "written false in the meta")
a.sources = { a.sources[1] }
a.written = true
view = compose(a)
check(table.concat(words(view.pages[1][2].lines), " "):find(" · 1 fonte$"), "1 fonte")
print("written: ok")

-- No sources (built: the edition always has one): no FONTI, no count ----------------------------
a = article()
a.sources = {}
view = compose(a)
sound(view, a, nil, "no sources")
check(#kinds(view, "sources_head") == 0 and #kinds(view, "source") == 0, "no sources: no FONTI")
check(table.concat(words(view.pages[1][2].lines), " ") == NewsEdition.when(a.time, NOW), "no sources: no count")
-- Sources whose names and titles are empty: none shown, no FONTI
a.sources = { { outlet = "", title = " " } }
view = compose(a)
check(#kinds(view, "sources_head") == 0, "empty sources: no FONTI")
print("no sources: ok")

-- An empty paragraph leaves no gap; an empty title takes no room --------------------------------
a = article()
local with = compose(a)
table.insert(a.paragraphs, 2, "")
table.insert(a.paragraphs, 1, "   ")
local without = compose(a)
sound(without, a, nil, "empty paragraphs")
local function places(v)
    local out = {}
    for n, page in ipairs(v.pages) do
        for _i, piece in ipairs(page) do out[#out + 1] = n .. ":" .. piece.kind .. ":" .. piece.y .. ":" .. piece.h end
    end
    return table.concat(out, " ")
end
check(places(with) == places(without), "empty paragraphs: the same pages\n" .. places(with) .. "\n" .. places(without))
a = article()
a.title = ""
view = compose(a)
sound(view, a, nil, "empty title")
check(view.pages[1][1].kind == "meta" and view.pages[1][1].y == with.pages[1][1].y, "empty title: the meta at the top")
print("empty: ok")

-- 80 long paragraphs: it ends, the last page has the sources; one measure a distinct string -----
local WORDS = { "governo", "riforma", "province", "consiglio", "ministri", "approvato", "decreto", "sulla",
    "riorganizzazione", "delle", "amministrazioni", "provinciali,", "dopo", "una", "discussione", "durata",
    "fino", "a", "tarda", "notte", "tra", "i", "rappresentanti", "della", "maggioranza", "e", "quelli",
    "dell'opposizione.", "Secondo", "le", "stime", "del", "ministero", "dell'economia", "risparmi", "miliardi" }
local seed = 7
local function paragraph(n)
    local out = {}
    for i = 1, n do
        seed = (seed * 1103515245 + 12345) % 2147483648
        out[i] = WORDS[seed % #WORDS + 1] .. (i % 9 == 0 and tostring(seed % 1000) or "")
    end
    return table.concat(out, " ")
end
a = article()
a.paragraphs = {}
for i = 1, 80 do a.paragraphs[i] = paragraph(220) end
Fake.forgetFonts(NewsFonts)
widths_asked = 0
local clock = os.clock()
view = compose(a)
local took = os.clock() - clock
local distinct = {}
for _i, p in ipairs(a.paragraphs) do
    for word in p:gmatch("%S+") do distinct[word] = true end
end
local count = 0
for _w in pairs(distinct) do count = count + 1 end
sound(view, a, nil, "80 paragraphs")
local last = view.pages[#view.pages]
check(last[#last].kind == "source", "80 paragraphs: the last page has the sources")
check(widths_asked <= 3 * count + 200, "about one measure a distinct word: " .. widths_asked .. " for " .. count)
print(string.format("80 paragraphs: ok (%d pages, %d widths for %d distinct words, %.0f ms)", #view.pages,
    widths_asked, count, took * 1000))

-- The page holding a page's first line, composed again with less room (the status line) and
-- back; with the photo gone, the page holding what came after it -------------------------------
do
    local function lineText(line)
        local out = {}
        for _i, word in ipairs(line.words) do out[#out + 1] = word.text end
        return table.concat(out, " ")
    end
    -- The first thing on a page: its first line's text, or the photo's file
    local function firstOf(page)
        local piece = page[1]
        if piece.kind == "photo" then return "photo:" .. piece.file end
        return piece.kind .. ":" .. lineText(piece.lines[1])
    end
    local function holds(page, what)
        for _i, piece in ipairs(page) do
            if piece.kind == "photo" and what == "photo:" .. piece.file then return true end
            for _j, line in ipairs(piece.lines or {}) do
                if what == piece.kind .. ":" .. lineText(line) then return true end
            end
        end
        return false
    end
    local p = article()
    for i = 1, 12 do p.paragraphs[#p.paragraphs + 1] = paragraph(120) end
    local tall = compose(p)
    local short = compose(p, { x = BOX.x, y = BOX.y + 3 * TEXT_H, w = BOX.w, h = BOX.h - 3 * TEXT_H })
    check(#tall.pages >= 4 and #short.pages > #tall.pages, "pages: " .. #tall.pages .. " and " .. #short.pages)
    local before = 0
    for n = 1, #tall.pages do
        local m = NewsArticle.pageWith(short, NewsArticle.anchor(tall, n))
        check(m >= before and holds(short.pages[m], firstOf(tall.pages[n])),
            "with less room, page " .. n .. "'s first line on page " .. m)
        before = m
        local back = NewsArticle.pageWith(tall, NewsArticle.anchor(short, m))
        check(holds(tall.pages[back], firstOf(short.pages[m])), "and back")
    end
    -- The photo's mark, the photo then gone: the page holding what followed it (the photo
    -- never starts a page after the first, so its mark is asked for directly)
    check(tall.photo and tall.photo.from, "the photo, with its mark")
    local without = compose(p, tall.box, false)
    local m = NewsArticle.pageWith(without, tall.photo.from)
    -- What followed the photo and its caption: the text's first line (beside the photo, so not
    -- the same line once the photo is gone: found by its mark)
    local following
    for _i, piece in ipairs(tall.pages[1]) do
        if not following and piece.kind == "text" then following = piece.from end
    end
    local found = false
    for _i, piece in ipairs(without.pages[m]) do
        if piece.from and piece.from <= following and following <= piece.to then found = true end
    end
    check(following and found, "the photo gone: the page with what followed it, " .. m)
    -- An empty page (a box too narrow) and a mark beyond the end: the last page, never past it
    check(NewsArticle.pageWith(compose(p, { x = 0, y = 0, w = 4, h = 400 }), NewsArticle.anchor(tall, 2)) == 1,
        "one empty page: page 1")
    check(NewsArticle.anchor(compose(p, { x = 0, y = 0, w = 4, h = 400 }), 1) == nil, "an empty page: no mark")
    check(NewsArticle.pageWith(tall, nil) == 1, "no mark: page 1")
    print("page kept: ok")
end

-- The text starts on the next page when the head leaves fewer than three lines -------------------
a = article()
a.photo.w, a.photo.h = 3000, 400 -- a very wide photo: across the column, the text under it
a.paragraphs[1] = a.paragraphs[1] .. " " .. a.paragraphs[1] -- a first paragraph of more than five lines
local free = compose(a)
local head_end
for _i, piece in ipairs(free.pages[1]) do
    if piece.kind == "caption" then head_end = piece.y + piece.h end
end
-- Boxes with room for 0 to 5 lines of text under the caption, gap included
for lines = 0, 5 do
    local box = { x = BOX.x, y = BOX.y, w = BOX.w, h = head_end - BOX.y + math.floor(1.3 * TEXT_H) + lines * TEXT_H }
    view = compose(a, box)
    sound(view, a, box, "room for " .. lines .. " lines")
    local text_on_first = 0
    for _i, piece in ipairs(view.pages[1]) do
        if piece.kind == "text" then text_on_first = text_on_first + #piece.lines end
    end
    if lines < 3 then
        check(text_on_first == 0, "room for " .. lines .. " lines: the text on the next page, not " .. text_on_first)
        check(kinds(view, "text")[1].page == 2 and view.pages[2][1].kind == "text", "the text at the top of page 2")
    else
        check(text_on_first == lines, "room for " .. lines .. ": as many lines on the first page, not " .. text_on_first)
    end
end
-- A first paragraph of one line: the three lines need half a line more, between it and the next
local one_first = article()
one_first.photo.w, one_first.photo.h = 3000, 400
table.insert(one_first.paragraphs, 1, "Una riga.")
for _i, extra in ipairs{ 0, PARAGRAPH_GAP } do
    local box = { x = BOX.x, y = BOX.y, w = BOX.w, h = head_end - BOX.y + math.floor(1.3 * TEXT_H) + 3 * TEXT_H + extra }
    view = compose(one_first, box)
    sound(view, one_first, box, "one-line first paragraph, extra " .. extra)
    local text_on_first = 0
    for _j, piece in ipairs(view.pages[1]) do
        if piece.kind == "text" then text_on_first = text_on_first + #piece.lines end
    end
    if extra == 0 then
        check(text_on_first == 0, "room for 3 lines but not their gap: the text on the next page, not " .. text_on_first)
    else
        check(text_on_first == 3, "room for 3 lines and their gap: 3 lines on the first page, not " .. text_on_first)
    end
end
print("three lines: ok")

-- The photo after the title on the first page, lower if it must, or nowhere ----------------------
a = article()
a.title = ("Un titolo molto lungo che occupa cinque righe intere della colonna "):rep(5)
a.photo.w, a.photo.h = 1200, 800
-- Where the meta line ends under a title of five lines, and the room under it
local bare = compose(a, nil, false)
local meta_piece = kinds(bare, "meta")[1].piece
local under = meta_piece.y + meta_piece.h + math.floor(NewsArticle.SPACE.meta_photo * TEXT_H + 0.5)
local caption_h = math.floor(NewsArticle.SPACE.photo_caption * TEXT_H + 0.5) + NewsFonts.lineHeight("meta")
local box
-- Room for the photo PHOTO_FLOOR lines high and its caption: there, as low as that
box = { x = BOX.x, y = BOX.y, w = BOX.w, h = under + FLOOR + caption_h + EDGE - BOX.y }
view = compose(a, box)
sound(view, a, box, "room for the photo at its floor")
check(view.photo and kinds(view, "photo")[1].page == 1 and view.photo.h == FLOOR,
    "room for the photo at its floor: on page 1, " .. FLOOR .. " high, not " .. tostring(view.photo and view.photo.h))
-- A pixel less: no photo, no caption, on any page
box.h = box.h - 1
view = compose(a, box)
sound(view, a, box, "no room for the photo")
check(view.photo == nil and #kinds(view, "photo") == 0 and #kinds(view, "caption") == 0,
    "fewer than PHOTO_FLOOR lines under the title: no photo, no caption")
-- No caption, room for the photo at its floor, three paragraphs of a line: the third, past
-- the photo, wouldn't fit on its page, so the text starts on the next, across the column
local three = article()
three.title, three.photo.w, three.photo.h = a.title, 1200, 800
three.photo.caption, three.photo.credit = nil, ""
three.paragraphs = { "Una riga.", "Un'altra riga.", "La terza riga." }
box = { x = BOX.x, y = BOX.y, w = BOX.w, h = under + FLOOR + EDGE - BOX.y }
view = compose(three, box)
sound(view, three, box, "three short paragraphs beside a low photo")
check(view.photo and view.photo.h == FLOOR and kinds(view, "photo")[1].page == 1, "the photo at its floor, on page 1")
check(kinds(view, "text")[1].page == 2 and kinds(view, "text")[1].piece.w == COLUMN,
    "fewer than three lines fit by the photo: the text on page 2, across the column")
-- A box a pixel lower than the title and the meta line (high enough for a photo at its floor
-- by PHOTO_SHARE): the meta line on page 2, no photo there
box = { x = BOX.x, y = BOX.y, w = BOX.w, h = meta_piece.y + meta_piece.h + EDGE - BOX.y - 1 }
check(math.floor(0.38 * box.h) >= FLOOR, "a box where PHOTO_SHARE alone allows the photo")
view = compose(a, box)
sound(view, a, box, "a box lower than the title and the meta line")
check(kinds(view, "meta")[1].page == 2, "the meta line on page 2")
check(view.photo == nil and #kinds(view, "photo") == 0 and #kinds(view, "caption") == 0,
    "a box lower than the title and the meta line: no photo, not on page 2")
-- A title that fills the page: no photo either, never at the top of a page after it
box = { x = BOX.x, y = BOX.y, w = BOX.w, h = meta_piece.y + meta_piece.h + EDGE - BOX.y }
view = compose(a, box)
sound(view, a, box, "a title filling the page")
check(view.photo == nil and #kinds(view, "photo") == 0 and #kinds(view, "caption") == 0,
    "a title filling the page: no photo")
print("photo after the title: ok")

-- Many sources: none split, FONTI with the first, the rest on pages of their own ----------------
a = article()
a.sources = {}
for i = 1, 40 do
    a.sources[i] = { outlet = "Testata " .. i, title = ("Il titolo originale dell'articolo numero " .. i .. " "):rep(6) }
end
view = compose(a)
sound(view, a, nil, "40 sources")
local sources = kinds(view, "source")
check(#sources == 40, "every source")
local name_h, meta_h = NewsFonts.lineHeight("source_name"), NewsFonts.lineHeight("meta")
for _i, found in ipairs(sources) do
    local p = found.piece
    check(#p.name == 1 and #p.lines == 2 and p.h == name_h + 2 * meta_h, "a source whole: its name and two lines")
end
check(sources[40].page > kinds(view, "text")[#kinds(view, "text")].page, "the list goes on past the text's page")
print("sources: ok")

-- A narrow box: the meta line cut with "…" ----------------------------------------------------------
a = article()
box = { x = 100, y = 200, w = 260, h = 1200 }
view = compose(a, box)
sound(view, a, box, "narrow")
local meta_line = kinds(view, "meta")[1].piece
check(#meta_line.lines == 1, "the meta in one line")
local mw = meta_line.lines[1].words
check(mw[#mw].text:sub(-#"…") == "…", "the meta cut with …")
print("narrow: ok")

-- Boxes too small, or nonsense: one page with what fits, never a loop -------------------------------
local big = article()
big.paragraphs = {}
for i = 1, 80 do big.paragraphs[i] = paragraph(200) end
for _i, b in ipairs{
    { x = 0, y = 100, w = 1264, h = 30 }, { x = 0, y = 100, w = 1264, h = 0 }, { x = 0, y = 100, w = 0, h = 1400 },
    { x = 0, y = 100, w = 10, h = 10 }, { x = 0, y = 100, w = -50, h = -50 }, { x = 0 / 0, y = 0 / 0, w = 0 / 0, h = 0 / 0 },
    {},
} do
    clock = os.clock()
    local ok, v = pcall(compose, big, b)
    check(ok, "a box of nonsense doesn't raise: " .. tostring(v))
    check(os.clock() - clock < 2, "a small box: quick")
    check(#v.pages == 1, "a small box: one page, not " .. #v.pages)
    sound(v, nil, v.box, "a small box")
    for _j, piece in ipairs(v.pages[1]) do
        local h = tonumber(b.h)
        check(piece.h <= ((h and h == h and h > 0) and h or 0), "a small box: what fits")
    end
end
-- A box for one line of text: many pages, but it ends and stays inside
box = { x = 0, y = 100, w = 1264, h = TEXT_H + 30 }
a = article()
view = compose(a, box)
sound(view, a, box, "one line a page")
print("small boxes: ok")

-- A photo's shape: thinner than one to three or wider than eight to one is no photo; anything
-- between is kept in the screen's box, beside the text or across the column ------------------------
for _i, case in ipairs{
    { 1, 1, true }, { 3000, 2000, true }, { 2000, 3000, true }, { 1080, 1920, true },
    { 1000, 3000, true }, { 999, 3000, false }, -- one to three, and just thinner
    { 8000, 1000, true }, { 8001, 1000, false }, -- eight to one, and just wider
    { 1, 10000, false }, { 10000, 1, false },
} do
    a = article()
    a.photo.w, a.photo.h = case[1], case[2]
    a.photo.caption = "Una didascalia"
    view = compose(a)
    local what = case[1] .. "x" .. case[2]
    sound(view, a, nil, what)
    if case[3] then
        local p = view.photo
        check(p and #kinds(view, "photo") == 1 and #kinds(view, "caption") == 1, what .. ": kept, with its caption")
        local most, fifty_five = math.floor(0.38 * BOX.h), math.floor(0.55 * COLUMN)
        check(p.w <= COLUMN and p.h <= most and p.h >= FLOOR, what .. ": in the column, between the floor and 38%")
        if p.x + p.w == RIGHT and p.w < COLUMN then
            -- beside the text: 55% of the column, or as high as 38% of the box, or as low as the floor
            check(p.w == fifty_five or p.h == most or p.h == FLOOR, what .. ": beside, its size " .. p.w .. "x" .. p.h)
        else
            -- across the column: as wide as it, or as high as 38% of the box and centred
            check(p.w == COLUMN or p.h == most, what .. ": across, its size " .. p.w .. "x" .. p.h)
            check(p.x - (BOX.x + SIDE) == math.floor((COLUMN - p.w) / 2), what .. ": across, centred")
        end
        check(math.abs(p.w / p.h - case[1] / case[2]) < 0.02 * case[1] / case[2], what .. ": its proportions")
    else
        check(view.photo == nil and #kinds(view, "photo") == 0 and #kinds(view, "caption") == 0,
            what .. ": no photo, no caption")
    end
end
print("photo shapes: ok")

-- A word longer than the line, in the title, the text, the caption and a source's title ---------
local LONG = ("precipitevolissimevolmente"):rep(8)
a = article()
a.title = "Il " .. LONG .. " del governo"
a.paragraphs = { "Prima " .. LONG .. " dopo.", LONG }
a.photo.caption = "Didascalia " .. LONG
a.sources[1].title = LONG .. " " .. LONG
view = compose(a)
sound(view, a, nil, "words longer than the line")
check(#kinds(view, "caption")[1].piece.lines >= 2, "a long word in the caption: more than a line")
print("long words: ok")

-- An article saved from Safari: blocks in the place of paragraphs -------------------------------
-- The article of `blocks`, as NewsSaved.read gives it
local function saved(blocks, more)
    local s = { id = "00000000a001", title = "Un articolo salvato", time = NOW - 60, saved = true, outlet = "Il Sito",
                blocks = blocks, paragraphs = {}, sources = {} }
    for k, v in pairs(more or {}) do s[k] = v end
    return s
end
local function text(n) return { kind = "text", text = paragraph(n or 40) } end
local function head(t) return { kind = "head", text = t or "Un titoletto" } end
local files = 0
local function picture(w, h, caption, kind)
    files = files + 1
    return { kind = kind or "chart", file = string.format("%012x.jpg", files), w = w, h = h, caption = caption }
end
local PICTURE = { chart = true, table = true }
local INNER = BOX.h - 2 * EDGE -- the room of a page
-- The blocks' pieces on the pages, in order: each text whole, each picture of `there` once, within
-- the column, its proportions kept, never larger than its pixels, its caption under it; no page
-- but the last ends with a heading. The pictures' pieces, by file, each with its page
local function soundSaved(view, a, what, there, ends_with_head)
    sound(view, a, nil, what)
    local got, want, found = {}, {}, {}
    for n, page in ipairs(view.pages) do
        check(ends_with_head or n == #view.pages or page[#page].kind ~= "head", what .. ": page " .. n .. " ends with a heading")
        for i, piece in ipairs(page) do
            if piece.kind == "text" or piece.kind == "head" or piece.kind == "item" then
                words(piece.lines, got) -- (an item's bullet is its first word)
            elseif PICTURE[piece.kind] then
                got.joined = nil
                got[#got + 1] = piece.file
                found[piece.file] = { page = n, piece = piece, caption = page[i + 1] and page[i + 1].kind == "caption" and page[i + 1] or nil }
            end
        end
    end
    got.joined = nil
    for _i, b in ipairs(a.blocks) do
        if b.file then
            if not there or there(b.file) then
                want[#want + 1] = b.file
                local f = found[b.file]
                check(f, what .. ": a picture missing")
                local p = f.piece
                check(p.w <= b.w and p.h <= b.h, what .. ": a picture never larger than its pixels")
                check(math.abs(p.w - p.h * b.w / b.h) <= b.w / b.h + 1, what .. ": a picture's proportions")
                check(p.x >= BOX.x + SIDE and p.x + p.w <= BOX.x + SIDE + COLUMN, what .. ": a picture in the column")
                check((f.caption ~= nil) == (b.caption ~= nil), what .. ": a picture's caption, if it has one")
                if f.caption then
                    check(f.caption.y >= p.y + p.h and #f.caption.lines <= 4, what .. ": the caption under it, in a few lines")
                end
            end
        elseif spaces(b.text) ~= "" then
            want[#want + 1] = (b.kind == "item" and "• " or "") .. spaces(b.text)
        end
    end
    check(table.concat(got, " ") == table.concat(want, " "), what .. ": the blocks in their order, whole\n"
        .. table.concat(got, " ") .. "\n" .. table.concat(want, " "))
    return found
end
do
    -- Only text: the pages of an edition's article with the same paragraphs and photo
    local of_edition = article()
    of_edition.sources = {}
    for i = 1, 20 do of_edition.paragraphs[i] = paragraph(60) end
    local blocks = {}
    for i, p in ipairs(of_edition.paragraphs) do blocks[i] = { kind = "text", text = p } end
    local same = saved(blocks, { title = of_edition.title, photo = of_edition.photo })
    local v = compose(same)
    check(places(v) == places(compose(of_edition)), "only text: laid out as an edition's article")
    -- The line under the title: the outlet and when it was saved; no sources
    local function meta(a_view) return table.concat(words(kinds(a_view, "meta")[1].piece.lines), " ") end
    check(meta(v) == "Il Sito · salvato " .. NewsEdition.when(same.time, NOW), "the meta line: " .. meta(v))
    check(#kinds(v, "sources_head") == 0, "no FONTI")
    same.outlet = nil
    check(meta(compose(same)) == "salvato " .. NewsEdition.when(same.time, NOW), "no outlet: " .. meta(compose(same)))

    -- Every kind, in order; the pictures at their own pixels, or as wide as the column
    local small, wide, tabled = picture(500, 300, "Una didascalia"), picture(1200, 500), picture(1200, 400, nil, "table")
    local a = saved{ text(), head(), text(), { kind = "item", text = "una voce" }, { kind = "item", text = paragraph(60) },
                     small, text(), wide, { kind = "text", text = "  " }, tabled, text() }
    v = compose(a)
    local found = soundSaved(v, a, "every kind")
    local p = found[small.file].piece
    check(p.kind == "chart" and p.w == 500 and p.h == 300 and math.abs(p.x + 250 - W2) <= 1, "a small chart at its size, centred")
    check(found[wide.file].piece.w == COLUMN, "a wide chart as wide as the column")
    check(found[tabled.file].piece.kind == "table", "a table's piece")
    check(kinds(v, "head")[1].piece.role == "heading", "a heading in its type")
    for _i, item in ipairs(kinds(v, "item")) do
        check(item.piece.x > BOX.x + SIDE and item.piece.x + item.piece.lines[1].words[1].x >= BOX.x + SIDE,
            "an item's text in from the column's edge, its bullet in the column")
    end

    -- A caption as long as a caption can be: a few lines, "…", its picture above it
    local long = picture(300, 1400, ("Una didascalia molto lunga "):rep(50))
    a = saved{ text(), long, text() }
    found = soundSaved(compose(a), a, "a long caption")
    local lines = found[long.file].caption.lines
    check(lines[#lines].words[#lines[#lines].words].text:sub(-#"…") == "…", "the caption cut with …")

    -- A heading with what follows it, wherever it falls: two lines of text, a picture, another heading
    for n = 1, 60 do
        a = saved{ text(6 * n), head(), text(), head(), head("Un altro"), text(), head(), picture(900, 600, "Didascalia"),
                   head(), { kind = "item", text = paragraph(40) } }
        v = compose(a)
        found = soundSaved(v, a, "headings after " .. 6 * n .. " words")
        for _i, page in ipairs(v.pages) do
            for i, piece in ipairs(page) do
                local after = page[i + 1]
                if piece.kind == "head" and after and after.kind == "text" then
                    check(#after.lines >= 2, "two lines at least under a heading")
                end
            end
        end
    end
    -- One that ends the article stays
    a = saved{ text(), head("Fine") }
    soundSaved(compose(a), a, "a heading at the end")
    -- One longer than a page
    a = saved{ text(), head(paragraph(900)), text() }
    sound(compose(a), a, nil, "a heading longer than a page")

    -- A picture lower than a page is never divided; one that doesn't fit what is left of the page
    -- is reduced to it, if it stays legible, else it goes whole to the next
    local reduced, whole, moved = 0, 0, 0
    for _i, kind in ipairs{ "chart", "table" } do
        for n = 1, 60 do
            local pic = picture(1000, 900, n % 2 == 0 and "Una didascalia" or nil, kind)
            a = saved{ text(6 * n), pic, text() }
            v = compose(a)
            local f = soundSaved(v, a, kind .. " after " .. 6 * n .. " words")[pic.file]
            local page = v.pages[f.page]
            if f.piece.w < 1000 then
                reduced = reduced + 1
                check(f.piece.w >= 1000 * NewsArticle.PICTURE_LEAST[kind] and page[1] ~= f.piece, "reduced, still legible")
                local foot = f.caption or f.piece
                check(BOX.y + EDGE + INNER - (foot.y + foot.h) <= NewsFonts.lineHeight("meta"), "only as much as it must")
            else
                whole = whole + 1
                if page[1] == f.piece then
                    moved = moved + 1
                    local before_it = v.pages[f.page - 1]
                    local last_one = before_it[#before_it]
                    check(last_one.y + last_one.h - BOX.y > INNER / 4, "the page before it isn't left nearly empty")
                end
            end
        end
    end
    check(reduced > 0 and moved > 0 and whole > moved, "reduced " .. reduced .. ", whole " .. whole .. ", moved " .. moved)
    -- With little room left, not reduced for it: the hole is small
    for n = 1, 60 do
        local pic = picture(400, 280)
        a = saved{ text(6 * n), pic, text() }
        check(soundSaved(compose(a), a, "a low chart")[pic.file].piece.w == 400, "a low chart is never reduced")
    end
    -- Higher than a page: reduced to it, with its caption
    local tall = picture(1200, 3000, "Una didascalia")
    a = saved{ text(), tall, text() }
    local f = soundSaved(compose(a), a, "higher than a page")[tall.file]
    check(f.piece.h < INNER and f.caption, "a picture higher than a page, whole on one")

    -- After headings in a row, or a very long one: never smaller than legible, never left out.
    -- With them while it stays so, else on the page after them
    for _i, kind in ipairs{ "chart", "table" } do
        local least = 1000 * NewsArticle.PICTURE_LEAST[kind]
        local with_them, after_them = 0, 0
        local function try(blocks, what)
            local pic = picture(1000, 900, "Una didascalia", kind)
            blocks[#blocks + 1], blocks[#blocks + 2] = pic, text()
            a = saved(blocks)
            v = compose(a)
            local f = soundSaved(v, a, what, nil, true)[pic.file]
            check(f.piece.w >= least, what .. ": legible: " .. f.piece.w)
            if v.pages[f.page][1] == f.piece then
                after_them = after_them + 1
                check(f.piece.w == 1000, what .. ": whole on its page")
            else
                with_them = with_them + 1
            end
        end
        for n = 1, 60 do
            local blocks = { text() }
            for i = 1, n do blocks[i + 1] = head("Titoletto " .. i) end
            try(blocks, n .. " headings, then a " .. kind)
        end
        for n = 20, 900, 40 do try({ text(), head(paragraph(n)) }, "a heading of " .. n .. " words, then a " .. kind) end
        check(with_them > 0 and after_them > 0, "both ways: " .. with_them .. ", " .. after_them)
    end

    -- A picture that isn't there, or is spoilt: as if it weren't in the article
    local gone = picture(800, 600, "Una didascalia")
    local function there(file) return file ~= gone.file end
    a = saved{ text(), small, text(), gone, text() }
    v = compose(a, nil, true, there)
    soundSaved(v, a, "a picture gone", there)
    check(places(v) == places(compose(saved{ a.blocks[1], small, a.blocks[3], a.blocks[5] })), "no hole, no caption for it")

    -- The text beside the photo up to the first block that isn't text; nothing beside it but
    -- text, and no white at its side: with no text to fill it, the photo is across the column
    local photo = { file = "0000000000ff.jpg", w = 1200, h = 800, caption = "", credit = "" }
    v = compose(saved({ text(60), head(), text(60) }, { photo = photo }))
    check(v.photo.x + v.photo.w == RIGHT and kinds(v, "text")[1].piece.y == v.photo.y, "the text beside the photo")
    check(kinds(v, "head")[1].page == 1 and kinds(v, "head")[1].piece.y >= v.photo.y + v.photo.h, "the heading under the photo")
    for _i, blocks_after in ipairs{ { head(), text(60) }, { text(3), head(), text(60) }, { small, text(60) } } do
        a = saved(blocks_after, { photo = photo })
        v = compose(a)
        soundSaved(v, a, "little text before another block")
        check(math.abs(v.photo.x + v.photo.w / 2 - W2) <= 1, "the photo in the middle of the column")
        for _j, piece in ipairs(v.pages[1]) do
            check(piece == v.photo or piece.y + piece.h <= v.photo.y or piece.y >= v.photo.y + v.photo.h, "nothing beside it")
        end
    end

    -- The page holding a page's first line, with less room: pictures have their marks too
    a = saved{ text(), small, text(90), wide, head(), text(200), tabled, text(200), long, text(200) }
    v = compose(a)
    local less = compose(a, { x = BOX.x, y = BOX.y + 80, w = BOX.w, h = BOX.h - 80 })
    for n, page in ipairs(v.pages) do
        local mark, holds = page[1].from, false
        for _i, piece in ipairs(less.pages[NewsArticle.pageWith(less, NewsArticle.anchor(v, n))]) do
            if piece.from <= mark and mark <= piece.to then holds = true end
        end
        check(mark and holds, "page " .. n .. " found again with less room")
    end

    -- Boxes of nonsense
    for _i, b in ipairs{ { x = 0, y = 100, w = 1264, h = 30 }, { x = 0, y = 100, w = 10, h = 10 }, { x = 0, y = 100, w = 1264, h = 160 } } do
        sound(compose(a, b), nil, b, "a small box with blocks")
    end

    -- Painted: each picture given, at its place; the others' places empty
    v = compose(saved{ small, wide })
    local pieces = { kinds(v, "chart")[1].piece, kinds(v, "chart")[2].piece }
    local given = {}
    for _i, piece in ipairs(pieces) do
        given[piece] = { getWidth = function() return piece.w end, getHeight = function() return piece.h end }
    end
    Fake.reset()
    NewsArticle.paint(Fake.bb(), v, 1, given)
    local drawn = {}
    for _i, call in ipairs(Fake.calls) do if call.kind == "picture" then drawn[#drawn + 1] = call end end
    check(#drawn == 2, "both charts of the page drawn")
    for i, call in ipairs(drawn) do
        check(call.x == pieces[i].x and call.y == pieces[i].y and call.w == pieces[i].w and call.h == pieces[i].h, "at its place")
    end

    -- As long as an article can be
    local many = {}
    local size = 0
    while size < 100000 do
        many[#many + 1] = #many % 8 == 7 and picture(1000, 700, "Una didascalia") or #many % 8 == 3 and head() or text(60)
        size = size + #(many[#many].text or "")
    end
    a = saved(many)
    Fake.forgetFonts(NewsFonts)
    widths_asked = 0
    local started = os.clock()
    v = compose(a)
    local ms = (os.clock() - started) * 1000
    soundSaved(v, a, "100,000 characters")
    print(string.format("saved: ok (%d characters: %d pages, %d widths, %.0f ms)", size, #v.pages, widths_asked, ms))
end

-- Paint: the photo given is drawn at its piece's place ---------------------------------------
a = article()
view = compose(a)
Fake.reset()
local picture = { getWidth = function() return view.photo.w end, getHeight = function() return view.photo.h end }
NewsArticle.paint(Fake.bb(), view, 1, { [view.photo] = picture })
local drawn
for _i, call in ipairs(Fake.calls) do
    if call.kind == "picture" then drawn = call end
end
check(drawn and drawn.x == view.photo.x and drawn.y == view.photo.y and drawn.w == view.photo.w
    and drawn.h == view.photo.h, "the photo at its place")
check(#Fake.outside(BOX) == 0, "the photo inside the box")
-- A page that isn't there: nothing, no error
Fake.reset()
NewsArticle.paint(Fake.bb(), view, #view.pages + 1, nil)
check(#Fake.calls == 0, "no page: nothing drawn")
print("paint: ok")

print("ok")
