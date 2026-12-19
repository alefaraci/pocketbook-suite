--[[--
PocKoBook: the News app's three ways for an edition to reach the reader and the one for the
articles saved from Safari, what the status line says meanwhile (newsscreen.lua shows it;
newsnet.lua's child does the asking), and the one edition the reader keeps:

- Download the latest edition (download): the Wi-Fi asked for if it is off (KOReader's
  runWhenConnected: the firmware asks the user), then the server's latest unless the reader
  has it already (newsnet.lua's `same`).
- Refresh now (refresh): the server asked to make an edition now, its job followed phase by
  phase, then its edition downloaded. The job's name is kept in the state from the moment
  the server gives it until the job ends, so that a job left behind (the app behind, the
  network gone) is followed again by the next refresh or the next return in front, never
  asked for twice. One older than the child's 40 minutes is not followed: Refresh now
  downloads the latest instead (a job the server no longer knows, 404, the child already
  turns into the latest); at a return in front, the start or the timer it is forgotten, and
  the app goes on as without one (the line that it would be followed with the network on
  goes with it, if it is the one shown).
- The automatic check (automatic): at the opening, at each return in front and every EVERY
  seconds while in front, the server's latest taken if it is new. Only if the reader is
  connected already (the Wi-Fi is never asked for), with nothing else under way, and no
  error waiting to be tapped (it would take its place); nothing is said, but an edition
  that came. Its timer is there only while the app is in front.
- Add an article (add): the articles saved from Safari downloaded, whatever the server has
  of them (its links are sent from Safari, not from here), and committed (newssaved.lua).
  The line then says how many are new, how many the server is still preparing, and the
  links that failed, each said once (the state's saved_failed, those the server still
  lists). If any is new and the user hasn't moved nor is in an article (the rule below),
  the index opens on them; else a tap on the line opens it. With no edition open nothing
  opens.

An edition that comes is committed (store:commit; on not_renamed its folder is left for the
store's sweep at the next start, on any other refusal it is taken away), the store pruned to
the newest (NewsStore.KEEP) with the edition open and the one just committed kept besides:
the new one is on the reader beside the one being read, which stays whole (photos and all)
until the new one opens. The screen is told (editionsChanged: the same for a commit refused,
which may have taken the old edition of that name away), and then the new one opens by
itself only if the reader had none, or if it came by a path the user asked for (a job of
Refresh now followed again at the return in front or by the timer included) and the user is
on the front page or in the index and hasn't moved since (a theme chosen or a column
scrolled in the index is moving). While an article is shown it never opens by itself,
whatever path brought it: someone who asked and reads on is at the same place too, and a new
edition never changes the page under someone reading. "Since" is from when the user asked
(with the Wi-Fi off, from the ask, not from the start after the wait), or from when the job
was followed again; the place is taken once the status line is there, as its coming moves
the page and that isn't the user moving. Else the line says it came, and a tap on it opens
it; for the automatic check, always the line. Once offered it stays offered: going back from
the article to the front page or the index opens nothing. The same when the reader has the
server's latest (`same`; the reader's newest, if the server's latest is older) but another
edition is open: asked by hand, it opens or is offered by the same rule; "you already have
the latest" only when it is the one open. When an edition opens (by itself, or at a tap on the line), and
at every start once the screen has opened its first, every other edition on the reader goes
(store:prune(0, id)): one edition is left. An edition the screen can't open takes nothing
away. A commit's time (the edition read back in the app's own process, the folder renamed) is
one line in the log.

Another line may take that offer's place (a path's, an error, the Wi-Fi's). Whenever a line
goes and leaves none (dismiss), the offer is there again, as long as the reader has an
edition newer than the one open: it is the only way in to it. Not one that didn't open when
last tried: that was said, and each tap would only offer it to fail again; asked for again
by hand, or downloaded again, it is tried or offered as any other. Nor on the empty screen:
an edition opens there by itself, so one on the reader is one that didn't.

The server's last failure (newsnet.lua's `failure`, before a `same`): said only by the
automatic check and by the latest asked by hand (a refresh, followed or not, never says it:
it logs it and drops it). Shown, as NewsClient.sentence("job", name) and never its detail, only
if its time is later than when the reader's newest edition was made and than the last one
tapped away (the state's failure_at), at most FAILURE_AHEAD past the reader's clock, and its
name of the server's shape; else only logged. For the check it shows over nothing or over its
own line (another line stays, and it is shown at a later check); asked by hand with the
latest open, it takes the place of "you already have the latest" (with another edition open,
that one opens or is offered as ever). It doesn't hold the automatic check back; an edition
that comes, or a path asked by hand, takes its place; a check that only says `same` leaves
it. A tap takes it away and writes its time as failure_at, also while a check runs: that
check's failure, the same one, is then not shown again. A job's error shown by hand
(job_error) writes the reader's clock as failure_at, if later than the one kept: the server
keeps that failure as its last too, a few seconds earlier, and it isn't shown twice.

The status line: while a path runs it stays and only its text changes (a download's
progress, a job's phase); an error, or what a path ended with, stays until it is tapped. The
server's own words never reach it: a phase is said only by its name, from the app's own
list, and an error only by NewsClient.sentence. One path at a time: one asked for while
another runs by hand is refused with a sentence; the automatic check gives way to one asked
by hand. A job is over at the line it ends with, not at the child's end
that follows (up to one poll later): a path asked in between starts (that child,
remembered as `ending` until its end, stopped: it has nothing left to do), it isn't
refused; a child busy that isn't that one is not stopped (NewsNet then refuses the new job
as busy). Going behind stops the child, the ending one too (NewsNet.stop: then no on_end
comes, the state here is reset here); the close stops it, then sweeps the store, never
while a child runs.

The Wi-Fi off: a path asked by hand waits for KOReader's runWhenConnected (the firmware asks
the user). Asked again while it waits, the path asked last is what any callback of that wait
starts (KOReader calls back only the first ask while a connection is under way; a prompt
declined never calls back, so each ask registers again). After WIFI_WAIT in front without a
callback the line says the Wi-Fi is off. A tap on the waiting line ends the wait, but its
record is kept (`dismissed`): KOReader may still call it back once a connection under way
is up, and meanwhile forfeits a new ask's registration; so an ask after the tap takes that
record again, and its callback starts what was asked last; one that comes with nothing
asked starts nothing. The app going behind meanwhile (the firmware's own
connection or its panel may send it there) keeps the path: nothing runs while behind (no
child, no timer of the app's; a callback that comes is only logged), and at the return in
front within WAIT_BEHIND of the ask it starts if the reader is connected, else the line says
the Wi-Fi is off; later, it is dropped with its line. The close drops it.

The settings (NewsConfig) are read when a path really starts (after the wait), kept in the
job's own record for its life (handed to the child's job, and used to scrub the log's lines
about it) and dropped when it ends or is stopped; nothing given to KOReader holds them. A
line of the log outside a job reads them to scrub it. Nothing of them, and no detail of an
error, is shown. Everything that NewsNet, NetworkMgr, the timers and the taps call here runs
guarded: what raises is one line in the log, the job stopped, the general sentence for a
path asked by hand, and the app as usable as before.
]]

