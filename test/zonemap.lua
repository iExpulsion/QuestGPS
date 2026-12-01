-- The Zone Map (the small battlefield minimap window): QuestGPS's layer hooks it when its addon loads on demand, and
-- draws the route's next stop and the way there from the player, scaled to the window, hidden when the window shows
-- another continent, another zone without the stop, or nothing is routed

local RT, S, RV = NS.Router, NS.STATUS, NS.RouteView
NS.Fire("ADDON_LOADED", "QuestGPS")

-- Standing at Deputy Willem in Northshire
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)
local wx, wy = -8933, -136
local zx, zy = NS.Spawns.ToZone(elwynn, wx, wy)
local mapKey = KEY
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return mapKey end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetMapInfo() return "Elwynn" end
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
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
WorldMapButton = CreateFrame()
WatchFrame = CreateFrame()
local tipLines = {}
GameTooltip, ItemRefTooltip, WorldMapTooltip = CreateFrame(), CreateFrame(), CreateFrame()
GameTooltip.AddLine = function(_, text) tipLines[#tipLines + 1] = text end

-- Logging in before the Zone Map's addon has loaded lays nothing over it; another addon loading doesn't either
NS.Fire("PLAYER_LOGIN")
check("no layer before load", RV.zoneMap == nil)
BattlefieldMinimap = CreateFrame()
NS.Fire("ADDON_LOADED", "Blizzard_AuctionUI")
check("no layer for other addons", RV.zoneMap == nil)
NS.Fire("ADDON_LOADED", "Blizzard_BattlefieldMinimap")
check("layer once loaded", RV.zoneMap ~= nil and RV.zoneMap.scripts.OnUpdate ~= nil)

-- The stock window's size, and where the ring is placed (pixels from the window's top left, y down)
local width, height = 225, 150
RV.zoneMap.GetWidth = function() return width end
RV.zoneMap.GetHeight = function() return height end
local ring = RV.zoneRing
ring.SetPoint = function(self, _, _, _, x, y) self.at = { x, y } end
local function Dots()
    local n = 0
    for _, t in ipairs(RV.zoneDots.list) do
        if t.shown then n = n + 1 end
    end
    return n
end

local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
st.order = { 7 }

-- With nothing routed, the window shows nothing of ours
RV.Tick(nil, 1)
RV.ZoneMapTick(nil, 1)
check("nothing without a route", not ring.shown and Dots() == 0)

-- A route: the next stop's ring sits where the stop is on the zone's map, stretched over the window, and dots lead
-- there from the player
RT.Start()
RV.Tick(nil, 1)
RV.ZoneMapTick(nil, 1)
local stop = RV.MapNextStop(RT, st)
local sx, sy = NS.Spawns.ToZone(elwynn, stop.x, stop.y)
local function At(x, y)
    return ring.at and math.abs(ring.at[1] - x) < 0.01 and math.abs(ring.at[2] - y) < 0.01
end
check("ring at next stop", ring.shown and At(sx * width, -sy * height),
    ring.at and ("%.1f %.1f"):format(ring.at[1], ring.at[2]))
check("dots to the stop", Dots() > 0, Dots())
-- Hovering the ring names the stop
ring.scripts.OnEnter(ring)
check("ring tooltip", tipLines[1] == stop.label, tostring(tipLines[1]))

-- Updates wait for the next 0.1 s; a bigger window then places the ring further out
width, height = 450, 300
RV.ZoneMapTick(nil, 0.01)
check("waits for its rate", At(sx * 225, -sy * 150))
RV.ZoneMapTick(nil, 0.1)
check("window size", At(sx * width, -sy * height))
width, height = 225, 150
RV.ZoneMapTick(nil, 1)

-- Walking toward the stop from 400 yards south of it moves the dots' start: fewer dots once nearer
zx, zy = NS.Spawns.ToZone(elwynn, stop.x - 400, stop.y)
RV.Tick(nil, 1)
RV.ZoneMapTick(nil, 1)
local before = Dots()
zx, zy = NS.Spawns.ToZone(elwynn, stop.x - 150, stop.y)
RV.Tick(nil, 1)
RV.ZoneMapTick(nil, 1)
check("fewer dots nearer", ring.shown and Dots() < before, before .. " -> " .. Dots())
zx, zy = NS.Spawns.ToZone(elwynn, wx, wy)
RV.Tick(nil, 1)

-- The window on another continent's zone (the world map browsed there): nothing; back on Elwynn, back again
local other
for key, area in pairs(NS.Data.maps) do
    if not other and area[1] ~= elwynn[1] and area[2] ~= 0 then other = key end
end
mapKey = other
RV.ZoneMapTick(nil, 1)
check("other continent hides", not ring.shown and Dots() == 0, other)
mapKey = KEY
RV.ZoneMapTick(nil, 1)
check("back on the zone", ring.shown and Dots() > 0)

-- Westfall's map, on the same continent, doesn't reach Northshire's stop: nothing
mapKey = 40
RV.ZoneMapTick(nil, 1)
check("other zone hides", not ring.shown and Dots() == 0)
mapKey = KEY

-- Turned off in the options, nothing; on again, it's back
NS.db.routeView.zoneMap = false
RV.ZoneMapTick(nil, 1)
check("option off hides", not ring.shown and Dots() == 0)
NS.db.routeView.zoneMap = true
RV.ZoneMapTick(nil, 1)
check("option on shows", ring.shown)

-- Stopping the route clears it
RT.Stop()
RV.Tick(nil, 1)
RV.ZoneMapTick(nil, 1)
check("route stopped hides", not ring.shown and Dots() == 0)
