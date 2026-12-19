--[[--
PocKoBook: translations by DeepL.

KOReader translates with Google Translate, and nothing else: every translation goes
through Translator:loadPage, which asks Google and returns its answer as Google gives it.
Here that function asks DeepL instead and returns its answer in the same shape, so the
translation window, a translation saved as a note and whatever else uses it go on as before.

It needs a DeepL API key, which isn't in the plugin nor anywhere in its repository: a file
of KOReader's settings folder on the reader, written as its other settings are,

    settings/pockobook-deepl-key.lua        return "the key"

A .lua file, as everything else in that folder: the PocketBook's library lists a .txt
wherever it is, and showed the key's first file among the books.

Without that file, or if DeepL doesn't answer with a translation (a language it hasn't
got, the month's characters used up, a key no longer valid), the translation is Google's
as before, and a line in KOReader's log says why. The key is never logged.

What's sent to DeepL: the text to translate, the language to translate into and, when
KOReader isn't told to detect it, the language it's in; and the key, in a header. A key
ending in ":fx" is DeepL's free plan's, which has its own address.

What's lost with DeepL: Google's alternate translations and definition for a word or a
short phrase, and its romanisations. DeepL gives the translation and the language it found.

loadPage is KOReader's own, shared by everything in it: wrapped once, it stays so until
KOReader restarts, outside a book too.
]]

local DataStorage = require("datastorage")
local JSON = require("json")
local logger = require("logger")

local DeepL = {}

local KEY_FILE = "pockobook-deepl-key.lua"

-- KOReader's language codes to DeepL's target languages, where upper case isn't enough:
-- DeepL wants a variant of English and of Portuguese
local TARGETS = {
    en = "EN-GB",
    pt = "PT-PT",
}

--- The key, from its file in KOReader's settings folder; nil if there's none.
function DeepL.key()
    local chunk = loadfile(DataStorage:getSettingsDir() .. "/" .. KEY_FILE)
    if not chunk then return end
    local ok, key = pcall(chunk)
    if not ok or type(key) ~= "string" then return end
    key = key:match("^%s*(.-)%s*$")
    if key ~= "" then return key end
end

--- DeepL's answer as Google's, as far as KOReader reads it: [1] a list of slices, each the
--- translation then its original; [3] the language found, as KOReader names languages.
function DeepL.asGoogle(answer, text)
    local translations = type(answer) == "table" and answer.translations
    if type(translations) ~= "table" or #translations == 0 then return end
    local slices, found = {}, nil
    for _i, t in ipairs(translations) do
        if type(t.text) ~= "string" then return end
        table.insert(slices, { t.text, text })
        found = found or t.detected_source_language
    end
    return { slices, [3] = type(found) == "string" and found:lower() or nil }
end

-- The translation of text by DeepL, as Google's answer; nil and why if there's none
local function ask(key, text, target_lang, source_lang)
    local socket = require("socket")
    local socketutil = require("socketutil")
    local http = require("socket.http")
    local ltn12 = require("ltn12")

    local query = {
        text = { text },
        target_lang = TARGETS[target_lang] or target_lang:upper(),
    }
    if source_lang and source_lang ~= "auto" then query.source_lang = source_lang:upper() end
    local body = JSON.encode(query)
    local host = key:sub(-3) == ":fx" and "https://api-free.deepl.com" or "https://api.deepl.com"
    local sink = {}
    socketutil:set_timeout()
    -- Without its first result (the body, which goes to the sink)
    local code, headers, status = socket.skip(1, http.request{
        url = host .. "/v2/translate",
        method = "POST",
        headers = {
            ["Authorization"] = "DeepL-Auth-Key " .. key,
            ["Content-Type"] = "application/json",
            ["Content-Length"] = tostring(#body),
        },
        source = ltn12.source.string(body),
        sink = ltn12.sink.table(sink),
    })
    socketutil:reset_timeout()
    if headers == nil then return nil, "no answer (" .. tostring(status or code) .. ")" end
    if code ~= 200 then return nil, "HTTP status " .. tostring(status or code) end
    -- As KOReader decodes Google's: nil for a JSON null, so the result can cross from
    -- the subprocess the translation window asks in
    local ok, answer = pcall(JSON.decode, table.concat(sink), JSON.decode.simple)
    if not ok then return nil, "an answer that isn't JSON" end
    local result = DeepL.asGoogle(answer, text)
    if not result then return nil, "an answer without a translation" end
    return result
end

--- From now on, while the key's file is there.
function DeepL.install()
    local Translator = require("ui/translator")
    if Translator.pockobook_deepl then return end
    Translator.pockobook_deepl = true
    local google = Translator.loadPage
    Translator.loadPage = function(translator, text, target_lang, source_lang)
        local key = DeepL.key()
        if key and type(text) == "string" and type(target_lang) == "string" then
            local ok, result, why = pcall(ask, key, text, target_lang, source_lang)
            if ok and result then return result end
            logger.warn("pockobook: DeepL gave no translation, Google asked instead:", ok and why or result)
        end
        return google(translator, text, target_lang, source_lang)
    end
end

return DeepL
