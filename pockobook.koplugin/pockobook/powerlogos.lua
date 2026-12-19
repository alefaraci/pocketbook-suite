--[[--
The pictures the PocketBook shows turned off and as it starts: always the cover of the last
book opened in KOReader, wherever the reader is turned off from (the user, 2026-12-17; until
then, with no book in front, a picture of the user's and the firmware's own).

How the firmware works (6.11, tried on the reader on 2026-12-10), with "book cover" chosen
for both logos in its settings:

  - turned off, it shows /tmp/bookcover (a BMP, whatever its name), or without it
    /mnt/ext1/system/logo/bookcover; /tmp is emptied at every start;
  - at the start it shows the picture handed last with "iv2sh WriteStartupLogo", and keeps
    it until another is handed.

So a book's cover, as it comes in front, is written in both places (the second is what is
shown when the reader is turned off without KOReader having been opened since the start) and
handed over for the start. Nothing is done as the book is closed or goes behind. A book
without a cover changes nothing: the cover before stays.

system/logo/bookcover is the one file the plugin writes under system/ besides the library's
database: a picture only, written beside and then put in its place.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local PowerLogos = {}

PowerLogos.paths = {
    -- Where the firmware looks for the cover to show turned off
    off = "/tmp/bookcover",
    -- and where it looks without that one: kept when the reader is turned off
    kept = "/mnt/ext1/system/logo/bookcover",
    -- The cover as written (KOReader only writes a BMP to a name ending so), handed over
    -- for the start
    cover = "/tmp/pockobook-cover.bmp",
    -- Whose cover that is and for what screen, for KOReader started again: beside it in
    -- /tmp, so the two go together when the reader is turned off
    drawn = "/tmp/pockobook-cover.id",
    -- What's wanted for the start, for a hand-over waiting its turn to check
    want = "/tmp/pockobook-bootlogo.want",
    -- One hand-over at a time
    lock = "/tmp/pockobook-powerlogos.lock",
}

-- A book's cover is drawn a moment after the book is in front, so opening isn't slowed
local DELAY_IN = 1
local pending -- what's been asked to be done in a moment
local shown -- the book whose cover is in paths.off
local drawn -- the book whose cover is in paths.cover
local asked -- what was last asked for the start; false until read from the file

local function memoPath()
    -- Not a name ending in .txt: the firmware's library takes that for a book, and shows it
    -- on the home screen
    return require("datastorage"):getSettingsDir() .. "/pockobook-bootlogo.last"
end

local function readAll(path)
    local file = io.open(path)
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

local function forget()
    if pending then
        UIManager:unschedule(pending)
        pending = nil
    end
end

local function inAMoment(delay, action)
    forget()
    pending = function()
        pending = nil
        local ok, err = pcall(action)
        if not ok then logger.warn("PocKoBook: power logos:", err) end
    end
    UIManager:scheduleIn(delay, pending)
end

--- A command for the shell.
function PowerLogos.run(command)
    os.execute(command)
end

--- A picture of iw x ih made to fill sw x sh: its size scaled, and where to cut it from so
-- that the middle is kept.
function PowerLogos.fill(iw, ih, sw, sh)
    local w, h
    if sw * ih >= sh * iw then
        w, h = sw, math.ceil(ih * sw / iw)
    else
        w, h = math.ceil(iw * sh / ih), sh
    end
    return w, h, math.floor((w - sw) / 2), math.floor((h - sh) / 2)
end

-- A picture handed to the firmware for the start, unless it's the one handed last. Behind
-- KOReader's back (it takes a second), one at a time; a hand-over whose turn comes after
-- something else has been wanted does nothing. What's handed is written down, to be known
-- after a restart too.
local function handOver(source, id)
    if asked == nil then asked = readAll(memoPath()) or false end
    if asked == id then return end
    asked = id
    local file = io.open(PowerLogos.paths.want, "w")
    if file then
        file:write(id)
        file:close()
    end
    local quote = function(text) return require("util").shell_escape({ text }) end
    local lock, want = quote(PowerLogos.paths.lock), quote(PowerLogos.paths.want)
    PowerLogos.run("( i=0; while ! mkdir " .. lock .. " 2>/dev/null && [ $i -lt 60 ]; do sleep 1; i=$((i+1)); done; "
        .. "if [ \"$(cat " .. want .. " 2>/dev/null)\" = " .. quote(id) .. " ]; then "
        .. "iv2sh WriteStartupLogo " .. quote(source) .. " > /dev/null 2>&1 && cp " .. want .. " " .. quote(memoPath()) .. "; "
        .. "fi; rmdir " .. lock .. " 2>/dev/null ) &")
end

-- The book's cover, filling the screen, written to path in greys (eight bits a dot, as the
-- firmware's own logos are). false if the book has none.
local function draw(ui, path)
    local cover = require("apps/filemanager/filemanagerbookinfo"):getCoverImage(ui.document)
    if not cover then return false end
    local Blitbuffer = require("ffi/blitbuffer")
    local sw, sh = Device.screen:getScreenWidth(), Device.screen:getScreenHeight()
    local w, h, x, y = PowerLogos.fill(cover:getWidth(), cover:getHeight(), sw, sh)
    cover = require("ui/renderimage"):scaleBlitBuffer(cover, w, h, true)
    local page = Blitbuffer.new(sw, sh, Blitbuffer.TYPE_BB8)
    page:blitFrom(cover, 0, 0, x, y, sw, sh)
    cover:free()
    page:writeToFile(path, "bmp", nil, true)
    page:free()
    return require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
end

-- The cover kept where the firmware looks once /tmp is empty, if it isn't that one already
local function keep()
    local picture, kept = readAll(PowerLogos.paths.cover), PowerLogos.paths.kept
    if not picture or picture == readAll(kept) then return end
    local beside = kept .. ".new"
    local file = io.open(beside, "wb")
    local written = file and file:write(picture)
    written = file and file:close() and written
    if not (written and os.rename(beside, kept)) then
        os.remove(beside)
        logger.warn("PocKoBook: power logos: the cover couldn't be kept in", kept)
    end
end

local function show(ui)
    local file = ui.document and ui.document.file
    if not file then return end
    local lfs = require("libs/libkoreader-lfs")
    local id = file .. "|" .. tostring(lfs.attributes(file, "modification") or 0)
    if shown ~= id or lfs.attributes(PowerLogos.paths.off, "mode") ~= "file" then
        -- KOReader started again on the same book (every time it is left for the home
        -- screen and opened again): the cover it drew before is still in /tmp, and isn't
        -- read from the book, scaled and written once more, a moment after the book is in
        -- front (2026-12-19). A cover of the user's own set meanwhile in KOReader is then
        -- taken at the next book or the next power-on, as within one run of KOReader
        local note = id .. "\n" .. Device.screen:getScreenWidth() .. "x" .. Device.screen:getScreenHeight()
        if drawn == nil and readAll(PowerLogos.paths.drawn) == note then drawn = id end
        -- Coming back to the same book, the cover drawn before is still there: only copied
        if drawn ~= id or lfs.attributes(PowerLogos.paths.cover, "mode") ~= "file" then
            drawn = nil
            os.remove(PowerLogos.paths.drawn)
            if not draw(ui, PowerLogos.paths.cover) then return end
            drawn = id
            local file = io.open(PowerLogos.paths.drawn, "w")
            if file then
                file:write(note)
                file:close()
            end
        end
        require("ffi/util").copyFile(PowerLogos.paths.cover, PowerLogos.paths.off)
        keep()
        shown = id
    end
    handOver(PowerLogos.paths.cover, id)
end

local function guarded(action, ...)
    if not Device:isPocketBook() then return end
    local ok, err = pcall(action, ...)
    if not ok then logger.warn("PocKoBook: power logos:", err) end
end

--- A book is in front (opened, or KOReader back in front): its cover, in a moment.
function PowerLogos.inside(ui)
    guarded(function()
        forget()
        if not (ui and ui.document) then return end
        inAMoment(DELAY_IN, function() show(ui) end)
    end)
end

return PowerLogos
