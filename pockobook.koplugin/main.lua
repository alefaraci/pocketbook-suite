--[[--
PocKoBook: PocketBook's reader menu, book screens and keyboard over KOReader's reading
view, and the PocketBook's own state (library, dark mode, G-Sensor) kept the same as
KOReader's. What each part does is in its own file; which parts are on is in
pockobook/features.lua.

@module koplugin.pockobook
--]]

local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")
local _ = require("pockobook/l10n") -- the plugin's translations, then KOReader's

-- Every module of the plugin's own is required here, up front: one that can't be loaded
-- shows as KOReader starts, not at the tap that would first need it
local A2 = require("pockobook/a2")
local AlignToggle = require("pockobook/aligntoggle")
local BookStats = require("pockobook/bookstats")
local BottomBar = require("pockobook/bottombar")
local Contents = require("pockobook/contents")
local CoverFlow = require("pockobook/coverflow")
local DeepL = require("pockobook/deepl")
local DictLite = require("pockobook/dictlite")
local DictScreen = require("pockobook/dictscreen")
local ReplayRun = require("pockobook/replayrun")
local DogearSize = require("pockobook/dogearsize")
local Features = require("pockobook/features")
local FontTab = require("pockobook/fonttab")
local GearTab = require("pockobook/geartab")
local Held = require("pockobook/held")
local HighlightBoxes = require("pockobook/highlightboxes")
local HighlightLite = require("pockobook/highlightlite")
local HomeSync = require("pockobook/homesync")
local HyphenToggle = require("pockobook/hyphentoggle")
local Keyboard = require("pockobook/keyboard")
local LightDrag = require("pockobook/lightdrag")
local Menu = require("pockobook/menu")
local NetAgent = require("pockobook/netagent")
local NotePlain = require("pockobook/noteplain")
local Overlay = require("pockobook/overlay")
local PowerLogos = require("pockobook/powerlogos")
local QuotesReader = require("pockobook/quotesreader")
local RenderIcon = require("pockobook/rendericon")
local SelectionLite = require("pockobook/selectionlite")
local SettingsScreen = require("pockobook/settings")
local StatusBar = require("pockobook/statusbar")
local SystemGSensor = require("pockobook/systemgsensor")
local SystemNight = require("pockobook/systemnight")
local SystemPanel = require("pockobook/systempanel")
local Theme = require("pockobook/theme")
local TranslationLite = require("pockobook/translationlite")
local Turns = require("pockobook/turns")
local TweakRows = require("pockobook/tweakrows")
local WifiAlive = require("pockobook/wifialive")
local WifiRecover = require("pockobook/wifirecover")

local PocKoBook = WidgetContainer:extend{
    name = "pockobook",
    is_doc_only = true, -- only the reader, not the file manager
}

-- The middle of the page opens the menu on a double tap (the user, 2026-12-10; until then
-- on a tap, as in the firmware's reader). A single tap there does nothing; taps further out
-- still turn pages.
local MENU_ZONE = { ratio_x = 1/4, ratio_y = 1/8, ratio_w = 1/2, ratio_h = 3/4 }

-- While KOReader isn't telling double taps from taps (its "Disable double tap" setting, or
-- a message of its own on the screen: UIManager turns them off for whatever it shows), two
-- taps in the middle of the page close together (Menu.DOUBLE_TAP_S) are the double tap

-- The top of the page, where a swipe down opens the PocketBook's panel: as high as
-- KOReader's own zone for its top menu (an eighth of the screen), less the two edges where
-- a drag up or down sets the light (lightdrag.lua, an eighth each)
local PANEL_ZONE = { ratio_x = 1/8, ratio_y = 0, ratio_w = 3/4, ratio_h = 1/8 }

local WHOLE_SCREEN = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 }

