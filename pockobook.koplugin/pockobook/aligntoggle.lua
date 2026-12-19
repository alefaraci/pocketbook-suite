--[[--
PocKoBook: a row for the text's alignment in KOReader's bottom menu.

KOReader justifies a book's text unless its publisher's styles say otherwise, and has the
choice between justified and left only among its style tweaks (top menu, Document, Style
tweaks, Text, Text alignment). Here the bottom menu's tab for the text's size gets one more
row, Text alignment, with "justified" and "left" ("Alignment" until 2026-12-09, when the
headings got a row of their own under it: tweakrows.lua).

A tap turns on, for this book, KOReader's tweak "Justify most text" or "Left align most
text", as ticking it in that menu does: the one taken puts the other out, and it is saved
with the book's other tweaks. "Most" is the body's text (body, p, li): headings, centred
lines and the like stay the publisher's. The one marked is "left" while either of
KOReader's left tweaks is on, else "justified", which is also what KOReader does by itself:
with a book whose own styles align left and no tweak on, "justified" is marked though the
text isn't, and a tap on it makes it so.

There's no way back, from this row, to the book's own alignment: that's unticking the
tweak in KOReader's menu.

The row is a toggle of two, with `alternate` false (a tap on a button takes that one; left
to itself a toggle of two flips at any tap) and with `values`, which the code answering a
tap counts: both learned with fonttab.lua. The values are numbers, 0 and 1, so the menu
marks the right one by itself. The tap comes to the plugin as an event (main.lua's
onPockobookTextAlign), the way the menu's other rows reach KOReader's modules.

The menu's table of tabs is KOReader's own, shared between books: the row is added to it
once, and stays until KOReader restarts. Only for books KOReader lays out itself.
]]

local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local AlignToggle = {}

local ROW_NAME = "pockobook_text_align"
local LEFT, JUSTIFY = "text_align_most_left", "text_align_most_justify"
local ALL_LEFT = "text_align_all_left"

local function styleTweaks()
    local ui = require("apps/reader/readerui").instance
    return ui and ui.styletweak
end

--- 1 while the book's text is made to align left, 0 otherwise.
function AlignToggle.current()
    local tweaks = styleTweaks()
    if tweaks and (tweaks:isTweakEnabled(LEFT) or tweaks:isTweakEnabled(ALL_LEFT)) then
        return 1
    end
    return 0
end

--- The book's text made "left" or "justify", unless it's so already.
function AlignToggle.set(ui, which)
    local tweaks = ui and ui.styletweak
    local id = which == "left" and LEFT or JUSTIFY
    local tweak = tweaks and tweaks.tweaks_by_id and tweaks.tweaks_by_id[id]
    if not tweak then return end
    -- "Left align all elements", if it was ticked in KOReader's menu, isn't among those
    -- "Justify most text" puts out, and would win over it: off, for this book
    local all_left = tweaks.tweaks_by_id[ALL_LEFT]
    if id == JUSTIFY and all_left and tweaks:isTweakEnabled(ALL_LEFT) then
        tweaks:onToggleStyleTweak(ALL_LEFT, all_left, true)
    end
    if tweaks:isTweakEnabled(id) then return end
    -- As the tweak's own menu item: for this book, the tweaks it can't go with put out,
    -- and no notice
    tweaks:onToggleStyleTweak(id, tweak, true)
end

--- The row added to the text size's tab of this book's bottom menu, if it has one.
function AlignToggle.install(ui)
    local options = ui.config and ui.config.options
    -- KOReader's own layout only ("copt": creoptions.lua)
    if type(options) ~= "table" or options.prefix ~= "copt" or not ui.styletweak then return end
    for _i, tab in ipairs(options) do
        if tab.icon == "appbar.textsize" and type(tab.options) == "table" then
            for _j, row in ipairs(tab.options) do
                if row.name == ROW_NAME then return end -- there already
            end
            table.insert(tab.options, {
                name = ROW_NAME,
                name_text = _("Text alignment"),
                toggle = { _("justified"), _("left") },
                values = { 0, 1 },
                args = { "justify", "left" },
                event = "PockobookTextAlign",
                alternate = false,
                current_func = AlignToggle.current,
            })
            return
        end
    end
end

return AlignToggle
