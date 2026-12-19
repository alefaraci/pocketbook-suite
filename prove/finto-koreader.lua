-- PocKoBook: a stand-in for KOReader and for the plugin's drawing (pockobook/draw.lua,
-- pockobook/theme.lua), to lay out and "paint" the plugin's screens off the reader. Nothing is
-- drawn: every fill, line and text is written down with its place in Fake.calls (a fill's and
-- a text's with their colour, nil for the default), for a trial to check that what a page
-- draws stays inside it and that its text has room.
--
-- The sizes are the reader's (PocketBook Era Lite: 1264 x 1680, the plugin's dp scale
-- 2.175, from KOReader's log), and the text is the plugin's Italian. Text is measured
-- roughly, by a list of how wide Roboto's letters are: the real widths are the fonts' own,
-- known only on the reader.
--
--   local Fake = dofile("prove/finto-koreader.lua")
--   Fake.install()            -- before requiring the plugin's modules

local Fake = { calls = {}, width = 1264, height = 1680, scale = 2.175 }

-- bb: the memory drawn in, if it's a view of the screen's (bb:viewport): then the place is
-- moved onto the screen and cut to the view, as the real view cuts it; nothing is noted
-- for what falls outside it
local function note(kind, x, y, w, h, more, bb)
    local call = more or {}
    local view = bb and bb.view
    if view then
        x, y = x + view.x, y + view.y
        local x2, y2 = math.min(x + w, view.x + view.w), math.min(y + h, view.y + view.h)
        x, y = math.max(x, view.x), math.max(y, view.y)
        if x2 <= x or y2 <= y then return call end
        w, h = x2 - x, y2 - y
    end
    call.kind, call.x, call.y, call.w, call.h = kind, x, y, w, h
    Fake.calls[#Fake.calls + 1] = call
    return call
end

function Fake.reset()
    Fake.calls = {}
end

-- NewsFonts' faces forgotten, as at a fresh start of the plugin (the fonts' folder as it is
-- now): its module's own locals (faces, sizes, logged: emptied; size_scale: forgotten),
-- reached through the upvalues its functions, and the functions they hold, share. For the
-- trials only: the plugin never needs it
local FONT_LOCALS = { faces = true, sizes = true, logged = true, size_scale = true }
function Fake.forgetFonts(NewsFonts)
    local seen, done = {}, {}
    local function walk(fn)
        if seen[fn] then return end
        seen[fn] = true
        local i = 1
        while true do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if FONT_LOCALS[name] then
                debug.setupvalue(fn, i, name ~= "size_scale" and {} or nil)
                done[name] = true
            elseif type(value) == "function" then
                walk(value)
            end
            i = i + 1
        end
    end
    for _name, fn in pairs(NewsFonts) do
        if type(fn) == "function" then walk(fn) end
    end
    for name in pairs(FONT_LOCALS) do assert(done[name], "NewsFonts' " .. name .. " not found") end
end

-- A screen's memory that only keeps count
function Fake.bb()
    local bb = {}
    function bb:getWidth() return Fake.width end
    function bb:getHeight() return Fake.height end
    function bb:paintBorder(x, y, w, h, thick, color) note("border", x, y, w, h, { thick = thick, color = color }, self) end
    function bb:setPixel(x, y) note("pixel", x, y, 1, 1, nil, self) end
    -- A part of the screen to draw in at (0, 0), what's drawn past its edges cut off
    function bb:viewport(x, y, w, h)
        local view = Fake.bb()
        view.view = { x = x, y = y, w = w, h = h }
        function view:getWidth() return w end
        function view:getHeight() return h end
        return view
    end
    return bb
end

-- Roughly how wide Roboto's letters are, in thousandths of the font's size (from memory of
-- its metrics: good enough to tell a label that fits from one that doesn't, no more)
local ADVANCE = {
    A = 652, B = 623, C = 651, D = 656, E = 568, F = 553, G = 681, H = 713, I = 272, J = 552, K = 627, L = 538,
    M = 873, N = 713, O = 688, P = 631, Q = 688, R = 616, S = 593, T = 597, U = 648, V = 636, W = 887, X = 627,
    Y = 601, Z = 599,
    a = 544, b = 561, c = 523, d = 564, e = 530, f = 347, g = 561, h = 551, i = 243, j = 239, k = 507, l = 243,
    m = 876, n = 552, o = 570, p = 561, q = 568, r = 338, s = 516, t = 327, u = 551, v = 484, w = 751, x = 496,
    y = 473, z = 496,
    [" "] = 248, ["%"] = 732, ["/"] = 412, ["."] = 263, [","] = 196, [":"] = 242, ["-"] = 276, ["+"] = 567,
    ["'"] = 174, ["("] = 342, [")"] = 342, ["|"] = 243,
}
-- The text's width in thousandths of the font's size: a digit 562, anything not listed
-- (accented letters, dashes, the ellipsis) 600
local function advance(text)
    local sum = 0
    for char in tostring(text):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        sum = sum + (ADVANCE[char] or (char:match("^%d$") and 562) or 600)
    end
    return sum
end

function Fake.install()
    package.path = "pockobook.koplugin/?.lua;" .. package.path
    local loaded = package.loaded
    -- KOReader has its own json; off the reader, dkjson (MIT, pure Lua) stands in
    loaded["json"] = loaded["json"] or dofile("prove/dkjson.lua")
    loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end }
    -- Not a PocketBook: nothing of the firmware's is asked (pockobook/inkview.lua), so the dark
    -- mode is KOReader's own (pockobook/systemnight.lua)
    -- scaleBySize as KOReader's (ffi/framebuffer.lua) with no dpi set by the user
    loaded["device"] = loaded["device"] or { isPocketBook = function() return false end,
        screen = { getWidth = function() return Fake.width end, getHeight = function() return Fake.height end,
                   scaleBySize = function(_s, px) return math.ceil(px * math.min(Fake.width, Fake.height) / 600) end } }
    loaded["ui/uimanager"] = loaded["ui/uimanager"] or {}

    local Geom = {}
    Geom.__index = Geom
    function Geom:new(o) return setmetatable(o or {}, self) end
    function Geom:intersectWith(r)
        local rw, rh = r.w or 0, r.h or 0
        return self.x < r.x + rw and r.x < self.x + (self.w or 0) and self.y < r.y + rh and r.y < self.y + (self.h or 0)
    end
    -- The smallest rect holding both
    function Geom:combine(r)
        local x, y = math.min(self.x, r.x), math.min(self.y, r.y)
        return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, r.x + r.w) - x,
                         h = math.max(self.y + self.h, r.y + r.h) - y }
    end
    loaded["ui/geometry"] = Geom

    loaded["ffi/blitbuffer"] = {
        gray = function(level) return { gray = level } end,
        COLOR_WHITE = { gray = 0 }, COLOR_BLACK = { gray = 1 },
    }
    loaded["ffi/util"] = {
        template = function(str, ...)
            local args = { ... }
            return (str:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
        end,
    }
    -- The plugin's Italian (pockobook/l10n_it.lua): what the user reads, and longer than the English
    local italian = dofile("pockobook.koplugin/pockobook/l10n_it.lua")
    loaded["pockobook/l10n"] = setmetatable(
        {
            ngettext = function(one, many, n)
                local own = italian[one]
                if type(own) == "table" then return n == 1 and own[1] or own[2] end
                return n == 1 and one or many
            end,
        },
        { __call = function(_self, text) return type(italian[text]) == "string" and italian[text] or text end })
    loaded["pockobook/features"] = {}

    local Theme = { dp_scale = Fake.scale, line = 1 }
    function Theme.dp(v) return math.floor(v * Theme.dp_scale + 0.5) end
    function Theme.fromDesign(px) return Theme.dp(px * 160 / 300) end
    Theme.font_size = { heading = 13.44, body_large = 9.6, body = 8.16, body_small = 7.2, text_in_icons = 6 }
    function Theme.pointsToPixels(pt) return math.floor(pt * Theme.dp_scale * 160 / 72 + 0.5) end
    local faces = {}
    function Theme.facePoints(pt, bold)
        local key = pt .. (bold and "/bold" or "")
        local px = Theme.pointsToPixels(pt)
        -- (size: KOReader's face's, its pixels)
        faces[key] = faces[key] or { px = px, size = px, bold = bold or false }
        return faces[key]
    end
    function Theme.face(style, bold) return Theme.facePoints(Theme.font_size[style], bold) end
    Theme.font_regular, Theme.font_bold = "NotoSans-Regular.ttf", "NotoSans-Bold.ttf"
    function Theme.facePixels(pixels, bold)
        local key = pixels .. "px" .. (bold and "/bold" or "")
        faces[key] = faces[key] or { px = pixels, bold = bold or false,
                                     name = bold and Theme.font_bold or Theme.font_regular }
        return faces[key]
    end
    function Theme.faceItalic(pt)
        local key = pt .. "/italic"
        faces[key] = faces[key] or { px = Theme.pointsToPixels(pt), bold = false, italic = true }
        return faces[key]
    end
    -- A line of KOReader's text is about half as high again as its font's size (the first
    -- page, laid out for 1.2, ran out of room on the reader on 2026-12-08)
    function Theme.faceLineHeight(face) return math.floor(face.px * 1.5 + 0.5) end
    function Theme.lineHeight(style) return Theme.faceLineHeight(Theme.face(style)) end
    function Theme.capTop(face) return math.floor(Theme.faceLineHeight(face) * 0.2) end
    Theme.status_bar_height = Theme.dp(56)
    Theme.header_height = Theme.dp(56) + 1
    Theme.status_bar_height_panel = Theme.dp(55.46)
    Theme.icon_size = Theme.dp(50.57)
    function Theme.headerIconRect(x, y)
        local icon = Theme.icon_size
        local h = Theme.status_bar_height_panel + Theme.line
        return Geom:new{ x = x, y = y + math.floor((h - icon) / 2 + 0.5), w = icon, h = icon }
    end
    Theme.WHITE, Theme.BLACK, Theme.GREY = { gray = 0 }, { gray = 1 }, { gray = 0.5 }
    loaded["pockobook/theme"] = Theme

    local Draw = {}
    function Draw.textWidth(text, face)
        return math.ceil(advance(text) / 1000 * face.px * (face.bold and 1.05 or 1))
    end
    function Draw.text(bb, text, face, rect, align, color)
        local width = Draw.textWidth(text, face)
        note("text", rect.x, rect.y, rect.w, rect.h,
            { text = text, needs = width, cut = width > rect.w, align = align, color = color }, bb)
        return { w = math.min(width, rect.w), h = Theme.faceLineHeight(face) }
    end
    function Draw.fill(bb, x, y, w, h, color) note("fill", x, y, w, h, { color = color }, bb) end
    function Draw.roundedRect(bb, x, y, w, h) note("rounded", x, y, w, h, nil, bb) end
    function Draw.lighten(bb, x, y, w, h) note("fade", x, y, w, h, nil, bb) end
    function Draw.dialogFrame(bb, rect) note("frame", rect.x, rect.y, rect.w, rect.h, nil, bb) end
    function Draw.circle(_bb, cx, cy, r) note("circle", cx - r, cy - r, 2 * r, 2 * r) end
    function Draw.dottedLine(_bb, x, y, w) note("dotted", x, y, w, 1) end
    function Draw.dottedLineDown(_bb, x, y, h) note("dotted", x, y, 1, h) end
    function Draw.icon(bb, name, rect) note("icon", rect.x, rect.y, rect.w, rect.h, { name = name }, bb) end
    function Draw.iconScaled(bb, name, rect, factor)
        note("icon", rect.x, rect.y, rect.w, rect.h, { name = name, factor = factor }, bb)
    end
    function Draw.iconTop(bb, name, x, y, w, factor) note("icon", x, y, w, w, { name = name, factor = factor, top = true }, bb) end
    function Draw.copyRaw(_bb, _src, x, y, _ox, _oy, w, h) note("picture", x, y, w, h) end
    function Draw.pixel(_bb, x, y) note("pixel", x, y, 1, 1) end
    function Draw.topRoundedBox(_bb, rect) note("rounded", rect.x, rect.y, rect.w, rect.h) end
    loaded["pockobook/draw"] = Draw

    -- KOReader's fonts: a face by its file's name and size, the size scaled as
    -- Font:getFace scales it (ui/font.lua), one face for one name and pixel size; and lfs,
    -- that tells only whether a file is there
    local font_faces = {}
    loaded["ui/font"] = loaded["ui/font"] or {
        getFace = function(_self, name, size)
            local px = loaded["device"].screen:scaleBySize(size)
            local key = name .. "/" .. px
            font_faces[key] = font_faces[key] or { name = name, px = px, bold = name:find("Bold") ~= nil }
            return font_faces[key]
        end,
    }
    loaded["libs/libkoreader-lfs"] = loaded["libs/libkoreader-lfs"] or {
        attributes = function(path, what)
            assert(what == "mode", "only the mode is asked")
            local file = io.open(path)
            if file then file:close() return "file" end
        end,
    }

    -- KOReader's TextBoxWidget: the text wrapped at spaces to its width, a line of
    -- Draw.text each (a word wider than the box is a line too, and counts as cut)
    local TextBox = {}
    TextBox.__index = TextBox
    function TextBox:new(o)
        o = setmetatable(o or {}, self)
        o.line_height_px = Theme.faceLineHeight(o.face)
        o.lines = {}
        for para in (tostring(o.text or "") .. "\n"):gmatch("(.-)\n") do
            local line = ""
            for word in para:gmatch("%S+") do
                local longer = line == "" and word or line .. " " .. word
                if line ~= "" and Draw.textWidth(longer, o.face) > o.width then
                    o.lines[#o.lines + 1] = line
                    line = word
                else
                    line = longer
                end
            end
            o.lines[#o.lines + 1] = line
        end
        return o
    end
    function TextBox:getSize() return Geom:new{ w = self.width, h = #self.lines * self.line_height_px } end
    function TextBox:paintTo(bb, x, y)
        for i, line in ipairs(self.lines) do
            if line ~= "" then
                Draw.text(bb, line, self.face, Geom:new{ x = x, y = y + (i - 1) * self.line_height_px, w = self.width,
                    h = self.line_height_px }, self.alignment)
            end
        end
    end
    function TextBox:free() end
    loaded["ui/widget/textboxwidget"] = loaded["ui/widget/textboxwidget"] or TextBox

    return { Geom = Geom, Theme = Theme, Draw = Draw }
end

--- What was drawn outside rect, as a list of words for a failed trial's message.
function Fake.outside(rect)
    local out = {}
    for _i, call in ipairs(Fake.calls) do
        if call.x < rect.x or call.y < rect.y or call.x + call.w > rect.x + rect.w or call.y + call.h > rect.y + rect.h then
            out[#out + 1] = string.format("%s%s at %d,%d %dx%d", call.kind, call.text and (" '" .. call.text .. "'") or "",
                call.x, call.y, call.w, call.h)
        end
    end
    return out
end

--- The texts that had less room than they need.
function Fake.cut()
    local out = {}
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "text" and call.cut then
            out[#out + 1] = string.format("'%s' needs %d, has %d", call.text, call.needs, call.w)
        end
    end
    return out
end

--- The texts drawn, for looking one up.
function Fake.texts()
    local out = {}
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "text" then out[#out + 1] = call.text end
    end
    return out
end

return Fake
