--[[--
Fast copies between screen buffers, with JIT-compiled loops over the raw bytes, but only
where KOReader's own copy would go through its generic Lua blitter (draw.lua's
Draw.blitFrom uses it).

Where KOReader has no dedicated loop for a pair of buffers (a 24-bit PocketBook's RGB24
screen and RGB32 pages, with its C blitter off; or two buffers whose inverted flags
differ, as the screen's and a picture's in KOReader's own night mode), its blitFrom ends in
BB:blitDefault, one per-pixel loop shared by every such copy in the app. That loop is slow,
and worse, its compiled trace is specialised to the invert flag it first ran with: after
night mode flips the screen's flag, every such copy runs about five times slower until
LuaJIT next flushes its traces (koreader/koreader#16449).

FastBlit doesn't decide by version. The first time it sees a kind of copy (types, flags,
rotation, C blitter on or off), it asks KOReader: it runs KOReader's own blitFrom on two
tiny buffers of that kind, with a call hook watching for blitDefault, and keeps the
answer. It copies only when KOReader would have used blitDefault; everything KOReader has
better code for (its C blitter, its dedicated Lua loops) is left to KOReader.

FastBlit.copy does, between unrotated buffers:
- the same type, both flagged alike: a memcpy a row;
- the same type, flagged differently (night mode): each byte inverted (alpha kept);
- RGB32 or 8-bit grey to RGB24 or RGB32, inverted or not, as KOReader's copy converts
  (RGB32's alpha dropped, grey to equal r, g, b, RGB24 to RGB32 opaque).
Anything else (rotated buffers, 4-bit and 16-bit types) is left to KOReader's own blitFrom.
]]

local ffi = require("ffi")
local Blitbuffer = require("ffi/blitbuffer")

local FastBlit = {}

local BB8, BB8A, RGB16 = Blitbuffer.TYPE_BB8, Blitbuffer.TYPE_BB8A, Blitbuffer.TYPE_BBRGB16
local RGB24, RGB32 = Blitbuffer.TYPE_BBRGB24, Blitbuffer.TYPE_BBRGB32

-- Bytes a pixel, for the types copied a row at a time
local BYTES = { [BB8] = 1, [BB8A] = 2, [RGB16] = 2, [RGB24] = 3, [RGB32] = 4 }

local u8p = ffi.typeof("uint8_t *")

-- One row, a pixel at a time, from type st to type dt (both 8-bit grey or RGB), inverted
-- or not. Each case is its own loop, so LuaJIT compiles each to straight code.
local function convertRow(d, s, n, st, dt, inv)
    if st == RGB32 and dt == RGB24 then
        if inv then
            for i = 0, n - 1 do
                local si, di = i * 4, i * 3
                d[di] = 255 - s[si]; d[di + 1] = 255 - s[si + 1]; d[di + 2] = 255 - s[si + 2]
            end
        else
            for i = 0, n - 1 do
                local si, di = i * 4, i * 3
                d[di] = s[si]; d[di + 1] = s[si + 1]; d[di + 2] = s[si + 2]
            end
        end
    elseif st == RGB24 and dt == RGB32 then
        if inv then
            for i = 0, n - 1 do
                local si, di = i * 3, i * 4
                d[di] = 255 - s[si]; d[di + 1] = 255 - s[si + 1]; d[di + 2] = 255 - s[si + 2]; d[di + 3] = 255
            end
        else
            for i = 0, n - 1 do
                local si, di = i * 3, i * 4
                d[di] = s[si]; d[di + 1] = s[si + 1]; d[di + 2] = s[si + 2]; d[di + 3] = 255
            end
        end
    elseif st == BB8 and dt == RGB24 then
        if inv then
            for i = 0, n - 1 do
                local v, di = 255 - s[i], i * 3
                d[di] = v; d[di + 1] = v; d[di + 2] = v
            end
        else
            for i = 0, n - 1 do
                local v, di = s[i], i * 3
                d[di] = v; d[di + 1] = v; d[di + 2] = v
            end
        end
    elseif st == BB8 and dt == RGB32 then
        if inv then
            for i = 0, n - 1 do
                local v, di = 255 - s[i], i * 4
                d[di] = v; d[di + 1] = v; d[di + 2] = v; d[di + 3] = 255
            end
        else
            for i = 0, n - 1 do
                local v, di = s[i], i * 4
                d[di] = v; d[di + 1] = v; d[di + 2] = v; d[di + 3] = 255
            end
        end
    elseif st == dt and inv then
        if st == RGB32 or st == BB8A then
            -- Colours inverted, alpha kept (the alpha is RGB32's fourth byte, BB8A's second)
            local step = st == RGB32 and 4 or 2
            for i = 0, n - 1 do
                local b = i * step
                for c = 0, step - 2 do d[b + c] = 255 - s[b + c] end
                d[b + step - 1] = s[b + step - 1]
            end
        else
            for i = 0, n * BYTES[st] - 1 do d[i] = 255 - s[i] end
        end
    else
        return false
    end
    return true
end

-- What convertRow does (the same type uninverted is a memcpy)
local function handled(st, dt, inv)
    if st == dt then return st ~= RGB16 or not inv end
    return (st == RGB32 and dt == RGB24) or (st == RGB24 and dt == RGB32)
        or (st == BB8 and (dt == RGB24 or dt == RGB32))
end

-- Whether KOReader's blitFrom ends in blitDefault, per kind of copy, asked once
local generic_answers = {}

--- True if KOReader's own dst:blitFrom(src) (no setter) would go through its generic
--- per-pixel blitDefault for buffers like these: same types, invert flags and rotations,
--- with KOReader's C blitter as it is now. Asked of KOReader itself, once per kind.
function FastBlit.generic(dst, src)
    local st, dt = src:getType(), dst:getType()
    local si, di = src:getInverse(), dst:getInverse()
    local sr, dr = src:getRotation(), dst:getRotation()
    local cbb = Blitbuffer:getUseCBB() and 1 or 0
    local key = (((((st * 16 + dt) * 2 + si) * 2 + di) * 4 + sr) * 4 + dr) * 2 + cbb
    local answer = generic_answers[key]
    if answer == nil then
        local s, d = Blitbuffer.new(2, 2, st), Blitbuffer.new(2, 2, dt)
        s:setInverse(si)
        d:setInverse(di)
        s:setRotation(sr)
        d:setRotation(dr)
        local blitDefault = s.blitDefault
        local seen = false
        local hook, mask, count = debug.gethook()
        -- With a hook set LuaJIT runs uncompiled, so a compiled caller can't skip the hook
        debug.sethook(function()
            if debug.getinfo(2, "f").func == blitDefault then seen = true end
        end, "c")
        local ok = pcall(d.blitFrom, d, s, 0, 0, 0, 0, 2, 2)
        debug.sethook(hook, mask, count)
        s:free()
        d:free()
        answer = ok and seen
        generic_answers[key] = answer
    end
    return answer
end

--- dst:blitFrom(src, dest_x, dest_y, offs_x, offs_y, w, h), fast, when KOReader's own
--- would be its generic per-pixel copy: returns true if it was done, false to leave it to
--- KOReader's blitFrom. Bounds as KOReader's.
function FastBlit.copy(dst, src, dest_x, dest_y, offs_x, offs_y, w, h)
    local st, dt = src:getType(), dst:getType()
    local inv = dst:getInverse() ~= src:getInverse()
    if not (BYTES[st] and BYTES[dt] and handled(st, dt, inv)) then return false end
    if dst:getRotation() ~= 0 or src:getRotation() ~= 0 then return false end
    if not FastBlit.generic(dst, src) then return false end
    w, h = w or src:getWidth(), h or src:getHeight()
    w, dest_x, offs_x = Blitbuffer.checkBounds(w, dest_x or 0, offs_x or 0, dst:getWidth(), src:getWidth())
    h, dest_y, offs_y = Blitbuffer.checkBounds(h, dest_y or 0, offs_y or 0, dst:getHeight(), src:getHeight())
    if w <= 0 or h <= 0 then return true end
    local dp, sp = ffi.cast(u8p, dst.data), ffi.cast(u8p, src.data)
    local ds, ss = dst.stride, src.stride
    local db, sb = BYTES[dt], BYTES[st]
    for row = 0, h - 1 do
        local d = dp + (dest_y + row) * ds + dest_x * db
        local s = sp + (offs_y + row) * ss + offs_x * sb
        if st == dt and not inv then
            ffi.copy(d, s, w * db)
        else
            convertRow(d, s, w, st, dt, inv)
        end
    end
    return true
end

return FastBlit
