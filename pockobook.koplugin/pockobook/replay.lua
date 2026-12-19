--[[--
The Contents screen's replay: what has been read so far, and an X-Ray of the
book's characters, places, themes and events, from the snapshots replaystore.lua keeps. A
list of the Contents screen as the book's info is (bookinfo.lua), with its measures: margins
dp(26) at the sides and dp(20) at the top, bold titles in the body face, text at four fifths
of the firmware's larger body text, dp(18) between the parts; it scrolls with the finger,
with a scroll bar when it doesn't fit.

- At the top, fixed, one row of five tabs (the user, 2026-12-14; until then two, Replay and
  X-Ray, and X-Ray's four categories in a row under them): REPLAY, CHARACTERS, PLACES,
  THEMES, TIMELINE, in capitals, the chosen one bold over a thick line, a thin line under
  them all. As wide as their words with the room left shared between them; in a smaller
  face if they don't fit.
- Replay: "Up to page N of M · date" small and in italics, then The story so far and Where
  you left off.
- Characters, Places, Themes: a row per entry with a line under it, as the notes of the app
  Quotes: an icon of the firmware's, the name in bold, at the right "N mentions" where the
  replay has them counted (replaymentions.lua: characters and places), and under the name
  its summary. A tap on a row shows the entry as a dictionary's (xraywindow.lua).
- Timeline: its events in order, a row each, where each happens small and in italics over
  it; a tap on one does nothing.
- In the screen's header, at the right of the title, while the book has a replay: the
  firmware's two arrows (made again from the start of the book up to here, in place of
  what there is; the local server forgets what it kept of the book first) and its bin
  (every replay of the book deleted, on the reader and, if the local server made any of
  them, on the server too), each after a question.
- Create / Update / Try again: ScrollList's button along the bottom, which calls on_create
  (replayrun.lua's job by default; a test or another opener may set its own). While a
  replay is being made the button is Cancel replay creation (on_cancel), and nothing else
  gives the making up (the user, 2026-12-19; until then a tap anywhere did): the tabs and
  the header's arrow answer as ever, and the making goes on with the screen closed. A
  screen opened while it still goes on says so, and shows the replay when it comes
  (attach, from Replay:new).

The states (Replay:state()): "unsupported" (not a book with flowing text: ui.rolling, the
same test ReplayText.read makes, without reading the whole text to make it), "no_config"
(no usable settings file: which file to create, never a key), "none" (the book has no
snapshot), "working" (setWorking: who is asked),
"ready", "outdated" (read past the snapshot: Update), "error" (setError: the message, the
detail small, and under them the snapshot of before, if any). Nothing here goes on the
network or saves anything. Once the screen is closed (free()) the changes of state are
ignored, and the job is let go of (detach, set by replayrun.lua).
]]

local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")
local T = require("ffi/util").template
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

local ReplayAI = require("pockobook/replayai")
local ReplayStore = require("pockobook/replaystore")
local DragScroll = require("pockobook/dragscroll")
local Draw = require("pockobook/draw")
local PageButtons = require("pockobook/pagebuttons")
local ScrollList = require("pockobook/scrolllist")
local Theme = require("pockobook/theme")

local dp = Theme.dp

local Replay = ScrollList.into({})
Replay.__index = Replay
-- The tab shown: "recap", or one of the X-Ray's lists
Replay.TABS = { "recap", "characters", "places", "themes", "timeline" }
Replay.tab = "recap"
-- The firmware's icon at the left of a row of each list, by its name in the theme
-- (icons.lua; read from the theme on 2026-12-14: a person, a map's pin, a label, a clock
-- going back); a list without one has its rows start at the margin. factor: the icon that
-- much of its size. The place's is the plugin's own drawing (icons/pockobook_place.svg):
-- the theme has a pin only among its small icons, whose line drawn larger was too thick.
Replay.ICONS = {
    characters = { name = "profile" },
    places = { name = "pockobook_place" },
    themes = { name = "tag" },
    timeline = { name = "wb_history" },
}
-- Called with the screen by Create, Update and Try again: the job, replayrun.lua
Replay.on_create = function(screen) require("pockobook/replayrun").start(screen) end
-- Called with the screen by Cancel replay creation: the making given up
Replay.on_cancel = function() require("pockobook/replayrun").abandon() end
-- Called with the screen as it is made: a replay still being made for the book, or what one
-- left to say, is the screen's from then on
Replay.attach = function(screen) require("pockobook/replayrun").attach(screen) end
-- Called with the screen by the header's "again from the start", once confirmed
Replay.on_regenerate = function(screen) require("pockobook/replayrun").start(screen, { fresh = true }) end
-- Whether there is a local server that keeps the book's replays too
Replay.has_server = function() return require("pockobook/replayrun").hasServer() end
-- Called with the screen by the header's bin, once the reader's replays are deleted: the
-- local server is told to forget the book, and what came of it is said
Replay.on_delete = function(screen)
    local PbMessage = require("pockobook/pbmessage")
    require("pockobook/replayrun").forgetOnServer(screen.ui, function(outcome)
        if outcome == nil then return end
        local text
        if outcome == "gone" then
            text = _("Replays deleted from the reader and the local server")
        elseif outcome == "busy" then
            text = _("Deleted from the reader. The local server is busy with a replay of this book, so its copy was kept")
        elseif outcome == "bad_key" then
            text = _("Deleted from the reader. The local server rejected the token, so its copy was kept")
        else
            text = _("Deleted from the reader. The local server isn't responding, so its copy was kept")
        end
        PbMessage.info{ text = text, timeout = outcome == "gone" and 2 or 5 }
    end)
end

--- ui; screen is set by the Contents screen.
function Replay:new(o)
    o = setmetatable(o, self)
    o:refresh()
    if o.attach then
        local ok, err = pcall(o.attach, o)
        if not ok then require("logger").warn("PocKoBook: the replay screen doesn't know of a replay being made:", err) end
    end
    return o
end

-- What's known --------------------------------------------------------------------------

-- The settings and the snapshot to show, read again. The settings' table, which has the
-- key, isn't kept: only why it can't be used.
function Replay:refresh()
    local ui = self.ui
    self.supported = ui.rolling ~= nil
    self.config_why, self.snapshot, self.is_outdated = nil, nil, false
    if not self.supported then return end
    local config, why = ReplayAI.config(require("datastorage"):getSettingsDir())
    if not config then self.config_why = why or "no_file" end
    -- The position is read from the document, unguarded (replaytext.lua)
    local ok, snapshot = pcall(ReplayStore.pick, ui)
    if ok and type(snapshot) == "table" then
        self.snapshot = snapshot
        local ok2, outdated = pcall(ReplayStore.outdated, ui, snapshot)
        self.is_outdated = ok2 and outdated == true
    end
end

function Replay:state()
    if self.working then return "working" end
    if self.error then return "error" end
    if not self.supported then return "unsupported" end
    if self.config_why then return "no_config" end
    if not self.snapshot then return "none" end
    return self.is_outdated and "outdated" or "ready"
end

-- Whether the snapshot's content is shown: ready, outdated, or under an error
function Replay:showsContent()
    local state = self:state()
    return self.snapshot ~= nil and (state == "ready" or state == "outdated" or state == "error")
end

function Replay:buttonText()
    local state = self:state()
    if state == "working" then return _("Cancel replay creation") end
    if state == "none" then return _("Create replay") end
    if state == "outdated" then return _("Update") end
    -- Too little read: trying again changes nothing until more is read
    if state == "error" then return self.error.message ~= "too_little" and _("Try again") or nil end
    return nil
end

-- What went wrong, in a sentence: ReplayAI.parse's and ReplayServer.parse's messages, and
-- replayrun.lua's
local function errorText(message)
    local texts = {
        bad_key = _("The key was rejected"),
        quota = _("The service's limit has been reached"),
        busy = _("The service is busy: try again later"),
        refused = _("The service refused the request"),
        too_long = _("The response was too long"),
        bad_answer = _("The response couldn't be read"),
        no_network = _("No network connection"),
        no_prompts = _("The plugin's instructions are missing"),
        save_failed = _("The replay couldn't be saved"),
        too_little = _("You haven't read enough for a replay yet"),
        server_failed = _("The local server couldn't create the replay"),
        no_book_id = _("This book has no fingerprint"),
    }
    return texts[message] or _("Something went wrong")
end

-- The detail under an error, in a sentence where it's one of the short words the home
-- server and the plugin use between them (the user, 2026-12-14: "no_result" said nothing);
-- anything else is the service's own wording, shown as it is
local function detailText(detail)
    if type(detail) ~= "string" or detail == "" then return nil end
    local texts = {
        no_result = _("The server finished without writing a replay"),
        not_json = _("The response wasn't in the expected format"),
        no_job = _("The server didn't accept the request"),
        engine_failed = _("The server's AI stopped with an error"),
        timeout = _("The server's AI took too long"),
        no_token = _("The server has no token for its AI"),
        cannot_start = _("The server couldn't start its AI"),
        bad_request = _("The server's AI refused the request"),
    }
    if texts[detail] then return texts[detail] end
    local missing = detail:match("^missing_([%w_]+)$")
    if missing then return T(_("The response is missing a part: %1"), missing) end
    return detail
end

local function tabTitle(tab)
    local titles = { recap = _("Replay"), characters = _("Characters"), places = _("Places"), themes = _("Themes"),
        timeline = _("Timeline") }
    return (titles[tab] or tab):upper()
end

-- "12 mentions", for a count there is; nothing for none
local function mentionsText(n)
    if type(n) ~= "number" or n < 1 then return nil end
    if n == 1 then return _("1 mention") end
    return T(_("%1 mentions"), n)
end

-- "2026-12-10 09:30:00" as "10/12/2026", as the dictionary's lists have days
local function day(made)
    local y, m, d = tostring(made or ""):match("^(%d+)-(%d+)-(%d+)")
    return y and (d .. "/" .. m .. "/" .. y) or nil
end

-- Changes of state, from replayrun.lua ---------------------------------------------------

function Replay:changed()
    if self.closed or not self.body then return end
    if self.scroll then self.scroll.offset = 0 end
    self:layout(self.body)
    -- The whole screen: the header's buttons come and go with the state
    if self.screen then self.screen:redraw() end
end

-- The header's buttons (the Contents screen draws them at the right of the title): made
-- again from the start, then the bin, while the book has a replay and none is being made
-- (the user, 2026-12-14; the bin was a row of the Settings screen's Magic Lens page)
function Replay:headerButtons()
    if not self.supported or self.config_why or self.working then return {} end
    local ok, saved = pcall(ReplayStore.count, self.ui)
    if not ok or saved == 0 then return {} end
    return { { id = "regenerate", icon = "update" }, { id = "delete", icon = "trash" } }
end

function Replay:onHeaderButton(id)
    local PbMessage = require("pockobook/pbmessage")
    if id == "regenerate" then
        PbMessage.question{
            text = _("Regenerate the replay?"),
            on_yes = function()
                if not self.closed and self.on_regenerate then self.on_regenerate(self) end
            end,
        }
    elseif id == "delete" then
        -- From the reader and, where there is one, from the local server too (the user,
        -- 2026-12-14)
        local both = self.has_server ~= nil and self.has_server()
        -- unless none of these replays is the server's (the fallback made them): then it
        -- has nothing to forget, and is neither named nor told. If that can't be read, both
        if both then
            local ok, there = pcall(ReplayStore.onServer, self.ui)
            both = not ok or there
        end
        PbMessage.question{
            text = both and _("Delete this book's replays from the reader and the local server?")
                or _("Delete all replays saved for this book?"),
            on_yes = function()
                if self.closed then return end
                pcall(ReplayStore.clear, self.ui)
                self:setDone()
                if both and self.on_delete then self.on_delete(self) end
            end,
        }
    end
end

--- Waiting for host's answer.
function Replay:setWorking(host)
    if self.closed then return end
    self.working = host or ""
    self.error = nil
    self:changed()
end

--- message: ReplayAI.parse's or ReplayServer.parse's (bad_key..., server_failed), or
--- no_network, no_prompts, too_little, no_book_id, save_failed (replayrun.lua's); detail,
--- the service's own wording, small under it.
function Replay:setError(message, detail)
    if self.closed then return end
    self.working = nil
    self.error = { message = message, detail = detail }
    self:refresh()
    self:changed()
end

--- Done, or given up: what the saved snapshots say now.
function Replay:setDone()
    if self.closed then return end
    self.working, self.error = nil, nil
    self:refresh()
    self:changed()
end

-- Layout --------------------------------------------------------------------------------

-- Text wrapped to a width; freed by Replay:freeBoxes()
function Replay:textBox(text, face, w)
    local tb = TextBoxWidget:new{ text = text ~= "" and text or " ", face = face, width = w }
    table.insert(self.boxes, tb)
    return tb
end

-- Drops the text boxes (a layout's, before the next)
function Replay:freeBoxes()
    for _i, tb in ipairs(self.boxes or {}) do tb:free() end
    self.boxes = {}
end

--- The screen is closed (Contents:onClose): the boxes dropped, and what comes after is no
--- more shown here. A replay being made goes on without it (detach, replayrun.lua's). Not
--- cancel(), which the list also gets on a turn of the device and only stops the scroll.
function Replay:free()
    self:freeBoxes()
    self.closed = true
    if self.detach then self.detach() end
end

-- The tabs in a row from x, w wide at most: each as wide as its words in bold, the room left
-- over shared between them (up to max_gap), in the first of the faces they all fit in.
-- Returns the row ({ id, text, rect, face, bold }: rect is where the words are; tap, the
-- tab's whole share of the row) and the faces chosen.
local function tabRow(x, y, w, h, max_gap)
    local items = {}
    local styles = { "body", "body_small" }
    local face, bold, total
    for i, style in ipairs(styles) do
        face, bold = Theme.face(style), Theme.face(style, true)
        total = 0
        for j, id in ipairs(Replay.TABS) do
            local text = tabTitle(id)
            local tw = Draw.textWidth(text, bold)
            items[j] = { id = id, text = text, w = tw }
            total = total + tw
        end
        if total + (#items - 1) * dp(8) <= w or i == #styles then break end
    end
    local gap = math.max(0, math.min(max_gap, math.floor((w - total) / (#items - 1))))
    -- Still too wide (a narrow screen, long words): every tab the same share, its words cut
    local squeeze = total > w
    local at = x
    for i, item in ipairs(items) do
        local tw = squeeze and math.floor(w / #items) or item.w
        item.rect = Geom:new{ x = at, y = y, w = tw, h = h }
        local left = i == 1 and x or at - math.floor(gap / 2)
        local right = i == #items and (x + w) or at + tw + (gap - math.floor(gap / 2))
        item.tap = Geom:new{ x = left, y = y, w = right - left, h = h }
        at = at + tw + (squeeze and 0 or gap)
    end
    return items, face, bold
end

function Replay:layout(body)
    self.body = body
    self:freeBoxes()
    local side = dp(26)
    local w = body.w - 2 * side
    local state = self:state()
    local content = self:showsContent()

    -- The fixed strip: the tabs over their line
    local y = dp(14)
    local tab_h = Theme.lineHeight("body") + dp(16)
    self.tabs, self.tab_face, self.tab_bold = tabRow(body.x + side, body.y + y, w, tab_h, dp(34))
    y = y + tab_h
    self.tabs_line_y = body.y + y
    y = y + Theme.line + dp(18)
    self.top_h = y
    self.area = Geom:new{ x = body.x, y = body.y + y, w = body.w, h = body.h - y }

    -- The content, in the area's own coordinates: text boxes, and for the X-Ray's rows
    -- icons, the mentions at the right and the lines between them
    local heading = Theme.face("body", true)
    local text = Theme.facePoints(Theme.font_size.body_large * 0.8)
    local small = Theme.face("body_small")
    -- Where or how far, said in italics: the page a replay goes up to, an event's chapter
    local small_italic = Theme.faceItalic(Theme.font_size.body_small)
    local blocks, taps = {}, {}
    self.blocks, self.taps = blocks, taps
    local cy = 0
    local function add(str, face, x, width)
        local tb = self:textBox(str, face, width or w)
        local h = tb:getSize().h
        table.insert(blocks, { tb = tb, x = x or side, y = cy, h = h })
        cy = cy + h
        return h
    end
    local function gap(h) if #blocks > 0 then cy = cy + h end end

    if state == "unsupported" then
        add(_("Replays only work with reflowable books"), heading)
    elseif state == "no_config" then
        -- One sentence per reason; the file's own values are never shown (the key)
        local why = {
            bad_file = _("The settings file has an error: it isn't valid Lua"),
            bad_mode = _('The "mode" line must be "server", "anthropic" or "openai"'),
            no_key = _('The "key" line is missing from the settings file'),
            no_endpoint = _('The "endpoint" line is missing from the settings file'),
            no_model = _('The "model" line is missing from the settings file'),
            no_url = _('The "server" line needs "url"'),
            bad_url = _('The server address must start with https://'),
            no_token = _('The "server" line needs "token"'),
            bad_fallback = _('The "fallback" line must be "anthropic" or "openai", with that mode\'s lines'),
        }
        if why[self.config_why] then
            add(why[self.config_why], heading)
        else
            add(T(_("Create %1 in KOReader's settings folder"), ReplayAI.CONFIG_FILE), heading)
        end
        local dir = require("datastorage"):getSettingsDir()
        add(dir .. "/" .. ReplayAI.CONFIG_FILE, small)
        gap(dp(12))
        add(_("There's an example in the plugin's repository: examples/pockobook-replay.lua"), small)
    elseif state == "none" then
        add(_("No replay for this book yet"), heading)
    elseif state == "working" then
        add(_("Creating the replay…"), heading)
        -- (who is asked, said whole by the job: ReplaySettings.asking)
        if self.working ~= "" then add(self.working, small) end
    elseif state == "error" then
        add(errorText(self.error.message), heading)
        local detail = detailText(self.error.detail)
        if detail then add(detail, small) end
    elseif state == "outdated" then
        add(_("You've read past this point"), heading)
    end

    if content then
        local snapshot = self.snapshot
        gap(dp(18))
        if self.tab == "recap" then
            local page, pages = ReplayStore.pageOf(self.ui, snapshot)
            local where = T(_("Up to page %1 of %2"), page or "?", pages or "?")
            local made = day(snapshot.made)
            add(made and (where .. " · " .. made) or where, small_italic)
            gap(dp(18))
            add(_("The story so far"), heading)
            -- One run of text, without the AI's paragraphs: no blank lines between them
            -- and no new lines either (the user, 2026-12-14)
            local function close(str)
                return (tostring(str or ""):gsub("%s*\n%s*", " "):gsub("^%s+", ""):gsub("%s+$", ""))
            end
            add(close(snapshot.recap.so_far), text)
            gap(dp(18))
            add(_("Where you left off"), heading)
            add(close(snapshot.recap.where_you_left_off), text)
        else
            -- A row per entry (or event): the icon, then the name over its summary (the
            -- event over where it happens), the mentions at the right of the name; a line
            -- under each row, the last too
            local section = self.tab
            local icon = Replay.ICONS[section]
            local isz = Theme.icon_size
            local tx = side + (icon and (isz + dp(12)) or 0)
            local counts = type(snapshot.mentions) == "table" and snapshot.mentions[section] or nil
            local pad = dp(14)
            local entries = type(snapshot.xray[section]) == "table" and snapshot.xray[section] or {}
            if #blocks > 0 and #entries > 0 then
                table.insert(blocks, { line = true, y = cy })
                cy = cy + Theme.line
            end
            if #entries == 0 then add(_("Nothing here yet"), small) end
            for _i, e in ipairs(entries) do
                local top = cy
                cy = cy + pad
                local row_y = cy
                local first_h, first_face
                if section == "timeline" then
                    -- Where it happens first, in italics, a little above what happened
                    if e.where and e.where ~= "" then
                        first_h, first_face = add(e.where, small_italic, tx, w - (tx - side)), small_italic
                        cy = cy + dp(8)
                    end
                    local event_h = add(e.event or "", text, tx, w - (tx - side))
                    first_h, first_face = first_h or event_h, first_face or text
                else
                    first_face = heading
                    -- An entry of a list that was counted has one mention at least (a
                    -- replay saved before 2026-12-14 may have none for it)
                    local mentions
                    if type(counts) == "table" then
                        mentions = mentionsText(math.max(1, tonumber(counts[e.name]) or 0))
                    end
                    local mw = mentions and (Draw.textWidth(mentions, small) + dp(12)) or 0
                    first_h = add(e.name or "", heading, tx, w - (tx - side) - mw)
                    if mentions then
                        table.insert(blocks, { right = mentions, face = small, y = row_y, h = Theme.lineHeight("body"),
                            x = side + w - mw + dp(12), w = mw - dp(12) })
                    end
                    if e.summary and e.summary ~= "" then add(e.summary, text, tx, w - (tx - side)) end
                end
                if icon then
                    -- The top of its drawing level with the top of the first line's
                    -- capitals (the user, 2026-12-14)
                    local cap = Theme.capTop(first_face)
                    table.insert(blocks, { icon = icon.name, factor = icon.factor, x = side, y = row_y + cap, w = isz, h = isz })
                    if cy - row_y < cap + isz then cy = row_y + cap + isz end
                end
                cy = cy + pad
                table.insert(blocks, { line = true, y = cy })
                cy = cy + Theme.line
                if section ~= "timeline" then
                    table.insert(taps, { y = top, h = cy - top, action = function() self:open(section, e) end })
                end
            end
        end
    end

    -- Room under the last line for the button along the bottom
    if self:buttonText() then cy = cy + PageButtons.height() end
    self.content_h = cy + dp(26)
    if not self.scroll then
        self.scroll = DragScroll:new{
            area = function() return self.area end,
            height = function() return self.content_h end,
            redraw = function(mode) self.screen:redraw(self.body, mode) end,
        }
    end
    self.scroll.offset = self.scroll:clamp(self.scroll.offset)
end

-- Painting ------------------------------------------------------------------------------

function Replay:paintTo(bb)
    local b, a = self.body, self.area
    local side = dp(26)
    Draw.fill(bb, b.x, b.y, b.w, b.h, Theme.WHITE)
    -- The content, what of it is in sight; what's scrolled up under the strip is covered
    -- by it next
    -- A row's icon, count and line go with its text: all of a row in sight is drawn, what's
    -- under the strip covered by it. They are lower than the strip is high, so none starts
    -- above the body; nor is one drawn that would run past its bottom
    local oy = a.y - self.scroll.offset
    local bottom = b.y + b.h
    for _i, block in ipairs(self.blocks) do
        local top = oy + block.y
        if block.tb then
            if top + block.h > a.y and top < bottom then block.tb:paintTo(bb, b.x + block.x, top) end
        else
            local h = block.line and Theme.line or block.h
            if top + h > a.y and top >= b.y and top + h <= bottom then
                if block.line then
                    Draw.fill(bb, b.x + side, top, b.w - 2 * side, Theme.line, Theme.BLACK)
                elseif block.icon then
                    Draw.iconTop(bb, block.icon, b.x + block.x, top, block.w, block.factor)
                else
                    Draw.text(bb, block.right, block.face, Geom:new{ x = b.x + block.x, y = top, w = block.w, h = block.h }, "right")
                end
            end
        end
    end
    Draw.fill(bb, b.x, b.y, b.w, self.top_h, Theme.WHITE)
    -- The tabs: the chosen one bold over a thick line, a thin line under them all
    Draw.fill(bb, b.x, self.tabs_line_y, b.w, Theme.line, Theme.BLACK)
    for _i, t in ipairs(self.tabs) do
        local chosen = t.id == self.tab
        Draw.text(bb, t.text, chosen and self.tab_bold or self.tab_face, t.rect, "left", Theme.BLACK)
        if chosen then
            local thick = dp(3)
            Draw.fill(bb, t.rect.x, self.tabs_line_y - thick + Theme.line, t.rect.w, thick, Theme.BLACK)
        end
    end
    -- The scroll bar, above the button if there's one
    if self.content_h > a.h then
        local bar = a
        if self:buttonText() then
            bar = Geom:new{ x = a.x, y = a.y, w = a.w, h = a.h - PageButtons.height() }
        end
        self.scroll:paintBar(bb, bar)
    end
    self:paintButton(bb)
end

-- Taps ----------------------------------------------------------------------------------

-- Shows another tab, from its top
function Replay:choose(tab)
    if self.tab == tab then return end
    self.tab = tab
    self:changed()
end

--- An entry of the X-Ray shown as a dictionary's entry is (xraywindow.lua), over the screen.
function Replay:open(section, entry)
    local ok, err = pcall(function()
        require("pockobook/xraywindow").open{
            ui = self.ui,
            snapshot = self.snapshot,
            matches = { { section = section, entry = entry } },
            query = entry.name,
            outdated = self.is_outdated,
        }
    end)
    if not ok then require("logger").warn("PocKoBook: the X-Ray's window didn't open:", err) end
end

--- The button along the bottom (Create, Update, Try again; Cancel replay creation while one
--- is being made), pressed as the firmware's.
function Replay:controlAt(pos)
    return self:buttonAt(pos, function()
        if self.working then
            if self.on_cancel then self.on_cancel(self) end
        elseif self.on_create then
            self.on_create(self)
        end
    end)
end

-- The tabs, a row of the X-Ray: no press shown, as the Contents screen's tabs
function Replay:onTap(pos)
    if self.scroll.dragging or not pos:intersectWith(self.body) then return end
    for _i, t in ipairs(self.tabs) do
        if pos:intersectWith(t.tap) then return self:choose(t.id) end
    end
    if not pos:intersectWith(self.area) then return end
    local oy = self.area.y - self.scroll.offset
    for _i, tap in ipairs(self.taps) do
        if pos:intersectWith(Geom:new{ x = self.body.x, y = oy + tap.y, w = self.body.w, h = tap.h }) then
            return tap.action()
        end
    end
end

return Replay
