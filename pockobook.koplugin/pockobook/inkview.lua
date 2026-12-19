--[[--
The firmware's InkView library, for functions KOReader's ffi/inkview doesn't declare.

InkView.load(feature, cdef, symbols) declares cdef and checks that each of symbols is there
(indexing an ffi library looks the name up, so firmware without one fails now rather than
mid-use). It returns the library, or false off a PocketBook or when that fails, logged
once. The result is kept per feature.
]]

local Device = require("device")
local logger = require("logger")

local InkView = {}

local loaded = {} -- feature -> library or false

function InkView.load(feature, cdef, symbols)
    local lib = loaded[feature]
    if lib ~= nil then return lib end
    lib = false
    if Device:isPocketBook() then
        local ok, res = pcall(function()
            local ffi = require("ffi")
            local iv = require("ffi/inkview")
            ffi.cdef(cdef)
            for _i, name in ipairs(symbols) do
                assert(iv[name], name)
            end
            return iv
        end)
        if ok then lib = res else logger.warn("PocKoBook: no InkView " .. feature .. ":", res) end
    end
    loaded[feature] = lib
    return lib
end

return InkView
