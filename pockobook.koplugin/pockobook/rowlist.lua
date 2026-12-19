--[[--
A scrolling list of rows of one height, as the firmware's lists (the Contents screen's
contents and bookmarks): a dotted line under each row, page buttons and a bar when they
don't all fit, an optional rounded button along the bottom, and a message when there are
none. Painted and hit-tested only in sight, as a book's contents can run to thousands.
]]

local Geom = require("ui/geometry")

local DragScroll = require("pockobook/dragscroll")
local Draw = require("pockobook/draw")
local Overlay = require("pockobook/overlay")
local PageButtons = require("pockobook/pagebuttons")
local ScrollList = require("pockobook/scrolllist")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local SIDE = 18     -- separatorSideOffset
local ROW = 54      -- defaultListItemHeight, before its line

local RowList = ScrollList.into({})
RowList.__index = RowList

--- rows(): the rows, each { ... }; paintRow(bb, row, rect, pressed_part); select(row, part);
--- part(row, pos, rect): which part of a row a tap is on ("row" if not given);
--- empty: { header } shown when there are none (ScrollList.paintEmpty); first(): the row
--- to start at;
--- button(): the text of a button along the bottom, between the page buttons, or nil;
--- press_button(): its action; hold(row, rect, done): a long press on a row (rect: its
--- part in sight), its pressed frame kept up until done() (the `bookmarks-tab-hold`
--- capture: framed while its menu shows).
--- row_dp: the rows' height before their line, in dp (the firmware's list item's by
--- default); side_dp: how far in from each side the line under a row starts.
--- No_pager: no page buttons, and no room for them after the last row: the list
--- scrolls with the finger alone, with the scroll bar the whole height (as Book info).
function RowList:new(o)
    o = setmetatable(o, self)
    return o
end

function RowList:layout(body)
    self.body = body
    self.row_h = dp(self.row_dp or ROW) + Theme.line
    self.rows_cache = self.rows()
    if not self.scroll then
        self.scroll = DragScroll:new{
            area = function() return self.body end,
            -- Room after the last row for the page buttons, as the firmware's lists have
            height = function()
                -- (without page buttons only while there is the button along the bottom)
                local room = not self.no_pager or self:buttonText() ~= nil
                return #self.rows_cache * self.row_h + (room and PageButtons.height() or 0)
            end,
            redraw = function(mode) self.screen:redraw(self.body, mode) end,
        }
        local first = self.first and self.first() or 1
        -- The firmware's scrollToCurrentItem: the row at the top, as far as it goes
        self.scroll.offset = (first - 1) * self.row_h
    end
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
end

function RowList:rowRect(i)
    local b = self.body
    return Geom:new{ x = 0, y = b.y + (i - 1) * self.row_h - self.scroll.offset, w = b.w, h = self.row_h }
end

function RowList:paintTo(bb)
    local b = self.body
    Draw.fill(bb, b.x, b.y, b.w, b.h, Theme.WHITE)
    if #self.rows_cache == 0 and self.empty then
        self:paintEmpty(bb, self.empty.header)
        return
    end
    -- Only the rows in sight: a book's contents can run to thousands
    local off, h = self.scroll.offset, self.row_h
    for i = math.max(1, math.floor(off / h) + 1), math.min(#self.rows_cache, math.ceil((b.h + off) / h)) do
        local row, r = self.rows_cache[i], self:rowRect(i)
        if r.y + r.h > b.y and r.y < b.y + b.h then
            local p = self.pressed
            self.paintRow(bb, row, r, p and p.i == i and p.part or nil)
            local side = dp(self.side_dp or SIDE)
            Draw.dottedLine(bb, side, r.y + r.h - Theme.line, r.w - 2 * side, Theme.BLACK)
        end
    end
    if self.no_pager then
        -- The scroll bar alone
        self.page_buttons = nil
        self.scroll:paintBar(bb, b)
        self:paintButton(bb)
        return
    end
    self:paintPager(bb, #self.rows_cache * self.row_h)
    self:paintButton(bb)
end

function RowList:buttonText()
    return self.button and self.button()
end

--- The rows again (after one opens or closes), the list where it was.
function RowList:refresh()
    self.rows_cache = self.rows()
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
    self.screen:redraw(self.body)
end

--- The control under pos (Overlay.control), if any: a page button, the button along the
--- bottom, or a row (its part; on the tap only).
function RowList:controlAt(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return nil end
    local c = self:pagerAt(pos) or self:buttonAt(pos, function() self.press_button() end)
    if c then return c end
    -- The row under pos, by its height
    local i = math.floor((pos.y - self.body.y + self.scroll.offset) / self.row_h) + 1
    local row = self.rows_cache[i]
    if not row then return nil end
    local r = self:rowRect(i)
    if not pos:intersectWith(r) then return nil end
    local part = self.part and self.part(row, pos, r) or "row"
    return Overlay.tapOnly(Overlay.control(self, "pressed", { i = i, part = part }, r, function() self.select(row, part) end))
end

--- A long press: the row's pressed frame flashed, then hold(row, rect), if the list has one.
function RowList:onHold(pos)
    if not self.hold or self.scroll.dragging or not pos:intersectWith(self.body) then return end
    local i = math.floor((pos.y - self.body.y + self.scroll.offset) / self.row_h) + 1
    local row = self.rows_cache[i]
    if not row then return end
    local r = self:rowRect(i)
    if not pos:intersectWith(r) then return end
    -- Kept on the screen: a row partly out of sight points at its part in sight
    local top = math.max(r.y, self.body.y)
    local shown = Geom:new{ x = r.x, y = top, w = r.w, h = math.min(r.y + r.h, self.body.y + self.body.h) - top }
    local pressed = { i = i, part = "row" }
    self.screen:pressControl(Overlay.control(self, "pressed", pressed, r, function()
        -- The finger moved on after the pause: a drag of the list, which goes on
        if self.scroll.dragging then return end
        -- Framed again for as long as what it opens is up
        self.pressed = pressed
        self.screen:redraw(r)
        self.hold(row, shown, function()
            if self.pressed == pressed then self.pressed = nil end
            self.screen:redraw(r)
        end)
    end))
end

return RowList
