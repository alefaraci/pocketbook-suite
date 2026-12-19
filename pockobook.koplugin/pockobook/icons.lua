--[[--
Icons from the system theme, by the firmware's names ("back", "search_inv"...).

On the device they come from the theme itself through InkView's GetResource(), as the
firmware's apps load them. Elsewhere they come from the PNGs in Theme.device_dir (see
theme.lua). Icons the theme doesn't have are SVGs in the plugin's icons folder; a theme's
icon that some theme may lack has a drawing of the plugin's in its place (Icons.STAND_INS,
with a line in the log, once).

The theme's bitmaps are drawn at Theme.ICON_DP_SCALE and scaled to the screen's. Whether
every model's theme draws them at that density is unchecked.
]]

local Blitbuffer = require("ffi/blitbuffer")
local bit = require("bit")
local ffi = require("ffi")
local InkView = require("pockobook/inkview")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Theme = require("pockobook/theme")

local Icons = {}

--- The app News' icons (newsscreen.lua), by what they stand for, all the firmware theme's: the
--- header's (the index, the menu; its way out is "home" or "back"), the menu's rows' (refresh,
--- download, an article added), the first two also the empty screen's rows'.
Icons.NEWS = {
    index = "list_menu",
    menu = "rss_settings",
    refresh = "rss_update_all",
    download = "rss_archive",
    add = "rss_read_last",
}

--- The theme's icons some theme may not have, each with the plugin's drawing that takes its
--- place there.
Icons.STAND_INS = {
    list_menu = "pockobook_news_index",
    rss_settings = "pockobook_news_refresh",
    rss_update_all = "pockobook_news_refresh",
    rss_archive = "pockobook_news_download",
}

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/pockobook/[^/]*$") or "."
local png_dir = Theme.device_dir .. "/icons/png"

local function getInkView()
    return InkView.load("theme icons", [[
        typedef struct pockobook_ibitmap_s {
            unsigned short width;
            unsigned short height;
            unsigned short depth;
            unsigned short scanline;
            unsigned char data[];
        } pockobook_ibitmap;
        pockobook_ibitmap *GetResource(const char *name, const pockobook_ibitmap *deflt);
        void free(void *ptr);
    ]], { "GetResource" })
end

-- An ibitmap as a greyscale blitbuffer, transparent pixels white. setPixel is safe here:
-- the buffer is the icon's own, exactly its size (draw.lua's pitfall 1 is about the
-- screen's). Grey levels (1, 2, 4 or
-- 8 bits, high bits first) or colour (24-bit RGB, 32-bit RGBA); bit 15 of depth means a
-- 1-bit mask follows the pixels. As PBookOrbit's ThemeImageProvider reads them.
local function fromIBitmap(bmp)
    local depth = bit.band(bmp.depth, 0xff)
    local has_mask = bit.band(bmp.depth, 0x8000) ~= 0
    local w, h, scanline = bmp.width, bmp.height, bmp.scanline
    local known = depth == 1 or depth == 2 or depth == 4 or depth == 8 or depth == 24 or depth == 32
    local min_scanline = math.floor((w * depth + 7) / 8)
    if not known or w == 0 or h == 0 or w > 4096 or h > 4096
            or scanline < min_scanline or scanline > min_scanline + 8 then
        return nil -- a resource that isn't an image
    end
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    -- Written straight into the new buffer's bytes (8-bit grey, unturned, unflagged): a
    -- setPixel and a Color8 a pixel made opening a screen slow on the device
    local out, stride = ffi.cast("uint8_t *", bb.data), bb.stride
    local mask_scanline = math.floor((w + 7) / 8)
    local mask = bmp.data + h * scanline
    for y = 0, h - 1 do
        local row = bmp.data + scanline * y
        local out_row = out + stride * y
        for x = 0, w - 1 do
            local grey
            if depth <= 8 then
                local b = x * depth
                local value = bit.band(bit.rshift(row[math.floor(b / 8)], 8 - depth - b % 8), bit.lshift(1, depth) - 1)
                grey = math.floor(value * 255 / (bit.lshift(1, depth) - 1))
            else
                local n = depth / 8
                local r, g, b = row[x * n], row[x * n + 1], row[x * n + 2]
                grey = math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5)
            end
            if has_mask and bit.band(bit.rshift(mask[mask_scanline * y + math.floor(x / 8)], 7 - x % 8), 1) == 0 then
                grey = 255
            end
            out_row[x] = grey
        end
    end
    return bb
end

local cache = {}

