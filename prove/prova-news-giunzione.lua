-- PocKoBook: the News app's network and its paths joined: the lines the real network module
-- (pockobook/newsnet.lua) writes in its child's pipe, read by it and given to the real paths
-- (pockobook/newssync.lua) of the real screen (pockobook/newsscreen.lua), with a real store
-- of editions (pockobook/newsstore.lua) on a folder of the Mac's, made beside the file
-- os.tmpname() names and taken away at the end (nothing of it is written in the
-- repository). The other trials try each side alone (prova-news-rete.lua the child's lines,
-- prova-news-percorsi.lua the paths with the lines replayed): here a line one side writes
-- and the other doesn't read as meant would show. The stand-ins are prova-news-percorsi.lua's
-- (prove/finto-news.lua) but for the network: its child runs in this process, at once to its
-- end (its log its own, as a fork's), the pipe a string read at each look as the module reads
-- it; the server a table of answers in place of NewsNet.send.
--
-- The automatic check at the opening (same); the latest downloaded (its photos copied from the
-- edition on the reader, none asked of the server; committed, opened, the edition before
-- taken away); a refresh followed to its edition (the same); a job ending with nothing new,
-- one in error, a server's error; the latest the reader has, with the server's last failure
-- (the refresh's own error not said twice; a later one's sentence in place of "already the
-- latest", its time kept when tapped); the articles saved from Safari. Each kind of line pinned as written in the pipe
-- (downloading, progress, phase, job, same, fetched, nothing, job_error, error, failure, saved,
-- tick, end), and no other kind written; no token and no host in a line, on the status line or in
-- the log.
-- No real address and no real token: casa.example and a made-up one.
-- From the repository's root:   luajit prove/prova-news-giunzione.lua

local F = dofile("prove/finto-news.lua")("news-giunzione")
local quote, ran, ROOT, cleanup, check = F.quote, F.ran, F.ROOT, F.cleanup, F.check
local json = require("json")

-- The real network module in place of the stand-in finto-news.lua puts there: the paths take
-- it when the screen makes them
package.loaded["pockobook/newsnet"] = nil
local NewsNet = require("pockobook/newsnet")
package.loaded["pockobook/newsnet"] = NewsNet
local NewsClient, NewsScreen = F.NewsClient, F.NewsScreen

-- The child: run at once to its end in this process; its log's functions its own (the module
-- wraps them to scrub them, as in a fork), the parent's back after it
local FFIUtil = package.loaded["ffi/util"]
local logger = package.loaded["logger"]
local LEVELS = { "dbg", "info", "warn", "err" }
local pipes, done, raw, next_pid = {}, {}, {}, 100
function FFIUtil.runInSubProcess(fn, with_pipe)
    check(with_pipe == true, "a pipe is asked for")
    next_pid = next_pid + 1
    local pid, fd = next_pid, next_pid + 1000
    pipes[fd] = ""
    local parent = {}
    for _i, level in ipairs(LEVELS) do parent[level] = logger[level] end
    local ok, err = pcall(fn, pid, fd)
    for level, f in pairs(parent) do logger[level] = f end
    check(ok, "the child raised: " .. tostring(err))
    done[pid] = true
    return pid, fd
end
function FFIUtil.writeToFD(fd, data, close_fd)
    check(close_fd == false, "the pipe stays open")
    raw[#raw + 1] = data
    pipes[fd] = pipes[fd] .. data
    return true
end
function FFIUtil.getNonBlockingReadSize(fd) return #pipes[fd] end
function FFIUtil.isSubProcessDone(pid) return done[pid] == true end
function FFIUtil.terminateSubProcess() end
function NewsNet.readSome(fd, n)
    local some = pipes[fd]:sub(1, n)
    pipes[fd] = pipes[fd]:sub(n + 1)
    return some
end
function NewsNet.closeFd() end
function NewsNet.kill() end
NewsNet.parent = function() return 42 end
local clock = 1000
NewsNet.clock = function() return clock end
NewsNet.sleep = function(seconds) clock = clock + seconds end

-- The server: by "METHOD /path", { code, body } or a function giving them
local routes, sent = {}, {}
NewsNet.send = function(request)
    check(request.home == true and request.headers.Authorization == "Bearer " .. F.TOKEN, "a request as NewsClient builds it")
    local path = request.url:match("^https://[^/]+(/.*)$")
    sent[#sent + 1] = request.method .. " " .. tostring(path)
    local answer = routes[request.method .. " " .. tostring(path)]
    if type(answer) == "function" then return answer() end
    if not answer then return nil, "no_answer", "nothing at " .. request.url .. " for Bearer " .. F.TOKEN end
    return answer[1], answer[2]
end

-- The parent's looks at the pipe, until the job has ended
local function pump()
    for _i = 1, 1000 do
        if #F.after(NewsNet.POLL) == 0 then return end
        F.fire(NewsNet.POLL)
    end
    check(false, "the reading never ends")
end

-- The lines written in the pipe since `from`, ticks and the final one apart
local function written(from)
    local out = {}
    for i = from + 1, #raw do out[#out + 1] = raw[i] end
    return out
end
local function kinds(lines)
    local out = {}
    for _i, l in ipairs(lines) do out[#out + 1] = l:match("^([^\t]*)") end
    return table.concat(out, " ")
end

local function trial()
    local status, tapStatus, byHand, state = F.status, F.tapStatus, F.byHand, F.state
    local now = os.time()
    local OLD, NEW, NEW2 = "2026-12-15-0630", "2026-12-16-0630", "2026-12-16-1830"
    local made_old, made_new, made_new2 = now - 3 * 86400, now - 7200, now - 3600
    local function serveEdition(id, when)
        local text = F.editionText(id, when)
        routes["GET /v1/editions/" .. id] = { 200, text }
        for _i, file in ipairs(F.photosOf(text)) do routes["GET /v1/editions/" .. id .. "/img/" .. file] = { 200, F.jpeg(file) } end
        return text
    end
    local function latest(id, when) routes["GET /v1/editions/latest"] = { 200, F.editionText(id, when) } end
    local function health(failure)
        routes["GET /v1/health"] = { 200, json.encode{ ok = true, latest = NEW2, running = false, last_failure = failure } }
    end
    F.onReader(OLD, made_old)
    F.settingsThere(true)
    F.network.connected = true

    -- The opening: the automatic check, the latest the reader's -------------------------------------
    latest(OLD, made_old)
    health(nil)
    local mark = #raw
    local screen = NewsScreen.open()
    pump()
    local lines = written(mark)
    check(kinds(lines) == "same end" and lines[1] == "same\t" .. OLD .. "\t\n" and lines[2] == "end\t\t\n",
        "the check: same: " .. kinds(lines))
    check(sent[#sent] == "GET /v1/health", "health asked before same")
    check(screen.edition.id == OLD and status(screen) == nil, "nothing said")
    print("check: ok")

    -- The latest downloaded --------------------------------------------------------------------------
    local text = serveEdition(NEW, made_new)
    latest(NEW, made_new)
    local photos = #F.photosOf(text)
    mark = #raw
    local sent_before = #sent
    byHand(screen, "download")
    pump()
    lines = written(mark)
    -- The example's photos are the same files in every edition: copied from the one on the reader
    for i = sent_before + 1, #sent do check(not sent[i]:find("/img/", 1, true), "no photo asked: " .. sent[i]) end
    check(#sent == sent_before + 1, "the edition alone asked: " .. (#sent - sent_before))
    check(lines[1] == "downloading\t" .. NEW .. "\t" .. made_new .. "\n", "downloading, its id and made: " .. lines[1])
    check(lines[2] == "progress\t1\t" .. photos .. "\n", "progress, done and total: " .. lines[2])
    check(lines[#lines - 1] == "fetched\t" .. NEW .. "\t\n" and lines[#lines] == "end\t\t\n", "fetched, then the end")
    check(#lines == photos + 3, "a progress a photo: " .. kinds(lines))
    check(screen.edition.id == NEW and screen.view.kind == "front" and status(screen) == nil,
        "committed and opened by itself: " .. tostring(screen.edition.id))
    check(screen.ids[1] == NEW and F.mode(F.DIR .. "/" .. NEW .. "/edizione.json") == "file", "on the reader")
    check(#screen.ids == 1 and F.mode(F.DIR .. "/" .. OLD) == nil, "the edition before taken away")
    local store = require("pockobook/newsstore").new{ dir = F.DIR }
    for _i, file in ipairs(F.photosOf(text)) do
        check(store:photo(NEW, file) == F.jpeg(file), "copied, byte for byte: " .. file)
    end
    print("download: ok")

    -- A refresh followed to its edition ------------------------------------------------------------
    local JOB = ("c3"):rep(16)
    routes["POST /v1/refresh"] = { 202, '{"job": "' .. JOB .. '"}' }
    local answers = {
        { 200, '{"state": "running", "kind": "manual", "phase": "write", "done": 3, "total": 10}' },
        { 200, '{"state": "done", "edition": "' .. NEW2 .. '", "changed": true}' },
    }
    local asked = 0
    routes["GET /v1/jobs/" .. JOB] = function()
        asked = math.min(asked + 1, #answers)
        return answers[asked][1], answers[asked][2]
    end
    serveEdition(NEW2, made_new2)
    mark = #raw
    byHand(screen, "refresh")
    pump()
    lines = written(mark)
    check(lines[1] == "job\t" .. JOB .. "\t\n", "job, its name: " .. lines[1])
    check(lines[2] == "tick\t\t\n" and lines[3] == "phase\twrite\t3|10\n", "a tick, then phase and done|total: " .. lines[3])
    check(lines[4] == "tick\t\t\n" and lines[5] == "downloading\t" .. NEW2 .. "\t" .. made_new2 .. "\n",
        "the job's edition downloaded: " .. kinds(lines))
    check(lines[#lines - 1] == "fetched\t" .. NEW2 .. "\t\n", "fetched")
    check(screen.edition.id == NEW2 and screen.view.kind == "front" and status(screen) == nil and state("job") == nil,
        "committed and opened, the job forgotten")
    check(#screen.ids == 1 and F.mode(F.DIR .. "/" .. NEW) == nil, "the edition before taken away")
    print("refresh: ok")

    -- Nothing new; the job's error; the server's -------------------------------------------------------
    answers = { { 200, '{"state": "done", "changed": false}' } }
    asked = 0
    mark = #raw
    byHand(screen, "refresh")
    pump()
    lines = written(mark)
    check(kinds(lines) == "job tick nothing end" and lines[3] == "nothing\t\t\n", "nothing: " .. kinds(lines))
    check(status(screen) == "Nessuna notizia nuova dall'ultima edizione", "its line: " .. tostring(status(screen)))
    tapStatus(screen)
    answers = { { 200, '{"state": "error", "error": "claude_limit", "detail": "limit at casa.example for ' .. F.TOKEN .. '"}' } }
    asked = 0
    mark = #raw
    byHand(screen, "refresh")
    pump()
    lines = written(mark)
    check(kinds(lines) == "job tick job_error end" and lines[3]:match("^job_error\tclaude_limit\t[^\t\n]+\n$"),
        "job_error, its name and detail: " .. kinds(lines))
    check(status(screen) == NewsClient.sentence("job", "claude_limit"), "its sentence: " .. tostring(status(screen)))
    tapStatus(screen)
    routes["GET /v1/editions/latest"] = { 500, '{"error": "failed"}' }
    mark = #raw
    byHand(screen, "download")
    pump()
    lines = written(mark)
    check(kinds(lines) == "error end" and lines[1] == "error\tserver_error\t500\n", "error, why and detail: " .. kinds(lines))
    check(status(screen) == NewsClient.sentence("server_error", "500"), "its sentence: " .. tostring(status(screen)))
    tapStatus(screen)
    print("errors: ok")

    -- The latest the reader has, with the server's last failure --------------------------------------
    latest(NEW2, made_new2)
    -- The refresh's error above, the server's last failure too (a few seconds earlier): the
    -- job_error's time kept, it isn't said again
    local said_at = state("failure_at")
    check(type(said_at) == "number" and said_at >= now, "the job's error shown: its time kept")
    health{ at = said_at - 3, kind = "manual", error = "claude_limit", detail = "Claude at casa.example " .. F.TOKEN }
    mark = #raw
    byHand(screen, "download")
    pump()
    check(kinds(written(mark)) == "failure same end" and status(screen) ~= NewsClient.sentence("job", "claude_limit"),
        "the refresh's own failure: not said twice: " .. tostring(status(screen)))
    tapStatus(screen)
    -- A later one: said
    local AT = said_at + 60
    health{ at = AT + 0.25, kind = "evening", error = "claude_limit", detail = "Claude at casa.example " .. F.TOKEN }
    mark = #raw
    byHand(screen, "download")
    pump()
    lines = written(mark)
    check(kinds(lines) == "failure same end" and lines[1] == "failure\tclaude_limit\t" .. AT .. "\n"
        and lines[2] == "same\t" .. NEW2 .. "\t\n", "failure, its name and its time, then same: " .. kinds(lines))
    check(status(screen) == NewsClient.sentence("job", "claude_limit"), "its sentence in place of already the latest: "
        .. tostring(status(screen)))
    tapStatus(screen)
    check(status(screen) == nil and state("failure_at") == AT, "tapped: gone, its time kept")
    mark = #raw
    byHand(screen, "download")
    pump()
    check(kinds(written(mark)) == "failure same end" and status(screen) ~= NewsClient.sentence("job", "claude_limit"),
        "the same failure again: not shown, already the latest: " .. tostring(status(screen)))
    tapStatus(screen)
    print("failure: ok")

    -- The articles saved from Safari: their pictures, then saved; committed, the index on them ------------
    local ID, PIC = "00000000a001", "00000000f001.jpg"
    routes["GET /v1/saved"] = { 200, F.savedText({ F.savedArticle(ID, now - 60, { PIC }) }, 1,
        { { id = "00000000a002", name = "ilsito.it" } }) }
    routes["GET /v1/saved/" .. ID .. "/img/" .. PIC] = { 200, F.jpeg(PIC) }
    mark = #raw
    byHand(screen, "add")
    pump()
    lines = written(mark)
    check(table.concat(lines) == "progress\t1\t1\nsaved\t\t\nend\t\t\n", "progress and saved: " .. kinds(lines))
    check(status(screen) == "1 articolo nuovo, 1 in preparazione · Non riuscito: ilsito.it", "its line: " .. tostring(status(screen)))
    check(screen.view.kind == "index" and screen.index.right.rows[1].article == ID and screen.saved:photo(PIC) == F.jpeg(PIC),
        "the index on it, its picture on the reader")
    tapStatus(screen)
    mark, sent_before = #raw, #sent
    byHand(screen, "add")
    pump()
    check(kinds(written(mark)) == "saved end" and #sent == sent_before + 1, "again: no picture asked")
    check(status(screen) == "Nessun articolo nuovo, 1 in preparazione", "the failed one said once: " .. tostring(status(screen)))
    tapStatus(screen)
    print("safari: ok")

    -- No listing: no line of it ever written, no job for it -------------------------------------------
    check(NewsNet.listing == nil and NewsScreen.openArchive == nil, "no listing, no archive")
    local KNOWN = { downloading = true, progress = true, phase = true, job = true, same = true, fetched = true,
                    nothing = true, job_error = true, error = true, failure = true, saved = true, tick = true, ["end"] = true }
    for _i, line in ipairs(raw) do
        local kind = line:match("^([^\t]*)")
        check(KNOWN[kind] and kind ~= "edition" and kind ~= "listed", "a kind of line written: " .. kind)
    end
    print("no listing: ok")

    -- Nothing secret anywhere --------------------------------------------------------------------------
    for _i, list in ipairs{ raw, F.said, F.logged } do
        for _j, line in ipairs(list) do
            local lower = line:lower()
            check(not line:find(F.TOKEN, 1, true) and not lower:find("casa.example", 1, true)
                and not lower:find("casaexample", 1, true), "nothing secret: " .. line)
        end
    end
    NewsScreen.close()
    print("secrets: ok")
end

local finished, err = xpcall(trial, debug.traceback)
check(finished, tostring(err))
cleanup()
check(not ran(os.execute("test -e " .. quote(ROOT))), "the trial's folder taken away")
print("ok")
