--[[--
The changes the plugin makes to a note, and where a selection shows on the screen: through
KOReader's own calls (ReaderHighlight's deleteHighlight, ReaderAnnotation's
AnnotationsModified), so KOReader keeps its page number, PDF annotation and counts as it
does for its own. Nothing here draws or asks anything: the lists and dialogs that use it
are notes.lua, notekinds.lua and contents.lua, and selectionlite.lua for the selection.

Every change to a note ends in Annotations.changed, the page drawn again, so no caller
redraws after one.

`hl` is the reader's ReaderHighlight, `item` an entry of ui.annotation.annotations (its
position there changes as notes are added and moved: indexOf finds it again).
]]

local Event = require("ui/event")
local UIManager = require("ui/uimanager")

local Annotations = {}

-- The firmware's four marker colours (blue, pink, yellow, green on a colour screen), by
-- KOReader's names for its nearest colours: the comment dialog's and the notes filter's
Annotations.COLORS = { "blue", "purple", "yellow", "green" }

--- Whether a note has a comment: a note with something other than spaces (KOReader's own
--- note editor may leave one blank; setNote never does).
function Annotations.hasComment(item)
    return item ~= nil and item.note ~= nil and item.note:match("%S") ~= nil
end

--- Where a note is now in KOReader's list, or nil if it's gone
function Annotations.indexOf(hl, item)
    for i, a in ipairs(hl.ui.annotation.annotations) do
        if a == item then return i end
    end
end

--- Deletes a note, highlight and all, as KOReader's own delete does
function Annotations.delete(hl, item)
    local index = Annotations.indexOf(hl, item)
    if index then hl:deleteHighlight(index) end
end

-- Where on the screen ------------------------------------------------------------------------

--- Boxes on a page (page: in a paged document; nil in a flowing one) to the screen, those
--- in sight
function Annotations.screenBoxes(hl, boxes, page)
    local out = {}
    for _, box in ipairs(boxes or {}) do
        local r = hl.view:pageToScreenTransform(page, box)
        if r then table.insert(out, r) end
    end
    return out
end

--- The page a selection is on, in a paged document (pos0 a table); nil in a flowing one
function Annotations.selectionPage(sel)
    return sel.pos0 and type(sel.pos0) == "table" and sel.pos0.page or nil
end

-- Changes ---------------------------------------------------------------------------------

--- A page bookmark renamed (the bookmarks list's Rename): its text, marked edited as
--- KOReader marks a bookmark's text a reader has changed
function Annotations.renameBookmark(ui, item, text)
    item.text = text
    item.text_edited = true
    ui.annotation:onAnnotationsModified({ item })
end

--- A note changed: the page drawn again (its marks). Every change here ends in it;
--- KOReader's own deleteHighlight draws the page again itself.
function Annotations.changed(hl)
    UIManager:setDirty(hl.dialog, "ui")
end

--- A note's comment set (nil or blank: removed), as ReaderBookmark:setBookmarkNote's Save:
--- a highlight that gains or loses its comment is counted as KOReader counts it
function Annotations.setNote(hl, item, text)
    local ui = hl.ui
    if text and not text:match("%S") then text = nil end
    local before = ui.bookmark.getBookmarkType(item)
    item.note = text
    hl:writePdfAnnotation("content", item, text or "")
    local after = ui.bookmark.getBookmarkType(item)
    if before ~= after then
        local gained = before == "highlight"
        ui:handleEvent(Event:new("AnnotationsModified",
            { item, nb_highlights_added = gained and -1 or 1, nb_notes_added = gained and 1 or -1 }))
    else
        ui.annotation:onAnnotationsModified({ item })
    end
    Annotations.changed(hl)
end

--- A note's colour changed, as ReaderHighlight:editHighlightColor
function Annotations.recolor(hl, item, color)
    if item.color == color then return end
    hl:writePdfAnnotation("delete", item)
    item.color = color
    if hl.ui.paging then
        hl:writePdfAnnotation("save", item)
        if item.note then hl:writePdfAnnotation("content", item, item.note) end
    end
    Annotations.changed(hl)
    hl.ui:handleEvent(Event:new("AnnotationsModified", { item }))
end

return Annotations
