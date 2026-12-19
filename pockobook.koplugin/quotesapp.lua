--[[--
PocKoBook: "Quotes", KOReader's highlights and notes of every book as an app of their own
(2026-12-09): the screen is pockobook/quotesscreen.lua, started as the plugin's apps are
(app.lua). Run by launchers/Quotes.app with KOReader's luajit, from KOReader's folder.
]]

assert(loadfile("plugins/pockobook.koplugin/app.lua"))("quotes", "pockobook/quotesscreen")
