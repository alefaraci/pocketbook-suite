--[[--
PocKoBook: a book's cover turned in perspective, for the cover flow of the statistics'
second page (coverflow.lua): a cover seen from the side is a trapezoid, its nearer edge
(the outer one, away from the chosen cover) the full height, its farther edge lower, and
what's on it drawn closer together the farther it is.

How it's done is Simple UI's way (its engines/sui_cover_warp.lua, GPL-3: the method, written
anew here), which the user pointed to on 2026-12-08:

- columnAt: for a column of the turned cover, t across it from the outer edge (0) to the
  inner (1), where along the flat cover it shows (u) and how high it is, with rho the
  inner edge's height as a share of the outer's: u = t.rho / (1 - t.(1 - rho)), and the
  height 1 - t.(1 - rho): the top and bottom edges are straight lines, and the far half of
  the cover takes less than half the width.
- profile: that for every column of a turned cover w wide, from a flat one src_w wide and
  as high: the two columns of the flat cover it lies between (x0, x1) and how far towards
  the second (fx, of 256), its height and where it starts (the columns are centred, so
  top and bottom both slant).
- bytes: the picture itself, a byte at a time. Each pixel is blended from the four of the
  flat cover around where it comes from (two rows, two columns), so no row or column of the
  cover is dropped or doubled. Only the trapezoid is written: the corners are left as they
  were (white). With an edge, a line of black is drawn all round it.
- runs: the columns that are alike, together: the trapezoid is put on the screen a run at
  a time, through the screen's own checked copy, never pixel by pixel (see draw.lua on why).

warp does it for one of KOReader's pictures. profile, runs and bytes need nothing of
KOReader's and are tried off the reader (prove/prova-coverwarp.lua).
]]

local bit = require("bit")
local ffi = require("ffi")

local arshift = bit.arshift
local floor, max, min = math.floor, math.max, math.min

local Warp = {}

--- Where a column shows of the flat cover (0 at its outer edge to 1) and how high it is
--- (1 at the outer edge to rho), for t across the turned cover (0 to 1).
function Warp.columnAt(t, rho)
    return t * rho / (1 - t * (1 - rho)), 1 - t * (1 - rho)
end

local profiles, kept = {}, 0

--- The columns of a cover w wide and h high turned from a flat one src_w wide, the inner
--- edge rho of the outer's height, the outer edge at the left (outer_left) or the right:
--- { w, h, src_w, x0, x1, fx, tops, heights }, the lists by column from 1. nil for
--- nothing that can be turned.
function Warp.profile(w, h, src_w, rho, outer_left)
    w, h, src_w = floor(w), floor(h), floor(src_w)
    if w < 2 or h < 2 or src_w < 2 or not rho or rho <= 0 or rho > 1 then return nil end
    local key = table.concat({ w, h, src_w, rho, outer_left and "left" or "right" }, "|")
    if profiles[key] then return profiles[key] end

    local last, src_last = w - 1, src_w - 1
    local x0, x1, fx, tops, heights = {}, {}, {}, {}, {}
    for x = 0, last do
        local t = (outer_left and x or (last - x)) / last
        local u, relative = Warp.columnAt(t, rho)
        local pos = max(0, min(src_last, (outer_left and u or (1 - u)) * src_last))
        local left = min(floor(pos), src_last)
        local height = min(h, max(1, floor(h * relative + 0.5)))
        x0[x + 1], x1[x + 1] = left, min(left + 1, src_last)
        fx[x + 1] = min(255, floor((pos - left) * 256))
        heights[x + 1], tops[x + 1] = height, floor((h - height) / 2)
    end
    local profile = { w = w, h = h, src_w = src_w, x0 = x0, x1 = x1, fx = fx, tops = tops, heights = heights }
    -- A few shapes are all there are (a size, two sides): the list is emptied if it grows
    if kept >= 8 then profiles, kept = {}, 0 end
    profiles[key], kept = profile, kept + 1
    return profile
end

