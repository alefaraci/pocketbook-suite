-- PocKoBook: the News app's network (pockobook/newsnet.lua), off the reader. The child process
-- runs in this one (a stand-in for KOReader's runInSubProcess runs its function in a
-- coroutine, with a log of its own as a fork has, and a pipe that is a string); the server is
-- a table of answers in place of NewsNet.send; the store is a real NewsStore on a folder of
-- the Mac's made beside the file os.tmpname() names and taken away at the end. NewsNet.send
-- itself is tried on stand-ins of socket.http and of the tunnel: nothing goes unless all three
-- of its conditions hold, and never a redirect. The token (hexadecimal) and the server's name
-- (with its dots and without, in any case) must never be in a line sent on the pipe nor in
-- the log, whatever fails. A photo not answered asked once more. A photo the reader has in
-- another edition copied from there, byte for byte, and not asked of the server; one there
-- that isn't a JPEG, can't be read, isn't written or is over its cap asked as a new one; at
-- most 200 asked (250 new: the 50 after left out, the edition saved without them), the
-- copies not counted, the progress over all the edition's photos. No listing job, and its
-- lines not known. The server's last failure (health) asked only before a same of the latest
-- (check, fetch "latest"), with a short ceiling of its own (a hung one: same within 15 s),
-- said in the shapes NewsClient.read checks; health that fails says nothing (one line in the
-- log) and same follows. The articles saved from Safari: only the pictures the reader
-- doesn't have asked, one that doesn't come left out of its article, a download that ends
-- halfway leaving the collection as it was.
--
-- No real address and no real token: casa.example and a made-up one.
-- From the repository's root:   luajit tests/test-news-network.lua

local Fake = dofile("tests/fake-koreader.lua")
Fake.install()
local json = package.loaded["json"]

