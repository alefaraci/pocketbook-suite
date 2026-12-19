--[[--
PocKoBook: whether the PocketBook is playing music or an audiobook, for the status bar's
icons (statusbar.lua): its own apps go on playing behind KOReader.

libinkview exports the system's state, though its headers don't, as it does the dark
mode's and flight mode's (systemnight.lua, flightmode.lua):
- `int hw_is_player_playing(void)`: non-zero while the music player plays;
- `int hw_is_audio_book_playing(void)`: non-zero while the audiobook player plays.
Their names were found on this reader's firmware by a look through the library's names (a
temporary patch, 2026-12-08). Their arguments and results aren't documented: taken to be as
their siblings' hw_is_flightmode and hw_is_screen_mode_inverted, which the plugin uses.

Each is asked for by itself: firmware with one and not the other still answers for the one.
They only work inside an InkView app such as KOReader. Elsewhere there's no answer and the
status bar is as it was.
]]

local InkView = require("pockobook/inkview")

local Playing = {}

-- What one of the firmware's functions says: true, false, or nil without it
local function ask(name)
    local iv = InkView.load(name, "int " .. name .. "(void);", { name })
    if not iv then return nil end
    return iv[name]() ~= 0
end

--- Whether the music player is playing: true, false, or nil where there's no telling.
function Playing.music()
    return ask("hw_is_player_playing")
end

--- Whether the audiobook player is playing: true, false, or nil where there's no telling.
function Playing.audiobook()
    return ask("hw_is_audio_book_playing")
end

return Playing