function PocKoBook:init()
    logger.info("PocKoBook: loaded, dp scale", Theme.dp_scale)
    local ui = self.ui
    -- What the screens' status bar handles open
    self.open_panel = function() self:showPanel() end
    -- The plugin's screens as actions KOReader's gestures can be given
    if Features.gesture_actions then self:onDispatcherRegisterActions() end

    -- Selecting text: the bar under it and the popup's row of icons (selectionlite.lua)
    if Features.selection_underline then SelectionLite.installUnderline(ui) end
    if Features.selection_popup then
        SelectionLite.installPopup(ui, { open_replay = function() self:showContents("replay") end })
    end
    -- A highlight's two windows, KOReader's, pared down (highlightlite.lua)
    if Features.plain_note_view or Features.plain_highlight_dialog then
        HighlightLite.install(ui, self.path,
            { note = Features.plain_note_view, dialog = Features.plain_highlight_dialog })
    end
    -- Highlights drawn where their text is after the page is laid out again (highlightboxes.lua)
    if Features.highlights_follow_layout then HighlightBoxes.install(ui) end
    -- KOReader's own note window, pared down (noteplain.lua)
    if Features.plain_note then NotePlain.install(ui) end
    -- The translation's window without its buttons (translationlite.lua)
    if Features.plain_translation then
        TranslationLite.install(Features.translation_headings, Features.translation_hide_alternates)
    end
    -- Translations by DeepL, while its key's file is on the reader (deepl.lua)
    if Features.deepl then DeepL.install() end

    -- KOReader's bottom menu: a tab for the book's font (fonttab.lua); in the text size's
    -- tab, rows for the text's alignment (aligntoggle.lua), the headings' (tweakrows.lua)
    -- and hyphenation (hyphentoggle.lua); in the cog's tab, no Alt Status Bar nor Image
    -- Scaling (geartab.lua) and two rows for the paragraphs (tweakrows.lua)
    if Features.font_tab then FontTab.install(ui, self.path) end
    if Features.align_toggle then AlignToggle.install(ui) end
    if Features.heading_align_row then TweakRows.install(ui, "headings") end
    if Features.hyphen_toggle then HyphenToggle.install(ui) end
    if Features.gear_tab_short then GearTab.hide(ui) end
    if Features.paragraph_rows then
        TweakRows.install(ui, "indent")
        TweakRows.install(ui, "spacing")
    end
    -- No icon at the top left while KOReader lays the book out again (rendericon.lua)
    if Features.hide_rendering_icon then RenderIcon.install() end

    if ui.view then
        -- KOReader's dog-ear on a bookmarked page, bigger (dogearsize.lua)
        if Features.bigger_dogear then DogearSize.install(ui.view.dogear, self.path) end
        -- The line at the bottom of the page, in place of what KOReader's status bar draws
        -- (bottombar.lua)
        if Features.bottom_bar then BottomBar.install(ui.view.footer) end
    end
    -- Wikipedia among the dictionary window's buttons, and no pencil (dictlite.lua)
    if Features.dictionary_wikipedia then
        DictLite.install(self.path, Features.dictionary_hide_pencil, Features.plain_wikipedia, false,
            Features.dictionary_hide_query)
    end
    if Features.keyboard then Keyboard.install() end

    self:checkWifiSwitch()
    -- A Wi-Fi that is connected is kept so, and what it does is logged (wifialive.lua)
    if Features.wifi_keep_alive then WifiAlive.start("book opened") end
    -- A Wi-Fi found on but not connected is connected again, or turned off (wifirecover.lua):
    -- as the book opens, at each return in front, and when a look finds the network gone
    if Features.wifi_recover then
        WifiAlive.on_lost = WifiRecover.lost
        WifiRecover.front("book opened")
    end
    -- KOReader's night mode as the system's dark mode, both ways (systemnight.lua)
    if Features.system_night then SystemNight.install(ui) end
    -- KOReader's turning of the screen with the device as the system's G-Sensor, both ways
    -- (systemgsensor.lua)
    if Features.system_gsensor then SystemGSensor.install() end
    -- A turn of the device taken with the plugin's screens over the page (turns.lua)
    if Features.screens_turn then Turns.install() end
end

