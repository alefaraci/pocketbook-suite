--[[--
Selecting text, between KOReader's way and the firmware's.

Two things, each with its switch (features.lua):

- The underline (`selection_underline`): a selection being made is marked by the firmware's
  bar under its text (selectionpopup.lua's BAR), in place of KOReader's fill: crengine is
  asked not to draw its selection, a PDF's boxes aren't painted, and the bar is drawn with
  the page (a view module) while KOReader holds a selection. KOReader's Select mode, for
  selections across pages, keeps its fill.

- The popup (`selection_popup`): KOReader's menu for a selection (its "ask" action) is a
  panel with one row of icons (selectionpopup.lua): Highlight, Add note, Wikipedia,
  Translate and Dictionary. Each runs KOReader's own menu item
  (ReaderHighlight's _highlight_buttons), so what it does, and how a highlight is drawn, is
  KOReader's. An item KOReader wouldn't show or has disabled gets no icon. Where KOReader
  leaves the selection for its menu, still open, the popup being closed clears it: when
  Wikipedia's window is closed, and when the Wi-Fi prompt is cancelled.
  With the Replay switch (`replay`) on, a sixth icon, the firmware's rabbit in a hat: the
  selection looked up in the book's X-Ray (replaylookup.lua) and shown as a dictionary's
  entry is (xraywindow.lua), the selection cleared when that window closes. It's off
  (lightened, a tap on it doing nothing) when the book has no X-Ray or the selection isn't
  in it; the lookup never goes on the network. With none of KOReader's five, there's no popup, X or not.

Everything else is KOReader's: a long press on one word (its dictionary), a tap on a
highlight (its dialog), and its menu when extending a highlight.
]]

local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local util = require("util")

local Annotations = require("pockobook/annotations")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local Icons = require("pockobook/icons")
local ReplayLookup = require("pockobook/replaylookup")
local SelectionPopup = require("pockobook/selectionpopup")
local Theme = require("pockobook/theme")

local SelectionLite = {}

-- KOReader's Wikipedia item (ReaderHighlight:lookupWikipedia) keeps the selection after its
-- window is closed: its menu is still open beneath, to be used again or closed. The popup
-- isn't, so the same lookup is asked to clear the selection as its window closes
-- (ReaderWikipedia's dict_close_callback). The dictionary's and the translation's windows
-- clear it themselves when KOReader's menu isn't open.
local function lookupWikipedia(hl)
    local sel = hl.selected_text
    if not (sel and sel.text) then return end
    local text = util.cleanupSelectedText(sel.text)
    -- A moment later, as KOReader's item does
    UIManager:scheduleIn(0.1, function()
        hl.ui:handleEvent(Event:new("LookupWikipedia", text, nil, nil, nil, nil, function()
            if hl.selected_text and not hl.pockobook_open_popup then hl:clear() end
        end))
    end)
end

--- run() looks something up in KOReader's dictionaries; close(), which closes what it was
--- asked from (the popup, a highlight's dialog), is called as the dictionary's window comes
--- up, not before the lookup. Closed before, the page was drawn again there, the window came
--- up over it while the screen was still at it, and that part of the window was drawn up to
--- a second after the rest (the user's photograph, 2026-12-17). In the same moment, KOReader
--- makes one refresh of the two.
--- The moment is the end of ReaderDictionary:stardictLookup, which every lookup goes
--- through, shown, not found or cancelled; a run() that never gets there closes at once.
function SelectionLite.closeWithDictionary(ui, run, close)
    local dictionary = ui and ui.dictionary
    local lookup = dictionary and dictionary.stardictLookup
    if type(lookup) ~= "function" then
        close()
        return run()
    end
    local own = rawget(dictionary, "stardictLookup") -- nil: its class's
    local waiting
    waiting = function(...)
        dictionary.stardictLookup = own
        local ok, err = pcall(lookup, ...)
        close()
        if not ok then error(err, 0) end
    end
    dictionary.stardictLookup = waiting
    local ok, err = pcall(run)
    if rawget(dictionary, "stardictLookup") == waiting then
        dictionary.stardictLookup = own
        close()
    end
    if not ok then error(err, 0) end
end

-- The X-Ray's window for the selection (xraywindow.lua: KOReader's dictionary window, with
-- the X-Ray's entry in it), in the book's X-Ray; with none any more, the selection is
-- cleared as a dismissed popup would. The window keeps clear of the selection, which goes as
-- it closes; its link to update the replay opens the Replay screen (installPopup's
-- open_replay).
local function openXRay(hl)
    local sel = hl.selected_text
    local snapshot, outdated = ReplayLookup.available(hl.ui)
    if not (snapshot and sel and sel.text) then
        if hl.selected_text then hl:clear() end
        return
    end
    local query = util.cleanupSelectedText(sel.text)
    -- Where the selection is on the screen, as KOReader works it out for a word looked up
    local boxes
    pcall(function()
        local page = hl.hold_pos and hl.hold_pos.page
        if type(sel.sboxes) ~= "table" or page == nil then return end
        local on_screen = {}
        for i, sbox in ipairs(sel.sboxes) do on_screen[i] = hl.view:pageToScreenTransform(page, sbox) end
        if #on_screen > 0 then boxes = on_screen end
    end)
    require("pockobook/xraywindow").open{
        ui = hl.ui,
        snapshot = snapshot,
        query = query,
        matches = ReplayLookup.find(snapshot, query),
        outdated = outdated,
        boxes = boxes,
        on_close = function() if hl.selected_text then hl:clear() end end,
        open_replay = hl.pockobook_open_replay,
    }
end

-- Whether the selection is in the book's X-Ray: an entry's name, or part of one
-- (ReplayLookup.find). With no X-Ray, or nothing found in it, the popup's icon is off (the
-- user, 2026-12-14: until then a selection not in the X-Ray opened a window saying so).
local function inXRay(hl)
    local ok, found = pcall(function()
        local snapshot = ReplayLookup.available(hl.ui)
        local sel = hl.selected_text
        if not (snapshot and sel and type(sel.text) == "string") then return false end
        return #ReplayLookup.find(snapshot, util.cleanupSelectedText(sel.text)) > 0
    end)
    return ok and found == true
end

-- The popup's icons, in order, by the KOReader menu item each runs. The theme has an icon
-- for the marker, a comment and the dictionary; the others are
-- the plugin's own (icons/*.svg), with no pressed one. `spare`: the plugin's own icon for
-- a theme without the first. `online`: the item needs the network, and asks for Wi-Fi.
-- `stays`: the popup closes as its window opens (closeWithDictionary).
-- `run`: what it does, where that isn't quite what the item does. The plugin's own X-Ray
-- button is not here: SelectionLite.buttons adds it after these.
local BUTTONS = {
    { item = "02_highlight", icon = "marker", pressed = "marker_inv", spare = "pockobook_highlighter" },
    { item = "04_add_note", icon = "comment", pressed = "comment_inv" },
    { item = "05_wikipedia", icon = "pockobook_wikipedia", online = true, run = lookupWikipedia },
    { item = "07_translate", icon = "pockobook_translate", online = true },
    { item = "06_dictionary", icon = "desktop_app_dictionary", pressed = "desktop_app_dictionary_f",
      stays = true },
}

-- The current selection's boxes on the screen
local function selectionBoxes(hl)
    local sel = hl.selected_text
    if not sel then return {} end
    return Annotations.screenBoxes(hl, sel.sboxes or sel.pboxes, Annotations.selectionPage(sel))
end

-- The underline ---------------------------------------------------------------------------

-- The boxes to underline: KOReader's selection, while there's one and no popup draws it
local function underlined(hl)
    if hl.pockobook_open_popup or hl.select_mode or not (hl.selected_text and hl.hold_pos) then return end
    local boxes = selectionBoxes(hl)
    if #boxes > 0 then return boxes end
end

local barHeight = SelectionPopup.barHeight

-- What the underlined selection covers, for refreshing
local function underlinedRegion(hl)
    local boxes = underlined(hl)
    if not boxes then return end
    local bar_h = barHeight()
    local r
    for _i, box in ipairs(boxes) do
        local marked = Geom:new{ x = box.x, y = box.y, w = box.w, h = box.h + bar_h }
        r = r and r:combine(marked) or marked
    end
    return r
end

--- The bar in place of KOReader's fill.
function SelectionLite.installUnderline(ui)
    local hl = ui.highlight
    if not hl or hl.pockobook_underline then return end
    hl.pockobook_underline = true
    -- No fill: crengine's selection isn't drawn (except in Select mode) and a PDF's isn't
    -- painted
    local doc = ui.document
    if ui.rolling and doc then
        local get_word, get_text = doc.getWordFromPosition, doc.getTextFromPositions
        doc.getWordFromPosition = function(d, pos, no_draw)
            return get_word(d, pos, no_draw or not hl.select_mode)
        end
        doc.getTextFromPositions = function(d, p0, p1, no_draw)
            return get_text(d, p0, p1, no_draw or not hl.select_mode)
        end
    end
    local view = ui.view
    local draw_temp = view.drawTempHighlight
    view.drawTempHighlight = function(v, ...)
        if hl.select_mode then return draw_temp(v, ...) end
    end
    view:registerViewModule("pockobook_selection_underline", {
        paintTo = function(_, bb)
            local boxes = underlined(hl)
            if not boxes then return end
            local bar_h = barHeight()
            for _i, box in ipairs(boxes) do
                Draw.fill(bb, box.x, box.y + box.h, box.w, bar_h, Theme.BLACK)
            end
        end,
    })
    -- The long press refreshes only the word's box: the bar is just under it
    local original_hold = hl.onHold
    hl.onHold = function(h, arg, ges)
        local res = original_hold(h, arg, ges)
        local region = underlinedRegion(h)
        if region then
            UIManager:setDirty(h.dialog, function() return "ui", region end)
        end
        return res
    end
end

-- The popup -------------------------------------------------------------------------------

--- The buttons KOReader's menu would have now, each with its item's callback, then the X-Ray's
--- with the Replay switch on (disabled when there's no X-Ray here); none at all when KOReader
--- has none, so that its own menu is shown.
function SelectionLite.buttons(hl)
    local list = {}
    for _i, b in ipairs(BUTTONS) do
        local make = hl._highlight_buttons and hl._highlight_buttons[b.item]
        local item = make and make(hl)
        local shown = item and (not item.show_in_highlight_dialog_func or item.show_in_highlight_dialog_func())
        if shown and item.enabled ~= false and item.callback then
            local icon, pressed = b.icon, b.pressed
            if b.spare and not Icons.widget(icon) then icon, pressed = b.spare, nil end
            local run = b.run
            table.insert(list, { action = b.item, icon = icon, pressed = pressed, online = b.online, stays = b.stays,
                                 callback = run and function() return run(hl) end or item.callback })
        end
    end
    -- The X-Ray's, last: only after some of KOReader's, so that alone it's no popup
    if Features.replay and #list > 0 then
        table.insert(list, { action = "xray", icon = "ci_hidden_network",
                             disabled = not inXRay(hl) or nil,
                             callback = function() return openXRay(hl) end })
    end
    return list
end

-- Wikipedia and Translate, offline, ask "Do you want to turn on Wi-Fi?" (NetworkMgr's
-- promptWifiOn) and keep the selection, so that KOReader's menu, still open, can be tapped
-- again. The popup is closed by then: on Cancel the selection would stay marked with
-- nothing to act on it, so it's cleared. The prompt has no way to be told so from outside:
-- NetworkMgr's function is wrapped, once, and the prompt it shows next after one of those
-- icons gets the clearing added to its Cancel (the button, a tap outside, Back).
local awaiting -- the ReaderHighlight whose icon may be about to raise the prompt

local function forgetAwaiting()
    awaiting = nil
end

local function watchWifiPrompt()
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr.pockobook_prompt then return end
    NetworkMgr.pockobook_prompt = true
    local prompt = NetworkMgr.promptWifiOn
    NetworkMgr.promptWifiOn = function(mgr, ...)
        local hl = awaiting
        awaiting = nil
        local before = UIManager:getTopmostVisibleWidget()
        local result = prompt(mgr, ...)
        local box = UIManager:getTopmostVisibleWidget()
        if hl and box and box ~= before and box.cancel_callback then
            local cancel = box.cancel_callback
            box.cancel_callback = function(...)
                cancel(...)
                if hl.selected_text and not hl.pockobook_open_popup then hl:clear() end
            end
        end
        return result
    end
end

-- An item that needs the network: its prompt, if it raises one in the next moments
-- (Wikipedia's lookup is put off a tenth of a second), is for this selection
local function runOnline(hl, callback)
    watchWifiPrompt()
    awaiting = hl
    UIManager:unschedule(forgetAwaiting)
    UIManager:scheduleIn(1, forgetAwaiting)
    return callback()
end

--- One of the popup's actions, by the KOReader menu item it runs (BUTTONS), outside the
--- popup: for a highlight (index) made the selection (hl.selected_text), from its own
--- dialog (highlightlite.lua). Done as the popup does it, with what it adds for Wikipedia
--- and for the Wi-Fi prompt.
function SelectionLite.act(hl, id, index)
    for _i, b in ipairs(BUTTONS) do
        if b.item == id then
            local make = hl._highlight_buttons and hl._highlight_buttons[id]
            local item = make and make(hl, index)
            local run = b.run
            local callback = run and function() return run(hl) end or (item and item.callback)
            if not callback then return end
            if b.online then return runOnline(hl, callback) end
            return callback()
        end
    end
end

--- The popup for the current selection; KOReader's menu (original_menu) if it can't be shown.
function SelectionLite.show(hl, original_menu)
    local boxes = selectionBoxes(hl)
    local list = SelectionLite.buttons(hl)
    if #boxes == 0 or #list == 0 then return original_menu(hl) end
    if hl.pockobook_open_popup then hl.pockobook_open_popup:close() end
    local popup
    popup = SelectionPopup:new{
        boxes = boxes,
        buttons = list,
        -- The panel is closed by now (but the dictionary's). The item does the rest, as from KOReader's menu:
        -- some clear the selection, some keep it for the window they open.
        on_action = function(action)
            hl.pockobook_open_popup = nil
            if not hl.selected_text then return popup:close() end -- gone meanwhile: nothing to act on
            for _i, b in ipairs(list) do
                if b.action == action then
                    if b.stays then
                        return SelectionLite.closeWithDictionary(hl.ui, b.callback, function() popup:close() end)
                    end
                    if b.online then return runOnline(hl, b.callback) end
                    return b.callback()
                end
            end
        end,
        -- A tap anywhere else, as on KOReader's menu
        on_dismiss = function()
            hl.pockobook_open_popup = nil
            hl:clear()
        end,
    }
    hl.pockobook_open_popup = popup
    popup:show()
    return true
end

--- The popup in place of KOReader's menu for a selection. opts.open_replay (may be nil):
--- opens the Replay screen, for the X-Ray card's button to update the replay.
function SelectionLite.installPopup(ui, opts)
    local hl = ui.highlight
    if not hl or hl.pockobook_popup then return end
    hl.pockobook_popup = true
    hl.pockobook_open_replay = opts and opts.open_replay
    local original_menu = hl.onShowHighlightMenu
    hl.onShowHighlightMenu = function(h, index)
        -- With an index it's for extending a highlight: KOReader's own
        if index or not h.selected_text then return original_menu(h, index) end
        return SelectionLite.show(h, original_menu)
    end
end

return SelectionLite
