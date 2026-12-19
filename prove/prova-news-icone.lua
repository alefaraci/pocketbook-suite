-- PocKoBook: the News app's icons, off the reader: the names icons.lua gives them (Icons.NEWS,
-- all the firmware theme's) and the plugin's own drawings that take the place of those a theme
-- may not have (pockobook.koplugin/icons/pockobook_news_*.svg, Icons.STAND_INS). Each drawing
-- is there, is well-formed XML, has the canvas and the stroke of the plugin's
-- other icons of that size (pockobook_select.svg, pockobook_open_book.svg,
-- pockobook_select_all.svg: 110 px, strokes 3.5 px with round ends and joins), holds only
-- lines, paths and circles inside that canvas (no picture, no text, nothing from another file
-- or place) and weighs a couple of kilobytes at most. Through icons.lua for real, on the
-- stand-in KOReader (prove/finto-koreader.lua) with an ImageWidget that only notes what it is
-- given: each name finds its drawing, inverted in dark mode with the rest of the screen as the
-- plugin's other icons; a name with no drawing gives no icon, raises nothing and says so in
-- the log once; a theme's icon, with a made-up theme that hasn't it, gives the plugin's drawing
-- (one line in the log, once), or no icon where it has none, with a theme that has it (a made-up
-- file, nothing of the firmware's) the theme's, and no line. How the drawings look is only seen on the reader.
-- From the repository's root:   luajit prove/prova-news-icone.lua
local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()

-- A made-up theme's folder, when there is one: taken away at the end, or at a failure
local theme_dir

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        if theme_dir and theme_dir:match("^/.+%.theme$") then os.execute("rm -rf '" .. theme_dir .. "'") end
        os.exit(1)
    end
end

local DIR = "pockobook.koplugin/icons/"
local MODELS = { "pockobook_select", "pockobook_open_book", "pockobook_select_all" }
local MAX_BYTES = 2048
-- What a drawing may hold: the elements, and the attributes of each beyond the group's
local ELEMENTS = {
    path = { d = true }, circle = { cx = true, cy = true, r = true, fill = true },
    polyline = { points = true }, line = { x1 = true, y1 = true, x2 = true, y2 = true },
}

local function slurp(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

-- XML, as much of it as an icon uses, read strictly: a declaration, comments, elements with
-- quoted attributes, nothing but white space between them. Returns the root element
-- ({ name, attrs, children }), or nil and why.
local function parseXml(text)
    local pos, stack, root = 1, {}, nil
    local decl = text:match("^<%?xml[^?]*%?>")
    if not decl then return nil, "no XML declaration first" end
    pos = #decl + 1
    while pos <= #text do
        local space = text:match("^%s+", pos)
        if space then
            pos = pos + #space
        elseif text:sub(pos, pos + 3) == "<!--" then
            local close = text:find("-->", pos + 4, true)
            if not close then return nil, "a comment not closed" end
            if text:sub(pos + 4, close - 1):find("--", 1, true) then return nil, "-- inside a comment" end
            pos = close + 3
        elseif text:sub(pos, pos + 1) == "</" then
            local name, after = text:match("^</([%a_][%w_:%-]*)%s*>()", pos)
            local open = table.remove(stack)
            if not name or not open or open.name ~= name then
                return nil, "a closing tag that doesn't match, at " .. pos
            end
            pos = after
        elseif text:sub(pos, pos) == "<" then
            local name, after = text:match("^<([%a_][%w_:%-]*)()", pos)
            if not name then return nil, "a tag without a name, at " .. pos end
            if root and #stack == 0 then return nil, "a second root element" end
            local element = { name = name, attrs = {}, children = {} }
            pos = after
            while true do
                local key, quote, value, next_pos = text:match("^%s+([%a_][%w_:%-]*)%s*=%s*([\"'])(.-)%2()", pos)
                if not key then break end
                if value:find("[<&]") then return nil, "a raw < or & in an attribute" end
                if element.attrs[key] then return nil, "an attribute twice: " .. key end
                element.attrs[key] = value
                pos = next_pos
            end
            local ending, end_pos = text:match("^%s*(/?>)()", pos)
            if not ending then return nil, "a tag not closed, at " .. pos end
            pos = end_pos
            if #stack > 0 then table.insert(stack[#stack].children, element) else root = element end
            if ending == ">" then table.insert(stack, element) end
        else
            return nil, "text outside a tag, at " .. pos
        end
    end
    if not root then return nil, "no root element" end
    if #stack > 0 then return nil, "an element not closed: " .. stack[#stack].name end
    return root
end

local function sameAttrs(a, b)
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

-- The models: the canvas and the stroke the plugin's icons of this size share
local model_svg, model_g
for _i, name in ipairs(MODELS) do
    local root, why = parseXml(assert(slurp(DIR .. name .. ".svg"), name))
    check(root, name .. ": " .. tostring(why))
    local g = root.children[1]
    check(#root.children == 1 and g.name == "g", name .. ": one group")
    model_svg, model_g = model_svg or root.attrs, model_g or g.attrs
    check(sameAttrs(root.attrs, model_svg) and sameAttrs(g.attrs, model_g), name .. ": the models agree")
end
check(model_svg.width == "110" and model_svg.viewBox == "0 0 110 110" and model_g["stroke-width"] == "3.5"
    and model_g["stroke-linecap"] == "round" and model_g["stroke-linejoin"] == "round" and model_g.fill == "none",
    "the models: 110 px, 3.5 px with round ends and joins, no fill")
print("models: ok")

-- icons.lua for real: the theme's icons aren't there (no firmware, no theme's PNGs), so a
-- name finds the plugin's SVG or nothing. The log kept; ImageWidget notes what it's given
local logged = {}
package.loaded["logger"] = { dbg = function() end, info = function() end, err = function() end,
    warn = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end }
local made = {}
package.loaded["ui/widget/imagewidget"] = {
    new = function(_self, o)
        made[#made + 1] = o
        function o.getSize() return kit.Geom:new{ w = kit.Theme.icon_size, h = kit.Theme.icon_size } end
        return o
    end,
}
kit.Theme.device_dir = os.tmpname() .. ".no-device" -- nowhere
kit.Theme.ICON_DP_SCALE = 300 * 1.16 / 160
local Icons = require("pockobook/icons")

local NEWS = Icons.NEWS
check(type(NEWS) == "table", "icons.lua names the News app's icons")
-- The theme's, by what they stand for
local NAMES = { index = "list_menu", menu = "rss_settings", refresh = "rss_update_all", download = "rss_archive",
                add = "rss_read_last" }
for key, name in pairs(NAMES) do check(NEWS[key] == name, "the " .. key .. "'s: " .. tostring(NEWS[key])) end
for key in pairs(NEWS) do check(NAMES[key], "a name this trial doesn't know: " .. key) end
-- Where the theme hasn't one, the plugin's drawing in its place (none for the article added)
local PLACES = { list_menu = "pockobook_news_index", rss_settings = "pockobook_news_refresh",
                 rss_update_all = "pockobook_news_refresh", rss_archive = "pockobook_news_download" }
check(type(Icons.STAND_INS) == "table", "the stand-ins")
for name, drawing in pairs(PLACES) do
    check(Icons.STAND_INS[name] == drawing, name .. "'s stand-in: " .. tostring(Icons.STAND_INS[name]))
end
for name in pairs(Icons.STAND_INS) do check(PLACES[name], "a stand-in this trial doesn't know: " .. name) end
local DRAWINGS = { "pockobook_news_index", "pockobook_news_refresh", "pockobook_news_download" }
local seen = {}
for _i, name in ipairs(DRAWINGS) do seen[name] = true end
print("names: ok")

-- The drawings -------------------------------------------------------------------------------------
local function numbersIn(value)
    local out = {}
    for n in value:gmatch("-?%d+%.?%d*") do out[#out + 1] = tonumber(n) end
    return out
end
for _i, name in ipairs(DRAWINGS) do
    local path = DIR .. name .. ".svg"
    local text = slurp(path)
    check(text, name .. ": the drawing is there")
    check(#text <= MAX_BYTES, name .. ": " .. #text .. " bytes, more than " .. MAX_BYTES)
    local root, why = parseXml(text)
    check(root, name .. ": well-formed XML: " .. tostring(why))
    check(root.name == "svg" and sameAttrs(root.attrs, model_svg), name .. ": the models' canvas")
    local g = root.children[1]
    check(#root.children == 1 and g.name == "g" and sameAttrs(g.attrs, model_g), name .. ": the models' stroke")
    check(#g.children > 0, name .. ": something drawn")
    local stroke = tonumber(model_g["stroke-width"])
    local size = tonumber(model_svg.width)
    for _j, element in ipairs(g.children) do
        local allowed = ELEMENTS[element.name]
        check(allowed and #element.children == 0, name .. ": only lines, paths and circles: " .. element.name)
        for attr, value in pairs(element.attrs) do
            check(allowed[attr], name .. ": an attribute of its own: " .. attr)
            check(attr ~= "fill" or value == "#000", name .. ": filled only in black")
            for _k, n in ipairs(numbersIn(value)) do
                check(n >= 0 and n <= size, name .. ": " .. attr .. " outside the canvas: " .. n)
            end
        end
        if element.name == "circle" then
            local cx, cy, r = tonumber(element.attrs.cx), tonumber(element.attrs.cy), tonumber(element.attrs.r)
            local reach = r + stroke / 2
            check(cx - reach >= 0 and cx + reach <= size and cy - reach >= 0 and cy + reach <= size,
                name .. ": a circle past the canvas")
        end
    end
    -- Nothing of another file's or place's, no picture, no text, no style, no script
    for _j, word in ipairs{ "<image", "<text", "<use", "<style", "<script", "<foreignObject", "href", "url(",
                            "data:", "@import", "base64" } do
        check(not text:find(word, 1, true), name .. ": holds " .. word)
    end
    check(select(2, text:gsub("http", "")) == 1 and text:find('xmlns="http://www.w3.org/2000/svg"', 1, true),
        name .. ": no address but SVG's own namespace")
end
-- No drawing of the app's that icons.lua doesn't put in an icon's place
for file in io.popen("ls " .. DIR):lines() do
    local name = file:match("^(pockobook_news_.*)%.svg$")
    if name then check(seen[name], "a drawing no name gives: " .. file) end
end
print("drawings: ok")

-- Through icons.lua ------------------------------------------------------------------------------
for _i, name in ipairs(DRAWINGS) do
    made = {}
    local widget = Icons.widget(name)
    check(widget and made[1] == widget, name .. ": an icon")
    check(widget.file == "pockobook.koplugin/icons/" .. name .. ".svg", name .. ": the plugin's drawing: " .. tostring(widget.file))
    check(widget.alpha == true and widget.original_in_nightmode == false, name .. ": inverted in dark mode as the others")
    check(widget.width == nil and widget.height == nil, name .. ": at its own size, the header's icons'")
    check(Icons.widget(name) == widget and #made == 1, name .. ": loaded once")
end
check(#logged == 0, "no line in the log for icons that are there: " .. table.concat(logged, "; "))
-- A drawing that isn't there: no icon, nothing raised, one line in the log however many times asked
for _round = 1, 3 do
    local ok, widget = pcall(Icons.widget, "pockobook_news_gone")
    check(ok and widget == nil, "no drawing: no icon, nothing raised")
    local sized, size = pcall(Icons.size, "pockobook_news_gone")
    check(sized and size.w == kit.Theme.icon_size and size.h == kit.Theme.icon_size, "no drawing: the icons' size")
end
check(#logged == 1 and logged[1]:find("no icon pockobook_news_gone", 1, true), "one line in the log: "
    .. table.concat(logged, "; "))
print("icons.lua: ok")

-- The theme's own ------------------------------------------------------------------------------------
-- A made-up theme without it: the plugin's drawing in its place, one line in the log however
-- many times asked
logged = {}
local base = os.tmpname()
os.remove(base)
theme_dir = base .. ".theme"
check(os.execute("mkdir -p '" .. theme_dir .. "/icons/png'"), "a made-up theme's folder")
local function fresh()
    package.loaded["pockobook/icons"] = nil
    kit.Theme.device_dir = theme_dir
    return require("pockobook/icons")
end
Icons = fresh()
for name, drawing in pairs(PLACES) do
    logged = {}
    for _round = 1, 3 do
        local widget = Icons.widget(name)
        check(widget and widget.file == DIR .. drawing .. ".svg", "no " .. name .. " in the theme: the plugin's drawing: "
            .. tostring(widget and widget.file))
        check(widget.alpha == true and widget.original_in_nightmode == false, "inverted in dark mode as the others")
        check(Icons.size(name).w == kit.Theme.icon_size, "its size")
    end
    check(#logged == 1 and logged[1]:find(name, 1, true) and logged[1]:find(drawing, 1, true),
        "one line in the log, once: " .. table.concat(logged, "; "))
end
logged = {}
check(Icons.widget(Icons.NEWS.add) == nil and Icons.widget(Icons.NEWS.add) == nil and #logged == 1,
    "no icon of the article added in the theme: none, a line in the log")
-- A made-up theme with it (a file of its own, nothing of the firmware's): the theme's, no line
local file = assert(io.open(theme_dir .. "/icons/png/rss_archive.png", "wb"))
file:write("made up for the trial")
file:close()
logged = {}
Icons = fresh()
made = {}
local widget = Icons.widget(Icons.NEWS.download)
check(widget and widget.file == theme_dir .. "/icons/png/rss_archive.png", "the theme's: " .. tostring(widget and widget.file))
check(widget.original_in_nightmode == false, "inverted in dark mode as the theme's others")
check(#logged == 0, "no line in the log: " .. table.concat(logged, "; "))
os.execute("rm -rf '" .. theme_dir .. "'")
theme_dir = nil
print("theme: ok")
print("ok")
