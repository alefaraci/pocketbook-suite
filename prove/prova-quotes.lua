-- PocKoBook: the app Quotes' reading and deleting of KOReader's notes
-- (pockobook/quotesdb.lua), off the reader: books' settings as tables in memory in place
-- of the files, and the requests in a list.
-- From the repository's root:   luajit prove/prova-quotes.lua
package.path = "pockobook.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { warn = function() end, info = function() end }

local QuotesDb = require("pockobook/quotesdb")

local function note(datetime, page, text, comment)
    return { datetime = datetime, page = page, pos0 = page, pos1 = page .. ".9", drawer = "lighten",
             text = text, note = comment, pageno = 7, chapter = "One" }
end

local function world()
    local files = {
        ["/sdr/a.lua"] = {
            doc_path = "/books/a.epub",
            doc_props = { title = "Alpha", authors = "Ann\nBob" },
            annotations = {
                note("2026-12-01 10:00:00", "/a[1]", "first"),
                { datetime = "2026-12-02 10:00:00", page = "/a[2]", text = "a page bookmark" },
                note("2026-12-03 10:00:00", "/a[3]", "third", "a comment"),
            },
        },
        ["/sdr/b.lua"] = {
            doc_path = "/books/b.pdf",
            doc_props = {},
            annotations = { { datetime = "2026-12-05 09:00:00", page = 12, pos0 = { page = 12 }, pos1 = { page = 12 },
                              drawer = "lighten", text = "in pages" } },
        },
        -- No notes: not listed
        ["/sdr/c.lua"] = { doc_path = "/books/c.epub", annotations = { { datetime = "x", page = "/c" } } },
        -- Not in the history: found by its settings file
        ["/sdr/d.lua"] = { doc_path = "/books/d.epub", doc_props = { title = "Delta" },
                           annotations = { note("2026-11-01 10:00:00", "/d[1]", "old") } },
    }
    local env
    env = {
        files = files,
        written = {},
        asked = {},
        open = nil,
        history = { "/books/a.epub", "/books/b.pdf", "/books/c.epub", "/books/gone.epub" },
        sidecar = function(file)
            local path = "/sdr/" .. file:match("([^/]+)%.%a+$") .. ".lua"
            return files[path] and path or nil
        end,
        sidecars = function() return { "/sdr/a.lua", "/sdr/d.lua", "/sdr/broken.lua" } end,
        -- A copy, as a file read again is
        read = function(path)
            local data = files[path]
            if not data then return nil end
            local copy = {}
            for k, v in pairs(data) do copy[k] = v end
            copy.annotations = {}
            for i, item in ipairs(data.annotations or {}) do
                local c = {}
                for k, v in pairs(item) do c[k] = v end
                copy.annotations[i] = c
            end
            return copy
        end,
        write = function(path, data)
            if env.fail_write then return false end
            files[path] = data
            env.written[#env.written + 1] = path
            return true
        end,
        exists = function(file) return file ~= "/books/d.epub" end,
        open_book = function() return env.open end,
        requests = function() return env.asked end,
        save_requests = function(list) env.asked = list return true end,
        -- KOReader's vocabulary: none, unless a trial gives some
        vocabulary = {},
        words = function() return env.vocabulary end,
        delete_words = function(list)
            if env.fail_write then return false end
            for _i, word in ipairs(list) do
                for i = #env.vocabulary, 1, -1 do
                    if env.vocabulary[i].word == word then table.remove(env.vocabulary, i) end
                end
            end
            return true
        end,
    }
    return env
end

local function byFile(books)
    local by = {}
    for _i, book in ipairs(books) do
        assert(not by[book.file], "a book listed twice: " .. book.file)
        by[book.file] = book
    end
    return by
end

-- Reading: the books with notes, page bookmarks left out
do
    local env = world()
    local books = QuotesDb.load(env)
    local by = byFile(books)
    assert(#books == 3, "three books have notes, found " .. #books)
    local a, b, d = by["/books/a.epub"], by["/books/b.pdf"], by["/books/d.epub"]
    assert(a and #a.notes == 2 and a.title == "Alpha" and a.authors == "Ann, Bob")
    assert(a.latest == "2026-12-03 10:00:00" and a.exists and a.sidecar == "/sdr/a.lua")
    assert(a.notes[1].text == "first" and a.notes[2].note == "a comment")
    -- No title: the file's name; a book in pages: its page is its place
    assert(b and b.title == "b.pdf" and b.authors == "" and b.notes[1].pageno == 12)
    assert(d and d.title == "Delta" and not d.exists)
    assert(#env.written == 0, "reading writes nothing")
end

-- Deleting a note of a book that isn't open: its file written once, without it
do
    local env = world()
    local a = byFile(QuotesDb.load(env))["/books/a.epub"]
    assert(QuotesDb.delete(env, a, { a.notes[2] }) == "deleted")
    assert(#env.written == 1 and env.written[1] == "/sdr/a.lua")
    local left = env.files["/sdr/a.lua"].annotations
    assert(#left == 2 and left[1].text == "first" and left[2].text == "a page bookmark", "the others are kept, in order")
    assert(env.files["/sdr/a.lua"].doc_props.title == "Alpha", "the rest of the settings is kept")
    -- Again: it isn't there any more, nothing is written
    assert(QuotesDb.delete(env, a, { a.notes[2] }) == "deleted" and #env.written == 1)
    assert(#byFile(QuotesDb.load(env))["/books/a.epub"].notes == 1)
    -- All of a book's notes at once: one writing, the book listed no more
    local b = world()
    local book = byFile(QuotesDb.load(b))["/books/a.epub"]
    assert(QuotesDb.delete(b, book, book.notes) == "deleted" and #b.written == 1)
    assert(byFile(QuotesDb.load(b))["/books/a.epub"] == nil)
    assert(#b.files["/sdr/a.lua"].annotations == 1, "its page bookmark stays")
    -- A note of a book in pages, whose ends are tables: found by its moment and page
    local p = world()
    local pb = byFile(QuotesDb.load(p))["/books/b.pdf"]
    assert(QuotesDb.delete(p, pb, pb.notes) == "deleted" and #p.files["/sdr/b.lua"].annotations == 0)
    p = world()
    p.open = "/books/b.pdf"
    pb = byFile(QuotesDb.load(p))["/books/b.pdf"]
    assert(QuotesDb.delete(p, pb, pb.notes) == "asked" and byFile(QuotesDb.load(p))["/books/b.pdf"] == nil)
    -- A file that can't be written: said
    local c = world()
    c.fail_write = true
    local ca = byFile(QuotesDb.load(c))["/books/a.epub"]
    assert(QuotesDb.delete(c, ca, { ca.notes[1] }) == false)
end

-- Deleting a note of the book open in KOReader: asked of it, the file left alone
do
    local env = world()
    env.open = "/books/a.epub"
    local a = byFile(QuotesDb.load(env))["/books/a.epub"]
    assert(QuotesDb.delete(env, a, { a.notes[1] }) == "asked")
    assert(#env.written == 0 and #env.asked == 1 and env.asked[1].file == "/books/a.epub")
    -- Meanwhile it isn't listed, and the request stays while the book is open
    local again = byFile(QuotesDb.load(env))["/books/a.epub"]
    assert(#again.notes == 1 and again.notes[1].text == "third")
    assert(#env.asked == 1 and #env.written == 0)
    -- KOReader closed without doing it: done on the file the next time the notes are read
    env.open = nil
    again = byFile(QuotesDb.load(env))["/books/a.epub"]
    assert(#env.asked == 0 and #env.written == 1 and #again.notes == 1)
    assert(#env.files["/sdr/a.lua"].annotations == 2)
    -- A request for a book whose settings are gone is dropped; one that can't be done stays
    env.asked = { { file = "/books/gone.epub", datetime = "x", page = "y" } }
    QuotesDb.load(env)
    assert(#env.asked == 0)
    env.fail_write = true
    env.asked = { QuotesDb.key("/books/a.epub", again.notes[1]) }
    QuotesDb.load(env)
    assert(#env.asked == 1)
end

-- The vocabulary's words: among the notes of the book they were looked up in, by its title
do
    local env = world()
    env.vocabulary = {
        { word = "borbottare", highlight = "borbottò", prev_context = "era quasi spavento.\n‘Lo sapevo!’ ",
          next_context = " stizzito. ‘Era chiaro!", time = os.time{ year = 2026, month = 12, day = 9, hour = 23 }, title = "Alpha" },
        { word = "other", time = os.time{ year = 2026, month = 12, day = 1, hour = 8 }, title = "Alpha" },
        -- A book with no title is known by its file's name; one with words alone is listed;
        -- a title that is no book's has its words all the same
        { word = "pages", time = 5, title = "b" },
        { word = "alone", time = 6, title = "c" },
        { word = "lost", time = 7, title = "A book long gone" },
    }
    local books = QuotesDb.load(env)
    local by = byFile({ unpack(books, 1, 4) })
    assert(#books == 5, "four books and a title, found " .. #books)
    local a = by["/books/a.epub"]
    assert(#a.notes == 4 and a.notes[3].vocab and a.notes[3].word == "borbottare" and a.notes[3].text == "borbottare")
    assert(a.notes[3].sentence == "… era quasi spavento. ‘Lo sapevo!’ borbottò stizzito. ‘Era chiaro! …", a.notes[3].sentence)
    assert(a.notes[3].before == "… era quasi spavento. ‘Lo sapevo!’ " and a.notes[3].shown == "borbottò"
        and a.notes[3].after == " stizzito. ‘Era chiaro! …", "the sentence's three parts, their spaces kept")
    assert(a.notes[4].word == "other" and a.notes[4].sentence == nil and a.notes[4].shown == nil, "a word with no sentence kept")
    -- A word at the end of its line in the book: KOReader keeps what follows right against
    -- it, and a space is put back; not before a comma or a quote; the no-break space of an
    -- empty line is a space
    local first_words = env.vocabulary
    env.vocabulary = {
        { word = "fund", highlight = "funds", prev_context = "companies\n\194\160\nNonprofit\nPension ",
          next_context = "Political parties\nPublic", time = 1, title = "Alpha" },
        { word = "daimon", highlight = "daimones", prev_context = "spiriti, ", next_context = ", anime", time = 2, title = "Alpha" },
        { word = "dog", prev_context = "Città", next_context = "’s tail", time = 3, title = "Alpha" },
        { word = "ora", prev_context = "e ", next_context = "è tardi", time = 4, title = "Alpha" },
    }
    local spaced = byFile(QuotesDb.load(env))["/books/a.epub"].notes
    assert(spaced[3].sentence == "… companies Nonprofit Pension funds Political parties Public …", spaced[3].sentence)
    assert(spaced[4].sentence == "… spiriti, daimones, anime …", spaced[4].sentence)
    assert(spaced[5].sentence == "… Città dog’s tail …", spaced[5].sentence)
    assert(spaced[6].sentence == "… e ora è tardi …", spaced[6].sentence)
    env.vocabulary = first_words
    assert(a.latest:match("^2026%-12%-09"), "the book's last note is its last word")
    assert(#by["/books/b.pdf"].notes == 2 and #by["/books/c.epub"].notes == 1 and by["/books/c.epub"].notes[1].vocab)
    local lost = books[5]
    assert(lost.title == "A book long gone" and lost.file == nil and not lost.exists and lost.key == "title:A book long gone")
    -- Looked for in the word and in its sentence
    assert(QuotesDb.matches(a.notes[3], "stizzito", string.lower) and QuotesDb.matches(a.notes[3], "borbottare", string.lower))
    -- Deleted from the vocabulary, with a note of the book in the same go: the book's file once
    assert(QuotesDb.delete(env, a, { a.notes[3], a.notes[1] }) == "deleted")
    assert(#env.vocabulary == 4 and #env.written == 1 and #env.files["/sdr/a.lua"].annotations == 2)
    -- A word alone: the book's file isn't written; the same with the book open in KOReader
    assert(QuotesDb.delete(env, a, { a.notes[4] }) == "deleted" and #env.written == 1 and #env.vocabulary == 3)
    env.open = "/books/c.epub"
    local c = by["/books/c.epub"]
    assert(QuotesDb.delete(env, c, c.notes) == "deleted" and #env.asked == 0 and #env.vocabulary == 2)
    -- The title with no book: its words deleted, nothing else touched
    env.open = nil
    assert(QuotesDb.delete(env, lost, lost.notes) == "deleted" and #env.vocabulary == 1 and #env.written == 1)
    assert(#QuotesDb.load(env) == 3, "the books left are those with notes or words")
    -- A vocabulary that can't be read: the notes are listed without it
    env.words = function() error("locked") end
    assert(#QuotesDb.load(env) == 3 - 0 and #byFile(QuotesDb.load(env))["/books/b.pdf"].notes == 1)
end

-- The search: in what was highlighted or in the comment, small letters against small letters
do
    local lower = string.lower
    local item = note("2026-12-01 10:00:00", "/a[1]", "The Quick fox", "A Comment (here)")
    assert(QuotesDb.matches(item, "quick", lower) and QuotesDb.matches(item, "comment (", lower))
    assert(not QuotesDb.matches(item, "slow", lower))
    -- A text taken as it is, not as a pattern; a note with no comment
    assert(not QuotesDb.matches(item, "q.ick", lower))
    assert(not QuotesDb.matches({ text = "alone" }, "comment", lower))
end

-- The note to go to: written and read back, a place in pages as a number
do
    QuotesDb.GOTO = os.tmpname()
    assert(QuotesDb.writeGoto("/books/a b.epub", "/body/p[3]/text().12"))
    local file, page = QuotesDb.readGoto()
    assert(file == "/books/a b.epub" and page == "/body/p[3]/text().12")
    assert(QuotesDb.writeGoto("/books/b.pdf", 12))
    file, page = QuotesDb.readGoto()
    assert(file == "/books/b.pdf" and page == 12)
    os.remove(QuotesDb.GOTO)
    assert(QuotesDb.readGoto() == nil)
end

-- A book's checksum, and how far into it: all of it once it's finished, nil with no place
do
    local function loaded(extra)
        local env = world()
        for name, value in pairs(extra) do env.files["/sdr/a.lua"][name] = value end
        return byFile(QuotesDb.load(env))["/books/a.epub"]
    end
    local book = loaded({ partial_md5_checksum = "abc", percent_finished = 0.42 })
    assert(book.md5 == "abc" and book.percent == 0.42)
    assert(loaded({ percent_finished = 0.9, summary = { status = "complete" } }).percent == 1)
    assert(loaded({ percent_finished = 1.2 }).percent == 1)
    book = loaded({})
    assert(book.md5 == nil and book.percent == nil)
end

print("ok")