-- The plugin's screens KOReader's gestures can open (the user, 2026-12-14: two fingers
-- across the page for the plugin's contents, bookmarks, Magic Lens and notes, where
-- KOReader's own gestures opened KOReader's lists): the action's name, as the gestures'
-- settings have it, the Contents screen's tab, and the name in KOReader's gesture manager
local SCREEN_ACTIONS = {
    { "pockobook_contents", "contents", _("PocKoBook: contents") },
    { "pockobook_bookmarks", "bookmarks", _("PocKoBook: bookmarks") },
    { "pockobook_notes", "notes", _("PocKoBook: notes") },
    { "pockobook_magic_lens", "replay", _("PocKoBook: Magic Lens") },
}

--- The actions, told to KOReader (once: it keeps the first of a name).
function PocKoBook:onDispatcherRegisterActions()
    for _i, action in ipairs(SCREEN_ACTIONS) do
        if action[2] ~= "replay" or Features.replay then
            Dispatcher:registerAction(action[1], { category = "none", event = "PockobookShow", arg = action[2],
                title = action[3], reader = true })
        end
    end
end

--- One of the plugin's screens, for an action: the Contents screen at tab. Not over the
--- reader menu or another of the plugin's screens, should the gesture reach here then.
function PocKoBook:onPockobookShow(tab)
    for _i, action in ipairs(SCREEN_ACTIONS) do
        if action[2] == tab then
            if tab == "replay" and not Features.replay then return true end
            local top = UIManager:getTopmostVisibleWidget()
            if top and top.pockobook_overlay then return true end
            self:showContents(tab)
            return true
        end
    end
    return true
end

-- A swipe down from the top of the page opens the PocketBook's panel, as on the
-- PocketBook's own screens, and as the status bar's handle does in the reader menu. In
-- KOReader the same swipe opens its top menu (when that's set to open by swipes): here it's
-- the panel's, and KOReader's menu is in the reader menu's cog (and on the tap at the top,
-- unless no_top_menu_tap is on). KOReader answers the finger's move as well as the swipe it ends in, so both are
-- taken; the panel is asked for once a gesture
function PocKoBook:onPanelSwipe(ges)
    if ges.direction ~= "south" then return false end
    local now = os.time()
    if not (self.panel_swiped and now - self.panel_swiped < 2) then
        self.panel_swiped = now
        self.ui:handleEvent(Event:new("HandledAsSwipe")) -- cancel any pan scroll made
        self:showPanel()
    end
    return true
end

-- A single tap in the middle of the page: nothing by itself. KOReader sends two quick taps
-- as one double tap (the zone below) while it tells them apart; while it doesn't, each
-- comes here as it's made, and the second of two is the double tap.
function PocKoBook:onMenuTap(ges)
    if not Device.input.disable_double_tap then
        self.menu_tapped = nil
        return true
    end
    local at = ges and ges.time or time.now()
    local before = self.menu_tapped
    self.menu_tapped = at
    if before and at >= before and time.to_s(at - before) <= Menu.DOUBLE_TAP_S then
        self.menu_tapped = nil
        return self:showMenu()
    end
    return true
end

