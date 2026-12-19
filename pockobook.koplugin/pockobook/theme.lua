--[[--
Sizes, fonts and colours from PocketBook's own reader.

Sizes are in the firmware's dp: dp(56) is the same physical size on every device. On a
PocketBook the scale comes from InkView, as the firmware's Qt apps compute it (screen dpi
x the system's scale factor / 160); elsewhere it's the screen's dpi with a default scale
factor. A size measured in pixels on a capture is given in dp: its pixels divided by the
capture's scale.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local InkView = require("pockobook/inkview")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Screen = Device.screen
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Theme = {}

-- The system's scale factor, for when InkView can't tell us: the firmware's usual one
local DEFAULT_SCALE_FACTOR = 1.16

local function inkviewScale()
    local iv = InkView.load("screen scale", [[
        int get_screen_dpi();
        double get_screen_scale_factor();
    ]], { "get_screen_dpi", "get_screen_scale_factor" })
    if iv then return iv.get_screen_dpi() * iv.get_screen_scale_factor() / 160 end
end

Theme.dp_scale = inkviewScale() or Screen:getDPI() * DEFAULT_SCALE_FACTOR / 160

function Theme.dp(v)
    return math.floor(v * Theme.dp_scale + 0.5)
end

-- The density the theme's bitmap icons are drawn at, in pixels a dp (300 dpi at the
-- default scale factor); icons.lua scales them from it
Theme.ICON_DP_SCALE = 300 * DEFAULT_SCALE_FACTOR / 160

local dp = Theme.dp

--- A size from the firmware's 300 dpi designs, in design pixels (Global.pixelsFromDesign()
--- in its shared controls, which give most of their sizes this way).
function Theme.fromDesign(px)
    return dp(px * 160 / 300)
end

-- The firmware's type scale, in points (its FontStyles), as PBookOrbit found them
Theme.font_size = {
    heading = 13.44,
    body_large = 9.6,
    body = 8.16,
    body_small = 7.2,
    text_in_icons = 6,
}

-- Qt's points on the device: dp_scale x 160 pixels per inch, 72 points to an inch
function Theme.pointsToPixels(pt)
    return math.floor(pt * Theme.dp_scale * 160 / 72 + 0.5)
end

-- Off the device, where the firmware's files are: what pocketbook-kit's `pb device import`
-- saves, or $POCKOBOOK_DEVICE_DIR
Theme.device_dir = os.getenv("POCKOBOOK_DEVICE_DIR")
    or (os.getenv("HOME") or "") .. "/.local/share/pocketbook-kit/device"

