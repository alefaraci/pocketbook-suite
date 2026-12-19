--[[--
PocKoBook: the translation's window, without its buttons and laid out to be read.

KOReader shows a translation (Translator:_showTranslation) in its text viewer with two
rows of its own (Save main translation to note, Save all to note; Copy main translation,
Copy all) and the viewer's default row (Find, top, bottom, Close). None are shown here:
the window is closed with the × in its title, or a tap outside it, and the text scrolls
with a swipe. The ☰ in its title, the viewer's font settings, stays.

Its text is the original after a "▣" and, on the next line, the translation after a "●".
With `headings` it's the original under an "Original text" in bold, a gap, and the
translation under a "Translation", looking as a dictionary's definition does in KOReader's
dictionary window: the same font, its headings as that window's parts of speech ("Verb",
"Interjection": bold, the text's size). The viewer is given the text as HTML, which it can
show (as it does a file's), and its HTML is styled with the dictionary window's own style
sheet (DictQuickLookup:getHtmlDictionaryCss), where the viewer's has no font and so comes
out in a serif: on the device a font named on the paragraphs themselves was ignored.
The size is still the viewer's own (its ☰ sets it), which is the dictionary's unless
either was changed.

What KOReader adds below for a word or a short phrase follows as it was: a definition, and
the alternate translations unless `hide_alternates`. A text that isn't made as expected is
left as KOReader has it.

The viewer is made inside Translator's function with nothing to say so from outside. So
that function is wrapped to mark that it's running; the text viewer's constructor, to
change a viewer made meanwhile for a lookup (text_type "lookup", as the translation's is);
the viewer's init, to mark that such a viewer is being built, each time it is (it builds
itself again when its font size is changed); and the HTML widget's constructor, to give
the one built meanwhile the style sheet. All are KOReader's own, shared by everything in
it: they're wrapped once, and stay so until KOReader restarts, outside a book too.

The buttons' closing of the selection isn't lost: the viewer's close_callback, which
clears it, is left as it is.
]]

local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local TranslationLite = {}

local translating = 0 -- how many translations are being shown
local styling = 0     -- how many translation viewers are building themselves

-- The marks Translator puts before the original and before the translation
local ORIGINAL, TRANSLATED = "▣ ", "\n● "

--- A translation's text as Translator makes it, in its parts: the original, the
--- translation, and what follows them (nil if nothing does). Nothing if it isn't made so.
function TranslationLite.parts(text)
    if type(text) ~= "string" or text:sub(1, #ORIGINAL) ~= ORIGINAL then return end
    local from, to = text:find(TRANSLATED, 1, true)
    if not from then return end
    local original = text:sub(#ORIGINAL + 1, from - 1)
    local translation = text:sub(to + 1)
    -- What follows starts after an empty line, with one of Translator's own headings
    local cut
    for _i, heading in ipairs{ _("Alternate translations:"), _("Definition:") } do
        local at = translation:find("\n\n" .. heading, 1, true)
        if at and (not cut or at < cut) then cut = at end
    end
    local more
    if cut then
        more = translation:sub(cut + 2)
        translation = translation:sub(1, cut - 1)
    end
    return original, translation, more
end

--- What follows a translation, without its alternate translations: the definition, if
--- there's one, else nothing.
function TranslationLite.withoutAlternates(more)
    local alternates = _("Alternate translations:")
    if not more or more:sub(1, #alternates) ~= alternates then return more end
    local at = more:find("\n\n" .. _("Definition:"), 1, true)
    return at and more:sub(at + 2) or nil
end

local function escape(text)
    text = text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    -- Lines as they are; a tab (the definitions' indent) as four fixed spaces
    return (text:gsub("\t", "\u{00A0}\u{00A0}\u{00A0}\u{00A0}"):gsub("\n", "<br/>"))
end

--- The parts as HTML for the text viewer: each of the first two under its heading, bold as
--- a dictionary's part of speech (a <b> there too), a gap between them. The font is the
--- style sheet's (see install).
function TranslationLite.html(original, translation, more)
    local heading = '<p style="margin: 0 0 0.3em 0;"><b>%s</b></p>'
    local out = {
        heading:format(escape(_("Original text"))),
        '<p style="margin: 0 0 1.4em 0;">' .. escape(original) .. "</p>",
        heading:format(escape(_("Translation"))),
        '<p style="margin: 0;">' .. escape(translation) .. "</p>",
    }
    if more and more ~= "" then
        table.insert(out, '<p style="margin: 1.4em 0 0 0;">' .. escape(more) .. "</p>")
    end
    return table.concat(out, "\n")
end

--- KOReader's translation window, from now on without buttons. headings: and with its
--- text under "Original text" and "Translation". hide_alternates: and, with headings,
--- without the alternate translations.
function TranslationLite.install(headings, hide_alternates)
    local Translator = require("ui/translator")
    if Translator.pockobook_plain then return end
    Translator.pockobook_plain = true
    local TextViewer = require("ui/widget/textviewer")

    local show = Translator._showTranslation
    Translator._showTranslation = function(translator, ...)
        translating = translating + 1
        -- It waits for the translation service on the way (it yields): counted down
        -- whether it ends well or not
        local ok, err = pcall(show, translator, ...)
        translating = translating - 1
        if not ok then error(err, 0) end
    end

    local new = TextViewer.new
    TextViewer.new = function(class, o)
        if translating > 0 and type(o) == "table" and o.text_type == "lookup" then
            -- An empty table, and no default row: the viewer adds its own only for none
            o.buttons_table = {}
            o.add_default_buttons = false
            if headings then
                local original, translation, more = TranslationLite.parts(o.text)
                if original then
                    if hide_alternates then more = TranslationLite.withoutAlternates(more) end
                    o.text = TranslationLite.html(original, translation, more)
                    o.text_format = "html"
                    -- For its init, below: this one's HTML gets the dictionary's style
                    o.pockobook_translation = true
                end
            end
        end
        return new(class, o)
    end

    if not headings then return end
    local DictQuickLookup = require("ui/widget/dictquicklookup")
    local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")

    local init = TextViewer.init
    TextViewer.init = function(viewer, ...)
        if not viewer.pockobook_translation then return init(viewer, ...) end
        styling = styling + 1
        local ok, err = pcall(init, viewer, ...)
        styling = styling - 1
        if not ok then error(err, 0) end
    end

    local new_html = ScrollHtmlWidget.new
    ScrollHtmlWidget.new = function(class, o)
        if styling > 0 and type(o) == "table" then
            -- The dictionary window's style sheet, which it makes without its window: it
            -- reads KOReader's settings (justified or not) and, of the window, only a
            -- dictionary's own additions, which there are none of here
            local ok, css = pcall(DictQuickLookup.getHtmlDictionaryCss, {})
            if ok and type(css) == "string" then o.css = css end
        end
        return new_html(class, o)
    end
end

return TranslationLite
