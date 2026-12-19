--[[--
PocKoBook: KOReader's "Edit note" window, pared down.

KOReader edits a note in its input dialog (ReaderBookmark:setBookmarkNote): titled "Edit
note", with the note's date, time and page under the title, a Paste button (it pastes the
highlighted text) between Cancel and Save, and two arrows that scroll the text. Here it's
titled "Note", has neither that line nor Paste nor the arrows, and is a line of text
shorter, so that it stands clear of the top of the screen and of the keyboard rather than
filling all the room between them; and it's as far from the screen's sides as that leaves
it from the top and from the keyboard, where KOReader's is four fifths of the screen wide.
What Cancel and Save do is KOReader's, untouched.

The dialog is made inside that function with nothing to say so from outside. So the
function is wrapped, on the book's bookmark module, to mark that it's running, and the
input dialog's constructor to change the one made meanwhile. Its init is wrapped too, for
the room around it: KOReader works out the height that fills the screen, so the dialog is
first built its way, then built again a line shorter with that height as a fixed one (as
KOReader itself builds it again when a widget is added to it), and it's centred in the
room above the keyboard as any dialog of a fixed height is. The room that leaves above and
below is then measured, and the dialog built once more as wide as leaves the same at its
sides.

The constructor and init are KOReader's own, shared by everything in it: wrapped once,
they stay so until KOReader restarts; only a note's dialog is changed by them.
]]

local Device = require("device")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local NotePlain = {}

-- How many lines of text shorter than the room above the keyboard: the room left around it
local GAP_LINES = 1

local editing = 0 -- how many notes' editors are being opened

-- The rows of buttons without Paste
local function withoutPaste(rows)
    if type(rows) ~= "table" then return rows end
    local paste = _("Paste")
    local out = {}
    for _i, row in ipairs(rows) do
        local kept = {}
        for _j, button in ipairs(row) do
            if button.text ~= paste then table.insert(kept, button) end
        end
        if #kept > 0 then table.insert(out, kept) end
    end
    return out
end

local function wrapDialog()
    local InputDialog = require("ui/widget/inputdialog")
    if InputDialog.pockobook_plain_note then return end
    InputDialog.pockobook_plain_note = true

    local new = InputDialog.new
    InputDialog.new = function(class, o)
        if editing > 0 and type(o) == "table" then
            o.title = _("Note")
            o.description = nil
            o.add_scroll_buttons = false
            o.buttons = withoutPaste(o.buttons)
            -- For its init, below
            o.pockobook_note = true
        end
        return new(class, o)
    end

    local init = InputDialog.init
    InputDialog.init = function(dialog, ...)
        init(dialog, ...)
        if not dialog.pockobook_note or dialog.pockobook_shortened then return end
        dialog.pockobook_shortened = true
        local input = dialog._input_widget
        local line = input and input.getLineHeight and input:getLineHeight()
        -- Not a text box too short to lose a line
        if not (line and dialog.text_height and dialog.text_height > 4 * line) then return end
        dialog.text_height = dialog.text_height - GAP_LINES * line
        -- A height of its own from now on, kept when the keyboard is hidden or shown
        dialog.orig_text_height = dialog.text_height
        dialog.use_available_height = false
        -- The first build's text box and its keyboard, as KOReader's reinit lets go of them
        input:onCloseWidget()
        init(dialog, ...)
        -- The room now left above it and below, down to the keyboard: the same at its sides
        local frame = dialog.dialog_frame
        input = dialog._input_widget
        if not (frame and frame.getSize and input and input.getKeyboardDimen) then return end
        local keyboard = dialog.keyboard_visible and input:getKeyboardDimen().h or 0
        local gap = math.floor((Screen:getHeight() - keyboard - frame:getSize().h) / 2)
        local width = Screen:getWidth() - 2 * gap
        if gap <= 0 or not dialog.width or width <= dialog.width then return end
        dialog.width = width
        dialog.text_width = nil -- worked out from the width again
        input:onCloseWidget()
        init(dialog, ...)
    end
end

--- KOReader's note editor, from now on pared down, for this book.
function NotePlain.install(ui)
    local bookmark = ui.bookmark
    if not bookmark or bookmark.pockobook_plain_note then return end
    bookmark.pockobook_plain_note = true
    wrapDialog()
    local edit = bookmark.setBookmarkNote
    bookmark.setBookmarkNote = function(bm, ...)
        editing = editing + 1
        local ok, err = pcall(edit, bm, ...)
        editing = editing - 1
        if not ok then error(err, 0) end
    end
end

return NotePlain
