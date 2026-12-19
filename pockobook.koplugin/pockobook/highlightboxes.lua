--[[--
PocKoBook: highlights drawn where their text is as soon as the page is laid out again.

After a turn of the screen (or a change of font, size, margins…) KOReader, with its
"partial renderings" on, lays out again only the chapter open, at once, then the whole book
in the background, and reloads it by itself after a few seconds (see rendericon.lua).
Meanwhile the page's highlights were drawn where they had been before: over other words,
until the reload (the user, 2026-12-10: a highlight in the wrong place for five to ten
seconds after each turn).

KOReader keeps each page's highlight boxes, by the page's number, so as not to work them
out at every drawing (ReaderView's highlight.page_boxes), and forgets them when the book
has been laid out in full (its onDocumentRerendered), not when a chapter alone has: the
boxes kept for the page's number were those of the old layout.

Here they are forgotten each time KOReader has laid a chapter out by itself. ReaderView
draws the page, asks ReaderRolling:handlePartialRerendering whether that happened, and only
then draws the highlights: that function is wrapped, for this book's reader alone, to empty
the boxes kept when the count of such layouts has grown. The boxes are then worked out
from the highlights' places in the text, as for a page not yet seen.
]]

local HighlightBoxes = {}

function HighlightBoxes.install(ui)
    local rolling, view = ui.rolling, ui.view
    if not (rolling and view) then return end -- a PDF or the like: nothing is laid out again
    if type(rolling.handlePartialRerendering) ~= "function" or type(view.resetHighlightBoxesCache) ~= "function" then
        return
    end
    local own = rolling.handlePartialRerendering
    rolling.handlePartialRerendering = function(this, ...)
        local before = this.nb_partial_rerenderings
        local repaint = own(this, ...)
        if this.nb_partial_rerenderings ~= before then view:resetHighlightBoxesCache() end
        return repaint
    end
end

return HighlightBoxes
