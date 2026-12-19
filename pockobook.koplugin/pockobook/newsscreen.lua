--[[--
PocKoBook: the screen of the app "News" (newsapp.lua starts it; launchers/News.app is its
icon in the PocketBook's home screen). It reads the edition on the reader: its front page, an
article opened from it and paged through, the index, and back. It puts together the modules
that decide (newsedition, newsstore, newshyphen, newsfonts, newslayout, newsarticle,
newsindex) and draws what they make. The articles saved from Safari (newssaved.lua) are the
edition's last theme, in the index alone. No network here: newssync.lua asks the server and
uses the status line, openNew, editionsChanged, savedChanged and openIndex; the screen tells
it when it goes behind, comes back in front and closes.

From the top: the firmware's status bar, a header as Stats' (the way out, the title, a line),
the status line when one is set (setStatus: under the header, the body shrinks by its
height and what is shown is composed again for the new room; in an article, the page shown is
then the one holding the first line of the page shown before), then:

- On the front page: the band, the edition's line (NewsEdition.title) in white in the middle
  of a black band across the screen (in the theme's colours, Theme.BLACK and Theme.WHITE: in
  night mode KOReader shows the whole screen inverted, the band white with black words), then
  the page (newslayout.lua) down to the screen's foot: there is one page, and no footer. The
  header: the way out, the index's icon a step from it, NEWS in the middle of the screen, and
  the menu's icon at the right edge. The way out is the house here and with no edition, ‹ in
  the index and in an article: the rest is the same everywhere but for the title.
- In the index (newsindex.lua: the themes at the left, the chosen one's titles at the right,
  a title in bold until its article has been read): INDICE in place of NEWS, the same band,
  then the index down to the screen's foot: no footer.
- In an article: its theme's name in capitals in place of NEWS, in the same type ("…" at its
  end if it doesn't fit between the icons); no band; the article's page (newsarticle.lua); and
  the footer, on every page: a rule across the screen, under it the article's title in italics
  on one line at the left ("…" at its end if it doesn't fit; at least four "n" of white before
  the number) and "page / pages" at the right.
- With no edition that reads: the front page's header, a line that says so and two rows
  (sync the edition, update the news, as in the menu) at the screen's width.

The header's icons. The index's opens the index on the edition's first theme, from an article
on the article's (that theme in view, its titles from the first; ‹ from there goes to the front
page); in the index it goes back to the front page; with no edition it does nothing. The
menu's opens a popup under it (filterpopup.lua's plain one, with icons), their right edges
together, everything else faded and the icon white in a black circle while it is open. Its
rows:
- Sync the edition: starts newssync.lua's download of the latest one at the tap.
- Update the news: asks first, in the plugin's question (pbmessage.lua's, as Quotes asks: "Ask
  the server for a new edition?", Cancel and Refresh), and only Refresh starts newssync.lua's
  refresh: the server takes minutes over a new edition, and a tap by mistake would cost them.
  While a path asked by hand runs, the tap is newssync.lua's refresh at once, which refuses it
  on the status line: no question for a path that wouldn't start. One question at a time; a tap
  outside its box is Cancel; the app going behind or closing closes it, nothing started.
- Add an article: starts newssync.lua's download of the articles saved from Safari at the tap.
One menu at a time, none over the question. A tap outside it or Back closes it; so does
whatever changes the page under it (an edition that opens by itself, a status line that comes
or goes) and the app going behind or closing: a row pressed just then does nothing. A status
line whose text changes keeps its height and leaves the menu open: only the line is drawn
again, straight on the screen when nothing is over the app, so that a download's progress
never draws the page again; under the menu it is seen when the menu closes.

The icons are the firmware theme's, by icons.lua (Icons.NEWS, with a drawing of the plugin's in
the place of most of those a theme may not have); one whose drawing isn't there is left out,
with a line in the log (icons.lua's, once), and its place still takes the tap.

What a tap does, besides the header's icons. On the front page: on a block, its article
opens; anywhere else nothing. In the index: on a theme, it is chosen (its titles from the
first, the themes' column kept where it was); on a title, its article opens; on an arrow,
its column scrolls. In an article: on the right half the next page, on the left half the one
before. Everywhere: the way out is back (screen:back: from an article to the front page or
the index it was opened from, as it was; from the index to the front page; from the front
page the app goes behind, as Stats'), the status bar's handle, a swipe down from the top and
the Menu key open the PocketBook's panel. On the front page a swipe to the left or the
page-forward key opens the index, as its icon does; a swipe to the right or the page-back
key does nothing. In an article they turn its pages, as in Stats; past the first or the last
page nothing happens. In the index the page-forward key scrolls the titles' column a
screenful on (at its end nothing), the page-back key a screenful back and, at its first,
goes back to the front page, as a swipe to the right does; a swipe up that starts on a
column scrolls it a screenful on, a swipe down a screenful back, as its arrows (the themes'
only when they don't all fit); any other swipe in the index does nothing.

Two gestures are a book's, in every view. A drag up or down an edge of the page sets the warmth
or the brightness (lightdrag.lua: which edge sets which is KOReader's gesture settings',
AppScreen.gestures, read at the start and at each return in front); one that starts above the
page (the header, the status line) isn't the light's, as decided when it starts and until it
ends (a status line that comes meanwhile moves the page), and ends one whose end was lost. In
the index a column scrolls only from inside the edges. A diagonal swipe draws the whole screen
again with a full refresh, and nothing else.

An article opened, from wherever, is read: store:markRead, the state written at once, and
its title in the index is no longer bold when the index is shown again (it is composed again
each time). When an edition opens, the read marks of articles not in it go (store:keepRead).

A new edition is opened by newssync.lua (openNew): by itself, or at a tap on the line that
offers it; while an article is shown, only at that tap. The article then stays open, at the
page holding the first line of the page shown (NewsArticle.anchor and pageWith), if the new
edition has an article of that id; ‹ then goes to the new edition's front page. Else, and
from anywhere else, the new edition opens at its front page.

The photos are the articles' (the front page has none); an article saved from Safari (its
pictures in a folder of their own, newssaved.lua's) has its charts and tables too, all called
photos here. Composing an article asks whether its photos can be shown: the store is asked
once whether a file is there (hasPhoto, nothing read). A photo is decoded (KOReader's
RenderImage, at its place's size) only when its page is shown, kept for that page alone and
freed on every change of page and when the app goes behind or closes. Behind, the page may
still be drawn: under the PocketBook's panel, open over it (it reaches the app as going
behind), when the dark mode is switched there (appscreen.lua's night watch); into the app's
memory while another program is in front, when the device is turned (held.lua: the firmware
shows that memory first on the way back). Such a drawing has the photos: they are decoded
for it and freed straight after it, also when it fails, so none is kept while the app is
behind. One that doesn't decode is as one that isn't there until the saved articles are
downloaded again or another edition opens: the article is composed again without it. In dark
mode the photos keep their own colours, as Stats' covers (coverflow.lua: SystemNight.pictures
on the photos' own memory, once per change of mode); a table doesn't, it goes dark with the
page. A page with photos is refreshed dithered, as Stats' covers.

At the start the store's leftover downloads are dealt with (sweep; later only at the close,
by newssync.lua once its child is stopped), the pictures no saved article names any more go
(NewsSaved:prune; only here, where no article is being read and nothing downloaded), the
hyphenation is read once (KOReader's data/hyph/Italian.pattern, or none), the editions on the reader are listed by name
(store:ids, nothing read: self.ids), newssync.lua is told the app is in front (a status line
it sets, a job of the server's followed again, is there before anything is composed), and
then the newest edition that reads opens, at its front page, and newssync.lua is told
(opened: every other edition on the reader goes, so one is left). Only the edition opened is
read (and any newer that didn't read). Going behind and coming back is not a start: what is
shown stays. An edition that fails to compose (a fault of the plugin's) is passed over as
one that doesn't read, with a line in the log, and is tried once; an article or an index
that fails to compose isn't opened, what is shown stays; what fails to compose again (for
the status line, a photo gone) leaves what was composed before. The state (the edition, and
its page: always 1, the front page, whatever an older app wrote there; the index and an
article aren't kept for the next start) is written when the app goes behind and when it
ends: on a PocketBook the firmware's exit reaches the window as "Close" (KOReader's
device/pocketbook broadcasts it before it quits), and KOReader's own menus send "Exit"; both
are taken the same way.

The log (news.log) has one line at the start (how many editions, how long listing them and
opening the first took), one when an edition opens (how long reading and composing took, how
many articles on the front page) and one when a page is first shown (how long its photos took
to decode and the page to draw), in milliseconds; never an article's text.

Upright only, as Stats (AppScreen.settle). Written here: only the state (the edition, its
page, the read marks), through the store (newssync.lua writes the editions, the job's name
and the failure tapped away, through it too).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")
local _ = require("pockobook/l10n")

local AppScreen = require("pockobook/appscreen")
local Draw = require("pockobook/draw")
local FilterPopup = require("pockobook/filterpopup")
local Icons = require("pockobook/icons")
local LightDrag = require("pockobook/lightdrag")
local NewsArticle = require("pockobook/newsarticle")
local NewsEdition = require("pockobook/newsedition")
local NewsFonts = require("pockobook/newsfonts")
local NewsHyphen = require("pockobook/newshyphen")
local NewsIndex = require("pockobook/newsindex")
local NewsLayout = require("pockobook/newslayout")
local NewsSaved = require("pockobook/newssaved")
local NewsStore = require("pockobook/newsstore")
local NewsSync = require("pockobook/newssync")
local NewsText = require("pockobook/newstext")
local Overlay = require("pockobook/overlay")
local PbMessage = require("pockobook/pbmessage")
local StatusBar = require("pockobook/statusbar")
local SystemNight = require("pockobook/systemnight")
local Theme = require("pockobook/theme")

local Screen = Device.screen
local dp = Theme.dp

local NewsScreen = Overlay:extend{
    name = "pockobook_news",
}

NewsScreen.NAME = "News" -- the app's name, the same in every language
NewsScreen.DIR = "pockobook-news" -- the editions, in KOReader's settings folder
NewsScreen.SAVED = "pockobook-news-safari" -- the articles saved from Safari, in the same
NewsScreen.STATE = "pockobook-news-stato.lua" -- the state, in the same
NewsScreen.HYPHEN = "data/hyph/Italian.pattern" -- KOReader's, from its folder, where the app runs

local DIAGONAL = { northeast = true, northwest = true, southeast = true, southwest = true }

local SIDE = 26 -- dp, the margin at each side, as the front page's

-- The one on the screen, if any
local shown

local function ms(since)
    return math.floor(time.to_ms(time.since(since)) + 0.5)
end

-- Text on one line no wider than width, by a measure of NewsFonts': { lines, w }; cut with "…"
-- if wider
local function oneLine(text, width, measure)
    local w = measure(text)
    if w <= width then return { { words = { { text = text, x = 0, w = w } }, width = w } }, w end
    local lines = NewsText.left(text, math.max(1, width), measure, 1)
    return lines, lines[1] and lines[1].width or 0
end

-- Making and laying out ------------------------------------------------------------------------

function NewsScreen:init()
    self.covers_fullscreen = true
    AppScreen.settle()
    self:readGestures()
    local dir = require("datastorage"):getSettingsDir()
    self.store = NewsStore.new{ dir = dir .. "/" .. NewsScreen.DIR, state_file = dir .. "/" .. NewsScreen.STATE }
    self.saved = NewsSaved.new{ dir = dir .. "/" .. NewsScreen.SAVED }
    local swept, err = pcall(self.store.sweep, self.store)
    if not swept then logger.warn("PocKoBook news: the downloads left weren't dealt with:", err) end
    swept, err = pcall(self.saved.prune, self.saved)
    if not swept then logger.warn("PocKoBook news: the saved articles' old pictures weren't taken away:", err) end
    local hyphen, why = NewsHyphen.load(NewsScreen.HYPHEN)
    if not hyphen then logger.warn("PocKoBook news: no hyphenation:", why) end
    self.hyphen = hyphen or NewsHyphen.none
    self:keys{ NextPage = "PgFwd", PrevPage = "PgBack" }
    if self.key_events then self.key_events.OpenPanel = { { "Menu" } } end
    -- The status line alone, for redrawStatus
    self.status_painter = { name = "pockobook_news_status", paintTo = function(_w, bb) self:paintStatus(bb) end }
    self:layout()
    local started = time.now()
    self.ids = self.store:ids()
    local listed_ms = ms(started)
    self.sync = NewsSync.new{ screen = self, store = self.store, safari = self.saved, settings_dir = dir }
    -- Before the edition: a status line it sets (a job of the server's followed again) is then
    -- there when the edition is composed, once, for the room as it is
    self.sync:front()
    self:openFirst(listed_ms)
    self.sync:opened()
    self:checkWifiSwitch()
end

-- The newest edition that reads, at its front page: only the edition opened is read (and any
-- newer that didn't read). A line in the log with how long listing and opening took
function NewsScreen:openFirst(listed_ms)
    local started = time.now()
    for _i, id in ipairs(self.ids) do
        if self:openEdition(id) then break end
    end
    logger.info(string.format("PocKoBook news: %d editions on the reader, listed in %d ms, the first opened in %d ms",
        #self.ids, listed_ms or 0, ms(started)))
end

-- Where everything goes, for the screen as it is and the status line set or not. The front
-- page's room (front_box) and the index's (index_box) are under the band, down to the screen's
-- foot; the article's (article_box) under the header (and the status line), down to its footer
function NewsScreen:layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self:listen{ "tap", "swipe", "multiswipe", "pan", "pan_release" }
    if not self.status_bar or self.status_bar.width ~= w then
        self.status_bar = StatusBar:new{ width = w, owner = self }
    end
    self.side = dp(SIDE)
    local header_y = Theme.status_bar_height + Theme.line
    self.header = Geom:new{ x = 0, y = header_y, w = w, h = Theme.status_bar_height_panel }
    self.back_rect = Theme.headerIconRect(dp(10), header_y)
    -- The way out, the index's icon, the title, the menu's icon: in every view
    self.index_rect = Theme.headerIconRect(self.back_rect.x + Theme.icon_size + dp(6), header_y)
    self.menu_rect = Theme.headerIconRect(w - dp(10) - Theme.icon_size, header_y)
    self.header_line_y = header_y + self.header.h - Theme.line
    local y = self.header_line_y + Theme.line
    self.status_rect = nil
    if self.status then
        local status_h = Theme.lineHeight("body_small") + 2 * dp(8)
        self.status_rect = Geom:new{ x = 0, y = y, w = w, h = status_h }
        y = y + status_h + Theme.line
    end
    self.band_pad = dp(6)
    self.band = Geom:new{ x = 0, y = y, w = w, h = 2 * self.band_pad + NewsFonts.lineHeight("band") }
    -- An article's footer: its rule, then a row for the title and the page number
    local row_h = math.max(NewsFonts.lineHeight("meta"), NewsFonts.lineHeight("foot_title"))
    local footer_h = Theme.line + 2 * dp(8) + row_h
    self.footer = Geom:new{ x = 0, y = h - footer_h, w = w, h = footer_h }
    self.footer_row = Geom:new{ x = 0, y = self.footer.y + Theme.line + dp(8), w = w, h = row_h }
    local front_y = self.band.y + self.band.h
    self.front_box = { x = 0, y = front_y, w = w, h = h - front_y }
    self.index_box = { x = 0, y = front_y, w = w, h = h - front_y }
    self.article_box = { x = 0, y = y, w = w, h = self.footer.y - y }
    self.body_y = y
    -- The empty screen: its line of text, the line under it, and its two rows
    self.empty_text_y = y + dp(30)
    self.empty_line_y = self.empty_text_y + NewsFonts.uiLineHeight() + dp(30)
    local empty_row_h = dp(69)
    self.empty_rows = {}
    for i = 1, 2 do
        self.empty_rows[i] = Geom:new{ x = 0, y = self.empty_line_y + Theme.line + (i - 1) * empty_row_h, w = w,
                                       h = empty_row_h - Theme.line }
    end
end

-- An edition ------------------------------------------------------------------------------------

--- Shows the edition `id` that is on the reader, at its front page, composed for the screen;
--- with `stay` ({ id, mark }: an article read, and NewsArticle.anchor's mark of its page) at
--- that article's page holding the mark, if the edition has the article and it composes. False
--- if it doesn't read. The state is updated in memory, written when the app goes behind.
function NewsScreen:openEdition(id, stay)
    local started = time.now()
    -- (another edition's words: the widths kept for the one before go)
    NewsFonts.forgetWidths()
    local edition, why = self.store:load(id)
    if not edition then
        logger.warn("PocKoBook news: edition", tostring(id), "not read:", why)
        return false
    end
    local read_ms = ms(started)
    -- Composed and arranged before anything of what is shown is let go: if that fails (a fault
    -- of the plugin's, whatever the edition), what is shown stays as it was, and openFirst goes
    -- on to the next edition
    local was = { self.edition, self.page, self.photo_there, self.no_photo, self.generation, self.band_lines,
                  self.band_x, self.view, self.article, self.article_id, self.came_from, self.index, self.index_state }
    self.edition = edition
    -- What is known of the photos is this edition's
    self.photo_there, self.no_photo = {}, {}
    started = time.now()
    self.page = nil
    local ok, err = pcall(function()
        self:joinSaved()
        self:composeFront()
        self.view = { kind = "front" }
        self.article, self.article_id, self.came_from, self.index, self.index_state = nil, nil, nil, nil, nil
        if stay and edition.by_id[stay.id] then self:keepArticle(stay) end
        self:arrange()
    end)
    if not ok then
        self.edition, self.page, self.photo_there, self.no_photo, self.generation, self.band_lines, self.band_x,
            self.view, self.article, self.article_id, self.came_from, self.index, self.index_state = unpack(was, 1, 13)
        if self.edition then pcall(self.arrange, self) end
        logger.warn("PocKoBook news: edition", tostring(id), "not composed:", err)
        return false
    end
    self:freePhotos()
    local ids = {}
    for article_id in pairs(edition.by_id) do ids[#ids + 1] = article_id end
    self.store:keepRead(ids)
    if self.view.kind == "article" then self.store:markRead(self.view.id) end
    logger.info(string.format("PocKoBook news: edition %s opened: read in %d ms, composed in %d ms, %d articles "
        .. "on the front page", edition.id, read_ms, ms(started), #self.page.blocks))
    if shown == self then self:redrawPage() end
    return true
end

-- The article stay.id (the new edition's) at its page holding stay.mark, the front page under
-- it for ‹; if it doesn't compose, the front page, with a line in the log
function NewsScreen:keepArticle(stay)
    local ok, err = pcall(function()
        self:composeArticle(stay.id)
        self.view = { kind = "article", id = stay.id, n = NewsArticle.pageWith(self.article, stay.mark) }
        self.came_from = { kind = "front" }
    end)
    if ok then return end
    logger.warn("PocKoBook news: article", tostring(stay.id), "not composed in the new edition:", err)
    self.view = { kind = "front" }
    self.article, self.article_id, self.came_from = nil, nil, nil
end

--- Shows the new edition `id`, the status line gone: composed once, for the room without it;
--- at the article shown, if it has it (see the top), else at its front page. False if it
--- doesn't open: what was shown stays, composed for that room.
function NewsScreen:openNew(id)
    local stay
    if self.edition and self.view and self.view.kind == "article" and self.article then
        stay = { id = self.view.id, mark = NewsArticle.anchor(self.article, self.view.n) }
    end
    local had = self.status ~= nil
    if had then
        self.status = nil
        self:layout()
    end
    if self:openEdition(id, stay) then return true end
    if had then self:reflow() end
    return false
end

--- The editions on the reader changed (newssync.lua committed one, pruned others, or a commit
--- refused touched them): their ids listed again.
function NewsScreen:editionsChanged()
    self.ids = self.store:ids()
end

-- The saved articles joined to the edition open, the article `shown_id` kept if it left them
function NewsScreen:joinSaved(shown_id)
    local collection, why = self.saved:load()
    if not collection and why ~= "missing" then logger.warn("PocKoBook news: the saved articles not read:", why) end
    NewsSaved.join(self.edition, collection, shown_id)
end

-- What the index has of the saved articles joined to the edition open, to see if it changed
function NewsScreen:savedKey()
    local last = self.edition.pages[#self.edition.pages]
    local out = {}
    for _i, id in ipairs(last and last.theme == NewsSaved.THEME and last.articles or {}) do
        local article = self.edition.by_id[id]
        out[#out + 1] = id .. " " .. article.time .. " " .. article.title
    end
    return table.concat(out, "\n")
end

--- The saved articles were downloaded again (newssync.lua committed them): joined again to the
--- edition open, if there is one; then the index opened on them if `open`, else, if it is shown
--- and they changed, drawn again as it was. An article shown stays as it is, also one that left
--- them. A picture that was missing may have come.
function NewsScreen:savedChanged(open)
    if not self.edition then return end
    local before = self:savedKey()
    self:joinSaved(self.view.kind == "article" and self.view.id or nil)
    self.photo_there, self.no_photo = {}, {}
    if open then return self:openIndex(NewsSaved.THEME) end
    if self.view.kind == "index" and self:savedKey() ~= before then self:show{ kind = "index" } end
end

-- The picture `file` of an article, asked of the store it is in (the edition's, or the saved
-- articles') by `ask`, "hasPhoto" or "photo"
function NewsScreen:picture(ask, article, file)
    if article.saved then return self.saved[ask](self.saved, file) end
    return self.store[ask](self.store, self.edition.id, file)
end

-- Whether a picture of an article's can be shown: its store has the file (asked once, nothing
-- read, the answer kept) and it hasn't failed to decode
function NewsScreen:hasImage(article, file)
    if self.no_photo[file] then return false end
    local there = self.photo_there[file]
    if there == nil then
        local ok, found = pcall(self.picture, self, "hasPhoto", article, file)
        there = ok and found == true
        self.photo_there[file] = there
    end
    return there
end

function NewsScreen:hasPhoto(article)
    return article.photo ~= nil and self:hasImage(article, article.photo.file)
end

-- The front page composed for front_box, and the band's line, in the middle of the screen
function NewsScreen:composeFront()
    self.page = NewsLayout.compose{ edition = self.edition, box = self.front_box }
    self.generation = (self.generation or 0) + 1
    local lines, w = oneLine(NewsEdition.title(self.edition), self.dimen.w - 2 * self.side, NewsFonts.measure("band"))
    self.band_lines, self.band_x = lines, math.floor((self.dimen.w - w) / 2)
end

-- The article `id` composed for article_box
function NewsScreen:composeArticle(id)
    local started = time.now()
    local article = self.edition.by_id[id]
    self.article = NewsArticle.compose{ article = article, edition = self.edition, box = self.article_box,
                                        hyphen = self.hyphen, now = os.time(), has_photo = self:hasPhoto(article),
                                        has_image = function(file) return self:hasImage(article, file) end }
    self.article_id = id
    self.generation = (self.generation or 0) + 1
    logger.info(string.format("PocKoBook news: article composed in %d ms, %d pages", ms(started), #self.article.pages))
end

-- The index for `state` ({ theme, left_from, right_from, from = the page it was opened from })
-- composed for index_box; the state takes the first rows as they came out, in range. With
-- show_chosen the chosen theme's row is shown even if left_from would leave it out (a theme
-- just tapped whose name wraps in bold, a lower room): only the arrows scroll it away
function NewsScreen:composeIndex(state, show_chosen)
    local index = NewsIndex.compose{ edition = self.edition, box = self.index_box, theme = state.theme,
                                     left_from = state.left_from, right_from = state.right_from,
                                     show_chosen = show_chosen,
                                     is_read = function(id) return self.store:isRead(id) end }
    state.theme, state.left_from, state.right_from = index.theme, index.left.from, index.right.from
    return index
end

-- Views -----------------------------------------------------------------------------------------

--- Shows a view: { kind = "front" } (the edition's front page), { kind = "article", id, n }
--- (page n of an article; ‹ comes back to the front page or the index it was opened from),
--- { kind = "index", state, show_chosen } (the index for state, see composeIndex; without
--- one, the index as it was). Returns whether it was shown.
function NewsScreen:show(view)
    if type(view) ~= "table" then return false end
    if not self.edition then return false end
    local n = tonumber(view.n) or 1
    if n ~= n then n = 1 end
    if view.kind == "article" then
        if not self.edition.by_id[view.id] then return false end
        -- An article that fails to compose (a fault of the plugin's) isn't opened: what is
        -- shown stays, with a line in the log
        if self.article_id ~= view.id then
            local ok, err = pcall(self.composeArticle, self, view.id)
            if not ok then
                logger.warn("PocKoBook news: article", tostring(view.id), "not composed:", err)
                return false
            end
        end
        if self.view.kind == "front" then
            self.came_from = { kind = "front" }
        elseif self.view.kind == "index" then
            self.came_from = { kind = "index" }
        end
        n = math.max(1, math.min(math.floor(n), #self.article.pages))
        self.view = { kind = "article", id = view.id, n = n }
        self.store:markRead(view.id)
    elseif view.kind == "front" then
        self.view = { kind = "front" }
        self.article, self.article_id, self.index, self.index_state = nil, nil, nil, nil
    elseif view.kind == "index" then
        -- Composed before anything is let go: if that fails, what is shown stays
        local state = view.state or self.index_state
        if not state then return false end
        local ok, index = pcall(self.composeIndex, self, state, view.show_chosen)
        if not ok then
            logger.warn("PocKoBook news: index not composed:", index)
            return false
        end
        self.index, self.index_state = index, state
        self.view = { kind = "index" }
        self.article, self.article_id = nil, nil
    else
        return false
    end
    self:freePhotos()
    self:arrange()
    self:redrawPage()
    return true
end

--- Back: from an article to the front page or the index it was opened from (if the index no
--- longer composes, to the front page); from the index to the front page; from the front page
--- (and the empty screen) the app goes behind.
function NewsScreen:back()
    if self.edition and self.view.kind == "article" then
        if self:show(self.came_from or { kind = "front" }) then return true end
        if self.came_from and self.came_from.kind == "index" and self.index_state then
            self.came_from = nil
            return self:show(self.index_state.from)
        end
        return false
    end
    if self.edition and self.view.kind == "index" then return self:show(self.index_state.from) end
    self:leave()
end

-- The next page (step 1) or the one before (-1) of what is shown; nothing past either end.
-- From the front page, forward is the index; in the index, the titles' column a screenful on
-- or back, and back from its first is the front page
function NewsScreen:turn(step)
    if not self.edition then return end
    if self.view.kind == "index" then
        if step < 0 and not NewsIndex.scroll(self.index, "right", -1) then return self:back() end
        return self:scrollIndex("right", step)
    end
    if self.view.kind == "front" then
        if step > 0 then self:openIndex() end
        return
    end
    local n = self.view.n + step
    if n < 1 or n > #self.article.pages then return end
    self:show{ kind = "article", id = self.view.id, n = n }
end

function NewsScreen:openArticle(id)
    self:show{ kind = "article", id = id, n = 1 }
end

--- The index on `theme` (none: the edition's first), in view, its titles from the first; ‹ goes
--- to the front page.
function NewsScreen:openIndex(theme)
    local first = self.edition.pages[1]
    self:show{ kind = "index", state = { theme = theme or first and first.theme, from = { kind = "front" } } }
end

-- The index's state, changed by `change` on a copy: shown if it composes, else as it was.
-- show_chosen: see composeIndex
function NewsScreen:changeIndex(change, show_chosen)
    local state = {}
    for k, v in pairs(self.index_state) do state[k] = v end
    change(state)
    self:show{ kind = "index", state = state, show_chosen = show_chosen }
end

-- A column of the index ("left", "right") scrolled by a screenful (by 1 down, -1 up), if it can
function NewsScreen:scrollIndex(side, by)
    local from = NewsIndex.scroll(self.index, side, by)
    if from then self:changeIndex(function(state) state[side .. "_from"] = from end) end
end

-- A tap in the index: a theme chosen (its titles from the first), a title opened, a column scrolled
function NewsScreen:tapIndex(pos)
    local hit = NewsIndex.at(self.index, pos)
    if not hit then return end
    if hit.article then return self:openArticle(hit.article) end
    if hit.scroll then return self:scrollIndex(hit.scroll, hit.by) end
    self:changeIndex(function(state) state.theme, state.right_from = hit.theme, 1 end, true)
end

-- The pictures of the page shown: an article's pieces that have a file (its photo, its charts
-- and tables)
function NewsScreen:photoPieces()
    local out = {}
    if self.view.kind == "article" then
        for _i, piece in ipairs(self.article.pages[self.view.n]) do
            if piece.file then out[#out + 1] = piece end
        end
    end
    return out
end

-- What depends on the page shown, worked out once a page (paintTo measures nothing): an
-- article's title in the header and its footer, whether the refresh is dithered
function NewsScreen:arrange()
    self.dithered = #self:photoPieces() > 0 or nil
    if self.view.kind ~= "article" then
        self.label, self.title, self.foot = nil, nil, nil
        return
    end
    local label = self.article.label(self.view.n)
    local label_w = NewsFonts.measure("meta")(label)
    self.label = { lines = { { words = { { text = label, x = 0, w = label_w } }, width = label_w } },
                   x = self.dimen.w - self.side - label_w }
    local article = self.edition.by_id[self.view.id]
    self.title = self:themeTitle(article.theme)
    self.foot = self:footTitle(article.title, self.label.x - self.side)
end

-- A theme's name for the header: in capitals, cut with "…" if wider than the room that,
-- centred on the screen, stays clear of the icons at both sides
function NewsScreen:themeTitle(theme)
    local left = self.index_rect.x + self.index_rect.w
    local right = self.dimen.w - self.menu_rect.x
    local room = self.dimen.w - 2 * (math.max(left, right) + dp(10))
    local lines = oneLine(NewsEdition.upper(self.edition.theme_name[theme] or ""), room, NewsFonts.uiMeasure())
    local words = {}
    for i, word in ipairs(lines[1] and lines[1].words or {}) do words[i] = word.text end
    return table.concat(words, " ")
end

-- The article's title on one line in the footer's italics, `room` wide less four "n" (the
-- space kept before the page number), "…" if it's longer; measured once an article and room
function NewsScreen:footTitle(title, room)
    local key = self.generation .. "/" .. room
    if self.foot_key ~= key then
        local measure = NewsFonts.measure("foot_title")
        self.foot_key = key
        self.foot_lines = NewsText.left(title, math.max(1, room - 4 * measure("n")), measure, 1)
    end
    return self.foot_lines
end

-- Photos --------------------------------------------------------------------------------------

function NewsScreen:freePhotos()
    for _piece, photo in pairs(self.photos or {}) do photo:free() end
    self.photos, self.photos_key, self.photos_record = nil, nil, nil
end

-- What is shown, for the photos decoded for it
function NewsScreen:shownKey()
    return string.format("%s/%s/%d/%d", self.view.kind, self.view.id or "", self.view.n or 0, self.generation)
end

-- A photo decoded at its place's size, or nil
function NewsScreen:decode(piece)
    local ok, photo = pcall(function()
        local data = self:picture("photo", self.edition.by_id[self.view.id], piece.file)
        if not data then return nil end
        return require("ui/renderimage"):renderImageData(data, #data, false, piece.w, piece.h)
    end)
    if not ok then logger.warn("PocKoBook news: a photo wasn't decoded:", photo) end
    return ok and photo or nil
end

-- The photos of the page shown, by their piece, decoded if they aren't yet. One that doesn't
-- decode is no photo from now on: what is shown is composed again without it, and the photos
-- of what is then shown decoded. Each round takes a photo out for good, so the rounds end.
-- Returns how many were decoded
function NewsScreen:preparePhotos()
    if self.photos_key == self:shownKey() then return 0 end
    self:freePhotos()
    while true do
        local photos, failed, count = {}, false, 0
        for _i, piece in ipairs(self:photoPieces()) do
            local photo = self:decode(piece)
            if photo then
                photos[piece] = photo
                count = count + 1
            else
                logger.warn("PocKoBook news: a photo didn't decode, its article goes without:", piece.file)
                self.no_photo[piece.file] = true
                failed = true
            end
        end
        -- Composed again without it; if that fails, what is shown stays, the place empty
        if failed and self:recompose() then
            for _piece, photo in pairs(photos) do photo:free() end
        else
            self.photos, self.photos_key, self.photos_record = photos, self:shownKey(), {}
            return count
        end
    end
end

-- What is shown composed again for the room as it is now (the status line set or cleared, a
-- photo gone): the front page, the article open, at the page holding the first line of the
-- page shown (NewsArticle.anchor and pageWith: what followed it, if that line is gone), and
-- the index if it is open or an article was opened from it.
-- If that fails (a fault of the plugin's), what was composed before stays, with a line in the
-- log, and nothing is raised. Returns whether it was done.
function NewsScreen:recompose()
    local article_view = self.view.kind == "article"
    local was = { self.page, self.generation, self.band_lines, self.band_x, self.article, self.article_id,
                  self.view.n, self.index }
    local ok, err = pcall(function()
        self:composeFront()
        if article_view then
            -- The page holding the first line of the page shown (or what followed it, gone)
            local mark = self.article and NewsArticle.anchor(self.article, self.view.n)
            self:composeArticle(self.view.id)
            self.view.n = NewsArticle.pageWith(self.article, mark)
        end
        if self.index_state then self.index = self:composeIndex(self.index_state, true) end
        self:freePhotos()
        self:arrange()
    end)
    if not ok then
        self.page, self.generation, self.band_lines, self.band_x, self.article, self.article_id, self.view.n,
            self.index = unpack(was, 1, 8)
        logger.warn("PocKoBook news: not composed again:", err)
        self:freePhotos()
        pcall(self.arrange, self)
    end
    return ok
end

-- The status line ------------------------------------------------------------------------------

--- A line under the header saying `text`; on_tap, if given, is called on a tap on it. The
--- body is that much lower: what is shown is composed again for it. If a line is there
--- already, only its text changes: nothing is composed, only the line drawn again, and not
--- even that if the text is the same.
function NewsScreen:setStatus(text, on_tap)
    local had = self.status
    text = tostring(text or "")
    self.status = { text = text, on_tap = on_tap }
    if not had then return self:reflow() end
    if had.text ~= text then self:redrawStatus() end
end

-- The status line drawn again, the rest left as it is on the screen: straight on it when
-- the app is in front with nothing over it (a popup open over the page would be drawn over),
-- else as the app's part of the screen, the windows over it then drawn again too
function NewsScreen:redrawStatus()
    local r = self.status_rect
    if not r then return end
    local area = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h + Theme.line }
    if shown == self and not self.behind and UIManager:getTopmostVisibleWidget() == self then
        UIManager:widgetRepaint(self.status_painter, 0, 0)
        UIManager:setDirty(nil, "ui", area)
    else
        self:redraw(area)
    end
end

--- No status line: the body goes back up.
function NewsScreen:clearStatus()
    if not self.status then return end
    self.status = nil
    self:reflow()
end

function NewsScreen:reflow()
    self:layout()
    if self.edition then self:recompose() end
    self:redrawPage()
end

-- Another page, or the same laid out again: drawn, the menu that was open over the one before
-- closed
function NewsScreen:redrawPage()
    self:closeMenu()
    self:redraw()
end

-- Drawing ---------------------------------------------------------------------------------------

-- The header: the way out (the house on the front page and with no edition, else ‹), the index's
-- icon, the title (an article's theme, INDICE, NEWS), the menu's icon
function NewsScreen:paintHeader(bb)
    local w = self.dimen.w
    local out = (not self.edition or self.view.kind == "front") and "home" or "back"
    Draw.icon(bb, self.pressed_back and out .. "_inv" or out, self.back_rect)
    local index = self.edition and self.view.kind == "index"
    local title = self.title or index and _("Index"):upper() or NewsScreen.NAME:upper()
    if title ~= "" then
        Draw.text(bb, title, NewsFonts.uiFace(),
            Geom:new{ x = 0, y = self.header.y, w = w, h = self.header.h - Theme.line })
    end
    Draw.icon(bb, Icons.NEWS.index, self.index_rect)
    local paint_menu = (self.pressed_menu or self:menuOpen()) and Draw.iconInvertedCircle or Draw.icon
    paint_menu(bb, Icons.NEWS.menu, self.menu_rect)
    Draw.fill(bb, 0, self.header_line_y, w, Theme.line, Theme.BLACK)
    self:paintStatus(bb)
end

-- The status line on its own white, and the line under it
function NewsScreen:paintStatus(bb)
    local r = self.status_rect
    if not r then return end
    Draw.fill(bb, r.x, r.y, r.w, r.h, Theme.WHITE)
    Draw.text(bb, self.status.text, Theme.face("body_small"),
        Geom:new{ x = self.side, y = r.y, w = r.w - 2 * self.side, h = r.h }, "left")
    Draw.fill(bb, 0, r.y + r.h, r.w, Theme.line, Theme.BLACK)
end

-- An article's footer: a rule across the screen, under it the title at the left and
-- "page / pages" at the right. The rule is the only ink on its row: the article's white ends
-- just above it and its text a SPACE.edge higher
function NewsScreen:paintFooter(bb)
    local row = self.footer_row
    Draw.fill(bb, 0, self.footer.y, self.dimen.w, Theme.line, Theme.BLACK)
    local function at(role) return row.y + math.floor((row.h - NewsFonts.lineHeight(role)) / 2) end
    NewsFonts.paint(bb, self.foot, "foot_title", self.side, at("foot_title"))
    NewsFonts.paint(bb, self.label.lines, "meta", self.label.x, at("meta"))
end

-- The band over the front page and the index: filled black across the screen, the edition's
-- line in white in its middle. The theme's colours, so that night mode inverts it with the
-- rest of the screen
function NewsScreen:paintBand(bb)
    local band = self.band
    Draw.fill(bb, band.x, band.y, band.w, band.h, Theme.BLACK)
    NewsFonts.paint(bb, self.band_lines, "band", self.band_x, band.y + self.band_pad, Theme.WHITE)
end

function NewsScreen:paintEmpty(bb)
    local w, side = self.dimen.w, self.side
    local face = NewsFonts.uiFace()
    Draw.text(bb, _("No edition on the reader yet"), face,
        Geom:new{ x = side, y = self.empty_text_y, w = w - 2 * side, h = NewsFonts.uiLineHeight() })
    Draw.fill(bb, 0, self.empty_line_y, w, Theme.line, Theme.BLACK)
    for i, row in ipairs{
        { _("Sync the edition"), Icons.NEWS.download },
        { _("Update the news"), Icons.NEWS.refresh },
    } do
        local r = self.empty_rows[i]
        Draw.icon(bb, row[2], Geom:new{ x = side, y = r.y + math.floor((r.h - Theme.icon_size) / 2),
                                        w = Theme.icon_size, h = Theme.icon_size })
        local text_x = side + Theme.icon_size + dp(14)
        Draw.text(bb, row[1], face, Geom:new{ x = text_x, y = r.y, w = w - text_x - side, h = r.h }, "left")
        Draw.fill(bb, 0, r.y + r.h, w, Theme.line, Theme.BLACK)
    end
end

-- What is shown, an article's pictures decoded first if they aren't; the first time a page is
-- shown, a line in the log with how long that took
function NewsScreen:paintBody(bb)
    if not self.edition then return self:paintEmpty(bb) end
    if self.view.kind == "index" then
        self:paintBand(bb)
        return NewsIndex.paint(bb, self.index)
    end
    local started = time.now()
    local decoded = self:preparePhotos()
    local decode_ms = ms(started)
    started = time.now()
    -- (a table isn't among them: black on white as the text is, it is inverted with the page)
    local photos = {}
    for piece, photo in pairs(self.photos) do
        if piece.kind ~= "table" then photos[#photos + 1] = photo end
    end
    SystemNight.pictures(self.photos_record, photos)
    local article = self.view.kind == "article"
    if article then
        NewsArticle.paint(bb, self.article, self.view.n, self.photos)
        self:paintFooter(bb)
    else
        self:paintBand(bb)
        NewsLayout.paint(bb, self.page)
    end
    local key = self:shownKey()
    if self.logged_key ~= key then
        self.logged_key = key
        logger.info(string.format("PocKoBook news: %s page %d of %d shown: %d photos decoded in %d ms, drawn in %d ms",
            article and "article" or "front", article and self.view.n or 1, article and #self.article.pages or 1,
            decoded, decode_ms, ms(started)))
    end
end

function NewsScreen:paintTo(bb, x, y)
    Draw.fill(bb, 0, 0, self.dimen.w, self.dimen.h, Theme.WHITE)
    -- A page that can't be drawn leaves the way out in place, and says why in the log
    local ok, err = pcall(self.paintBody, self, bb)
    if not ok then logger.warn("PocKoBook news: the page wasn't drawn:", err) end
    -- Behind (the panel open over the page, another program in front, the device turned
    -- meanwhile: held.lua), the photos are decoded for this drawing alone
    if self.behind then self:freePhotos() end
    self.status_bar:paintTo(bb, 0, 0)
    self:paintHeader(bb)
end

-- Taps, swipes, keys ----------------------------------------------------------------------------

function NewsScreen:controlAt(pos)
    if pos:intersectWith(self.back_rect) then
        return Overlay.control(self, "pressed_back", true, self.back_rect, function() self:back() end)
    end
    if pos:intersectWith(self.menu_rect) then
        return Overlay.control(self, "pressed_menu", true, self.menu_rect, function() self:openMenu() end)
    end
end

function NewsScreen:onTap(_arg, ges)
    local pos = ges.pos
    if pos:intersectWith(self.status_bar:getHandleArea()) then return self:openPanel() end
    if self:tapControl(pos) then return true end
    if self.status_rect and pos:intersectWith(self.status_rect) then
        if self.status.on_tap then self.status.on_tap() end
        return true
    end
    if self:tapIndexIcon(pos) then return true end
    if not self.edition then
        for i, r in ipairs(self.empty_rows) do
            if pos:intersectWith(r) then self:choose(i) break end
        end
        return true
    end
    if pos.y < self.header.y + self.header.h then return true end
    if self.view.kind == "index" then
        self:tapIndex(pos)
        return true
    end
    if self.view.kind == "article" then
        self:turn(pos.x >= self.dimen.w / 2 and 1 or -1)
        return true
    end
    local id = NewsLayout.at(self.page, pos)
    if id then self:openArticle(id) end
    return true
end

-- KOReader's gestures, where lightdrag.lua looks for them in a book
function NewsScreen:readGestures()
    self.book = { gestures = { gestures = AppScreen.gestures() } }
end

-- Whether the gesture that started at `start` may be the light's (see the top): decided at its
-- first event, kept in self.drag for those that follow
function NewsScreen:forLight(start)
    local drag = self.drag
    if not drag or drag.x ~= start.x or drag.y ~= start.y then
        drag = { x = start.x, y = start.y, light = start.y >= self.body_y }
        self.drag = drag
        if not drag.light then LightDrag.cancel() end
    end
    return drag.light
end

-- The light's drag: its steps, and the ways it ends (a swipe besides, below)
function NewsScreen:onPan(_arg, ges)
    if ges.start_pos and self:forLight(ges.start_pos) then LightDrag.onPan(self.book, ges) end
    return true
end

function NewsScreen:onPanRelease(_arg, ges)
    if self.drag and self.drag.light then LightDrag.onPanRelease(self.book, ges) end
    self.drag = nil
    return true
end

function NewsScreen:onMultiswipe(_arg, ges)
    if self:forLight(ges.pos) then LightDrag.onSwipe(self.book, ges) end
    self.drag = nil
    return true
end

function NewsScreen:onSwipe(_arg, ges)
    local light = self:forLight(ges.pos)
    self.drag = nil
    -- Down from the status bar or the header: the PocketBook's panel, as in a book
    if not light and ges.direction == "south" then return self:openPanel() end
    if light and LightDrag.onSwipe(self.book, ges) then return true end
    if DIAGONAL[ges.direction] then
        self:redraw(self.dimen, "full")
        return true
    end
    if self.edition and self.view.kind == "index" then
        -- Up (the finger going up) on a column: a screenful on; down: back. To the right: the
        -- front page
        if ges.direction == "north" or ges.direction == "south" then
            local side = NewsIndex.side(self.index, ges.pos)
            if side then self:scrollIndex(side, ges.direction == "north" and 1 or -1) end
        elseif ges.direction == "east" then
            self:back()
        end
        return true
    end
    if ges.direction == "west" then
        self:turn(1)
    elseif ges.direction == "east" then
        self:turn(-1)
    end
    return true
end

function NewsScreen:onNextPage()
    self:turn(1)
    return true
end

function NewsScreen:onPrevPage()
    self:turn(-1)
    return true
end

-- A tap on the index's icon: true if it was on it
function NewsScreen:tapIndexIcon(pos)
    if not pos:intersectWith(self.index_rect) then return false end
    if self.edition and self.view.kind == "index" then
        self:show{ kind = "front" }
    elseif self.edition then
        local article = self.view.kind == "article" and self.edition.by_id[self.view.id]
        self:openIndex(article and article.theme or nil)
    end
    return true
end

-- The menu, under its icon (see the top). Not behind: its icon may have been pressed just before
function NewsScreen:openMenu()
    if self.behind or self.question or self:menuOpen() then return end
    self.menu = FilterPopup:new{
        plain = true,
        below = self.menu_rect,
        choices = {
            { text = _("Sync the edition"), icon = Icons.NEWS.download, callback = function() self.sync:download() end },
            { text = _("Update the news"), icon = Icons.NEWS.refresh, callback = function() self:askRefresh() end },
            { text = _("Add an article"), icon = Icons.NEWS.add, callback = function() self.sync:add() end },
        },
    }
    self.menu:show()
end

function NewsScreen:menuOpen()
    return self.menu ~= nil and not self.menu.closed
end

-- The menu closed, if it is open, with nothing done
function NewsScreen:closeMenu()
    local open, menu = self:menuOpen(), self.menu
    self.menu = nil
    if open then menu:onClose() end
end

-- The empty screen's rows: 1 the latest edition downloaded, 2 a new one asked of the server
-- (once confirmed)
function NewsScreen:choose(i)
    if i == 1 then return self.sync:download() end
    if i == 2 then return self:askRefresh() end
end

--- A new edition: asked of the server only once confirmed in the question (see the top). With a
--- path asked by hand running, newssync.lua's refresh at once, which refuses it.
function NewsScreen:askRefresh()
    if self.question then return end
    if self.sync:busy() then return self.sync:refresh() end
    local question
    question = PbMessage.question{
        text = _("Ask the server for a new edition?"),
        no_text = _("Cancel"), yes_text = _("Refresh"),
        on_no = function() if self.question == question then self.question = nil end end,
        on_yes = function()
            if self.question ~= question then return end
            self.question = nil
            self.sync:refresh()
        end,
    }
    -- A tap outside its box is Cancel (the firmware's question takes none there)
    local tap = question.onTap
    function question.onTap(q, arg, ges)
        if not ges.pos:intersectWith(q.dialog) then return q:onCancel() end
        return tap(q, arg, ges)
    end
    self.question = question
end

-- The question of a new edition, if it is open, closed with nothing asked
function NewsScreen:closeQuestion()
    local question = self.question
    if not question then return end
    self.question = nil
    question:onClose()
end

function NewsScreen:openPanel()
    return AppScreen.openPanel(function() return shown ~= nil end)
end
NewsScreen.onOpenPanel = NewsScreen.openPanel

-- Upright only, as Stats: a turn of the device is taken and dropped
function NewsScreen:onSetRotationMode()
    LightDrag.cancel()
    return true
end
NewsScreen.onSwapRotation = NewsScreen.onSetRotationMode
NewsScreen.onIterateRotation = NewsScreen.onSetRotationMode
NewsScreen.onInvertRotation = NewsScreen.onSetRotationMode

-- Behind and in front ---------------------------------------------------------------------------

-- The edition shown and its page, always 1 (the front page; an older app wrote others), written
-- in the state if they aren't what it already has
function NewsScreen:keepState()
    if not self.edition then return end
    if self.store:get("edition") ~= self.edition.id then self.store:set("edition", self.edition.id) end
    if self.store:get("page") ~= 1 then self.store:set("page", 1) end
end

-- Behind: the menu, the question and the light's box closed, nothing asked; the network's child stopped
-- (newssync.lua), the state written, the photos freed, the status bar's icons not looked at
-- meanwhile
function NewsScreen:onSuspend()
    LightDrag.cancel()
    self:closeMenu()
    self:closeQuestion()
    StatusBar.pause()
    AppScreen.behind()
    self:keepState()
    self:freePhotos()
    self.behind = true
    -- Last: what it says on the status line is then drawn as the app's, not on the screen
    self.sync:behind()
end

-- Back in front: the page drawn again (its photos decoded again), then newssync.lua told (a job
-- followed again, or the automatic check). Without the screen's flash: the firmware has just
-- shown the page with one of its own (statsscreen.lua)
function NewsScreen:onResume()
    self.behind = nil
    AppScreen.front()
    AppScreen.stopNightWatch()
    AppScreen.readSettings()
    self:readGestures()
    self:checkWifiSwitch()
    self:redraw(self.dimen, "ui")
    self.sync:front()
end

-- Closed from the task manager: KOReader takes the firmware's exit by broadcasting "Close" to
-- every window and ending its loop (PocketBook:setEventHandlers), so the app ends, its state
-- written. "Exit", which KOReader's own menus send, the same
function NewsScreen:onClose()
    NewsScreen.close()
end
NewsScreen.onExit = NewsScreen.onClose

-- The Wi-Fi switch of the PocketBook's panel, for the status bar's icon
function NewsScreen:checkWifiSwitch()
    AppScreen.checkWifiSwitch(self, function() return shown == self end)
end

--- Leaves for the PocketBook's home screen, the app still running behind. On a firmware that
--- can't do that, the app ends.
function NewsScreen:leave()
    if not AppScreen.goBehind() then NewsScreen.close() end
end

--- Shows the screen, unless it's shown already. Returns it.
function NewsScreen.open()
    if shown then return shown end
    shown = NewsScreen:new{}
    UIManager:show(shown, "ui")
    return shown
end

--- Closes the screen, the menu, the question and the light's box with it, the network's child stopped, the
--- state written and the photos freed: with nothing else shown, the app ends.
function NewsScreen.close()
    local screen = shown
    if not screen then return end
    shown = nil
    LightDrag.cancel()
    screen:closeMenu()
    screen:closeQuestion()
    screen.sync:close()
    screen:letGoTouch()
    screen:keepState()
    screen:freePhotos()
    AppScreen.stopNightWatch()
    UIManager:close(screen, "ui")
end

return NewsScreen
