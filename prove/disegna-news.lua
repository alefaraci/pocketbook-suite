-- PocKoBook: the News app's pages drawn on the Mac, as pictures, to look at before anything is
-- copied to the reader. A preview, not a trial (not a prova-*.lua: it needs FreeType and the
-- fonts, which the trials don't). The real screen (pockobook/newsscreen.lua) runs on the
-- stand-ins of the trials (prove/finto-news.lua, around prove/finto-koreader.lua) at the
-- reader's 1264 x 1680 and scale, with what they only write down drawn for real into a
-- screen of 8-bit greys:
--
-- - the text by FreeType (Homebrew's, through LuaJIT's ffi), Gentium Book Plus in its cuts
--   from $NEWS_FONTS for the paper's roles (NewsFonts) at their pixel sizes. A string's width
--   is the sum of its glyphs' advances, so the lines are broken by these widths, as on the
--   reader by the fonts' own; there the text goes through HarfBuzz (kerning, ligatures), so
--   a width may differ by a little, and a line may break at another word. A line is set in
--   its place as KOReader's TextWidget sets it (Draw.text): its face's height centred in the
--   place, the baseline at the face's ascender, cut with "…" if wider. A character the font
--   hasn't is KOReader's fallback fonts' (ui/font.lua), if $NEWS_FALLBACK_FONTS is given
--   (KOReader's fonts folder), else a box drawn in its place, and the run says which;
-- - the header's own text (NEWS, INDICE, a theme's name, the status line) in the plugin's
--   font, Noto Sans, from $NEWS_UI_FONTS if given (a folder with NotoSans-Regular.ttf, -Bold,
--   -Italic; KOReader has them in fonts/noto), else in Gentium's cuts in its place, as the run
--   says;
-- - the fills and the rules as the app fills them, in the theme's colours;
-- - each icon as the firmware theme's picture from $NEWS_ICONS if given (a folder of
--   <name>.png at the reader's density, on white as icons.lua has them; PocketBook's, so kept
--   out of the repository), and inverted, alone or in a black circle, where the app inverts it.
--   One that isn't there, or without the folder, as an outline of a square of its size, nothing
--   inside (no SVG is drawn): the plugin's as big as its SVG says at the reader's scale
--   (icons.lua), another an icon's size (Theme.icon_size);
-- - the header's menu (filterpopup.lua's own): the page under it faded (fade.lua's own), its
--   frame, its dotted lines;
-- - a photo, a chart, a table from its file, in greys, at its place's size (ImageMagick's); one
--   that isn't a picture (a trial's) as a grey rectangle; the firmware's status bar as an
--   empty box as high as the real one.
--
-- A dark page is the light one as the reader shows it in night mode: KOReader (or the
-- firmware) inverts the whole screen, and the pictures the screen inverted beforehand
-- (systemnight.lua's pictures) keep their colours. So every pixel is inverted but theirs.
--
-- It opens the edition in the folder given (edizione.json and its photos, <12 hex>.foto, as
-- the store keeps them) and goes through it as the trials do: the front page, its first
-- article with a photo opened by a tap on its block (from the index if it has none on the
-- front page) and its second page by a tap on the right half, the first without a photo, then
-- the index on its first theme with two of its titles opened and closed again (read, not
-- bold) and the others not, then on the theme in the middle and on the last, and the menu open
-- over the front page. It writes, in the output folder: prima-pagina.png,
-- prima-pagina-scura.png, articolo-1.png, articolo-2.png, articolo-senza-foto.png, indice.png,
-- indice-in-mezzo.png, indice-ultimo.png and menu.png (from a PGM each, by ImageMagick's `magick`), and says what was drawn out of the
-- screen or cut short. With a folder of articles saved from Safari instead (raccolta.json, as
-- the server sends it, and its pictures, <12 hex>.foto), it opens the server's example edition,
-- joins the collection to it and draws every page of each of its articles, light and dark:
-- safari-<article>-<page>.png and safari-<article>-<page>-scura.png. The store's folder it needs is made in the output folder and taken
-- away at the end; nothing else is written, nothing goes on the network. Both folders must be
-- outside the repository. From the repository's root:
--
--   NEWS_FONTS=<folder of GentiumBookPlus-{Regular,Bold,Italic,BoldItalic}.ttf> \
--   [NEWS_UI_FONTS=<folder of NotoSans-{Regular,Bold,Italic}.ttf>] \
--   [NEWS_ICONS=<folder of the firmware theme's icons, <name>.png>] \
--   [NEWS_FALLBACK_FONTS=<KOReader's fonts folder>] \
--   luajit prove/disegna-news.lua <edition's or collection's folder> <output folder>
--
-- Without the fonts or the folders, it says what's missing and ends with 2.

local ffi = require("ffi")

local USAGE = "usage: NEWS_FONTS=<fonts' folder> luajit prove/disegna-news.lua <edition's folder> <output folder>\n"
local CUTS = { "Regular", "Bold", "Italic", "BoldItalic" }
local FREETYPE = "/opt/homebrew/lib/libfreetype.dylib"
local PHOTO_GREY = 0.35 -- the place of a photo that isn't a picture, as a grey (0 white, 1 black)
-- KOReader's fallback fonts, in its order (ui/font.lua), in its fonts folder
local FALLBACKS = { "noto/NotoSans-Regular.ttf", "noto/NotoSansCJKsc-Regular.otf", "noto/NotoSansArabicUI-Regular.ttf",
    "noto/NotoSansDevanagariUI-Regular.ttf", "noto/NotoSansBengaliUI-Regular.ttf", "nerdfonts/symbols.ttf",
    "freefont/FreeSans.ttf", "freefont/FreeSerif.ttf" }

local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
local function ran(status) return status == 0 or status == true end
-- What a failure takes away first (the stand-ins' folder, once it is made)
local cleanup = function() end
local function fail(text)
    cleanup()
    io.stderr:write(text, "\n")
    os.exit(2)
end
local function isFile(path)
    local file = io.open(path, "rb")
    if file then file:close() return true end
    return false
end
-- A folder's absolute path, links resolved
local function absolute(path)
    local pipe = io.popen("cd " .. quote(path) .. " 2>/dev/null && pwd -P")
    local out = pipe:read("*l")
    pipe:close()
    return out
end

-- The arguments, the fonts, the repository -------------------------------------------------------

local edition_arg, out_arg = arg[1], arg[2]
if not edition_arg or not out_arg then fail(USAGE .. "missing: the edition's folder and the output folder") end
if not isFile("prove/finto-news.lua") then fail("run it from the repository's root: prove/finto-news.lua not found") end
local fonts_dir = os.getenv("NEWS_FONTS")
if not fonts_dir or fonts_dir == "" then
    fail(USAGE .. "missing: NEWS_FONTS, a folder with GentiumBookPlus-{Regular,Bold,Italic,BoldItalic}.ttf")
end
local gentium = {}
for _i, cut in ipairs(CUTS) do
    gentium[cut] = fonts_dir .. "/GentiumBookPlus-" .. cut .. ".ttf"
    if not isFile(gentium[cut]) then fail("missing: " .. gentium[cut]) end
end
-- The plugin's font for the header: Noto Sans if given, else Gentium in its place
local ui_dir = os.getenv("NEWS_UI_FONTS")
local ui = { Regular = gentium.Regular, Bold = gentium.Bold, Italic = gentium.Italic }
local ui_name = "Gentium Book Plus (NEWS_UI_FONTS not given)"
if ui_dir and ui_dir ~= "" then
    for cut in pairs(ui) do
        ui[cut] = ui_dir .. "/NotoSans-" .. cut .. ".ttf"
        if not isFile(ui[cut]) then fail("missing: " .. ui[cut]) end
    end
    ui_name = "Noto Sans"
end
local icons_dir = os.getenv("NEWS_ICONS")
if icons_dir == "" then icons_dir = nil end
if icons_dir and not isFile(icons_dir .. "/home.png") then fail("missing: " .. icons_dir .. "/home.png") end
local fallback_dir = os.getenv("NEWS_FALLBACK_FONTS")
if fallback_dir == "" then fallback_dir = nil end
for _i, name in ipairs(fallback_dir and FALLBACKS or {}) do
    if not isFile(fallback_dir .. "/" .. name) then fail("missing: " .. fallback_dir .. "/" .. name) end
end
local saved_there = isFile(edition_arg .. "/raccolta.json")
if not saved_there and not isFile(edition_arg .. "/edizione.json") then
    fail("missing: " .. edition_arg .. "/edizione.json, or raccolta.json")
end
local repo = absolute(".")
local edition_dir = absolute(edition_arg)
-- The output folder where it will be, looked at before it is made: one not there yet is a
-- new name in a folder that is
local out_dir = absolute(out_arg)
if not out_dir then
    local parent, name = out_arg:match("^(.*)/([^/]+)/*$")
    parent = absolute(parent == "" and "/" or parent or ".")
    if not parent then fail("the output folder's parent isn't there: " .. out_arg) end
    out_dir = parent .. "/" .. (name or out_arg)
end
local function inside(path) return path == repo or path:sub(1, #repo + 1) == repo .. "/" end
if inside(edition_dir) or inside(out_dir) then fail("the edition's folder and the output folder must be outside the repository") end
if not ran(os.execute("mkdir -p " .. quote(out_dir))) then fail("the output folder can't be made: " .. out_dir) end
if not ran(os.execute("command -v magick >/dev/null")) then fail("missing: ImageMagick's magick") end

-- FreeType -------------------------------------------------------------------------------------

-- Of FreeType's records only the fields read here, up to the last one read (they are only
-- ever reached through FreeType's own pointers)
ffi.cdef[[
typedef struct { void *data; void *finalizer; } pbn_Generic;
typedef struct { long xMin, yMin, xMax, yMax; } pbn_BBox;
typedef struct { long x, y; } pbn_Vector;
typedef struct {
    unsigned int rows; unsigned int width; int pitch; unsigned char *buffer;
    unsigned short num_grays; unsigned char pixel_mode; unsigned char palette_mode; void *palette;
} pbn_Bitmap;
typedef struct {
    long width, height, horiBearingX, horiBearingY, horiAdvance, vertBearingX, vertBearingY, vertAdvance;
} pbn_GlyphMetrics;
typedef struct {
    void *library; void *face; void *next; unsigned int glyph_index; pbn_Generic generic;
    pbn_GlyphMetrics metrics; long linearHoriAdvance; long linearVertAdvance; pbn_Vector advance;
    int format; pbn_Bitmap bitmap; int bitmap_left; int bitmap_top;
} pbn_GlyphSlot;
typedef struct {
    long num_faces, face_index, face_flags, style_flags, num_glyphs;
    char *family_name; char *style_name; int num_fixed_sizes; void *available_sizes;
    int num_charmaps; void *charmaps; pbn_Generic generic; pbn_BBox bbox;
    unsigned short units_per_EM; short ascender, descender, height;
    short max_advance_width, max_advance_height, underline_position, underline_thickness;
    pbn_GlyphSlot *glyph;
} pbn_Face;
int FT_Init_FreeType(void **library);
int FT_New_Face(void *library, const char *path, long index, pbn_Face **face);
int FT_Set_Pixel_Sizes(pbn_Face *face, unsigned int width, unsigned int height);
unsigned int FT_Get_Char_Index(pbn_Face *face, unsigned long code);
int FT_Load_Glyph(pbn_Face *face, unsigned int index, int flags);
]]
local loaded_ft, ft = pcall(ffi.load, FREETYPE)
if not loaded_ft then fail("missing: FreeType at " .. FREETYPE .. " (brew install freetype)") end
local LOAD = 4 + 65536 -- FT_LOAD_RENDER | FT_LOAD_TARGET_LIGHT
local library = ffi.new("void *[1]")
assert(ft.FT_Init_FreeType(library) == 0, "FreeType doesn't start")

-- A font file at a pixel size, as KOReader's Font:getFace makes it (FT_Set_Pixel_Sizes): its
-- height and ascender in pixels (face_height and face_ascender, scaled by y_ppem / units, as
-- ffi/freetype.lua's getHeightAndAscender), its glyphs kept as they're asked
local faces = {}
local function ftFace(path, px)
    local key = path .. "/" .. px
    if faces[key] then return faces[key] end
    local holder = ffi.new("pbn_Face *[1]")
    assert(ft.FT_New_Face(library[0], path, 0, holder) == 0, "FreeType can't open " .. path)
    local face = holder[0]
    assert(ft.FT_Set_Pixel_Sizes(face, px, px) == 0, "no size " .. px .. " for " .. path)
    local scale = px / face.units_per_EM
    faces[key] = { ft = face, px = px, height = face.height * scale, ascender = face.ascender * scale, glyphs = {} }
    return faces[key]
end

-- A character's glyph: its advance in pixels (unhinted), and its bitmap; or `missing`
-- (looked for in the fallback fonts, at the same size, if the font hasn't it)
local no_glyph = {}
local function glyph(f, code)
    local g = f.glyphs[code]
    if g then return g end
    local index, from = ft.FT_Get_Char_Index(f.ft, code), f
    for _i, name in ipairs(fallback_dir and FALLBACKS or {}) do
        if index ~= 0 then break end
        from = ftFace(fallback_dir .. "/" .. name, f.px)
        index = ft.FT_Get_Char_Index(from.ft, code)
    end
    if index == 0 or ft.FT_Load_Glyph(from.ft, index, LOAD) ~= 0 then
        g = { missing = true, advance = 0.6 * f.px }
        no_glyph[string.format("U+%04X", code)] = true
    else
        local slot = from.ft.glyph
        local bm = slot.bitmap
        g = { advance = tonumber(slot.linearHoriAdvance) / 65536, w = bm.width, h = bm.rows, pitch = bm.pitch,
              left = slot.bitmap_left, top = slot.bitmap_top,
              bytes = bm.buffer ~= nil and ffi.string(bm.buffer, math.abs(bm.pitch) * bm.rows) or "" }
    end
    f.glyphs[code] = g
    return g
end

-- The code points of a UTF-8 string; a byte that isn't UTF-8 is U+FFFD
local function codes(s)
    local out, i, n = {}, 1, #s
    while i <= n do
        local b = s:byte(i)
        local size, code = 1, b
        if b >= 0xF0 and b <= 0xF4 then size, code = 4, b - 0xF0
        elseif b >= 0xE0 then size, code = 3, b - 0xE0
        elseif b >= 0xC2 and b <= 0xDF then size, code = 2, b - 0xC0
        elseif b >= 0x80 then size, code = 0, 0xFFFD end
        if size == 0 then
            i = i + 1
        else
            for k = 1, size - 1 do
                local c = s:byte(i + k)
                if not c or c < 0x80 or c > 0xBF then size, code = 1, 0xFFFD break end
                code = code * 64 + (c - 0x80)
            end
            i = i + size
        end
        out[#out + 1] = code
    end
    return out
end

local function widthOf(text, f)
    local sum = 0
    for _i, code in ipairs(codes(text)) do sum = sum + glyph(f, code).advance end
    return sum
end

-- The screen: 8-bit greys, 255 white ------------------------------------------------------------

local F = (function()
    -- The stand-ins' folder (os.tmpname's, beside which finto-news makes its own) in the output
    -- folder, so that nothing is written elsewhere
    local tmpname = os.tmpname
    os.tmpname = function() return out_dir .. "/lua_disegna" end
    os.execute("rm -rf " .. quote(out_dir .. "/lua_disegna-disegna-news"))
    local made = dofile("prove/finto-news.lua")("disegna-news")
    os.tmpname = tmpname
    cleanup = made.cleanup
    return made
end)()
local Fake, Theme, Draw = F.Fake, F.Theme, F.Draw
local W, H = F.W, F.H
local canvas = ffi.new("uint8_t[?]", W * H)
local photo_rects = {}

local function level(color)
    local gray = type(color) == "table" and tonumber(color.gray) or 1
    return math.floor(255 - 255 * gray + 0.5)
end

-- bb's place on the screen: a view of it (bb:viewport) moves and cuts
local function onScreen(bb, x, y, w, h)
    local view = bb and bb.view
    local cx, cy, cw, ch = 0, 0, W, H
    if view then
        x, y = x + view.x, y + view.y
        cx, cy, cw, ch = view.x, view.y, view.w, view.h
    end
    return x, y, w, h, { x = math.max(cx, 0), y = math.max(cy, 0), x2 = math.min(cx + cw, W), y2 = math.min(cy + ch, H) }
end

local function fillRect(bb, x, y, w, h, value)
    local clip
    x, y, w, h, clip = onScreen(bb, math.floor(x), math.floor(y), math.floor(w), math.floor(h))
    local x1, y1 = math.max(x, clip.x), math.max(y, clip.y)
    local x2, y2 = math.min(x + w, clip.x2), math.min(y + h, clip.y2)
    if x2 <= x1 or y2 <= y1 then return end
    for row = y1, y2 - 1 do ffi.fill(canvas + row * W + x1, x2 - x1, value) end
end

local function outline(bb, x, y, w, h, thick, value)
    fillRect(bb, x, y, w, thick, value)
    fillRect(bb, x, y + h - thick, w, thick, value)
    fillRect(bb, x, y, thick, h, value)
    fillRect(bb, x + w - thick, y, thick, h, value)
end

-- A glyph's bitmap laid on the screen at (x, y), its top-left, in the grey `value`
local function blend(bb, g, x, y, value)
    local _w, _h, clip
    x, y, _w, _h, clip = onScreen(bb, x, y, g.w, g.h)
    local bytes = g.bytes
    for row = 0, g.h - 1 do
        local sy = y + row
        if sy >= clip.y and sy < clip.y2 then
            for col = 0, g.w - 1 do
                local sx = x + col
                local a = bytes:byte(row * g.pitch + col + 1)
                if a > 0 and sx >= clip.x and sx < clip.x2 then
                    local i = sy * W + sx
                    local p = canvas[i]
                    canvas[i] = p + math.floor((value - p) * a / 255 + 0.5)
                end
            end
        end
    end
end

-- KOReader's faces as the stand-ins make them, to a file: Gentium's by its cut (Font:getFace's
-- name), the plugin's (Theme's faces: no name, or Noto's) Noto Sans or its stand-in
local function fileOf(face)
    local cut = type(face.name) == "string" and face.name:match("GentiumBookPlus%-(%a+)%.ttf")
    if cut and gentium[cut] then return gentium[cut] end
    if face.italic then return ui.Italic end
    return face.bold and ui.Bold or ui.Regular
end
local function ftOf(face) return ftFace(fileOf(face), math.max(1, math.floor(face.px))) end

local ELLIPSIS = "\226\128\166"
local PADDING = require("device").screen:scaleBySize(2) -- TextWidget's, Size.padding.small

-- Text as TextWidget cuts it to max_width: whole characters, "…" last
local function fitted(text, f, max_width)
    if widthOf(text, f) <= max_width then return text end
    local list = codes(text)
    local room = max_width - widthOf(ELLIPSIS, f)
    local keep, sum = 0, 0
    for i, code in ipairs(list) do
        sum = sum + glyph(f, code).advance
        if sum > room then break end
        keep = i
    end
    local out = {}
    for i = 1, keep do
        local code = list[i]
        if code < 0x80 then out[i] = string.char(code)
        elseif code < 0x800 then out[i] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
        elseif code < 0x10000 then
            out[i] = string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
        else
            out[i] = string.char(0xF0 + math.floor(code / 262144), 0x80 + math.floor(code / 4096) % 64,
                0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
        end
    end
    return table.concat(out) .. ELLIPSIS
end

-- A line from its left edge x and its baseline; a missing glyph as a box
local function drawLine(bb, text, f, x, baseline, value)
    local pen = x
    for _i, code in ipairs(codes(text)) do
        local g = glyph(f, code)
        if g.missing then
            local bw, bh = math.max(2, math.floor(0.5 * f.px)), math.max(3, math.floor(0.7 * f.px))
            outline(bb, math.floor(pen + 0.05 * f.px + 0.5), baseline - bh, bw, bh, math.max(1, math.floor(f.px / 20)), value)
        elseif g.w > 0 then
            blend(bb, g, math.floor(pen + 0.5) + g.left, baseline - g.top, value)
        end
        pen = pen + g.advance
    end
end

-- The stand-ins' drawing, drawn: what they write down still written (Fake.calls: what falls
-- outside the screen, what is cut short), then painted --------------------------------------------

local noteText, noteFill, noteIcon = Draw.text, Draw.fill, Draw.icon

function Draw.textWidth(text, face)
    return math.ceil(widthOf(tostring(text), ftOf(face)) - 1e-6)
end

function Draw.text(bb, text, face, rect, align, color)
    local size = noteText(bb, text, face, rect, align, color)
    local f = ftOf(face)
    text = fitted(tostring(text), f, rect.w)
    local w = Draw.textWidth(text, face)
    local h = math.ceil(f.height) + 2 * PADDING
    local x = rect.x + math.floor((rect.w - w) / 2)
    if align == "left" then x = rect.x elseif align == "right" then x = rect.x + rect.w - w end
    local top = rect.y + math.floor((rect.h - h) / 2)
    drawLine(bb, text, f, x, top + math.floor(f.ascender + 0.5) + PADDING, level(color))
    return size
end

function Draw.fill(bb, x, y, w, h, color)
    noteFill(bb, x, y, w, h, color)
    fillRect(bb, x, y, w, h, level(color))
end

-- An icon's size: the plugin's SVG's (its own width, at the reader's scale, as icons.lua
-- scales it; the firmware's icon a stand-in for has its stand-in's), else an icon's
local icon_sizes = {}
local function iconSize(name)
    if icon_sizes[name] then return icon_sizes[name] end
    local Icons = require("pockobook/icons")
    local own = (Icons.STAND_INS or {})[name] or name
    local size = Theme.icon_size
    local file = io.open("pockobook.koplugin/icons/" .. tostring(own) .. ".svg", "rb")
    if file then
        local head = file:read(4096) or ""
        file:close()
        local svg_w = tonumber(head:match("<svg[^>]-%swidth=\"([%d%.]+)"))
        if svg_w then size = math.floor(svg_w * Theme.dp_scale / Theme.ICON_DP_SCALE + 0.5) end
    end
    icon_sizes[name] = size
    return size
end

-- An icon's picture from $NEWS_ICONS, its greys on white: { w, h, bytes }, or false
local pictures = {}
local function picture(name)
    if pictures[name] ~= nil then return pictures[name] end
    pictures[name] = false
    local png = icons_dir and icons_dir .. "/" .. name .. ".png"
    if png and isFile(png) then
        local pipe = assert(io.popen("magick " .. quote(png) .. " -background white -flatten -colorspace Gray -depth 8 pgm:-", "r"))
        local data = pipe:read("*a")
        pipe:close()
        local w, h, at = data:match("^P5%s+(%d+)%s+(%d+)%s+255%s()")
        if not w then fail("magick didn't read " .. png) end
        pictures[name] = { w = tonumber(w), h = tonumber(h), bytes = data:sub(at) }
    end
    return pictures[name]
end

-- A picture centred in rect, inverted or not, and only its pixels in the circle of radius r
-- around the rect's middle, if r is given
local function lay(bb, pic, rect, inverted, r)
    local x = rect.x + math.floor((rect.w - pic.w) / 2)
    local y = rect.y + math.floor((rect.h - pic.h) / 2)
    local cx, cy = rect.x + rect.w / 2, rect.y + rect.h / 2
    for row = 0, pic.h - 1 do
        for col = 0, pic.w - 1 do
            local dx, dy = x + col + 0.5 - cx, y + row + 0.5 - cy
            if not r or dx * dx + dy * dy < r * r then
                local v = pic.bytes:byte(row * pic.w + col + 1)
                fillRect(bb, x + col, y + row, 1, 1, inverted and 255 - v or v)
            end
        end
    end
end

function Draw.iconInverted(bb, name, rect)
    noteIcon(bb, name, rect)
    local pic = picture(name)
    if pic then lay(bb, pic, rect, true) end
    return true
end

function Draw.iconInvertedCircle(bb, name, rect)
    noteIcon(bb, name, rect)
    local r = math.min(rect.w, rect.h) / 2
    for y = 0, rect.h - 1 do
        local dy = y + 0.5 - rect.h / 2
        local half = math.floor(math.sqrt(math.max(0, r * r - dy * dy)) + 0.5)
        fillRect(bb, rect.x + math.floor(rect.w / 2) - half, rect.y + y, 2 * half, 1, level(Theme.BLACK))
    end
    local pic = picture(name)
    if pic then lay(bb, pic, rect, true, r) end
    return true
end

-- What the menu is drawn with: the page faded, kept off the screen and copied back, a frame and
-- a block with round corners, a dotted line
local noteRounded, noteLighten, noteFrame, noteDotted = Draw.roundedRect, Draw.lighten, Draw.dialogFrame, Draw.dottedLine

local function rounded(bb, x, y, w, h, r, value)
    for row = 0, h - 1 do
        local dy = math.max(r - row - 0.5, row + 0.5 - (h - r), 0)
        local cut = math.floor(r - math.sqrt(math.max(0, r * r - dy * dy)) + 0.5)
        fillRect(bb, x + cut, y + row, w - 2 * cut, 1, value)
    end
end

function Draw.roundedRect(bb, x, y, w, h, color, r)
    noteRounded(bb, x, y, w, h, color, r)
    rounded(bb, x, y, w, h, r or 0, level(color))
end

function Draw.dialogFrame(bb, rect, border, radius)
    noteFrame(bb, rect, border, radius)
    radius = radius or math.floor(Theme.dp(5.3) + border / 2)
    rounded(bb, rect.x, rect.y, rect.w, rect.h, radius, level(Theme.BLACK))
    rounded(bb, rect.x + border, rect.y + border, rect.w - 2 * border, rect.h - 2 * border,
        math.max(0, radius - border), level(Theme.WHITE))
end

function Draw.dottedLine(bb, x, y, w, color)
    noteDotted(bb, x, y, w, color)
    for px = x, x + w - 1, 2 do fillRect(bb, px, y, 1, 1, level(color)) end
end

function Draw.lighten(bb, x, y, w, h, by)
    noteLighten(bb, x, y, w, h, by)
    for row = math.max(0, y), math.min(H, y + h) - 1 do
        for i = row * W + math.max(0, x), row * W + math.min(W, x + w) - 1 do
            canvas[i] = canvas[i] + math.floor((255 - canvas[i]) * by + 0.5)
        end
    end
end

function Draw.buffer(w, h)
    return { pixels = ffi.new("uint8_t[?]", w * h), width = w, free = function() end }
end

local noteCopy = Draw.copyRaw
function Draw.copyRaw(dst, src, x, y, ox, oy, w, h)
    if not src then return noteCopy(dst, src, x, y, ox, oy, w, h) end -- a photo's, only written down
    local to, to_w = dst.pixels or canvas, dst.pixels and dst.width or W
    local from, from_w = src.pixels or canvas, src.pixels and src.width or W
    for row = 0, h - 1 do ffi.copy(to + (y + row) * to_w + x, from + (oy + row) * from_w + ox, w) end
end

function Draw.icon(bb, name, rect)
    noteIcon(bb, name, rect)
    local pic = picture(name)
    if pic then
        lay(bb, pic, rect)
        return true
    end
    local size = iconSize(name)
    outline(bb, rect.x + math.floor((rect.w - size) / 2), rect.y + math.floor((rect.h - size) / 2), size, size,
        2, level(Theme.BLACK))
    return true
end

-- A photo decoded, in greys, at the size asked; without `bytes` if it isn't a picture. KOReader's
-- decoder takes its bytes, magick a file: kept beside the pages for a moment
local renderPhoto = package.loaded["ui/renderimage"].renderImageData
package.loaded["ui/renderimage"].renderImageData = function(self, data, size, frames, w, h)
    local photo = renderPhoto(self, data, size, frames, w, h)
    local kept = out_dir .. "/lua_disegna-foto"
    F.writeFile(kept, data)
    local pipe = assert(io.popen(string.format("magick %s -resize %dx%d! -colorspace Gray -depth 8 gray:- 2>/dev/null",
        quote(kept), w, h), "r"))
    local greys = pipe:read("*a")
    pipe:close()
    os.remove(kept)
    if #greys == w * h then photo.bytes = greys end
    return photo
end
-- Which of them keep their colours in the dark: those the screen gives to systemnight.lua
package.loaded["pockobook/systemnight"].pictures = function(_record, photos)
    for _i, photo in ipairs(photos) do photo.keeps_colours = true end
end

-- A photo laid in its place, noted to stay as it is in the dark picture if it is to
local notePhoto = Draw.blitFrom
function Draw.blitFrom(bb, src, x, y, ox, oy, w, h)
    notePhoto(bb, src, x, y, ox, oy, w, h)
    if src.bytes then
        for row = 0, h - 1 do
            for col = 0, w - 1 do fillRect(bb, x + col, y + row, 1, 1, src.bytes:byte((oy + row) * src.w + ox + col + 1)) end
        end
    else
        fillRect(bb, x, y, w, h, level({ gray = PHOTO_GREY }))
    end
    if src.keeps_colours then
        local sx, sy = onScreen(bb, x, y, w, h)
        photo_rects[#photo_rects + 1] = { x = sx, y = sy, w = w, h = h }
    end
end

-- The firmware's status bar: an empty box as high as the real one, its line under it
local StatusBar = package.loaded["pockobook/statusbar"]
function StatusBar:paintTo(bb, x, y)
    Draw.fill(bb, x, y, self.width, self.dimen.h, Theme.WHITE)
    outline(bb, x, y, self.width, Theme.status_bar_height, 1, level(Theme.GREY))
    Draw.fill(bb, x, y + Theme.status_bar_height, self.width, Theme.line, Theme.BLACK)
end

-- Gentium where NewsFonts looks for it (its FONTS folder, gentiumbookplus/): the files of
-- $NEWS_FONTS; Font:getFace's faces keep their file's name, which says the cut
local NewsFonts = require("pockobook/newsfonts")
local lfs = package.loaded["libs/libkoreader-lfs"]
local attributes = lfs.attributes
NewsFonts.FONTS = "$NEWS_FONTS"
function lfs.attributes(path, what)
    local cut = path:sub(1, #NewsFonts.FONTS) == NewsFonts.FONTS and path:match("GentiumBookPlus%-(%a+)%.ttf$")
    if cut then return gentium[cut] and "file" or nil end
    return attributes(path, what)
end

-- The pictures ----------------------------------------------------------------------------------

local written = {}
local function save(name, dark)
    local pgm = out_dir .. "/" .. name .. ".pgm"
    local file = assert(io.open(pgm, "wb"))
    file:write(string.format("P5\n%d %d\n255\n", W, H))
    if dark then
        local copy = ffi.new("uint8_t[?]", W * H)
        for i = 0, W * H - 1 do copy[i] = 255 - canvas[i] end
        for _i, r in ipairs(photo_rects) do
            for row = math.max(r.y, 0), math.min(r.y + r.h, H) - 1 do
                for col = math.max(r.x, 0), math.min(r.x + r.w, W) - 1 do copy[row * W + col] = canvas[row * W + col] end
            end
        end
        file:write(ffi.string(copy, W * H))
    else
        file:write(ffi.string(canvas, W * H))
    end
    file:close()
    local png = out_dir .. "/" .. name .. ".png"
    local ok = ran(os.execute("magick " .. quote(pgm) .. " " .. quote(png)))
    os.remove(pgm)
    if not ok then fail("magick didn't make " .. png) end
    written[#written + 1] = png
end

-- What the screen draws, drawn, and what is open over it; what falls outside the screen or is
-- cut short, said
local function draw(screen, name, dark_too, over)
    Fake.reset()
    photo_rects = {}
    ffi.fill(canvas, W * H, 255)
    screen:paintTo(Fake.bb(), 0, 0)
    if over then over:paintTo(Fake.bb(), 0, 0) end
    for _i, line in ipairs(F.logLines("wasn't drawn")) do print(name .. ": " .. line) end
    for _i, what in ipairs(Fake.outside{ x = 0, y = 0, w = W, h = H }) do print(name .. ": outside the screen: " .. what) end
    for _i, what in ipairs(Fake.cut()) do print(name .. ": cut short: " .. what) end
    save(name)
    if dark_too then save(name .. "-scura", true) end
end

-- The edition, in the store's folder -------------------------------------------------------------

local function slurp(path)
    local file = assert(io.open(path, "rb"))
    local data = file:read("*a")
    file:close()
    return data
end
local edition_file = saved_there and "server/tests/news_fixtures/edizione-esempio.json" or edition_dir .. "/edizione.json"
local text = slurp(edition_file)
local edition, why = F.NewsEdition.read(text)
if not edition then fail("the edition doesn't read: " .. tostring(why)) end
local store_dir = F.DIR .. "/" .. edition.id
assert(ran(os.execute("mkdir -p " .. quote(store_dir))))
F.writeFile(store_dir .. "/edizione.json", text)
local saved_dir = F.ROOT .. "/" .. F.NewsScreen.SAVED
if saved_there then assert(ran(os.execute("mkdir -p " .. quote(saved_dir)))) end
os.execute("cp -X " .. quote(edition_dir) .. "/*.foto " .. quote(saved_there and saved_dir or store_dir) .. "/ 2>/dev/null")

-- Through the screen, as the trials go -------------------------------------------------------------

-- What the scheduler holds, run (a control's press lets go of it)
local function settle()
    for _round = 1, 50 do
        if #F.scheduled == 0 then return end
        local now = {}
        for i, e in ipairs(F.scheduled) do now[i] = e end
        for i = #F.scheduled, 1, -1 do F.scheduled[i] = nil end
        for _i, e in ipairs(now) do e.fn() end
    end
end

local screen = F.NewsScreen.open()
if not screen.edition then fail("the edition didn't open") end

local function finish()
    F.NewsScreen.close()
    F.cleanup()
    for _i, png in ipairs(written) do print(png) end
    for code in pairs(no_glyph) do print("no glyph for " .. code) end
end

-- A collection: every page of its articles
if saved_there then
    local NewsSaved = require("pockobook/newssaved")
    local collection, wrong = NewsSaved.read(slurp(edition_dir .. "/raccolta.json"))
    if not collection then fail("the collection doesn't read: " .. tostring(wrong)) end
    NewsSaved.join(screen.edition, collection)
    for i, article in ipairs(collection.articles) do
        local started = os.clock()
        screen:show{ kind = "article", id = article.id, n = 1 }
        print(string.format("safari-%d: %d pages, %.0f ms: %s", i, #screen.article.pages, (os.clock() - started) * 1000,
            article.title))
        for n = 1, #screen.article.pages do
            screen:show{ kind = "article", id = article.id, n = n }
            draw(screen, string.format("safari-%d-%02d", i, n), true)
        end
    end
    finish()
    os.exit(0)
end

local function back()
    F.tapRect(screen, screen.back_rect)
    settle()
end
local function toFront()
    for _i = 1, 5 do
        if screen.view.kind == "front" then return end
        back()
    end
end
local function rowOf(col, key, id)
    for _i, row in ipairs(col.rows) do if row[key] == id then return row end end
end
-- A column of the index scrolled by its down arrow until it shows the row, if it can
local function scrolledTo(side, key, id)
    for _i = 1, 100 do
        local row = rowOf(screen.index[side], key, id)
        if row then return row end
        local bar = screen.index[side].bar
        if not (bar and screen.index[side].down_from) then return nil end
        F.tapRect(screen, bar.down)
    end
end
-- An article opened by a tap on its block of the front page, else from the index
local function open(id)
    toFront()
    for _i, block in ipairs(screen.page.blocks) do
        if block.article == id then
            F.tapRect(screen, block.rect)
            return screen.view.kind == "article" and screen.view.id == id
        end
    end
    F.tapRect(screen, screen.index_rect)
    local theme = scrolledTo("left", "theme", edition.by_id[id].theme)
    if theme then F.tapRect(screen, theme) end
    local row = scrolledTo("right", "article", id)
    if row then F.tapRect(screen, row) end
    return screen.view.kind == "article" and screen.view.id == id
end

-- The articles in the order a reader meets them: the front page's blocks, then the themes'
local order, seen = {}, {}
for _i, block in ipairs(screen.page.blocks) do
    if not seen[block.article] then order[#order + 1], seen[block.article] = block.article, true end
end
for _i, page in ipairs(screen.edition.pages) do
    for _j, id in ipairs(page.articles) do
        if not seen[id] then order[#order + 1], seen[id] = id, true end
    end
end
local with_photo, without_photo
for _i, id in ipairs(order) do
    local article = screen.edition.by_id[id]
    if not with_photo and screen:hasPhoto(article) then with_photo = id end
    if not without_photo and not article.photo then without_photo = id end
end

print("edition " .. edition.id .. ", the header's text in " .. ui_name)
draw(screen, "prima-pagina", true)

if with_photo and open(with_photo) then
    draw(screen, "articolo-1")
    if #screen.article.pages > 1 then
        F.tapAt(screen, W * 0.75, H / 2)
        draw(screen, "articolo-2")
    else
        print("articolo-2: the article with a photo has one page")
    end
else
    print("articolo-1, articolo-2: no article with a photo there")
end

if without_photo and open(without_photo) then
    draw(screen, "articolo-senza-foto")
else
    print("articolo-senza-foto: no article without a photo")
end

-- The index on its first theme: its first and third titles opened and closed again
toFront()
F.tapRect(screen, screen.index_rect)
for _i, k in ipairs{ 1, 3 } do
    local row = screen.view.kind == "index" and screen.index.right.rows[k]
    if row then
        F.tapRect(screen, row)
        if screen.view.kind == "article" then back() end
    end
end
if screen.view.kind == "index" then
    draw(screen, "indice")
    local themes = screen.edition.pages
    for _i, pick in ipairs{ { "indice-in-mezzo", math.ceil(#themes / 2) }, { "indice-ultimo", #themes } } do
        local row = scrolledTo("left", "theme", themes[pick[2]].theme)
        if row then
            F.tapRect(screen, row)
            draw(screen, pick[1])
        else
            print(pick[1] .. ": its theme isn't in the column")
        end
    end
else
    print("indice: the index didn't open")
end

-- The menu, over the front page
toFront()
draw(screen, "menu", false, F.openMenu(screen))

finish()
