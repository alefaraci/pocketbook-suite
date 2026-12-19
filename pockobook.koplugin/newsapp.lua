--[[--
PocKoBook: "News", the edition of the home server's paper as an app of its own (2026-12-16),
started as the plugin's apps are (app.lua). Run by launchers/News.app with KOReader's
luajit, from KOReader's folder. Its screen: pockobook/newsscreen.lua.
]]

assert(loadfile("plugins/pockobook.koplugin/app.lua"))("news", "pockobook/newsscreen")
