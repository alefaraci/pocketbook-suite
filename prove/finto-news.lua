-- PocKoBook: the stand-ins of the News app's trials that go through the real screen
-- (pockobook/newsscreen.lua), its paths (pockobook/newssync.lua) and a real store of editions
-- (pockobook/newsstore.lua) on a folder of the Mac's, made beside the file os.tmpname() names
-- and taken away at the end (nothing of it is written in the repository): the paths'
-- trial (prova-news-percorsi.lua) and the junction's (prova-news-giunzione.lua) build them
-- the same way, here. The network's child (newsnet.lua) and KOReader's network manager are
-- stand-ins: the child's lines are replayed as Task 12's reader gives them (tick dropped,
-- every field a string, on_line under pcall, the module not busy before on_end, nothing
-- after stop), and a download puts its folder together in the store as the child does
-- (begin, the photos, edizione.json last), as one of the articles saved from Safari does in
-- theirs (savedDownload: the pictures, then the JSON). KOReader's scheduler keeps each entry's
-- delay and runs it when the trial says; its network manager keeps a callback when not connected (the
-- firmware's prompt: declined, it never runs) and, while a connection is under way
-- (`connecting`), forfeits one asked for, as KOReader's promptWifiOn does.
--
--   local F = dofile("prove/finto-news.lua")("news-percorsi")
--
-- F.check(ok, what) ends the trial (its folder taken away) on the first failure. The state a
-- trial changes is in F's fields (F.rename_fails, F.ahead: the reader's clock, fixed at
-- F.NOW, moved on) and what it counts too (F.config_reads, F.reflows, F.whole: a window
-- drawn again whole). A path is asked by hand as the user does (F.byHand: the header's menu,
-- filterpopup.lua's own, opened and a row of it tapped: F.openMenu, F.menu, F.pick; and the
-- refresh's question, pbmessage.lua's own, answered: F.question, F.answer).