-- The system font. The device has it in /ebrmain/fonts; elsewhere, the copy in
-- Theme.device_dir. KOReader's Noto Sans otherwise.
local font_dirs = {
    "/ebrmain/fonts",
    Theme.device_dir .. "/system/fonts",
}
-- Font:getFace() only loads a font outside KOReader's own fonts folder from the folders it
-- lists, and on a PocketBook it lists /ebrmain/fonts only with "Enable system fonts" on
-- (KOReader's system_fonts setting): without it the fallback is used.
local function findFont(file, fallback)
    for _, dir in ipairs(font_dirs) do
        local path = dir .. "/" .. file
        if lfs.attributes(path, "mode") == "file" then
            if Font:getFace(path, 12) then return path end
            logger.info("PocKoBook: KOReader can't load", path)
        end
    end
    logger.info("PocKoBook: no", file, "found, using", fallback)
    return fallback
end
Theme.font_regular = findFont("Roboto-Regular.ttf", "NotoSans-Regular.ttf")
Theme.font_bold = findFont("Roboto-Bold.ttf", "NotoSans-Bold.ttf")

-- Font:getFace() scales the size it's given by Screen:scaleBySize(), so ask for the size
-- that comes out at the pixel size we want
local size_scale = Screen:scaleBySize(1000000) / 1000000
local faces = {}

--- A face for text of the given size in pixels (a size measured on a capture, given in dp),
--- optionally bold.
function Theme.facePixels(pixels, bold)
    local key = pixels .. "px" .. (bold and "/bold" or "")
    if not faces[key] then
        faces[key] = Font:getFace(bold and Theme.font_bold or Theme.font_regular, (pixels - 0.5) / size_scale)
    end
    return faces[key]
end

--- A face for text of the given size in points, optionally bold.
function Theme.facePoints(pt, bold)
    return Theme.facePixels(Theme.pointsToPixels(pt), bold)
end

-- Bold italic: the system font's, or KOReader's Noto Sans, looked for when first asked
local bold_italic

--- A face in bold italic of the given size in points: a word picked out in a sentence
--- (the app Quotes' vocabulary).
function Theme.faceBoldItalic(pt)
    local key = pt .. "/bold italic"
    if not faces[key] then
        bold_italic = bold_italic or findFont("Roboto-BoldItalic.ttf", "NotoSans-BoldItalic.ttf")
        faces[key] = Font:getFace(bold_italic, (Theme.pointsToPixels(pt) - 0.5) / size_scale)
    end
    return faces[key]
end

-- Italic: the system font's, or KOReader's Noto Sans, looked for when first asked
local italic

--- A face in italic of the given size in points: a line that says where or how far
--- (the Replay screen's "Up to page N", an event's chapter).
function Theme.faceItalic(pt)
    local key = pt .. "/italic"
    if not faces[key] then
        italic = italic or findFont("Roboto-Italic.ttf", "NotoSans-Italic.ttf")
        faces[key] = Font:getFace(italic, (Theme.pointsToPixels(pt) - 0.5) / size_scale)
    end
    return faces[key]
end

--- A face for text in the given style ("body", "body_small"...), optionally bold.
function Theme.face(style, bold)
    return Theme.facePoints(Theme.font_size[style], bold)
end

-- Line heights, by face. A TextWidget's height comes from its face alone, and these are
-- asked for while painting, so each is measured once
local line_heights = {}

--- The height of a line of text in the face.
function Theme.faceLineHeight(face)
    local h = line_heights[face]
    if not h then
        local TextWidget = require("ui/widget/textwidget")
        local tw = TextWidget:new{ text = "Ag", face = face }
        h = tw:getSize().h
        tw:free()
        line_heights[face] = h
    end
    return h
end

--- How far under the top of a line of wrapped text (KOReader's TextBoxWidget, at its own
--- line height) the top of a capital letter is: for a mark set level with the capitals
--- (the Replay screen's icons). Worked out as TextBoxWidget places its baseline, from the
--- font's ascender and the height of its "H"; about a fifth of the line where it can't be.
function Theme.capTop(face)
    local ok, top = pcall(function()
        local line_h = math.floor(1.3 * face.size + 0.5)
        local face_h, ascender = face.ftsize:getHeightAndAscender()
        local spare = math.floor(line_h - face_h)
        local baseline = spare >= 0 and math.floor(ascender + spare / 2) or math.floor(ascender)
        return baseline - require("ui/rendertext"):getGlyph(face, 72).t
    end)
    if ok and type(top) == "number" and top >= 0 then return top end
    return math.floor(Theme.faceLineHeight(face) * 0.2)
end

--- The height of a line of text in the given style.
function Theme.lineHeight(style)
    return Theme.faceLineHeight(Theme.face(style))
end

-- Sizes from the firmware's QML (common-resources/global_values.js and the menu's files)
Theme.line = 1                         -- minimalLineHeight: separators, panel edges
Theme.status_bar_height = dp(56)       -- the system's status bar (not in the reader's QML)
Theme.header_height = dp(56) + 1       -- headerHeight
Theme.status_bar_height_panel = dp(55.46) -- the shared controls' defaultAppHeaderHeight
-- The theme's toolbar icons: 110 px at ICON_DP_SCALE
Theme.icon_size = dp(50.57)

--- An icon at x in the shared controls' header (AppHeader.qml) whose top is y: centred
--- over the header and its line below, as the firmware's back button is.
function Theme.headerIconRect(x, y)
    local icon = Theme.icon_size
    local h = Theme.status_bar_height_panel + Theme.line
    return Geom:new{ x = x, y = y + math.floor((h - icon) / 2 + 0.5), w = icon, h = icon }
end

Theme.WHITE = Blitbuffer.COLOR_WHITE
Theme.BLACK = Blitbuffer.COLOR_BLACK
Theme.GREY = Blitbuffer.gray(0.5)      -- disabled controls (#808080)

-- Remeasure fonts and sizes after the screen changes (rotation keeps dpi, so only faces)
function Theme.reset()
    faces = {}
    line_heights = {}
end

return Theme
