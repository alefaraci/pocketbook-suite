--[[--
PocKoBook: the News app's settings, the home server's address and its token.

They are in a file of KOReader's settings folder on the reader, copied there over USB and
never written by the app (examples/pockobook-news.lua is its example, with made-up
values):

    settings/pockobook-news.lua   return { url = "https://news.example", token = "..." }

A .lua, as the plugin's other settings: the PocketBook's library lists a .txt among the
books. Neither value ever goes on the screen, in a log or in a message: newsclient.lua's
scrub takes them out of any text bound for the log.

The file is run as Lua, but in an empty environment (setfenv): it can build a table of
plain values and nothing else, no function of KOReader's or of Lua's own is in reach. Only
text is loaded, never precompiled bytecode, and only up to MAX_FILE bytes. A loop, which an
empty environment does not stop, is stopped after MAX_STEPS steps of the Lua machine, with
the JIT off for the file so that every step is counted (a compiled loop would not be): the
file is the user's own, but a typo in it must not hang the app. The hook stops a loop
written by mistake, not a file built to hang: the string methods stay in reach of a string,
and one call of theirs is one step however long it takes or however much it allocates
(("x"):rep(2^30) for memory, ("a"):rep(40):find(("a*"):rep(40) .. "b") for time).

The address is only https://name[:port]: a path, a query, a user before "@", anything else
is refused, so that nothing in it can take the token somewhere else than the server's root,
and so that the tunnel (replaytunnel.lua) always checks the server's certificate. The name
and the scheme are taken in small letters (scrub looks for them so); one "/" at the end is
let through and dropped. The token is plain ASCII with no space: the server compares it as
it gets it in a header.
]]

local NewsConfig = {}

NewsConfig.FILE = "pockobook-news.lua"
NewsConfig.MAX_FILE = 64 * 1024 -- bytes; a settings file of two lines is far less
NewsConfig.MAX_URL = 255
NewsConfig.MAX_TOKEN = 512
local MAX_STEPS = 1000000 -- the file's steps: two lines take a few dozen
local MAX_LABEL = 63 -- a DNS name's part between dots

-- Whether a part of a host name is one: letters, digits and "-", not at either end
local function label(part)
    return #part >= 1 and #part <= MAX_LABEL and part:match("^[a-z0-9-]+$") ~= nil
        and part:sub(1, 1) ~= "-" and part:sub(-1) ~= "-"
end

local function hostName(host)
    for part in (host .. "."):gmatch("([^.]*)%.") do
        if not label(part) then return false end
    end
    return true
end

local function port(digits)
    return digits:match("^[1-9][0-9]*$") ~= nil and #digits <= 5 and tonumber(digits) <= 65535
end

--- The address in the form the app uses ("https://name" or "https://name:port", small
--- letters, no "/" at the end), or nil if `url` isn't https://name[:port] and nothing else.
function NewsConfig.address(url)
    if type(url) ~= "string" or #url > NewsConfig.MAX_URL then return nil end
    -- Character classes spelled out: %w and %d follow the C library's locale
    local authority = url:lower():match("^https://([^/]*)/?$")
    if not authority then return nil end
    local host, digits = authority:match("^([a-z0-9.-]+):([0-9]+)$")
    host = host or authority:match("^([a-z0-9.-]+)$")
    if not host or not hostName(host) or (digits and not port(digits)) then return nil end
    return "https://" .. host .. (digits and ":" .. digits or "")
end

--- Whether `token` can be one: printable ASCII with no space, 1 to MAX_TOKEN bytes.
function NewsConfig.isToken(token)
    return type(token) == "string" and #token >= 1 and #token <= NewsConfig.MAX_TOKEN
        and token:match("^[\33-\126]+$") ~= nil
end

-- What the file's text returns, run as said at the top; nil if it raises or runs too long
local function run(text)
    local chunk = loadstring(text, "=" .. NewsConfig.FILE, "t") -- LuaJIT's takes the mode too
    if not chunk then return nil end
    setfenv(chunk, {})
    if jit then jit.off(chunk, true) end
    -- The hook stops only the file: `done` is set inside the protected call, both when the
    -- file returns and when it raises, so a count that falls after it does nothing
    local done = false
    local function body()
        local raw = chunk()
        done = true
        return raw
    end
    local hook, mask, count = debug.gethook()
    debug.sethook(function() if not done then error("too long", 0) end end, "", MAX_STEPS)
    local ok, raw = xpcall(body, function() done = true end)
    if hook then debug.sethook(hook, mask, count) else debug.sethook() end
    if ok then return raw end
end

--- { url, token } from the file in settings_dir, or nil and why: no_file (none there),
--- bad_file (it can't be read or run, doesn't return a table, is over MAX_FILE, or its
--- token isn't one), no_url (none, or empty), bad_url (not https://name[:port]), no_token
--- (none, or empty). Other fields of the file are left out.
function NewsConfig.read(settings_dir)
    if type(settings_dir) ~= "string" then return nil, "no_file" end
    local file = io.open(settings_dir .. "/" .. NewsConfig.FILE, "rb")
    if not file then return nil, "no_file" end
    local text = file:read(NewsConfig.MAX_FILE + 1)
    file:close()
    if type(text) ~= "string" or #text > NewsConfig.MAX_FILE then return nil, "bad_file" end
    local raw = run(text)
    if type(raw) ~= "table" then return nil, "bad_file" end
    local url, token = rawget(raw, "url"), rawget(raw, "token")
    if url == nil or url == "" then return nil, "no_url" end
    url = NewsConfig.address(url)
    if not url then return nil, "bad_url" end
    if token == nil or token == "" then return nil, "no_token" end
    if not NewsConfig.isToken(token) then return nil, "bad_file" end
    return { url = url, token = token }
end

return NewsConfig
