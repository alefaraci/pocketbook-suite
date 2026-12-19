--[[--
PocKoBook: the plugin's own translations, over KOReader's.

The plugin's text went through KOReader's gettext, which has only KOReader's own strings:
with KOReader in Italian, what the plugin says that KOReader also says somewhere was in
Italian ("Settings", "Delete"), the rest stayed in English ("Book info", "Expand all"), and
a few came out in KOReader's sense, not the plugin's ("Progress", a reading status there:
"In corso").

So the plugin's modules take their `_` from here, not from "gettext": a string is looked up
first in the plugin's list for KOReader's language (pockobook/l10n_<two letters>.lua: l10n_it.lua
for Italian), then, as before, in KOReader's. The rest of KOReader's gettext (pgettext for
a string with a context, and so on) is reached through this one unchanged; ngettext, for a
number's singular and plural, looks in the plugin's list first too, where such an entry is
a pair: { singular, plural }.

The language is KOReader's as it started (changing it there asks for a restart anyway). A
language with no list here is as before: KOReader's strings where it has them, English
otherwise.

To add a language: a file l10n_<two letters>.lua beside this one, returning a table from
the English strings (exactly as in the code) to the translations. Text that the plugin
draws in capitals (titles, buttons) is capitalised by Lua, which leaves accented letters as
they are: such strings are best without them.

_meta.lua (the plugin's name and description in KOReader's plugin list) is read by KOReader
before the plugin's folder can be required from, and stays on KOReader's gettext.
]]

local GetText = require("gettext")

local L10n = {}

--- KOReader's language, as two lower-case letters ("it"), or nil for none (English).
function L10n.language()
    local lang = GetText.current_lang
    if type(lang) ~= "string" or lang == "C" then
        lang = rawget(_G, "G_reader_settings") and G_reader_settings:readSetting("language")
    end
    return type(lang) == "string" and lang:match("^(%a%a)") and lang:match("^(%a%a)"):lower() or nil
end

local catalog = false
do
    local lang = L10n.language()
    if lang then
        local ok, list = pcall(require, "pockobook/l10n_" .. lang)
        if ok and type(list) == "table" then catalog = list end
    end
end

function L10n.ngettext(msgid, msgid_plural, n)
    local own = catalog and catalog[msgid]
    if type(own) == "table" then return n == 1 and own[1] or own[2] end
    return GetText.ngettext(msgid, msgid_plural, n)
end

return setmetatable(L10n, {
    __call = function(_self, msgid)
        local own = catalog and catalog[msgid]
        if type(own) == "string" then return own end
        return GetText(msgid)
    end,
    -- pgettext and the rest: KOReader's
    __index = GetText,
})
