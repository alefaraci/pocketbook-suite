--[[--
PocKoBook: the News app's requests to the home server, and its answers read back.

This module never touches the network: it says what to send (newsnet.lua sends it, from a
process of its own) and reads what came back, given the answer's code and body. The routes,
their codes and their bodies are the server's (server/news/app.py, and its tests):

    GET  /v1/health                          {"ok": true, "latest", "running", "last_failure", ...}
    GET  /v1/editions/<name or latest>       the edition (newsedition.lua reads it)
    GET  /v1/editions/<name>/img/<file>      a photo, JPEG
    POST /v1/refresh                         202 {"job": <32 hex digits>}
    GET  /v1/jobs/<job>                      {"state", "kind", "phase", "done", "total",
                                              "edition", "changed", "error", "detail", ...}
    GET  /v1/saved                           the articles saved from Safari (newssaved.lua)
    GET  /v1/saved/<article>/img/<file>      a picture of one of them, JPEG

Every request carries the token in its one header, Authorization, and `home = true`: it is
for the home server, and the tunnel (replaytunnel.lua) sends it there only, directly or
through Tailscale, with the server's certificate checked. A request is built only from
settings shaped as newsconfig.lua makes them, and a name goes into an address only after its
pattern: an edition's (or "latest"), a photo's, a job's, a saved article's. Nothing else is
ever in a path.

An answer is not trusted for its shape. `read` never raises, whatever it is given; a body
over MAX_ANSWER (but an edition's, a photo's or the saved articles', which have their own
caps) is refused without being parsed. What comes out of it is bounded: names by their
patterns, every other text to MAX_TEXT characters of valid UTF-8 on one line, every number a
whole one from 0 to 2^31 - 1 (a fraction is cut), or absent. A redirect is not followed by
the sender, and is not an answer here either.

A job's `error` (and health's last failure's) is kept only in the server's shape for it,
small letters and "_" (jobs.py's CODE), at most 40; anything else there is "failed". A job's
`detail` is the server's own text, bounded: it is for the log only, through `scrub`.

The sentences for the status line are the plugin's (through _(), Italian in l10n_it.lua),
one for each reason this app can fail; a reason this module doesn't know has the general
one. In brackets a sentence shows only an HTTP code (one to three digits) or a server's
name for an error (small letters and "_", at most 40), and a value of any other shape is
not shown at all, never cleaned into one. So no text of the server's reaches the screen,
nor the address (a name with a dot or a port never fits), nor a token: the server's are
long random strings, which could pass only by being all small letters and "_" and at most
40 long. A one-word host name ("nas") could pass as a job's error name if a caller gave it
as one: callers give `sentence` only the reasons and details this module and newsnet.lua
make. Whatever is logged goes through `scrub` first, which takes out the address and the
token.
]]

local JSON = require("json")
local T = require("ffi/util").template
local _ = require("pockobook/l10n")
local NewsConfig = require("pockobook/newsconfig")
local NewsEdition = require("pockobook/newsedition")
local NewsSaved = require("pockobook/newssaved")

local NewsClient = {}

NewsClient.MAX_ANSWER = 1024 * 1024 -- bytes of an answer that isn't an edition or a photo
NewsClient.MAX_PHOTO = 4 * 1024 * 1024
-- What scrub puts for a secret: no ASCII in it, so that with the secrets around it (ASCII:
-- the token, the name) it never makes one again
NewsClient.MARK = "‹…›"

local JOB = "^" .. ("[0-9a-f]"):rep(32) .. "$"
local STATES = { queued = true, running = true, done = true, error = true }
local MAX_TEXT = 200
local MAX_WHOLE = 2 ^ 31 - 1 -- the most the reader's 32-bit clock holds
local MAX_CODE = 40
local JPEG = "\255\216\255"

-- Requests ----------------------------------------------------------------------------------

local function request(config, method, path)
    if type(config) ~= "table" or type(config.url) ~= "string"
        or NewsConfig.address(config.url) ~= config.url or not NewsConfig.isToken(config.token) then
        return nil, "bad_config"
    end
    return { method = method, url = config.url .. path,
             headers = { Authorization = "Bearer " .. config.token }, home = true }
end

local function photoFile(file)
    return type(file) == "string" and file:match(NewsEdition.PHOTO) ~= nil
end

--- Each request is { method, url, headers = { Authorization }, home = true }, or nil and
--- why: bad_config (settings not shaped as NewsConfig.read makes them), bad_name (an
--- edition, photo, job or saved article's name that isn't one).
function NewsClient.health(config) return request(config, "GET", "/v1/health") end

--- `id`: an edition's name, or "latest".
function NewsClient.edition(config, id)
    if id ~= "latest" and not NewsEdition.isId(id) then return nil, "bad_name" end
    return request(config, "GET", "/v1/editions/" .. id)
end

function NewsClient.photo(config, id, file)
    if not NewsEdition.isId(id) or not photoFile(file) then return nil, "bad_name" end
    return request(config, "GET", "/v1/editions/" .. id .. "/img/" .. file)
end

function NewsClient.refresh(config) return request(config, "POST", "/v1/refresh") end

function NewsClient.job(config, job)
    if type(job) ~= "string" or not job:match(JOB) then return nil, "bad_name" end
    return request(config, "GET", "/v1/jobs/" .. job)
end

--- The articles saved from Safari, all of them.
function NewsClient.saved(config) return request(config, "GET", "/v1/saved") end

--- A picture of the saved article `id`.
function NewsClient.savedPhoto(config, id, file)
    if not NewsEdition.isArticleId(id) or not photoFile(file) then return nil, "bad_name" end
    return request(config, "GET", "/v1/saved/" .. id .. "/img/" .. file)
end

-- Answers -----------------------------------------------------------------------------------
-- Each check gives nil for what doesn't fit; a JSON null (a function from KOReader's json,
-- nil from the trials') fits none of them.

local function decode(body)
    if type(body) ~= "string" or #body > NewsClient.MAX_ANSWER then return nil end
    local ok, obj = pcall(JSON.decode, body)
    if ok and type(obj) == "table" then return obj end
end

local function text(v)
    if type(v) ~= "string" or not NewsEdition.isUtf8(v) then return nil end
    -- Every line break as a space: ASCII's, C1's (U+0085 among them), U+2028 and U+2029
    v = v:gsub("%c", " "):gsub("\194[\128-\159]", " "):gsub("\226\128[\168\169]", " ")
    return NewsEdition.cut(v, MAX_TEXT)
end

local function whole(v)
    if type(v) == "number" and v >= 0 and v <= MAX_WHOLE then return math.floor(v) end
end

local function boolean(v)
    if type(v) == "boolean" then return v end
end

local function editionId(v)
    if NewsEdition.isId(v) then return v end
end

-- Whether v has the shape of the server's names for errors (jobs.py's CODE): small
-- letters and "_", at most MAX_CODE
local function isName(v)
    return type(v) == "string" and #v <= MAX_CODE and v:match("^[a-z_]+$") ~= nil
