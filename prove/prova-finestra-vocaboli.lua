-- PocKoBook: the dictionary window's vocabulary button (pockobook/dictlite.lua): Remove from
-- the start for a word that is in the vocabulary, Add for one that isn't, at each result.
-- From the repository's root:   luajit prove/prova-finestra-vocaboli.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
local warned = 0
package.loaded["logger"] = { warn = function() warned = warned + 1 end }
package.loaded["device"] = { screen = { scaleBySize = function(_s, n) return n end } }
package.loaded["ui/uimanager"] = {}
package.loaded["libs/libkoreader-lfs"] = { attributes = function() return "file" end }
package.loaded["gettext"] = setmetatable({}, { __call = function(_s, text) return text end })
local known, broken = { agire = true }, false
package.loaded["pockobook/vocabulary"] = { has = function(word)
    if broken then error("locked") end
    return known[word] == true
end }
local ADD, REMOVE = "Add to vocabulary builder", "Remove from vocabulary builder"

-- As KOReader's window does it: the word of the first result, then the buttons made; another
-- result changes the word, with the buttons still there
local Window = {}
Window.__index = Window
function Window:init()
    self:changeDictionary(1, true)
    local rows, by_id = self:buildButtonLayout(), {}
    for _i, row in ipairs(rows) do
        for _j, b in ipairs(row) do
            b.setText = function(button, text, width) assert(width == button.width) button.text = text end
            by_id[b.id] = b
        end
    end
    self.button_table = { getButtonById = function(_t, id) return by_id[id] end }
end
function Window:buildButtonLayout()
    if self.without then return { { { id = "close" } } } end
    return { { { id = "vocabulary", text = ADD, width = 70 } } }
end
function Window:changeDictionary(index) self.lookupword = self.results[index] end
package.loaded["ui/widget/dictquicklookup"] = Window
require("pockobook/dictlite").install("pockobook.koplugin", false, false, false, false)

local function window(o) o = setmetatable(o, Window) o:init() return o end
local function button(w) return w.button_table:getButtonById("vocabulary") end

local w = window{ results = { "agire", "agile" } }
assert(button(w).text == REMOVE and w._vocabbuilder_action_state == false, "a word there already: taken out by the button")
w:changeDictionary(2)
assert(button(w).text == ADD and w._vocabbuilder_action_state == true, "the next result's word isn't there")
known.agile = true
w:changeDictionary(1) w:changeDictionary(2)
assert(button(w).text == REMOVE, "added meanwhile")
assert(button(window{ results = { "nuova" } }).text == ADD)
assert(w.button_table:getButtonById("pockobook_wikipedia"), "the W beside it as before")
-- No such button; a vocabulary that can't be read: KOReader's own ways
window{ results = { "agire", "x" }, without = true }:changeDictionary(2)
broken = true
w = window{ results = { "agire" } }
assert(button(w).text == ADD and w._vocabbuilder_action_state == nil and warned == 1)
print("ok")