-- The log: every line, to look for the secrets in
local logged = {}
local function logs(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end
local logger = { dbg = logs, info = logs, warn = logs, err = logs }
package.loaded["logger"] = logger

-- A real folder of the Mac's ------------------------------------------------------------------
local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
local function ran(status) return status == 0 or status == true end
local base = os.tmpname()
os.remove(base)
local ROOT = base .. "-rete" -- made in trial(), after the modules have loaded
local function cleanup()
    if ROOT:match("^/.+/lua_[%w_]+%-rete$") then os.execute("rm -rf " .. quote(ROOT)) end
end

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        cleanup()
        os.exit(1)
    end
end

-- The scheduler: what is asked for later, run when the trial says ----------------------------
local scheduled, delays = {}, {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_m, seconds, fn)
        delays[#delays + 1] = seconds
        scheduled[#scheduled + 1] = fn
    end,
    unschedule = function(_m, fn)
        for i = #scheduled, 1, -1 do if scheduled[i] == fn then table.remove(scheduled, i) end end
    end,
}

-- Child processes ------------------------------------------------------------------------------
-- The child's function runs in a coroutine: at once to its end, or (stepwise) a request at a
-- time, one step at each look of the trial's. Its log is a copy of the parent's when it
-- starts, and what it changes of it stays its own, as with a fork.
local FFIUtil = package.loaded["ffi/util"]
local pipes, raw, closed, children = {}, {}, {}, {}
local next_pid, last_child = 100, nil
local read_chunk = math.huge -- the most the pipe gives at one read
local stepwise = false
local deferred = false -- the child not run yet when runInSubProcess returns
local LEVELS = { "dbg", "info", "warn", "err" }
local function loggerNow()
    local t = {}
    for _i, k in ipairs(LEVELS) do t[k] = logger[k] end
    return t
end
local function loggerSet(t) for k, v in pairs(t) do logger[k] = v end end
local in_child = false
local function step(c)
    if c.killed or coroutine.status(c.co) == "dead" then return end
    c.grouped = true -- the first thing a child does: its own process group (setpgid)
    local parent = loggerNow()
    loggerSet(c.logger)
    in_child = true
    local ok, err = coroutine.resume(c.co)
    in_child = false
    c.logger = loggerNow()
    loggerSet(parent)
    check(ok, "the child raised: " .. tostring(err))
end
function FFIUtil.runInSubProcess(fn, with_pipe)
    check(with_pipe == true, "a pipe is asked for")
    check(not in_child, "a child started from a child")
    next_pid = next_pid + 1
    local pid, fd = next_pid, next_pid + 1000
    pipes[fd] = ""
    local c = { pid = pid, fd = fd, logger = loggerNow() }
    c.co = coroutine.create(function() fn(pid, fd) end)
    children[pid] = c
    last_child = c
    if not deferred then step(c) end
    return pid, fd
end
local writes_left = math.huge -- writes before the pipe breaks (its reader gone)
function FFIUtil.writeToFD(fd, data, close_fd)
    check(in_child, "only the child writes in the pipe")
    check(close_fd == false, "the pipe stays open")
    if writes_left <= 0 then return false end
    writes_left = writes_left - 1
    raw[#raw + 1] = data
    if not closed[fd] then pipes[fd] = pipes[fd] .. data end
    return true
end
function FFIUtil.getNonBlockingReadSize(fd)
    check(not closed[fd], "the pipe read after it was closed")
    return math.min(#pipes[fd], read_chunk)
end
-- waitpid: true once dead (and then collected), or for one collected already
function FFIUtil.isSubProcessDone(pid, wait)
    local c = children[pid]
    if c.reaped then return true end
    local dead = c.killed or coroutine.status(c.co) == "dead"
    check(dead or not wait, "a blocking wait on a child still alive")
    if dead then c.reaped = true end
    return dead
end
-- kill(-pid): the child's group, which reaches nothing before the child has made it
function FFIUtil.terminateSubProcess(pid)
    if not FFIUtil.isSubProcessDone(pid) and children[pid].grouped then children[pid].killed = true end
end
FFIUtil.readAllFromFD = function() check(false, "readAllFromFD waits for the other end: never used") end

local NewsNet = require("pockobook/newsnet")
local NewsClient = require("pockobook/newsclient")
local NewsEdition = require("pockobook/newsedition")
local NewsStore = require("pockobook/newsstore")
local ReplayTunnel = require("pockobook/replaytunnel")

function NewsNet.readSome(fd, n)
    check(not closed[fd], "the pipe read after it was closed")
    local some = pipes[fd]:sub(1, n)
    pipes[fd] = pipes[fd]:sub(n + 1)
    return some
end
function NewsNet.closeFd(fd)
    check(not closed[fd], "the pipe closed twice")
    closed[fd] = true
end
function NewsNet.kill(pid)
    check(not children[pid].reaped, "a child killed after it was collected: its pid may be another's")
    children[pid].killed = true
end

-- The clock and the waits of a child; its parent's pid, which changes when the parent is
-- gone (the child is then another's), after `orphan_after` waits
local clock, sleeps = 1000, {}
local parent_pid, orphan_after, parent_asked = 42, math.huge, 0
NewsNet.clock = function() return clock end
NewsNet.sleep = function(seconds)
    check(in_child, "a wait in the parent")
    sleeps[#sleeps + 1] = seconds
    clock = clock + seconds
    if #sleeps >= orphan_after then parent_pid = 1 end
end
NewsNet.parent = function()
    check(in_child, "the parent's pid asked in the parent")
    parent_asked = parent_asked + 1
    return parent_pid
end

-- One look: each child a step (stepwise), then what is scheduled. A job has one look
-- scheduled at a time, POLL seconds ahead: never a loop
local function tick()
    if stepwise then
        for _pid, c in pairs(children) do step(c) end
    end
    check(#scheduled <= 1, "more than one look scheduled: " .. #scheduled)
    local now = scheduled
    scheduled = {}
    for _i, fn in ipairs(now) do fn() end
end
local function settle()
    for _i = 1, 100000 do
        if #scheduled == 0 then return end
        tick()
    end
    check(false, "the reading never ends")
end

-- The settings and the server ------------------------------------------------------------------
local HOST = "casa.example"
local URL = "https://" .. HOST .. ":8443"
local TOKEN = "3f9a0c2e7b5d41e8a6c09f12b4d7e3a5"
local CONFIG = { url = URL, token = TOKEN }
local JOB = ("ab"):rep(16)

-- What NewsNet.send answers: by "METHOD /path", { code, body } or { nil, why, detail } or a
-- function. Nothing there: no answer, with the secrets in the detail, as a socket's error
-- could have them
local routes, sent = {}, {}
local function serve(request, timeout, cap, total)
    check(in_child, "a request from the parent")
    sent[#sent + 1] = { request = request, timeout = timeout, cap = cap, total = total }
    check(request.home == true and request.url:sub(1, #URL + 1) == URL .. "/"
        and request.headers.Authorization == "Bearer " .. TOKEN, "a request as NewsClient builds it")
    if stepwise then coroutine.yield() end
    local answer = routes[request.method .. " " .. request.url:sub(#URL + 1)]
    if type(answer) == "function" then return answer(request) end
    if answer == nil then
        return nil, "no_answer", "tailscale proxy: CONNECT " .. HOST:upper() .. ":8443 refused\r\n\tBearer " .. TOKEN
    end
    return answer[1], answer[2], answer[3]
end
local realSend = NewsNet.send
NewsNet.send = serve

-- The editions: the server's example, with its photos chosen -------------------------------------
local function slurp(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end
local example = assert(slurp("server/tests/news_fixtures/edizione-esempio.json"))
local ID = "2026-12-15-0630"
local ID2 = "2026-12-15-1830"
local function edition(id, change)
    local e = json.decode(example)
    e.id = id
    if change then change(e) end
    return json.encode(e)
end
-- Only the first three photos of the example kept
local function threePhotos(e)
    local kept = 0
    for _i, article in ipairs(e.articles) do
        if article.photo then
            kept = kept + 1
            if kept > 3 then article.photo = json.null end
        end
    end
end
local function jpeg(file) return "\255\216\255\224" .. file end
local function photosOf(text)
    local files = {}
    for _id, article in pairs(assert(NewsEdition.read(text)).by_id) do
        if article.photo then files[#files + 1] = article.photo.file end
    end
    table.sort(files)
    return files
end
local function serveEdition(id, text, photos)
    routes["GET /v1/editions/" .. id] = { 200, text }
    for _i, file in ipairs(photos or photosOf(text)) do
        routes["GET /v1/editions/" .. id .. "/img/" .. file] = { 200, jpeg(file) }
    end
end

-- The store, on the Mac's folder --------------------------------------------------------------
local fs = {}
function fs.list(dir)
    local pipe = io.popen("ls -1A " .. quote(dir) .. " 2>/dev/null")
    local names = {}
    for name in pipe:lines() do names[#names + 1] = name end
    pipe:close()
    return names
end
function fs.mode(path)
    if ran(os.execute("test -d " .. quote(path))) then return "directory" end
    if ran(os.execute("test -e " .. quote(path))) then return "file" end
end
function fs.mkdir(path) return ran(os.execute("mkdir " .. quote(path) .. " 2>/dev/null")) or nil end
function fs.rmdir(path) return ran(os.execute("rmdir " .. quote(path) .. " 2>/dev/null")) or nil end
function fs.remove(path) return os.remove(path) end
function fs.rename(from, to)
    if fs.mode(to) then return nil, "exists" end
    return os.rename(from, to)
end
local DIR = ROOT .. "/pockobook-news"
local store = NewsStore.new{ dir = DIR, state_file = ROOT .. "/stato.lua", fs = fs }
-- What the child writes, in order
local puts = {}
local storePut = NewsStore.put
store.put = function(self, tmp, name, bytes)
    check(in_child, "the parent writes in the download's folder")
    puts[#puts + 1] = name
    return storePut(self, tmp, name, bytes)
end
for _i, name in ipairs{ "commit", "sweep", "prune" } do
    local was = NewsStore[name]
    store[name] = function(...)
        check(not in_child, "the child calls " .. name)
        return was(...)
    end
end
local function names(dir)
    local out = fs.list(dir)
    table.sort(out)
    return table.concat(out, " ")
end
-- The editions on the reader that read, most recent first
local function ids()
    local out = {}
    for _i, id in ipairs(store:ids()) do
        if store:load(id) then out[#out + 1] = id end
    end
    return table.concat(out, " ")
end
local function wipe()
    os.execute("rm -rf " .. quote(DIR))
end

-- A job run to its end: its lines, and on_end's word. The `downloading` lines are kept apart
-- (announced), each with how many other lines came before it
local emitted = {} -- every line given to on_line, for the secrets
local announced = {}
local function runJob(task)
    local lines, ended = {}, "not called"
    puts, announced = {}, {}
    local ok, why = NewsNet.run(task, function(kind, a, b)
        check(type(kind) == "string" and type(a) == "string" and type(b) == "string", "on_line gets strings")
        if kind == "downloading" then
            announced[#announced + 1] = { id = a, made = b, after = #lines }
        else
            lines[#lines + 1] = { kind = kind, a = a, b = b }
        end
        emitted[#emitted + 1] = kind .. "\t" .. a .. "\t" .. b
    end, function(finished) ended = finished end)
    check(ok == true, "run: " .. tostring(why))
    settle()
    check(not NewsNet.busy(), "not busy once ended")
    return lines, ended
end
local function kinds(lines)
    local out = {}
    for i, l in ipairs(lines) do out[i] = l.kind end
    return table.concat(out, " ")
end
local function find(lines, kind)
    for _i, l in ipairs(lines) do if l.kind == kind then return l end end
end

-- Everything after this runs in trial(), so that the folder is taken away whatever stops it
local function trial()
check(ran(os.execute("mkdir " .. quote(ROOT))), "a folder for the trial")

-- send: fails closed, sends as built, never follows -----------------------------------------------
do
    local http_sent, timeouts = {}, {}
    local answer = function() return 1, 200, {}, "HTTP/1.1 200 OK" end
    package.loaded["socket"] = { skip = function(n, ...) return select(n + 1, ...) end, sleep = function() end }
    package.loaded["socketutil"] = {
        set_timeout = function(_s, a, b) timeouts[#timeouts + 1] = { a, b } end,
        reset_timeout = function() timeouts[#timeouts + 1] = "reset" end,
    }
    package.loaded["socket.http"] = { request = function(req)
        http_sent[#http_sent + 1] = req
        return answer(req)
    end }
    local saved = {}
    for _i, name in ipairs{ "checks", "createFor", "off", "failed" } do saved[name] = ReplayTunnel[name] end
    local create = function() end
    local failed = 0
    ReplayTunnel.checks = function() return true end
    ReplayTunnel.createFor = function() return create end
    ReplayTunnel.off = function() return false end
    ReplayTunnel.failed = function() failed = failed + 1 end

    local request = assert(NewsClient.edition(CONFIG, ID))
    local function refused(why, what, req)
        local code, said = realSend(req or request, 20, 100)
        check(code == nil and said == why, what .. ": " .. tostring(said))
        check(#http_sent == 0, what .. ": nothing sent")
    end
    refused("bad_config", "not marked home", { method = "GET", url = request.url, headers = request.headers })
    refused("bad_config", "home not true", { method = "GET", url = request.url, headers = request.headers, home = 1 })
    refused("bad_config", "not a request", "x")
    refused("bad_config", "with a body", { method = "POST", url = request.url, headers = request.headers, home = true, body = "x" })
    ReplayTunnel.checks = function() return false end
    refused("certificate", "certificates not checked")
    ReplayTunnel.checks = function() error("no list") end
    refused("certificate", "the check raising")
    ReplayTunnel.checks = function() return true end
    create = nil
    refused("certificate", "no connection from the tunnel")
    create = {}
    refused("certificate", "a connection that isn't a function")
    ReplayTunnel.createFor = function() error("broken for " .. HOST .. " " .. TOKEN) end
    local code, why, detail = realSend(request, 20, 100)
    check(code == nil and why == "certificate" and detail:find("broken for", 1, true), "the tunnel raising: " .. tostring(why))
    check(#http_sent == 0, "the tunnel raising: nothing sent")
    ReplayTunnel.createFor = function() return create end
    create = function() end

    -- Sent: as built, on the tunnel's connection, no redirect, with its timeout
    answer = function(req) req.sink("{\"a\":") req.sink("1}") req.sink(nil) return 1, 200, {}, "HTTP/1.1 200 OK" end
    code, why = realSend(request, 20, 100)
    check(code == 200 and why == "{\"a\":1}", "the answer: " .. tostring(code) .. " " .. tostring(why))
    local req = http_sent[1]
    check(req and req.url == request.url and req.method == "GET" and req.create == create and req.redirect == false
        and req.source == nil, "sent as built, on the tunnel's connection, no redirect")
    local count = 0
    for name, value in pairs(req.headers) do
        count = count + 1
        check(request.headers[name] == value, "a header as built: " .. name)
    end
    check(count == 1, "no header added")
    check(timeouts[1][1] == 20 and timeouts[1][2] == 20 and timeouts[2] == "reset", "the timeout set, then reset")
    -- A redirect: given back as it came, not followed
    answer = function() return 1, 302, { location = "https://elsewhere.example/" }, "HTTP/1.1 302 Found" end
    code = realSend(request, 20, 100)
    check(code == 302 and #http_sent == 2, "a redirect not followed")
    -- Over the cap
    answer = function(r) local ok, err = r.sink(("x"):rep(101)) return ok, err end
    code, why = realSend(request, 20, 100)
    check(code == nil and why == "too_big", "over the cap: " .. tostring(why))
    -- A body that trickles: cut past its deadline (60 s from the request's start; a
    -- photo's 120), whole if it ends before
    local function trickle(pieces, gap)
        return function(r)
            for _i = 1, pieces do
                clock = clock + gap
                local ok, err = r.sink("x")
                if not ok then return nil, err end
            end
            r.sink(nil)
            return 1, 200, {}, "HTTP/1.1 200 OK"
        end
    end
    answer = trickle(10, 7) -- 70 s
    code, why = realSend(request, 20, 100, 60)
    check(code == nil and why == "no_answer", "a JSON trickling past 60 s cut: " .. tostring(why))
    answer = trickle(10, 5.9) -- 59 s
    code, why = realSend(request, 20, 100, 60)
    check(code == 200 and why == ("x"):rep(10), "a JSON ending before 60 s whole: " .. tostring(code))
    answer = trickle(10, 11.9) -- 119 s
    code = realSend(request, 30, 100, 120)
    check(code == 200, "a photo ending before 120 s whole")
    answer = trickle(10, 12.5) -- 125 s
    code, why = realSend(request, 30, 100, 120)
    check(code == nil and why == "no_answer", "a photo trickling past 120 s cut: " .. tostring(why))
    -- A handshake's transient reasons are no answer; any other, the certificate
    for _i, prefix in ipairs{ "tls: ", "tls through tailscale: " } do
        for _j, rest in ipairs{ "timeout", "wantread", "wantwrite", "closed", "Socket is not connected" } do
            answer = function() return nil, prefix .. rest end
            code, why = realSend(request, 20, 100)
            check(code == nil and why == "no_answer", prefix .. rest .. ": " .. tostring(why))
        end
        for _j, rest in ipairs{ "certificate verify failed", "certificate not for " .. HOST, "Timeout", "timeout!",
                                "closed by peer", "", "unknown error" } do
            answer = function() return nil, prefix .. rest end
            code, why = realSend(request, 20, 100)
            check(code == nil and why == "certificate", prefix .. rest .. ": " .. tostring(why))
        end
    end
    for _i, reason in ipairs{ "tlsx", "tlsx: timeout", "tls through proxy: timeout", "tls:timeout", "tls: timeout " } do
        answer = function() return nil, reason end
        check(select(2, realSend(request, 20, 100)) == "certificate", reason .. ": the certificate")
    end

    -- No answer: the handshake, Tailscale off, the rest
    answer = function() return nil, "tls: certificate verify failed" end
    local failed_before = failed
    code, why = realSend(request, 20, 100)
    check(code == nil and why == "certificate" and failed == failed_before + 1, "a handshake that failed: " .. tostring(why))
    answer = function() return nil, "tls through tailscale: certificate not for " .. HOST end
    code, why = realSend(request, 20, 100)
    check(why == "certificate", "through tailscale: " .. tostring(why))
    ReplayTunnel.off = function() return true end
    answer = function() return nil, "connection refused" end
    code, why = realSend(request, 20, 100)
    check(code == nil and why == "tailscale_off", "Tailscale off: " .. tostring(why))
    ReplayTunnel.off = function() return false end
    code, why, detail = realSend(request, 20, 100)
    check(code == nil and why == "no_answer" and detail == "connection refused", "no answer: " .. tostring(why))
    answer = function() error("socket gone") end
    code, why = realSend(request, 20, 100)
    check(code == nil and why == "no_answer" and timeouts[#timeouts] == "reset", "a raise: no answer, timeout reset")
    for name, fn in pairs(saved) do ReplayTunnel[name] = fn end
    print("send: ok")

    -- The real tunnel, in a child: its line in the log names the server; scrubbed there
    local ca = ROOT .. "/ca-bundle.crt"
    io.open(ca, "w"):close()
    ReplayTunnel.CA = ca
    ReplayTunnel.socket = { tcp = function()
        return { settimeout = function() end, close = function() end,
            connect = function(_s, host) if host == HOST then return nil, "refused by " .. HOST end return 1 end }
    end }
    ReplayTunnel.ssl = { wrap = function() return nil, "no tls here" end }
    ReplayTunnel.forget()
    http_sent = {}
    -- (an edition without photos: one request)
    local bare = edition(ID, function(e) for _j, article in ipairs(e.articles) do article.photo = json.null end end)
    answer = function(r)
        r.sink(bare)
        r.sink(nil)
        return 1, 200, {}, "HTTP/1.1 200 OK"
    end
    NewsNet.send = realSend
    local before = #logged
    local lines, ended = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "fetched" and ended == true, "fetched through the tunnel: " .. kinds(lines))
    store:discard(store:partial(ID))
    check(#http_sent == 1 and type(http_sent[1].create) == "function", "sent on the tunnel's connection")
    local told = false
    for i = before + 1, #logged do told = told or logged[i]:find("PocKoBook tunnel:", 1, true) ~= nil end
    check(told, "the tunnel's line is in the log")
    ReplayTunnel.forget()
    answer = function() return nil, "tls through tailscale: certificate not for " .. HOST .. " (" .. TOKEN .. ")" end
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "certificate" and lines[1].b:find(NewsClient.MARK, 1, true),
        "a bad certificate through the tunnel: " .. lines[1].a .. " " .. lines[1].b)
    NewsNet.send = serve
    ReplayTunnel.socket, ReplayTunnel.ssl = nil, nil
    print("send in a child: ok")
end

-- fetch: an edition with three photos ----------------------------------------------------------------
local three = edition(ID, threePhotos)
check(#photosOf(three) == 3, "three photos")
local PHOTOS = {} -- in the order the download asks for them
do
    serveEdition(ID, three)
    sent = {}
    local lines, ended = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress progress progress fetched" and ended == true, "fetch: " .. kinds(lines))
    for i = 1, 3 do check(lines[i].a == tostring(i) and lines[i].b == "3", "progress " .. i .. " of 3") end
    check(lines[4].a == ID, "fetched, its id")
    check(#announced == 1 and announced[1].id == ID and announced[1].made == tostring(json.decode(three).made)
        and announced[1].after == 0, "downloading, id, made: once, before the first photo's line")
    for i = 2, 4 do PHOTOS[i - 1] = sent[i].request.url:match("/img/(.*)$") end
    check(#PHOTOS == 3, "three photos asked")
    check(#puts == 4 and puts[4] == "edizione.json", "edizione.json written last: " .. table.concat(puts, " "))
    check(sent[1].cap == NewsEdition.MAX_BYTES and sent[1].timeout == 20 and sent[1].total == 60,
        "the edition: its cap, 20 s a read, 60 s in all")
    for i = 2, 4 do
        check(sent[i].cap == NewsClient.MAX_PHOTO and sent[i].timeout == 30 and sent[i].total == 120,
            "a photo: its cap, 30 s a read, 120 s in all")
    end
    check(ids() == "", "nothing shows before the parent commits")
    check(store:commit(store:partial(ID)) == ID and ids() == ID, "committed by the parent, listed")
    check(slurp(DIR .. "/" .. ID .. "/edizione.json") == three, "the server's JSON saved as it came")
    print("fetch: ok")
end

-- A photo that doesn't come, isn't a JPEG, is too big: the edition kept without it ------------------
local function savedWithout(id, gone, lines)
    local text = assert(slurp(store:partial(id) .. "/edizione.json"), "edizione.json saved")
    local saved = NewsEdition.read(text)
    check(saved and saved.id == id, "what is saved reads, same id")
    local served = assert(NewsEdition.read(routes["GET /v1/editions/" .. id][2]))
    check(saved.count == served.count, "the same articles")
    for article_id, article in pairs(served.by_id) do
        local other = saved.by_id[article_id]
        check(other and other.title == article.title and #other.paragraphs == #article.paragraphs,
            "the article " .. article_id .. " kept")
        local file = article.photo and article.photo.file
        check((other.photo ~= nil) == (file ~= nil and not gone[file]), "its photo kept or not, as it came")
    end
    local said = 0
    for _i, l in ipairs(lines) do if l.kind == "photo_missing" then said = said + 1 check(gone[l.a], "missing: " .. l.a) end end
    local count = 0
    for _f in pairs(gone) do count = count + 1 end
    check(said == count, "photo_missing said for each")
    check(store:commit(store:partial(id)) == id, "and it passes commit")
end
do
    wipe()
    serveEdition(ID, three)
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[2]] = { nil, "no_answer", "timeout at " .. HOST }
    sent = {}
    local lines, ended = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress photo_missing progress progress fetched" and ended, "one photo missing: " .. kinds(lines))
    check(find(lines, "photo_missing").b == "no_answer", "why: no_answer")
    local asked = 0
    for _i, s in ipairs(sent) do if s.request.url:find(PHOTOS[2], 1, true) then asked = asked + 1 end end
    check(asked == 2 and #sent == 5, "no answer: asked once more before it is left out: " .. asked)
    check(puts[#puts] == "edizione.json" and #puts == 3, "edizione.json last: " .. table.concat(puts, " "))
    savedWithout(ID, { [PHOTOS[2]] = true }, lines)

    wipe()
    serveEdition(ID, three)
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[1]] = { 200, "<html>portal</html>" }
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[3]] = { nil, "too_big" }
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "photo_missing progress progress photo_missing progress fetched", "two missing: " .. kinds(lines))
    check(lines[1].b == "bad_answer" and lines[4].b == "too_big", "why: not a JPEG, too big")
    savedWithout(ID, { [PHOTOS[1]] = true, [PHOTOS[3]] = true }, lines)

    -- No answer once, then the photo: kept, nothing said
    wipe()
    serveEdition(ID, three)
    local tries = 0
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[2]] = function()
        tries = tries + 1
        if tries == 1 then return nil, "no_answer", "timeout at " .. HOST end
        return 200, jpeg(PHOTOS[2])
    end
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress progress progress fetched" and tries == 2, "no answer once: asked again, kept: "
        .. kinds(lines))
    check(store:commit(store:partial(ID)) == ID and store:hasPhoto(ID, PHOTOS[2]), "the photo there")
    -- Not answered for one photo, then others answered, then not for another: each asked
    -- twice, each left out, the download goes on (two in a row end it, below)
    wipe()
    serveEdition(ID, three)
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[1]] = nil
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[3]] = nil
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "photo_missing progress progress photo_missing progress fetched",
        "not answered, answered, not answered: " .. kinds(lines))
    store:discard(store:partial(ID))
    print("photo missing: ok")
end

-- The service not there (502, 503, 504 from the proxy in front of it): as no answer. A 500 is the
-- server's answer for that photo: left out, the others asked
do
    local OLDER = "2026-12-14-1830"
    local function img(n) return "GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[n] end
    for _i, code in ipairs{ 502, 503, 504 } do
        wipe()
        serveEdition(OLDER, edition(OLDER, threePhotos))
        runJob(NewsNet.fetch(CONFIG, store, OLDER))
        check(store:commit(store:partial(OLDER)) == OLDER, "an edition on the reader")
        for n = 1, 2 do -- (else they are copied from it)
            assert(os.remove(DIR .. "/" .. OLDER .. "/" .. PHOTOS[n]:gsub("%.jpg$", ".foto")))
        end
        local kept = slurp(DIR .. "/" .. OLDER .. "/edizione.json")
        serveEdition(ID, three)
        for n = 1, 3 do routes[img(n)] = { code, "<html>Bad Gateway</html>" } end
        sent = {}
        local lines = runJob(NewsNet.fetch(CONFIG, store, ID))
        check(kinds(lines) == "photo_missing progress error" and lines[3].a == "no_answer" and #sent == 5,
            code .. " on every photo: " .. kinds(lines))
        check(fs.mode(store:partial(ID)) == nil and ids() == OLDER
            and slurp(DIR .. "/" .. OLDER .. "/edizione.json") == kept, code .. ": the one on the reader as it was")
        serveEdition(ID, three)
        lines = runJob(NewsNet.fetch(CONFIG, store, ID))
        check(lines[#lines].kind == "fetched" and not find(lines, "photo_missing"), "the next try: " .. kinds(lines))
        check(store:commit(store:partial(ID)) == ID and store:hasPhoto(ID, PHOTOS[1]), "whole")
    end
    -- Once between good answers: asked again, and there
    wipe()
    serveEdition(ID, three)
    local tries = 0
    routes[img(2)] = function()
        tries = tries + 1
        if tries == 1 then return 502, "" end
        return 200, jpeg(PHOTOS[2])
    end
    local lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress progress progress fetched" and tries == 2, "a single 502: " .. kinds(lines))
    store:discard(store:partial(ID))
    for n = 1, 3 do routes[img(n)] = { 500, "{}" } end
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "photo_missing progress photo_missing progress photo_missing progress fetched" and #sent == 4
        and lines[1].b == "server_error", "500 on every photo: " .. kinds(lines))
    store:discard(store:partial(ID))
    print("service away: ok")
end

-- The network gone halfway: no edition, its folder taken away; the next try starts clean -----------
do
    wipe()
    serveEdition(ID, three)
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[2]] = nil
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[3]] = nil
    sent = {}
    local lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress photo_missing progress error" and lines[4].a == "no_answer",
        "no answer twice: " .. kinds(lines))
    check(#sent == 6, "two photos in a row unanswered, each asked twice: " .. #sent .. " requests")
    check(fs.mode(store:partial(ID)) == nil and ids() == "", "the download's folder taken away, nothing listed")
    serveEdition(ID, three)
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[1]] = { nil, "tailscale_off", "proxy at " .. HOST }
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "tailscale_off", "Tailscale off at once: " .. kinds(lines))
    routes["GET /v1/editions/" .. ID .. "/img/" .. PHOTOS[1]] = { nil, "certificate", "tls: bad for " .. HOST }
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "certificate", "a certificate at once: " .. kinds(lines))
    check(fs.mode(store:partial(ID)) == nil, "taken away")
    serveEdition(ID, three)
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "progress progress progress fetched", "the next try whole")
    check(store:commit(store:partial(ID)) == ID, "and committed")
    -- The folder refusing a photo midway: the download ends, its folder taken away
    wipe()
    local refused_put = 0
    store.put = function(self, tmp, name, bytes)
        puts[#puts + 1] = name
        if #puts == 2 then refused_put = refused_put + 1 return nil, "not_written" end
        return storePut(self, tmp, name, bytes)
    end
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    store.put = function(self, tmp, name, bytes)
        check(in_child, "the parent writes in the download's folder")
        puts[#puts + 1] = name
        return storePut(self, tmp, name, bytes)
    end
    check(refused_put == 1 and kinds(lines) == "progress error" and lines[2].a == "not_written",
        "a photo not written: " .. kinds(lines))
    check(fs.mode(store:partial(ID)) == nil and ids() == "", "the folder taken away, nothing listed")
    print("network gone: ok")
end

-- Refused: another version, a token refused, another id, the one the reader has ------------------
do
    wipe()
    routes["GET /v1/editions/" .. ID] = { 200, edition(ID, function(e) e.v = 2 end) }
    local lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "bad_version", "another version: " .. kinds(lines))
    check(#announced == 0, "an edition refused: no downloading said")
    check(fs.mode(store:partial(ID)) == nil and #puts == 0, "no download's folder left")
    routes["GET /v1/editions/" .. ID] = { 401, '{"error": "unauthorized"}' }
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "bad_token", "401: " .. kinds(lines))
    routes["GET /v1/editions/" .. ID] = { 200, edition(ID2, threePhotos) }
    lines = runJob(NewsNet.fetch(CONFIG, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "bad_answer", "an edition of another id: " .. kinds(lines))
    check(fs.mode(store:partial(ID)) == nil and fs.mode(store:partial(ID2)) == nil, "nothing begun for it")
    serveEdition(ID2, edition(ID2, threePhotos))
    routes["GET /v1/editions/latest"] = { 200, edition(ID2, threePhotos) }
    lines = runJob(NewsNet.fetch(CONFIG, store, "latest", ID))
    check(kinds(lines) == "progress progress progress fetched" and lines[4].a == ID2, "latest: another id is fine")
    check(#announced == 1 and announced[1].id == ID2 and announced[1].after == 0, "latest: the edition it is, said")
    check(store:commit(store:partial(ID2)) == ID2, "committed")
    lines = runJob(NewsNet.fetch(CONFIG, store, "latest", ID2))
    check(kinds(lines) == "same" and lines[1].a == ID2, "the latest is the one the reader has: " .. kinds(lines))
    check(#announced == 0, "same: no downloading said")
    check(fs.mode(store:partial(ID2)) == nil, "nothing begun for it")
    -- The server's latest older than the reader's newest, and on the reader: same, nothing
    -- downloaded again
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, "latest", "2026-12-16-0630"))
    check(kinds(lines) == "same" and lines[1].a == ID2 and #sent == 2 and sent[2].request.url == URL .. "/v1/health"
        and fs.mode(store:partial(ID2)) == nil,
        "the server's latest older than the reader's newest, read there: same: " .. kinds(lines))
    -- The reader's newest by name, but it doesn't read: downloaded again
    local file = io.open(DIR .. "/" .. ID2 .. "/edizione.json", "wb")
    file:write("{")
    file:close()
    lines = runJob(NewsNet.fetch(CONFIG, store, "latest", ID2))
    check(kinds(lines) == "progress progress progress fetched" and lines[4].a == ID2,
        "the newest by name not reading: downloaded again: " .. kinds(lines))
    check(store:commit(store:partial(ID2)) == ID2 and store:load(ID2), "and it reads again")
    wipe()
    lines = runJob(NewsNet.fetch(CONFIG, store, "../x"))
    check(kinds(lines) == "error" and lines[1].a == "bad_name", "a name that isn't one: " .. kinds(lines))
    lines = runJob(NewsNet.fetch({ url = "https://" .. HOST .. "/x", token = TOKEN }, store, ID))
    check(kinds(lines) == "error" and lines[1].a == "bad_config", "settings not as NewsConfig makes them")
    print("refused: ok")
end

-- Photos the reader has: copied from its edition, not asked ------------------------------------------
-- An edition of an article for each photo in `files` (four at least), in one theme
local function withPhotos(id, files)
    local articles, page = {}, {}
    for i, file in ipairs(files) do
        local article_id = string.format("%012x", i)
        articles[i] = { id = article_id, theme = "t", title = "Titolo " .. i, summary = "s", paragraphs = { "p" },
            time = 1797312600, new = false, written = true, sources = { { outlet = "o", title = "t" } },
            photo = { file = file, w = 800, h = 600, credit = "c" } }
        page[i] = article_id
    end
    local text = json.encode{ v = 1, id = id, made = 1797312600, kind = "extra", themes = { { id = "t", name = "Tema" } },
        articles = articles, pages = { { theme = "t", articles = page } },
        front = { lead = page[1], secondary = { page[2], page[3] }, briefs = { page[4] } } }
    check(NewsEdition.read(text), "the edition of " .. #files .. " photos reads")
    return text
end
local function photo(n) return string.format("%012x.jpg", n) end
-- The photos asked of the server since `sent` was emptied
local function photosAsked()
    local out = {}
    for _i, s in ipairs(sent) do
        local file = s.request.url:match("/img/(.*)$")
        if file then out[#out + 1] = file end
    end
    table.sort(out)
    return table.concat(out, " ")
end
local function fotoOf(dir, file) return dir .. "/" .. file:sub(1, 12) .. ".foto" end
do
    wipe()
    local OLD_ED, NEW_ED = "2026-12-14-0630", "2026-12-16-0630"
    local shared = { photo(1001), photo(1002), photo(1003) }
    -- On the reader: an edition with the three, and two others
    serveEdition(OLD_ED, withPhotos(OLD_ED, { shared[1], shared[2], shared[3], photo(1004), photo(1005) }))
    runJob(NewsNet.fetch(CONFIG, store, OLD_ED))
    check(store:commit(store:partial(OLD_ED)) == OLD_ED, "the old edition on the reader")
    local old_dir = DIR .. "/" .. OLD_ED
    -- The new one: five photos, three of them the old one's
    local new_files = { shared[1], photo(2001), shared[2], photo(2002), shared[3] }
    serveEdition(NEW_ED, withPhotos(NEW_ED, new_files))
    sent = {}
    local lines, ended = runJob(NewsNet.fetch(CONFIG, store, NEW_ED))
    check(ended and kinds(lines) == "progress progress progress progress progress fetched",
        "copied and downloaded: " .. kinds(lines))
    for i = 1, 5 do check(lines[i].a == tostring(i) and lines[i].b == "5", "progress " .. i .. " of the edition's 5") end
    check(photosAsked() == photo(2001) .. " " .. photo(2002), "only the two new photos asked: " .. photosAsked())
    local tmp = store:partial(NEW_ED)
    for _i, file in ipairs(new_files) do
        local here = slurp(fotoOf(tmp, file))
        check(here and here == jpeg(file), file .. ": its .foto there, byte for byte")
    end
    for _i, file in ipairs(shared) do
        check(slurp(fotoOf(tmp, file)) == slurp(fotoOf(old_dir, file)), file .. ": the same bytes as the old one's")
    end
    check(#puts == 6 and puts[6] == "edizione.json", "each photo put in the download's folder, edizione.json last: "
        .. table.concat(puts, " "))
    local old_names = {}
    for n = 1001, 1005 do old_names[#old_names + 1] = photo(n):sub(1, 12) .. ".foto" end
    check(names(old_dir) == table.concat(old_names, " ") .. " edizione.json", "the old edition whole: " .. names(old_dir))
    check(store:commit(tmp) == NEW_ED, "it commits")
    os.execute("rm -rf " .. quote(DIR .. "/" .. NEW_ED))

    -- One of the three not a JPEG on the reader, one that can't be opened: asked of the server
    -- as new ones, their bytes the server's
    local real = slurp(fotoOf(old_dir, shared[2]))
    local file = io.open(fotoOf(old_dir, shared[2]), "wb")
    file:write("<html>not a photo</html>")
    file:close()
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, NEW_ED))
    check(lines[#lines].kind == "fetched" and not find(lines, "photo_missing"), "fetched whole: " .. kinds(lines))
    check(photosAsked() == table.concat({ shared[2], photo(2001), photo(2002) }, " "),
        "a copy that isn't a JPEG: asked of the server: " .. photosAsked())
    check(slurp(fotoOf(store:partial(NEW_ED), shared[2])) == jpeg(shared[2]), "the server's bytes")
    store:discard(store:partial(NEW_ED))
    file = io.open(fotoOf(old_dir, shared[2]), "wb")
    file:write(real)
    file:close()
    os.execute("chmod 000 " .. quote(fotoOf(old_dir, shared[1])))
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, NEW_ED))
    os.execute("chmod 644 " .. quote(fotoOf(old_dir, shared[1])))
    check(lines[#lines].kind == "fetched" and photosAsked() == table.concat({ shared[1], photo(2001), photo(2002) }, " "),
        "a copy that can't be read: asked of the server: " .. photosAsked())
    store:discard(store:partial(NEW_ED))
    -- A copy that isn't written: asked of the server, and written from its bytes
    local refused = 0
    store.put = function(self, tmp_dir, name, bytes)
        check(in_child, "the parent writes in the download's folder")
        puts[#puts + 1] = name
        if name == shared[3] and bytes == slurp(fotoOf(old_dir, shared[3])) and refused == 0 then
            refused = refused + 1
            return nil, "not_written"
        end
        return storePut(self, tmp_dir, name, bytes)
    end
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, NEW_ED))
    check(refused == 1 and lines[#lines].kind == "fetched"
        and photosAsked() == table.concat({ shared[3], photo(2001), photo(2002) }, " "),
        "a copy not written: asked of the server: " .. photosAsked())
    store.put = function(self, tmp_dir, name, bytes)
        check(in_child, "the parent writes in the download's folder")
        puts[#puts + 1] = name
        return storePut(self, tmp_dir, name, bytes)
    end
    store:discard(store:partial(NEW_ED))
    -- The old one's photo over its cap: asked of the server
    file = io.open(fotoOf(old_dir, shared[3]), "wb")
    file:write(("p"):rep(NewsStore.PHOTO_BYTES + 1))
    file:close()
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, NEW_ED))
    check(lines[#lines].kind == "fetched" and photosAsked() == table.concat({ shared[3], photo(2001), photo(2002) }, " "),
        "over its cap on the reader: asked of the server: " .. photosAsked())
    check(slurp(fotoOf(store:partial(NEW_ED), shared[3])) == jpeg(shared[3]), "the server's bytes")
    store:discard(store:partial(NEW_ED))
    file = io.open(fotoOf(old_dir, shared[3]), "wb")
    file:write(jpeg(shared[3]))
    file:close()
    print("copies: ok")

    -- 250 photos, all new: 200 asked, the rest missing, the edition saved without them
    check(NewsNet.MAX_PHOTOS == 200, "MAX_PHOTOS: 200")
    local many = {}
    for i = 1, 250 do many[i] = photo(3000 + i) end
    local MANY = "2026-12-17-0630"
    serveEdition(MANY, withPhotos(MANY, many))
    sent = {}
    lines, ended = runJob(NewsNet.fetch(CONFIG, store, MANY))
    check(ended and lines[#lines].kind == "fetched", "fetched")
    check(#sent == 201, "the edition and 200 photos asked: " .. #sent)
    local progress, gone = 0, {}
    for _i, l in ipairs(lines) do
        if l.kind == "progress" then
            progress = progress + 1
            check(l.a == tostring(progress) and l.b == "250", "progress " .. progress .. " of 250: " .. l.a .. "/" .. l.b)
        end
        if l.kind == "photo_missing" then
            check(l.b == "too_many", "missing: too_many")
            gone[l.a] = true
        end
    end
    local count = 0
    for _f in pairs(gone) do count = count + 1 end
    check(progress == 250 and count == 50 and gone[many[201]] and gone[many[250]] and not gone[many[200]],
        "the 50 after the 200th left out: " .. count)
    savedWithout(MANY, gone, lines)
    os.execute("rm -rf " .. quote(DIR .. "/" .. MANY))
    -- The copies aren't counted: five from the reader and 200 asked, none missing
    local mixed = {}
    for i = 1, 200 do mixed[i] = photo(4000 + i) end
    for i = 1, 5 do mixed[#mixed + 1] = photo(1000 + i) end
    serveEdition(MANY, withPhotos(MANY, mixed))
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, MANY))
    check(lines[#lines].kind == "fetched" and not find(lines, "photo_missing") and #sent == 201,
        "205 photos, 5 copied: 200 asked, none missing: " .. #sent)
    store:discard(store:partial(MANY))
    print("250 photos: ok")
end

-- refresh: the job followed to its edition ---------------------------------------------------------------
local function jobAnswers(list)
    local i = 0
    routes["GET /v1/jobs/" .. JOB] = function()
        i = math.min(i + 1, #list)
        return list[i][1], list[i][2]
    end
end
do
    wipe()
    serveEdition(ID, three)
    routes["POST /v1/refresh"] = { 202, '{"job": "' .. JOB .. '"}' }
    jobAnswers{
        { 200, '{"state": "queued", "kind": "manual", "phase": null, "done": null, "total": null}' },
        { 200, '{"state": "running", "phase": "scrittura da ' .. HOST .. '", "done": 3, "total": 10}' },
        { 200, '{"state": "running", "phase": "scrittura da ' .. HOST .. '", "done": 3, "total": 10}' },
        { 200, '{"state": "done", "edition": "' .. ID .. '", "changed": true}' },
    }
    sleeps, sent = {}, {}
    local lines, ended = runJob(NewsNet.refresh(CONFIG, store))
    check(kinds(lines) == "job phase phase progress progress progress fetched" and ended, "refresh: " .. kinds(lines))
    check(lines[1].a == JOB, "the job's name")
    check(#announced == 1 and announced[1].id == ID and announced[1].after == 3, "the job's edition said before its photos")
    check(lines[2].a == "queued" and lines[2].b == "|", "queued: " .. lines[2].a .. " " .. lines[2].b)
    check(lines[3].a == "scrittura da " .. NewsClient.MARK and lines[3].b == "3|10", "the phase, scrubbed: " .. lines[3].a)
    check(#sleeps == 3 and sleeps[1] == 5 and sleeps[3] == 5, "5 s between questions")
    check(sent[1].request.method == "POST" and sent[1].cap == NewsClient.MAX_ANSWER and sent[1].timeout == 20, "POST, 1 MB, 20 s")
    check(store:commit(store:partial(ID)) == ID, "committed")

    -- Followed again after the app was left: no new job asked
    wipe()
    jobAnswers{ { 200, '{"state": "done", "edition": "' .. ID .. '", "changed": true}' } }
    sent = {}
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "progress progress progress fetched" and sent[1].request.method == "GET", "followed again")
    check(store:commit(store:partial(ID)) == ID, "committed")
    jobAnswers{ { 200, '{"state": "done", "edition": "' .. ID .. '", "changed": true}' } }
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB, ID))
    check(kinds(lines) == "same", "the job's edition is the one the reader has")

    jobAnswers{ { 200, '{"state": "done", "edition": "' .. ID .. '", "changed": false}' } }
    lines = runJob(NewsNet.refresh(CONFIG, store))
    check(kinds(lines) == "job nothing", "nothing new: " .. kinds(lines))

    -- Forgotten by the server: its latest
    wipe()
    routes["GET /v1/editions/latest"] = { 200, three }
    routes["GET /v1/jobs/" .. JOB] = { 404, '{"error": "no_job"}' }
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "progress progress progress fetched" and lines[4].a == ID, "404: the latest: " .. kinds(lines))
    store:discard(store:partial(ID))

    -- An error of the job's: its own kind, never `error`
    jobAnswers{ { 200, '{"state": "error", "error": "timeout", "detail": "Claude for ' .. HOST .. ' ' .. TOKEN .. '"}' } }
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "job_error" and lines[1].a == "timeout", "a job's error: " .. kinds(lines))
    check(lines[1].b:find(NewsClient.MARK, 1, true), "its detail scrubbed: " .. lines[1].b)

    -- A job that never ends: 40 minutes of the clock, then timeout
    jobAnswers{ { 200, '{"state": "running", "phase": "scelta", "done": 1, "total": 2}' } }
    sleeps, sent = {}, {}
    local started = clock
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "phase error" and lines[2].a == "timeout", "40 minutes: " .. kinds(lines))
    check(clock - started >= 40 * 60 and clock - started < 40 * 60 + 10, "after 40 minutes: " .. (clock - started))
    check(#sent == 40 * 60 / 5 + 1, "a question every 5 s: " .. #sent)
    routes["POST /v1/refresh"] = { 500, '{"error": "failed"}' }
    lines = runJob(NewsNet.refresh(CONFIG, store))
    check(kinds(lines) == "error" and lines[1].a == "server_error" and lines[1].b == "500", "refresh refused: " .. kinds(lines))
    -- A state the app doesn't know; done without an edition; a question with no answer
    jobAnswers{ { 200, '{"state": "paused"}' } }
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "error" and lines[1].a == "bad_answer", "an unknown state: " .. kinds(lines))
    wipe()
    routes["GET /v1/editions/latest"] = { 200, three }
    jobAnswers{ { 200, '{"state": "done", "changed": true}' } }
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    check(kinds(lines) == "progress progress progress fetched" and lines[4].a == ID, "done without an edition: the latest")
    store:discard(store:partial(ID))
    routes["POST /v1/refresh"] = { 202, '{"job": "' .. JOB .. '"}' }
    routes["GET /v1/jobs/" .. JOB] = nil
    lines = runJob(NewsNet.refresh(CONFIG, store))
    check(kinds(lines) == "job error" and lines[1].a == JOB and lines[2].a == "no_answer",
        "one question unanswered: the job's name already said, then error: " .. kinds(lines))
    print("refresh: ok")

-- The child alone: its pipe broken, or its parent gone ---------------------------------------------
    jobAnswers{ { 200, '{"state": "running", "phase": "scelta", "done": 1, "total": 2}' } }
    sent, sleeps = {}, {}
    local log_before = #logged
    writes_left = 3 -- tick, phase, tick: then the pipe breaks
    lines, ended = runJob(NewsNet.refresh(CONFIG, store, JOB))
    writes_left = math.huge
    check(ended == false and #sent == 2, "a write that fails ends the child, no request after: " .. #sent)
    check(last_child.reaped, "and it is collected")
    sent, sleeps = {}, {}
    parent_pid, orphan_after, parent_asked = 42, 3, 0
    lines, ended = runJob(NewsNet.refresh(CONFIG, store, JOB))
    orphan_after = math.huge
    check(ended == false and #sent == 3 and parent_asked > 0, "a parent gone ends the child: " .. #sent .. " requests")
    parent_pid = 42
    check(kinds(lines) == "phase", "its lines up to then: " .. kinds(lines))
    for i = log_before + 1, #logged do
        check(not logged[i]:find("failed", 1, true) and not logged[i]:find("stopped", 1, true),
            "a child left behind just ends, no failure said: " .. logged[i])
    end
    -- The keep-alive, a line at each question, is not given to the screen
    sent = {}
    jobAnswers{
        { 200, '{"state": "running", "phase": "scelta", "done": 1, "total": 2}' },
        { 200, '{"state": "running", "phase": "scelta", "done": 1, "total": 2}' },
        { 200, '{"state": "done", "changed": false}' },
    }
    local raw_before = #raw
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB))
    local ticks = 0
    for i = raw_before + 1, #raw do if raw[i]:match("^tick\t") then ticks = ticks + 1 end end
    check(kinds(lines) == "phase nothing" and ticks == 3, "a tick at each question, not shown: " .. ticks)
    print("orphan: ok")
end

-- check: every failure quiet ------------------------------------------------------------------------
do
    wipe()
    local saved = routes
    routes = {}
    local lines, ended = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "quiet" and lines[1].a == "no_answer" and ended == true, "server off: only quiet: " .. kinds(lines))
    routes["GET /v1/editions/latest"] = { 401, "" }
    lines = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "quiet" and lines[1].a == "bad_token", "401: quiet")
    routes["GET /v1/editions/latest"] = function() error("broken at " .. HOST) end
    lines = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "quiet" and lines[1].a == "failed", "a raise: quiet")
    routes = saved
    routes["GET /v1/editions/latest"] = { 200, three }
    runJob(NewsNet.fetch(CONFIG, store, ID))
    check(store:commit(store:partial(ID)) == ID, "on the reader")
    lines = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "same", "the reader has it: same")
    print("check: ok")
end

-- The server's last failure before same: the check and the latest asked by hand ----------------------
do
    local AT = 1797400000
    local function health(failure)
        routes["GET /v1/health"] = { 200, json.encode{ ok = true, latest = ID, running = false, last_failure = failure } }
    end
    local function asked(path)
        for _i, s in ipairs(sent) do if s.request.url == URL .. path then return s end end
    end
    health{ at = AT, kind = "evening", error = "claude_limit", detail = "Claude for " .. HOST .. " " .. TOKEN }
    sent = {}
    local lines = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "failure same" and lines[1].a == "claude_limit" and lines[1].b == tostring(AT)
        and lines[2].a == ID, "the check: the failure, then same: " .. kinds(lines))
    local h = asked("/v1/health")
    check(#sent == 2 and h and h.request.method == "GET" and h.cap == NewsClient.MAX_ANSWER and h.timeout == 10
        and h.total == 15, "health asked once, after the edition, with its own short caps: "
        .. tostring(h and h.timeout) .. " " .. tostring(h and h.total))
    -- A health that hangs: same after its own ceiling, not the 60 s of a request (the
    -- stand-in clock moved on as far as send would wait)
    routes["GET /v1/health"] = function()
        clock = clock + sent[#sent].total
        return nil, "no_answer", "too slow"
    end
    local started = clock
    lines = runJob(NewsNet.check(CONFIG, store, ID))
    check(kinds(lines) == "same" and clock - started <= 15, "a hung health: same within 15 s: " .. (clock - started))
    health{ at = AT, kind = "evening", error = "claude_limit", detail = "Claude for " .. HOST .. " " .. TOKEN }
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, "latest", ID))
    check(kinds(lines) == "failure same" and asked("/v1/health"), "the latest by hand: the same: " .. kinds(lines))
    -- By name, and a job followed: never asked
    sent = {}
    lines = runJob(NewsNet.fetch(CONFIG, store, ID, ID))
    check(kinds(lines) == "same" and not asked("/v1/health"), "by name: no health: " .. kinds(lines))
    jobAnswers{ { 200, '{"state": "done", "edition": "' .. ID .. '", "changed": true}' } }
    sent = {}
    lines = runJob(NewsNet.refresh(CONFIG, store, JOB, ID))
    check(kinds(lines) == "same" and not asked("/v1/health"), "a job followed: no health: " .. kinds(lines))
    -- No failure; one without its error's name, or with one not of the server's shape; one
    -- without its time
    for _i, case in ipairs{
        { nil, "same" },
        { { at = AT }, "failure same", "failed" },
        { { at = AT, error = "Claude at " .. HOST }, "failure same", "failed" },
        { { at = AT, error = ("x"):rep(41) }, "failure same", "failed" },
        { { error = "claude_limit" }, "same" },
        { { at = "yesterday", error = "claude_limit" }, "same" },
    } do
        health(case[1])
        lines = runJob(NewsNet.check(CONFIG, store, ID))
        check(kinds(lines) == case[2] and (not case[3] or (lines[1].a == case[3] and lines[1].b == tostring(AT))),
            "a failure of another shape: " .. kinds(lines) .. " " .. tostring(lines[1].a))
    end
    -- Health that doesn't come, or doesn't read: same alone, one line in the log
    for _i, answer in ipairs{ { nil, "no_answer", "timeout at " .. HOST .. " " .. TOKEN }, { 500, "{}" },
                              { 200, "<html>" }, { 200, '{"ok": false}' }, { 401, "" },
                              function() error("broken at " .. HOST .. " " .. TOKEN) end } do
        routes["GET /v1/health"] = answer
        local before = #logged
        lines = runJob(NewsNet.check(CONFIG, store, ID))
        local said = 0
        for i = before + 1, #logged do if logged[i]:find("health not read", 1, true) then said = said + 1 end end
        check(kinds(lines) == "same" and said == 1, "health not read: same alone, one line in the log: "
            .. kinds(lines) .. ", " .. said)
    end
    -- An edition that comes: no health
    health{ at = AT, error = "claude_limit" }
    wipe()
    sent = {}
    lines = runJob(NewsNet.check(CONFIG, store, ID2))
    check(lines[#lines].kind == "fetched" and not asked("/v1/health"), "an edition comes: no health: " .. kinds(lines))
    store:discard(store:partial(ID))
    routes["GET /v1/health"] = nil
    print("failure: ok")
end

-- The lines on the pipe: what the child writes, what the parent takes -------------------------------------
do
    -- The child's: no tab, CR or LF in a field; at most 512 bytes, cut between characters
    local lines, ended = runJob(function(emit)
        emit("error", "a\tb\r\nc", ("è"):rep(400))
        emit("phase", ("x"):rep(600), "y")
        emit("progress", 1, 2)
        emit("progress", "\255\254", nil)
        emit("end", "x", "y") -- the final line is the child's own: a job can't send it
        emit("nothing")
    end)
    check(ended == true and kinds(lines) == "error phase progress progress nothing", "the child's lines: " .. kinds(lines))
    check(lines[1].a == "a b  c", "tab, CR, LF as spaces: " .. lines[1].a)
    check(#lines[1].kind + #lines[1].a + #lines[1].b + 3 <= 512 and NewsEdition.isUtf8(lines[1].b), "cut to 512, between characters")
    check(#lines[2].a + #lines[2].kind + 3 <= 512 and lines[2].b == "", "a field cut to fit")
    check(lines[3].a == "1" and lines[3].b == "2" and lines[4].a == "??" and lines[4].b == "", "numbers, nil, bytes not UTF-8")
    for _i, data in ipairs(raw) do
        for one in data:gmatch("[^\n]*\n") do check(#one <= 512, "a line over 512 bytes written") end
    end

    -- The parent's: whatever comes into the pipe
    -- Bytes written straight into the pipe; dies: the child ends without its final line
    local function hostile(parts, dies)
        return runJob(function()
            for _i, data in ipairs(parts) do FFIUtil.writeToFD(last_child.fd, data, false) end
            if dies then error("died") end
        end)
    end
    read_chunk = 5
    lines, ended = runJob(function(emit)
        emit("progress", "1", "3")
        emit("fetched", ID)
    end)
    check(kinds(lines) == "progress fetched" and lines[2].a == ID and ended == true, "lines over many reads")
    read_chunk = math.huge
    local before = #logged
    lines, ended = hostile{ "progress\t1\t3\ntick\t\t\nhello\ta\tb\nhello\tc\td\nprogress\t2\t3\nprogress\t1\nprogress\t1\t2\t3\n",
        "progress\t\255\t3\nprogress\t1\r\t3\nfetched\t" .. ID .. "\t\n" }
    check(kinds(lines) == "progress progress fetched" and ended == true, "only the good lines: " .. kinds(lines))
    local unknown = 0
    for i = before + 1, #logged do if logged[i]:find("not known", 1, true) then unknown = unknown + 1 end end
    check(unknown == 1, "an unknown kind logged once: " .. unknown)
    before = #logged
    lines, ended = hostile{ "tick\t\t\n", "tick\t\t\n" }
    check(kinds(lines) == "" and ended == true and #logged == before, "ticks: neither shown nor logged")
    -- The listing's lines are no kind any more: dropped as not known, and no job sends them
    check(NewsNet.listing == nil, "no listing job")
    before = #logged
    lines, ended = hostile{ "edition\t2026-12-15-0630\t1797312600|morning|7\nlisted\t1\t\nnothing\t\t\n" }
    unknown = 0
    for i = before + 1, #logged do if logged[i]:find("not known", 1, true) then unknown = unknown + 1 end end
    check(kinds(lines) == "nothing" and unknown >= 1, "edition and listed: not known, dropped: " .. kinds(lines))
    -- A megabyte without a newline: dropped as it comes, never kept. The memory in use is
    -- measured at each read, less what is still in the pipe, against the first read's
    -- (LuaJIT's own buffer for joining strings only shrinks from there)
    local junk = ("z"):rep(1024 * 1024)
    local raw_before = #raw
    local first, most = nil, 0
    local readSome = NewsNet.readSome
    NewsNet.readSome = function(fd, n)
        collectgarbage("collect")
        local now = collectgarbage("count") - #pipes[fd] / 1024
        first = first or now
        most = math.max(most, now - first)
        return readSome(fd, n)
    end
    read_chunk = 64 * 1024
    lines, ended = hostile{ junk, "progress\t9\t9\n", "fetched\t" .. ID .. "\t\n" }
    read_chunk = math.huge
    NewsNet.readSome = readSome
    junk = nil
    for i = #raw, raw_before + 1, -1 do raw[i] = nil end
    check(most < 256, "nothing of the megabyte kept: " .. most .. " KB at most")
    check(kinds(lines) == "fetched" and ended == true, "the long line dropped whole, the next taken: " .. kinds(lines))
    -- Died without its final line, half a line left
    lines, ended = hostile({ "progress\t1\t3\nfetched\t" .. ID }, true)
    check(kinds(lines) == "progress" and ended == false, "died without the final line: on_end(false)")
    lines, ended = runJob(function(emit)
        emit("progress", "1", "3")
        error("died")
    end)
    check(kinds(lines) == "progress" and ended == false, "a task that raised: on_end(false)")
    -- Callbacks that raise: caught, the reading goes on
    local got = 0
    check(NewsNet.run(function(emit) emit("progress", "1", "2") emit("progress", "2", "2") end,
        function() got = got + 1 error("on_line broken") end,
        function() error("on_end broken") end), "run")
    settle()
    check(got == 2 and not NewsNet.busy(), "both lines given, on_end's raise caught")
    -- Never in the parent: a job's function needs the child's emit
    local before_sent = #sent
    before = #logged
    NewsNet.fetch(CONFIG, store, ID)(function() check(false, "emitted in the parent") end)
    check(#sent == before_sent and #logged == before + 1, "a job in the parent does nothing, and says so")
    -- Every look a POLL ahead
    for _i, d in ipairs(delays) do check(d == 0.3, "the pipe looked at every 0.3 s: " .. d) end
    print("pipe: ok")
end

-- stop, and one job at a time ----------------------------------------------------------------------
do
    wipe()
    serveEdition(ID, three)
    stepwise = true
    local lines, ended = {}, "not called"
    check(NewsNet.run(NewsNet.fetch(CONFIG, store, ID), function(kind, a, b)
        if kind ~= "downloading" then lines[#lines + 1] = { kind = kind, a = a, b = b } end
    end, function(finished) ended = finished end) == true, "run")
    local c = last_child
    local ok, why = NewsNet.run(function() end, function() end, function() end)
    check(ok == nil and why == "busy" and NewsNet.busy(), "a second job refused: busy")
    for _i = 1, 30 do
        if #lines >= 2 then break end
        tick()
    end
    check(kinds(lines) == "progress progress", "two photos in: " .. kinds(lines))
    NewsNet.stop()
    check(c.killed and c.reaped and closed[c.fd], "the child killed, collected, its pipe closed")
    check(#scheduled == 0 and not NewsNet.busy(), "nothing left scheduled")
    tick()
    check(ended == "not called", "on_end not called after stop")
    NewsNet.stop()
    stepwise = false
    check(fs.mode(store:partial(ID)) == "directory" and names(store:partial(ID)):find("edizione.json", 1, true) == nil,
        "the download's folder left, without edizione.json")
    check(ids() == "", "no edition shows")
    store:sweep()
    check(fs.mode(store:partial(ID)) == nil and ids() == "", "sweep takes it away")
    NewsNet.stop()
    check(#scheduled == 0, "stop with no job: nothing")
    -- Stopped before the child has even run: killed all the same, and collected
    deferred = true
    check(NewsNet.run(NewsNet.fetch(CONFIG, store, ID), function() end, function() check(false, "on_end after stop") end), "run")
    deferred = false
    c = last_child
    NewsNet.stop()
    check(c.killed and c.reaped and closed[c.fd] and #scheduled == 0, "a child stopped before it ran: killed, collected")
    -- And a child that ended by itself is not killed again at stop: collected once
    local lines2 = runJob(NewsNet.check(CONFIG, store, ID))
    check(#lines2 > 0, "a job after stop")
    -- Stopped after edizione.json, before `fetched`: the folder is whole, and sweep makes it
    -- the edition
    wipe()
    serveEdition(ID, three)
    puts = {} -- (the job before wrote its own edizione.json)
    store.put = function(self, tmp, name, bytes)
        puts[#puts + 1] = name
        local done_put, put_why = storePut(self, tmp, name, bytes)
        if name == "edizione.json" then coroutine.yield() end
        return done_put, put_why
    end
    stepwise = true
    local got = {}
    check(NewsNet.run(NewsNet.fetch(CONFIG, store, ID), function(kind) got[#got + 1] = kind end,
        function() check(false, "on_end after stop") end), "run")
    for _i = 1, 30 do
        if puts[#puts] == "edizione.json" then break end
        tick()
    end
    stepwise = false
    check(puts[#puts] == "edizione.json", "edizione.json written")
    NewsNet.stop()
    store.put = function(self, tmp, name, bytes)
        check(in_child, "the parent writes in the download's folder")
        puts[#puts + 1] = name
        return storePut(self, tmp, name, bytes)
    end
    check(table.concat(got, " ") == "downloading progress progress progress", "no fetched said: " .. table.concat(got, " "))
    check(ids() == "", "nothing listed before sweep")
    store:sweep()
    check(ids() == ID and fs.mode(store:partial(ID)) == nil, "sweep makes it the edition, whole")
    print("stop: ok")

-- The articles saved from Safari -------------------------------------------------------------
do
    local NewsSaved = require("pockobook/newssaved")
    local SAVED_DIR = ROOT .. "/pockobook-news-safari"
    local file_fs = setmetatable({ rename = os.rename }, { __index = fs })
    local saved = NewsSaved.new{ dir = SAVED_DIR, fs = file_fs }
    local ONE, TWO = "00000000a001", "00000000a002"
    local odd = 'virgolette "dentro" \\\\ barre\u{2028}a capo \u{1F4F0}'
    local function chart(n, caption) return { kind = "chart", file = photo(n), w = 800, h = 600, caption = caption } end
    local function serveSaved(articles)
        routes["GET /v1/saved"] = { 200, json.encode{ version = 1, articles = articles, pending = 1,
            failed = { { id = "00000000f001", name = "ilsito.it" } } } }
        for _i, a in ipairs(articles) do
            local files = { a.photo and a.photo.file }
            for _j, b in ipairs(a.blocks) do files[#files + 1] = b.file end
            for _j, file in ipairs(files) do
                routes["GET /v1/saved/" .. a.id .. "/img/" .. file] = { 200, jpeg(file) }
            end
        end
    end
    local one = { id = ONE, saved = 1797312600, title = odd, outlet = "Il Sito",
        photo = { file = photo(1), w = 1200, h = 800 },
        blocks = { { kind = "head", text = "Titoletto" }, { kind = "text", text = odd }, chart(2, odd), chart(3),
                   { kind = "item", text = "voce" }, { kind = "table", file = photo(4), w = 1200, h = 300 } } }
    local two = { id = TWO, saved = 1797312700, title = "Due", outlet = "",
        blocks = { { kind = "text", text = "testo" }, chart(5), chart(3) } }

    serveSaved{ one }
    sent = {}
    local lines, ended = runJob(NewsNet.saved(CONFIG, saved))
    check(ended and kinds(lines) == "progress progress progress progress saved", "saved: " .. kinds(lines))
    check(lines[4].a == "4" and lines[4].b == "4", "progress 4 of 4")
    check(sent[1].request.url == URL .. "/v1/saved" and sent[1].cap == 8 * 1024 * 1024 and sent[1].total == 60,
        "the collection first, at most 8 MB")
    check(sent[2].cap == NewsClient.MAX_PHOTO and sent[2].total == 120, "a picture: a photo's limits")
    check(saved:load() == nil, "nothing shows before the parent commits")
    local collection, new = saved:commit()
    check(collection and table.concat(new, " ") == ONE, "committed, the new one named")
    local served = assert(NewsSaved.read(routes["GET /v1/saved"][2]))
    check(#collection.articles[1].blocks == 6, "its six blocks")
    for i, block in ipairs(served.articles[1].blocks) do
        for k, value in pairs(block) do
            check(collection.articles[1].blocks[i][k] == value, "block " .. i .. ", " .. k .. ": as served")
        end
    end
    check(collection.articles[1].title == served.articles[1].title and collection.articles[1].outlet == "Il Sito"
        and collection.pending == 1 and collection.failed[1].id == "00000000f001", "the rest as served")
    check(saved:photo(photo(1)) == jpeg(photo(1)), "the photo, byte for byte")
    local before = slurp(SAVED_DIR .. "/raccolta.json")

    -- A second one: only its new picture asked (the other is the first article's too)
    serveSaved{ two, one }
    sent = {}
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(kinds(lines) == "progress saved" and photosAsked() == photo(5), "only the new picture asked: " .. photosAsked())
    check(slurp(SAVED_DIR .. "/raccolta.json") == before, "the collection as it was until the commit")
    collection, new = saved:commit()
    check(table.concat(new, " ") == TWO and #collection.articles == 2 and collection.articles[1].outlet == nil,
        "only the second is new; an empty outlet is none")
    sent = {}
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(kinds(lines) == "saved" and #sent == 1, "nothing new: no picture asked")
    check(select(2, saved:commit())[1] == nil, "and none is new")

    -- Pictures the server doesn't give: the articles without those blocks, not without the
    -- rest; asked again the next time
    os.execute("rm -rf " .. quote(SAVED_DIR))
    serveSaved{ two, one }
    routes["GET /v1/saved/" .. ONE .. "/img/" .. photo(1)] = { 404, '{"error": "not_found"}' }
    routes["GET /v1/saved/" .. TWO .. "/img/" .. photo(3)] = { 200, "<html>portal</html>" }
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(lines[#lines].kind == "saved" and find(lines, "photo_missing"), "two pictures missing: " .. kinds(lines))
    collection = assert(saved:commit())
    local a, b = collection.articles[1], collection.articles[2]
    check(#a.blocks == 2 and a.blocks[2].file == photo(5), "the second without one picture")
    check(b.photo == nil and #b.blocks == 5 and b.blocks[3].file == photo(2) and b.blocks[4].kind == "item",
        "the first without its photo and that picture")
    serveSaved{ two, one }
    sent = {}
    runJob(NewsNet.saved(CONFIG, saved))
    collection, new = saved:commit()
    check(photosAsked() == photo(1) .. " " .. photo(3) and #new == 0, "asked again: " .. photosAsked())
    check(collection.articles[2].photo and #collection.articles[2].blocks == 6, "and whole again")

    -- Halfway: the network gone, the disk refusing, stopped: the collection as it was
    before = slurp(SAVED_DIR .. "/raccolta.json")
    local three_new = { id = "00000000a003", saved = 1797312800, title = "Tre", outlet = "x",
        blocks = { { kind = "text", text = "t" }, chart(11), chart(12), chart(13) } }
    local function route(n) return "GET /v1/saved/00000000a003/img/" .. photo(n) end
    serveSaved{ three_new, two, one }
    routes[route(12)], routes[route(13)] = nil, nil
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(lines[#lines].kind == "error" and lines[#lines].a == "no_answer", "the network gone: " .. kinds(lines))
    check(slurp(SAVED_DIR .. "/raccolta.json") == before and #saved:load().articles == 2, "the collection as it was")
    check(saved:commit() == nil and slurp(SAVED_DIR .. "/raccolta.json") == before, "and nothing to commit")
    serveSaved{ three_new, two, one }
    saved.put = function() return nil, "not_written" end
    lines = runJob(NewsNet.saved(CONFIG, saved))
    saved.put = nil
    check(kinds(lines) == "error" and lines[1].a == "not_written", "a picture not written: " .. kinds(lines))
    stepwise = true
    check(NewsNet.run(NewsNet.saved(CONFIG, saved), function() end, function() check(false, "on_end after stop") end), "run")
    for _i = 1, 2 do tick() end
    NewsNet.stop()
    stepwise = false
    check(slurp(SAVED_DIR .. "/raccolta.json") == before, "stopped: the collection as it was")
    sent = {}
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(lines[#lines].kind == "saved" and not photosAsked():find(photo(11), 1, true),
        "what had come isn't asked again: " .. photosAsked())
    check(table.concat(select(2, saved:commit()), " ") == "00000000a003", "and now it is whole")

    -- The service not there (the proxy's 502): the collection as it was, what came kept, the next
    -- try whole; once only, asked again; a 500 is that picture's alone
    before = slurp(SAVED_DIR .. "/raccolta.json")
    local four = { id = "00000000a004", saved = 1797312900, title = "Quattro", outlet = "x",
        blocks = { { kind = "text", text = "t" }, chart(21), chart(22), chart(23), chart(24) } }
    local function img(n) return "GET /v1/saved/00000000a004/img/" .. photo(n) end
    serveSaved{ four, three_new, two }
    for n = 22, 24 do routes[img(n)] = { 502, "<html>Bad Gateway</html>" } end
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(kinds(lines) == "progress photo_missing progress error" and lines[4].a == "no_answer", "502: " .. kinds(lines))
    check(slurp(SAVED_DIR .. "/raccolta.json") == before and saved:commit() == nil
        and slurp(SAVED_DIR .. "/raccolta.json") == before, "502: the collection as it was, nothing to commit")
    serveSaved{ four, three_new, two }
    tries = 0
    routes[img(23)] = function()
        tries = tries + 1
        if tries == 1 then return 502, "" end
        return 200, jpeg(photo(23))
    end
    sent = {}
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(kinds(lines) == "progress progress progress saved" and tries == 2 and not photosAsked():find(photo(21), 1, true),
        "the next try, a single 502 in it: " .. kinds(lines))
    collection, new = saved:commit()
    check(table.concat(new, " ") == "00000000a004" and #collection.articles[1].blocks == 5, "whole")
    local five = { id = "00000000a005", saved = 1797313000, title = "Cinque", outlet = "x",
        blocks = { { kind = "text", text = "t" }, chart(31), chart(32), chart(33) } }
    serveSaved{ five, four }
    for n = 31, 32 do routes["GET /v1/saved/00000000a005/img/" .. photo(n)] = { 500, "{}" } end
    lines = runJob(NewsNet.saved(CONFIG, saved))
    check(kinds(lines) == "photo_missing progress photo_missing progress progress saved", "500: " .. kinds(lines))
    collection = assert(saved:commit())
    check(#collection.articles[1].blocks == 2 and collection.articles[1].blocks[2].file == photo(33), "without those two")

    -- Refused: not the shape, a token refused, a server without it
    for _i, case in ipairs{ { { 200, '{"version": 1}' }, "bad_shape" }, { { 200, "<html>" }, "bad_json" },
                            { { 401, "" }, "bad_token" }, { { 404, '{"error": "not_found"}' }, "not_found" },
                            { { nil, "too_big" }, "too_big" } } do
        routes["GET /v1/saved"] = case[1]
        lines = runJob(NewsNet.saved(CONFIG, saved))
        check(kinds(lines) == "error" and lines[1].a == case[2], case[2] .. ": " .. kinds(lines) .. " " .. lines[1].a)
    end
    for _i, name in ipairs(fs.list(SAVED_DIR)) do
        check(name == "raccolta.json" or name:match("^%x+%.foto$"), "only the store's names: " .. name)
    end
    print("saved: ok")
end

-- Hostile text through the JSON written without a photo ---------------------------------------------
do
    wipe()
    local ID4 = "2026-12-17-0630"
    local odd = 'virgolette "dentro" \\\\ \\\" barre\u{2028}a capo\u{1F4F0} giornale\127del\ttab'
    local text = json.encode{ v = 1, id = ID4, made = 1797312600, kind = "evening",
        themes = { { id = "t", name = odd } },
        articles = {
            { id = "000000000001", theme = "t", title = odd, summary = "", paragraphs = { odd, "\\\\" },
              time = 1797312600, new = true, written = false, sources = { { outlet = odd, title = "" } },
              photo = { file = "000000000aaa.jpg", w = 3000, h = 2000, caption = json.null, credit = odd } },
            { id = "000000000002", theme = "t", title = "b", summary = odd, paragraphs = { "p" },
              time = 0, new = false, written = true, sources = { { outlet = "o", title = "t" } },
              photo = { file = "000000000bbb.jpg", w = 1, h = 1, caption = odd, credit = "" } },
        },
        pages = { { theme = "t", articles = { "000000000001", "000000000002" } } },
        front = { lead = json.null, secondary = {}, briefs = { "000000000002" } } }
    local served = assert(NewsEdition.read(text), "the hostile edition reads")
    check(served.by_id["000000000001"].title:find("\226\128\168", 1, true)
        and served.by_id["000000000001"].title:find("\240\159\147\176", 1, true), "U+2028 and the emoji there")
    serveEdition(ID4, text)
    routes["GET /v1/editions/" .. ID4 .. "/img/000000000bbb.jpg"] = { 404, '{"error": "no_photo"}' }
    local lines = runJob(NewsNet.fetch(CONFIG, store, ID4))
    check(lines[#lines].kind == "fetched", "fetched: " .. kinds(lines))
    local saved = assert(NewsEdition.read(slurp(store:partial(ID4) .. "/edizione.json")), "what is saved reads")
    -- Equal, field by field, to the edition as served but for that photo
    served.by_id["000000000002"].photo = nil
    local function same(a, b, where)
        check(type(a) == type(b), where .. ": " .. type(a) .. " / " .. type(b))
        if type(a) ~= "table" then return check(a == b, where .. ": " .. tostring(a) .. " / " .. tostring(b)) end
        for k, v in pairs(a) do same(v, b[k], where .. "." .. tostring(k)) end
        for k in pairs(b) do check(a[k] ~= nil, where .. "." .. tostring(k) .. " only in what is saved") end
    end
    same(served, saved, "edition")
    check(store:commit(store:partial(ID4)) == ID4, "and it commits")
    print("hostile text: ok")
end
end

-- The secrets: in no line and no log, whatever failed ------------------------------------------------
do
    local function clean(text, where)
        local low = text:lower()
        check(not text:find(TOKEN, 1, true) and not low:find(HOST, 1, true) and not low:find("casaexample", 1, true),
            "a secret " .. where .. ": " .. text)
    end
    check(#emitted > 50 and #logged > 5, "lines and log to look at")
    for _i, text in ipairs(emitted) do clean(text, "in a line") end
    for _i, text in ipairs(raw) do clean(text, "in the pipe") end
    for _i, text in ipairs(logged) do clean(text, "in the log") end
    print("secrets: ok")
end
end

local done, err = xpcall(trial, debug.traceback)
check(done, tostring(err))
cleanup()
check(not ran(os.execute("test -e " .. quote(ROOT))), "the trial's folder taken away")
print("ok")
