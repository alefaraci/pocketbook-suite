--[[--
The firmware's TreePopup with counts (the notes' filter, NotesFilterPopup.qml; the
`contents-notes-filter` capture), under the header button that opens it, its right edge
on the button's: everything faded but the popup and the button.

- The shared controls' popup border (dialogBorderWidth, pixelsFromDesign(8), with
  defaultDialogBorderRadius). An optional header,
  pixelsFromDesign(95) high, its text centred in capitals 20 from its bottom, then a line.
- Rows defaultListItemHeight (dp(54) and a line) high, split by thin lines, inset
  pixelsFromDesign(28): a radio button, the choice's icon (or colour swatches), its text,
  and its count "(n)" at the right; a choice with a sublist has the arrow after its count
  and opens it in its place.

Choices: { text, checked, icon = name or swatches = { colour, ... }, count, sublist,
callback }.

With `plain`, it's the firmware's real popup menu instead (the notes' sort,
NotesSortButton.qml's openRealPopupMenu, PopupMenu.qml as TextButton, MenuItemTextButton.qml;
the `stock-notes-sort` capture): text alone, rows listElementCompactHeight (dp(52)) high
between defaultMenuMargin (dp(6.5)) above and below, split by dotted lines; each row
listElementHoverFrameSideMargin in from the border, the chosen one a black block with
defaultElementBorderRadius (dp(5.4)) corners and white text, the text
listElementTextSideMargin into the row. As wide as PopupMenu's place() makes it. When a
choice has an icon (the app News' menu), a column of them before the text, as the firmware's
own menus with icons (its browser's): an icon_size wide, from where the dotted lines start,
the text right after it, the popup wider by the column; a chosen row's icon white on its block.
]]

local Geom = require("ui/geometry")
local Screen = require("device").screen

local Choice = require("pockobook/choice")
local Draw = require("pockobook/draw")
local Icons = require("pockobook/icons")
local Theme = require("pockobook/theme")

local dp, fd = Theme.dp, Theme.fromDesign

local FilterPopup = Choice:extend{
    name = "pockobook_filter_popup",
    -- The header button it opens under, kept unfaded
    below = nil,
    -- A header above the choices, in capitals
    header = nil,
    -- Centred on what it opens under, not its right edge on that's (the app Stats' covers)
    centred = false,
}


local function iconW(name)
    return Icons.size(name).w
end

function FilterPopup:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    Choice.init(self) -- gestures and keys; its layout is replaced below
    -- It paints the whole screen (the rest faded), so what's beneath isn't drawn again under
    -- it: a tab asking for dithered refreshes (the notes' colours) gets one when the last
    -- popup closes, not one each time a popup opens or gives way to its sublist
    self.covers_fullscreen = true
    -- The shared controls' popup (ListPopup.qml, PopupMenu.qml): dialogBorderWidth
    self.border = fd(8)
    local border = self.border
    self.item_h = self.plain and dp(52) or dp(54) + 1
    -- PopupMenu's listElementHoverFrameSideMargin: the scroll indicator's thickness, side
    -- margin and padding; the text is listElementTextSideMargin further in
    self.side = dp(4.3) + dp(4.3) + dp(2.2)
    self.inset = self.plain and self.side + dp(5.4) + dp(8.6) or fd(28)
    self.header_h = self.header and fd(95) or 0
    self.title_h = self.header_h
    self.pad = self.plain and dp(6.5) or 0
    local face = Theme.face("body")
    self.face = face
    local radio_w = iconW("radiobtn")
    local icon_w = Theme.icon_size
    self.arrow_w = iconW("desktop_arrow_right")
    self.radio_x = border + self.inset
    local column = 0 -- plain's icons'
    if self.plain then
        self.text_x = border + self.inset
        for _, c in ipairs(self.choices) do
            if c.icon then
                column = icon_w
                self.icon_x = border + self.side + dp(5.4)
                self.text_x = self.icon_x + icon_w
                break
            end
        end
    else
        self.icon_x = self.radio_x + radio_w + 1
        self.text_x = self.icon_x
        -- An icon's column only when a choice has one (the sort's don't)
        for _, c in ipairs(self.choices) do
            if c.icon or c.swatches then
                self.text_x = self.icon_x + icon_w + 1
                break
            end
        end
    end
    self.icon_w, self.radio_w = icon_w, radio_w
    local content = 0
    for _, c in ipairs(self.choices) do
        local w = Draw.textWidth(c.text, face)
        if c.count then w = w + dp(12) + Draw.textWidth("(" .. c.count .. ")", face) end
        if c.sublist then w = w + dp(12) + self.arrow_w end
        content = math.max(content, w)
    end
    local pw = self.text_x + content + self.inset + border
    if self.header then
        pw = math.max(pw, Draw.textWidth(self.header:upper(), face) + 2 * (border + self.inset))
    end
    if self.plain then
        -- PopupMenu's place(): four side margins and two corner radii besides the text (and
        -- the icons)
        pw = math.min(sw - dp(16), 2 * border + 4 * self.side + 2 * dp(5.4) + column + content)
    else
        pw = math.min(sw - dp(16), math.max(dp(235), pw))
    end
    local ph = 2 * border + 2 * self.pad + self.header_h + #self.choices * self.item_h
    -- Under the button, right edges together, kept on the screen
    local b = self.below
    local px = b and (b.x + b.w - pw) or math.floor((sw - pw) / 2)
    if b and self.centred then px = b.x + math.floor((b.w - pw) / 2) end
    px = math.max(dp(8), math.min(sw - dp(8) - pw, px))
    local py = b and (b.y + b.h - dp(2)) or math.floor((sh - ph) / 2)
    py = math.max(dp(8), math.min(sh - dp(8) - ph, py))
    self.popup = Geom:new{ x = px, y = py, w = pw, h = ph }
    self.row = nil
