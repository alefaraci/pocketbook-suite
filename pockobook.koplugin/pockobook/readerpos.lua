--[[--
PocKoBook: a place in an EPUB, as KOReader has it and as the PocketBook's own reader has
it, turned one into the other, so the two readers can go on from where the other left off
(homesync.lua writes and reads the firmware's).

The firmware's reader keeps its place in the library database as an EPUB CFI, the
standard's way of naming a place in an EPUB, after a prefix of its own:

    pbr:/webkit?##epubcfi(/6/10!/4/24/1:415)

/6 is the package file's spine, /10 the spine's fifth item (elements count by twos), "!"
goes into that item's file, /4 is its body, /24 the body's twelfth element, /1 the text
before that element's first child element, :415 the character in it. (Checked against the
three books the firmware's reader had left a place in, on 2026-12-08: each named a
sensible place in the real file.)

KOReader's place is an xpointer into its own tree of the book:

    /body/DocFragment[5]/body/p[10]/text().415

DocFragment[5] is the spine's fifth item, then the elements by name, each numbered among
its siblings of the same name (no number when it's the only one), then a text node and a
character.

So between the two, the spine item's number carries straight over, and the path inside the
file is the same walk counted two ways: by every element (CFI) or by elements of a name
(xpointer). To recount it the file itself is read from the EPUB (KOReader's
getDocumentFileContent) and its elements are listed: a small reader of tags, not an XML
parser, which is enough for the well formed XHTML an EPUB has. The spine comes from the
package file, found through META-INF/container.xml.

What's kept is the paragraph, and the character in it when the text nodes match. KOReader's
tree isn't always the file's (it can add or drop a node), so:
- to a CFI: the walk stops at the last element found in the file, and names that;
- to an xpointer: the result is checked with KOReader (getNormalizedXPointer), without the
  text node if with it it isn't found, then element by element up the path. With nothing
  found there's no xpointer, and the caller falls back on the page counts.

Only EPUBs, and only places in a spine item's file: anything else gives nil.
]]

local logger = require("logger")

local ReaderPos = {}

-- Elements HTML never closes, should a file leave them open
local VOID = { area = true, base = true, br = true, col = true, embed = true, hr = true, img = true,
    input = true, link = true, meta = true, param = true, source = true, track = true, wbr = true }

--- The elements of a file as a tree: { tag = , attrs = (the start tag's text), [1..] = child
--- elements and strings of text }. Comments, declarations and processing instructions
--- aren't in it; text either side of them is one string.
function ReaderPos.parse(source)
    local root = { tag = "#root" }
    local stack = { root }
    local function addText(text)
        if text == "" then return end
        local node = stack[#stack]
        if type(node[#node]) == "string" then node[#node] = node[#node] .. text else node[#node + 1] = text end
    end
    local pos, len = 1, #source
    while pos <= len do
        local lt = source:find("<", pos, true)
        if not lt then
            addText(source:sub(pos))
            break
        end
        addText(source:sub(pos, lt - 1))
        if source:sub(lt, lt + 3) == "<!--" then
            local _s, e = source:find("-->", lt + 4, true)
            pos = (e or len) + 1
        elseif source:sub(lt, lt + 8) == "<![CDATA[" then
            local s, e = source:find("]]>", lt + 9, true)
            addText(source:sub(lt + 9, (s or len + 1) - 1))
            pos = (e or len) + 1
        elseif source:sub(lt, lt + 1) == "<?" then
            local _s, e = source:find("?>", lt + 2, true)
            pos = (e or len) + 1
        elseif source:sub(lt, lt + 1) == "<!" then
            -- A declaration, perhaps with an internal subset in brackets
            local e = lt + 2
            local depth = 0
            while e <= len do
                local c = source:sub(e, e)
                if c == "[" then depth = depth + 1
                elseif c == "]" then depth = depth - 1
                elseif c == ">" and depth <= 0 then break end
                e = e + 1
            end
            pos = e + 1
        elseif source:sub(lt, lt + 1) == "</" then
            local e = source:find(">", lt + 2, true) or len
            local name = source:sub(lt + 2, e - 1):match("^%s*([^%s>]+)")
            -- Closes the nearest open element of that name, and those left open in it
            for i = #stack, 2, -1 do
                if stack[i].tag == name then
                    for _ = i, #stack do stack[#stack] = nil end
                    break
                end
            end
            pos = e + 1
        else
            -- A start tag: to its ">", past any in a quoted attribute value
            local e, quote = lt + 1, nil
            while e <= len do
                local c = source:sub(e, e)
                if quote then
                    if c == quote then quote = nil end
                elseif c == '"' or c == "'" then quote = c
                elseif c == ">" then break end
                e = e + 1
            end
            local inside = source:sub(lt + 1, e - 1)
            local name = inside:match("^([^%s/>]+)")
            if name then
                local element = { tag = name, attrs = inside }
                local parent = stack[#stack]
                parent[#parent + 1] = element
                if inside:sub(-1) ~= "/" and not VOID[name:lower()] then stack[#stack + 1] = element end
            else
                addText("<") -- a stray "<": text
            end
            pos = e + 1
        end
    end
    return root
end

-- A tag's name without a namespace prefix
local function plain(tag)
    return (tag:match(":(.+)$") or tag)
end

-- The value of an attribute in a start tag's text
local function attribute(attrs, name)
    return attrs:match("[%s]" .. name .. '%s*=%s*"([^"]*)"') or attrs:match("[%s]" .. name .. "%s*=%s*'([^']*)'")
end

-- The first child element of a name
local function child(node, name)
    for _i, c in ipairs(node) do
        if type(c) == "table" and plain(c.tag) == name then return c end
    end
end

-- Whether a string of text is more than white space: what KOReader keeps as a text node
local function inked(text)
    return text:find("%S") ~= nil
end

-- A path in the EPUB from the folder of another, "%20" and the like as characters
local function resolve(base_dir, href)
    href = href:gsub("#.*$", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    local parts = {}
    for part in ((base_dir ~= "" and (base_dir .. "/") or "") .. href):gmatch("[^/]+") do
        if part == ".." then parts[#parts] = nil elseif part ~= "." then parts[#parts + 1] = part end
    end
    return table.concat(parts, "/")
end

local spines = setmetatable({}, { __mode = "k" }) -- document -> its spine, or false
local last = setmetatable({}, { __mode = "k" }) -- document -> { path = , tree = } last file read

--- The book's spine: { step = the spine's step in a CFI (6 as a rule), [n] = the n-th
--- item's path in the EPUB }, or nil when it can't be read.
function ReaderPos.spine(document)
    if spines[document] ~= nil then return spines[document] or nil end
    local found = false
    local ok, err = pcall(function()
        local container = document:getDocumentFileContent("META-INF/container.xml")
        local opf_path = container and container:match('full%-path%s*=%s*"([^"]+)"')
            or container and container:match("full%-path%s*=%s*'([^']+)'")
        local opf = opf_path and document:getDocumentFileContent(opf_path)
        if not opf then return end
        local package = child(ReaderPos.parse(opf), "package")
        if not package then return end
        local hrefs, spine, step, elements = {}, nil, nil, 0
        for _i, c in ipairs(package) do
            if type(c) == "table" then
                elements = elements + 1
                if plain(c.tag) == "manifest" then
                    for _j, item in ipairs(c) do
                        if type(item) == "table" then
                            local id, href = attribute(item.attrs, "id"), attribute(item.attrs, "href")
                            if id and href then hrefs[id] = href end
                        end
                    end
                elseif plain(c.tag) == "spine" then
                    spine, step = c, 2 * elements
                end
            end
        end
        if not spine then return end
        local dir = opf_path:match("^(.*)/[^/]*$") or ""
        local items = { step = step }
        for _i, itemref in ipairs(spine) do
            if type(itemref) == "table" then
                local href = hrefs[attribute(itemref.attrs, "idref") or ""]
                -- An item with no file still has its place in the count
                items[#items + 1] = href and resolve(dir, href) or false
            end
        end
        if #items > 0 then found = items end
    end)
    if not ok then logger.warn("PocKoBook: the book's spine wasn't read:", err) end
    spines[document] = found
    return found or nil
end

-- A spine item's file as a tree (the last one read is kept)
local function fileTree(document, path)
    local kept = last[document]
    if kept and kept.path == path then return kept.tree end
    local source = document:getDocumentFileContent(path)
    if not source then return nil end
    local tree = ReaderPos.parse(source)
    last[document] = { path = path, tree = tree }
    return tree
end

-- The n-th child element of a node (n from 1), and that child's number among those of its
-- name, and how many of its name there are
local function elementAt(node, n)
    local count, found = 0, nil
    for _i, c in ipairs(node) do
        if type(c) == "table" then
            count = count + 1
            if count == n then found = c break end
        end
    end
    if not found then return nil end
    local same, index = 0, 0
    for _i, c in ipairs(node) do
        if type(c) == "table" and c.tag == found.tag then
            same = same + 1
            if c == found then index = same end
        end
    end
    return found, index, same
end

-- A node's index-th child element of a name, and its number among all its child elements
local function elementNamed(node, name, index)
    local all, same = 0, 0
    for _i, c in ipairs(node) do
        if type(c) == "table" then
            all = all + 1
            if c.tag == name or plain(c.tag) == name then
                same = same + 1
                if same == index then return c, all end
            end
        end
    end
end

--- KOReader's xpointer as the firmware reader's CFI ("/6/10!/4/24/1:415", without the
--- "epubcfi(" around it), or nil.
function ReaderPos.cfi(document, xpointer)
    if type(xpointer) ~= "string" then return nil end
    local spine = ReaderPos.spine(document)
    if not spine then return nil end
    local fragment, rest = xpointer:match("^/body/DocFragment%[(%d+)%](.*)$")
    if not fragment then
        rest = xpointer:match("^/body/DocFragment(.*)$")
        fragment = rest and "1"
    end
    fragment = tonumber(fragment)
    local path = fragment and spine[fragment]
    if not path then return nil end
    local ok, tree = pcall(fileTree, document, path)
    local html = ok and tree and child(tree, "html")
    local cfi = "/" .. spine.step .. "/" .. (2 * fragment) .. "!"
    if not html then return cfi end

    -- The character, and the steps: elements by name, then perhaps a text node
    local offset = rest:match("%.(%d+)$")
    rest = rest:gsub("%.%d+$", "")
    local node, text_index = html, nil
    for step in rest:gmatch("/([^/]+)") do
        local name, index = step:match("^(.-)%[(%d+)%]$")
        name, index = name or step, tonumber(index) or 1
        if name == "text()" then
            text_index = index
            break
        end
        local found, all = elementNamed(node, name, index)
        if not found then break end -- KOReader's tree and the file part ways: the element so far
        cfi = cfi .. "/" .. (2 * all)
        node = found
    end
    if node == html then return cfi end
    if text_index then
        -- KOReader's text nodes are the file's strings with something in them; a CFI's are
        -- the strings between elements, one before each and one after the last
        local elements, inked_seen = 0, 0
        for _i, c in ipairs(node) do
            if type(c) == "table" then
                elements = elements + 1
            elseif inked(c) then
                inked_seen = inked_seen + 1
                if inked_seen == text_index then
                    cfi = cfi .. "/" .. (2 * elements + 1)
                    local at = math.min(tonumber(offset) or 0, #c)
                    return cfi .. ":" .. at
                end
            end
        end
    end
    return cfi
end

--- The firmware reader's CFI as KOReader's xpointer, checked with KOReader, or nil.
function ReaderPos.xpointer(document, cfi)
    if type(cfi) ~= "string" then return nil end
    cfi = cfi:match("epubcfi%((.*)%)") or cfi
    cfi = cfi:gsub("%b[]", "") -- without the assertions a CFI may carry in brackets
    local spine = ReaderPos.spine(document)
    if not spine then return nil end
    local head, inside = cfi:match("^(.-)!(.*)$")
    if not head then head, inside = cfi, "" end
    local step, item = head:match("^/(%d+)/(%d+)")
    step, item = tonumber(step), tonumber(item)
    if not item or step ~= spine.step or item % 2 ~= 0 then return nil end
    local fragment = item / 2
    local path = spine[fragment]
    if not path then return nil end
    local base = #spine == 1 and "/body/DocFragment" or ("/body/DocFragment[" .. fragment .. "]")

    -- KOReader's own check: the xpointer as it has it, or nothing
    local function known(xp)
        local ok, normal = pcall(document.getNormalizedXPointer, document, xp)
        if ok and type(normal) == "string" and normal ~= "" then return normal end
    end

    local ok, tree = pcall(fileTree, document, path)
    local html = ok and tree and child(tree, "html")
    local offset = inside:match(":(%d+)")
    inside = inside:gsub("[:~@%[].*$", "") -- the steps alone
    local steps = {}
    for n in inside:gmatch("/(%d+)") do steps[#steps + 1] = tonumber(n) end

    local tries = {} -- from the most exact
    if html then
        local node, xp = html, base
        for i, n in ipairs(steps) do
            if n % 2 == 0 then
                local found, index, same = elementAt(node, n / 2)
                if not found then break end
                xp = xp .. "/" .. plain(found.tag) .. (same > 1 and ("[" .. index .. "]") or "")
                node = found
                table.insert(tries, 1, xp)
            else
                -- The text in the slot before the ((n + 1) / 2)-th element: KOReader's
                -- text node number is how many strings with something in them come first
                local slot, elements, inked_seen, total = (n - 1) / 2, 0, 0, 0
                local target
                for _j, c in ipairs(node) do
                    if type(c) == "table" then
                        elements = elements + 1
                    elseif inked(c) then
                        total = total + 1
                        if elements == slot and not target then target = total end
                    end
                end
                if target and i == #steps then
                    local text = xp .. "/text()" .. (total > 1 and ("[" .. target .. "]") or "")
                    table.insert(tries, 1, text .. ".0")
                    if offset then table.insert(tries, 1, text .. "." .. offset) end
                end
                break
            end
        end
    end
    tries[#tries + 1] = base
    for _i, xp in ipairs(tries) do
        local normal = known(xp)
        if normal then return normal end
    end
    return nil
end

return ReaderPos
