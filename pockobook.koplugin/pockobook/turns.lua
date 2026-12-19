--[[--
PocKoBook: a turn of the device taken by the book's page and by the plugin's screens over
it, whatever window is on top.

KOReader sends a turn the sensor tells of to the window on top alone. The book's page takes
it; any other window keeps it from the page. So with a screen of the plugin's over the page
(the contents, bookmarks, notes, book info, replay, the dictionaries, the settings) nothing
turned until the screen was closed and the device turned again (the user, 2026-12-14). The
reader menu passed it on by itself (menu.lua, 2026-12-10); the app Quotes takes every turn
where KOReader reads the sensor's word, and turns well (appscreen.lua). Here it's done as
in Quotes, for the book:

- every turn the sensor tells of with a book open is taken where its word is read
  (Input:handleMiscGyroEv, which has KOReader's rules: the turning off, the lock);
- the page is told (KOReader's own SetRotationMode: it turns the screen and lays the page
  out again), then each screen of the plugin's over it is laid out again for the screen as
  it is, by its onSetDimensions;
- upside down from upright, or between the two sides, the screen keeps its shape: turned at
  once, with whatever is over the page;
- onto a side or back the shape changes, and a window that can't be laid out again (a
  popup, a dialog, the keyboard, KOReader's dictionary) is as the screen was: the turn
  waits for it to close, looked for every Turns.AGAIN_S. Held back the way the screen is
  meanwhile, there's no turn left to take.

What can be laid out again: a window of the plugin's (pockobook_overlay) with an
onSetDimensions. The reader menu has one that does nothing: main.lua closes it as the page
is laid out and puts it up again.

A window of KOReader's own on top that takes a turn by itself (its lists that fill the
screen, its text editor: an onSetRotationMode of their own) is sent the turn as KOReader
does, as before.

Behind (KOReader not in front), the look every second does the taking (systemgsensor.lua's
watchHeld), drawn into memory with nothing sent to the screen: nothing is looked for here
meanwhile.
]]

local Device = require("device")
local Event = require("ui/event")
local Held = require("pockobook/held")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Screen = Device.screen

local Turns = {}

-- Seconds between looks for a turn that waits for a window to close
Turns.AGAIN_S = 0.5

-- The windows over the book's page, the lowest first. A book being opened isn't on the
-- screen yet: nothing is over it.
local function over(ui)
    local above = {}
    for widget in UIManager:topdown_widgets_iter() do
        if widget == ui then return above end
        if not widget.toast and not widget.invisible then table.insert(above, 1, widget) end
    end
    return {}
end

local function laysOut(widget)
    return widget.pockobook_overlay and type(widget.onSetDimensions) == "function"
end

-- Whether the window on top is one of KOReader's own that takes a turn by itself
local function topTakesIt(ui)
    for widget in UIManager:topdown_widgets_iter() do
        if not widget.toast and not widget.invisible then
            return widget ~= ui and not widget.pockobook_overlay and type(widget.onSetRotationMode) == "function"
        end
    end
    return false
end

local again

--- No turn is waited for any more.
function Turns.forget()
    if again then
        UIManager:unschedule(again)
        again = nil
    end
end

-- A turn waits for a window to close: looked for again in a while, by the way the device
-- is held then. Not behind, where the look every second does it.
local function wait()
    if again or Held.watching() then return end
    again = function()
        again = nil
        local ui = require("apps/reader/readerui").instance
        if ui and ui.document then Turns.takeHeld(ui) end
    end
    UIManager:scheduleIn(Turns.AGAIN_S, again)
end

--- The screen turned to mode (KOReader's Screen.DEVICE_ROTATED_...) for the book ui and
--- what is over its page. Returns true if it was turned; false if there was no turn to
--- take, or it waits for a window to close.
function Turns.take(ui, mode)
    Turns.forget()
    local now = Screen:getRotationMode()
    if mode == nil or mode == now then return false end
    local reshaped = mode % 2 ~= now % 2
    local above = over(ui)
    if reshaped then
        for _i, widget in ipairs(above) do
            if not laysOut(widget) then
                wait()
                return false
            end
        end
    end
    ui:handleEvent(Event:new("SetRotationMode", mode))
    if #above > 0 then
        if reshaped then
            for _i, widget in ipairs(above) do
                -- (the reader menu is closed by now: main.lua's onSetDimensions)
                if UIManager:isWidgetShown(widget) then
                    local ok, err = pcall(function() widget:onSetDimensions(Screen:getSize()) end)
                    if not ok then logger.warn("PocKoBook: a screen wasn't laid out again after a turn:", err) end
                end
            end
        end
        UIManager:setDirty("all", "full")
    end
    return Screen:getRotationMode() ~= now
end

--- The way the device is held now, taken as a turn of it where KOReader turns with the
--- device (held.lua). Returns true if the screen was turned.
function Turns.takeHeld(ui)
    local event = Held.give()
    if not (event and event.handler == "onSetRotationMode") then
        Turns.forget()
        return false
    end
    return Turns.take(ui, event.args and event.args[1])
end

--- From now on (once), a turn the sensor tells of with a book open is taken here.
function Turns.install()
    local input = Device.input
    if not (Device:hasGSensor() and input) or input.pockobook_book_turns then return end
    input.pockobook_book_turns = true
    local own = input.handleMiscGyroEv
    local function taken(this, ev)
        local event = own(this, ev)
        -- A turn given by Held.give is its caller's to take
        if not (event and event.handler == "onSetRotationMode") or Held.giving() then return event end
        local ui = require("apps/reader/readerui").instance
        if not (ui and ui.document) or topTakesIt(ui) then return event end
        local ok, err = pcall(Turns.take, ui, event.args and event.args[1])
        if not ok then logger.warn("PocKoBook: a turn of the device wasn't taken:", err) end
        return nil
    end
    -- KOReader keeps the handler in up to three places: the one called for a turn (or one
    -- that does nothing, with the turning off), the one put aside while its input is held
    -- back, and the one either is set from when the turning is put on
    if input.handleGyroEv == own then input.handleGyroEv = taken end
    if input._gyro_ev_handler == own then input._gyro_ev_handler = taken end
    input.handleMiscGyroEv = taken
end

return Turns
