--[[--
PocKoBook: the News app's type. Gentium Book Plus in its four cuts, a size and a cut for each
role on the paper's pages (the article's text, titles, summaries...), how high their lines
are, the measure the line breaker (pockobook/newstext) is given, and the painting of the
lines it composes. And the plugin's own font in News' size, for what isn't on the paper.

The base is the pixel size of a book's text in KOReader at 22 (Screen:scaleBySize(22)): the
probe set the two side by side on the reader on 2026-12-16. Every role is that size times
its factor in SCALE, rounded to the pixel: the article's text 0.864 of it, as the index's
titles, the user's choice after reading the paper on the reader (the design of 2026-12-16, its
sections on the trials of 2026-12-17). A face is asked of KOReader as Theme.facePixels asks, for a size that comes out
at exactly those pixels, and Gentium by its file's path in KOReader's fonts folder, the way
the probe found it loads in the app. A cut whose file isn't there, or that KOReader can't
load, is the plugin's font instead (Theme.font_regular, Theme.font_bold: there is no italic,
so the italic is regular), with one line in the log.

A line is LINE times its face's pixel size high, not the face's own height (1.1, the same
design's). So the step from one baseline to the next is set here, the same for every line of
a role. SCALE and LINE are the one place to retouch them after a trial on the reader. Where
the baseline is in that height depends on the face: NewsFonts.baseline tells it, for two
roles set side by side on one line.

The header's title (NEWS, INDICE, a theme's name) and the empty screen's words are in the
plugin's own font, uiFace: Theme.face("body") with UI times its pixels, the paper being set
larger than the other apps. The status line isn't: it is the plugin's, as elsewhere.

Faces are made once and kept: making one is slow on the reader.
]]

local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Draw = require("pockobook/draw")
local NewsEdition = require("pockobook/newsedition")
local Theme = require("pockobook/theme")

local Screen = Device.screen

local NewsFonts = {}

-- Each role's size, as a factor of a book's text at 22, and its cut
NewsFonts.SCALE = {
    text = { size = 0.864, cut = "Regular" }, -- article text, as large as index_article
    heading = { size = 0.864, cut = "Bold" }, -- a heading in a saved article's text
    -- No type: its line's height is what the front page's and the index's whites are counted in
    space = { size = 0.84, cut = "Regular" },
    title = { size = 1.152, cut = "Bold" }, -- an article's title, the lead's on the front page
    summary = { size = 0.7728, cut = "Regular" }, -- under the lead's title
    brief = { size = 0.7728, cut = "Regular" },
    brief_theme = { size = 0.7728, cut = "Italic" }, -- a brief's theme's name, before its title
    box_title = { size = 0.8448, cut = "Bold" }, -- the front page's boxes
    band = { size = 0.7875, cut = "Regular" }, -- the edition's line, in the black band
    meta = { size = 0.63, cut = "Regular" }, -- time and sources, caption, a source's title
    source_name = { size = 0.63, cut = "Bold" },
    theme = { size = 0.5208, cut = "Bold" }, -- a theme's name over a title, «IN BREVE»: NewsFonts.spaced(name)
    index_title = { size = 0.96, cut = "Regular" }, -- the index's themes
    index_title_bold = { size = 0.96, cut = "Bold" }, -- its chosen theme
    index_article = { size = 0.864, cut = "Regular" }, -- its articles' titles, read
    index_article_bold = { size = 0.864, cut = "Bold" }, -- and not read
    foot_title = { size = 0.72, cut = "Italic" }, -- an article's title in its footer
}
-- A line's height, as a factor of its face's pixel size
NewsFonts.LINE = 1.1
-- The plugin's own font in News, as a factor of its "body" in the other apps
NewsFonts.UI = 1.2

NewsFonts.BOOK_SIZE = 22 -- KOReader's text size in a book, as Font:getFace takes it
NewsFonts.FONTS = "fonts" -- KOReader's fonts folder, from KOReader's own, where the app runs
local GENTIUM = "gentiumbookplus/GentiumBookPlus-%s.ttf" -- in it
-- Gentium's height and ascender, as factors of its pixel size (its files': 3000 and 2250 in
-- 2048): its baseline where KOReader's TextWidget can't be asked (off the reader)
local HEIGHT, ASCENDER = 3000 / 2048, 2250 / 2048

