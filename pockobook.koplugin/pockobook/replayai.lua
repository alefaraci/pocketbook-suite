--[[--
PocKoBook: the replay's request to the AI service, and its answer read back.

This module builds the HTTP request and reads the HTTP answer; it never touches the network
itself, whoever sends it passes it the answer's code and body.

Settings are a file of KOReader's settings folder on the reader, written as its other
settings are (a .lua file: the PocketBook's library lists a .txt among the books),

    settings/pockobook-replay.lua   return { mode = "anthropic", key = "...", model = "...",
                                              endpoint = "...", max_chars = 300000,
                                              timeout = 180, language = "Italian" }

mode is "server" (the local server: server = { url = "https://...", token = "...",
name = "Claude Code", model = "claude-sonnet-5-5", effort = "medium" }, the last three being optional: what
answers behind it, and the model and effort it is asked to use, see below; and
optionally fallback = "anthropic" or "openai", naming which of the flat direct settings below
to ask about using if the server doesn't answer; the server's address is https:// alone), or
"anthropic" (Anthropic's Messages API; the key is needed) or "openai" (any server
speaking the chat completions API, such as one at home; endpoint and model are needed, the
key only if the server asks for one). The key is never in the plugin or its repository,
never in a request's body, never in a message returned from here: only in a header.

What is chosen on the reader (replaysettings.lua) is kept in KOReader's settings under
ReplayAI.CHOICES and laid over the file's: who answers (direct, no_fallback), the local
server's model and effort (claude_model, claude_effort: Claude's models by name and Claude Code's effort
levels, sent with each request, the server passes them to Claude Code), and a direct
service's model by its host (models = { [host] = "..." }), picked from the list the service
gave at its last check (listed = { [host] = { ... } }), or from the one written here for
Google AI Studio.

What's sent, and where: to the endpoint's host alone, the system and user instructions
built by replayprompt (the book's text read up to the reading position, as the prompt says,
and the replay so far when there is one) and the model's name. With Anthropic also the
JSON Schema the answer must follow (output_config.format) and the effort; no thinking
field (the model thinks always) and no temperature (a 400 from this API version on).

The answer's text, a JSON object, is found between its first "{" and its last "}", then
checked by replayresult. Messages returned for what went wrong: bad_key, quota, busy,
refused, too_long, bad_answer; and as a third value the service's own wording, if any.
]]

local ReplayResult = require("pockobook/replayresult")
local JSON = require("json")

local ReplayAI = {}

ReplayAI.CONFIG_FILE = "pockobook-replay.lua"

local ANTHROPIC_ENDPOINT = "https://api.anthropic.com/v1"
local ANTHROPIC_VERSION = "2026-10-21"
local ANTHROPIC_MODEL = "claude-opus-5-5"
local MAX_TOKENS = 16000
local DEFAULT_CHARS, MIN_CHARS, MAX_CHARS = 300000, 2000, 2000000
local DEFAULT_TIMEOUT = 180

--- The models the local server's Claude Code can be asked for, by their full names (the
--- user, 2026-12-14: said with their version, "Sonnet 5.5"; a full name is what runs, an
--- alias moves to the next version by itself), and Claude Code's effort levels (2.1.345,
--- `claude --help`), and where the local server starts from.
ReplayAI.CLAUDE_MODELS = { "claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5" }
ReplayAI.EFFORTS = { "low", "medium", "high", "xhigh", "max" }
-- (Sonnet 5.5: what the server's Claude Code ran by itself until 2026-12-14, when no model
-- was asked for; all four answered there that day)
ReplayAI.CLAUDE_MODEL = "claude-sonnet-5-5"
ReplayAI.EFFORT = "medium"
-- Claude Code's aliases, as a settings file or a choice of before may have them
local CLAUDE_ALIASES = { fable = "claude-fable-5-2", opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5",
    haiku = "claude-haiku-5-5" }