return function(name)
    local F = {}

    -- A real folder of the Mac's ------------------------------------------------------------------
    local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
    local function ran(status) return status == 0 or status == true end
    local base = os.tmpname()
    os.remove(base)
    local ROOT = base .. "-" .. name
    assert(ran(os.execute("mkdir " .. quote(ROOT))), "a folder for the trial")
    local ROOT_PATTERN = "^/.+/lua_[%w_]+%-" .. name:gsub("%-", "%%-") .. "$"

    local function cleanup()
        if ROOT:match(ROOT_PATTERN) then os.execute("rm -rf " .. quote(ROOT)) end
    end

    local function check(ok, what)
        if not ok then
            io.stderr:write("FAILED: ", what, "\n")
            cleanup()
            os.exit(1)
        end
    end

    -- KOReader's scheduler and windows: what is asked for later is kept with its delay, and runs
    -- when the trial says
    local scheduled, stack = {}, {}
    local repainted = {}
    F.whole, F.refreshed = 0, 0
    local Fake
    local UIManager = {}
    function UIManager:show(w) stack[#stack + 1] = w end
    function UIManager:close(w)
        for i = #stack, 1, -1 do if stack[i] == w then table.remove(stack, i) end end
    end
    function UIManager:isWidgetShown(w)
        for _i, s in ipairs(stack) do if s == w then return true end end
        return false
    end
    function UIManager:getTopmostVisibleWidget() return stack[#stack] end
    -- A window drawn again (whole), or a part of the screen refreshed as it is (nil)
    function UIManager:setDirty(w) if w then F.whole = F.whole + 1 else F.refreshed = F.refreshed + 1 end end
    -- A part painted straight on the screen: what it drew noted
    function UIManager:widgetRepaint(widget, x, y)
        Fake.reset()
        widget:paintTo(Fake.bb(), x, y)
        repainted[#repainted + 1] = Fake.calls
    end
    function UIManager:forceRePaint() end
    function UIManager:scheduleIn(s, fn) scheduled[#scheduled + 1] = { s = s, fn = fn } end
    function UIManager:nextTick(fn) scheduled[#scheduled + 1] = { s = 0, fn = fn } end
    function UIManager:unschedule(fn)
        for i = #scheduled, 1, -1 do if scheduled[i].fn == fn then table.remove(scheduled, i) end end
    end
    package.loaded["ui/uimanager"] = UIManager
    -- What is scheduled after `s` seconds
    local function after(s)
        local out = {}
        for _i, e in ipairs(scheduled) do if e.s == s then out[#out + 1] = e end end
        return out
    end
    -- Runs what is scheduled after `s` seconds (once each)
    local function fire(s)
        for _i, e in ipairs(after(s)) do
            UIManager:unschedule(e.fn)
            e.fn()
        end
    end

    Fake = dofile("prove/finto-koreader.lua")
    local kit = Fake.install()
    local Geom, Theme, Draw = kit.Geom, kit.Theme, kit.Draw
    Draw.blitFrom = function(bb, _src, x, y, _ox, _oy, w, h) Draw.copyRaw(bb, nil, x, y, 0, 0, w, h) end

    -- What the menu draws with and the stand-in KOReader hasn't: an icon inverted (in a black
    -- circle), noted as an icon; a buffer off the screen (fade.lua's), nothing
    Draw.iconInvertedCircle = function(bb, icon, rect)
        Draw.icon(bb, icon, rect)
        Fake.calls[#Fake.calls].circled = true
        return true
    end
    Draw.iconInverted = function(bb, icon, rect)
        Draw.icon(bb, icon, rect)
        Fake.calls[#Fake.calls].inverted = true
        return true
    end
    Draw.buffer = function() return { free = function() end } end
    function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end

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
            if line:find(pattern, 1, true) then out[#out + 1] = line end
        end
        return out
    end

    -- KOReader's widget class, its time, the device, its folders and files
    local Base = {}
    Base.__index = Base
    function Base:extend(o) o = o or {} setmetatable(o, self) self.__index = self return o end
    function Base:new(o) o = self:extend(o) if o.init then o:init() end return o end
    package.loaded["ui/widget/container/inputcontainer"] = Base
    package.loaded["ui/widget/container/widgetcontainer"] = Base
    package.loaded["ui/gesturerange"] = { new = function(_self, o) return o end }
    package.loaded["ui/time"] = {
        now = function() return os.clock() end,
        since = function(t) return os.clock() - t end,
        to_ms = function(t) return t * 1000 end,
    }
    local Device = require("device")
    Device.hasKeys = function() return true end
    Device.input = { group = { PgFwd = "PgFwd", PgBack = "PgBack" } }
    package.loaded["datastorage"] = { getSettingsDir = function() return ROOT end }
    local function mode(path)
        if ran(os.execute("test -d " .. quote(path))) then return "directory" end
        if ran(os.execute("test -e " .. quote(path))) then return "file" end
    end
    F.rename_fails = false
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
    local osRename = os.rename
    os.rename = function(a, b)
        if F.rename_fails then return nil, "refused" end
        return osRename(a, b)
    end
    -- The app's state: KOReader's LuaSettings, kept in memory when flushed
    local saved = {}
    package.loaded["luasettings"] = {
        open = function(_self, path)
            local data = {}
            for k, v in pairs(saved[path] or {}) do data[k] = v end
            return {
                readSetting = function(_s, k) return data[k] end,
                saveSetting = function(_s, k, v) data[k] = v end,
                flush = function()
                    saved[path] = {}
                    for k, v in pairs(data) do saved[path][k] = v end
                end,
            }
        end,
    }
    local STATE = ROOT .. "/pockobook-news-stato.lua"
    local function state(key) return (saved[STATE] or {})[key] end

    -- The firmware's side, the status bar, the dark mode, the decoder, the icons: stand-ins
    package.loaded["pockobook/appscreen"] = {
        settle = function() end, behind = function() end, front = function() end,
        stopNightWatch = function() end, readSettings = function() end, checkWifiSwitch = function() end,
        openPanel = function() return true end, goBehind = function() return true end,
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
    function StatusBar.pause() end
    package.loaded["pockobook/statusbar"] = StatusBar
    package.loaded["pockobook/systemnight"] = { pictures = function() end }
    package.loaded["ui/renderimage"] = {
        renderImageData = function(_r, _data, _size, _frames, w, h)
            local photo = { w = w, h = h }
            function photo.getWidth() return w end
            function photo.getHeight() return h end
            function photo.free() end
            function photo.invertRect() end
            return photo
        end,
    }
    package.loaded["ui/widget/imagewidget"] = {
        new = function(_self, o)
            function o.getSize() return Geom:new{ w = Theme.icon_size, h = Theme.icon_size } end
            return o
        end,
    }
    Theme.device_dir = ROOT .. "/no-device"
    Theme.ICON_DP_SCALE = 300 * 1.16 / 160

    -- KOReader's network manager: connected or not; asked to run a callback when connected, it
    -- runs it if connected, else keeps it (the firmware asks for the Wi-Fi: declined, it never
    -- runs). As KOReader's promptWifiOn and enableWifi, while a connection is under way
    -- (`connecting`) a callback asked for is forfeit: only the first one comes
    local network = { connected = true, asked = 0, pending = {}, connecting = false }
    function network:isConnected() return self.connected end
    function network:runWhenConnected(cb)
        self.asked = self.asked + 1
        if self.connected then return cb() end
        if self.connecting then return end
        self.pending[#self.pending + 1] = cb
    end
    package.loaded["ui/network/manager"] = network

    -- The network's child: newsnet.lua as the screen sees it. A job is a table here; run keeps
    -- its callbacks (net.current), say gives a line as the reader does (tick dropped, a and b
    -- strings, on_line called under pcall), finish ends it (the module not busy, then on_end)
    local KINDS = {
        downloading = true, progress = true, photo_missing = true, same = true, fetched = true, job = true, phase = true,
        nothing = true, job_error = true, error = true, quiet = true, failure = true, saved = true,
    }
    -- (its JOB_LIMIT the module's own: newssync.lua takes it from there)
    local net = { runs = {}, stops = 0, raised = {}, JOB_LIMIT = require("pockobook/newsnet").JOB_LIMIT }
    function net.fetch(config, store, id, have) return { kind = "fetch", config = config, store = store, id = id, have = have } end
    function net.refresh(config, store, job_name, have)
        return { kind = "refresh", config = config, store = store, name = job_name, have = have }
    end
    function net.check(config, store, have) return { kind = "check", config = config, store = store, have = have } end
    function net.saved(config, collection) return { kind = "saved", config = config, saved = collection } end
    function net.run(task, on_line, on_end)
        if net.current then return nil, "busy" end
        check(type(task) == "table" and type(on_line) == "function" and type(on_end) == "function", "run's arguments")
        net.current = { task = task, on_line = on_line, on_end = on_end }
        net.runs[#net.runs + 1] = task
        return true
    end
    function net.busy() return net.current ~= nil end
    function net.stop()
        if net.current then net.stops = net.stops + 1 end
        net.current = nil
    end
    function net.say(kind, a, b)
        check(net.current, "a line with no job: " .. kind)
        if kind == "tick" then return end
        check(KINDS[kind], "a kind of Task 12's: " .. kind)
        local ok, err = pcall(net.current.on_line, kind, a == nil and "" or tostring(a), b == nil and "" or tostring(b))
        if not ok then net.raised[#net.raised + 1] = tostring(err) end
    end
    function net.finish(finished)
        local job = net.current
        check(job, "a job to finish")
        net.current = nil
        local ok, err = pcall(job.on_end, finished ~= false)
        if not ok then net.raised[#net.raised + 1] = tostring(err) end
    end
    package.loaded["pockobook/newsnet"] = net

    local json = require("json")
    local NewsEdition = require("pockobook/newsedition")
    local NewsClient = require("pockobook/newsclient")
    local loaded, NewsScreen = pcall(require, "pockobook/newsscreen")
    check(loaded, "the screen's module: " .. tostring(NewsScreen))
    NewsScreen.HYPHEN = "prove/dati/Italian.pattern"
    local NewsSync = require("pockobook/newssync")
    -- The settings file read: counted
    local NewsConfig = require("pockobook/newsconfig")
    local configRead = NewsConfig.read
    F.config_reads = 0
    NewsConfig.read = function(...)
        F.config_reads = F.config_reads + 1
        return configRead(...)
    end
    -- The reader's clock: noon of the editions' day (F.NOW, 16 December 2026), never the
    -- Mac's, so that a trial gives the same at any hour and on any date; moved on by the trial
    -- when it says (F.ahead). os.date without a time reads it too
    local osTime, osDate = os.time, os.date
    F.NOW = osTime{ year = 2026, month = 12, day = 16, hour = 12, min = 0, sec = 0 }
    F.ahead = 0
    os.time = function(t) if t then return osTime(t) end return F.NOW + F.ahead end
    os.date = function(format, t) return osDate(format or "%c", t or os.time()) end

    -- What the status line was set to, in order
    local said = {}
    local setStatus = NewsScreen.setStatus
    NewsScreen.setStatus = function(self, text, on_tap)
        said[#said + 1] = tostring(text)
        return setStatus(self, text, on_tap)
    end
    F.reflows = 0
    local reflow = NewsScreen.reflow
    NewsScreen.reflow = function(...)
        F.reflows = F.reflows + 1
        return reflow(...)
    end

    -- The settings, with a token and a host to look for everywhere
    local TOKEN = "3f9a0c4be17d22a95e6f08c1d4b3a7e2f9016c5d8e4b2a7f3c1e9d0b6a5f4e3d"
    local SETTINGS = ROOT .. "/pockobook-news.lua"
    local function writeFile(path, bytes)
        local file = assert(io.open(path, "wb"))
        file:write(bytes)
        file:close()
    end
    local function settingsThere(yes)
        if yes then
            writeFile(SETTINGS, 'return { url = "https://Casa.Example:8443", token = "' .. TOKEN .. '" }\n')
        else
            os.remove(SETTINGS)
        end
    end
    local HOSTILE = "no answer from https://casa.example:8443/v1/jobs Bearer " .. TOKEN .. " CASA.EXAMPLE"

    -- Editions, the child's download, the screen's taps -------------------------------------------
    local DIR = ROOT .. "/pockobook-news"
    local example = (function()
        local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
        local data = file:read("*a")
        file:close()
        return data
    end)()
    local function made(day, hour, min) return os.time{ year = 2026, month = 12, day = day, hour = hour, min = min } end
    -- The example as the edition `id` made at `when`, `change`d (a function of its table) if given
    local function editionText(id, when, change)
        local e = json.decode(example)
        e.id, e.made = id, when
        if change then change(e) end
        return json.encode(e)
    end
    local function photosOf(text)
        local ed = assert(NewsEdition.read(text))
        local files = {}
        for _id, a in pairs(ed.by_id) do
            if a.photo then files[#files + 1] = a.photo.file end
        end
        table.sort(files)
        return files
    end
    local function jpeg(file) return "\255\216\255" .. file end
    -- An edition on the reader, as a download committed leaves it
    local function onReader(id, when, change)
        local text = editionText(id, when, change)
        os.execute("mkdir -p " .. quote(DIR .. "/" .. id))
        writeFile(DIR .. "/" .. id .. "/edizione.json", text)
        for _i, file in ipairs(photosOf(text)) do writeFile(DIR .. "/" .. id .. "/" .. file:sub(1, 12) .. ".foto", jpeg(file)) end
    end
    local function onDisk()
        local ids = {}
        local pipe = io.popen("ls -1A " .. quote(DIR) .. " 2>/dev/null")
        for line in pipe:lines() do ids[#ids + 1] = line end
        pipe:close()
        return ids
    end
    -- The child's download of `id` for the job running: begin, each photo and a progress line
    -- (of `total`, if given), edizione.json last (but `without` the JSON or a photo), fetched;
    -- the edition `change`d, if given (editionText)
    local function download(id, when, opt)
        opt = opt or {}
        local store = net.current.task.store
        local text = editionText(id, when, opt.change)
        local tmp = assert(store:begin(id))
        net.say("downloading", id, when)
        local files = photosOf(text)
        for i, file in ipairs(files) do
            if file ~= opt.without then store:put(tmp, file, jpeg(file)) end
            net.say("progress", i, opt.total or #files)
        end
        store:put(tmp, "edizione.json", text)
        net.say("fetched", id)
        -- (a job the app stopped meanwhile gets no end)
        if net.current then net.finish(true) end
    end

    -- The articles saved from Safari: one of id, with `pictures` (files) as its charts; the server's
    -- collection of some; the child's download of it for the job running
    local function array(t) return setmetatable(t, { __jsontype = "array" }) end
    local function savedArticle(id, at, pictures)
        local blocks = array{ { kind = "text", text = "Il testo di " .. id } }
        for _i, file in ipairs(pictures or {}) do
            blocks[#blocks + 1] = { kind = "chart", file = file, w = 500, h = 200 }
        end
        return { id = id, saved = at, title = "Titolo " .. id, outlet = "Il Sito", blocks = blocks }
    end
    local function savedText(articles, pending, failed)
        return json.encode{ version = 1, pending = pending or 0, failed = array(failed or {}), articles = array(articles) }
    end
    local function savedDownload(articles, pending, failed)
        local collection = net.current.task.saved
        local files = {}
        for _i, a in ipairs(articles) do
            for _j, b in ipairs(a.blocks) do
                if b.file and not collection:hasPhoto(b.file) then files[#files + 1] = b.file end
            end
        end
        for i, file in ipairs(files) do
            assert(collection:put(file, jpeg(file)))
            net.say("progress", i, #files)
        end
        assert(collection:putNew(savedText(articles, pending, failed)))
        net.say("saved")
        if net.current then net.finish(true) end
    end

    local W, H = Fake.width, Fake.height
    local function paint(screen, what)
        Fake.reset()
        screen:paintTo(Fake.bb(), 0, 0)
        local outside = Fake.outside{ x = 0, y = 0, w = W, h = H }
        check(#outside == 0, what .. ": drawn outside the screen: " .. table.concat(outside, "; "))
        local cut = Fake.cut()
        check(#cut == 0, what .. ": text cut short: " .. table.concat(cut, "; "))
        return Fake.texts()
    end
    local function has(texts, wanted)
        for _i, text in ipairs(texts) do if text == wanted then return true end end
        return false
    end
    local function tapAt(screen, x, y)
        return screen:onTap(nil, { pos = Geom:new{ x = math.floor(x), y = math.floor(y), w = 1, h = 1 } })
    end
    local function tapRect(screen, r) return tapAt(screen, r.x + r.w / 2, r.y + r.h / 2) end
    local function tapStatus(screen)
        check(screen.status_rect, "a status line to tap")
        tapRect(screen, screen.status_rect)
    end
    local function status(screen) return screen.status and screen.status.text end
    local function lastRun() return net.runs[#net.runs] end
    -- «Refresh now»'s question (pbmessage.lua's own, for real), if it is open: the window on top
    local function question()
        local top = stack[#stack]
        if top and top.name == "pockobook_question" then return top end
    end
    -- How many questions are open
    local function questions()
        local n = 0
        for _i, w in ipairs(stack) do if w.name == "pockobook_question" then n = n + 1 end end
        return n
    end
    -- A button of the question tapped (1 Cancel, 2 Refresh): shown pressed, then taken
    local function answer(i)
        local q = question()
        check(q, "a question to answer")
        local r = q.buttons.cells[i].rel
        tapAt(q, q.dialog.x + r.x + r.w / 2, q.dialog.y + r.y + r.h / 2)
        fire(q.press_delay)
    end
    -- The header's menu (filterpopup.lua's own, for real), if it is open: the window on top; and
    -- how many are
    local function menu()
        local top = stack[#stack]
        if top and top.name == "pockobook_filter_popup" then return top end
    end
    local function menus()
        local n = 0
        for _i, w in ipairs(stack) do if w.name == "pockobook_filter_popup" then n = n + 1 end end
        return n
    end
    -- The menu opened by a tap on its icon, shown pressed first; a row of it tapped, shown
    -- pressed, then taken (1 the download, 2 the refresh, 3 the saved articles)
    local function openMenu(screen)
        tapRect(screen, screen.menu_rect)
        fire(screen.press_delay)
        check(menu(), "the menu open")
        return menu()
    end
    local PRESSED = 0.1 -- choice.lua's, from the tap on a row to its action
    local function pick(i)
        local m = menu()
        check(m, "a menu to pick from")
        tapRect(m, m:itemRect(i))
        fire(PRESSED)
    end
    -- A path asked by hand from the header's menu: "download"; "add"; "refresh", then Refresh if
    -- the question opens
    local function byHand(screen, path)
        openMenu(screen)
        pick(path == "download" and 1 or path == "add" and 3 or 2)
        if question() then answer(2) end
    end
    local function ours()
        local n = 0
        for _i, e in ipairs(scheduled) do if e.s == NewsSync.EVERY or e.s == NewsSync.WIFI_WAIT then n = n + 1 end end
        return n
    end

    F.quote, F.ran, F.ROOT, F.cleanup, F.check = quote, ran, ROOT, cleanup, check
    F.scheduled, F.repainted, F.after, F.fire = scheduled, repainted, after, fire
    F.Fake, F.Geom, F.Theme, F.Draw, F.W, F.H = Fake, Geom, Theme, Draw, W, H
    F.logged, F.logLines, F.mode, F.saved, F.STATE, F.state = logged, logLines, mode, saved, STATE, state
    F.menu, F.menus, F.openMenu, F.pick, F.PRESSED = menu, menus, openMenu, pick, PRESSED
    F.network, F.net = network, net
    F.json, F.NewsEdition, F.NewsClient, F.NewsScreen, F.NewsSync, F.NewsConfig = json, NewsEdition, NewsClient,
        NewsScreen, NewsSync, NewsConfig
    F.said, F.setStatus, F.TOKEN, F.SETTINGS, F.writeFile, F.settingsThere, F.HOSTILE = said, setStatus, TOKEN,
        SETTINGS, writeFile, settingsThere, HOSTILE
    F.DIR, F.made, F.editionText, F.photosOf, F.jpeg, F.onReader, F.onDisk, F.download = DIR, made, editionText,
        photosOf, jpeg, onReader, onDisk, download
    F.paint, F.has, F.tapAt, F.tapRect, F.tapStatus, F.status, F.lastRun, F.ours = paint, has, tapAt, tapRect,
        tapStatus, status, lastRun, ours
    F.question, F.questions, F.answer, F.byHand = question, questions, answer, byHand
    F.savedArticle, F.savedText, F.savedDownload = savedArticle, savedText, savedDownload
    return F
end
