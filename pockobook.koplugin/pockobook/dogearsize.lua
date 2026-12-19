--[[--
PocKoBook: KOReader's sign on a bookmarked page, the dog-ear at the page's top right
corner, bigger, drawn as a corner of the page folded, and nothing of the page showing
through it.

KOReader makes it as wide as the larger of the top and right margins, and between a
fortieth and a thirty-second of the screen's shorter side (ReaderDogear: 32 to 40 pixels on
this reader), so it never lies on the text. Here it's SCALE times what KOReader would make
it, whatever the margins (107 to 134 pixels): it may lie on the end of the first lines, which
the user doesn't mind (2026-12-08), as long as no text shows through it.

ReaderDogear makes its icon in setupDogear, with the size it's given, again whenever the
margins change: this book's dog-ear gets a setupDogear of its own, which asks KOReader's for
SCALE times as much, and is called once for the size it has by now. The dog-ear is the
book's own (ReaderView makes one for each): nothing of KOReader's is changed past this book.

The image is the plugin's own, not KOReader's dogear.alpha.svg: the icon KOReader makes is
pointed at icons/pockobook_dogear.svg. An icon widget draws the file it has when it's
first asked to, so the file is changed right after KOReader makes the widget. What the
plugin's image has that KOReader's hasn't:

- its line is 1/SCALE as thick: a vector image drawn bigger has its line as much thicker,
  and this way it's as thick as KOReader's;
- it's filled: the folded corner white, where KOReader's is half see-through, and the
  corner past the fold black, where KOReader's is white;
- the fold isn't square: its line runs at 30 degrees, not 45, so the folded corner is
  turned 30 degrees anticlockwise and has unequal sides, neither along the screen's edges.

In night mode KOReader inverts the whole screen, icons with it, and the black past the fold
would be a glaring white: there is a second image for it, icons/pockobook_dogear_night.svg,
with a grey that inverted is a lighter grey. Which of the two is asked each time the dog-ear
is drawn (its paintTo, wrapped for this book's), since night mode is turned on and off with
the book open and the whole screen is drawn again when it is.

Both images are written by strumenti/disegna-orecchia.py, in the project, for this SCALE:
change the number here, run it again. Without the day's file the dog-ear is KOReader's
image, bigger, line and all; without the night's, the day's.
]]

local Device = require("device")
local lfs = require("libs/libkoreader-lfs")

local DogearSize = {}

-- How many times KOReader's size. The images in icons/ are drawn for this number
DogearSize.SCALE = 3.33

local function existing(path)
    return path and lfs.attributes(path, "mode") == "file" and path or nil
end

--- This book's dog-ear (ui.view.dogear) made SCALE times KOReader's size, with the plugin's
--- images, now and after. plugin_dir: where the plugin is, for the images.
function DogearSize.install(dogear, plugin_dir)
    if type(dogear) ~= "table" or type(dogear.setupDogear) ~= "function" then return end
    if rawget(dogear, "pockobook_dogear_size") then return end -- done for this book
    dogear.pockobook_dogear_size = true
    local day = existing(plugin_dir and (plugin_dir .. "/icons/pockobook_dogear.svg"))
    local night = day and existing(plugin_dir .. "/icons/pockobook_dogear_night.svg") or day

    -- The dog-ear's icon given the image for the screen as it is now
    local function useImage(self)
        local file = Device.screen.night_mode and night or day
        local icon = self.icon
        if file and type(icon) == "table" and icon.file ~= file then
            icon.file = file
            if icon._bb and icon.free then icon:free() end -- drawn already: drawn again
        end
    end

    local setup = dogear.setupDogear -- KOReader's, its class's
    -- The size KOReader has given it by now, if any: its own, not yet scaled
    local size = dogear.dogear_size
    dogear.setupDogear = function(self, new_size)
        -- Without a size KOReader's takes its largest
        new_size = new_size or self.dogear_max_size
        if type(new_size) ~= "number" then return setup(self, new_size) end
        setup(self, math.ceil(new_size * DogearSize.SCALE))
        -- The icon KOReader has just made, or the one of before
        useImage(self)
    end
    dogear:setupDogear(size)

    if type(dogear.paintTo) == "function" then
        local paint = dogear.paintTo
        dogear.paintTo = function(self, ...)
            useImage(self)
            return paint(self, ...)
        end
    end
end

return DogearSize
