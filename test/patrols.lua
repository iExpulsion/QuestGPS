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