--- Google AI Studio's host, and its models that write text as its list gave them on
--- 2026-12-14 (ReplayAI.textModels): what can be picked before a check has fetched the list.
ReplayAI.GEMINI_HOST = "generativelanguage.googleapis.com"
ReplayAI.GEMINI_MODELS = {
    "gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.5-pro", "gemini-3-flash-preview",
    "gemini-3.1-flash-lite", "gemini-3.1-flash-lite-preview", "gemini-3.1-pro-preview",
    "gemini-3.5-flash", "gemini-3.5-flash-lite", "gemini-3.6-flash", "gemini-3.7-flash",
    "gemini-3.8-flash", "gemini-4-argon", "gemini-4-carbon", "gemini-4-hydrogen", "gemini-4-neon",
    "gemini-decision-1", "gemini-flash-latest", "gemini-flash-lite-latest",
    "gemini-omni-1.1-flash", "gemini-omni-1.2-flash", "gemini-omni-flash-preview", "gemini-pro-latest",
}
local MAX_LISTED = 80

local function nonEmpty(value)
    if type(value) ~= "string" then return end
    value = value:match("^%s*(.-)%s*$")
    if value ~= "" then return value end
end

-- A model's name as the local server takes it (it ends on a command line there): plain
local function plainModel(value)
    value = nonEmpty(value)
    if value and #value <= 64 and value:match("^[a-z0-9][a-z0-9.%[%]%-]*$") then
        return CLAUDE_ALIASES[value] or value
    end
end

local function effort(value)
    for _i, known in ipairs(ReplayAI.EFFORTS) do
        if value == known then return known end
    end
end

-- A direct config (anthropic or openai) from the flat lines of raw, for mode, with the
-- model chosen on the reader for its host, if any, in place of the file's; nil and why if
-- it's incomplete: no_key, no_endpoint, no_model.
local function directConfig(raw, mode, choices)
    local config = { mode = mode, key = nonEmpty(raw.key) }
    config.endpoint = nonEmpty(raw.endpoint)
    if mode == "anthropic" then
        if not config.key then return nil, "no_key" end
        config.endpoint = config.endpoint or ANTHROPIC_ENDPOINT
    elseif not config.endpoint then
        return nil, "no_endpoint"
    end
    local picked = type(choices.models) == "table" and nonEmpty(choices.models[ReplayAI.host(config)])
    config.model = picked or nonEmpty(raw.model) or (mode == "anthropic" and ANTHROPIC_MODEL or nil)
    if not config.model then return nil, "no_model" end
    return config
end

-- max_chars, timeout and language, the same for the server and for its fallback
local function limits(raw, config)
    local chars = tonumber(raw.max_chars) or DEFAULT_CHARS
    config.max_chars = math.floor(math.max(MIN_CHARS, math.min(MAX_CHARS, chars)))
    local timeout = tonumber(raw.timeout)
    config.timeout = timeout and timeout > 0 and timeout or DEFAULT_TIMEOUT
    config.language = nonEmpty(raw.language)
    return config
end

-- The local server's address (no trailing slash) and token, from raw.server; nil and why if
-- they can't be used: no_url, bad_url, no_token.
local function serverConfig(raw, choices)
    local server = type(raw.server) == "table" and raw.server or {}
    local url = nonEmpty(server.url)
    if not url then return nil, "no_url" end
    if not url:match("^https://[^/]") then return nil, "bad_url" end
    local token = nonEmpty(server.token)
    if not token then return nil, "no_token" end
    return {
        mode = "server", url = (url:gsub("/+$", "")), token = token,
        -- name: what answers behind it, for the screen's messages
        name = nonEmpty(server.name) or "Claude Code",
        -- what it is asked to use: the reader's choice, the file's, or where it starts from
        model = plainModel(choices.claude_model) or plainModel(server.model) or ReplayAI.CLAUDE_MODEL,
        effort = effort(choices.claude_effort) or effort(server.effort) or ReplayAI.EFFORT,
    }
end

-- Where what's chosen on the reader is kept, in KOReader's settings (replaysettings.lua):
-- { direct = true } asks the fallback's service straight away, never the local server;
-- { no_fallback = true } has no fallback asked when the server isn't answering; the models
-- and the effort as said at the top
ReplayAI.CHOICES = "pockobook_magic_lens"

local function chosen()
    local ok, kept = pcall(function() return G_reader_settings:readSetting(ReplayAI.CHOICES) end)
    return ok and type(kept) == "table" and kept or {}
end

