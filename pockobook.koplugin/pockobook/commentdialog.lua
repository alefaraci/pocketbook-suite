--[[--
The firmware's comment dialog (reader-qml/notes/NotesViewComment.qml, the
`stock-comment-view` capture), from the notes list's Add comment and Edit comment
(notekinds.lua): over the page faded (#80FFFFFF), above the keyboard, a frame dp(459) wide
with the firmware's dialog border (dp(4.32), rounded):

- dp(20) down, "Comments" in BodySBold dp(22) in, × dp(13) from the right; a line dp(13)
  in from either side, after two line heights;
- dp(13) down, a box dp(25.6) in from either side, a 1 px border, dp(197) high, the text
  BodyL with separatorSideOffset (dp(18)) around it;
- on colour screens, dp(13) down, the four highlight colours (ColorPalette.qml, as the
  selection popup's), the highlight's ringed; after them (the plugin's own) ···, KOReader's
  extras from its note editor and text box in the firmware's popup menu: paste the
  highlighted text, paste, copy all, delete all, undo the last deletion;
- dp(13) down, the buttons across the bottom, dp(55.5) high, in Heading5 (8.16 pt,
  capitals), split by a line: CANCEL | SAVE for a new comment, DELETE | SAVE for one being
  edited. SAVE is grey until the text or colour is changed, and while there's no text.

Its frame's bottom is dp(20) above the keyboard (frame_keyboard_offset).

In landscape, as the QML has it: the frame dp(669) wide and dp(8) above the keyboard; the
box dp(105) high, and taller by the firmware keyboard's suggestions strip, left out of the
plugin's, the text dp(13.3) in at the sides and dp(14.4) at the top and bottom; the colours
a 2 x 2 grid to the box's right, dp(25.6) from the frame's edge and centred on the box,
which ends where they begin. ··· sits between the box and the colours, centred on the box.
A tap beside it does nothing; × closes it as CANCEL does.

The keyboard is KOReader's, drawn as the firmware's (keyboard.lua).

A text given to start with is a comment being edited (DELETE | SAVE); none, a new one
(CANCEL | SAVE).
]]

local Device = require("device")
local Geom = require("ui/geometry")
local InputText = require("ui/widget/inputtext")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local Choice = require("pockobook/choice")
local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Keyboard = require("pockobook/keyboard")
local Overlay = require("pockobook/overlay")
local PbMessage = require("pockobook/pbmessage")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local CommentDialog = Overlay:extend{
    name = "pockobook_comment_dialog",
    -- Gets taps beside the keyboard, as KOReader's input dialogs do
    is_always_active = true,
    -- The text so far
    text = "",
    -- The highlight colours, by KOReader's names, the one chosen, and how to paint one
    colors = nil,
    color = nil,
    paint_color = nil,
    -- The highlighted text, for ···'s "Paste highlighted text"
    highlighted_text = nil,
    -- Called with the text and the colour chosen
    on_save = nil,
    -- Called for DELETE
    on_delete = nil,
    -- Called for CANCEL, ×, or Back
    on_cancel = nil,
}

function CommentDialog:init()
    -- Edited: an existing text (DELETE in place of CANCEL)
    self.editing = (self.text or "") ~= ""
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self:listen{ "tap", "pan", "pan_release", "hold_pan", "hold_release" }
    self:keys{ Close = "Back" }
    local landscape = sw > sh
    self.landscape = landscape
    self.border = dp(4.32)
    self.fw = math.min(sw - dp(16), landscape and dp(669) or dp(459))
    self.box_x = dp(25.6)
    self.show_colors = Device:hasColorScreen() and self.colors ~= nil
    -- The colours' cells (ColorPalette.qml): a row of them, or 2 x 2 in landscape
    local btn = dp(50.13)
    self.cell_w, self.cell_h = btn + 2 * dp(10.66), btn + 2 * dp(8.53)
    self.more = Icons.size("more")
    self.more_gap = dp(10.66)
    if landscape then
        -- The box ends where ··· and the colours begin
        local right = self.box_x + self.more_gap + self.more.w
        if self.show_colors then right = right + 2 * math.floor(self.cell_w) end
        self.box_w = self.fw - self.box_x - right
        -- The firmware's, and the height of its keyboard's suggestions strip, which the
        -- plugin's keyboard leaves out: the frame's top stays where the firmware's is
        self.box_h = dp(105) + dp(Keyboard.STRIP)
        self.keyboard_gap = dp(8)
    else
        self.box_w = self.fw - 2 * self.box_x
        self.box_h = dp(197)
        self.keyboard_gap = dp(20)
    end
    self.initial_text, self.initial_color = self.text or "", self.color
    -- The text's padding: separatorSideOffset; in landscape dp(13.3) at the sides and
    -- dp(14.4) above and below. InputText takes one padding, the sides'; the text is moved
    -- down by the difference (pad_shift)
    local pad = landscape and dp(13.3) or dp(18)
    local pad_v = landscape and dp(14.4) or pad
    self.pad_shift = pad_v - pad
    self.input = InputText:new{
        text = self.text or "",
        face = Theme.face("body_large"),
        -- The text's own size: InputText puts its padding outside it. Longer text scrolls
        -- in the box by line; its scroll bar is the firmware's (below). A drag scrolls it
        -- here (onPan): KOReader's own pan scrolling waits for the finger to lift, and only
        -- inside the text
        width = self.box_w - 2 - 2 * pad,
        height = self.box_h - 2 - 2 * pad_v,
        padding = pad,
        bordersize = 0, margin = 0,
        focused = true,
        scroll = true,
        allow_newline = true,
        parent = self,
        edit_callback = function() self:changed() end,
        scroll_callback = function() self:scrolled() end,
    }
    self[1] = self.input
    self:delayClipboard()
    self:layout()
end

-- Laid out from the frame's top, then placed above the keyboard
function CommentDialog:layout()
    local close = Icons.size("close")
    local y = dp(20)
    self.close_rel = Geom:new{ x = self.fw - dp(13) - close.w, y = y, w = close.w, h = close.h }
    self.title_rel = Geom:new{ x = dp(22), y = y, w = self.close_rel.x - dp(22), h = close.h }
    y = y + close.h + 2 -- 2 * minimalLineHeight, in pixels
    self.line_y = y
    y = y + 1 + dp(13)
    self.box_rel = Geom:new{ x = self.box_x, y = y, w = self.box_w, h = self.box_h }
    local cell_w, cell_h, more, gap = self.cell_w, self.cell_h, self.more, self.more_gap
    local n = self.show_colors and #self.colors or 0
    self.cells = nil
    if self.landscape then
        -- ··· and the 2 x 2 colours to the box's right, centred on it (the grid is taller
        -- than the box, as in the firmware)
        local box = self.box_rel
        local mid = box.y + math.floor(box.h / 2)
        self.more_rel = Geom:new{ x = box.x + box.w + gap, y = mid - math.floor(more.h / 2), w = more.w, h = more.h }
        if n > 0 then
            local gx = self.fw - self.box_x - 2 * math.floor(cell_w)
            local gy = mid - math.floor(cell_h)
            self.cells = {}
            for i, name in ipairs(self.colors) do
                local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
                self.cells[i] = { name = name, rel = Geom:new{ x = gx + col * math.floor(cell_w), y = gy + row * math.floor(cell_h), w = math.floor(cell_w), h = math.floor(cell_h) } }
            end
        end
        y = y + self.box_h + dp(13)
    else
        -- The colours (on colour screens) and ···, centred together on one row
        y = y + self.box_h + dp(13)
        local row_w = n * cell_w + (n > 0 and gap or 0) + more.w
        local x0 = math.floor((self.fw - row_w) / 2)
        if n > 0 then
            self.cells = {}
            for i, name in ipairs(self.colors) do
                self.cells[i] = { name = name, rel = Geom:new{ x = x0 + math.floor((i - 1) * cell_w), y = y, w = math.floor(cell_w), h = math.floor(cell_h) } }
            end
        end
        self.more_rel = Geom:new{ x = math.floor(x0 + n * cell_w + (n > 0 and gap or 0)),
            y = y + math.floor((cell_h - more.h) / 2), w = more.w, h = more.h }
        y = y + math.floor(cell_h) + dp(13)
    end
    local bw = self.fw - 2 * self.border
    local half = math.floor(bw / 2 + 0.5)
    self.left_rel = Geom:new{ x = self.border, y = y, w = half, h = dp(55.5) }
    self.right_rel = Geom:new{ x = self.border + half, y = y, w = bw - half, h = dp(55.5) }
    y = y + dp(55.5) + self.border
    self.fh = y - 1
    self:place()
end

function CommentDialog:place()
    local kb = self.input:getKeyboardDimen()
    local kb_top = (kb and kb.h > 0) and (self.dimen.h - kb.h) or self.dimen.h
    local fy = math.max(dp(8), kb_top - self.keyboard_gap - self.fh)
    self.frame = Geom:new{ x = math.floor((self.dimen.w - self.fw) / 2), y = fy, w = self.fw, h = self.fh }
    local b = self:abs(self.box_rel)
    self.input_pos = { x = b.x + 1, y = b.y + 1 + self.pad_shift }
    self.input.dimen = Geom:new{ x = b.x + 1, y = b.y + 1, w = self.box_w - 2, h = self.box_h - 2 }
end

function CommentDialog:abs(r)
    return Geom:new{ x = self.frame.x + r.x, y = self.frame.y + r.y, w = r.w, h = r.h }
end

-- Where the text's scroll bar runs: inside the box's 1 px border, at its right, with the
-- same gap above its bottom border as below its top (dp(2.16)): ending on the border, the
-- bar looked tight against it on the device
function CommentDialog:barTrack()
    local b = self:abs(self.box_rel)
    local w = dp(4.31)
    local top = b.y + 1 + dp(2.16)
    local bottom = b.y + b.h - 1 - dp(2.16)
    return Geom:new{ x = b.x + b.w - 1 - 2 * w, y = top, w = w, h = bottom - top }
end

-- The text scrolled: KOReader refreshes its own scroll bar's column, so the bar's track at
-- the box's edge is refreshed here too
function CommentDialog:scrolled()
    if not self.frame then return end
    local track = self:barTrack()
    UIManager:setDirty(self, function() return "ui", track end)
end

function CommentDialog:canSave()
    local text = self.input:getText() or ""
    if not text:match("%S") then return false end
    return text ~= self.initial_text or self.color ~= self.initial_color
end

function CommentDialog:changed()
    if not self.frame then return end -- the text box's first call, before it's laid out
    local r = self:abs(self.right_rel)
    UIManager:setDirty(self, function() return "ui", r end)
end

function CommentDialog:paintButton(bb, rel, text, enabled, pressed)
    local r = self:abs(rel)
    if pressed then Draw.fill(bb, r.x, r.y, r.w, r.h, Theme.BLACK) end
    local color = pressed and Theme.WHITE or (enabled and Theme.BLACK or Theme.GREY)
    Draw.text(bb, text:upper(), Theme.facePoints(8.16), r, nil, color)
end

function CommentDialog:paintTo(bb)
    if not self.faded then
        Draw.lighten(bb, 0, 0, self.dimen.w, self.dimen.h, 0.5)
        self.faded = true
    end
    local f = self.frame
    local border = self.border
    Draw.dialogFrame(bb, f, border)
    Draw.text(bb, _("Comments"), Theme.face("body_small", true), self:abs(self.title_rel), "left")
    Draw.icon(bb, self.pressed == "close" and "close_inv" or "close", self:abs(self.close_rel))
    Draw.fill(bb, f.x + dp(13), f.y + self.line_y, f.w - 2 * dp(13), 1, Theme.BLACK)
    local b = self:abs(self.box_rel)
    -- KOReader's scroll bar (a framed box) gives way to the firmware's: a thin black bar,
    -- its length the share of the text in sight, as the lists' (dragscroll.lua). Placed as
    -- ScrollBar.qml places it on the text: dp(4.31) wide, dp(4.31) in from the box's right
    -- edge, from dp(2.16) below its top to as far above its bottom (barTrack), not in
    -- KOReader's column inside the text's padding. scrolled() refreshes it there
    local tw = self.input.text_widget
    local sb = tw and tw.v_scroll_bar
    local overflow = sb and sb.enable
    if sb then sb.enable = false end
    self.input:paintTo(bb, self.input_pos.x, self.input_pos.y)
    if sb then sb.enable = overflow end
    bb:paintBorder(b.x, b.y, b.w, b.h, 1, Theme.BLACK)
    if overflow and tw.text_widget and tw.text_widget.getVisibleHeightRatios then
        -- Scrolled to a last page that's only partly filled, KOReader's share in sight runs
        -- past the text's end (high > 1: a page of lines from the top one), which put the
        -- bar below the box on the device. Capped at the end, and the bar kept in its track
        local low, high = tw.text_widget:getVisibleHeightRatios()
        high = math.min(1, high)
        local track = self:barTrack()
        local bar_h = math.min(track.h, math.max(dp(25), math.floor(track.h * (high - low))))
        local at = 1 - (high - low) > 0 and math.min(1, math.max(0, low / (1 - (high - low)))) or 0
        local bar_y = track.y + math.floor((track.h - bar_h) * at)
        Draw.roundedRect(bb, track.x, bar_y, track.w, bar_h, Theme.BLACK, math.floor(track.w / 2))
    end
    -- The colours, the chosen one ringed
    for _, c in ipairs(self.cells or {}) do
        Draw.swatch(bb, self:abs(c.rel), self.paint_color(c.name), c.name == self.color)
    end
    Draw.icon(bb, self.pressed == "more" and "more_inv" or "more", self:abs(self.more_rel))
    -- The buttons, under a line and split by one
    local l = self:abs(self.left_rel)
    Draw.fill(bb, f.x + border, l.y, f.w - 2 * border, 1, Theme.BLACK)
    self:paintButton(bb, self.left_rel, self.editing and _("Delete") or _("Cancel"), true, self.pressed == "left")
    self:paintButton(bb, self.right_rel, _("Save"), self:canSave(), self.pressed == "right")
    local rr = self:abs(self.right_rel)
    Draw.fill(bb, rr.x, rr.y, 1, rr.h, Theme.BLACK)
end

function CommentDialog:show()
    UIManager:show(self)
    self.input:onShowKeyboard()
    -- The keyboard is up: placed above it
    self:place()
    UIManager:setDirty(self, "ui")
end

function CommentDialog:close()
    if self.closed then return end
    self.closed = true
    self:cancelClipboard()
    self.input:onCloseKeyboard()
    UIManager:close(self, "ui")
    -- The page under the fade
    UIManager:setDirty(nil, "ui")
end

function CommentDialog:onClose()
    self:close()
    if self.on_cancel then self.on_cancel() end
    return true
end

function CommentDialog:onTap(_, ges)
    local pos = ges.pos
    local close = self:abs(self.close_rel)
    if pos:intersectWith(Geom:new{ x = close.x - dp(10), y = close.y - dp(10), w = close.w + dp(20), h = close.h + dp(20) }) then
        return self:press("close", close, function() self:onClose() end)
    end
    local left, right = self:abs(self.left_rel), self:abs(self.right_rel)
    if pos:intersectWith(left) then
        return self:press("left", left, function()
            if self.editing then
                self:close()
                if self.on_delete then self.on_delete() end
            else
                self:onClose()
            end
        end)
    end
    if pos:intersectWith(right) then
        if not self:canSave() then return true end
        return self:press("right", right, function()
            local text = self.input:getText()
            self:close()
            self.on_save(text, self.color)
        end)
    end
    local more = self:abs(self.more_rel)
    if pos:intersectWith(Geom:new{ x = more.x - dp(10), y = more.y - dp(10), w = more.w + dp(20), h = more.h + dp(20) }) then
        return self:press("more", more, function()
            UIManager:setDirty(self, function() return "ui", more end)
            self:showMore()
        end)
    end
    for _, c in ipairs(self.cells or {}) do
        if pos:intersectWith(self:abs(c.rel)) then
            self.color = c.name
            UIManager:setDirty(self, function() return "ui", self.frame end)
            return true
        end
    end
    -- Anywhere else, beside it too, does nothing (its MouseArea fills the screen)
    return true
end

-- ···: KOReader's extras, as the firmware's popup menu
function CommentDialog:showMore()
    local input = self.input
    local items = {}
    local function add(text, action) table.insert(items, { text = text, callback = action }) end
    if self.highlighted_text and self.highlighted_text ~= "" then
        add(_("Paste highlighted text"), function() input:addChars(self.highlighted_text) end)
    end
    if Device:hasClipboard() then
        add(_("Paste"), function()
            local text = Device.input.getClipboardText()
            if text and text ~= "" then input:addChars(text) end
        end)
        add(_("Copy all"), function()
            Device.input.setClipboardText(input:getText() or "")
            PbMessage.info{ text = _("All text copied to clipboard."), icon = "done" }
        end)
    end
    add(_("Delete all"), function() input:delAll() end)
    add(_("Undo last deletion"), function() input:undoLastDeletion() end)
    Choice:new{
        -- Above KOReader's keyboard, itself modal, which would otherwise take its taps
        modal = true,
        choices = items,
        plain = true,
        area = Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.dimen.h },
        center = self.frame,
    }:show()
