--[[--
The open book, as the firmware's screens name it.
]]

local Book = {}

--- The file's name, with its extension.
function Book.fileName(ui)
    local file = ui.document and ui.document.file or ""
    return file:match("([^/]+)$") or file
end

--- The book's title, as the firmware's reader shows it in its menu and its Contents
--- screen: the title from the book's metadata (or the one set in KOReader), and only
--- when it has none, the file's name with its extension.
function Book.title(ui)
    local title = ui.doc_props and ui.doc_props.title
    if title and title:match("%S") then return title end
    return Book.fileName(ui)
end

return Book
