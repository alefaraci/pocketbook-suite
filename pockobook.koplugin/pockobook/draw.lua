--[[--
Small drawing helpers shared by the plugin's screens.

Two device pitfalls
-------------------
Both of these only show on the PocketBook; the emulator draws the same code correctly, so
its tests can't catch them by looking at the result. Keep to the helpers here.

1. Single pixels must be clipped (Draw.pixel). Blitbuffer's setPixel doesn't check its
   coordinates. On the device the screen's buffer is InkView's shared memory, so a pixel
   past its end is a write outside it: KOReader dies with SIGSEGV (SEGV_ACCERR) and no Lua
   trace. In the emulator the same write lands in ordinary memory and goes unnoticed.
   It happened with long settings pages: a row scrolled partly off the bottom drew its
   dotted line below the screen. paintRect and the like clip; only per-pixel drawing
   needs Draw.pixel (dotted lines, rounded corners). Never call setPixel on the screen's
   buffer directly. tests/drive/settings-statusbar.lua checks the clipping.

2. Don't invert part of the screen to draw something that stays (Draw.iconInverted).
   On the device, bb:invertRect on the screen's buffer left the region's last column
   partly un-inverted, a faint dotted line (seen at the right of the contents' ＋/− on the
   current chapter's black row). The same call is right in the emulator, on RGB24 too, so
   it seems to be the device's ARM build. Inverted icons are made once in a small buffer
   of their own instead (Icons.invertedWidget). invertRect is still used for pressed
   looks, which are redrawn a moment later, so a stray column doesn't stay on screen.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")
local TextWidget = require("ui/widget/textwidget")

local FastBlit = require("pockobook/fastblit")
local Icons = require("pockobook/icons")
local Theme = require("pockobook/theme")

local Draw = {}

-- Paints an icon's widget centred in the rect x, y, w, h of bb
local function paintCentred(icon, bb, x, y, w, h)
    local size = icon:getSize()
    icon:paintTo(bb, x + math.floor((w - size.w) / 2), y + math.floor((h - size.h) / 2))
end

--- Draws a theme icon centred in rect. Returns false if there's no such icon.
function Draw.icon(bb, name, rect)
    local icon = Icons.widget(name)
    if not icon then return false end
    paintCentred(icon, bb, rect.x, rect.y, rect.w, rect.h)
    return true
end

--- Draws a theme icon at factor times its size (0.6: six tenths), centred in rect.
--- Returns false if there's no such icon.
function Draw.iconScaled(bb, name, rect, factor)
    local icon = Icons.widget(name, nil, nil, factor)
    if not icon then return false end
    paintCentred(icon, bb, rect.x, rect.y, rect.w, rect.h)
    return true
end

--- Draws a theme icon with the top of its drawing at y (not of the sheet it's drawn on),
--- centred across w from x; factor: that much of its size. Returns false if there's no
--- such icon.
function Draw.iconTop(bb, name, x, y, w, factor)
    local icon = Icons.widget(name, nil, nil, factor)
    if not icon then return false end
    local size = icon:getSize()
    icon:paintTo(bb, x + math.floor((w - size.w) / 2), y - Icons.inkTop(name, factor))
    return true
end

-- Night mode, and KOReader's C blitter -------------------------------------------------
--
-- KOReader shows night mode by flagging the screen's buffer inverted. Where its C blitter is
-- on, it only takes buffers with that flag off, or whose flags match; on 24-bit PocketBooks
-- KOReader turns the C blitter off altogether (canUseCBB = no). Operations on a flagged
-- buffer go to Lua's slowest path, pixel by pixel, each pixel's place worked out through
-- the screen's rotation. A popup's full-screen fade that way froze a 24-bit PocketBook for
-- minutes (the watchdog's trace: lightenRect -> paintRect -> setter ->
-- getPhysicalCoordinates). So the plugin's own buffers keep the flag off, and what touches
-- the screen in bulk goes through these, which clear the screen's flag for a moment and do
-- the same thing to its raw pixels by KOReader's unflagged paths (C where it has them).

--- A buffer to draw in off the screen: the type of `like` (the screen's), the flag off, so
--- everything drawn in it goes through the C blitter. Blit it with Draw.blitFrom.
function Draw.buffer(w, h, like)
    return Blitbuffer.new(w, h, like:getType())
end

-- A buffer of the screen's type for Draw.blitFrom's copies from another type, kept for
-- the next one
local scratch

--- dst:blitFrom(src, ...) for buffers whose inverted flags may differ (one of them the
--- screen in night mode): what shows is the same as KOReader's own. Copying
--- between a flagged buffer and an unflagged one is an inverting copy of the raw pixels.
--- KOReader's C inverting copy only takes two buffers of one type (others end the
--- process), so from another type (the book's page, RGB32 or 8-bit grey, to a
--- 24-bit PocketBook's RGB24 screen) the pixels are first copied into a buffer of dst's type. Only
--- reached for what FastBlit.copy doesn't take (rotated buffers, other types) and KOReader
--- would otherwise copy per pixel.
function Draw.blitFrom(dst, src, dest_x, dest_y, offs_x, offs_y, w, h)
    -- Fast where KOReader's own would be per pixel (fastblit.lua), the same bytes as below
    if FastBlit.copy(dst, src, dest_x, dest_y, offs_x, offs_y, w, h) then return end
    local di, si = dst:getInverse(), src:getInverse()
    -- KOReader's own when the flags match, or when it has better than per pixel for the pair
    if di == si or not FastBlit.generic(dst, src) then
        return dst:blitFrom(src, dest_x, dest_y, offs_x, offs_y, w, h)
    end
    src:setInverse(0)
    if src:getType() ~= dst:getType() then
        offs_x, offs_y = offs_x or 0, offs_y or 0
        w = math.min(w or src:getWidth(), src:getWidth() - offs_x)
        h = math.min(h or src:getHeight(), src:getHeight() - offs_y)
        if w <= 0 or h <= 0 then src:setInverse(si) return end
        if not (scratch and scratch:getType() == dst:getType()
                and scratch:getWidth() == w and scratch:getHeight() == h) then
            if scratch then scratch:free() end
            scratch = Blitbuffer.new(w, h, dst:getType())
        end
        scratch:blitFrom(src, 0, 0, offs_x, offs_y, w, h)
        src:setInverse(si)
        src, offs_x, offs_y = scratch, 0, 0
    end
    dst:setInverse(0)
    dst:invertblitFrom(src, dest_x, dest_y, offs_x, offs_y, w, h)
    dst:setInverse(di)
    if src ~= scratch then src:setInverse(si) end
end

--- bb:lightenRect on a flagged buffer, by KOReader's unflagged path: lightening what shows is darkening the raw
--- pixels by the same amount (255 - (255 - r)(1 - by) shown is r(1 - by) stored).
function Draw.lighten(bb, x, y, w, h, by)
    if bb:getInverse() == 0 then return bb:lightenRect(x, y, w, h, by) end
    bb:setInverse(0)
    bb:darkenRect(x, y, w, h, by)
    bb:setInverse(1)
end

--- bb:paintRect with a grey on a flagged buffer, by KOReader's unflagged path: the raw pixels get the colour inverted.
function Draw.fill(bb, x, y, w, h, color)
    color = color or Blitbuffer.COLOR_BLACK
    if bb:getInverse() == 0 then return bb:paintRect(x, y, w, h, color) end
    bb:setInverse(0)
    bb:paintRect(x, y, w, h, color:invert())
    bb:setInverse(1)
end

--- Draws a theme icon centred in rect, cut to it: for an icon bigger than its place. On the
--- device the theme's icons come with a background of their own, which would otherwise
--- cover what's around (a button's border).
-- A buffer for work on a region of the screen off it, kept and grown as needed: a view of
-- its corner is handed out, rather than a new buffer for every region
local region
local function regionBuffer(w, h, like)
    if not (region and region:getType() == like:getType()
            and region:getWidth() >= w and region:getHeight() >= h) then
        if region and region:getType() == like:getType() then
            w, h = math.max(w, region:getWidth()), math.max(h, region:getHeight())
        end
        if region then region:free() end
        region = Draw.buffer(w, h, like)
    end
    return region:viewport(0, 0, w, h)
end

--- Inverts a region of bb: in a buffer of its own, as pitfall (2) above says, and copied
--- back.
function Draw.invertRegion(bb, x, y, w, h)
    x, y, w, h = bb:getBoundedRect(x, y, w, h)
    if w <= 0 or h <= 0 then return end
    local tmp = regionBuffer(w, h, bb)
    Draw.blitFrom(tmp, bb, 0, 0, x, y, w, h)
    tmp:invertRect(0, 0, w, h)
    Draw.blitFrom(bb, tmp, x, y, 0, 0, w, h)
end

function Draw.iconClipped(bb, name, rect)
    local icon = Icons.widget(name)
    if not icon then return false end
    local x, y, w, h = bb:getBoundedRect(rect.x, rect.y, rect.w, rect.h)
    if w <= 0 or h <= 0 then return false end
    local tmp = regionBuffer(w, h, bb)
    Draw.blitFrom(tmp, bb, 0, 0, x, y, w, h)
    paintCentred(icon, tmp, rect.x - x, rect.y - y, rect.w, rect.h)
    Draw.blitFrom(bb, tmp, x, y, 0, 0, w, h)
    return true
end

--- Draws a theme icon centred in rect with its colours inverted, as the firmware's
--- image://resource_inv/ provider gives them (not the theme's "_inv" icons, which are the
--- pressed look). For icons on black, like the current row of a list.
--- Not drawn and then inverted on the screen: see "Two device pitfalls" (2) above.
function Draw.iconInverted(bb, name, rect)
    local icon = Icons.invertedWidget(name)
    if not icon then return false end
    paintCentred(icon, bb, rect.x, rect.y, rect.w, rect.h)
    return true
end

--- Draws a theme icon inverted inside a black circle filling rect, as the firmware's
--- image://resource_inv_circle/ provider gives a pressed header button. Inverted in a buffer
--- of its own (see "Two device pitfalls" (2)), and only the circle copied to bb.
function Draw.iconInvertedCircle(bb, name, rect)
    local w, h = rect.w, rect.h
    local tmp = Draw.buffer(w, h, bb)
    tmp:fill(Blitbuffer.COLOR_WHITE)
    local icon = Icons.widget(name)
    if icon then paintCentred(icon, tmp, 0, 0, w, h) end
    tmp:invertRect(0, 0, w, h)
    local r = math.min(w, h) / 2
    local cy = h / 2
    for y = 0, h - 1 do
        local dy = y + 0.5 - cy
        if math.abs(dy) < r then
            local half = math.floor(math.sqrt(r * r - dy * dy) + 0.5)
            local x0 = math.floor(w / 2 - half)
            if half > 0 then Draw.blitFrom(bb, tmp, rect.x + x0, rect.y + y, x0, y, 2 * half, 1) end
        end
    end
    tmp:free()
    return true
end

--- Draws a line of text in rect, centred vertically, and horizontally unless align is
--- "left" or "right". Cut short with an ellipsis if it's wider than rect. Returns its size.
function Draw.text(bb, text, face, rect, align, color)
    local tw = TextWidget:new{ text = text, face = face, max_width = rect.w, fgcolor = color }
    local size = tw:getSize()
    local x = rect.x + math.floor((rect.w - size.w) / 2)
    if align == "left" then x = rect.x elseif align == "right" then x = rect.x + rect.w - size.w end
    tw:paintTo(bb, x, rect.y + math.floor((rect.h - size.h) / 2))
    tw:free()
    return size
end

-- The widths measured so far, by face and string (2026-12-19): a list's row asks the width of
-- what it then draws (a page number, a count, a title) at every paint, so at every step of a
-- drag, and each asking made a widget and shaped the string. A string's width in a face
-- doesn't change while KOReader runs. A face no more used takes its widths with it; a face
-- with more than MAX_WIDTHS strings starts again
local widths = setmetatable({}, { __mode = "k" })
local MAX_WIDTHS = 2000

--- The width of a line of text.
function Draw.textWidth(text, face)
    local known = type(text) == "string" and type(face) == "table" and widths[face]
    if known == nil then
        known = { n = 0, of = {} }
        widths[face] = known
    end
    local w = known and known.of[text]
    if w then return w end
    local tw = TextWidget:new{ text = text, face = face }
    w = tw:getSize().w
    tw:free()
    if known then
        if known.n >= MAX_WIDTHS then known.n, known.of = 0, {} end
        known.n, known.of[text] = known.n + 1, w
    end
    return w
end

--- A copy of the raw pixels, whatever either buffer's inverted flag: what's stored in src
--- is what's stored in dst. Draw.blitFrom with both flags off, so where KOReader's own copy
--- would go pixel by pixel (between RGB buffers, say: about a quarter of a second a page)
--- it's done a row at a time.
function Draw.copyRaw(dst, src, dest_x, dest_y, offs_x, offs_y, w, h)
    local di, si = dst:getInverse(), src:getInverse()
    dst:setInverse(0)
    src:setInverse(0)
    Draw.blitFrom(dst, src, dest_x, dest_y, offs_x, offs_y, w, h)
    dst:setInverse(di)
    src:setInverse(si)
end

--- A pixel, if it's on bb. Blitbuffer's setPixel doesn't check: on the device the screen's
--- buffer is InkView's shared memory, and a pixel past its end crashes KOReader. See
--- "Two device pitfalls" (1) above; use this for every single pixel drawn on the screen.
function Draw.pixel(bb, x, y, color)
    if x >= 0 and y >= 0 and x < bb:getWidth() and y < bb:getHeight() then
        bb:setPixel(x, y, color)
    end
end

-- Circles and rounded rects ----------------------------------------------------------
--
-- KOReader's bb:paintCircle and bb:paintRoundedRect (its paintRoundedCorner) fill a pixel
-- at a time through setPixelClamped. LuaJIT can't compile their loops ("loop unroll limit
-- reached"), so each pixel is a call from uncompiled code into BB:getInverse, and in night
-- mode Color:invert. Enough of those (a screenful of colour swatches is about 100,000) and
-- LuaJIT blacklists those tiny helpers for good; at its next flush every per-pixel copy that
-- goes through them stops compiling, and a full-screen refresh on a colour PocketBook
-- takes 20 to 40 s until KOReader restarts.
-- So the plugin draws them here instead: KOReader's own midpoint loops, the same pixels,
-- but each run of them filled at once (paintRect for greys, paintRectRGB32 for colours).
-- Whole-pixel coordinates and radii only, as the plugin's are.

-- A run of a shape's pixels in color, clipped: greys by KOReader's paintRect (as
-- Draw.fill), colours by its paintRectRGB32
local function run(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    if ffi.istype(Blitbuffer.Color8, color) then return Draw.fill(bb, x, y, w, h, color) end
    bb:paintRectRGB32(x, y, w, h, color)
end

--- bb:paintCircle(cx, cy, r, color, w): a circle of radius r, w wide in from its edge
--- (filled if w is nil), the same pixels as KOReader's.
function Draw.circle(bb, cx, cy, r, color, w)
    color = color or Blitbuffer.COLOR_BLACK
    if r == 0 then return end
    if w == nil or w > r then w = r end
    -- The outer circle, and the inner one the filling stops at
    local x, y, delta = 0, r, 5 / 4 - r
    local r2 = r - w
    local x2, y2, delta2 = 0, r2, 5 / 4 - r2
    -- The two axles
    local n = r - r2
    run(bb, cx, cy + r2 + 1, 1, n, color)
    run(bb, cx, cy - r, 1, n, color)
    run(bb, cx + r2 + 1, cy, n, 1, color)
    run(bb, cx - r, cy, n, 1, color)
    while x < y do
        x = x + 1
        if delta > 0 then
            y = y - 1
            delta = delta + 2 * x - 2 * y + 2
        else
            delta = delta + 2 * x + 1
        end
        if x2 > y2 then
            y2 = y2 + 1
            x2 = x2 + 1
        else
            x2 = x2 + 1
            if delta2 > 0 then
                y2 = y2 - 1
                delta2 = delta2 + 2 * x2 - 2 * y2 + 2
            else
                delta2 = delta2 + 2 * x2 + 1
            end
        end
        -- KOReader's eight pixels for each of y down to y2 + 1, as eight runs
        n = y - y2
        if n > 0 then
            run(bb, cx + x, cy + y2 + 1, 1, n, color)
            run(bb, cx + y2 + 1, cy + x, n, 1, color)
            run(bb, cx + y2 + 1, cy - x, n, 1, color)
            run(bb, cx + x, cy - y, 1, n, color)
            run(bb, cx - x, cy - y, 1, n, color)
            run(bb, cx - y, cy - x, n, 1, color)
            run(bb, cx - y, cy + x, n, 1, color)
            run(bb, cx - x, cy + y2 + 1, 1, n, color)
        end
    end
    if r == w then run(bb, cx, cy, 1, 1, color) end
end

-- KOReader's paintRoundedCorner: the four corners of the w x h rect at off_x, off_y,
-- radius r, bw wide in from the edge
local function roundedCorners(bb, off_x, off_y, w, h, bw, r, color)
    if 2 * r > h or 2 * r > w or r == 0 then return end
    r = math.min(r, h, w)
    if bw > r then bw = r end
    local x, y, delta = 0, r, 5 / 4 - r
    local r2 = r - bw
    local x2, y2, delta2 = 0, r2, 5 / 4 - r2
    local right, bottom = w - r + off_x - 1, h - r + off_y - 1
    local left, top = r + off_x, r + off_y
    while x < y do
        x = x + 1
        if delta > 0 then
            y = y - 1
            delta = delta + 2 * x - 2 * y + 2
        else
            delta = delta + 2 * x + 1
        end
        if x2 > y2 then
            y2 = y2 + 1
            x2 = x2 + 1
        else
            x2 = x2 + 1
            if delta2 > 0 then
                y2 = y2 - 1
                delta2 = delta2 + 2 * x2 - 2 * y2 + 2
            else
                delta2 = delta2 + 2 * x2 + 1
            end
        end
        local n = y - y2
        if n > 0 then
            run(bb, right + x, bottom + y2 + 1, 1, n, color)
            run(bb, right + y2 + 1, bottom + x, n, 1, color)
            run(bb, right + y2 + 1, top - x, n, 1, color)
            run(bb, right + x, top - y, 1, n, color)
            run(bb, left - x, top - y, 1, n, color)
            run(bb, left - y, top - x, n, 1, color)
            run(bb, left - y, bottom + x, n, 1, color)
            run(bb, left - x, bottom + y2 + 1, 1, n, color)
        end
    end
end

--- bb:paintRoundedRect(x, y, w, h, color, r): a filled rect with corners of radius r, the
--- same pixels as KOReader's (in a colour too, where KOReader's would be grey).
function Draw.roundedRect(bb, x, y, w, h, color, r)
    color = color or Blitbuffer.COLOR_BLACK
    x, y, w, h = math.ceil(x), math.ceil(y), math.ceil(w), math.ceil(h)
    if not r or r == 0 then return run(bb, x, y, w, h, color) end
    if h < 2 * r then r = math.floor(h / 2) end
    if w < 2 * r then r = math.floor(w / 2) end
    roundedCorners(bb, x, y, w, h, r, r, color)
    -- KOReader's border r wide and its middle: a cross
    run(bb, x + r, y, w - 2 * r, h, color)
    run(bb, x, y + r, r, h - 2 * r, color)
    run(bb, x + w - r, y + r, r, h - 2 * r, color)
end

--- The firmware dialogs' frame: a black rounded rect, and inside it, border in, a white
--- one. The radius is the outer corners'; by default the shared controls' (5.3 dp, plus
--- half the border).
function Draw.dialogFrame(bb, rect, border, radius)
    radius = radius or math.floor(Theme.dp(5.3) + border / 2)
    Draw.roundedRect(bb, rect.x, rect.y, rect.w, rect.h, Theme.BLACK, radius)
    Draw.roundedRect(bb, rect.x + border, rect.y + border, rect.w - 2 * border, rect.h - 2 * border,
        Theme.WHITE, math.max(0, radius - border))
end

--- Fades w columns of bb from x, h high, a column at a time: toward white at the right if
--- out, else at the left (text cut short, fading out or in).
function Draw.fadeColumns(bb, x, y, w, h, out)
    for i = 0, w - 1 do
        Draw.lighten(bb, x + i, y, 1, h, out and (i + 1) / w or (w - 1 - i) / w)
    end
end

--- A highlight colour's swatch, as the firmware's palettes draw it: a circle centred in
--- rect, and if ringed, a black ring around it.
function Draw.swatch(bb, rect, color, ringed)
    local dp = Theme.dp
    local cx, cy = rect.x + math.floor(rect.w / 2), rect.y + math.floor(rect.h / 2)
    if ringed then
        Draw.circle(bb, cx, cy, dp(22.13), Theme.BLACK)
        Draw.circle(bb, cx, cy, dp(22.13) - math.max(1, dp(1.6)), Theme.WHITE)
    end
    Draw.circle(bb, cx, cy, dp(18.13), color)
end

-- Rounded corners as the firmware draws them, by radius: for each row of a corner's square,
-- from its outer edge in, the column where the outline starts and where the inside starts.
-- A pixel is on the outline if its distance from the arc's centre is within half a pixel of
-- r, inside if nearer. Worked out once a radius, over a square r + 1 wide (PageButtons' own);
-- the boxes' corners use its first r rows and columns.
local corner_spans = {}
local function cornerSpans(r)
    local rows = corner_spans[r]
    if rows then return rows end
    rows = {}
    for dy = 0, r do
        -- Nearer the centre as dx grows, so each test holds from some column on
        local outline, inside = r + 1, r + 1
        for dx = r, 0, -1 do
            local dist = math.sqrt((r - dx) ^ 2 + (r - dy) ^ 2)
            if dist <= r + 0.5 then outline = dx end
            if dist <= r - 0.5 then inside = dx end
        end
        rows[dy] = { outline, inside }
    end
    corner_spans[r] = rows
    return rows
end

-- Columns a to b (not b) of a corner's row, from its outer edge, in color
local function cornerSpan(bb, x, y, n, right, a, b, color)
    if color and b > a then
        Draw.fill(bb, right and x + n - b or x + a, y, b - a, 1, color)
    end
end

--- Paints a rounded corner of radius r: the n x n square (n is r, or r + 1) at x, y, the
--- arc's outside to its left (or right, if right) and top (or bottom, if bottom). The
--- outline in color, the inside in fill and the outside in outside, each only if given.
--- In spans through Draw.fill, so clipped (pitfall 1 above) and right in night mode.
function Draw.corner(bb, x, y, r, n, right, bottom, color, fill, outside)
    local rows = cornerSpans(r)
    for dy = 0, n - 1 do
        local row = rows[dy]
        local outline, inside = math.min(row[1], n), math.min(row[2], n)
        local py = bottom and y + n - 1 - dy or y + dy
        cornerSpan(bb, x, py, n, right, 0, outline, outside)
        cornerSpan(bb, x, py, n, right, outline, inside, color)
        cornerSpan(bb, x, py, n, right, inside, n, fill)
    end
end

--- A box open at the bottom, its top corners rounded with radius r, as the firmware's
--- buttons along the bottom of a list are drawn (they run off the screen): filled with
--- fill, if given, then a 1 px outline in color.
function Draw.topRoundedBox(bb, rect, r, color, fill)
    local x, y, w, h = rect.x, rect.y, rect.w, rect.h
    if fill then
        -- Everything but the corners' squares, which are filled inside the curve below
        Draw.fill(bb, x + r, y, w - 2 * r, r, fill)
        Draw.fill(bb, x, y + r, w, h - r, fill)
    end
    Draw.fill(bb, x + r, y, w - 2 * r, 1, color)
    Draw.fill(bb, x, y + r, 1, h - r, color)
    Draw.fill(bb, x + w - 1, y + r, 1, h - r, color)
    Draw.corner(bb, x, y, r, r, false, false, color, fill)
    Draw.corner(bb, x + w - r, y, r, r, true, false, color, fill)
end

--- A dotted line, as the firmware's DottedSeparator draws: alternate pixels, one high.
--- Clipped to bb, as rows scrolled partly off the screen draw theirs below it: unclipped,
--- that crashed KOReader on the device (pitfall 1 above). The dots stay where they'd be
--- if the line weren't clipped, so a partly hidden row's dots don't shift.
function Draw.dottedLine(bb, x, y, w, color)
    if y < 0 or y >= bb:getHeight() then return end
    local x0 = math.max(x, 0)
    x0 = x0 + (x0 - x) % 2 -- keep the dots where they'd be unclipped
    local x1 = math.min(x + w, bb:getWidth())
    for px = x0, x1 - 1, 2 do
        bb:setPixel(px, y, color)
    end
end

--- The same, down: alternate pixels, one wide, clipped to bb.
function Draw.dottedLineDown(bb, x, y, h, color)
    if x < 0 or x >= bb:getWidth() then return end
    local y0 = math.max(y, 0)
    y0 = y0 + (y0 - y) % 2
    local y1 = math.min(y + h, bb:getHeight())
    for py = y0, y1 - 1, 2 do
        bb:setPixel(x, py, color)
    end
end

return Draw
