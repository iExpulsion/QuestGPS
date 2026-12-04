-- The options window: /qgps opens it on its first page, each kind of control writes its setting and the page
-- follows, markers' sub-options gray out while markers are off, buttons reset positions, and the theme picker saves
-- the skin and offers a reload, and Window Size saves and applies the size

NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
local O = NS.Options

local function Row(page, label)
    for _, row in ipairs(page.rows) do
        if row.setting.label == label then
            return row
        end
    end
    return nil
end

-- /qgps opens it on its first page, Map Markers; Interface Options gets a QuestGPS page
SlashCmdList.QUESTGPS("")
check("opens on markers", O.Page("markers") ~= nil and O.Page("markers").shown == true)
check("interface options page", OPTIONS_PANEL ~= nil and OPTIONS_PANEL.name == "QuestGPS")

-- Every page builds, and every setting has a tooltip
local tips = true
for _, def in ipairs(O.PAGES) do
    O.Open(def.key)
    for _, row in ipairs(O.Page(def.key).rows) do
        tips = tips and (row.setting.tip or "") ~= "" and row.control.tooltipText == row.setting.tip
    end
end
check("all pages, all tooltips", tips)
check("only the open page shows", O.Page(O.PAGES[#O.PAGES].key).shown == true and O.Page("markers").shown == false)
local general = O.Page("general")

-- Turning markers off writes the setting and grays out the options under it
O.Open("markers")
local markers = O.Page("markers")
local show, minimap = Row(markers, "Show Markers").control, Row(markers, "Minimap Markers").control
check("markers checked", show.on == true and minimap.usable == true)
show.scripts.OnClick(show)
check("markers off", NS.db.markers.enabled == false and show.on == false and minimap.usable == false)
show.scripts.OnClick(show)
check("markers back on", NS.db.markers.enabled == true and minimap.usable == true)

-- The size slider shows the scale as a percentage and writes it back as a fraction
local size = Row(markers, "Map Marker Size").control
check("size shows percent", size:GetValue() == 100 and size.valueText:GetText() == "100%", size.valueText:GetText())
size.scripts.OnValueChanged(size, 152)
check("size written", NS.db.markers.scale == 1.5, NS.db.markers.scale)

-- The tracker's dropdown writes its choice and shows its text; opacity writes a fraction
O.Open("tracker")
local tracker = O.Page("tracker")
local quests = Row(tracker, "Quests").control
quests.items[2].scripts.OnClick(quests.items[2])
check("quests dropdown", NS.db.tracker.mode == "zone" and quests.label:GetText() == "This Zone's Quests",
    quests.label:GetText())
local opacity = Row(tracker, "Background Opacity").control
check("opacity shows percent", opacity:GetValue() == 80)
opacity.scripts.OnValueChanged(opacity, 40)
check("opacity written", math.abs(NS.db.tracker.opacity - 0.4) < 1e-9)

-- Auto anchors the tracker by the corner facing the nearest screen corner; a set anchor always wins
local TF = NS.TrackerFrame
check("auto top right", TF.CornerFor("auto", 1700, 900, 1920, 1080) == "TOPRIGHT")
check("auto bottom left", TF.CornerFor("auto", 200, 100, 1920, 1080) == "BOTTOMLEFT")
check("set anchor", TF.CornerFor("TOPLEFT", 1700, 100, 1920, 1080) == "TOPLEFT")
-- A tracker dropped in the bottom left is pinned by its bottom-left corner, so it grows upward
function InCombatLockdown() return false end
function GetRealZoneText() return "Elwynn Forest" end
function GetTime() return 100 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
TF.Build()
UIParent.GetWidth, UIParent.GetHeight = function() return 1920 end, function() return 1080 end
local f = TF.frame
f.GetLeft, f.GetRight, f.GetTop, f.GetBottom = function() return 40 end, function() return 300 end,
    function() return 400 end, function() return 100 end
f.GetCenter = function() return 170, 250 end
TF.Reanchor()
local p = NS.db.tracker.point
check("pinned bottom left", p[1] == "BOTTOMLEFT" and p[2] == "BOTTOMLEFT" and p[3] == 40 and p[4] == 100)
check("menu opens right", TF.Corner() == "BOTTOMLEFT")
-- Choosing Top Right in options pins that corner instead, measured from the screen's top right
local anchor = Row(tracker, "Anchor").control
anchor.items[3].scripts.OnClick(anchor.items[3])
p = NS.db.tracker.point
check("anchor top right", NS.db.tracker.anchor == "TOPRIGHT" and p[1] == "TOPRIGHT" and p[3] == 300 - 1920
    and p[4] == 400 - 1080, p[3] .. " " .. p[4])

-- A pixel-scaled tracker (here 0.8 of UIParent's scale) measures the screen in its own units: 1920 wide is 2400
f.GetEffectiveScale = function() return 0.8 end
TF.Reanchor()
p = NS.db.tracker.point
check("scaled anchor", p[1] == "TOPRIGHT" and math.abs(p[3] - (300 - 2400)) < 0.01, p[3] .. " " .. p[4])
f.GetEffectiveScale = nil

-- Reset buttons put the tracker back (pinned again by its anchor corner) and clear the arrow's saved position
NS.db.tracker.point = { "CENTER", "CENTER", 10, 10 }
local reset = Row(tracker, "Tracker Position").control
reset.scripts.OnClick(reset)
check("tracker position reset", NS.db.tracker.point[1] == "TOPRIGHT")
O.Open("routes")
NS.db.routeView.position = { "CENTER", "CENTER", 0, 0 }
local arrowReset = Row(O.Page("routes"), "Arrow Position").control
arrowReset.scripts.OnClick(arrowReset)
check("arrow position reset", NS.db.routeView.position == nil)

-- The theme picker lists the skins, saves the one picked and offers a reload
O.Open("general")
local theme = Row(general, "Theme").control
local cognac, glass
for _, item in ipairs(theme.items) do
    if item.value == "cognac" then cognac = item end
    if item.value == "materialglass" then glass = item end
end
check("theme choices", #theme.items == 4 and cognac ~= nil and glass ~= nil and theme.label:GetText() == "Material")
cognac.scripts.OnClick(cognac)
check("theme saved", NS.db.skin == "cognac" and LAST_POPUP and LAST_POPUP[1] == "QUESTGPS_THEME_RELOAD"
    and LAST_POPUP[2] == "Cognac" and theme.label:GetText() == "Cognac")

-- Window Size starts at 100%, lists the sizes, saves and applies the one picked, and resets to 100%
local windowSize = Row(general, "Window Size").control
check("window size choices", #windowSize.items == #NS.WINDOW_SCALES and windowSize.label:GetText() == "100%"
    and NS.db.windowScale == 1)
windowSize.items[6].scripts.OnClick(windowSize.items[6])
check("window size saved", NS.db.windowScale == 1.5 and NS.Style.windowScale == 1.5
    and windowSize.label:GetText() == "150%")
NS.SetWindowScale(1)

-- Reset This Page sits at the page's top right as a danger button, and puts its settings back to their defaults
O.Open("markers")
check("reset at top right", markers.reset.kind == "danger")
NS.db.markers.scale, NS.db.markers.lowRange, NS.db.markers.miniEvent = 1.5, 0, false
O.ResetPage(markers)
check("page reset", NS.db.markers.scale == 1 and NS.db.markers.lowRange == 100 and NS.db.markers.miniEvent == true
    and size:GetValue() == 100)
-- A quest type row has a check for each map, each writing its own setting
local events = Row(markers, "World Event Quests")
events.cells[2].scripts.OnClick(events.cells[2])
check("grid minimap cell", NS.db.markers.miniEvent == false and NS.db.markers.mapEvent == true)
-- The sidebar lists pages under their groups, in order: General first, then Questing, then In the World; a page
-- with a group of its own (a server module's) goes under Modules at the bottom
local navKeys = {}
for _, b in ipairs(O.frame.nav) do navKeys[#navKeys + 1] = b.key end
check("nav grouped", table.concat(navKeys, ",") == "general,tracker,routes,automation,sounds,markers,nameplates,tooltips",
    table.concat(navKeys, ","))
check("module group", O.GroupOf({ group = "Other" }) == "Modules" and O.GroupOf({}) == "Modules"
    and O.GroupOf({ group = "Questing" }) == "Questing")

-- Snap to Screen Pixels is on by default; turning it off sets the window's scale back to 1
local scaled
O.frame.SetScale = function(_, s) scaled = s end
O.Open("general")
local snap = Row(O.Page("general"), "Snap to Screen Pixels").control
check("pixels on", NS.db.pixelScale == true and snap.on == true)
snap.scripts.OnClick(snap)
check("pixels off", NS.db.pixelScale == false and scaled == 1)
snap.scripts.OnClick(snap)

-- Every window's position resets from General too, Zone Quests' included
NS.db.optionsPoint = { "CENTER", "CENTER", 40, 40 }
local elwynn = NS.Spawns.MapArea(31)
local zx, zy = NS.Spawns.ToZone(elwynn, -8933, -136)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
GameTooltip = GameTooltip or CreateFrame()
GameTooltip.IsOwned = function() return false end
NS.ZoneQuestsFrame.Open()
NS.db.zoneQuestsPoint = { "CENTER", "CENTER", 10, 10 }
local windowReset = Row(O.Page("general"), "Window Positions").control
windowReset.scripts.OnClick(windowReset)
check("window position reset", NS.db.optionsPoint == nil and NS.db.zoneQuestsPoint == nil)

-- Reset All, from General, puts every page's settings back, the tracker's too, after asking
NS.db.tracker.titleSize, NS.db.markers.mapDungeon = 16, false
O.Open("general")
Row(O.Page("general"), "Every Setting").control.scripts.OnClick(Row(O.Page("general"), "Every Setting").control)
check("reset all asks", LAST_POPUP and LAST_POPUP[1] == "QUESTGPS_RESET_ALL")
StaticPopupDialogs.QUESTGPS_RESET_ALL.OnAccept()
check("reset all", NS.db.tracker.titleSize == 12 and NS.db.markers.mapDungeon == true)

-- /qgps again closes it
SlashCmdList.QUESTGPS("")
check("toggle closes", O.frame.shown == false)
