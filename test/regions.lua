-- Regions inside a zone: a point's region from the packed grid, the way between regions through their connection
-- points and the walking distances between them, the arrow leading up or down a cliff first, routes, the tracker and
-- riding times going around cliffs, no garbage, and, with the build's data, Felwood's and Un'Goro's cliffs and the
-- time a Felwood route takes to plan

NS.Fire("ADDON_LOADED", "QuestGPS")
local RG, RT, RV, TR = NS.Regions, NS.Router, NS.RouteView, NS.Travel
local FELWOOD, UNGORO = 361, 490
local function KeyOf(zone)
    for id, area in pairs(NS.Data.maps) do
        if area[2] == zone then return id + 1 end
    end
end
local function near(a, b) return a and b and math.abs(a - b) < 0.5 end
local function Dist(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

-- A made-up zone of 4 x 6 cells of 30 yards from (0, 0), packed by the build's encoder (test/run.py): region 1 west
-- (y below 90), region 2 east, region 3 the east cells of the southmost row, 40 yards above region 1. Connection 1
-- joins 1 and 2 at (104, 88), connection 2 joins 2 and 3 at (32, 152), a walk of 104 yards more than the straight
-- line apart.
local realRegions = NS.Data.regions
local C1X, C1Y, C2X, C2Y = 104, 88, 32, 152
local WALK = Dist(C1X, C1Y, C2X, C2Y) + 104
local AROUND = Dist(60, 30, C1X, C1Y) + WALK + Dist(C2X, C2Y, 10, 150)
NS.Data.regions = { [1] = { REGION_SAMPLE } }
RG.Reset()

-- A point's region: by its cell, nil off the grid or in another zone's
local g, r = RG.At(1, 60, 30, FELWOOD)
check("west region", r == 1)
check("east region", select(2, RG.At(1, 100, 150, FELWOOD)) == 2)
check("south region", select(2, RG.At(1, 10, 150)) == 3)
check("off the grid", RG.At(1, 200, 30, FELWOOD) == nil and RG.At(1, 60, -10, FELWOOD) == nil)
check("other zone", RG.At(1, 60, 30, UNGORO) == nil)

-- In one region the way is the straight line
check("same region", near(RG.Yards(1, 10, 10, 100, 60, FELWOOD), Dist(10, 10, 100, 60)))
-- Across the wall it goes through connection 1
local yards, first = RG.Between(g, 1, 60, 30, 2, 115, 170)
check("one connection", first == 1 and near(yards, Dist(60, 30, C1X, C1Y) + Dist(C1X, C1Y, 115, 170)), yards)
-- Two regions away it adds the walk between the connections
check("two connections", near(RG.Yards(1, 60, 30, 10, 150, FELWOOD), AROUND),
    RG.Yards(1, 60, 30, 10, 150, FELWOOD))
-- One search from a point prices its ways to every region as Between does, and to its own region straight
local row = RG.Spread(g, 1, 60, 30, {})
check("spread and reach", near(RG.Reach(g, row, 1, 60, 30, 3, 10, 150), AROUND)
    and near(RG.Reach(g, row, 1, 60, 30, 1, 10, 10), Dist(60, 30, 10, 10)))
-- With one kept search, ways from alternating connections search again and still agree
RG.ROWS = 1
local agree = true
for _ = 1, 3 do
    agree = agree and near(RG.Yards(1, 60, 30, 10, 150, FELWOOD), AROUND)
        and near(RG.Yards(1, 10, 150, 60, 30, FELWOOD), AROUND)
end
check("kept searches give their table on", agree)
RG.ROWS = 32
-- A region with no connections has no way, and Yards falls back to the straight line
check("no way", RG.Between(g, 1, 60, 30, 4, 10, 150) == nil)

-- Region numbers past one character, rows cut short where the ground ends, and a connection's regions read back
NS.Data.regions = { [1] = { REGION_WIDE } }
RG.Reset()
local function RegionAt(x, y) return select(2, RG.At(1, x, y, FELWOOD)) end
local wide = RG.At(1, 315, 645, FELWOOD)
check("wide regions", RegionAt(315, 615) == nil and RegionAt(315, 645) == 70 and RegionAt(315, 675) == 70
    and RegionAt(315, 705) == nil and RegionAt(345, 615) == 200 and RegionAt(345, 645) == 200
    and RegionAt(345, 675) == 1 and RegionAt(345, 705) == nil and RegionAt(375, 615) == nil,
    tostring(RegionAt(315, 645)) .. " " .. tostring(RegionAt(345, 615)) .. " " .. tostring(RegionAt(345, 675)))
check("wide connection", wide and wide.n == 1 and wide.ra[1] == 70 and wide.rb[1] == 200 and wide.cx[1] == 340
    and wide.cy[1] == 640)
-- A run longer than one character can count, read back whole
NS.Data.regions = { [1] = { REGION_LONG } }
RG.Reset()
check("long run", RegionAt(0, 9 * 30) == nil and RegionAt(0, 10 * 30) == 1 and RegionAt(0, 109 * 30 + 5) == 1
    and RegionAt(0, 110 * 30) == nil)
-- Numbered by their runs, swapped regions come back as they were: the same ways and the same climb
NS.Data.regions = { [1] = { REGION_SWAPPED } }
RG.Reset()
local slx, sly, sclimb = RG.Lead(1, 60, 30, 115, 170, FELWOOD)
check("renumbered", RegionAt(60, 30) == 1 and near(RG.Yards(1, 60, 30, 10, 150, FELWOOD), AROUND)
    and slx == C1X and sly == C1Y and sclimb == "Up")
NS.Data.regions = { [1] = { REGION_SAMPLE } }
RG.Reset()

-- The arrow leads up to connection 1 first; once there, on to connection 2, which neither climbs nor drops
local lx, ly, climb = RG.Lead(1, 60, 30, 115, 170, FELWOOD)
check("lead up", lx == C1X and ly == C1Y and climb == "Up", climb)
lx, ly, climb = RG.Lead(1, 100, 80, 10, 150, FELWOOD)
check("lead on past a reached connection", lx == C2X and ly == C2Y and climb == nil, lx and (lx .. ", " .. ly))
check("no lead in one region", RG.Lead(1, 10, 10, 100, 60, FELWOOD) == nil)
-- ...shown by the arrow, the stop's title kept and the way said first
local key = KeyOf(FELWOOD)
local t = RV.AroundCliffs({ x = 115, y = 170, radius = 10, title = "Deadwood Camp", left = 2 }, 60, 30, 1, key)
check("arrow leads up", t.x == C1X and t.way == "Path Up" and t.title == "Deadwood Camp", t.way)
local _, _, hint = RV.ArrowText(t, 75)
check("arrow says the way", hint:find("^Path Up") ~= nil, hint)
-- A stop cast where the player stands, or one they're already at, isn't led around
check("no lead for a cast", RV.AroundCliffs({ x = 115, y = 170, stop = { cast = true } }, 60, 30, 1, key).way == nil)

-- Routes: from the west, the stop across the wall (nearest in a straight line) comes after the one the way reaches
-- sooner
local stops = { { key = "a", x = 10, y = 150 }, { key = "b", x = 115, y = 170 } }
check("straight order", RT.Order(stops, 60, 30)[1].key == "a")
check("order around the wall", RT.Order(stops, 60, 30, 1, FELWOOD)[1].key == "b")

-- The tracker's distance to a point in the player's zone goes around too
local realPoints = NS.Tracker.Points
NS.Tracker.Points = function() return { 10, 150, zones = { [1] = FELWOOD } } end
check("tracker around", near(NS.Tracker.Distance(NS.Player.state, 1, 1, 60, 30, FELWOOD), AROUND))
NS.Tracker.Points = realPoints

-- Riding inside the zone is timed by the way around: a warp landing beside the target now saves enough
TR.AddTeleports(function()
    return { { key = "warpR", label = "Warp", seconds = 5, saving = 10, map = 1, x = 12, y = 150,
        cast = function() end } }
end)
local opts = { speed = TR.RideSpeed(80), known = {} }
check("straight ride beats the warp", TR.Plan(1, 60, 30, 1, 10, 150, opts) == nil)
opts.rideYards = RG.Yards(1, 60, 30, 10, 150, FELWOOD)
check("riding around loses to the warp", (TR.Plan(1, 60, 30, 1, 10, 150, opts) or {}).kind == "teleport")
table.remove(TR.teleportHooks)

-- Looking up, measuring and leading make no garbage
collectgarbage("collect")
collectgarbage("stop")
local before = collectgarbage("count")
for _ = 1, 2000 do
    RG.Yards(1, 60, 30, 10, 150, FELWOOD)
    RG.Lead(1, 60, 30, 115, 170, FELWOOD)
end
local made = collectgarbage("count") - before
collectgarbage("restart")
check("no garbage", made < 1, ("%.1f KB"):format(made))

NS.Data.regions = realRegions
RG.Reset()

-- With the build's data: points across Felwood's and Un'Goro's cliffs are much farther on foot than in a straight
-- line, and a Felwood route plans in about the time it did with straight lines
local built = NS.Data.regions and NS.Data.regions[1]
if built and #built > 0 then
    local function Cliff(name, zoneId, ax, ay, bx, by)
        local walk, straight = RG.Yards(1, ax, ay, bx, by, zoneId), Dist(ax, ay, bx, by)
        check(name, walk > straight * 1.5, ("%.0f yd on foot, %.0f straight"):format(walk, straight))
    end
    -- Only the zones looked up are set up: Felwood alone of Kalimdor's
    RG.Reset()
    RG.At(1, 5475, -823, FELWOOD)
    local ready, zones = RG.Built(1)
    check("zones set up when visited", ready == 1 and zones > 20, ready .. " of " .. zones)
    -- a ridge in central Felwood, 114 yards higher on the far side (about 1,330 yards' walk on the navmesh)
    Cliff("felwood cliff", FELWOOD, 5475, -823, 5755, -889)
    -- Un'Goro's crater floor below the western wall and a ledge above it (about 680 yards' walk)
    Cliff("un'goro cliff", UNGORO, -7815, -595, -7974, -790)

    function GetQuestGreenRange() return 5 end
    WorldMapFrame = WorldMapFrame or CreateFrame()
    local felwood = NS.Spawns.MapArea(key)
    local st = NS.Player.state
    st.level, st.race, st.class = 50, NS.RACE_BIT.NightElf, NS.CLASS_BIT.WARRIOR
    st.rewarded, st.log, st.objectives = {}, {}, {}
    local fx, fy = 5000, -800
    local route = RT.Build(st, felwood, key, fx, fy, { completionist = true })
    local function Plan(withRegions)
        NS.Data.regions = withRegions and realRegions or nil
        RG.Reset()
        local clock = os.clock()
        for _ = 1, 3 do RT.Order(route, fx, fy, 1, FELWOOD) end
        return (os.clock() - clock) / 3
    end
    local plain, around = Plan(false), Plan(true)
    print("felwood stops", #route, ("straight %.3f s, around cliffs %.3f s"):format(plain, around))
    check("felwood route plans quickly", #route > 20 and around < plain * 2 + 0.05,
        ("%d stops: %.3f s against %.3f s"):format(#route, around, plain))
end