-- KOReader's menu registers its tap zone when the book is ready and again when the screen
-- changes size; this runs after it each time. Taking over its id, rather than adding a
-- zone, keeps links and highlights (which override it) working in the middle of the page.
-- Each zone names its feature (features.lua); only those that are on are registered.
function PocKoBook:registerZones()
    if not self.ui.registerTouchZones then return end
    -- KOReader's own tap zone for its top menu (DTAP_ZONE_MENU_EXT), taken over below
    local top = G_defaults and G_defaults:readSetting("DTAP_ZONE_MENU_EXT")
    local TOP_ZONE = top and { ratio_x = top.x, ratio_y = top.y, ratio_w = top.w, ratio_h = top.h }
    local zones = {
        {
            feature = "reader_menu",
            id = "readermenu_tap",
            ges = "tap",
            screen_zone = MENU_ZONE,
            overrides = { "tap_forward", "tap_backward" },
            handler = function(ges) return self:onMenuTap(ges) end,
        },
        -- KOReader's tap at the top of the page, which opens its top menu: taken over and
        -- left to fall through, so that it turns the page like the rest of the page's edge
        {
            feature = "no_top_menu_tap",
            id = "readermenu_ext_tap",
            ges = "tap",
            screen_zone = TOP_ZONE,
            overrides = { "readermenu_tap" },
            handler = function() return false end,
        },
        -- The double tap that opens the menu: anywhere on the page (the user, 2026-12-14;
        -- until then the middle of it), ahead of the Gestures plugin's own double taps on
        -- the two sides and in the four corners, which so do nothing in a book
        {
            feature = "reader_menu",
            id = "pockobook_menu_double_tap",
            ges = "double_tap",
            screen_zone = WHOLE_SCREEN,
            overrides = { "double_tap_left_side", "double_tap_right_side",
                          "double_tap_top_left_corner", "double_tap_top_right_corner",
                          "double_tap_bottom_left_corner", "double_tap_bottom_right_corner" },
            handler = function() return self:showMenu() end,
        },
        -- A swipe down from the top of the page opens the PocketBook's panel; ahead of
        -- KOReader's own swipe and pan there (its top menu) and of the plugin's light
        -- drag, which get what isn't a move down
        {
            feature = "panel_swipe",
            id = "pockobook_panel_swipe",
            ges = "swipe",
            screen_zone = PANEL_ZONE,
            overrides = { "pockobook_light_swipe", "rolling_swipe", "paging_swipe", "swipe_link",
                          "readermenu_swipe", "readermenu_ext_swipe", "short_diagonal_swipe",
                          "one_finger_swipe_top_edge_right", "one_finger_swipe_top_edge_left" },
            handler = function(ges) return self:onPanelSwipe(ges) end,
        },
        {
            feature = "panel_swipe",
            id = "pockobook_panel_pan",
            ges = "pan",
            screen_zone = PANEL_ZONE,
            overrides = { "pockobook_light_pan", "rolling_pan", "paging_pan", "readermenu_pan", "readermenu_ext_pan" },
            handler = function(ges) return self:onPanelSwipe(ges) end,
        },
        -- A drag up or down an edge sets the light as the finger moves (lightdrag.lua). The
        -- whole screen, as a pan is where the finger is by then; ahead of the reader's own
        -- pans and swipes and of the Gestures plugin's, which get what isn't the light's
        {
            feature = "light_drag",
            id = "pockobook_light_pan",
            ges = "pan",
            screen_zone = WHOLE_SCREEN,
            overrides = { "rolling_pan", "paging_pan", "readermenu_pan", "readermenu_ext_pan",
                          "readerconfigmenu_pan", "readerconfigmenu_ext_pan",
                          "one_finger_swipe_left_edge_up_pan", "one_finger_swipe_left_edge_down_pan",
                          "one_finger_swipe_right_edge_up_pan", "one_finger_swipe_right_edge_down_pan" },
            handler = function(ges) return LightDrag.onPan(self.ui, ges) end,
        },
        {
            feature = "light_drag",
            id = "pockobook_light_pan_release",
            ges = "pan_release",
            screen_zone = WHOLE_SCREEN,
            overrides = { "rolling_pan_release", "paging_pan_release",
                          "one_finger_swipe_left_edge_up_pan_release", "one_finger_swipe_left_edge_down_pan_release",
                          "one_finger_swipe_right_edge_up_pan_release", "one_finger_swipe_right_edge_down_pan_release" },
            handler = function(ges) return LightDrag.onPanRelease(self.ui, ges) end,
        },
        {
            feature = "light_drag",
            id = "pockobook_light_swipe",
            ges = "swipe",
            screen_zone = WHOLE_SCREEN,
            overrides = { "rolling_swipe", "paging_swipe", "swipe_link", "readermenu_swipe", "readermenu_ext_swipe",
                          "readerconfigmenu_swipe", "readerconfigmenu_ext_swipe", "short_diagonal_swipe",
                          "one_finger_swipe_left_edge_up", "one_finger_swipe_left_edge_down",
                          "one_finger_swipe_right_edge_up", "one_finger_swipe_right_edge_down",
                          "one_finger_swipe_top_edge_right", "one_finger_swipe_top_edge_left",
                          "one_finger_swipe_bottom_edge_right", "one_finger_swipe_bottom_edge_left" },
            handler = function(ges) return LightDrag.onSwipe(self.ui, ges) end,
        },
        {
            feature = "light_drag",
            id = "pockobook_light_multiswipe",
            ges = "multiswipe",
            screen_zone = WHOLE_SCREEN,
            overrides = { "multiswipe" },
            handler = function(ges) return LightDrag.onSwipe(self.ui, ges) end,
        },
    }
    local on = {}
    for _i, zone in ipairs(zones) do
        if Features[zone.feature] and (zone.feature ~= "no_top_menu_tap" or (Features.reader_menu and TOP_ZONE)) then
            zone.feature = nil
            table.insert(on, zone)
        end
    end
    if #on > 0 then self.ui:registerTouchZones(on) end
