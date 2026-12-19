--[[--
PocKoBook: rows of KOReader's bottom menu that turn on its style tweaks.

How a book's paragraphs are set apart and where its headings stand are the publisher's, and
KOReader has the choice only among its style tweaks (top menu, Document, Style tweaks).
Here the bottom menu gets rows for them (the user's, 2026-12-09):

- in the cog's tab, First-line indent: "book", "off", "on"; and Paragraph spacing: "book",
  "none", "half", "full" (half a line, a line): KOReader's tweaks under Paragraphs;
- in the text size's tab, under the text's alignment (aligntoggle.lua), Heading alignment:
  "book", "left", "center", "right". KOReader has a tweak only for the centre ("Center
  headings", under Text); left and right are two style files of the plugin's
  (styletweaks/pockobook-titoli-a-sinistra.css and -a-destra.css in the repository, copied
  to koreader/styletweaks/), which KOReader lists as tweaks of the user's, each by its
  file's name, and which then turn on and off as its own do. Without them on the reader
  the row has "book" and "center" alone. Headings are what the book marks as such (h1 to
  h6): a book whose chapter titles are ordinary paragraphs keeps them where they are.

A tap turns on, for this book, KOReader's tweak for that choice and turns the row's others
off, as ticking and unticking them in that menu does; they're saved with the book's other
tweaks. "book" turns them all off, which leaves the publisher's styles (or, where one of the
tweaks is ticked as a default for every book, turns it off for this one). The one marked is
the tweak that's on, else "book".

KOReader lays the book out again at each tweak's change, and a choice may change two (one
off, one on): its laying out is held back until they're all changed, and done once.

The rows are toggles with `values` and `alternate` false, and their taps come to the plugin
as events (main.lua's onPockobookParagraphIndent, onPockobookParagraphSpacing and
onPockobookHeadingAlign): all as aligntoggle.lua has it, where the reasons are.

The menu's table of tabs is KOReader's own, shared between books: a row is added to it
once, and stays until KOReader restarts. Only for books KOReader lays out itself.
]]

local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local TweakRows = {}

-- The tabs, by their icons
local COG, TEXT_SIZE = "appbar.settings", "appbar.textsize"

-- The rows: each choice's name for the event, its button, and KOReader's tweak for it
-- (none: the book's own)
local ROWS = {
    indent = {
        tab = COG,
        name = "pockobook_paragraph_indent",
        text = _("First-line indent"),
        event = "PockobookParagraphIndent",
        choices = {
            { "book", _("book") },
            { "off", _("off"), "paragraph_no_indent" },
            { "on", _("on"), "paragraph_indent" },
        },
    },
    spacing = {
        tab = COG,
        name = "pockobook_paragraph_spacing",
        text = _("Paragraph spacing"),
        event = "PockobookParagraphSpacing",
        choices = {
            { "book", _("book") },
            { "none", _("none"), "paragraph_no_whitespace" },
            { "half", _("half"), "paragraph_whitespace_half" },
            { "full", _("full"), "paragraph_whitespace" },
        },
    },
    headings = {
        tab = TEXT_SIZE,
        name = "pockobook_heading_align",
        text = _("Heading alignment"),
        event = "PockobookHeadingAlign",
        choices = {
            { "book", _("book") },
            { "left", _("left"), "pockobook-titoli-a-sinistra.css" },
            { "center", _("center"), "headings_align_center" },
            { "right", _("right"), "pockobook-titoli-a-destra.css" },
        },
    },
}

-- A row's choices that this KOReader can make: the book's own, and those whose tweak it has
local function choicesOf(row, tweaks)
    local choices = {}
    for _i, choice in ipairs(row.choices) do
        if not choice[3] or (tweaks.tweaks_by_id and tweaks.tweaks_by_id[choice[3]]) then
            choices[#choices + 1] = choice
        end
    end
    return choices
end

--- Which of a row's buttons holds for the open book, counted from 0: the last of them
--- whose tweak is on, or 0, the book's own. kind: "indent", "spacing" or "headings".
function TweakRows.current(kind)
    local ui = require("apps/reader/readerui").instance
    local tweaks = ui and ui.styletweak
    local row = ROWS[kind]
    local at = 0
    if not (tweaks and row) then return at end
    for i, choice in ipairs(choicesOf(row, tweaks)) do
        if choice[3] and tweaks:isTweakEnabled(choice[3]) then at = i - 1 end
    end
    return at
end

--- The book made as the choice says: its tweak on, the row's others off. kind: the row;
--- which: the choice's name ("book", "off", "on", ...).
function TweakRows.set(ui, kind, which)
    local tweaks = ui and ui.styletweak
    local row = ROWS[kind]
    if not (tweaks and tweaks.tweaks_by_id and row) then return end
    local choices = choicesOf(row, tweaks)
    local wanted, known
    for _i, choice in ipairs(choices) do
        if choice[1] == which then wanted, known = choice[3], true end
    end
    if not known then return end -- not the row's, or a tweak this KOReader hasn't

    -- KOReader's laying out again, held back while the tweaks change
    local own = rawget(tweaks, "updateCssText")
    tweaks.updateCssText = function() end
    local changed = false
    local ok, err = pcall(function()
        for _i, choice in ipairs(choices) do
            local id = choice[3]
            if id and (tweaks:isTweakEnabled(id) == true) ~= (id == wanted) then
                -- As the tweak's own menu item: for this book, and no notice
                tweaks:onToggleStyleTweak(id, tweaks.tweaks_by_id[id], true)
                changed = true
            end
        end
    end)
    rawset(tweaks, "updateCssText", own)
    if changed then tweaks:updateCssText(true) end
    if not ok then error(err, 0) end
end

--- A row added to its tab of this book's bottom menu, if it has one. kind: the row.
function TweakRows.install(ui, kind)
    local row = ROWS[kind]
    local options = ui.config and ui.config.options
    -- KOReader's own layout only ("copt": creoptions.lua)
    if not row or type(options) ~= "table" or options.prefix ~= "copt" or not ui.styletweak then return end
    for _i, tab in ipairs(options) do
        if tab.icon == row.tab and type(tab.options) == "table" then
            for _j, option in ipairs(tab.options) do
                if option.name == row.name then return end -- there already
            end
            local toggle, values, args = {}, {}, {}
            for i, choice in ipairs(choicesOf(row, ui.styletweak)) do
                toggle[i], values[i], args[i] = choice[2], i - 1, choice[1]
            end
            table.insert(tab.options, {
                name = row.name,
                name_text = row.text,
                toggle = toggle,
                values = values,
                args = args,
                event = row.event,
                alternate = false,
                current_func = function() return TweakRows.current(kind) end,
            })
            return
        end
    end
end

return TweakRows
