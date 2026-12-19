--[[--
PocKoBook: the News app's editions on the reader, and the app's small state.

The editions are in one folder, <KOReader's settings>/pockobook-news: a folder each, named
by the edition's id ("2026-12-15-0630"), with the edition in edizione.json and each of its
photos as <12 hexadecimal figures>.foto. Never .jpg: the firmware's library takes a file with
a picture's or a book's extension for something to show on the home screen. Every name here
is made of an edition's id or a photo's name that has matched its pattern (NewsEdition.ID,
NewsEdition.PHOTO, small letters only, as the server's: the reader's volume is FAT, where two
names that differ only in capitals are one file), never of other text the server sent: none
can lead out of the folder.

An edition shows only whole. A download goes into <id>.parziale (begin, put); commit reads
edizione.json back, checks it (NewsEdition.read, and that it is the folder's edition) and
that each photo it names is there within its cap, and only then renames the folder to <id>.
FAT can't rename onto a folder that is there, so an edition downloaded again takes the old
one's place: once the new one has been checked, and only if everything in the old one can
go, the old one's files go, then the folder, then the rename. A commit refused leaves the
download's folder for the caller to discard, but for not_renamed: then it is left whole for
sweep, which finishes a download's folder that passes commit's check when no <id> is there
(the app stopped between the check and the rename, or the rename failed after the old one
went) and takes away any other.

A folder of the store's is taken away edizione.json first, and nothing more of it if that
stays: whichever single removal fails, what is left is never listed as an edition with a
photo missing (it is either whole, or has no edizione.json). A failure is one line in the
log, with its cause.

Only what is the store's is ever taken away: folders named as an edition (or as an
edition's download), and in them only edizione.json, *.foto, and what macOS leaves on a
volume it has had mounted (.DS_Store, ._*), which would otherwise keep an edition from ever
going after a USB session. Anything else in such a folder keeps it there, with a line in the
log; a folder that can't be listed isn't touched. Anything else in the store's folder (the
user's "appunti", a "nota.log", the probe's "sonda", a .DS_Store) is never listed nor
touched. The reader keeps one edition (KEEP): a new one is downloaded beside the one open,
and the one open goes once the new one opens (newssync.lua). prune keeps the most recent
editions by name, not by the time in them: the reader's clock may be wrong, the names are the
server's; and besides them the ones it is told (the edition open, the one just committed).

A file over its cap (edizione.json NewsEdition.MAX_BYTES, a photo PHOTO_BYTES) is as if it
weren't there. Reading an edition whole is costly on the reader: ids names the editions
without reading any (the screen's start, the paths), hasPhoto says whether a photo is there
without reading it, and findPhoto where another edition has a photo, without reading it
either (the download copies a photo the reader has rather than asking the server for it).

The state's keys: edition and page (what is on screen), job and job_at (the server's job
being waited for, and when it was asked), failure_at (the time of the server's last failure
the user tapped away, so that it is shown once), saved_failed (the links sent from Safari that
the server lists as failed and that were said already, { [id] = true }), read (the articles
opened on this reader, { [id] = true }: isRead, markRead, keepRead). It is KOReader's LuaSettings on state_file,
opened the first time it is needed, and every change is written at once. One that can't be
read is an empty state, never an error. A state without read, a read that isn't a table, or
a key in it that isn't an article's id (NewsEdition.isArticleId) or whose value isn't true,
is no mark: nothing read, and dropped at the next write of the marks.

The files are reached through `fs` (list, mkdir, rmdir, remove, rename, mode): on the
reader lfs and os, made here when none is given; a stand-in in tests/. Their contents are
read and written with io.open. NewsStore.files has these steps for the store of the articles
saved from Safari (newssaved.lua).
]]

local logger = require("logger")
local NewsEdition = require("pockobook/newsedition")

