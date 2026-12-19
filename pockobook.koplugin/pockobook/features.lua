--[[--
PocKoBook: which of the plugin's parts are on.

Every switch is here; main.lua reads them (and a few modules, each its own). true turns
the part on, false leaves KOReader's own in its place. Change a value, copy the file to
the reader and restart KOReader.

Only whole parts have a switch. How a screen of the plugin's is laid out (the reader
menu's buttons, the Contents screen without tabs, the Book info screen's boxes) is as the
user chose it, in that screen's file.
]]

return {
    -- The reader menu ----------------------------------------------------------------------

    -- A tap in the middle of the page opens the reader menu (menu.lua): its top bar (back,
    -- contents, title, search, KOReader's settings), its buttons (KOReader's bottom menu,
    -- Bookmarks, Notes, Dictionaries, Book info) and its page slider with the page number.
    -- From it, the Contents, Bookmarks, Notes, Book info, Dictionaries and Settings
    -- screens. Off: KOReader's own menu on that tap.
    reader_menu = true,
    -- With the reader menu on, KOReader's own top menu no longer opens at a tap at the top
    -- of the page: it's reached from the reader menu's KOReader button (its Settings
    -- screen) and cog. The tap there turns the page instead. Off: KOReader's tap at the top
    -- opens its top menu as well.
    no_top_menu_tap = true,
    -- The plugin's Contents, Bookmarks, Notes and Magic Lens screens as actions of
    -- KOReader's, so that its gestures can open them (settings/gestures.lua, or its own
    -- gesture manager, under the reader's actions: "PocKoBook: ..."). Off: no such actions,
    -- and a gesture set to one does nothing.
    gesture_actions = true,
    -- The reader menu's key button, and the Replay list (Replay) in Contents (replay.lua):
    -- a recap of the book so far with its characters, places and themes. With it, an X in
    -- the selection's popup (selectionlite.lua) shows the selected name's card from the
    -- X-Ray, lightened and doing nothing when the book has none here. Off: the menu has its
    -- five buttons, the popup its five icons, and the Replay list stays in Contents but
    -- nothing leads to it.
    replay = true,
    -- A swipe down from the top of the screen opens the PocketBook's panel, as on its own
    -- screens: from the top of the page (but its two corners, where a drag sets the
    -- light), and from the top bars of the plugin's screens. On the page it takes the
    -- place of KOReader's own swipe there, which opens its top menu. Off: the panel opens
    -- from the status bar's handle alone.
    panel_swipe = true,
    -- The firmware's keyboard, wherever a book is open (keyboard.lua)
    keyboard = true,

    -- The status bar the plugin draws over its screens (statusbar.lua) ---------------------

    -- The firmware's aeroplane while the PocketBook's flight mode is on (flightmode.lua)
    status_bar_flight_mode = true,
    -- The firmware's Bluetooth icon while Bluetooth is on (bluetooth.lua)
    status_bar_bluetooth = true,
    -- Headphones connected over Bluetooth, and music or an audiobook playing behind
    -- KOReader (playing.lua, bluetooth.lua). Off: Bluetooth's plain icon alone.
    status_bar_audio = true,
    -- The firmware's network agent is asked whether Wi-Fi is switched on in the
    -- PocketBook's panel, as a book opens and whenever KOReader comes back in front, so the
    -- bar shows the outlined Wi-Fi icon while Wi-Fi is on and not connected. Only asked,
    -- never changed. Off: a Wi-Fi icon only while connected.
    status_bar_wifi_switch = true,

    -- The page -----------------------------------------------------------------------------

    -- A drag up or down an edge of the page sets the brightness or the warmth as the
    -- finger moves, with the level in a box, as the firmware's reader does (lightdrag.lua).
    -- It takes the place of KOReader's edge swipes for the light, which change it once as
    -- the finger lifts; which edge sets what is still KOReader's gesture setting.
    light_drag = true,
    -- KOReader's status bar at the bottom of the page draws one plain line: a black bar on
    -- the screen's edge, as long as the chapter is read, and over it, small and bold, the
    -- chapter's title in the middle and at the right the page in the chapter and the
    -- book's percentage (bottombar.lua). Off: KOReader's status bar as set in its menu.
    bottom_bar = true,
    -- KOReader's sign on a bookmarked page, the dog-ear at the top right corner, bigger and
    -- with the plugin's own image (dogearsize.lua). Off: KOReader's dog-ear.
    bigger_dogear = true,
    -- The icon KOReader shows at the top left of the page while it lays the whole book out
    -- again in the background isn't shown (rendericon.lua). Off: KOReader's icons.
    hide_rendering_icon = true,

    -- Selections, highlights and notes -----------------------------------------------------

    -- Highlights are drawn where their text is as soon as the page is laid out again (a
    -- turn of the screen, a change of font), not where it was until KOReader has laid the
    -- whole book out in the background (highlightboxes.lua). Off: KOReader's own.
    highlights_follow_layout = true,
    -- Text being selected is underlined with a bar in place of KOReader's fill
    -- (selectionlite.lua). Off: KOReader's fill.
    selection_underline = true,
    -- A selection's menu is one row of icons: Highlight, Add note, Wikipedia, Translate,
    -- Dictionary, each doing what KOReader's menu item does. Off: KOReader's menu.
    selection_popup = true,
    -- The window that shows a highlight's note has one row of buttons, Delete, Edit and
    -- Highlight menu, in place of KOReader's two (highlightlite.lua). Off: KOReader's rows.
    plain_note_view = true,
    -- A highlight's menu has for its first row five icons: bin, note, Wikipedia, Translate
    -- and Dictionary. No Style, Color, Details nor "…". Off: KOReader's row.
    plain_highlight_dialog = true,
    -- KOReader's "Edit note" window titled "Note", without the line of date, time and
    -- page, without Paste and the two arrows, and a line shorter (noteplain.lua).
    -- Off: KOReader's window as it is.
    plain_note = true,

    -- Dictionary, Wikipedia and translation ------------------------------------------------

    -- In KOReader's dictionary window, the W of Wikipedia is a button at the right of the
    -- row with "Add to vocabulary builder", and looks the word up there (dictlite.lua).
    -- Off: KOReader's buttons alone.
    dictionary_wikipedia = true,
    -- With it: the pencil beside the word, which opens it for editing, isn't shown.
    dictionary_hide_pencil = true,
    -- With it: the first result's definition doesn't end with a rule and "(query : word)",
    -- which KOReader adds when there is more than one result. Wikipedia's keeps it.
    dictionary_hide_query = true,
    -- With dictionary_wikipedia: a Wikipedia result's window keeps only Full article and
    -- Language of its buttons, and has no pencil. Off: KOReader's buttons there.
    plain_wikipedia = true,
    -- KOReader's translation window without its buttons; closed with its × or a tap
    -- outside (translationlite.lua). Off: KOReader's buttons.
    plain_translation = true,
    -- With it: the original under an "Original text" in bold, a gap, and the translation
    -- under a "Translation", in place of the two marks KOReader puts before them.
    translation_headings = true,
    -- With the headings: the alternate translations KOReader lists under a word's or a
    -- short phrase's translation aren't shown. Off: they are.
    translation_hide_alternates = true,
    -- Translations are DeepL's in place of Google's, while a DeepL API key is in
    -- settings/pockobook-deepl-key.lua on the reader (never in the plugin); without it, or
    -- when DeepL has no answer, Google's as before (deepl.lua). Off: Google's.
    deepl = true,

    -- KOReader's bottom menu ---------------------------------------------------------------

    -- One more tab, after the text size's, with the fonts to set the book's, the serifs
    -- and the sans serifs apart (fonttab.lua). Off: KOReader's tabs alone.
    font_tab = true,
    -- The text size's tab has one more row, Text alignment, with "justified" and "left"
    -- (aligntoggle.lua), for this book.
    align_toggle = true,
    -- Under it another row, Heading alignment, with "book", "left", "center" and "right"
    -- (tweakrows.lua, and the plugin's two style files in koreader/styletweaks).
    heading_align_row = true,
    -- And another, Hyphenation, with "off" and "on" (hyphentoggle.lua).
    hyphen_toggle = true,
    -- The cog's tab hasn't Alt Status Bar and Image Scaling (geartab.lua); the settings
    -- keep their values.
    gear_tab_short = true,
    -- The cog's tab has two more rows, First-line indent ("book", "off", "on") and
    -- Paragraph spacing ("book", "none", "half", "full") (tweakrows.lua).
    paragraph_rows = true,

    -- The PocketBook's own state -----------------------------------------------------------

    -- The PocketBook's library database is told which book is open in KOReader and how far
    -- it's been read, so the home screen shows it as the last one opened, with its
    -- progress (homesync.lua). It writes in system/explorer-3/explorer-3.db: the one thing
    -- under system/ besides fonts, on the user's say. Off: nothing is written there.
    home_sync = true,
    -- With home_sync (homesync.lua, readerpos.lua): the place in an EPUB goes between
    -- KOReader and the PocketBook's own reader, to the paragraph. Off: each reader keeps
    -- its own place; the home screen's bar still follows both.
    reader_position_sync = true,
    -- With home_sync: KOReader's favorites (the Book info screen's heart) and the
    -- PocketBook library's favourites are kept the same for the open book.
    favorite_sync = true,
    -- With home_sync: a book marked as read in the PocketBook's library is finished in
    -- KOReader too (its status, in the book's own settings), and one unmarked there goes
    -- back to being read; compared as a book opens and as KOReader comes back to the
    -- front. The other way was there already: the library has a book as read when
    -- KOReader has it finished, or on its last page. Off: the library's mark is KOReader's
    -- alone to set.
    finished_sync = true,
    -- KOReader's night mode follows the system's dark mode, both ways (systemnight.lua).
    system_night = true,
    -- With system_night: dark as the firmware's own apps are. KOReader draws light and the
    -- firmware inverts the screen while the system's dark mode is on. Needs
    -- 2-pocketbook-dark-mode.lua (PocketBook.KOReader.patches). Off: KOReader darkens its own screen memory.
    native_dark = true,
    -- KOReader's turning of the screen with the device is kept the same as the
    -- PocketBook's G-Sensor (its panel's shortcut), both ways (systemgsensor.lua).
    system_gsensor = true,
    -- A book opens, and KOReader comes back in front, with the page the way the device is
    -- held now (with the turning on), not the way it was left (systemgsensor.lua's
    -- takeHeld). Off: KOReader's own, the way the book was last closed.
    open_as_held = true,
    -- A turn of the device is taken by the book's page whatever window
    -- is on top, and the plugin's screens over the page (contents, bookmarks, notes, book
    -- info, replay, dictionaries, settings) are laid out again for it (turns.lua). Off:
    -- KOReader's own, the turn goes to the window on top alone, and only the reader menu
    -- passes it on.
    screens_turn = true,

    -- Reading statistics -------------------------------------------------------------------

    -- The Book info screen shows how the book has been read, from KOReader's reading
    -- statistics (bookstats.lua), and each opening of a book is written down for them.
    -- Off: the screen without those boxes.
    book_info_stats = true,
    -- The reading statistics are an app of their own ("Stats", statsapp.lua and
    -- launchers/Stats.app). What this switch turns on inside KOReader: a book's cover is
    -- kept as the book opens, for the app's cover flow to find ready (coverflow.lua).
    -- Off: the app makes the covers itself.
    stats_app = true,

    -- "Quotes", every book's highlights and notes as an app of their own (quotesapp.lua,
    -- launchers/Quotes.app). What this switch turns on inside KOReader (quotesreader.lua):
    -- the open book is noted for the app, the notes of it that the app was asked to delete
    -- are deleted, and the note the app asks to be shown is gone to. Off: the app still
    -- lists the notes, but can't open a book at a note, and a note deleted there of the
    -- book open in KOReader comes back.
    quotes_app = true,

    -- The turned-off reader and the start ---------------------------------------------------

    -- What the PocketBook shows turned off and as it starts (powerlogos.lua): the cover of
    -- the last book opened in KOReader, wherever the reader is turned off from. Needs "book
    -- cover" chosen for both logos in the PocketBook's settings. Off: both as the firmware
    -- last had them.
    power_logos = true,

    -- The network ---------------------------------------------------------------------------

    -- While the Wi-Fi is connected the firmware's network agent is pinged every 30 seconds,
    -- from the moment a book opens and again after every return in front, and the
    -- network's state is written in the log at each change (wifialive.lua). Nothing is
    -- turned on or connected by it. Off: KOReader's own pings, which only start when
    -- KOReader itself turned the Wi-Fi on and end at the first lock of the screen.
    wifi_keep_alive = true,

    -- The Wi-Fi never left on but not connected (the empty icon, as after a standby): with
    -- KOReader in front the plugin connects it again in the background, and turns it off
    -- if it can't (wifirecover.lua). Off: the empty icon stays until the network's name is
    -- tapped in the PocketBook's settings, or the switch turned off and on.
    wifi_recover = true,

    -- The local server's certificate checked before a request goes to it, on the direct
    -- way and through Tailscale (replaytunnel.lua): it must come from an authority KOReader
    -- knows and be for the server's name. Off: nothing checked, as before 2026-12-15
    -- (whatever answers at the server's address gets the token and the book's text).
    magic_lens_certificates = true,
}