-- Faces by cut and pixel size; pixel sizes by role; the cuts already logged as missing
local faces, sizes, logged = {}, {}, {}
-- Where the baseline is in a line, by face (a face has one size, so one line height)
local baselines = {}
-- What Screen:scaleBySize multiplies by, for the size to ask Font:getFace for
local size_scale

local function spec(role)
    local found = NewsFonts.SCALE[role]
    if not found then error("NewsFonts: no role " .. tostring(role), 3) end
    return found
end

local function pixels(role)
    local px = sizes[role]
    if not px then
        px = math.max(1, math.floor(Screen:scaleBySize(NewsFonts.BOOK_SIZE) * spec(role).size + 0.5))
        sizes[role] = px
    end
    return px
end

-- Gentium's cut at px pixels; nil and why if its file isn't there or doesn't load.
-- Font:getFace scales the size it's given by Screen:scaleBySize, so it's asked for the size
-- that comes out at px (as Theme.facePixels does)
local function gentium(cut, px)
    local file = GENTIUM:format(cut)
    if lfs.attributes(NewsFonts.FONTS .. "/" .. file, "mode") ~= "file" then return nil, "no " .. file end
    size_scale = size_scale or Screen:scaleBySize(1000000) / 1000000
    local ok, face = pcall(Font.getFace, Font, file, (px - 0.5) / size_scale)
    if ok and face then return face end
    return nil, "KOReader can't load " .. file
end

--- The face of a role ("text", "title"...).
function NewsFonts.face(role)
    local cut, px = spec(role).cut, pixels(role)
    local key = cut .. "/" .. px
    local face = faces[key]
    if face then return face end
    local why
    face, why = gentium(cut, px)
    if not face then
        local bold = cut:find("Bold", 1, true) ~= nil
        if not logged[cut] then
            logged[cut] = true
            logger.warn("PocKoBook News:", why .. ", the plugin's font instead:",
                bold and Theme.font_bold or Theme.font_regular)
        end
        face = Theme.facePixels(px, bold)
    end
    faces[key] = face
    return face
end

--- How high a line of a role is, in pixels.
function NewsFonts.lineHeight(role)
    return math.max(1, math.floor(pixels(role) * NewsFonts.LINE + 0.5))
end

--- How far under the top of a role's line its baseline is, in pixels, as paint sets it:
--- Draw.text centres a TextWidget in the line's height, and the baseline in it is the face's.
--- Asked of the same widget once a face.
function NewsFonts.baseline(role)
    local face, line_h = NewsFonts.face(role), NewsFonts.lineHeight(role)
    local found = baselines[face]
    if found then return found end
    local ok, height, baseline = pcall(function()
        local tw = require("ui/widget/textwidget"):new{ text = "Ag", face = face }
        local h, b = tw:getSize().h, tw:getBaseline()
        tw:free()
        return h, b
    end)
    if not ok then
        height, baseline = math.ceil(pixels(role) * HEIGHT), math.floor(pixels(role) * ASCENDER + 0.5)
    end
    found = math.floor((line_h - height) / 2) + baseline
    baselines[face] = found
    return found
end

-- The widths measured so far, by face and string: a string's width in a face never changes
-- while the app runs, and the same words are composed over and over (the index at every
-- theme chosen or arrow, every page when the status line comes or goes, an article opened
-- again), each compose until 2026-12-19 measuring them all anew. A face no more used takes
-- its widths with it
local widths = setmetatable({}, { __mode = "k" })

-- A function giving the width in pixels of a string in a face, as Draw.text draws it. A
-- width that couldn't be had is 0, and is asked again the next time
local function measureIn(face)
    local known = widths[face]
    if not known then
        known = {}
        widths[face] = known
    end
    return function(text)
        if type(text) ~= "string" or text == "" then return 0 end
        local width = known[text]
        if width then return width end
        local ok, measured = pcall(Draw.textWidth, text, face)
        width = ok and tonumber(measured) or nil
        if not width then return 0 end
        known[text] = width
        return width
    end
end