local function load(name)
    local iv = getInkView()
    if iv then
        local bmp = iv.GetResource(name, nil)
        if bmp ~= nil then
            local bb = fromIBitmap(bmp)
            ffi.C.free(bmp)
            if bb then return { image = bb } end
        end
    end
    local png = png_dir .. "/" .. name .. ".png"
    if lfs.attributes(png, "mode") == "file" then
        return { file = png }
    end
    local svg = plugin_dir .. "/icons/" .. name .. ".svg"
    if lfs.attributes(svg, "mode") == "file" then
        return { file = svg, svg = true }
    end
    local stand_in = Icons.STAND_INS[name]
    if stand_in then
        logger.warn("PocKoBook: no icon", name, "in the theme, the plugin's", stand_in, "in its place")
        return load(stand_in)
    end
    logger.warn("PocKoBook: no icon", name)
    return false
end

local widgets = {}

--- The icon's size, or w x h (an icon_size square by default) if there's no such icon.
function Icons.size(name, w, h)
    local icon = Icons.widget(name)
    if icon then return icon:getSize() end
    w = w or Theme.icon_size
    return Geom:new{ w = w, h = h or w }
end

--- An ImageWidget for the icon, or nil if there's no such icon. Widgets are kept and
-- shared, so the icon is only loaded and scaled once: don't free them.
-- SVGs are drawn at their own size, in pixels at Theme.ICON_DP_SCALE; give w and h to
-- override. factor: the icon that much of its size (0.6: six tenths), 1 if not given.
function Icons.widget(name, w, h, factor)
    local key = name .. "|" .. tostring(w) .. "|" .. tostring(h) .. "|" .. tostring(factor)
    if widgets[key] ~= nil then return widgets[key] or nil end
    if cache[name] == nil then cache[name] = load(name) end
    local icon = cache[name]
    if not icon then
        widgets[key] = false
        return nil
    end
    local scale = Theme.dp_scale / Theme.ICON_DP_SCALE * (factor or 1)
    local widget
    if icon.image then
        widget = ImageWidget:new{
            image = icon.image,
            image_disposable = false,
            -- Icons invert with the rest of the screen in night mode, as KOReader's do
            -- (ImageWidget keeps pictures' own colours otherwise)
            original_in_nightmode = false,
            scale_factor = math.abs(scale - 1) > 0.01 and scale or nil,
        }
    else
        widget = ImageWidget:new{
            file = icon.file,
            alpha = true,
            original_in_nightmode = false,
            width = w,
            height = h,
            scale_factor = (not w and math.abs(scale - 1) > 0.01) and scale or nil,
        }
    end
    -- Load and scale it now, not on its first paint
    widget:getSize()
    widgets[key] = widget
    return widget
end

local ink = {}

--- How many rows of the icon's widget are blank above its drawing (a theme's icon sits in
--- a sheet larger than itself): 0 if it can't be told. factor: as Icons.widget's.
function Icons.inkTop(name, factor)
    local key = name .. "|" .. tostring(factor)
    if ink[key] ~= nil then return ink[key] end
    local top = 0
    local widget = Icons.widget(name, nil, nil, factor)
    pcall(function()
        local bb = widget and widget._bb
        if not bb then return end
        local kind = bb:getType()
        local w, h = bb:getWidth(), bb:getHeight()
        if kind == Blitbuffer.TYPE_BB8 then
            -- The theme's own: grey on white
            local data, stride = ffi.cast("uint8_t *", bb.data), bb.stride
            for y = 0, h - 1 do
                local row = data + stride * y
                for x = 0, w - 1 do
                    if row[x] < 128 then
                        top = y
                        return
                    end
                end
            end
        elseif kind == Blitbuffer.TYPE_BB8A or kind == Blitbuffer.TYPE_BBRGB32 then
            -- The plugin's drawings: on nothing, a pixel that isn't see-through is drawn
            for y = 0, h - 1 do
                for x = 0, w - 1 do
                    if bb:getPixel(x, y).alpha > 127 then
                        top = y
                        return
                    end
                end
            end
        end
    end)
    ink[key] = top
    return top
end

local inverted = {}

--- The icon with its colours inverted, as the firmware's image://resource_inv/ gives them:
--- white on black, for icons on a black row.
---
--- Made once, in a greyscale buffer of its own, rather than drawn on the screen and then
--- inverted there: on the device, inverting a region of the screen's buffer left its last
--- column partly un-inverted, a dotted line beside the icon (see draw.lua, "Two device
--- pitfalls", 2). Inverting this small 8-bit buffer is reliable everywhere.
--- The icon goes on white first: the theme's icons have transparent backgrounds, and
--- inverted as they are, their black strokes would be lost on the black they're drawn on.
function Icons.invertedWidget(name)
    if inverted[name] ~= nil then return inverted[name] or nil end
    local icon = Icons.widget(name)
    if not icon then
        inverted[name] = false
        return nil
    end
    local size = icon:getSize()
    local bb = Blitbuffer.new(size.w, size.h, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    icon:paintTo(bb, 0, 0)
    bb:invertRect(0, 0, size.w, size.h)
    inverted[name] = ImageWidget:new{
        image = bb,
        image_disposable = false,
        original_in_nightmode = false,
    }
    inverted[name]:getSize()
    return inverted[name]
end

return Icons
