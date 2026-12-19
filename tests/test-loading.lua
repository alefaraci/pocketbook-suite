-- PocKoBook: every module of the plugin loads, main.lua last, off the reader. In place of
-- KOReader's own modules there are stand-ins that take anything asked of them, so what this
-- catches is the plugin's own: a file that doesn't compile, a require of a module of the
-- plugin's that isn't there any more, something of another module's used as the file loads
-- that the other no longer has. Not what happens once a book is open.
-- From the repository's root:   luajit tests/test-loading.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

-- A stand-in: any field of it is itself, called it gives itself, in sums it counts as 1
local stand_in
local function one() return 1 end
stand_in = setmetatable({}, {
    __index = function(_t, key)
        if key == "extend" or key == "new" then
            return function(_self, o) return setmetatable(o or {}, { __index = stand_in }) end
        end
        return stand_in
    end,
    __call = function() return stand_in end,
    __add = one, __sub = one, __mul = one, __div = one, __mod = one, __unm = one, __pow = one,
    __concat = function() return "" end,
    __lt = function() return false end,
    __le = function() return false end,
    __len = function() return 0 end,
})

-- Everything required that isn't the plugin's or LuaJIT's own is KOReader's: a stand-in
table.insert(package.loaders, 2, function(name)
    if name:match("^pockobook/") or name == "main" or name == "ffi" or name == "bit" then return nil end
    return function() return stand_in end
end)
G_reader_settings, G_defaults = stand_in, stand_in
-- KOReader's own files read by path (the keyboard's popups)
local lua_dofile = dofile
dofile = function(path) return path:match("^frontend/") and stand_in or lua_dofile(path) end
-- Sizes worked out as the files load come from the stand-in screen: rounded as numbers
local function number(v) return type(v) == "number" and v or 1 end
local function numbers(fn)
    return function(...)
        local args = { ... }
        for i = 1, select("#", ...) do args[i] = number(args[i]) end
        return fn(unpack(args, 1, select("#", ...)))
    end
end
math.floor, math.ceil, math.max, math.min = numbers(math.floor), numbers(math.ceil), numbers(math.max), numbers(math.min)

local names = {}
for file in io.popen("ls pockobook.koplugin/pockobook"):lines() do
    local name = file:match("^(.*)%.lua$")
    if name then names[#names + 1] = "pockobook/" .. name end
end
assert(#names > 50, "the plugin's modules weren't found: run from the repository's root")
names[#names + 1] = "main"

local failed = {}
for _i, name in ipairs(names) do
    local ok, err = pcall(require, name)
    if not ok then failed[#failed + 1] = name .. ": " .. tostring(err) end
end
assert(#failed == 0, "these don't load:\n" .. table.concat(failed, "\n"))

-- No file reads or sets a global that isn't Lua's, LuaJIT's or KOReader's: a name left
-- behind by a change (a local taken away, still used further down) is one, and only shows
-- on the reader, when that line runs. From LuaJIT's own listing of each file's bytecode.
local KNOWN = {}
for name in ([[_G assert error getmetatable ipairs next pairs pcall print rawequal rawget rawset
    require select setmetatable tonumber tostring type unpack xpcall string table math os io
    debug coroutine package jit bit dofile loadfile loadstring collectgarbage arg setfenv
    G_reader_settings G_defaults]]):gmatch("%S+") do KNOWN[name] = true end
local strays = {}
local function globalsOf(path)
    for line in io.popen("luajit -bl '" .. path .. "' 2>&1"):lines() do
        local name = line:match('G[GS]ET.-; "([^"]+)"')
        if name and not KNOWN[name] then strays[#strays + 1] = path .. ": " .. name end
    end
end
globalsOf("pockobook.koplugin/main.lua")
globalsOf("pockobook.koplugin/statsapp.lua")
globalsOf("pockobook.koplugin/quotesapp.lua")
globalsOf("pockobook.koplugin/newsapp.lua")
globalsOf("pockobook.koplugin/app.lua")
for _i, name in ipairs(names) do
    if name ~= "main" then globalsOf("pockobook.koplugin/" .. name .. ".lua") end
end
assert(#strays == 0, "globals that aren't Lua's or KOReader's:\n" .. table.concat(strays, "\n"))

-- Each app's file starts a screen that is among the modules loaded above: News' its own
-- (pockobook/newsscreen), not the probe that stood in for it until 2026-12-16
local module = {}
for _i, name in ipairs(names) do module[name] = true end
for app, wanted in pairs{ statsapp = "pockobook/statsscreen", quotesapp = "pockobook/quotesscreen",
                          newsapp = "pockobook/newsscreen" } do
    local file = assert(io.open("pockobook.koplugin/" .. app .. ".lua"))
    local started = file:read("*a"):match('app%.lua"%)%)%(%s*"[^"]*"%s*,%s*"([^"]+)"%s*%)')
    file:close()
    assert(started == wanted and module[started], app .. ".lua starts " .. tostring(started) .. ", not " .. wanted)
end

-- Every switch that main.lua and the modules read is in features.lua, and
-- every one there is read by one of them, or by a patch of PocketBook.KOReader.patches
-- (a repository of its own)
local Features = require("pockobook/features")
local paths = { "pockobook.koplugin/main.lua" }
for _i, name in ipairs(names) do
    if name ~= "main" then paths[#paths + 1] = "pockobook.koplugin/" .. name .. ".lua" end
end
local read = { native_dark = "2-pocketbook-dark-mode.lua (PocketBook.KOReader.patches)" }
for _i, path in ipairs(paths) do
    local file = assert(io.open(path))
    local text = file:read("*a")
    file:close()
    for switch in text:gmatch("Features%.([%a_]+)") do read[switch] = path end
    for switch in text:gmatch('feature = "([%a_]+)"') do read[switch] = path end
end
for switch in pairs(Features) do
    assert(read[switch], "a switch nothing reads: " .. switch)
end
for switch, path in pairs(read) do
    assert(Features[switch] ~= nil, path .. " reads a switch that isn't in features.lua: " .. switch)
end

print("ok")
