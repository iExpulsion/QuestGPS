-- Flight paths: the flight map's known nodes are learned by name and faction, the planner flies only when that
-- beats riding and only between known nodes, and Route to Quest puts the flight first, dropping it once in the air

local RT, TR, S = NS.Router, NS.Travel, NS.STATUS
NS.Fire("ADDON_LOADED", "QuestGPS")
function GetQuestGreenRange() return 5 end
WorldMapFrame = CreateFrame()

local STORMWIND, SENTINEL_HILL, LAKESHIRE, IRONFORGE = 2, 4, 5, 6
local nodes = NS.Data.taxiNodes

-- The data has Stormwind's and Sentinel Hill's flight masters for the Alliance, and a flight between them
check("nodes", nodes[STORMWIND][4] == "Stormwind, Elwynn" and nodes[SENTINEL_HILL][5] == 2)
local linked = false
local p = NS.Data.taxiPaths
for i = 1, #p, 3 do
    linked = linked or (p[i] == STORMWIND and p[i + 1] == SENTINEL_HILL and p[i + 2] > 30)
end
check("flight stormwind to westfall", linked)

-- An Alliance flight map at Stormwind: known nodes are learned, an unknown one and a Horde one of the same name
-- aren't
local MAP = {
    { "Stormwind, Elwynn", "CURRENT" }, { "Sentinel Hill, Westfall", "REACHABLE" },
    { "Lakeshire, Redridge", "NONE" }, { "Ironforge, Dun Morogh", "DISTANT" },
}
function NumTaxiNodes() return #MAP end
function TaxiNodeName(i) return MAP[i][1] end
function TaxiNodeGetType(i) return MAP[i][2] end
NS.Fire("TAXIMAP_OPENED")
local known = NS.charDB.taxi
check("learned", known[STORMWIND] and known[SENTINEL_HILL] and known[IRONFORGE] and not known[LAKESHIRE])
check("learned once", TR.Learn() == 0)
check("counts", TR.KnownCounts()[0] == 3)

-- From Stormwind's flight master to Sentinel Hill's at level 1, flying wins; a short trip, or nothing known, rides
local sw, sh = nodes[STORMWIND], nodes[SENTINEL_HILL]
local plan = TR.Plan(0, sw[2], sw[3], sh[2], sh[3], 2, TR.RideSpeed(1), known)
check("fly to westfall", plan and plan.from == STORMWIND and plan.to == SENTINEL_HILL, plan and plan.to)
check("ride short trip", TR.Plan(0, sw[2], sw[3], sw[2] + 200, sw[3], 2, TR.RideSpeed(1), known) == nil)
check("nothing known", TR.Plan(0, sw[2], sw[3], sh[2], sh[3], 2, 7, {}) == nil)
-- The Horde can't use Alliance nodes
check("wrong side", TR.Plan(0, sw[2], sw[3], sh[2], sh[3], 1, 7, known) == nil)
-- A Horde rider at Marshal's Refuge bound for Thunder Bluff flies from there, not from Freewind Post 1.5k yards
-- away across Un'Goro's walls, even though that line plus Freewind's direct flight looks quicker
local horde = {}
for _, id in ipairs({ 58, 30, 61, 69, 38, 77, 40, 42, 22, 23, 179, 48, 166, 25, 29, 72, 53, 79, 55, 80, 44 }) do
    horde[id] = true
end
local refuge, bluff = nodes[79], nodes[22]
local ungoro = TR.Plan(1, refuge[2] + 20, refuge[3] + 20, bluff[2], bluff[3], 1, TR.RideSpeed(80), horde)
check("fly from where you stand", ungoro and ungoro.from == 79 and ungoro.to == 22, ungoro and ungoro.from)

-- From Stormwind the Defias camps are quicker to ride to; from Ironforge's flight master, Route to Quest for The
-- People's Militia in Westfall starts with the flight to Sentinel Hill (by way of Stormwind, as the game flies)
local KEY
for id, area in pairs(NS.Data.maps) do
    if area[8] == "Dun Morogh" then KEY = id + 1 end
end
local dunMorogh, ironforge = NS.Spawns.MapArea(KEY), nodes[IRONFORGE]
local zx, zy = NS.Spawns.ToZone(dunMorogh, ironforge[2], ironforge[3])
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
local st = NS.Player.state
st.level, st.race, st.class = 10, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.readAt = {}, { [12] = S.INCOMPLETE }, {}, 400
RT.StartQuest(12)
local first = RT.route[1]
check("flight first", first and first.kind == "travel" and first.label == "Fly to Sentinel Hill"
    and first.place == "Ironforge", first and first.label)
check("arrow at flight master", RT.Next() == first)
-- Once in the air the flight is done and drops out when the route is planned again
function UnitOnTaxi() return 1 end
check("done in the air", RT.IsDone(first, st))
RT.Update(false)
check("dropped in the air", RT.route[1] and RT.route[1].kind ~= "travel")
function UnitOnTaxi() return nil end
-- With Use Flight Paths off, the route rides
NS.db.route.flights = false
RT.Update(true)
check("option off", RT.route[1] and RT.route[1].kind ~= "travel")
NS.db.route.flights = true
-- Skipping the flight rides instead
RT.Update(true)
RT.Skip()
check("skip flight", RT.route[1] and RT.route[1].kind ~= "travel")
RT.Stop()
