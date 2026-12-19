-- PocKoBook: the News app's folder of editions on the reader (pockobook/newsstore.lua), on a
-- real folder of the Mac's, made beside the file os.tmpname() names and taken away at the
-- end (nothing of it is written in the repository): a download's folder put together and
-- committed, one with a photo missing or of another edition, one left behind, an edition cut
-- short, names that would leave the folder, twelve editions pruned (to the newest, KEEP, or
-- to more, one or a list of others kept besides, or to the one open alone), an edition
-- replaced, what isn't the store's (a folder "appunti", a file "nota.log", a probe's "sonda")
-- never touched, and the app's state with its read marks (kept across a store opened again,
-- dropped for the articles not listed, an odd one ignored). The ids listed without reading
-- any edition, whether a photo is there without reading it, and where a photo the reader has
-- already is in another whole edition (findPhoto: never in a download's folder, a folder
-- without its edition, the edition asked about, over its cap, nor for a name that isn't a
-- photo's). The files go through a stand-in for the reader's (lfs and os), whose rename fails
-- onto a name that is there, as FAT's does.
-- From the repository's root:   luajit prove/prova-news-cartella.lua

local Fake = dofile("prove/finto-koreader.lua")
Fake.install()
local json = package.loaded["json"]

local warned = {} -- the log's warnings
package.loaded["logger"] = {
    info = function() end,
    dbg = function() end,
    warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        warned[#warned + 1] = table.concat(parts, " ")
    end,
}

-- The app's state: KOReader's LuaSettings as far as the store uses it, a file's data kept
-- only when flushed; open fails while `unreadable` is set
local saved, opened, unreadable = {}, 0, false
package.loaded["luasettings"] = {
    open = function(_self, path)
        opened = opened + 1
        if unreadable then error("cannot read " .. path) end
        local data = {}
        for k, v in pairs(saved[path] or {}) do data[k] = v end
        return {
            readSetting = function(_s, k) return data[k] end,
            saveSetting = function(_s, k, v) data[k] = v end,
            flush = function()
                saved[path] = {}
                for k, v in pairs(data) do saved[path][k] = v end
            end,
        }
    end,
}

local NewsEdition = require("pockobook/newsedition")

-- A real folder of the Mac's ------------------------------------------------------------------
local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
local function ran(status) return status == 0 or status == true end
local base = os.tmpname()
os.remove(base)
local ROOT = base .. "-news"
assert(ran(os.execute("mkdir " .. quote(ROOT))), "a folder for the trial")

local function cleanup()
    if ROOT:match("^/.+/lua_[%w_]+%-news$") then os.execute("rm -rf " .. quote(ROOT)) end
end

local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        cleanup()
        os.exit(1)
    end
end

-- Everything after this runs in trial(), so that the folder is taken away whatever stops it
local function trial()
    -- The reader's files, as lfs and os give them, with a count of what is asked of them
    local asked = 0
    local fs = {}
    function fs.list(dir)
        asked = asked + 1
        local pipe = io.popen("ls -1A " .. quote(dir) .. " 2>/dev/null")
        local names = {}
        for line in pipe:lines() do names[#names + 1] = line end
        pipe:close()
        return names
    end
    function fs.mode(path)
        asked = asked + 1
        if ran(os.execute("test -d " .. quote(path))) then return "directory" end
        if ran(os.execute("test -e " .. quote(path))) then return "file" end
    end
    function fs.mkdir(path)
        asked = asked + 1
        return ran(os.execute("mkdir " .. quote(path) .. " 2>/dev/null")) or nil
    end
    function fs.rmdir(path)
        asked = asked + 1
        return ran(os.execute("rmdir " .. quote(path) .. " 2>/dev/null")) or nil
    end
    function fs.remove(path)
        asked = asked + 1
        return os.remove(path)
    end
    -- FAT's: nothing may be at the new name (a POSIX rename goes over an empty folder)
    function fs.rename(from, to)
        asked = asked + 1
        if fs.mode(to) then return nil, "exists" end
        return os.rename(from, to)
    end

    -- Files written and read in the trial, around the store
    local function write(path, bytes)
        local file = assert(io.open(path, "wb"))
        file:write(bytes)
        file:close()
    end
    local function slurp(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local data = file:read("*a")
        file:close()
        return data
    end
    local function names(dir)
        local out = fs.list(dir)
        table.sort(out)
        return table.concat(out, " ")
    end

    -- Editions: the server's example, as another id, with or without its photos --------------------
    local example = assert(slurp("server/tests/news_fixtures/edizione-esempio.json"))
    local PHOTOS = {}
    for _id, article in pairs(assert(NewsEdition.read(example)).by_id) do
        if article.photo then PHOTOS[#PHOTOS + 1] = article.photo.file end
    end
    table.sort(PHOTOS)
    check(#PHOTOS == 7, "the example has seven photos")

    local function edition(id, change)
        local e = json.decode(example)
        e.id = id
        if change then change(e) end
        return json.encode(e)
    end
    local function noPhotos(e)
        for _i, article in ipairs(e.articles) do article.photo = json.null end
    end
    local function onlyPhoto(file) -- the change: only `file` kept among the photos
        return function(e)
            for _i, article in ipairs(e.articles) do
                if article.photo and article.photo.file ~= file then article.photo = json.null end
            end
        end
    end
    local function bytes(id, file) return "\255\216\255" .. id .. "/" .. file end

    local NewsStore = require("pockobook/newsstore")
    local DIR = ROOT .. "/pockobook-news"
    local STATE = ROOT .. "/pockobook-news-stato.lua"
    local store = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }

    -- Puts an edition together and commits it
    local function install(st, id, text, photos)
        local tmp = assert(st:begin(id))
        assert(st:put(tmp, "edizione.json", text))
        for _i, file in ipairs(photos or {}) do assert(st:put(tmp, file, bytes(id, file))) end
        return st:commit(tmp)
    end
    -- The editions on the reader that read, most recent first
    local function loadable(st)
        local out = {}
        for _i, id in ipairs(st:ids()) do
            if st:load(id) then out[#out + 1] = id end
        end
        return out
    end
    local function ids(st) return table.concat(loadable(st), " ") end

    -- Names, before anything is there ------------------------------------------------------------
    check(NewsStore.KEEP == 1, "KEEP: one edition")
    check(NewsStore.list == nil, "no list: nothing reads every edition")
    local ID = "2026-12-15-0630"
    check(store:partial(ID) == DIR .. "/" .. ID .. ".parziale", "partial: the download's folder")
    check(store:partial("../" .. ID) == nil and store:partial("appunti") == nil and store:partial(nil) == nil,
        "partial: nil for a name that isn't an edition's")
    check(fs.mode(DIR) == nil, "partial makes nothing")
    check(#store:ids() == 0, "no folder: no edition")
    check(store:findPhoto("1a22ffeee0ad.jpg") == nil, "no folder: no photo found")
    local result, why = store:load(ID)
    check(result == nil and why == "missing", "load of nothing: missing, " .. tostring(why))
    check(select(2, store:load("../x")) == "bad_id", "load of a name that isn't an id: bad_id")
    check(select(2, store:begin("2026-12-15")) == "bad_id", "begin of a name that isn't an id: bad_id")
    check(fs.mode(DIR) == nil, "nothing made for it")
    print("names: ok")

    -- A whole round ----------------------------------------------------------------------------------
    local tmp = store:begin(ID)
    check(tmp == store:partial(ID) and fs.mode(tmp) == "directory", "begin makes the download's folder")
    check(store:put(tmp, "edizione.json", example) == true, "put the edition")
    for _i, file in ipairs(PHOTOS) do check(store:put(tmp, file, bytes(ID, file)) == true, "put " .. file) end
    check(ids(store) == "", "a download's folder isn't listed")
    check(store:commit(tmp) == ID, "commit")
    check(fs.mode(tmp) == nil and fs.mode(DIR .. "/" .. ID) == "directory", "the folder renamed")
    local listed = store:load(ID)
    check(ids(store) == ID and listed.made == 1797312600 and listed.kind == "morning" and listed.count == 9,
        "listed: id, made, kind, count")
    check(names(DIR .. "/" .. ID) == "1a22ffeee0ad.foto 491adf45b625.foto 6ede8938e054.foto 75a5b069646b.foto "
        .. "78f9026f5ea0.foto 93757b608936.foto e9638f487213.foto edizione.json", "photos saved as .foto: " .. names(DIR .. "/" .. ID))
    local loaded = store:load(ID)
    check(loaded and loaded.id == ID and loaded.count == 9, "load")
    check(store:photo(ID, "1a22ffeee0ad.jpg") == bytes(ID, "1a22ffeee0ad.jpg"), "photo")
    check(store:photo(ID, "000000000000.jpg") == nil, "photo not there: nil")
    check(store:photo("2026-12-14-0630", "1a22ffeee0ad.jpg") == nil, "photo of an edition not there: nil")
    print("round: ok")

    -- Refused commits ------------------------------------------------------------------------------
    local ID2 = "2026-12-15-1830"
    tmp = assert(store:begin(ID2))
    assert(store:put(tmp, "edizione.json", edition(ID2)))
    for i = 2, #PHOTOS do assert(store:put(tmp, PHOTOS[i], "x")) end
    result, why = store:commit(tmp)
    check(result == nil and why == "no_photo", "a named photo missing: refused, " .. tostring(why))
    check(ids(store) == ID and fs.mode(DIR .. "/" .. ID2) == nil, "nothing of it listed")
    store:discard(tmp)
    check(fs.mode(tmp) == nil, "discard takes the download's folder away")

    tmp = assert(store:begin(ID2))
    assert(store:put(tmp, "edizione.json", edition(ID, noPhotos)))
    check(select(2, store:commit(tmp)) == "wrong_id", "an edition of another id: wrong_id")
    check(ids(store) == ID and store:load(ID).count == 9, "the other edition untouched")
    store:discard(tmp)

    tmp = assert(store:begin(ID2))
    check(select(2, store:commit(tmp)) == "missing", "no edizione.json: missing")
    assert(store:put(tmp, "edizione.json", edition(ID2, noPhotos):sub(1, -30)))
    check(select(2, store:commit(tmp)) == "bad_json", "edizione.json cut short: bad_json")
    assert(store:put(tmp, "edizione.json", edition(ID2, function(e) e.v = 2 end)))
    check(select(2, store:commit(tmp)) == "bad_version", "a newer edition: bad_version")
    store:discard(tmp)
    check(select(2, store:commit(DIR .. "/appunti")) == "bad_tmp", "commit of a folder that isn't a download's: bad_tmp")
    check(select(2, store:commit(DIR .. "/" .. ID)) == "bad_tmp", "commit of an edition's folder: bad_tmp")
    check(select(2, store:commit(ROOT .. "/" .. ID2 .. ".parziale")) == "bad_tmp", "commit outside the store: bad_tmp")
    check(ids(store) == ID, "still one edition")
    print("refused: ok")

    -- put: only edizione.json and photos' names, within their caps ---------------------------------
    tmp = assert(store:begin(ID2))
    for _i, name in ipairs{ "../x.jpg", "../../settings.reader.lua", "x.jpg", "6ede8938e054.png", "6ede8938e054.foto",
                            "6ede8938e054.jpg/", "edizione.json.txt", "EDIZIONE.JSON", "settings.reader.lua",
                            "a/6ede8938e054.jpg", "6EDE8938E054.jpg", "6ede8938E054.jpg", "", 42 } do
        result, why = store:put(tmp, name, "x")
        check(result == nil and why == "bad_name", "put refuses " .. tostring(name) .. ": " .. tostring(why))
    end
    check(names(tmp) == "", "nothing written for them")
    check(select(2, store:put(DIR .. "/appunti", "edizione.json", "x")) == "bad_tmp", "put into a folder not a download's")
    check(select(2, store:put(DIR .. "/" .. ID, "6ede8938e054.jpg", "x")) == "bad_tmp", "put into an edition's folder")
    check(select(2, store:put(tmp, "6ede8938e054.jpg", ("x"):rep(4 * 1024 * 1024 + 1))) == "too_big", "a photo over 4 MB")
    check(select(2, store:put(tmp, "edizione.json", ("x"):rep(NewsEdition.MAX_BYTES + 1))) == "too_big",
        "an edition over MAX_BYTES")
    check(names(tmp) == "", "nothing written for them either")
    store:discard(tmp)
    print("put: ok")

    -- photo: a name that isn't a photo's opens nothing --------------------------------------------------
    local real_open, opens = io.open, 0
    io.open = function(...) opens = opens + 1 return real_open(...) end
    asked = 0
    for _i, file in ipairs{ "../../settings.reader.lua", "../" .. ID .. "/edizione.json", "edizione.json",
                            "1a22ffeee0ad.foto", "1a22ffeee0ad", "/etc/passwd", "1a22ffeee0ad.jpg\0", 42,
                            "1A22FFEEE0AD.jpg" } do -- capitals: the same file as small letters on FAT
        check(store:photo(ID, file) == nil, "photo refuses " .. tostring(file))
        check(store:hasPhoto(ID, file) == false, "hasPhoto refuses " .. tostring(file))
    end
    check(store:photo("../..", "1a22ffeee0ad.jpg") == nil and store:photo(nil, "1a22ffeee0ad.jpg") == nil,
        "photo refuses an edition that isn't one")
    check(store:hasPhoto("../..", "1a22ffeee0ad.jpg") == false, "hasPhoto too")
    check(opens == 0 and asked == 0, "nothing opened nor asked of the files for them")
    io.open = real_open
    -- hasPhoto: whether photo would give its bytes, nothing read
    local reads = 0
    io.open = function(...)
        local file = real_open(...)
        if not file then return file end
        return setmetatable({}, { __index = function(_t, k)
            local v = file[k]
            if type(v) ~= "function" then return v end
            return function(_self, ...)
                if k == "read" then reads = reads + 1 end
                return v(file, ...)
            end
        end })
    end
    local there = store:hasPhoto(ID, "1a22ffeee0ad.jpg")
    local gone = store:hasPhoto(ID, "000000000000.jpg")
    io.open = real_open
    check(there == true and gone == false and reads == 0, "hasPhoto: there or not, nothing read: " .. reads)
    -- At 4 MB a photo is read; over, it is as if missing
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", ("p"):rep(4 * 1024 * 1024))
    check(#(store:photo(ID, "1a22ffeee0ad.jpg") or "") == 4 * 1024 * 1024, "a photo of 4 MB is read")
    check(store:hasPhoto(ID, "1a22ffeee0ad.jpg") == true, "hasPhoto: 4 MB, there")
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", ("p"):rep(4 * 1024 * 1024 + 1))
    check(store:photo(ID, "1a22ffeee0ad.jpg") == nil, "a photo over 4 MB: nil")
    check(store:hasPhoto(ID, "1a22ffeee0ad.jpg") == false, "hasPhoto: over 4 MB, not there")
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", bytes(ID, "1a22ffeee0ad.jpg"))
    print("photo: ok")

    -- findPhoto: a photo the reader has in another whole edition ------------------------------------
    local OTHER_ID = "2026-12-20-0630"
    for _i, file in ipairs(PHOTOS) do
        check(store:findPhoto(file, OTHER_ID) == DIR .. "/" .. ID .. "/" .. file:sub(1, 12) .. ".foto",
            "findPhoto " .. file .. ": in the edition on the reader")
    end
    check(store:findPhoto(PHOTOS[1]) == DIR .. "/" .. ID .. "/" .. PHOTOS[1]:sub(1, 12) .. ".foto",
        "findPhoto with no edition passed over: found")
    check(store:findPhoto(PHOTOS[1], ID) == nil, "findPhoto: not in the edition it is asked for")
    check(store:findPhoto("000000000000.jpg", OTHER_ID) == nil, "findPhoto: a photo no edition has")
    -- Over its cap: as if it weren't there; at the cap, found
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", ("p"):rep(4 * 1024 * 1024 + 1))
    check(store:findPhoto("1a22ffeee0ad.jpg", OTHER_ID) == nil, "findPhoto: over 4 MB, not found")
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", ("p"):rep(4 * 1024 * 1024))
    check(store:findPhoto("1a22ffeee0ad.jpg", OTHER_ID), "findPhoto: 4 MB, found")
    write(DIR .. "/" .. ID .. "/1a22ffeee0ad.foto", bytes(ID, "1a22ffeee0ad.jpg"))
    -- Only in whole editions: not in a download's folder, nor in a folder named as an edition
    -- with no edizione.json (one being taken away), nor in one whose edizione.json is over its cap
    local LONE = "abcdefabcdef.jpg"
    local download = assert(store:begin(OTHER_ID))
    assert(store:put(download, LONE, bytes(OTHER_ID, LONE)))
    assert(store:put(download, "edizione.json", edition(OTHER_ID, onlyPhoto("none"))))
    check(store:findPhoto(LONE) == nil, "findPhoto: never in a download's folder")
    store:discard(download)
    local GOING = DIR .. "/2026-12-19-0630"
    assert(fs.mkdir(GOING))
    write(GOING .. "/abcdefabcdef.foto", bytes("x", LONE))
    check(store:findPhoto(LONE) == nil, "findPhoto: never in a folder without its edizione.json")
    write(GOING .. "/edizione.json", ("x"):rep(NewsEdition.MAX_BYTES + 1))
    check(store:findPhoto(LONE) == nil, "findPhoto: never in a folder whose edizione.json is over its cap")
    os.execute("rm -rf " .. quote(GOING))
    -- A name that isn't a photo's: refused before anything is opened or asked
    io.open = function(...) opens = opens + 1 return real_open(...) end
    opens, asked = 0, 0
    for _i, file in ipairs{ "../../settings.reader.lua", "../" .. ID .. "/edizione.json", "edizione.json",
                            "1a22ffeee0ad.foto", "1a22ffeee0ad", "/etc/passwd", "1a22ffeee0ad.jpg\0", 42, false,
                            "1A22FFEEE0AD.jpg", "../1a22ffeee0ad.jpg" } do
        check(store:findPhoto(file, OTHER_ID) == nil, "findPhoto refuses " .. tostring(file))
    end
    io.open = real_open
    check(opens == 0 and asked == 0, "nothing opened nor asked of the files for them")
    print("findPhoto: ok")

    -- A download's folder left behind, an edition broken ---------------------------------------------
    local LEFT = "2026-12-16-1830"
    tmp = assert(store:begin(LEFT))
    assert(store:put(tmp, "edizione.json", edition(LEFT, noPhotos)))
    assert(store:put(tmp, PHOTOS[1], "half"))
    check(ids(store) == ID, "a download's folder left: not listed")
    write(tmp .. "/.DS_Store", "mac")
    write(tmp .. "/._edizione.json", "mac")
    local again = store:begin(LEFT)
    check(again == tmp and names(tmp) == "", "begin again: the old one's files gone, macOS's too")
    -- Checked as commit checks it, then left: the app stopped before the rename
    assert(store:put(tmp, "edizione.json", edition(LEFT, function(e) noPhotos(e) e.kind = "evening" end)))
    -- Left half way: no edizione.json
    local HALF = "2026-12-16-1200"
    local half = assert(store:begin(HALF))
    assert(store:put(half, PHOTOS[1], "half"))
    -- Left with its edizione.json cut short
    local CUT = "2026-12-16-1300"
    local cut = assert(store:begin(CUT))
    assert(store:put(cut, "edizione.json", edition(CUT, noPhotos):sub(1, 300)))
    -- Left whole but for a photo over its cap
    local FAT = "2026-12-16-1400"
    local fat = assert(store:begin(FAT))
    assert(store:put(fat, "edizione.json", edition(FAT, onlyPhoto(PHOTOS[1]))))
    write(fat .. "/" .. PHOTOS[1]:gsub("%.jpg$", ".foto"), ("p"):rep(4 * 1024 * 1024 + 1))
    -- Left whole, for an edition that is there
    local over = assert(store:begin(ID))
    assert(store:put(over, "edizione.json", edition(ID, function(e) noPhotos(e) e.kind = "extra" end)))

    local BROKEN = "2026-12-16-0630"
    assert(fs.mkdir(DIR .. "/" .. BROKEN))
    write(DIR .. "/" .. BROKEN .. "/edizione.json", edition(BROKEN, noPhotos):sub(1, 500))
    check(ids(store) == ID, "an edition cut short: not listed")
    result, why = store:load(BROKEN)
    check(result == nil and why == "bad_json", "load says why: " .. tostring(why))
    local NEWER = "2026-12-17-0630"
    assert(fs.mkdir(DIR .. "/" .. NEWER))
    write(DIR .. "/" .. NEWER .. "/edizione.json", edition(NEWER, function(e) noPhotos(e) e.v = 2 end))
    check(ids(store) == ID and select(2, store:load(NEWER)) == "bad_version", "a newer version: not listed, bad_version")
    local OTHER = "2026-12-17-1830"
    assert(fs.mkdir(DIR .. "/" .. OTHER))
    write(DIR .. "/" .. OTHER .. "/edizione.json", edition(ID, noPhotos))
    check(ids(store) == ID and select(2, store:load(OTHER)) == "wrong_id", "a folder holding another edition: wrong_id")
    local HUGE = "2026-12-18-0630"
    assert(fs.mkdir(DIR .. "/" .. HUGE))
    write(DIR .. "/" .. HUGE .. "/edizione.json", ("x"):rep(NewsEdition.MAX_BYTES + 1))
    check(ids(store) == ID and select(2, store:load(HUGE)) == "missing", "edizione.json over its cap: as if missing")
    write(DIR .. "/2026-12-18-1830", edition("2026-12-18-1830", noPhotos))
    check(ids(store) == ID, "a file named as an edition: not listed")
    -- The ids alone: the folders load would read, newest first, none of them read
    local decoded, decode = 0, NewsEdition.read
    NewsEdition.read = function(...) decoded = decoded + 1 return decode(...) end
    local cheap = store:ids()
    NewsEdition.read = decode
    check(table.concat(cheap, " ") == table.concat({ OTHER, NEWER, BROKEN, ID }, " ") and decoded == 0,
        "ids: every folder with an edizione.json within its cap, newest first, nothing read: "
        .. table.concat(cheap, " ") .. " (" .. decoded .. " read)")

    -- What isn't the store's, with names in it that would be if it were
    assert(fs.mkdir(DIR .. "/appunti"))
    write(DIR .. "/appunti/edizione.json", "mine")
    write(DIR .. "/appunti/6ede8938e054.foto", "mine")
    write(DIR .. "/nota.log", "mine")
    assert(fs.mkdir(DIR .. "/sonda"))
    write(DIR .. "/sonda/prova.foto", "mine")
    assert(fs.mkdir(DIR .. "/appunti.parziale"))
    write(DIR .. "/appunti.parziale/edizione.json", "mine")
    write(DIR .. "/.DS_Store", "mine")
    write(DIR .. "/appunti/.DS_Store", "mine")
    local function untouched()
        return slurp(DIR .. "/appunti/edizione.json") == "mine" and slurp(DIR .. "/appunti/6ede8938e054.foto") == "mine"
            and slurp(DIR .. "/nota.log") == "mine" and slurp(DIR .. "/sonda/prova.foto") == "mine"
            and slurp(DIR .. "/appunti.parziale/edizione.json") == "mine" and slurp(DIR .. "/.DS_Store") == "mine"
            and slurp(DIR .. "/appunti/.DS_Store") == "mine"
    end

    check(ids(store) == ID, "no download's folder listed before sweep")
    store:sweep()
    check(fs.mode(tmp) == nil and ids(store) == LEFT .. " " .. ID and store:load(LEFT).kind == "evening",
        "sweep finishes a download that passes commit's check: " .. ids(store))
    check(fs.mode(half) == nil and fs.mode(DIR .. "/" .. HALF) == nil, "sweep takes away one with no edizione.json")
    check(fs.mode(cut) == nil and fs.mode(DIR .. "/" .. CUT) == nil, "and one cut short")
    check(fs.mode(fat) == nil and fs.mode(DIR .. "/" .. FAT) == nil, "and one with a photo over its cap")
    check(fs.mode(over) == nil and store:load(ID).kind == "morning" and store:photo(ID, PHOTOS[1]),
        "and one whose edition is there, which stays as it was")
    check(fs.mode(DIR .. "/" .. BROKEN) == "directory", "sweep leaves an edition's folder, even broken")
    check(untouched(), "sweep leaves appunti, nota.log, sonda, appunti.parziale and a .DS_Store")
    os.execute("rm -rf " .. quote(DIR .. "/" .. LEFT)) -- the trial's own: the rest wants one edition
    print("left and broken: ok")

    -- An edition replaced: FAT can't rename over a folder -------------------------------------------------
    local function onePhoto(e) -- extra, with PHOTOS[2] only
        e.kind = "extra"
        onlyPhoto(PHOTOS[2])(e)
    end
    write(DIR .. "/" .. ID .. "/.DS_Store", "mac")
    write(DIR .. "/" .. ID .. "/._1a22ffeee0ad.foto", "mac")
    local result_id, reason = install(store, ID, edition(ID, onePhoto), { PHOTOS[2] })
    check(result_id == ID, "commit over an edition: " .. tostring(reason))
    check(ids(store) == ID and store:load(ID).kind == "extra", "the new one listed")
    check(names(DIR .. "/" .. ID) == PHOTOS[2]:gsub("%.jpg$", ".foto") .. " edizione.json",
        "the old one's photos and macOS's files gone: " .. names(DIR .. "/" .. ID))
    check(fs.mode(store:partial(ID)) == nil, "no download's folder left")
    -- A file not the store's in the old one: it stays whole, the new one isn't committed
    write(DIR .. "/" .. ID .. "/leggimi.log", "mine")
    warned = {}
    tmp = assert(store:begin(ID))
    assert(store:put(tmp, "edizione.json", edition(ID, noPhotos)))
    result, why = store:commit(tmp)
    check(result == nil and why == "not_replaced", "an edition with something else in it isn't replaced: " .. tostring(why))
    local first = store:load(ID)
    check(first and first.kind == "extra" and store:photo(ID, PHOTOS[2]) == bytes(ID, PHOTOS[2]), "the old one whole")
    check(#warned == 1 and warned[1]:find("leggimi.log", 1, true), "a line in the log, with the cause: " .. tostring(warned[1]))
    store:discard(tmp)
    os.remove(DIR .. "/" .. ID .. "/leggimi.log")
    check(untouched(), "commit leaves what isn't the store's")
    print("replaced: ok")

    -- Twelve editions, pruned ---------------------------------------------------------------------------
    local PRUNE = ROOT .. "/potatura"
    local pruned = NewsStore.new{ dir = PRUNE, state_file = STATE, fs = fs }
    local twelve = {}
    for day = 10, 15 do
        for _i, hour in ipairs{ "0630", "1830" } do
            local id = string.format("2026-12-%02d-%s", day, hour)
            twelve[#twelve + 1] = id
            check(install(pruned, id, edition(id, function(e) e.made = 1797000000 + #twelve end), PHOTOS) == id, "install " .. id)
        end
    end
    check(#loadable(pruned) == 12, "twelve listed")
    check(ids(pruned) == "2026-12-15-1830 2026-12-15-0630 2026-12-14-1830 2026-12-14-0630 2026-12-13-1830 "
        .. "2026-12-13-0630 2026-12-12-1830 2026-12-12-0630 2026-12-11-1830 2026-12-11-0630 2026-12-10-1830 "
        .. "2026-12-10-0630", "most recent first, by name: " .. ids(pruned))
    -- The clock of the reader wrong: the order is the names'
    write(PRUNE .. "/2026-12-10-1830/edizione.json", edition("2026-12-10-1830", function(e) e.made = 2000000000 end))
    check(loadable(pruned)[11] == "2026-12-10-1830", "a made in the future doesn't move it")
    assert(fs.mkdir(PRUNE .. "/appunti"))
    write(PRUNE .. "/appunti/edizione.json", "mine")
    write(PRUNE .. "/nota.log", "mine")
    assert(fs.mkdir(PRUNE .. "/sonda"))
    write(PRUNE .. "/sonda/edizione.json", "mine")
    write(PRUNE .. "/.DS_Store", "mine")
    -- The oldest with what macOS leaves on a volume it has had mounted
    write(PRUNE .. "/2026-12-10-0630/.DS_Store", "mac")
    write(PRUNE .. "/2026-12-10-0630/._edizione.json", "mac")
    write(PRUNE .. "/2026-12-10-0630/._1a22ffeee0ad.foto", "mac")
    -- An old edition with a file not the store's in it
    write(PRUNE .. "/2026-12-10-1830/leggimi.log", "mine")
    warned = {}

    pruned:prune(10, "2026-12-10-0630")
    check(ids(pruned) == "2026-12-15-1830 2026-12-15-0630 2026-12-14-1830 2026-12-14-0630 2026-12-13-1830 "
        .. "2026-12-13-0630 2026-12-12-1830 2026-12-12-0630 2026-12-11-1830 2026-12-11-0630 2026-12-10-0630",
        "prune(10, the oldest): the ten most recent and that one, " .. ids(pruned))
    check(names(PRUNE .. "/2026-12-10-1830") == "leggimi.log", "the old edition with a file not the store's: emptied of the store's, left")
    check(#warned == 1 and warned[1]:find("2026-12-10-1830", 1, true), "a line in the log for it")
    pruned:prune(10)
    check(ids(pruned) == "2026-12-15-1830 2026-12-15-0630 2026-12-14-1830 2026-12-14-0630 2026-12-13-1830 "
        .. "2026-12-13-0630 2026-12-12-1830 2026-12-12-0630 2026-12-11-1830 2026-12-11-0630",
        "prune(10): the ten most recent, " .. ids(pruned))
    check(fs.mode(PRUNE .. "/2026-12-10-0630") == nil, "the oldest gone, folder, .DS_Store and ._* and all")
    check(slurp(PRUNE .. "/appunti/edizione.json") == "mine" and slurp(PRUNE .. "/nota.log") == "mine"
        and slurp(PRUNE .. "/sonda/edizione.json") == "mine" and slurp(PRUNE .. "/.DS_Store") == "mine",
        "prune leaves appunti, nota.log, sonda and the store's folder's .DS_Store")
    check(slurp(PRUNE .. "/2026-12-10-1830/leggimi.log") == "mine", "and the file not the store's")
    -- A list to keep besides the most recent (the edition open, the one just committed); a name
    -- in it that is no edition's is passed over
    pruned:prune(3, { "2026-12-11-0630", "2026-12-13-0630", "appunti", "../fuori" })
    check(ids(pruned) == "2026-12-15-1830 2026-12-15-0630 2026-12-14-1830 2026-12-13-0630 2026-12-11-0630",
        "prune(3, a list of two): " .. ids(pruned))
    check(slurp(PRUNE .. "/appunti/edizione.json") == "mine", "a name in the list not an edition's: nothing of it")
    pruned:prune(3, "2026-12-11-0630")
    check(ids(pruned) == "2026-12-15-1830 2026-12-15-0630 2026-12-14-1830 2026-12-11-0630", "prune(3, one)")
    -- KEEP: the newest, and the one open besides (an edition opened that isn't the newest)
    pruned:prune(nil, { "2026-12-11-0630", "2026-12-14-1830" })
    check(ids(pruned) == "2026-12-15-1830 2026-12-14-1830 2026-12-11-0630", "prune(KEEP, two): " .. ids(pruned))
    pruned:prune(nil, "2026-12-11-0630")
    check(ids(pruned) == "2026-12-15-1830 2026-12-11-0630", "prune(KEEP, the one open): the newest and it, "
        .. ids(pruned))
    -- None by recency: the one open alone, even older than the newest
    pruned:prune(0, "2026-12-11-0630")
    check(ids(pruned) == "2026-12-11-0630", "prune(0, the one open): it alone, " .. ids(pruned))
    pruned:prune()
    check(ids(pruned) == "2026-12-11-0630", "prune(): KEEP, the one left")
    pruned:prune(0)
    check(ids(pruned) == "", "prune(0): none")
    check(untouched(), "nothing of the other folder's touched")
    print("prune: ok")

    -- Failures: one operation on one path fails -----------------------------------------------------
    local FAULTS = ROOT .. "/guasti"
    local good = NewsStore.new{ dir = FAULTS, fs = fs }
    -- The reader's files, but `fail[op]` fails on that path (rename: on the name it moves)
    local function faulty(fail)
        local out = {}
        for op, real in pairs(fs) do
            out[op] = function(path, ...)
                if fail[op] == path then return nil, "injected" end
                return real(path, ...)
            end
        end
        return NewsStore.new{ dir = FAULTS, fs = out }
    end
    -- Every edition listed is whole: its edition read, each photo it names there
    local function noHalf()
        for _i, id in ipairs(loadable(good)) do
            for _id, article in pairs(good:load(id).by_id) do
                if article.photo and not good:photo(id, article.photo.file) then return false end
            end
        end
        return true
    end
    local F = "2026-12-20-0630"
    local folder = FAULTS .. "/" .. F
    local FILES = { "edizione.json" }
    for _i, file in ipairs(PHOTOS) do FILES[#FILES + 1] = (file:gsub("%.jpg$", ".foto")) end

    -- Whichever single removal fails, nothing is listed with something missing (finding 1)
    for _i, file in ipairs(FILES) do
        local installed, reason_now = install(good, F, edition(F), PHOTOS)
        check(installed == F, "installed for " .. file .. ": " .. tostring(reason_now))
        warned = {}
        faulty{ remove = folder .. "/" .. file }:prune(0)
        local listed_now = ids(good)
        check(noHalf(), "prune, the removal of " .. file .. " failing: nothing listed half")
        check(listed_now == (file == "edizione.json" and F or ""), "listed only if whole: " .. file .. " -> " .. listed_now)
        check(#warned == 1 and warned[1]:find(file, 1, true), "one line in the log, with the cause: " .. tostring(warned[1]))
        if file == "edizione.json" then
            check(names(folder) == table.concat(FILES, " "):gsub("^edizione.json (.*)$", "%1 edizione.json"),
                "edizione.json staying, nothing else removed: " .. names(folder))
        end
        good:prune(0)
        check(fs.mode(folder) == nil, "taken away once nothing fails")
    end
    -- The same for an edition replaced
    for _i, file in ipairs(FILES) do
        local installed, reason_now = install(good, F, edition(F), PHOTOS)
        check(installed == F, "installed for " .. file .. ": " .. tostring(reason_now))
        local broken = faulty{ remove = folder .. "/" .. file }
        local partial = assert(broken:begin(F))
        assert(broken:put(partial, "edizione.json", edition(F, noPhotos)))
        warned = {}
        result, why = broken:commit(partial)
        check(result == nil and why == "not_replaced", "commit, the removal of " .. file .. " failing: " .. tostring(why))
        check(noHalf() and ids(good) == (file == "edizione.json" and F or ""), "nothing listed half: " .. file)
        check(#warned == 1 and warned[1]:find(file, 1, true), "one line in the log: " .. tostring(warned[1]))
        good:sweep() -- its <id> is there: the download goes
        check(fs.mode(partial) == nil and noHalf(), "sweep after it")
        good:prune(0)
    end
    print("failed removal: ok")

    -- rmdir failing: the folder stays empty, not listed, one line
    check(install(good, F, edition(F), PHOTOS) == F, "installed")
    warned = {}
    faulty{ rmdir = folder }:prune(0)
    check(names(folder) == "" and ids(good) == "", "rmdir failing: an empty folder, not listed")
    check(#warned == 1 and warned[1]:find("folder not removed", 1, true), "one line: " .. tostring(warned[1]))
    good:prune(0)
    -- A folder that can't be listed is touched in nothing (finding 4)
    check(install(good, F, edition(F), PHOTOS) == F, "installed")
    warned = {}
    faulty{ list = folder }:prune(0)
    check(ids(good) == F and noHalf() and #fs.list(folder) == #PHOTOS + 1,
        "a folder not listed: prune leaves it whole")
    check(#warned == 1 and warned[1]:find("not listed", 1, true), "one line: " .. tostring(warned[1]))
    local blind = faulty{ list = folder }
    local partial = assert(blind:begin(F))
    assert(blind:put(partial, "edizione.json", edition(F, noPhotos)))
    warned = {}
    check(select(2, blind:commit(partial)) == "not_replaced" and ids(good) == F and noHalf() and #fs.list(folder) == #PHOTOS + 1,
        "a folder not listed: commit leaves it whole")
    check(#warned == 1 and warned[1]:find("not replaced (not listed)", 1, true), "one line: " .. tostring(warned[1]))
    good:discard(partial)
    good:prune(0)
    print("folder: ok")

    -- begin: not_cleared, not_made; put: not_written; commit: not_renamed (finding 6)
    partial = assert(good:begin(F))
    assert(good:put(partial, "edizione.json", edition(F)))
    assert(good:put(partial, PHOTOS[1], "x"))
    warned = {}
    result, why = faulty{ remove = partial .. "/edizione.json" }:begin(F)
    check(result == nil and why == "not_cleared", "an old download that can't go: not_cleared, " .. tostring(why))
    check(names(partial) == PHOTOS[1]:gsub("%.jpg$", ".foto") .. " edizione.json" and ids(good) == "",
        "left as it was, not listed")
    check(#warned == 1, "one line")
    result, why = faulty{ remove = partial .. "/" .. PHOTOS[1]:gsub("%.jpg$", ".foto") }:begin(F)
    check(result == nil and why == "not_cleared" and names(partial) == PHOTOS[1]:gsub("%.jpg$", ".foto"),
        "a photo that can't go: not_cleared, edizione.json gone")
    good:discard(partial)
    check(fs.mode(partial) == nil, "discarded")

    result, why = faulty{ mkdir = good:partial(F) }:begin(F)
    check(result == nil and why == "not_made" and fs.mode(good:partial(F)) == nil, "mkdir failing: not_made, nothing there")

    partial = assert(good:begin(F))
    local target = partial .. "/edizione.json"
    io.open = function(path, mode) if path == target then return nil, "injected" end return real_open(path, mode) end
    result, why = good:put(partial, "edizione.json", edition(F))
    io.open = real_open
    check(result == nil and why == "not_written" and fs.mode(target) == nil, "not opened: not_written, nothing there")
    io.open = function(path, mode)
        local file = real_open(path, mode)
        if path ~= target then return file end
        return { write = function() return nil, "disk full" end, close = function() return file:close() end }
    end
    result, why = good:put(partial, "edizione.json", edition(F))
    io.open = real_open
    check(result == nil and why == "not_written" and fs.mode(target) == nil, "a write failing: not_written, the file gone")

    assert(good:put(partial, "edizione.json", edition(F)))
    for _i, file in ipairs(PHOTOS) do assert(good:put(partial, file, bytes(F, file))) end
    warned = {}
    result, why = faulty{ rename = partial }:commit(partial)
    check(result == nil and why == "not_renamed", "the rename failing: not_renamed, " .. tostring(why))
    check(names(partial) == table.concat(FILES, " "):gsub("^edizione.json (.*)$", "%1 edizione.json") and ids(good) == "",
        "the download left whole, not listed")
    check(#warned == 1, "one line")
    good:sweep()
    check(fs.mode(partial) == nil and ids(good) == F and noHalf(), "sweep finishes it")
    -- The same with an edition there: the old one goes, the rename fails, sweep finishes it
    partial = assert(good:begin(F))
    assert(good:put(partial, "edizione.json", edition(F, function(e) noPhotos(e) e.kind = "extra" end)))
    result, why = faulty{ rename = partial }:commit(partial)
    check(result == nil and why == "not_renamed" and ids(good) == "" and fs.mode(folder) == nil,
        "the old one gone, the new one not renamed")
    good:sweep()
    check(ids(good) == F and good:load(F).kind == "extra" and noHalf(), "sweep finishes the new one")
    good:prune(0)

    -- A file named as a download's folder: that id can't begin, with a line in the log
    assert(fs.mkdir(FAULTS) or fs.mode(FAULTS))
    write(good:partial(F), "mine")
    warned = {}
    result, why = good:begin(F)
    check(result == nil and why == "not_cleared" and slurp(good:partial(F)) == "mine", "a file <id>.parziale: not_cleared")
    check(#warned == 1 and warned[1]:find("not a folder", 1, true), "one line: " .. tostring(warned[1]))
    good:sweep()
    check(slurp(good:partial(F)) == "mine", "sweep leaves it")
    print("failures: ok")

    -- The state ------------------------------------------------------------------------------------
    opened = 0
    local stated = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    check(opened == 0, "the state file isn't opened before it's needed")
    check(stated:get("edition") == nil and opened == 1, "nothing kept yet: nil")
    stated:set("edition", ID)
    stated:set("page", 3)
    stated:set("job", "a1b2c3")
    check(stated:get("page") == 3 and opened == 1, "opened once")
    local later = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    check(later:get("edition") == ID and later:get("page") == 3 and later:get("job") == "a1b2c3", "kept in its file")
    later:set("job", nil)
    check(NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }:get("job") == nil, "a key taken away")
    unreadable = true
    local lost = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    check(lost:get("edition") == nil, "a state file that can't be read: an empty state")
    lost:set("page", 4)
    check(lost:get("page") == 4, "set still works, for the time the app runs")
    unreadable = false
    check(NewsStore.new{ dir = DIR, fs = fs }:get("page") == nil, "no state file: an empty state")
    print("state: ok")

    -- The read marks ---------------------------------------------------------------------------------
    local A, B, C = "6ede8938e054", "816520ca3fdc", "1a22ffeee0ad"
    saved[STATE] = { edition = ID, page = 1 }
    local marks = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    check(not marks:isRead(A), "an old state without read marks: nothing read")
    local function writes(fn)
        local before = saved[STATE]
        fn()
        return saved[STATE] ~= before
    end
    check(writes(function() marks:markRead(A) end) and marks:isRead(A) and not marks:isRead(B), "A marked read")
    check(NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }:isRead(A), "A read after the store is opened again")
    check(not writes(function() marks:markRead(A) end), "marked again: nothing written")
    check(saved[STATE].edition == ID and saved[STATE].page == 1, "the other keys kept")
    marks:markRead(B)
    marks:markRead(C)
    check(writes(function() marks:keepRead({ A, C }) end), "keepRead: written")
    local again = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    check(again:isRead(A) and not again:isRead(B) and again:isRead(C), "keepRead({A, C}) drops B")
    check(not writes(function() again:keepRead({ A, B, C }) end), "nothing to drop: nothing written")
    check(not writes(function() again:markRead("../x") end) and not again:isRead("../x"), "not an article's id: nothing")
    for _i, bad in ipairs{ "x", 3, true, { ["../x"] = true }, { [A:upper()] = true }, { [1] = A }, { [A] = "yes" } } do
        saved[STATE] = { read = bad }
        local odd = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
        local ok, err = pcall(function()
            check(not odd:isRead(A) and not odd:isRead("../x") and not odd:isRead(A:upper()), "a state's odd read: nothing read")
            odd:markRead(B)
            check(odd:isRead(B) and not odd:isRead(A), "marked over an odd read")
            local kept = saved[STATE].read
            check(type(kept) == "table" and kept[B] == true and kept["../x"] == nil and kept[A:upper()] == nil
                and kept[1] == nil and kept[A] == nil, "only the marks of articles' ids written")
            odd:keepRead({})
            check(not odd:isRead(B), "keepRead with no ids: nothing read")
        end)
        check(ok, "a state's read of " .. tostring(bad) .. " raises nothing: " .. tostring(err))
    end
    for _i, bad in ipairs{ "x", 3, true, { ["../x"] = true } } do
        saved[STATE] = { read = bad }
        local odd = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
        check(pcall(odd.keepRead, odd, { A }) and not odd:isRead(A), "keepRead over an odd read raises nothing")
        check(pcall(odd.keepRead, odd, "x") and pcall(odd.keepRead, odd, nil), "keepRead of no list raises nothing")
    end
    unreadable = true
    local lost_marks = NewsStore.new{ dir = DIR, state_file = STATE, fs = fs }
    lost_marks:markRead(A)
    check(lost_marks:isRead(A), "a state file that can't be read: marks kept while the app runs")
    unreadable = false
    print("read marks: ok")

    -- The reader's files, from lfs, when none are given ---------------------------------------------------
    local lfs_asked = 0
    local lfs = {
        dir = function(path)
            if fs.mode(path) ~= "directory" then error("cannot open " .. path) end
            local list = { ".", ".." }
            for _i, name in ipairs(fs.list(path)) do list[#list + 1] = name end
            local i = 0
            return function() i = i + 1 return list[i] end, {}
        end,
        mkdir = function(path) return fs.mkdir(path) end,
        rmdir = function(path) return fs.rmdir(path) end,
        attributes = function(path, what)
            assert(what == "mode", "only the mode is asked")
            return fs.mode(path)
        end,
    }
    package.loaded["libs/libkoreader-lfs"] = setmetatable({}, {
        __index = function(_t, k) lfs_asked = lfs_asked + 1 return lfs[k] end })
    local own = NewsStore.new{ dir = ROOT .. "/lfs", state_file = STATE }
    check(#own:ids() == 0, "no folder: no edition")
    check(install(own, ID, example, PHOTOS) == ID and ids(own) == ID, "a round on lfs")
    check(own:photo(ID, PHOTOS[1]) == bytes(ID, PHOTOS[1]), "photo on lfs")
    check(install(own, ID, edition(ID, noPhotos)) == ID and names(ROOT .. "/lfs/" .. ID) == "edizione.json", "replaced on lfs")
    own:begin(ID2)
    own:sweep()
    check(names(ROOT .. "/lfs") == ID, "sweep on lfs")
    own:prune(0)
    check(names(ROOT .. "/lfs") == "", "prune on lfs")
    check(lfs_asked > 0, "lfs was asked")
    print("lfs: ok")
end

local done, err = xpcall(trial, debug.traceback)
check(done, tostring(err))
cleanup()
check(not ran(os.execute("test -e " .. quote(ROOT))), "the trial's folder taken away")
