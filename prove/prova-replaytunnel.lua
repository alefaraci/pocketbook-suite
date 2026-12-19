-- PocKoBook: the local server reached through Tailscale's own proxy when it can't be
-- reached directly (pockobook/replaytunnel.lua): which way a request goes, and the tunnel
-- itself, on stand-ins for LuaSocket and LuaSec.
-- From the repository's root:   luajit prove/prova-replaytunnel.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path

local logged = {} -- the log's lines
package.loaded["logger"] = {
    info = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end,
    warn = function() end,
}
local ReplayTunnel = require("pockobook/replaytunnel")
assert(ReplayTunnel.describe() == nil, "nothing looked for yet: nothing to tell")
assert(ReplayTunnel.off() == false, "nor that Tailscale is off")

-- A network of stand-ins: who takes a connection, what the proxy says, what was done
local reach = {}   -- "host:port" -> true where a connection is taken
local proxy_says   -- the lines the proxy answers a CONNECT with
local log = {}     -- what was done, in order
local handshake    -- what the TLS handshake gives: true, false for a failure, or its words
local cert_names = { "casa.example" } -- the DNS names in the certificate the server shows
local cert_addresses                  -- and its addresses, if any
local wrapped                         -- what the last TLS connection was asked for
local function note(...) log[#log + 1] = table.concat({ ... }, " ") end

ReplayTunnel.socket = {
    tcp = function()
        local sock = { lines = {} }
        function sock:settimeout(s) note("timeout", tostring(s)) return 1 end
        function sock:connect(host, port)
            note("connect", host .. ":" .. port)
            if not reach[host .. ":" .. port] then return nil, "timeout" end
            self.peer = host .. ":" .. port
            for _i, line in ipairs(proxy_says or {}) do self.lines[#self.lines + 1] = line end
            return 1
        end
        function sock:send(data) note("send", data) return #data end
        function sock:receive(pattern)
            -- a line at a time, then (an error's body) by its length
            assert(pattern == "*l" or type(pattern) == "number", "the proxy's answer is read a line at a time")
            if #self.lines == 0 then return nil, "closed" end
            return table.remove(self.lines, 1)
        end
        function sock:close() note("close", self.peer or "-") return 1 end
        return sock
    end,
}
ReplayTunnel.ssl = {
    wrap = function(sock, params)
        note("wrap", params.mode, params.verify, sock.peer)
        wrapped = params
        local tls = {}
        -- as LuaSec gives a certificate's names: by the extension's number
        function tls:getpeercertificate()
            return { extensions = function()
                return { ["2.5.29.17"] = { name = "X509v3 Subject Alternative Name",
                    dNSName = cert_names, iPAddress = cert_addresses } }
            end }
        end
        function tls:sni(host) note("sni", host) end
        function tls:settimeout(s) note("tls timeout", tostring(s)) return 1 end
        function tls:dohandshake()
            if handshake == false then return nil, "handshake failed" end
            if type(handshake) == "string" then return nil, handshake end
            return true
        end
        function tls:send(data) note("tls send", data) return #data end
        function tls:receive(pattern) note("tls receive", tostring(pattern)) return "ANSWER" end
        function tls:close() note("tls close") return 1 end
        return tls
    end,
}
local function connects()
    local list = {}
    for _i, line in ipairs(log) do
        local target = line:match("^connect (.+)$")
        if target then list[#list + 1] = target end
    end
    return table.concat(list, " ")
end
local PROXY = "127.0.0.1:1056"

-- Which way: a plain http address isn't the tunnel's business, and nothing is tried
assert(ReplayTunnel.way("http://192.168.1.105:8080/v1/health") == "direct" and #log == 0)

-- At home the server takes the connection: direct, and the proxy isn't even looked for
reach = { ["casa.example:443"] = true, [PROXY] = true }
assert(ReplayTunnel.way("https://casa.example/v1/health") == "direct")
assert(connects() == "casa.example:443", connects())
assert(log[1] == "timeout " .. ReplayTunnel.PROBE, "the look is a short one: " .. log[1])
-- what was found is told, for the check's screen and the log
assert(ReplayTunnel.describe() == "direct: ok; way: direct", ReplayTunnel.describe())
assert(logged[#logged] == "PocKoBook tunnel: casa.example:443: direct: ok; way: direct", logged[#logged])
-- asked again in the same process: what was found is kept
log = {}
assert(ReplayTunnel.way("https://casa.example/v1/jobs/1") == "direct" and #log == 0)

-- ... for a while only: KOReader stays open while the reader leaves home
local clock = 5000
ReplayTunnel.clock = function() return clock end
ReplayTunnel.forget()
assert(ReplayTunnel.way("https://casa.example/a") == "direct")
reach = { [PROXY] = true }
clock = clock + ReplayTunnel.KEEP - 1
assert(ReplayTunnel.way("https://casa.example/b") == "direct", "kept until its time is up")
clock = clock + 1
assert(ReplayTunnel.way("https://casa.example/c") == "tunnel", "then looked for again")
-- and a request with no answer has it looked for again at once
reach = { ["casa.example:443"] = true, [PROXY] = true }
assert(ReplayTunnel.way("https://casa.example/d") == "tunnel", "still kept")
ReplayTunnel.failed("https://casa.example/d")
assert(ReplayTunnel.way("https://casa.example/e") == "direct", "no answer: found anew")
ReplayTunnel.failed("http://not.the.tunnel's/x")
ReplayTunnel.failed(nil)

-- Away from home with Tailscale off: nothing takes the connection, direct as before
ReplayTunnel.forget()
log, reach = {}, {}
assert(ReplayTunnel.way("https://casa.example/x") == "direct")
assert(connects() == "casa.example:443 " .. PROXY, connects())
assert(ReplayTunnel.describe() == "direct: timeout; proxy: timeout; way: direct", ReplayTunnel.describe())
assert(ReplayTunnel.off() == true, "neither the server nor the proxy: Tailscale is off")

-- Away from home with Tailscale on: the tunnel; a port of its own in the address is kept
ReplayTunnel.forget()
log, reach = {}, { [PROXY] = true }
assert(ReplayTunnel.way("https://casa.example/x") == "tunnel")
assert(ReplayTunnel.describe() == "direct: timeout; proxy: ok; way: tunnel", ReplayTunnel.describe())
assert(ReplayTunnel.off() == false)
assert(logged[#logged] == "PocKoBook tunnel: casa.example:443: direct: timeout; proxy: ok; way: tunnel", logged[#logged])
local lines = #logged
assert(ReplayTunnel.way("https://casa.example/y") == "tunnel" and #logged == lines, "kept: not logged again")
assert(ReplayTunnel.way("https://casa.example:8443/x") == "tunnel")
assert(connects() == "casa.example:443 " .. PROXY .. " casa.example:8443 " .. PROXY, connects())

-- A request: only one for the local server (home) may take the tunnel
ReplayTunnel.forget()
assert(ReplayTunnel.createFor({ url = "https://casa.example/x" }, 30) == nil, "not the local server's: as it was")
log = {}
assert(type(ReplayTunnel.createFor({ url = "https://casa.example/x", home = true }, 30)) == "function")
reach = { ["casa.example:443"] = true, [PROXY] = true }
ReplayTunnel.forget()
assert(ReplayTunnel.createFor({ url = "https://casa.example/x", home = true }, 30) == nil, "reached directly: as it was")
assert(ReplayTunnel.off() == false, "at home: whether Tailscale is on isn't even looked at")


-- The tunnel: the proxy is asked for the server by name, and TLS starts once it says 200
ReplayTunnel.forget()
log, reach, handshake = {}, { [PROXY] = true }, true
proxy_says = { "HTTP/1.1 200 OK", "" }
local conn = ReplayTunnel.create(30)()
assert(conn:settimeout(30) == 1)
assert(conn:connect("casa.example", 443) == 1)
local text = table.concat(log, "\n")
assert(connects() == PROXY, "only the proxy is connected to: " .. connects())
assert(text:find("send CONNECT casa.example:443 HTTP/1.1\r\nHost: casa.example:443\r\n\r\n", 1, true), text)
assert(text:find("wrap client none " .. PROXY, 1, true), "TLS over the proxy's connection: " .. text)
assert(text:find("sni casa.example", 1, true) and text:find("tls timeout 30", 1, true), text)
-- from then on what's sent and read is the TLS connection's
log = {}
assert(conn:send("GET /") == 5 and conn:receive("*l") == "ANSWER")
conn:close()
assert(table.concat(log, "\n") == "tls send GET /\ntls receive *l\ntls close", table.concat(log, "\n"))

-- The proxy can't reach the server (the route isn't there, the name isn't found): said, no TLS
log = {}
proxy_says = { "HTTP/1.1 502 Bad Gateway", "Content-Length: 3", "", "no" }
conn = ReplayTunnel.create(30)()
local ok, why = conn:connect("casa.example", 443)
-- with the proxy's own words for it, which say why (no route, a name not found)
assert(ok == nil and why == "tailscale proxy: HTTP/1.1 502 Bad Gateway (no)", tostring(why))
assert(not table.concat(log, "\n"):find("wrap", 1, true), "no TLS after a refusal")

-- The proxy goes away mid-answer, or isn't there
proxy_says = { "HTTP/1.1 200 OK" }
ok, why = ReplayTunnel.create(30)():connect("casa.example", 443)
assert(ok == nil and why == "tailscale proxy: closed", tostring(why))
reach = {}
ok, why = ReplayTunnel.create(30)():connect("casa.example", 443)
assert(ok == nil and why == "tailscale proxy: timeout", tostring(why))

-- A handshake that fails is the connection's failure, with its own words
reach, proxy_says, handshake = { [PROXY] = true }, { "HTTP/1.1 200 OK", "" }, false
ok, why = ReplayTunnel.create(30)():connect("casa.example", 443)
assert(ok == nil and why == "tls through tailscale: handshake failed", tostring(why))

-- The server's certificate checked (the user, 2026-12-15: "é sicuro?"). Until then nothing
-- was: whatever took a connection at the server's address, on any network, was handed the
-- token and the book's text. With KOReader's list of authorities there (ReplayTunnel.CA),
-- the certificate must come from one of them, which LuaSec checks, and be for the
-- server's name, which is checked here; and that on both ways.
assert(ReplayTunnel.checks() == false, "no list of authorities here: as before, and all the above is that")
ReplayTunnel.CA = "prove/prova-replaytunnel.lua" -- a file that is there
assert(ReplayTunnel.checks() == true)

-- at home: the look is the connection and the handshake, and the request's connection is
-- made here too, checked
ReplayTunnel.forget()
log, reach, handshake, proxy_says = {}, { ["casa.example:443"] = true, [PROXY] = true }, true, { "HTTP/1.1 200 OK", "" }
assert(ReplayTunnel.way("https://casa.example/x") == "direct")
assert(wrapped.verify == "peer" and wrapped.cafile == ReplayTunnel.CA and wrapped.mode == "client")
assert(ReplayTunnel.describe() == "direct: ok, certificate checked; way: direct", ReplayTunnel.describe())
assert(connects() == "casa.example:443", "the proxy isn't looked for: " .. connects())
log, wrapped = {}, nil
local direct = ReplayTunnel.createFor({ url = "https://casa.example/x", home = true }, 30)
assert(type(direct) == "function", "direct, and still made here: checked")
conn = direct()
assert(conn:connect("casa.example", 443) == 1)
text = table.concat(log, "\n")
assert(connects() == "casa.example:443" and text:find("wrap client peer casa.example:443", 1, true), text)
assert(text:find("sni casa.example", 1, true) and text:find("tls timeout 30", 1, true), text)
assert(wrapped.cafile == ReplayTunnel.CA)
assert(conn:send("GET /") == 5 and conn:receive("*l") == "ANSWER")
-- a request that isn't the local server's: never made here
assert(ReplayTunnel.createFor({ url = "https://casa.example/x" }, 30) == nil)

-- another network, where something else takes connections at the server's address: its
-- certificate isn't the server's, so it isn't the way; with Tailscale on, the tunnel is
ReplayTunnel.forget()
log, handshake = {}, "certificate verify failed"
assert(ReplayTunnel.way("https://casa.example/x") == "tunnel")
assert(ReplayTunnel.describe() == "direct: not the server (certificate verify failed); proxy: ok; way: tunnel",
    ReplayTunnel.describe())
assert(ReplayTunnel.off() == false)
-- with Tailscale off there is no other way: the request fails at the handshake, before
-- anything of it is sent, and says why
ReplayTunnel.forget()
reach = { ["casa.example:443"] = true }
assert(ReplayTunnel.way("https://casa.example/x") == "direct" and ReplayTunnel.off() == true)
log = {}
ok, why = ReplayTunnel.createFor({ url = "https://casa.example/x", home = true }, 30)():connect("casa.example", 443)
assert(ok == nil and why == "tls: certificate verify failed", tostring(why))
assert(not table.concat(log, "\n"):find("tls send", 1, true), "nothing sent")

-- a certificate from a known authority, but for another name: not the server either
ReplayTunnel.forget()
reach, handshake, cert_names = { ["casa.example:443"] = true, [PROXY] = true }, true, { "altro.example" }
assert(ReplayTunnel.way("https://casa.example/x") == "tunnel")
assert(ReplayTunnel.describe() == "direct: not the server (certificate not for casa.example); proxy: ok; way: tunnel",
    ReplayTunnel.describe())
-- and so through the tunnel: the name is checked there as well
ok, why = ReplayTunnel.create(30)():connect("casa.example", 443)
assert(ok == nil and why == "tls through tailscale: certificate not for casa.example", tostring(why))
cert_names = { "casa.example" }
log = {}
assert(ReplayTunnel.create(30)():connect("casa.example", 443) == 1)
assert(table.concat(log, "\n"):find("wrap client peer " .. PROXY, 1, true), table.concat(log, "\n"))
-- names: whatever the case, one of several, a "*." for one label and no more
local function isFor(names, host, addresses)
    ReplayTunnel.forget()
    cert_names, cert_addresses = names, addresses
    reach = { [host .. ":443"] = true }
    return ReplayTunnel.way("https://" .. host .. "/x") == "direct" and ReplayTunnel.off() == false
end
assert(isFor({ "altro.example", "CASA.example" }, "casa.Example"))
assert(isFor({ "*.example" }, "casa.example"))
assert(not isFor({ "*.example" }, "a.casa.example"), "a star is one label")
assert(not isFor({ "*.example" }, "example"))
assert(not isFor({}, "casa.example") and not isFor(nil, "casa.example"), "no name: not the server")
-- a server given by its address: among the certificate's addresses
assert(isFor(nil, "192.168.1.9", { "192.168.1.9" }) and not isFor({ "casa.example" }, "192.168.1.9"))
cert_names, cert_addresses = { "casa.example" }, nil

-- the switch off (features.lua): as before, nothing checked
require("pockobook/features").magic_lens_certificates = false
assert(ReplayTunnel.checks() == false)
ReplayTunnel.forget()
log, reach = {}, { ["casa.example:443"] = true }
assert(ReplayTunnel.way("https://casa.example/x") == "direct")
assert(not table.concat(log, "\n"):find("wrap", 1, true), "the look is the connection only")
assert(ReplayTunnel.createFor({ url = "https://casa.example/x", home = true }, 30) == nil)
require("pockobook/features").magic_lens_certificates = true

print("prova-replaytunnel: tutto bene")
