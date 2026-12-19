-- PocKoBook: the News app's settings file (pockobook/newsconfig.lua) and its requests to the
-- home server with the reading of the answers (pockobook/newsclient.lua). No network here:
-- the answers are the server's own, copied as text from its tests (server/tests/
-- test_news_app.py and test_news_jobs.py; a running and a failed job built on the shape
-- Jobs.get gives), then broken in every way an answer can be. Every function also meets
-- hostile input, and must never raise on it.
--
-- No real address and no real token: casa.example and made-up tokens.
-- From the repository's root:   luajit prove/prova-news-richieste.lua

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        os.exit(1)
    end
end

local Fake = dofile("prove/finto-koreader.lua")
Fake.install()
local json = package.loaded["json"]

local NewsConfig = require("pockobook/newsconfig")
local NewsClient = require("pockobook/newsclient")
local NewsEdition = require("pockobook/newsedition")

-- nil in a list: ipairs would stop at a real one
local NIL = {}
local function v(x) if x == NIL then return nil end return x end

-- Characters of a UTF-8 string
local function chars(s)
    local n = 0
    for _c in s:gmatch("[^\128-\191]") do n = n + 1 end
    return n
end

-- The settings file -------------------------------------------------------------------------
local dir = os.tmpname()
os.remove(dir)
os.execute("mkdir -p '" .. dir .. "'")
local path = dir .. "/pockobook-news.lua"
local function write(text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end
local function read(text)
    if text then write(text) end
    return NewsConfig.read(dir)
end
local function why(text) return select(2, read(text)) end
local function with(url, token)
    local function lua(v)
        if v == nil then return "nil" end
        if type(v) == "string" then return string.format("%q", v) end
        return tostring(v)
    end
    return "return { url = " .. lua(url) .. ", token = " .. lua(token) .. " }"
end

check(NewsConfig.FILE == "pockobook-news.lua", "the file's name")
check(why() == "no_file", "no file: no_file")
check(select(2, NewsConfig.read(dir .. "/nowhere")) == "no_file", "no folder: no_file")
check(select(2, NewsConfig.read(nil)) == "no_file", "no folder given: no_file")

-- The example as the user has it on the reader
local example = assert(io.open("examples/pockobook-news.lua", "rb")):read("*a")
local config, err = read(example)
check(config and err == nil, "the example is read: " .. tostring(err))
check(config.url == "https://news.example" and config.token == "finto-token-da-sostituire", "the example's values")
local keys = 0
for _k in pairs(config) do keys = keys + 1 end
check(keys == 2, "url and token, nothing else")

config = assert(read('return { url = "https://Casa.Example:8443/", token = "finto-%-.[x]", other = 1, [1] = 2 }'))
check(config.url == "https://casa.example:8443", "the host lowercased, one trailing / dropped: " .. config.url)
check(config.token == "finto-%-.[x]" and config.other == nil and config[1] == nil, "extra fields ignored")
check(read(with("HTTPS://CASA.EXAMPLE", "finto")).url == "https://casa.example", "the scheme in capitals too")
check(read(with("https://casa.example:1", "finto")).url == "https://casa.example:1", "port 1")
check(read(with("https://casa.example:65535", "finto")).url == "https://casa.example:65535", "port 65535")
check(read(with("https://192.168.1.10:8443", "finto")).url == "https://192.168.1.10:8443", "an IPv4 address")
check(read(with("https://a-b.c-d.example", "finto")).url == "https://a-b.c-d.example", "hyphens inside labels")
local long_host = ("a"):rep(63) .. "." .. ("b"):rep(63) .. "." .. ("c"):rep(63) .. "." .. ("d"):rep(55)
check(#("https://" .. long_host) == 255, "the longest address built")
check(read(with("https://" .. long_host, "finto")), "an address of 255 bytes")
check(why(with("https://" .. long_host .. "d", "finto")) == "bad_url", "an address of 256 bytes")
print("config, good: ok")

-- Files that aren't a settings table
for _i, case in ipairs{
    { "a syntax error", "return { url = " },
    { "raises", 'error("nope")' },
    { "returns a string", 'return "https://casa.example"' },
    { "returns nothing", "" },
    { "returns nil", "return nil" },
    { "returns a number", "return 5" },
    { "a function of the plugin's world", "return { url = tostring(1), token = 'finto' }" },
    { "the string library by name", "return { url = string.lower('X'), token = 'finto' }" },
    { "asks to exit", "os.exit(7) return {}" },
    { "asks to run a command", "os.execute('touch " .. dir .. "/ran') return {}" },
    { "asks for a module", "require('ffi') return {}" },
    { "loops for ever (a hang here: the JIT compiled the loop, which the hook can't stop)", "while true do end return {}" },
    { "loops in a function", "local function f() local x = 0 repeat x = x + 1 until false end f() return {}" },
    { "calls itself for ever", "local function f() return f() end return f()" },
    { "recurses until the stack is gone", "local function f() return 1 + f() end return { url = f() }" },
    { "fills memory", "local t = {} for i = 1, 1e9 do t[i] = i end return t" },
} do
    check(why(case[2]) == "bad_file", case[1] .. ": bad_file")
end
check(io.open(dir .. "/ran") == nil, "no command ran")
check(debug.gethook() == nil, "no hook left behind")
-- A hook set before is given back
local function mine() end
debug.sethook(mine, "", 1e9)
check(why("while true do end") == "bad_file", "a loop under someone's hook")
check(debug.gethook() == mine, "their hook given back")
debug.sethook()
-- Precompiled: refused, only text is loaded
check(why(string.dump(function() return { url = "https://casa.example", token = "finto" } end)) == "bad_file",
    "bytecode: bad_file")
-- Over 64 KB, even a good table
local pad = "\n-- " .. ("x"):rep(80)
local body = with("https://casa.example", "finto")
local over = body .. pad:rep(math.ceil((64 * 1024 - #body) / #pad) + 1)
check(#over > 64 * 1024 and why(over) == "bad_file", "over 64 KB: bad_file")
local under = body .. ("\n"):rep(64 * 1024 - #body)
check(#under == 64 * 1024 and read(under), "64 KB exactly: read")
-- A folder where the file should be
os.remove(path)
os.execute("mkdir '" .. path .. "'")
check(why() == "bad_file", "a folder: bad_file")
os.execute("rmdir '" .. path .. "'")
print("config, bad files: ok")

-- The address
check(why("return { token = 'finto' }") == "no_url", "no url: no_url")
check(why(with("", "finto")) == "no_url", "empty url: no_url")
check(why("return {}") == "no_url", "nothing: no_url first")
for _i, url in ipairs{
    5, true, "http://casa.example", "ftp://casa.example", "file:///etc/passwd", "https:/casa.example",
    "https:casa.example", "//casa.example", "casa.example", "https://", "https:///x",
    "https://user@casa.example", "https://user:pw@casa.example", "https://casa.example@other.example",
    "https://casa.example/path", "https://casa.example/v1", "https://casa.example//",
    "https://casa.example?x=1", "https://casa.example/?x", "https://casa.example#x",
    "https://casa .example", " https://casa.example", "https://casa.example ",
    "https://casa.example\r\n", "https://casa.example\n", "https://casa.example\t", "https://casa.example\0",
    "https://casa.example\0.evil", "https://casa\\example", "https://casa.example\\", "https://casa%2eexample",
    "https://%63asa.example", "https://.casa.example", "https://casa.example.", "https://-casa.example",
    "https://casa.example-", "https://casa..example", "https://casa-.example", "https://casa.-example",
    "https://café.example", "https://casa_x.example", "https://[::1]", "https://[::1]:8443",
    "https://casa.example:", "https://casa.example:0", "https://casa.example:65536", "https://casa.example:99999",
    "https://casa.example:08443", "https://casa.example:+443", "https://casa.example:-1",
    "https://casa.example:443a", "https://casa.example:1e3", "https://casa.example:443:443",
    "https://casa.example:４４３", "https://" .. ("a"):rep(64) .. ".example",
    "https://casa.example:" .. ("1"):rep(300),
} do
    check(why(with(url, "finto")) == "bad_url", "bad_url: " .. tostring(url):gsub("%c", "?"))
end
check(why("return { url = {}, token = 'finto' }") == "bad_url", "a table as url: bad_url")
check(NewsConfig.address("https://casa.example/") == "https://casa.example", "address: trailing / dropped")
check(NewsConfig.address(nil) == nil and NewsConfig.address({}) == nil, "address: not a string")
print("config, address: ok")

-- The token
check(why(with("https://casa.example", nil)) == "no_token", "no token: no_token")
check(why(with("https://casa.example", "")) == "no_token", "empty token: no_token")
for _i, case in ipairs{
    { "a number", "5" }, { "a boolean", "true" }, { "a table", "{}" },
    { "a space", '"fin to"' }, { "a newline", '"finto\\n"' }, { "a CR", '"finto\\r"' }, { "a tab", '"fin\\tto"' },
    { "a NUL", '"fin\\0to"' }, { "only spaces", '"   "' }, { "513 bytes", '"' .. ("x"):rep(513) .. '"' },
    { "a non-breaking space", '"fin\194\160to"' }, { "a letter not ASCII", '"fintò"' }, { "DEL", '"fin\\127to"' },
} do
    check(why('return { url = "https://casa.example", token = ' .. case[2] .. " }") == "bad_file",
        "token " .. case[1] .. ": bad_file")
end
check(read(with("https://casa.example", ("x"):rep(512))), "a token of 512 bytes")
check(NewsConfig.isToken("finto-%-.[x]") and not NewsConfig.isToken("") and not NewsConfig.isToken(nil),
    "isToken")
os.remove(path)
os.remove(dir)
print("config, token: ok")

-- Requests ----------------------------------------------------------------------------------
local TOKEN = "finto-%-.[tok]en"
local URL = "https://casa.example:8443"
local cfg = { url = URL, token = TOKEN }
local EDITION = "2026-12-15-0630"
local PHOTO = "0123456789ab.jpg"
local JOB = "0123456789abcdef0123456789abcdef"

local function exact(req, method, url, what)
    check(type(req) == "table", what .. ": a request")
    local n = 0
    for _k in pairs(req) do n = n + 1 end
    check(n == 4 and req.method == method and req.url == url and req.home == true, what .. ": method, url, home")
    local h = 0
    for _k in pairs(req.headers) do h = h + 1 end
    check(h == 1 and req.headers.Authorization == "Bearer " .. TOKEN, what .. ": the one header")
end
exact(NewsClient.health(cfg), "GET", URL .. "/v1/health", "health")
-- No request for the server's list of editions: the app keeps one edition, and never lists them
check(NewsClient.editions == nil and NewsClient.MAX_EDITIONS == nil, "no list of editions asked")
exact(NewsClient.edition(cfg, "latest"), "GET", URL .. "/v1/editions/latest", "latest")
exact(NewsClient.edition(cfg, EDITION), "GET", URL .. "/v1/editions/" .. EDITION, "an edition")
exact(NewsClient.photo(cfg, EDITION, PHOTO), "GET", URL .. "/v1/editions/" .. EDITION .. "/img/" .. PHOTO, "a photo")
exact(NewsClient.refresh(cfg), "POST", URL .. "/v1/refresh", "refresh")
exact(NewsClient.job(cfg, JOB), "GET", URL .. "/v1/jobs/" .. JOB, "a job")
local SAVED = "0123456789cd"
exact(NewsClient.saved(cfg), "GET", URL .. "/v1/saved", "the saved articles")
exact(NewsClient.savedPhoto(cfg, SAVED, PHOTO), "GET", URL .. "/v1/saved/" .. SAVED .. "/img/" .. PHOTO,
    "a saved article's picture")
exact(NewsClient.health({ url = "https://casa.example", token = TOKEN }), "GET", "https://casa.example/v1/health",
    "without a port")

local function refused(reason, what, value, got)
    check(value == nil and got == reason, what .. ": " .. tostring(got))
end
for _i, name in ipairs{
    NIL, 5, {}, true, "", "LATEST", "latest/", "../latest", "2026-12-15", "2026-12-15-0630/..", "..",
    "2026-12-15-0630%2F", "2026-12-15-0630/img/x", "2026-12-15-0630\n", "2026-12-15-0630 ", " 2026-12-15-0630",
    "2026-12-15-0630.parziale", "２０２６-12-15-0630", "2026-12-15-0630?x", "2026-12-15-0630#", "2026/12/15/0630",
} do
    refused("bad_name", "edition " .. tostring(name), NewsClient.edition(cfg, v(name)))
    refused("bad_name", "photo of edition " .. tostring(name), NewsClient.photo(cfg, v(name), PHOTO))
end
refused("bad_name", "a photo of latest", NewsClient.photo(cfg, "latest", PHOTO))
for _i, file in ipairs{
    NIL, 5, "", "../x.jpg", "0123456789AB.jpg", "0123456789ab.jpg/x", "0123456789ab.png", "0123456789ab",
    "0123456789ab.jpg\0", "%2e%2e.jpg", "0123456789ab.foto", "0123456789abc.jpg", "x/0123456789ab.jpg",
} do
    refused("bad_name", "photo file " .. tostring(file), NewsClient.photo(cfg, EDITION, v(file)))
    refused("bad_name", "saved picture " .. tostring(file), NewsClient.savedPhoto(cfg, SAVED, v(file)))
end
for _i, id in ipairs{ NIL, 5, {}, "", "..", EDITION, SAVED:upper(), SAVED .. "0", SAVED .. "/", SAVED .. "\n", "../" .. SAVED } do
    refused("bad_name", "picture of the saved article " .. tostring(id), NewsClient.savedPhoto(cfg, v(id), PHOTO))
end
for _i, job in ipairs{
    NIL, 5, "", JOB:sub(2), JOB .. "0", JOB:upper(), "../" .. JOB:sub(4), JOB:sub(2) .. "%", JOB:sub(2) .. "/",
    JOB:sub(2) .. "\n", ("g"):rep(32),
} do
    refused("bad_name", "job " .. tostring(job), NewsClient.job(cfg, v(job)))
end
for _i, bad in ipairs{
    "nil", "a string", "{}", "no token", "no url", "a path", "capitals", "a space in the token", "a number as token",
} do
    local c = ({
        ["nil"] = false, ["a string"] = URL, ["{}"] = {}, ["no token"] = { url = URL },
        ["no url"] = { token = TOKEN }, ["a path"] = { url = URL .. "/v1", token = TOKEN },
        ["capitals"] = { url = "https://CASA.example", token = TOKEN },
        ["a space in the token"] = { url = URL, token = "fin to" }, ["a number as token"] = { url = URL, token = 5 },
    })[bad] or nil
    for name, req in pairs{
        health = function() return NewsClient.health(c) end,
        edition = function() return NewsClient.edition(c, EDITION) end,
        photo = function() return NewsClient.photo(c, EDITION, PHOTO) end,
        refresh = function() return NewsClient.refresh(c) end,
        job = function() return NewsClient.job(c, JOB) end,
        saved = function() return NewsClient.saved(c) end,
        savedPhoto = function() return NewsClient.savedPhoto(c, SAVED, PHOTO) end,
    } do
        refused("bad_config", name .. " with config " .. bad, req())
    end
end
print("requests: ok")

-- Answers, as the server gives them --------------------------------------------------------
local NOW = 1797312600
local HEALTH = '{"ok": true, "model": "haiku", "effort": "high", "latest": "2026-12-15-0630", '
    .. '"last_failure": {"at": 1797312600, "kind": "morning", "error": "claude_failed", "detail": null}, '
    .. '"running": true, "source_failures": {"at": 1797312600, "sources": {"il-post": "http_403"}}}'
local EDITIONS = '{"editions": [{"id": "2026-12-15-0630", "made": 1797312600, "kind": "morning", "articles": 2}, '
    .. '{"id": "2026-12-14-1730", "made": 1797265800, "kind": "morning", "articles": 2}]}'
-- (the server's list, which the app no longer reads: an answer it doesn't know, bad_answer)
local REFRESH = '{"job": "ffffffffffffffffffffffffffffffff"}'
local JOB_DONE = '{"state": "done", "kind": "extra", "phase": null, "done": 3, "total": 3, '
    .. '"edition": "2026-12-15-0630", "changed": true, "left_out": 1, '
    .. '"failures": [{"source": "il-post", "error": "http_403"}], "warnings": ["progress:KeyError"], '
    .. '"error": null, "detail": null}'
local JOB_QUEUED = '{"state": "queued", "kind": "extra", "phase": null, "done": null, "total": null, '
    .. '"edition": null, "changed": null, "left_out": null, "failures": null, "warnings": null, '
    .. '"error": null, "detail": null}'
local JOB_RUNNING = '{"state": "running", "kind": "extra", "phase": "write", "done": 7, "total": 22, '
    .. '"edition": null, "changed": null, "left_out": null, "failures": null, "warnings": null, '
    .. '"error": null, "detail": null}'
local JOB_UNCHANGED = '{"state": "done", "kind": "extra", "phase": "layout", "done": 1, "total": 1, '
    .. '"edition": "2026-12-15-0630", "changed": false, "left_out": null, "failures": [], "warnings": [], '
    .. '"error": null, "detail": null}'
local JOB_FAILED = '{"state": "error", "kind": "extra", "phase": "choose", "done": 0, "total": 1, '
    .. '"edition": null, "changed": null, "left_out": null, "failures": null, "warnings": null, '
    .. '"error": "claude_auth", "detail": "Claude Code: token expired"}'

local health = assert(NewsClient.read("health", 200, HEALTH))
check(health.latest == EDITION and health.running == true, "health: latest, running")
check(health.last_failure and health.last_failure.at == NOW and health.last_failure.kind == "morning"
    and health.last_failure.error == "claude_failed" and health.last_failure.detail == nil, "health: last failure")
check(NewsClient.read("health", 200, '{"ok": true}').latest == nil, "health: nothing else needed")

check(NewsClient.read("editions", 200, EDITIONS) == nil and select(2, NewsClient.read("editions", 200, EDITIONS))
    == "bad_answer", "the server's list: not read, bad_answer")
check(NewsClient.read("refresh", 202, REFRESH) == ("f"):rep(32), "refresh: the job's name")
check(NewsClient.read("refresh", 200, REFRESH) == ("f"):rep(32), "refresh: 200 is as good")

local job = assert(NewsClient.read("job", 200, JOB_DONE))
check(job.state == "done" and job.kind == "extra" and job.phase == nil and job.done == 3 and job.total == 3
    and job.edition == EDITION and job.changed == true and job.error == nil and job.detail == nil, "a job done")
job = assert(NewsClient.read("job", 200, JOB_QUEUED))
check(job.state == "queued" and job.done == nil and job.edition == nil and job.changed == nil, "a job queued")
job = assert(NewsClient.read("job", 200, JOB_RUNNING))
check(job.state == "running" and job.phase == "write" and job.done == 7 and job.total == 22, "a job running")
job = assert(NewsClient.read("job", 200, JOB_UNCHANGED))
check(job.state == "done" and job.changed == false, "a job done with nothing new")
job = assert(NewsClient.read("job", 200, JOB_FAILED))
check(job.state == "error" and job.error == "claude_auth" and job.detail == "Claude Code: token expired"
    and job.edition == nil, "a job failed")
local keys_of_job = {}
for k in pairs(assert(NewsClient.read("job", 200, JOB_DONE))) do keys_of_job[#keys_of_job + 1] = k end
for _i, k in ipairs(keys_of_job) do
    check(({ state = 1, kind = 1, phase = 1, done = 1, total = 1, edition = 1, changed = 1, error = 1, detail = 1 })[k],
        "a job has only the fields asked: " .. k)
end

-- The edition and a photo
local file = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
local edition_text = file:read("*a")
file:close()
local ed = NewsClient.read("edition", 200, edition_text)
check(type(ed) == "table" and ed.id == EDITION and ed.count == 9, "edition: NewsEdition.read's")
local v2 = edition_text:gsub('"v": ?1', '"v": 2', 1)
check(select(2, NewsClient.read("edition", 200, v2)) == "bad_version", "edition of a newer version: bad_version")
check(select(2, NewsClient.read("edition", 200, edition_text:sub(1, 100))) == "bad_json", "an edition cut short")
local collection = NewsClient.read("saved", 200, '{"version": 1, "articles": [], "pending": 2, "failed": []}')
check(type(collection) == "table" and collection.pending == 2, "saved: NewsSaved.read's")
check(select(2, NewsClient.read("saved", 200, '{"version": 2}')) == "bad_version", "saved of a newer version: bad_version")
check(select(2, NewsClient.read("saved", 200, '{"version": 1}')) == "bad_shape", "saved of another shape: bad_shape")
local JPEG = "\255\216\255\224 jpeg \0\1\128 1a22ffeee0ad"
check(NewsClient.read("photo", 200, JPEG) == JPEG, "photo: its bytes")
check(select(2, NewsClient.read("photo", 200, "<html>login</html>")) == "bad_answer", "photo: not a JPEG")
check(select(2, NewsClient.read("photo", 200, "")) == "bad_answer", "photo: empty")
check(select(2, NewsClient.read("photo", 200, JPEG .. ("x"):rep(NewsClient.MAX_PHOTO))) == "bad_answer",
    "photo: over MAX_PHOTO")
print("answers, as given: ok")

-- Codes
local function answer(what, code, body)
    local value, reason, detail = NewsClient.read(what, code, body)
    check(value == nil, what .. " " .. tostring(code) .. ": no value")
    return reason, detail
end
for _i, what in ipairs{ "health", "edition", "photo", "refresh", "job", "saved" } do
    local r, d = answer(what, 401, '{"error": "unauthorized"}')
    check(r == "bad_token" and d == nil, what .. " 401: bad_token")
    check(answer(what, 401, nil) == "bad_token", what .. " 401 with no body")
    r, d = answer(what, 404, '{"error": "not_found"}')
    check(r == "not_found" and d == "not_found", what .. " 404: not_found, the server's name for it")
    r, d = answer(what, 404, "<html>not here</html>")
    check(r == "not_found" and d == nil, what .. " 404 with HTML: not_found, no detail")
    r, d = answer(what, 404, '{"error": "Bad Thing\\n<b>"}')
    check(r == "not_found" and d == nil, what .. " 404, a name that isn't one: no detail")
    r, d = answer(what, 500, '{"error": "failed"}')
    check(r == "server_error" and d == 500, what .. " 500: server_error, 500")
    r, d = answer(what, 502, "<html>Bad Gateway</html>")
    check(r == "server_error" and d == 502, what .. " 502: server_error, 502")
    r, d = answer(what, 599, nil)
    check(r == "server_error" and d == 599, what .. " 599")
    for _j, code in ipairs{ 100, 303, 301, 302, 304, 400, 403, 405, 413, 418, 429 } do
        r, d = answer(what, code, '{"error": "x"}')
        check(r == "bad_answer" and d == code, what .. " " .. code .. ": bad_answer, the code")
    end
    for _j, code in ipairs{ "200", "abc", {}, true, 200.5, -1, 0, 99, 600, 1e9, 1 / 0, -1 / 0, 0 / 0 } do
        r, d = answer(what, code, HEALTH)
        check(r == "bad_answer" and d == nil, what .. " code " .. tostring(code) .. ": bad_answer")
    end
    check(answer(what, nil, HEALTH) == "no_answer", what .. " no code: no_answer")
end
check(select(3, NewsClient.read("edition", 404, '{"error": "no_edition"}')) == "no_edition", "no_edition")
check(select(3, NewsClient.read("job", 404, '{"error": "no_job"}')) == "no_job", "no_job")
print("answers, codes: ok")

-- Bodies that aren't what is expected
local function bad(what, body, label)
    local value, reason = NewsClient.read(what, 200, body)
    check(value == nil and reason == "bad_answer", what .. ", " .. label .. ": bad_answer, " .. tostring(reason))
end
for _i, what in ipairs{ "health", "refresh", "job" } do
    for label, body in pairs{
        ["nil"] = false, number = 5, table = {}, empty = "", null = "null", array = "[]", object = "{}",
        ["array of objects"] = "[{}]", string = '"x"', truncated = "{\"ok\": tr", html = "<html></html>",
        ["not utf-8"] = "\255\254", ["a NUL"] = "{\0}", number_text = "200",
    } do
        bad(what, body or nil, label)
    end
end
bad("health", '{"ok": false}', "ok false")
bad("health", '{"ok": "true"}', "ok as text")
bad("health", '[{"ok": true}]', "an array around it")
bad("refresh", '{"job": "../x"}', "job a path")
bad("refresh", '{"job": 5}', "job a number")
bad("refresh", '{"job": "' .. JOB:upper() .. '"}', "job in capitals")
bad("refresh", '{"job": null}', "job null")
bad("job", '{"state": "finished"}', "an unknown state")
bad("job", '{"kind": "extra"}', "no state")
bad("job", '{"state": 1}', "state a number")
bad("job", '[{"state": "done"}]', "an array around it")
-- Over 1 MB: refused without being parsed
local decoded = 0
local real_decode = json.decode
json.decode = function(...) decoded = decoded + 1 return real_decode(...) end
local big = '{"ok": true, "pad": "' .. ("x"):rep(1024 * 1024) .. '"}'
for _i, what in ipairs{ "health", "refresh", "job" } do
    bad(what, big, "over 1 MB")
    bad(what, ("x"):rep(10 * 1024 * 1024), "10 MB")
end
local r404 = select(2, NewsClient.read("job", 404, big))
check(r404 == "not_found", "a 404 over 1 MB: not_found")
check(decoded == 0, "nothing over 1 MB was decoded")
json.decode = real_decode
check(NewsClient.read("health", 200, '{"ok": true, "pad": "' .. ("x"):rep(1024 * 1024 - 30) .. '"}'),
    "just under 1 MB: read")
-- Nested deep enough to break a parser
local deep = ("["):rep(200000) .. ("]"):rep(200000)
for _i, what in ipairs{ "health", "refresh", "job" } do
    bad(what, deep, "nested 200000 deep")
end
print("answers, bad bodies: ok")

-- Fields in a good shape but out of bounds
local function job_with(fields)
    local obj = json.decode(JOB_RUNNING)
    for k, v in pairs(fields) do obj[k] = v end
    return assert(NewsClient.read("job", 200, json.encode(obj)))
end
for _i, v in ipairs{ -1, 1.5, 2 ^ 31, 1e300, "7", true, {} } do
    local j = job_with{ done = v, total = v }
    local ok = (j.done == nil or (j.done >= 0 and j.done <= 2 ^ 31 - 1 and j.done == math.floor(j.done)))
    check(ok and (v ~= 1.5 or j.done == 1), "done " .. tostring(v) .. ": whole and in range, or absent")
end
check(job_with{ done = 2 ^ 31 - 1 }.done == 2 ^ 31 - 1, "done 2^31 - 1 kept")
local j = job_with{ phase = ("è"):rep(300), kind = "a\nb\r\tc", error = "\255\254", detail = ("x"):rep(5000) }
check(chars(j.phase) == 200 and j.phase:sub(-3) == "…", "phase capped at 200 characters")
check(j.kind == "a b  c", "kind on one line")
check(j.error == "failed", "an error that isn't UTF-8: failed")
check(chars(j.detail) == 200, "detail capped")
j = job_with{ edition = "../2026-12-15-0630", changed = "yes" }
check(j.edition == nil and j.changed == nil, "an edition that isn't a name, changed not a boolean: absent")
j = job_with{ phase = 5, kind = {}, error = true }
check(j.phase == nil and j.kind == nil and j.error == "failed", "texts of the wrong type: absent, an error failed")
-- A job's error is a code in the server's shape ([a-z_], at most 40), never free text
for _i, e in ipairs{ "Claude Code: token expired", "Bearer 3f9a0c2e", "new-reason", "Claude_auth", "claude auth",
    ("a"):rep(41), "", "x1" } do
    check(job_with{ error = e }.error == "failed", "a job's error not a code: failed, " .. e)
end
check(job_with{ error = ("a"):rep(40) }.error == ("a"):rep(40), "a code of 40")
check(job_with{ error = "claude_limit" }.error == "claude_limit", "a code")
check(job_with{}.error == nil, "no error: absent")
-- One line: Unicode's line breaks too
j = job_with{ phase = "a\226\128\168b\226\128\169c\194\133d" }
check(j.phase == "a b c d", "U+2028, U+2029, U+0085 as spaces: " .. tostring(j.phase))
-- Health's numbers come from the server's clock: a fraction is cut
local h = assert(NewsClient.read("health", 200,
    '{"ok": true, "latest": "x/../y", "running": "no", "last_failure": {"at": 1797312600.75, "kind": 5}}'))
check(h.latest == nil and h.running == nil and h.last_failure.at == NOW and h.last_failure.kind == nil,
    "health: odd fields absent, the time whole")
h = assert(NewsClient.read("health", 200, '{"ok": true, "last_failure": {"at": 1, "error": "Token tok-ABC refused"}}'))
check(h.last_failure.error == "failed", "health: a last failure's error not a code: failed")
check(NewsClient.read("health", 200, '{"ok": true, "last_failure": [1, 2]}').last_failure == nil,
    "health: a last failure that is an array")
print("answers, bounds: ok")

-- KOReader's json (LuaJSON) decodes a null to a function and reads NaN and Infinity
local given
package.loaded["json"] = { decode = function() return given end }
package.loaded["pockobook/newsclient"] = nil
local Given = require("pockobook/newsclient")
local null = function() end
given = { state = "running", kind = null, phase = null, done = 0 / 0, total = 1 / 0, edition = null,
    changed = null, error = null, detail = null }
j = assert(Given.read("job", 200, "{}"))
check(j.kind == nil and j.phase == nil and j.done == nil and j.total == nil and j.edition == nil
    and j.changed == nil, "LuaJSON: nulls and NaN absent")
given = { ok = true, latest = null, running = null, last_failure = null }
check(Given.read("health", 200, "{}"), "LuaJSON: health with nulls")
given = { job = null }
check(select(2, Given.read("refresh", 200, "{}")) == "bad_answer", "LuaJSON: refresh with a null")
package.loaded["json"] = json
package.loaded["pockobook/newsclient"] = NewsClient
print("answers, luajson: ok")

-- Never raises, and what comes out is bounded
local function bounded(v, depth)
    if type(v) == "string" then
        check(NewsEdition.isUtf8(v) and not v:find("%c") and chars(v) <= 200, "a string out: " .. v:sub(1, 40))
    elseif type(v) == "number" then
        check(v >= 0 and v <= 2 ^ 31 - 1 and v == math.floor(v), "a number out: " .. tostring(v))
    elseif type(v) == "table" and depth < 4 then
        for _k, x in pairs(v) do bounded(x, depth + 1) end
    end
end
local bodies = { NIL, 5, {}, "", "null", "[]", "{}", HEALTH, EDITIONS, REFRESH, JOB_DONE, JOB_FAILED, deep,
    "\255", ("{"):rep(1000), '{"editions": [' .. ("[]"):rep(10) .. "]}", '{"state": "done", "done": 1e400}' }
local codes = { NIL, 200, 202, 204, 301, 401, 404, 500, 503, "200", {}, -5, 0 / 0 }
for _i, what in ipairs{ "health", "editions", "edition", "photo", "refresh", "job", "other", NIL, 5 } do
    what = v(what)
    for c = 1, #codes do
        for b = 1, #bodies do
            local ok, value, reason, detail = pcall(NewsClient.read, what, v(codes[c]), v(bodies[b]))
            check(ok, "read raised: " .. tostring(what) .. " " .. tostring(codes[c]) .. " " .. tostring(value))
            check(value ~= nil or type(reason) == "string", "a value or a reason")
            check(detail == nil or type(detail) == "number" or type(detail) == "string", "detail")
            if what ~= "photo" and what ~= "edition" then bounded(value, 0) end
        end
    end
end
print("answers, never raises: ok")

-- Sentences ---------------------------------------------------------------------------------
local WHYS = {
    -- NewsConfig.read
    "no_file", "bad_file", "no_url", "bad_url", "no_token",
    -- the requests and NewsClient.read
    "bad_name", "bad_config", "no_answer", "bad_token", "not_found", "server_error", "bad_answer",
    -- NewsEdition.read, through read("edition")
    "too_big", "bad_json", "bad_shape", "bad_version",
    -- the network and the tunnel (later tasks)
    "no_network", "no_wifi", "not_home", "tailscale_off", "certificate", "stopped", "timeout",
}
-- A made-up token as the server's are (hex), and the server's name with and without its dots
local HEX = "3f9a0c2e7b5d41e8a6c09f12b4d7e3a5"
local function secretFree(s, what)
    check(not s:find(HEX:sub(1, 6), 1, true) and not s:find(TOKEN, 1, true), what .. ": no token: " .. s)
    -- (not "casa" alone: it is in the sentence for not_home, «da casa»)
    for _i, part in ipairs{ "casa.example", "casaexample", "example", "8443" } do
        check(not s:lower():find(part, 1, true), what .. ": no host: " .. s)
    end
end
local said = {}
for _i, w in ipairs(WHYS) do
    for _j, detail in ipairs{ false, 500, "no_edition" } do
        local s = NewsClient.sentence(w, detail or nil)
        check(type(s) == "string" and s ~= "" and not s:find("%c"), w .. ": a sentence on one line")
        check(chars(s) <= 62, w .. ": short enough for the status line: " .. s .. " (" .. chars(s) .. ")")
        secretFree(s, w)
        check(not s:find("Something went wrong", 1, true) and not s:find("Qualcosa", 1, true), w .. ": not the generic one")
    end
    said[w] = NewsClient.sentence(w)
end
check(said.no_file == "Manca il file con l'indirizzo del server", "no_file, the plan's words")
check(NewsClient.sentence("server_error", 503):find("503", 1, true), "server_error shows its code")
check(NewsClient.sentence("bad_answer", 302):find("302", 1, true), "bad_answer shows its code")
check(not NewsClient.sentence("bad_answer"):find("%(%)"), "bad_answer with no code: no empty brackets")
check(NewsClient.sentence("not_found", "no_edition") ~= NewsClient.sentence("not_found"),
    "not_found: an edition not there said apart")
-- The saved articles' reasons: the same sentences, but that none speaks of an edition
for _i, w in ipairs(WHYS) do
    local s = NewsClient.savedSentence(w)
    check(not s:find("edizione", 1, true) and chars(s) <= 62, w .. ": of articles: " .. s)
    if not said[w]:find("edizione", 1, true) then check(s == said[w], w .. ": the same: " .. s) end
end
for _i, w in ipairs{ "not_written", "not_renamed" } do
    check(NewsClient.savedSentence(w) == "Non riesco a salvare gli articoli sul lettore", w .. ": of articles")
end
check(NewsClient.savedSentence("server_error", 503) == NewsClient.sentence("server_error", 503), "its code shown")
-- A job's errors, as ("job", the server's name for it)
local JOB_ERRORS = { "claude_auth", "claude_limit", "claude_failed", "no_token", "cannot_start", "timeout",
    "secret_in_answer", "no_items", "bad_selection", "failed" }
for _i, code in ipairs(JOB_ERRORS) do
    local s = NewsClient.sentence("job", code)
    check(type(s) == "string" and not s:find("%c") and chars(s) <= 66, code .. ": a job's sentence: " .. s)
    check(not s:find(code, 1, true), code .. ": in words, not the code")
end
check(NewsClient.sentence("job", "claude_auth") == "Il server non riesce a usare Claude Code: il token è da rinnovare",
    "claude_auth, the plan's words")
check(NewsClient.sentence("job", "no_token") ~= said.no_token, "a job's no_token is not the file's")
check(NewsClient.sentence("job", "timeout") ~= said.timeout, "a job's timeout is not the network's")
local GENERIC = NewsClient.sentence("not_a_reason")
check(GENERIC == "Qualcosa non è andato", "an unknown why: the generic sentence, nothing in brackets")
check(NewsClient.sentence("claude_auth") == GENERIC and NewsClient.sentence("no_items") == GENERIC,
    "a job's error given as why: not a way in")
check(NewsClient.sentence("job", "new_reason") == "Il server non ha fatto l'edizione (new_reason)",
    "a job's unknown error in the server's shape: its name shown")
check(NewsClient.sentence("job", ("a"):rep(40)):find(("a"):rep(40), 1, true), "a name of 40 shown")
check(NewsClient.sentence("job") == NewsClient.sentence("job", "failed"), "a job with no error name: failed")
check(NewsClient.sentence("server_error", "503"):find("(503)", 1, true), "a code as text of digits")
check(NewsClient.sentence("server_error", 5) :find("(5)", 1, true), "a code of one digit")
-- The review's three, and their kin: nothing in brackets but a code of digits or a name of [a-z_]
local plain = {
    server_error = NewsClient.sentence("server_error"), bad_answer = NewsClient.sentence("bad_answer"),
    job = NewsClient.sentence("job", "failed"),
}
check(NewsClient.sentence("server_error", "tok-ABC") == plain.server_error, "server_error, tok-ABC: plain")
check(NewsClient.sentence("job", "Bearer tok-ABC https://casa.example:8443/v1") == plain.job,
    "a job, the token and the address: plain")
check(NewsClient.sentence("https://casa.example:8443/v1/health: connection refused") == GENERIC,
    "an address as why: the generic sentence")
for _i, d in ipairs{ HEX, "tok-ABC", "Bearer " .. HEX, URL, "https://casa.example", "casa.example:8443", "casa.example",
    "Casa_Example", "new-reason", "x1", ("a"):rep(41), 5030, 503.5, -1, "0503", "50 3", 0 / 0, 1 / 0, {}, true } do
    for name, sentence in pairs(plain) do
        local got = NewsClient.sentence(name, d)
        check(got == sentence and not got:find("(", 1, true),
            name .. " with " .. tostring(d) .. ": the plain sentence, got " .. got)
        secretFree(got, name)
    end
    local got = NewsClient.sentence(d)
    check(got == GENERIC, "as why: the generic sentence, " .. tostring(d))
end
for _i, w in ipairs{ NIL, 5, {}, true, "", "\0", ("x"):rep(100000), "job", "not_found", "server_error" } do
    for _j, d in ipairs{ NIL, 5, {}, "\255", ("y"):rep(100000), 0 / 0 } do
        local ok, out = pcall(NewsClient.sentence, v(w), v(d))
        -- the longest sentence with a name of 40, the most shown
        check(ok and type(out) == "string" and chars(out) <= 80, "sentence never raises: " .. tostring(w))
    end
end
print("sentences: ok")

-- Scrub -------------------------------------------------------------------------------------
local MARK = NewsClient.MARK
local function clean(text, c)
    local out = NewsClient.scrub(c or cfg, text)
    check(type(out) == "string", "scrub gives a string")
    for _i, secret in ipairs{ TOKEN, "casa.example", "CASA.EXAMPLE", "Casa.Example", "8443" } do
        check(not out:find(secret, 1, true), "scrubbed of " .. secret .. ": " .. out)
    end
    return out
end
local out = clean("GET " .. URL .. "/v1/health Authorization: Bearer " .. TOKEN .. " and again " .. TOKEN)
check(out == "GET " .. MARK .. "/v1/health Authorization: Bearer " .. MARK .. " and again " .. MARK, out)
out = clean("tls: casa.example:8443 refused; CASA.EXAMPLE; HTTPS://CASA.EXAMPLE:8443/x; casa.example")
check(out == "tls: " .. MARK .. " refused; " .. MARK .. "; " .. MARK .. "/x; " .. MARK, out)
check(clean("nothing here") == "nothing here", "a text without secrets is left as it is")
check(clean("x%-.[tok]en " .. TOKEN:sub(1, 5)) == "x%-.[tok]en " .. TOKEN:sub(1, 5), "part of the token is not it")
check(NewsClient.scrub(cfg, "a%ab") == "a%ab", "no pattern built from a token")
-- One secret inside the other, and overlaps
local c2 = { url = "https://casa.example", token = "xcasa.examplex" }
check(NewsClient.scrub(c2, "[xcasa.examplex]") == "[" .. MARK .. "]", "a token holding the host: removed whole")
local c3 = { url = "https://casa.example", token = "casa" }
check(NewsClient.scrub(c3, "casa.example casa") == MARK .. " " .. MARK, "a host holding the token")
local c4 = { url = "https://casa.example", token = "abab" }
check(NewsClient.scrub(c4, "ababab") == MARK, "overlapping tokens: none left")
check(NewsClient.scrub(c4, "abababx abab") == MARK .. "x " .. MARK, "overlaps, then more")
-- Every text of up to 6 characters of a few letters: no secret left, whatever the mark's
-- neighbours, and no text made longer than its marks account for
local c5 = { url = "https://ab.a", token = "a]b[" }
local letters = { "a", "b", "[", "]", ".", ":" }
local function all(prefix, left)
    local o = NewsClient.scrub(c5, prefix)
    check(not o:find("a]b[", 1, true) and not o:find("ab.a", 1, true), "fuzz: " .. prefix .. " -> " .. o)
    if left == 0 then return end
    for _i, l in ipairs(letters) do all(prefix .. l, left - 1) end
end
all("", 6)
-- Odd texts and configs
for _i, text in ipairs{ NIL, 5, {}, true } do
    check(NewsClient.scrub(cfg, v(text)) == "", "a text that isn't a string: empty")
end
check(NewsClient.scrub(nil, "casa.example " .. TOKEN) == "casa.example " .. TOKEN, "no config: as it is")
check(NewsClient.scrub({}, "x") == "x", "an empty config")
check(NewsClient.scrub({ token = TOKEN }, "a " .. TOKEN) == "a " .. MARK, "only a token")
check(NewsClient.scrub({ url = URL }, "a " .. URL) == "a " .. MARK, "only an address")
check(NewsClient.scrub({ url = 5, token = {} }, "x") == "x", "fields of the wrong type")
check(NewsClient.scrub({ url = "casa.example:8443/path", token = "t0k" }, "casa.example:8443 casa.example t0k")
    == MARK .. " " .. MARK .. " " .. MARK, "an address with no scheme: its host scrubbed all the same")
out = NewsClient.scrub({ url = "https://user:pw@casa.example:8443/x", token = "t0k" },
    "casa.example and CASA.EXAMPLE:8443 and user:pw@casa.example:8443 and https://user:pw@casa.example:8443")
check(not out:lower():find("casa", 1, true) and not out:find("pw", 1, true) and not out:find("8443", 1, true),
    "the host after a user and password: " .. out)
check(NewsClient.scrub({ url = "https://casa.example/", token = "" }, "https://casa.example/x") == MARK .. "/x",
    "an address written with its slash, an empty token")
local huge = ("casa.example " .. TOKEN .. " "):rep(20000)
out = NewsClient.scrub(cfg, huge)
check(not out:find(TOKEN, 1, true) and not out:find("casa.example", 1, true), "a long text")
print("scrub: ok")
