-- PocKoBook: the rows added to KOReader's bottom menu (pockobook/tweakrows.lua for the
-- paragraphs' indent and spacing and the headings' alignment, pockobook/hyphentoggle.lua for
-- hyphenation, pockobook/aligntoggle.lua for the text's alignment) and those hidden in its cog's
-- tab (pockobook/geartab.lua), tried off the reader with stand-ins for KOReader's style tweaks, typography and menu table.
-- From the repository's root:   luajit prove/prova-righe-menu.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
package.loaded["pockobook/l10n"] = setmetatable({}, { __call = function(_self, text) return text end })
package.loaded["ui/event"] = { new = function(_class, name, ...) return { name = name, args = { ... } } end }
local reader = {}
package.loaded["apps/reader/readerui"] = reader

local TweakRows = require("pockobook/tweakrows")
local HyphenToggle = require("pockobook/hyphentoggle")

-- KOReader's style tweaks, as far as the rows use them: a tweak on for this book, a toggle
-- that lays the book out again each time (ReaderStyleTweak:onToggleStyleTweak)
local Tweaks = {}
Tweaks.__index = Tweaks
function Tweaks:isTweakEnabled(id) return self.on[id] == true end
function Tweaks:updateCssText(apply)
    assert(apply == true)
    self.layouts = self.layouts + 1
end
function Tweaks:onToggleStyleTweak(id, item, quiet)
    assert(item == self.tweaks_by_id[id] and quiet == true)
    self.on[id] = not self.on[id] or nil
    self:updateCssText(true)
    return true
end
local function tweaks(on)
    local by_id = {}
    for _i, id in ipairs{ "paragraph_no_indent", "paragraph_indent", "paragraph_whitespace",
        "paragraph_whitespace_half", "paragraph_no_whitespace", "headings_align_center",
        "pockobook-titoli-a-sinistra.css", "pockobook-titoli-a-destra.css" } do
        by_id[id] = { id = id }
    end
    local set = {}
    for _i, id in ipairs(on or {}) do set[id] = true end
    return setmetatable({ on = set, layouts = 0, tweaks_by_id = by_id }, Tweaks)
end
local function count(t)
    local n = 0
    for _k in pairs(t) do n = n + 1 end
    return n
end

-- What a row marks: the book's own while none of its tweaks is on
local t = tweaks()
reader.instance = { styletweak = t }
assert(TweakRows.current("indent") == 0 and TweakRows.current("spacing") == 0)
t = tweaks{ "paragraph_no_indent", "paragraph_whitespace_half" }
reader.instance = { styletweak = t }
assert(TweakRows.current("indent") == 1, "no indent is the second button")
assert(TweakRows.current("spacing") == 2, "half a line is the third button")
t = tweaks{ "paragraph_indent", "paragraph_whitespace" }
reader.instance = { styletweak = t }
assert(TweakRows.current("indent") == 2 and TweakRows.current("spacing") == 3)
reader.instance = nil
assert(TweakRows.current("indent") == 0, "no book open: the first button")

-- A choice turns its tweak on and the row's others off, laying the book out once
t = tweaks{ "paragraph_no_indent" }
TweakRows.set({ styletweak = t }, "indent", "on")
assert(t.on.paragraph_indent and not t.on.paragraph_no_indent and count(t.on) == 1)
assert(t.layouts == 1, "one layout for the two changes, not " .. t.layouts)
assert(rawget(t, "updateCssText") == nil, "KOReader's own function is back in place")
-- The same choice again changes nothing
TweakRows.set({ styletweak = t }, "indent", "on")
assert(t.layouts == 1)
-- The book's own: the row's tweaks all off, the other row's left alone
t = tweaks{ "paragraph_indent", "paragraph_whitespace" }
TweakRows.set({ styletweak = t }, "indent", "book")
assert(count(t.on) == 1 and t.on.paragraph_whitespace and t.layouts == 1)
TweakRows.set({ styletweak = t }, "spacing", "none")
assert(count(t.on) == 1 and t.on.paragraph_no_whitespace and t.layouts == 2)
TweakRows.set({ styletweak = t }, "spacing", "half")
assert(count(t.on) == 1 and t.on.paragraph_whitespace_half)
TweakRows.set({ styletweak = t }, "spacing", "full")
assert(count(t.on) == 1 and t.on.paragraph_whitespace)
-- Nothing asked of a KOReader without that tweak, a choice not the row's, or no tweaks
t = tweaks()
t.tweaks_by_id.paragraph_indent = nil
TweakRows.set({ styletweak = t }, "indent", "on")
TweakRows.set({ styletweak = t }, "indent", "sideways")
TweakRows.set({}, "indent", "on")
assert(count(t.on) == 0 and t.layouts == 0)

