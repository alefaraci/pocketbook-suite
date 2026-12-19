--[[--
PocKoBook: the articles saved from Safari, the News app's second collection: read and
checked, kept on the reader, and joined to the edition open as its last theme.

The collection is the JSON of the server's GET /v1/saved (server/news/saved.py's listing, its
articles made by clean.py): at most MAX_ARTICLES articles, the last saved first. It is trusted
no more than an edition is, and checked the same way (newsedition.lua): refused whole for
anything wrong, text on one line and within its cap, a field not known left out. An article
read has the fields of an edition's that the index and the page use, and its own:

    id, title, time (when it was saved), photo = { file, w, h } or nil, theme = THEME,
    paragraphs = {}, sources = {}, saved = true, outlet (or nil),
    blocks = { { kind = "text" | "head" | "item", text }
             | { kind = "chart" | "table", file, w, h, caption (or nil) } }

On the reader it is a folder of its own, beside the editions': raccolta.json, and each picture
as <12 hexadecimal figures>.foto, never a picture's extension (newsstore.lua says why). A file
is first written as raccolta.json.parziale, then renamed, so that one written halfway is never
taken for whole. A picture's name is made of its bytes, so one that is there is never
downloaded again. The child process that downloads (newsnet.lua) writes the pictures (put),
then the JSON (putNew); the parent reads it back and only then makes it the collection
(commit): until then the one before is untouched.

newsedition.lua knows nothing of these articles: join adds them, in memory only, to the
edition open.
]]

local NewsEdition = require("pockobook/newsedition")
local NewsStore = require("pockobook/newsstore")
local Check, Files = NewsEdition.checks, NewsStore.files

local NewsSaved = {
    THEME = "@safari",           -- no theme of an edition's can have this id
    MAX_BYTES = 8 * 1024 * 1024, -- of the JSON
}
NewsSaved.__index = NewsSaved

local NAME = "Safari"
local MAX_ARTICLES = 15 -- and as many failed links
local MAX_BLOCKS = 10000  -- of an article, as the server's
local MAX_PICTURES = 100  -- of an article: the server's are 60 charts, 20 tables and the photo at most
local MAX_TEXT = 120000   -- characters of an article, as the server's
local TEXT = { text = true, head = true, item = true }
local PICTURE = { chart = true, table = true }
local FILE, PARTIAL = "raccolta.json", "raccolta.json.parziale"

-- Reading ------------------------------------------------------------------------------------

-- Text that may be absent: nil also for an empty one
local function optional(v, cap)
    v = Check.value(v)
    local text = v ~= nil and Check.plain(v, cap) or ""
    if text ~= "" then return text end
end

local function readBlock(b)
    Check.object(b)
    if TEXT[b.kind] then return { kind = b.kind, text = Check.plain(b.text, MAX_TEXT) } end
    Check.need(PICTURE[b.kind])
    local out = Check.picture(b)
    out.kind, out.caption = b.kind, optional(b.caption, MAX_TEXT)
    return out
end

local function readArticle(a)
    Check.object(a)
    local photo = Check.value(a.photo)
    local out = {
        id = Check.id(a.id, Check.ARTICLE_ID),
        theme = NewsSaved.THEME,
        title = Check.plain(a.title, Check.CAP.title),
        time = Check.whole(a.saved, 0, Check.MAX_TIME),
        outlet = optional(a.outlet, Check.CAP.name),
        photo = photo ~= nil and Check.picture(photo) or nil,
        saved = true,
        blocks = {},
        paragraphs = {},
        sources = {},
    }
    local bytes, pictures = 0, 0
    for i, b in ipairs(Check.list(a.blocks, 0, MAX_BLOCKS)) do
        local block = readBlock(b)
        if block.file then pictures = pictures + 1 end
        bytes = bytes + #(block.text or block.caption or "")
        out.blocks[i] = block
    end
    Check.need(pictures <= MAX_PICTURES and bytes <= 4 * MAX_TEXT) -- (a character is 4 bytes at most)
    return out
end

local function readCollection(obj)
    local out = { articles = {}, pending = Check.whole(obj.pending), failed = {} }
    local seen = {}
    for i, a in ipairs(Check.list(obj.articles, 0, MAX_ARTICLES)) do
        local article = readArticle(a)
        Check.need(not seen[article.id])
        seen[article.id] = true
        out.articles[i] = article
    end
    for i, f in ipairs(Check.list(obj.failed, 0, MAX_ARTICLES)) do
        Check.object(f)
        out.failed[i] = { id = Check.id(f.id, Check.ARTICLE_ID), name = Check.plain(f.name, Check.CAP.name) }
    end
    return out
end

--- The collection in `text`, { articles, pending = how many links the server is still working,
--- failed = { { id, name = the site } } }, or nil and why: too_big, bad_json, bad_version,
--- bad_shape.
function NewsSaved.read(text)
    return NewsEdition.parse(text, NewsSaved.MAX_BYTES, "version", readCollection)
end