--- The widths kept are dropped: when another edition opens, whose words are others (the
--- app stays open for days).
function NewsFonts.forgetWidths()
    widths = setmetatable({}, { __mode = "k" })
end

--- Each role's measure for a compose (NewsFonts.measure), made once per role.
function NewsFonts.measures()
    local by_role = {}
    return function(role)
        local m = by_role[role]
        if not m then
            m = NewsFonts.measure(role)
            by_role[role] = m
        end
        return m
    end
end

--- A function giving the width in pixels of a string in a role's face, as paint draws it:
--- 0 for an empty string, or one that can't be shaped.
function NewsFonts.measure(role)
    return measureIn(NewsFonts.face(role))
end

--- The plugin's own font at News' size: the header's title, the empty screen's words.
function NewsFonts.uiFace()
    return Theme.facePixels(math.floor(Theme.pointsToPixels(Theme.font_size.body) * NewsFonts.UI + 0.5))
end

--- How high a line of uiFace is, in pixels: the face's own, as Theme's.
function NewsFonts.uiLineHeight()
    return Theme.faceLineHeight(NewsFonts.uiFace())
end

--- measure, in uiFace.
function NewsFonts.uiMeasure()
    return measureIn(NewsFonts.uiFace())
end

--- Paints lines of NewsText's in a role's face: line i with its top at y + (i - 1) line
--- heights, each word at x + its x, in color (nil: black). Returns the y after the last line.
--- A word is drawn in a place as wide as its width, as high as the line: Draw.text sets it
--- the same way in each, so every line's baseline is a line height below the one before.
--- A word that measures nothing isn't drawn.
function NewsFonts.paint(bb, lines, role, x, y, color)
    if type(lines) ~= "table" then return y end
    local face, h = NewsFonts.face(role), NewsFonts.lineHeight(role)
    local measure
    for i, line in ipairs(lines) do
        local top = y + (i - 1) * h
        local words = type(line) == "table" and type(line.words) == "table" and line.words or {}
        for _j, word in ipairs(words) do
            local text = word.text
            if type(text) == "string" and text ~= "" then
                local w = tonumber(word.w)
                if not w then
                    measure = measure or NewsFonts.measure(role)
                    w = measure(text)
                end
                if w > 0 then
                    Draw.text(bb, text, face, Geom:new{ x = x + (tonumber(word.x) or 0), y = top, w = w, h = h },
                        "left", color)
                end
            end
        end
    end
    return y + #lines * h
end

-- Spaced capitals ------------------------------------------------------------------------------

local THIN = "\226\128\137" -- U+2009, between letters
-- Between words: two thin spaces and a space, about three times the gap between letters. The
-- space last, so a name broken into lines at it leaves its thin spaces at the end of a line
-- (where they show nothing), not at the start of the next
local WORD_GAP = THIN .. THIN .. " "

-- The characters of s: a lead byte and its continuation bytes, any other byte on its own
local function chars(s)
    local list, i, len = {}, 1, #s
    while i <= len do
        local b, size = s:byte(i), 1
        if b >= 0xC2 and b <= 0xDF then size = 2
        elseif b >= 0xE0 and b <= 0xEF then size = 3
        elseif b >= 0xF0 and b <= 0xF4 then size = 4 end
        for k = 1, size - 1 do
            local c = s:byte(i + k)
            if not c or c < 0x80 or c > 0xBF then
                size = 1
                break
            end
        end
        list[#list + 1] = s:sub(i, i + size - 1)
        i = i + size
    end
    return list
end

-- A combining accent (U+0300 to U+036F) stays on the letter before it
local function combining(char)
    return char:find("^\204[\128-\191]$") or char:find("^\205[\128-\175]$")
end

--- text in capitals (NewsEdition.upper), a thin space between its letters and a wider gap
--- between its words: the themes' names.
function NewsFonts.spaced(text)
    if type(text) ~= "string" then return "" end
    local words = {}
    for word in NewsEdition.upper(text):gmatch("%S+") do
        local out = {}
        for _i, char in ipairs(chars(word)) do
            if #out > 0 and not combining(char) then out[#out + 1] = THIN end
            out[#out + 1] = char
        end
        words[#words + 1] = table.concat(out)
    end
    return table.concat(words, WORD_GAP)
end

return NewsFonts
