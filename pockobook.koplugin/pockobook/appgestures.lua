--[[--
Two of a book's gestures in the plugin's own apps Stats and Quotes (the user, 2026-12-17; the
app News has its own, newsscreen.lua):

- A drag up or down an edge of the page sets the warmth or the brightness, as in a book
  (lightdrag.lua). Which edge sets which is KOReader's gesture settings' (AppScreen.gestures),
  read when first needed and again after each return in front. One that starts above the
  page (the header, the status bar) isn't the light's, nor one on Quotes' text size panel.
- A diagonal swipe draws the whole screen again with a full refresh, and nothing else.

Any other gesture goes on to the screen's own ways; a list the diagonal swipe had begun to
drag is put back where it was (the screen's undoDrag, if it has lists). AppGestures.add is given a screen's class
once all its ways are written, and puts these before them.
]]

local AppScreen = require("pockobook/appscreen")
local LightDrag = require("pockobook/lightdrag")

local AppGestures = {}

local DIAGONAL = { northeast = true, northwest = true, southeast = true, southwest = true }
local NEEDED = { "pan", "pan_release", "swipe", "multiswipe" }

-- KOReader's gestures, where lightdrag.lua looks for them in a book
local function settings(screen)
    if not screen.light_book then
        screen.light_book = { gestures = { gestures = AppScreen.gestures() } }
    end
    return screen.light_book
end

local function onPanel(screen, pos)
    return screen.onSizePanel ~= nil and screen:onSizePanel(pos)
end

-- Whether a gesture that started at pos may be the light's. One that may not ends a drag
-- whose own end was lost
local function forLight(screen, pos)
    if pos and pos.y >= screen.body.y and not onPanel(screen, pos) then return true end
    LightDrag.cancel()
    return false
end

function AppGestures.add(Screen)
    -- The screen's own way for an event, its parents' included; taken if it has none
    local function own(name)
        local way = Screen[name]
        return way or function() return true end
    end

    local listen = Screen.listen
    function Screen:listen(gestures)
        local all, has = {}, {}
        for _i, list in ipairs{ gestures, NEEDED } do
            for _j, gesture in ipairs(list) do
                if not has[gesture] then
                    has[gesture] = true
                    all[#all + 1] = gesture
                end
            end
        end
        return listen(self, all)
    end

    local onPan = own("onPan")
    function Screen:onPan(arg, ges)
        if forLight(self, ges.start_pos) and LightDrag.onPan(settings(self), ges) then return true end
        return onPan(self, arg, ges)
    end

    local onPanRelease = own("onPanRelease")
    function Screen:onPanRelease(arg, ges)
        if LightDrag.onPanRelease(settings(self), ges) then return true end
        return onPanRelease(self, arg, ges)
    end

    function Screen:onMultiswipe(arg, ges)
        if forLight(self, ges.pos) and LightDrag.onSwipe(settings(self), ges) then return true end
        -- No screen has a way for these: one that went up and down a list ends its drag
        return onPanRelease(self, arg, ges)
    end

    local onSwipe = own("onSwipe")
    function Screen:onSwipe(arg, ges)
        if forLight(self, ges.pos) and LightDrag.onSwipe(settings(self), ges) then return true end
        if DIAGONAL[ges.direction] and not onPanel(self, ges.pos) then
            if self.undoDrag then self:undoDrag() end
            self:redraw(self.dimen, "full")
            return true
        end
        return onSwipe(self, arg, ges)
    end

    local onSuspend = own("onSuspend")
    function Screen:onSuspend()
        LightDrag.cancel()
        return onSuspend(self)
    end

    local onResume = own("onResume")
    function Screen:onResume()
        self.light_book = nil
        return onResume(self)
    end
end

return AppGestures