-- The rows go at the end of the cog's tab, once, and only in KOReader's own layout's menu
local function menu()
    return {
        prefix = "copt",
        { icon = "appbar.textsize", options = { { name = "font_size" } } },
        { icon = "appbar.settings", options = { { name = "status_line" } } },
    }
end
local options = menu()
for _i = 1, 2 do
    TweakRows.install({ config = { options = options }, styletweak = tweaks() }, "indent")
    TweakRows.install({ config = { options = options }, styletweak = tweaks() }, "spacing")
end
local cog = options[2].options
assert(#cog == 3 and #options[1].options == 1, "two rows more in the cog's tab, added once")
local indent, spacing = cog[2], cog[3]
assert(indent.event == "PockobookParagraphIndent" and #indent.toggle == 3 and #indent.values == 3)
assert(indent.args[1] == "book" and indent.args[2] == "off" and indent.args[3] == "on")
assert(spacing.event == "PockobookParagraphSpacing" and #spacing.toggle == 4 and #spacing.values == 4)
assert(spacing.args[1] == "book" and spacing.args[2] == "none" and spacing.args[3] == "half" and spacing.args[4] == "full")
reader.instance = { styletweak = tweaks{ "paragraph_whitespace" } }
assert(indent.current_func() == 0 and spacing.current_func() == 3)
local pdf = menu()
pdf.prefix = "kopt"
TweakRows.install({ config = { options = pdf }, styletweak = tweaks() }, "indent")
assert(#pdf[2].options == 1, "not in a PDF's menu")
local none = menu()
TweakRows.install({ config = { options = none } }, "indent")
assert(#none[2].options == 1, "not without style tweaks")

-- The headings' alignment: KOReader's own tweak for the centre, the plugin's two style
-- files (styletweaks/, which KOReader lists as tweaks by their names) for left and right
local LEFT, RIGHT = "pockobook-titoli-a-sinistra.css", "pockobook-titoli-a-destra.css"
t = tweaks{ "headings_align_center" }
reader.instance = { styletweak = t }
assert(TweakRows.current("headings") == 2, "the centre is the third button")
TweakRows.set({ styletweak = t }, "headings", "left")
assert(count(t.on) == 1 and t.on[LEFT] and t.layouts == 1)
assert(TweakRows.current("headings") == 1)
TweakRows.set({ styletweak = t }, "headings", "right")
assert(count(t.on) == 1 and t.on[RIGHT] and TweakRows.current("headings") == 3)
TweakRows.set({ styletweak = t }, "headings", "book")
assert(count(t.on) == 0 and TweakRows.current("headings") == 0)
-- Its row goes in the text size's tab
options = menu()
TweakRows.install({ config = { options = options }, styletweak = t }, "headings")
TweakRows.install({ config = { options = options }, styletweak = t }, "headings")
assert(#options[1].options == 2 and #options[2].options == 1)
local headings = options[1].options[2]
assert(headings.event == "PockobookHeadingAlign" and #headings.toggle == 4)
assert(headings.args[1] == "book" and headings.args[2] == "left" and headings.args[3] == "center" and headings.args[4] == "right")
-- Without the two style files on the reader, the row has what KOReader has by itself, and
-- the buttons are counted among those
t = tweaks{ "headings_align_center" }
t.tweaks_by_id[LEFT], t.tweaks_by_id[RIGHT] = nil, nil
reader.instance = { styletweak = t }
options = menu()
TweakRows.install({ config = { options = options }, styletweak = t }, "headings")
headings = options[1].options[2]
assert(#headings.toggle == 2 and headings.args[1] == "book" and headings.args[2] == "center" and #headings.values == 2)
assert(headings.current_func() == 1, "the centre is then the second button")
TweakRows.set({ styletweak = t }, "headings", "left")
assert(count(t.on) == 1 and t.on.headings_align_center, "a choice the reader hasn't changes nothing")

-- The cog's tab without Alt Status Bar and Image Scaling: there still, for KOReader to
-- take their settings' names and defaults from, but not shown
local GearTab = require("pockobook/geartab")
local function cogMenu()
    return {
        prefix = "copt",
        { icon = "appbar.textsize", options = { { name = "font_size" }, { name = "status_line" } } },
        { icon = "appbar.settings", options = {
            { name = "status_line" }, { name = "embedded_css" }, { name = "embedded_fonts" },
            { name = "smooth_scaling" }, { name = "nightmode_images", show_func = function() return true end },
        } },
    }
end
options = cogMenu()
GearTab.hide({ config = { options = options } })
cog = options[2].options
assert(#cog == 5, "no row taken out")
assert(cog[1].show == false and cog[4].show == false, "the two rows aren't shown")
assert(cog[2].show == nil and cog[3].show == nil and cog[5].show == nil and cog[5].show_func ~= nil, "the others are as they were")
assert(options[1].options[2].show == nil, "only in the cog's tab")
pdf = cogMenu()
pdf.prefix = "kopt"
GearTab.hide({ config = { options = pdf } })
assert(pdf[2].options[1].show == nil)

-- The text's alignment row says whose it is, now that the headings have one
local AlignToggle = require("pockobook/aligntoggle")
options = menu()
AlignToggle.install({ config = { options = options }, styletweak = tweaks() })
assert(options[1].options[2].name_text == "Text alignment")

-- Hyphenation: KOReader's own switch, for this book
local function book(hyphenation)
    local ui = { typography = { hyphenation = hyphenation }, events = {}, set = {} }
    ui.document = { setTextHyphenation = function(_self, on) table.insert(ui.set, on) end }
    function ui:handleEvent(event) table.insert(self.events, event.name) end
    return ui
end
local ui = book(true)
reader.instance = ui
assert(HyphenToggle.current() == 1)
HyphenToggle.set(ui, "off")
assert(ui.typography.hyphenation == false and #ui.set == 1 and ui.set[1] == false)
assert(#ui.events == 1 and ui.events[1] == "UpdatePos", "the book is laid out again")
assert(HyphenToggle.current() == 0)
HyphenToggle.set(ui, "off")
assert(#ui.set == 1 and #ui.events == 1, "off already: nothing done")
HyphenToggle.set(ui, "on")
assert(ui.typography.hyphenation == true and ui.set[2] == true and #ui.events == 2)
HyphenToggle.set({}, "on") -- a book without typography: nothing, and no error
reader.instance = nil
assert(HyphenToggle.current() == 0)

-- The row goes at the end of the text size's tab, under Alignment, once
options = menu()
table.insert(options[1].options, { name = "pockobook_text_align" })
table.insert(options[1].options, { name = "pockobook_heading_align" })
ui = book(true)
ui.config = { options = options }
HyphenToggle.install(ui)
HyphenToggle.install(ui)
local size = options[1].options
assert(#size == 4 and #options[2].options == 1)
assert(size[2].name == "pockobook_text_align" and size[4].event == "PockobookHyphenation")
assert(#size[4].toggle == 2 and size[4].args[1] == "off" and size[4].args[2] == "on" and size[4].alternate == false)
pdf = menu()
pdf.prefix = "kopt"
ui.config = { options = pdf }
HyphenToggle.install(ui)
assert(#pdf[1].options == 1)

-- The font tab (pockobook/fonttab.lua): one more tab after the text size's, with the fonts
-- KOReader has, the serifs and the sans serifs apart, added once; the text size's tab is
-- left as KOReader has it, and so are the menu's own text widgets and its long press
package.loaded["libs/libkoreader-lfs"] = { attributes = function() end }
local function class()
    local c = {}
    c.__index = c
    function c:new(o) return setmetatable(o or {}, self) end
    return c
end
local panels = 0
local stock_default = function() end
package.loaded["ui/widget/toggleswitch"] = { setPosition = function() end, init = function() end }
package.loaded["ui/widget/configdialog"] = { onMakeDefault = stock_default, onShowConfigPanel = function() panels = panels + 1 end }
package.loaded["ui/widget/iconbutton"] = class()
package.loaded["ui/font"] = { getFace = function(_self, name, size) return { name = name, size = size } end }
package.loaded["ui/uimanager"] = { setDirty = function() end }
package.loaded["document/credocument"] = { engineInit = function()
    return { getFontFaces = function() return { "Noto Serif", "Noto Sans", "A font not in the list" } end }
end }
local FontTab = require("pockobook/fonttab")
local function fontMenu()
    return {
        prefix = "copt",
        { icon = "appbar.textsize", options = {
            { name = "font_size", item_text = { "12", "16", "22" }, values = { 12, 16, 22 }, args = { 12, 16, 22 },
              event = "SetFontSize", item_align_center = 1.0 },
            { name = "font_fine_tune", name_text = "Font Size" },
            { name = "word_spacing" },
        } },
        { icon = "appbar.settings", options = { { name = "status_line" } } },
    }
end
options = fontMenu()
FontTab.install({ config = { options = options } }, "/nowhere")
FontTab.install({ config = { options = options } }, "/nowhere")
assert(#options == 3 and options[2].pockobook_font and options[2].icon == "pockobook.font", "the tab, after the text size's, once")
local kinds = options[2].options
assert(#kinds == 2 and kinds[1].name == "pockobook_font_1" and kinds[2].name == "pockobook_font_2", "Serif and Sans alone")
assert(kinds[1].event == "SetFont" and #kinds[1].values == 1 and kinds[1].values[1] == "Noto Serif" and kinds[1].toggle[1] == "Noto")
assert(kinds[2].values[1] == "Noto Sans" and kinds[2].alternate == false and kinds[2].row_count == 1)
local stock = options[1].options
assert(#stock == 3 and stock[1].name == "font_size" and stock[1].event == "SetFontSize" and #stock[1].values == 3
    and stock[1].item_align_center == 1.0 and stock[2].show == nil, "the text size's tab as KOReader has it")
assert(package.loaded["ui/widget/configdialog"].onMakeDefault == stock_default, "the menu's long press is KOReader's own")
-- The font marked is the book's, or none
reader.instance = { font = { font_face = "Noto Sans" } }
assert(FontTab.position(kinds[2].values) == 1 and FontTab.position(kinds[1].values) == nil)
reader.instance = nil
-- Opening a tab still runs KOReader's own function
package.loaded["ui/widget/configdialog"].onShowConfigPanel({ config_options = options }, 2)
assert(panels == 1)
-- Not in a PDF's menu, nor with none of the fonts on the reader
pdf = fontMenu()
pdf.prefix = "kopt"
FontTab.install({ config = { options = pdf } }, "/nowhere")
assert(#pdf == 2)
package.loaded["document/credocument"] = { engineInit = function() return { getFontFaces = function() return { "Another" } end } end }
options = fontMenu()
FontTab.install({ config = { options = options } }, "/nowhere")
assert(#options == 2, "no tab without any of its fonts")

print("ok")
