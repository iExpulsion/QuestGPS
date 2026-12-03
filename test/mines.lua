-- Mines and caves stacked under a zone's ground, on the shipped data: Searing Gorge's Slag Pit has two floors under the
-- gorge (its upper mine about 200 yards high, the Incendosaurs' pit about 145, the ground over them up to 380). Spawns
-- read the floor they stand on, and the player the one IsIndoors and their walk put them on.

NS.Fire("ADDON_LOADED", "QuestGPS")
local RG, W, RT, TR = NS.Regions, NS.Walk, NS.Router, NS.Travel
local GORGE = 51
local PLANS_X, PLANS_Y, MALTORIUS_X, MALTORIUS_Y = -6632, -1225, -6634, -1233
local PIT_X, PIT_Y = -6500.7, -1397.3

local gorge
for id, a in pairs(NS.Data.maps) do gorge = a[2] == GORGE and id + 1 or gorge end
local clock = 100
function GetTime() return clock end

local function Stand(x, y, indoors)
    INDOORS = indoors and 1 or nil
    RG.SetPlayer(x, y, indoors)
    W.Track(0, x, y, GORGE)
    return RG.HeightAt(0, x, y, GORGE)
end

-- The Secret Plans lie beside Overseer Maltorius in the upper mine, on ground that all counts for the next cell: they
-- read the gorge 40 yards over them, so the route went for them first from Thorium Point
local _, plans = RG.At(0, PLANS_X, PLANS_Y, GORGE)
local _, maltorius = RG.At(0, MALTORIUS_X, MALTORIUS_Y, GORGE)
check("secret plans in the mine", plans == maltorius, plans, maltorius)

-- With nothing to follow (a /reload), the player indoors reads the pit and outdoors the ground over it
W.Reset()
local pit = Stand(PIT_X, PIT_Y, true)
W.Reset()
local ground = Stand(PIT_X, PIT_Y, false)
check("indoors is the pit", pit < 220 and ground > 300, pit, ground)

-- Followed onto the ground over the pit by mistake, the player is put in the pit once indoors for W.ROOM_SETTLE seconds
local early = Stand(PIT_X + 1, PIT_Y, true)
clock = clock + W.ROOM_SETTLE + 0.5
local settled = Stand(PIT_X + 2, PIT_Y, true)
check("settles into the pit", early > 300 and settled < 220, early, settled)

-- From the pit the Secret Plans are walked to, not warped to by way of Undercity and Thorium Point's flight master
local walk = W.FromPlayer(RG.GridAt(0, PIT_X + 2, PIT_Y, GORGE), PLANS_X, PLANS_Y, plans)
local boss = W.FromPlayer(RG.GridAt(0, PIT_X + 2, PIT_Y, GORGE), MALTORIUS_X, MALTORIUS_Y, maltorius)
check("plans walked to by maltorius", walk and boss and math.abs(walk - boss) < 25, walk, boss)
TR.AddTeleports(function()
    return { { key = "warpUndercity", label = "Warp to Undercity", seconds = 12, map = 0, x = 1584, y = 240 } }
end)
TR.AddFlightTime(function() return 0 end)
TR.Side = function() return 1 end
NS.Player.state.level = 80
NS.charDB.taxi, NS.db.route.flights = {}, true
for id, n in pairs(NS.Data.taxiNodes) do
    NS.charDB.taxi[id] = n[1] == 0 or nil
end
local stop = RT.TravelStop(NS.Player.state, 0, PIT_X + 2, PIT_Y, 0, PLANS_X, PLANS_Y, false, gorge, gorge, RT.NewPlan())
check("no warp out of the pit", stop == nil, stop and stop.label)
