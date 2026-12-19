--[[--
PocKoBook: no icon at the top left of the page while KOReader lays a book out again.

After a change to the text's look (font, size, alignment…) KOReader, with its "partial
renderings" on, lays out again only the chapter open, at once; then the whole book in the
background, and reloads it by itself after a moment's rest. All the while an icon at the
top left of the page says where it has got to: a sheet with a cog, then others
(ReaderFlipping's rolling_rendering_state_icons).

Here the icons are taken away and nothing else: the changes are as quick, and KOReader
puts the book right in the background as before. Until it has, page numbers and the
contents may be off, as KOReader warns in that setting's help, with no icon now to say so.

ReaderFlipping looks its icon up, by the state's name, in a table of its class, and draws
nothing for a state with none: the table is emptied. Its other icons (the selection
mode's, the long press's, a PDF's page flipping) aren't in it and stay. The class is
KOReader's own: emptied once, the table stays so until KOReader restarts.
]]

local RenderIcon = {}

function RenderIcon.install()
    local ReaderFlipping = require("apps/reader/modules/readerflipping")
    if type(ReaderFlipping.rolling_rendering_state_icons) == "table" then
        ReaderFlipping.rolling_rendering_state_icons = {}
    end
end

return RenderIcon
