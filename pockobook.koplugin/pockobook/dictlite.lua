--[[--
PocKoBook: KOReader's dictionary window, pared down.

KOReader's window for a word looked up (DictQuickLookup) has a pencil beside the word, which
opens it for editing, and rows of buttons under the definition, chosen in its Dictionary
settings (Customize buttons). Here:

- the W of Wikipedia is a narrow button at the right of the row that has "Add to vocabulary
  builder" (the last row, if that one isn't there; a row of its own, if there are none). It
  looks the word up on Wikipedia, as the window's own Wikipedia button does, which can then
  be left out of the rows;
- the pencil isn't drawn and doesn't answer (`hide_pencil`);
- where the pencil isn't drawn, the count of results ("1 / 2") stands at the window's right
  edge, where the definition's lines end, not a pencil's width in from it;
- the first result's definition doesn't end with a rule and "(query : word)" (`hide_query`).
  KOReader adds them when there are several results, with a method of the window's it keeps
  apart so that it can be taken out: addQueryWordToResult.

- "Add to vocabulary builder" is "Remove from vocabulary builder" from the start for a word
  that is in the vocabulary already (the user, 2026-12-17). KOReader's button always starts
  as Add and only turns while its window is up, so a word added before couldn't be taken out
  from there. KOReader's own note on the window of what the button does next
  (_vocabbuilder_action_state: false, it removes) is set to what the database says, as the
  window is made and at each other result shown, whose word may be another.

A Wikipedia result's window is the same widget, with rows KOReader doesn't let be chosen.
There (`plain_wikipedia`) only Full article and Language are left of them: Add to
vocabulary builder, the two arrows, Highlight and Close go, and the pencil with them. It's
closed with its × or a tap outside, and a swipe across the text goes to the next result. A
full article's window, with its Save as EPUB and Close, is KOReader's as it is.

None of this can be asked of the window from outside: the pencil is a local of
DictQuickLookup:init, and a button registered by a plugin can't have an icon. So init is
wrapped to say which window is being built, the icon button's constructor to change the
pencil made meanwhile, and buildButtonLayout to add the button to the rows it returns. All
three are KOReader's own, shared by everything in it: wrapped once, they stay so until
KOReader restarts, outside a book too.

The W is the plugin's own icon, which KOReader's buttons can't be given: they take an icon's
name among KOReader's own. So the button is made with one of those, and its image is then
pointed at the plugin's file and drawn again.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local Screen = Device.screen

local DictLite = {}

local BUTTON_ID = "pockobook_wikipedia"
-- The W's size and its button's width, in KOReader's own units (its buttons' text is 20)
local ICON_SIZE, BUTTON_WIDTH = 28, 70

-- The buttons a Wikipedia result's window loses, by KOReader's ids
local WIKIPEDIA_GONE = {
    vocabulary = true,
    prev_dict = true,
    next_dict = true,
    highlight = true,
    close = true,
}

-- The vocabulary's button made to say and do what fits the window's word. button: what has
-- the text (a button yet to be made, or one already on the screen)
local function matchVocabulary(dict, set)
    local ok, known = pcall(function() return require("pockobook/vocabulary").has(dict.lookupword) end)
    if not ok then
        logger.warn("PocKoBook: the vocabulary wasn't asked about a word:", known)
        return
    end
    local _ = require("gettext") -- KOReader's own words, as its button changes to
    dict._vocabbuilder_action_state = not known
    set(known and _("Remove from vocabulary builder") or _("Add to vocabulary builder"))
end

local building -- the dictionary window being built, if one is

-- The window's Wikipedia lookup, a moment later, as its own button does it
local function lookUp(dict)
    UIManager:scheduleIn(0.1, function() dict:lookupWikipedia(false) end)
end

--- From now on. plugin_dir: where the plugin is, for its icon. hide_pencil: the pencil
--- beside the word isn't shown. plain_wikipedia: a Wikipedia result's window keeps only
--- Full article and Language.
--- no_wikipedia: without the W (the plugin's own apps, appscreen.lua, which have no
--- Wikipedia to ask): the pencil alone is seen to.
--- hide_query: a dictionary's first result doesn't end with "(query : word)".
function DictLite.install(plugin_dir, hide_pencil, plain_wikipedia, no_wikipedia, hide_query)
    local DictQuickLookup = require("ui/widget/dictquicklookup")
    if DictQuickLookup.pockobook_lite then return end
    -- The W alone, with less room around it than the selection popup's icon has
    local icon_file = (plugin_dir or ".") .. "/icons/pockobook_wikipedia_small.svg"
    if not no_wikipedia and lfs.attributes(icon_file, "mode") ~= "file" then return end
    DictQuickLookup.pockobook_lite = true

    local add_query = DictQuickLookup.addQueryWordToResult
    if hide_query and type(add_query) == "function" then
        DictQuickLookup.addQueryWordToResult = function(dict, ...)
            if dict.is_wiki then return add_query(dict, ...) end
        end
    end

    -- Whether a window has no pencil beside its word: a dictionary's with hide_pencil, a
    -- Wikipedia result's with plain_wikipedia, the X-Ray's own (xraywindow.lua)
    local function pencilGone(dict)
        if dict.pockobook_xray then return true end
        if dict.is_wiki then return plain_wikipedia and not dict.is_wiki_fullpage end
        return hide_pencil and true or false
    end

    local init = DictQuickLookup.init
    DictQuickLookup.init = function(dict, ...)
        local outer = building
        building = dict
        -- The count of results ("1 / 2") is put a pencil's width in from the right, for
        -- the pencil beside it. Without the pencil it goes to the edge the definition's
        -- lines end at (the user, 2026-12-14): for the time this window is built, the
        -- frame it's made in is given no room at its right. That frame is told by what
        -- KOReader makes it with: at the right of its row, room at its right, text in it.
        local FrameContainer, own_new, flush
        if pencilGone(dict) then
            local found, class = pcall(require, "ui/widget/container/framecontainer")
            if found and type(class) == "table" and type(class.new) == "function" then
                FrameContainer, own_new = class, rawget(class, "new")
                local new = class.new
                flush = function(self, o)
                    if type(o) == "table" and o.overlap_align == "right" and (o.padding_right or 0) > 0
                        and o.bordersize == 0 and type(o[1]) == "table" and o[1].text ~= nil then
                        o.padding_right = 0
                    end
                    return new(self, o)
                end
                class.new = flush
            end
        end
        local ok, err = pcall(init, dict, ...)
        if flush and rawget(FrameContainer, "new") == flush then FrameContainer.new = own_new end
        building = outer
        if not ok then error(err, 0) end
        -- The button's image: the plugin's file in place of the stand-in's
        local button = dict.button_table and dict.button_table:getButtonById(BUTTON_ID)
        local image = button and button.label_widget
        if image and image.free then
            image.file = icon_file
            image:free()
        end
    end

    local build = DictQuickLookup.buildButtonLayout
    DictQuickLookup.buildButtonLayout = function(dict, ...)
        local rows = build(dict, ...)
        if type(rows) == "table" and not dict.is_wiki then
            for _i, r in ipairs(rows) do
                for _j, b in ipairs(r) do
                    if b.id == "vocabulary" then
                        matchVocabulary(dict, function(text) b.text = text end)
                    end
                end
            end
        end
        if no_wikipedia or type(rows) ~= "table" then return rows end
        if dict.is_wiki then
            if not plain_wikipedia or dict.is_wiki_fullpage then return rows end
            local kept = {}
            for _i, r in ipairs(rows) do
                local row = {}
                for _j, b in ipairs(r) do
                    if not WIKIPEDIA_GONE[b.id] then table.insert(row, b) end
                end
                if #row > 0 then table.insert(kept, row) end
            end
            return kept
        end
        local size = Screen:scaleBySize(ICON_SIZE)
        local button = {
            id = BUTTON_ID,
            icon = "edit", -- a stand-in of KOReader's own: see init, above
            icon_width = size,
            icon_height = size,
            width = Screen:scaleBySize(BUTTON_WIDTH),
            callback = function() lookUp(dict) end,
        }
        -- Beside "Add to vocabulary builder", else at the end of the last row
        local row = rows[#rows]
        for _i, r in ipairs(rows) do
            for _j, b in ipairs(r) do
                if b.id == "vocabulary" then row = r end
            end
        end
        if row then
            table.insert(row, button)
        else
            table.insert(rows, { button })
        end
        return rows
    end

    -- Another result shown in the same window: its word may be another
    local change = DictQuickLookup.changeDictionary
    if type(change) == "function" then
        DictQuickLookup.changeDictionary = function(dict, index, skip_update, ...)
            change(dict, index, skip_update, ...)
            -- (skip_update: the window is still being made, its buttons after)
            local button = not skip_update and not dict.is_wiki and dict.button_table
                and dict.button_table:getButtonById("vocabulary")
            if button then
                matchVocabulary(dict, function(text) button:setText(text, button.width) end)
            end
        end
    end

    if hide_pencil or plain_wikipedia then
        local IconButton = require("ui/widget/iconbutton")
        local new = IconButton.new
        IconButton.new = function(class, o)
            local dict = building
            -- A dictionary's window with hide_pencil, a Wikipedia result's with
            -- plain_wikipedia
            local here = false
            if dict and dict.is_wiki then
                here = plain_wikipedia and not dict.is_wiki_fullpage
            elseif dict then
                here = hide_pencil
            end
            if not (here and type(o) == "table" and o.icon == "edit") then
                return new(class, o)
            end
            -- Without its callbacks it takes no taps; without its paint it isn't seen
            o.callback, o.hold_callback = nil, nil
            local button = new(class, o)
            button.paintTo = function() end
            return button
        end
    end
end

return DictLite