end
--- Whether v has the shape of the server's names for errors (a job's or a failure's).
NewsClient.isName = isName

-- The server's name for an error ({"error": "no_edition"}), if the body has one
local function errorName(body)
    local obj = decode(body)
    local name = obj and obj.error
    if isName(name) then return name end
end

-- A job's or a failure's `error`: absent (nil, or a JSON null), its name, or "failed" for
-- anything else there, which is never kept as text
local function jobError(v)
    if v == nil or type(v) == "function" then return nil end
    return isName(v) and v or "failed"
end

local function failure(v)
    if type(v) ~= "table" or not whole(v.at) then return nil end
    return { at = whole(v.at), kind = text(v.kind), error = jobError(v.error), detail = text(v.detail) }
end

local READ = {}

function READ.health(body)
    local obj = decode(body)
    if not obj or obj.ok ~= true then return nil end
    return { latest = editionId(obj.latest), running = boolean(obj.running),
             last_failure = failure(obj.last_failure) }
end

function READ.refresh(body)
    local obj = decode(body)
    local job = obj and obj.job
    if type(job) == "string" and job:match(JOB) then return job end
end

function READ.job(body)
    local obj = decode(body)
    if not obj or type(obj.state) ~= "string" or not STATES[obj.state] then return nil end
    return { state = obj.state, kind = text(obj.kind), phase = text(obj.phase),
             done = whole(obj.done), total = whole(obj.total), edition = editionId(obj.edition),
             changed = boolean(obj.changed), error = jobError(obj.error), detail = text(obj.detail) }
end

-- NewsEdition.read's: the edition, or nil and too_big, bad_json, bad_version, bad_shape
function READ.edition(body)
    return NewsEdition.read(body)
