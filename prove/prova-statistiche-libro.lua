-- PocKoBook: a book's statistics reset or deleted from the app Stats (pockobook/statsscreen.lua,
-- pockobook/statsdelete.lua), off the reader: the question, what each answer does, the note of
-- the books taken out of the list. (What's deleted from the database: prova-statsdb.lua.)
-- From the repository's root:   luajit prove/prova-statistiche-libro.lua

-- The dialog, on the trials' stand-in for the drawing --------------------------------------
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
package.loaded["device"] = { screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end } }
local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()
local Geom, Draw = kit.Geom, kit.Draw
Draw.dialogFrame = function(bb, r) Draw.fill(bb, r.x, r.y, r.w, r.h) end
local closed
package.loaded["ui/uimanager"] = { show = function() end, close = function(_s, w) closed = w end }
local Overlay = {}
Overlay.__index = Overlay
function Overlay:extend(o) setmetatable(o, self) o.__index = o return o end
function Overlay:new(o) setmetatable(o, self) o:init() return o end
for _i, name in ipairs{ "listen", "keys", "redraw" } do Overlay[name] = function() end end
package.loaded["pockobook/overlay"] = Overlay
local free = 0
package.loaded["ui/widget/textboxwidget"] = { new = function(_c, o)
    -- as high as its words need, at about half an em a letter
    local lines = math.ceil(#o.text * o.face.size * 0.5 / o.width)
    o.getSize = function() return { w = o.width, h = lines * math.ceil(o.face.size * 1.3) } end
    o.paintTo = function(_s, bb, x, y) Draw.fill(bb, x, y, o.width, o:getSize().h) end
    o.free = function() free = free + 1 end
    return o
end }
local StatsDelete = require("pockobook/statsdelete")
local answers = {}
local function ask()
    closed = nil
    return StatsDelete:new{ title = ("Un titolo lungo "):rep(6), on_done = function(all) answers[#answers + 1] = all end }
end
local function middle(r) return Geom:new{ x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2), w = 0, h = 0 } end
local d = ask()
Fake.reset()
d:paintTo(Fake.bb())
assert(#Fake.outside(d.dialog) == 0 and #Fake.cut() == 0, "all inside its frame: " .. table.concat(Fake.outside(d.dialog), "; "))
assert(d.dialog.y > 0 and d.dialog.y + d.dialog.h < 1680)
local a, b = d.choices[1].rect, d.choices[2].rect
assert(a.y > d.name_y and b.y == a.y + a.h and b.y + b.h <= d.ok.y, "one under the other, over the buttons")
d:onTap(nil, { pos = middle(d.ok) })
assert(#answers == 1 and answers[1] == false and closed == d and free == 5, "it opens on the one that deletes nothing")
d = ask()
d:onTap(nil, { pos = middle(b) })
assert(d.chosen == 2 and not closed)
d:onTap(nil, { pos = middle(d.cancel) })
assert(closed == d and #answers == 1, "Cancel does nothing")
d = ask()
d:onTap(nil, { pos = middle(b) })
d:onTap(nil, { pos = middle(d.ok) })
assert(answers[2] == true)
d = ask()
d:onTap(nil, { pos = Geom:new{ x = 5, y = 5, w = 0, h = 0 } })
assert(closed == d and #answers == 2, "a tap outside cancels")

-- The screen's part, on stand-ins for everything else ---------------------------------------
for name in pairs(package.loaded) do
    if name:find("/", 1, true) or name == "device" or name == "logger" or name == "gettext" then package.loaded[name] = nil end
end
local Base = {}
Base.__index = Base
function Base:extend(o) o = o or {} setmetatable(o, self) self.__index = self return o end
function Base:new(o) return self:extend(o) end
package.loaded["ui/widget/container/inputcontainer"] = Base
local say = print
print = function() end
dofile("prove/prova-caricamento.lua")
print = say
local StatsScreen, StatsDb = require("pockobook/statsscreen"), require("pockobook/statsdb")
local kept, flushed = {}, 0
package.loaded["datastorage"] = { getSettingsDir = function() return "/s" end }
package.loaded["luasettings"] = { open = function(_s, path)
    assert(path == "/s/pockobook-statistiche.lua")
    return { readSetting = function(_t, key) return kept[key] end, saveSetting = function(_t, key, v) kept[key] = v end,
        flush = function() flushed = flushed + 1 end }
end }
local erased, refreshed, works = {}, 0, true
StatsDb.env = function() return {} end
StatsDb.erase = function(_env, book) erased[#erased + 1] = book.id return works end
StatsScreen.refresh = function() refreshed = refreshed + 1 end
local questions, infos = {}, 0
local PbMessage = require("pockobook/pbmessage")
PbMessage.question = function(o) questions[#questions + 1] = o end
PbMessage.info = function() infos = infos + 1 end
local book = { id = 4, md5 = "dd", title = "Così è la città ", file = "/lib/d.epub" }
local self = setmetatable({}, { __index = StatsScreen })

kept = { finished = { dd = 10, ee = 20 }, goal_day = 40 }
self:askReset(book)
assert(#erased == 0, "asked first")
questions[1].on_yes()
assert(erased[1] == 4 and kept.finished.dd == nil and kept.finished.ee == 20 and kept.hidden == nil and refreshed == 1,
    "Reset: what was read is deleted, its note of finished with it; it stays in the list")
kept.finished.dd = 10
self:change(book, false, true)
assert(#erased == 1 and kept.finished.dd == 10 and math.abs(kept.hidden["4:dd"] - os.time()) < 5 and kept.goal_day == 40,
    "from the list only: nothing is deleted")
self:change({ id = 5, md5 = "ee" }, true, true)
assert(erased[2] == 5 and kept.finished.ee == nil and kept.hidden["5:ee"] and kept.hidden["4:dd"], "from the totals too")
assert(infos == 0 and flushed == 3)
works = false
self:change(book, true, true)
assert(infos == 1 and flushed == 3 and refreshed == 4, "a database that can't be written: said, and nothing noted")
self.data = { books = { { id = 1 }, { id = 2, hidden = true }, { id = 3 } } }
local listed = self:listed()
assert(#listed == 2 and listed[1].id == 1 and listed[2].id == 3)
print("ok")
