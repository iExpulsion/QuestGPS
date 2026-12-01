-- Garbage made by the code that runs on timers while the character stands still: the minimap's and the arrow's
-- every-frame updates must make none, and the tracker's once-a-second refresh as little as it can

NS.Fire("ADDON_LOADED", "QuestGPS")
local RT, S = NS.Router, NS.STATUS
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)
local zx, zy = NS.Spawns.ToZone(elwynn, -8933, -136)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetQuestGreenRange() return 5 end
function UnitRace() return "Human", "Human" end
function UnitClass() return "Warrior", "WARRIOR" end
function UnitLevel() return 1 end
function GetNumQuestLogEntries() return 0 end
function GetQuestTimers() end
function GetTime() return 100 end
function GetNumSkillLines() return 0 end
function GetFactionInfoByID() end
function QueryQuestsCompleted() end
function GetQuestsCompleted() end
function GetQuestResetTime() return 3600 end
function time() return os.time() end
function OpenCalendar() end
function GetRealZoneText() return "Elwynn Forest" end
function GetPlayerFacing() return 0 end
function GetCVar() return "0" end
function GetMinimapShape() return "ROUND" end
Minimap.GetZoom = function() return 0 end
Minimap.GetWidth = function() return 140 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function InCombatLockdown() return false end
function GetQuestLogSpecialItemInfo() end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
WorldMapButton = CreateFrame()
WatchFrame = CreateFrame()
GameTooltip, ItemRefTooltip, WorldMapTooltip = CreateFrame(), CreateFrame(), CreateFrame()
-- the Zone Map's addon loaded before login: the layer is laid over it at login
BattlefieldMinimap = CreateFrame()
NS.Fire("PLAYER_LOGIN")
check("zone map hooked at login", NS.RouteView.zoneMap ~= nil)
NS.RouteView.zoneMap.GetWidth = function() return 225 end
NS.RouteView.zoneMap.GetHeight = function() return 150 end
local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
st.order = { 7 }
st.readAt = 1
NS.MapPins.Invalidate()

-- KB of garbage `fn` makes over `n` calls, after as many calls again to warm caches and make pooled frames. After a
-- full collection the collector's own tables grow back once, a single jump of about 1.5 KB whose timing follows the
-- heap's layout, so two windows of n calls are measured back to back and the smaller one counts: garbage made on
-- every call shows in both
local function Garbage(fn, n)
    for _ = 1, n do
        fn()
    end
    collectgarbage("collect")
    collectgarbage("stop")
    local made
    for _ = 1, 2 do
        local before = collectgarbage("count")
        for _ = 1, n do
            fn()
        end
        made = math.min(made or math.huge, collectgarbage("count") - before)
    end
    collectgarbage("restart")
    return made
end

local FRAME = 1 / 60
-- A minute of frames: the minimap markers
local minimap = Garbage(function() NS.Minimap.Tick(nil, FRAME) end, 3600)
check("minimap makes none", minimap < 1, ("%.1f KB/min"):format(minimap))
-- The arrow pointing at the focused quest, and with a route on, the route's minimap dots
NS.Tracker.SetFocus(7)
-- focusing plans the quest once, on the next tick; that's planning, not idling, so it's done before measuring
NS.RouteView.Tick(nil, 1)
collectgarbage("collect")
local arrow = Garbage(function() NS.RouteView.Tick(nil, FRAME) end, 3600)
check("arrow makes none", arrow < 1, ("%.1f KB/min"):format(arrow))
-- A chain route's arrow, which counts the chain's quests left
RT.StartChain(7)
NS.RouteView.Tick(nil, 1)
collectgarbage("collect")
local chainRoute = Garbage(function() NS.RouteView.Tick(nil, FRAME) end, 3600)
check("chain route makes none", chainRoute < 1, ("%.1f KB/min"):format(chainRoute))
RT.Start()
local route = Garbage(function() NS.RouteView.Tick(nil, FRAME) end, 3600)
check("route makes none", route < 1, ("%.1f KB/min"):format(route))
-- The Zone Map open with the route on it, standing still
NS.RouteView.ZoneMapTick(nil, 1)
local zoneMapIdle = Garbage(function() NS.RouteView.ZoneMapTick(nil, FRAME) end, 3600)
check("zone map makes none", NS.RouteView.zoneRing.shown and zoneMapIdle < 1, ("%.1f KB/min"):format(zoneMapIdle))
-- Asking whether the route picks a quest up, as a server's auto-accept does twice a second, makes none
local pickups = Garbage(function() RT.IsPlannedPickup(7) RT.IsPlannedPickup(783) end, 7200)
check("planned pickup makes none", pickups < 1, ("%.1f KB"):format(pickups))
-- A minute of the tracker's once-a-second tick: standing still with no timed quest or fading line, it skips the
-- refresh
local TF = NS.TrackerFrame
local tracker = Garbage(function()
    if TF.NeedsTick() then
        TF.Refresh()
    end
end, 60)
check("tracker idle makes none", tracker < 1, ("%.1f KB/min"):format(tracker))
-- Moving, or a timed quest, still refreshes it
check("tick when timed", (function()
    st.entries[7].timeLeft = 300
    local needed = TF.NeedsTick()
    st.entries[7].timeLeft = nil
    return needed
end)())

-- Walking: the minimap markers and the route's dots move every frame and still make none (the arrow's distance
-- text changes as it goes, which is the one thing that has to)
local step = 0
function GetPlayerMapPosition()
    step = step + 1
    return zx + (step % 200) * 0.00002, zy
end
local walkMinimap = Garbage(function() NS.Minimap.Tick(nil, FRAME) end, 3600)
check("walking minimap makes none", walkMinimap < 1, ("%.1f KB/min"):format(walkMinimap))
NS.db.routeView.arrow = false
local walkDots = Garbage(function() NS.RouteView.Tick(nil, FRAME) end, 3600)
check("walking route dots make none", walkDots < 1, ("%.1f KB/min"):format(walkDots))
-- Walking with the Zone Map open: every update works the way out again and redraws its dots
local zoneMapWalk = Garbage(function()
    NS.RouteView.Tick(nil, FRAME)
    NS.RouteView.ZoneMapTick(nil, NS.RouteView.ZONE_MAP_RATE)
end, 3600)
check("walking zone map makes none", NS.RouteView.zoneRing.shown and zoneMapWalk < 1,
    ("%.1f KB/min"):format(zoneMapWalk))
NS.db.routeView.arrow = true
-- Walking, the tracker's once-a-second tick only writes distances again, with no rebuild of its rows: a minute of it
-- makes only the distance texts that changed (a full refresh a second made ~30 KB each)
local rebuilds, realRefresh = 0, TF.Refresh
TF.Refresh = function(...) rebuilds = rebuilds + 1 return realRefresh(...) end
local inPlace = true
local walkTracker = Garbage(function()
    for _ = 1, 30 do GetPlayerMapPosition() end
    inPlace = TF.UpdateDistances() and inPlace
end, 60)
TF.Refresh = realRefresh
check("walking tracker stays light", inPlace and rebuilds == 0 and walkTracker < 10,
    ("%.1f KB/min, %d rebuilds"):format(walkTracker, rebuilds))
