-- PocKoBook: the News app's gestures of a book, tried off the reader on the real screen
-- (pockobook/newsscreen.lua), the real drag of the light (pockobook/lightdrag.lua) and the real
-- reading of KOReader's gesture settings (pockobook/appscreen.lua), with the stand-ins of
-- prove/finto-news.lua; the light is a stand-in that counts what it is set to:
-- - a drag up or down an edge sets the warmth at the left and the brightness at the right,
--   step by step with its box, on the front page, in the index and in an article, however it
--   ends (also one whose end is lost, or with the status line coming meanwhile); not one that
--   starts in the header, nor sideways; the index's columns scroll only
--   from inside, and a tap or a swipe sideways at an edge is as before;
-- - a diagonal swipe draws the whole screen again with a full refresh, and nothing else;
-- - under the menu or the question nothing of the two happens;
-- - the drag and its box end as the app goes behind, closes or the device is turned;
-- - the edges follow KOReader's settings, read as the app opens and comes back, never
--   written; missing or broken, the warmth is at the left.
-- The light itself, and the refresh, are seen on the reader.
-- From the repository's root:   luajit prove/prova-news-luce.lua
local F = dofile("prove/finto-news.lua")("news-luce")
local check, Geom, W, H = F.check, F.Geom, F.W, F.H

