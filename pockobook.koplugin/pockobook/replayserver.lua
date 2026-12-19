--[[--
PocKoBook: the replay's exchange with the local server (Replay's "server" mode).

What's sent, and where: to the server's address alone (https://, from the settings), the book's
fingerprint, title and author, the reading position, the text read up to it, and the replay so
far when there is one (ReplayServer.body); the server runs the AI itself. The server's token
travels in an Authorization header, never in the body, and never in anything returned from
here (not even in a "why" a failed send reports). Nothing here writes a file.

ReplayServer.exchange runs in the separate process that talks to the network, so it takes the
network as an argument, net = { send = function(request, timeout) -> code, body | nil, why;
sleep = function(seconds); now = function() -> seconds, os.time when absent }, with request =
{ method, url, headers, body? }, and returns plain values only (a number and a string). It
asks the server in order:
  1. GET /v1/books/<id>: a finished replay at this very position (a tap that stopped waiting
     while the server kept working) is taken as the answer, with no new job. No answer here
     (away from home) ends it at once with nil and why. Made again from the start (fresh), it
     is DELETE /v1/books/<id> instead: the server forgets all it kept of the book, and nothing
     of before is taken as the answer; a 409 (a replay of the book is being made there) ends
     it as busy;
  2. POST /v1/magic-lens: the job; 202 gives its name;
  3. GET /v1/jobs/<job> every POLL seconds, until done (200 and the result), error (502 and the
     server's own error), or MAX_WAIT seconds have passed since step 1 (502, "timeout"; on
     the clock, with the count of the sleeps as a backstop). Done is taken only if step 1's
     book is at our position (its xpointer, as the server clips it to 300 characters): the
     server gives a book's queued or running job to whoever asks, whatever the position, so
     another one means step 2 again, once, and then 502 "lost". A 404 (the server was
     restarted) tries step 1 once more, else 502 "lost". Three silent rounds in a row end it
     with nil and why.
Each call times out after CALL_TIMEOUT seconds. A 5xx is no answer ("gateway <code>"): the
service never sends one, the proxy in front of it does when the service is stopped or
restarting. The 502s built here for a job's error carry {"error": ...}, which parse reads.

ReplayServer.parse turns a (code, body) back into a result, or nil and one of: bad_key,
busy, refused, bad_answer, server_failed, and as a third value the server's own wording.
]]

local ReplayResult = require("pockobook/replayresult")
local JSON = require("json")

local ReplayServer = {}

ReplayServer.POLL = 5
ReplayServer.MAX_WAIT = 900
ReplayServer.CALL_TIMEOUT = 30

local MAX_SILENCES = 3
local MAX_XPOINTER = 300 -- the server keeps a position's strings to their first 300 characters

local function decode(body)
    if type(body) ~= "string" then return end
    local ok, value = pcall(JSON.decode, body)
    if ok and type(value) == "table" then return value end
end

local function text(value)
    if type(value) == "string" then return value end
end

--- The book's fingerprint: 32 lowercase hex digits, from the book's settings or computed
--- from its file; nil if neither gives one.
function ReplayServer.bookId(ui)
    local function clean(value)
        if type(value) ~= "string" then return end
        value = value:lower()
        if value:match("^%x+$") and #value == 32 then return value end
    end
    local id
    if ui and ui.doc_settings then
        local ok, saved = pcall(ui.doc_settings.readSetting, ui.doc_settings, "partial_md5_checksum")
        if ok then id = clean(saved) end
    end
    if not id and ui and ui.document and ui.document.file then
        local ok, computed = pcall(function() return require("util").partialMD5(ui.document.file) end)
        if ok then id = clean(computed) end
    end
    return id
end

--- The request's JSON body, from fields = { book_id, title, authors, position, text,
--- truncated, covers, language_hint, language_forced, previous, model, effort }; model and
--- effort are what the server's Claude Code is asked to use (absent: the server's own).
function ReplayServer.body(fields)
    local object = {
        book = { id = fields.book_id, title = fields.title or "", authors = fields.authors or "" },
        position = fields.position,
        text = fields.text,
        truncated = fields.truncated and true or false,
        covers = fields.covers,
        language_hint = fields.language_hint,
        language_forced = fields.language_forced,
        model = fields.model,
        effort = fields.effort,
    }
    -- nil keys are dropped by the encoder: the server reads an absent one as null
    if fields.previous then
        object.previous = { recap = fields.previous.recap, xray = fields.previous.xray }
    end
    return JSON.encode(object)
end

local function errorBody(message, detail)
    return JSON.encode({ error = { message = message, detail = detail } })
end

--- The request that has the server forget all it kept of a book (the Magic Lens screen's
--- bin): { method, url, headers, home }, no body. home = true, here and in the exchange's
--- requests, marks a request for the local server: away from home it goes through
--- Tailscale's proxy on the reader, if that is running (replaytunnel.lua).
function ReplayServer.forget(config, book_id)
    return { method = "DELETE", url = config.url .. "/v1/books/" .. book_id,
        headers = { Authorization = "Bearer " .. config.token }, home = true }
end

--- What came back from it, in a word: "gone" (also when there was nothing), "busy" (a
--- replay of the book is being made there), "bad_key", "no_answer", "refused".
function ReplayServer.forgotten(code)
    if type(code) ~= "number" or (code >= 500 and code <= 599) then return "no_answer" end
    if code == 200 then return "gone" end
    if code == 409 then return "busy" end
    if code == 401 or code == 403 then return "bad_key" end
    return "refused"
end

