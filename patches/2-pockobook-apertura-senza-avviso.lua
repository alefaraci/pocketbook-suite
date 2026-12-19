--[[--
PocKoBook: no "Opening file '…'." in the middle of the screen while a book opens.

Goes in koreader/patches/. KOReader runs it at each start, before the file manager or the
reader is built (priority 2, see frontend/userpatch.lua): a plugin would be too late, as a
book opened from the PocketBook's home is opened as KOReader starts.

ReaderUI:showReaderCoroutine shows that message, then opens the book. Here the message
isn't shown at all, so nothing is drawn until the book is: what was on the screen (the
PocketBook's home, when the book is opened from there) stays, with the progress of a long
opening at the top left, which is the book's engine's and not this message.

A first version made the message invisible, as KOReader does when it reopens a book
"seamlessly": KOReader then refreshed the whole screen with nothing on it, and the home
went white.

The message is shown inside that function, with nothing to say so from outside: the
function is wrapped, and in place of the first widget it asks UIManager to show, which is
that message, a widget that draws nothing is shown, and closed once the book is open.

Why a widget at all, and not nothing: KOReader also reopens a book by itself (after the
screen is turned, or the font, margins or alignment change, it lays the whole book out
again in the background and then reloads it; and "Reload document", a link to another
book, the history). It closes the book first and opens it a moment later, in a task of its
own. Between the two the message was KOReader's only window: with none at all its main
loop takes KOReader for finished and quits ("UIManager: No dialogs left to show"). The
first version here showed nothing, and KOReader closed itself a few seconds after each such
change (found 2026-12-08, when the user turned the screen and it quit thirteen times in a
day). The stand-in keeps a window there exactly as the message did, invisible as KOReader's
own is when it reloads "seamlessly", so nothing under it is drawn again when it goes.

Without the message the progress bar was gone too. ReaderRolling:showEngineProgress draws
it with a "fast" refresh of its own strip (InkView's DynamicUpdate), and on the PocketBook
that showed nothing until KOReader had put something on the screen the ordinary way: the
message used to do that. So, while a book is being loaded (ReaderUI:doShowReader), a "fast"
refresh asked straight of the screen is done as an ordinary one of the same strip
(PartialUpdate), which is how the message's box was drawn over the home. UIManager's own
refreshes don't go through here: it keeps its own references to the screen's functions.

No flash of the screen as the book appears (2026-12-09, asked by the user): KOReader shows
a book it has just opened with a "full" refresh, which flashes the whole screen, and only a
book it reopens "seamlessly" without one. The firmware's own reader opens a book without a
flash. So the reader's window is shown the seamless way here too: where doShowReader asks
UIManager to show a full-screen window with a "full" refresh, a "ui" one is asked for.

To undo: delete this file and restart KOReader.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")

if not ReaderUI.pockobook_quiet_opening then
    ReaderUI.pockobook_quiet_opening = true
    local open = ReaderUI.showReaderCoroutine
    ReaderUI.showReaderCoroutine = function(self, ...)
        local show = UIManager.show
        local stand_in
        UIManager.show = function(manager)
            UIManager.show = show -- only this one: the message
            -- In the message's place, a window that draws nothing (see above): no size,
            -- and invisible, so closing it has nothing under it drawn again
            stand_in = Widget:new{
                name = "pockobook_opening",
                invisible = true,
                dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 },
            }
            return show(manager, stand_in)
        end
        local ok, err = pcall(open, self, ...)
        UIManager.show = show
        if stand_in then
            -- Asked after the opening is (which KOReader asks for in a task of its own, in
            -- the function just called): it goes once the book's window is there
            UIManager:nextTick(function() UIManager:close(stand_in) end)
        end
        if not ok then error(err, 0) end
    end

    local load = ReaderUI.doShowReader
    ReaderUI.doShowReader = function(self, ...)
        local Screen = Device.screen
        local own = rawget(Screen, "refreshFast") -- normally nil: it's inherited
        Screen.refreshFast = function(screen, x, y, w, h, d)
            return screen:refreshUI(x, y, w, h, d)
        end
        -- And the book's first page comes without the screen's flash (see the top)
        local show = UIManager.show
        UIManager.show = function(manager, widget, refreshtype, ...)
            if refreshtype == "full" and widget and widget.covers_fullscreen then
                refreshtype = "ui"
                manager:avoidFlashOnNextRepaint()
            end
            return show(manager, widget, refreshtype, ...)
        end
        -- The trace is taken here, as the caller prints the error with its own, shorter one.
        local ok, err = xpcall(load, debug.traceback, self, ...)
        UIManager.show = show
        Screen.refreshFast = own
        if not ok then error(err, 0) end
    end
end
