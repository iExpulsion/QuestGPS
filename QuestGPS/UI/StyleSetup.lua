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
    if NS.db.pixelScale == nil then
        NS.db.pixelScale = true
    end
    if NS.db.windowScale == nil then
        NS.db.windowScale = 1
    end
    S.UseSkin(NS.db.skin, YELLOW)
    S.SetWindowScale(NS.db.windowScale)
end)

-- QuestGPS's windows are pixel-scaled (S.PixelScale) unless the player turned it off, so their edges and 1px
-- borders land on whole screen pixels, as in the other addons that share the style kit. NS.PixelScale registers
-- one as it's made.
-- A frame that keeps its own anchor (the tracker, pinned by a corner) passes `place`, which puts it back after its
-- scale changes; the others are snapped to a pixel by their top left.
local pixelFrames = {}

function NS.PixelScale(frame, place)
    pixelFrames[#pixelFrames + 1] = { frame = frame, place = place }
    S.PixelScale(frame, NS.db.pixelScale)
    return frame
end

-- Snaps a window's position to whole pixels, when pixel scaling is on
function NS.SnapPosition(frame)
    if NS.db.pixelScale then
        S.SnapPosition(frame)
    end
end

local function Replace()
    for _, entry in ipairs(pixelFrames) do
        if entry.place then
            entry.place()
        else
            NS.SnapPosition(entry.frame)
        end
    end
end

function NS.SetPixelScale(on)
    NS.db.pixelScale = on
    for _, entry in ipairs(pixelFrames) do
        S.PixelScale(entry.frame, on)
    end
    Replace()
end

-- the sizes offered for the windows, menus and tracker
NS.WINDOW_SCALES = { 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2 }

function NS.ScaleLabel(scale)
    return ("%d%%"):format(math.floor(scale * 100 + 0.5))
end

function NS.SetWindowScale(scale)
    NS.db.windowScale = scale
    S.SetWindowScale(scale)
    Replace()
end

-- The style kit snaps every pixel-scaled frame by its top left when the UI scale or screen size changes; frames
-- with an anchor of their own are put back by it afterward
NS.On("UI_SCALE_CHANGED", Replace)
NS.On("DISPLAY_SIZE_CHANGED", Replace)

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