local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")
local N_ = _.ngettext
local NewsClient = require("pockobook/newsclient")
local NewsConfig = require("pockobook/newsconfig")
local NewsEdition = require("pockobook/newsedition")
local NewsSaved = require("pockobook/newssaved")
local NewsStore = require("pockobook/newsstore")

local NewsSync = {
    EVERY = 30 * 60,      -- seconds between two automatic checks, in front
    WIFI_WAIT = 90,       -- seconds the Wi-Fi asked for is waited for (KOReader's own wait is 45)
    WAIT_BEHIND = 5 * 60, -- seconds from the ask within which a path waiting for it survives going behind
    FAILURE_AHEAD = 24 * 60 * 60, -- seconds past the reader's clock a server's failure may be (else not shown)
}
NewsSync.__index = NewsSync

-- The network's reasons: a job followed that ends on one of these is kept, to follow again
local NETWORK = {
    no_answer = true, timeout = true, certificate = true, tailscale_off = true, not_home = true,
    no_network = true, no_wifi = true,
}
-- The lines a job ends with
local ENDS = { same = true, fetched = true, nothing = true, job_error = true, error = true, quiet = true,
               saved = true }
-- The server's phases of a job (server/news/pipeline.py), as the status line says them
local PHASES = {
    collect = "collecting the news",
    choose = "choosing the news",
    texts = "reading the sources",
    write = "writing the articles",
    layout = "laying out the pages",
}

-- A count from the child, as digits (at most 4), or nil
local function count(v)
    if type(v) == "string" and v:match("^%d%d?%d?%d?$") then return v end
end

-- "06:30" from an edition's id ("2026-12-16-0630": the server's clock when it was made)
local function clockOf(id)
    if type(id) ~= "string" then return nil end
    local h, m = id:match("^%d%d%d%d%-%d%d%-%d%d%-(%d%d)(%d%d)$")
    if h then return h .. ":" .. m end
end

local function busyText() return _("Already working with the server: wait for it to finish") end

