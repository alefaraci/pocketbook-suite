--[[--
PocKoBook: KOReader's two windows for a highlight, pared down.

A tap on a highlight with a note opens the note (ReaderHighlight:showHighlightNoteOrDialog,
a text viewer) over two rows of buttons: Delete note, Edit note; Delete highlight,
Highlight menu. Here (`note`) it's one row: Delete, Edit, Highlight menu, the last the
widest, so that its longer name is as large as the others' (KOReader's buttons, all of a
width, make a name smaller to fit). Deleting the highlight is in the highlight's own menu.

That menu (ReaderHighlight:showHighlightDialog, a button dialog; also what a tap on a
highlight without a note opens) has a row of a bin, Style, Color, Note, Details and "…",
over a row of four arrows that move the highlight's ends. Here (`dialog`) its first row is
five icons: the bin and the note, as the theme draws them, which do what KOReader's bin and
Note do; then Wikipedia, Translate and Dictionary, the selection popup's, which look the
highlight's text up as the popup looks a selection's up (selectionlite.lua). Style, Color,
Details and "…" aren't there. The icons are the popup's size and the row as high as the
popup is inside its frame (selectionpopup.lua). The arrows' row is KOReader's.

Both windows are made inside those functions with nothing to say so from outside. So the
two functions are wrapped, on the book's highlight module, to mark that they're running,
and the text viewer's and the button dialog's constructors to change the window made
meanwhile. The constructors are KOReader's own, shared by everything in it: wrapped once,
they stay so until KOReader restarts; only these two windows are changed by them.

KOReader's buttons take an icon by its name among KOReader's own, and these are the
theme's (a bitmap) or the plugin's (a file). So each is made with one of KOReader's as a
stand-in, and its image is then given the bitmap or the file and drawn again. A theme
without one of the icons leaves that button as KOReader's text.
]]

local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Size = require("ui/size")

local Icons = require("pockobook/icons")
local SelectionLite = require("pockobook/selectionlite")
local SelectionPopup = require("pockobook/selectionpopup")
local Theme = require("pockobook/theme")

local HighlightLite = {}

-- The share of the note's window that Delete and Edit each take; Highlight menu has the rest
local SHORT_BUTTON = 0.27

local viewing = 0 -- how many notes are being opened
local editing     -- the highlight whose dialog is being built: { hl, index }

-- The note's window: one row ----------------------------------------------------------------

-- width: the window's
local function oneRow(rows, width)
    local by_text = {}
    for _i, row in ipairs(rows) do
        for _j, button in ipairs(row) do
            if button.text then by_text[button.text] = button end
        end
    end
    local delete, edit, menu = by_text[_("Delete note")], by_text[_("Edit note")], by_text[_("Highlight menu")]
    -- Not the buttons expected: KOReader's as they are
    if not (delete and edit and menu) then return rows end
    delete.text, edit.text = _("Delete"), _("Edit")
    if type(width) == "number" then
        delete.width = math.floor(width * SHORT_BUTTON)
        edit.width = delete.width
    end
    return { { delete, edit, menu } }
end

-- The highlight's dialog: a row of icons ---------------------------------------------------

-- A theme icon's bitmap, or nil
local function themeImage(name)
    local widget = Icons.widget(name)
    return widget and widget.image
end

local function fileIfThere(path)
    return lfs.attributes(path, "mode") == "file" and path or nil
end

-- The first row as icons, and for each button's id the image to give it; nil if the row
-- isn't KOReader's as expected
local function iconRow(first, hl, index, plugin_dir, close)
    local delete, note = first[1], nil
    for _i, button in ipairs(first) do
        if button.text == _("Note") then note = button end
    end
    local item = hl.ui.annotation.annotations[index]
    if not (delete and delete.callback and note and note.callback and item) then return end

    -- A lookup of the highlight's text: the highlight made the selection, as KOReader's "…"
    -- makes it before opening its menu
    local function lookUp(id)
        local function act()
            hl.selected_text = util.tableDeepCopy(item)
            -- To be dropped when the lookup's window closes (install's clear)
            hl.pockobook_lookup = true
            SelectionLite.act(hl, id, index)
        end
        return function()
            -- The dictionary's window comes up as the dialog goes, as from the popup
            if id == "06_dictionary" then return SelectionLite.closeWithDictionary(hl.ui, act, close) end
            close()
            act()
        end
    end

    -- As the selection's popup: its icons' size, and its height inside its frame, which a
    -- button's own padding above and below is part of
    local size = Theme.icon_size
    local height = math.max(size, SelectionPopup.rowHeight() - Size.border.window - 2 * Size.padding.buttontable)
    local row, images = {}, {}
    local function add(id, image, file, callback, text)
        if image or file then
            table.insert(row, { id = id, icon = "edit", icon_width = size, icon_height = size, height = height,
                                callback = callback })
            images[id] = { image = image, file = file }
        else
            table.insert(row, { text = text, callback = callback })
        end
    end
    add("pockobook_delete", themeImage("trash"), nil, delete.callback, delete.text)
    add("pockobook_note", themeImage(item.note and "edit_comment" or "comment"), nil, note.callback, note.text)
    add("pockobook_wikipedia", nil, fileIfThere(plugin_dir .. "/icons/pockobook_wikipedia.svg"),
        lookUp("05_wikipedia"), _("Wikipedia"))
    add("pockobook_translate", nil, fileIfThere(plugin_dir .. "/icons/pockobook_translate.svg"),
        lookUp("07_translate"), _("Translate"))
    add("pockobook_dictionary", themeImage("desktop_app_dictionary"), nil, lookUp("06_dictionary"), _("Dictionary"))
    return row, images
