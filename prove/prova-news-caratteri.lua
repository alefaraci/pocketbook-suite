-- PocKoBook: the News app's type (pockobook/newsfonts.lua) off the reader, on the stand-in
-- KOReader (prove/finto-koreader.lua): every role's face and line height, Gentium Book Plus
-- in a fonts folder of this trial's own, the plugin's font in its place when a cut is
-- missing or doesn't load, where a role's baseline is in its line (as KOReader's TextWidget
-- sets it, a stand-in here), the plugin's own font at News' size (the header's title, the empty
-- screen), the measure the line breaker is given, three composed lines painted a word at a
-- time inside their box, and the theme names' spaced capitals.
-- The widths are the stand-in's rough ones: this says that nothing fails and nothing falls
-- outside its place, not how a page looks.
-- From the repository's root:   luajit prove/prova-news-caratteri.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()

-- What is logged, and the faces asked of KOReader
local logged = {}
local logger = package.loaded["logger"]
logger.warn = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end
logger.info = logger.warn
local Font = require("ui/font")
local fake_getFace = Font.getFace
local asked = {}
Font.getFace = function(self, name, size)
    asked[#asked + 1] = name
    return fake_getFace(self, name, size)
end

local NewsFonts = require("pockobook/newsfonts")
local NewsText = require("pockobook/newstext")
local NewsHyphen = require("pockobook/newshyphen")
local Screen = require("device").screen

-- KOReader's fonts folder: one of this trial's own, empty for now
local fonts = os.tmpname()
os.remove(fonts)
os.execute("mkdir -p '" .. fonts .. "/gentiumbookplus'")
NewsFonts.FONTS = fonts
local CUTS = { "Regular", "Bold", "Italic", "BoldItalic" }
local function gentium(cut) return "gentiumbookplus/GentiumBookPlus-" .. cut .. ".ttf" end

local ROLES = {
    text = { 0.864, "Regular" }, heading = { 0.864, "Bold" }, space = { 0.84, "Regular" }, title = { 1.152, "Bold" },
    summary = { 0.7728, "Regular" }, brief = { 0.7728, "Regular" }, box_title = { 0.8448, "Bold" },
    brief_theme = { 0.7728, "Italic" }, band = { 0.7875, "Regular" }, meta = { 0.63, "Regular" }, source_name = { 0.63, "Bold" }, theme = { 0.5208, "Bold" },
    index_title = { 0.96, "Regular" }, index_title_bold = { 0.96, "Bold" },
    index_article = { 0.864, "Regular" }, index_article_bold = { 0.864, "Bold" },
    foot_title = { 0.72, "Italic" },
}
local BOOK = Screen:scaleBySize(22) -- KOReader's book text at 22, in pixels
local function px(role) return math.floor(BOOK * ROLES[role][1] + 0.5) end

-- Constants and sizes ----------------------------------------------------------------------
check(NewsFonts.LINE == 1.1, "the line height's factor: 1.1")
for role, spec in pairs(ROLES) do
    check(NewsFonts.SCALE[role] and NewsFonts.SCALE[role].size == spec[1] and NewsFonts.SCALE[role].cut == spec[2],
        "SCALE of " .. role)
end
for role in pairs(NewsFonts.SCALE) do check(ROLES[role], "a role this trial doesn't know: " .. role) end
check(not pcall(NewsFonts.face, "nothing"), "a role that doesn't exist is an error")
check(not pcall(NewsFonts.face, "head_theme"), "no type of its own for the theme's name in the header")
-- The header's title and the empty screen: the plugin's own font, 1.2 times its "body"; the
-- plugin's "body" and "body_small" (the status line) as they are
local Theme = kit.Theme
local body = Theme.face("body").px
local ui_px = math.floor(body * 1.2 + 0.5)
check(body == Theme.pointsToPixels(8.16) and Theme.face("body_small").px == Theme.pointsToPixels(7.2),
    "the plugin's sizes as they are")
check(NewsFonts.uiFace().px == ui_px and NewsFonts.uiFace().name == Theme.font_regular,
    "the plugin's regular at " .. ui_px .. " pixels: " .. tostring(NewsFonts.uiFace().px))
check(NewsFonts.uiLineHeight() == Theme.faceLineHeight(NewsFonts.uiFace()), "its line, KOReader's own")
check(NewsFonts.uiMeasure()("NEWS") == kit.Draw.textWidth("NEWS", NewsFonts.uiFace()) and NewsFonts.uiMeasure()("") == 0,
    "its measure, the width it is drawn with")
print("scale: ok")

-- Without Gentium: the plugin's fonts, no error, a line in the log per cut ------------------
for role, spec in pairs(ROLES) do
    local ok, face = pcall(NewsFonts.face, role)
    check(ok and type(face) == "table", "a face for " .. role .. " without Gentium: " .. tostring(face))
    local bold = spec[2]:find("Bold") ~= nil
    check(face.name == (bold and kit.Theme.font_bold or kit.Theme.font_regular),
        role .. " falls back to the plugin's " .. (bold and "bold" or "regular") .. ": " .. tostring(face.name))
    check(face.px == px(role), role .. " at " .. px(role) .. " pixels, not " .. tostring(face.px))
    local h = NewsFonts.lineHeight(role)
    check(h == math.max(1, math.floor(px(role) * 1.1 + 0.5)), role .. "'s line height: " .. tostring(h))
end
check(NewsFonts.lineHeight("text") == math.floor(px("text") * 1.1 + 0.5),
    "a line of the article's text 1.1 times its pixels: " .. NewsFonts.lineHeight("text"))
check(#logged == 3, "one line for each cut missing that a role uses: " .. #logged .. "\n" .. table.concat(logged, "\n"))
for _i, line in ipairs(logged) do check(line:find("GentiumBookPlus", 1, true), "the log names the file: " .. line) end
for _i, role in ipairs{ "text", "title", "summary" } do NewsFonts.face(role) end
check(#logged == 3, "asked again, nothing more logged")
print("fallback: ok")

-- With Gentium: its four cuts, by role ----------------------------------------------------
for _i, cut in ipairs(CUTS) do io.open(fonts .. "/" .. gentium(cut), "w"):close() end
Fake.forgetFonts(NewsFonts)
logged = {}
for role, spec in pairs(ROLES) do
    local face = NewsFonts.face(role)
    check(face.name == gentium(spec[2]), role .. " in Gentium's " .. spec[2] .. ": " .. tostring(face.name))
    check(face.px == px(role), role .. " at " .. px(role) .. " pixels, not " .. tostring(face.px))
    check(NewsFonts.lineHeight(role) > 0, role .. "'s line height positive")
end
check(#logged == 0, "nothing logged with every cut there: " .. table.concat(logged, "\n"))
-- The base as the probe made it, verified on the reader: Font:getFace(file, 22); the
-- article's text 0.864 of it, as the index's titles
check(Font:getFace(gentium("Regular"), 22).px == BOOK, "the base is the probe's, at 22")
check(NewsFonts.face("text").px == math.floor(BOOK * 0.864 + 0.5), "the text at 0.864 of a book's 22")
check(NewsFonts.face("text").px == NewsFonts.face("index_article").px, "the text as large as the index's titles")
check(NewsFonts.face("summary") == NewsFonts.face("brief"), "two roles of one size and cut share one face")
-- Made once a role: asked again, KOReader isn't asked
local before = #asked
for role in pairs(ROLES) do NewsFonts.face(role) end
check(#asked == before, "faces kept")
print("gentium: ok")

-- A cut KOReader can't load, or that fails: that cut only falls back ------------------------
Fake.forgetFonts(NewsFonts)
Font.getFace = function(self, name, size)
    if name:find("Italic", 1, true) then return nil end
    if name:find("Bold", 1, true) then error("not a font") end
    return fake_getFace(self, name, size)
end
local ok, foot = pcall(NewsFonts.face, "foot_title")
check(ok and foot.name == kit.Theme.font_regular, "an italic that won't load: the plugin's regular")
ok = pcall(NewsFonts.face, "title")
check(ok and NewsFonts.face("title").name == kit.Theme.font_bold, "a bold that raises: the plugin's bold")
check(NewsFonts.face("text").name == gentium("Regular"), "the regular still Gentium's")
check(#logged == 2, "a line for each: " .. table.concat(logged, "\n"))
Font.getFace = fake_getFace
Fake.forgetFonts(NewsFonts)
logged = {}
print("unreadable: ok")

-- baseline: where Draw.text (draw.lua) sets a role's text in its line: a TextWidget centred in
-- the line, its own baseline in it ----------------------------------------------------------
check(package.loaded["ui/widget/textwidget"] == nil, "no TextWidget in the stand-in KOReader")
-- Nothing to ask: Gentium's own height and ascender (its file's: 3000 and 2250 in 2048)
for role in pairs(ROLES) do
    local size, line = px(role), NewsFonts.lineHeight(role)
    check(NewsFonts.baseline(role) == math.floor((line - math.ceil(size * 3000 / 2048)) / 2)
        + math.floor(size * 2250 / 2048 + 0.5), role .. "'s baseline without a TextWidget: " .. NewsFonts.baseline(role))
end
-- Asked of KOReader: a TextWidget as high, and with its baseline where, its face says
local made, freed = 0, 0
local HEIGHT, ASCENT, PADDING = { [true] = 1.31, [false] = 1.52 }, { [true] = 1.02, [false] = 1.17 }, 5
package.loaded["ui/widget/textwidget"] = {
    new = function(_self, o)
        made = made + 1
        function o:getSize() return { w = 10, h = math.ceil(self.face.px * HEIGHT[self.face.bold]) + 2 * PADDING } end
        function o:getBaseline() return math.floor(self.face.px * ASCENT[self.face.bold] + 0.5) + PADDING end
        function o:free() freed = freed + 1 end
        return o
    end,
}
-- (new faces, so that nothing kept above is given back)
local kept_getFace = Font.getFace
Font.getFace = function(self, name, size)
    local face = {}
    for k, v in pairs(fake_getFace(self, name, size)) do face[k] = v end
    return face
end
Fake.forgetFonts(NewsFonts)
for role, spec in pairs(ROLES) do
    local bold = spec[2] == "Bold"
    local size, line = px(role), NewsFonts.lineHeight(role)
    local want = math.floor((line - math.ceil(size * HEIGHT[bold]) - 2 * PADDING) / 2)
        + math.floor(size * ASCENT[bold] + 0.5) + PADDING
    check(NewsFonts.baseline(role) == want, role .. "'s baseline from its face: " .. NewsFonts.baseline(role) .. ", not " .. want)
end
check(made > 0 and made == freed, "every TextWidget made is freed")
local made_before = made
for role in pairs(ROLES) do NewsFonts.baseline(role) end
check(made == made_before, "asked once a face")
check(not pcall(NewsFonts.baseline, "nothing"), "a role that doesn't exist is an error")
package.loaded["ui/widget/textwidget"] = nil
Font.getFace = kept_getFace
Fake.forgetFonts(NewsFonts)
print("baseline: ok")

-- measure ------------------------------------------------------------------------------------
local measure = NewsFonts.measure("title")
check(measure("Governo") == kit.Draw.textWidth("Governo", NewsFonts.face("title")), "the width paint uses")
check(measure("") == 0, "an empty string is 0")
local w = measure("a\255\254b\192")
check(type(w) == "number" and w >= 0, "invalid UTF-8: a number")
local textWidth = kit.Draw.textWidth
kit.Draw.textWidth = function() error("can't shape") end
check(measure("x") == 0, "a width that can't be had is 0")
kit.Draw.textWidth = textWidth
print("measure: ok")

-- paint ----------------------------------------------------------------------------------------
local PARAGRAPH = "Il consiglio dei ministri ha approvato questa mattina il decreto sulla riorganizzazione "
    .. "delle amministrazioni provinciali, dopo una discussione durata fino a tarda notte tra i "
    .. "rappresentanti della maggioranza e quelli dell'opposizione."
local italian = assert(NewsHyphen.load("prove/dati/Italian.pattern"))
local COLUMN = 560
local lines = NewsText.justified(PARAGRAPH, COLUMN, NewsFonts.measure("text"), italian)
check(#lines >= 3, "at least three lines: " .. #lines)
local three = { lines[1], lines[2], lines[3] }
local h = NewsFonts.lineHeight("text")
local X, Y = 100, 300
local colors, drawn_faces = {}, {}
local draw_text = kit.Draw.text
kit.Draw.text = function(bb, text, face, rect, align, color)
    colors[#colors + 1], drawn_faces[#drawn_faces + 1] = color, face
    return draw_text(bb, text, face, rect, align)
end
Fake.reset()
local INK = { gray = 0.8 }
local after = NewsFonts.paint(Fake.bb(), three, "text", X, Y, INK)
check(after == Y + 3 * h, "the y after the last line: " .. tostring(after))
local words = 0
for i, line in ipairs(three) do
    for _j, word in ipairs(line.words) do
        words = words + 1
        local call = Fake.calls[words]
        check(call and call.kind == "text" and call.text == word.text, "word " .. words .. " drawn")
        check(call.x == X + word.x and call.y == Y + (i - 1) * h and call.h == h,
            string.format("'%s' at %d,%d h %d", word.text, call.x, call.y, call.h))
        check(call.align == "left", "a word on the left of its place")
    end
end
check(#Fake.calls == words, "one drawing a word: " .. #Fake.calls .. " for " .. words)
local out = Fake.outside{ x = X, y = Y, w = COLUMN, h = 3 * h }
check(#out == 0, "inside the box:\n" .. table.concat(out, "\n"))
check(#Fake.cut() == 0, "no word cut short:\n" .. table.concat(Fake.cut(), "\n"))
for i = 1, words do
    check(colors[i] == INK, "the colour given")
    check(drawn_faces[i] == NewsFonts.face("text"), "drawn in the role's face")
end
-- A broken word's hyphen is drawn as part of it
local broken
for _i, line in ipairs(lines) do
    for _j, word in ipairs(line.words) do if word.broken == "-" then broken = word end end
end
check(broken and broken.text:sub(-1) == "-", "a hyphenated word in the paragraph")
-- Nothing to paint
Fake.reset()
check(NewsFonts.paint(Fake.bb(), {}, "text", X, Y) == Y and #Fake.calls == 0, "no lines: y as it was")
check(NewsFonts.paint(Fake.bb(), { { words = { { text = "", x = 0, w = 0 } }, width = 0 } }, "text", X, Y) == Y + h
    and #Fake.calls == 0, "an empty word isn't drawn, its line still counts")
-- A line from elsewhere, without widths: measured
check(NewsFonts.paint(Fake.bb(), { { words = { { text = "Roma", x = 4 } }, width = 40 } }, "meta", X, Y)
    == Y + NewsFonts.lineHeight("meta") and #Fake.calls == 1 and Fake.calls[1].w == NewsFonts.measure("meta")("Roma"),
    "a word without w: measured")
kit.Draw.text = draw_text
print("paint: ok")

-- spaced -----------------------------------------------------------------------------------------
local THIN = "\226\128\137"
local GAP = THIN .. THIN .. " "
check(NewsFonts.spaced("Città") == "C" .. THIN .. "I" .. THIN .. "T" .. THIN .. "T" .. THIN .. "À",
    "Città: " .. NewsFonts.spaced("Città"))
check(NewsFonts.spaced("  economia   e\tsocietà ") == table.concat({ "E", "C", "O", "N", "O", "M", "I", "A" }, THIN)
    .. GAP .. "E" .. GAP .. table.concat({ "S", "O", "C", "I", "E", "T", "À" }, THIN),
    "words: " .. NewsFonts.spaced("  economia   e\tsocietà "))
check(NewsFonts.spaced("perché più così è") == table.concat({ "P", "E", "R", "C", "H", "É" }, THIN) .. GAP
    .. table.concat({ "P", "I", "Ù" }, THIN) .. GAP .. table.concat({ "C", "O", "S", "Ì" }, THIN) .. GAP .. "È",
    "Italian accents: " .. NewsFonts.spaced("perché più così è"))
check(NewsFonts.spaced("e\204\129") == "E\204\129", "a combining accent stays on its letter")
check(NewsFonts.spaced("a\255b") == "A" .. THIN .. "\255" .. THIN .. "B", "a stray byte is a character")
check(NewsFonts.spaced("÷") == "÷", "÷ isn't a letter")
check(NewsFonts.spaced("") == "" and NewsFonts.spaced("   ") == "" and NewsFonts.spaced(nil) == "", "nothing: nothing")
print("spaced: ok")

os.execute("rm -rf '" .. fonts .. "'")
print("ok")