local NewsStore = {
    KEEP = 1,                        -- the editions left on the reader by recency (besides the one open)
    PHOTO_BYTES = 4 * 1024 * 1024,   -- the most a photo may be
    EDITION_FILE = "edizione.json",  -- an edition's JSON in its folder (newsnet.lua writes it last)
}
NewsStore.__index = NewsStore

local EDITION_FILE = NewsStore.EDITION_FILE
local PARTIAL = ".parziale"

-- The reader's files: lfs (it raises on a folder it can't open) and os
local function readerFs()
    local lfs = require("libs/libkoreader-lfs")
    return {
        list = function(dir)
            local names = {}
            local ok = pcall(function()
                for name in lfs.dir(dir) do
                    if name ~= "." and name ~= ".." then names[#names + 1] = name end
                end
            end)
            return ok and names or nil
        end,
        mkdir = function(path) return lfs.mkdir(path) end,
        rmdir = function(path) return lfs.rmdir(path) end,
        remove = os.remove,
        rename = os.rename,
        mode = function(path) return lfs.attributes(path, "mode") end,
    }
end

local function isPhoto(name)
    return type(name) == "string" and name:match(NewsEdition.PHOTO) ~= nil
end

-- "6ede8938e054.jpg" (matched against PHOTO) -> "6ede8938e054.foto"
local function photoFile(name)
    return name:sub(1, 12) .. ".foto"
end

-- A file that goes with a folder of the store's own (<id>, <id>.parziale): what the store
-- writes, and macOS's droppings
local function removable(name)
    return name == EDITION_FILE or name:match("%.foto$") ~= nil or name == ".DS_Store" or name:sub(1, 2) == "._"
end

--- A store on `dir`, its state in `state_file`. Nothing is read or made yet.
function NewsStore.new(o)
    return setmetatable({ dir = o.dir, state_file = o.state_file, fs = o.fs }, NewsStore)
end

local function disk(self)
    self.fs = self.fs or readerFs()
    return self.fs
end

-- The file at `path` opened at its end, if it is there, within `cap` and of `least` bytes (0)
local function open(self, path, cap, least)
    if disk(self).mode(path) ~= "file" then return nil end
    local file = io.open(path, "rb")
    if not file then return nil end
    local size = file:seek("end")
    if size and size <= cap and size >= (least or 0) then return file end
    file:close()
end

-- A file's bytes, or nil if it isn't there or is over `cap`
local function read(self, path, cap)
    local file = open(self, path, cap)
    if not file then return nil end
    local data = file:seek("set") and file:read("*a")
    file:close()
    if data and #data <= cap then return data end
end

local function fits(self, path, cap, least)
    local file = open(self, path, cap, least)
    if file then file:close() end
    return file ~= nil
end

-- `bytes` as the file at `path`. True, or nil and not_written, with nothing left there
local function write(self, path, bytes)
    local file = type(bytes) == "string" and io.open(path, "wb")
    if not file then return nil, "not_written" end
    local written = file:write(bytes)
    if file:close() and written then return true end
    disk(self).remove(path)
    return nil, "not_written"
end

--- For newssaved.lua's store: `self` is any table with the store's `fs` (nil: the reader's).
NewsStore.files = { disk = disk, read = read, fits = fits, write = write, isPhoto = isPhoto, photoFile = photoFile }

-- The edition in the folder at `path`, checked, and that it is `id`
local function check(self, path, id)
    local text = read(self, path .. "/" .. EDITION_FILE, NewsEdition.MAX_BYTES)
    if not text then return nil, "missing" end
    local edition, why = NewsEdition.read(text)
    if not edition then return nil, why end
    if edition.id ~= id then return nil, "wrong_id" end
    return edition
end

-- The download at `tmp` as commit and sweep take it: its edition checked, and each photo
-- it names there, within its cap. The edition, or nil and why.
local function complete(self, tmp, id)
    local edition, why = check(self, tmp, id)
    if not edition then return nil, why end
    for _id, article in pairs(edition.by_id) do
        if article.photo and not fits(self, tmp .. "/" .. photoFile(article.photo.file), NewsStore.PHOTO_BYTES) then
            return nil, "no_photo"
        end
    end
    return edition
end

-- Why the folder at `path` can't all go, or nil if it can
local function obstacle(self, path)
    local fs = disk(self)
    local names = fs.list(path)
    if not names then return "not listed" end
    for _i, name in ipairs(names) do
        if not removable(name) or fs.mode(path .. "/" .. name) ~= "file" then return "not the store's, " .. name end
    end
end

-- Takes a folder of the store's away: edizione.json, and nothing more if it stays; then
-- every other file that may go, then the folder. True if nothing is left at `path`;
-- otherwise false, and one line in the log with the first cause.
local function clear(self, path)
    local fs = disk(self)
    local mode = fs.mode(path)
    if mode == nil then return true end
    local function fail(cause)
        logger.warn("PocKoBook news: not taken away (" .. cause .. "):", path)
        return false
    end
    if mode ~= "directory" then return fail("not a folder") end
    local names = fs.list(path)
    if not names then return fail("not listed") end
    local edition_file = path .. "/" .. EDITION_FILE
    if fs.mode(edition_file) == "file" then fs.remove(edition_file) end
    if fs.mode(edition_file) ~= nil then return fail(EDITION_FILE .. " not removed") end
    local cause
    for _i, name in ipairs(names) do
        local file = path .. "/" .. name
        if name == EDITION_FILE then -- already gone
        elseif not removable(name) or fs.mode(file) ~= "file" then
            cause = cause or ("not the store's, " .. name)
        else
            fs.remove(file)
            if fs.mode(file) ~= nil then cause = cause or (name .. " not removed") end
        end
    end
    fs.rmdir(path)
    if fs.mode(path) == nil then return true end
    return fail(cause or "folder not removed")
end

-- The id of a download's folder of this store's, nil for any other path
local function partialId(self, tmp)
    if type(tmp) ~= "string" then return nil end
    local id = tmp:match("^(.*)%.parziale$")
    id = id and id:sub(#self.dir + 2)
    if NewsEdition.isId(id) and tmp == self:partial(id) then return id end
end

-- Editions --------------------------------------------------------------------------------------

--- The ids of the editions on the reader, most recent first, without reading any: the
--- folders named as an edition with an edizione.json within its cap, the test load makes
--- before it reads one (a download's folder never passes it). One of them may still not load.
function NewsStore:ids()
    local out = {}
    for _i, name in ipairs(disk(self).list(self.dir) or {}) do
        if NewsEdition.isId(name) and fits(self, self.dir .. "/" .. name .. "/" .. EDITION_FILE, NewsEdition.MAX_BYTES) then
            out[#out + 1] = name
        end
    end
    table.sort(out, function(a, b) return a > b end)
    return out
end

--- The edition `id`, or nil and why: bad_id, missing, wrong_id, or NewsEdition.read's.
function NewsStore:load(id)
    if not NewsEdition.isId(id) then return nil, "bad_id" end
    return check(self, self.dir .. "/" .. id, id)
end

--- The bytes of the photo `file` ("6ede8938e054.jpg") of the edition `id`, or nil. A name
--- that isn't a photo's is refused before anything is opened.
function NewsStore:photo(id, file)
    if not NewsEdition.isId(id) or not isPhoto(file) then return nil end
    return read(self, self.dir .. "/" .. id .. "/" .. photoFile(file), NewsStore.PHOTO_BYTES)
end

--- Whether photo would give the photo's bytes, without reading them.
function NewsStore:hasPhoto(id, file)
    if not NewsEdition.isId(id) or not isPhoto(file) then return false end
    return fits(self, self.dir .. "/" .. id .. "/" .. photoFile(file), NewsStore.PHOTO_BYTES)
end

--- Where the photo `file` ("6ede8938e054.jpg") is in an edition on the reader other than
--- `but` (an id), within its cap: its path, or nil. Only in an edition's folder with its
--- edizione.json (ids: never a download's folder), the most recent first; nothing read. A
--- name that isn't a photo's is refused before anything is opened.
function NewsStore:findPhoto(file, but)
    if not isPhoto(file) then return nil end
    for _i, id in ipairs(self:ids()) do
        if id ~= but then
            local path = self.dir .. "/" .. id .. "/" .. photoFile(file)
            if fits(self, path, NewsStore.PHOTO_BYTES) then return path end
        end
    end
end

-- A download -------------------------------------------------------------------------------

--- The folder begin(id) makes, made or not; nil for a name that isn't an edition's.
function NewsStore:partial(id)
    if NewsEdition.isId(id) then return self.dir .. "/" .. id .. PARTIAL end
end

--- A new empty folder for downloading the edition `id` (an old one goes first), or nil and
--- why: bad_id, not_cleared, not_made.
function NewsStore:begin(id)
    local tmp = self:partial(id)
    if not tmp then return nil, "bad_id" end
    local fs = disk(self)
    if fs.mode(self.dir) == nil then fs.mkdir(self.dir) end
    if not clear(self, tmp) then return nil, "not_cleared" end
    fs.mkdir(tmp)
    if fs.mode(tmp) ~= "directory" then return nil, "not_made" end
    return tmp
end

--- Writes `bytes` in the download's folder as `name`: edizione.json, or a photo's name
--- ("6ede8938e054.jpg", kept as .foto). True, or nil and why: bad_tmp, bad_name, too_big,
--- not_written.
function NewsStore:put(tmp, name, bytes)
    if not partialId(self, tmp) then return nil, "bad_tmp" end
    local file_name, cap
    if name == EDITION_FILE then
        file_name, cap = EDITION_FILE, NewsEdition.MAX_BYTES
    elseif isPhoto(name) then
        file_name, cap = photoFile(name), NewsStore.PHOTO_BYTES
    else
        return nil, "bad_name"
    end
    if type(bytes) == "string" and #bytes > cap then return nil, "too_big" end
    return write(self, tmp .. "/" .. file_name, bytes)
end

-- The download's folder renamed to the edition's; true if it was
local function rename(self, tmp, final)
    local fs = disk(self)
    fs.rename(tmp, final)
    if fs.mode(final) == "directory" and fs.mode(tmp) == nil then return true end
    logger.warn("PocKoBook news: not renamed, left for sweep:", tmp)
    return false
end

--- Makes the download's folder the edition, once read back and checked with its photos;
--- an edition there with the same id is replaced, if all of it can go. The id, or nil and
--- why: bad_tmp, missing, wrong_id, no_photo, NewsEdition.read's, not_replaced (the old one
--- left whole, or with no edizione.json), not_renamed. The download's folder is left: the
--- caller discards it, but for not_renamed, where it is whole and sweep finishes it.
function NewsStore:commit(tmp)
    local id = partialId(self, tmp)
    if not id then return nil, "bad_tmp" end
    local edition, why = complete(self, tmp, id)
    if not edition then return nil, why end
    local fs = disk(self)
    local final = self.dir .. "/" .. id
    local mode = fs.mode(final)
    if mode ~= nil then
        local cause = mode ~= "directory" and "not a folder" or obstacle(self, final)
        if cause then
            logger.warn("PocKoBook news: not replaced (" .. cause .. "):", final)
            return nil, "not_replaced"
        end
        if not clear(self, final) then return nil, "not_replaced" end
    end
    if not rename(self, tmp, final) then return nil, "not_renamed" end
    return id
end

--- Takes the download's folder away.
function NewsStore:discard(tmp)
    if partialId(self, tmp) then clear(self, tmp) end
end

--- Every download's folder left (<id>.parziale): one that passes commit's check, with no
--- <id> there, becomes the edition; any other is taken away. Not while a download runs.
function NewsStore:sweep()
    local fs = disk(self)
    for _i, name in ipairs(fs.list(self.dir) or {}) do
        local id = name:match("^(.*)%.parziale$")
        local tmp = self.dir .. "/" .. name
        if NewsEdition.isId(id) and fs.mode(tmp) == "directory" then
            local final = self.dir .. "/" .. id
            if fs.mode(final) == nil and complete(self, tmp, id) then
                rename(self, tmp, final)
            else
                clear(self, tmp)
            end
        end
    end
end

--- Keeps the `keep` (KEEP) most recent editions by name and those `but` names (an id, or a
--- list of ids: the edition open, the one just committed; a name that is no edition's is
--- passed over); takes the others away, read or not. prune(0, id) leaves the edition id alone.
function NewsStore:prune(keep, but)
    keep = keep or NewsStore.KEEP
    local kept = {}
    for _i, id in ipairs(type(but) == "table" and but or { but }) do kept[id] = true end
    local fs = disk(self)
    local ids = {}
    for _i, name in ipairs(fs.list(self.dir) or {}) do
        if NewsEdition.isId(name) and fs.mode(self.dir .. "/" .. name) == "directory" then ids[#ids + 1] = name end
    end
    table.sort(ids, function(a, b) return a > b end)
    for i, id in ipairs(ids) do
        if i > keep and not kept[id] then clear(self, self.dir .. "/" .. id) end
    end
end

-- The state -----------------------------------------------------------------------------------

-- In memory only: a state file that can't be opened, or none
local function emptyState()
    local data = {}
    return {
        readSetting = function(_s, key) return data[key] end,
        saveSetting = function(_s, key, value) data[key] = value end,
        flush = function() end,
    }
end

local function state(self)
    if not self.kept then
        local ok, settings = false, nil
        if self.state_file then
            ok, settings = pcall(function() return require("luasettings"):open(self.state_file) end)
        end
        if not (ok and settings) then
            if self.state_file then logger.warn("PocKoBook news: the state wasn't read:", settings) end
            settings = emptyState()
        end
        self.kept = settings
    end
    return self.kept
end

--- The state's `key` (edition, page, job, job_at, failure_at, saved_failed, read), or nil.
function NewsStore:get(key)
    local ok, value = pcall(function() return state(self):readSetting(key) end)
    if ok then return value end
end

--- Sets the state's `key` and writes the file.
function NewsStore:set(key, value)
    local ok, err = pcall(function()
        local settings = state(self)
        settings:saveSetting(key, value)
        settings:flush()
    end)
    if not ok then logger.warn("PocKoBook news: the state wasn't kept:", err) end
end

-- Read marks ----------------------------------------------------------------------------------

-- The read marks as kept, { [id] = true }, a new table: only those of an article's id; and
-- whether the state holds anything else under the key (a value that isn't a table, an odd key)
local function marks(self)
    local kept, out, odd = self:get("read"), {}, false
    if type(kept) ~= "table" then return out, kept ~= nil end
    for id, value in pairs(kept) do
        if value == true and NewsEdition.isArticleId(id) then out[id] = true else odd = true end
    end
    return out, odd
end

--- Whether the article `id` has been opened on this reader.
function NewsStore:isRead(id)
    if not NewsEdition.isArticleId(id) then return false end
    local kept = self:get("read")
    return type(kept) == "table" and kept[id] == true
end

--- Marks the article `id` read, the state written at once; nothing if it is already, or if
--- `id` isn't an article's.
function NewsStore:markRead(id)
    if not NewsEdition.isArticleId(id) or self:isRead(id) then return end
    local out = marks(self)
    out[id] = true
    self:set("read", out)
end

--- Keeps the read marks of the articles in `ids` (a list of ids) and drops the others; the
--- state written only if one goes.
function NewsStore:keepRead(ids)
    local wanted = {}
    for _i, id in ipairs(type(ids) == "table" and ids or {}) do wanted[id] = true end
    local out, changed = marks(self)
    for id in pairs(out) do
        if not wanted[id] then
            out[id] = nil
            changed = true
        end
    end
    if changed then self:set("read", out) end
end

return NewsStore
