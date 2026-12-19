--[[--
The firmware's standard messages, the two the plugin shows. Both lie over the page faded
(`#80FFFFFF`), in a box centred across the screen near its bottom, a theme icon on its left
and the text beside it, left-aligned, centred down the icon.

- PbMessage.question{ text, on_yes, on_no, no_text, yes_text }: NO | YES (or its own
  labels). The native question (InkView's own dialog), so not in any QML: its sizes are
  from the captures `eraser-dialog-comment`, `-two`, `-dict` and `-long` (1264x1680, dp
  2.176), the same box in all four whatever the text. A box dp(497) by dp(238), its bottom
  dp(60) above the screen's, a dp(4.32) border rounded as the firmware's dialogs;
  `icon_question` dp(29) in and dp(46.5) down; the text (7.6 pt, lines dp(19.3) apart)
  dp(50.5) right of it to dp(30) from the right, centred on the icon's middle; two buttons
  along the bottom, each half the box, in capitals, a 1 px line above them and between
  them (buttonrow.lua), dp(54.7) high inside the border. The left one or Back closes the
  dialog and calls on_no, the right one closes it and calls on_yes; a tap elsewhere does
  nothing.
- PbMessage.info{ text, icon, timeout }: the info message (the shared controls'
  dialogs/InfoMessage.qml). A box infoMessageWidth (dp(465)) wide and as high as its row
  and pixelsFromDesign(60) above and below it, dialogBorderWidth border, rounded
  pixelsFromDesign(14), its bottom infoMessageBottomOffset (dp(80)) up; the icon dp(30)
  in, the text (Body) dp(30) after it to dp(30) from the right. No buttons: it closes
  after timeout seconds (the firmware's 2 by default) or at a tap anywhere. icon is a name
  in ICONS.

Where they're used: the question for Delete note (the notes list: CANCEL | OK); the info
message for Copy all (the comment dialog's ···), which the firmware hasn't, in its look.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's
local Screen = Device.screen

local Awake = require("pockobook/awake")
local ButtonRow = require("pockobook/buttonrow")
local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Overlay = require("pockobook/overlay")
local Theme = require("pockobook/theme")

local dp = Theme.dp

-- The info message's icons (InfoMessage.Icons)
local ICONS = {
    information = "icon_information",
    done = "icon_done",
    question = "icon_question",
    warning = "icon_warning",
    error = "icon_error",
    wifi = "icon_wifi",
}

-- What they both are: the fade, the box at the bottom, the icon and the text --------------
-- A subclass's layout(sw, sh) sets self.dialog (on the screen), the icon's and the text's
-- places relative to it (layoutRow), and self.border.

local Message = Overlay:extend{
    text = nil,
    icon = "icon_question",
}

function Message:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self:listen{ "tap" }
    self:keys{ Close = "Back" }
    self:layout(sw, sh)
end

--- A rect relative to the dialog, on the screen.
function Message:abs(r)
    local d = self.dialog
    return Geom:new{ x = d.x + r.x, y = d.y + r.y, w = r.w, h = r.h }
end

function Message:show()
    self:showOver()
end

-- The page faded, at the first paint only (later ones are of the dialog's own parts)
function Message:paintFade(bb)
    if self.faded then return end
    Draw.lighten(bb, 0, 0, self.dimen.w, self.dimen.h, 0.5)
    self.faded = true
end

--- Lays out the icon at (icon_x, icon_y) in the box and the text from icon's right +
--- gap to text_right, centred down the icon; returns the row's height
function Message:layoutRow(icon_x, icon_y, gap, text_right)
    local size = Icons.size(self.icon)
    self.icon_rel = Geom:new{ x = icon_x, y = icon_y, w = size.w, h = size.h }
    local tx = icon_x + size.w + gap
    local face = self:face()
    local args = { text = self.text or "", face = face, width = text_right - tx }
    if self.line_pitch then args.line_height = self.line_pitch / face.size - 1 end
    self.textbox = TextBoxWidget:new(args)
    local th = self.textbox:getSize().h
    self.text_rel = Geom:new{ x = tx, y = icon_y + math.floor((size.h - th) / 2), w = text_right - tx, h = th }
    return math.max(size.h, th)
end

--- The box, w by h, centred across, its bottom `bottom` above the screen's
function Message:place(sw, sh, w, h, bottom)
    self.dialog = Geom:new{ x = math.floor((sw - w) / 2), y = sh - bottom - h, w = w, h = h }
end

-- The text's face: the firmware's Body by default
function Message:face()
    return Theme.face("body")
end

function Message:paintRow(bb)
    Draw.icon(bb, self.icon, self:abs(self.icon_rel))
    local t = self:abs(self.text_rel)
    self.textbox:paintTo(bb, t.x, t.y)
end

function Message:freeContent()
    if self.textbox then self.textbox:free() end
end

function Message:onClose()
    if self.closed then return true end
    self.closed = true
    UIManager:close(self, "ui")
    self:freeContent()
    return true
end

-- The native question: NO | YES -----------------------------------------------------------

local Question = Message:extend{
    name = "pockobook_question",
    -- Lines dp(19.3) apart, as the captures' (42 px)
    line_pitch = dp(19.3),
}

function Question:init()
    Message.init(self)
    self:keys{ Cancel = "Back" }
end

-- A little smaller than Body: 7.6 pt from the captures
function Question:face()
    return Theme.facePoints(7.6)
end

function Question:layout(sw, sh)
    local w, h = dp(497), dp(238)
    self.border = dp(4.32)
    self:layoutRow(dp(29), dp(46.5), dp(50.5), w - dp(30))
    -- The buttons (buttonrow.lua) inside the border, meeting at the middle of the box
    local bh = dp(54.7)
    self.buttons = ButtonRow.new{
        w = w, border = self.border, y = h - self.border - bh - 1,
        labels = { self.no_text or _("No"), self.yes_text or _("Yes") }, face = self:face(), min_h = bh,
    }
    self:place(sw, sh, w, h, dp(60))
end

function Question:paintTo(bb)
    self:paintFade(bb)
    local d = self.dialog
    Draw.dialogFrame(bb, d, self.border)
    self:paintRow(bb)
    self.buttons:paint(bb, d, self.pressed)
end

function Question:freeContent()
    Message.freeContent(self)
    if self.buttons then self.buttons:free() end
    self.buttons = nil
end

--- The left button (cancel) or the right (the action): the dialog closed, then its call
function Question:choose(i)
    self:onClose()
    local action = i == 2 and self.on_yes or self.on_no
    if action then action() end
end

function Question:onTap(_, ges)
    local i, r = self.buttons:at(self.dialog, ges.pos)
    if i then return self:press(i, r, function() self:choose(i) end) end
    return true
end

function Question:onCancel()
    self:choose(1)
    return true
end

-- The info message: gone after a while ----------------------------------------------------

local Info = Message:extend{
    name = "pockobook_info",
    icon = "icon_information",
    -- Seconds until it closes by itself (InfoMessage's autohideInterval)
    timeout = 2,
}

function Info:init()
    Message.init(self)
    self.autohide = function() self:onClose() end
    UIManager:scheduleIn(self.timeout, self.autohide)
    Awake.during(self.timeout + 1)
end

function Info:layout(sw, sh)
    local w = dp(465)
    self.border, self.radius = Theme.fromDesign(8), Theme.fromDesign(14)
    local pad, top = dp(30), Theme.fromDesign(60)
    -- A row whose height follows its text (the shared controls' RowLayout): the text and
    -- the icon each centred down the taller of the two
    local row_h = self:layoutRow(pad, top, dp(30), w - pad)
    if self.text_rel.h > self.icon_rel.h then
        self.icon_rel.y = top + math.floor((row_h - self.icon_rel.h) / 2)
        self.text_rel.y = top
    end
    -- No taller than the firmware lets it be before it scrolls; beyond, the text is cut
    local h = math.min(row_h + 2 * top, sh - 2 * Theme.fromDesign(112))
    self:place(sw, sh, w, h, dp(80))
end

function Info:paintTo(bb)
    self:paintFade(bb)
    Draw.dialogFrame(bb, self.dialog, self.border, self.radius)
    self:paintRow(bb)
end

function Info:onTap()
    return self:onClose()
end

function Info:onClose()
    UIManager:unschedule(self.autohide)
    return Message.onClose(self)
end

-- The calls -----------------------------------------------------------------------------

local PbMessage = {}

--- The native question, shown: { text, on_yes, on_no, no_text, yes_text }. Its buttons
--- NO | YES unless no_text / yes_text say otherwise (CANCEL | OK for Delete note: capture
--- `dict-icon-delete-note`).
function PbMessage.question(args)
    local m = Question:new{
        text = args.text, on_yes = args.on_yes, on_no = args.on_no,
        no_text = args.no_text, yes_text = args.yes_text,
    }
    m:show()
    return m
end

--- The info message, shown: { text, icon (a name in ICONS, "information" by default),
--- timeout (seconds, 2 by default) }
function PbMessage.info(args)
    local m = Info:new{
        text = args.text, timeout = args.timeout,
        icon = ICONS[args.icon or "information"] or args.icon,
    }
    m:show()
    return m
end

return PbMessage