end

-- A page turned: the page, for the PocketBook's home screen, once the turning stops
function PocKoBook:onPageUpdate()
    if Features.home_sync then HomeSync.later(self.ui) end
end

-- KOReader saving the book's settings (going behind, and every so often): the page and,
-- for the PocketBook's own reader, the place (homesync.lua). Here and not at Suspend, which
-- comes after the settings are on disk: what's noted in them of the place written wouldn't
-- be kept. (As a book closes this comes too late: see onCloseDocument.)
function PocKoBook:onSaveSettings()
    if not Features.home_sync then return end
    HomeSync.cancel()
    HomeSync.sync(self.ui, { progress = true, position = Features.reader_position_sync })
end

-- The book is being opened: written down for its sessions (bookstats.lua)
function PocKoBook:onReadSettings(config)
    if Features.book_info_stats then BookStats.opened(self.ui, config) end
    -- The page the way the device is held now, not the way it was when the book was last
    -- closed (systemgsensor.lua). KOReader's view has just set that one (its own
    -- onReadSettings comes before a plugin's); nothing is on the screen yet
    if Features.open_as_held then SystemGSensor.takeHeld(self.ui) end
end

function PocKoBook:onReaderReady()
    self:registerZones()
    -- The book's cover for the turned-off reader and for the start (powerlogos.lua)
    if Features.power_logos then PowerLogos.inside(self.ui) end
    -- For the app Quotes: the book noted as open, and what the app asked of it meanwhile
    if Features.quotes_app then QuotesReader.opened(self.ui) end
    -- The PocketBook's library told the book is open, and where (homesync.lua); first, the
    -- place the PocketBook's own reader left it at, if it has read on
    if Features.home_sync then
        if Features.reader_position_sync then HomeSync.take(self.ui) end
        -- A book marked as read in the PocketBook's library is finished here too, before
        -- the library is told what KOReader has
        if Features.finished_sync then HomeSync.finished(self.ui) end
        HomeSync.sync(self.ui, { opened = true, progress = true })
        -- and its heart the same here and in the PocketBook's library
        if Features.favorite_sync then HomeSync.favorite(self.ui) end
    end
    -- The book's cover kept for the statistics' pages (coverflow.lua), unless it's kept
    -- already: a while after the book is on the screen, so opening isn't slowed
    if Features.stats_app then
        local ui = self.ui
        self.remember_cover = function()
            self.remember_cover = nil
            if ui.document then CoverFlow.remember(ui) end
        end
        UIManager:scheduleIn(3, self.remember_cover)
    end
end

-- KOReader is about to reload the book by itself (ReaderUI:reloadDocument): not an opening
-- of it (bookstats.lua). Nothing returned: KOReader's Statistics hears it too.
function PocKoBook:onPreserveCurrentSession()
    if Features.book_info_stats then BookStats.reloading(self.ui) end
end

-- The bottom menu's rows: Alignment (aligntoggle.lua), Hyphenation (hyphentoggle.lua), and
-- those for the paragraphs and the headings (tweakrows.lua)
function PocKoBook:onPockobookTextAlign(which)
    AlignToggle.set(self.ui, which)
    return true
end

function PocKoBook:onPockobookHyphenation(which)
    HyphenToggle.set(self.ui, which)
    return true
end

function PocKoBook:onPockobookParagraphIndent(which)
    TweakRows.set(self.ui, "indent", which)
    return true
