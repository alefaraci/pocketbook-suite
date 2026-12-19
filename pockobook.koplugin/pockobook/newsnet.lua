--[[--
PocKoBook: the News app's network, the one module of the app that sends anything. It sends
the requests newsclient.lua builds to the home server, from a child process of its own, so
that the screen never stops; downloads an edition and its photos into the store's download
folder (newsstore.lua), or the articles saved from Safari into theirs (newssaved.lua);
follows a job on the server; and tells the screen what happens in lines on a pipe.

Sending (NewsNet.send) is ReplayRun.send's way, the plugin's tried way on the reader:
socket.http with the connection replaytunnel.lua makes, directly at home and through
Tailscale's proxy away, the server's certificate checked on both. It fails closed: nothing is
sent unless the request is marked home = true, the tunnel says it checks certificates, and
it gave a connection; and a redirect is never followed (it would take the token wherever it
points). The request goes exactly as NewsClient built it: nothing here builds or edits an
address or a header. Each read waits TIMEOUT seconds (PHOTO_TIMEOUT for a photo,
HEALTH_TIMEOUT for health), and the whole answer must have come within TOTAL (PHOTO_TOTAL,
HEALTH_TOTAL: short, as a `same` waits for it), or it is no_answer: a server that
trickles bytes would otherwise hold a request, and a job's 40 minutes, for ever. A
handshake that only didn't end (LuaSec's timeout, wantread, wantwrite, closed, or the
connection gone) is no_answer too; any other TLS reason is the certificate's.

A job (fetch, refresh, check, saved) is a function for NewsNet.run, which runs it in a
child process (KOReader's runInSubProcess, as the probe tried it on the reader on
2026-12-16) and reads its pipe every POLL seconds from a scheduled function, without ever
waiting on it. In the child only: no drawing, no UIManager, no settings, nothing of the
parent's. A job's function refuses to run anywhere but there (it checks it was handed the
child's own emit). A child whose app is gone without stopping it (its pipe broken, or its
parent another process) ends at its next line, and one following a job says `tick` at each
question so that it has one every JOB_EVERY seconds. The token is in the child's requests
and nowhere else: whatever the child writes in the log (its own lines, and the tunnel's,
which names the server's host) and every field of every line it sends back goes through
NewsClient.scrub first, error texts of the socket, of TLS and of the tunnel among them.

The lines, `kind \t a \t b \n`: a field never holds a tab, a CR or an LF (they become
spaces), nor bytes that aren't UTF-8 ("?"), and a line is at most MAX_LINE bytes (a field cut
between characters). The parent's reader takes anything: a line in two reads, many in one, a
kind it doesn't know (dropped, one line in the log), a line with too few or too many fields
or with bytes that aren't UTF-8 (dropped), a line longer than MAX_LINE (dropped as it comes,
never kept growing), a child that dies without its final line, callbacks that raise (caught,
the reading goes on). For the screen (on_line(kind, a, b), a and b strings, "" when empty):

    downloading   id, made           the edition being downloaded, once, its folder begun and
                                     before its first photo (made: UTC seconds, as the
                                     edition has it), so that the progress can name it
    progress      done, total        the edition's photos dealt with so far (copied, downloaded
                                     or missing), of all of them
    photo_missing file, why          a photo the edition is kept without ("6ede8938e054.jpg";
                                     why: NewsClient.read's, too_big, no_answer, too_many)
    same          id                 the reader has the server's edition already, and it reads:
                                     the one it names as its newest (`have`), or for the
                                     latest any edition of the store's
    failure       name, at           the server's last failure (GET /v1/health: its error's
                                     name, as NewsClient.read checked it, or "failed"; at,
                                     UTC seconds, whole), said only by check and by fetch of
                                     "latest", only just before their `same`, only if the
                                     server has one; health that fails says nothing (a line
                                     in the log) and the `same` follows
    fetched       id                 the edition is whole in store:partial(id). The parent
                                     commits it (store:commit(store:partial(id))): the child
                                     never does, so that an edition shows only once the
                                     parent has read it back. On commit's not_renamed the
                                     caller must NOT discard: the folder is whole, and sweep
                                     finishes it at the next start. On any other refusal it
                                     discards it.
    saved         -                  the articles saved from Safari are whole in their folder:
                                     the parent commits them (saved:commit())
    job           name               the job asked for (32 hex): keep it, to follow it again
                                     with refresh(config, store, name) if the app is left
    phase         phase, "done|total"  the job's progress, said when it changes (either
                                     number may be missing: "|", "3|")
    nothing       -                  the job ended without a new edition
    job_error     name, detail       the job ended in error: NewsClient.sentence("job", name);
                                     detail (scrubbed) for the log only
    error         why, detail        the app's own reasons: NewsClient.read's, NewsEdition's,
                                     the store's, no_answer, too_big, certificate,
                                     tailscale_off, timeout, failed (no_answer also for a
                                     body past its deadline and a handshake that didn't
                                     end); NewsClient.sentence(why, detail)
    quiet         why, detail        check's end, for every failure (an error or a job's)