--- The settings, from their file in settings_dir, with what's chosen on the reader laid
--- over them (as_written: the models and the effort chosen, but both the local server and
--- its fallback whatever is chosen about who answers); nil and why if they can't be
--- used: no_file, bad_file, bad_mode, no_key, no_endpoint, no_model; with the server mode
--- also no_url, bad_url, no_token, bad_fallback.
function ReplayAI.config(settings_dir, as_written)
    local chunk = loadfile(settings_dir .. "/" .. ReplayAI.CONFIG_FILE)
    if not chunk then
        local f = io.open(settings_dir .. "/" .. ReplayAI.CONFIG_FILE, "r")
        if not f then return nil, "no_file" end
        f:close()
        return nil, "bad_file"
    end
    local ok, raw = pcall(chunk)
    if not ok or type(raw) ~= "table" then return nil, "bad_file" end
    local config, why
    local choices = chosen()
    if raw.mode == "server" then
        config, why = serverConfig(raw, choices)
        if not config then return nil, why end
        local fallback = raw.fallback
        if fallback ~= nil then
            if fallback ~= "anthropic" and fallback ~= "openai" then return nil, "bad_fallback" end
            config.fallback = directConfig(raw, fallback, choices)
            if not config.fallback then return nil, "bad_fallback" end
            limits(raw, config.fallback)
        end
    elseif raw.mode == "anthropic" or raw.mode == "openai" then
        config, why = directConfig(raw, raw.mode, choices)
        if not config then return nil, why end
    else
        return nil, "bad_mode"
    end
    config = limits(raw, config)
    if not as_written and config.mode == "server" then
        if choices.direct and config.fallback then return config.fallback end
        if choices.no_fallback then config.fallback = nil end
    end
    return config
end

--- The host of the endpoint (of the local server in the server mode), to say where the text goes.
function ReplayAI.host(config)
    local rest = (config.url or config.endpoint):gsub("^%a[%w+.-]*://", "")
    rest = rest:gsub("^[^@/]*@", "")
    return (rest:match("^%[[^%]]+%]") or rest:match("^[^:/?#]*"))
end

-- The services known by their host, as their makers call them (the model asked there is
-- said after: ReplayAI.service)
local SERVICES = {
    ["generativelanguage.googleapis.com"] = "Google AI Studio",
    ["api.anthropic.com"] = "Anthropic",
    ["api.openai.com"] = "OpenAI",
    ["openrouter.ai"] = "OpenRouter",
    ["api.mistral.ai"] = "Mistral",
    ["api.deepseek.com"] = "DeepSeek",
}

