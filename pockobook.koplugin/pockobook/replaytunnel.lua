--[[--
PocKoBook: the local server reached through Tailscale when it can't be reached directly
(the user, 2026-12-14: with Tailscale connected on the reader, away from home, the local
server still didn't answer).

On a PocketBook Tailscale runs without a network interface of its own (no /dev/net/tun:
"userspace networking"), so nothing a program sends goes through it unless the program
hands it to tailscaled's own proxy, on the reader itself (127.0.0.1:1056, an HTTP proxy;
the reader's own Tailscale app starts it, a Tailscale launcher, not in this repository). KOReader's proxy setting can't be used for it:
LuaSec refuses a proxy for https, and the local server is https only.

So a request for the local server opens the tunnel itself: the proxy is asked to connect
to the server (CONNECT host:443), and TLS is then spoken with the server through that
connection, as LuaSec's own https does over a plain one. What travels is what would
travel directly: the proxy only sees the server's name and encrypted bytes.

Which way a request goes (ReplayTunnel.way):
- the server takes a connection within PROBE seconds: direct, as at home;
- it doesn't, and the proxy is there: the tunnel;
- neither: direct, which fails as it did before there was a tunnel.
What was found for an address is kept for KEEP seconds (an exchange with the server is many
requests), and dropped at once when a request gets no answer (ReplayTunnel.failed): KOReader
stays open while the reader leaves home, and a way found there mustn't outlive it.
Only requests marked home = true (the local server's: replayserver.lua, replayai.lua's
probe) are looked at; a service's own requests (the fallback's) always go as before.

The server's certificate is checked on both ways (the user, 2026-12-15, asking whether
the tunnel was safe). Until then it wasn't, as LuaSec's default has it: whatever took a
connection at the server's address, on whichever network the reader was, was handed the
token and the book's text. Now the certificate must come from one of the authorities
KOReader comes with (ReplayTunnel.CA; LuaSec checks that) and be for the server's name
(checked here: LuaSec doesn't). The user's server has a certificate of Let's Encrypt's
for its name, which that list knows. So:
- the look for a way is the connection and the handshake: something else at the server's
  address isn't the server, and with Tailscale on the request goes through the tunnel;
- a request for the local server gets its connection from here on the direct way too;
- a handshake that fails ends the request before anything of it is sent, and says so
  ("tls: certificate verify failed", "tls: certificate not for <name>").
Where the list isn't there, or the switch magic_lens_certificates is off (features.lua),
nothing is checked, as before. A server with a certificate of its own making (Caddy's
internal one) would need its root added to the list: not done, the user's doesn't.

What was found is told (the user, 2026-12-14: the check said "timed out" and nothing told
which way it had gone, nor where it had stopped): ReplayTunnel.describe() gives the last
look in a line, "direct: timeout; proxy: ok; way: tunnel", which is also logged ("PocKoBook
tunnel:") and shown under the check's sentence (replaysettings.lua); and what the tunnel
returns when it fails says the step: "tailscale proxy: ..." until the proxy has connected
(with the proxy's own words for an error, which name the cause: no route, a name not
found), "tls through tailscale: ..." for the handshake with the server after that. A
failure with neither is the request's own, once the tunnel is open.

ReplayTunnel.socket and ReplayTunnel.ssl stand in for LuaSocket and LuaSec in tests/.
]]

local logger = require("logger")

local ReplayTunnel = {
    PROXY_HOST = "127.0.0.1",
    PROXY_PORT = 1056, -- tailscaled's --outbound-http-proxy-listen, as Tailscale.app starts it
    -- Seconds the server is given to take a connection directly. At home it takes one in
    -- milliseconds; away, this is the wait before Tailscale is tried, once every KEEP
    -- seconds (3 until 2026-12-15: the user asked for less)
    PROBE = 1.5,
    PROXY_PROBE = 1,   -- and the proxy, which is on the reader itself
    KEEP = 300,        -- seconds a way that was found is taken as still the one
    -- KOReader's list of certificate authorities, from its folder, where it runs
    CA = "data/ca-bundle.crt",
    -- socket, ssl, clock: LuaSocket, LuaSec and the time in seconds, for tests/
}

-- TLS as LuaSec's https has it by default (ssl/https.lua)
local TLS = { mode = "client", protocol = "any", options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1" },
    verify = "none" }

local function socketLib() return ReplayTunnel.socket or require("socket") end
local function sslLib() return ReplayTunnel.ssl or require("ssl") end

-- TLS with the server's certificate checked against KOReader's list of authorities; nil
-- where the list isn't there or the switch is off: then TLS as above, nothing checked
local function checked()
    local ok, Features = pcall(require, "pockobook/features")
    if ok and type(Features) == "table" and Features.magic_lens_certificates == false then return nil end
    local list = io.open(ReplayTunnel.CA)
    if not list then return nil end
    list:close()
    return { mode = TLS.mode, protocol = TLS.protocol, options = TLS.options, verify = "peer",
        cafile = ReplayTunnel.CA }
end

--- Whether the local server's certificate is checked.
function ReplayTunnel.checks()
    return checked() ~= nil
end

-- Whether a certificate's DNS name, which may begin with "*." for one label, is host's
local function named(pattern, host)
    pattern, host = pattern:lower(), host:lower()
    if pattern == host then return true end
    local rest = pattern:match("^%*%.(.+)$")
    if not rest then return false end
    local first, after = host:match("^([^.]+)%.(.+)$")
    return first ~= nil and after == rest
end

-- Whether the certificate the server showed is for host: one of its DNS names, or of its
-- addresses for a server given by address. LuaSec gives them by the extension's number.
local function forHost(tls, host)
    local ok, extensions = pcall(function() return tls:getpeercertificate():extensions() end)
    if not ok or type(extensions) ~= "table" then return false end
    for _oid, extension in pairs(extensions) do
        if type(extension) == "table" then
            for _i, name in ipairs(type(extension.dNSName) == "table" and extension.dNSName or {}) do
                if type(name) == "string" and named(name, host) then return true end
            end
            for _i, address in ipairs(type(extension.iPAddress) == "table" and extension.iPAddress or {}) do
                if address == host then return true end
            end
        end
    end
    return false
end

-- TLS with host over a connected socket: the handshake and, where certificates are
-- checked, the name. The TLS connection, or nil and why.
local function secure(sock, host, timeout)
    local params = checked()
    local tls, why = sslLib().wrap(sock, params or TLS)
    if not tls then return nil, why end
    tls:sni(host)
    tls:settimeout(timeout)
    local ok
    ok, why = tls:dohandshake()
    if not ok then return nil, why end
    if params and not forHost(tls, host) then
        pcall(function() tls:close() end)
        return nil, "certificate not for " .. host
    end
    return tls
end

local function now() return (ReplayTunnel.clock or os.time)() end

local ways = {} -- "host:port" -> { way = "direct" or "tunnel", at = when it was found }

--- What was found about the ways forgotten.
function ReplayTunnel.forget()
    ways = {}
end

-- Whether host:port takes a connection within seconds, and the socket's word if not
local function takes(host, port, seconds)
    local sock, err = socketLib().tcp()
    if not sock then return false, tostring(err) end
    sock:settimeout(seconds)
    local ok
    ok, err = sock:connect(host, port)
    sock:close()
    if ok == nil then return false, tostring(err) end
    return true
end

-- Whether it is the server that takes a connection at host:port within seconds: the
-- connection and, where certificates are checked, the handshake. And why if not.
local function greets(host, port, seconds)
    if not checked() then return takes(host, port, seconds) end
    local sock, err = socketLib().tcp()
    if not sock then return false, tostring(err) end
    sock:settimeout(seconds)
    local ok
    ok, err = sock:connect(host, port)
    if ok == nil then
        sock:close()
        return false, tostring(err)
    end
    local tls
    tls, err = secure(sock, host, seconds)
    if not tls then
        sock:close()
        return false, "not the server (" .. tostring(err) .. ")"
    end
    tls:close()
    return true
end

local last -- the last look, in a line
local off = false -- and whether it found neither the server nor Tailscale's proxy

--- Whether the last look found Tailscale off: the server didn't take a connection
--- directly, and nothing listens where tailscaled's proxy does. Tailscale is the reader's
--- own app (a Tailscale launcher, not in this repository; the user, 2026-12-15): turned on and off there, and
--- only used here, with nothing to set, as an app on a phone uses the phone's VPN.
function ReplayTunnel.off()
    return off
end

--- The last look for a way, in a line ("direct: timeout; proxy: ok; way: tunnel"), or nil
--- before any. For the check's screen and the log; nothing of a key or a token is in it.
function ReplayTunnel.describe()
    return last
end

-- An https address's host and port; nil for any other address
local function target(url)
    if type(url) ~= "string" then return end
    local authority = url:match("^https://([^/?#]+)")
    if not authority or authority:find("@", 1, true) or authority:find("[", 1, true) then return end
    local host, port = authority:match("^(.-):(%d+)$")
    if host then return host, tonumber(port) end
    return authority, 443
end

--- The way to url's server: "direct" or "tunnel".
function ReplayTunnel.way(url)
    local host, port = target(url)
    if not host then return "direct" end
    local key = host .. ":" .. port
    local found = ways[key]
    if not found or now() - found.at >= ReplayTunnel.KEEP then
        local way = "direct"
        local direct, direct_why = greets(host, port, ReplayTunnel.PROBE)
        local told = "direct: " .. (direct and (checked() and "ok, certificate checked" or "ok") or direct_why)
        off = false
        if not direct then
            local proxy, proxy_why = takes(ReplayTunnel.PROXY_HOST, ReplayTunnel.PROXY_PORT, ReplayTunnel.PROXY_PROBE)
            told = told .. "; proxy: " .. (proxy and "ok" or proxy_why)
            if proxy then way = "tunnel" else off = true end
        end
        last = told .. "; way: " .. way
        logger.info("PocKoBook tunnel: " .. key .. ": " .. last)
        found = { way = way, at = now() }
        ways[key] = found
    end
    return found.way
end

--- A request to url got no answer: the way found for its server is looked for again at the
--- next request (the reader may have left home, or come back, since).
function ReplayTunnel.failed(url)
    local host, port = target(url)
    if host then ways[host .. ":" .. port] = nil end
end

--- For socket.http's request: a function that makes the connection, which reaches the
--- server through the proxy, or directly with direct, and speaks TLS with it. timeout:
--- seconds, as the request's.
function ReplayTunnel.create(timeout, direct)
    return function()
        local sock, err = socketLib().tcp()
        if not sock then return nil, err end
        -- Whatever socket.http asks of the connection is asked of the socket of the
        -- moment: the plain one to the proxy first, the TLS one once the tunnel is open
        local conn = setmetatable({ sock = sock }, { __index = function(self, name)
            local method = self.sock[name]
            if type(method) ~= "function" then return nil end
            return function(_self, ...) return method(self.sock, ...) end
        end })
        function conn:connect(host, port)
            if direct then
                local connected, reason = self.sock:connect(host, port)
                if not connected then return nil, reason end
                local direct_tls
                direct_tls, reason = secure(self.sock, host, timeout)
                if not direct_tls then return nil, "tls: " .. tostring(reason) end
                self.sock = direct_tls
                return 1
            end
            local function proxy(why) return nil, "tailscale proxy: " .. tostring(why) end
            local ok, why = self.sock:connect(ReplayTunnel.PROXY_HOST, ReplayTunnel.PROXY_PORT)
            if not ok then return proxy(why) end
            local to = host .. ":" .. port
            ok, why = self.sock:send("CONNECT " .. to .. " HTTP/1.1\r\nHost: " .. to .. "\r\n\r\n")
            if not ok then return proxy(why) end
            -- Its answer: the status line, then headers up to an empty line
            local status
            status, why = self.sock:receive("*l")
            if not status then return proxy(why) end
            local length
            repeat
                local line
                line, why = self.sock:receive("*l")
                if not line then return proxy(why) end
                length = tonumber(line:match("^[Cc]ontent%-[Ll]ength:%s*(%d+)")) or length
            until line == ""
            if not status:match("^HTTP/%d%.%d%s+200") then
                -- tailscaled says why it couldn't connect in the body of its error: its
                -- first line, for the log and the check's screen
                local said = length and length > 0 and self.sock:receive(math.min(length, 200))
                said = type(said) == "string" and said:match("^[^\r\n]+")
                return proxy(said and (status .. " (" .. said .. ")") or status)
            end
            local function handshake(reason) return nil, "tls through tailscale: " .. tostring(reason) end
            local tls
            tls, why = secure(self.sock, host, timeout)
            if not tls then return handshake(why) end
            self.sock = tls
            return 1
        end
        return conn
    end
end

--- What ReplayRun.send hands socket.http as request's `create`, for a request to the
--- local server (home): the tunnel's where it can only get there through Tailscale, and
--- the direct one where certificates are checked (socket.http's own checks none). Nil,
--- and so the connection socket.http makes itself, for every other.
function ReplayTunnel.createFor(request, timeout)
    if not request.home or not target(request.url) then return nil end
    if ReplayTunnel.way(request.url) == "tunnel" then return ReplayTunnel.create(timeout) end
    if checked() then return ReplayTunnel.create(timeout, true) end
    return nil
end

return ReplayTunnel