--- The profile's columns in runs of the same height: a list of { col (from 0), count, top,
--- height }.
function Warp.runs(profile)
    local runs = {}
    local run
    for x = 1, profile.w do
        local top, height = profile.tops[x], profile.heights[x]
        if run and run.top == top and run.height == height then
            run.count = run.count + 1
        else
            run = { col = x - 1, count = 1, top = top, height = height }
            runs[#runs + 1] = run
        end
    end
    return runs
end

-- A pixel of the edge: black, and solid where there is a fourth byte for that
local function black(pixel, bytes)
    for c = 0, min(bytes, 3) - 1 do pixel[c] = 0 end
    if bytes == 4 then pixel[3] = 255 end
end

--- Turns the flat cover at src (uint8_t*, src_stride bytes a row, bytes a pixel, the
--- profile's src_w by h) into the picture at dst (dst_stride bytes a row, the profile's w
--- by h): only the trapezoid is written. edge: a black line round it.
function Warp.bytes(src, src_stride, dst, dst_stride, bytes, profile, edge)
    local w, h = profile.w, profile.h
    local last_row = h - 1
    for x = 0, w - 1 do
        local height, top = profile.heights[x + 1], profile.tops[x + 1]
        local a, b, f = profile.x0[x + 1] * bytes, profile.x1[x + 1] * bytes, profile.fx[x + 1]
        local ratio = h / height
        for y = 0, height - 1 do
            -- Where this row comes from, down the flat cover: between two of its rows
            local sy = (y + 0.5) * ratio - 0.5
            if sy < 0 then sy = 0 end
            local row = floor(sy)
            if row > last_row then row = last_row end
            local fy = floor((sy - row) * 256)
            local upper = src + row * src_stride
            local lower = src + (row < last_row and row + 1 or last_row) * src_stride
            local pixel = dst + (top + y) * dst_stride + x * bytes
            for c = 0, bytes - 1 do
                local first = upper[a + c] + arshift((lower[a + c] - upper[a + c]) * fy + 128, 8)
                local second = upper[b + c] + arshift((lower[b + c] - upper[b + c]) * fy + 128, 8)
                pixel[c] = first + arshift((second - first) * f + 128, 8)
            end
        end
    end
    if not edge then return end
    for x = 0, w - 1 do
        local height, top = profile.heights[x + 1], profile.tops[x + 1]
        local column = dst + x * bytes
        if x == 0 or x == w - 1 then
            for y = top, top + height - 1 do black(column + y * dst_stride, bytes) end
        else
            black(column + top * dst_stride, bytes)
            black(column + (top + height - 1) * dst_stride, bytes)
        end
    end
end

-- The bytes a pixel of the pictures that can be blended a byte at a time: grey, and colour
-- with or without a fourth byte
local BYTES = { [8] = 1, [24] = 3, [32] = 4 }

--- A picture of KOReader's (a flat cover) turned into one w wide and as high, white where
--- the trapezoid isn't, with a black edge round it: { bb, runs, w, h }, the picture the
--- caller's to free. nil if it can't be done.
function Warp.warp(flat, w, rho, outer_left)
    local Blitbuffer = require("ffi/blitbuffer")
    local src_w, h = flat:getWidth(), flat:getHeight()
    local profile = Warp.profile(w, h, src_w, rho, outer_left)
    if not profile then return nil end
    -- Another kind of picture, or one kept turned, is first copied into a plain colour one
    local work, own = flat, false
    local bytes = BYTES[flat:getBpp()]
    if not bytes or (flat.getRotation and flat:getRotation() ~= 0) then
        work, own, bytes = Blitbuffer.new(src_w, h, Blitbuffer.TYPE_BBRGB32), true, 4
        work:blitFrom(flat, 0, 0, 0, 0, src_w, h)
    end
    local turned = Blitbuffer.new(profile.w, h, work:getType())
    turned:fill(Blitbuffer.COLOR_WHITE)
    -- The pictures' own pointers count in pixels: as bytes, the rows' real lengths are used
    Warp.bytes(ffi.cast("uint8_t*", work.data), tonumber(work.stride),
        ffi.cast("uint8_t*", turned.data), tonumber(turned.stride), bytes, profile, true)
    if own then work:free() end
    return { bb = turned, runs = Warp.runs(profile), w = profile.w, h = h }
end

return Warp
