-- PocKoBook: the pictures the PocketBook shows turned off and as it starts
-- (pockobook/powerlogos.lua): how a cover is made to fill the screen, and what is written
-- and handed to the firmware as a book comes in front.
-- From the repository's root:   luajit prove/prova-powerlogos.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p '" .. dir .. "'") == 0, "a folder to try in")

local function exists(path)
    local file = io.open(path)
    if file then file:close() end
    return file ~= nil
end
local function put(path, text)
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
end
local function read(path)
    local file = io.open(path)
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

-- KOReader's own modules: stand-ins
local pocketbook = true
local queue = {} -- what's been asked to be done later
local has_cover = true
local scaled_to, cut_from -- how the cover was last scaled, and where it was cut
local covers_read = 0 -- how many times a book's cover was asked for
package.loaded["device"] = {
    isPocketBook = function() return pocketbook end,
    screen = { getScreenWidth = function() return 1264 end, getScreenHeight = function() return 1680 end },
}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, delay, action) table.insert(queue, { delay, action }) end,
    unschedule = function(_self, action)
        for i = #queue, 1, -1 do
            if queue[i][2] == action then table.remove(queue, i) end
        end
    end,
}
package.loaded["logger"] = { warn = function(...) print("warn", ...) end, info = function() end, dbg = function() end }
package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
package.loaded["util"] = { shell_escape = function(args) return "'" .. args[1] .. "'" end }
package.loaded["ffi/util"] = {
    copyFile = function(from, to) put(to, assert(read(from), "something to copy")) end,
}
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, what)
        if what == "modification" then return 1000 end -- the books aren't there to ask
        if not exists(path) then return nil end
        if what == "mode" then return "file" end
    end,
}
package.loaded["apps/filemanager/filemanagerbookinfo"] = {
    getCoverImage = function()
        covers_read = covers_read + 1
        if not has_cover then return nil end
        return { getWidth = function() return 600 end, getHeight = function() return 800 end, free = function() end }
    end,
}
package.loaded["ui/renderimage"] = {
    scaleBlitBuffer = function(_self, _bb, w, h)
        scaled_to = { w, h }
        return { getWidth = function() return w end, getHeight = function() return h end, free = function() end }
    end,
}
package.loaded["ffi/blitbuffer"] = {
    TYPE_BB8 = 1,
    new = function(w, h)
        return {
            blitFrom = function(_self, _from, _x, _y, x, y) cut_from = { x, y } end,
            writeToFile = function(_self, path) put(path, "picture " .. w .. "x" .. h) end,
            free = function() end,
        }
    end,
}

-- The module as KOReader would load it anew, with what the firmware says stood in
local commands
local function fresh()
    package.loaded["pockobook/powerlogos"] = nil
    local PowerLogos = require("pockobook/powerlogos")
    commands, queue = {}, {}
    for _i, name in ipairs({ "off", "kept", "cover", "want", "drawn" }) do
        PowerLogos.paths[name] = dir .. "/" .. name
        os.remove(PowerLogos.paths[name])
    end
    os.remove(dir .. "/pockobook-bootlogo.last")
    PowerLogos.run = function(command) table.insert(commands, command) end
    return PowerLogos
end
local function later() -- everything asked to be done later, done
    local now = queue
    queue = {}
    for _i, item in ipairs(now) do item[2]() end
end
local book = { document = { file = "/mnt/ext1/Books/Libro.epub" } }
local other = { document = { file = "/mnt/ext1/Books/Altro.epub" } }

local P = fresh()

-- A cover made to fill the screen, cut in the middle of what sticks out
local function same(got, want, what)
    for i = 1, #want do assert(got[i] == want[i], what .. ": " .. table.concat(got, ", ")) end
end
same({ P.fill(600, 800, 1264, 1680) }, { 1264, 1686, 0, 3 }, "a narrower cover: as wide as the screen, cut above and below")
same({ P.fill(1000, 1000, 1264, 1680) }, { 1680, 1680, 208, 0 }, "a square cover: as tall as the screen, cut at the sides")
same({ P.fill(1264, 1680, 1264, 1680) }, { 1264, 1680, 0, 0 }, "a cover of the screen's size: as it is")

