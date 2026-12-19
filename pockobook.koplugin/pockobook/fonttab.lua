--[[--
A tab for the book's font in KOReader's bottom menu.

KOReader's bottom menu (ReaderConfig's, the one the reader menu's Settings button opens) has
tabs for the page, its margins, the text's size and so on, but the font itself is chosen
from the top menu (Document, Font). Here the bottom menu gets one more tab, after the
text size's, with a list of fonts as buttons, the serifs and the sans serifs apart: a tap
sets the book's font, as choosing it in the top menu does (ReaderFont's SetFont), and the
one in use is the one marked.

The list is FONTS, below, by the names KOReader lists the fonts under: twelve of a kind,
four a row, each button's name drawn in its own font (as KOReader's font menu draws
them). Half are fonts the reader has anyway: KOReader's own (Noto, Free, Nimbus), and the
firmware's, which KOReader lists with its "Enable system fonts" on (PT, Roboto,
OpenDyslexic, DejaVu, Liberation); the rest are added to koreader/fonts. Only those KOReader has are shown,
and a kind with none isn't shown. Every font KOReader has is still in the top menu.

A book that names its own font in its style sheet keeps it whatever is chosen, here as
from the top menu, unless KOReader's style tweak "Ignore publisher font families" is on
(it can be set for every book).

Adding fonts has a cost: KOReader loads every font file as it starts, and a dozen
families made it start noticeably slower. And no .txt beside them: the PocketBook's
library lists every .txt on the reader among its books.

The bottom menu is made from a table of tabs, each a list of rows (ui/data/creoptions.lua),
which KOReader shares between books: the tab is added to it once, and stays until KOReader
restarts. Only for books KOReader lays out itself (EPUB and the like): a PDF's menu is
another table, and a PDF has no font to set.

Each kind is one of the menu's toggles, its buttons on several rows (row_count). Three
things about a toggle, learned from the first try, which crashed KOReader at a tap:

- it must have `values`: the code that answers a tap takes their count. They're the fonts'
  names, so KOReader also notes the choice among the book's settings under the row's name,
  which nothing reads: the font is ReaderFont's to keep;
- two buttons a row make it an on/off switch that flips at any tap, unless `alternate` is
  false (kept, though the rows are of four now);
- the menu marks the button whose value is nearest the current one, and of names none is
  nearer than another: with the font in another toggle, or not in the list, it marked the
  last. So the toggle's own setPosition is wrapped, and for these toggles marks the font in
  use, or none.

The tab's icon is the plugin's own, which the menu can't be given (it takes an icon's name
among KOReader's): the tab is made with one of KOReader's, and its image is then pointed at
the plugin's file.

The menu decides whether to redraw the page behind it, when its tab changes, by counting
the tabs' rows, and this tab's two toggles count as two rows though they're six high: a
shorter tab opened after it left its top half on the screen. So the menu's change of tab
is wrapped too, and has the page drawn again whenever this tab is come from or gone to.

The table, the toggle, the menu and the icon button are KOReader's own, shared by everything in it:
changed and wrapped once, they stay so until KOReader restarts.
]]

local lfs = require("libs/libkoreader-lfs")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local FontTab = {}

-- The fonts, by kind: KOReader's name for each and, where that's too long for a button,
-- the name shown
local FONTS = {
    {
        name = _("Serif"),
        fonts = {
            { "Noto Serif", "Noto" }, { "Bitter" }, { "Literata" }, { "EB Garamond", "Garamond" },
            { "Nimbus Roman No9 L", "Nimbus" }, { "Libron" }, { "PT Serif" }, { "Gentium Book Plus", "Gentium" },
            { "Crimson Text", "Crimson" }, { "DejaVu Serif", "DejaVu" }, { "Liberation Serif", "Liberation" },
            { "FreeSerif" },
        },
    },
    {
        name = _("Sans"),
        fonts = {
            { "Noto Sans", "Noto" }, { "Lexend Deca", "Lexend" }, { "Atkinson Hyperlegible", "Atkinson" }, { "Lato" },
            { "Fira Sans", "Fira" }, { "PT Sans" }, { "Roboto" }, { "OpenDyslexic", "Dyslexic" },
            { "DejaVu Sans", "DejaVu" }, { "Liberation Sans", "Liberation" }, { "PT Sans Caption", "PT Caption" },
            { "FreeSans" },
        },
    },
}

-- Buttons a row
local COLUMNS = 4

-- The share of the screen's width for a row's name ("Serif", "Sans")
local NAME_COLUMN = 0.13

-- The rows' names start with this; the tab's icon is asked for by this name
local ROW_NAME = "pockobook_font_"
local ICON_NAME = "pockobook.font"

-- The book's font now
local function current()
    local ui = require("apps/reader/readerui").instance
    return ui and ui.font and ui.font.font_face
end

