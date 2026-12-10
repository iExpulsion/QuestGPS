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

-- The walk nodes' heights take no memory on a client that doesn't give the player's
check("no heights kept", NS.Data.walkHeights == nil)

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

-- Pillaclencher's Ornate Pillow, placed by hand (tools/overrides_found.py) on the upper floor, is walked to from Thorium
-- Point by the long way round onto that floor (about 2,100 yards over the navmesh's polygons), not over the hill above
-- it nor through the rock at the mine's mouth in the southwest, which joined the hill's cells to the floor's until each
-- cell's ground had to be joined by a short walk to be one node
local POINT_X, POINT_Y = -6521, -1168.5
local PILLOW = 179832
local packed = NS.Data.objects[PILLOW][NS.OBJ.SPAWNS][0]
local pillow = NS.Spawns.Unpack(packed)
W.Reset()
RG.Reset()
Stand(POINT_X, POINT_Y, false)
local _, _, yards = W.Ahead(0, POINT_X, POINT_Y, pillow[1], pillow[2], GORGE)
check("pillow by the way onto its floor", yards and yards > 1500 and yards < 2200
    and RG.HeightAt(0, pillow[1], pillow[2], GORGE) < 220, yards)

-- ...and its stop says how its owner is called up, as it's not there to be found otherwise
local starts = {}
RT.LootStartStop(starts, 7704, NS.Data.quests[7704], NS.Spawns.MapArea(gorge), {}, POINT_X, POINT_Y, nil)
check("pillow's note", starts[1] and starts[1].note == NS.Data.targetNotes["o" .. PILLOW], starts[1] and starts[1].note)

-- At Thorium Point a Lookout on the ground beside the player is walked to straight: it read the ledge over them, 111
-- yards' walk for 17, while that ledge shared their cell's node; and a camp with a spawn on another floor of its region
-- stands at a spawn, as its middle would read the top floor
W.Reset()
Stand(-6521, -1168, false)
local lookout = RG.Yards(0, -6521, -1168, -6514, -1184, GORGE)
check("lookout beside the player", lookout < 20, lookout)
local ledge = { -6521, -1281, -6511, -1278 }
local ledgeX, ledgeY = RT.Camp(ledge, POINT_X, POINT_Y, 0, GORGE)
check("camp at a spawn of its floor", (ledgeX == ledge[1] and ledgeY == ledge[2])
    or (ledgeX == ledge[3] and ledgeY == ledge[4]), ledgeX .. " " .. ledgeY)

-- A camp of the mine's creatures stands on their floor: its middle is no spawn, so it read the hill, and a route from
-- Thorium Point had the Taskmasters 179 yards off and left the Incendosaurs for a second trip
local TASKMASTER, INCENDOSAUR = 5846, 9318
for _, npc in ipairs({ TASKMASTER, INCENDOSAUR }) do
    local pts = NS.Spawns.Unpack(NS.Data.npcs[npc][NS.NPC.SPAWNS][0])
    local low = {}
    for i = 1, #pts, 2 do
        if pts[i] > -6660 and pts[i] < -6400 and pts[i + 1] < -1260 and pts[i + 1] > -1480 then
            low[#low + 1], low[#low + 2] = pts[i], pts[i + 1]
        end
    end
    local cx, cy = RT.Camp(low, POINT_X, POINT_Y, 0, GORGE)
    check("camp on its floor", RG.HeightAt(0, cx, cy, GORGE) < 220, npc, cx, cy, RG.HeightAt(0, cx, cy, GORGE))
end

-- Krom'Grul stands deep in the cave under Dreadmaul Rock (Burning Steppes), about 800 yards' walk on the navmesh from
-- the slope west of the rock. A cell there held the slope and the cave floor at about one height, made one node, so
-- the arrow said 70 yards and pointed at the rock face.
local STEPPES = 46
local KROM_X, KROM_Y = -7957.11, -2600.06
W.Reset()
RG.Reset()
RG.SetPlayer(-7990, -2566, false)
W.Track(0, -7990, -2566, STEPPES)
local _, _, krom = W.Ahead(0, -7990, -2566, KROM_X, KROM_Y, STEPPES)
check("krom'grul through the cave's mouth", krom and krom > 500, krom)
