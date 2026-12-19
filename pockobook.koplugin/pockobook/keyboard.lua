--[[--
KOReader's on-screen keyboard, drawn like the firmware's (the `stock-comment-view`
capture). The firmware draws its keyboard natively, not in QML, so sizes come from the
capture:

- The keyboard white, a black line along its top, the keys dp(9.66) below it and dp(9.2)
  above the bottom. The firmware's word suggestions strip, between the line and the
  keys, is left out: KOReader has no suggestions (`stock-keyboard-suggest`).
- Keys dp(48.7) x dp(55.6), dp(8.3) apart, dp(9.66) in from the screen's edges: white,
  a 1 px #A3A3A3 border, corners rounded dp(1.84).
- Letters in Roboto Bold, about 10 pt. Other labels ("?123") in the body size, regular.
- The space bar shows the layout's language in #555555 ("English").
- Shift, backspace, the globe and Enter are the theme's keyboard_* icons. Enter is a
  black key with the icon white (keyboard_return_in).
- A pressed key is black with its label white (the icons' _inv versions). Shift on for
  one letter changes only the letters; caps lock (shift tapped twice, or held) shows
  keyboard_caps_lock (`stock-keyboard-caps`).
- KOReader's second symbol on a key (what a swipe up types) small at its top right, #555555.

English has the firmware's four rows and two symbol pages (keyboard_en.lua), in place of
KOReader's layout. Other languages keep KOReader's layouts (the number row, the arrows),
drawn the same way. KOReader still handles taps, swipes, holds and the accent popups.
Its SYM key (⌥) is labelled "?123" as the firmware's is, "ABC" on the symbols.

Hooks: VirtualKeyboard.addKeys sets the sizes before KOReader lays the keys out, then
takes over the keyboard frame's painting. VirtualKey.init gives each key's frame a paintTo
of its own. KOReader repaints a pressed key by painting that frame alone
(VirtualKey:update_keyboard), and marks it pressed with inner_bordersize, so the frame is
where the drawing has to go. InputText's repaint after each edit asks for a "ui" refresh,
made "fast" while this keyboard is up (see asFast).

Night mode: every fill goes through Draw.fill (see draw.lua). The keyboard covers a third
of the screen, and KOReader's own fills of that size take the slow per-pixel path when
the screen is inverted.

Only while a book is open: the plugin skins the reader, and the file manager keeps
KOReader's keyboard.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

local Draw = require("pockobook/draw")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local Keyboard = {}

local BORDER = Blitbuffer.Color8(0xA3)
local SPACE_TEXT = Blitbuffer.Color8(0x55)

-- KOReader's labels for its special keys (the layouts' private-use glyphs)
local SHIFT, CAPS, BACKSPACE = "\u{ED35}", "\u{ED31}", "\u{E76D}"
local GLOBE, ENTER, SYM, SPACE = "🌐", "⮠", "⌥", "_"
-- The firmware's key to its second symbols page (keyboard_en.lua)
local SYMBOLS2 = "=\\<"

local StockEnglish = require("pockobook/keyboard_en")
-- Where KOReader requires its layouts from: the firmware's English is put there, under a
-- name of its own, for keyboards to load in place of KOReader's
local STOCK_EN = "pockobook_en_keyboard"
package.loaded["ui/data/keyboardlayouts/" .. STOCK_EN] = StockEnglish

-- (In the plugin's own apps there is no book to tell by: Keyboard.everywhere)
local everywhere = false
local function active()
    if everywhere then return true end
    local ReaderUI = package.loaded["apps/reader/readerui"]
    return ReaderUI and ReaderUI.instance ~= nil
end

-- Above the keys: the black line, the keys dp(9.66) down. Below them, dp(9.2). (The
-- firmware has its word suggestions between the line and the keys, `stock-keyboard` and
-- `stock-keyboard-suggest`: a strip dp(49.7) high and a #555555 line. KOReader has no
-- suggestions, so the strip is left out; the comment dialog takes its height.)
local TOP, BOTTOM = 9.66, 9.2
Keyboard.STRIP = 49.7

-- The geometry, for a keyboard of n rows: keys as tall as the firmware's (shorter in
-- landscape: `stock-comment-landscape`), unless that would take more than half the
-- screen's height. KOReader's layouts have a
-- row more than the firmware's (its number row).
local function sizes(rows)
    local gap = dp(8.3)
    local margin = dp(9.66)
    local key_h = Screen:getWidth() > Screen:getHeight() and dp(44.6) or dp(55.6)
    local most = math.floor(Screen:getHeight() * 0.5)
    local fit = math.floor((most - dp(TOP) - dp(BOTTOM) - (rows - 1) * gap) / rows)
    return gap, margin - gap, math.min(key_h, fit)
end

-- A box with all four corners rounded: filled, then a 1 px outline. Corners pixel by
-- pixel through Draw.pixel (draw.lua, "Two device pitfalls", 1).
local function roundedBox(bb, x, y, w, h, r, color, fill)
    Draw.fill(bb, x + r, y, w - 2 * r, h, fill)
    Draw.fill(bb, x, y + r, r, h - 2 * r, fill)
    Draw.fill(bb, x + w - r, y + r, r, h - 2 * r, fill)
    Draw.fill(bb, x + r, y, w - 2 * r, 1, color)
    Draw.fill(bb, x + r, y + h - 1, w - 2 * r, 1, color)
    Draw.fill(bb, x, y + r, 1, h - 2 * r, color)
    Draw.fill(bb, x + w - 1, y + r, 1, h - 2 * r, color)
    Draw.corner(bb, x, y, r, r, false, false, color, fill)
    Draw.corner(bb, x + w - r, y, r, r, true, false, color, fill)
    Draw.corner(bb, x, y + h - r, r, r, false, true, color, fill)
    Draw.corner(bb, x + w - r, y + h - r, r, r, true, true, color, fill)
end

-- What a key shows: an icon (name, pressed name, black key) or text (text, face, colour)
local function look(key)
    local kb = key.keyboard
    local label = key.label
    if label == SHIFT then
        -- Shift on for one letter looks the same: only the letters change
        return { icon = "keyboard_shift" }
    elseif label == CAPS then
        return { icon = "keyboard_caps_lock" }
    elseif label == SYMBOLS2 then
        return { icon = "keyboard_symbols_layer" }
    elseif label == BACKSPACE then
        return { icon = "keyboard_backspace" }
    elseif label == GLOBE then
        return { icon = "keyboard_language" }
    elseif label == ENTER then
        return { icon = "keyboard_return_in", black = true }
    elseif label == SYM and kb.symbolmode_keys[label] ~= nil then
        return { text = kb.symbolmode and "ABC" or "?123", face = Theme.face("body") }
    elseif label == SPACE and key.key == " " then
        local Language = require("ui/language")
        local name = Language:getLanguageName(G_reader_settings:readSetting("keyboard_layout") or "en")
        return { text = name, face = Theme.face("body"), color = SPACE_TEXT }
    elseif key.icon then
        -- KOReader's own drawing of a layout's icon
        return { own = true }
    end
    local face = Theme.facePoints(10, true)
    if #label > 1 and label:find("^[%w%p ]+$") then face = Theme.face("body") end -- words: "Äéß", "ABC"
    -- KOReader's second symbol (what a swipe up types), small at the top right
    return { text = label, face = face, alt = key.alt_label }
end

-- A rounded outline only, 1 px, its corners radius r
local function outlineBox(bb, x, y, w, h, r, color)
    Draw.fill(bb, x + r, y, w - 2 * r, 1, color)
    Draw.fill(bb, x + r, y + h - 1, w - 2 * r, 1, color)
    Draw.fill(bb, x, y + r, 1, h - 2 * r, color)
    Draw.fill(bb, x + w - 1, y + r, 1, h - 2 * r, color)
    Draw.corner(bb, x, y, r, r, false, false, color)
    Draw.corner(bb, x + w - r, y, r, r, true, false, color)
    Draw.corner(bb, x, y + h - r, r, r, false, true, color)
    Draw.corner(bb, x + w - r, y + h - r, r, r, true, true, color)
end

local function paintKey(key, frame, bb, x, y)
    local w, h = key.width, key.height
    frame.dimen = Geom:new{ x = x, y = y, w = w, h = h }
    local l = key.pockobook_look
    -- The firmware outlines a pressed key rather than filling it, in day and night mode:
    -- the key as it is, a thick outline round it (and less of the screen to change, quicker)
    local outlined = (frame.inner_bordersize or 0) > 0
    local black = l.black
    local r = dp(1.84)
    roundedBox(bb, x, y, w, h, r, black and Theme.BLACK or BORDER, black and Theme.BLACK or Theme.WHITE)
    local rect = frame.dimen
    if l.icon then
        if not Draw.icon(bb, l.icon, rect) then
            Draw.text(bb, key.label, Theme.face("body"), rect, nil, black and Theme.WHITE or Theme.BLACK)
        end
    elseif l.own then
        -- KOReader's label widget, centred in the key
        local content = frame[1]
        if content then
            local cs = content:getSize()
            content:paintTo(bb, x + math.floor((w - cs.w) / 2), y + math.floor((h - cs.h) / 2))
        end
    else
        local color = l.color or Theme.BLACK
        if black then color = Theme.WHITE end
        Draw.text(bb, l.text, l.face, Geom:new{ x = x + dp(2), y = y, w = w - dp(4), h = h }, nil, color)
        if l.alt then
            local face = Theme.face("body_small")
            local th = math.floor(face.size * 1.4)
            Draw.text(bb, l.alt, face, Geom:new{ x = x + dp(2), y = y + dp(1), w = w - dp(5), h = th }, "right",
                black and Theme.WHITE or SPACE_TEXT)
        end
    end
    if outlined then
        local color = l.black and Theme.WHITE or Theme.BLACK
        for k = 0, dp(1.38) - 1 do
            outlineBox(bb, x + k, y + k, w - 2 * k, h - 2 * k, math.max(0, r - k), color)
        end
    end
end

-- The key class isn't one of the module's exports: it's an upvalue of addKeys, which
-- makes the keys
local function keyClass(add_keys)
    for i = 1, 60 do
        local name, value = debug.getupvalue(add_keys, i)
        if not name then break end
        if name == "VirtualKey" then return value end
    end
end

-- Each key's frame paints the key
-- Shift tapped twice: caps lock, as the firmware's. KOReader's tap on shift is on for one
-- letter and a second tap turns it off (caps lock is a hold), so a second tap soon after
-- the first locks it instead. The key is rebuilt by the first tap (setLayer lays the keys
-- out again), so the first tap's time is kept on the keyboard.
local DOUBLE_TAP = time.s(0.7)
local function doubleTapShift(key)
    local kb = key.keyboard
    if key.label ~= SHIFT or kb.symbolmode or not key.callback then return end
    local own_callback = key.callback
    key.callback = function()
        local last = kb.pockobook_shift_tapped
        kb.pockobook_shift_tapped = nil
        if kb.shiftmode and kb.release_shift and last and time.since(last) < DOUBLE_TAP then
            kb.release_shift = false
            kb.shiftmode = false
            return kb:setLayer("Shift")
        end
        own_callback()
        if kb.shiftmode then kb.pockobook_shift_tapped = time.now() end
    end
end

-- KOReader's "ui" refreshes asked for while fn runs, made "fast" instead: on a PocketBook
-- "ui" is InkView's PartialUpdate and "fast" its DynamicUpdate, quick enough to keep up
-- with typing, and a line of typed text is only black and white
local function asFast(fn, ...)
    local own = UIManager.setDirty
    UIManager.setDirty = function(um, widget, mode, ...)
        if mode == "ui" then
            mode = "fast"
        elseif type(mode) == "function" then
            local refresh = mode
            mode = function()
                local m, region, dither = refresh()
                if m == "ui" then m = "fast" end
                return m, region, dither
            end
        end
        return own(um, widget, mode, ...)
    end
    local result = { pcall(fn, ...) }
    UIManager.setDirty = own
    if not result[1] then error(result[2], 0) end
    return unpack(result, 2)
end

-- A key still shown pressed as its keyboard goes, or lays its keys out again: forgotten
-- without being drawn. Its let-go, which comes by itself three seconds after a touch that
-- had no other end, paints the key straight on the screen, over whatever is there by then
local function forgetTouched(kb)
    local key = kb.pockobook_touched_key
    if not key then return end
    kb.pockobook_touched_key = nil
    key.pockobook_touched = nil
    UIManager:unschedule(key.pockobook_let_go)
end

local function patchKeyClass(VirtualKey)
    -- Pressed as the finger comes down, as the firmware's keys are. KOReader only knows a
    -- tap once the finger is lifted, then shows the press, yields 1 ms and lets it go: the
    -- panel, a couple of hundred ms behind, often never shows it. The press is shown on
    -- touch instead, and let go when the touch ends, however it ends
    local function letGo(key)
        if not key.pockobook_touched then return end
        key.pockobook_touched = nil
        if key.keyboard.pockobook_touched_key == key then key.keyboard.pockobook_touched_key = nil end
        UIManager:unschedule(key.pockobook_let_go)
        key:invert(false)
    end
    local own_init = VirtualKey.init
    VirtualKey.init = function(key, ...)
        own_init(key, ...)
        if not (key.keyboard and key.keyboard.pockobook_styled) then return end
        key.pockobook_look = look(key)
        doubleTapShift(key)
        local frame = key[1]
        frame.paintTo = function(f, bb, x, y) paintKey(key, f, bb, x, y) end
        key.ges_events.TouchKey = { GestureRange:new{ ges = "touch", range = key.ges_events.TapSelect[1].range } }
        -- A touch that never became a tap, hold or release (slid off the key, say)
        key.pockobook_let_go = function() letGo(key) end
    end
    VirtualKey.onTouchKey = function(key)
        if not key.pockobook_let_go or not key.flash_keyboard or key.skiptap then return false end
        -- Another key still shown pressed (its touch slid off it and ended elsewhere) is let
        -- go, drawn, now; this one touched again while it is, only its timer starts anew
        local other = key.keyboard.pockobook_touched_key
        if other and other ~= key then
            letGo(other)
        elseif other == key then
            UIManager:unschedule(key.pockobook_let_go)
        end
        key.pockobook_touched = true
        key.keyboard.pockobook_touched_key = key
        key:invert(true)
        UIManager:scheduleIn(3, key.pockobook_let_go)
        return false
    end
    local own_tap = VirtualKey.onTapSelect
    VirtualKey.onTapSelect = function(key, skip_flash, ...)
        if not key.pockobook_touched then return own_tap(key, skip_flash, ...) end
        -- Shown since the touch: let go before the key's action (which may lay out other
        -- keys), and no flash of KOReader's
        letGo(key)
        return own_tap(key, true, ...)
    end
    for _, name in ipairs({ "onHoldSelect", "onHoldReleaseKey", "onPanReleaseKey", "onSwipeKey" }) do
        local own = VirtualKey[name]
        if own then
            VirtualKey[name] = function(key, ...)
                letGo(key)
                return own(key, ...)
            end
        end
    end
end

-- Keys with nothing on them, a row's last (the firmware's English has nine letters on
-- its second row and ten symbols: keyboard_en.lua), taken out of the row and the
-- keyboard's layout, so the row's other keys centre as the firmware's
local function removeBlankKeys(kb, frame)
    local rows = frame[1] and frame[1][1]
    if not rows then return end
    local r = 0
    for _, row in ipairs(rows) do
        if row.resetLayout and row[1] and row[1].keyboard then
            r = r + 1
            local last = row[#row]
            if last.label == "" and last.key == "" and #row > 1 then
                table.remove(row) -- the key
                table.remove(row) -- the space before it
                row:resetLayout()
                local keys = kb.layout[r]
                if keys and keys[#keys] == last then table.remove(keys) end
                last:free()
            end
        end
    end
    rows:resetLayout()
end

-- The board as last painted (see addKeys), let go
local function freeBoard(kb)
    if kb.pockobook_board then
        kb.pockobook_board.buf:free()
        kb.pockobook_board = nil
    end
end

-- Whether a key shows pressed (KOReader's inner_bordersize, see the header)
local function anyPressed(kb)
    for _i, row in ipairs(kb.layout or {}) do
        for _j, key in ipairs(row) do
            if key[1] and (key[1].inner_bordersize or 0) > 0 then return true end
        end
    end
    return false
end

--- The plugin's keyboard whether a book is open or not: for the plugin's own apps
--- (appscreen.lua), which are never KOReader's file browser.
function Keyboard.everywhere()
    everywhere = true
end

function Keyboard.install()
    local VirtualKeyboard = require("ui/widget/virtualkeyboard")
    if VirtualKeyboard.pockobook_keyboard then return end
    VirtualKeyboard.pockobook_keyboard = true
    local own_add = VirtualKeyboard.addKeys
    local VirtualKey = keyClass(own_add)
    if not VirtualKey then
        logger.warn("PocKoBook: KOReader's keyboard has changed, it keeps its own look")
        return
    end
    patchKeyClass(VirtualKey)

    -- The text, as it's typed, refreshed fast; its first drawing is the dialog's own
    local InputText = require("ui/widget/inputtext")
    local own_text_box = InputText.initTextBox
    InputText.initTextBox = function(it, ...)
        if it._frame and it.keyboard and it.keyboard.pockobook_styled then
            return asFast(own_text_box, it, ...)
        end
        return own_text_box(it, ...)
    end

    -- The firmware's English in place of KOReader's, while a book is open: an instance's
    -- own map of languages to layouts, KOReader's with English changed
    local own_init = VirtualKeyboard.init
    local stock_map = setmetatable({ en = STOCK_EN }, { __index = VirtualKeyboard.lang_to_keyboard_layout })
    VirtualKeyboard.init = function(kb, ...)
        kb.lang_to_keyboard_layout = active() and stock_map or nil
        return own_init(kb, ...)
    end

    -- The firmware's ?123 and ABC always open its first symbols page and come back to
    -- lower case: in its English, they turn shift off (its second page is KOReader's
    -- symbols with shift)
    local own_set_layer = VirtualKeyboard.setLayer
    VirtualKeyboard.setLayer = function(kb, key, ...)
        if key == "Sym" and kb.KEYS == StockEnglish.keys then kb.shiftmode = false end
        return own_set_layer(kb, key, ...)
    end

    -- The keyboard going. KOReader's own (v2026.07.1) asks for a flashing refresh of the
    -- keyboard's place, read from the keyboard only when the screen is next drawn, and
    -- notes it's no longer visible. On the reader (2026-12-09) the keyboard stayed on the
    -- screen after a note was saved, and after the page number box's Skim, until a page was
    -- turned: its place was never shown again. So for this keyboard the place it was last
    -- drawn at (kept by its frame's painting, in addKeys) is asked for here, outright, with
    -- everything under it drawn again, and without the flash (the user's: the keyboard's
    -- going wasn't smooth).
    local own_close = VirtualKeyboard.onCloseWidget
    VirtualKeyboard.onCloseWidget = function(kb, ...)
        forgetTouched(kb)
        freeBoard(kb)
        local at = kb.pockobook_at
        kb.pockobook_at = nil
        if not (at and kb.pockobook_styled) then return own_close(kb, ...) end
        kb.visible = false
        local place = Geom:new{ x = at.x, y = at.y, w = at.w, h = at.h }
        UIManager:setDirty("all", function() return "ui", place end)
    end

    -- The keyboard's sizes, before KOReader lays out the keys, then its frame
    VirtualKeyboard.addKeys = function(kb, ...)
        if not active() then
            kb.pockobook_styled = nil
            kb.key_padding, kb.padding = nil, nil -- the class's own again
            return own_add(kb, ...)
        end
        kb.pockobook_styled = true
        -- The keys are laid out again (another layer, shift): the kept board is out of
        -- date, and so is a key shown pressed
        forgetTouched(kb)
        freeBoard(kb)
        local rows = #kb.KEYS
        local gap, pad, key_h = sizes(rows)
        kb.key_padding = gap
        kb.padding = pad
        kb.height = rows * key_h + (rows + 1) * gap + 2 * pad
        local result = own_add(kb, ...)
        local frame = kb[1] and kb[1][1]
        if frame then
            removeBlankKeys(kb, frame)
            -- Its border white (it keeps the keys where KOReader put them), its
            -- background ours
            frame.color = Theme.WHITE
            frame.background = nil
            -- The margins above and below the keys: the keys sit gap below the
            -- frame's top padding (KOReader centres them in it)
            frame.padding_top = dp(TOP) - gap
            frame.padding_bottom = dp(BOTTOM) - gap
            frame.dimen = frame:getSize()
            kb.dimen = frame.dimen
            local own_paint = frame.paintTo
            frame.paintTo = function(f, bb, x, y)
                local size = f:getSize()
                -- Where it is on the screen, for when it goes (onCloseWidget)
                kb.pockobook_at = { x = x, y = y, w = size.w, h = size.h }
                -- KOReader repaints the board whenever anything under it is (the text
                -- box above it, at every letter typed): the board as last painted, while
                -- it can't have changed, rather than every key again
                local board = kb.pockobook_board
                local pressed = anyPressed(kb)
                if board and not pressed and board.x == x and board.y == y
                        and board.inverse == bb:getInverse() and board.type == bb:getType() then
                    Draw.copyRaw(bb, board.buf, x, y, 0, 0, size.w, size.h)
                    return
                end
                Draw.fill(bb, x, y, size.w, size.h, Theme.WHITE)
                own_paint(f, bb, x, y)
                Draw.fill(bb, x, y, size.w, 1, Theme.BLACK)
                -- Kept unless a key shows pressed (its press and release repaint it alone)
                if pressed then return end
                freeBoard(kb)
                local buf = Draw.buffer(size.w, size.h, bb)
                Draw.copyRaw(buf, bb, 0, 0, x, y, size.w, size.h)
                kb.pockobook_board = { buf = buf, x = x, y = y, inverse = bb:getInverse(), type = bb:getType() }
            end
        end
        return result
    end
end

return Keyboard
