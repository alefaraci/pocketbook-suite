--[[--
PocKoBook: the instructions the replay sends to the AI, and the message that
carries the book's text.

The instructions live in the plugin's prompts/ folder, in English: replay.md for a first
replay and replay-update.md for an update from a previous one. ReplayPrompt.load reads them
and drops their <!-- --> comments, which are notes for whoever edits them (and StoryBack's
credit), not for the AI. Each file describes the whole shape of the answer
(ReplayResult.schema()), since a service that is OpenAI-compatible gets only the
instructions, not the schema.

ReplayPrompt.build fills the instructions' two placeholders: {{LANGUAGE_RULE}}, the language
to write in, and {{COVERAGE}}, which part of the book the text covers when it was cut
(empty otherwise). The user message is the previous replay (recap and X-Ray only), as JSON,
when updating, then the text between <<<BOOK TEXT and BOOK TEXT>>>. Nothing else goes in:
not the book's title, author or file name, which must never reach an outside service.

ReplayPrompt.languageName turns the book's language code (doc_props.language: "it",
"it-IT", "ita") into the English name the instructions use, as a hint only.

Nothing is written and nothing is sent here.
]]

local json = require("json")

local ReplayPrompt = {}

local FILES = { replay = "replay.md", update = "replay-update.md" }

-- The frame around the book's text in the user message
local TEXT_OPEN, TEXT_CLOSE = "<<<BOOK TEXT", "BOOK TEXT>>>"

-- ISO 639-1 and 639-2 (both forms) codes, to the language's English name
local LANGUAGES = {
    Arabic = { "ar", "ara" }, Catalan = { "ca", "cat" }, Chinese = { "zh", "zho", "chi" },
    Czech = { "cs", "ces", "cze" }, Danish = { "da", "dan" }, Dutch = { "nl", "nld", "dut" },
    English = { "en", "eng" }, Finnish = { "fi", "fin" }, French = { "fr", "fra", "fre" },
    German = { "de", "deu", "ger" }, Greek = { "el", "ell", "gre" }, Hebrew = { "he", "heb" },
    Hungarian = { "hu", "hun" }, Italian = { "it", "ita" }, Japanese = { "ja", "jpn" },
    Korean = { "ko", "kor" }, Latin = { "la", "lat" }, Norwegian = { "no", "nb", "nn", "nor", "nob", "nno" },
    Polish = { "pl", "pol" }, Portuguese = { "pt", "por" }, Romanian = { "ro", "ron", "rum" },
    Russian = { "ru", "rus" }, Spanish = { "es", "spa" }, Swedish = { "sv", "swe" },
    Turkish = { "tr", "tur" }, Ukrainian = { "uk", "ukr" },
}
local BY_CODE = {}
for name, codes in pairs(LANGUAGES) do
    for _i, code in ipairs(codes) do BY_CODE[code] = name end
end

-- The plugin's folder, from this file's own path: <plugin>/pockobook/replayprompt.lua
local function pluginDir()
    local source = debug.getinfo(1, "S").source
    local path = source:sub(1, 1) == "@" and source:sub(2) or source
    return path:match("^(.*)[/\\]pockobook[/\\][^/\\]+$") or "."
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

local function clean(content)
    content = content:gsub("<!%-%-.-%-%->", "")
    return (content:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Reads the two instructions from <plugin_dir>/prompts/ (plugin_dir: the plugin's folder,
-- found from this file's path when nil). Returns { replay, update }, or nil and "no_prompts".
function ReplayPrompt.load(plugin_dir)
    local dir = (plugin_dir or pluginDir()) .. "/prompts/"
    local prompts = {}
    for key, file in pairs(FILES) do
        local content = readFile(dir .. file)
        if not content then return nil, "no_prompts" end
        content = clean(content)
        if content == "" then return nil, "no_prompts" end
        prompts[key] = content
    end
    return prompts
end

-- The English name of the language with this code ("it", "it-IT", "ita"), or nil
function ReplayPrompt.languageName(code)
    if type(code) ~= "string" then return nil end
    local base = code:match("^%s*(%a+)")
    return base and BY_CODE[base:lower()]
end

local function languageRule(args)
    if args.language_forced then
        return "Write everything in " .. args.language_forced .. "."
    end
    local rule = "Write everything in the language the provided text is written in."
    if args.language_hint then
        rule = rule .. " The book's metadata says " .. args.language_hint .. "; trust the text over the metadata."
    end
    return rule
end

local function coverage(args)
    if not args.truncated then return "" end
    local covers = args.covers
    if covers and tonumber(covers.from) and tonumber(covers.to) then
        return string.format("The text covers about %d%% to %d%% of the book; the earlier part is missing: do not guess it.",
            math.floor(covers.from + 0.5), math.floor(covers.to + 0.5))
    end
    return "The text is only the most recent part of what was read; the earlier part is missing: do not guess it."
end

-- Fills the instructions and frames the text. args: text, truncated, covers = { from, to }
-- (percentages of the book), language_hint, language_forced, previous (a replay result;
-- only its recap and xray are sent). Returns { system, user }.
function ReplayPrompt.build(prompts, args)
    local template = args.previous and prompts.update or prompts.replay
    local values = { LANGUAGE_RULE = languageRule(args), COVERAGE = coverage(args) }
    -- A function as the replacement, so a "%" in a value stays as it is
    local system = template:gsub("{{([%u_]+)}}", function(name) return values[name] end)
    system = system:gsub("\n\n\n+", "\n\n")
    local parts = {}
    if args.previous then
        local previous = { recap = args.previous.recap, xray = args.previous.xray }
        parts[#parts + 1] = "Previous replay:\n" .. json.encode(previous) .. "\n\n"
        parts[#parts + 1] = "The text read since then:\n"
    else
        parts[#parts + 1] = "The text read so far:\n"
    end
    -- The book can't close the frame early or open a second one: its own markers, with
    -- three brackets or more, keep only two
    local text = (args.text or ""):gsub("BOOK TEXT>>>+", "BOOK TEXT>>"):gsub("<<<+BOOK TEXT", "<<BOOK TEXT")
    parts[#parts + 1] = TEXT_OPEN .. "\n" .. text .. "\n" .. TEXT_CLOSE
    return { system = system, user = table.concat(parts) }
end

return ReplayPrompt
