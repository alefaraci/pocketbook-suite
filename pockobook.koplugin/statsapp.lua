--[[--
PocKoBook: "Stats", the reading statistics as an app of their own (2026-12-09): the
plugin's statistics screen (pockobook/statsscreen.lua), started as the plugin's apps are
(app.lua). Run by launchers/Stats.app with KOReader's luajit, from KOReader's folder.

KOReader writes what it has read in its database each time it leaves the screen: the
screen reads it anew each time the app comes back in front. The plugin's own file for the
statistics (the goals, the finished books' note) and the covers' cache are written, by this
alone. (Until that day the screen was shown inside KOReader: the git tag
statistiche-dentro-koreader.)
]]

assert(loadfile("plugins/pockobook.koplugin/app.lua"))("statistics", "pockobook/statsscreen")
