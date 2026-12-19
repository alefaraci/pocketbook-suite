--[[--
PocKoBook: the text the replay reads from the open book.

The replay asks an AI for a summary of what has been read, so this module takes the text
between a starting point and the current reading position, and trims it to a size the
request can carry. It reads from the document only: nothing is written, nothing is sent.

Reading needs a reflowable document (EPUB, FB2 and the like: the ones with ui.rolling); a
fixed-layout one (PDF, DjVu) gives "not_reflowable". The text comes from the document's own
text extraction, in a pcall: an error, or no text at all, gives "no_text".

ReplayText.cut keeps the last max_chars bytes, so the most recent reading is what survives
when the stretch is long. The cut falls after the first newline in the kept part's first
2000 bytes, so the text doesn't start in the middle of a line; failing that, at the start of
a UTF-8 character.

ReplayText.position gives where the reader is: the position to save, the page and the
percentage through the book.
]]

local ReplayText = {}

-- The least text worth summarising, in bytes: shorter, and the replay says so instead
ReplayText.MIN_CHARS = 2000

-- How far into the kept text the cut looks for a newline, in bytes
local NEWLINE_WINDOW = 2000

-- Keeps the last max_chars bytes of text. Returns the text and whether it was cut.
function ReplayText.cut(text, max_chars)
    if #text <= max_chars then
        return text, false
    end
    local start = #text - max_chars + 1
    local kept = text:sub(start)
    local newline = kept:sub(1, NEWLINE_WINDOW):find("\n", 1, true)
    if newline then
        return kept:sub(newline + 1), true
    end
    -- Not a continuation byte of a UTF-8 character: 0x80 to 0xBF
    while start <= #text do
        local byte = text:byte(start)
        if byte < 0x80 or byte > 0xBF then
            break
        end
        start = start + 1
    end
    return text:sub(start), true
end

-- The text from from_xpointer (or from the start of the book, when nil) up to to_xpointer
-- (or the current reading position, when nil). Returns the text, or nil and why
-- ("not_reflowable" or "no_text"). KOReader's extraction can take long on a long stretch
-- (52 s for 172,000 bytes on the reader): replayrun.lua calls it from a subprocess.
function ReplayText.read(ui, from_xpointer, to_xpointer)
    if not ui.rolling then
        return nil, "not_reflowable"
    end
    local ok, text = pcall(function()
        local doc = ui.document
        local from = from_xpointer or doc:getPageXPointer(1)
        return doc:getTextFromXPointers(from, to_xpointer or doc:getXPointer())
    end)
    if not ok or type(text) ~= "string" or text == "" then
        return nil, "no_text"
    end
    return text
end

-- The whole text from the start of the book up to xpointer (a replay's point), for counting
-- over it (replaymentions.lua); nil when it can't be read.
function ReplayText.readTo(ui, xpointer)
    if not ui.rolling or xpointer == nil then
        return nil
    end
    local ok, text = pcall(function()
        local doc = ui.document
        return doc:getTextFromXPointers(doc:getPageXPointer(1), xpointer)
    end)
    if ok and type(text) == "string" and text ~= "" then
        return text
    end
    return nil
end

-- Where the reader is now: { xpointer, page, pages, percent }, percent from 0 to 100
function ReplayText.position(ui)
    local doc = ui.document
    local page = doc:getCurrentPage()
    local pages = doc:getPageCount()
    return {
        xpointer = doc:getXPointer(),
        page = page,
        pages = pages,
        percent = pages > 0 and page / pages * 100 or 0,
    }
end

return ReplayText
