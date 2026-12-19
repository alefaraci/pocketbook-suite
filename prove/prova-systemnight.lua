-- PocKoBook: which night mode a screen is to have (pockobook/systemnight.lua): the PocketBook's
-- dark mode where the firmware tells it, what was kept otherwise.
-- From the repository's root:   luajit prove/prova-systemnight.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["device"] = { isPocketBook = function() return false end }
package.loaded["ui/uimanager"] = {}
package.loaded["logger"] = { info = function() end, warn = function() end }
local SystemNight = require("pockobook/systemnight")

local function screen(night)
    return { night_mode = night, toggleNightMode = function(self) self.night_mode = not self.night_mode end }
end

-- No firmware to ask: what was kept
assert(SystemNight.wanted(true) == true and SystemNight.wanted(false) == false, "no firmware: what was kept")
local s = screen(false)
assert(SystemNight.match(s, true) == true and s.night_mode == true, "no firmware: the screen made as was kept")
assert(SystemNight.match(s, true) == false and s.night_mode == true, "already so: left alone")

-- The firmware's dark mode comes first
local dark = 1
SystemNight.stand_in = {
    hw_is_screen_mode_inverted = function() return dark end,
    hw_set_screen_mode_inverted = function() error("the system's setting is only read here") end,
}
assert(SystemNight.wanted(false) == true, "the system is dark: night, whatever was kept")
s = screen(false)
assert(SystemNight.match(s, false) == true and s.night_mode == true, "the system is dark: the screen turned")
dark = 0
assert(SystemNight.wanted(true) == false, "the system is light: day, whatever was kept")
assert(SystemNight.match(s, true) == true and s.night_mode == false, "the system is light: the screen turned back")
s = screen(nil) -- a screen never turned has no night_mode yet
assert(SystemNight.match(s, true) == false and not s.night_mode, "light and never turned: left alone")

-- The firmware's own inversion (as its apps have it): asked for, what the screen's memory
-- holds is plain again, and pictures are to be stored as negatives while the system is dark
SystemNight.stand_in = nil
s = screen(true)
assert(SystemNight.native(s) == false and s.night_mode == true, "no firmware: the screen stays KOReader's")
assert(SystemNight.negative() == false, "no firmware: pictures as they are")
local capability = 4
dark = 1
SystemNight.stand_in = {
    hw_is_screen_mode_inverted = function() return dark end,
    hw_set_screen_mode_inverted = function() error("the system's setting is only read here") end,
    IvGetAppCapability = function() return capability end,
    IvSetAppCapability = function(value) capability = value end,
}
s = screen(true) -- turned in software as KOReader starts
assert(SystemNight.native(s) == true, "the firmware inverts")
assert(capability == 5, "asked of the firmware, its other capabilities kept")
assert(s.night_mode == false, "the software's inversion undone")
assert(SystemNight.negative() == true, "dark: pictures stored as negatives")
dark = 0
assert(SystemNight.negative() == false, "light: pictures as they are")
assert(SystemNight.native(screen(false)) == true and capability == 5, "asked again: the same")

-- KOReader itself made one of the firmware's: its screen's memory plain again, its night mode
-- kept (KOReader goes by it for pictures), and the device said to invert in hardware
SystemNight.stand_in = nil
local turned_back = 0
local function reader(night)
    local device = { canHWInvert = function() return false end }
    device.screen = screen(night)
    device.screen.bb = { invert = function() turned_back = turned_back + 1 end }
    return device
end
local device = reader(true)
assert(SystemNight.nativeReader(device) == false and turned_back == 0 and device:canHWInvert() == false,
    "no firmware: KOReader's own night mode stays")
capability, dark = 4, 1
SystemNight.stand_in = {
    hw_is_screen_mode_inverted = function() return dark end,
    hw_set_screen_mode_inverted = function() error("the system's setting is only read here") end,
    IvGetAppCapability = function() return capability end,
    IvSetAppCapability = function(value) capability = value end,
}
assert(SystemNight.nativeReader(device) == true and capability == 5, "asked of the firmware")
assert(turned_back == 1 and device.screen.night_mode == true, "the memory plain again, the night mode kept")
assert(device:canHWInvert() == true, "KOReader told the inversion isn't its own to do")
assert(SystemNight.nativeReader(device) == true and turned_back == 1, "asked again: nothing turned twice")
turned_back = 0
assert(SystemNight.nativeReader(reader(false)) == true and turned_back == 0, "by day there's nothing to undo")

-- Pictures kept in memory, made what the screen needs once per change of mode
local flips = 0
local picture = {
    getWidth = function() return 3 end,
    getHeight = function() return 2 end,
    invertRect = function(_self, x, y, w, h)
        assert(x == 0 and y == 0 and w == 3 and h == 2, "the whole picture")
        flips = flips + 1
    end,
}
local record = {}
SystemNight.pictures(record, { picture })
assert(flips == 1 and record.negative == true, "dark: the negative is kept")
SystemNight.pictures(record, { picture })
assert(flips == 1, "the same mode: left alone")
dark = 0
SystemNight.pictures(record, { picture })
assert(flips == 2 and record.negative == false, "light again: turned back")

-- The system's mode taken while KOReader runs: with the firmware inverting, the page is
-- drawn again without the screen's flash (the firmware's own came first)
dark = 1
G_reader_settings = {
    data = { night_mode = false },
    isTrue = function(self, key) return self.data[key] == true end,
    saveSetting = function(self, key, value) self.data[key] = value end,
}
local UIManager, drawn = package.loaded["ui/uimanager"], nil
UIManager.setDirty = function(_self, _what, how) drawn = how end
UIManager.ToggleNightMode = function() end
device = reader(false)
package.loaded["device"].screen = device.screen
SystemNight.nativeReader(device)
SystemNight.follow({})
assert(device.screen.night_mode == true and G_reader_settings.data.night_mode == true, "KOReader's night mode follows")
assert(drawn == "ui", "drawn again without a flash")

print("ok")