end

function PocKoBook:onPockobookParagraphSpacing(which)
    TweakRows.set(self.ui, "spacing", which)
    return true
end

function PocKoBook:onPockobookHeadingAlign(which)
    TweakRows.set(self.ui, "headings", which)
    return true
end

function PocKoBook:onCloseDocument()
    -- What the plugin has up over the book goes with it (overlay.lua)
    Overlay.closeAll()
    -- and a replay still being made for it: what it brought would no more be this book's
    if ReplayRun.isWaiting() then ReplayRun.abandon() end
    self.menu = nil
    if Features.quotes_app then QuotesReader.closed(self.ui) end
    if self.remember_cover then
        UIManager:unschedule(self.remember_cover)
        self.remember_cover = nil
    end
    -- The page it's left on and, for the PocketBook's own reader, the place, for the
    -- PocketBook's library (homesync.lua). The place is written here: closing a book,
    -- KOReader (v2026.07.1, ReaderUI:onClose) sends this first, lets go of the document, and
    -- only then saves the settings, when onSaveSettings finds no book left to ask. What's
    -- noted in the book's settings of the place written is saved by that saving.
    if Features.home_sync then
        HomeSync.cancel()
        HomeSync.sync(self.ui, { progress = true, position = Features.reader_position_sync })
    end
    LightDrag.cancel()
    A2.finish()
end

-- Never asleep in A2 (see a2.lua), nor with the light's box up or the status bar's icons
-- looked at every few seconds
function PocKoBook:onSuspend()
    -- What the network is as KOReader goes behind, for the log (wifialive.lua)
    if Features.wifi_keep_alive then WifiAlive.behind() end
    if Features.wifi_recover then WifiRecover.behind() end
    A2.finish()
    LightDrag.cancel()
    StatusBar.pause()
    -- The reader menu isn't left up over the page while KOReader is behind (the user,
    -- 2026-12-10: back on the book, the menu was still there), unless it's the PocketBook's
    -- panel, opened from the menu, that is over it. The page is drawn again without it
    -- into KOReader's memory of the screen, which the firmware shows first on the way back;
    -- nothing is sent to the screen, another program's by now (held.lua)
    if self.menu and UIManager:isWidgetShown(self.menu) and not SystemPanel.isOpen() then
        local menu = self.menu
        self.menu = nil
        Held.quietly(function()
            menu:onClose()
            return true
        end)
    end
    -- A replay being waited for isn't waited on while behind: a request that dies with the
    -- sleep would end in an error; the screen goes back to what it was, drawn into memory only
    if ReplayRun.isWaiting() then Held.quietly(ReplayRun.abandon) end
    -- and the page is kept the way the device is held meanwhile (systemgsensor.lua)
    if Features.open_as_held then SystemGSensor.watchHeld() end
    -- KOReader going behind (the home screen, the panel, sleep): the book being read is
    -- the last one opened, and its page (homesync.lua)
    if Features.home_sync then
        HomeSync.cancel()
        HomeSync.sync(self.ui, { opened = true, progress = true })
    end
end

