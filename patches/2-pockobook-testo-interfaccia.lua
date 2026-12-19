--[[--
PocKoBook: KOReader's interface text at the size of the plugin's.

Goes in koreader/patches/. KOReader runs it at each start, before the file manager or the
reader is built (priority 2, see frontend/userpatch.lua).

KOReader's menus and lists are mostly in "smallinfofont", size 22, which on the Era Lite
(1264 x 1680) is 47 pixels. The plugin's text ("body" in pockobook/theme.lua, 8.16 pt as the
firmware has it) is 39 pixels. SCALE brings the first to the second; every other interface
size shrinks by the same amount, so their proportions stay KOReader's.

Only fonts asked for by their interface names (Font.fontmap: "cfont", "smallinfofont"...)
are scaled. A font asked for by file, as the plugin, the book's status bar and the font
lists do, keeps the size it's given. The book's own text is never touched.

The font itself is left alone: KOReader's interface and the plugin both use Noto Sans
(the plugin takes the firmware's Roboto only with KOReader's "Enable system fonts" on).

To undo: delete this file and restart KOReader.
]]

local Font = require("ui/font")

-- 39 / 47. Nearer 1 for larger text; 1 is KOReader's own size.
local SCALE = 0.83

if not Font.pockobook_ui_scale then
    Font.pockobook_ui_scale = SCALE
    local getFace = Font.getFace
    Font.getFace = function(self, font, size, faceindex)
        local name = font or "cfont"
        if not self.fontmap[name] then
            return getFace(self, font, size, faceindex)
        end
        local asked = size or self.sizemap[name]
        local face = getFace(self, name, asked * SCALE, faceindex)
        -- Widgets derive other sizes from a face's orig_size: it stays the size asked for,
        -- or they'd be scaled twice
        if face then face.orig_size = asked end
        return face
    end
end
