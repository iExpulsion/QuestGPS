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

-- The saved skin, window size and pixel snapping (S.Settings) go on before anything is built; frames take their
-- look when they're made. A frame that keeps its own anchor (the tracker, pinned by a corner) passes a place
-- function to NS.PixelScale, which puts it back after its scale changes.
NS.On("QGPS_DB_READY", function()
    S.Settings.Use(NS.db, { theme = YELLOW, name = "QuestGPS" })
end)

NS.WINDOW_SCALES = S.Settings.SCALES
NS.ScaleLabel = S.Settings.ScaleLabel
NS.SetWindowScale = S.Settings.SetWindowScale
NS.PixelScale = S.Settings.PixelScale
NS.SnapPosition = S.Settings.SnapPosition
NS.SetPixelScale = S.Settings.SetPixelScale
NS.SetSkin = S.Settings.SetSkin
