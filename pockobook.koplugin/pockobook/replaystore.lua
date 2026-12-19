--[[--
PocKoBook: the saved snapshots of the replay.

A book can have several replays, one per reading point, kept in the book's own settings
(ui.doc_settings) under ReplayStore.KEY as a list ordered by position. The one shown is the
furthest into the book, wherever the reader is now: a replay is only ever made when the
reader asks for one, at the point they have read to, so nothing in it is ahead of them, and
going back in the book they still have it (the user, 2026-12-14; until then pick gave the
furthest one at or before the reader's position, and behind the first there was none).

ReplayStore.pageOf recomputes a snapshot's page number for the current layout.

Positions are compared with document:compareXPointers (1: the second is after the first,
0: the same, -1: not after). If the call raises an error or answers nil (an invalid
XPointer), the page numbers decide.

A snapshot is { version = 1, recap, xray, mentions, xpointer, page, pages, percent, made,
mode, model, language, truncated }. mentions (replaymentions.lua's: how often the text names
each character and place) may be missing. An entry with another version, or whose recap or xray is not
a table, is ignored; a stored value that is not a list means no snapshots. At most MAX are
kept: past that, the oldest by "made" goes (never the one just added). "made" is the local
time; info.made overrides it (for the tests, which can't wait a second between adds).

The reader's consent to send the book's text to a host is kept in G_reader_settings, under
"pockobook_replay_consent", as a table { [host] = true }.
]]

local ReplayText = require("pockobook/replaytext")

local ReplayStore = {}

ReplayStore.KEY = "pockobook_replay"
ReplayStore.MAX = 10

local CONSENT_KEY = "pockobook_replay_consent"

-- The valid snapshots stored for the open book, in stored order
local function load(ui)
    local stored = ui.doc_settings:readSetting(ReplayStore.KEY)
    local list = {}
    if type(stored) ~= "table" then
        return list
    end
    for _, s in ipairs(stored) do
        if type(s) == "table" and s.version == 1 and type(s.recap) == "table" and type(s.xray) == "table" then
            table.insert(list, s)
        end
    end
    return list
end

-- Where a is compared with b: 1 if b is after a, 0 if the same, -1 if not. a and b carry
-- xpointer and page.
local function compare(ui, a, b)
    local ok, result = pcall(function()
        return ui.document:compareXPointers(a.xpointer, b.xpointer)
    end)
    if ok and type(result) == "number" then
        return result > 0 and 1 or (result < 0 and -1 or 0)
    end
    local pa, pb = a.page or 0, b.page or 0
    return pb > pa and 1 or (pb < pa and -1 or 0)
end

-- Adds a snapshot of result taken at position (ReplayText.position). info: mode, model,
-- language, truncated, and optionally mentions and made.
function ReplayStore.add(ui, result, position, info)
    info = info or {}
    local list = load(ui)
    local new = {
        version = 1,
        recap = result.recap,
        xray = result.xray,
        mentions = type(info.mentions) == "table" and info.mentions or nil,
        xpointer = position.xpointer,
        page = position.page,
        pages = position.pages,
        percent = position.percent,
        made = info.made or os.date("%Y-%m-%d %H:%M:%S"),
        mode = info.mode,
        model = info.model,
        language = info.language,
        truncated = info.truncated,
    }
    table.insert(list, new)
    if #list > ReplayStore.MAX then
        local oldest
        for i, s in ipairs(list) do
            if s ~= new and (not oldest or tostring(s.made) < tostring(list[oldest].made)) then
                oldest = i
            end
        end
        table.remove(list, oldest)
    end
    -- Stable by position: sort on the list's order as the tie-break. The comparison mixes
    -- xpointers with page fallbacks and may not be a consistent order: then table.sort can
    -- raise "invalid order function". A copy is sorted; if that fails the list keeps its
    -- order (made order), so the save still happens.
    local order = {}
    for i, s in ipairs(list) do order[s] = i end
    local sorted = {}
    for i, s in ipairs(list) do sorted[i] = s end
    local ok = pcall(table.sort, sorted, function(a, b)
        local c = compare(ui, a, b)
        if c ~= 0 then
            return c == 1
        end
        return order[a] < order[b]
    end)
    if ok then list = sorted end
    ui.doc_settings:saveSetting(ReplayStore.KEY, list)
end

-- The snapshot made furthest into the book, wherever the reader is now; nil without any
function ReplayStore.pick(ui)
    local best
    for _, s in ipairs(load(ui)) do
        if not best or compare(ui, best, s) >= 0 then
            best = s
        end
    end
    return best
end

--- How many replays the book has saved.
function ReplayStore.count(ui)
    return #load(ui)
end

--- Whether the local server may keep something of the book's replays: one of those saved
--- was made by it ("server"), or doesn't say who made it. False when every one of them
--- says another service did (the fallback's, the direct mode's): the server has nothing of
--- those (the user, 2026-12-14: the bin spoke of the server for a replay Google made).
function ReplayStore.onServer(ui)
    for _, s in ipairs(load(ui)) do
        if s.mode == nil or s.mode == "server" then return true end
    end
    return false
end

--- Every replay saved for the book forgotten (the Settings screen's "Delete this book's
--- replays", replaysettings.lua).
function ReplayStore.clear(ui)
    ui.doc_settings:delSetting(ReplayStore.KEY)
end

-- Whether the reader is now past the snapshot's position
function ReplayStore.outdated(ui, snapshot)
    return compare(ui, snapshot, ReplayText.position(ui)) == 1
end

-- The snapshot's page and the book's page count as the book is laid out now: the numbers
-- saved with it go stale when the font or margins change. Falls back to the saved ones.
function ReplayStore.pageOf(ui, snapshot)
    local ok, page, pages = pcall(function()
        return ui.document:getPageFromXPointer(snapshot.xpointer), ui.document:getPageCount()
    end)
    if ok and type(page) == "number" and type(pages) == "number" then
        return page, pages
    end
    return snapshot.page, snapshot.pages
end

function ReplayStore.consent(host)
    local given = G_reader_settings:readSetting(CONSENT_KEY)
    return type(given) == "table" and given[host] == true
end

function ReplayStore.setConsent(host)
    local given = G_reader_settings:readSetting(CONSENT_KEY)
    if type(given) ~= "table" then
        given = {}
    end
    given[host] = true
    G_reader_settings:saveSetting(CONSENT_KEY, given)
end

return ReplayStore
