--[[--
What's beneath an overlay, faded once and kept: the firmware's dialogs fade the page under
them. Lightening the screen again at every paint would fade it further, and is slow; so
the first paint lightens it and copies it off, and later paints copy that back.

Overlays keep one as self.fader: Overlay frees it when night mode changes, as the screen
beneath is then drawn again in the other colours.
]]

local Draw = require("pockobook/draw")

local Fade = {}
Fade.__index = Fade

--- A fade lightening by amount (0 to 1).
function Fade.new(amount)
    return setmetatable({ amount = amount }, Fade)
end

--- Fades area of bb but for keep (a rect, or nil), the first time; keeps cache (by default
--- area) as it then is, and copies it back on later paints.
function Fade:paint(bb, area, keep, cache)
    cache = cache or area
    if self.buf then
        Draw.copyRaw(bb, self.buf, cache.x, cache.y, 0, 0, cache.w, cache.h)
        return
    end
    local kept
    if keep then
        kept = Draw.buffer(keep.w, keep.h, bb)
        Draw.copyRaw(kept, bb, 0, 0, keep.x, keep.y, keep.w, keep.h)
    end
    Draw.lighten(bb, area.x, area.y, area.w, area.h, self.amount)
    if kept then
        Draw.copyRaw(bb, kept, keep.x, keep.y, 0, 0, keep.w, keep.h)
        kept:free()
    end
    self.buf = Draw.buffer(cache.w, cache.h, bb)
    Draw.copyRaw(self.buf, bb, 0, 0, cache.x, cache.y, cache.w, cache.h)
end

--- Lets the kept copy go: the next paint fades afresh.
function Fade:free()
    if self.buf then
        self.buf:free()
        self.buf = nil
    end
end

return Fade
