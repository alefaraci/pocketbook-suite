-- PocKoBook: the statistics' cover flow (pockobook/coverflow.lua), what of it can be tried off
-- the reader: which books show, which covers are kept, and where each one lies.
-- From the repository's root:   luajit prove/prova-coverflow.lua
local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()
local Geom = kit.Geom
local CoverFlow = require("pockobook/coverflow")

local function said(slots)
    local out = {}
    for i, slot in ipairs(slots) do out[i] = slot.book .. ":" .. slot.offset end
    return table.concat(out, " ")
end

-- The books that show: the chosen one and five each side, where there are any (the user's,
-- 2026-12-09: there were two, then four)
assert(said(CoverFlow.slots(1, 9)) == "1:0 2:1 3:2 4:3 5:4 6:5", "the first book has none at its left")
assert(said(CoverFlow.slots(3, 5)) == "1:-2 2:-1 3:0 4:1 5:2", "all five of five")
assert(said(CoverFlow.slots(6, 20)) == "1:-5 2:-4 3:-3 4:-2 5:-1 6:0 7:1 8:2 9:3 10:4 11:5", "eleven show")
assert(said(CoverFlow.slots(9, 9)) == "4:-5 5:-4 6:-3 7:-2 8:-1 9:0", "the last book has none at its right")
assert(said(CoverFlow.slots(1, 1)) == "1:0", "a single book shows alone")
assert(#CoverFlow.slots(1, 0) == 0, "no books, nothing")

-- The covers kept in memory: those that show and one more each side (review focus 5)
local function count(set)
    local n = 0
    for _ in pairs(set) do n = n + 1 end
    return n
end
local kept = CoverFlow.keep(50, 200)
assert(count(kept) == 13 and kept[44] and kept[56] and not kept[43] and not kept[57], "thirteen of two hundred")
kept = CoverFlow.keep(1, 1)
assert(count(kept) == 1 and kept[1], "a single book's")
assert(count(CoverFlow.keep(2, 3)) == 3, "never more than there are")

-- Where the covers lie in the strip, in Simple UI's proportions: the chosen one in the
-- middle, upright, as high as the strip and two thirds as wide; the others in slots 0.55 of
-- its width and 0.92 of its height, each showing 0.30 of its width beyond the one before
local strip = Geom:new{ x = 0, y = 300, w = 1264, h = 470 }
local places = CoverFlow.places(strip)
local middle = places[0]
assert(middle.h == 470 and middle.w == 313 and middle.y == 300 and middle.x == 476, "the chosen cover, in the middle")
assert(places[1].w == 172 and places[1].h == 432 and places[1].y == 319, "a side slot, centred on the same line")
assert(places[1].x + places[1].w == 789 + 94 and places[2].x + places[2].w == 789 + 188, "a sliver more at each step, on the right")
assert(places[-1].x == 476 - 94 and places[-2].x == 476 - 188, "and on the left")
assert(places[5].x + places[5].w == 789 + 5 * 94 and places[-5].x == 476 - 5 * 94 and places[3].w == 172, "five each side, alike")
assert(places[6] == nil and places[-6] == nil, "and no more")
assert(places[1].x < 789 and places[-1].x + places[-1].w > 476, "the nearer ones go behind the chosen cover")
for offset = -5, 5 do
    local p = places[offset]
    assert(p.x >= strip.x and p.x + p.w <= strip.x + strip.w and p.y >= strip.y and p.y + p.h <= strip.y + strip.h,
        "every cover inside the strip")
end
-- The flat cover a side slot's is turned from: as high as the slot, two thirds as wide
local flat_w, flat_h = CoverFlow.flatSize(places[1])
assert(flat_w == 288 and flat_h == 432, "the cover's own shape, at the slot's height")

-- Moving along the books stops at the ends
local flow = CoverFlow:new{ books = { {}, {}, {} }, index = 1 }
assert(flow:move(-1) == false and flow.index == 1, "nothing before the first")
assert(flow:move(1) == true and flow.index == 2, "the next")
assert(flow:move(5) == true and flow.index == 3 and flow:move(1) == false, "no further than the last")

print("ok")