(`tick`, the child's keep-alive while it follows a job, is read and dropped: never given to
on_line, never logged.)

Then on_end(finished): true after the child's own final line, false if it died without it.
NewsNet.stop() ends the child and the reading at once, and then on_end is NOT called: the
caller stopped it and knows. A job ends with one of fetched, same, saved, nothing, job_error,
error or quiet, and a job's error has its own kind: the server's names for them
(no_token, timeout) are also the app's own reasons.

A download: the edition's JSON first (at most NewsEdition.MAX_BYTES; one whose id isn't the
one asked for, "latest" aside, is refused), then begin, then each photo, then edizione.json,
written LAST, so that a download stopped halfway never passes commit's check (sweep takes it
away). A photo another edition on the reader has (store:findPhoto: the edition open, while
the new one downloads beside it) is copied from there, read and written again (the volume is
FAT: no link), and nothing is asked of the server for it; a copy that fails, or that isn't a
JPEG within NewsClient.MAX_PHOTO (NewsClient.read's check of a photo), is asked of the server
as a new one. At most MAX_PHOTOS are asked of the server, the rest left out (too_many); the
copies aren't counted. Each photo asked is at most NewsClient.MAX_PHOTO, a JPEG. A photo not
answered is asked once more (each request with its own deadlines); one that still doesn't
come is left out: the edition is kept without it, and the JSON that is saved no longer names
it (written again from the edition as read, with that photo taken out: see withoutPhotos).
But the network gone is not one photo: certificate or tailscale_off, or two photos in a row
not answered (each asked twice), ends the download with error, its folder taken away. A
gateway's 502, 503 or 504 (the proxy is there, the service behind it isn't) is no answer too;
any other code is the server's answer for that photo alone. The child discards only its own
download, and only on an error; stopped, it leaves it for sweep.

The articles saved from Safari: their JSON (at most NewsSaved.MAX_BYTES), then the pictures
their folder doesn't have, `progress` counting these alone, with the rules of an edition's
photos but for MAX_PHOTOS (NewsSaved.read bounds them). Each goes in the folder as it comes
and stays there whatever happens after, so that a download ended halfway goes on from there.
The JSON is written last, without the pictures that didn't come (their blocks, or their
article's photo); they are asked again the next time.
]]

local logger = require("logger")
local NewsClient = require("pockobook/newsclient")
local NewsEdition = require("pockobook/newsedition")
local NewsSaved = require("pockobook/newssaved")
local NewsStore = require("pockobook/newsstore")

local NewsNet = {
    POLL = 0.3,               -- seconds between two looks at the child's pipe
    TIMEOUT = 20,             -- seconds a request's every read is given
    PHOTO_TIMEOUT = 30,       -- and a photo's
    TOTAL = 60,               -- seconds a request is given in all, from its start
    PHOTO_TOTAL = 120,        -- and a photo
    HEALTH_TIMEOUT = 10,      -- and health's, asked only before a `same`: never holding it long
    HEALTH_TOTAL = 15,
    JOB_EVERY = 5,            -- seconds between two questions about a job
    JOB_LIMIT = 40 * 60,      -- seconds a job is followed, at most
    MAX_PHOTOS = 200,         -- photos of an edition asked of the server, at most (copies aside)
    MAX_LINE = 512,           -- bytes of a line on the pipe, its newline included
    READ_MAX = 64 * 1024,     -- bytes read from the pipe at one look
}

local END = "end" -- the child's own final line, never a job's
local TICK = "tick" -- the child's keep-alive while it follows a job: read and dropped
local KINDS = {
    downloading = true, progress = true, photo_missing = true, same = true, fetched = true, job = true,
    phase = true, nothing = true, job_error = true, error = true, quiet = true, failure = true,
    saved = true,
}
local EDITION_FILE = NewsStore.EDITION_FILE

-- Sending ------------------------------------------------------------------------------------

-- What LuaSec says of a handshake that didn't end, rather than failed (ssl.so's own words,
-- and strerror's for a connection that went): the network, not the certificate
local TRANSIENT = { timeout = true, wantread = true, wantwrite = true, closed = true,
    ["Socket is not connected"] = true }

