-- PocKoBook: the News app's screen (pockobook/newsscreen.lua) off the reader, on the stand-in
-- KOReader (prove/finto-koreader.lua) and a real store of editions (pockobook/newsstore.lua) on
-- a folder of the Mac's, made beside the file os.tmpname() names and taken away at the end
-- (nothing of it is written in the repository). The editions are the server's example (one of
-- its photos missing), one built here of 20 themes, one of them with twenty articles, and one
-- of tomorrow's (six boxes, twelve briefs); the newest is cut short, and a download's folder
-- is left behind. Through the screen: it opens the newest that reads, at its front page, and
-- the others are taken away (the trial puts them back where it needs them; an older one in the
-- state: the newest; behind and back, nothing changes), one page whatever the themes, nothing
-- asked of the photos; the band with the date filled black, its words white in the middle, and
-- no footer; a swipe to the left and the page-forward key open the index; a tap on each block
-- opens its article, paged to its end and back, and ‹ comes back to the front page; the status
-- line set and cleared (in a long article, the page holding the same first line); the index
-- from the header's icon, under the same band (and the status line), a theme chosen, both
-- columns scrolled by their arrows and by swipes up and down on them, the titles' by the page
-- keys, the page-back key at their first and a swipe to the right back to the front page, a
-- title opened (read, in the state on disk) and ‹ back to the index as it was, that title no
-- longer bold, ‹ back to the front page, the status line set and cleared in it, the state
-- behind it, its composing failing; another edition opened keeping only its articles' read
-- marks; an article's photo missing, and one that doesn't decode; an article saved from Safari,
-- its several pictures a page drawn from its collection's folder, freed, one lost, one spoilt; the state written behind and
-- at the close (Close, Exit), the photos freed then and at each change of view; another
-- edition opened; the state naming an edition gone, or a page an older app wrote; a new edition
-- opened from an article (at the line's tap): the article kept, at the page holding the same
-- line, if the new one has it, else its front page, and the edition before taken away; no
-- archive anywhere; no edition at all (two rows, its second asks its question, closed behind);
-- ‹ from the front page goes behind.
-- The icons through icons.lua: the header's (the house on the front page and on the empty screen,
-- ‹ in the index and in an article; the index's a step from it; the title in the middle; the
-- menu's at the right edge) and the empty screen's rows', each by its name at its place; the
-- index's goes back to the front page in the index; the menu as it is painted under its icon
-- (its rows' icons, words and dotted lines, a row pressed), and the same popup without icons, as
-- the other screens open it, painted as ever; an article's header the same,
-- its theme's name in NEWS' face and place (a long one cut with "…" between the icons), its
-- index's icon opening the index on the article's theme, the header's places neither turning
-- the page nor going back; and one whose drawing isn't there (the rest drawn, its place still
-- tapped, one line in the log). Every screen drawn inside the screen, no text cut short, no
-- article's text in the log. KOReader's own modules (the widget class, the scheduler, the
-- status bar, the app's firmware calls, the photos' decoder) are stand-ins; the widths are the
-- stand-in's rough ones: this says that nothing fails and nothing falls outside its place, not
-- how it looks.
-- From the repository's root:   luajit prove/prova-news-schermata.lua

local ffi = require("ffi")
ffi.cdef[[
    struct pockobook_timeval { long tv_sec; int tv_usec; };
    int gettimeofday(struct pockobook_timeval *tv, void *tz);
]]
-- Wall-clock seconds, for KOReader's ui/time and for the trial's own timings
local function wall()
    local tv = ffi.new("struct pockobook_timeval")
    ffi.C.gettimeofday(tv, nil)
    return tonumber(tv.tv_sec) + tonumber(tv.tv_usec) / 1e6
end

-- A real folder of the Mac's ----------------------------------------------------------------------
local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
local function ran(status) return status == 0 or status == true end
local base = os.tmpname()
os.remove(base)
local ROOT = base .. "-news-schermata"
assert(ran(os.execute("mkdir " .. quote(ROOT))), "a folder for the trial")

local function cleanup()
    if ROOT:match("^/.+/lua_[%w_]+%-news%-schermata$") then os.execute("rm -rf " .. quote(ROOT)) end
end

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        cleanup()
        os.exit(1)
    end
end

-- KOReader's scheduler and window list: what is asked for later runs when the trial says
local scheduled, windows = {}, {}
local UIManager = {}
function UIManager:show(w) windows[w] = true end
function UIManager:close(w) windows[w] = nil end
function UIManager:isWidgetShown(w) return windows[w] == true end
function UIManager:setDirty() end
function UIManager:forceRePaint() end
function UIManager:scheduleIn(_s, fn) scheduled[#scheduled + 1] = fn end
function UIManager:nextTick(fn) scheduled[#scheduled + 1] = fn end
function UIManager:unschedule(fn)
    for i = #scheduled, 1, -1 do if scheduled[i] == fn then table.remove(scheduled, i) end end
end
package.loaded["ui/uimanager"] = UIManager
local function runScheduled()
    for _round = 1, 50 do
        if #scheduled == 0 then return end
        local now = scheduled
        scheduled = {}
        for _i, fn in ipairs(now) do fn() end
    end
    check(false, "the scheduler never empties")
end

local Fake = dofile("prove/finto-koreader.lua")
local kit = Fake.install()
local Geom, Theme, Draw = kit.Geom, kit.Theme, kit.Draw
local W, H = Fake.width, Fake.height
local SCREEN = { x = 0, y = 0, w = W, h = H }

-- A photo is drawn by Draw.blitFrom: noted as a picture
Draw.blitFrom = function(bb, _src, x, y, _ox, _oy, w, h) Draw.copyRaw(bb, nil, x, y, 0, 0, w, h) end
-- Each text noted with the face it was drawn in
local noteText = Draw.text
Draw.text = function(bb, text, face, ...)
    local count = #Fake.calls
    local size = noteText(bb, text, face, ...)
    if Fake.calls[count + 1] then Fake.calls[count + 1].face = face end
    return size
end

-- The log, kept
local logged = {}
local function logs(level)
    return function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        logged[#logged + 1] = level .. " " .. table.concat(parts, " ")
    end
end
package.loaded["logger"] = { dbg = logs("dbg"), info = logs("info"), warn = logs("warn"), err = logs("err") }
local function logLines(pattern)
    local out = {}
    for _i, line in ipairs(logged) do
        if line:find(pattern) then out[#out + 1] = line end
    end
    return out
end

-- KOReader's widget class for real: extend, and new calling init; fields not there are nil
local Base = {}
Base.__index = Base
function Base:extend(o) o = o or {} setmetatable(o, self) self.__index = self return o end
function Base:new(o) o = self:extend(o) if o.init then o:init() end return o end
package.loaded["ui/widget/container/inputcontainer"] = Base
package.loaded["ui/widget/container/widgetcontainer"] = Base
package.loaded["ui/gesturerange"] = { new = function(_self, o) return o end }
package.loaded["ui/time"] = {
    now = function() return wall() end,
    since = function(t) return wall() - t end,
    to_ms = function(t) return t * 1000 end,
}
local Device = require("device")
Device.hasKeys = function() return true end
Device.input = { group = { PgFwd = "PgFwd", PgBack = "PgBack" } }

-- KOReader's folders, and its files as lfs gives them, on the trial's folder
package.loaded["datastorage"] = { getSettingsDir = function() return ROOT end }
local function mode(path)
    if ran(os.execute("test -d " .. quote(path))) then return "directory" end
    if ran(os.execute("test -e " .. quote(path))) then return "file" end
end
package.loaded["libs/libkoreader-lfs"] = {
    dir = function(dir)
        local names = {}
        local pipe = io.popen("ls -1A " .. quote(dir) .. " 2>/dev/null")
        for line in pipe:lines() do names[#names + 1] = line end
        pipe:close()
        local i = 0
        return function() i = i + 1 return names[i] end, {}
    end,
    mkdir = function(path) return ran(os.execute("mkdir " .. quote(path) .. " 2>/dev/null")) or nil end,
    rmdir = function(path) return ran(os.execute("rmdir " .. quote(path) .. " 2>/dev/null")) or nil end,
    attributes = function(path, what)
        check(what == "mode", "only the mode is asked")
        return mode(path)
    end,
}
-- The app's state: KOReader's LuaSettings, a file's data kept (in memory) only when flushed
local saved, flushes = {}, 0
package.loaded["luasettings"] = {
    open = function(_self, path)
        local data = {}
        for k, v in pairs(saved[path] or {}) do data[k] = v end
        return {
            readSetting = function(_s, k) return data[k] end,
            saveSetting = function(_s, k, v) data[k] = v end,
            flush = function()
                flushes = flushes + 1
                saved[path] = {}
                for k, v in pairs(data) do saved[path][k] = v end
            end,
        }
    end,
}
local STATE = ROOT .. "/pockobook-news-stato.lua"
local function state(key) return (saved[STATE] or {})[key] end

-- The firmware's side of the plugin's apps, the status bar, the dark mode: stand-ins
local went_behind, panels, paused = 0, 0, 0
package.loaded["pockobook/appscreen"] = {
    settle = function() end, behind = function() end, front = function() end,
    stopNightWatch = function() end, readSettings = function() end, checkWifiSwitch = function() end,
    openPanel = function() panels = panels + 1 return true end,
    goBehind = function() went_behind = went_behind + 1 return true end,
    gestures = function() return {} end,
}
local StatusBar = {}
StatusBar.__index = StatusBar
function StatusBar:new(o)
    o = setmetatable(o or {}, self)
    o.dimen = Geom:new{ x = 0, y = 0, w = o.width, h = Theme.status_bar_height + Theme.line }
    return o
end
function StatusBar:getHandleArea() return Geom:new{ x = 600, y = 0, w = 64, h = Theme.status_bar_height } end
function StatusBar:paintTo(bb, x, y) Draw.fill(bb, x, y, self.width, self.dimen.h) end
function StatusBar.pause() paused = paused + 1 end
package.loaded["pockobook/statusbar"] = StatusBar
local turned, own_colours = 0, {} -- own_colours: the pictures to show in their own, at the last drawing
package.loaded["pockobook/systemnight"] = { pictures = function(record, pictures)
    own_colours = pictures
    if not record.seen then
        record.seen = true
        turned = turned + #pictures
    end
end }

-- KOReader's decoder: a photo at the size asked, unless its file is among `broken`; every
-- photo made counted until freed
local broken, live, made = {}, 0, 0
package.loaded["ui/renderimage"] = {
    renderImageData = function(_r, data, size, want_frames, w, h)
        check(type(data) == "string" and size == #data, "the photo's bytes and their size")
        check(want_frames == false, "one frame")
        check(type(w) == "number" and type(h) == "number" and w >= 1 and h >= 1 and w == math.floor(w)
            and h == math.floor(h), "decoded at a size in whole pixels")
        for file in pairs(broken) do
            if data:find(file, 1, true) then return nil end
        end
        live, made = live + 1, made + 1
        local photo = { w = w, h = h, data = data }
        function photo.getWidth() return w end
        function photo.getHeight() return h end
        function photo.free(self)
            check(not self.freed, "a photo freed twice")
            self.freed = true
            live = live - 1
        end
        function photo.invertRect() end
        return photo
    end,
}

-- The icons through icons.lua for real (the plugin's SVGs found in its folder; no firmware, no
-- theme's PNGs: the theme's own, as the back's, aren't there), KOReader's ImageWidget a
-- stand-in of the icons' size. Each icon asked for is noted with its name and whether it was
-- found; Draw.icon then returns false for one that isn't there, as the real one does
package.loaded["ui/widget/imagewidget"] = {
    new = function(_self, o)
        function o.getSize() return Geom:new{ w = Theme.icon_size, h = Theme.icon_size } end
        return o
    end,
}
Theme.device_dir = ROOT .. "/no-device"
Theme.ICON_DP_SCALE = 300 * 1.16 / 160
local Icons = require("pockobook/icons")
local noteIcon = Draw.icon
Draw.icon = function(bb, name, rect)
    local widget = Icons.widget(name)
    local count = #Fake.calls
    noteIcon(bb, name, rect)
    if Fake.calls[count + 1] then Fake.calls[count + 1].found = widget ~= nil end
    return widget ~= nil
end

-- What the menu draws with and the stand-in KOReader hasn't: an icon inverted, a buffer off the
-- screen (fade.lua's)
Draw.iconInvertedCircle = function(bb, name, rect)
    local found = Draw.icon(bb, name, rect)
    Fake.calls[#Fake.calls].circled = true
    return found
end
Draw.iconInverted = function(bb, name, rect)
    local found = Draw.icon(bb, name, rect)
    Fake.calls[#Fake.calls].inverted = true
    return found
end
Draw.buffer = function() return { free = function() end } end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end

local json = require("json")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsIndex = require("pockobook/newsindex")
local NewsLayout = require("pockobook/newslayout")
local NewsSaved = require("pockobook/newssaved")
local NewsStore = require("pockobook/newsstore")
local loaded, NewsScreen = pcall(require, "pockobook/newsscreen")
check(loaded, "the screen's module: " .. tostring(NewsScreen))
NewsScreen.HYPHEN = "prove/dati/Italian.pattern"

-- The store's own hasPhoto, timed: what checking which photos are there costs; and its photo,
-- the bytes read, counted
local photo_asked, photo_s, photo_read = 0, 0, 0
local storeHasPhoto, storePhoto = NewsStore.hasPhoto, NewsStore.photo
NewsStore.hasPhoto = function(...)
    local started = wall()
    local there = storeHasPhoto(...)
    photo_asked, photo_s = photo_asked + 1, photo_s + (wall() - started)
    return there
end
NewsStore.photo = function(...)
    photo_read = photo_read + 1
    return storePhoto(...)
end

local function trial()
    -- Editions on the reader ----------------------------------------------------------------------
    local DIR = ROOT .. "/pockobook-news"
    local function slurp(path)
        local file = assert(io.open(path, "rb"))
        local data = file:read("*a")
        file:close()
        return data
    end
    local function write(path, bytes)
        local file = assert(io.open(path, "wb"))
        file:write(bytes)
        file:close()
    end
    local function bytes(id, file) return "\255\216\255" .. id .. "/" .. file end
    -- An edition's folder, its photos as .foto but those in `missing`
    local function put(id, text, missing)
        os.execute("mkdir -p " .. quote(DIR .. "/" .. id))
        write(DIR .. "/" .. id .. "/edizione.json", text)
        local ed = NewsEdition.read(text)
        for _id, article in pairs(ed and ed.by_id or {}) do
            local file = article.photo and article.photo.file
            if file and not (missing and missing[file]) then
                write(DIR .. "/" .. id .. "/" .. file:sub(1, 12) .. ".foto", bytes(id, file))
            end
        end
    end

    local example = slurp("server/tests/news_fixtures/edizione-esempio.json")
    local function exampleAs(id)
        local e = json.decode(example)
        e.id = id
        return json.encode(e)
    end

    local function array(t) return setmetatable(t, { __jsontype = "array" }) end
    local function hex(n) return string.format("%012x", n) end
    local PARAGRAPH = "Il consiglio dei ministri ha approvato nella serata di ieri il provvedimento sulla "
        .. "riorganizzazione degli uffici giudiziari, dopo una lunga discussione con le regioni e con "
        .. "le associazioni dei magistrati, che ne avevano chiesto il rinvio di almeno sei mesi."
    -- 20 themes, two articles each but the second (twenty), a photo on every theme's first, one
    -- article (the fourth) of several pages;
    -- the lead, two boxes and six briefs, or with `tomorrow` six boxes and twelve briefs
    local function built(id, tomorrow)
        local secondary = tomorrow and array{ hex(3), hex(23), hex(25), hex(27), hex(29), hex(31) }
            or array{ hex(3), hex(23) }
        local most = tomorrow and 12 or 6
        local obj = { v = 1, id = id, made = 1797312600, kind = "evening", themes = array{}, articles = array{},
                      pages = array{}, front = { lead = hex(1), secondary = secondary, briefs = array{} } }
        local boxed = {}
        for _i, box_id in ipairs(secondary) do boxed[box_id] = true end
        local n = 0
        for t = 1, 20 do
            local theme = "tema-" .. t
            obj.themes[t] = { id = theme, name = t == 7 and "Politica interna, giustizia e affari costituzionali"
                or "Tema " .. t }
            local ids = array{}
            for k = 1, t == 2 and 20 or 2 do
                n = n + 1
                local paragraphs = array{}
                for p = 1, n == 4 and 30 or 1 + n % 9 do paragraphs[p] = PARAGRAPH end
                obj.articles[#obj.articles + 1] = {
                    id = hex(n), theme = theme, title = "Il titolo dell'articolo numero " .. n .. " del " .. theme,
                    summary = "Il sommario dell'articolo " .. n .. ", con quello che serve sapere prima di aprirlo.",
                    paragraphs = paragraphs, time = 1797305000, written = n % 2 == 0, new = n % 3 == 0,
                    sources = array{ { outlet = "Ansa", title = "Un titolo della fonte " .. n } },
                    photo = k == 1 and { file = hex(n) .. ".jpg", w = 1200, h = 675, caption = "Una didascalia",
                                         credit = "Ansa" } or nil,
                }
                ids[#ids + 1] = hex(n)
                if k == 2 and #obj.front.briefs < most and not boxed[hex(n)] then
                    obj.front.briefs[#obj.front.briefs + 1] = hex(n)
                end
            end
            obj.pages[t] = { theme = theme, articles = ids }
        end
        return json.encode(obj)
    end

    local OLD, BIG, BAD = "2026-12-14-0630", "2026-12-15-1800", "2026-12-16-0630"
    local example_ed = assert(NewsEdition.read(exampleAs(OLD)))
    local lead_photo = example_ed.by_id[example_ed.front.lead].photo.file
    put(OLD, exampleAs(OLD), { [lead_photo] = true })
    local big_text = built(BIG)
    local big = assert(NewsEdition.read(big_text), "the built edition reads")
    put(BIG, big_text)
    -- The newest, cut short; and a download left half done
    put(BAD, exampleAs(BAD):sub(1, 2000))
    os.execute("mkdir -p " .. quote(DIR .. "/2026-12-16-0700.parziale"))
    write(DIR .. "/2026-12-16-0700.parziale/edizione.json", "{")
    -- The start keeps only the edition it opens (newssync.lua takes the others away): the
    -- trial's three put back as they were, where it needs them again, and the screen told
    local function restore(screen)
        put(OLD, exampleAs(OLD), { [lead_photo] = true })
        put(BIG, big_text)
        put(BAD, exampleAs(BAD):sub(1, 2000))
        if screen then screen:editionsChanged() end
    end

    -- Drawing -----------------------------------------------------------------------------------------
    local function paint(screen, what)
        Fake.reset()
        local bb = Fake.bb()
        screen:paintTo(bb, 0, 0)
        local outside = Fake.outside(SCREEN)
        check(#outside == 0, what .. ": drawn outside the screen: " .. table.concat(outside, "; "))
        local cut = Fake.cut()
        check(#cut == 0, what .. ": text cut short: " .. table.concat(cut, "; "))
        for _i, line in ipairs(logged) do
            check(not line:find("wasn't drawn", 1, true), what .. ": " .. line)
        end
        return Fake.texts()
    end
    local function has(texts, wanted)
        for _i, text in ipairs(texts) do
            if text == wanted then return true end
        end
        return false
    end
    local function tap(screen, x, y)
        return screen:onTap(nil, { pos = Geom:new{ x = math.floor(x), y = math.floor(y), w = 1, h = 1 } })
    end
    -- A swipe that starts at (x, y): KOReader's gesture's pos is where the finger went down
    local function swipe(screen, direction, y, x)
        return screen:onSwipe(nil, { direction = direction,
                                     pos = Geom:new{ x = math.floor(x or 600), y = math.floor(y or 900), w = 1, h = 1 } })
    end
    local function tapBack(screen)
        local r = screen.back_rect
        tap(screen, r.x + r.w / 2, r.y + r.h / 2)
        runScheduled()
    end
    -- The icons the last paint asked for, in order
    local function icons()
        local out = {}
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "icon" then out[#out + 1] = call end
        end
        return out
    end
    -- The icon the last paint asked for by that name in exactly rect, if any
    local function iconAt(name, r)
        for _i, call in ipairs(icons()) do
            if call.name == name and call.x == r.x and call.y == r.y and call.w == r.w and call.h == r.h then
                return call
            end
        end
    end
    local function newsIcons()
        local n = 0
        for _i, call in ipairs(icons()) do
            for _key, name in pairs(Icons.NEWS) do
                if call.name == name then n = n + 1 end
            end
        end
        return n
    end
    -- The photos drawn by the last paint
    local function pictures()
        local n = 0
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "picture" then n = n + 1 end
        end
        return n
    end
    -- The photos on what is shown (an article's page; the front page has none)
    local function photosOn(screen) return #screen:photoPieces() end
    -- Whether any text drawn by the last paint is a page number, "n / m"
    local function pageNumber()
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.text:find("^%d+ / %d+$") then return call.text end
        end
    end

    -- Opening: the newest that reads ----------------------------------------------------------------
    local started = wall()
    local screen = NewsScreen.open()
    local open_ms = (wall() - started) * 1000
    check(NewsScreen.open() == screen, "opened once")
    check(screen.edition and screen.edition.id == BIG, "the newest that reads: " .. tostring(screen.edition and screen.edition.id))
    check(screen.view.kind == "front", "at the front page")
    check(mode(DIR .. "/2026-12-16-0700.parziale") == nil, "the download left behind is swept away")
    check(mode(DIR .. "/" .. OLD) == nil and mode(DIR .. "/" .. BAD) == nil and #screen.ids == 1
        and screen.ids[1] == BIG, "the editions but the one opened taken away")
    restore(screen)
    check(screen.key_events and screen.key_events.NextPage and screen.key_events.PrevPage and screen.key_events.OpenPanel,
        "the page keys and the Menu key")
    check(#logLines("edition " .. BIG:gsub("%-", "%%-") .. " opened: read in %d+ ms, composed in %d+ ms, %d+ articles "
        .. "on the front page") == 1, "one line in the log for the edition opened")
    check(screen.hyphen and screen.hyphen.tree, "the hyphenation read")
    -- One page, whatever the themes (twenty here): the lead, the boxes, the briefs that fit
    check(screen.pages == nil and screen.page and #screen.page.blocks >= 4, "one front page for twenty themes")
    -- The page's room: under the edition's line, down to the screen's foot (no footer)
    local box = screen.front_box
    check(box.y == screen.band.y + screen.band.h and box.y + box.h == H and box.x == 0 and box.w == W,
        "the page's room, to the screen's foot")
    check(screen.article_box.y == screen.band.y and screen.article_box.y + screen.article_box.h == screen.footer.y,
        "the article's room: the band's too, above its footer")
    check(screen.index_box.y == screen.band.y + screen.band.h and screen.index_box.y + screen.index_box.h == H
        and screen.index_box.x == 0 and screen.index_box.w == W, "the index's room: under the band, down to the screen's foot")
    check(photo_asked == 0 and photo_read == 0, "the front page asks nothing of the photos")
    print(string.format("open: ok (%.0f ms)", open_ms))

    -- The front page: the band, the page, no footer; forward is the index ---------------------------------
    local texts = paint(screen, "the front page")
    check(has(texts, "NEWS"), "NEWS in the header")
    check(live == 0 and pictures() == 0 and not screen.dithered, "no photo on the front page, not dithered")
    check(pageNumber() == nil and screen.label == nil, "no footer: no page number")
    -- The band: filled black across the screen, the edition's line on it in white, in the middle;
    -- right under the header's line, or the status line's
    local function bandDrawn(what)
        local band, fill_at, words_at
        for i, call in ipairs(Fake.calls) do
            if call.kind == "fill" and call.x == 0 and call.y == screen.band.y and call.w == W and call.h == screen.band.h then
                band, fill_at = call, i
            end
            if call.kind == "text" and call.text == NewsEdition.title(screen.edition) then words_at = i end
        end
        check(band and band.color == Theme.BLACK, what .. ": the band filled black")
        local words = Fake.calls[words_at or 0]
        check(words and words.face == NewsFonts.face("band") and band.h == 2 * Theme.dp(6) + NewsFonts.lineHeight("band"),
            what .. ": the band's own type, the band as high as it needs")
        check(words and words_at > fill_at and words.color == Theme.WHITE, what .. ": the edition's line in white, over the black")
        check(math.abs((words.x + words.w / 2) - W / 2) <= 1 and words.y >= band.y and words.y + words.h <= band.y + band.h,
            what .. ": the edition's line in the middle of the band")
        local r = screen.status_rect
        check(band.y == (r and r.y + r.h or screen.header_line_y) + Theme.line, what .. ": under the header or the status line")
        -- (nothing drawn after it over it, but its words)
        for i = words_at + 1, #Fake.calls do
            local call = Fake.calls[i]
            check(call.y >= band.y + band.h or call.y + call.h <= band.y, what .. ": nothing over the band: " .. call.kind)
        end
        return band
    end
    bandDrawn("the front page")
    -- The page under the band: its blocks painted
    for _i, block in ipairs(screen.page.blocks) do check(block.rect.y >= box.y, "a block under the band") end
    -- Forward: a swipe to the left and the page-forward key open the index; back: nothing
    swipe(screen, "east")
    screen:onPrevPage()
    check(screen.view.kind == "front", "nothing before the front page")
    swipe(screen, "west")
    check(screen.view.kind == "index" and screen.index_state.from.kind == "front", "a swipe to the left: the index")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ from the index: the front page")
    screen:onNextPage()
    check(screen.view.kind == "index", "the page-forward key: the index")
    tapBack(screen)
    print("front: ok")

    -- Each block opens its article; ‹ comes back to the front page ----------------------------------
    local page = screen.page
    local briefs, asked_for, dithered_pages = 0, {}, 0
    for _i, block in ipairs(page.blocks) do
        local r = block.rect
        -- Opening it asks the store once whether its photo is there, and reads none of it
        local asked, read = photo_asked, photo_read
        tap(screen, r.x + r.w / 2, r.y + r.h / 2)
        check(screen.view.kind == "article" and screen.view.id == block.article, "a tap on a block opens its article")
        check(type(state("read")) == "table" and state("read")[block.article] == true, "it is read, in the state on disk")
        local wants = screen.edition.by_id[block.article].photo and not asked_for[block.article]
        check(photo_asked == asked + (wants and 1 or 0) and photo_read == read,
            "composing the article asks once whether its photo is there, and reads nothing")
        asked_for[block.article] = true
        for _j, part in ipairs(block.parts) do
            if part.kind == "brief" then briefs = briefs + 1 end
        end
        local article = screen.article
        texts = paint(screen, "article " .. block.article)
        check(not has(texts, "NEWS") and not has(texts, NewsEdition.title(big)), "an article: not NEWS, no band")
        -- To its end with taps on the right half, back with the left, then forward again by keys;
        -- a page with its photo refreshed dithered, the others not
        for k = 1, #article.pages do
            check(screen.view.n == k, "article page " .. k)
            if k > 1 then paint(screen, "article page " .. k) end
            check(screen.dithered == (photosOn(screen) > 0 or nil), "dithered only with a photo, article page " .. k)
            if screen.dithered then dithered_pages = dithered_pages + 1 end
            tap(screen, W * 0.75, H / 2)
        end
        check(screen.view.n == #article.pages, "nothing past the article's last page")
        if #article.pages > 1 then
            tap(screen, W * 0.25, H / 2)
            check(screen.view.n == #article.pages - 1, "the left half: the page before")
            swipe(screen, "west")
            check(screen.view.n == #article.pages, "a swipe: the next")
            swipe(screen, "east")
            screen:onNextPage()
            check(screen.view.n == #article.pages, "the keys, the same")
        end
        tapBack(screen)
        check(screen.view.kind == "front" and screen.page == page, "‹ comes back to the front page")
    end
    check(briefs >= 1, "a brief among the blocks opened")
    check(dithered_pages >= 1, "an article's page with its photo, dithered")
    check(live == 0, "the photos freed on the way back, decoded again at the next drawing")
    -- Between the blocks, nothing
    tap(screen, 3, box.y + 3)
    check(screen.view.kind == "front", "a tap in the margin: nothing")
    -- The state's page is always 1
    NewsScreen.close()
    check(state("edition") == BIG and state("page") == 1, "the front page in the state")
    screen = NewsScreen.open()
    restore(screen)
    check(screen.view.kind == "front" and screen.edition.id == BIG, "opened again at the front page")
    paint(screen, "the front page again")
    print("articles: ok")

    -- An article's header and footer; nothing but the rule on the rule's rows -------------------------
    local function drawnIn(role)
        local out, face = {}, NewsFonts.face(role)
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.face == face then out[#out + 1] = call end
        end
        return out
    end
    local function inRect(call, r) return call.x >= r.x and call.y >= r.y and call.x + call.w <= r.x + r.w
        and call.y + call.h <= r.y + r.h end
    -- Every drawing with ink that touches rows y0 to y1 (white fills aside)
    local function inkOn(y0, y1)
        local out = {}
        for _i, call in ipairs(Fake.calls) do
            local white = call.kind == "fill" and call.color == Theme.WHITE
            if not white and call.y < y1 and call.y + call.h > y0 then out[#out + 1] = call end
        end
        return out
    end
    -- An article of more than a page, opened from the front page
    local long_id
    for _i, block in ipairs(screen.page.blocks) do
        screen:openArticle(block.article)
        if #screen.article.pages >= 2 and not long_id then long_id = block.article end
        tapBack(screen)
    end
    check(long_id, "an article of two pages at least")
    local footer, row = screen.footer, screen.footer_row
    local n_w = NewsFonts.measure("foot_title")("n")
    local refreshed = {}
    local setDirty = UIManager.setDirty
    function UIManager:setDirty(_w, fn) if type(fn) == "function" then refreshed[#refreshed + 1] = { fn() } end end
    screen:openArticle(long_id)
    for n = 1, 2 do
        if n == 2 then swipe(screen, "west") end
        check(screen.view.n == n, "article page " .. n)
        local what = "article page " .. n
        paint(screen, what)
        -- The header: the theme's name in capitals, not spaced, the header's only words
        local head = {}
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.y < screen.body_y then head[#head + 1] = call end
        end
        local name = NewsEdition.upper(screen.edition.theme_name[screen.edition.by_id[long_id].theme])
        check(#head == 1 and head[1].text == name and inRect(head[1], screen.header),
            what .. ": the theme's name in capitals, in the header")
        -- The footer: the title in foot_title at the left, ending four "n" before the number
        local label
        for _i, call in ipairs(drawnIn("meta")) do
            if call.text:find("^%d+ / %d+$") then label = call end
        end
        check(label and label.text == n .. " / " .. #screen.article.pages and inRect(label, row), what .. ": the number")
        local foot, right, words = drawnIn("foot_title"), 0, {}
        for _i, call in ipairs(foot) do
            check(inRect(call, row) and call.x >= screen.side, what .. ": the title in the footer's row")
            right, words[#words + 1] = math.max(right, call.x + call.needs), call.text
        end
        check(#foot >= 1 and table.concat(words, " ") == screen.edition.by_id[long_id].title, what .. ": the article's title")
        check(right <= label.x - 4 * n_w, what .. ": the title ends four n before the number: " .. right .. " > "
            .. (label.x - 4 * n_w))
        -- The rule: one fill across the screen, Theme.line high at the footer's top, the only ink
        -- on its rows and the two above and below; the article's white ends just above it
        local ink = inkOn(footer.y - 2, footer.y + Theme.line + 2)
        check(#ink == 1 and ink[1].kind == "fill" and ink[1].color == Theme.BLACK and ink[1].x == 0 and ink[1].w == W
            and ink[1].y == footer.y and ink[1].h == Theme.line, what .. ": one rule over the footer, nothing else there ("
            .. #ink .. " drawings)")
        local article_white
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "fill" and call.color == Theme.WHITE and call.y == screen.article_box.y then article_white = call end
        end
        check(article_white and article_white.y + article_white.h == footer.y, what .. ": the article's white ends at the rule")
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.y < footer.y then
                check(call.y + call.h < footer.y, what .. ": no text's place reaches the rule: " .. call.text)
            end
        end
    end
    -- Each page turned asks the whole screen drawn again, its refresh too
    check(#refreshed >= 1, "a page turned asks for a refresh")
    for _i, r in ipairs(refreshed) do
        local rect = r[2]
        check(rect.x == 0 and rect.y == 0 and rect.w == W and rect.h == H, "the whole screen refreshed, not a part")
    end
    UIManager.setDirty = setDirty
    -- A title of 300 characters: on one line, cut with "…"
    tapBack(screen)
    local kept_title = screen.edition.by_id[long_id].title
    screen.edition.by_id[long_id].title = ("Il governo approva la riforma delle province dopo una lunga notte di trattative "):rep(4)
        :sub(1, 300)
    screen:openArticle(long_id)
    paint(screen, "an article with a long title")
    local foot = drawnIn("foot_title")
    local label = drawnIn("meta")[#drawnIn("meta")]
    check(#foot >= 1 and foot[#foot].text:sub(-#"…") == "…", "a long title: cut with …")
    check(foot[#foot].x + foot[#foot].needs <= label.x - 4 * n_w, "a long title: four n before the number")
    for _i, call in ipairs(foot) do check(call.y == foot[1].y, "a long title: one line") end
    -- No title: only the number
    tapBack(screen)
    screen.edition.by_id[long_id].title = ""
    screen:openArticle(long_id)
    paint(screen, "an article without a title")
    check(#drawnIn("foot_title") == 0 and pageNumber() == "1 / " .. #screen.article.pages, "no title: only the number")
    screen.edition.by_id[long_id].title = kept_title
    tapBack(screen)
    print("footer: ok")

    -- The status line: the page composed again under it, the room back when it goes --------------------
    screen:show{ kind = "front" }
    local status_taps = 0
    local before_y, before_page = screen.front_box.y, screen.page
    screen:setStatus("Edizione delle 17:30 scaricata · tocca per aprirla", function() status_taps = status_taps + 1 end)
    check(screen.front_box.y > before_y and screen.status_rect and screen.front_box.y + screen.front_box.h == H,
        "the page under the status line, still to the screen's foot")
    check(screen.view.kind == "front" and screen.page ~= before_page and screen.page.box.y == screen.front_box.y,
        "the front page composed again for the room")
    texts = paint(screen, "the status line")
    check(has(texts, "Edizione delle 17:30 scaricata · tocca per aprirla"), "the status line drawn")
    bandDrawn("the front page under the status line")
    -- Its type is the plugin's own, as in the other apps; the header's title is News'
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "text" and call.text:find("^Edizione delle 17:30") then
            check(call.face == Theme.face("body_small"), "the status line in the plugin's small type")
        end
        if call.kind == "text" and call.text == "NEWS" then check(call.face == NewsFonts.uiFace(), "NEWS in News' size") end
    end
    tap(screen, W / 2, screen.status_rect.y + screen.status_rect.h / 2)
    check(status_taps == 1, "a tap on the status line")
    -- In an article, then cleared: the room back
    local id = screen.page.blocks[1].article
    screen:openArticle(id)
    swipe(screen, "west")
    paint(screen, "an article under the status line")
    screen:clearStatus()
    check(screen.front_box.y == before_y and screen.status_rect == nil, "the room back")
    check(screen.view.kind == "article" and screen.view.id == id, "still the article")
    paint(screen, "the article without the status line")
    tapBack(screen)
    check(screen.view.kind == "front" and screen.page.blocks[1].article == id and screen.page.box.y == before_y,
        "back on the front page, composed for the room as it is")
    -- In the longest article, on its last page: the status line coming and going keeps the
    -- page holding that page's first line
    local function lineText(line)
        local out = {}
        for _i, word in ipairs(line.words) do out[#out + 1] = word.text end
        return table.concat(out, " ")
    end
    local function firstLine(page)
        local piece = page[1]
        return piece.kind == "photo" and piece.file or lineText(piece.lines[1])
    end
    local function onPage(page, text)
        for _i, piece in ipairs(page) do
            if piece.file == text then return true end
            for _j, line in ipairs(piece.lines or {}) do if lineText(line) == text then return true end end
        end
        return false
    end
    local longest, most = nil, 0
    for id in pairs(screen.edition.by_id) do
        screen:openArticle(id)
        if #screen.article.pages > most then longest, most = id, #screen.article.pages end
        tapBack(screen)
    end
    -- Made longer here, in memory only, so that a page's first line moves with the room: sixty
    -- more paragraphs, each with its own words
    local long_article = screen.edition.by_id[longest]
    local kept_paragraphs = long_article.paragraphs
    long_article.paragraphs = {}
    for i = 1, 60 + #kept_paragraphs do
        long_article.paragraphs[i] = (kept_paragraphs[(i - 1) % #kept_paragraphs + 1]:gsub(" ", " " .. i .. " "))
    end
    screen:openArticle(longest)
    most = #screen.article.pages
    check(most >= 10, "an article of ten pages at least: " .. most)
    for _i = 2, most do swipe(screen, "west") end
    check(screen.view.n == most, "on its last page")
    local first_line = firstLine(screen.article.pages[most])
    screen:setStatus("Una riga di stato")
    check(onPage(screen.article.pages[screen.view.n], first_line),
        "the status line: the page holding the same first line, " .. screen.view.n .. " of " .. #screen.article.pages)
    swipe(screen, "east")
    first_line = firstLine(screen.article.pages[screen.view.n])
    screen:clearStatus()
    check(onPage(screen.article.pages[screen.view.n], first_line), "cleared: the page holding the same first line")
    tapBack(screen)
    long_article.paragraphs = kept_paragraphs
    print("status: ok")

    -- Behind: the state written, the photos freed; back in front, drawn again ---------------------------
    screen:show{ kind = "front" }
    paint(screen, "the front page")
    screen:onSuspend()
    check(state("edition") == BIG and state("page") == 1, "the state written behind")
    check(paused > 0, "the status bar paused")
    -- Drawn while behind (the panel open over the page, the device turned: held.lua): the front
    -- page has no photo; an article has its photo, and none is kept after the drawing
    paint(screen, "the front page drawn behind")
    check(pictures() == 0 and live == 0, "the front page drawn behind, no photo")
    screen:onResume()
    local with_photo = screen.page.blocks[1].article
    screen:openArticle(with_photo)
    check(screen.article.photo, "an article with a photo")
    paint(screen, "an article with its photo")
    check(live == 1 and pictures() == 1, "its photo decoded, and kept")
    screen:onSuspend()
    check(live == 0, "the photos freed behind")
    check(state("edition") == BIG and state("page") == 1, "an article behind: the state, the front page")
    paint(screen, "an article drawn behind")
    check(pictures() == 1 and live == 0, "an article drawn behind with its photo, none kept")
    local before_made = made
    paint(screen, "drawn behind again")
    check(made == before_made + 1 and live == 0, "decoded again for each drawing behind, none kept")
    -- A drawing that fails behind keeps none either
    local NewsArticle = require("pockobook/newsarticle")
    local article_paint = NewsArticle.paint
    NewsArticle.paint = function() error("a fault in drawing") end
    before_made = made
    Fake.reset()
    screen:paintTo(Fake.bb(), 0, 0)
    NewsArticle.paint = article_paint
    check(made > before_made and live == 0, "a drawing that fails behind keeps no photo")
    check(#logLines("wasn't drawn") == 1, "the fault in the log")
    for i = #logged, 1, -1 do
        if logged[i]:find("wasn't drawn", 1, true) then table.remove(logged, i) end
    end
    screen:onResume()
    paint(screen, "back in front")
    check(live == photosOn(screen) and live == 1 and pictures() == live, "the photo decoded again, and kept")
    before_made = made
    paint(screen, "back in front, drawn again")
    check(made == before_made and live == photosOn(screen), "in front, drawn again with the photo kept")
    -- The panel opened for real, as far as the stand-ins go: appscreen.lua's openPanel starts
    -- its night watch, the panel reaches the app as a Suspend, the dark mode switched in it
    -- makes the watch ask for the whole screen drawn again, which then has its photos
    local RealAppScreen = dofile("pockobook.koplugin/pockobook/appscreen.lua")
    local Night = package.loaded["pockobook/systemnight"]
    local switched = false
    Night.match = function()
        local was = switched
        switched = false
        return was
    end
    package.loaded["pockobook/systempanel"] = { open = function() return true end }
    rawset(_G, "G_reader_settings", { isTrue = function() return false end })
    local Stub = package.loaded["pockobook/appscreen"]
    local stub_panel = Stub.openPanel
    Stub.openPanel = RealAppScreen.openPanel
    local set_dirty, dirty = UIManager.setDirty, {}
    UIManager.setDirty = function(_self, widget, mode) dirty[#dirty + 1] = tostring(widget) .. " " .. tostring(mode) end
    paint(screen, "an article, before the panel")
    runScheduled()
    screen:openPanel()
    check(#scheduled == 1, "the panel open, its night watch started")
    screen:onSuspend()
    switched = true
    local watch = table.remove(scheduled, 1)
    watch()
    check(dirty[#dirty] == "all full", "the dark mode switched in the panel: the whole screen drawn again")
    paint(screen, "drawn again under the panel")
    check(pictures() == photosOn(screen) and pictures() > 0, "under the panel the article has its photo")
    check(live == 0, "and keeps none")
    RealAppScreen.stopNightWatch()
    check(#scheduled == 0, "the night watch stopped")
    Stub.openPanel, UIManager.setDirty, Night.match = stub_panel, set_dirty, nil
    package.loaded["pockobook/systempanel"] = nil
    rawset(_G, "G_reader_settings", nil)
    screen:onResume()
    paint(screen, "the panel closed")
    check(live == photosOn(screen), "the panel closed: the photo kept again")
    print("behind: ok")

    -- ‹ from the front page: the app goes behind ----------------------------------------------------------
    tapBack(screen)
    check(screen.view.kind == "front", "‹ from the article")
    went_behind = 0
    tapBack(screen)
    check(went_behind == 1 and screen.view.kind == "front", "‹ from the front page: goBehind")
    -- A tap on the header's title: nothing
    tap(screen, W / 2, screen.header.y + 5)
    check(screen.view.kind == "front", "a tap on the header's title does nothing")
    tap(screen, 610, 10)
    swipe(screen, "south", 20)
    check(panels == 2, "the panel from the status bar's handle and a swipe down from the top")
    print("back: ok")

    -- The header's icons: icons.lua's, each at its place; one that isn't there -------------------------
    -- home|‹ [index]   NEWS   [menu]: the index's beside the way out, the title in the middle of
    -- the screen, the menu's at the right edge. `out`: "home" or "back"
    check(screen.refresh_rect == nil and screen.download_rect == nil, "no icon of the refresh's or of the download's")
    local function header(what, title, out)
        texts = paint(screen, what)
        local back, index, menu = screen.back_rect, screen.index_rect, screen.menu_rect
        for _i, icon in ipairs{ { "list_menu", index }, { "rss_settings", menu } } do
            local call = iconAt(icon[1], icon[2])
            check(call and call.found and not call.circled, what .. ": " .. icon[1] .. ", at its place in the header")
        end
        check(#icons() == 3 and iconAt(out, back), what .. ": " .. out .. " and the two, nothing else: " .. #icons())
        -- Pressed: its inverted one, and the menu's in a black circle
        screen.pressed_back, screen.pressed_menu = true, true
        paint(screen, what .. ", pressed")
        check(iconAt(out .. "_inv", back) and iconAt("rss_settings", menu).circled, what .. ": pressed")
        screen.pressed_back, screen.pressed_menu = nil, nil
        paint(screen, what)
        local words
        for _i, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.text == title then words = call end
        end
        check(words, what .. ": the title " .. title)
        local left = math.floor((W - words.needs) / 2)
        check(words.x == 0 and words.w == W and words.align == nil, what .. ": the title centred on the screen")
        check(words.face == NewsFonts.uiFace() and words.y == screen.header.y and words.h == screen.header.h - Theme.line,
            what .. ": the title in NEWS' face and place")
        check(back.x + back.w < index.x and index.x + index.w < left, what .. ": the index's between ‹ and the title")
        check(left + words.needs < menu.x and W - (menu.x + menu.w) == back.x, what .. ": the menu's at the right, after the "
            .. "title, as far from the edge as the first from its own")
        check(index.y == back.y and menu.y == back.y, what .. ": all on one line")
    end
    header("the front page, its icons", "NEWS", "home")
    -- A drawing that isn't there: the rest drawn, its place still opens the index; one line in the log
    local kept_index = Icons.NEWS.index
    Icons.NEWS.index = "pockobook_news_gone"
    for _round = 1, 3 do
        texts = paint(screen, "the front page, the index's icon missing")
        check(has(texts, "NEWS") and has(texts, NewsEdition.title(big)), "the rest drawn")
        local gone = iconAt("pockobook_news_gone", screen.index_rect)
        check(gone and not gone.found, "the missing icon asked for at its place")
        check(iconAt(Icons.NEWS.menu, screen.menu_rect).found, "the menu's still drawn")
    end
    check(#logLines("no icon pockobook_news_gone") == 1, "one line in the log for the missing icon")
    tap(screen, screen.index_rect.x + screen.index_rect.w / 2, screen.index_rect.y + screen.index_rect.h / 2)
    check(screen.view.kind == "index", "its place still opens the index")
    paint(screen, "the index, the index's icon missing")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ back to the front page")
    Icons.NEWS.index = kept_index
    -- In an article, the same header, its theme's name in NEWS' place
    local in_article = screen.page.blocks[1].article
    screen:openArticle(in_article)
    check(screen.view.kind == "article", "an article")
    header("an article, its header", NewsEdition.upper(big.theme_name[big.by_id[in_article].theme]), "back")
    tapBack(screen)
    -- Names of every length: whole if there is room between the icons, else cut with "…"; one of
    -- nothing: no title, not NEWS
    local its_theme = big.by_id[in_article].theme
    local kept_name = screen.edition.theme_name[its_theme]
    for _i, case in ipairs{ { "Città e società", false }, { "Politica interna, giustizia e affari costituzionali", true },
                            { ("x"):rep(400), true } } do
        screen.edition.theme_name[its_theme] = case[1]
        screen:openArticle(in_article)
        local upper = NewsEdition.upper(case[1])
        check((screen.title ~= upper) == case[2], "a name: " .. (case[2] and "cut" or "whole") .. ": " .. tostring(screen.title))
        check(not case[2] or (screen.title:sub(-#"…") == "…" and upper:find(screen.title:sub(1, -#"…" - 1), 1, true) == 1),
            "a long name: its start and …: " .. screen.title)
        header("an article of " .. upper:sub(1, 20), screen.title, "back")
        tapBack(screen)
    end
    screen.edition.theme_name[its_theme] = ""
    screen:openArticle(in_article)
    texts = paint(screen, "an article of a theme without a name")
    check(not has(texts, "NEWS") and not has(texts, "") and newsIcons() == 2, "a name of nothing: no title, the icons")
    screen.edition.theme_name[its_theme] = kept_name
    tapBack(screen)
    -- In the index, ‹ and the two: the index's goes back to the front page
    screen:openIndex()
    header("the index, its header", "INDICE", "back")
    tap(screen, screen.index_rect.x + screen.index_rect.w / 2, screen.index_rect.y + screen.index_rect.h / 2)
    check(screen.view.kind == "front", "the index's icon in the index: back to the front page")
    screen:openIndex()
    tapBack(screen)
    check(screen.view.kind == "front", "back at the front page")
    print("icons: ok")

    -- The menu, as it is painted -------------------------------------------------------------------
    local FilterPopup = require("pockobook/filterpopup")
    local function popupOpen()
        for w in pairs(windows) do if w.name == "pockobook_filter_popup" then return w end end
    end
    -- What a popup paints inside itself: its icons, words and dotted lines, in order
    local function painted(popup, what)
        Fake.reset()
        popup:paintTo(Fake.bb())
        check(#Fake.outside(SCREEN) == 0 and #Fake.cut() == 0, what .. ": inside the screen, no word cut")
        local out = { icon = {}, text = {}, dotted = {}, rounded = {} }
        for _i, call in ipairs(Fake.calls) do
            if out[call.kind] then table.insert(out[call.kind], call) end
        end
        return out
    end
    local dp, ICON = Theme.dp, Theme.icon_size
    local border, side = Theme.fromDesign(8), dp(4.3) + dp(4.3) + dp(2.2)
    tap(screen, screen.menu_rect.x + 5, screen.menu_rect.y + 5)
    check(screen.pressed_menu and not popupOpen(), "the menu's icon pressed first")
    runScheduled()
    local menu = popupOpen()
    check(menu and not screen.pressed_menu, "then the menu")
    local ROWS = { { "Sincronizza edizione", "rss_archive" }, { "Aggiorna notizie", "rss_update_all" },
                   { "Aggiungi articolo", "rss_read_last" } }
    local widest = 0
    for _i, row in ipairs(ROWS) do widest = math.max(widest, Draw.textWidth(row[1], Theme.face("body"))) end
    local p = menu.popup
    check(p.x + p.w == screen.menu_rect.x + ICON and p.w == 2 * border + 4 * side + 2 * dp(5.4) + ICON + widest,
        "the menu's width: the firmware's and an icon's")
    local got = painted(menu, "the menu")
    check(#got.icon == 3 and #got.text == 3 and #got.dotted == 2 and #got.rounded == 0, "three icons, three words, two dotted "
        .. "lines, no radio button, no row chosen")
    for i, row in ipairs(ROWS) do
        local icon, words, r = got.icon[i], got.text[i], menu:itemRect(i)
        check(icon.name == row[2] and words.text == row[1] and words.align == "left", "row " .. i .. ": its icon, its words")
        check(icon.x == p.x + border + side + dp(5.4) and icon.w == ICON and words.x == icon.x + ICON, "row " .. i
            .. ": the icon from the dotted lines' end, the words after it")
        check(icon.y == r.y and icon.h == r.h and words.y == r.y and words.h == r.h and r.h == dp(52) and r.h >= ICON,
            "row " .. i .. ": level")
        local line = got.dotted[i]
        check(i == 3 or line.x == icon.x and line.y == r.y + r.h - 1 and line.x + line.w == p.x + p.w - (icon.x - p.x),
            "row " .. i .. ": a dotted line under it")
    end
    -- A row pressed: a black block, its words white, its icon inverted
    menu.pressed = 2
    got = painted(menu, "the menu, a row pressed")
    check(#got.rounded == 1 and #got.dotted == 0 and got.text[2].color == Theme.WHITE and got.text[1].color == Theme.BLACK
        and got.icon[2].inverted and not got.icon[1].inverted, "a row pressed: white on black, its icon too")
    menu.pressed = nil
    menu:onCancel()
    -- The same popup without icons (the notes' sort, the quotes'): words alone, as ever
    local below = Geom:new{ x = 1000, y = 130, w = ICON, h = ICON }
    local sort = FilterPopup:new{ plain = true, below = below, choices = { { text = "Per data", checked = true },
                                                                         { text = "Per pagina" }, { text = "Per colore" } } }
    got = painted(sort, "a popup without icons")
    widest = 0
    for _i, c in ipairs(sort.choices) do widest = math.max(widest, Draw.textWidth(c.text, Theme.face("body"))) end
    p = sort.popup
    check(p.w == 2 * border + 4 * side + 2 * dp(5.4) + widest and p.x + p.w == below.x + ICON, "without icons: as wide as ever")
    check(#got.icon == 0 and #got.text == 3 and #got.rounded == 1 and #got.dotted == 1, "without icons: words, the chosen one's "
        .. "block, a dotted line")
    for _i, words in ipairs(got.text) do
        check(words.x == p.x + border + side + dp(5.4) + dp(8.6) and words.w == p.w - 2 * (words.x - p.x),
            "without icons: the words where they were")
    end
    print("menu: ok")

    -- The index: from the header's icon; a theme chosen, scrolled, a title opened; back ---------------
    local function tapRect(r) tap(screen, r.x + r.w / 2, r.y + r.h / 2) end
    local function rowOf(col, key, id)
        for _i, row in ipairs(col.rows) do
            if row[key] == id then return row end
        end
    end
    local function stateIs(theme, left_from, right_from, what)
        local st = screen.index_state
        check(screen.view.kind == "index" and st.theme == theme and screen.index.theme == theme, what .. ": theme "
            .. tostring(screen.index.theme))
        check(st.left_from == left_from and screen.index.left.from == left_from, what .. ": left from "
            .. tostring(screen.index.left.from))
        check(st.right_from == right_from and screen.index.right.from == right_from, what .. ": right from "
            .. tostring(screen.index.right.from))
    end
    -- (every article has been opened above: the read marks cleared, for the titles to be bold)
    screen.store:set("read", nil)
    -- From the front page: the edition's first theme
    screen:show{ kind = "front" }
    paint(screen, "the front page, before the index")
    tapRect(screen.index_rect)
    stateIs(big.pages[1].theme, 1, 1, "from the front")
    texts = paint(screen, "the index")
    check(has(texts, "INDICE") and not has(texts, "NEWS"), "INDICE in the header")
    -- The front page's band, the index's body right under it
    local band = bandDrawn("the index")
    check(screen.index.box.y == band.y + band.h and screen.index.left.rows[1].y >= band.y + band.h
        and screen.index.right.rows[1].y >= band.y + band.h, "the index under the band")
    -- A tap on the band: nothing
    tapRect(screen.band)
    tap(screen, screen.index.left.x + 5, screen.band.y + 2)
    tap(screen, screen.index.right.x + 5, screen.band.y + screen.band.h - 1)
    stateIs(big.pages[1].theme, 1, 1, "a tap on the band: nothing")
    check(pageNumber() == nil and pictures() == 0 and live == 0, "no page / pages, no photo")
    tapRect(screen.index_rect)
    check(screen.view.kind == "front" and screen.index == nil, "the index's icon in the index: the front page")
    tapRect(screen.index_rect)
    check(screen.view.kind == "index" and screen.index_state.from.kind == "front", "and from there the index again")
    tapBack(screen)
    check(screen.view.kind == "front" and screen.index == nil, "‹ from the index: the front page")
    -- An article with its photo opened from the index: its photo kept while it is shown, freed
    -- when ‹ goes back to the index
    local lead = screen.page.blocks[1].article
    check(screen:show{ kind = "index", state = { theme = big.by_id[lead].theme, from = { kind = "front" } } },
        "the index on the lead's theme")
    screen:openArticle(lead)
    check(screen.view.kind == "article" and screen.came_from.kind == "index", "the lead opened from the index")
    paint(screen, "the lead from the index")
    check(pictures() == 1 and live == 1 and screen.dithered, "its photo drawn and kept, dithered")
    tapBack(screen)
    check(screen.view.kind == "index" and live == 0, "‹ to the index: the article's photo freed")
    paint(screen, "the index again")
    check(pictures() == 0 and live == 0 and not screen.dithered, "the index: no photo")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ from the index: the front page")
    -- The index kept on the 20th theme (as the screen keeps a theme chosen): its row shown
    local function indexOn20()
        return screen:show{ kind = "index", state = { theme = "tema-20", from = { kind = "front" } } }
    end
    check(indexOn20(), "the index on the 20th theme")
    check(screen.index.theme == "tema-20" and rowOf(screen.index.left, "theme", "tema-20"), "the 20th theme: its row")
    check(screen.index.left.from > 1 and screen.index.left.bar, "the themes scrolled to it")
    paint(screen, "the index on the 20th theme")
    -- The left column up by its arrow, then a theme chosen: its titles from the first, the left kept
    tapRect(screen.index.left.bar.up)
    stateIs("tema-20", 1, 1, "the themes up")
    paint(screen, "the themes up")
    tapRect(screen.index.left.bar.up)
    stateIs("tema-20", 1, 1, "a grey arrow does nothing")
    tapRect(rowOf(screen.index.left, "theme", "tema-2"))
    stateIs("tema-2", 1, 1, "the theme of twenty chosen")
    check(screen.index.left.rows[2].text.role == "index_title_bold", "the chosen theme in bold")
    check(screen.index.left.rows[1].text.role == "index_title", "the others not")
    paint(screen, "the theme of twenty")
    -- The titles: by the page keys, the swipes and the arrows, to the end and back
    check(screen.index.right.bar and screen.index.right.down_from, "the twenty titles scroll")
    local right_down = screen.index.right.down_from
    screen:onNextPage()
    stateIs("tema-2", 1, right_down, "PgFwd: the titles a screenful down")
    swipe(screen, "west")
    stateIs("tema-2", 1, right_down, "a swipe to the left does nothing in the index")
    -- A swipe up on the titles' column: a screenful on, the themes' column as it was; down: back
    local function inColumn(side)
        local col = screen.index[side]
        return col.x + col.w / 2, col.y + col.h / 3
    end
    screen:onPrevPage()
    stateIs("tema-2", 1, 1, "PgBack: the titles up again")
    local rx, ry = inColumn("right")
    swipe(screen, "north", ry, rx)
    stateIs("tema-2", 1, right_down, "a swipe up on the titles: a screenful on, the themes kept")
    swipe(screen, "south", ry, rx)
    stateIs("tema-2", 1, 1, "a swipe down on the titles: a screenful back")
    swipe(screen, "south", ry, rx)
    stateIs("tema-2", 1, 1, "a swipe down at the first: nothing")
    -- On the themes' column, the same for the themes (twenty: they don't all fit)
    local lx, ly = inColumn("left")
    local themes_down = screen.index.left.down_from
    check(themes_down, "the twenty themes scroll")
    swipe(screen, "north", ly, lx)
    stateIs("tema-2", themes_down, 1, "a swipe up on the themes: a screenful on, the titles kept")
    swipe(screen, "south", ly, lx)
    stateIs("tema-2", 1, 1, "a swipe down on the themes: back")
    -- Elsewhere (the gutter between the columns, the margin), nothing; down from the top, the panel
    local gutter_x = screen.index.left.x + screen.index.left.w + 2
    swipe(screen, "north", ry, gutter_x)
    swipe(screen, "north", ry, 2)
    stateIs("tema-2", 1, 1, "a swipe up off the columns: nothing")
    local panels_before = panels
    swipe(screen, "south", 20, rx)
    check(panels == panels_before + 1, "a swipe down from the top: the panel, in the index too")
    stateIs("tema-2", 1, 1, "and the index as it was")
    screen:onNextPage()
    stateIs("tema-2", 1, right_down, "PgFwd again")
    local guard = 0
    while screen.index.right.down_from do
        guard = guard + 1
        check(guard < 20, "the titles end")
        screen:onNextPage()
    end
    local last_from = screen.index.right.from
    screen:onNextPage()
    check(screen.index.right.from == last_from, "PgFwd at the end: nothing")
    paint(screen, "the titles' last screenful")
    screen:onPrevPage()
    check(screen.index.right.from < last_from, "PgBack: a screenful up")
    while screen.index.right.up_from do screen:onPrevPage() end
    stateIs("tema-2", 1, 1, "PgBack to the first")
    -- PgBack at the first: the front page; a swipe to the right in the index, the same
    screen:onPrevPage()
    check(screen.view.kind == "front" and screen.index == nil, "PgBack at the titles' first: the front page")
    screen:onNextPage()
    check(screen.view.kind == "index", "and the index again")
    swipe(screen, "east")
    check(screen.view.kind == "front", "a swipe to the right in the index: the front page")
    check(screen:show{ kind = "index", state = { theme = "tema-2", from = { kind = "front" } } }, "the theme of twenty again")
    stateIs("tema-2", 1, 1, "the theme of twenty again")
    tapRect(screen.index.right.bar.down)
    stateIs("tema-2", 1, right_down, "the titles' down arrow")
    -- The left column down, a theme there chosen: the left kept, the right from its first
    local left_down = screen.index.left.down_from
    tapRect(screen.index.left.bar.down)
    stateIs("tema-2", left_down, right_down, "the themes' down arrow")
    tapRect(rowOf(screen.index.left, "theme", "tema-18"))
    stateIs("tema-18", left_down, 1, "a theme on the second screenful chosen")
    tapRect(screen.index.left.bar.up)
    tapRect(rowOf(screen.index.left, "theme", "tema-2"))
    tapRect(screen.index.right.bar.down)
    stateIs("tema-2", 1, right_down, "back to the theme of twenty, scrolled")
    -- A title opens its article, which is then read; ‹ back to the index as it was, the title
    -- no longer bold; ‹ again to the page
    local title_row = screen.index.right.rows[1]
    for _i, row in ipairs(screen.index.right.rows) do
        check(row.text.role == "index_article_bold", "the titles not read: bold")
    end
    tapRect(title_row)
    check(screen.view.kind == "article" and screen.view.id == title_row.article, "a title opens its article")
    check(big.by_id[title_row.article].theme == "tema-2", "an article of the chosen theme")
    check(type(state("read")) == "table" and state("read")[title_row.article] == true, "read, in the state on disk")
    paint(screen, "an article from the index")
    tap(screen, W * 0.75, H / 2)
    tapBack(screen)
    stateIs("tema-2", 1, right_down, "‹ from the article: the index as it was")
    check(rowOf(screen.index.right, "article", title_row.article).text.role == "index_article", "the title read: not bold")
    check(screen.index.right.rows[2].text.role == "index_article_bold", "the others still bold")
    paint(screen, "the index again")
    -- The status line: the index composed again lower, then back up
    local index_y = screen.index.box.y
    screen:setStatus("Una riga di stato")
    check(screen.index.box.y > index_y and screen.index.box.y == screen.index_box.y, "the index under the status line")
    stateIs("tema-2", 1, right_down, "the status line: the same theme and rows")
    paint(screen, "the index under the status line")
    bandDrawn("the index under the status line")
    check(screen.index.box.y == screen.band.y + screen.band.h, "the index under the band, under the status line")
    -- Its columns scroll below it (a screenful is a row less there), a tap on the band nothing
    rx, ry = inColumn("right")
    swipe(screen, "south", ry, rx)
    local up_from = screen.index.right.from
    check(up_from < right_down, "under the status line: a swipe down on the titles")
    tapRect(screen.index.right.bar.down)
    check(screen.index.right.from > up_from, "under the status line: the titles' arrow")
    screen:show{ kind = "index", state = { theme = "tema-2", left_from = 1, right_from = right_down, from = { kind = "front" } } }
    tapRect(screen.band)
    stateIs("tema-2", 1, right_down, "under the status line: a tap on the band, nothing")
    -- In an article from the index, the status line cleared: the index back up when ‹
    tapRect(screen.index.right.rows[1])
    screen:clearStatus()
    tapBack(screen)
    check(screen.index.box.y == index_y, "the index back up")
    stateIs("tema-2", 1, right_down, "the same after the article")
    -- The index's icon in an article: the index on the article's theme, its titles from the
    -- first, the theme in view; ‹ from there the front page. From an article opened from the index
    tapRect(screen.index.right.rows[1])
    check(screen.view.kind == "article" and screen.came_from.kind == "index", "an article from the index, scrolled")
    tapRect(screen.index_rect)
    stateIs("tema-2", 1, 1, "its index's icon: its theme, the titles from the first")
    paint(screen, "the index from an article")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ from there: the front page")
    -- From one opened from the front page, of a theme far down the themes' column
    local far = big.pages[20].articles[1]
    screen:openArticle(far)
    check(screen.came_from.kind == "front", "an article of the 20th theme, from the front page")
    paint(screen, "an article of the 20th theme")
    tapRect(screen.index_rect)
    check(screen.view.kind == "index" and screen.index.theme == "tema-20" and rowOf(screen.index.left, "theme", "tema-20")
        and screen.index.right.from == 1 and live == 0, "its index's icon: the 20th theme, in view, the photo freed")
    tapRect(screen.index.right.rows[1])
    check(screen.view.kind == "article", "a title there opens its article")
    tapBack(screen)
    check(screen.view.kind == "index" and screen.index.theme == "tema-20", "and ‹ the index on it")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ again: the front page")
    -- The header's places in an article: each icon its own, all over its place; elsewhere in the
    -- header nothing; the page never turned
    screen:show{ kind = "article", id = long_id, n = 2 }
    check(screen.view.n == 2, "an article at its page 2")
    local function corners(r)
        return { { r.x, r.y }, { r.x + r.w - 1, r.y }, { r.x, r.y + r.h - 1 }, { r.x + r.w - 1, r.y + r.h - 1 } }
    end
    for _i, p in ipairs(corners(screen.menu_rect)) do
        tap(screen, p[1], p[2])
        runScheduled()
        check(popupOpen(), "the menu's, all over its place")
        popupOpen():onCancel()
    end
    check(not popupOpen(), "each closed")
    tap(screen, W / 2, screen.header.y + 5)
    tap(screen, W / 2, screen.header.y + screen.header.h - 1)
    tap(screen, W - 1, screen.header.y + 60)
    tap(screen, screen.back_rect.x + screen.back_rect.w + 3, screen.header.y + 60)
    check(screen.view.kind == "article" and screen.view.n == 2, "no page turned, not gone back")
    for _i, p in ipairs(corners(screen.index_rect)) do
        screen:show{ kind = "article", id = long_id, n = 2 }
        tap(screen, p[1], p[2])
        check(screen.view.kind == "index" and screen.index.theme == big.by_id[long_id].theme, "the index's, all over its place")
    end
    -- Back in the index on the theme of twenty, scrolled, for what follows
    check(screen:show{ kind = "index", state = { theme = "tema-2", left_from = 1, right_from = right_down,
                                                 from = { kind = "front" } } }, "the theme of twenty again")
    stateIs("tema-2", 1, right_down, "the theme of twenty, scrolled")
    -- Behind, in the index and in an article opened from it: the page the index came from
    screen:onSuspend()
    check(state("page") == 1 and state("edition") == BIG, "behind in the index: the front page")
    screen:onResume()
    paint(screen, "the index back in front")
    tapRect(screen.index.right.rows[1])
    screen:onSuspend()
    check(state("page") == 1, "behind in an article from the index: the same")
    screen:onResume()
    tapBack(screen)
    -- Composing that fails: what is shown stays, a line in the log, nothing raised
    local index_compose = NewsIndex.compose
    NewsIndex.compose = function() error("a fault in the index") end
    local kept_index = screen.index
    check(pcall(tapRect, rowOf(screen.index.left, "theme", "tema-5")), "a fault choosing a theme doesn't raise")
    check(screen.index == kept_index, "the index as it was")
    stateIs("tema-2", 1, right_down, "the state as it was")
    check(#logLines("index not composed") == 1, "one line in the log")
    check(pcall(screen.setStatus, screen, "Una riga"), "setStatus in the index doesn't raise")
    check(screen.index == kept_index and screen.status, "the status line set, the index as it was")
    paint(screen, "the index kept under the status line")
    check(pcall(screen.clearStatus, screen), "clearStatus in the index doesn't raise")
    paint(screen, "the index kept")
    tapBack(screen)
    check(screen.view.kind == "front" and screen.index == nil, "‹ from the index: the front page")
    paint(screen, "the page the index came from")
    tapRect(screen.index_rect)
    check(screen.view.kind == "front", "an index that doesn't compose isn't opened")
    NewsIndex.compose = index_compose
    tapRect(screen.index_rect)
    check(screen.view.kind == "index" and screen.index.theme == big.pages[1].theme, "it opens again")
    tapBack(screen)
    -- Composed again for a lower room (the status line, say): the chosen theme, last on its
    -- screenful, still shown
    indexOn20()
    tapRect(screen.index.left.bar.up)
    local last_row = screen.index.left.rows[#screen.index.left.rows].theme
    tapRect(rowOf(screen.index.left, "theme", last_row))
    check(screen.index.theme == last_row and screen.index.left.from == 1, "the last theme of the screenful chosen")
    local room = screen.index_box
    screen.index_box = { x = room.x, y = room.y + 120, w = room.w, h = room.h - 120 }
    check(screen:recompose(), "composed again for a lower room")
    check(rowOf(screen.index.left, "theme", last_row), "the chosen theme still shown in the lower room")
    paint(screen, "the index in a lower room")
    screen:layout()
    screen:recompose()
    check(rowOf(screen.index.left, "theme", last_row), "and back in the room as it was")
    -- Drawn behind (the panel open, the device turned): in the index and in an article from it
    screen:onSuspend()
    check(state("page") == 1, "behind in the index: the front page")
    paint(screen, "the index drawn behind")
    screen:onResume()
    tapRect(screen.index.right.rows[1])
    screen:onSuspend()
    check(state("page") == 1, "behind in an article from the index: the same")
    paint(screen, "an article from the index drawn behind")
    check(live == 0, "no photo kept behind")
    screen:onResume()
    -- ‹ from that article when the index no longer composes: the page the index came from
    NewsIndex.compose = function() error("a fault in the index") end
    local warned_index = #logLines("index not composed")
    check(pcall(tapBack, screen), "‹ doesn't raise")
    NewsIndex.compose = index_compose
    check(screen.view.kind == "front", "‹: the front page the index came from")
    check(screen.index == nil and screen.index_state == nil, "the index's state dropped")
    check(#logLines("index not composed") == warned_index + 1, "one line in the log")
    paint(screen, "the page after an index that didn't compose")
    -- Another edition opened in the index, and in an article from it: its first page, the
    -- index gone, the state that edition's page 1
    for _i, in_article in ipairs{ false, true } do
        local what = in_article and "in an article from the index" or "in the index"
        screen:show{ kind = "front" }
        tapRect(screen.index_rect)
        if in_article then tapRect(screen.index.right.rows[1]) end
        check(next(state("read") or {}) ~= nil, what .. ": some read marks of this edition's")
        check(screen:openEdition(OLD), what .. ": another edition opened")
        for article_id in pairs(state("read") or {}) do
            check(screen.edition.by_id[article_id], what .. ": only the marks of its articles kept")
        end
        check(screen.view.kind == "front", what .. ": at its front page")
        check(screen.index == nil and screen.index_state == nil and screen.came_from == nil, what .. ": the index gone")
        paint(screen, what .. ": another edition")
        screen:onSuspend()
        check(state("edition") == OLD and state("page") == 1, what .. ": the state, the new edition's page 1")
        screen:onResume()
        check(screen:openEdition(BIG), what .. ": back to the first edition")
    end
    print("index: ok")

    -- Closed from the task manager: Close, then Exit ----------------------------------------------------
    screen:openArticle(screen.page.blocks[1].article)
    paint(screen, "an article with its photo")
    check(live == 1, "its photo kept")
    -- (the state as an older app left it, for the close to write it)
    screen.store:set("edition", OLD)
    screen.store:set("page", 3)
    screen:onClose()
    check(live == 0, "the photos freed at the close")
    check(state("edition") == BIG and state("page") == 1, "the state written at the close")
    check(not windows[screen], "the screen closed")
    screen = NewsScreen.open()
    restore(screen)
    check(screen.edition.id == BIG and screen.view.kind == "front", "opened again at the front page")
    screen:openArticle(screen.page.blocks[1].article)
    paint(screen, "an article with its photo")
    screen.store:set("page", 5)
    screen:onExit()
    check(live == 0 and state("edition") == BIG and state("page") == 1 and NewsScreen.open() ~= screen, "Exit, the same")
    screen = NewsScreen.open()
    restore(screen)
    check(screen.view.kind == "front", "at the front page")
    NewsScreen.close()
    print("close: ok")

    -- Another edition; one whose photo is missing; one that doesn't decode ------------------------------
    saved[STATE] = { edition = BIG, page = 999 }
    screen = NewsScreen.open()
    restore(screen)
    check(screen.view.kind == "front", "a page an older app wrote: the front page")
    local writes = flushes
    check(screen:openEdition(OLD) and screen.edition.id == OLD and screen.view.kind == "front",
        "another edition, at its front page")
    check(flushes == writes and state("edition") == BIG, "the state changed in memory only")
    check(not screen:openEdition(BAD) and screen.edition.id == OLD, "one cut short isn't opened")
    paint(screen, "the example's front page")
    -- The lead's photo isn't there: its article has none
    local lead = screen.edition.front.lead
    screen:openArticle(lead)
    check(screen.article.photo == nil, "no photo for a file that isn't there")
    paint(screen, "an article whose photo isn't there")
    check(pictures() == 0 and live == 0, "nothing decoded for it")
    tapBack(screen)
    -- A box's photo doesn't decode: its article composed again without it, once
    local second = screen.edition.front.secondary[1]
    broken[screen.edition.by_id[second].photo.file] = true
    screen:openArticle(second)
    check(screen.article.photo, "the article with its photo, until it's decoded")
    local generation = screen.generation
    paint(screen, "an article whose photo doesn't decode")
    check(screen.article.photo == nil and screen.no_photo[screen.edition.by_id[second].photo.file] and live == 0 and pictures() == 0,
        "composed again without it")
    check(screen.generation == generation + 2, "composed again once (the front page and the article, one each)")
    check(#logLines("didn't decode") == 1, "one line in the log for it")
    tapBack(screen)
    -- Opened again: no photo, nothing tried again
    screen:openArticle(second)
    check(screen.article.photo == nil, "opened again: still without it")
    paint(screen, "the article again")
    check(#logLines("didn't decode") == 1, "not tried again")
    tapBack(screen)
    check(screen.view.kind == "front", "back on the front page")
    paint(screen, "the front page again")
    print("photos: ok")

    -- An article saved from Safari: several pictures a page, from the collection's folder ----------------
    local SAVED = "00000000a001"
    local function pic(n) return string.format("%012x.jpg", 0xa100 + n) end
    local function words(n) return (PARAGRAPH .. " "):rep(n) end
    local collection = NewsSaved.new{ dir = ROOT .. "/pockobook-news-safari" }
    for n = 1, 6 do check(collection:put(pic(n), bytes(SAVED, pic(n))), "a picture put") end
    check(collection:putNew(json.encode{ version = 1, pending = 0, failed = array{}, articles = array{ {
        id = SAVED, saved = 1797312600, title = "Un articolo salvato", outlet = "Il Sito", blocks = array{
            { kind = "text", text = words(1) },
            { kind = "chart", file = pic(1), w = 500, h = 200, caption = "Il primo grafico" },
            { kind = "table", file = pic(2), w = 600, h = 200 },
            { kind = "chart", file = pic(3), w = 500, h = 200, caption = "Il terzo grafico" },
            { kind = "head", text = "Un titoletto" }, { kind = "text", text = words(12) },
            { kind = "chart", file = pic(4), w = 700, h = 500 }, { kind = "text", text = words(12) },
            { kind = "chart", file = pic(5), w = 700, h = 500 },
            { kind = "chart", file = pic(1), w = 500, h = 200 }, { kind = "chart", file = pic(1), w = 400, h = 160 },
        } } } }) and collection:commit(), "the collection on the reader")
    os.remove(ROOT .. "/pockobook-news-safari/" .. pic(5):sub(1, 12) .. ".foto") -- lost since
    NewsSaved.join(screen.edition, collection:load())
    -- What the pictures drawn were decoded from
    local drawn_files = {}
    local blitFrom = Draw.blitFrom
    Draw.blitFrom = function(bb, src, ...)
        drawn_files[#drawn_files + 1] = src.data:match("/(%x+%.jpg)$")
        return blitFrom(bb, src, ...)
    end
    local function drawn(what)
        drawn_files = {}
        local drawn_texts = paint(screen, what)
        return table.concat(drawn_files, " "), drawn_texts
    end
    local read_before, live_before = made, live
    screen:openArticle(SAVED)
    check(made == read_before and live == live_before, "composed: no picture decoded")
    local shown_files, saved_texts = drawn("a saved article")
    table.sort(drawn_files)
    check(table.concat(drawn_files, " ") == pic(1) .. " " .. pic(2) .. " " .. pic(3) and live == 3 and screen.dithered,
        "the page's three pictures, decoded and kept: " .. shown_files)
    check(has(saved_texts, "SAFARI"), "SAFARI in the header")
    -- In the dark the charts keep their colours, the table goes with the page
    check(#own_colours == 2 and own_colours[1].w == 500 and own_colours[2].w == 500, "the charts only in their own colours")
    local decoded = made
    drawn("the same page again")
    check(made == decoded, "kept while the page is shown")
    -- Another page: those freed, all of them; the last, a chart twice at two sizes; the lost one nowhere
    local all = {}
    for n = 2, #screen.article.pages do
        swipe(screen, "west")
        check(live == 0, "the pictures freed as the page changes")
        for file in drawn("page " .. n):gmatch("%S+") do all[#all + 1] = file end
        check(live == #screen:photoPieces(), "only the page's")
    end
    check(table.concat(all, " ") == pic(4) .. " " .. pic(1) .. " " .. pic(1), "the others in order: " .. table.concat(all, " "))
    screen:onSuspend()
    check(live == 0, "all freed behind")
    screen:onResume()
    screen:show{ kind = "article", id = SAVED, n = 1 }
    drawn("the first page again")
    tapBack(screen)
    check(live == 0, "and on the way back")
    -- One that doesn't decode: the article without it and its caption, the others drawn
    broken[pic(3)] = true
    local lines_before = #logLines("didn't decode")
    screen:openArticle(SAVED)
    shown_files, saved_texts = drawn("a saved article, a picture spoilt")
    check(not shown_files:find(pic(3), 1, true) and shown_files:find(pic(1), 1, true) and shown_files:find(pic(2), 1, true),
        "the others drawn: " .. shown_files)
    check(has(saved_texts, "primo") and not has(saved_texts, "terzo"), "its caption gone with it")
    check(live == #screen:photoPieces() and #logLines("didn't decode") == lines_before + 1, "nothing left over, a line in the log")
    broken[pic(3)] = nil
    tapBack(screen)
    Draw.blitFrom = blitFrom
    NewsSaved.join(screen.edition, nil)
    os.execute("rm -rf " .. quote(ROOT .. "/pockobook-news-safari"))
    print("saved: ok")

    -- The state naming an edition gone: the newest ---------------------------------------------------------
    NewsScreen.close()
    check(state("edition") == OLD, "the other edition in the state")
    saved[STATE] = { edition = "2026-12-01-0630", page = 2 }
    screen = NewsScreen.open()
    check(screen.edition.id == BIG and screen.view.kind == "front", "an edition gone: the newest, at its front page")
    NewsScreen.close()
    restore()
    -- The state's edition older than the newest that reads: the newest, at its first page
    saved[STATE] = { edition = OLD, page = 2 }
    screen = NewsScreen.open()
    check(screen.edition.id == BIG and screen.view.kind == "front", "a newer edition on the reader: it opens")
    check(mode(DIR .. "/" .. OLD) == nil, "the state's, older, taken away")
    restore(screen)
    -- Going behind and back isn't a start: the edition and what is shown stay
    screen:openEdition(OLD)
    local an_article = screen.page.blocks[2].article
    screen:openArticle(an_article)
    screen:onSuspend()
    screen:onResume()
    check(screen.edition.id == OLD and screen.view.kind == "article" and screen.view.id == an_article,
        "behind and back: the same edition, the same article")
    NewsScreen.close()
    check(state("edition") == OLD and state("page") == 1, "the state: the older one, its front page")
    restore()
    -- The state's edition the newest that reads (the one after it cut short): it opens
    saved[STATE] = { edition = BIG, page = 1 }
    screen = NewsScreen.open()
    check(screen.edition.id == BIG and screen.view.kind == "front", "the state's edition the newest that reads")
    NewsScreen.close()
    restore()
    -- A page an older app wrote, or anything else: the front page, the state's page 1 at the close
    local stranger = { 2, "3", 42, "x", 2.5, -3, {}, true, 0 / 0 }
    for i = 1, #stranger do
        saved[STATE] = { edition = BIG, page = stranger[i] }
        screen = NewsScreen.open()
        check(screen.edition.id == BIG and screen.view.kind == "front", "the state's page " .. tostring(stranger[i])
            .. ": the front page")
        NewsScreen.close()
        restore()
        check(state("page") == 1, "the state's page " .. tostring(stranger[i]) .. ": 1 at the close")
    end
    -- The state's edition listed, then gone before it's loaded: the newest that loads, and it is
    -- tried once
    local listIds = NewsStore.ids
    NewsStore.ids = function(self)
        local out = listIds(self)
        os.rename(DIR .. "/" .. BIG .. "/edizione.json", DIR .. "/" .. BIG .. "/edizione.json.via")
        return out
    end
    saved[STATE] = { edition = BIG, page = 2 }
    local warned_before = #logLines("edition " .. BIG:gsub("%-", "%%-") .. " not read")
    screen = NewsScreen.open()
    NewsStore.ids = listIds
    os.rename(DIR .. "/" .. BIG .. "/edizione.json.via", DIR .. "/" .. BIG .. "/edizione.json")
    check(screen.edition.id == OLD and screen.view.kind == "front", "listed but not loaded: the one before")
    restore(screen)
    check(#logLines("edition " .. BIG:gsub("%-", "%%-") .. " not read") == warned_before + 1, "tried once, one line in the log")
    NewsScreen.close()
    -- An edition with no themes and no articles: one empty front page (the newest, so that the
    -- state's opens; taken away after)
    local EMPTY = "2026-12-17-0630"
    put(EMPTY, json.encode{ v = 1, id = EMPTY, made = 1797312600, kind = "extra", themes = array{}, articles = array{},
                            pages = array{}, front = { secondary = array{}, briefs = array{} } })
    saved[STATE] = { edition = EMPTY, page = 1 }
    screen = NewsScreen.open()
    restore(screen)
    check(screen.edition.id == EMPTY and #screen.page.blocks == 0, "an empty edition: an empty front page")
    texts = paint(screen, "an empty edition")
    check(has(texts, NewsEdition.title(screen.edition)) and pageNumber() == nil, "the band, no footer")
    tap(screen, W / 2, H / 2)
    swipe(screen, "east")
    screen:onPrevPage()
    check(screen.view.kind == "front", "nothing to open, nowhere to go back to")
    -- Its index: empty, and nothing in it raises
    tapRect(screen.index_rect)
    check(screen.view.kind == "index" and screen.index.theme == nil and #screen.index.left.rows == 0
        and #screen.index.right.rows == 0, "no themes: an empty index")
    paint(screen, "an empty index")
    for y = screen.body_y, H - 1, 60 do
        check(pcall(tap, screen, W / 2, y) and pcall(tap, screen, 100, y), "a tap in the empty index")
    end
    check(pcall(screen.onNextPage, screen) and pcall(swipe, screen, "west") and pcall(swipe, screen, "north")
        and pcall(swipe, screen, "south"), "keys and swipes in the empty index")
    check(screen.view.kind == "index", "nothing moves it")
    check(pcall(screen.onPrevPage, screen) and screen.view.kind == "front", "PgBack: the front page")
    tapRect(screen.index_rect)
    check(pcall(swipe, screen, "east") and screen.view.kind == "front", "a swipe to the right: the front page")
    tapRect(screen.index_rect)
    check(pcall(screen.setStatus, screen, "Una riga") and pcall(screen.clearStatus, screen), "the status line in it")
    check(pcall(screen.onSuspend, screen) and pcall(screen.onResume, screen), "behind and in front")
    check(screen.view.kind == "index", "still the empty index")
    paint(screen, "the empty index again")
    tapBack(screen)
    check(screen.view.kind == "front", "‹ from the empty index: the front page")
    NewsScreen.close()
    os.execute("rm -rf " .. quote(DIR .. "/" .. EMPTY))
    -- One of tomorrow's (six boxes, twelve briefs), the newest: it opens, one front page, each
    -- block its article (taken away after)
    local TOMORROW = "2026-12-17-1730"
    put(TOMORROW, built(TOMORROW, true))
    screen = NewsScreen.open()
    restore(screen)
    check(screen.edition.id == TOMORROW and screen.view.kind == "front", "tomorrow's edition opens")
    check(#screen.edition.front.secondary == 6 and #screen.edition.front.briefs == 12, "six boxes and twelve briefs")
    local boxes, briefs_shown = 0, 0
    for _i, block in ipairs(screen.page.blocks) do
        for _j, part in ipairs(block.parts) do
            if part.kind == "title" and part.role == "box_title" then boxes = boxes + 1 end
            if part.kind == "bullet" then briefs_shown = briefs_shown + 1 end
        end
    end
    check(boxes == 6 and briefs_shown >= 1, "the six boxes and some briefs: " .. boxes .. ", " .. briefs_shown)
    paint(screen, "tomorrow's front page")
    for _i, block in ipairs(screen.page.blocks) do
        tap(screen, block.rect.x + block.rect.w / 2, block.rect.y + block.rect.h / 2)
        check(screen.view.kind == "article" and screen.view.id == block.article, "tomorrow's: a block opens its article")
        paint(screen, "tomorrow's article")
        tapBack(screen)
    end
    NewsScreen.close()
    os.execute("rm -rf " .. quote(DIR .. "/" .. TOMORROW))
    print("state: ok")

    -- Composing that fails: the edition before, the article not opened, the screen still works ---------
    local compose = NewsLayout.compose
    NewsLayout.compose = function(args)
        if args.edition.id == BIG then error("a fault in composing") end
        return compose(args)
    end
    saved[STATE] = { edition = BIG, page = 1 }
    local ok_open, opened_screen = pcall(NewsScreen.open)
    check(ok_open, "a fault in composing doesn't stop the app: " .. tostring(opened_screen))
    screen = opened_screen
    restore(screen)
    check(screen.edition.id == OLD and screen.view.kind == "front", "the edition before opens")
    check(#logLines("not composed") >= 1, "the fault in the log")
    local old_page = screen.page
    check(pcall(screen.openEdition, screen, BIG), "opening it later doesn't raise either")
    check(screen.edition.id == OLD and screen.page == old_page, "and the edition shown stays as it was")
    paint(screen, "after a fault in composing")
    NewsLayout.compose = compose
    local NewsArticle = require("pockobook/newsarticle")
    local article_compose = NewsArticle.compose
    local victim = screen.page.blocks[1]
    NewsArticle.compose = function(args)
        if args.article.id == victim.article then error("a fault in an article") end
        return article_compose(args)
    end
    local ok_tap, tap_err = pcall(tap, screen, victim.rect.x + victim.rect.w / 2, victim.rect.y + victim.rect.h / 2)
    check(ok_tap, "a fault in an article doesn't stop the app: " .. tostring(tap_err))
    check(screen.view.kind == "front", "the article isn't opened, the page stays")
    paint(screen, "after a fault in an article")
    local fine = screen.page.blocks[2]
    tap(screen, fine.rect.x + fine.rect.w / 2, fine.rect.y + fine.rect.h / 2)
    check(screen.view.kind == "article" and screen.view.id == fine.article, "another article opens")
    paint(screen, "another article")
    tapBack(screen)
    NewsArticle.compose = article_compose
    NewsScreen.close()
    -- The band's line failing for the newest edition, after its page is composed: the one
    -- before opens
    local title, bad_page = NewsEdition.title, nil
    NewsLayout.compose = function(args)
        local out = compose(args)
        if args.edition.id == BIG then bad_page = out end
        return out
    end
    NewsEdition.title = function(ed)
        if ed.id == BIG then error("a fault in the band") end
        return title(ed)
    end
    saved[STATE] = { edition = BIG, page = 1 }
    ok_open, opened_screen = pcall(NewsScreen.open)
    check(ok_open, "a fault in the band doesn't stop the app: " .. tostring(opened_screen))
    screen = opened_screen
    restore(screen)
    check(bad_page and screen.edition.id == OLD and screen.view.kind == "front" and screen.page ~= bad_page,
        "the edition before opens")
    paint(screen, "after a fault in the band")
    NewsLayout.compose, NewsEdition.title = compose, title
    NewsScreen.close()
    -- Composing again that fails (the status line set or cleared): what was composed stays,
    -- the status line changes, a line in the log, nothing raised
    saved[STATE] = { edition = BIG, page = 1 }
    screen = NewsScreen.open()
    restore(screen)
    paint(screen, "the front page")
    local kept_page, kept_first = screen.page, screen.page.blocks[1].article
    NewsLayout.compose = function() error("a fault in composing again") end
    local warned = #logLines("not composed again")
    check(pcall(screen.setStatus, screen, "Una riga"), "setStatus doesn't raise")
    check(screen.status and screen.status.text == "Una riga", "the status line set")
    check(screen.page == kept_page and screen.view.kind == "front", "the page as it was")
    check(#logLines("not composed again") == warned + 1, "one line in the log")
    paint(screen, "the status line set, the page as it was")
    check(pcall(screen.clearStatus, screen) and screen.status == nil, "clearStatus doesn't raise, the line goes")
    check(screen.page == kept_page, "the same page")
    paint(screen, "the status line cleared")
    -- In an article
    screen:openArticle(kept_first)
    local kept_article = screen.article
    NewsArticle.compose = function() error("a fault in an article again") end
    check(pcall(screen.setStatus, screen, "Una riga"), "in an article, setStatus doesn't raise")
    check(screen.article == kept_article and screen.page == kept_page, "the article as it was")
    paint(screen, "an article, the status line set")
    check(pcall(screen.clearStatus, screen), "in an article, clearStatus doesn't raise")
    NewsArticle.compose = article_compose
    tapBack(screen)
    -- A photo that doesn't decode while composing again fails: the article drawn as it was,
    -- the photo's place empty, no endless round
    local broken_file = screen.edition.by_id[kept_first].photo.file
    broken[broken_file] = true
    screen:openArticle(kept_first)
    kept_article = screen.article
    check(kept_article.photo, "an article with a photo")
    warned = #logLines("not composed again")
    paint(screen, "a photo that doesn't decode, composing again failing")
    check(screen.article == kept_article and screen.page == kept_page, "the article and the page as they were")
    check(pictures() == 0 and live == 0, "its place empty, nothing kept")
    check(#logLines("not composed again") == warned + 1, "one line in the log")
    NewsLayout.compose = compose
    broken[broken_file] = nil
    tapBack(screen)
    NewsScreen.close()
    print("faults: ok")

    -- A new edition opened from an article (the tap on «tap to open it»): the article stays,
    -- at the page holding the same line, if the new edition has it; else its front page ----------
    local NewsArticleNow = require("pockobook/newsarticle")
    saved[STATE] = { edition = BIG, page = 1 }
    screen = NewsScreen.open()
    restore(screen)
    -- The longest of its articles
    local long_id, most = nil, 0
    for _i, page in ipairs(big.pages) do
        for _j, id in ipairs(page.articles) do
            screen:openArticle(id)
            if #screen.article.pages > most then long_id, most = id, #screen.article.pages end
        end
    end
    check(most >= 4, "an article of four pages at least: " .. most)
    screen:show{ kind = "article", id = long_id, n = 3 }
    -- The line that offers it, as newssync.lua sets it; the first line of the page shown
    local NEXT, OTHER = "2026-12-18-0630", "2026-12-18-1800"
    put(NEXT, built(NEXT))
    screen:setStatus("Edizione delle 06:30 scaricata · tocca per aprirla", function() screen.sync:open(NEXT, true) end)
    check(screen.view.n == 3, "the article at its page 3, under the line")
    local mark = NewsArticleNow.anchor(screen.article, screen.view.n)
    paint(screen, "an article at its page 3 under the line")
    tap(screen, W / 2, screen.status_rect.y + screen.status_rect.h / 2)
    check(screen.edition.id == NEXT and screen.status == nil, "the tap: the new edition, the line gone")
    check(screen.view.kind == "article" and screen.view.id == long_id, "the article read is in it: it stays")
    check(screen.view.n == NewsArticleNow.pageWith(screen.article, mark) and screen.view.n >= 2,
        "at the page holding the same line: " .. screen.view.n)
    check(state("read") and state("read")[long_id] == true, "still read")
    check(mode(DIR .. "/" .. BIG) == nil and #screen.ids == 1 and screen.ids[1] == NEXT,
        "the edition before taken away: one on the reader")
    paint(screen, "the article in the new edition")
    tapBack(screen)
    check(screen.view.kind == "front" and screen.edition.id == NEXT, "‹: the new edition's front page")
    -- The new one without that article: its front page
    screen:show{ kind = "article", id = long_id, n = 2 }
    local other_text = exampleAs(OTHER)
    check(not NewsEdition.read(other_text).by_id[long_id], "the other edition hasn't it")
    put(OTHER, other_text)
    screen:setStatus("Edizione delle 18:00 scaricata · tocca per aprirla", function() screen.sync:open(OTHER, true) end)
    tap(screen, W / 2, screen.status_rect.y + screen.status_rect.h / 2)
    check(screen.edition.id == OTHER and screen.view.kind == "front" and screen.came_from == nil and screen.status == nil,
        "an edition without the article read: its front page")
    check(mode(DIR .. "/" .. NEXT) == nil and #screen.ids == 1, "one on the reader")
    paint(screen, "the other edition's front page")
    -- No archive: nothing of it anywhere
    check(NewsScreen.openArchive == nil and NewsScreen.inArchive == nil and NewsScreen.editionList == nil
        and screen.editions == nil and screen.archive == nil, "no archive")
    NewsScreen.close()
    os.execute("rm -rf " .. quote(DIR .. "/" .. OTHER))
    restore()
    print("new edition: ok")

    -- No edition at all --------------------------------------------------------------------------------
    os.execute("rm -rf " .. quote(DIR))
    screen = NewsScreen.open()
    check(screen.edition == nil, "no edition")
    texts = paint(screen, "the empty screen")
    for _i, wanted in ipairs{ "Ancora nessuna edizione sul lettore", "Sincronizza edizione",
                             "Aggiorna notizie", "NEWS" } do
        check(has(texts, wanted), "the empty screen says: " .. wanted)
    end
    -- All in News' size, each in a place as high as its line, none over another
    local text_calls = {}
    for _i, call in ipairs(Fake.calls) do
        if call.kind == "text" then
            check(call.face == NewsFonts.uiFace() and call.h >= NewsFonts.uiLineHeight(), "in News' size: " .. call.text)
            for _j, other in ipairs(text_calls) do
                check(call.y >= other.y + other.h or other.y >= call.y + call.h, "no line over another: " .. call.text)
            end
            text_calls[#text_calls + 1] = call
        end
    end
    check(not has(texts, "Edizioni sul lettore") and not has(texts, "ARCHIVIO") and #screen.empty_rows == 2,
        "two rows, none of an archive")
    -- Each row's icon, icons.lua's, at the left of its words and level with them
    local row_icons = {}
    for _i, call in ipairs(icons()) do
        if call.y > screen.body_y then row_icons[#row_icons + 1] = call end
    end
    check(#row_icons == 2, "an icon for each row: " .. #row_icons)
    for i, row in ipairs{ { "Sincronizza edizione", "rss_archive" }, { "Aggiorna notizie", "rss_update_all" } } do
        local icon, words = row_icons[i], nil
        for _j, call in ipairs(Fake.calls) do
            if call.kind == "text" and call.text == row[1] then words = call end
        end
        check(icon.name == row[2] and icon.found, row[1] .. ": its icon, " .. tostring(icon.name))
        check(icon.x == screen.side and icon.w == Theme.icon_size and icon.x + icon.w < words.x, row[1] .. ": at the left")
        check(math.abs((icon.y + icon.h / 2) - (words.y + words.h / 2)) <= 1, row[1] .. ": level with its words")
    end
    check(iconAt("home", screen.back_rect) and iconAt("list_menu", screen.index_rect)
        and iconAt("rss_settings", screen.menu_rect), "the header's three icons, the house first")
    -- One that isn't there: the rest drawn, nothing raised
    local kept_refresh = Icons.NEWS.refresh
    Icons.NEWS.refresh = "pockobook_news_gone_too"
    texts = paint(screen, "the empty screen, an icon missing")
    check(has(texts, "Aggiorna notizie") and has(texts, "Sincronizza edizione")
        and #icons() == 5 and #logLines("no icon pockobook_news_gone_too") == 1, "the rest drawn, a line in the log")
    Icons.NEWS.refresh = kept_refresh
    for y = screen.body_y, H - 1, 40 do tap(screen, W / 2, y) end
    -- (the second row, among the taps, asked its question; behind, it goes, nothing asked)
    local asked = screen.question
    check(asked and windows[asked] and asked.text == "Chiedo al server un'edizione nuova?",
        "the second row: the question")
    screen:onNextPage()
    swipe(screen, "west")
    screen:onSuspend()
    check(screen.question == nil and not windows[asked], "behind: the question closed")
    screen:onResume()
    -- (no tap opened anything else: still the empty screen)
    went_behind = 0
    check(screen.edition == nil and screen.view == nil, "the taps: still the empty screen")
    texts = paint(screen, "the empty screen again")
    check(has(texts, "NEWS") and not has(texts, "ARCHIVIO"), "its header")
    tapBack(screen)
    check(went_behind == 1, "‹ goes behind")
    NewsScreen.close()
    print("empty: ok")

    -- The log: a line for each page shown, never an article's text -----------------------------------------
    check(#logLines("page %d+ of %d+ shown: %d+ photos decoded in %d+ ms, drawn in %d+ ms") > 50, "a line for each page shown")
    for _i, line in ipairs(logged) do
        check(not line:find("Il titolo dell'articolo", 1, true) and not line:find("Il sommario", 1, true)
            and not line:find(PARAGRAPH:sub(1, 30), 1, true), "no article's text in the log: " .. line)
        for _id, a in pairs(example_ed.by_id) do
            check(not line:find(a.title, 1, true), "no article's text in the log: " .. line)
        end
    end
    print("log: ok (" .. made .. " photos decoded in all, " .. turned .. " kept in their colours)")
end

local done, err = xpcall(trial, debug.traceback)
check(done, tostring(err))
cleanup()
check(not ran(os.execute("test -e " .. quote(ROOT))), "the trial's folder taken away")
print("ok")
