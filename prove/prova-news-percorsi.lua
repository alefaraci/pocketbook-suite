-- PocKoBook: the News app's three paths (pockobook/newssync.lua) through the real screen
-- (pockobook/newsscreen.lua) and a real store of editions (pockobook/newsstore.lua) on a
-- folder of the Mac's, made beside the file os.tmpname() names and taken away at the end
-- (nothing of it is written in the repository). The network's child (newsnet.lua) and
-- KOReader's network manager are stand-ins (prove/finto-news.lua): the child's lines are
-- replayed as Task 12's reader gives them (tick dropped, every field a string), and a
-- download puts its folder together in the store as the child does (begin, the photos,
-- edizione.json last).
--
-- The header's menu (one at a time, under its icon; closed by a tap outside, Back, the app
-- behind, the close, a status line that comes, an edition that opens by itself; a line that only
-- changes not drawn over it) and its rows (the download at a tap; the refresh only once
-- confirmed in its question: Cancel, a tap outside, the app behind, a second tap and a path
-- running ask nothing more) and the empty screen's rows; the same
-- menu in an article, the line then over it, the article at
-- its page; the latest edition downloaded, its progress on the status line with
-- nothing composed or drawn again but the line; already the latest; a new edition asked, its
-- phases, nothing new; an error that stays until tapped; behind in the middle of a job and back
-- (followed again; with the network off, the line says so); a job the server no longer knows,
-- and one older than its 40 minutes; the automatic check (network off: nothing asked; a job
-- running: no second; an edition while an article is read: the page stays, the line, a tap
-- opens it at that article, which the new edition has too); one edition on the reader (the new
-- one kept beside the one open, that one whole until the new one opens, by itself or at a tap,
-- and then taken away; at the start the newest opens and alone stays, the only edition read
-- whole then; the one that comes read at its commit and once more as it opens, nothing else; a
-- download stopped halfway leaves the one open whole, and its folder goes at the sweep); commit
-- refused (not_renamed: the folder left; another: discarded); a network error while a job is
-- followed (the name kept, followed again); a path asked while another runs; the Wi-Fi
-- declined; a handler that raises; the timers gone behind and at the close; no settings file on
-- each path; every sentence word for word; no token and no host in anything shown or logged.
-- And: the latest already on the reader but not the edition open (opened, or offered if the
-- user moved); a job resumed by the return in front and by the timer, the user on the same page
-- or moved; an error's line not replaced by a path asked before the child's end; asked again
-- while the Wi-Fi connects (KOReader calls back only the first); behind while waiting for the
-- Wi-Fi (back within 5 minutes, connected or not; later; closed); the empty screen's two rows
-- (nothing under them); the settings read once a path starts, not at each line of the log. And:
-- a child busy that isn't the one of a job that has ended left alone (the path refused as
-- busy); behind between a job's last line and its child's end (that child stopped); the waiting
-- line tapped away while the Wi-Fi connects, then asked again (the first callback starts the
-- path asked last). And: the server's latest older than the reader's newest (said if the newest
-- is open, else it opens); a job saved at the start (its line there before the edition is
-- composed, composed once, at the state's page; not moved since, its edition opens by itself).
-- The server's last failure before a same: shown for the check and in place of "already the
-- latest" by hand, kept by a silent same, its time written when tapped (also while a check
-- runs: not shown again), replaced by an edition that comes, not over another line, not when
-- too old, too far ahead or not a name; a refresh's dropped; a refresh's own error, shown, not
-- shown again as the server's last failure. The line that a saved job will be followed goes
-- with the job forgotten after its 40 minutes (back in front, the timer), another line in its
-- place stays. And: the offer of the edition beside the one open, its place taken by another line
-- (nothing new, an error, the Wi-Fi's, each tapped away or gone by itself), there again, the line
-- alone drawn; an edition the screen can't open (openEdition returns false, or raises): said,
-- nothing taken away from the reader, not offered again until asked for, none on the empty screen;
-- the read marks of the one open kept while the new one is beside it; a path asked from the index:
-- a theme chosen or a column scrolled is moving (offered), nothing touched isn't (it opens); a
-- path asked in an article (download, refresh, its job followed again in front and by the timer,
-- the Wi-Fi off at the ask, the latest on the reader already): never opened by itself, the
-- article the new edition has and the one it hasn't, offered also once back on the front page or
-- in the index, behind and back there, until its tap.
-- And the articles saved from Safari, added: what the line says, each failed one once; the index
-- opened on them unless the user moved or reads (then at the line's tap); one being read that
-- leaves the collection kept with its pictures, its files taken away at the next start; their
-- theme and read marks kept by a new edition; with no edition, downloaded only.
-- From the repository's root:   luajit prove/prova-news-percorsi.lua

-- The stand-ins, and the folder of the Mac's: prove/finto-news.lua (the junction's trial builds
-- them the same way)
local F = dofile("prove/finto-news.lua")("news-percorsi")
local quote, ran, ROOT, cleanup, check = F.quote, F.ran, F.ROOT, F.cleanup, F.check
local scheduled, repainted, after, fire = F.scheduled, F.repainted, F.after, F.fire
local Theme, W = F.Theme, F.W
local logged, logLines, mode, saved, STATE, state = F.logged, F.logLines, F.mode, F.saved, F.STATE, F.state
local network, net = F.network, F.net
local NewsEdition, NewsClient, NewsScreen, NewsSync = F.NewsEdition, F.NewsClient, F.NewsScreen, F.NewsSync
local said, setStatus, TOKEN, settingsThere, HOSTILE = F.said, F.setStatus, F.TOKEN, F.settingsThere, F.HOSTILE

local function trial()
    local DIR = F.DIR
    local made, editionText, photosOf, jpeg, onReader, onDisk, download = F.made, F.editionText, F.photosOf, F.jpeg,
        F.onReader, F.onDisk, F.download
    local paint, tapAt, tapRect, tapStatus, status, lastRun, byHand, ours = F.paint, F.tapAt, F.tapRect,
        F.tapStatus, F.status, F.lastRun, F.byHand, F.ours
    local question, questions, answer = F.question, F.questions, F.answer
    local menu, menus, openMenu, pick = F.menu, F.menus, F.openMenu, F.pick
    -- The editions' folders on the reader, by name (downloads' folders and anything else left out)
    local function editionsOnDisk()
        local out = {}
        for _i, name in ipairs(onDisk()) do
            if NewsEdition.isId(name) then out[#out + 1] = name end
        end
        table.sort(out)
        return out
    end
    -- Whether the edition `id` on the reader reads, with each photo it names there as downloaded
    -- (the trial's own reading: `looking` while it reads)
    local looking = false
    local function wholeOnDisk(id)
        looking = true
        local store = require("pockobook/newsstore").new{ dir = DIR }
        local edition = store:load(id)
        looking = false
        if not edition then return false end
        for _id, article in pairs(edition.by_id) do
            if article.photo and store:photo(id, article.photo.file) ~= jpeg(article.photo.file) then return false end
        end
        return true
    end

    -- The Italian, word for word as the brief has it
    local S = {
        latest = "Scarico l'ultima edizione…",
        progress = "Scarico l'edizione delle 06:30: 12 di 31",
        same = "Hai già l'ultima edizione (06:30)",
        asking = "Chiedo al server una nuova edizione…",
        making = "Il server prepara l'edizione…",
        choose = "Il server prepara l'edizione: scelta delle notizie",
        write = "Il server prepara l'edizione: articolo 7 di 22",
        nothing = "Nessuna notizia nuova dall'ultima edizione",
        arrived = "Edizione delle 17:30 scaricata · tocca per aprirla",
        no_file = "Manca il file con l'indirizzo del server",
        later = "Il server prepara l'edizione: la seguo quando c'è la rete",
        wifi = "Aspetto il Wi-Fi…",
        no_wifi = "Il Wi-Fi è spento: accendilo e riprova",
        busy = "Sto già lavorando col server: aspetta che finisca",
        no_answer = "Il server non risponde: riprova più tardi",
        stopped = "Interrotto prima della fine: riprova",
        not_saved = "Non riesco a salvare l'edizione sul lettore",
        generic = NewsClient.sentence("failed"),
        job_error = "Il server ha raggiunto il limite dell'abbonamento di Claude",
    }

    local OLD, AT_0630, AT_1730 = "2026-12-15-0630", "2026-12-16-0630", "2026-12-16-1730"
    onReader(OLD, made(15, 6, 30))

    -- The header's menu: the download at the tap, the refresh once confirmed --------------------------
    settingsThere(true)
    network.connected = false
    local screen = NewsScreen.open()
    check(screen.edition and screen.edition.id == OLD and #net.runs == 0 and network.asked == 0,
        "open, the network off: the automatic check asks nothing")
    check(#after(NewsSync.EVERY) == 1, "the automatic check every 30 minutes, while in front")
    check(screen.menu_rect and screen.download_rect == nil and screen.refresh_rect == nil, "one icon: the menu's")
    -- The two paths of the screen's sync, counted
    local asked = { download = 0, refresh = 0 }
    for path in pairs(asked) do
        local real = screen.sync[path]
        screen.sync[path] = function(...)
            asked[path] = asked[path] + 1
            return real(...)
        end
    end
    -- The menu: its three rows, under its icon, and nothing asked yet
    local m = openMenu(screen)
    check(menus() == 1 and asked.download == 0 and asked.refresh == 0 and questions() == 0, "the menu open, nothing asked")
    local Icons = require("pockobook/icons")
    for i, row in ipairs{ { "Sincronizza edizione", "rss_archive" }, { "Aggiorna notizie", "rss_update_all" },
                          { "Aggiungi articolo", "rss_read_last" } } do
        local c = m.choices[i]
        check(c and c.text == row[1] and c.icon == row[2] and not c.checked, "the menu's row " .. i .. ": "
            .. tostring(c and c.text) .. ", " .. tostring(c and c.icon))
    end
    check(#m.choices == 3 and m.plain and Icons.NEWS.menu == "rss_settings", "three rows, plain")
    local icon = screen.menu_rect
    check(m.popup.x + m.popup.w == icon.x + icon.w and m.popup.y >= icon.y and m.popup.y <= icon.y + icon.h,
        "under its icon, their right edges together")
    local function menuIcon()
        paint(screen, "the page, the menu's icon")
        for _i, call in ipairs(F.Fake.calls) do
            if call.kind == "icon" and call.name == "rss_settings" then return call.circled and "circled" or "plain" end
        end
    end
    check(menuIcon() == "circled", "the menu open: its icon inverted in a circle")
    paint(m, "the menu")
    -- Never two: the icon tapped again, and twice before the first opens
    tapRect(screen, screen.menu_rect)
    fire(screen.press_delay)
    check(menus() == 1 and menu() == m, "a second tap: still one menu, the same")
    -- A tap outside, and Back: closed, nothing asked
    tapAt(m, m.popup.x - 30, m.popup.y + 200)
    check(menus() == 0 and menuIcon() == "plain", "a tap outside: the menu closed, its icon as it was")
    tapRect(screen, screen.menu_rect)
    tapRect(screen, screen.menu_rect)
    fire(screen.press_delay)
    check(menus() == 1, "two taps at once: one menu")
    menu():onCancel()
    check(menus() == 0 and menuIcon() == "plain", "Back: the menu closed")
    -- Behind: closed, and not there at the return; a row or the icon pressed just before: nothing
    m = openMenu(screen)
    tapRect(m, m:itemRect(1))
    screen:onSuspend()
    fire(F.PRESSED)
    check(menus() == 0 and asked.download == 0, "behind with a row pressed: the menu closed, nothing asked")
    screen:onResume()
    check(menus() == 0, "back in front: no menu")
    tapRect(screen, screen.menu_rect)
    screen:onSuspend()
    fire(screen.press_delay)
    check(menus() == 0, "the icon pressed, then behind: no menu")
    screen:onResume()
    openMenu(screen)
    pick(1)
    check(menus() == 0 and asked.download == 1 and asked.refresh == 0 and questions() == 0,
        "the download's row: download, once, no question")
    check(network.asked == 1, "the Wi-Fi asked for")
    -- Refresh: a question first, nothing asked of the server
    openMenu(screen)
    pick(2)
    local q = question()
    check(q and questions() == 1 and menus() == 0 and asked.refresh == 0, "the refresh's row: a question, nothing asked")
    check(q.text == "Chiedo al server un'edizione nuova?", "its words: " .. tostring(q.text))
    -- (Cancel: KOReader's own Italian has it, Annulla; the stand-in's has only the plugin's)
    check(q.no_text == "Cancel" and q.yes_text == "Aggiorna", "Annulla and Aggiorna: " .. tostring(q.no_text) .. ", "
        .. tostring(q.yes_text))
    paint(screen, "the front page under the question")
    screen:askRefresh()
    check(questions() == 1 and asked.refresh == 0, "asked again: still one question")
    tapRect(screen, screen.menu_rect)
    fire(screen.press_delay)
    check(menus() == 0, "no menu over the question")
    answer(1)
    check(questions() == 0 and asked.refresh == 0, "Cancel: the question closed, nothing asked")
    -- A tap outside its box: Cancel
    openMenu(screen)
    pick(2)
    q = question()
    tapAt(q, q.dialog.x + q.dialog.w / 2, q.dialog.y - 20)
    check(questions() == 0 and asked.refresh == 0, "a tap outside: the question closed, nothing asked")
    -- Behind: closed, nothing asked, and not there at the return
    openMenu(screen)
    pick(2)
    check(questions() == 1, "the question again")
    screen:onSuspend()
    check(questions() == 0 and asked.refresh == 0, "behind: the question closed, nothing asked")
    screen:onResume()
    check(questions() == 0 and asked.refresh == 0, "back in front: no question")
    -- Refresh pressed, the app behind before it is taken: nothing
    openMenu(screen)
    pick(2)
    q = question()
    local yes = q.buttons.cells[2].rel
    tapAt(q, q.dialog.x + yes.x + yes.w / 2, q.dialog.y + yes.y + yes.h / 2)
    screen:onSuspend()
    fire(q.press_delay)
    check(questions() == 0 and asked.refresh == 0, "Refresh pressed, then behind: nothing asked")
    screen:onResume()
    -- Refresh: asked, once
    openMenu(screen)
    pick(2)
    answer(2)
    check(questions() == 0 and asked.refresh == 1 and asked.download == 1, "Refresh: refresh, once")
    check(#net.runs == 0, "the network off: nothing run")
    -- In an article the same: the download at the tap, the refresh once confirmed; the line
    -- comes there, the article at the page holding the same line
    if status(screen) then tapStatus(screen) end
    local NewsArticle = require("pockobook/newsarticle")
    local read_id = screen.page.blocks[1].article
    for _i, path in ipairs{ "download", "refresh" } do
        check(screen:show{ kind = "article", id = read_id, n = 99 }, "an article, its last page")
        local n, pages = screen.view.n, #screen.article.pages
        local mark = NewsArticle.anchor(screen.article, n)
        local before = asked[path]
        openMenu(screen)
        check(screen.view.n == n, "in an article: the menu, the page not turned")
        pick(path == "refresh" and 2 or 1)
        if path == "refresh" then
            check(questions() == 1 and asked.refresh == before and screen.view.n == n, "in an article: the question first")
            answer(2)
        end
        check(asked[path] == before + 1 and status(screen), "in an article: " .. path .. ", the line: " .. tostring(status(screen)))
        check(screen.view.kind == "article" and screen.view.id == read_id
            and screen.view.n == NewsArticle.pageWith(screen.article, mark), "in an article: at its page, " .. n .. " of " .. pages)
        check(F.has(paint(screen, "an article under the line"), status(screen)), "in an article: the line drawn")
        tapStatus(screen)
        check(screen.view.kind == "article" and status(screen) == nil, "in an article: the line tapped away")
    end
    -- In the index too; the app closed with the menu open: gone with it
    tapRect(screen, screen.index_rect)
    openMenu(screen)
    check(screen.view.kind == "index", "in the index: the menu")
    NewsScreen.close()
    check(menus() == 0, "closed: no menu left")
    -- (the Wi-Fi's asks and the callbacks kept of this part let go: the next counts from none)
    network.asked, network.pending = 0, {}
    print("header: ok")

    -- Download the latest -------------------------------------------------------------------------------
    network.connected = true
    screen = NewsScreen.open()
    check(#net.runs == 1 and lastRun().kind == "check" and lastRun().have == OLD, "open, connected: the automatic check")
    check(lastRun().config and lastRun().config.token == TOKEN, "the settings handed to the job")
    net.say("same", OLD)
    net.finish(true)
    check(status(screen) == nil, "the check: already the latest, nothing said")
    paint(screen, "page 1")
    byHand(screen, "download")
    check(network.asked == 1, "the Wi-Fi asked for through runWhenConnected")
    check(lastRun().kind == "fetch" and lastRun().id == "latest" and lastRun().have == OLD, "fetch latest, the newest I have")
    check(status(screen) == S.latest, "the line: " .. tostring(status(screen)))
    local box_y, reflowed, whole_before = screen.front_box.y, F.reflows, F.whole
    local text = editionText(AT_0630, made(16, 6, 30))
    local tmp = net.current.task.store:begin(AT_0630)
    for _i, file in ipairs(photosOf(text)) do net.current.task.store:put(tmp, file, jpeg(file)) end
    net.current.task.store:put(tmp, "edizione.json", text)
    net.say("progress", 0, 31)
    check(status(screen) == "Scarico l'ultima edizione: 0 di 31", "a progress before the edition is said: "
        .. tostring(status(screen)))
    net.say("downloading", AT_0630, made(16, 6, 30))
    check(status(screen) == "Scarico l'edizione delle 06:30…", "the edition said, its hour from made: "
        .. tostring(status(screen)))
    local reads = F.config_reads
    local drawn = #repainted
    for i = 1, 31 do
        net.say("tick")
        net.say("progress", i, 31)
        if i == 12 then
            check(status(screen) == S.progress, "the line at 12: " .. tostring(status(screen)))
            net.say("progress", 12, 31)
            check(#repainted == drawn + 12, "the same text again: not drawn again")
            local paints = repainted[#repainted]
            for _j, call in ipairs(paints) do
                local r = screen.status_rect
                check(call.y >= r.y and call.y + call.h <= r.y + r.h + Theme.line, "only the line painted")
            end
        end
        net.say("photo_missing", "6ede8938e054.jpg", HOSTILE)
    end
    check(#repainted == drawn + 31, "the line alone drawn, once a change: " .. (#repainted - drawn))
    check(F.reflows == reflowed and F.whole == whole_before and screen.front_box.y == box_y, "nothing composed, the page not drawn again")
    check(#logLines("6ede8938e054.jpg") == 31, "a photo left out: in the log")
    check(F.config_reads == reads, "the settings not read again for the log's lines: " .. (F.config_reads - reads))
    net.say("fetched", AT_0630)
    net.finish(true)
    check(screen.edition.id == AT_0630 and screen.view.kind == "front", "the new edition's first page opens: "
        .. screen.edition.id)
    check(status(screen) == nil and screen.status_rect == nil, "the line gone with it")
    check(screen.ids[1] == AT_0630 and #screen.ids == 1 and mode(DIR .. "/" .. OLD) == nil,
        "opened, the one before taken away: one edition on the reader")
    check(mode(DIR .. "/" .. AT_0630) == "directory" and mode(DIR .. "/" .. AT_0630 .. ".parziale") == nil, "committed")
    -- Already the latest
    byHand(screen, "download")
    check(lastRun().have == AT_0630, "the newest I have, now the new one")
    net.say("same", AT_0630)
    net.finish(true)
    check(status(screen) == S.same, "already the latest: " .. tostring(status(screen)))
    tapStatus(screen)
    check(status(screen) == nil, "a tap: the line goes")
    print("download: ok")

    -- Refresh now: phases, then the edition; nothing new -------------------------------------------------
    local NAME = ("ab12"):rep(8)
    byHand(screen, "refresh")
    check(lastRun().kind == "refresh" and lastRun().name == nil and lastRun().have == AT_0630, "refresh, a new job")
    check(status(screen) == S.asking, "asking: " .. tostring(status(screen)))
    net.say("job", NAME)
    check(state("job") == NAME and type(state("job_at")) == "number", "the job's name in the state")
    net.say("phase", "queued", "|")
    check(status(screen) == S.making, "queued: " .. tostring(status(screen)))
    net.say("phase", "choose", "0|1")
    check(status(screen) == S.choose, "choose: " .. tostring(status(screen)))
    net.say("tick")
    net.say("phase", "write", "7|22")
    check(status(screen) == S.write, "write: " .. tostring(status(screen)))
    net.say("phase", "\"casa.example\" ‹…›", "x|y")
    check(status(screen) == S.making, "a phase not known: the server's words not shown: " .. tostring(status(screen)))
    -- Reading meanwhile: an article open, the page doesn't change when the edition comes
    local block = screen.page.blocks[1]
    screen:openArticle(block.article)
    local article_view = { kind = screen.view.kind, id = screen.view.id, n = screen.view.n }
    download(AT_1730, made(16, 17, 30))
    check(screen.edition.id == AT_0630 and screen.view.kind == "article" and screen.view.id == article_view.id,
        "read meanwhile: the page stays")
    check(status(screen) == S.arrived, "the line: " .. tostring(status(screen)))
    check(state("job") == nil and state("job_at") == nil, "the job's name gone from the state")
    -- Two editions on the reader until the new one opens: the one open whole, with its photos
    check(table.concat(editionsOnDisk(), " ") == AT_0630 .. " " .. AT_1730, "two editions: "
        .. table.concat(editionsOnDisk(), " "))
    check(wholeOnDisk(AT_0630), "the one open whole, with all its photos")
    paint(screen, "an article under the line")
    tapStatus(screen)
    check(screen.edition.id == AT_1730 and status(screen) == nil, "the tap opens the new edition, the line gone")
    check(screen.view.kind == "article" and screen.view.id == article_view.id and screen.view.n == article_view.n,
        "the article read is in it: it stays open, at its page")
    check(table.concat(editionsOnDisk(), " ") == AT_1730, "opened: the one before taken away, "
        .. table.concat(editionsOnDisk(), " "))
    screen:back()
    check(screen.view.kind == "front", "‹: the new edition's front page")
    -- Nothing new
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    check(status(screen) == S.nothing and state("job") == nil, "nothing new: " .. tostring(status(screen)))
    tapStatus(screen)
    -- The job's error
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("job_error", "claude_limit", HOSTILE)
    net.finish(true)
    check(status(screen) == S.job_error and state("job") == nil, "a job's error: " .. tostring(status(screen)))
    tapStatus(screen)
    print("refresh: ok")

    -- The latest already on the reader, but an older edition open (as when an edition came and
    -- wasn't opened yet: the one open is then on the reader too) ---------------------------------
    -- The automatic check: nothing said, nothing opened
    onReader(AT_0630, made(16, 6, 30))
    screen:openEdition(AT_0630)
    fire(NewsSync.EVERY)
    check(lastRun().kind == "check" and lastRun().have == AT_1730, "the check, the newest I have")
    net.say("same", AT_1730)
    net.finish(true)
    check(status(screen) == nil and screen.edition.id == AT_0630, "the check: nothing said, the page stays")
    -- By hand, the user still there: it opens
    byHand(screen, "download")
    net.say("same", AT_1730)
    net.finish(true)
    check(screen.edition.id == AT_1730 and screen.view.kind == "front" and status(screen) == nil,
        "the latest asked for, not moved: it opens: " .. screen.edition.id .. " " .. tostring(status(screen)))
    check(table.concat(editionsOnDisk(), " ") == AT_1730, "opened: the older one taken away")
    -- By hand, the user moved: offered
    onReader(AT_0630, made(16, 6, 30))
    screen:openEdition(AT_0630)
    byHand(screen, "download")
    screen:openArticle(screen.page.blocks[1].article)
    net.say("same", AT_1730)
    net.finish(true)
    check(screen.edition.id == AT_0630 and screen.view.kind == "article", "moved: the page stays")
    check(status(screen) == S.arrived, "the line offers it: " .. tostring(status(screen)))
    tapStatus(screen)
    check(screen.edition.id == AT_1730 and screen.view.kind == "article" and status(screen) == nil,
        "the tap opens it, at the article read")
    check(table.concat(editionsOnDisk(), " ") == AT_1730, "one edition left")
    screen:back()
    -- The latest open: said
    byHand(screen, "download")
    net.say("same", AT_1730)
    net.finish(true)
    check(status(screen) == "Hai già l'ultima edizione (17:30)", "the latest open: " .. tostring(status(screen)))
    tapStatus(screen)
    -- The server's latest older than the reader's newest (both on the reader): the reader's
    -- newest is the latest, said if it is open, else opened
    byHand(screen, "download")
    net.say("same", AT_0630)
    net.finish(true)
    check(screen.edition.id == AT_1730 and status(screen) == "Hai già l'ultima edizione (17:30)",
        "the server's older: the newest open, said: " .. screen.edition.id .. " " .. tostring(status(screen)))
    tapStatus(screen)
    onReader(AT_0630, made(16, 6, 30))
    screen:openEdition(AT_0630)
    byHand(screen, "download")
    net.say("same", AT_0630)
    net.finish(true)
    check(screen.edition.id == AT_1730 and screen.view.kind == "front" and status(screen) == nil,
        "the server's older, another open: the reader's newest opens: " .. screen.edition.id)
    check(table.concat(editionsOnDisk(), " ") == AT_1730, "and the older one goes")
    print("same: ok")

    -- An error stays until tapped; the automatic check doesn't replace it ---------------------------------
    byHand(screen, "download")
    net.say("error", "no_answer", HOSTILE)
    net.finish(true)
    check(status(screen) == S.no_answer, "the error: " .. tostring(status(screen)))
    local runs, asked = #net.runs, network.asked
    fire(NewsSync.EVERY)
    check(#net.runs == runs and status(screen) == S.no_answer, "the automatic check waits for the tap")
    check(#after(NewsSync.EVERY) == 1, "and comes again later")
    screen:onSuspend()
    screen:onResume()
    check(#net.runs == runs and status(screen) == S.no_answer, "back in front: the check waits for the tap too")
    tapAt(screen, W / 2, screen.header.y + 5)
    check(status(screen) == S.no_answer, "a tap elsewhere: it stays")
    tapStatus(screen)
    check(status(screen) == nil, "tapped: gone")
    fire(NewsSync.EVERY)
    check(#net.runs == runs + 1 and lastRun().kind == "check", "then the automatic check")
    net.say("quiet", "no_answer", HOSTILE)
    net.finish(true)
    check(status(screen) == nil, "the check failing: nothing said")
    check(#logLines("no_answer") >= 1, "in the log")
    -- Asked again after the error's line, before the child's end: the path starts, not refused
    byHand(screen, "download")
    net.say("error", "no_answer", HOSTILE)
    check(status(screen) == S.no_answer and net.busy(), "the error's line, the child not ended yet")
    local stopped = net.stops
    byHand(screen, "download")
    check(status(screen) == S.latest and lastRun().kind == "fetch" and net.stops == stopped + 1,
        "a path asked then: started, the child that had said its last line stopped: " .. tostring(status(screen)))
    net.say("same", AT_1730)
    net.finish(true)
    tapStatus(screen)
    print("error: ok")

    -- A server's error and a reason not known: their sentences ------------------------------------------
    byHand(screen, "download")
    net.say("error", "server_error", "503")
    net.finish(true)
    check(status(screen) == "Errore del server (503): riprova più tardi", "the code shown: " .. tostring(status(screen)))
    tapStatus(screen)
    byHand(screen, "download")
    net.say("error", "server_error", "casa.example")
    net.finish(true)
    check(status(screen) == "Errore del server: riprova più tardi", "no code, nothing in brackets")
    tapStatus(screen)
    -- The child gone without its last line
    byHand(screen, "download")
    net.say("progress", 1, 3)
    net.finish(false)
    check(status(screen) == S.stopped, "stopped: " .. tostring(status(screen)))
    tapStatus(screen)
    print("sentences: ok")

    -- Behind in the middle of a refresh, and back -------------------------------------------------------
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("phase", "write", "7|22")
    local stops = net.stops
    screen:onSuspend()
    check(net.stops == stops + 1 and not net.busy(), "behind: the child stopped")
    check(#after(NewsSync.EVERY) == 0, "behind: no timer")
    check(state("job") == NAME, "the job's name kept")
    check(status(screen) == S.write, "its line kept, for the way back")
    reflowed = F.reflows
    screen:onResume()
    check(lastRun().kind == "refresh" and lastRun().name == NAME, "back: the saved job followed again")
    check(F.reflows == reflowed, "the line kept: no flicker")
    check(#after(NewsSync.EVERY) == 1, "in front: the timer again")
    net.say("phase", "layout", "3|22")
    net.say("nothing")
    net.finish(true)
    check(state("job") == nil, "then ended")
    tapStatus(screen)
    -- Behind with the network off: the line says it will follow it
    byHand(screen, "refresh")
    net.say("job", NAME)
    screen:onSuspend()
    network.connected = false
    runs, asked = #net.runs, network.asked
    screen:onResume()
    check(#net.runs == runs and network.asked == asked, "the network off: nothing asked")
    check(status(screen) == S.later, "the line: " .. tostring(status(screen)))
    -- Its tap: followed by hand, the Wi-Fi asked for
    network.connected = true
    asked = network.asked
    tapStatus(screen)
    check(network.asked == asked + 1 and lastRun().kind == "refresh" and lastRun().name == NAME, "a tap follows it")
    -- The server no longer knows it: its latest (the child's), the state cleaned
    download("2026-12-16-1800", made(16, 18, 0))
    check(state("job") == nil, "the state cleaned")
    check(status(screen) == nil and screen.edition.id == "2026-12-16-1800", "asked by hand, nothing moved: it opens")
    -- A job older than its 40 minutes, saved: forgotten, the return in front as without one
    -- (the automatic check, nothing said)
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time() - 41 * 60)
    screen:onSuspend()
    screen:onResume()
    check(lastRun().kind == "check" and status(screen) == nil, "a job too old, back in front: the automatic check")
    check(state("job") == nil and state("job_at") == nil, "the state cleaned")
    net.say("same", "2026-12-16-1800")
    net.finish(true)
    check(status(screen) == nil, "nothing said")
    -- The same with the network off: no line that it will follow it
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time() - 41 * 60)
    screen:onSuspend()
    network.connected = false
    screen:onResume()
    check(status(screen) == nil and state("job") == nil, "a job too old, the network off: nothing said, forgotten")
    network.connected = true
    -- And by the timer
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time() - 41 * 60)
    fire(NewsSync.EVERY)
    check(lastRun().kind == "check" and status(screen) == nil and state("job") == nil,
        "a job too old, the timer: forgotten, the automatic check")
    net.say("same", "2026-12-16-1800")
    net.finish(true)
    -- Refresh now with one saved: not followed, the latest
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time() - 41 * 60)
    byHand(screen, "refresh")
    check(lastRun().kind == "fetch" and lastRun().id == "latest", "a job too old, refresh now: the latest edition")
    check(state("job") == nil and state("job_at") == nil, "the state cleaned")
    net.say("same", "2026-12-16-1800")
    net.finish(true)
    tapStatus(screen)
    -- The line that it will follow the job, shown, then the job too old: the line goes with it
    -- (back in front, or the timer), and nothing is asked; another line in its place stays
    local function laterLine()
        screen.store:set("job", NAME)
        screen.store:set("job_at", os.time())
        screen:onSuspend()
        network.connected = false
        screen:onResume()
        check(status(screen) == S.later, "the line that it will follow it: " .. tostring(status(screen)))
        screen.store:set("job_at", os.time() - 41 * 60)
    end
    laterLine()
    screen:onSuspend()
    runs, asked = #net.runs, network.asked
    screen:onResume()
    check(status(screen) == nil and state("job") == nil and #net.runs == runs and network.asked == asked,
        "back after its 40 minutes: the line gone with the job, nothing asked: " .. tostring(status(screen)))
    laterLine()
    runs, asked = #net.runs, network.asked
    fire(NewsSync.EVERY)
    check(status(screen) == nil and state("job") == nil and #net.runs == runs and network.asked == asked,
        "the timer after its 40 minutes: the line gone with the job: " .. tostring(status(screen)))
    laterLine()
    screen:setStatus("Un'altra riga")
    fire(NewsSync.EVERY)
    check(status(screen) == "Un'altra riga" and state("job") == nil, "another line in its place: it stays")
    screen:clearStatus()
    network.connected = true
    -- A network error while a job is followed: the name kept, the next refresh follows it
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("phase", "choose", "0|1")
    net.say("error", "no_answer", HOSTILE)
    net.finish(true)
    check(state("job") == NAME and status(screen) == S.no_answer, "the name kept, the sentence shown")
    byHand(screen, "refresh")
    check(lastRun().kind == "refresh" and lastRun().name == NAME, "the next refresh follows it")
    net.say("error", "bad_token", "401")
    net.finish(true)
    check(state("job") == nil, "an error not the network's: the name gone")
    tapStatus(screen)
    print("behind: ok")

    -- A job resumed: by the return in front, and by the timer; the user there, or moved --------------
    local function resumed(how, moved, id, when)
        byHand(screen, "refresh")
        net.say("job", NAME)
        net.say("phase", "write", "7|22")
        screen:onSuspend()
        if how == "front" then
            screen:onResume()
        else
            network.connected = false
            screen:onResume()
            check(status(screen) == S.later, how .. ": the line says it will follow it")
            network.connected = true
            fire(NewsSync.EVERY)
        end
        check(lastRun().kind == "refresh" and lastRun().name == NAME, how .. ": the saved job followed again")
        if moved then screen:openArticle(screen.page.blocks[1].article) end
        local was = screen.edition.id
        download(id, when)
        if moved then
            check(screen.edition.id == was and screen.view.kind == "article", how .. ", moved: the page stays")
            check(status(screen) and status(screen):find("scaricata · tocca per aprirla", 1, true), how .. ", moved: the line")
            tapStatus(screen)
            check(screen.edition.id == id and screen.view.kind == "article" and status(screen) == nil,
                how .. ", moved: the tap opens it, at the article read")
            screen:back()
        end
        check(screen.edition.id == id and screen.view.kind == "front" and status(screen) == nil,
            how .. (moved and ", moved: then its front page" or ", there: it opens by itself"))
        check(table.concat(editionsOnDisk(), " ") == id, how .. ": one edition left")
    end
    resumed("front", false, "2026-12-16-1900", made(16, 19, 0))
    resumed("front", true, "2026-12-16-1915", made(16, 19, 15))
    resumed("timer", false, "2026-12-16-1930", made(16, 19, 30))
    resumed("timer", true, "2026-12-16-1945", made(16, 19, 45))
    -- A job of the server's saved at the start: its line there before the edition is composed,
    -- which is composed once (the state's page an older app wrote: the front page); the user not
    -- moved since, its edition opens
    NewsScreen.close()
    saved[STATE].job, saved[STATE].job_at, saved[STATE].page = NAME, os.time(), 2
    local NewsLayout = require("pockobook/newslayout")
    local layoutCompose, composed = NewsLayout.compose, 0
    NewsLayout.compose = function(...)
        composed = composed + 1
        return layoutCompose(...)
    end
    screen = NewsScreen.open()
    NewsLayout.compose = layoutCompose
    check(lastRun().kind == "refresh" and lastRun().name == NAME and status(screen) == S.making,
        "the start: the saved job followed, its line: " .. tostring(status(screen)))
    check(composed == 1 and screen.view.kind == "front", "the edition composed once, under the line, its front page: "
        .. composed .. " times")
    paint(screen, "the start under the job's line")
    download("2026-12-16-1950", made(16, 19, 50))
    check(screen.edition.id == "2026-12-16-1950" and screen.view.kind == "front" and status(screen) == nil,
        "not moved since the start: it opens by itself")
    local LATEST = "2026-12-16-1950"
    print("resumed: ok")

    -- The automatic check ----------------------------------------------------------------------------
    network.connected = false
    runs, asked = #net.runs, network.asked
    fire(NewsSync.EVERY)
    screen:onSuspend()
    screen:onResume()
    check(#net.runs == runs and network.asked == asked, "the network off: no call, the Wi-Fi never asked for")
    network.connected = true
    byHand(screen, "download")
    runs = #net.runs
    fire(NewsSync.EVERY)
    check(#net.runs == runs, "a job running: no second call")
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    -- A path asked while another runs: refused, said, the job's line back at its next line
    byHand(screen, "download")
    runs = #net.runs
    openMenu(screen)
    pick(2)
    check(questions() == 0, "a path running: no question, the refresh refused at once")
    check(#net.runs == runs and status(screen) == S.busy, "refused: " .. tostring(status(screen)))
    tapStatus(screen)
    check(status(screen) == S.latest, "a tap: the job's line back")
    byHand(screen, "refresh")
    net.say("progress", 2, 9)
    check(status(screen):find("2 di 9", 1, true), "the next line replaces it: " .. tostring(status(screen)))
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    -- The automatic check running, a path asked by hand: the check gives way
    fire(NewsSync.EVERY)
    check(lastRun().kind == "check", "the check runs")
    stops = net.stops
    byHand(screen, "download")
    check(net.stops == stops + 1 and lastRun().kind == "fetch", "it gives way to the path asked by hand")
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    -- A child busy that isn't the one of a job that has said its last line: left alone, the
    -- path refused as busy
    net.run({ kind = "another" }, function() end, function() end)
    stops = net.stops
    byHand(screen, "download")
    check(net.stops == stops and net.busy() and net.current.task.kind == "another" and status(screen) == S.busy,
        "another child: left, the path refused: " .. tostring(status(screen)))
    net.finish(true)
    tapStatus(screen)
    -- Behind between a job's last line and its child's end: that child stopped all the same
    byHand(screen, "download")
    net.say("same", LATEST)
    check(net.busy(), "the last line said, the child not ended yet")
    stops = net.stops
    screen:onSuspend()
    check(net.stops == stops + 1 and not net.busy(), "behind: that child stopped too")
    screen:onResume()
    check(lastRun().kind == "check", "back: the automatic check")
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    print("check: ok")

    -- The server's last failure, said before same ------------------------------------------------------
    -- (the reader's clock at 23:00 of the newest's day)
    F.ahead = 0
    F.ahead = made(16, 23, 0) - os.time()
    local AFTER = made(16, 21, 0) -- later than the newest's made (19:50)
    fire(NewsSync.EVERY)
    check(lastRun().kind == "check" and status(screen) == nil, "the automatic check, nothing on the line")
    net.say("failure", "claude_limit", AFTER)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == S.job_error, "the check: the failure's sentence: " .. tostring(status(screen)))
    paint(screen, "the failure's line")
    -- It holds nothing back, and a silent same leaves it
    fire(NewsSync.EVERY)
    check(lastRun().kind == "check", "the timer's check runs under it")
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == S.job_error, "a same without a failure: the line stays")
    -- Tapped while a check runs: gone, its time in the state; that check's same with it: nothing
    fire(NewsSync.EVERY)
    tapStatus(screen)
    check(status(screen) == nil and state("failure_at") == AFTER, "tapped: gone, its time kept")
    net.say("failure", "claude_limit", AFTER)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == nil, "the one tapped away: not shown again")
    -- A later one, asked by hand with the latest open: in place of «Hai già l'ultima edizione»
    byHand(screen, "download")
    check(lastRun().kind == "fetch" and lastRun().id == "latest", "the latest by hand")
    net.say("failure", "no_items", AFTER + 60)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == NewsClient.sentence("job", "no_items") and status(screen) ~= S.same,
        "by hand: the failure in place of already the latest: " .. tostring(status(screen)))
    -- An edition that comes takes its place
    fire(NewsSync.EVERY)
    download("2026-12-16-1955", made(16, 19, 55))
    check(status(screen) == "Edizione delle 19:55 scaricata · tocca per aprirla", "an edition comes: its line: "
        .. tostring(status(screen)))
    tapStatus(screen)
    LATEST = "2026-12-16-1955"
    -- Over another line, the check's failure isn't shown: that line stays
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    fire(NewsSync.EVERY)
    net.say("failure", "claude_limit", AFTER + 120)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == S.nothing, "the check over another line: that line stays: " .. tostring(status(screen)))
    tapStatus(screen)
    -- Older than the newest's made, more than a day ahead, a name not of the server's, a time
    -- that isn't one: nothing
    for _i, bad in ipairs{ { "claude_limit", made(16, 19, 52) }, { "claude_limit", made(18, 0, 0) },
                           { "Claude Limit", AFTER + 180 }, { ("x"):rep(41), AFTER + 180 }, { "", AFTER + 180 },
                           { "claude_limit", "21:00" }, { "claude_limit", "" }, { "claude_limit", "-5" },
                           { "claude_limit", "12345678901" } } do
        fire(NewsSync.EVERY)
        net.say("failure", bad[1], bad[2])
        net.say("same", LATEST)
        net.finish(true)
        check(status(screen) == nil, "a failure not to show: " .. bad[1] .. " " .. tostring(bad[2]) .. ": "
            .. tostring(status(screen)))
    end
    -- A refresh never says it: dropped, its own end as ever
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("failure", "claude_limit", AFTER + 240)
    net.say("nothing")
    net.finish(true)
    check(status(screen) == S.nothing and #logLines("can't say, dropped: failure") >= 1, "a refresh: dropped")
    tapStatus(screen)
    -- A refresh that failed, said as job_error: the server keeps it as its last failure, a few
    -- seconds earlier; the check doesn't say it again. One later is said
    local before_error = os.time()
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("job_error", "claude_auth", HOSTILE)
    net.finish(true)
    check(status(screen) == NewsClient.sentence("job", "claude_auth") and type(state("failure_at")) == "number"
        and state("failure_at") >= before_error, "the job's error: its time kept: " .. tostring(state("failure_at")))
    tapStatus(screen)
    fire(NewsSync.EVERY)
    net.say("failure", "claude_auth", before_error - 5)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == nil, "the same failure from the server: not said twice: " .. tostring(status(screen)))
    fire(NewsSync.EVERY)
    net.say("failure", "claude_limit", os.time() + 60)
    net.say("same", LATEST)
    net.finish(true)
    check(status(screen) == S.job_error, "a later failure: said: " .. tostring(status(screen)))
    tapStatus(screen)
    -- A kept time later than the clock (a failure tapped away): not moved back
    local kept_at = state("failure_at")
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("job_error", "claude_auth", HOSTILE)
    net.finish(true)
    check(state("failure_at") == kept_at, "a later time kept stays")
    tapStatus(screen)
    F.ahead = 0
    print("failure: ok")

    -- Commit refused ---------------------------------------------------------------------------------
    local ID = "2026-12-17-0630"
    byHand(screen, "download")
    F.rename_fails = true
    download(ID, made(17, 6, 30))
    F.rename_fails = false
    check(status(screen) == S.not_saved, "not_renamed: " .. tostring(status(screen)))
    check(mode(DIR .. "/" .. ID .. ".parziale") == "directory", "not_renamed: the folder left for sweep")
    check(screen.edition.id == LATEST, "nothing opened")
    tapStatus(screen)
    local ID2 = "2026-12-17-1800"
    byHand(screen, "download")
    local files = photosOf(editionText(ID2, made(17, 18, 0)))
    download(ID2, made(17, 18, 0), { without = files[1] })
    check(status(screen) == NewsClient.sentence("no_photo"), "another refusal: its sentence: " .. tostring(status(screen)))
    check(mode(DIR .. "/" .. ID2 .. ".parziale") == nil and mode(DIR .. "/" .. ID2) == nil, "and the download discarded")
    tapStatus(screen)
    print("commit: ok")

    -- The Wi-Fi declined -----------------------------------------------------------------------------
    network.connected = false
    network.pending = {}
    runs = #net.runs
    byHand(screen, "download")
    check(#net.runs == runs and #network.pending == 1 and status(screen) == S.wifi, "waiting for the Wi-Fi: " .. tostring(status(screen)))
    check(#after(NewsSync.WIFI_WAIT) == 1, "for a while")
    fire(NewsSync.WIFI_WAIT)
    check(status(screen) == S.no_wifi, "declined: " .. tostring(status(screen)))
    network.pending[1]()
    check(#net.runs == runs, "a callback after: nothing started")
    tapStatus(screen)
    -- Asked again while the Wi-Fi connects: KOReader calls back only the first; it starts the
    -- path asked last
    network.pending, network.connecting = {}, false
    byHand(screen, "download")
    network.connecting = true
    byHand(screen, "refresh")
    check(#network.pending == 1 and #after(NewsSync.WIFI_WAIT) == 1 and status(screen) == S.wifi,
        "asked again while connecting: one wait")
    network.connected, network.connecting = true, false
    network.pending[1]()
    check(#net.runs == runs + 1 and lastRun().kind == "refresh" and #after(NewsSync.WIFI_WAIT) == 0,
        "the first callback starts the path asked last: " .. lastRun().kind)
    check(status(screen) == S.asking, "its line: " .. tostring(status(screen)))
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    tapStatus(screen)
    -- The waiting line tapped away while the Wi-Fi connects, then asked again before it is up
    -- (KOReader forfeits that ask): the first callback starts the path asked last, and no
    -- «Wi-Fi spento» comes
    network.connected, network.pending, network.connecting = false, {}, false
    runs = #net.runs
    byHand(screen, "download")
    network.connecting = true
    tapStatus(screen)
    check(status(screen) == nil and #after(NewsSync.WIFI_WAIT) == 0, "the waiting line tapped away")
    byHand(screen, "refresh")
    check(#network.pending == 1 and #after(NewsSync.WIFI_WAIT) == 1 and status(screen) == S.wifi,
        "asked again while connecting: waiting, its ask forfeit")
    network.connected, network.connecting = true, false
    network.pending[1]()
    check(#net.runs == runs + 1 and lastRun().kind == "refresh" and #after(NewsSync.WIFI_WAIT) == 0,
        "the first callback starts the path asked last: " .. lastRun().kind)
    check(status(screen) == S.asking, "its line, not the Wi-Fi's: " .. tostring(status(screen)))
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    tapStatus(screen)
    -- The first prompt declined, asked again: the second callback starts it, the first nothing
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    byHand(screen, "download")
    check(#network.pending == 2 and #after(NewsSync.WIFI_WAIT) == 1, "declined, asked again: one wait")
    network.connected = true
    network.pending[2]()
    check(#net.runs == runs + 1 and lastRun().kind == "fetch", "the second callback starts it")
    network.pending[1]()
    check(#net.runs == runs + 1, "the first, late: nothing")
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    -- A tap on the line: the wait ends
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    tapStatus(screen)
    check(status(screen) == nil and #after(NewsSync.WIFI_WAIT) == 0, "a tap on the line: the wait ends")
    network.connected = true
    network.pending[1]()
    check(#net.runs == runs, "a callback after the tap: nothing")
    -- The place is the one when asked: the user there, it opens; moved while waiting, offered
    network.connected, network.pending = false, {}
    byHand(screen, "download")
    network.connected = true
    network.pending[1]()
    check(lastRun().kind == "fetch" and status(screen) == S.latest and #after(NewsSync.WIFI_WAIT) == 0, "connected: it starts")
    download("2026-12-16-2000", made(16, 20, 0))
    check(screen.edition.id == "2026-12-16-2000" and status(screen) == nil, "there since the ask: it opens")
    network.connected, network.pending = false, {}
    byHand(screen, "download")
    screen:openArticle(screen.page.blocks[1].article)
    network.connected = true
    network.pending[1]()
    download("2026-12-16-2015", made(16, 20, 15))
    check(screen.edition.id == "2026-12-16-2000" and screen.view.kind == "article", "moved while waiting: the page stays")
    check(status(screen) == "Edizione delle 20:15 scaricata · tocca per aprirla", "offered: " .. tostring(status(screen)))
    tapStatus(screen)
    check(screen.edition.id == "2026-12-16-2015", "the tap opens it")
    screen:back()
    LATEST = "2026-12-16-2015"
    -- The settings read when the path starts, not when it was asked
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    settingsThere(false)
    network.connected = true
    network.pending[1]()
    check(#net.runs == runs and status(screen) == S.no_file, "the file gone during the wait: " .. tostring(status(screen)))
    settingsThere(true)
    tapStatus(screen)
    -- Behind while waiting: nothing of ours runs, a callback only remembered; back within 5
    -- minutes and connected: the path starts
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    screen:onSuspend()
    check(ours() == 0 and status(screen) == S.wifi, "behind: nothing of ours scheduled, the line kept")
    network.connected = true
    network.pending[1]()
    check(#net.runs == runs, "a callback while behind: nothing started")
    F.ahead = 4 * 60
    screen:onResume()
    F.ahead = 0
    check(#net.runs == runs + 1 and lastRun().kind == "fetch" and status(screen) == S.latest,
        "back within 5 minutes, connected: it starts: " .. tostring(status(screen)))
    check(#after(NewsSync.WIFI_WAIT) == 0 and #after(NewsSync.EVERY) == 1, "the timer again, no wait")
    net.say("same", LATEST)
    net.finish(true)
    tapStatus(screen)
    -- Back within 5 minutes, not connected: said
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    screen:onSuspend()
    screen:onResume()
    check(#net.runs == runs and status(screen) == S.no_wifi and #after(NewsSync.WIFI_WAIT) == 0,
        "back, not connected: " .. tostring(status(screen)))
    network.connected = true
    network.pending[1]()
    check(#net.runs == runs, "a callback after: nothing")
    tapStatus(screen)
    -- Back later than 5 minutes: dropped, the line gone (and the automatic check as usual)
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    screen:onSuspend()
    network.connected = true
    F.ahead = 5 * 60 + 1
    screen:onResume()
    F.ahead = 0
    check(status(screen) == nil and lastRun().kind == "check", "back after 5 minutes: dropped: " .. tostring(status(screen)))
    net.say("same", LATEST)
    net.finish(true)
    network.pending[1]()
    check(#net.runs == runs + 1, "its callback: nothing")
    print("wifi: ok")

    -- A handler that raises ---------------------------------------------------------------------------
    local openNew = NewsScreen.openNew
    NewsScreen.openNew = function() error("a fault in opening: " .. TOKEN .. " casa.example") end
    byHand(screen, "download")
    stops = net.stops
    download("2026-12-18-0630", made(18, 6, 30))
    NewsScreen.openNew = openNew
    check(#net.raised == 0, "nothing reached the child's reader: " .. table.concat(net.raised, "; "))
    check(status(screen) == S.generic, "the general sentence: " .. tostring(status(screen)))
    check(#logLines("a fault in opening") == 1, "one line in the log")
    check(not net.busy(), "the job over")
    tapStatus(screen)
    byHand(screen, "download")
    check(lastRun().kind == "fetch", "the app still works")
    net.say("same", "2026-12-18-0630")
    net.finish(true)
    check(screen.edition.id == "2026-12-18-0630" and status(screen) == nil, "the latest, kept but not open: it opens now")
    -- A line in the middle of a download raising: the job stopped, the general sentence
    byHand(screen, "download")
    stops = net.stops
    local raises = 1
    NewsScreen.setStatus = function(self, text, on_tap)
        if raises > 0 then
            raises = raises - 1
            error("a fault in the status line")
        end
        return setStatus(self, text, on_tap)
    end
    net.say("progress", 1, 3)
    NewsScreen.setStatus = function(self, text, on_tap)
        said[#said + 1] = tostring(text)
        return setStatus(self, text, on_tap)
    end
    check(#net.raised == 0 and not net.busy() and net.stops == stops + 1, "the job stopped")
    check(status(screen) == S.generic and #logLines("a fault in the status line") == 1, "said, and in the log")
    tapStatus(screen)
    -- The network manager raising
    local rwc = network.runWhenConnected
    network.runWhenConnected = function() error("the manager failed") end
    byHand(screen, "download")
    network.runWhenConnected = rwc
    check(status(screen) == S.generic and ours() == 1, "the manager raising: the general sentence, no wait left")
    tapStatus(screen)
    print("raise: ok")

    -- The close: the child stopped, then the leftovers swept; nothing of ours scheduled --------------
    local sweeps, busy_at_sweep = 0, false
    local NewsStore = require("pockobook/newsstore")
    local sweep = NewsStore.sweep
    NewsStore.sweep = function(self)
        sweeps = sweeps + 1
        busy_at_sweep = busy_at_sweep or net.busy()
        return sweep(self)
    end
    byHand(screen, "download")
    check(#after(NewsSync.EVERY) == 1, "in front: the timer")
    stops = net.stops
    NewsScreen.close()
    check(net.stops == stops + 1 and sweeps == 1 and not busy_at_sweep, "closed: stopped, then swept")
    check(mode(DIR .. "/" .. ID .. ".parziale") == nil, "the folder left by not_renamed: swept")
    check(#scheduled == 0, "nothing scheduled after the close: " .. #scheduled)
    NewsStore.sweep = sweep
    print("close: ok")

    -- One edition on the reader ----------------------------------------------------------------------
    -- The start with two on the reader (the edition the close swept into place, older, and the
    -- one open): the newest opens, and it alone is left
    local A, B, C = "2026-12-18-0630", "2026-12-20-0630", "2026-12-21-0630"
    check(table.concat(editionsOnDisk(), " ") == ID .. " " .. A, "two on the reader before the start: "
        .. table.concat(editionsOnDisk(), " "))
    saved[STATE].edition = ID
    -- The editions the store reads whole, by id (not the trial's own reading: the stand-in
    -- child's, wholeOnDisk's): only the one opened at the start; the one that comes at its
    -- commit and once more when it opens
    local reads = {}
    local editionRead = NewsEdition.read
    NewsEdition.read = function(...)
        local edition, why = editionRead(...)
        local by_store = debug.getinfo(2, "S").source:find("newsstore.lua", 1, true)
        if edition and by_store and not looking then reads[edition.id] = (reads[edition.id] or 0) + 1 end
        return edition, why
    end
    screen = NewsScreen.open()
    check(screen.edition.id == A and table.concat(editionsOnDisk(), " ") == A,
        "the start: the newest opens, the other goes: " .. table.concat(editionsOnDisk(), " "))
    check(reads[A] == 1 and reads[ID] == nil, "the start: the one opened read, once, the other not at all")
    check(#screen.ids == 1 and screen.ids[1] == A, "the screen's list: the one open")
    -- The automatic check brings B: kept beside A, A whole with all its photos; offered
    check(lastRun().kind == "check" and lastRun().have == A, "the start's automatic check")
    download(B, made(20, 6, 30))
    check(screen.edition.id == A and status(screen) == "Edizione delle 06:30 scaricata · tocca per aprirla",
        "the check: offered, " .. tostring(status(screen)))
    check(table.concat(editionsOnDisk(), " ") == A .. " " .. B and wholeOnDisk(A) and wholeOnDisk(B),
        "two folders, both whole: " .. table.concat(editionsOnDisk(), " "))
    -- Another automatic check before the tap: nothing new, still the two
    fire(NewsSync.EVERY)
    net.say("same", B)
    net.finish(true)
    check(table.concat(editionsOnDisk(), " ") == A .. " " .. B, "a same: the two left")
    -- The tap: B open, one folder
    check(reads[B] == 1, "B read once, at its commit: " .. tostring(reads[B]))
    tapStatus(screen)
    check(screen.edition.id == B and screen.view.kind == "front" and table.concat(editionsOnDisk(), " ") == B
        and #screen.ids == 1, "the tap: B open, alone on the reader: " .. table.concat(editionsOnDisk(), " "))
    check(reads[B] == 2 and reads[A] == 1, "B read once more as it opens, nothing else: " .. tostring(reads[B]))
    NewsEdition.read = editionRead
    -- C's download stopped halfway: B whole, and no C.parziale once swept (at the close)
    byHand(screen, "download")
    local store = net.current.task.store
    local c_text = editionText(C, made(21, 6, 30))
    local c_tmp = assert(store:begin(C))
    net.say("downloading", C, made(21, 6, 30))
    local c_files = photosOf(c_text)
    for i = 1, 2 do
        store:put(c_tmp, c_files[i], jpeg(c_files[i]))
        net.say("progress", i, #c_files)
    end
    net.finish(false)
    check(status(screen) == S.stopped and mode(c_tmp) == "directory", "stopped halfway: its folder left")
    check(screen.edition.id == B and table.concat(editionsOnDisk(), " ") == B and wholeOnDisk(B), "B open and whole")
    NewsScreen.close()
    check(mode(c_tmp) == nil and table.concat(editionsOnDisk(), " ") == B and wholeOnDisk(B),
        "swept: no C.parziale, B whole")
    print("one edition: ok")

    -- The offer of the edition downloaded beside the one open, when another line takes its place -----------
    -- The app started anew with the edition `id` alone on the reader (none without it), connected,
    -- its automatic check running
    local function start(id, when, change)
        NewsScreen.close()
        os.execute("rm -rf " .. quote(DIR))
        saved[STATE] = {}
        network.connected, network.connecting, network.pending = true, false, {}
        if id then onReader(id, when, change) end
        screen = NewsScreen.open()
        check((screen.edition and screen.edition.id) == id and lastRun().kind == "check" and status(screen) == nil,
            "the start: " .. tostring(id))
    end
    -- What the check says if nothing is new, whatever the line
    local function nothingNew(id)
        net.say("same", id)
        net.finish(true)
    end
    start(OLD, made(15, 6, 30))
    -- (its name a minute after it was made, as the server names it when the minute's is taken: the
    -- offer says when it was made, each time)
    local NEW = "2026-12-16-1731"
    download(NEW, made(16, 17, 30))
    local function offered(what)
        check(status(screen) == S.arrived, what .. ": the offer: " .. tostring(status(screen)))
        check(screen.edition.id == OLD and table.concat(editionsOnDisk(), " ") == OLD .. " " .. NEW,
            what .. ": the one open stays, the two on the reader: " .. table.concat(editionsOnDisk(), " "))
    end
    offered("the check")
    check(#logLines("edition " .. NEW .. " committed: read back and renamed in ") == 1, "the commit's time in the log, once")
    -- The line `text` in the offer's place: tapped away, the offer is there again (only the line
    -- drawn), and the automatic check goes on under it
    local function replaced(what, text)
        check(status(screen) == text, what .. ": its line: " .. tostring(status(screen)))
        local composed_before, drawn_before = F.reflows, #repainted
        tapStatus(screen)
        offered(what .. ", tapped away")
        check(F.reflows == composed_before and #repainted == drawn_before + 1, what .. ": nothing composed, the line drawn once")
        fire(NewsSync.EVERY)
        check(lastRun().kind == "check" and lastRun().have == NEW and net.busy(), what .. ": the automatic check goes on")
        nothingNew(NEW)
        offered(what .. ", a check after")
        check(F.reflows == composed_before and #repainted == drawn_before + 1, what .. ": the same line, not drawn again")
    end
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    -- (behind and back with that line: it stays until tapped)
    screen:onSuspend()
    screen:onResume()
    nothingNew(NEW)
    replaced("nothing new", S.nothing)
    byHand(screen, "download")
    net.say("error", "no_answer", HOSTILE)
    net.finish(true)
    replaced("an error", S.no_answer)
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("job_error", "claude_limit", HOSTILE)
    net.finish(true)
    replaced("a job's error", S.job_error)
    byHand(screen, "download")
    net.finish(false)
    replaced("stopped", S.stopped)
    -- A newer one that comes broken
    local BROKEN = "2026-12-16-1900"
    byHand(screen, "download")
    download(BROKEN, made(16, 19, 0), { without = photosOf(editionText(BROKEN, made(16, 19, 0)))[1] })
    replaced("a commit refused", NewsClient.sentence("no_photo"))
    -- The settings gone
    settingsThere(false)
    byHand(screen, "download")
    settingsThere(true)
    replaced("no settings", S.no_file)
    -- The Wi-Fi's lines
    network.connected = false
    byHand(screen, "download")
    network.connected = true
    replaced("waiting for the Wi-Fi", S.wifi)
    network.connected = false
    byHand(screen, "download")
    fire(NewsSync.WIFI_WAIT)
    network.connected = true
    replaced("the Wi-Fi off", S.no_wifi)
    -- A wait dropped as the app was behind too long: its line goes by itself, the offer in its place
    network.connected = false
    byHand(screen, "download")
    screen:onSuspend()
    network.connected = true
    F.ahead = 5 * 60 + 1
    screen:onResume()
    F.ahead = 0
    offered("a wait dropped")
    nothingNew(NEW)
    -- A followed job's line kept behind, the job gone meanwhile; and the line that it will be
    -- followed, the job too old
    byHand(screen, "refresh")
    net.say("job", NAME)
    screen:onSuspend()
    screen.store:set("job", nil)
    screen:onResume()
    offered("a job's line kept, the job gone")
    nothingNew(NEW)
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time())
    screen:onSuspend()
    network.connected = false
    screen:onResume()
    check(status(screen) == S.later, "the line that it will follow the job: " .. tostring(status(screen)))
    screen.store:set("job_at", os.time() - 41 * 60)
    fire(NewsSync.EVERY)
    offered("a job too old")
    network.connected = true
    -- Behind and back: still there, nothing composed
    local composed_before = F.reflows
    screen:onSuspend()
    screen:onResume()
    nothingNew(NEW)
    offered("behind and back")
    check(F.reflows == composed_before, "behind and back: nothing composed")
    paint(screen, "the front page under the offer")
    -- Its tap opens it; then a line tapped away leaves none
    tapStatus(screen)
    check(screen.edition.id == NEW and status(screen) == nil and table.concat(editionsOnDisk(), " ") == NEW,
        "the offer's tap opens it, alone on the reader")
    byHand(screen, "download")
    nothingNew(NEW)
    tapStatus(screen)
    check(status(screen) == nil, "the newest open: no offer")
    print("offer: ok")

    -- An edition the screen can't open: nothing taken away from the reader, said once; not offered
    -- again at the next taps, only once asked for again ------------------------------------------------
    local openEdition = NewsScreen.openEdition
    local function refuses(self, id, ...)
        if id == NEW then return false end
        return openEdition(self, id, ...)
    end
    local function raises_opening(self, id, ...)
        if id == NEW then error("a fault in composing") end
        return openEdition(self, id, ...)
    end
    for _i, case in ipairs{ { "returns false", refuses }, { "raises", raises_opening } } do
        local how, opening = case[1], case[2]
        local function bothThere(what)
            check(table.concat(editionsOnDisk(), " ") == OLD .. " " .. NEW and wholeOnDisk(OLD) and wholeOnDisk(NEW),
                how .. ", " .. what .. ": nothing taken away: " .. table.concat(editionsOnDisk(), " "))
            check(screen.edition.id == OLD, how .. ", " .. what .. ": the one open stays")
        end
        start(OLD, made(15, 6, 30))
        download(NEW, made(16, 17, 30))
        NewsScreen.openEdition = opening
        tapStatus(screen)
        check(status(screen) == S.generic, how .. ": said: " .. tostring(status(screen)))
        bothThere("the offer tapped")
        tapStatus(screen)
        check(status(screen) == nil, how .. ", tapped away: not offered again: " .. tostring(status(screen)))
        byHand(screen, "refresh")
        net.say("job", NAME)
        net.say("nothing")
        net.finish(true)
        tapStatus(screen)
        check(status(screen) == nil, how .. ", another line tapped away: not offered: " .. tostring(status(screen)))
        screen:onSuspend()
        screen:onResume()
        nothingNew(NEW)
        check(status(screen) == nil, how .. ", behind and back, a check: not offered")
        bothThere("later")
        -- Asked for again, not moved: tried again
        byHand(screen, "download")
        nothingNew(NEW)
        check(status(screen) == S.generic, how .. ", asked again: tried again, said")
        bothThere("asked again")
        tapStatus(screen)
        check(status(screen) == nil, how .. ", tapped away: no offer")
        -- Asked for again, moved: offered, as any other; and it opens once it can
        byHand(screen, "download")
        screen:openArticle(screen.page.blocks[1].article)
        nothingNew(NEW)
        check(status(screen) == S.arrived, how .. ", asked again, moved: offered: " .. tostring(status(screen)))
        NewsScreen.openEdition = openEdition
        tapStatus(screen)
        check(screen.edition.id == NEW and status(screen) == nil and table.concat(editionsOnDisk(), " ") == NEW,
            how .. ": it opens once it can")
    end
    -- By itself, the user not moved since asking
    for _i, case in ipairs{ { "returns false", refuses }, { "raises", raises_opening } } do
        local how, opening = case[1], case[2]
        start(OLD, made(15, 6, 30))
        nothingNew(OLD)
        byHand(screen, "download")
        NewsScreen.openEdition = opening
        download(NEW, made(16, 17, 30))
        check(status(screen) == S.generic and screen.edition.id == OLD and wholeOnDisk(OLD) and wholeOnDisk(NEW),
            how .. ", by itself: said, nothing taken away: " .. tostring(status(screen)))
        tapStatus(screen)
        check(status(screen) == nil, how .. ", by itself, tapped away: not offered")
        NewsScreen.openEdition = openEdition
    end
    -- The empty screen: an edition there opens by itself, so one that didn't is not offered
    start(nil)
    NewsScreen.openEdition = refuses
    download(NEW, made(16, 17, 30))
    check(screen.edition == nil and status(screen) == nil and wholeOnDisk(NEW), "empty, the edition doesn't open: nothing said, it stays")
    tapRect(screen, screen.empty_rows[1])
    net.say("error", "no_answer", HOSTILE)
    net.finish(true)
    tapStatus(screen)
    check(status(screen) == nil, "empty, an error tapped away: no offer: " .. tostring(status(screen)))
    paint(screen, "the empty screen, an edition that doesn't open on the reader")
    -- The same started anew with it on the reader
    NewsScreen.close()
    screen = NewsScreen.open()
    nothingNew(NEW)
    check(screen.edition == nil and screen.ids[1] == NEW, "the start, the edition on the reader doesn't open: empty")
    tapRect(screen, screen.empty_rows[1])
    net.say("error", "no_answer", HOSTILE)
    net.finish(true)
    tapStatus(screen)
    check(status(screen) == nil, "started empty, an error tapped away: no offer: " .. tostring(status(screen)))
    NewsScreen.openEdition = openEdition
    tapRect(screen, screen.empty_rows[1])
    nothingNew(NEW)
    check(screen.edition and screen.edition.id == NEW and status(screen) == nil, "empty, asked again: it opens")
    print("not opened: ok")

    -- The read marks with a new edition beside the one open -----------------------------------------------
    -- (the new one has another article in place of one of the old's)
    local GONE, SHARED, OTHER = "816520ca3fdc", "6ede8938e054", "00000000abcd"
    local function another(e)
        for _i, a in ipairs(e.articles) do if a.id == GONE then a.id = OTHER end end
        local lists = { e.front.briefs }
        for _i, page in ipairs(e.pages) do lists[#lists + 1] = page.articles end
        for _i, list in ipairs(lists) do
            for i, id in ipairs(list) do if id == GONE then list[i] = OTHER end end
        end
    end
    start(OLD, made(15, 6, 30))
    screen:openArticle(GONE)
    screen:back()
    screen:openArticle(SHARED)
    screen:back()
    download(NEW, made(16, 17, 30), { change = another })
    offered("articles read")
    local function marks()
        return tostring(state("read") and state("read")[GONE]) .. " " .. tostring(state("read") and state("read")[SHARED])
    end
    check(marks() == "true true", "a new edition beside: the open one's marks kept: " .. marks())
    screen:onSuspend()
    screen:onResume()
    nothingNew(NEW)
    byHand(screen, "refresh")
    net.say("job", NAME)
    net.say("nothing")
    net.finish(true)
    tapStatus(screen)
    check(marks() == "true true" and screen.store:isRead(GONE) and screen.store:isRead(SHARED), "and later: " .. marks())
    tapStatus(screen)
    check(screen.edition.id == NEW and marks() == "nil true", "the new one open: the mark of the article gone goes: " .. marks())
    print("read marks: ok")

    -- An edition that comes while an article is shown never opens by itself, whatever path brought
    -- it: offered, the article at its page; the tap opens it, at the article if it has it (SHARED),
    -- else at its front page (GONE); back meanwhile, the offer stays and nothing opens ----------------
    -- The paths, each started in the article shown: what it runs, then `arrives` is the end of it
    local function arrives() download(NEW, made(16, 17, 30), { change = another }) end
    local function follow() net.say("job", NAME); net.say("phase", "write", "7|22") end
    local ways = {
        { "download", function() byHand(screen, "download"); return arrives end },
        { "refresh", function() byHand(screen, "refresh"); follow(); return arrives end },
        { "followed again, the return in front", function()
            byHand(screen, "refresh")
            follow()
            screen:onSuspend()
            screen:onResume()
            check(lastRun().kind == "refresh" and lastRun().name == NAME, "in an article: the saved job followed again in front")
            return arrives
        end },
        { "followed again, the timer", function()
            byHand(screen, "refresh")
            follow()
            screen:onSuspend()
            network.connected = false
            screen:onResume()
            network.connected = true
            fire(NewsSync.EVERY)
            check(lastRun().kind == "refresh" and lastRun().name == NAME, "in an article: the saved job followed again by the timer")
            return arrives
        end },
        { "asked with the Wi-Fi off", function()
            network.connected, network.pending = false, {}
            byHand(screen, "download")
            network.connected = true
            network.pending[1]()
            check(lastRun().kind == "fetch", "in an article: connected, it starts")
            return arrives
        end },
        { "the latest on the reader already", function()
            fire(NewsSync.EVERY)
            arrives()
            byHand(screen, "download")
            check(status(screen) == S.latest, "in an article: asked by hand, in the offer's place")
            return function() nothingNew(NEW) end
        end },
    }
    for _i, way in ipairs(ways) do
        for _j, id in ipairs{ SHARED, GONE } do
            for _k, back in ipairs{ "stays", "front", "index" } do
                local what = "in an article, " .. way[1] .. (id == SHARED and ", kept" or ", gone") .. ", " .. back
                start(OLD, made(15, 6, 30))
                nothingNew(OLD)
                if back == "index" then tapRect(screen, screen.index_rect) end
                screen:openArticle(id)
                local arrive = way[2]()
                local n = screen.view.n
                arrive()
                check(screen.edition.id == OLD and screen.view.kind == "article" and screen.view.id == id
                    and screen.view.n == n, what .. ": the article stays: " .. screen.edition.id .. " " .. screen.view.kind)
                offered(what)
                if back ~= "stays" then
                    screen:back()
                    screen:onSuspend()
                    screen:onResume()
                    nothingNew(NEW)
                    check(screen.edition.id == OLD and screen.view.kind == back, what .. ": back, nothing opens: "
                        .. screen.edition.id .. " " .. screen.view.kind)
                    offered(what .. ", back")
                end
                paint(screen, what)
                tapStatus(screen)
                local kept = back == "stays" and id == SHARED
                check(screen.edition.id == NEW and status(screen) == nil
                    and screen.view.kind == (kept and "article" or "front") and (not kept or screen.view.id == id),
                    what .. ": the tap opens it: " .. screen.edition.id .. " " .. screen.view.kind)
                check(table.concat(editionsOnDisk(), " ") == NEW, what .. ": one edition left")
            end
        end
    end
    print("in an article: ok")

    -- The menu open while the page changes under it ---------------------------------------------------
    start(OLD, made(15, 6, 30))
    nothingNew(OLD)
    -- A line that only changes: the menu stays, nothing drawn straight on the screen over it
    byHand(screen, "download")
    local open = openMenu(screen)
    local painted = #repainted
    net.say("progress", 3, 9)
    check(status(screen):find("3 di 9", 1, true) and menu() == open and menus() == 1, "a line that changes: the menu stays")
    check(#repainted == painted, "and the line isn't painted over it")
    -- The edition that comes opens by itself: no menu over it
    download(NEW, made(16, 17, 30))
    check(screen.edition.id == NEW and screen.view.kind == "front" and status(screen) == nil, "the edition opens by itself")
    check(menus() == 0, "no menu left over it")
    -- A line that comes, and one that goes: the page is another, no menu over it
    openMenu(screen)
    screen:setStatus("Una riga")
    check(menus() == 0 and status(screen) == "Una riga", "a line that comes: the menu closed")
    openMenu(screen)
    screen:clearStatus()
    check(menus() == 0, "a line that goes: the menu closed")
    print("menu: ok")

    -- A path asked by hand from the index: choosing a theme or scrolling a column is moving ------------
    local function big(e)
        local first = e.pages[1]
        for i = 1, 30 do
            local copy = {}
            for k, v in pairs(e.articles[2]) do copy[k] = v end
            copy.id = string.format("%012x", i)
            e.articles[#e.articles + 1] = copy
            first.articles[#first.articles + 1] = copy.id
        end
        for i = 1, 30 do
            local copy = {}
            for k, v in pairs(e.articles[2]) do copy[k] = v end
            copy.id, copy.theme = string.format("%012x", 100 + i), "tema-" .. i
            e.articles[#e.articles + 1] = copy
            e.themes[#e.themes + 1] = { id = copy.theme, name = "Tema " .. i }
            e.pages[#e.pages + 1] = { theme = copy.theme, articles = { copy.id } }
        end
    end
    local moves = {
        { "a theme chosen", function() tapRect(screen, screen.index.left.rows[2]) end },
        { "the titles scrolled", function() tapRect(screen, screen.index.right.bar.down) end },
        { "the themes scrolled", function() tapRect(screen, screen.index.left.bar.down) end },
        { "nothing touched" },
    }
    for _i, move in ipairs(moves) do
        local what, touch = move[1], move[2]
        start(OLD, made(15, 6, 30), big)
        nothingNew(OLD)
        tapRect(screen, screen.index_rect)
        check(screen.view.kind == "index" and screen.index.left.bar and screen.index.right.bar, "an index whose columns scroll")
        byHand(screen, "download")
        local function where()
            local s = screen.index_state
            return s and table.concat({ s.theme, s.left_from, s.right_from }, " ")
        end
        local before = where()
        if touch then
            touch()
            check(where() ~= before, what .. ": the index moved: " .. where())
        end
        local at = where()
        download(NEW, made(16, 17, 30), { change = big })
        if touch then
            check(screen.edition.id == OLD and screen.view.kind == "index" and where() == at,
                what .. ": the index stays: " .. screen.edition.id .. " " .. screen.view.kind)
            offered(what)
            tapStatus(screen)
        end
        check(screen.edition.id == NEW and screen.view.kind == "front" and status(screen) == nil,
            what .. ": the new edition's front page: " .. screen.edition.id .. " " .. screen.view.kind)
    end
    NewsScreen.close()
    print("index: ok")

    -- The articles saved from Safari ----------------------------------------------------------------------
    local NewsSaved = require("pockobook/newssaved")
    local SAVED_DIR = ROOT .. "/pockobook-news-safari"
    local savedArticle, savedDownload = F.savedArticle, F.savedDownload
    local function sid(n) return string.format("%012x", 0xa000 + n) end
    local function pic(n) return string.format("%012x.jpg", 0xf000 + n) end
    local function saved_at(n) return made(14, 10, n) end
    local function art(n, pictures) return savedArticle(sid(n), saved_at(n), pictures) end
    -- The app started anew on OLD with nothing from Safari, its check said
    local function anew()
        NewsScreen.close()
        os.execute("rm -rf " .. quote(SAVED_DIR))
        start(OLD, made(15, 6, 30))
        nothingNew(OLD)
    end
    local function add(articles, pending, failed)
        byHand(screen, "add")
        check(lastRun().kind == "saved", "its job: " .. lastRun().kind)
        savedDownload(articles, pending, failed)
    end
    local function titles()
        local ids = {}
        for i, row in ipairs(screen.index.right.rows) do ids[i] = row.article end
        return table.concat(ids, " ")
    end
    local function onSafari() return screen.view.kind == "index" and screen.index.theme == NewsSaved.THEME end
    local composes, articleCompose = 0, NewsArticle.compose
    NewsArticle.compose = function(...)
        composes = composes + 1
        return articleCompose(...)
    end

    -- From the front page, not moved: the line, the pictures' count on it, the index on Safari
    anew()
    check(not mode(SAVED_DIR), "nothing from Safari at first")
    byHand(screen, "add")
    check(lastRun().kind == "saved" and lastRun().saved == screen.saved and lastRun().config.token == TOKEN, "the job")
    check(status(screen) == "Scarico gli articoli…", "its line: " .. tostring(status(screen)))
    local runs_before = #net.runs
    byHand(screen, "download")
    check(#net.runs == runs_before and status(screen) == S.busy, "another path meanwhile: refused")
    tapStatus(screen)
    check(status(screen) == "Scarico gli articoli…", "the job's line back")
    local reflows_before, drawn_before = F.reflows, #repainted
    savedDownload{ art(2, { pic(1), pic(2) }), art(1) }
    check(F.has(said, "Scarico gli articoli: immagine 1 di 2") and F.has(said, "Scarico gli articoli: immagine 2 di 2"),
        "the pictures' count")
    check(F.reflows == reflows_before and #repainted == drawn_before + 3, "the line alone drawn again")
    check(status(screen) == "2 articoli nuovi" and onSafari() and titles() == sid(2) .. " " .. sid(1),
        "the index on Safari: " .. tostring(status(screen)) .. ", " .. screen.view.kind)
    check(#net.raised == 0 and #logLines("2 articles from Safari committed") == 1, "a line in the log, no more")
    check(F.has(paint(screen, "the index on Safari"), "SAFARI"), "SAFARI in the index")
    tapStatus(screen)
    check(status(screen) == nil and onSafari(), "a tap: the line goes, the index stays")
    screen:back()
    check(screen.view.kind == "front", "‹: the front page")
    -- Refused while another runs
    byHand(screen, "download")
    runs_before = #net.runs
    byHand(screen, "add")
    check(#net.runs == runs_before and status(screen) == S.busy, "asked while another runs: refused")
    nothingNew(OLD)
    tapStatus(screen)
    -- Nothing new: said, nothing opened
    add{ art(2, { pic(1), pic(2) }), art(1) }
    check(status(screen) == "Nessun articolo nuovo" and screen.view.kind == "front", "nothing new: " .. tostring(status(screen)))
    tapStatus(screen)
    check(status(screen) == nil and screen.view.kind == "front", "and its tap opens nothing")
    -- What is said: one, some being prepared, the failed ones each once
    local function says(want, articles, pending, failed)
        add(articles, pending, failed)
        check(status(screen) == want, "«" .. want .. "», not «" .. tostring(status(screen)) .. "»")
        paint(screen, want)
        tapStatus(screen)
        if screen.view.kind ~= "front" then screen:back() end
    end
    local A, B = { id = sid(101), name = "a.it" }, { id = sid(102), name = "b.it" }
    local C = { id = sid(103), name = "ilsito.it" }
    says("1 articolo nuovo, 1 in preparazione", { art(3), art(2) }, 1)
    says("Nessun articolo nuovo, 2 in preparazione", { art(3), art(2) }, 2)
    says("Nessun articolo nuovo · Non riuscito: ilsito.it", { art(3) }, 0, { C })
    local writes, storeSet = 0, screen.store.set
    screen.store.set = function(store, key, value)
        if key == "saved_failed" then writes = writes + 1 end
        return storeSet(store, key, value)
    end
    says("Nessun articolo nuovo", { art(3) }, 0, { C })
    check(writes == 0, "the same failed: the state not written")
    screen.store.set = nil
    check(state("saved_failed") and state("saved_failed")[C.id], "the one said kept")
    says("1 articolo nuovo, 1 in preparazione · 2 non riusciti: a.it, b.it", { art(4), art(3) }, 1, { A, B, C })
    says("Nessun articolo nuovo", { art(4) }, 0, { A, B })
    check(state("saved_failed")[A.id] and state("saved_failed")[C.id] == nil, "one no longer listed forgotten")
    says("Nessun articolo nuovo", { art(4) })
    check(state("saved_failed") == nil, "none listed: none kept")
    -- A state spoilt: as none said
    screen.store:set("saved_failed", "x")
    says("Nessun articolo nuovo · Non riuscito: ilsito.it", { art(4) }, 0, { C })

    -- In the index without moving: on Safari; moved there: its rows as they are now, the theme kept
    anew()
    tapRect(screen, screen.index_rect)
    add{ art(1) }
    check(onSafari() and titles() == sid(1), "from the index, not moved: on Safari")
    tapStatus(screen)
    byHand(screen, "add")
    tapRect(screen, screen.index.left.rows[2])
    local theme = screen.index.theme
    savedDownload{ art(2), art(1) }
    check(screen.view.kind == "index" and screen.index.theme == theme, "moved in the index: the theme stays")
    tapStatus(screen)
    check(onSafari() and titles() == sid(2) .. " " .. sid(1) and status(screen) == nil, "the line's tap: on Safari")
    byHand(screen, "add")
    screen:openArticle(sid(1))
    screen:back()
    screen:onSuspend()
    check(status(screen) == S.stopped, "behind: stopped, as the others: " .. tostring(status(screen)))
    screen:onResume()
    tapStatus(screen)
    byHand(screen, "add")
    tapRect(screen, screen.index.left.rows[1])
    tapRect(screen, screen.index.left.rows[#screen.index.left.rows])
    check(onSafari(), "Safari the last theme")
    screen:back()
    tapRect(screen, screen.index_rect)
    tapRect(screen, screen.index.left.rows[#screen.index.left.rows])
    savedDownload{ art(3), art(2) }
    check(titles() == sid(3) .. " " .. sid(2), "the index open on Safari: its rows changed: " .. titles())
    -- Nothing changed: the index as it is, the menu over it open, the themes' column where it was
    byHand(screen, "add")
    openMenu(screen)
    local index_shown = screen.index
    savedDownload{ art(3), art(2) }
    check(menus() == 1 and screen.index == index_shown and status(screen) == "Nessun articolo nuovo", "the menu left open")
    menu():onClose()
    tapStatus(screen)
    byHand(screen, "add")
    local room = screen.index_box.h
    screen.index_box.h = math.floor(room * 0.35)
    screen:openIndex()
    screen:scrollIndex("left", 1)
    local from = screen.index.left.from
    check(from > 1, "the themes' column scrolled")
    savedDownload{ art(3), art(2) }
    check(screen.index.left.from == from, "nothing changed: it stays there")
    tapStatus(screen)
    byHand(screen, "add")
    screen.index_box.h = math.floor(room * 0.35)
    screen:openIndex()
    screen:scrollIndex("left", 1)
    from = screen.index.left.from
    savedDownload{ art(4), art(3), art(2) }
    check(screen.index.left.from == from and screen.edition.by_id[sid(4)], "one more, the user moved: it stays there too")
    tapStatus(screen)
    check(onSafari() and titles() == sid(4) .. " " .. sid(3) .. " " .. sid(2), "the line's tap: on Safari")
    -- Opened on what is new: composed once
    byHand(screen, "add")
    local NewsIndex = require("pockobook/newsindex")
    local index_composes, indexCompose = 0, NewsIndex.compose
    NewsIndex.compose = function(...)
        index_composes = index_composes + 1
        return indexCompose(...)
    end
    savedDownload{ art(5), art(4) }
    NewsIndex.compose = indexCompose
    check(onSafari() and titles() == sid(5) .. " " .. sid(4) and index_composes == 1, "composed once: " .. index_composes)
    tapStatus(screen)
    -- All gone from the collection: no theme, the index on the first
    add{}
    check(screen.index.theme == screen.edition.pages[1].theme and screen.edition.theme_name[NewsSaved.THEME] == nil,
        "none left: no Safari")
    tapStatus(screen)

    -- An article open: it stays as it is, composed no more than for the line; the line's tap opens
    -- the index. One from Safari that leaves the collection stays too, its pictures with it
    anew()
    add{ art(1, { pic(1) }) }
    tapStatus(screen)
    for _i, id in ipairs{ SHARED, sid(1) } do
        screen:openArticle(id)
        byHand(screen, "add")
        local before = composes
        local n = id == SHARED and 2 or 3
        savedDownload{ art(n, { pic(n) }) }
        check(screen.view.kind == "article" and screen.view.id == id and composes == before, "in an article: it stays, " .. id)
        check(status(screen) == "1 articolo nuovo", "its line: " .. tostring(status(screen)))
        if id == sid(1) then
            paint(screen, "an article gone from the collection")
            check(#screen:photoPieces() == 1 and screen.photos[screen:photoPieces()[1]], "still there, with its picture")
            screen:setStatus("Una riga", function() end)
            screen:clearStatus()
            check(screen.view.id == id and #screen:photoPieces() == 1, "and composed again")
            add{ art(4) }
            check(screen.view.id == id and #screen:photoPieces() == 1, "and at another download")
        else
            -- Back on the collection with the one to read
            tapStatus(screen)
            check(onSafari() and status(screen) == nil and titles() == sid(2), "the tap: the index on Safari")
            add{ art(1, { pic(1) }) }
        end
    end
    before = composes
    tapStatus(screen)
    check(onSafari() and titles() == sid(4) and composes == before, "the tap: the index, the article not composed for it")
    check(not screen:show{ kind = "article", id = sid(2) }, "one gone isn't in the edition any more")
    -- The pictures no article names go when the app starts
    check(mode(SAVED_DIR .. "/" .. pic(1):sub(1, 12) .. ".foto") == "file", "its picture on the reader until then")
    NewsScreen.close()
    screen = NewsScreen.open()
    nothingNew(OLD)
    check(mode(SAVED_DIR .. "/" .. pic(1):sub(1, 12) .. ".foto") == nil, "taken away at the start")
    check(screen.edition.pages[#screen.edition.pages].theme == NewsSaved.THEME, "Safari there at the start")

    -- A picture missing, or spoilt, and come later: shown
    add{ art(5, { pic(5), pic(6) }) }
    tapStatus(screen)
    os.remove(SAVED_DIR .. "/" .. pic(5):sub(1, 12) .. ".foto")
    screen:openArticle(sid(5))
    check(#screen:photoPieces() == 1, "a picture missing: left out")
    screen.no_photo[pic(6)] = true
    screen:back()
    add{ art(5, { pic(5), pic(6) }) }
    tapStatus(screen)
    screen:openArticle(sid(5))
    check(#screen:photoPieces() == 2, "come again: shown, the spoilt one too: " .. #screen:photoPieces())
    screen:back()

    -- A new edition keeps the theme and its read marks; a check and a download don't touch them
    check(state("read")[sid(5)], "read")
    if screen.view.kind ~= "front" then screen:back() end
    byHand(screen, "download")
    download(NEW, made(16, 17, 30))
    check(screen.edition.id == NEW and screen.store:isRead(sid(5)) and screen.edition.by_id[sid(5)],
        "a new edition: Safari and its read marks kept")
    tapRect(screen, screen.index_rect)
    tapRect(screen, screen.index.left.rows[#screen.index.left.rows])
    check(onSafari() and screen.index.right.rows[1].text.role == "index_article", "read: not in bold")
    -- An article from Safari open at the new edition's tap: it stays
    screen:openArticle(sid(5))
    fire(NewsSync.EVERY)
    download("2026-12-16-1800", made(16, 18, 0))
    tapStatus(screen)
    check(screen.edition.id == "2026-12-16-1800" and screen.view.id == sid(5), "open at the new edition's tap: it stays")

    -- Errors: their sentences speak of articles; the collection as it was
    screen:back()
    for _i, case in ipairs{
        { "no_answer", S.no_answer }, { "bad_shape", "Gli articoli arrivati non si leggono: riprova" },
        { "bad_version", "Gli articoli sono di un tipo più nuovo: aggiorna il plugin" },
        { "not_written", "Non riesco a salvare gli articoli sul lettore" },
    } do
        byHand(screen, "add")
        net.say("error", case[1], HOSTILE)
        net.finish(true)
        check(status(screen) == case[2], case[1] .. ": " .. tostring(status(screen)))
        tapStatus(screen)
    end
    byHand(screen, "add")
    F.rename_fails = true
    screen.saved.fs = nil -- (the reader's files taken again: os.rename is the trial's)
    assert(screen.saved:putNew(F.savedText{ art(7) }))
    net.say("saved")
    net.finish(true)
    F.rename_fails = false
    screen.saved.fs = nil
    check(status(screen) == "Non riesco a salvare gli articoli sul lettore" and screen.edition.by_id[sid(5)]
        and not screen.edition.by_id[sid(7)], "a commit refused: as it was: " .. tostring(status(screen)))
    tapStatus(screen)
    -- The Wi-Fi as the others
    network.connected, network.pending = false, {}
    byHand(screen, "add")
    check(status(screen) == S.wifi, "the Wi-Fi waited for")
    network.connected = true
    network.pending[1]()
    check(lastRun().kind == "saved", "connected: it starts")
    savedDownload{ art(5, { pic(5), pic(6) }) }
    tapStatus(screen)
    settingsThere(false)
    byHand(screen, "add")
    check(status(screen) == S.no_file, "no settings: said")
    settingsThere(true)
    tapStatus(screen)

    -- No edition: downloaded, nothing opened; there as soon as one is
    NewsScreen.close()
    os.execute("rm -rf " .. quote(SAVED_DIR))
    start(nil)
    net.say("quiet", "no_answer")
    net.finish(true)
    add{ art(1) }
    check(screen.edition == nil and status(screen) == "1 articolo nuovo", "no edition: downloaded: " .. tostring(status(screen)))
    paint(screen, "the empty screen, an article come")
    tapStatus(screen)
    check(screen.edition == nil and status(screen) == nil, "its tap: the line goes")
    byHand(screen, "download")
    download(OLD, made(15, 6, 30))
    check(screen.edition.by_id[sid(1)] and screen.view.kind == "front", "with an edition: there")
    NewsArticle.compose = articleCompose
    NewsScreen.close()
    os.execute("rm -rf " .. quote(SAVED_DIR))
    check(#net.raised == 0, "nothing raised: " .. table.concat(net.raised, "; "))
    print("safari: ok")

    -- No settings file: nothing starts; the automatic check says nothing ------------------------------
    settingsThere(false)
    runs, asked = #net.runs, network.asked
    screen = NewsScreen.open()
    check(#net.runs == runs and #after(NewsSync.EVERY) == 0 and status(screen) == nil, "open: nothing, no timer")
    screen:onSuspend()
    screen:onResume()
    check(#net.runs == runs and #after(NewsSync.EVERY) == 0 and status(screen) == nil, "back in front: nothing, no timer")
    byHand(screen, "download")
    check(status(screen) == S.no_file and #net.runs == runs and network.asked == asked, "download: " .. tostring(status(screen)))
    tapStatus(screen)
    byHand(screen, "refresh")
    check(status(screen) == S.no_file and #net.runs == runs and network.asked == asked, "refresh: " .. tostring(status(screen)))
    tapStatus(screen)
    screen.store:set("job", NAME)
    screen.store:set("job_at", os.time())
    screen:onSuspend()
    screen:onResume()
    check(#net.runs == runs and status(screen) == nil, "a saved job, no settings: nothing")
    screen.store:set("job", nil)
    screen.store:set("job_at", nil)
    NewsScreen.close()
    print("no settings: ok")

    -- The empty screen: its rows start the paths; an edition that comes opens by itself ---------------
    os.execute("rm -rf " .. quote(DIR))
    saved[STATE] = {}
    screen = NewsScreen.open()
    check(screen.edition == nil, "no edition")
    paint(screen, "the empty screen")
    tapRect(screen, screen.empty_rows[1])
    check(status(screen) == S.no_file, "no settings: " .. tostring(status(screen)))
    tapStatus(screen)
    settingsThere(true)
    tapRect(screen, screen.empty_rows[1])
    check(lastRun().kind == "fetch" and lastRun().id == "latest" and lastRun().have == nil, "the first row: the latest")
    net.say("error", "tailscale_off", HOSTILE)
    net.finish(true)
    check(status(screen) == "Fuori casa serve Tailscale: accendilo e riprova", "its error: " .. tostring(status(screen)))
    paint(screen, "the empty screen under an error")
    tapStatus(screen)
    tapRect(screen, screen.empty_rows[2])
    check(questions() == 1 and lastRun().kind == "fetch", "the second row: the question first, nothing asked")
    tapRect(screen, screen.empty_rows[2])
    check(questions() == 1, "a second tap: still one question")
    paint(screen, "the empty screen under the question")
    answer(1)
    check(questions() == 0 and lastRun().kind == "fetch", "Cancel: nothing asked")
    tapRect(screen, screen.empty_rows[2])
    answer(2)
    check(lastRun().kind == "refresh" and lastRun().name == nil, "the second row, confirmed: a new edition")
    net.say("job", NAME)
    net.say("error", "certificate", HOSTILE)
    net.finish(true)
    tapStatus(screen)
    check(#screen.empty_rows == 2 and NewsScreen.openArchive == nil, "two rows, no archive")
    local runs_now = #net.runs
    tapAt(screen, W / 2, screen.empty_rows[2].y + screen.empty_rows[2].h + 40)
    check(questions() == 0 and #net.runs == runs_now and status(screen) == nil, "under the rows: nothing")
    -- The header's refresh here too, confirmed the same way
    openMenu(screen)
    pick(2)
    check(questions() == 1, "the menu's refresh: the question")
    answer(1)
    check(questions() == 0 and lastRun().kind == "refresh" and lastRun().name == nil, "Cancel: nothing asked")
    -- Behind and back: the job saved is followed; the edition that comes opens by itself
    screen:onSuspend()
    screen:onResume()
    check(lastRun().kind == "refresh" and lastRun().name == NAME, "the saved job followed")
    screen:onSuspend()
    check(status(screen) == S.making, "behind: its line kept")
    screen.store:set("job", nil)
    screen:onResume()
    check(lastRun().kind == "check" and lastRun().have == nil, "nothing saved: the automatic check")
    download(AT_1730, made(16, 17, 30))
    check(screen.edition and screen.edition.id == AT_1730 and screen.view.kind == "front", "no edition on the reader: it opens by itself")
    check(status(screen) == nil, "and nothing to tap")
    paint(screen, "the edition that came")
    -- Closed while waiting for the Wi-Fi: dropped
    network.connected, network.pending = false, {}
    runs = #net.runs
    byHand(screen, "download")
    check(status(screen) == S.wifi, "waiting")
    NewsScreen.close()
    check(#scheduled == 0, "closed: nothing scheduled")
    network.connected = true
    network.pending[1]()
    check(#net.runs == runs, "a callback after the close: nothing")
    print("empty: ok")

    -- Nothing secret shown or logged -----------------------------------------------------------------
    check(#said > 50, "the lines looked at: " .. #said)
    for _i, list in ipairs{ said, logged } do
        for _j, line in ipairs(list) do
            local lower = line:lower()
            check(not line:find(TOKEN, 1, true) and not lower:find("casa.example", 1, true)
                and not lower:find("casaexample", 1, true), "nothing secret: " .. line)
        end
    end
    for _i, line in ipairs(logged) do
        check(not line:find("Bearer", 1, true) or line:find("‹…›", 1, true), "scrubbed: " .. line)
    end
    print("secrets: ok")
end

local done, err = xpcall(trial, debug.traceback)
check(done, tostring(err))
cleanup()
check(not ran(os.execute("test -e " .. quote(ROOT))), "the trial's folder taken away")
print("ok")