end

-- Everything faded but the button it opened from
function FilterPopup:paintFade(bb)
    self.fader:paint(bb, self.dimen, self.below)
end

local function paintSwatches(bb, colors, rect)
    if #colors == 1 then
        Draw.swatch(bb, rect, colors[1])
        return
    end
    local cx, cy = rect.x + math.floor(rect.w / 2), rect.y + math.floor(rect.h / 2)
    -- Four small ones, a square of them
    local r = dp(9)
    local off = dp(10)
    local spots = { { -off, -off }, { off, -off }, { -off, off }, { off, off } }
    for i, c in ipairs(colors) do
        local s = spots[i]
        if s then Draw.circle(bb, cx + s[1], cy + s[2], r, c) end
    end
end

function FilterPopup:paintTo(bb)
    self:paintFade(bb)
    local p = self.popup
    local border = self.border
    Draw.dialogFrame(bb, p, border, fd(14))
    local face = self.face
    local inner_l, inner_r = p.x + border + self.inset, p.x + p.w - border - self.inset
    if self.header then
        local th = math.floor(face.size * 1.4)
        Draw.text(bb, self.header:upper(), face, Geom:new{ x = p.x, y = p.y + border + self.header_h - fd(20) - th, w = p.w, h = th })
        Draw.fill(bb, inner_l, p.y + border + self.header_h - 1, inner_r - inner_l, 1, Theme.BLACK)
    end
    if self.plain then return self:paintMenu(bb) end
    for i, c in ipairs(self.choices) do
        local r = self:itemRect(i)
        if not self.plain then
            Draw.icon(bb, c.checked and "radiobtn_checked" or "radiobtn",
                Geom:new{ x = p.x + self.radio_x, y = r.y, w = self.radio_w, h = r.h })
            local ir = Geom:new{ x = p.x + self.icon_x, y = r.y, w = self.icon_w, h = r.h }
            if c.swatches then
                paintSwatches(bb, c.swatches, ir)
            elseif c.icon then
                Draw.icon(bb, c.icon, ir)
            end
            if c.badge then
                -- A small colour spot at the icon's top left (the firmware's small_circle)
                Draw.circle(bb, ir.x + dp(14), r.y + math.floor((r.h - self.icon_w) / 2) + dp(14), dp(7), c.badge)
            end
        end
        local right = inner_r
        if c.sublist then
            Draw.icon(bb, "desktop_arrow_right", Geom:new{ x = right - self.arrow_w, y = r.y, w = self.arrow_w, h = r.h })
            right = right - self.arrow_w - dp(12)
        end
        if c.count then
            local count = "(" .. c.count .. ")"
            local cw = Draw.textWidth(count, face)
            Draw.text(bb, count, face, Geom:new{ x = right - cw, y = r.y, w = cw, h = r.h })
            right = right - cw - dp(12)
        end
        Draw.text(bb, c.text, face, Geom:new{ x = p.x + self.text_x, y = r.y, w = right - (p.x + self.text_x), h = r.h }, "left")
        if i < #self.choices then
            Draw.fill(bb, inner_l, r.y + r.h - 1, inner_r - inner_l, 1, Theme.BLACK)
        end
        -- Only while pressed, redrawn a moment later (draw.lua, "Two device pitfalls", 2)
        if self.pressed == i then bb:invertRect(r.x, r.y, r.w, r.h - 1) end
    end
end

-- The real popup menu's rows (plain): the chosen one a black block, dotted lines between
-- the others
function FilterPopup:paintMenu(bb)
    local p = self.popup
    local border = self.border
    local block_l, block_r = p.x + border + self.side, p.x + p.w - border - self.side
    for i, c in ipairs(self.choices) do
        local r = self:itemRect(i)
        local chosen = c.checked or self.pressed == i
        if chosen then
            Draw.roundedRect(bb, block_l, r.y, block_r - block_l, r.h, Theme.BLACK, dp(5.4))
        end
        if c.icon then
            local paint = chosen and Draw.iconInverted or Draw.icon
            paint(bb, c.icon, Geom:new{ x = p.x + self.icon_x, y = r.y, w = self.icon_w, h = r.h })
        end
        Draw.text(bb, c.text, self.face,
            Geom:new{ x = p.x + self.text_x, y = r.y, w = p.w - self.text_x - border - self.inset, h = r.h },
            "left", chosen and Theme.WHITE or Theme.BLACK)
        local next_chosen = self.choices[i + 1] and (self.choices[i + 1].checked or self.pressed == i + 1)
        if i < #self.choices and not chosen and not next_chosen then
            Draw.dottedLine(bb, block_l + dp(5.4), r.y + r.h - 1, block_r - block_l - 2 * dp(5.4), Theme.BLACK)
        end
    end
end

-- A sublist in the popup's place, under the same button
function FilterPopup:openSublist(c)
    -- Over the same faded screen: this one's fade handed on, the screen beneath not drawn again
    local fader = self.fader
    self.fader = nil
    FilterPopup:new{
        fader = fader,
        choices = c.sublist,
        below = self.below,
        on_choose = self.on_choose,
        on_cancel = self.on_cancel,
    }:show()
end

return FilterPopup
