-- PocKoBook: the reading statistics' pages laid out and "painted" off the reader, on the
-- stand-in of tests/fake-koreader.lua: nothing may be drawn outside the page, and no text
-- may be short of room, at the reader's sizes. How it looks is for the reader to show.
-- From the repository's root:   TZ=Europe/Rome luajit tests/test-stats-pages.lua
local Fake = dofile("tests/fake-koreader.lua")
local kit = Fake.install()
local Geom, Theme = kit.Geom, kit.Theme
local StatsMath = require("pockobook/statsmath")
local StatsPageAll = require("pockobook/statspageall")

local function T(y, m, d, h, mi)
    return os.time{ year = y, month = m, day = d, hour = h or 0, min = mi or 0, sec = 0 }
end
local function join(list) return table.concat(list, "; ") end

-- The page's place, as statsscreen.lua gives it: under the status bar and the header, over
-- the strip of the two dots
local top = Theme.status_bar_height + Theme.line + Theme.status_bar_height_panel
local body = Geom:new{ x = 0, y = top, w = Fake.width, h = Fake.height - Theme.dp(26) - top }

-- Years of reading, every day for hours: the widest numbers the page can have to show
local now = T(2026, 12, 8, 20, 0)
local rows, books = {}, {}
local day = StatsMath.dayStart(T(2024, 1, 1, 12, 0))
while day <= now do
    rows[#rows + 1] = { day + 9 * 3600, 3 * 3600 }
    rows[#rows + 1] = { day + 21 * 3600, 2 * 3600 }
    day = StatsMath.addDays(day, 1)
end
for i = 1, 120 do
    books[i] = { read_pages = 400, finished = true, finished_at = T(2026, 12, 1 + i % 7, 0, 0), rows = {} }
end
books[1].rows = rows
local full = StatsMath.summary({ books = books, rows = rows }, { day = 240, week = 7, month = 30, year = 200 }, now)

local page = StatsPageAll:new{ screen = { summary = full, now = now } }
page:layout(body)
Fake.reset()
page:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))
assert(#Fake.cut() == 0, "text short of room: " .. join(Fake.cut()))
local n = 0
for _id, rect in pairs(page.goal_rects) do
    n = n + 1
    assert(rect.w > 0 and rect.h > 0 and rect.y >= body.y, "a goal's row has a place")
end
assert(n == 4, "four goals to tap")
-- A tap on a goal's row asks for it to be changed; a tap elsewhere is nobody's
local asked_goal
page.screen.editGoal = function(_self, id) asked_goal = id end
local row = page.goal_rects.month
assert(page:onTap(Geom:new{ x = row.x + 50, y = row.y + 5, w = 0, h = 0 }) == true and asked_goal == "month", "the month's goal")
assert(page:onTap(Geom:new{ x = row.x + 50, y = page.cells_y + 5, w = 0, h = 0 }) == false, "not on a goal")
assert(page.heat.box == page.heat.pitch - page.heat.gap and page.heat.box >= Theme.dp(12), "the history's boxes are square, and big enough to see")
local said = " " .. table.concat(Fake.texts(), " | ") .. " "
assert(said:find("120 di 120", 1, true) and said:find("100%", 1, true), "all the books finished, and the ring says so")
assert(said:find("Giorno migliore", 1, true), "the history's foot")
assert(not said:find("Giorno della settimana", 1, true) and not said:find("Ora del giorno", 1, true), "no weekdays, no parts of the day")
-- (today's evening hours are still to come: 33 hours in the last seven days against 35)
assert(said:find("| −6% |", 1, true), "the week's change in its ring")
assert(said:find("| TUE |", 1, true) and said:find("| SAT |", 1, true), "every day's name beside the history, in capitals")
assert(said:find("| JUL |", 1, true), "the months' names in capitals too")
assert(said:find("| DEC |", 1, true), "the month that began last week has its name too, though near the edge")
assert(said:find("Obiettivi di lettura", 1, true), "the goals' title")

-- A reader's first days: little read, nothing finished
local few = { { T(2026, 12, 8, 9, 0), 1140 }, { T(2026, 12, 7, 23, 50), 1200 } }
local little = StatsMath.summary({ books = { { read_pages = 12, finished = false, rows = few } }, rows = few },
    { day = 30, week = 5, month = 2, year = 12 }, now)
page = StatsPageAll:new{ screen = { summary = little, now = now } }
page:layout(body)
Fake.reset()
page:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))
assert(#Fake.cut() == 0, "text short of room: " .. join(Fake.cut()))

-- Less read than the week before: the change in the week's box, with its sign
local uneven = {}
for i = 0, 6 do uneven[#uneven + 1] = { StatsMath.addDays(StatsMath.dayStart(now), -i) + 3600, 1000 } end
for i = 7, 13 do uneven[#uneven + 1] = { StatsMath.addDays(StatsMath.dayStart(now), -i) + 3600, 10000 / 7 } end
local less = StatsMath.summary({ books = { { read_pages = 12, finished = false, rows = uneven } }, rows = uneven },
    { day = 30, week = 5, month = 2, year = 12 }, now)
page = StatsPageAll:new{ screen = { summary = less, now = now } }
page:layout(body)
Fake.reset()
page:paintTo(Fake.bb())
assert(table.concat(Fake.texts(), " | "):find("−30%", 1, true), "thirty per cent less than the week before")
assert(#Fake.outside(body) == 0 and #Fake.cut() == 0, "and still inside the page")
-- A first week: nothing before to compare with
Fake.reset()
page = StatsPageAll:new{ screen = { summary = little, now = now } }
page:layout(body)
page:paintTo(Fake.bb())
assert(table.concat(Fake.texts(), " | "):find("| – |", 1, true), "no change to tell: a dash in the ring")

-- The history's squares: every day up to today has one, read or not, with an edge two pixels
-- thick in the third shade's grey (the user's, 2026-12-09: thicker than the single grey
-- pixel it was; black at first, then this grey)
local edges = 0
for _i, call in ipairs(Fake.calls) do
    if call.kind == "border" then
        edges = edges + 1
        assert(call.thick == 2 and call.color.gray == 0.67, "an edge of the third shade's grey, two pixels")
    end
end
assert(edges == 26 * 7 - 5 + 5, "a square for each day of 26 weeks but the five still to come, and five in the key")

-- Nothing to show: the boxes with dashes and a line saying why
for _i, why in ipairs{ "off", "empty", "unreadable" } do
    page = StatsPageAll:new{ screen = { error = why, now = now } }
    page:layout(body)
    Fake.reset()
    page:paintTo(Fake.bb())
    assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))
    said = table.concat(Fake.texts(), " | ")
    local lines = { off = "Le statistiche di lettura di KOReader sono spente", empty = "Nessun libro letto ancora",
        unreadable = "Le statistiche non si riescono a leggere adesso" }
    assert(said:find(lines[why], 1, true), "says why: a history that can't be read just now isn't said to be empty")
    assert(next(page.goal_rects) == nil, "no goals to tap")
end

-- The pages' dots, as the PocketBook's home screen has them (measured on its screenshot:
-- 17 pixels across, a hollow one's line 3 thick, their edges smoothed)
local W = require("pockobook/statswidgets")
local full_dot, ring_dot = W.dotCoverage(17, 3, true), W.dotCoverage(17, 3, false)
assert(#full_dot == 17 and #full_dot[1] == 17, "a square of the dot's size")
assert(full_dot[9][9] == 16 and ring_dot[9][9] == 0, "the middle: full, or empty")
assert(full_dot[1][1] == 0 and full_dot[17][17] == 0 and ring_dot[1][17] == 0, "nothing at the corners")
assert(ring_dot[9][1] == 16 and ring_dot[9][2] == 16 and ring_dot[9][3] == 16 and ring_dot[9][5] == 0, "a line three thick")
assert(full_dot[1][9] == 16 and full_dot[1][5] > 0 and full_dot[1][5] < 16, "the top row: solid in the middle, lighter towards its ends")
for row = 1, 17 do
    for col = 1, 17 do
        assert(full_dot[row][col] == full_dot[18 - row][col] and full_dot[row][col] == full_dot[row][18 - col]
            and full_dot[row][col] == full_dot[col][row], "round: the same from every side")
    end
end
Fake.reset()
W.dot(Fake.bb(), 100, 200, 17, 3, true)
assert(#Fake.outside(Geom:new{ x = 92, y = 192, w = 17, h = 17 }) == 0 and #Fake.calls > 0, "drawn round its centre, within its size")

-- The second page: the books one by one ------------------------------------------------------
-- The menu of a cover (filterpopup.lua), as far as the page goes: what it's opened with
local menus = {}
package.loaded["pockobook/filterpopup"] = { new = function(_class, o)
    menus[#menus + 1] = o
    return { show = function() o.shown = true end }
end }
local painted = 0
package.loaded["ui/uimanager"] = package.loaded["ui/uimanager"] or {}
package.loaded["ui/uimanager"].forceRePaint = function() painted = painted + 1 end
local StatsPageBooks = require("pockobook/statspagebooks")
local screen_rect = Geom:new{ x = 0, y = 0, w = Fake.width, h = Fake.height }

local function someBooks(count)
    local list = {}
    for i = 1, count do
        local first = T(2026, 1, 1 + i, 10, 0)
        local book_rows = {}
        for d = 0, 200, 2 do book_rows[#book_rows + 1] = { first + d * 86400, 3600 } end
        list[i] = {
            id = i, md5 = "m" .. i, pages = 1085, read_pages = 400, percent = 0.37,
            title = "Il nome della rosa e altre storie di un titolo molto, molto lungo davvero " .. i,
            authors = "Umberto Eco\nUn Coautore Dal Nome Lunghissimo Che Non Finisce Mai Davvero",
            reading = 101 * 3600, first = first, days = 101, last_read = book_rows[#book_rows][1],
            capped_time = 100 * 3600, capped_pages = 400, finished = false, rows = book_rows,
            file = i % 2 == 0 and ("/lib/" .. i .. ".epub") or nil,
        }
    end
    return list
end

local redrawn, opened = 0, nil
local function booksPage(list)
    local owner = { now = now, dimen = screen_rect }
    function owner:redraw() redrawn = redrawn + 1 end
    function owner:openBook(file) opened = file end
    local p = StatsPageBooks:new{ screen = owner, books = list }
    p:layout(body)
    return p
end

local list = someBooks(5)
local pb = booksPage(list)
Fake.reset()
pb:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))
said = table.concat(Fake.texts(), " | ")
assert(said:find("1 di 5", 1, true), "which book of how many")
assert(said:find("SESSIONI", 1, true) and said:find("FINE STIMATA", 1, true), "the Book info screen's nine boxes")
assert(said:find("Lettura per giorno", 1, true) and said:find("101 giorni di lettura", 1, true), "its days")
assert(said:find("37%", 1, true), "how far into it")
-- Long titles and names are cut to a line, never drawn past the page (review focus 5);
-- nothing else is short of room
for _i, call in ipairs(Fake.calls) do
    if call.kind == "text" and call.cut then
        assert(call.text:find("Il nome della rosa", 1, true) or call.text:find("Umberto Eco", 1, true),
            "text short of room: " .. call.text)
    end
end

-- Choosing a book: a tap on a cover at the side, a swipe over the covers, a key
local strip = pb.strip
local far = pb.flow.spots[2]
local right = Geom:new{ x = far.x + far.w - 10, y = strip.y + math.floor(strip.h / 2), w = 0, h = 0 }
assert(pb:onTap(right) == true and pb.flow.index == 3 and redrawn == 1, "a tap on the far right cover chooses it")
local over = Geom:new{ x = strip.x + 100, y = strip.y + 100, w = 0, h = 0 }
assert(pb:onSwipe{ pos = over, direction = "west" } == true and pb.flow.index == 4, "a swipe to the left: the next book")
assert(pb:onSwipe{ pos = over, direction = "east" } == true and pb.flow.index == 3, "to the right: the one before")
local below = Geom:new{ x = 600, y = strip.y + strip.h + 300, w = 0, h = 0 }
assert(pb:onSwipe{ pos = below, direction = "east" } == false and pb.flow.index == 3, "a swipe under the covers isn't the covers'")
assert(pb:step(1) == true and pb:step(1) == true and pb:step(1) == false and pb.flow.index == 5, "keys stop at the last book")
-- A tap on the chosen cover opens the book, if its file is there
local centre = Geom:new{ x = strip.x + math.floor(strip.w / 2), y = strip.y + math.floor(strip.h / 2), w = 0, h = 0 }
pb:onTap(centre)
assert(opened == nil, "book 5 has no file: a tap does nothing")
pb:step(-1)
pb:onTap(centre)
assert(opened == "/lib/4.epub", "book 4 opens")
Fake.reset()
pb:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))

-- A long press on a cover: the book chosen, then its menu under its cover
local asked = {}
pb.screen.askReset = function(_s, book) asked[#asked + 1] = "reset " .. book.id end
pb.screen.askDelete = function(_s, book) asked[#asked + 1] = "delete " .. book.id end
assert(pb:onHold(centre) == true and #menus == 1 and painted == 0 and pb.flow.index == 4)
local menu = menus[1]
assert(menu.shown and menu.plain and menu.centred and menu.below == pb.flow.spots[0])
assert(menu.choices[1].text == "Reset statistiche" and menu.choices[1].icon == "ci_demo_timer")
assert(menu.choices[2].text == "Elimina statistiche" and menu.choices[2].icon == "trash" and #menu.choices == 2)
menu.choices[1].callback()
menu.choices[2].callback()
local side = pb.flow.spots[-1]
assert(pb:onHold(Geom:new{ x = side.x + 5, y = centre.y, w = 0, h = 0 }) and pb.flow.index == 3 and painted == 1,
    "a cover at the side: chosen, and drawn before the menu")
menus[2].choices[2].callback()
assert(table.concat(asked, ", ") == "reset 4, delete 4, delete 3")
assert(pb:onHold(below) == false and #menus == 2, "elsewhere nothing")

-- A single book; a book just begun; and none at all
pb = booksPage(someBooks(1))
Fake.reset()
pb:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0 and table.concat(Fake.texts(), " | "):find("1 di 1", 1, true), "a single book")
assert(pb:step(1) == false and pb:step(-1) == false, "nowhere to go")
local begun = { { id = 1, md5 = "b", pages = 300, read_pages = 1, title = "Appena iniziato", authors = "",
    reading = 20, first = now - 60, days = 1, last_read = now - 60, capped_time = 20, capped_pages = 1,
    finished = false, rows = { { now - 60, 20 } } } }
pb = booksPage(begun)
Fake.reset()
pb:paintTo(Fake.bb())
assert(#Fake.outside(body) == 0, "drawn outside the page: " .. join(Fake.outside(body)))
assert(table.concat(Fake.texts(), " | "):find("letto oggi", 1, true), "read today")
pb = booksPage({})
Fake.reset()
pb:paintTo(Fake.bb())
assert(table.concat(Fake.texts(), " | "):find("Nessun libro letto ancora", 1, true), "no books: the page says so")
assert(pb:onTap(centre) == false and pb:step(1) == false and pb:onHold(centre) == false, "and takes nothing")

print("ok")