--- Every picture the collection names, { file, article = the id of the article it is in }, in
--- its order; one that is in two places comes twice.
function NewsSaved.pictures(collection)
    local out = {}
    for _i, a in ipairs(collection.articles) do
        if a.photo then out[#out + 1] = { file = a.photo.file, article = a.id } end
        for _j, b in ipairs(a.blocks) do
            if b.file then out[#out + 1] = { file = b.file, article = a.id } end
        end
    end
    return out
end

-- The edition open ---------------------------------------------------------------------------

--- Makes the collection's articles the last theme of `edition` (its last page, by_id and
--- theme_name; front, themes and count stay as they were), in place of those joined before. No
--- theme if there are none, or no collection. The article `shown_id`, if it was joined before,
--- stays in by_id though it left the collection: it is being read.
function NewsSaved.join(edition, collection, shown_id)
    local pages, by_id = edition.pages, edition.by_id
    if pages[#pages] and pages[#pages].theme == NewsSaved.THEME then pages[#pages] = nil end
    local shown = by_id[shown_id or false]
    for id, article in pairs(by_id) do
        if article.saved and article ~= shown then by_id[id] = nil end
    end
    local ids = {}
    for _i, article in ipairs(collection and collection.articles or {}) do
        local there = by_id[article.id]
        if not there or there.saved then -- never over one of the edition's own
            by_id[article.id] = article
            ids[#ids + 1] = article.id
        end
    end
    if #ids > 0 then pages[#pages + 1] = { theme = NewsSaved.THEME, articles = ids } end
    edition.theme_name[NewsSaved.THEME] = (#ids > 0 or shown and shown.saved) and NAME or nil
end

-- On the reader ------------------------------------------------------------------------------

--- The collection's store on `dir`; `fs` as NewsStore's. Nothing is read or made yet.
function NewsSaved.new(o)
    return setmetatable({ dir = o.dir, fs = o.fs }, NewsSaved)
end

-- The collection in the file `name` of the folder, or nil and why: missing, or read's
local function readFile(self, name)
    local text = Files.read(self, self.dir .. "/" .. name, NewsSaved.MAX_BYTES)
    if not text then return nil, "missing" end
    return NewsSaved.read(text)
end

--- The collection on the reader, or nil and why: missing, or read's. Read once, then kept.
function NewsSaved:load()
    if self.collection then return self.collection end
    local collection, why = readFile(self, FILE)
    self.collection = collection
    return collection, why
end

--- Where the picture `file` ("6ede8938e054.jpg") is or would be; nil for a name that isn't a
--- picture's.
function NewsSaved:photoPath(file)
    if Files.isPhoto(file) then return self.dir .. "/" .. Files.photoFile(file) end
end

--- The bytes of the picture `file`, or nil.
function NewsSaved:photo(file)
    if self:hasPhoto(file) then return Files.read(self, self:photoPath(file), NewsStore.PHOTO_BYTES) end
end

--- Whether photo would give the picture's bytes, without reading them. An empty file (a power
--- cut can leave one) is no picture: it is asked of the server again.
function NewsSaved:hasPhoto(file)
    local path = self:photoPath(file)
    return path ~= nil and Files.fits(self, path, NewsStore.PHOTO_BYTES, 1)
end

-- `bytes` in the partial file, the folder made if it isn't there
local function writePartial(self, bytes)
    local fs = Files.disk(self)
    if fs.mode(self.dir) == nil then fs.mkdir(self.dir) end
    return Files.write(self, self.dir .. "/" .. PARTIAL, bytes)
end

-- The partial file renamed to `path`, over a file that is there; true if it was
local function renamePartial(self, path)
    local fs = Files.disk(self)
    fs.rename(self.dir .. "/" .. PARTIAL, path)
    return fs.mode(self.dir .. "/" .. PARTIAL) == nil and fs.mode(path) == "file"
end

--- Keeps `bytes` as the picture `file`. True, or nil and why: bad_name, too_big, not_written.
function NewsSaved:put(file, bytes)
    local path = self:photoPath(file)
    if not path then return nil, "bad_name" end
    if #bytes > NewsStore.PHOTO_BYTES then return nil, "too_big" end
    local written, why = writePartial(self, bytes)
    if not written then return nil, why end
    if not renamePartial(self, path) then return nil, "not_written" end
    return true
end

--- Writes the JSON of a new collection, for commit: after its pictures. True, or nil and
--- not_written.
function NewsSaved:putNew(text)
    return writePartial(self, text)
end

--- Makes what putNew wrote the collection, once read back and its pictures found. The
--- collection and the ids of the articles the one before didn't have; or nil and why, the one
--- before left as it was: missing, no_photo, not_renamed, or read's.
function NewsSaved:commit()
    local collection, why = readFile(self, PARTIAL)
    if not collection then return nil, why end
    for _i, p in ipairs(NewsSaved.pictures(collection)) do
        if not self:hasPhoto(p.file) then return nil, "no_photo" end
    end
    local before, had, new = self:load(), {}, {}
    if not renamePartial(self, self.dir .. "/" .. FILE) then return nil, "not_renamed" end
    self.collection = collection
    for _i, article in ipairs(before and before.articles or {}) do had[article.id] = true end
    for _i, article in ipairs(collection.articles) do
        if not had[article.id] then new[#new + 1] = article.id end
    end
    return collection, new
end

--- Takes away the pictures no article names; nothing if there is no collection, or it doesn't
--- read. Not while a download runs (its pictures come before its JSON), nor while an article
--- that left the collection is being read.
function NewsSaved:prune()
    local collection = self:load()
    if not collection then return end
    local named = {}
    for _i, p in ipairs(NewsSaved.pictures(collection)) do named[Files.photoFile(p.file)] = true end
    local fs = Files.disk(self)
    for _i, name in ipairs(fs.list(self.dir) or {}) do
        local figures = name:match("^(.*)%.foto$")
        if NewsEdition.isArticleId(figures) and not named[name] then fs.remove(self.dir .. "/" .. name) end
    end
end

return NewsSaved
