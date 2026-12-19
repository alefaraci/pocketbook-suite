--[[--
PocKoBook: no old book on the screen when another one is opened from the PocketBook's home
while KOReader is running.

Goes in koreader/patches/, and needs the changed launcher (launchers/koreader.app in the
repository, applications/koreader.app on the reader): one without the other does nothing.

What happened: the launcher wrote the book's path in /tmp/.koreader.open and brought
KOReader to the foreground; the firmware, as it switches to KOReader, shows KOReader's
screen buffer as it is, which still held the old book's page, and it stayed there for the
seconds the new book took to load. (Found with a black square drawn in the buffer while in
the background and never sent to the screen: it was seen on the old book.)

So the buffer has to be ready before the switch. While KOReader is in the background this
looks for that file a few times a second; when a book is asked for, it fills the buffer
with a blank page saying "Loading..." and makes /tmp/.koreader.open.seen. The launcher waits for that file, for a second and a half at
most, before bringing KOReader to the foreground. The rest is KOReader's: it finds the
path, closes the old book and opens the new one.

Nothing is sent to the screen from here, and coming back to KOReader without asking for a
book finds the page as it was. If the book asked for is the one already open, its page is
left alone.

To undo: delete this file and restart KOReader; the launcher then waits its second and a
half for nothing, so put back applications/koreader.app too.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local input = Device.input
local request = os.getenv("KO_PATH_OPEN_BOOK") -- set by the launcher
if not (Device:isPocketBook() and request and input and type(input.handleMiscEv) == "function")
    or input.pockobook_book_switch then
    return
end
input.pockobook_book_switch = true

local seen = request .. ".seen"
local EVERY = 0.2 -- seconds

-- InkView's events for leaving and taking the screen (ffi/inkview_h.lua).
local states = {}
for name, state in pairs{ EVT_HIDE = "background", EVT_BACKGROUND = "background",
                          EVT_SHOW = "foreground", EVT_FOREGROUND = "foreground" } do
    local ok, code = pcall(function() return tonumber(ffi.C[name]) end)
    if ok and code then states[code] = state end
end

-- The book asked for from outside, if there is one: as KOReader reads it in
-- frontend/device/pocketbook/device.lua, without taking the file away.
local function asked()
    local f = io.open(request, "r")
    if not f then return end
    local file = f:read("*line")
    f:close()
    if file and file ~= "" and lfs.attributes(file, "mode") == "file" then
        return file
    end
end

-- A blank page with "Loading..." in the middle, in the font of KOReader's own messages.
-- (A first version drew KOReader's progress bar on it, empty: with a book that opens in a
-- second or two KOReader never draws its own, and the empty one just sat there.)
-- KOReader's bar still comes, over this page, when a load is long.
-- The page's one word, in KOReader's language where it's one this knows (KOReader's own
-- translations have no such string)
local LOADING = { it = "Caricamento..." }
local function loadingText()
    local lang = rawget(_G, "G_reader_settings") and G_reader_settings:readSetting("language")
    return type(lang) == "string" and LOADING[lang:sub(1, 2):lower()] or "Loading..."
end

local function blankPage()
    local Screen = Device.screen
    Screen.bb:fill(require("ffi/blitbuffer").COLOR_WHITE)
    local text = require("ui/widget/textwidget"):new{
        text = loadingText(),
        face = require("ui/font"):getFace("infofont"),
    }
    local size = text:getSize()
    text:paintTo(Screen.bb, math.floor((Screen:getWidth() - size.w) / 2),
        math.floor((Screen:getHeight() - size.h) / 2))
    text:free()
end

local background = false
local look
look = function()
    if not background then return end
    local file = asked()
    if not file then
        UIManager:scheduleIn(EVERY, look)
        return
    end
    local reader = require("apps/reader/readerui").instance
    if reader and reader.document and reader.document.file == file then
        logger.info("PocKoBook: the book asked for from outside is the one open, its page stays")
    else
        local ok, err = pcall(blankPage)
        logger.info("PocKoBook: blank page for the book asked for from outside", ok and "" or err)
    end
    local f = io.open(seen, "w")
    if f then f:close() end
end

local handle = input.handleMiscEv
input.handleMiscEv = function(this, ev)
    local state = states[tonumber(ev.code)]
    if state == "background" and not background then
        background = true
        os.remove(seen)
        UIManager:unschedule(look)
        UIManager:scheduleIn(EVERY, look)
    elseif state == "foreground" then
        background = false
        UIManager:unschedule(look)
    end
    return handle(this, ev)
end
