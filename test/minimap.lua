-- Minimap markers: where a world point lands on the minimap with and without rotation, round and
-- square edges, and markers placed around the player near Northshire

local MM = NS.Minimap

-- Facing north without rotation: north is up, east is right (east is lower world y)
local nx, ny = MM.Screen(0, 0, 10, 0, 1, 1, 0)
local ex, ey = MM.Screen(0, 0, 0, -10, 1, 1, 0)
check("north is up", math.abs(nx) < 1e-9 and math.abs(ny - 10) < 1e-9)
check("east is right", math.abs(ex - 10) < 1e-9 and math.abs(ey) < 1e-9)
-- Rotating, facing west: north is now to the right
local rx, ry = MM.Screen(0, 0, 10, 0, 1, math.cos(math.pi / 2), math.sin(math.pi / 2))
check("rotated", math.abs(rx - 10) < 1e-9 and math.abs(ry) < 1e-9)
-- A corner point is inside a square minimap but outside a round one
check("square corner", MM.Inside(60, 60, 70, 0, true) and not MM.Inside(60, 60, 70, 0, false))

-- Around the player in Northshire with Kobold Camp Cleanup in the log: markers appear on the minimap
NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()
function GetPlayerMapPosition() return 0.485, 0.40 end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function GetCVar() return "0" end
function GetMinimapShape() return "ROUND" end
Minimap.GetZoom = function() return 0 end
local tipLines = {}
GameTooltip = CreateFrame()
GameTooltip.AddLine = function(_, text) tipLines[#tipLines + 1] = text end

local st = NS.Player.state
st.level, st.race, st.class = 2, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded = { [783] = true }
st.log = { [7] = NS.STATUS.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } } }

MM.frame.GetWidth = function() return 140 end
MM.Tick(MM.frame, 1)
local shownGivers, shownObjectives, sample = 0, 0, nil
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "pin") and f.shown and rawget(f, "giver") ~= nil then
        if f.giver then
            shownGivers = shownGivers + 1
        else
            shownObjectives = shownObjectives + 1
            sample = sample or f
        end
    end
end
check("minimap givers", shownGivers > 0, shownGivers)
check("minimap objectives", shownObjectives > 0, shownObjectives)
sample.scripts.OnEnter(sample)
check("minimap tooltip", tipLines[1] == "Kobold Vermin", tostring(tipLines[1]))

-- Turned off, the next update clears them
NS.db.markers.minimap = false
NS.MapPins.Invalidate()
MM.Tick(MM.frame, 1)
local left = 0
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "giver") ~= nil and f.shown then
        left = left + 1
    end
end
check("minimap markers off", left == 0, left)

-- A route change rebuilds the markers only when the quests the route plans before they're taken changed: the focused
-- quest's plan reports a change on most kills
NS.db.markers.minimap = true
NS.MapPins.Invalidate()
MM.Tick(MM.frame, 1)
local builds, realCollect = 0, NS.Objectives.Collect
NS.Objectives.Collect = function(...) builds = builds + 1 return realCollect(...) end
NS.Fire("QGPS_ROUTE_CHANGED")
MM.Tick(MM.frame, 1)
local sameBuilds = builds
local realPlanned = NS.Router.PlannedQuests
NS.Router.PlannedQuests = function(_, out) out[1197] = true return out end
NS.Fire("QGPS_ROUTE_CHANGED")
MM.Tick(MM.frame, 1)
NS.Router.PlannedQuests = realPlanned
NS.Objectives.Collect = realCollect
check("route change, same plan: no rebuild", sameBuilds == 0 and builds == 1, sameBuilds .. " " .. builds)

-- Objective spawns aren't clustered on the minimap: at Revantusk Village with Whiskey Slim's Lost Grog, the bottles
-- along the shore each get a marker where the world map has one marker for a stretch of them
local function ShownObjectives()
    local n = 0
    for _, f in ipairs(CREATED_FRAMES) do
        if rawget(f, "pin") and f.shown and rawget(f, "giver") == false then n = n + 1 end
    end
    return n
end
function GetPlayerMapPosition() return 0.777, 0.778 end
function GetCurrentMapAreaID() return 27 end
function GetCurrentMapZone() return 9 end
st.level = 50
st.log = { [580] = NS.STATUS.INCOMPLETE }
st.objectives = { [580] = { { text = "Pupellyverbos Port: 3/12", type = "item", done = false } } }
NS.MapPins.Invalidate()
MM.Tick(MM.frame, 1)
local _, _, _, key = NS.Position.Player()
local area = NS.Spawns.MapArea(key)
local clustered = 0
for _, pin in ipairs(NS.Objectives.Collect(st, area, key, st.events)) do
    local wx, wy = NS.Position.ToWorld(area, pin.x, pin.y)
    local px, py = NS.Position.Player()
    clustered = clustered + (((wx - px) ^ 2 + (wy - py) ^ 2 < 233 ^ 2) and 1 or 0)
end
-- Markers sit two frames under the minimap, out of reach of button collectors that scan its children and theirs
local marker
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "pin") and rawget(f, "giver") == false then marker = marker or f end
end
check("markers out of collectors' reach", marker and marker:GetParent() ~= MM.frame
    and marker:GetParent():GetParent() == MM.frame)
-- Only Tracked Quests: the game restores the tracked list after a /reload, once the markers were built without it, and
-- nothing else about the log changes; the markers show as soon as the quest counts as tracked (Searing Gorge's spiders)
local unclustered = ShownObjectives()
st.entries = { [580] = { index = 1, title = "Whiskey Slim's Lost Grog", tracked = false } }
NS.db.markers.trackedOnly = true
NS.MapPins.Invalidate()
NS.Fire("QGPS_STATE_CHANGED")
MM.Tick(MM.frame, 1)
local untracked = ShownObjectives()
st.entries[580].tracked = true
NS.Fire("QGPS_STATE_CHANGED")
MM.Tick(MM.frame, 1)
check("tracked quest's markers come in", untracked == 0 and ShownObjectives() == unclustered, untracked,
    ShownObjectives())
-- ...and untracked again, while the route has a stop of it
st.entries[580].tracked = false
NS.Fire("QGPS_STATE_CHANGED")
MM.Tick(MM.frame, 1)
local gone = ShownObjectives()
NS.Router.active, NS.Router.route = true, { { key = "o580:1", kind = "objective", qid = 580, x = 0, y = 0, radius = 40 } }
NS.Fire("QGPS_ROUTE_CHANGED")
MM.Tick(MM.frame, 1)
check("route's quest shows untracked", gone == 0 and ShownObjectives() == unclustered, gone, ShownObjectives())
NS.Router.active, NS.Router.route, NS.db.markers.trackedOnly = false, {}, false
NS.Fire("QGPS_ROUTE_CHANGED")
NS.MapPins.Invalidate()
MM.Tick(MM.frame, 1)
check("minimap spawns unclustered",ShownObjectives() > clustered * 2, ShownObjectives() .. " vs " .. clustered)
