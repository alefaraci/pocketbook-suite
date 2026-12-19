-- PocKoBook: a book's gestures in Stats and Quotes (pockobook/appgestures.lua), off the
-- reader: the light along the edges goes to lightdrag.lua (a stand-in here: the real one is
-- tried by prova-news-luce.lua), a diagonal swipe draws the whole screen, and everything
-- else stays the screen's own; and both screens' classes have them.
-- From the repository's root:   luajit prove/prova-app-gesti.lua
-- KOReader's widget class for real: extend, and new; fields not there are nil
local Base = {}
Base.__index = Base
function Base:extend(o) o = o or {} setmetatable(o, self) self.__index = self return o end
function Base:new(o) return self:extend(o) end
package.loaded["ui/widget/container/inputcontainer"] = Base
local say = print
print = function() end
dofile("prove/prova-caricamento.lua")
print = say

local did = {}
local function note(what) did[#did + 1] = what end
local function since() local out = table.concat(did, " ") did = {} return out end

local LightDrag = require("pockobook/lightdrag")
local AppScreen = require("pockobook/appscreen")
local W = 1264
local active
local function edge(pos) return pos.x < W / 8 or pos.x > W * 7 / 8 end
LightDrag.onPan = function(book, ges)
    assert(book.gestures.gestures.mark, "KOReader's gestures, where the light looks for them")
    if not edge(ges.start_pos) then return false end
    active = true note("light") return true
end
LightDrag.onPanRelease = function() local was = active active = nil if was then note("light-end") end return was or false end
LightDrag.onSwipe = function(_book, ges)
    local was = active active = nil
    if was or edge(ges.pos) and (ges.direction == "north" or ges.direction == "south") then note("light-swipe") return true end
    return false
end
LightDrag.cancel = function() active = nil end
local reads = 0
AppScreen.gestures = function() reads = reads + 1 return { mark = true } end

local function try(name, parent)
    local Class = parent
    local self = setmetatable({ body = { y = 200 }, dimen = "all", redraw = function(_s, what, mode) note(what .. "-" .. mode) end,
        undoDrag = function() note("undo") end }, { __index = Class })
    local function at(x, y) return { x = x, y = y } end
    self:onPan(nil, { start_pos = at(20, 800), pos = at(20, 700) })
    self:onPanRelease(nil, { pos = at(20, 600) })
    local s = since() assert(s == "light light-end", name .. ": a slow drag along an edge: " .. s)
    self:onSwipe(nil, { direction = "north", pos = at(W - 20, 800) })
    assert(since() == "light-swipe", name .. ": a quick one")
    self:onPan(nil, { start_pos = at(20, 800), pos = at(20, 700) })
    self:onMultiswipe(nil, { direction = "north south", pos = at(20, 800) })
    assert(since() == "light light-swipe", name .. ": up and down")
    for _i, d in ipairs{ "northeast", "northwest", "southeast", "southwest" } do
        self:onSwipe(nil, { direction = d, pos = at(600, 800) })
        assert(since() == "undo all-full", name .. ": " .. d)
    end
    return self, at
end

-- A screen with ways of its own: what isn't the light's or diagonal gets to them
local Own = { onPan = function() note("own-pan") return true end, onPanRelease = function() note("own-release") return true end,
    onSwipe = function(_s, _a, ges) note("own-" .. ges.direction) return true end, onSuspend = function() note("behind") end,
    onResume = function() note("front") end, listen = function(_s, list) note(table.concat(list, ",")) end }
require("pockobook/appgestures").add(Own)
local self, at = try("a screen", Own)
assert(reads == 1, "the settings read once")
self:onPan(nil, { start_pos = at(600, 800), pos = at(600, 700) })
self:onPanRelease(nil, { pos = at(600, 700) })
self:onSwipe(nil, { direction = "west", pos = at(W - 20, 800) })
self:onSwipe(nil, { direction = "south", pos = at(20, 100) })
assert(since() == "own-pan own-release own-west own-south", "its own: from inside, sideways, from the header")
self.onSizePanel = function() return true end
self:onPan(nil, { start_pos = at(20, 800), pos = at(20, 700) })
self:onSwipe(nil, { direction = "northeast", pos = at(20, 800) })
assert(since() == "own-pan own-northeast", "on the text size panel: the panel's")
self.onSizePanel = nil
self:listen{ "tap", "swipe" }
assert(since() == "tap,swipe,pan,pan_release,multiswipe", "what it needs is listened to")
self:onSuspend()
self:onResume()
self:onSwipe(nil, { direction = "north", pos = at(20, 800) })
assert(since() == "behind front light-swipe")
self:onPan(nil, { start_pos = at(20, 800), pos = at(20, 700) })
assert(reads == 2, "the settings read again back in front")

-- The two apps' own classes
active = nil
since()
for _i, name in ipairs{ "statsscreen", "quotesscreen" } do
    try(name, require("pockobook/" .. name))
end

-- Quotes' list, dragged by what becomes a diagonal swipe: back where it was
local Quotes = require("pockobook/quotesscreen")
local cancelled
local scroll = { offset = 90, dragging = { from = 40 }, cancel = function(s) s.dragging = nil cancelled = true end }
Quotes.undoDrag{ list = { scroll = scroll } }
assert(cancelled and scroll.offset == 40)
Quotes.undoDrag{ list = {} }
print("ok")
