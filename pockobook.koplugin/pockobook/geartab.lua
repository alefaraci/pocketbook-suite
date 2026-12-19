--[[--
KOReader's bottom menu: the tab with the cog without Alt Status Bar and Image Scaling.

The rows can't simply be dropped: the menu's table of tabs (ui/data/creoptions.lua) is also
where KOReader takes each setting's name and default from, for every book it opens
(Configurable:loadDefaults), and a row gone would leave its setting without a value. So
each is left in its place and marked not to be shown, which the menu honours
(`show = false`): the settings keep the values they have. Embedded Style, Embedded Fonts
and Invert Images stay, with the plugin's rows for the paragraphs (tweakrows.lua).

The table is KOReader's own, shared between books: changed once, it stays so until KOReader
restarts. Only for books KOReader lays out itself (a PDF's menu is another table).
]]

local GearTab = {}

local ICON = "appbar.settings"

-- The rows GearTab.hide takes out of sight, by their settings' names
local HIDDEN = { status_line = true, smooth_scaling = true }

--- The cog's tab of this book's bottom menu without Alt Status Bar and Image Scaling.
function GearTab.hide(ui)
    local options = ui.config and ui.config.options
    if type(options) ~= "table" or options.prefix ~= "copt" then return end
    for _i, tab in ipairs(options) do
        if tab.icon == ICON and type(tab.options) == "table" then
            for _j, row in ipairs(tab.options) do
                -- show_func, where a row has one, would be asked before show
                if HIDDEN[row.name] then row.show, row.show_func = false, nil end
            end
            return
        end
    end
end

return GearTab