end

-- KOReader's text box opens its clipboard menu as soon as a press becomes a hold, which a
-- press to scroll can, waiting a moment too long. Here it waits CLIPBOARD_DELAY more, and
-- doesn't open if the finger moves (then it scrolls: onHoldPan) or lifts first
local CLIPBOARD_DELAY = 0.6

function CommentDialog:delayClipboard()
    local input = self.input
    local own_hold, own_release = input.onHoldTextBox, input.onHoldReleaseTextBox
    input.onHoldTextBox = function(it, arg, ges)
        self:cancelClipboard()
        self.clipboard_later = function()
            self.clipboard_later = nil
            own_hold(it, arg, ges)
        end
        UIManager:scheduleIn(CLIPBOARD_DELAY, self.clipboard_later)
        return true
    end
    input.onHoldReleaseTextBox = function(it, arg, ges)
        if self:cancelClipboard() then return true end
        return own_release(it, arg, ges)
    end
end

-- Returns true if the menu was still to open
function CommentDialog:cancelClipboard()
    if not self.clipboard_later then return false end
    UIManager:unschedule(self.clipboard_later)
    self.clipboard_later = nil
    return true
end

-- A finger held, then moved: a drag, not the clipboard menu
function CommentDialog:onHoldPan(arg, ges)
    self:cancelClipboard()
    return self:onPan(arg, ges)