local function phaseText(phase, counts)
    local done, total = (counts or ""):match("^(%d*)|(%d*)$")
    local what
    if phase == "write" and count(done) and count(total) then
        what = T(_("article %1 of %2"), done, total)
    elseif PHASES[phase] then
        what = _(PHASES[phase])
    end
    if what then return T(_("The server is making the edition: %1"), what) end
    return _("The server is making the edition…")
end

--- The paths for `screen` (newsscreen.lua), its `store` (newsstore.lua), the saved articles'
--- `safari` (newssaved.lua) and the settings' folder; net (newsnet.lua) and network (KOReader's
--- NetworkMgr) may be given, else theirs.
function NewsSync.new(o)
    local self = setmetatable({
        screen = o.screen, store = o.store, safari = o.safari, settings_dir = o.settings_dir,
        net = o.net or require("pockobook/newsnet"), network = o.network,
        hours = {}, -- the hour of each edition downloaded since the start, by id, from when it was made
    }, NewsSync)
    -- The same functions each time, so that they can be unscheduled
    self.timer = function() self:safely(false, self.every, self) end
    self.wifi_timer = function()
        self:safely(true, function()
            if not self.wait then return end
            self:stopWaiting()
            self:fail(NewsClient.sentence("no_wifi"))
        end)
    end
    return self
end

-- Guards ------------------------------------------------------------------------------------------

