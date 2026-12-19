--[[--
The kinds of note in the notes list (notes.lua), and what each shows and offers there: a
highlight with a comment (the firmware's comment), and a highlight alone (its marker). A
page bookmark is no note.

A kind has:
- is(item): whether a note is of it (tried in KINDS' order: the first that matches);
- list_icon: its icon in the list;
- group: its group in the list's filter;
- menu: its own items in a row's long-press menu, each `{ text, icon, action(hl, item,
  args) }`; the menu then ends with Delete note (Notes:rowChoices). args.on_done() is
  called once the note has changed.

`hl` is the reader's ReaderHighlight, `item` an entry of ui.annotation.annotations.
]]

local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local Annotations = require("pockobook/annotations")
local CommentDialog = require("pockobook/commentdialog")
local PbMessage = require("pockobook/pbmessage")

local hasComment = Annotations.hasComment

local NoteKinds = {}

-- A change made (the page redrawn by the change itself: Annotations.changed): whoever
-- asked is told
local function done(args)
    if args and args.on_done then args.on_done() end
end

-- The comment dialog on a note (commentdialog.lua): its comment added, or edited with its
-- colour (then with DELETE). Saved as the highlight's note, the highlight staying without it
local function editComment(hl, item, args)
    CommentDialog:new{
        text = hasComment(item) and item.note or nil,
        highlighted_text = item.text,
        color = item.color,
        colors = Annotations.COLORS,
        paint_color = function(name) return hl:getHighlightColor(name) end,
        -- The dialog saves only a comment with text: an empty one is DELETE's
        on_save = function(text, color)
            Annotations.recolor(hl, item, color)
            Annotations.setNote(hl, item, text)
            done(args)
        end,
        on_delete = function()
            Annotations.setNote(hl, item, nil)
            done(args)
        end,
    }:show()
end

local function deleteComment(hl, item, args)
    Annotations.setNote(hl, item, nil)
    done(args)
end

local KINDS = {
    -- A highlight with a comment: Edit and Delete comment
    {
        is = function(item) return item.drawer ~= nil and hasComment(item) end,
        list_icon = "note_comment",
        group = "comment",
        menu = {
            { text = _("Edit comment"), icon = "edit_comment", action = editComment },
            { text = _("Delete comment"), icon = "reader_delete_comment", action = deleteComment },
        },
    },
    -- A highlight alone: Add comment
    {
        is = function(item) return item.drawer ~= nil end,
        list_icon = "note_highlight",
        group = "highlight",
        menu = {
            { text = _("Add comment"), icon = "comment", action = editComment },
        },
    },
}

--- A note's kind, or nil for a page bookmark
function NoteKinds.of(item)
    if not item then return nil end
    for _i, kind in ipairs(KINDS) do
        if kind.is(item) then return kind end
    end
end

--- Delete note, as the firmware's menus give it: asked first, "Delete note, are you
--- sure?" CANCEL | OK; then the note deleted, highlight and all, and args.on_done
function NoteKinds.askDelete(hl, item, args)
    PbMessage.question{
        text = _("Delete this note?"),
        no_text = _("Cancel"), yes_text = _("OK"),
        on_yes = function()
            Annotations.delete(hl, item)
            done(args)
        end,
    }
end

return NoteKinds
