--[[--
The firmware's English keyboard, as a KOReader layout (keyboard.lua puts it in place of
KOReader's en_keyboard while a book is open). From the `stock-keyboard`,
`stock-keyboard-caps`, `stock-keyboard-symbols` and `stock-keyboard-symbols2` captures:

- Letters: q to p; a to l; shift, z to m, backspace; then ?123, the globe, the space bar,
  the full stop and Enter.
- ?123 (KOReader's symbols, layer 4): 1 to 0; @ # $ _ & - + ( ) /; =\< (to the second
  page), * " ' : ; ! ?, backspace; then ABC, the comma, the space bar, the full stop and
  Enter.
- =\< (layer 3, KOReader's symbols with shift): ~ ` | • √ π ÷ × ¶ Δ; £ € $ ¢ ^ ° = { } \;
  ?123 (back to the first page), % © ® ™ ℅ [ ], backspace; then the same last row.

The two symbol pages are KOReader's symbols with and without shift, so =\< and ?123 on
them are its shift key under other labels. Leaving the symbols (ABC) or going to them
(?123) also turns shift off (keyboard.lua), as the firmware always opens its first page
and comes back to lower case.

The letters and the full stop and comma keep KOReader's own key definitions (en_popup),
so holding one still shows its accents and swipes still type theirs, but their small
second symbols aren't shown, as the firmware shows none. Layer order, as KOReader's:
shifted letters, letters, the second symbols page, the first.
]]

local en_popup = dofile("frontend/ui/data/keyboardlayouts/keypopup/en_popup.lua")

-- KOReader's labels for its special keys (see keyboard.lua)
local SHIFT, BACKSPACE = "\u{ED35}", "\u{E76D}"
local GLOBE, ENTER, SYM = "🌐", "⮠", "⌥"
local SYMBOLS2 = "=\\<"

-- A key definition without its shown second symbol
local function plain(def)
    if type(def) ~= "table" then return def end
    local copy = {}
    for k, v in pairs(def) do copy[k] = v end
    copy.alt_label = nil
    return copy
end

local p = setmetatable({}, { __index = function(_, k) return plain(en_popup[k]) end })

-- A letter key: its capital, then itself, on both symbol pages the given symbols
local function letter(c, sym2, sym1)
    return { p["_" .. c:upper() .. "_"], p["_" .. c .. "_"], sym2, sym1 }
end

local comma = p.cse
local period = p.pco

return {
    min_layer = 1,
    max_layer = 4,
    shiftmode_keys = { [SHIFT] = true },
    symbolmode_keys = { [SYM] = true },
    utf8mode_keys = { [GLOBE] = true },
    keys = {
        -- First row (the symbols' first page: the digits)
        {
            letter("q", "~", "1"),
            letter("w", "`", "2"),
            letter("e", "|", "3"),
            letter("r", "•", "4"),
            letter("t", "√", "5"),
            letter("y", "π", "6"),
            letter("u", "÷", "7"),
            letter("i", "×", "8"),
            letter("o", "¶", "9"),
            letter("p", "Δ", "0"),
        },
        -- Second row: nine letters, ten symbols
        {
            letter("a", "£", "@"),
            letter("s", "€", "#"),
            letter("d", "$", "$"),
            letter("f", "¢", "_"),
            letter("g", "^", "&"),
            letter("h", "°", "-"),
            letter("j", "=", "+"),
            letter("k", "{", "("),
            letter("l", "}", ")"),
            { "", "", "\\", "/" }, -- none on the letters (keyboard.lua takes it out)
        },
        -- Third row
        {
            { { label = SHIFT }, { label = SHIFT }, { SHIFT, label = "?123" }, { SHIFT, label = SYMBOLS2 }, width = 1.5 },
            letter("z", "%", "*"),
            letter("x", "©", "\""),
            letter("c", "®", "'"),
            letter("v", "™", ":"),
            letter("b", "℅", ";"),
            letter("n", "[", "!"),
            letter("m", "]", "?"),
            { label = BACKSPACE, width = 1.5 },
        },
        -- Fourth row
        {
            { label = SYM, width = 1.85 },
            { { label = GLOBE }, { label = GLOBE }, comma, comma, width = 1.1 },
            { label = "_", " ", " ", " ", " ", width = 4.2 },
            { period, period, period, period },
            { label = ENTER, "\n", "\n", "\n", "\n", width = 1.85 },
        },
    },
}