-- One line in the log, every text in it scrubbed with the settings of `job` (a job's record)
-- or, outside a job's life, with the settings read now
function NewsSync:log(job, level, ...)
    local config = job and job.config
    if not config then config = NewsConfig.read(self.settings_dir) end
    local parts = { "PocKoBook news:" }
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[#parts + 1] = type(v) == "number" and tostring(v) or NewsClient.scrub(config, tostring(v))
    end
    logger[level](table.concat(parts, " "))
end

-- fn(...) run so that nothing it raises goes further: one line in the log, the job (if it
-- is the one running) stopped, and the general sentence if `who` is a path asked by hand
-- (a job with by_hand, or true)
function NewsSync:safely(who, fn, ...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    local job = type(who) == "table" and who or nil
    pcall(self.log, self, job, "warn", "a step failed:", err)
    if job and self.job == job then pcall(self.drop, self, job) end
    if who == true or (type(who) == "table" and who.by_hand) then
        pcall(self.fail, self, NewsClient.sentence("failed"))
    end
end

-- A tap's function, guarded
function NewsSync:tapped(fn)
    return function() self:safely(true, fn) end
end

-- The status line ---------------------------------------------------------------------------------

-- A job's line: its text changes, the line stays; a tap does nothing
function NewsSync:show(job, text)
    job.text = text
    self.sticky = nil
    self.screen:setStatus(text)
end

-- An error: it stays until tapped, and the automatic check waits for that
function NewsSync:fail(text)
    self.sticky = true
    self.screen:setStatus(text, self:tapped(function() self:dismiss() end))
end

-- What a path ended with: a tap does on_tap, or takes it away
function NewsSync:tell(text, on_tap)
    self.sticky = nil
    self.screen:setStatus(text, self:tapped(on_tap or function() self:dismiss() end))
end

-- The line taken away: the offer of the newer edition on the reader in its place, if there is one
function NewsSync:dismiss()
    self.sticky = nil
    local id = self:newerHeld()
    if id then return self:offer(id) end
    self.screen:clearStatus()
end

-- The offer of the edition `id`, on the reader: a tap opens it
function NewsSync:offer(id)
    self:tell(T(_("Edition of %1 downloaded · tap to open it"), self:clock(id) or ""), function() self:open(id, true) end)
end

-- What the screen has --------------------------------------------------------------------------------

-- The newest edition on the reader, or nil (by its name: the screen's ids, nothing read)
function NewsSync:newest()
    local ids = self.screen.ids
    return ids and ids[1]
end

-- The newest edition on the reader if it is newer than the one open, to offer; nil if it is the
-- one that didn't open when last tried (it would be offered at every tap, to fail each time),
-- and with none open: an edition then opens by itself, so one that is there didn't open
function NewsSync:newerHeld()
    local open, id = self.screen.edition, self:newest()
    if open and id and id > open.id and id ~= self.unopened then return id end
end

-- The edition's time for a sentence, from when it was made where that is known without
-- reading anything (the edition open, one downloaded since the start), else from its id
function NewsSync:clock(id)
    local open = self.screen.edition
    local made = open and open.id == id and open.made
    local short = made and NewsEdition.short{ made = made }
    if short and short ~= "" then return short end
    return self.hours[id] or clockOf(id)
end

-- What the user is looking at, in the index its theme and how far its columns are scrolled
-- too: if it is the same when an edition comes, they waited for it (but in an article, where
-- they may be reading: opens)
function NewsSync:place()
    local screen = self.screen
    local view = screen.view or {}
    local index = view.kind == "index" and screen.index_state or {}
    return table.concat({ screen.edition and screen.edition.id or "", tostring(view.kind), tostring(view.n),
                          tostring(view.id), tostring(index.theme), tostring(index.left_from),
                          tostring(index.right_from) }, "/")
end

-- The saved job ---------------------------------------------------------------------------------------

-- The saved job's name taken away (a refresh's end; or any, without a job)
function NewsSync:forget(job)
    if job and job.path ~= "refresh" then return end
    if self.store:get("job") ~= nil then self.store:set("job", nil) end
    if self.store:get("job_at") ~= nil then self.store:set("job_at", nil) end
end

-- Whether the saved job is within the child's 40 minutes (newsnet.lua's JOB_LIMIT) by the
-- reader's clock (a time not saved, or ahead of the clock, is not)
function NewsSync:fresh()
    local at = self.store:get("job_at")
    local age = type(at) == "number" and os.time() - at
    return age and age >= 0 and age <= self.net.JOB_LIMIT or false
end

-- Whether there is a saved job to follow again: one past the child's 40 minutes is
-- forgotten here (one line in the log), and the app goes on as without one: resume's line
-- that it will follow it goes too, if it is the one shown (never another line)
function NewsSync:saved()
    if self.store:get("job") == nil then return false end
    if self:fresh() then return true end
    self:log(nil, "info", "a saved job too old to follow, forgotten")
    self:forget()
    local status = self.screen.status
    if status ~= nil and status == self.resume_status then self:dismiss() end
    self.resume_status = nil
    return false
end

-- The network --------------------------------------------------------------------------------------

function NewsSync:networkManager()
    if self.network == nil then
        local ok, manager = pcall(require, "ui/network/manager")
        if not ok then self:log(nil, "warn", "no network manager:", manager) end
        self.network = ok and manager or false
    end
    return self.network or nil
end

function NewsSync:connected()
    local network = self:networkManager()
    return network ~= nil and network:isConnected() and true or false
end

function NewsSync:stopWaiting()
    self.wait = nil
    UIManager:unschedule(self.wifi_timer)
end

-- The job stopped (the current one, or the one ending): no on_end will come; its settings dropped
function NewsSync:drop(job)
    if self.job == job then self.job = nil end
    if self.ending == job then self.ending = nil end
    job.config = nil
    self.net.stop()
end

-- The path `path` started once the reader is connected: at once if it is, else once
-- the Wi-Fi asked for has come (see the top). One wait at a time: asked again meanwhile, the
-- wait starts what was asked last. What is given to KOReader holds the wait, not the settings
function NewsSync:whenConnected(path)
    local network = self:networkManager()
    if not network then return self:start(path) end
    -- The record of a wait whose line was tapped away, if any: KOReader may still call it back
    local wait = self.wait or self.dismissed or {}
    self.wait, self.dismissed = wait, nil
    wait.path, wait.at, wait.where = path, os.time(), nil
    local ok, err = pcall(network.runWhenConnected, network, function() self:connectedNow(wait) end)
    if not ok then
        if self.wait == wait then self:stopWaiting() end
        error(err, 0)
    end
    if self.wait ~= wait then return end
    self:tell(_("Waiting for the Wi-Fi…"), function()
        if self.wait == wait then self.dismissed = wait end
        self:stopWaiting()
        self:dismiss()
    end)
    -- From the ask, with the line there
    wait.where = self:place()
    UIManager:unschedule(self.wifi_timer)
    UIManager:scheduleIn(NewsSync.WIFI_WAIT, self.wifi_timer)
end

-- KOReader's callback for `wait`: it starts what was asked last, in front; behind, it is only
-- noted (the return in front decides); after the wait, nothing
function NewsSync:connectedNow(wait)
    self:safely(true, function()
        if self.wait ~= wait or self.closed then
            return self:log(nil, "info", "connected after the wait: nothing started")
        end
        if not self.in_front then
            return self:log(nil, "info", "connected while behind: started at the return")
        end
        self:stopWaiting()
        self:start(wait.path, wait.where)
    end)
end

-- Back in front with a path still waiting for the Wi-Fi: within WAIT_BEHIND of the ask it
-- starts if connected, else the line says the Wi-Fi is off (true: dealt with); later it is
-- dropped with its line (false: the return goes on as without it)
function NewsSync:keptWait(config)
    local wait = self.wait
    self:stopWaiting()
    local age = os.time() - wait.at
    if age < 0 or age > NewsSync.WAIT_BEHIND then
        self:log(nil, "info", "a path waiting for the Wi-Fi dropped: back after", age, "s")
        self:dismiss()
        return false
    end
    self:safely(true, function()
        if self:connected() then return self:start(wait.path, wait.where, config) end
        self:fail(NewsClient.sentence("no_wifi"))
    end)
    return true
end

-- The paths ----------------------------------------------------------------------------------------

-- A path asked for by hand: refused while another asked by hand runs; refused if there are
-- no settings; the automatic check, if it runs, stopped; then once connected, started
function NewsSync:byHand(path)
    if self.closed then return end
    local job = self.job
    if self:busy() then
        return self:tell(busyText(), function()
            if self.job == job and job.text then return self:show(job, job.text) end
            self:dismiss()
        end)
    end
    -- Only whether there are settings: they are read again when the path starts
    local there, why = NewsConfig.read(self.settings_dir)
    if not there then return self:fail(NewsClient.sentence(why)) end
    -- (not busy: the automatic check, if it runs)
    if job then self:drop(job) end
    self:whenConnected(path)
end

-- The child started for a path ("download", "refresh", "add", "check"): the settings read (if
-- not given), the place the user is at taken (if not given: when they asked) once the line is there
function NewsSync:start(path, where, config)
    local why
    if not config then config, why = NewsConfig.read(self.settings_dir) end
    if not config then
        if path ~= "check" then self:fail(NewsClient.sentence(why)) end
        return
    end
    local store, have = self.store, self:newest()
    local job = { path = path, by_hand = path ~= "check", config = config }
    local task, text
    if path == "refresh" then
        local name = store:get("job")
        if name ~= nil and not self:fresh() then
            -- Past what the child would follow: the latest, as for a job the server forgot
            self:forget()
            path, job.path = "download", "download"
        elseif name ~= nil then
            job.following = true
            text, task = _("The server is making the edition…"), self.net.refresh(config, store, name, have)
        else
            text, task = _("Asking the server for a new edition…"), self.net.refresh(config, store, nil, have)
        end
    end
    if path == "download" then
        text, task = _("Downloading the latest edition…"), self.net.fetch(config, store, "latest", have)
    elseif path == "add" then
        text, task = _("Downloading the articles…"), self.net.saved(config, self.safari)
    elseif path == "check" then
        task = self.net.check(config, store, have)
    end
    if text then self:show(job, text) end
    -- After the line is there: its coming moves the page, which isn't the user moving
    job.where = where or self:place()
    self:run(job, task)
end

function NewsSync:run(job, task)
    local function on_line(kind, a, b)
        if self.job ~= job then return end
        self:safely(job, self.line, self, job, kind, a, b)
        if job.over then job.config = nil end
    end
    local function on_end(finished)
        if self.ending == job then self.ending = nil end
        if self.job == job then
            self:safely(job, self.ended, self, job, finished)
            if self.job == job then self.job = nil end
            job.config = nil
        end
    end
    -- The child of a job that has said the line it ends with, not ended yet: it has nothing
    -- left to do. Only that one: a child busy with anything else is left, and run refuses
    local ending = self.ending
    self.ending = nil
    if ending and self.net.busy() then self.net.stop() end
    self.job = job
    local ok, why = self.net.run(task, on_line, on_end)
    if ok then return end
    self.job = nil
    self:log(job, "warn", "the network's child not started:", why)
    job.config = nil
    if not job.by_hand then return end
    self:fail(why == "busy" and busyText() or NewsClient.sentence("failed"))
end

-- The child's lines ----------------------------------------------------------------------------------

local LINES = {}

-- The edition being downloaded: its hour from when it was made, as every sentence has it
-- (from its id if `made` isn't a time)
function LINES.downloading(self, job, a, b)
    local made = b:match("^%d%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?$") and tonumber(b)
    local hour = made and NewsEdition.short{ made = made }
    if hour == "" then hour = nil end
    job.hour = hour or clockOf(a) or job.hour
    self.hours[a] = hour
    if job.by_hand and job.hour then self:show(job, T(_("Downloading the edition of %1…"), job.hour)) end
end

function LINES.progress(self, job, a, b)
    local done, total = count(a), count(b)
    if not job.by_hand or not done or not total then return end
    if job.path == "add" then
        return self:show(job, T(_("Downloading the articles: picture %1 of %2"), done, total))
    end
    self:show(job, job.hour and T(_("Downloading the edition of %1: %2 of %3"), job.hour, done, total)
        or T(_("Downloading the latest edition: %1 of %2"), done, total))
end

function LINES.photo_missing(self, job, a, b)
    self:log(job, "info", "a photo left out:", a, b)
end

function LINES.job(self, job, a)
    if job.path ~= "refresh" then return end
    job.following = true
    self.store:set("job", a)
    self.store:set("job_at", os.time())
end

function LINES.phase(self, job, a, b)
    if job.by_hand then self:show(job, phaseText(a, b)) end
end

-- The server's last failure, before a `same`: kept for it if it is one to show, with
-- its error's name and its time as checked here (see the top)
function LINES.failure(self, job, a, b)
    if not (job.path == "check" or job.path == "download") then
        return self:log(job, "warn", "a line this path can't say, dropped:", "failure")
    end
    local at = type(b) == "string" and b:match("^%d%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?$") and tonumber(b)
    if not (NewsClient.isName(a) and at and at <= os.time() + NewsSync.FAILURE_AHEAD) then
        return self:log(job, "warn", "the server's last failure not read:", a, b)
    end
    self:log(job, "info", "the server's last failure:", a, at)
    job.failure = { name = a, at = at }
end

-- When the newest edition on the reader was made (UTC seconds), or 0 without one: from
-- the edition open if it is the newest, else read
function NewsSync:newestMade()
    local newest = self:newest()
    if not newest then return 0 end
    local open = self.screen.edition
    if open and open.id == newest then return open.made or 0 end
    local edition = self.store:load(newest)
    return edition and edition.made or 0
end

-- The failure `job` heard of, if it is one to show: later than the newest edition on the
-- reader and than the last one tapped away
function NewsSync:failureToShow(job)
    local failure = job.failure
    if not failure then return nil end
    local tapped = self.store:get("failure_at")
    if type(tapped) == "number" and failure.at <= tapped then return nil end
    if failure.at <= self:newestMade() then return nil end
    return failure
end

-- The failure's line: the server's sentence for it; a tap takes it away and keeps its time,
-- so that it is shown once
function NewsSync:showFailure(failure)
    self:tell(NewsClient.sentence("job", failure.name), function()
        self:dismiss()
        self.store:set("failure_at", failure.at)
    end)
    self.failure_status = self.screen.status
end

function LINES.same(self, job, a)
    self:forget(job)
    local failure = self:failureToShow(job)
    if not job.by_hand then
        self:log(job, "info", "the reader has the latest edition")
        -- Over nothing, or over the failure's own line: another line stays
        local status = self.screen.status
        if failure and (status == nil or status == self.failure_status) then self:showFailure(failure) end
        return
    end
    -- The latest is the server's, or the reader's newest if that is newer (the server's may
    -- have gone back); another edition open: asked for, it opens or is offered
    local newest = self:newest()
    if newest and newest > a then a = newest end
    local open = self.screen.edition
    if not open or open.id ~= a then return self:arrived(job, a) end
    if failure then return self:showFailure(failure) end
    local clock = self:clock(a)
    self:tell(clock and T(_("You already have the latest edition (%1)"), clock) or _("You already have the latest edition"))
end

function LINES.nothing(self, job)
    self:forget(job)
    self:tell(_("No news since the last edition"))
end

function LINES.job_error(self, job, a, b)
    self:forget(job)
    self:log(job, "warn", "the server's job ended in error:", a, b)
    if not job.by_hand then return end
    self:fail(NewsClient.sentence("job", a))
    -- The server keeps this failure as its last (health's), a few seconds before now: said
    -- here, it isn't said again. By the reader's clock: one running behind the server's shows
    -- it once more; one running ahead could hide a failure that follows within the difference
    local now, kept = os.time(), self.store:get("failure_at")
    if type(kept) ~= "number" or now > kept then self.store:set("failure_at", now) end
end

function LINES.error(self, job, a, b)
    -- The network gone while the job is followed: the job is still the server's
    if not (job.following and NETWORK[a]) then self:forget(job) end
    self:log(job, "warn", "a path ended:", a, b)
    if not job.by_hand then return end
    self:fail(job.path == "add" and NewsClient.savedSentence(a, b) or NewsClient.sentence(a, b))
end

function LINES.quiet(self, job, a, b)
    self:log(job, "info", "the automatic check ended:", a, b)
end

-- The edition opened (newsscreen.lua's openNew: its front page, or the article read if it
-- has it), the line gone, and every other edition taken away; if it doesn't open, nothing
-- goes, and it is said when asked. `unopened` from before the try, as openNew may raise
function NewsSync:open(id, said)
    self.sticky, self.unopened = nil, id
    if not self.screen:openNew(id) then
        if said then self:fail(NewsClient.sentence("failed")) end
        return
    end
    self.unopened = nil
    self:keepOne(id)
end

-- Every edition on the reader but `id` (the one open) taken away, the screen told
function NewsSync:keepOne(id)
    self.store:prune(0, id)
    self.screen:editionsChanged()
end

-- Whether an edition that comes for `job` opens by itself: there was none open, or the job was
-- asked for by hand and the user is where they were then, which isn't an article
function NewsSync:opens(job)
    local screen = self.screen
    if not screen.edition then return true end
    return job.by_hand and screen.view.kind ~= "article" and self:place() == job.where
end

-- The edition `id`, on the reader, for what `job` asked: it opens by itself (opens), else the
-- line offers it (see the top), as any other even if it didn't open before: it came anew, or was
-- asked for again
function NewsSync:arrived(job, id)
    if self:opens(job) then return self:open(id, job.by_hand) end
    self.unopened = nil
    self:offer(id)
end

function LINES.fetched(self, job, a)
    self:forget(job)
    local store = self.store
    local tmp = store:partial(a)
    local started = time.now()
    local id, why = store:commit(tmp)
    if not id then
        -- not_renamed: the folder is whole, sweep makes it the edition at the next start
        if why ~= "not_renamed" then store:discard(tmp) end
        -- (refused after the old edition of that name went, it is no longer there)
        self.screen:editionsChanged()
        self:log(job, "warn", "the edition that came wasn't kept:", why)
        if job.by_hand then self:fail(NewsClient.sentence(why)) end
        return
    end
    self:log(job, "info", string.format("edition %s committed: read back and renamed in %d ms", id,
        math.floor(time.to_ms(time.since(started)) + 0.5)))
    -- The newest, and the one open and this one whatever their age: the one open stays whole
    -- until the new one opens
    local open = self.screen.edition
    store:prune(NewsStore.KEEP, open and { open.id, id } or { id })
    self.screen:editionsChanged()
    self:arrived(job, id)
end

-- What the download of the saved articles ended with, `new` of them new. A failed link is said
-- once: those said are kept in the state for as long as the server lists them
function NewsSync:addedText(collection, new)
    local text = new == 0 and _("No new article") or T(N_("%1 new article", "%1 new articles", new), new)
    if collection.pending > 0 then text = T(_("%1, %2 being prepared"), text, collection.pending) end
    local said, listed, names = self.store:get("saved_failed"), {}, {}
    if type(said) ~= "table" then said = {} end
    for _i, failed in ipairs(collection.failed) do
        listed[failed.id] = true
        if not said[failed.id] then names[#names + 1] = failed.name end
    end
    local changed = #names > 0
    for id in pairs(said) do changed = changed or not listed[id] end
    if changed then self.store:set("saved_failed", next(listed) and listed or nil) end
    if #names == 0 then return text end
    return T(N_("%1 · Failed: %2", "%1 · %3 failed: %2", #names), text, table.concat(names, ", "), #names)
end

-- The saved articles are whole in their folder: committed, the screen told; the index opened on
-- them, or at a tap on the line (see the top)
function LINES.saved(self, job)
    if job.path ~= "add" then return self:log(job, "warn", "a line this path can't say, dropped:", "saved") end
    local started = time.now()
    local collection, new = self.safari:commit()
    if not collection then
        self:log(job, "warn", "the saved articles that came weren't kept:", new)
        return self:fail(NewsClient.savedSentence(new))
    end
    self:log(job, "info", string.format("%d articles from Safari committed, %d new, in %d ms", #collection.articles,
        #new, math.floor(time.to_ms(time.since(started)) + 0.5)))
    local screen = self.screen
    local opens = #new > 0 and screen.edition ~= nil and self:opens(job)
    screen:savedChanged(opens)
    self:tell(self:addedText(collection, #new), function()
        -- The index first: an article shown isn't composed again only for the line that goes
        if #new > 0 and not opens and screen.edition then screen:openIndex(NewsSaved.THEME) end
        self:dismiss()
    end)
end

-- A line of the child's. The job is over at the line it ends with: a path asked before the
-- child's end then starts, it isn't refused as busy
function NewsSync:line(job, kind, a, b)
    if ENDS[kind] then
        job.over = true
        if self.job == job then self.job = nil end
        self.ending = job
    end
    local handle = LINES[kind]
    if handle then handle(self, job, a, b) end
end

-- The child gone: without the line a job ends with, it was stopped before the end
function NewsSync:ended(job, finished)
    self.job = nil
    if job.over then return end
    self:log(job, "warn", "a job ended without its last line:", finished and "finished" or "died")
    if job.by_hand then self:fail(NewsClient.sentence("stopped")) end
end

-- In front, behind, the timer, the close -----------------------------------------------------------

function NewsSync:arm()
    UIManager:unschedule(self.timer)
    UIManager:scheduleIn(NewsSync.EVERY, self.timer)
end

-- The automatic check, with the settings read: see the top
function NewsSync:automatic(config)
    if self.closed or not self.in_front or self.job or self.wait then return end
    if self.sticky or not self:connected() then return end
    self:start("check", nil, config)
end

-- The saved job followed again: once connected; if not, the line says it will be
function NewsSync:resume(config)
    if self:networkManager() and not self:connected() then
        self:tell(_("The server is making the edition: I'll follow it with the network on"),
            function() self:byHand("refresh") end)
        self.resume_status = self.screen.status
        return
    end
    self:start("refresh", nil, config)
end

-- Every EVERY seconds in front: the saved job followed again if connected, else the
-- automatic check; the timer again while there are settings
function NewsSync:every()
    if self.closed or not self.in_front then return end
    local config = NewsConfig.read(self.settings_dir)
    if not config then return end
    self:arm()
    if self.job or self.wait or self.sticky then return end
    if self:saved() then
        if self:connected() then self:start("refresh", nil, config) end
        return
    end
    self:automatic(config)
end

--- The screen has opened its first edition, after front at its start (so that a line front
--- set was there when it was composed): a path started meanwhile takes the user's place now,
--- and every other edition on the reader goes. With none open, nothing goes.
function NewsSync:opened()
    local job = self.job
    if job and job.by_hand then job.where = self:place() end
    local open = self.screen.edition
    if open then self:safely(false, self.keepOne, self, open.id) end
end

--- Whether a path asked by hand runs: another asked now is refused, said on the status line.
function NewsSync:busy()
    local job = self.job
    return job ~= nil and job.by_hand == true
end

--- Download the latest edition: by hand.
function NewsSync:download()
    self:safely(true, self.byHand, self, "download")
end

--- Refresh now: the saved job followed again, or a new edition asked for. By hand.
function NewsSync:refresh()
    self:safely(true, self.byHand, self, "refresh")
end

--- Add an article: the articles saved from Safari downloaded. By hand.
function NewsSync:add()
    self:safely(true, self.byHand, self, "add")
end

--- The app in front (opened, or back): a path asked by hand that waited for the Wi-Fi
--- behind dealt with; else the saved job followed again, else the automatic check; the timer
--- set, if there are settings.
function NewsSync:front()
    self.in_front = true
    self:safely(false, function()
        if self.closed or self.job then return end
        local config = NewsConfig.read(self.settings_dir)
        if config then self:arm() end
        if self.wait and self:keptWait(config) then return end
        local kept = self.kept_line
        self.kept_line = nil
        local saved = config and self:saved()
        if kept and not saved then self:dismiss() end
        if not config then return end
        if saved then return self:resume(config) end
        self:automatic(config)
    end)
end

--- The app behind: the timers gone, the child stopped. A job followed keeps its line, to
--- follow it again in front; a path by hand stopped says so; one waiting for the Wi-Fi
--- keeps its line and waits for the return (see the top).
function NewsSync:behind()
    self.in_front = false
    self:safely(false, function()
        UIManager:unschedule(self.timer)
        UIManager:unschedule(self.wifi_timer)
        -- The job running, or the one that has said its last line and whose child hasn't ended
        local job = self.job or self.ending
        if not job then return end
        self:drop(job)
        if not job.by_hand or job.over then return end
        if job.following then
            self.kept_line = true
        else
            self:fail(NewsClient.sentence("stopped"))
        end
    end)
end

--- The app closing: nothing left scheduled, a path waiting for the Wi-Fi dropped, the child
--- stopped, then the store's leftover downloads dealt with (never while a child runs).
function NewsSync:close()
    self.closed, self.in_front = true, false
    UIManager:unschedule(self.timer)
    self:stopWaiting()
    self.dismissed = nil
    if self.job then self.job.config = nil end
    self.job, self.ending = nil, nil
    local stopped, err = pcall(self.net.stop)
    if not stopped then pcall(self.log, self, nil, "warn", "the child not stopped:", err) end
    if self.net.busy() then return end
    local swept, why = pcall(self.store.sweep, self.store)
    if not swept then pcall(self.log, self, nil, "warn", "the downloads left weren't dealt with:", why) end
end

return NewsSync
