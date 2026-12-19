--[[--
PocKoBook: the start of the plugin's own apps, "Stats" (statsapp.lua, 2026-12-09), "Quotes"
(quotesapp.lua) and "News" (newsapp.lua, 2026-12-16).

Not KOReader: a small program run by KOReader's own luajit, from KOReader's folder, by the
app's launcher (launchers/Stats.app, launchers/Quotes.app, launchers/News.app). It
starts what of KOReader the app's screen needs (its settings, read only; the device: the
screen, the touch, the keys; its fonts and widgets), shows the screen, and runs until that
closes. KOReader itself may be running or not: each is another app for the firmware, with
its own place in the task manager.

- Nothing of KOReader's own settings is written: they are opened and never saved (two
  programs saving the same file would undo each other's changes). What an app writes is
  said in its screen's module.
- No user patches are applied: they are for KOReader. But for the one that sizes
  KOReader's interface text, if it's there (see below).
- An app's back (or home) button sends it behind (the firmware's GoToBackground), so that
  the next tap on its icon finds it at once; closed from the task manager, it ends.

The start follows KOReader's reader.lua (v2026.07.1), less what a reader needs.

Loaded by the app's own file with its name for the log and its screen's module, which has
open(): loadfile("plugins/pockobook.koplugin/app.lua")("statistics", "pockobook/statsscreen").
]]

local name, screen = ...

io.stdout:setvbuf("line")
os.setlocale("C", "numeric")
local started = os.clock()
io.write("\nPocKoBook ", name, " app, ", os.date("%x-%X"), "\n")

require("setupkoenv")

G_defaults = require("luadefaults"):open()
local DataStorage = require("datastorage")
G_reader_settings = require("luasettings"):open(DataStorage:getDataDir() .. "/settings.reader.lua")
-- KOReader's settings are its own to write
G_reader_settings.flush = function() end
G_reader_settings.close = function() end
G_defaults.flush = function() end
G_defaults.close = function() end

local c_blitter = G_reader_settings:nilOrFalse("dev_no_c_blitter")
if not c_blitter then jit.opt.start("loopunroll=45") end

local language = G_reader_settings:readSetting("language")
local gettext = require("gettext")
if language then gettext.changeLang(language) end

local Blitbuffer = require("ffi/blitbuffer")
Blitbuffer:setUseCBB(c_blitter)
Blitbuffer:enableCBB(c_blitter)

local Device = require("device")
require("document/canvascontext"):init(Device)
require("ui/bidi").setup(language)
local fontmap = G_reader_settings:readSetting("fontmap")
if fontmap ~= nil then
    local Font = require("ui/font")
    for name, face in pairs(fontmap) do Font.fontmap[name] = face end
end

-- KOReader's interface text at the plugin's size, as in KOReader, where the patch for that
-- is installed (patches/2-pockobook-testo-interfaccia.lua): the one patch run here, so that
-- what of KOReader's an app shows (its keyboard, its dictionary window) looks as it does
-- there
local text_patch = "patches/2-pockobook-testo-interfaccia.lua"
if require("libs/libkoreader-lfs").attributes(text_patch, "mode") == "file" then
    local patched, why = pcall(dofile, text_patch)
    if not patched then io.write("PocKoBook ", name, " app: the interface text's patch failed: ", tostring(why), "\n") end
end

local UIManager = require("ui/uimanager")
-- KOReader saves its settings whenever it leaves the screen: not this
UIManager.flushSettings = function() end

package.path = "plugins/pockobook.koplugin/?.lua;" .. package.path
local logger = require("logger")
-- What goes from the screen by itself does, though the reader sleeps between two touches
local awake_ok, awake_why = pcall(function() require("pockobook/awake").install(Device, UIManager) end)
if not awake_ok then logger.warn("PocKoBook " .. name .. " app: not kept awake for its boxes:", awake_why) end
-- Dark as the firmware's own apps are (pockobook/systemnight.lua): the pages are always drawn
-- light and the firmware inverts them while the system is dark, so the mode changes at once
-- even with this behind. The device started in KOReader's night mode as its settings have
-- it: that is undone. On a firmware that can't, the system's mode is followed in software.
local night_ok, night_how = pcall(function()
    local SystemNight = require("pockobook/systemnight")
    if SystemNight.native(Device.screen) then return "the firmware's inversion" end
    SystemNight.match(Device.screen, G_reader_settings:isTrue("night_mode"))
    return "its own night mode " .. tostring(Device.screen.night_mode == true)
end)
logger.info("PocKoBook " .. name .. " app: dark mode by", night_ok and night_how or ("nothing: " .. tostring(night_how)))

-- An error nothing caught, in making the screen too, is written down, and the device is
-- still let go of properly
local ran, code = xpcall(function()
    require(screen).open()
    UIManager:nextTick(function()
        logger.info(string.format("PocKoBook %s app: page up %.1f s of work after the start", name, os.clock() - started))
    end)
    return UIManager:run()
end, debug.traceback)
if not ran then logger.err("PocKoBook " .. name .. " app: ended on an error:", code) end
pcall(Device.exit, Device)
os.exit(ran and type(code) == "number" and code or (ran and 0 or 1), true)
