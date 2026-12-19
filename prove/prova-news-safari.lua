-- PocKoBook: the articles saved from Safari on the reader (pockobook/newssaved.lua), on a
-- real folder of the Mac's, made beside the file os.tmpname() names and taken away at the
-- end: the server's JSON read and checked, the wrong shapes refused; the collection joined to
-- an edition as its last theme, once, with the article shown kept; its folder, where a commit
-- takes the place of the collection there only once it is whole, and only pictures no article
-- names are taken away.
-- From the repository's root:   luajit prove/prova-news-safari.lua

local Fake = dofile("prove/finto-koreader.lua")
Fake.install()
local json = package.loaded["json"]
package.loaded["logger"] = { info = function() end, dbg = function() end, warn = function() end }

local NewsEdition = require("pockobook/newsedition")
local NewsSaved = require("pockobook/newssaved")

local function quote(path) return "'" .. path:gsub("'", "'\\''") .. "'" end
local function ran(status) return status == 0 or status == true end
local base = os.tmpname()
os.remove(base)
local ROOT = base .. "-safari"
local function cleanup()
    if ROOT:match("^/.+/lua_[%w_]+%-safari$") then os.execute("rm -rf " .. quote(ROOT)) end
end
local function check(ok, what)
    if not ok then
        io.stderr:write("FAILED: ", what, "\n")
        cleanup()
        os.exit(1)
    end
end

-- A collection as the server's `listing` makes it ------------------------------------------------
local A, B, C = "00000000a001", "00000000a002", "00000000a003"
local function file(n) return string.format("%012x.jpg", n) end
local function article(id, more)
    local a = { id = id, saved = 1797312600, title = "Titolo " .. id, outlet = "Il Sito",
        blocks = { { kind = "text", text = "Testo" } } }
    for k, v in pairs(more or {}) do a[k] = v end
    return a
end
local function listing(change)
    local obj = { version = 1, pending = 2, failed = { { id = "00000000f001", name = "ilsito.it" } },
        articles = {
            article(B, { photo = { file = file(1), w = 1200, h = 800 }, blocks = {
                { kind = "head", text = "Titoletto" }, { kind = "text", text = "Uno\ndue" }, { kind = "item", text = "voce" },
                { kind = "chart", file = file(2), w = 800, h = 600, caption = "Didascalia" },
                { kind = "chart", file = file(3), w = 800, h = 600, caption = "" },
                { kind = "table", file = file(4), w = 1200, h = 300 } } }),
            article(A, { outlet = "" }),
        } }
    if change then change(obj) end
    return json.encode(obj)
end

