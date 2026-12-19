--[[--
A row of the notes list, open (notes.lua keeps the list: its rows, filter, sizes, header
and actions). Closed, a row is the highlighted text on one line; open (the
`contents-notes-expanded` capture), its date is on that line, then the whole text follows,
then the comment, if any, in a rounded box with a pointer (the firmware's
common/Comment.qml).

`list` is the Notes list: its metrics (list.m) and text size (list:mainPt()).
]]

local TextBoxWidget = require("ui/widget/textboxwidget")
local Geom = require("ui/geometry")

local Annotations = require("pockobook/annotations")
local Icons = require("pockobook/icons")
local Theme = require("pockobook/theme")

local dp = Theme.dp
local fd = Theme.fromDesign

local NoteRows = {}

-- No more of a highlight's text than a line can show is made a line of: the whole of a
-- long one was measured and shaped at every drawing of its closed row
local LINE_BYTES = 400

--- The text on a closed row's line: the start of the highlighted text, its line breaks
--- made spaces. Made once for the row.
function NoteRows.line(row)
    if not row.line then
        local text = row.item.text or ""
        if #text > LINE_BYTES then
            -- Cut between two characters, not inside one of several bytes
            local n = LINE_BYTES
            while n > 0 and text:byte(n + 1) >= 128 and text:byte(n + 1) < 192 do n = n - 1 end
            text = text:sub(1, n)
        end
        row.line = text:gsub("%s+", " ")
    end
    return row.line
end

--- An open row's height, its line included. Makes the row's text boxes, kept until
--- NoteRows.free
function NoteRows.height(list, row)
    local m = list.m
    local w = m.col_r - m.type_x
    local h = m.header_h
    local face = Theme.facePoints(list:mainPt())
    if not row.text_box then
        -- (a kind may make its own in place of the text box, with the box's getSize, paintTo
        -- and free: the app Quotes' words, for their sentence)
        local make = row.kind and row.kind.box
        row.text_box = make and make(row.item, face, w, list:mainPt())
            or TextBoxWidget:new{ text = row.item.text or "", face = face, width = w }
    end
    h = h + row.text_box:getSize().h
    if Annotations.hasComment(row.item) then
        if not row.note_box then
            row.note_box = TextBoxWidget:new{ text = row.item.note, face = face, width = w - 2 * fd(22.5) }
        end
        -- dp(5.5) between, the pointer above the box, dp(10) + dp(12) around the text
        local pointer = Icons.widget("note_comment_pointer")
        h = h + dp(5.5) + (pointer and pointer:getSize().h or 0) + row.note_box:getSize().h + dp(22)
    end
    return h + dp(5.5) * 2
end

--- What's under an open row's line, the row at (x0, ry)
function NoteRows.paint(list, bb, row, x0, ry)
    local m = list.m
    local y = ry + m.header_h
    row.text_box:paintTo(bb, x0 + m.type_x, y)
    y = y + row.text_box:getSize().h
    if row.note_box then
        local pointer = Icons.widget("note_comment_pointer")
        local ph = pointer and pointer:getSize().h or 0
        y = y + dp(5.5) + ph
        local box = Geom:new{ x = x0 + m.type_x, y = y, w = m.col_r - m.type_x, h = row.note_box:getSize().h + dp(22) }
        -- Rounded unless it starts above the screen: the C corners take unsigned
        -- coordinates (and it's under the header there anyway)
        bb:paintBorder(box.x, box.y, box.w, box.h, Theme.line, Theme.BLACK, box.y >= 0 and math.floor(ph / 2) or 0)
        if pointer then pointer:paintTo(bb, box.x + dp(16), box.y - ph + Theme.line) end
        row.note_box:paintTo(bb, box.x + fd(22.5), box.y + dp(10))
    end
end

--- What NoteRows.height made for the row, and its line's widget (the list's, kept from one
--- drawing to the next)
function NoteRows.free(row)
    for _i, k in ipairs({ "text_box", "note_box", "line_widget" }) do
        if row[k] then row[k]:free() end
        row[k] = nil
    end
    row.line_drawn, row.line_face = nil, nil
end

return NoteRows
