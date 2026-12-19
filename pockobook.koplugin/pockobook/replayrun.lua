--[[--
PocKoBook: the replay's creation job, what runs when the screen's button
(Create, Update, Try again) is tapped: replay.lua's on_create.

ReplayRun.start(screen), in order:
1. The settings (ReplayAI.config) and, for a direct request (the direct modes, or the server
   mode's fallback), the instructions (ReplayPrompt.load); without them the screen says so,
   and nothing goes on.
2. The position, taken now: the snapshot is saved at this position and never at one read
   after the answer, and the text is read up to it. In the server mode, the book's
   fingerprint (ReplayServer.bookId; without one, the error no_book_id and nothing goes).
3. Asked once per host, in the firmware's own question: the text read goes to that host.
4. The network (NetworkMgr:runWhenConnected). KOReader doesn't tell when the user refuses to
   turn it on: then the callback never comes and nothing changes.
5. The screen says it is working, and the rest runs in a subprocess (Trapper), so the
   reader isn't stuck for the minutes it can take. It goes on whatever is tapped, and with
   the screen closed too (the user, 2026-12-19; until then a tap anywhere gave it up, and
   so did closing the screen): only the screen's button, Cancel replay creation, gives it
   up (ReplayRun.abandon). The subprocess first takes the book's cache file for its own
   (ReplayRun.isolate), since the book is read in KOReader meanwhile:
   - The text read since the last snapshot (ReplayText.read, up to the position of 2). Not
     in KOReader's own process (the user, 2026-12-18): KOReader's text extraction took 52 s
     there for 172,000 bytes (0.65 s for 14,000; 0.34 s for a whole book on 2026-12-10), and
     while it ran nothing answered, nor went KOReader's Wi-Fi pings, so the firmware turned
     the Wi-Fi off. The first replay under ReplayText.MIN_CHARS: nothing is sent, the error
     too_little. An update sends any new text; with none (or only blanks), it just goes
     back to what was. These are known only now, after the consent and the network.
   - The cut and what of the book the text covers.
   - The request. Direct modes: the instructions and the request; only the book's text, the
     language and, for an update, the replay so far go in it: never the title, the author or
     the file's name. Server mode: the body for the local server (ReplayServer.body): the
     fingerprint, the title and author, the position, the text, the language and, for an
     update, the replay so far (recap and X-Ray only); then ReplayServer.exchange (the job,
     then its state every few seconds, each call with its own timeout, all of it bounded).
   - An answer (200): the mentions (replaymentions.lua) counted over the whole text from the
     book's start to the position: at a first replay it is the text read already, at an
     update it is read here.
   What comes back to KOReader: the code and the body, and { truncated, mentions, read }
   (read only when there was no answer and a fallback may take the text over).
6. Back: given up, or the book closed or changed, nothing is shown nor saved. No answer:
   in the server mode with a fallback, the question whether to ask the fallback's host
   instead (yes: 3 to 6 again for the direct request, with the fallback's consent and
   timeout, and the text read already; no: what was before); otherwise the error
   no_network. An answer is read (ReplayAI.parse, or ReplayServer.parse for the
   server's): one that isn't the expected one leaves the error, with the snapshots as they
   were; a good one is merged with the snapshot of before (an update) and saved, with the
   mode that made it ("server", or the direct mode and its model) and the mentions.

With the screen closed meanwhile (its free() calls screen.detach) the run goes on for the
book: a good answer is saved all the same, and the screen opened next shows it; an error
(or no answer: the fallback isn't asked about with no screen to ask on) is kept for that
screen, which shows it with Try again. A screen opened while the run is still going takes
it over (ReplayRun.attach, from Replay:new): it says it is working, and gets the answer.

ReplayRun.abandon() gives up the wait: the screen's button, the plugin's onSuspend when
KOReader goes behind, its onCloseDocument, and start() for a run left by another book.

ReplayRun.send is the one function that touches the network, and runs in the subprocess;
it keeps at most MAX_ANSWER bytes of an answer. The key and the server's token are only in
a request's header, and are taken out of whatever is shown or logged.
]]

local DataStorage = require("datastorage")
local NetworkMgr = require("ui/network/manager")
local T = require("ffi/util").template
local Trapper = require("ui/trapper")
local logger = require("logger")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local ReplayAI = require("pockobook/replayai")
local ReplayPrompt = require("pockobook/replayprompt")
local ReplayResult = require("pockobook/replayresult")
local ReplayServer = require("pockobook/replayserver")
local ReplaySettings = require("pockobook/replaysettings")
local ReplayStore = require("pockobook/replaystore")
local ReplayMentions = require("pockobook/replaymentions")
local ReplayText = require("pockobook/replaytext")
local PbMessage = require("pockobook/pbmessage")

local ReplayRun = {}

--- The most of an answer kept: past it the answer is given up, so a hostile one can't
--- exhaust the reader's memory.
ReplayRun.MAX_ANSWER = 4 * 1024 * 1024

local MAX_SHOWN = 320 -- bytes of a message shown or logged

-- The run that waits for an answer, if any: { screen (nil while none is open), trap }
local waiting
-- What a run that ended with no screen open left to say: { document, message, detail }
local left

--- The most of a cache file copied for the subprocess, in bytes: a larger one it only reads
ReplayRun.MAX_COPY = 16 * 1024 * 1024

--- The HTTP code and the body of the answer to request ({ method, url, headers, body?,
--- home? }: POST unless said, no body for a GET; home marks a request for the local server,
--- which may go through Tailscale), or nil and why ("too big" past MAX_ANSWER). The
--- one place that goes on the network; it runs in a subprocess, so what it returns is plain:
--- a number and a string.
function ReplayRun.send(request, timeout)
    local socket = require("socket")
    local socketutil = require("socketutil")
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local headers = {}
    for name, value in pairs(request.headers or {}) do headers[name] = value end
    local source
    if request.body then
        headers["Content-Length"] = tostring(#request.body)
        source = ltn12.source.string(request.body)
    end
    local parts, size, too_big = {}, 0, false
    local function sink(chunk)
        if chunk == nil then return 1 end -- the end
        size = size + #chunk
        if size > ReplayRun.MAX_ANSWER then
            too_big = true
            return nil, "too big"
        end
        parts[#parts + 1] = chunk
        return 1
    end
    -- A request for the local server that can only get there through Tailscale is given
    -- the connection that goes through its proxy (replaytunnel.lua); every other, and that
    -- one at home, the connection socket.http makes itself
    local ReplayTunnel = require("pockobook/replaytunnel")
    local tunnelled, create = pcall(ReplayTunnel.createFor, request, timeout)
    if not tunnelled then create = nil end
    socketutil:set_timeout(timeout, timeout)
    -- Without its first result (the body, which goes to the sink)
    local code, answer_headers, status = socket.skip(1, http.request{
        url = request.url,
        method = request.method or "POST",
        headers = headers,
        source = source,
        sink = sink,
        create = create,
    })
    socketutil:reset_timeout()
    if too_big then return nil, "too big" end
    if answer_headers == nil then
        -- the way to the local server is looked for again at the next request
        if request.home then pcall(ReplayTunnel.failed, request.url) end
        return nil, "no answer (" .. tostring(status or code) .. ")"
    end
    return code, table.concat(parts)
end

-- A task for the subprocess: fn's code and body, with what it throws turned into "nothing
-- and why"
local function guarded(fn, ...)
    local ok, code, body = pcall(fn, ...)
    if not ok then return nil, tostring(code) end
    return code, body
end

-- A subprocess's whole task, with what it throws (reading, building the request) turned
-- into "nothing and why" too, as guarded does for the network alone
local function safely(fn)
    return function()
        local results = { pcall(fn) }
        if not results[1] then return nil, tostring(results[2]) end
        return unpack(results, 2, table.maxn(results))
    end
end

-- The system's calls isolate() and the log need, or nil where there are none (a test on a
-- system without them)
local function system()
    local ok, sys = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        local lfs = require("libs/libkoreader-lfs")
        local C = ffi.C
        local sys = {}
        function sys.pid() return tonumber(C.getpid()) end
        -- the files this process has open, by their numbers (not its three streams)
        function sys.files()
            local fds = {}
            for name in lfs.dir("/proc/self/fd") do
                local fd = tonumber(name)
                if fd and fd > 2 then fds[#fds + 1] = fd end
            end
            return fds
        end
        function sys.target(fd) return lfs.symlinkattributes("/proc/self/fd/" .. fd, "target") end
        -- fd made this process's own: a copy of the file in memory (/tmp) it may write to
        -- as well, or, too large for one or with no room, the file itself to read only.
        -- At the place fd was at. "copy", "read-only", or nil
        function sys.own(fd, path)
            local at = tonumber(C.lseek(fd, 0, 1)) -- SEEK_CUR: asked, not moved
            local new, how = -1, nil
            local size = lfs.attributes(path, "size")
            if size and size <= ReplayRun.MAX_COPY then
                local copy = "/tmp/pockobook-replay-" .. sys.pid() .. "-" .. fd
                local from, to = io.open(path, "rb"), io.open(copy, "wb")
                local written = false
                if from and to then
                    local data = from:read("*a")
                    written = data ~= nil and to:write(data) ~= nil
                end
                if from then from:close() end
                if to then written = to:close() and written end
                if written then
                    new, how = C.open(copy, 2), "copy" -- O_RDWR
                end
                -- (gone from /tmp at once; the room is given back when the subprocess ends)
                os.remove(copy)
            end
            if new < 0 then new, how = C.open(path, 0), "read-only" end -- O_RDONLY
            if new < 0 then return nil end
            if at and at >= 0 then C.lseek(new, at, 0) end -- SEEK_SET
            local ok = C.dup2(new, fd) == fd
            C.close(new)
            return ok and how or nil
        end
        return sys
    end)
    return ok and sys or nil
end
ReplayRun.system = system -- (for the test of sys.own on real files)

--- In the subprocess: the book's cache file (KOReader's engine keeps the book's text in
--- cache/cr3cache/*.cr3, read a piece at a time as it is needed) is taken for this process
--- alone. A subprocess shares with KOReader each open file and the place it is read at:
--- with the book read in KOReader while the text is read here, each would move the other's
--- place, and KOReader could read, or at the book's closing write, at the wrong one. sys:
--- the system's calls (system(); a test gives its own). Returns how many files were made
--- its own, and how the last one was ("copy" or "read-only").
function ReplayRun.isolate(sys)
    local count, how = 0, nil
    for _i, fd in ipairs(sys.files()) do
        local path = sys.target(fd)
        if type(path) == "string" and path:find("/cr3cache/[^/]+%.cr3$") then
            local made = sys.own(fd, path)
            if made then count, how = count + 1, made end
        end
    end
    return count, how
end

-- For the log: what this process used so far, { cpu = seconds, read = , written = bytes
-- from and to storage }, or nil where the system doesn't say (/proc)
local function usage()
    local ok, used = pcall(function()
        local stat = assert(io.open("/proc/self/stat")):read("*a")
        -- after the command's name: state, then 10 fields, then the user and system ticks
        local fields = {}
        for field in stat:match("%)%s+(.*)$"):gmatch("%S+") do fields[#fields + 1] = field end
        local used = { cpu = (tonumber(fields[12]) + tonumber(fields[13])) / 100, read = 0, written = 0 }
        local io_file = io.open("/proc/self/io")
        if io_file then
            local text = io_file:read("*a")
            io_file:close()
            used.read = tonumber(text:match("\nread_bytes:%s*(%d+)")) or 0
            used.written = tonumber(text:match("\nwrite_bytes:%s*(%d+)")) or 0
        end
        return used
    end)
    return ok and used or nil
end

-- What a message might echo and must never show: the key, the server's token, the
-- fallback's key
local function secretsOf(config)
    local list = {}
    local function add(secret)
        if type(secret) == "string" and secret ~= "" then list[#list + 1] = secret end
    end
    add(config.key)
    add(config.token)
    if config.fallback then add(config.fallback.key) end
    return list
end

-- The text without the secrets, if a message echoed them, and not too long to show (cut
-- between characters)
local function scrub(secrets, text)
    if type(text) ~= "string" then return end
    for _i, secret in ipairs(secrets) do
        local at = text:find(secret, 1, true)
        while at do
            text = text:sub(1, at - 1) .. "…" .. text:sub(at + #secret)
            at = text:find(secret, at + 1, true)
        end
    end
    if #text > MAX_SHOWN then
        local cut = MAX_SHOWN
        while cut > 0 and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xC0 do cut = cut - 1 end
        text = text:sub(1, cut) .. "…"
    end
    return text
end

--- Whether a request is being waited for.
function ReplayRun.isWaiting() return waiting ~= nil end

--- Gives up the wait for an answer, if there is one: what is waited on goes back to what
--- it was. For the screen's button, for KOReader going behind and for the book's closing.
--- Whether there was one.
function ReplayRun.abandon()
    local run = waiting
    waiting = nil
    if run and run.trap and run.trap.dismiss_callback then run.trap.dismiss_callback() end
    return run ~= nil
end

-- The run is this screen's from now on; closed, the screen lets go of it and the run goes
-- on for the book
local function adopt(run, screen)
    run.screen = screen
    screen.run = run
    screen.detach = function()
        screen.run = nil
        if run.screen == screen then run.screen = nil end
    end
end

--- A screen just made (Replay:new), before it is drawn: the run still going for its book is
--- its own from now on (it says it is working, and gets the answer); or it says what a run
--- that ended with no screen open left to say.
function ReplayRun.attach(screen)
    local ui = screen.ui
    local run = waiting
    if run and run.ui == ui and run.document == ui.document then
        adopt(run, screen)
        screen.working, screen.error = run.asking or "", nil
        return
    end
    if left and left.document == ui.document then
        screen.error = { message = left.message, detail = left.detail }
    end
    left = nil
end

-- The run's screen shows what the saved snapshots say now, if one is open
local function settle(run)
    if run.screen then run.screen:setDone() end
end

-- The run ended in an error: on its screen, or kept for the next one of its book
local function fail(run, message, detail)
    if run.screen then return run.screen:setError(message, detail) end
    left = { document = run.document, message = message, detail = detail }
end

-- What of the book the text covers, in percent: it ends at the reading position and, when
-- it was cut, starts later than where it was read from, in proportion
local function covers(position, from_percent, read, kept)
    local from = from_percent or 0
    return { from = from + (position.percent - from) * (1 - #kept / #read), to = position.percent }
end

-- Whether this run is still the one the screen wants: its screen is open, the book is the
-- same, and no later tap or close has taken its place
local function current(run)
    local screen = run.screen
    return screen ~= nil and screen.run == run and not screen.closed and run.ui.document == run.document
end

local launch -- the consent, the network and the wait, for a run (below)

-- The local server didn't answer: whether to ask the fallback's host instead. The screen
-- shows what was before while the question is up.
local function askFallback(run)
    local screen, fallback = run.screen, run.fallback
    screen:setDone()
    PbMessage.question{
        -- Away from home with Tailscale off, said: its app is where it is turned on
        text = T(require("pockobook/replaytunnel").off() and _("The local server isn't responding and Tailscale is off. Ask %1 instead?")
            or _("The local server isn't responding. Ask %1 instead?"), fallback.service),
        on_yes = function()
            if not current(run) then return end
            fallback.screen = run.screen -- (the one open now, if another was when it started)
            launch(fallback)
        end,
        on_no = function()
            if current(run) then screen:setDone() end
        end,
    }
end

-- The answer's coming back, or the wait given up. run: what start took before the request;
-- extra: what the subprocess read and counted ({ truncated, mentions, read }, see the top).
local function process(run, completed, code, body, extra)
    local ui, config = run.ui, run.config
    if waiting == run then waiting = nil end
    -- Given up: what was before
    if not completed then return settle(run) end
    -- The book closed or another opened: what comes isn't this book's
    if ui.document ~= run.document then return end
    if type(extra) ~= "table" then extra = {} end
    -- Nothing sent, for the text read: none new at an update (what was before), too little
    if code == false then
        if body == "nothing_new" then return settle(run) end
        return fail(run, "too_little")
    end
    if type(code) ~= "number" then
        -- (with why, for the log alone: away from home it tells the tunnel's failures apart)
        logger.warn("pockobook: replay request got no answer:", scrub(run.secrets, tostring(body)))
        -- (the fallback is asked about on the screen: with none open, the error is kept)
        if run.fallback and run.screen then
            -- the text read goes over to the fallback, not read again
            if type(extra.read) == "string" then run.fallback.read = extra.read end
            return askFallback(run)
        end
        return fail(run, "no_network", scrub(run.secrets, body))
    end
    local result, message, detail
    if config.mode == "server" then
        result, message, detail = ReplayServer.parse(code, body)
    else
        result, message, detail = ReplayAI.parse(config, code, body)
    end
    detail = scrub(run.secrets, detail)
    if not result then
        -- Only bad_answer's detail goes in the log: a validate reason, ours or (server mode)
        -- the server's. The others' is the service's text, or the server's own word (a
        -- refused field, a job's error): shown on the screen, scrubbed above, never logged
        logger.warn("pockobook: replay answer not used:", message, message == "bad_answer" and detail or nil)
        return fail(run, message, detail)
    end
    if run.previous then result = ReplayResult.merge(run.previous, result) end
    -- How often the text names each character and place, from the book's start to the
    -- replay's point, as the subprocess counted them. If the text couldn't be read, the
    -- replay is saved without them
    local mentions = type(extra.mentions) == "table" and extra.mentions or nil
    -- Made again from the start: the replays of before go, now that there is one to put
    -- in their place
    if run.replace then pcall(ReplayStore.clear, ui) end
    -- (in the server mode the model is the one its Claude Code was asked to use)
    local ok, err = pcall(ReplayStore.add, ui, result, run.position, {
        mode = config.mode, model = config.model, language = config.language or run.language_hint,
        truncated = extra.truncated == true, mentions = mentions,
    })
    if not ok then
        logger.warn("pockobook: replay not saved:", scrub(run.secrets, tostring(err)))
        return fail(run, "save_failed")
    end
    settle(run)
end

-- process, guarded: anything that throws ends as a message on the screen, not as a crash
-- in the trapper's coroutine. The error text in the log has no key nor token.
local function finished(run, ...)
    local ok, err = pcall(process, run, ...)
    if ok then return end
    logger.warn("pockobook: replay answer failed:", scrub(run.secrets, tostring(err)))
    if waiting == run then waiting = nil end
    fail(run, "save_failed")
end

-- The request, waiting for the answer in a subprocess that ReplayRun.abandon gives up.
-- Nothing is put over the screen (until 2026-12-19 KOReader's unseen widget that takes every
-- tap as the giving up): the trapper is handed a table of ours, on which it leaves the
-- function that ends the wait, and looks for the answer from KOReader's own loop
local function wait(run)
    local trap = {}
    run.trap = trap
    waiting = run
    left = nil
    run.screen:setWorking(run.asking)
    Trapper:wrap(function()
        finished(run, Trapper:dismissableRunInSubprocess(run.task, trap, false))
    end)
end

-- The run takes the screen's place (the latest tap is the one that counts; closed before
-- the wait begins, nothing starts), its host's consent is asked the first time, then the
-- network and the wait
launch = function(run)
    local screen = run.screen
    adopt(run, screen)

    -- runWhenConnected, not runWhenOnline: with Wi-Fi on but no internet (DNS) the latter
    -- drops the callback and a tap would do nothing. A request that then fails comes back
    -- from send as no_network, with Retry.
    local function online()
        NetworkMgr:runWhenConnected(function()
            if current(run) and not screen.working then wait(run) end
        end)
    end
    if ReplayStore.consent(run.host) then return online() end
    PbMessage.question{
        -- The service by its name, and the host the text goes to
        text = run.names_host and T(_("The text you've read will be sent %1. Continue?"), run.service_to)
            or T(_("The text you've read will be sent %1 at %2. Continue?"), run.service_to, run.host),
        on_yes = function()
            if not current(run) then return end
            ReplayStore.setConsent(run.host)
            online()
        end,
    }
end

local function text(value)
    if type(value) == "string" then return value end
end

--- Whether the settings' file has a local server (whatever is chosen about using it).
function ReplayRun.hasServer()
    local written = ReplayAI.config(DataStorage:getSettingsDir(), true)
    return written ~= nil and written.mode == "server"
end

-- Seconds the local server is given to say it forgot a book
ReplayRun.FORGET_TIMEOUT = 15

--- The local server told to forget all it kept of the book (the Magic Lens screen's bin,
--- replay.lua; the user, 2026-12-14: deleted there too). said(outcome), once it's known:
--- ReplayServer.forgotten's word, or nil when there's no local server to tell or the book
--- has no fingerprint. Needs the network: KOReader's own question to turn the Wi-Fi on
--- comes first, if it's off (and nothing is said if it stays off).
function ReplayRun.forgetOnServer(ui, said)
    local written = ReplayAI.config(DataStorage:getSettingsDir(), true)
    local book_id = written and written.mode == "server" and ReplayServer.bookId(ui)
    if not book_id then return said(nil) end
    NetworkMgr:runWhenConnected(function()
        local ok, code = pcall(ReplayRun.send, ReplayServer.forget(written, book_id), ReplayRun.FORGET_TIMEOUT)
        if not ok then
            logger.warn("pockobook: the server wasn't told to forget the book")
            code = nil
        end
        said(ReplayServer.forgotten(code))
    end)
end

--- The job, for the open screen. opts.fresh: made again from the start of the book up to
--- here, whatever replays there are, which the new one then replaces; the local server
--- forgets what it kept of the book before it starts (the Magic Lens screen's header,
--- replay.lua).
function ReplayRun.start(screen, opts)
    local fresh = opts ~= nil and opts.fresh == true
    local ui = screen.ui
    if screen.closed or screen.working or not ui.rolling then return end
    -- One at a time: this book's goes on; one a book no more open left behind is given up
    if waiting then
        if waiting.document == ui.document then return end
        ReplayRun.abandon()
    end
    local config = ReplayAI.config(DataStorage:getSettingsDir())
    if not config then return screen:setDone() end -- the screen's own state says why
    local server = config.mode == "server"
    -- The instructions are for a direct request: the server has its own
    local prompts
    if not server or config.fallback then
        prompts = ReplayPrompt.load()
        if not prompts then return screen:setError("no_prompts") end
    end

    local previous = not fresh and ReplayStore.pick(ui) or nil
    -- At the replay's point or behind it there is nothing new to send (the screen has no
    -- button for it there; this is for any other caller)
    if previous and not ReplayStore.outdated(ui, previous) then return screen:setDone() end
    local position = ReplayText.position(ui)
    local language_hint = ReplayPrompt.languageName(ui.doc_props and ui.doc_props.language)
    local book_id
    if server then
        book_id = ReplayServer.bookId(ui)
        if not book_id then return screen:setError("no_book_id") end
    end

    -- In the subprocess (see the top): the text read since the last snapshot up to the
    -- position, or the one a run before read (the fallback's), with the cut and what of the
    -- book it covers; or nil and why nothing is sent ("nothing_new", "too_little")
    -- In the subprocess, first: the book's cache file for it alone (ReplayRun.isolate).
    -- Never in KOReader's own process, should the task be run there
    local sys = system()
    local parent = sys and sys.pid()
    local function alone()
        if not sys or sys.pid() == parent then return end
        local ok, count, how = pcall(ReplayRun.isolate, sys)
        logger.info("PocKoBook: replay subprocess: cache files of its own:", ok and count or "failed", ok and how or count)
    end
    local function prepare(already)
        local read = already
        if not read then
            -- How long KOReader's extraction takes, for the log: it is what was slow (see the
            -- top), with the processor's time and the storage read and written meanwhile
            local ok, socket = pcall(require, "socket")
            local clock = ok and type(socket) == "table" and socket.gettime or os.time
            local began, before = clock(), usage()
            read = ReplayText.read(ui, previous and previous.xpointer, position.xpointer)
            local after = usage()
            logger.info(string.format("PocKoBook: replay text read: %d bytes in %.1f s", read and #read or 0, clock() - began)
                .. (before and after and string.format(" (processor %.1f s, storage read %d kB, written %d kB)",
                    after.cpu - before.cpu, (after.read - before.read) / 1024, (after.written - before.written) / 1024) or ""))
        end
        -- Blanks alone are no text: the server refuses them, and they tell the AI nothing
        if read and not read:gsub("\194\160", ""):find("%S") then read = nil end
        -- The floor is for the first replay; an update sends any new text, none goes back
        if not read then return nil, previous and "nothing_new" or "too_little" end
        if not previous and #read < ReplayText.MIN_CHARS then return nil, "too_little" end
        local kept, truncated = ReplayText.cut(read, config.max_chars)
        return {
            read = read, kept = kept, truncated = truncated,
            covers = truncated and covers(position, previous and previous.percent, read, kept) or nil,
        }
    end
    -- In the subprocess: what goes back with the answer. An answer: how often the text names
    -- each character and place, from the book's start to the position (replaymentions.lua),
    -- counted here over that text (at a first replay, the text read) and the answer as
    -- KOReader will read it (parse: the same reading; merged with the replay of before, the
    -- same merge). Counted here since 2026-12-19: until then the whole text went back to
    -- KOReader, megabytes of it for a long book, to be counted there while nothing else
    -- answered. Not counted if the text or the answer can't be read: the replay is then
    -- saved without. None: the text read, for a fallback to take over
    local function extra(prepared, code, body, parse, keep_read)
        local back = { truncated = prepared.truncated }
        if code == 200 then
            pcall(function()
                local whole = prepared.read
                if previous then whole = ReplayText.readTo(ui, position.xpointer) end
                if type(whole) ~= "string" then return end
                local result = parse(code, body)
                if not result then return end
                if previous then result = ReplayResult.merge(previous, result) end
                back.mentions = ReplayMentions.of(result.xray, whole)
            end)
        elseif type(code) ~= "number" and keep_read then
            back.read = prepared.read
        end
        return back
    end

    local secrets = secretsOf(config)
    local function newRun(run_config)
        return {
            screen = screen, ui = ui, document = ui.document, config = run_config,
            host = ReplayAI.host(run_config), service = ReplaySettings.name(run_config),
            service_to = ReplaySettings.to(run_config), asking = ReplaySettings.asking(run_config),
            secrets = secrets, replace = fresh,
            -- a service known by its host alone is named by it already
            names_host = ReplayAI.service(run_config) == ReplayAI.host(run_config),
            previous = previous, position = position, language_hint = language_hint,
        }
    end
    -- A direct request, as the direct modes make it: never the title, the author or the file.
    -- run.read: the text a run before read (the server's, when it didn't answer)
    local function directRun(direct)
        local run = newRun(direct)
        run.task = safely(function()
            alone()
            local prepared, why = prepare(run.read)
            if not prepared then return false, why end
            local request = ReplayAI.request(direct, ReplayPrompt.build(prompts, {
                text = prepared.kept,
                truncated = prepared.truncated,
                covers = prepared.covers,
                language_hint = language_hint,
                language_forced = direct.language,
                previous = previous,
            }))
            local code, body = guarded(ReplayRun.send, request, direct.timeout)
            return code, body, extra(prepared, code, body, function(...) return ReplayAI.parse(direct, ...) end, false)
        end)
        return run
    end

    local run
    if server then
        local props = ui.doc_props or {}
        run = newRun(config)
        if config.fallback then run.fallback = directRun(config.fallback) end
        local fallback = run.fallback ~= nil
        run.task = safely(function()
            alone()
            local prepared, why = prepare()
            if not prepared then return false, why end
            local body = ReplayServer.body{
                book_id = book_id, title = text(props.title), authors = text(props.authors),
                position = position, text = prepared.kept, truncated = prepared.truncated,
                covers = prepared.covers,
                language_hint = language_hint, language_forced = config.language,
                previous = previous and { recap = previous.recap, xray = previous.xray },
                model = config.model, effort = config.effort,
            }
            local code, answer = guarded(ReplayServer.exchange, config, body, book_id, position.xpointer, {
                send = ReplayRun.send,
                sleep = function(seconds) require("socket").sleep(seconds) end,
            }, fresh)
            return code, answer, extra(prepared, code, answer, ReplayServer.parse, fallback)
        end)
    else
        run = directRun(config)
    end
    launch(run)
end

return ReplayRun