--- A model's name for the screen: "gemini-3.5-flash-lite" as "Gemini 3.5 Flash Lite",
--- "claude-opus-5-5" as "Claude Opus 5.5", an alias of Claude Code's ("opus") as "Opus";
--- any other as it is.
function ReplayAI.modelLabel(id)
    if type(id) ~= "string" or id == "" then return end
    id = id:match("^models/(.+)$") or id
    if id:match("^%l+$") then return id:sub(1, 1):upper() .. id:sub(2) end
    local claude = id:match("^claude%-") ~= nil
    if not claude and not id:match("^gemini%-") then return id end
    local words = {}
    for word in id:gmatch("[^-]+") do
        local last = words[#words]
        -- Anthropic writes a version's point as a hyphen
        if claude and last and last:match("^%d+$") and word:match("^%d%d?%f[%D]") then
            words[#words] = last .. "." .. word
        else
            words[#words + 1] = word:sub(1, 1):upper() .. word:sub(2)
        end
    end
    return table.concat(words, " ")
end

--- A model of Claude's after "Claude Code": "claude-sonnet-5-5" as "Sonnet 5.5".
function ReplayAI.claudeLabel(id)
    local label = ReplayAI.modelLabel(id)
    return label and (label:match("^Claude (.+)$") or label)
end

--- An effort for the screen, with a capital (the user, 2026-12-14): "Medium", "Xhigh".
function ReplayAI.effortLabel(value)
    if type(value) ~= "string" or value == "" then return end
    return value:sub(1, 1):upper() .. value:sub(2)
end

--- What config asks, in words for the screen rather than a host's name (the user,
--- 2026-12-14: "generativelanguage.googleapis.com" said nothing; then: the model named
--- each time): a known service's name, or the host as it is, and the model asked there
--- ("Google AI Studio", "Gemini 3.5 Flash Lite"). For the local server, nil and what
--- answers behind it with its model and effort ("Claude Code Sonnet 5.5 Medium"), as far as its
--- settings say (the caller has the words for "the local server").
function ReplayAI.service(config)
    if config.mode == "server" then
        local parts = {}
        if config.name then parts[#parts + 1] = config.name end
        if config.model then parts[#parts + 1] = ReplayAI.claudeLabel(config.model) end
        if config.effort then parts[#parts + 1] = ReplayAI.effortLabel(config.effort) end
        return nil, #parts > 0 and table.concat(parts, " ") or nil
    end
    local host = ReplayAI.host(config)
    return SERVICES[host] or host, ReplayAI.modelLabel(config.model)
end

-- What in a Google model's name says it doesn't write text from text
local NOT_TEXT = { "image", "tts", "audio", "live", "transcribe", "embedding", "robotics",
    "computer-use", "banana", "translate", "customtools" }

--- The models to pick from in a service's own list of them (the body of its answer to
--- ReplayAI.probe, {"data":[{"id":...}]}), for the service at host: their names, in
--- order, Google's without those that draw, speak or listen; nil if the body has none.
function ReplayAI.textModels(host, body)
    local ok, answer = pcall(JSON.decode, body)
    if not ok or type(answer) ~= "table" or type(answer.data) ~= "table" then return end
    local ids, seen = {}, {}
    for _i, model in ipairs(answer.data) do
        local id = type(model) == "table" and type(model.id) == "string" and model.id or ""
        id = id:match("^models/(.+)$") or id
        local keep = #id > 0 and #id <= 80 and id:match("^[%w._:/%-]+$") and not seen[id]
        if keep and host == ReplayAI.GEMINI_HOST then
            keep = id:match("^gemini%-") ~= nil
            for _j, word in ipairs(NOT_TEXT) do
                if id:find(word, 1, true) then keep = false end
            end
        end
        if keep then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    if #ids == 0 then return end
    table.sort(ids)
    while #ids > MAX_LISTED do table.remove(ids) end
    return ids
end

--- The models config's service can be asked for, to pick one on the reader: its list
--- from its last check, or Google AI Studio's written here; nil for a service with neither
--- (its model is the file's) and for the local server (ReplayAI.CLAUDE_MODELS).
function ReplayAI.models(config)
    if config.mode == "server" then return end
    local host = ReplayAI.host(config)
    local listed = chosen().listed
    local list = type(listed) == "table" and type(listed[host]) == "table" and #listed[host] > 0 and listed[host]
        or (host == ReplayAI.GEMINI_HOST and ReplayAI.GEMINI_MODELS) or nil
    if not list then return end
    local copy, has = {}, false
    for _i, id in ipairs(list) do
        if type(id) == "string" then
            copy[#copy + 1] = id
            has = has or id == config.model
        end
    end
    -- the one in use is always there to go back to
    if not has and config.model then table.insert(copy, 1, config.model) end
    return copy
end

--- The least there is to ask of config's service, to see that it answers and takes the
--- key or the token (replaysettings.lua): the local server's health, a service's list of
--- models. { url, method, headers }; no body, and nothing of any book.
function ReplayAI.probe(config)
    if config.mode == "server" then
        -- (home: the local server's, which may go through Tailscale, replaytunnel.lua)
        return { url = config.url .. "/v1/health", method = "GET",
            headers = { ["Authorization"] = "Bearer " .. config.token }, home = true }
    end
    local base = config.endpoint:gsub("/+$", "")
    if config.mode == "anthropic" then
        return { url = base .. "/models", method = "GET",
            headers = { ["x-api-key"] = config.key, ["anthropic-version"] = ANTHROPIC_VERSION } }
    end
    return { url = base .. "/models", method = "GET", headers = { ["Authorization"] = "Bearer " .. config.key } }
end

--- The request for prompt ({ system, user }): { url, headers, body }.
function ReplayAI.request(config, prompt)
    local base = config.endpoint:gsub("/+$", "")
    if config.mode == "anthropic" then
        return {
            url = base .. "/messages",
            headers = {
                ["x-api-key"] = config.key,
                ["anthropic-version"] = ANTHROPIC_VERSION,
                ["content-type"] = "application/json",
            },
            body = JSON.encode({
                model = config.model,
                max_tokens = MAX_TOKENS,
                system = prompt.system,
                messages = { { role = "user", content = prompt.user } },
                output_config = {
                    effort = "medium",
                    format = { type = "json_schema", schema = ReplayResult.schema() },
                },
            }),
        }
    end
    local headers = { ["content-type"] = "application/json" }
    if config.key then headers.Authorization = "Bearer " .. config.key end
    return {
        url = base .. "/chat/completions",
        headers = headers,
        body = JSON.encode({
            model = config.model,
            messages = {
                { role = "system", content = prompt.system },
                { role = "user", content = prompt.user },
            },
            max_tokens = MAX_TOKENS,
            stream = false,
            response_format = { type = "json_object" },
        }),
    }
end

local MAX_DETAIL = 300

-- The service's wording, without the key (a service may echo it) and not too long to show
local function scrub(config, detail)
    if not detail then return end
    local key = config.key
    if key and key ~= "" then
        local at = detail:find(key, 1, true)
        while at do
            detail = detail:sub(1, at - 1) .. "***" .. detail:sub(at + #key)
            at = detail:find(key, at + 3, true)
        end
    end
    if #detail > MAX_DETAIL then
        local cut = MAX_DETAIL
        while cut > 0 and detail:byte(cut + 1) and detail:byte(cut + 1) >= 0x80 and detail:byte(cut + 1) < 0xC0 do
            cut = cut - 1
        end
        detail = detail:sub(1, cut) .. "..."
    end
    return detail
end

local function decode(body)
    if type(body) ~= "string" then return end
    local ok, value = pcall(JSON.decode, body)
    if ok and type(value) == "table" then return value end
end

-- The answer's text, why it stopped early if it did, and its token counts
local function textOf(config, answer)
    if config.mode == "anthropic" then
        local text
        if type(answer.content) == "table" then
            for _i, block in ipairs(answer.content) do
                if type(block) == "table" and block.type == "text" and type(block.text) == "string" then
                    text = block.text
                    break
                end
            end
        end
        local stop = answer.stop_reason
        local usage = type(answer.usage) == "table" and answer.usage or {}
        return text, stop == "refusal" and "refused" or stop == "max_tokens" and "too_long" or nil,
            usage.input_tokens, usage.output_tokens
    end
    local choice = type(answer.choices) == "table" and type(answer.choices[1]) == "table" and answer.choices[1] or {}
    local message = type(choice.message) == "table" and choice.message or {}
    local usage = type(answer.usage) == "table" and answer.usage or {}
    return type(message.content) == "string" and message.content or nil,
        choice.finish_reason == "length" and "too_long" or nil,
        usage.prompt_tokens, usage.completion_tokens
end

--- The result in the service's answer, or nil, a message (see the top) and the service's
--- wording of what went wrong, if it gave any.
function ReplayAI.parse(config, http_code, body)
    local answer = decode(body)
    if http_code ~= 200 then
        local detail = answer and type(answer.error) == "table" and nonEmpty(answer.error.message)
        local message
        if http_code == 401 or http_code == 403 then message = "bad_key"
        elseif http_code == 429 then message = "quota"
        elseif type(http_code) == "number" and (http_code == 529 or (http_code >= 500 and http_code <= 599)) then
            message = "busy"
        else message = "refused" end
        return nil, message, scrub(config, detail or nil)
    end
    if not answer then return nil, "bad_answer" end
    local text, stopped, input_tokens, output_tokens = textOf(config, answer)
    if stopped then return nil, stopped end
    if not text then return nil, "bad_answer" end
    local from = text:find("{", 1, true)
    local to = text:match("^.*()}")
    if not from or not to or to < from then return nil, "bad_answer" end
    local object = decode(text:sub(from, to))
    if not object then return nil, "bad_answer" end
    local result, why = ReplayResult.validate(object)
    if not result then return nil, "bad_answer", why end
    result.input_tokens = tonumber(input_tokens)
    result.output_tokens = tonumber(output_tokens)
    return result
end

return ReplayAI