local ok, err = pcall(function()
    local UIManager = require("ui/uimanager")
    local GESTURES = F.ROOT .. "/gestures.lua"
    package.loaded["pockobook/appscreen"].gestures = dofile("pockobook.koplugin/pockobook/appscreen.lua").gestures

    -- The light
    local powerd = { fl_min = 0, fl_max = 100, level = 50, warmth = 50, sets = 0 }
    function powerd:frontlightIntensity() return self.level end
    function powerd:frontlightWarmth() return self.warmth end
    function powerd:setIntensity(v) self.level, self.sets = v, self.sets + 1 end
    function powerd:setWarmth(v) self.warmth, self.sets = v, self.sets + 1 end
    function powerd:turnOffFrontlight() self.level, self.sets = 0, self.sets + 1 end
    function powerd:updateResumeFrontlightState() end
    local Device = require("device")
    Device.getPowerDevice = function() return powerd end
    Device.hasFrontlight = function() return true end
    Device.hasNaturalLight = function() return true end
    G_defaults = { readSetting = function() end }
    local function light(level, warmth)
        local is = powerd.level == level and powerd.warmth == warmth
        powerd.level, powerd.warmth, powerd.sets = 50, 50, 0
        return is
    end

    -- What is asked of the screen: the refreshes of the whole of it
    local full = 0
    local setDirty = UIManager.setDirty
    function UIManager:setDirty(w, mode, region)
        if type(mode) == "function" then mode, region = mode() end
        if mode == "full" then
            full = full + 1
            check(w ~= nil and (region == nil or region.w == W and region.h == H), "the whole screen")
        end
        return setDirty(self, w, mode, region)
    end
    -- The windows, as they are shown (show and close are the stand-ins')
    local windows = {}
    local show, close = UIManager.show, UIManager.close
    function UIManager:show(w, ...) windows[#windows + 1] = w return show(self, w, ...) end
    function UIManager:close(w, ...)
        for i = #windows, 1, -1 do if windows[i] == w then table.remove(windows, i) end end
        return close(self, w, ...)
    end
    local function box()
        for _i, w in ipairs(windows) do if w.name == "pockobook_light_drag" then return w end end
    end

    -- A gesture given as KOReader does: to the topmost window that isn't a toast, if it listens
    -- to it
    local HANDLERS = { Tap = "tap", Swipe = "swipe", Multiswipe = "multiswipe", Pan = "pan", PanRelease = "pan_release" }
    local function send(ges)
        for i = #windows, 1, -1 do
            local w = windows[i]
            if not w.toast then
                for event, name in pairs(HANDLERS) do
                    if name == ges.ges and w.ges_events and w.ges_events[event] then w["on" .. event](w, nil, ges) end
                end
                return
            end
        end
    end
    local function at(x, y) return Geom:new{ x = math.floor(x), y = math.floor(y), w = 0, h = 0 } end
    local function pan(x, y, dx, dy)
        send{ ges = "pan", pos = at(x + dx, y + dy), start_pos = at(x, y), relative = { x = dx, y = dy } }
    end
    local function lift(x, y) send{ ges = "pan_release", pos = at(x, y) } end
    local function swipe(direction, x, y, dx, dy, ges)
        send{ ges = ges or "swipe", direction = direction, pos = at(x, y), end_pos = at(x + dx, y + dy) }
    end
    local function tap(x, y) send{ ges = "tap", pos = at(x, y) } end
    local LEFT, RIGHT, TENTH = 20, W - 20, H / 10

    local screen
    local panels = 0
    package.loaded["pockobook/appscreen"].openPanel = function() panels = panels + 1 return true end
    local function where()
        local s = screen.index_state or {}
        return table.concat({ screen.view.kind, tostring(screen.view.n), tostring(screen.view.id),
                              tostring(s.theme), tostring(s.left_from), tostring(s.right_from) }, "/")
    end

    -- With no settings of KOReader's: the warmth at the left
    F.settingsThere(false)
    F.onReader("2026-12-16-0630", F.made(16, 6, 30), function(e)
        for _i, a in ipairs(e.articles) do a.paragraphs[1] = a.paragraphs[1]:sub(1, 5000) .. (" parole ancora"):rep(350) end
    end)
    screen = F.NewsScreen.open()
    local article = screen.page.blocks[1].article
    local function everyView(try)
        for _i, kind in ipairs{ "front", "index", "article" } do
            if kind == "front" then screen:show{ kind = "front" }
            elseif kind == "index" then screen:openIndex()
            else screen:openArticle(article) end
            check(screen.view.kind == kind, "at " .. kind)
            try(kind)
        end
        screen:show{ kind = "front" }
    end

    -- The edges -----------------------------------------------------------------------------------
    local Y = H / 2
    everyView(function(kind)
        local before = where()
        for _i, edge in ipairs{ { LEFT, "warmth" }, { RIGHT, "brightness" } } do
            local x, which = edge[1], edge[2]
            local function is(v) return light(which == "brightness" and v or 50, which == "warmth" and v or 50) end
            -- Slow: each step sets it, the box with the level; up is more
            for step = 1, 3 do pan(x, Y, 0, -step * TENTH) end
            check(powerd.sets == 3 and box() and box().kind == which and box().value == 80, kind .. ": " .. which .. ", step by step")
            lift(x, Y - 3 * TENTH)
            check(is(80), kind .. ": " .. which .. " more")
            F.fire(1)
            check(box() == nil, "the box gone a second later")
            -- Quick: a swipe at the end of it, or alone; a multiswipe
            pan(x, Y, 0, TENTH)
            swipe("south", x, Y, 0, 2 * TENTH)
            check(is(30), kind .. ": " .. which .. " less, a swipe at the end")
            swipe("north", x, Y, 0, -TENTH)
            check(is(60), kind .. ": " .. which .. ", a flick")
            pan(x, Y, 0, -TENTH)
            swipe("north south", x, Y, 0, -2 * TENTH, "multiswipe")
            check(is(70), kind .. ": " .. which .. ", up and down")
        end
        check(where() == before and panels == 0 and full == 0, kind .. ": the page as it was")
        F.fire(1)
        -- From inside, not the light: in the index the columns' scroll
        pan(W / 2, Y, 0, -TENTH)
        lift(W / 2, Y - TENTH)
        check(light(50, 50) and not box(), kind .. ": from inside, nothing")
        -- From the header: the panel, no light
        for _i, x in ipairs{ LEFT, RIGHT } do
            pan(x, screen.body_y - 5, 0, TENTH)
            swipe("south", x, screen.body_y - 5, 0, 2 * TENTH)
            check(light(50, 50) and not box() and panels == 1, kind .. ": from the header, the panel")
            panels = 0
        end
    end)
    -- A drag whose end never came: one that starts in the header ends it, and moves no light
    local LightDrag = require("pockobook/lightdrag")
    for _i, how in ipairs{ "slow", "quick", "flick", "multiswipe" } do
        pan(LEFT, Y, 0, -TENTH)
        check(box() and powerd.warmth == 60, "a drag under way")
        if how ~= "flick" then pan(W / 2, 60, TENTH, 10) end
        if how == "slow" then
            lift(W / 2 + TENTH, 70)
        elseif how == "multiswipe" then
            swipe("west", W / 2, 60, -TENTH, 0, "multiswipe")
        else
            swipe("west", W / 2, 60, -TENTH, 0)
        end
        check(light(50, 60) and not box(), how .. ", in the header: the drag over, the warmth as it was")
        LightDrag.cancel()
    end
    screen:show{ kind = "front" }
    -- The status line comes while a drag from just under the header is on: the light's to its end
    for _i, how in ipairs{ "slow", "quick" } do
        local y = screen.body_y + 5
        pan(LEFT, y, 0, TENTH)
        screen:setStatus("Una riga", function() end)
        check(screen.body_y > y, "the page now starts under it")
        pan(LEFT, y, 0, 3 * TENTH)
        check(powerd.warmth == 20, "the light follows on: " .. powerd.warmth)
        if how == "slow" then lift(LEFT, y + 4 * TENTH) else swipe("south", LEFT, y, 0, 4 * TENTH) end
        check(light(50, 10) and panels == 0, how .. ": to its end, no panel")
        -- A new one from there is the header's
        swipe("south", LEFT, y, 0, TENTH)
        check(light(50, 50) and panels == 1, "then the panel")
        panels = 0
        screen:clearStatus()
        LightDrag.cancel()
    end
    -- The index's columns scroll from inside, never from an edge
    screen:openIndex()
    local scrolled = {}
    screen.scrollIndex = function(_s, side, by) scrolled[#scrolled + 1] = side .. by end
    swipe("north", W * 0.2, Y, 0, -2 * TENTH)
    swipe("south", W * 0.8, Y, 0, 2 * TENTH)
    check(table.concat(scrolled, " ") == "left1 right-1", "the columns: " .. table.concat(scrolled, " "))
    swipe("north", LEFT, Y, 0, -2 * TENTH)
    swipe("south", RIGHT, Y, 0, 2 * TENTH)
    check(#scrolled == 2 and light(30, 70), "from an edge the light alone")
    screen.scrollIndex = nil
    F.fire(1)
    -- Sideways from an edge, and a tap on it: the page, as before
    screen:openArticle(article)
    check(#screen.article.pages >= 2, "an article of two pages")
    pan(RIGHT, Y, -TENTH, 5)
    swipe("west", RIGHT, Y, -2 * TENTH, 5)
    check(screen.view.n == 2, "a swipe to the left from the right edge: the next page")
    pan(LEFT, Y, TENTH, 5)
    swipe("east", LEFT, Y, 2 * TENTH, 5)
    check(screen.view.n == 1, "to the right from the left edge: the one before")
    tap(RIGHT, Y)
    check(screen.view.n == 2, "a tap at the right edge")
    tap(LEFT, Y)
    check(screen.view.n == 1 and light(50, 50) and not box(), "a tap at the left edge, and no light")
    screen:show{ kind = "front" }
    print("edges: ok")

    -- A diagonal swipe: the whole screen drawn again with a full refresh, alone ----------------------
    everyView(function(kind)
        local before = where()
        for _i, d in ipairs{ { "northeast", 1, -1 }, { "northwest", -1, -1 }, { "southeast", 1, 1 }, { "southwest", -1, 1 } } do
            full = 0
            pan(W / 2, Y, d[2] * TENTH, d[3] * TENTH)
            swipe(d[1], W / 2, Y, 2 * d[2] * TENTH, 2 * d[3] * TENTH)
            check(full == 1 and where() == before and light(50, 50) and panels == 0, kind .. ": " .. d[1])
        end
        full = 0
    end)
    print("diagonal: ok")

    -- Under the menu and the question ----------------------------------------------------------------
    local function nothingUnder(what)
        local before = where()
        pan(LEFT, Y, 0, -TENTH)
        lift(LEFT, Y - TENTH)
        swipe("north", RIGHT, Y, 0, -TENTH)
        swipe("northeast", W / 2, Y, TENTH, -TENTH)
        check(light(50, 50) and full == 0 and not box() and where() == before, what)
    end
    F.openMenu(screen)
    nothingUnder("under the menu: nothing")
    check(F.menus() == 1, "the menu still open")
    F.pick(2)
    check(F.questions() == 1, "the question")
    nothingUnder("under the question: nothing")
    F.answer(1)
    print("under a window: ok")

    -- The end: behind, a turn, the close -------------------------------------------------------------
    for _i, how in ipairs{ "onSuspend", "onSetRotationMode" } do
        pan(LEFT, Y, 0, -TENTH)
        check(box(), "a drag under way")
        screen[how](screen)
        check(not box() and light(50, 60), how .. ": no box")
        lift(LEFT, Y - 2 * TENTH)
        check(light(50, 50) and not box(), how .. ": the drag over")
        if how == "onSuspend" then screen:onResume() end
    end
    pan(LEFT, Y, 0, -TENTH)
    F.NewsScreen.close()
    check(not box() and light(50, 60), "closed: no box")
    print("the end: ok")

    -- KOReader's settings --------------------------------------------------------------------------
    local function edges(left, right)
        local function edge(side, what)
            return { ["one_finger_swipe_" .. side .. "_edge_up"] = what and { ["increase_" .. what] = 0 },
                     ["one_finger_swipe_" .. side .. "_edge_down"] = what and { ["decrease_" .. what] = 0 } }
        end
        local out = { short_diagonal_swipe = { full_refresh = true } }
        for _i, t in ipairs{ edge("left", left), edge("right", right) } do
            for k, v in pairs(t) do out[k] = v or nil end
        end
        return out
    end
    -- The light after a flick up of a tenth at both edges
    local function flicks(level, warmth, what)
        swipe("north", LEFT, Y, 0, -TENTH)
        swipe("north", RIGHT, Y, 0, -TENTH)
        local got = powerd.level .. "/" .. powerd.warmth
        check(light(level, warmth), what .. ": " .. got)
    end
    F.saved[GESTURES] = { gesture_reader = edges("frontlight", "frontlight_warmth") }
    screen = F.NewsScreen.open()
    flicks(60, 60, "swapped in the settings")
    swipe("north", LEFT, Y, 0, -TENTH)
    check(light(60, 50), "the brightness at the left")
    -- Changed in KOReader meanwhile: taken on coming back
    F.saved[GESTURES] = { gesture_reader = edges("frontlight_warmth", false) }
    screen:onSuspend()
    screen:onResume()
    flicks(50, 60, "nothing on the right edge")
    for _i, odd in ipairs{ {}, { gesture_reader = "x" }, { gesture_reader = {} }, { gesture_fm = edges("frontlight", "frontlight") } } do
        F.saved[GESTURES] = odd
        screen:onSuspend()
        screen:onResume()
        swipe("north", LEFT, Y, 0, -TENTH)
        check(light(50, 60), "settings odd: the warmth at the left")
        swipe("north", RIGHT, Y, 0, -TENTH)
        check(light(60, 50), "and the brightness at the right")
        check(F.saved[GESTURES] == odd, "never written")
    end
    local LuaSettings = package.loaded["luasettings"]
    local open = LuaSettings.open
    LuaSettings.open = function(self, path)
        if path == GESTURES then error("a file that can't be read") end
        return open(self, path)
    end
    screen:onSuspend()
    screen:onResume()
    LuaSettings.open = open
    flicks(60, 60, "a file that raises")
    F.NewsScreen.close()
    print("settings: ok")
end)
check(ok, "raised: " .. tostring(err))
F.cleanup()
print("ok")