-- Back in front: what may have changed meanwhile in the PocketBook's panel or library
function PocKoBook:onResume()
    -- First of all the screen is KOReader's again: what was held back for a turn of the
    -- page taken behind (held.lua's keepQuiet), and the look every second, end here
    SystemGSensor.stopHeld()
    local from_panel = SystemPanel.isOpen()
    if Features.power_logos then PowerLogos.inside(self.ui) end
    SystemPanel.closed()
    self:checkWifiSwitch()
    -- The Wi-Fi's pings start again: KOReader's own don't after a lock (wifialive.lua)
    if Features.wifi_keep_alive then WifiAlive.front() end
    if Features.wifi_recover then WifiRecover.front("front") end
    -- What the app Quotes asked meanwhile: notes to delete, a note to show
    if Features.quotes_app and not from_panel then QuotesReader.resumed(self.ui) end
    -- The heart and the read mark, if the PocketBook's library changed them meanwhile
    -- (homesync.lua)
    if Features.home_sync and not from_panel then
        if Features.favorite_sync then HomeSync.favorite(self.ui) end
        if Features.finished_sync then HomeSync.finished(self.ui) end
    end
    if Features.system_night then
        SystemNight.stop()
        SystemNight.follow(self.ui)
    end
    if Features.system_gsensor then
        SystemGSensor.stop()
        SystemGSensor.follow()
        -- A change made in the panel is set again now that KOReader is in front
        if from_panel then SystemGSensor.reapply() end
    end
    -- The page the way the device is held now: seen to while KOReader was behind
    -- (onSuspend), and once more here, before anything is drawn, for a turn made in the
    -- last second, or with the PocketBook's panel over the page. A screen of the plugin's
    -- over the page is laid out again with it (turns.lua)
    if Features.open_as_held and self.ui.document then SystemGSensor.takeHeld(self.ui) end
end

-- The system panel's Wi-Fi switch, for the status bar's icon (statusbar.lua reads the
-- answer the agent keeps): asked as the reader opens and on each Resume (the panel and
-- stock apps, where it changes, come back through it). Only asked, never changed
function PocKoBook:checkWifiSwitch()
    if Features.status_bar_wifi_switch and NetAgent.available() then NetAgent.checkSwitch() end
end

-- KOReader says the network is connected (after its own "turn on Wi-Fi?"): pinged from now
-- on by the plugin too, whose pings don't end at the first lock of the screen (wifialive.lua)
function PocKoBook:onNetworkConnected()
    if Features.wifi_keep_alive then WifiAlive.start("network connected") end
end

function PocKoBook:onSetDimensions()
    Theme.reset()
    LightDrag.cancel() -- its box is laid out for the screen as it was
    -- The reader menu, if it's still up (it closes by itself at most taps; it stays up over
    -- a turn of the device, which it passes on to the reader: menu.lua): closed, as it's
    -- laid out for the screen as it was, and up again for the screen as it is once KOReader
    -- is done with the turn
    local menu_up = self.menu and UIManager:isWidgetShown(self.menu)
    if menu_up then self.menu:onClose() end
    self.menu = nil
    self:registerZones()
    if menu_up then
        UIManager:nextTick(function()
            if self.ui.document and not self.menu then self:showMenu() end
        end)
    end
end

function PocKoBook:showMenu()
    self.menu = Menu:new{
        ui = self.ui,
        open_contents = function(tab) self:showContents(tab) end,
        open_panel = self.open_panel,
        open_settings = function() self:showSettings() end,
        open_dictionaries = function() self:showDictionaries() end,
    }
    self.menu:show()
    return true
end

--- The PocketBook's own system panel (systempanel.lua), from a status bar's handle or a
--- swipe down from the top.
function PocKoBook:showPanel()
    if not SystemPanel.open() then
        UIManager:show(InfoMessage:new{ text = _("Not available yet."), timeout = 2 })
        return
    end
    -- Its dark mode and G-Sensor followed while it's open, not only once it's closed
    if Features.system_night then SystemNight.watch(self.ui) end
    if Features.system_gsensor then SystemGSensor.watch() end
end

--- The Contents screen on one of its lists: "contents", "bookmarks", "notes" or "info".
function PocKoBook:showContents(tab)
    Contents:new{
        ui = self.ui,
        tab = tab or "contents",
        open_panel = self.open_panel,
    }:show()
end

--- KOReader's top menu as the plugin's Settings screen (settings.lua), from the menu's
--- KOReader button.
function PocKoBook:showSettings()
    SettingsScreen:new{ ui = self.ui, open_panel = self.open_panel }:show()
end

--- The Dictionaries screen (dictscreen.lua), from the menu's Dictionary button: KOReader's
--- vocabulary builder and its lookup history. If it can't be made, that's noted and the
--- book stays as it is.
function PocKoBook:showDictionaries()
    local ok, err = pcall(function()
        DictScreen:new{ ui = self.ui, open_panel = self.open_panel }:show()
    end)
    if not ok then logger.warn("PocKoBook: the Dictionaries screen didn't open:", err) end
end

return PocKoBook
