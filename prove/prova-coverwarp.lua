-- PocKoBook: a cover turned in perspective (pockobook/coverwarp.lua), tried off the reader on
-- plain bytes: where each column of the turned cover comes from, how high it is, and that
-- nothing is written outside it.
-- From the repository's root:   luajit prove/prova-coverwarp.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
local ffi = require("ffi")
local Warp = require("pockobook/coverwarp")

local function near(a, b) return math.abs(a - b) < 1e-9 end

-- A column's place on the flat cover and its height, from the outer edge (0) to the inner (1)
local u, high = Warp.columnAt(0, 0.75)
assert(u == 0 and high == 1, "the outer edge: the cover's own, at full height")
u, high = Warp.columnAt(1, 0.75)
assert(near(u, 1) and near(high, 0.75), "the inner edge: the cover's other, at three quarters")
u, high = Warp.columnAt(0.5, 0.75)
assert(near(u, 0.375 / 0.875) and near(high, 0.875), "halfway across is less than halfway along the cover: it recedes")

-- The columns of a cover 120 wide and 200 high turned into 100, its left edge the nearer
local p = Warp.profile(100, 200, 120, 0.75, true)
assert(#p.heights == 100 and #p.tops == 100 and #p.x0 == 100, "a column each")
assert(p.heights[1] == 200 and p.tops[1] == 0, "the outer column is as high as the cover")
assert(p.heights[100] == 150 and p.tops[100] == 25, "the inner one three quarters, centred")
assert(p.x0[1] == 0 and p.x0[100] == 119 and p.x1[100] == 119, "from the cover's first column to its last")
for x = 2, 100 do
    assert(p.heights[x] <= p.heights[x - 1] and p.x0[x] >= p.x0[x - 1], "lower and further along, column by column")
    assert(p.fx[x] >= 0 and p.fx[x] <= 255 and p.x1[x] <= 119, "between two of the cover's columns")
end
assert(p.heights[50] == math.floor(200 * (1 - (49 / 99) * 0.25) + 0.5), "the edges are straight lines")
-- The other side is its mirror
local q = Warp.profile(100, 200, 120, 0.75, false)
assert(q.heights[1] == 150 and q.heights[100] == 200 and q.x0[1] == 0 and q.x0[100] == 119, "the right edge the nearer")
assert(Warp.profile(1, 200, 120, 0.75, true) == nil and Warp.profile(100, 200, 120, 0, true) == nil, "nothing to turn")

-- The columns in runs of the same height, for drawing them a run at a time
local runs = Warp.runs(p)
local columns = 0
for _i, run in ipairs(runs) do
    assert(run.col == columns, "one after the other")
    for x = run.col + 1, run.col + run.count do
        assert(p.tops[x] == run.top and p.heights[x] == run.height, "a run's columns are alike")
    end
    columns = columns + run.count
end
assert(columns == 100 and #runs < 100, "all of them, in fewer runs")

-- The bytes. A guard of 64 bytes each side of the turned cover's must stay as it was
local function turned(bytes, source_at, border)
    local sw, w, h = 120, 100, 200
    local src = ffi.new("uint8_t[?]", sw * h * bytes)
    for y = 0, h - 1 do
        for x = 0, sw - 1 do
            for b = 0, bytes - 1 do src[(y * sw + x) * bytes + b] = source_at(x, y, b) end
        end
    end
    local guard = 64
    local size = w * h * bytes
    local dst = ffi.new("uint8_t[?]", size + 2 * guard)
    ffi.fill(dst, size + 2 * guard, 255)
    for i = 0, guard - 1 do dst[i], dst[guard + size + i] = 7, 7 end
    Warp.bytes(src, sw * bytes, dst + guard, w * bytes, bytes, p, border)
    for i = 0, guard - 1 do assert(dst[i] == 7 and dst[guard + size + i] == 7, "nothing written past the picture") end
    return function(x, y, b) return dst[guard + (y * w + x) * bytes + (b or 0)] end
end

-- A cover all of one grey: every pixel of the trapezoid is that grey, the corners stay white
local at = turned(1, function() return 100 end, false)
for x = 0, 99 do
    local top, height = p.tops[x + 1], p.heights[x + 1]
    assert(at(x, top) == 100 and at(x, top + height - 1) == 100 and at(x, top + math.floor(height / 2)) == 100, "the cover's grey")
    if top > 0 then assert(at(x, top - 1) == 255 and at(x, top + height) == 255, "white over and under it") end
end
-- A cover going from black at its left to light at its right keeps that order
at = turned(1, function(x) return x * 2 end, false)
assert(at(0, 100) == 0 and at(99, 100) == 238, "its two edges")
for x = 1, 99 do assert(at(x, 100) >= at(x - 1, 100), "never back") end
-- Darker rows over lighter ones stay in order down a short column
at = turned(1, function(_x, y) return y end, false)
assert(at(99, 25) <= 2 and at(99, 174) >= 197, "the inner column has the whole cover's height in three quarters")
for y = 26, 174 do assert(at(99, y) >= at(99, y - 1), "never back") end
-- Four bytes a pixel (colour): each byte its own
at = turned(4, function(_x, _y, b) return ({ 10, 20, 30, 255 })[b + 1] end, false)
assert(at(50, 100, 0) == 10 and at(50, 100, 1) == 20 and at(50, 100, 2) == 30 and at(50, 100, 3) == 255, "colour kept")
-- With an edge: a black line all round the trapezoid, the cover inside it
at = turned(1, function() return 100 end, true)
assert(at(50, p.tops[51]) == 0 and at(50, p.tops[51] + p.heights[51] - 1) == 0, "over and under")
assert(at(0, 100) == 0 and at(99, 100) == 0 and at(50, 100) == 100, "at the two sides, not inside")
at = turned(4, function() return 200 end, true)
assert(at(50, p.tops[51], 0) == 0 and at(50, p.tops[51], 2) == 0 and at(50, p.tops[51], 3) == 255, "a colour's edge is black and solid")

print("ok")
