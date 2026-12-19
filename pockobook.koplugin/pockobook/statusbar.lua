--[[--
The system's status bar, as it shows above the reader's menu: the day and time, a handle
for the system panel, and Wi-Fi, frontlight (with an A on Auto, as the firmware's) and
battery icons. KOReader fills the screen, so the plugin draws its own.

PocKoBook: the day is in KOReader's language; with flight mode on in the PocketBook the
firmware's aeroplane is where the Wi-Fi icon would be (flightmode.lua); with Bluetooth on
its icon is at the Wi-Fi icon's left (bluetooth.lua), plain, or with two dots beside the
headphones' icon while they're connected, or with waves beside a note or an audiobook's
icon while the PocketBook plays one through them (playing.lua).

Measured from the firmware's captures: the bar is dp(56) high with a line under it; the
icons are the theme's, side by side, dp(15.2) from the right edge. The day and time, and the
handle, measured again on a capture of the home screen beside one of the reader's menu
(2026-12-10: the user saw them shift a little from one to the other): the text is dp(17.5)
high (38 px on the Era Lite, a pixel less than the screens' body text), starts dp(15.2) in,
and stands on a line dp(34.5) down; the handle is the plugin's drawing of the firmware's
(icons/pockobook_panel_open.svg), whose place in its own box is the firmware's when the box
is in the middle of the bar.

The icons follow changes nothing announces (the firmware connecting or idling Wi-Fi by
itself, the battery, the frontlight), and the time the clock: while a bar is on screen,
every few seconds they are looked up again, and the top window's bar repainted if they've
changed. Its owner (the screen that shows it) is what's repainted. Behind or asleep
nothing is looked at (StatusBar.pause): the next drawing of a bar starts it again.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")

local Bluetooth = require("pockobook/bluetooth")
local Draw = require("pockobook/draw")
local Features = require("pockobook/features")
local FlightMode = require("pockobook/flightmode")
local Icons = require("pockobook/icons")
local Light = require("pockobook/light")
local Playing = require("pockobook/playing")
local Theme = require("pockobook/theme")

local StatusBar = Widget:extend{
    width = nil,
    -- The handle for the system panel; screens that don't open it leave it out
    show_handle = true,
    -- The window that shows it, repainted when the icons change
    owner = nil,
}

-- Seconds between looks at the icons
StatusBar.watch_seconds = 3

function StatusBar:init()
    self.dimen = Geom:new{ w = self.width, h = Theme.status_bar_height + Theme.line }
    self.handle_icon = self.show_handle and Icons.widget("pockobook_panel_open") or nil
end

-- The area to tap to open the system panel, relative to the bar
function StatusBar:getHandleArea()
    local w = Theme.dp(80)
    return Geom:new{ x = math.floor((self.width - w) / 2), y = 0, w = w, h = Theme.status_bar_height }
end

local function batteryIcon()
    local powerd = Device:getPowerDevice()
    if Device:hasBattery() then
        if powerd:isCharging() then return "batery_charging" end
        local level = math.floor((powerd:getCapacity() + 5) / 10) * 10
        return "batery_" .. math.max(0, math.min(100, level))
    end
end

-- On a PocketBook, as the firmware's bar: Wi-Fi on in the system panel but not connected
-- (the radio idles until something connects) is the outlined icon
local function wifiIcon()
    if not Device:hasWifiToggle() then return nil end
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr:isWifiOn() then
        -- KOReader doesn't know the signal strength, so connected shows full bars
        return NetworkMgr:isConnected() and "wifi_4" or "wifi_0"
    end
    local NetAgent = require("pockobook/netagent")
    if NetAgent.available() and NetAgent.switchKnown() then return "wifi_sleep" end
end

local function frontlightIcon()
    if Device:hasFrontlight() and Device:getPowerDevice():isFrontlightOn() then
        return Light.isStatusAuto() and "panel_lamp_auto" or "panel_lamp"
    end
end

-- The firmware's aeroplane while its flight mode is on, where the Wi-Fi icon
-- would be (there's no Wi-Fi then), as the firmware's own bar has it
local function flightIcon()
    if Features.status_bar_flight_mode and FlightMode.on() then return "panel_flight_mode" end
end

-- What the PocketBook is playing behind KOReader: an audiobook, or music
local function playingIcon()
    if not Features.status_bar_audio then return nil end
    if Playing.audiobook() then return "panel_audio_book_playing" end
    if Playing.music() then return "panel_mediaplayer" end
end

-- The firmware's Bluetooth icon while Bluetooth is on, at the Wi-Fi icon's left,
-- and at its own left what is played or connected, as the firmware's own bar has them:
-- - on, nothing connected: the plain icon;
-- - headphones connected, nothing playing: the icon with two dots, and the headphones;
-- - playing through them: the icon with waves, and the note or the audiobook.
-- Gives the two icons' names, either of which may be nil
local function bluetoothIcons()
    local playing = playingIcon()
    if not (Features.status_bar_bluetooth and Bluetooth.on()) then return nil, playing end
    if Features.status_bar_audio and Bluetooth.connected() then
        if playing then return "panel_bluetooth_audio_streaming", playing end
        return "panel_bluetooth_connected", "panel_headphones_bluetooth"
    end
    return "panel_bluetooth_on", playing
end

-- From the right: battery, frontlight, Wi-Fi (or the aeroplane), Bluetooth, and what's
-- played or connected. A place may be empty
local PLACES = 5
local function iconNames()
    local bluetooth, audio = bluetoothIcons()
    return { batteryIcon(), frontlightIcon(), flightIcon() or wifiIcon(), bluetooth, audio }
end

-- What a bar shows, to tell when it has changed: its icons, and the time to the minute
local function iconsKey(names)
    local key = {}
    for i = 1, PLACES do key[i] = names[i] or "" end
    key[PLACES + 1] = os.date("%H:%M")
    return table.concat(key, " ")
end

local painted = setmetatable({}, { __mode = "k" }) -- the bars drawn, and what they showed
local watching = false

local function watch()
    watching = false
    local top = UIManager:getTopmostVisibleWidget()
    local now = iconsKey(iconNames())
    local any = false
    for bar, key in pairs(painted) do
        if bar.owner and UIManager:isWidgetShown(bar.owner) then
            any = true
            if bar.owner == top and now ~= key then
                -- Asked once: a bar its owner no longer paints isn't asked again
                painted[bar] = now
                UIManager:setDirty(bar.owner, function() return "ui", bar.dimen end)
            end
        else
            painted[bar] = nil
        end
    end
    if any then
        watching = true
        UIManager:scheduleIn(StatusBar.watch_seconds, watch)
    end
end

--- KOReader behind, or the device asleep: nothing is looked at until a bar is next drawn
--- (coming back in front KOReader draws everything again).
function StatusBar.pause()
    if watching then
        UIManager:unschedule(watch)
        watching = false
    end
end

-- The day in KOReader's language, as the firmware's bar has it in the system's
-- ("Tue 13:43", "Mar 13:43"): os.date gives it in English whatever the language, and
-- KOReader has the days' short names translated (datetime.lua)
local function dayAndTime()
    local day = os.date("%a")
    local ok, datetime = pcall(require, "datetime")
    local said = ok and type(datetime) == "table" and type(datetime.shortDayOfWeekTranslation) == "table"
        and datetime.shortDayOfWeekTranslation[day]
    return (type(said) == "string" and said ~= "" and said or day) .. os.date(" %H:%M")
end

function StatusBar:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local h = Theme.status_bar_height
    Draw.fill(bb, x, y, self.width, h, Theme.WHITE)
    Draw.fill(bb, x, y + h, self.width, Theme.line, Theme.BLACK)

    local time = TextWidget:new{
        text = dayAndTime(),
        face = Theme.facePixels(Theme.dp(17.5)),
    }
    -- By its baseline, not its height: where the letters stand is what was measured
    time:paintTo(bb, x + Theme.dp(15.2), y + Theme.dp(34.5) - time:getBaseline())
    time:free()

    if self.handle_icon then
        local isize = self.handle_icon:getSize()
        self.handle_icon:paintTo(bb, x + math.floor((self.width - isize.w) / 2), y + math.floor((h - isize.h) / 2))
    end

    local right = x + self.width - Theme.dp(15.2)
    local names = iconNames()
    if self.owner then
        painted[self] = iconsKey(names)
        if not watching then
            watching = true
            UIManager:scheduleIn(StatusBar.watch_seconds, watch)
        end
    end
    for i = 1, PLACES do
        local icon = names[i] and Icons.widget(names[i])
        if icon then
            local isize = icon:getSize()
            right = right - isize.w
            icon:paintTo(bb, right, y + math.floor((h - isize.h) / 2))
        end
    end
end

return StatusBar