-- A book in front: its cover for the turned-off reader and for the start, a moment later
P.inside(book)
assert(not exists(P.paths.off) and #commands == 0, "not at once: opening isn't slowed")
later()
assert(read(P.paths.off) == "picture 1264x1680", "the cover, of the screen's size, where the firmware looks")
assert(read(P.paths.kept) == "picture 1264x1680" and not exists(P.paths.kept .. ".new"), "and where it's kept turned off")
same(scaled_to, { 1264, 1686 }, "the cover scaled to fill")
same(cut_from, { 0, 3 }, "and cut in the middle")
assert(#commands == 1 and commands[1]:find("WriteStartupLogo", 1, true) and commands[1]:find(P.paths.cover, 1, true),
    "the cover handed to the firmware for the start")
assert(read(P.paths.want) == "/mnt/ext1/Books/Libro.epub|1000", "what's wanted for the start, for the hand-over to check")

-- The same book again (back in front): nothing more
P.inside(book)
later()
assert(#commands == 1, "the same book: nothing handed again")

-- Back in the book with /tmp emptied meanwhile: the cover drawn before, not read anew
os.remove(P.paths.off)
local read_before = covers_read
P.inside(book)
later()
assert(exists(P.paths.off) and covers_read == read_before and #commands == 1, "the same cover put back")

-- Another book: its cover, kept in place of the one before, and handed over
put(P.paths.kept, "the cover before")
P.inside(other)
later()
assert(read(P.paths.kept) == "picture 1264x1680", "another book: its cover kept")
assert(#commands == 2 and read(P.paths.want) == "/mnt/ext1/Books/Altro.epub|1000", "and handed over")

-- A book without a cover: the one before stays
has_cover = false
P.inside(book)
later()
assert(exists(P.paths.off) and exists(P.paths.kept) and #commands == 2, "no cover: nothing changes")
has_cover = true

-- The folder can't be written: the rest is done all the same
P = fresh()
P.paths.kept = dir .. "/missing/kept"
package.loaded["logger"].warn = function() end
P.inside(book)
later()
assert(exists(P.paths.off) and #commands == 1, "not kept, but shown and handed over")

-- After a restart, the same book: the start's picture isn't handed again
P = fresh()
put(dir .. "/pockobook-bootlogo.last", "/mnt/ext1/Books/Libro.epub|1000")
P.inside(book)
later()
assert(exists(P.paths.off) and exists(P.paths.kept) and #commands == 0, "after a restart, the same book")

-- KOReader started again with /tmp as it was (not the reader turned off): the same book's
-- cover, drawn before, isn't read from the book again; another book's is, and so is the
-- same book's once its cover in /tmp is gone, or made for another screen
do
    local function again() -- the module anew, the files as they are
        local paths = P.paths
        package.loaded["pockobook/powerlogos"] = nil
        P = require("pockobook/powerlogos")
        for name, path in pairs(paths) do P.paths[name] = path end
        commands, queue = {}, {}
        P.run = function(command) table.insert(commands, command) end
    end
    P = fresh()
    P.inside(book)
    later()
    local read_before = covers_read
    assert(exists(P.paths.drawn))
    os.remove(P.paths.off) -- (as after the firmware's own reader put its cover there, or not)
    again()
    P.inside(book)
    later()
    assert(covers_read == read_before, "the cover in /tmp is the book's: not drawn again")
    assert(read(P.paths.off) == "picture 1264x1680" and read(P.paths.kept) == "picture 1264x1680", "but shown and kept as ever")
    again()
    P.inside(other)
    later()
    assert(covers_read == read_before + 1, "another book: drawn")
    again()
    os.remove(P.paths.cover)
    P.inside(other)
    later()
    assert(covers_read == read_before + 2 and exists(P.paths.cover), "the cover gone from /tmp: drawn")
    again()
    package.loaded["device"].screen.getScreenWidth = function() return 1680 end
    package.loaded["device"].screen.getScreenHeight = function() return 1264 end
    P.inside(other)
    later()
    assert(covers_read == read_before + 3, "made for another screen: drawn")
    package.loaded["device"].screen.getScreenWidth = function() return 1264 end
    package.loaded["device"].screen.getScreenHeight = function() return 1680 end
    -- a book without a cover leaves no note of one
    again()
    has_cover = false
    P.inside(book)
    later()
    assert(not exists(P.paths.drawn))
    has_cover = true
end

-- No book (the document gone before the moment came): nothing, and no error
P = fresh()
local closing = { document = book.document }
P.inside(closing)
closing.document = nil
later()
P.inside(nil)
later()
assert(#commands == 0 and not exists(P.paths.off), "no book: nothing")

-- Off a PocketBook: nothing at all
pocketbook = false
P.inside(book)
later()
assert(#commands == 0 and not exists(P.paths.off), "off a PocketBook: nothing")

os.execute("rm -rf '" .. dir .. "'")
print("ok")