end

-- NewsSaved.read's: the collection, or nil and the same reasons
function READ.saved(body)
    return NewsSaved.read(body)
end

function READ.photo(body)
    if type(body) == "string" and #body <= NewsClient.MAX_PHOTO and body:sub(1, #JPEG) == JPEG then
        return body
    end
end

--- What the answer to the request for `what` says: "health" { latest, running,
--- last_failure = { at, kind, error, detail } }; "edition" the edition, as NewsEdition.read
--- gives it; "photo" its bytes; "saved" the collection, as NewsSaved.read gives it; "refresh"
--- the job's name; "job" { state, kind, phase, done, total, edition, changed, error, detail },
--- `state` one of queued, running, done, error. Or nil, why and a detail: no_answer (no
--- code), bad_token (401), not_found (404; the server's name for it, if it gave one),
--- server_error (5xx; the code), bad_answer (any other code, as detail, or a body that
--- isn't the one expected), and for an edition and the collection NewsEdition.read's reasons.
function NewsClient.read(what, code, body)
    if code == nil then return nil, "no_answer" end
    if type(code) ~= "number" or code ~= math.floor(code) or code < 100 or code > 599 then
        return nil, "bad_answer"
    end
    if code == 401 then return nil, "bad_token" end
    if code == 404 then return nil, "not_found", errorName(body) end
    if code >= 500 then return nil, "server_error", code end
    if code < 200 or code > 299 then return nil, "bad_answer", code end
    local reader = READ[what]
    if not reader then return nil, "bad_answer" end
    local ok, value, why = pcall(reader, body)
    if not ok or value == nil then return nil, ok and why or "bad_answer" end
    return value
end

-- Sentences ---------------------------------------------------------------------------------

local SAID = {
    -- NewsConfig.read
    no_file = "The file with the server's address is missing",
    bad_file = "The file pockobook-news.lua has an error: check it",
    no_url = "The server's address is missing in pockobook-news.lua",
    bad_url = "The address in pockobook-news.lua must be just https://name",
    no_token = "The token is missing in pockobook-news.lua",
    -- the requests and the answers
    bad_name = "Invalid name: nothing was asked of the server",
    bad_config = "The server's settings aren't valid: check pockobook-news.lua",
    no_answer = "The server isn't answering: try again later",
    bad_token = "The server refuses the token: check pockobook-news.lua",
    -- an edition (NewsEdition.read), and an answer too big for its cap (newsnet.lua)
    too_big = "The server's answer is too big for the reader",
    bad_json = "The edition that arrived can't be read: try again",
    bad_shape = "The edition that arrived can't be read: try again",
    bad_version = "The edition is of a newer kind: update the plugin",
    -- the network and the tunnel (newsnet.lua, newssync.lua)
    no_network = "No network: connect and try again",
    no_wifi = "Wi-Fi is off: turn it on and try again",
    not_home = "The server is reachable only at home or with Tailscale on",
    tailscale_off = "Away from home Tailscale is needed: turn it on",
    certificate = "The server's certificate isn't valid: nothing was sent",
    stopped = "Stopped before the end: try again",
    timeout = "The server is taking too long: try again later",
}
-- The edition's folder on the reader can't be written (newsstore.lua's reasons)
for _i, why in ipairs{ "not_written", "not_cleared", "not_made", "not_replaced", "not_renamed", "bad_tmp" } do
    SAID[why] = "The edition can't be saved on the reader"
end

-- The same reasons of the articles saved from Safari, where the sentence above speaks of an edition
local SAVED_SAID = {
    bad_json = "The articles that arrived can't be read: try again",
    bad_shape = "The articles that arrived can't be read: try again",
    bad_version = "The articles are of a newer kind: update the plugin",
}
for _i, why in ipairs{ "not_written", "not_renamed", "missing", "no_photo" } do -- newssaved.lua's
    SAVED_SAID[why] = "The articles can't be saved on the reader"
end

-- A job's errors, by the server's name for them (server/news/jobs.py, claude.py)
local JOB_SAID = {
    claude_auth = "The server can't use Claude Code: its token needs renewing",
    claude_limit = "The server reached the limit of its Claude subscription",
    claude_failed = "Claude Code failed on the server: try again",
    no_token = "The server has no token for Claude Code",
    cannot_start = "The server can't start Claude Code",
    timeout = "Claude Code took too long: try again later",
    secret_in_answer = "The server threw away Claude's answer: try again",
    no_items = "The server found no news for an edition",
    bad_selection = "The server couldn't choose the news: try again",
    failed = "The server couldn't make the edition: try again",
}

-- What a sentence may show in brackets, as said at the top: an HTTP code, one to three
-- digits (a number or its text), or a server's name for an error. Anything else is never
-- cleaned into one: it is not shown at all.
local function httpCode(v)
    if type(v) == "number" then v = tostring(v) end
    if type(v) == "string" and v:match("^[0-9][0-9]?[0-9]?$") then return v end
end

local function serverName(v)
    if isName(v) then return v end
end

-- `plain` without a code, `coded` (with %1) with one
local function withCode(code, plain, coded)
    if code then return T(_(coded), code) end
    return _(plain)
end

local function jobSentence(name)
    if name == nil then name = "failed" end
    local said = JOB_SAID[name]
    if said then return _(said) end
    return withCode(serverName(name), "The server couldn't make the edition: try again",
        "The server didn't make the edition (%1)")
end

--- The sentence for the status line, for `why` as this app's modules give it, with its
--- detail. A job that ended in error is ("job", the job's `error`), and only that: a job's
--- error name given as `why` is an unknown reason (no_token and timeout are the app's own).
--- An unknown reason has the general sentence, with nothing in brackets.
function NewsClient.sentence(why, detail)
    if why == "job" then return jobSentence(detail) end
    if why == "not_found" then
        if detail == "no_edition" then return _("The server doesn't have that edition") end
        return _("The server didn't find what was asked")
    end
    if why == "server_error" then
        return withCode(httpCode(detail), "Error on the server: try again later",
            "Error on the server (%1): try again later")
    end
    if why == "bad_answer" then
        return withCode(httpCode(detail), "Unexpected answer from the server",
            "Unexpected answer from the server (%1)")
    end
    local said = type(why) == "string" and SAID[why]
    if said then return _(said) end
    return _("Something went wrong")
end

--- The same for the articles saved from Safari.
function NewsClient.savedSentence(why, detail)
    local said = type(why) == "string" and SAVED_SAID[why]
    if said then return _(said) end
    return NewsClient.sentence(why, detail)
end

-- Scrub -------------------------------------------------------------------------------------

-- What scrub looks for: { text, whether in any case }. The address's parts come from it as
-- written, without trusting its shape.
local function secrets(config)
    local found = {}
    if type(config) ~= "table" then return found end
    local token, url = config.token, config.url
    if type(token) == "string" and token ~= "" then found[#found + 1] = { token, false } end
    if type(url) == "string" then
        local lower = url:lower()
        local scheme, rest = lower:match("^(%a[%w+.-]*://)(.*)$")
        local authority = (rest or lower):match("^[^/?#]*")
        local hostPort = authority:match("([^@]*)$") -- after a user and a password, if any
        local host = hostPort:match("^[^:]*")
        local parts = { authority, hostPort, host }
        if scheme then parts[#parts + 1] = scheme .. authority end
        for _i, part in ipairs(parts) do
            if part ~= "" then found[#found + 1] = { part, true } end
        end
    end
    return found
end

--- `text` with the token, the server's name (with its port or without, in any case) and its
--- whole address each put as MARK; "" for a text that isn't a string. Every place where one
--- of them is found, overlapping or one inside another, goes whole.
function NewsClient.scrub(config, text)
    if type(text) ~= "string" then return "" end
    local spans, lower = {}, nil
    for _i, secret in ipairs(secrets(config)) do
        local s, anycase = secret[1], secret[2]
        if anycase then lower = lower or text:lower() end
        local subject = anycase and lower or text
        local at = subject:find(s, 1, true)
        while at do
            spans[#spans + 1] = { at, at + #s - 1 }
            at = subject:find(s, at + 1, true)
        end
    end
    if #spans == 0 then return text end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local out, from, i = {}, 1, 1
    while i <= #spans do
        local start, stop = spans[i][1], spans[i][2]
        i = i + 1
        while i <= #spans and spans[i][1] <= stop + 1 do
            stop = math.max(stop, spans[i][2])
            i = i + 1
        end
        out[#out + 1] = text:sub(from, start - 1)
        out[#out + 1] = NewsClient.MARK
        from = stop + 1
    end
    out[#out + 1] = text:sub(from)
    return table.concat(out)
end

return NewsClient