-- read -----------------------------------------------------------------------------------------------
do
    local collection, why = NewsSaved.read(listing())
    check(collection, "the server's shape reads: " .. tostring(why))
    check(collection.pending == 2 and #collection.failed == 1 and collection.failed[1].id == "00000000f001"
        and collection.failed[1].name == "ilsito.it", "pending and failed")
    local b, a = collection.articles[1], collection.articles[2]
    check(#collection.articles == 2 and b.id == B and a.id == A, "in the server's order")
    check(b.time == 1797312600 and b.theme == NewsSaved.THEME and b.saved == true and b.outlet == "Il Sito"
        and #b.paragraphs == 0 and #b.sources == 0, "the shape of an edition's article, and its own fields")
    check(b.photo.file == file(1) and b.photo.w == 1200 and b.photo.h == 800, "its photo")
    check(#b.blocks == 6 and b.blocks[1].kind == "head" and b.blocks[2].text == "Uno due" and b.blocks[3].kind == "item",
        "its words, on one line")
    check(b.blocks[4].caption == "Didascalia" and b.blocks[5].caption == nil and b.blocks[6].caption == nil
        and b.blocks[6].file == file(4) and b.blocks[6].h == 300, "its pictures; an empty caption is none")
    check(a.outlet == nil and a.photo == nil, "an empty outlet is none")
    check(NewsSaved.read(listing(function(o) o.articles, o.failed, o.more = {}, {}, "x" end)),
        "no article, and a field the app doesn't know")
    check(NewsSaved.read(listing(function(o) o.articles[1].photo, o.articles[1].outlet = json.null, nil end)), "a null, a field absent")
    -- A block longer than an edition's paragraph may be: whole
    local long = ("parola "):rep(12000) .. "fine"
    collection = NewsSaved.read(listing(function(o) o.articles[1].blocks = { { kind = "text", text = long } } end))
    check(collection.articles[1].blocks[1].text == long, "a long block whole")

    -- A character past U+FFFF, as the server sends it: its own bytes
    local emoji = "\u{1F4F0} \u{1D465}"
    local text = listing(function(o) o.articles[1].title, o.articles[1].blocks[2].text = emoji, emoji end)
    check(text:find(emoji, 1, true), "the emoji's bytes in the JSON")
    collection = NewsSaved.read(text)
    check(collection and collection.articles[1].title == emoji and collection.articles[1].blocks[2].text == emoji,
        "an emoji in a title and in a block")
    -- A long caption: whole, and counted in the article's size
    collection = NewsSaved.read(listing(function(o) o.articles[1].blocks[4].caption = long end))
    check(collection.articles[1].blocks[4].caption == long, "a long caption whole")

    for what, change in pairs{
        ["no articles"] = function(o) o.articles = nil end,
        ["articles not a list"] = function(o) o.articles = { x = 1 } end,
        ["an article not an object"] = function(o) o.articles[1] = "x" end,
        ["16 articles"] = function(o) for i = 1, 16 do o.articles[i] = article(string.format("%012x", i)) end end,
        ["the same article twice"] = function(o) o.articles[2] = o.articles[1] end,
        ["an id that is a path"] = function(o) o.articles[1].id = "../../../etc" end,
        ["an id in capitals"] = function(o) o.articles[1].id = "00000000A002" end,
        ["no time"] = function(o) o.articles[1].saved = nil end,
        ["a time past 2038"] = function(o) o.articles[1].saved = 2 ^ 31 end,
        ["no title"] = function(o) o.articles[1].title = nil end,
        ["a title not UTF-8"] = function(o) o.articles[1].title = "\255" end,
        ["an outlet that is a number"] = function(o) o.articles[1].outlet = 5 end,
        ["a photo that is a path"] = function(o) o.articles[1].photo.file = "../" .. file(1) end,
        ["a photo without a size"] = function(o) o.articles[1].photo.w = nil end,
        ["no blocks"] = function(o) o.articles[1].blocks = nil end,
        ["a kind not known"] = function(o) o.articles[1].blocks[1].kind = "video" end,
        ["no kind"] = function(o) o.articles[1].blocks[1].kind = nil end,
        ["a text block without text"] = function(o) o.articles[1].blocks[1].text = nil end,
        ["a chart without a file"] = function(o) o.articles[1].blocks[4].file = nil end,
        ["a chart that is a .txt"] = function(o) o.articles[1].blocks[4].file = "000000000002.txt" end,
        ["a chart of no height"] = function(o) o.articles[1].blocks[4].h = 0 end,
        ["a caption that is a list"] = function(o) o.articles[1].blocks[4].caption = {} end,
        ["101 pictures"] = function(o)
            for i = 1, 101 do o.articles[1].blocks[i] = { kind = "chart", file = file(i), w = 1, h = 1 } end
        end,
        ["10001 blocks"] = function(o) for i = 1, 10001 do o.articles[1].blocks[i] = { kind = "item", text = "x" } end end,
        ["an article too long"] = function(o)
            for i = 1, 5 do o.articles[1].blocks[i] = { kind = "text", text = ("x"):rep(100000) } end
        end,
        ["captions too long"] = function(o)
            for i = 1, 5 do
                o.articles[1].blocks[i] = { kind = "chart", file = file(i), w = 1, h = 1, caption = ("x"):rep(100000) }
            end
        end,
        ["pending not whole"] = function(o) o.pending = 1.5 end,
        ["no failed"] = function(o) o.failed = nil end,
        ["a failed one's id"] = function(o) o.failed[1].id = "x" end,
        ["a failed one's name"] = function(o) o.failed[1].name = nil end,
    } do
        local ok, value, reason = pcall(NewsSaved.read, listing(change))
        check(ok and value == nil and reason == "bad_shape", what .. ": " .. tostring(value) .. " " .. tostring(reason))
    end
    check(select(2, NewsSaved.read(listing(function(o) o.version = 2 end))) == "bad_version", "another version")
    check(select(2, NewsSaved.read(listing(function(o) o.version = nil end))) == "bad_shape", "no version")
    for _i, text in ipairs{ "", "null", "5", listing():sub(1, 200) } do
        check(select(2, NewsSaved.read(text)) == "bad_json", "not a JSON object: " .. text:sub(1, 10))
    end
    check(select(2, NewsSaved.read(nil)) == "bad_json", "nothing")
    check(select(2, NewsSaved.read((" "):rep(8 * 1024 * 1024 + 1))) == "too_big", "over 8 MB")
    print("read: ok")
end

-- join -----------------------------------------------------------------------------------------------
do
    local source = assert(io.open("server/tests/news_fixtures/edizione-esempio.json", "rb"))
    local text = source:read("*a")
    source:close()
    local edition, as_it_was = assert(NewsEdition.read(text)), assert(NewsEdition.read(text))
    local pages = #edition.pages
    local function ids()
        local last = edition.pages[#edition.pages]
        return last.theme == NewsSaved.THEME and table.concat(last.articles, " ") or nil
    end
    local function collection(...)
        local wanted = { ... }
        return assert(NewsSaved.read(listing(function(o)
            o.articles = {}
            for i, id in ipairs(wanted) do o.articles[i] = article(id) end
        end)))
    end
    NewsSaved.join(edition, nil)
    check(#edition.pages == pages and edition.theme_name[NewsSaved.THEME] == nil, "no collection: no theme")
    NewsSaved.join(edition, collection())
    check(#edition.pages == pages, "an empty one: no theme")
    local first = collection(B, A)
    NewsSaved.join(edition, first)
    NewsSaved.join(edition, first)
    check(#edition.pages == pages + 1 and ids() == B .. " " .. A, "joined twice: one page, the last")
    check(edition.theme_name["@safari"] == "Safari" and edition.by_id[A] == first.articles[2], "its name and its articles")
    check(edition.count == as_it_was.count and #edition.themes == #as_it_was.themes
        and json.encode(edition.front) == json.encode(as_it_was.front), "count, themes and front as they were")
    -- A gone from the collection while it is read
    NewsSaved.join(edition, collection(C, B), A)
    check(ids() == C .. " " .. B and edition.by_id[A] and edition.by_id[C], "the one shown stays, out of the page")
    NewsSaved.join(edition, collection(C), C)
    check(ids() == C and edition.by_id[A] == nil and edition.by_id[B] == nil, "then the ones gone go")
    NewsSaved.join(edition, nil, C)
    check(#edition.pages == pages and edition.by_id[C] and edition.theme_name[NewsSaved.THEME] == "Safari",
        "none left, one shown: no page, still readable under its name")
    NewsSaved.join(edition, nil)
    check(edition.by_id[C] == nil and edition.theme_name[NewsSaved.THEME] == nil, "and nothing of it after")
    -- An article of the edition's own is never replaced nor taken away
    local own = edition.pages[1].articles[1]
    NewsSaved.join(edition, collection(own, A))
    check(ids() == A and edition.by_id[own].theme == as_it_was.by_id[own].theme, "the edition's article kept")
    NewsSaved.join(edition, nil, own)
    for id in pairs(as_it_was.by_id) do check(edition.by_id[id], "the edition's articles all there") end
    print("join: ok")
end

-- The folder --------------------------------------------------------------------------------------------
local function trial()
    local fs = { remove = os.remove, rename = os.rename }
    function fs.list(dir)
        local pipe = io.popen("ls -1A " .. quote(dir) .. " 2>/dev/null")
        local names = {}
        for line in pipe:lines() do names[#names + 1] = line end
        pipe:close()
        return names
    end
    function fs.mode(path)
        if ran(os.execute("test -d " .. quote(path))) then return "directory" end
        if ran(os.execute("test -e " .. quote(path))) then return "file" end
    end
    function fs.mkdir(path) return ran(os.execute("mkdir " .. quote(path))) end
    check(fs.mkdir(ROOT), "a folder for the trial")
    local DIR = ROOT .. "/pockobook-news-safari"
    local function names() return table.concat(fs.list(DIR), " ") end
    local function open() return NewsSaved.new{ dir = DIR, fs = fs } end

    local saved = open()
    check(saved:load() == nil and saved:commit() == nil and fs.mode(DIR) == nil, "nothing there, nothing made")
    saved:prune()
    for n = 1, 4 do check(saved:put(file(n), "foto " .. n) == true, "picture " .. n) end
    check(saved:hasPhoto(file(1)) and saved:photo(file(1)) == "foto 1" and not saved:hasPhoto(file(9))
        and saved:photo(file(9)) == nil, "there, or not")
    io.open(DIR .. "/000000000009.foto", "w"):close() -- left empty by a power cut
    check(not saved:hasPhoto(file(9)) and saved:photo(file(9)) == nil, "an empty file is no picture")
    os.remove(DIR .. "/000000000009.foto")
    check(saved:photoPath(file(1)) == DIR .. "/000000000001.foto", "where it is")
    for _i, name in ipairs{ "../x.jpg", "000000000001.foto", "raccolta.json", "" } do
        check(select(2, saved:put(name, "x")) == "bad_name" and saved:photoPath(name) == nil and saved:photo(name) == nil
            and not saved:hasPhoto(name), "not a picture's name: " .. name)
    end
    check(select(2, saved:put(file(5), ("x"):rep(4 * 1024 * 1024 + 1))) == "too_big", "a picture over its cap")

    check(saved:putNew(listing()) == true and saved:load() == nil, "written, not shown before commit")
    local collection, new = saved:commit()
    check(collection and #collection.articles == 2 and table.concat(new, " ") == B .. " " .. A, "the first time all are new")
    check(open():load().articles[1].id == B, "read back by another store")
    check(names() == "000000000001.foto 000000000002.foto 000000000003.foto 000000000004.foto raccolta.json",
        "the folder: " .. names())

    -- Refused: the collection stays
    check(select(2, saved:commit()) == "missing", "nothing to commit")
    saved:putNew(listing(function(o) o.articles[1].blocks[4].file = file(9) end))
    check(select(2, saved:commit()) == "no_photo" and open():load().articles[1].blocks[4].file == file(2),
        "a picture missing: as it was")
    saved:putNew(listing():sub(1, 300))
    check(select(2, saved:commit()) == "bad_json" and #open():load().articles == 2, "cut short: as it was")
    saved:putNew(listing())
    fs.rename = function() return nil, "no" end
    check(select(2, saved:commit()) == "not_renamed" and #open():load().articles == 2, "not renamed: as it was")
    check(select(2, saved:put(file(6), "x")) == "not_written" and not saved:hasPhoto(file(6)), "a picture not renamed: not there")
    fs.rename = os.rename

    -- B leaves, C comes: only C is new, also for a store just opened; B's pictures go with prune
    saved = open()
    saved:put(file(5), "foto 5")
    saved:putNew(listing(function(o)
        o.articles = { article(C, { photo = { file = file(5), w = 1, h = 1 } }), article(A, { photo = { file = file(4), w = 1, h = 1 } }) }
    end))
    new = select(2, saved:commit())
    check(table.concat(new, " ") == C, "only C is new: " .. table.concat(new, " "))
    check(saved:hasPhoto(file(1)), "the pictures of one gone stay until prune")
    for _i, name in ipairs{ "nota.log", "appunti.foto", "00000000000A.foto", "._000000000001.foto" } do
        io.open(DIR .. "/" .. name, "w"):close()
    end
    saved:prune()
    check(not saved:hasPhoto(file(1)) and saved:hasPhoto(file(4)) and saved:hasPhoto(file(5)), "the ones not named go")
    for _i, name in ipairs{ "nota.log", "appunti.foto", "00000000000A.foto", "._000000000001.foto", "raccolta.json" } do
        check(fs.mode(DIR .. "/" .. name), name .. " not touched")
    end
    for _i, name in ipairs(fs.list(DIR)) do check(not name:find("%.jpg$") and not name:find("%.txt$"), "its name: " .. name) end
    -- A collection that doesn't read: nothing taken away
    local broken = io.open(DIR .. "/raccolta.json", "w")
    broken:write("{")
    broken:close()
    saved = open()
    saved:prune()
    check(saved:load() == nil and saved:hasPhoto(file(4)), "a collection not readable: its pictures stay")
    print("folder: ok")
end
local done, err = xpcall(trial, debug.traceback)
check(done, tostring(err))
cleanup()
print("ok")