end

function CommentDialog:onHoldRelease()
    self:cancelClipboard()
    self.panning = nil
    return true
end

-- A drag that starts in the box scrolls the text with the finger, a line at a time
function CommentDialog:onPan(_, ges)
    local tw = self.input.text_widget
    if not (tw and tw.text_widget and tw.text_widget.scrollLines) then return true end
    local p = ges.start_pos or ges.pos
    -- Another drag than the one being followed, whose end never came (it ended as a swipe)
    if self.panning and (self.panning.x ~= p.x or self.panning.y ~= p.y) then self.panning = nil end
    if not self.panning then
        local b = self:abs(self.box_rel)
        if not (p.x >= b.x and p.x < b.x + b.w and p.y >= b.y and p.y < b.y + b.h) then return true end
        self.panning = { applied = 0, x = p.x, y = p.y }
    end
    local lh = tw:getLineHeight()
    local lines = math.floor(-(ges.relative and ges.relative.y or 0) / lh + 0.5)
    local delta = lines - self.panning.applied
    if delta ~= 0 then
        tw.text_widget:scrollLines(delta)
        tw:updateScrollBar(true)
        self.panning.applied = lines
    end
    return true
end

function CommentDialog:onPanRelease()
    self.panning = nil
    return true
end

function CommentDialog:onSetDimensions()
    return self:onClose()
end

return CommentDialog