--- The tab's rows, with the fonts KOReader has (installed: a set of their names).
function FontTab.rows(installed)
    local rows = {}
    for i, kind in ipairs(FONTS) do
        local names, labels = {}, {}
        for _i, font in ipairs(kind.fonts) do
            if installed[font[1]] then
                table.insert(names, font[1])
                table.insert(labels, font[2] or font[1])
            end
        end
        if #names > 0 then
            table.insert(rows, {
                name = ROW_NAME .. i,
                name_text = kind.name,
                toggle = labels,
                values = names,
                args = names,
                event = "SetFont",
                alternate = false,
                row_count = math.ceil(#names / COLUMNS),
                current_func = current,
                -- The name's column narrow, the buttons' wide: KOReader gives a name a
                -- quarter of the screen at least, for names longer than these
                name_align_right = NAME_COLUMN,
                item_align_center = 1 - NAME_COLUMN,
            })
        end
    end
    return rows
end

--- Which of a toggle's fonts (args) is the book's now: its place, or nil.
function FontTab.position(args)
    local font = current()
    for i, name in ipairs(args or {}) do
        if name == font then return i end
    end
end

-- The toggle marks the font in use, and the tab's button shows the plugin's icon
local function wrapWidgets(icon_file)
    local ToggleSwitch = require("ui/widget/toggleswitch")
    if ToggleSwitch.pockobook_font then return end
    ToggleSwitch.pockobook_font = true

    local setPosition = ToggleSwitch.setPosition
    ToggleSwitch.setPosition = function(switch, position)
        if type(switch.name) == "string" and switch.name:sub(1, #ROW_NAME) == ROW_NAME then
            position = FontTab.position(switch.args)
        end
        return setPosition(switch, position)
    end

    -- Each button's name in its own font, as ReaderFont's menu has them
    local Font = require("ui/font")
    local init = ToggleSwitch.init
    ToggleSwitch.init = function(switch, ...)
        init(switch, ...)
        if not (type(switch.name) == "string" and switch.name:sub(1, #ROW_NAME) == ROW_NAME) then return end
        local ok, cre = pcall(function() return require("document/credocument"):engineInit() end)
        if not (ok and cre and cre.getFontFaceFilenameAndFaceIndex) then return end
        for i, button in ipairs(switch.layout and switch.layout[1] or {}) do
            local label = button[1] and button[1][1]
            local name = switch.args and switch.args[i]
            if label and label.free and name then
                local file, index = cre.getFontFaceFilenameAndFaceIndex(name)
                local face = file and Font:getFace(file, switch.font_size, index)
                if face then
                    -- In bold, as the menu's other buttons: the font's own bold where it
                    -- has one, else thickened by KOReader. The label looks for its bold
                    -- face once, and already has, for the menu's font: made to look again
                    label.face, label.bold = face, true
                    label._face_adjusted = nil
                    label:free() -- measured and drawn again in the new face
                end
            end
        end
    end

    -- The page behind drawn again when this tab is left or come to (see above)
    local ConfigDialog = require("ui/widget/configdialog")
    local UIManager = require("ui/uimanager")
    local show = ConfigDialog.onShowConfigPanel
    ConfigDialog.onShowConfigPanel = function(dialog, index, ...)
        local tabs = dialog.config_options or {}
        local before = tabs[dialog.panel_index]
        local old = dialog.dialog_frame and dialog.dialog_frame.dimen and dialog.dialog_frame.dimen:copy()
        local result = show(dialog, index, ...)
        local now = tabs[index]
        if (before and before.pockobook_font) or (now and now.pockobook_font) then
            UIManager:setDirty("all", function()
                local dimen = dialog.dialog_frame and dialog.dialog_frame.dimen
                return "ui", (old and dimen) and old:combine(dimen) or dimen
            end)
        end
        return result
    end

    local IconButton = require("ui/widget/iconbutton")
    local new = IconButton.new
    IconButton.new = function(class, o)
        if not (type(o) == "table" and o.icon == ICON_NAME) then return new(class, o) end
        -- One of KOReader's own for a stand-in: the top menu's, for its tab with the font
        o.icon = "appbar.typeset"
        local button = new(class, o)
        if icon_file and button.image and button.image.free then
            button.image.file = icon_file
            button.image:free()
            button:update()
        end
        return button
    end
end

--- The tab added to the bottom menu of this book, if it has one for a font. plugin_dir:
--- where the plugin is, for its icon.
function FontTab.install(ui, plugin_dir)
    local options = ui.config and ui.config.options
    -- KOReader's own layout only ("copt": creoptions.lua)
    if type(options) ~= "table" or options.prefix ~= "copt" then return end
    local after = #options
    for i, tab in ipairs(options) do
        if tab.pockobook_font then return end -- there already
        if tab.icon == "appbar.textsize" then after = i end
    end
    local installed = {}
    local ok, cre = pcall(function() return require("document/credocument"):engineInit() end)
    local faces = ok and cre and cre.getFontFaces and cre.getFontFaces()
    if type(faces) ~= "table" then return end
    for _i, face in ipairs(faces) do installed[face] = true end
    local rows = FontTab.rows(installed)
    if #rows == 0 then return end
    local icon_file = plugin_dir .. "/icons/pockobook_font.svg"
    wrapWidgets(lfs.attributes(icon_file, "mode") == "file" and icon_file or nil)
    table.insert(options, after + 1, {
        icon = ICON_NAME,
        options = rows,
        pockobook_font = true,
    })
end

return FontTab
