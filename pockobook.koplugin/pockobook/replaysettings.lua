--[[--
PocKoBook: Magic Lens' own page in the plugin's Settings screen (settings.lua), for what
can be set on the reader and for checking that what's asked answers (the user, 2026-12-14).

The addresses, the key and the token stay in their file (settings/pockobook-replay.lua,
replayai.lua): they aren't typed on the reader, and are never shown here. What is chosen
here is kept in KOReader's settings under ReplayAI.CHOICES and laid over the file each time
it's read (ReplayAI.config):

- "Use the local server" (only where the file has both the local server and a fallback): off,
  the fallback's service is asked straight away and the server never;
- "Fallback <service (model)>": off, there's no question when the server isn't answering,
  only the error;
- the model and the effort the local server's Claude Code is asked to use, each a choice
  among Claude Code's own (ReplayAI.CLAUDE_MODELS, ReplayAI.EFFORTS);
- the model of the direct service, among those it listed at its last check (Google AI
  Studio's are written in replayai.lua until then).

The rows, as KOReader's menu items (the Settings screen draws and runs them as its own),
in the order the user asked for (2026-12-14): who answers now; then the local server's
(its switch, its model, its effort, "Check <the local server (Claude Code Sonnet 5.5
Medium)>"); then the fallback's (its switch, its model, "Check <the service (model)>").
Whoever is named is named with the model. (Deleting the book's replays is in the Magic Lens screen's
header: replay.lua.)

A check asks the least there is to ask: the local server's /v1/health with its token, a
service's list of models with its key (ReplayAI.probe). No text of any book goes anywhere.
The screen stays as it is while the answer is waited for (fifteen seconds at most), then
says in a sentence what came back: it answers, the key or the token was refused, an error's
number, or no answer at all, and then why as far as it can be told: its name isn't found on
the network, it took too long, it refused the connection. A service's list of models, when
it comes, is kept to pick from.

ReplaySettings.verdict is plain: a config, an answer's code and body in, a sentence out.
]]

local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local logger = require("logger")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local PbMessage = require("pockobook/pbmessage")
local ReplayAI = require("pockobook/replayai")

local ReplaySettings = {}

-- Seconds a check waits for its answer
ReplaySettings.TIMEOUT = 15

local function chosen()
    local ok, kept = pcall(function() return G_reader_settings:readSetting(ReplayAI.CHOICES) end)
    local copy = {}
    if ok and type(kept) == "table" then
        for k, v in pairs(kept) do copy[k] = v end
    end
    return copy
end

-- A switch: on, or not kept at all
local function choose(key, on)
    local kept = chosen()
    kept[key] = on and true or nil
    G_reader_settings:saveSetting(ReplayAI.CHOICES, kept)
end

-- A value: kept under key, or under key[inner] (a service's own, by its host)
local function keep(key, value, inner)
    local kept = chosen()
    if inner then
        local of = {}
        if type(kept[key]) == "table" then
            for k, v in pairs(kept[key]) do of[k] = v end
        end
        of[inner] = value
        kept[key] = of
    else
        kept[key] = value
    end
    G_reader_settings:saveSetting(ReplayAI.CHOICES, kept)
end

--- Who config asks, in words, with the model: a service's name and the model asked there
--- ("Google AI Studio (Gemini 3.5 Flash Lite)"), or the local server with what answers
--- behind it ("the local server (Claude Code Opus medium)").
function ReplaySettings.name(config)
    local service, what = ReplayAI.service(config)
    if service then return what and (service .. " (" .. what .. ")") or service end
    return what and T(_("the local server (%1)"), what) or _("the local server")
end

--- The same as what the text is sent to ("to the local server (...)", "to Google AI Studio
--- (...)"): in Italian the two take different words before them ("al", "a").
function ReplaySettings.to(config)
    local service, what = ReplayAI.service(config)
    if service then return T(_("to %1"), what and (service .. " (" .. what .. ")") or service) end
    return what and T(_("to the local server (%1)"), what) or _("to the local server")
end

--- "Asking <who config asks>", for the wait: a sentence of its own for the local server
--- and one for a service, since in Italian the two take different words ("Chiedo al
--- server locale", "Chiedo a Google AI Studio") where English has none.
function ReplaySettings.asking(config)
    local service, what = ReplayAI.service(config)
    if service then return T(_("Asking %1"), what and (service .. " (" .. what .. ")") or service) end
    return what and T(_("Asking the local server (%1)"), what) or _("Asking the local server")
end

-- A sentence with its first letter a capital, whatever name it starts with (the user,
-- 2026-12-14: "il server ... risponde")
local function sentence(text)
    local first = text:byte(1)
    if first and first >= 97 and first <= 122 then return text:sub(1, 1):upper() .. text:sub(2) end
    return text
end

--- What a check of config found, in a sentence. code and body: the answer's (code nil: no
--- answer, body the reason). tunnelled: the local server was reached through Tailscale's
--- proxy (replaytunnel.lua). Nothing of the key or the token is in it.
local function verdict(config, code, body, tunnelled)
    local name = ReplaySettings.name(config)
    if type(code) ~= "number" then
        -- Why there was none, as far as the socket's own words tell (the user, 2026-12-14:
        -- "no answer" alone didn't tell a name the network couldn't find from a server off)
        local why = type(body) == "string" and body:lower() or ""
        -- What answered showed a certificate that isn't the server's, or one out of date
        -- (replaytunnel.lua checks it): the request ended before anything of it was sent
        if why:find("certificate", 1, true) then
            return T(_("%1 shows a certificate that isn't valid: nothing was sent to it"), name)
        end
        -- Away from home with Tailscale on, and its proxy couldn't get to the server
        if why:find("tailscale proxy", 1, true) then
            return T(_("Tailscale is on, but %1 can't be reached through it"), name)
        end
        -- The local server, not reached directly, and Tailscale's proxy isn't there: away
        -- from home with Tailscale off (its app is where it is turned on)
        if config.mode == "server" and require("pockobook/replaytunnel").off() then
            return T(_("%1 can't be reached directly, and Tailscale is off"), name)
        end
        if why:find("not known", 1, true) or why:find("host not found", 1, true) or why:find("name or service", 1, true)
            or why:find("no address", 1, true) then
            return T(_("Can't find %1 on the network: its name doesn't resolve (DNS)"), name)
        end
        if why:find("timeout", 1, true) or why:find("timed out", 1, true) then
            return T(_("%1 timed out"), name)
        end
        if why:find("refused", 1, true) then return T(_("%1 refused the connection"), name) end
        return T(_("%1 isn't responding. Is Wi-Fi connected?"), name)
    end
    local server = config.mode == "server"
    if code == 200 then
        if not server then return T(_("%1 is responding: key accepted"), name) end
        if tunnelled then return T(_("%1 is responding, through Tailscale"), name) end
        return T(_("%1 is responding"), name)
    end
    if code == 401 or code == 403 then
        return T(server and _("%1 rejected the token") or _("%1 rejected the key"), name)
    end
    if code == 429 then return T(_("%1 is responding, but its limit has been reached"), name) end
    return T(_("%1 returned an error (%2)"), name, code)
end

function ReplaySettings.verdict(config, code, body, tunnelled)
    return sentence(verdict(config, code, body, tunnelled))
end

--- The technical line of a check of the local server: the way looked for
--- (ReplayTunnel.describe) and, with no answer, the reason as the send gave it; nil when
--- there is neither. code and body: the answer's (code nil: no answer, body the reason).
function ReplaySettings.note(code, body)
    local parts = {}
    local way = require("pockobook/replaytunnel").describe()
    if way then parts[#parts + 1] = way end
    if type(code) ~= "number" and type(body) == "string" and body ~= "" then parts[#parts + 1] = body end
    if #parts == 0 then return nil end
    return table.concat(parts, "; ")
end

--- Asks config's service the least there is to ask and says what came back. Needs the
--- network: KOReader's own question to turn the Wi-Fi on comes first, if it's off.
function ReplaySettings.check(config)
    local function ask()
        local waiting = PbMessage.info{ text = ReplaySettings.asking(config) .. "…" }
        UIManager:forceRePaint()
        local ok, code, body = pcall(function()
            return require("pockobook/replayrun").send(ReplayAI.probe(config), ReplaySettings.TIMEOUT)
        end)
        if waiting and waiting.onClose then pcall(waiting.onClose, waiting) end
        if not ok then
            logger.warn("PocKoBook: the Magic Lens check failed")
            code, body = nil, nil
        end
        -- A service's list of models, kept to pick from (replayai.lua)
        if code == 200 and config.mode ~= "server" then
            pcall(function()
                local host = ReplayAI.host(config)
                local listed = ReplayAI.textModels(host, body)
                if listed then keep("listed", listed, host) end
            end)
        end
        -- Which way the local server answered: what the request just found is still kept
        local tunnelled = false
        if code == 200 and config.mode == "server" then
            local found, way = pcall(function() return require("pockobook/replaytunnel").way(config.url) end)
            tunnelled = found and way == "tunnel"
        end
        local text = ReplaySettings.verdict(config, code, body, tunnelled)
        -- The local server: which way was tried and where it stopped, as the sockets word
        -- it, in the log, and under the sentence when there was no answer (the user,
        -- 2026-12-14: "timed out" alone didn't tell a tunnel that stalled from one never
        -- tried). Nothing of the token is in either: a failed send's reason has none
        if config.mode == "server" then
            local told, note = pcall(ReplaySettings.note, code, body)
            if told and note then
                logger.info("PocKoBook: Magic Lens check: " .. tostring(code) .. " [" .. note .. "]")
                if type(code) ~= "number" then text = text .. "\n[" .. note .. "]" end
            end
        end
        PbMessage.info{ text = text }
    end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and type(NetworkMgr) == "table" and NetworkMgr.runWhenConnected then
        NetworkMgr:runWhenConnected(ask)
    else
        ask()
    end
end

-- A row that opens a choice among values (few: the firmware's popup; more: a page of
-- them): "title: the one in use". current() is the one in use, pick(value) keeps another.
local function choice(title, values, current, pick, label, enabled)
    local sub = {}
    for _i, value in ipairs(values) do
        table.insert(sub, {
            text = label(value),
            radio = true,
            checked_func = function() return current() == value end,
            callback = function() pick(value) end,
        })
    end
    return {
        text_func = function() return T(_("%1: %2"), title, label(current()) or "?") end,
        enabled_func = enabled,
        sub_item_table = sub,
    }
end

--- The page's rows for the book ui, as KOReader's menu items.
function ReplaySettings.items(ui)
    local dir = DataStorage:getSettingsDir()
    -- Both the local server and the fallback, whatever is chosen here about who answers;
    -- read again each time, for the names follow the models chosen
    local function parts()
        local written = ReplayAI.config(dir, true)
        if not written then return end
        local server = written.mode == "server" and written or nil
        return server, server and server.fallback or (not server and written) or nil
    end
    local server, direct = parts()
    if not (server or direct) then
        return {
            { text = _("The settings file is missing or invalid"), enabled = false },
            { text = dir .. "/" .. ReplayAI.CONFIG_FILE, enabled = false },
        }
    end
    local function serverNow() return (parts()) or server end
    local function directNow() return select(2, parts()) or direct end
    local function usesServer() return not chosen().direct end
    local items = {}

    table.insert(items, {
        text_func = function()
            local now = ReplayAI.config(dir)
            return T(_("In use: %1"), now and ReplaySettings.name(now) or "?")
        end,
        enabled = false,
    })
    -- The local server and what is its own, then the fallback and what is its own (the
    -- order the user asked for, 2026-12-14)
    local function check(now)
        return {
            text_func = function() return T(_("Test %1"), ReplaySettings.name(now())) end,
            keep_menu_open = true,
            callback = function() ReplaySettings.check(now()) end,
        }
    end
    if server then
        if direct then
            table.insert(items, {
                text = _("Use the local server"),
                checked_func = usesServer,
                callback = function() choose("direct", not chosen().direct) end,
            })
        end
        local enabled = direct and usesServer or nil
        table.insert(items, choice(T(_("%1 model"), server.name), ReplayAI.CLAUDE_MODELS,
            function() return serverNow().model end,
            function(value) keep("claude_model", value) end, ReplayAI.claudeLabel, enabled))
        table.insert(items, choice(T(_("%1 effort"), server.name), ReplayAI.EFFORTS,
            function() return serverNow().effort end,
            function(value) keep("claude_effort", value) end, ReplayAI.effortLabel, enabled))
        table.insert(items, check(serverNow))
    end
    if direct then
        if server then
            table.insert(items, {
                text_func = function() return T(_("Fall back to %1"), ReplaySettings.name(directNow())) end,
                checked_func = function() return not chosen().no_fallback end,
                enabled_func = usesServer,
                callback = function() choose("no_fallback", not chosen().no_fallback) end,
            })
        end
        local models = ReplayAI.models(direct)
        if models then
            local host = ReplayAI.host(direct)
            table.insert(items, choice(T(_("%1 model"), (ReplayAI.service(direct))), models,
                function() return directNow().model end,
                function(value) keep("models", value, host) end, ReplayAI.modelLabel))
        end
        table.insert(items, check(directNow))
    end
    return items
end

return ReplaySettings
