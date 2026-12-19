--[[--
PocKoBook: the line at the bottom of the page, in place of what KOReader's status bar
draws: a plain black bar along the screen's bottom edge, as long as the chapter is read,
and over it, small and bold, the chapter in the middle and at the right the page in the
chapter and how much of the book is read:

                         48.                          16/27  65%
    ████████████████████████████████████

(The user's, 2026-12-08, after a photo of another reader's.)

The status bar stays KOReader's own (ReaderFooter), and only what it draws is changed, so
all the rest is as it was: the room it takes under the text (the page's bottom margin grows
by its height), its redrawing as the page turns, a tap at the bottom to hide it and show it
again, its place under KOReader's other screens. KOReader builds what it draws in
updateFooterContainer: a frame with the items' text and its progress bar, held at the
bottom of the screen. This book's status bar gets an updateFooterContainer of its own, which
lets KOReader build its own and then puts another frame in its place, with the one widget
here in it and nothing under it, so the bar is on the screen's edge. KOReader's text and
bar are still made and kept up, unseen: its other functions reach for them.

What's shown is read as it's drawn: the chapter's title from the book's contents (cut short
with "…" if it would reach the numbers), the page among the chapter's and the book's
percentage as KOReader's own items count them. A book without contents has the page among
the book's. The bar is the chapter's (BAR_OF), as in the photo, not the book's, which the
percentage beside it gives. The text is bold, at the status bar's size as set in KOReader's
menu, and in the font the plugin's own screens and the PocketBook's are in (theme.lua's:
the firmware's Roboto Bold, or Noto Sans Bold where KOReader can't load that); if that
font can't be made, in the status bar's font from KOReader's menu, thickened. (A try of the
user's, 2026-12-08.)

A tap at the bottom of the page, which in KOReader goes from one item to the next and then
to none, hides the line or shows it: there's only the one thing to show. If KOReader's
status bar is switched off altogether (its menu's "Disable status bar"), there's none here
either.

The status bar is the book's own (ReaderView makes one for each): nothing of KOReader's is
changed past this book.

The line says nothing of the light, so this status bar no longer draws itself again when
the light changes: KOReader's does, for its light items, and with the light's box up
(lightdrag.lua) that was the whole page drawn again at each step of a drag.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Theme = require("pockobook/theme")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")
local logger = require("logger")
local Screen = Device.screen

local BottomBar = {}

-- What the bar is the progress of: "chapter" or "book"
BottomBar.BAR_OF = "chapter"
-- Sizes, before the screen's scaling: the bar's thickness, the room over the text and
-- between it and the bar, and at the text's sides
BottomBar.BAR = 6
BottomBar.OVER = 2
BottomBar.GAP = 2
BottomBar.SIDE = 10
-- Between the pages and the percentage
local BETWEEN = "  "

--- What the line says for the status bar's page: the chapter's title (or ""), the page in
--- the chapter and the chapter's pages, the book's percentage as text, and the bar's
--- fraction, 0 to 1. Nothing before the first page is known.
function BottomBar.info(footer)
    local page = footer.pageno
    if type(page) ~= "number" then return nil end
    local toc = footer.ui.toc
    local title = toc and toc:getTocTitleByPage(page) or ""
    local done = toc and toc:getChapterPagesDone(page)
    local current = done and (done + 1) or page
    local total = toc and toc:getChapterPageCount(page) or footer.pages
    if type(total) ~= "number" or total < 1 then total = math.max(1, current) end
    local book = type(footer.pages) == "number" and footer.pages > 0 and footer:getBookProgress() or 0
    book = math.max(0, math.min(1, book))
    local fraction = BottomBar.BAR_OF == "book" and book or math.max(0, math.min(1, current / total))
    return title or "", current, total, string.format("%.0f%%", book * 100), fraction
end

local Bar = Widget:extend{
    footer = nil,
}

-- The face the line is in, and whether KOReader is to thicken it: the plugin's bold font at
-- the status bar's size, which is bold as it is, or the status bar's own, thickened
function Bar:face()
    local footer = self.footer
    local size = footer.settings and footer.settings.text_font_size
    if self.ui_face == nil or self.ui_face_size ~= size then
        local ok, face = pcall(function() return Font:getFace(Theme.font_bold, size) end)
        self.ui_face, self.ui_face_size = ok and face or false, size
    end
    if self.ui_face then return self.ui_face, false end
    return footer.footer_text_face, true
end

-- A line of the text
function Bar:text(text, max_width)
    local face, bold = self:face()
    return TextWidget:new{ text = text, face = face, bold = bold, max_width = max_width }
end

function Bar:getSize()
    local face = self:face()
    if self.line_face ~= face then
        local probe = self:text("0")
        self.line_h = probe:getSize().h
        probe:free()
        self.line_face = face
    end
    return Geom:new{
        w = Screen:getWidth(),
        h = Screen:scaleBySize(BottomBar.OVER) + self.line_h + Screen:scaleBySize(BottomBar.GAP)
            + Screen:scaleBySize(BottomBar.BAR),
    }
end

function Bar:paintTo(bb, x, y)
    local size = self:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
    bb:paintRect(x, y, size.w, size.h, Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        local title, current, total, percent, fraction = BottomBar.info(self.footer)
        if not title then return end
        local side = Screen:scaleBySize(BottomBar.SIDE)
        local text_y = y + Screen:scaleBySize(BottomBar.OVER)
        -- At the right, the page in the chapter and the book's percentage
        local right = self:text(current .. "/" .. total .. BETWEEN .. percent, size.w - 2 * side)
        local right_w = right:getSize().w
        right:paintTo(bb, x + size.w - side - right_w, text_y)
        right:free()
        -- In the middle of the screen, the chapter, as wide as leaves it clear of the numbers
        if title ~= "" then
            local room = size.w - 2 * (right_w + 2 * side)
            if room > 0 then
                local middle = self:text(title, room)
                middle:paintTo(bb, x + math.floor((size.w - middle:getSize().w) / 2), text_y)
                middle:free()
            end
        end
        -- Along the bottom edge, the bar
        local bar_h = Screen:scaleBySize(BottomBar.BAR)
        local bar_w = math.floor(size.w * fraction + 0.5)
        if bar_w > 0 then bb:paintRect(x, y + size.h - bar_h, bar_w, bar_h, Blitbuffer.COLOR_BLACK) end
    end)
    if not ok and not self.failed then
        self.failed = true -- said once
        logger.warn("PocKoBook: the bottom line wasn't drawn:", err)
    end
end

--- This book's status bar (ui.view.footer) made to draw the line here, now and after.
function BottomBar.install(footer)
    if type(footer) ~= "table" or type(footer.updateFooterContainer) ~= "function" then return end
    if rawget(footer, "pockobook_bottom_bar") then return end -- done for this book
    -- Switched off altogether in KOReader's menu: it has made nothing to draw in
    if not (footer.footer_content and footer.footer_positioner and footer.footer_text_face) then return end
    footer.pockobook_bottom_bar = true

    local bar = Bar:new{ footer = footer }
    local build = footer.updateFooterContainer -- KOReader's, its class's
    footer.updateFooterContainer = function(self, ...)
        build(self, ...)
        -- KOReader's frame, with its text and bar, left out of what's drawn: ours in its
        -- place, held at the bottom of the screen as that was, with nothing under it
        self.footer_content = FrameContainer:new{
            bar,
            background = Blitbuffer.COLOR_WHITE,
            bordersize = 0,
            padding = 0,
        }
        self.footer_positioner[1] = self.footer_content
    end

    -- A tap hides the line or shows it again (KOReader's goes through its items first)
    footer.onToggleFooterMode = function(self)
        if self.mode ~= self.mode_list.off then
            self.mode = self.mode_list.off
        else
            self.mode = self.mode_list.page_progress
        end
        self:applyFooterMode()
        G_reader_settings:saveSetting("reader_footer_mode", self.mode)
        self:onUpdateFooter(true)
        self:rescheduleFooterAutoRefreshIfNeeded()
        return true
    end

    -- Nothing here changes with the light (see the top)
    footer.onFrontlightStateChanged = function() end

    footer:updateFooterContainer()
    footer:resetLayout(true)
end

return BottomBar