end

-- The stand-ins' images given their own: a bitmap as it is (not the widget's to free),
-- or a file; drawn again at the button's size
local function setImages(dialog, images)
    local buttons = dialog.buttontable
    if not (buttons and buttons.getButtonById) then return end
    for id, source in pairs(images) do
        local button = buttons:getButtonById(id)
        local image = button and button.label_widget
        if image and image.free then
            if source.image then
                image.image, image.image_disposable, image.file = source.image, false, nil
            else
                image.file = source.file
            end
            image:free()
        end
    end
end

local function wrapWindows(plugin_dir, options)
    local TextViewer = require("ui/widget/textviewer")
    if TextViewer.pockobook_highlight then return end
    TextViewer.pockobook_highlight = true

    if options.note then
        local new = TextViewer.new
        TextViewer.new = function(class, o)
            if viewing > 0 and type(o) == "table" and type(o.buttons_table) == "table" then
                o.buttons_table = oneRow(o.buttons_table, o.width)
            end
            return new(class, o)
        end
    end

    if options.dialog then
        local ButtonDialog = require("ui/widget/buttondialog")
        local new = ButtonDialog.new
        ButtonDialog.new = function(class, o)
            local now = editing
            if not (now and type(o) == "table" and o.name == "edit_highlight_dialog"
                    and type(o.buttons) == "table" and type(o.buttons[1]) == "table") then
                return new(class, o)
            end
            local dialog
            local row, images = iconRow(o.buttons[1], now.hl, now.index, plugin_dir, function()
                if dialog then UIManager:close(dialog) end
            end)
            if not row then return new(class, o) end
            o.buttons[1] = row
            dialog = new(class, o)
            setImages(dialog, images)
            return dialog
        end
    end
end

--- For this book's highlights, from now on. plugin_dir: where the plugin is, for its
--- icons. options.note: the note's window with one row of buttons. options.dialog: the
--- highlight's dialog with its row of icons.
function HighlightLite.install(ui, plugin_dir, options)
    local hl = ui.highlight
    if not hl or hl.pockobook_highlight then return end
    hl.pockobook_highlight = true
    wrapWindows(plugin_dir, options)

    if options.note then
        local view = hl.showHighlightNoteOrDialog
        hl.showHighlightNoteOrDialog = function(h, ...)
            viewing = viewing + 1
            local ok, err = pcall(view, h, ...)
            viewing = viewing - 1
            if not ok then error(err, 0) end
        end
    end

    if options.dialog then
        local show = hl.showHighlightDialog
        hl.showHighlightDialog = function(h, index, ...)
            local outer = editing
            editing = { hl = h, index = index }
            local ok, err = pcall(show, h, index, ...)
            editing = outer
            if not ok then error(err, 0) end
        end
        -- A highlight made the selection for a lookup (lookUp) isn't one made by a long
        -- press, and KOReader's clear, which the lookups' windows end in, only drops those
        -- (it goes by hold_pos): left there, the next long press on no word opened
        -- KOReader's menu for the old highlight's text. Dropped here, after KOReader's own.
        local clear = hl.clear
        hl.clear = function(h, clear_id)
            local looked_up = h.pockobook_lookup and not h.hold_pos and (clear_id == nil or clear_id == h.clear_id)
            local result = clear(h, clear_id)
            if looked_up then h.pockobook_lookup, h.selected_text = nil, nil end
            return result
        end
    end
end

return HighlightLite
