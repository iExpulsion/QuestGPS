local _, NS = ...

-- The style kit (UI/Style.lua, vendored from MaterialCraftUI) puts itself on the addon table as NS.Style, and its
-- skins (UI/Skins) register with it.
local S = NS.Style

-- The shared yellow theme of these addons: the Material 3 dark scheme for seed #ffc400, with surfaces from the
-- Neutral scheme, primary from the Fidelity scheme and error from the baseline. Skins with a scheme of their own,
-- such as Cognac, use theirs instead.
local YELLOW = {
    surfaceLowest = "0f0e0c", surface = "151311", surfaceLow = "1d1b19", surfaceContainer = "211f1d",
    surfaceHigh = "2c2a27", onSurface = "e7e1dd", onSurfaceVariant = "cbc6c1", outline = "94908c",
    outlineVariant = "494643", primary = "ffc400", onPrimary = "3f2e00", error = "ffb4ab", errorContainer = "93000a",
}
S.SetTheme(YELLOW)

local function Known(key)
    for _, skin in ipairs(S.Skins()) do
        if skin.key == key then
            return true
        end
    end
    return false
end

-- The saved skin goes on before anything is built; frames take their look when they're made
NS.On("QGPS_DB_READY", function()
    if not Known(NS.db.skin) then
        NS.db.skin = "material"
    end
    S.UseSkin(NS.db.skin, YELLOW)
end)

StaticPopupDialogs.QUESTGPS_RELOAD = {
    text = "QuestGPS switches to the %s theme after a reload. Reload now?",
    button1 = "Reload",
    button2 = "Later",
    OnAccept = function() ReloadUI() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

-- Saves a skin for the next load and offers to reload
function NS.SetSkin(key)
    if Known(key) and key ~= NS.db.skin then
        NS.db.skin = key
        local label = key
        for _, skin in ipairs(S.Skins()) do
            if skin.key == key then
                label = skin.label
            end
        end
        StaticPopup_Show("QUESTGPS_RELOAD", label)
    end
end