-- The reason for a request that got no answer, from what the connection said: a TLS reason
-- (the tunnel's "tls: ..." or "tls through tailscale: ...") is the certificate's unless it
-- is one of TRANSIENT, whole; anything unknown stays the certificate's, so that a download
-- ends rather than goes on
local function tlsReason(reason)
    if reason:sub(1, 3) ~= "tls" then return nil end
    local rest = reason:match("^tls through tailscale: (.*)$") or reason:match("^tls: (.*)$")
    if rest and TRANSIENT[rest] then return "no_answer" end
    return "certificate"
end

--- The HTTP code and the body of the answer to `request` (as NewsClient builds them), at
--- most `max_bytes` of it; or nil, why and a detail (the raw error text: scrub it). Each
--- read waits `timeout` seconds at most, and the whole answer must have come within
--- `total` (from the request's start, NewsNet.clock; TOTAL if not given): socketutil's
--- timeouts bound a read, not a body that trickles. why: bad_config (not a request of
--- NewsClient's shape), certificate (nothing sent: the certificate can't be checked, or
--- the tunnel gave no checked connection; or the handshake failed, see tlsReason),
--- too_big, tailscale_off (no answer, and the tunnel found neither the server nor
--- Tailscale's proxy), no_answer (past `total` too). In the child.
function NewsNet.send(request, timeout, max_bytes, total)
    if type(request) ~= "table" or request.home ~= true or type(request.url) ~= "string"
        or type(request.method) ~= "string" or request.body ~= nil then
        return nil, "bad_config"
    end
    local ReplayTunnel = require("pockobook/replaytunnel")
    local asked, checks = pcall(ReplayTunnel.checks)
    if not asked or checks ~= true then return nil, "certificate", not asked and tostring(checks) or nil end
    local made, create = pcall(ReplayTunnel.createFor, request, timeout)
    if not made then return nil, "certificate", tostring(create) end
    if type(create) ~= "function" then return nil, "certificate" end

    local socket = require("socket")
    local socketutil = require("socketutil")
    local http = require("socket.http")
    local parts, size, too_big, late = {}, 0, false, false
    local deadline = NewsNet.clock() + (total or NewsNet.TOTAL)
    local function sink(chunk)
        if chunk == nil then return 1 end -- the end
        if NewsNet.clock() > deadline then
            late = true
            return nil, "too slow"
        end
        size = size + #chunk
        if size > max_bytes then
            too_big = true
            return nil, "too big"
        end
        parts[#parts + 1] = chunk
        return 1
    end
    local headers = {}
    for name, value in pairs(request.headers or {}) do headers[name] = value end
    socketutil:set_timeout(timeout, timeout)
    local ok, code, answer_headers, status = pcall(function()
        -- Without its first result (the body, which goes to the sink)
        return socket.skip(1, http.request{
            url = request.url,
            method = request.method,
            headers = headers,
            sink = sink,
            create = create,
            redirect = false,
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, "no_answer", tostring(code) end
    if too_big then return nil, "too_big" end
    if late then return nil, "no_answer", "too slow" end
    if answer_headers == nil or type(code) ~= "number" then
        -- the way to the server is looked for again at the next request
        pcall(ReplayTunnel.failed, request.url)
        local reason = tostring(status or code)
        local tls = tlsReason(reason)
        if tls then return nil, tls, reason end
        local off_ok, off = pcall(ReplayTunnel.off)
        if off_ok and off then return nil, "tailscale_off", reason end
        return nil, "no_answer", reason
    end
    return code, table.concat(parts)
end

-- The pipe's lines ---------------------------------------------------------------------------

-- A field: text on one line, UTF-8
local function clean(v)
    if v == nil then return "" end
    v = tostring(v):gsub("[\t\r\n]", " ")
    if not NewsEdition.isUtf8(v) then v = v:gsub("[\128-\255]", "?") end
    return v
end

-- `s` in at most `n` bytes, cut where a character starts
local function cutTo(s, n)
    if #s <= n then return s end
    local stop = n + 1
    while stop > 1 and s:byte(stop) >= 0x80 and s:byte(stop) < 0xC0 do stop = stop - 1 end
    return s:sub(1, stop - 1)
end

-- The line for kind, a, b: within MAX_LINE, `a` kept before `b`
local function line(kind, a, b)
    kind = cutTo(clean(kind), 32)
    a, b = clean(a), clean(b)
    local room = NewsNet.MAX_LINE - #kind - 3 -- two tabs and the newline
    a = cutTo(a, room)
    b = cutTo(b, room - #a)
    return kind .. "\t" .. a .. "\t" .. b .. "\n"
end

-- The emits handed to a job in its child: a job's function runs only with one of them
local child_emits = setmetatable({}, { __mode = "k" })

-- Running a job ------------------------------------------------------------------------------

local current -- the job running: { pid, fd, on_line, on_end, poll, kept, skipping, ended, told }

--- Reads up to n bytes from the pipe, without waiting (n: what is there to read).
function NewsNet.readSome(fd, n)
    local ffi = require("ffi")
    require("ffi/posix_h")
    local buffer = ffi.new("char[?]", n)
    local got = tonumber(ffi.C.read(fd, buffer, n))
    return got and got > 0 and ffi.string(buffer, got) or ""
end

--- Closes our end of the pipe (never waiting, as readAllFromFD would for its other end).
function NewsNet.closeFd(fd)
    local ffi = require("ffi")
    require("ffi/posix_h")
    ffi.C.close(fd)
end

--- Kills the child itself: before it has made its own process group (the first thing it
--- does), terminateSubProcess's kill of the group reaches nothing.
function NewsNet.kill(pid)
    local ffi = require("ffi")
    require("ffi/posix_h")
    ffi.C.kill(pid, 9)
end

-- One line in the log per sort of oddity, per job
local function oddity(job, what, more)
    if job.told[what] then return end
    job.told[what] = true
    logger.warn("PocKoBook news: from the child process,", what, more)
end

local function deliver(job, text)
    if job.ended then return oddity(job, "a line after the last") end
    if text:find("\r", 1, true) or not NewsEdition.isUtf8(text) then return oddity(job, "a line not readable") end
    local kind, a, b = text:match("^([^\t]*)\t([^\t]*)\t([^\t]*)$")
    if not kind then return oddity(job, "a line without its three fields") end
    if kind == END then
        job.ended = true
        return
    end
    if kind == TICK then return end
    if not KINDS[kind] then return oddity(job, "a line of a kind not known") end
    local ok, err = pcall(job.on_line, kind, a, b)
    if not ok then oddity(job, "on_line failed:", tostring(err)) end
end

-- What was read from the pipe, cut into lines; a line too long is dropped as it comes
local function take(job, data)
    local from = 1
    while current == job do
        local stop = data:find("\n", from, true)
        if not stop then
            if job.skipping then return end
            local rest = data:sub(from)
            if #job.kept + #rest >= NewsNet.MAX_LINE then
                job.kept, job.skipping = "", true
                oddity(job, "a line too long")
            else
                job.kept = job.kept .. rest
            end
            return
        end
        if job.skipping then
            job.skipping = false
        else
            local text = job.kept .. data:sub(from, stop - 1)
            job.kept = ""
            if #text >= NewsNet.MAX_LINE then oddity(job, "a line too long") else deliver(job, text) end
        end
        from = stop + 1
    end
end

-- One read of what is there, if anything
local function readOnce(job, util)
    local size = util.getNonBlockingReadSize(job.fd)
    if not size or size <= 0 then return false end
    take(job, NewsNet.readSome(job.fd, math.min(size, NewsNet.READ_MAX)))
    return true
end

local function close(job)
    if job.closed then return end
    job.closed = true
    pcall(NewsNet.closeFd, job.fd)
end

-- The child killed, if it runs, and collected: no zombie is left
local function reap(job, util)
    if not util.isSubProcessDone(job.pid) then
        NewsNet.kill(job.pid)
        util.terminateSubProcess(job.pid) -- its group, as KOReader does
        util.isSubProcessDone(job.pid, true) -- dead at once: SIGKILL can't be caught
    end
end

-- The child is gone: what it left in the pipe read, and the caller told
local function finish(job, util)
    -- (the pipe of a dead child holds what fits in it: this ends)
    for _i = 1, 1024 do
        if current ~= job or not readOnce(job, util) then break end
    end
    if current ~= job then return end
    current = nil
    close(job)
    local ok, err = pcall(job.on_end, job.ended == true)
    if not ok then logger.warn("PocKoBook news: on_end failed:", tostring(err)) end
end

local function poll(job)
    local UIManager = require("ui/uimanager")
    local util = require("ffi/util")
    local ok, err = pcall(function()
        readOnce(job, util)
        if current ~= job then return end
        if util.isSubProcessDone(job.pid) then return finish(job, util) end
        UIManager:scheduleIn(NewsNet.POLL, job.poll)
    end)
    if ok or current ~= job then return end
    -- Something of the reading itself failed: the job ends, as a child that died would
    logger.warn("PocKoBook news: the child's pipe not read:", tostring(err))
    current = nil
    pcall(reap, job, util)
    close(job)
    local told, said = pcall(job.on_end, false)
    if not told then logger.warn("PocKoBook news: on_end failed:", tostring(said)) end
end

--- The pid of this process's parent, or nil where it can't be asked.
function NewsNet.parent()
    local ok, pid = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        return tonumber(ffi.C.getppid())
    end)
    if ok then return pid end
end

-- Raised in the child when no one reads it any more: the job ends there and then
local GONE = setmetatable({}, { __tostring = function() return "the app is gone" end })

-- In the child: the job, then the final line. A write that fails (the pipe's other end
-- closed: the app killed without stop) or a parent that isn't the one it started with (it
-- is then another's child) ends it at its next line: so a job left behind doesn't go on
-- asking the server, and the job following one says a `tick` at each question for that.
-- What a job raises is its own to tell (job below): nothing of it here, where it could hold
-- the token
local function child(task, util, fd)
    local parent = NewsNet.parent()
    local function write(kind, a, b)
        if parent ~= nil and NewsNet.parent() ~= parent then error(GONE, 0) end
        if not util.writeToFD(fd, line(kind, a, b), false) then error(GONE, 0) end
    end
    local function emit(kind, a, b)
        if kind ~= END then write(kind, a, b) end
    end
    child_emits[emit] = true
    local ok, err = pcall(task, emit)
    if ok then
        pcall(write, END)
    elseif err ~= GONE then
        pcall(logger.warn, "PocKoBook news: a job stopped in its child process")
    end
end

--- Starts task(emit) in a child process; on_line(kind, a, b) for each line it sends, then
--- on_end(finished) (see the top). True; or nil and "busy" (a job runs: one at a time),
--- "bad_task", "no_child" (the child didn't start; neither callback is called).
function NewsNet.run(task, on_line, on_end)
    if current then return nil, "busy" end
    if type(task) ~= "function" or type(on_line) ~= "function" or type(on_end) ~= "function" then
        return nil, "bad_task"
    end
    local util = require("ffi/util")
    local pid, fd = util.runInSubProcess(function(_pid, write_fd)
        child(task, util, write_fd)
    end, true)
    if not pid then
        logger.warn("PocKoBook news: no child process:", tostring(fd))
        return nil, "no_child"
    end
    local job = { pid = pid, fd = fd, on_line = on_line, on_end = on_end, kept = "", told = {} }
    job.poll = function() if current == job then poll(job) end end
    current = job
    require("ui/uimanager"):scheduleIn(NewsNet.POLL, job.poll)
    return true
end

--- Whether a job runs.
function NewsNet.busy()
    return current ~= nil
end

--- Stops the job, if one runs: the child killed and collected, its pipe closed, nothing
--- left scheduled; on_end is not called. For the app's closing and its going behind.
function NewsNet.stop()
    local job = current
    if not job then return end
    current = nil
    require("ui/uimanager"):unschedule(job.poll)
    local ok, err = pcall(reap, job, require("ffi/util"))
    if not ok then logger.warn("PocKoBook news: the child not stopped:", tostring(err)) end
    close(job)
end

-- In the child: the jobs' parts ---------------------------------------------------------------

-- The clock for a job's 40 minutes, in seconds: the monotonic one, which the wall clock's
-- jumps don't move
function NewsNet.clock()
    local ok, time = pcall(require, "ui/time")
    if ok and type(time) == "table" and time.monotonic then return time.to_s(time.monotonic()) end
    return os.time()
end

-- A wait that doesn't use the processor
function NewsNet.sleep(seconds)
    require("socket").sleep(seconds)
end

-- The log of this (child) process with the secrets taken out of every line: the tunnel's
-- names the server's host
local function scrubLog(config)
    for _i, level in ipairs{ "dbg", "info", "warn", "err" } do
        local was = logger[level]
        if type(was) == "function" then
            logger[level] = function(...)
                local args = { n = select("#", ...), ... }
                for i = 1, args.n do
                    local v = args[i]
                    if v ~= nil and type(v) ~= "number" and type(v) ~= "boolean" then
                        args[i] = NewsClient.scrub(config, tostring(v))
                    end
                end
                return was(unpack(args, 1, args.n))
            end
        end
    end
end

-- A job's body(say) for run: say(kind, a, b) sends a line with a and b scrubbed. quiet:
-- every failure as `quiet` (check)
local function job(config, body, quiet)
    return function(emit)
        if not child_emits[emit] then
            logger.warn("PocKoBook news: a network job asked outside its child process: nothing done")
            return
        end
        scrubLog(config)
        local function field(v)
            if v == nil then return "" end
            return NewsClient.scrub(config, tostring(v))
        end
        local function say(kind, a, b)
            if quiet and (kind == "error" or kind == "job_error") then kind = "quiet" end
            emit(kind, field(a), field(b))
        end
        local ok, err = pcall(body, say)
        if err == GONE then error(GONE, 0) end
        if not ok then
            logger.warn("PocKoBook news: the job failed:", NewsClient.scrub(config, tostring(err)))
            say("error", "failed")
        end
    end
end

-- The edition's photos, each once: the front page's first, then the themes' in their order
local function photoFiles(edition)
    local files, seen = {}, {}
    local function add(id)
        local article = id and edition.by_id[id]
        local file = article and article.photo and article.photo.file
        if file and not seen[file] then
            seen[file] = true
            files[#files + 1] = file
        end
    end
    add(edition.front.lead)
    for _i, id in ipairs(edition.front.secondary) do add(id) end
    for _i, id in ipairs(edition.front.briefs) do add(id) end
    for _i, page in ipairs(edition.pages) do
        for _j, id in ipairs(page.articles) do add(id) end
    end
    return files
end

-- JSON, written here for an edition as NewsEdition.read gives it: strings, whole numbers,
-- booleans, lists and objects, nothing else
local ESCAPE = { ['"'] = '\\"', ["\\"] = "\\\\" }
local function str(s)
    return '"' .. s:gsub('[%c"\\]', function(c) return ESCAPE[c] or string.format("\\u%04x", c:byte()) end) .. '"'
end
local function num(n) return string.format("%.0f", n) end -- whole, under 2^53: exact
local function list(items, each)
    local out = {}
    for i, item in ipairs(items) do out[i] = each(item) end
    return "[" .. table.concat(out, ",") .. "]"
end
-- An object of (name, written value) pairs; a nil value leaves its name out
local function members(...)
    local out = {}
    for i = 1, select("#", ...), 2 do
        local value = select(i + 1, ...)
        if value ~= nil then out[#out + 1] = str((select(i, ...))) .. ":" .. value end
    end
    return "{" .. table.concat(out, ",") .. "}"
end

local function articleJson(a, missing)
    local photo = a.photo and not missing[a.photo.file] and a.photo or nil
    return members(
        "id", str(a.id), "theme", str(a.theme), "title", str(a.title), "summary", str(a.summary),
        "paragraphs", list(a.paragraphs, str), "time", num(a.time),
        "new", tostring(a.new), "written", tostring(a.written),
        "sources", list(a.sources, function(s) return members("outlet", str(s.outlet), "title", str(s.title)) end),
        "photo", photo and members("file", str(photo.file), "w", num(photo.w), "h", num(photo.h),
            "caption", photo.caption and str(photo.caption), "credit", str(photo.credit)))
end

-- The edition's JSON without the photos in `missing` (file -> true), written from the
-- edition as NewsEdition.read gave it (what the server sent besides, which the app doesn't
-- read, is left out), and read back: it must be the same edition, same id and articles,
-- naming none of those photos. The text, or nil.
local function withoutPhotos(edition, missing)
    local articles = {}
    for _i, page in ipairs(edition.pages) do
        for _j, id in ipairs(page.articles) do articles[#articles + 1] = articleJson(edition.by_id[id], missing) end
    end
    local front = edition.front
    local text = members(
        "v", "1", "id", str(edition.id), "made", num(edition.made), "kind", str(edition.kind),
        "themes", list(edition.themes, function(t) return members("id", str(t.id), "name", str(t.name)) end),
        "articles", "[" .. table.concat(articles, ",") .. "]",
        "pages", list(edition.pages, function(p) return members("theme", str(p.theme), "articles", list(p.articles, str)) end),
        "front", members("lead", front.lead and str(front.lead) or "null",
            "secondary", list(front.secondary, str), "briefs", list(front.briefs, str)))
    local again = NewsEdition.read(text)
    if not again or again.id ~= edition.id or again.count ~= edition.count then return nil end
    for id, article in pairs(edition.by_id) do
        local other = again.by_id[id]
        if not other or other.title ~= article.title then return nil end
        local kept = article.photo and not missing[article.photo.file]
        if (other.photo ~= nil) ~= (kept and true or false) then return nil end
    end
    return text
end

-- The photo `file` copied into the download's folder from another edition on the reader
-- (store:findPhoto, never the one downloaded): read whole and written again, only if it is a
-- photo as one from the server would be read (NewsClient.read's check: a JPEG, within its cap).
-- True if it was; never raises
local function copy(store, tmp, edition_id, file)
    local ok, copied = pcall(function()
        local path = store:findPhoto(file, edition_id)
        local source = path and io.open(path, "rb")
        if not source then return false end
        local bytes = source:read(NewsClient.MAX_PHOTO + 1)
        source:close()
        if not NewsClient.read("photo", 200, bytes) then return false end
        return store:put(tmp, file, bytes) == true
    end)
    return ok and copied == true
end

-- The collection's JSON, as the server has it, from the one NewsSaved.read gave, without the
-- pictures in `missing` (file -> true)
local function savedJson(collection, missing)
    local function picture(p, ...)
        return members("file", str(p.file), "w", num(p.w), "h", num(p.h), ...)
    end
    return members("version", "1", "pending", num(collection.pending),
        "failed", list(collection.failed, function(f) return members("id", str(f.id), "name", str(f.name)) end),
        "articles", list(collection.articles, function(a)
            local blocks = {}
            for _i, b in ipairs(a.blocks) do
                if not b.file then
                    blocks[#blocks + 1] = members("kind", str(b.kind), "text", str(b.text))
                elseif not missing[b.file] then
                    blocks[#blocks + 1] = picture(b, "kind", str(b.kind), "caption", b.caption and str(b.caption))
                end
            end
            return members("id", str(a.id), "saved", num(a.time), "title", str(a.title),
                "outlet", a.outlet and str(a.outlet),
                "photo", a.photo and not missing[a.photo.file] and picture(a.photo) or nil,
                "blocks", "[" .. table.concat(blocks, ",") .. "]")
        end))
end

-- The proxy's codes for a service that isn't there
local AWAY = { [502] = true, [503] = true, [504] = true }

-- The photo `request` is for (or nil and why) asked of the server, and asked once more if it
-- isn't answered. Whether the server answered, then its bytes, or nil, why and a detail
local function ask(request, why)
    if not request then return false, nil, why end
    local code, body, detail
    for _try = 1, 2 do
        code, body, detail = NewsNet.send(request, NewsNet.PHOTO_TIMEOUT, NewsClient.MAX_PHOTO, NewsNet.PHOTO_TOTAL)
        if AWAY[code] then code, body, detail = nil, "no_answer", code end
        if code or body ~= "no_answer" then break end
    end
    if not code then return false, nil, body, detail end
    return true, NewsClient.read("photo", code, body)
end

-- Each photo of `files` into its folder: copied from the reader if it has it (o.copy(file),
-- if given), else asked of the server (o.request(file); at most o.most, if given) and written
-- (o.put(file, bytes)). The photos left out (file -> true), or nil, why and a detail when the
-- download can't go on: the network gone, or the folder not written
local function takePhotos(say, files, o)
    local missing = {}
    local asked = 0 -- photos asked of the server
    local silent = 0 -- photos in a row with no answer, each asked twice
    for i, file in ipairs(files) do
        if not (o.copy and o.copy(file)) then
            local bytes, why, detail
            if o.most and asked >= o.most then
                why = "too_many"
            else
                asked = asked + 1
                local answered
                answered, bytes, why, detail = ask(o.request(file))
                if answered then
                    silent = 0
                elseif why == "certificate" or why == "tailscale_off" then
                    return nil, why, detail
                elseif why == "no_answer" then
                    silent = silent + 1
                    if silent >= 2 then return nil, why, detail end
                end
            end
            if bytes then
                local put, put_why = o.put(file, bytes)
                if not put then return nil, put_why end
            else
                missing[file] = true
                say("photo_missing", file, why or "bad_answer")
            end
        end
        say("progress", i, #files)
    end
    return missing
end

-- Whether the reader has the edition `edition_id` already, read whole: the one it names as
-- its newest (`have`), or for the latest any it has (the server's latest may be older than
-- the reader's newest). Read, not only named: one that doesn't read is downloaded again
local function onReader(store, edition_id, id, have)
    return (edition_id == have or id == "latest") and store:load(edition_id) ~= nil
end

-- The server's last failure (GET /v1/health), said as `failure` with its error's name and
-- its time, as NewsClient.read checked them: before a `same` of the latest (check, fetch
-- "latest"). None on the server: nothing said. Health not answered, not read, or anything
-- raised: nothing said, one line in the log (scrubbed); the `same` follows all the same
local function lastFailure(say, config)
    local ok, err = pcall(function()
        local request, why, detail = NewsClient.health(config)
        if not request then return logger.warn("PocKoBook news: health not read:", why) end
        local code, body
        code, body, detail = NewsNet.send(request, NewsNet.HEALTH_TIMEOUT, NewsClient.MAX_ANSWER, NewsNet.HEALTH_TOTAL)
        if not code then why = body end
        local health
        if code then health, why, detail = NewsClient.read("health", code, body) end
        if not health then
            return logger.warn("PocKoBook news: health not read:", NewsClient.scrub(config, tostring(why)),
                NewsClient.scrub(config, tostring(detail or "")))
        end
        local failure = health.last_failure
        if failure then say("failure", failure.error or "failed", failure.at) end
    end)
    if err == GONE then error(GONE, 0) end
    if not ok then logger.warn("PocKoBook news: health not read:", NewsClient.scrub(config, tostring(err))) end
end

-- The edition `id` ("latest" or a name) into the store's download folder, unless the reader
-- has it already (`same`; for the latest asked by the paths, `health`: the server's last
-- failure said first)
local function download(say, config, store, id, have, health)
    local request, why, detail = NewsClient.edition(config, id)
    if not request then return say("error", why) end
    local code, body
    code, body, detail = NewsNet.send(request, NewsNet.TIMEOUT, NewsEdition.MAX_BYTES, NewsNet.TOTAL)
    if not code then return say("error", body, detail) end
    local edition
    edition, why, detail = NewsClient.read("edition", code, body)
    if not edition then return say("error", why, detail) end
    if id ~= "latest" and edition.id ~= id then return say("error", "bad_answer", "wrong_id") end
    if onReader(store, edition.id, id, have) then
        if health then lastFailure(say, config) end
        return say("same", edition.id)
    end
    local tmp
    tmp, why = store:begin(edition.id)
    if not tmp then return say("error", why) end
    say("downloading", edition.id, edition.made)
    local missing
    missing, why, detail = takePhotos(say, photoFiles(edition), {
        most = NewsNet.MAX_PHOTOS,
        copy = function(file) return copy(store, tmp, edition.id, file) end,
        request = function(file) return NewsClient.photo(config, edition.id, file) end,
        put = function(file, bytes) return store:put(tmp, file, bytes) end,
    })
    if not missing then
        store:discard(tmp)
        return say("error", why, detail)
    end
    local text = body
    if next(missing) then
        text = withoutPhotos(edition, missing)
        if not text then
            store:discard(tmp)
            return say("error", "bad_shape")
        end
    end
    -- Last: until it is there, the folder never passes commit's check
    local put
    put, why = store:put(tmp, EDITION_FILE, text)
    if not put then
        store:discard(tmp)
        return say("error", why)
    end
    say("fetched", edition.id)
end

-- The jobs ----------------------------------------------------------------------------------

--- A job: the edition `id` ("latest" or a name) downloaded into store:partial(<its id>),
--- unless the reader has it (then `same`: see the top; for the latest, the server's last
--- failure first, `failure`, if it has one). Ends with fetched, same or error.
function NewsNet.fetch(config, store, id, have)
    return job(config, function(say) download(say, config, store, id, have, id == "latest") end)
end

--- A job: as fetch("latest", have), but every failure ends with `quiet`.
function NewsNet.check(config, store, have)
    return job(config, function(say) download(say, config, store, "latest", have, true) end, true)
end

--- A job: the articles saved from Safari into `saved` (a NewsSaved), for the parent to commit.
--- Ends with saved or error.
function NewsNet.saved(config, saved)
    return job(config, function(say)
        local request, why, detail = NewsClient.saved(config)
        if not request then return say("error", why) end
        local code, body
        code, body, detail = NewsNet.send(request, NewsNet.TIMEOUT, NewsSaved.MAX_BYTES, NewsNet.TOTAL)
        if not code then return say("error", body, detail) end
        local collection
        collection, why, detail = NewsClient.read("saved", code, body)
        if not collection then return say("error", why, detail) end
        local files, article_of = {}, {} -- the pictures to ask, and an article each is in
        for _i, p in ipairs(NewsSaved.pictures(collection)) do
            if not article_of[p.file] and not saved:hasPhoto(p.file) then
                files[#files + 1], article_of[p.file] = p.file, p.article
            end
        end
        local missing
        missing, why, detail = takePhotos(say, files, {
            request = function(file) return NewsClient.savedPhoto(config, article_of[file], file) end,
            put = function(file, bytes) return saved:put(file, bytes) end,
        })
        if not missing then return say("error", why, detail) end
        local put
        put, why = saved:putNew(savedJson(collection, missing))
        if not put then return say("error", why) end
        say("saved")
    end)
end

-- The job `name` followed every JOB_EVERY seconds, for JOB_LIMIT at most
local function follow(say, config, store, name, have)
    local deadline = NewsNet.clock() + NewsNet.JOB_LIMIT
    local said
    while true do
        say(TICK) -- so that a child left behind ends here (child, above)
        local request, why, detail = NewsClient.job(config, name)
        if not request then return say("error", why) end
        local code, body
        code, body, detail = NewsNet.send(request, NewsNet.TIMEOUT, NewsClient.MAX_ANSWER, NewsNet.TOTAL)
        if not code then return say("error", body, detail) end
        local state
        state, why, detail = NewsClient.read("job", code, body)
        -- The server doesn't know the job any more (restarted): its latest edition
        if not state and why == "not_found" then return download(say, config, store, "latest", have) end
        if not state then return say("error", why, detail) end
        if state.state == "done" then
            if state.changed == false then return say("nothing") end
            return download(say, config, store, state.edition or "latest", have)
        end
        if state.state == "error" then return say("job_error", state.error or "failed", state.detail) end
        local phase = state.phase or state.state
        local count = (state.done or "") .. "|" .. (state.total or "")
        if phase .. "\t" .. count ~= said then
            said = phase .. "\t" .. count
            say("phase", phase, count)
        end
        if NewsNet.clock() >= deadline then return say("error", "timeout") end
        NewsNet.sleep(NewsNet.JOB_EVERY)
    end
end

--- A job: without `job`, the server asked to make an edition now (`job`, its name); then
--- the job followed (`phase`) until it ends: nothing new (`nothing`), an edition (downloaded
--- as fetch does, `same` if the reader has it), an error (`job_error`), or the job forgotten by
--- the server (404: its latest edition downloaded). After JOB_LIMIT, error timeout.
function NewsNet.refresh(config, store, name, have)
    return job(config, function(say)
        if name == nil then
            local request, why, detail = NewsClient.refresh(config)
            if not request then return say("error", why) end
            local code, body
            code, body, detail = NewsNet.send(request, NewsNet.TIMEOUT, NewsClient.MAX_ANSWER, NewsNet.TOTAL)
            if not code then return say("error", body, detail) end
            name, why, detail = NewsClient.read("refresh", code, body)
            if not name then return say("error", why, detail) end
            say("job", name)
        end
        follow(say, config, store, name, have)
    end)
end

return NewsNet