function ReplayServer.exchange(config, body, book_id, xpointer, net, fresh)
    -- MAX_WAIT is on the clock, from now: calls that each take their whole timeout count too
    local now = net.now or os.time
    local deadline = now() + ReplayServer.MAX_WAIT
    local headers = { Authorization = "Bearer " .. config.token, ["Content-Type"] = "application/json" }
    -- our position as the server keeps it
    local ours = type(xpointer) == "string" and xpointer:sub(1, MAX_XPOINTER) or xpointer
    -- a failure's reason, with the token taken out should the transport echo it
    local function why(reason)
        reason = tostring(reason or "no_answer")
        if config.token and config.token ~= "" then
            local at = reason:find(config.token, 1, true)
            while at do
                reason = reason:sub(1, at - 1) .. "?" .. reason:sub(at + #config.token)
                -- past the "?" just put in: a token that is "?" itself must not loop
                at = reason:find(config.token, at + 1, true)
            end
        end
        return reason
    end
    -- One call: its code and body, or nil and why. The service never answers 5xx itself:
    -- a 5xx is the proxy in front of it, with the service stopped or restarting, so no
    -- answer from the server either
    local function call(method, path, payload)
        local code, answer, reason = net.send({ method = method, url = config.url .. path, headers = headers,
            body = payload, home = true }, ReplayServer.CALL_TIMEOUT)
        if not code then return nil, why(reason or answer) end
        if code >= 500 and code <= 599 then return nil, "gateway " .. code end
        return code, answer or ""
    end
    -- The server's work on this book if it has finished at this position: the result's JSON;
    -- false when there is none; nil and why with no answer
    local function stored()
        local code, answer = call("GET", "/v1/books/" .. book_id)
        if not code then return nil, answer end
        if code ~= 200 then return false end
        local found = decode(answer)
        if not (found and type(found.position) == "table" and type(found.result) == "table") then return false end
        if xpointer ~= nil and found.position.xpointer == ours then return JSON.encode(found.result) end
        return false
    end

    -- Away from home this is the first call that goes unanswered: it ends here, at once
    local ready, reason
    if fresh then
        local code, answer = call("DELETE", "/v1/books/" .. book_id)
        if not code then return nil, answer end
        if code == 409 then return 429, answer end -- read back as busy (parse)
        if code ~= 200 then return code, answer end
    else
        ready, reason = stored()
        if ready == nil then return nil, reason end
        if ready then return 200, ready end
    end

    -- The job: its name, or nil and what to return
    local function submit()
        local code, answer = call("POST", "/v1/magic-lens", body)
        if not code then return nil, nil, answer end
        if code ~= 202 then return nil, code, answer end
        local started = decode(answer)
        local job = started and text(started.job)
        if not job or not job:match("^[%w_%-]+$") then return nil, 502, errorBody("bad_answer", "no_job") end
        return job
    end
    local job, code, answer = submit()
    if not job then return code, answer end

    local waited, silences, resubmitted = 0, 0, false
    while true do
        -- the sleeps' count too, should the clock be wrong
        if now() >= deadline or waited >= ReplayServer.MAX_WAIT then return 502, errorBody("timeout") end
        net.sleep(ReplayServer.POLL)
        waited = waited + ReplayServer.POLL
        -- the why of this round's silence, if a call in it went unanswered
        local silent
        code, answer = call("GET", "/v1/jobs/" .. job)
        if not code then
            silent = answer
        elseif code == 404 then
            -- the server restarted and forgot the job: its result, if it finished here
            ready, reason = stored()
            if ready then return 200, ready end
            if ready == false then return 502, errorBody("lost") end
            silent = reason
        elseif code ~= 200 then
            return code, answer
        else
            local job_state = decode(answer)
            local state = job_state and job_state.state
            if state == "done" and type(job_state.result) == "table" then
                -- The server gives a book's job to whoever asks while it waits or runs, whatever
                -- the position: the result is ours only if the book's latest is at ours
                ready, reason = stored()
                if ready then return 200, JSON.encode(job_state.result) end
                if ready == nil then
                    silent = reason
                elseif resubmitted then
                    return 502, errorBody("lost")
                else
                    -- made for another position: our own job, once
                    resubmitted = true
                    job, code, answer = submit()
                    if not job then return code, answer end
                end
            elseif state == "error" then
                local err = type(job_state.error) == "table" and job_state.error or {}
                return 502, errorBody(text(err.message) or "engine_failed", text(err.detail))
            end
            -- queued, running (or something new): keep waiting
        end
        if silent then
            silences = silences + 1
            if silences >= MAX_SILENCES then return nil, silent end
        else
            silences = 0
        end
    end
end

--- A (code, body) of exchange read back: the result, or nil, message, detail.
function ReplayServer.parse(code, body)
    if code == 200 then
        local object = decode(body)
        if not object then return nil, "bad_answer", "not_json" end
        local result, reason = ReplayResult.validate(object)
        if result then return result end
        return nil, "bad_answer", reason
    end
    if code == 401 or code == 403 then return nil, "bad_key" end
    if code == 429 then return nil, "busy" end
    local failure = decode(body)
    local err = failure and type(failure.error) == "table" and failure.error or {}
    local said = text(err.message)
    -- A 400 names the field it rejected (previous, text, ...): the more telling detail
    if code == 400 or code == 413 then return nil, "refused", text(err.detail) or said end
    if code == 502 then
        if said == "bad_answer" then return nil, "bad_answer", text(err.detail) end
        return nil, "server_failed", said
    end
    return nil, "refused", said
end

return ReplayServer
