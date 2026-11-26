-- Patrols: a creature walking a waypoint path (Ursius above Everlook) has its path in its objective stop, the stop
-- says so, and the arrow leads along the path against its walking way, keeping that way as the player follows

local RT, RV, R, S = NS.Router, NS.RouteView, NS.Route, NS.STATUS
NS.Fire("ADDON_LOADED", "QuestGPS")
function GetQuestGreenRange() return 5 end
WorldMapFrame = CreateFrame()

local wsKey
for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
local SPAWN_X, SPAWN_Y = 7390, -4861
local hunter = { level = 58, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
    log = { [5054] = S.INCOMPLETE }, skills = {}, rep = {}, events = {}, dailyDone = {},
    objectives = { [5054] = { { text = "Ursius slain: 0/1", type = "monster", done = false } } } }
local ursius
for _, s in ipairs(RT.Build(hunter, NS.Spawns.MapArea(wsKey), wsKey, SPAWN_X, SPAWN_Y, {})) do
    ursius = ursius or (s.kind == "objective" and s.qid == 5054 and s)
end

-- Ursius's stop has his path and says he walks a patrol
check("patrol stop carries the path", ursius and ursius.patrols and #ursius.patrols[1] > 40
    and ursius.note == "Walks a Patrol", ursius and tostring(ursius.note))

-- at his spawn, the player is on the path and the arrow leads a little way along it
local lx, ly, on = RV.PatrolLead(ursius, SPAWN_X, SPAWN_Y)
local lead = R.Distance(SPAWN_X, SPAWN_Y, lx, ly)
check("on the patrol it leads along the path", on and lead > 30 and lead < 90, lead)

-- following the lead takes the player down the whole path, never turning back where it runs both ways
local x, y, far = SPAWN_X, SPAWN_Y, 0
for _ = 1, 12 do
    x, y = RV.PatrolLead(ursius, x, y)
    far = math.max(far, R.Distance(SPAWN_X, SPAWN_Y, x, y))
end
check("following the patrol keeps its way", far > 300, far)

-- far from the path, the lead is its nearest point and the player isn't on it
local nx, ny, onFar = RV.PatrolLead(ursius, 6700, -4600)
check("off the patrol it leads to the path", not onFar and R.Distance(6700, -4600, nx, ny) > 40)

-- the arrow says it's following the patrol rather than "In the Area"
local said = select(2, RV.ArrowText({ title = "Ursius slain: 0/1", patrol = true, stop = ursius, left = 3 }, 60))
check("arrow says along its patrol", said == "Along Its Patrol", said)

-- a creature that stands still (Qia, Everlook's vendor) has no patrol
check("a creature standing still has none", NS.Data.npcs[11189] and NS.Data.npcs[11189][NS.NPC.PATROLS] == nil)

-- leading along a patrol runs every frame, so it makes no garbage
RV.PatrolLead(ursius, SPAWN_X, SPAWN_Y)
collectgarbage("stop")
local before = collectgarbage("count")
for i = 1, 2000 do
    RV.PatrolLead(ursius, SPAWN_X - i % 300, SPAWN_Y + i % 200)
end
local grew = collectgarbage("count") - before
collectgarbage("restart")
check("patrol lead makes no garbage", grew < 1, grew)

-- With Ursius focused and the player at his spawn, the minimap draws his whole path every update, and makes no
-- garbage doing it
local ws = NS.Spawns.MapArea(wsKey)
local zx, zy = NS.Spawns.ToZone(ws, SPAWN_X, SPAWN_Y)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return wsKey end
function GetCurrentMapZone() return 1 end
function GetCurrentMapDungeonLevel() return 0 end
function GetPlayerFacing() return 0 end
function GetCVar() return "0" end
function GetMinimapShape() return "ROUND" end
function UnitRace() return "Orc", "Orc" end
function UnitClass() return "Warrior", "WARRIOR" end
function UnitLevel() return 58 end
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
function GetRealZoneText() return "Winterspring" end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function InCombatLockdown() return false end
function GetQuestLogSpecialItemInfo() end
Minimap.GetZoom = function() return 0 end
Minimap.GetWidth = function() return 140 end
WorldMapFrame:Hide()
WorldMapButton = CreateFrame()
WatchFrame = CreateFrame()
GameTooltip, ItemRefTooltip, WorldMapTooltip = CreateFrame(), CreateFrame(), CreateFrame()
NS.Fire("PLAYER_LOGIN")
local st = NS.Player.state
st.level, st.race, st.class = 58, NS.RACE_BIT.Orc, NS.CLASS_BIT.WARRIOR
st.log = { [5054] = S.INCOMPLETE }
st.objectives = { [5054] = { { text = "Ursius slain: 0/1", type = "monster", done = false } } }
st.entries = { [5054] = { index = 1, title = "Ursius of the Shardtooth", level = 56, header = "Winterspring" } }
st.order = { 5054 }
st.readAt = 1
NS.db.markers.minimap = true
local drawn
local draw = RV.patrolMinimap.Draw
RV.patrolMinimap.Draw = function(self, px, py, facing, pts, n, whole)
    drawn = { n = n, whole = whole }
    return draw(self, px, py, facing, pts, n, whole)
end
NS.Tracker.SetFocus(5054)
RV.Tick(nil, 1)
RV.Tick(nil, 1 / 60)
check("patrol drawn on the minimap", drawn and drawn.whole == true and drawn.n > 40, drawn and drawn.n)
RV.patrolMinimap.Draw = draw
-- turning redraws the patrol each frame; after a warm-up, the smaller of two rounds (the collector's own tables grow
-- back once after a full collection, as in memory.lua)
local turn = 0
function GetPlayerFacing() turn = turn + 0.01 return turn end
local function Round()
    local was = collectgarbage("count")
    for _ = 1, 600 do
        RV.Tick(nil, 1 / 60)
    end
    return collectgarbage("count") - was
end
Round()
collectgarbage("collect")
collectgarbage("stop")
local moved = math.min(Round(), Round())
collectgarbage("restart")
check("patrol minimap makes no garbage", moved < 1, moved)
NS.Tracker.SetFocus(nil)

-- Demetria spawns only in the event Nathanos starts as The Scarlet Oracle, Demetria is taken, and waits at the Marris
-- Stead until it moves her to Tyr's Hand: her spawn is an ordinary one, at the start of the road she walks to
-- Stratholme
local demetria = NS.Data.npcs[12339]
local NPC = NS.NPC
local spawn = demetria and demetria[NPC.SPAWNS] and demetria[NPC.SPAWNS][0]
local path = demetria and demetria[NPC.PATROLS] and demetria[NPC.PATROLS][0] and demetria[NPC.PATROLS][0][1]
local sx, sy = spawn and NS.Spawns.Unpack(spawn)[1], spawn and NS.Spawns.Unpack(spawn)[2]
check("demetria walks from tyr's hand", sx and math.abs(sx - 1567) < 20 and math.abs(sy + 5610) < 20
    and path ~= nil and path:sub(1, 6) == spawn, sx and (sx .. ", " .. sy))
