--[[--
PocKoBook: a row for hyphenation in KOReader's bottom menu.

KOReader breaks words at the ends of lines by its language's rules, and has the switch for
it in its top menu (Document, Typography rules, Hyphenation, Enable hyphenation). Here the
bottom menu's tab for the text's size gets one more row, Hyphenation, with "off" and "on",
under the two alignment rows (aligntoggle.lua, tweakrows.lua; the user's, 2026-12-09).

A tap does what ticking that menu item does: the switch is the book's (KOReader saves it
with the book's settings; a new book starts as KOReader's default says), the document is
told and the book is laid out again. The rest of that menu (the language, the shortest
parts a word is broken into, soft hyphens) is where it was.

The row is a toggle of two with `values` and `alternate` false, and its tap comes to the
plugin as an event (main.lua's onPockobookHyphenation): all as aligntoggle.lua has it,
where the reasons are.

The menu's table of tabs is KOReader's own, shared between books: the row is added to it
once, and stays until KOReader restarts. Only for books KOReader lays out itself.
]]

local Event = require("ui/event")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local HyphenToggle = {}

local ROW_NAME = "pockobook_hyphenation"

--- 1 while the open book's words are hyphenated, 0 otherwise.
function HyphenToggle.current()
    local ui = require("apps/reader/readerui").instance
    local typography = ui and ui.typography
    return typography and typography.hyphenation and 1 or 0
end

--- The book's hyphenation "on" or "off", unless it's so already.
function HyphenToggle.set(ui, which)
    local typography = ui and ui.typography
    local document = ui and ui.document
    if not (typography and document and document.setTextHyphenation) then return end
    local on = which == "on"
    if (typography.hyphenation == true) == on then return end
    -- As KOReader's own menu item does
    typography.hyphenation = on
    document:setTextHyphenation(on)
    ui:handleEvent(Event:new("UpdatePos"))
end

--- The row added to the text size's tab of this book's bottom menu, if it has one.
function HyphenToggle.install(ui)
    local options = ui.config and ui.config.options
    -- KOReader's own layout only ("copt": creoptions.lua)
    if type(options) ~= "table" or options.prefix ~= "copt" or not ui.typography then return end
    for _i, tab in ipairs(options) do
        if tab.icon == "appbar.textsize" and type(tab.options) == "table" then
            for _j, row in ipairs(tab.options) do
                if row.name == ROW_NAME then return end -- there already
            end
            table.insert(tab.options, {
                name = ROW_NAME,
                name_text = _("Hyphenation"),
                toggle = { _("off"), _("on") },
                values = { 0, 1 },
                args = { "off", "on" },
                event = "PockobookHyphenation",
                alternate = false,
                current_func = HyphenToggle.current,
            })
            return
        end
    end
end

return HyphenToggle
