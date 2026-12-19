--[[--
PocKoBook: an X-Ray entry shown as a dictionary's entry is.

The window is KOReader's own for a word looked up (DictQuickLookup), given the X-Ray's
entries in place of a dictionary's results, so that the face, the layout and the bar are
the dictionary window's by construction (the user, 2026-12-14; until then a card of the
plugin's own, replaycard.lua). In its bar "X-Ray" stands where the dictionary's name does,
without the menu's three lines at its left; under the text there are no buttons (no "Add to
vocabulary builder", no Wikipedia).

- one entry found: its name as the word, then the other names it goes by, its details (its
  summary when it has none) and a line per link, "name — relation". At the bottom right of
  the window, where a dictionary's has its buttons, small and in italics: "X-Ray up to
  page N" (the user, 2026-12-14; until then the last line of the text);
- several: one after the other as a dictionary's results are, "1 / 2" at the right of the
  word (nothing there for one entry alone), changed with a swipe across the text or a tap
  at its sides;
- none: the selection as the word and "It isn't in the X-Ray up to page N"; when the reader
  has read past the replay and there is a Replay screen to open, a link to update it.

A link's name that is an entry of the X-Ray (ReplayLookup.entry) is a link: a tap shows
that entry in this same window, in place of the one that was there (the user, 2026-12-19;
until then in a window of its own over this one). Closing the window (its ×, a tap outside
it) is out of the X-Ray at once, however many links were followed.

XRayWindow.results and XRayWindow.html work on Lua tables and strings alone. Every piece of
text goes into the HTML escaped, after util.fixUtf8 where KOReader has it: a saved name
isn't checked, and the window's renderer is given valid UTF-8 only.

What the window is told through its own fields, none of them changed for any other window:
its rows of buttons (buildButtonLayout, here none) and the rule and "(query : word)" it adds
to a first result (addQueryWordToResult, here nothing). Three things it makes by itself are
changed for the time the window is built, and no longer, by giving their constructors what
they are asked for less a part: the bar (TitleBar) without the icon at its left; the pencil
beside the word (IconButton), which would open the word for editing and looking up, neither
drawn nor answering; the table of buttons (ButtonTable), empty here, for which the line
that says how far the X-Ray goes is given instead (without it, the empty table without the
rule along its top). A tap on the bar, which in a dictionary's window makes that dictionary the
preferred one for the book, does nothing here; nor does spreading two fingers, which would
look the entry's name up in the dictionaries to show it larger.

What stays the dictionary window's own: a long press on a word of the text looks that word
up, in the dictionaries or (three seconds) on Wikipedia, as in any definition.

    XRayWindow.open{ ui, snapshot, matches, query, outdated, highlight, boxes, on_close, open_replay }
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local logger = require("logger")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local ReplayLookup = require("pockobook/replaylookup")
local ReplayStore = require("pockobook/replaystore")

local XRayWindow = {}

-- What stands in the window's bar where a dictionary's name does: the feature's name on
-- the screen (the user, 2026-12-14, from its icon; until then "X-Ray", which the code and
-- the saved data still call it)
XRayWindow.TITLE = "Magic Lens"
-- The selection's characters shown at most as the word
local MAX_QUERY = 80
-- Where a link goes: an entry by its place in the result's targets, or the Replay screen
local LINK, UPDATE = "xray://", "xray://update"

-- The other names, above the details, in italics; room between the details and the links
local CSS = [[
    p { margin: 0 0 0.6em 0; }
    .aka { font-style: italic; }
    .links { margin-top: 1.4em; }
]]

-- Text as it goes in the HTML: valid UTF-8, and nothing of it read as markup
local function escaped(s)
    s = tostring(s or "")
    local ok, util = pcall(require, "util")
    if ok and type(util) == "table" and type(util.fixUtf8) == "function" then s = util.fixUtf8(s, "?") end
    return (s:gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

-- The selection, cut short after MAX_QUERY characters
local function shortened(text)
    text = tostring(text or "")
    local count = 0
    for at in text:gmatch("()[^\128-\191]") do
        count = count + 1
        if count > MAX_QUERY then return text:sub(1, at - 1) .. "…" end
    end
    return text
end

--- How far the X-Ray goes, for the window's bottom line.
function XRayWindow.upTo(page)
    return T(_("Magic Lens up to page %1"), page or "?")
end

--- An entry as the window's text. Returns the HTML and the entries its links go to, in the
--- order of their numbers in it (LINK .. n).
function XRayWindow.html(entry, snapshot)
    local parts, targets = {}, {}
    if type(entry) ~= "table" then return "", targets end
    local aliases = {}
    for _i, alias in ipairs(type(entry.aliases) == "table" and entry.aliases or {}) do
        if type(alias) == "string" and alias ~= "" then aliases[#aliases + 1] = alias end
    end
    if #aliases > 0 then
        parts[#parts + 1] = '<p class="aka">' .. escaped(_("Also known as") .. ": " .. table.concat(aliases, ", ")) .. "</p>"
    end
    local about = (type(entry.details) == "string" and entry.details ~= "") and entry.details or entry.summary
    if type(about) == "string" and about ~= "" then
        -- Its paragraphs, if it has more than one
        for paragraph in (about .. "\n"):gmatch("(.-)\n+") do
            if paragraph:find("%S") then parts[#parts + 1] = "<p>" .. escaped(paragraph) .. "</p>" end
        end
    end
    local linked = false
    for _i, link in ipairs(type(entry.links) == "table" and entry.links or {}) do
        if type(link) == "table" and type(link.name) == "string" and link.name ~= "" then
            local name = escaped(link.name)
            local found = ReplayLookup.entry(snapshot, link.name)
            if found and found.entry ~= entry then
                targets[#targets + 1] = found
                name = '<a href="' .. LINK .. #targets .. '">' .. name .. "</a>"
            end
            local relation = (type(link.relation) == "string" and link.relation ~= "") and (" — " .. escaped(link.relation)) or ""
            parts[#parts + 1] = (linked and "<p>" or '<p class="links">') .. name .. relation .. "</p>"
            linked = true
        end
    end
    return table.concat(parts, "\n"), targets
end

--- What the window is given as a dictionary's results: one per entry found (matches:
--- ReplayLookup.find's list), or one saying the selection isn't in the X-Ray; can_update:
--- with a link to update the replay.
function XRayWindow.results(snapshot, matches, query, page, can_update)
    local results = {}
    for _i, match in ipairs(type(matches) == "table" and matches or {}) do
        if type(match) == "table" and type(match.entry) == "table" then
            local html, targets = XRayWindow.html(match.entry, snapshot)
            results[#results + 1] = {
                dict = XRayWindow.TITLE,
                word = tostring(match.entry.name or ""),
                definition = html,
                is_html = true,
                css = CSS,
                pockobook_targets = targets,
            }
        end
    end
    if #results == 0 then
        local html = "<p>" .. escaped(T(_("Not in Magic Lens up to page %1"), page or "?")) .. "</p>"
        if can_update then
            html = html .. '\n<p><a href="' .. UPDATE .. '">' .. escaped(_("Update the replay")) .. "</a></p>"
        end
        results[1] = {
            dict = XRayWindow.TITLE,
            word = shortened(query),
            definition = html,
            is_html = true,
            css = CSS,
            pockobook_targets = {},
        }
    end
    return results
end

-- A widget class's constructor given what change(o) makes of what it's asked for (or
-- giving, in place of what it would make, what change(o) returns), until the function
-- returned is called. A class of KOReader's inherits its constructor: here it gets one of
-- its own, which is then taken away again.
local function during(module, change)
    local ok, class = pcall(require, module)
    if not ok or type(class) ~= "table" or type(class.new) ~= "function" then
        logger.warn("PocKoBook: the X-Ray window is KOReader's as it is here: no", module)
        return function() end
    end
    local own, new = rawget(class, "new"), class.new
    local wrapped = function(self, o)
        local instead = type(o) == "table" and change(o) or nil
        if instead ~= nil then return instead end
        return new(self, o)
    end
    class.new = wrapped
    return function()
        if rawget(class, "new") == wrapped then class.new = own end
    end
end

-- The line at the window's bottom right, in place of its table of buttons: small, in
-- italics, as wide as the table would be. It answers what the window asks of the table
-- (a button by its name: none). nil if it can't be made here.
local function bottomLine(text, width)
    local ok, line = pcall(function()
        local Font = require("ui/font")
        local Geom = require("ui/geometry")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan = require("ui/widget/horizontalspan")
        local RightContainer = require("ui/widget/container/rightcontainer")
        local Size = require("ui/size")
        local TextWidget = require("ui/widget/textwidget")
        local size = (G_reader_settings:readSetting("dict_font_size") or 20) - 4
        -- The text ends where the definition's lines end: the table is that much wider
        local inset = math.max(0, Size.padding.large - Size.padding.default)
        local label = TextWidget:new{ text = text, face = Font:getFace("NotoSans-Italic.ttf", size),
            max_width = width - inset }
        local box = RightContainer:new{
            dimen = Geom:new{ w = width, h = label:getSize().h + Size.padding.large },
            HorizontalGroup:new{ label, HorizontalSpan:new{ width = inset } },
        }
        box.getButtonById = function() return nil end
        box.layout = {}
        box.refocusWidget = function() end
        return box
    end)
    if not ok then logger.warn("PocKoBook: the X-Ray window has no bottom line:", line) end
    return ok and line or nil
end

-- KOReader's window made from o: its bar without the menu's icon at the left, no pencil
-- beside the word, bottom (text) where its buttons would be. The three constructors are
-- their own again after it, whatever happens.
local function build(o, bottom)
    local DictQuickLookup = require("ui/widget/dictquicklookup")
    local restore = {
        during("ui/widget/titlebar", function(bar)
            if bar.left_icon then bar.left_icon, bar.left_icon_hold_callback = nil, nil end
        end),
        during("ui/widget/iconbutton", function(button)
            if button.icon == "edit" then
                button.callback, button.hold_callback = nil, nil
                button.paintTo = function() end
            end
        end),
        during("ui/widget/buttontable", function(buttons)
            if type(buttons.buttons) ~= "table" or #buttons.buttons > 0 then return nil end
            buttons.zero_sep = false
            return bottom and bottomLine(bottom, buttons.width) or nil
        end),
    }
    local ok, window = pcall(DictQuickLookup.new, DictQuickLookup, o)
    for _i, put_back in ipairs(restore) do put_back() end
    if not ok then error(window, 0) end
    return window
end

--- Shows the window. ui: the book; snapshot: the replay looked in; matches: what
--- ReplayLookup.find found (one or more entries, or none); query: the selection, or the
--- entry's name; outdated: the reader has read past the replay; highlight and boxes: the
--- selection's owner and where it is on the screen, when there is one (the window keeps
--- clear of it and clears it as it closes, as for a word looked up); on_close: called once
--- as this window closes; open_replay: opens the Replay screen, for the link to update.
--- Returns the window.
function XRayWindow.open(o)
    local page = ReplayStore.pageOf(o.ui, o.snapshot)
    local results = XRayWindow.results(o.snapshot, o.matches, o.query, page,
        o.outdated == true and o.open_replay ~= nil)
    local window
    local closed = false
    window = build({
        ui = o.ui,
        highlight = o.highlight,
        word = results[1].word,
        results = results,
        word_boxes = o.boxes,
        pockobook_xray = true,
        -- No buttons under the text, and nothing added to the first result
        buildButtonLayout = function() return {} end,
        addQueryWordToResult = function() end,
        -- No "1 / 1" at the right of the word: the count is for several entries (the user,
        -- 2026-12-14). KOReader sets it as it shows a result; here it's then emptied
        changeDictionary = function(self, index, skip_update)
            local own = require("ui/widget/dictquicklookup").changeDictionary
            if type(own) ~= "function" then return end
            own(self, index, true)
            if type(self.results) == "table" and #self.results <= 1 then self.displaynb = "" end
            if not skip_update then self:update() end
        end,
        html_dictionary_link_tapped_callback = function(_dictionary, link)
            local uri = type(link) == "table" and link.uri
            if type(uri) ~= "string" then return end
            if uri == UPDATE then
                window:onClose()
                if o.open_replay then o.open_replay() end
                return
            end
            local n = tonumber(uri:match(LINK .. "(%d+)"))
            local shown = window.results and window.results[window.dict_index or 1]
            local target = n and shown and shown.pockobook_targets and shown.pockobook_targets[n]
            if target then
                -- The entry takes this window's place: its results are the window's now,
                -- shown as the window shows another of a dictionary's results
                window.results = XRayWindow.results(o.snapshot, { target }, target.entry.name, page, false)
                window:changeDictionary(1)
            else
                logger.dbg("PocKoBook: a link of the X-Ray window that goes nowhere:", uri)
            end
        end,
        dict_close_callback = function()
            if closed then return end
            closed = true
            if o.on_close then o.on_close() end
        end,
    }, XRayWindow.upTo(page))
    -- A tap on the bar isn't a dictionary preferred, and the Menu key has no menu to open
    if type(window.onTap) == "function" then
        local tap = window.onTap
        window.onTap = function(self, arg, ges)
            local bar = self.dict_title and self.dict_title.dimen
            if bar and ges and ges.pos and ges.pos:intersectWith(bar) then return true end
            return tap(self, arg, ges)
        end
    end
    window.onMenuKeyPress = function() return true end
    -- Two fingers spread: KOReader would look the word up again to show it in a large window
    window.onSetTemporaryLargeWindowMode = function() return true end
    UIManager:show(window)
    return window
end

return XRayWindow
