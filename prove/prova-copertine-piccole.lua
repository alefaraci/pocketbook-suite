-- PocKoBook: the small covers of the app Quotes' list (pockobook/coverthumbs.lua), off the
-- reader: which are taken from the statistics' kept ones, which are asked to be made, and
-- that none is read twice. The kept covers (coverflow.lua) are stood in for.
-- From the repository's root:   luajit prove/prova-copertine-piccole.lua
local Fake = dofile("prove/finto-koreader.lua")
Fake.install()
local kept, read, asked, freed = { aaa = true }, {}, {}, 0
local Flow = {}
Flow.__index = Flow
function Flow:new(o) o.pictures = {} return setmetatable(o, self) end
function Flow.stripHeight(h) return math.floor(h * 0.28 + 0.5) end
function Flow:layout(rect) self.rect = rect end
function Flow:picture(i)
    if self.pictures[i] then return self.pictures[i] end
    local md5 = self.books[i].md5
    if md5 then read[#read + 1] = md5 end
    self.pictures[i] = kept[md5] and { middle = { md5 = md5 } } or { blank = true, asked = md5 == nil }
    return self.pictures[i]
end
function Flow:freeOne(i) self.pictures[i] = nil end
function Flow:makeCovers(list) for _i, i in ipairs(list) do asked[#asked + 1] = self.books[i].md5 end end
function Flow:free() freed = freed + 1 end
package.loaded["pockobook/coverflow"] = Flow
package.loaded["pockobook/systemnight"] = { pictures = function() end }
package.loaded["ui/renderimage"] = { scaleBlitBuffer = function(_r, bb, w, h)
    return { md5 = bb.md5, w = w, h = h, free = function() end }
end }
local drawn = {}
package.loaded["pockobook/draw"] = {
    copyRaw = function(_bb, src, x, y, _ox, _oy, w, h) drawn[#drawn + 1] = src.md5 .. "@" .. x .. "," .. y .. " " .. w .. "x" .. h end,
    icon = function(_bb, name) drawn[#drawn + 1] = name end,
}
local Thumbs = require("pockobook/coverthumbs")
local t = Thumbs:new{ w = 94, h = 142, on_ready = function() end }
local function books()
    return { { md5 = "aaa", file = "/a" }, { md5 = "bbb", file = "/b" }, { md5 = "ccc" }, {} }
end
local list, bb = books(), Fake.bb()
t:setBooks(list)
assert(t.flow.rect.w == 1264 and t.flow.rect.h == 470, "the kept covers are the statistics' size")
local function paint() for _i, b in ipairs(list) do t:paint(bb, b, 71, 10) end t:ask() end
paint()
assert(table.concat(drawn, " ") == "aaa@71,10 94x142 note note note", table.concat(drawn, " "))
assert(table.concat(asked, " ") == "bbb", "asked: only the one with a file and none kept")
paint()
assert(#asked == 1, "asked once")
-- Read anew: the small cover is still there, not read again
list, read, drawn, kept.bbb = books(), {}, {}, true
t:setBooks(list)
paint()
assert(drawn[1] == "aaa@71,10 94x142" and drawn[2] == "bbb@71,10 94x142" and read[1] == "bbb", "the first from memory, the second now kept")
assert(freed == 1, "the books of before are let go")
t:free()
print("ok")
