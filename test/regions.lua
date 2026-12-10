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
-- With one kept search, ways from alternating points search again and still agree
RG.SPREADS = 1
local agree = true
for _ = 1, 3 do
    agree = agree and near(RG.Yards(1, 60, 30, 10, 150, FELWOOD), AROUND)
        and near(RG.Yards(1, 10, 150, 60, 30, FELWOOD), AROUND)
end
check("kept searches give their table on", agree)
RG.SPREADS = 8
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
-- Under the ground: a spawn on a cave floor has the cave's region, one on the ground above has the ground's, and
-- the player has the cave's only while on a cave map
NS.Data.regions = { [1] = { REGION_CAVE } }
RG.Reset()
check("spawn in a cave", RegionAt(40, 40) == 3 and RegionAt(50, 50) == 1)
RG.SetPlayer(45.5, 45.5, true)
local inCave = RegionAt(45.5, 45.5)
RG.SetPlayer(45.5, 45.5, false)
check("player in a cave", inCave == 3 and RegionAt(45.5, 45.5) == 1, tostring(inCave))
-- Ground no one walks to: its points are left out while others remain, and kept when they're all there is
check("cut off", RG.CutOff(1, 10, 150, FELWOOD) and not RG.CutOff(1, 60, 30, FELWOOD))
local reach = RG.Reachable(1, { 10, 150, 60, 30, 40, 40 }, FELWOOD)
check("reachable points", #reach == 2 and reach[1] == 60 and reach[2] == 30, table.concat(reach, ","))
local only = { 10, 150 }
check("only cut-off points kept", RG.Reachable(1, only, FELWOOD) == only)
-- A split cell reads its sub-cell's region: cell (1, 2) is region 1's but its east third is region 2's, as is the
-- cell east of it; its other sub-cells and the cells around stay as they were
NS.Data.regions = { [1] = { REGION_SPLIT } }
RG.Reset()
local east = RegionAt(45, 95)
check("split cell", RegionAt(45, 85) == east and RegionAt(45, 75) == RegionAt(45, 45) and RegionAt(45, 75) ~= east
    and RegionAt(35, 89) == east and RegionAt(59, 81) == east and RegionAt(45, 65) == RegionAt(45, 45),
    tostring(RegionAt(45, 85)) .. " " .. tostring(RegionAt(45, 75)))

-- Walking around a wall: the path from the first row's west end to its east end goes down the west side to the
-- wall's gap in the last row and back up, so the arrow points down the west side, and the distance is the walk's
NS.Data.regions = { [1] = { REGION_WALK } }
RG.Reset()
local W = NS.Walk
W.Reset()
RG.SetPlayer(15, 15, false)
local ax, ay, walked = W.Ahead(1, 15, 15, 15, 135, FELWOOD)
check("walk around a wall", ax and ax > 40 and ay < 50 and walked > 240,
    ("%s, %s, %s"):format(tostring(ax), tostring(ay), tostring(walked)))
-- Near the end of the walk the arrow points at the target itself, and the distance is still the walk's
RG.SetPlayer(45, 135, false)
local nearX, _, nearWalk = W.Ahead(1, 45, 135, 15, 135, FELWOOD)
check("walk's end: the target", nearX == nil and nearWalk and nearWalk > 25 and nearWalk < 40, tostring(nearWalk))
-- A cell with ground under its top: the player stands on the top node, so the walk goes on from there
RG.SetPlayer(45, 105, false)
local _, _, fromTop = W.Ahead(1, 45, 105, 45, 15, FELWOOD)
check("stacked cell: on top", fromTop ~= nil and fromTop > 100, tostring(fromTop))
-- Searching for new targets and following a path make no garbage
for _ = 1, 50 do
    W.Ahead(1, 15, 15, 15, 135, FELWOOD)
    W.Ahead(1, 15, 15, 135, 135, FELWOOD)
end
collectgarbage("collect")
collectgarbage("stop")
local walkBefore = collectgarbage("count")
for k = 1, 500 do
    RG.SetPlayer(15 + k % 90, 15, false)
    W.Ahead(1, 15 + k % 90, 15, k % 2 == 0 and 15 or 135, 135, FELWOOD)
end
local walkGarbage = collectgarbage("count") - walkBefore
collectgarbage("restart")
check("walk makes no garbage", walkGarbage < 1, ("%.2f KB"):format(walkGarbage))
-- ...and the arrow follows it, with no way up or down to say (from a new search: the loop above left a path from
-- another start, which the frozen clock never lets it search again)
local key0 = KeyOf(FELWOOD)
W.Reset()
RG.SetPlayer(15, 15, false)
local walkT = RV.AroundCliffs({ x = 15, y = 135, radius = 10, title = "Across", left = 1 }, 15, 15, 1, key0)
check("arrow follows the walk", walkT.x > 40 and walkT.y < 50 and walkT.way == nil and walkT.yards > 240,
    tostring(walkT.way))
-- The arrow aims at the line the minimap draws, where it leaves W.LOOK yards around the player: from the start, partway
-- down the west side, on the far side of the gap, and from a step off the line to the east, it's on the drawn line
-- (the raw path it used to aim along zigzags up to W.BEND yards off it, and its point 40 yards on cut the corners)
do
    local function OffLine(pts, n, x, y)
        local best = math.huge
        for k = 1, n - 2, 2 do
            local ax, ay, dx, dy = pts[k], pts[k + 1], pts[k + 2] - pts[k], pts[k + 3] - pts[k + 1]
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / len2)) or 0
            best = math.min(best, math.sqrt((ax + dx * t - x) ^ 2 + (ay + dy * t - y) ^ 2))
        end
        return best
    end
    local onLine, worst = true, 0
    for _, p in ipairs({ { 15, 15 }, { 15, 60 }, { 60, 140 }, { 22, 30 } }) do
        local x, y = p[1], p[2]
        W.Reset()
        RG.SetPlayer(x, y, false)
        local ax, ay = W.Ahead(1, x, y, 135, 135, FELWOOD)
        local pts = { x, y }
        local n = W.WayPoints(pts, 2, x, y, 135, 135)
        pts[n + 1], pts[n + 2], n = 135, 135, n + 2
        local off = ax and OffLine(pts, n, ax, ay) or math.huge
        local reach = ax and math.sqrt((ax - x) ^ 2 + (ay - y) ^ 2) or 0
        worst = math.max(worst, off)
        onLine = onLine and off < 0.01 and math.abs(reach - W.LOOK) < 0.01
    end
    check("arrow aims on the drawn line", onLine, ("%.3f yd off"):format(worst))
end
-- The arrow's turn eases: a tenth of a second goes halfway, and from 170 to -170 degrees it turns the short way
local half = RV.Ease(0, math.pi / 2, RV.ARROW_EASE / 2)
local wrap = RV.Ease(math.rad(170), math.rad(-170), RV.ARROW_EASE / 2)
check("arrow eases", math.abs(half - math.pi / 4) < 1e-9 and math.abs(math.deg(wrap) - 180) < 1e-6,
    ("%.3f, %.3f"):format(half, math.deg(wrap)))
W.Reset()
RG.SetPlayer(15, 15, false)
RV.AroundCliffs({ x = 15, y = 135, radius = 10, title = "Across", left = 1 }, 15, 15, 1, key0)
-- The map and minimap lines from the player to that stop follow the walk's bends (down the west side, across the
-- gap); a leg that isn't from the player isn't the walk's
local bends = {}
local bentN, _, usedWalk = W.WayPoints(bends, 0, 15, 15, 15, 135)
local deep = false
for k = 1, bentN, 2 do deep = deep or bends[k] > 100 end
local _, _, otherLeg = W.WayPoints(bends, 0, 45, 45, 15, 135)
check("lines follow the walk", usedWalk and bentN >= 4 and bentN <= 16 * W.CURVE and deep and not otherLeg, bentN)
-- The walk's bends are drawn rounded: no turn along the line, stop included, is sharper than 60 degrees
bends[bentN + 1], bends[bentN + 2] = 15, 135
local sharpest, lx, ly = 0, 15, 15
for k = 1, bentN, 2 do
    local ax, ay = bends[k] - lx, bends[k + 1] - ly
    local bx, by = bends[k + 2] - bends[k], bends[k + 3] - bends[k + 1]
    local la, lb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
    if la > 0.01 and lb > 0.01 then
        local cos = math.max(-1, math.min(1, (ax * bx + ay * by) / (la * lb)))
        sharpest = math.max(sharpest, math.deg(math.acos(cos)))
    end
    lx, ly = bends[k], bends[k + 1]
end
check("bends drawn rounded", sharpest < 60, ("%.0f degrees"):format(sharpest))
-- Distances from the player are the walk's where it reaches: one region, but the wall in the way
local fromPlayer = RG.Yards(1, 15, 15, 15, 135, FELWOOD)
check("yards from the player walked", fromPlayer > 240, fromPlayer)
-- ...and so are a stop's targets' nearest (around the wall, the one south beats the one across)
local nearI = RG.Nearest(1, 15, 15, { 15, 135, 135, 15 }, FELWOOD)
check("nearest on the walk", nearI == 3, nearI)
-- Following the player and measuring from them make no garbage
for k = 1, 50 do
    RG.SetPlayer(15 + k % 60, 15, false)
    W.Track(1, 15 + k % 60, 15, FELWOOD)
    RG.Yards(1, 15 + k % 60, 15, 15, 135, FELWOOD)
end
collectgarbage("collect")
collectgarbage("stop")
local spreadBefore = collectgarbage("count")
for k = 1, 500 do
    RG.SetPlayer(15 + k % 60, 15, false)
    W.Track(1, 15 + k % 60, 15, FELWOOD)
    RG.Yards(1, 15 + k % 60, 15, 15, 135, FELWOOD)
end
local spreadGarbage = collectgarbage("count") - spreadBefore
collectgarbage("restart")
check("following makes no garbage", spreadGarbage < 1, ("%.2f KB"):format(spreadGarbage))
RG.SetPlayer(nil, nil, false)
W.Reset()

-- Ground stacked in a cell is told apart by which the player walked onto: from (0, 0) into (1, 0) only the cave's
-- mouth is linked, so they're in the cave there and on into (1, 1), though the cells read the ground over it and
-- the game doesn't say they're indoors; standing in (1, 1) with nothing to follow, they're on top
NS.Data.regions = { [1] = { REGION_STACK } }
RG.Reset()
W.Reset()
local function Walk(x, y)
    RG.SetPlayer(x, y, false)
    W.Track(1, x, y, FELWOOD)
    return select(2, RG.At(1, x, y, FELWOOD))
end
local outside = Walk(15, 15)
local mouth = Walk(45, 15)
local inside = Walk(45, 45)
W.Reset()
local fresh = Walk(45, 45)
check("followed into a cave", outside == 1 and mouth == 2 and inside == 2 and fresh == 1,
    ("%s %s %s %s"):format(tostring(outside), tostring(mouth), tostring(inside), tostring(fresh)))
RG.SetPlayer(nil, nil, false)
W.Reset()

-- The same ground as a city with rooms: with nothing to follow (a warp's landing), the player in the hall reads the
-- hall's floor, not the ground above it, and outdoors the ground; tracked on the ground while the game says they're
-- in the hall, they're put in it once that has held for W.ROOM_SETTLE seconds
do
local EXODAR = 3557
NS.Data.regions = { [1] = { REGION_ROOMS } }
RG.Reset()
W.Reset()
local sub, indoorsNow, clock = "", nil, 0
local realSub, realMini, realIndoors, realTime = GetSubZoneText, GetMinimapZoneText, IsIndoors, GetTime
GetSubZoneText = function() return sub end
GetMinimapZoneText = function() return sub ~= "" and sub or "The Exodar" end
IsIndoors = function() return indoorsNow end
GetTime = function() return clock end
local function Stand(x, y)
    RG.SetPlayer(x, y, indoorsNow ~= nil)
    W.Track(1, x, y, EXODAR)
    return select(2, RG.At(1, x, y, EXODAR))
end
sub, indoorsNow = "The Crystal Hall", 1
local hall = Stand(45, 45)
W.Reset()
sub, indoorsNow = "", nil
local ground = Stand(45, 45)
check("room picks the floor", REGION_ROOMS[16][1] == "The Crystal Hall" and hall == 2 and ground == 1,
    ("%s %s"):format(tostring(hall), tostring(ground)))
sub, indoorsNow = "The Crystal Hall", 1
local early = Stand(46, 45)
clock = 2
local settled = Stand(47, 45)
check("tracked into the room", early == 1 and settled == 2, ("%s %s"):format(tostring(early), tostring(settled)))
-- (a zone without rooms keeps its top node: the cave test above)

-- A city's link bent round a wall is walked by its corner, and a spawn under its cell's top node of the same region
-- (Faranell on the Apothecarium's lower floor) is walked to on its own node, not the one above
NS.Data.regions = { [1] = { REGION_CORNERS } }
RG.Reset()
W.Reset()
IsIndoors = function() return nil end
-- (nodes sit in the middle of their 3.75-yard square: 16.875 for 15, 5.625 for 5)
local A, D = 16.875, 5.625
RG.SetPlayer(A, A, false)
W.Track(1, A, A, EXODAR)
local cornered = select(3, W.Ahead(1, A, A, A, 90 + A, EXODAR))
local leg = Dist(A, A, 5, 30) + Dist(5, 30, A, 30 + A)
W.Reset()
RG.SetPlayer(A, A, false)
W.Track(1, A, A, EXODAR)
local below = select(3, W.Ahead(1, A, A, 5, 95, EXODAR))
check("walked by the corner", near(cornered, leg + 60), ("%.1f for %.1f"):format(cornered or -1, leg + 60))
local want = leg + 30 + Dist(A, 60 + A, D, 90 + D) + Dist(D, 90 + D, 5, 95)
check("spawn on its own node", near(below, want), ("%.1f for %.1f"):format(below or -1, want))
GetSubZoneText, GetMinimapZoneText, IsIndoors, GetTime = realSub, realMini, realIndoors, realTime
RG.SetPlayer(nil, nil, false)
W.Reset()
end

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
-- ...and the whole walk to the stop, not the way to the ramp
check("arrow says the whole walk", near(t.yards, Dist(60, 30, C1X, C1Y) + Dist(C1X, C1Y, 115, 170)), t.yards)
-- Distances say how long riding them takes, from a minute up
check("trip time", NS.Tracker.FormatTrip(1200, 80) == "1.2k yd  ·  2 min" and NS.Tracker.FormatTrip(300, 80) == "300 yd",
    NS.Tracker.FormatTrip(1200, 80))
-- A stop cast where the player stands, or one they're already at, isn't led around
check("no lead for a cast", RV.AroundCliffs({ x = 115, y = 170, stop = { cast = true } }, 60, 30, 1, key).way == nil)
-- With a walk under way, a way up or down that is the stop itself (the step onto Spirit of Kolk's dais) isn't said
local realLead, realAhead = RG.Lead, NS.Walk.Ahead
RG.Lead = function() return 113, 168, "Down" end
NS.Walk.Ahead = function() return nil, nil, 6 end
local dais = RV.AroundCliffs({ x = 115, y = 170, radius = 10, title = "Get Gem", left = 2 }, 110, 165, 1, key)
check("no way said at the stop", dais.way == nil and dais.yards == 6, dais.way)
RG.Lead = function() return 80, 100, "Down" end
check("a way before the stop said", RV.AroundCliffs({ x = 115, y = 170, radius = 10, left = 2 }, 60, 30, 1, key).way
    == "Path Down")
RG.Lead, NS.Walk.Ahead = realLead, realAhead

-- Routes: from the west, the stop across the wall (nearest in a straight line) comes after the one the way reaches
-- sooner
local stops = { { key = "a", x = 10, y = 150 }, { key = "b", x = 115, y = 170 } }
check("straight order", RT.Order(stops, 60, 30)[1].key == "a")
check("order around the wall", RT.Order(stops, 60, 30, 1, FELWOOD)[1].key == "b")

-- The tracker's distance to a point in the player's zone goes around too
local realPoints = NS.Tracker.Points
NS.Tracker.Points = function() return { 10, 150, zones = { [1] = FELWOOD } } end
check("tracker around", near(NS.Tracker.Distance(NS.Player.state, 1, 1, 60, 30, FELWOOD), AROUND))
-- ...and is kept while the player stands about where it was worked out, then worked out again
local onePoint = { 10, 150, zones = { [1] = FELWOOD } }
NS.Tracker.Points = function() return onePoint end
local kept = NS.Tracker.Distance(NS.Player.state, 1, 1, 60, 30, FELWOOD)
check("tracker distance kept nearby", NS.Tracker.Distance(NS.Player.state, 1, 1, 60 + NS.Tracker.MOVED / 2, 30,
    FELWOOD) == kept and NS.Tracker.Distance(NS.Player.state, 1, 1, 60 + NS.Tracker.MOVED * 2, 30, FELWOOD) ~= kept)
NS.Tracker.Points = realPoints

-- The nearest of several points is the nearest on foot: the target across the wall loses to one farther in a
-- straight line that the way reaches sooner, here, for the tracker and for the arrow
local twoPoints = { 10, 150, 115, 170 }
local bi, walked = RG.Nearest(1, 60, 30, twoPoints, FELWOOD)
check("nearest on foot", bi == 3 and near(walked, Dist(60, 30, C1X, C1Y) + Dist(C1X, C1Y, 115, 170)), walked)
check("nearest in a straight line without regions", RG.Nearest(nil, 60, 30, twoPoints) == 1)
NS.Tracker.Points = function() return { 10, 150, 115, 170, zones = { [1] = FELWOOD, [3] = FELWOOD } } end
check("tracker nearest on foot", near(NS.Tracker.Distance(NS.Player.state, 1, 1, 60, 30, FELWOOD), walked))
NS.Tracker.Points = realPoints

-- A camp keeps to one region: of three points in one 80-yard cell, the two east of the wall are the camp, not a
-- middle on the wall
local cx, cy = RT.Camp({ 60, 85, 60, 95, 65, 100 }, 0, 0, 1, FELWOOD)
check("camp keeps to a region", cx == 62.5 and cy == 97.5, cx and (cx .. ", " .. cy))
cx, cy = RT.Camp({ 60, 85, 60, 95, 65, 100 }, 0, 0)
check("camp without regions", math.abs(cx - 61.67) < 0.01 and math.abs(cy - 93.33) < 0.01)
-- Spawns spread thin: one 30 yards off beats a cell of three 1,500 yards off; a camp of ten 500 yards off still
-- beats the one nearby
cx = RT.Camp({ 30, 0, 1500, 0, 1510, 10, 1520, 0 }, 0, 0)
check("spread spawns lead near", cx == 30, cx)
local dense = { 30, 0 }
for k = 1, 10 do
    dense[#dense + 1], dense[#dense + 2] = 500 + k, 5
end
cx = RT.Camp(dense, 0, 0)
check("dense camp still worth the ride", cx > 500, cx)

-- The way's connection points, for drawing it: both connections in order across two regions, appended after what's
-- there; none in one region
local out = { 1, 2 }
local n = RG.Path(1, 60, 30, 10, 150, FELWOOD, out, 2)
check("path points", n == 6 and out[3] == C1X and out[4] == C1Y and out[5] == C2X and out[6] == C2Y,
    table.concat(out, ","))
check("path in one region", RG.Path(1, 10, 10, 100, 60, FELWOOD, out, 0) == 0)
check("path one connection", RG.Path(1, 60, 30, 115, 170, FELWOOD, out, 0) == 2 and out[1] == C1X)

-- Between two passes the way through the zone they share goes around its cliffs too: from Winterspring at one pass
-- to Moonglade at the other, it's the walk around the wall
local PS = NS.Passes
local WINTERSPRING, MOONGLADE = 618, 493
local realPasses = NS.Data.passes
NS.Data.passes = { [1] = { { FELWOOD, WINTERSPRING, 60, 30, "" }, { FELWOOD, MOONGLADE, 10, 150, "" } } }
PS.Reset()
check("pass to pass around", near(PS.Way(1, 60, 30, WINTERSPRING, 10, 150, MOONGLADE), AROUND),
    PS.Way(1, 60, 30, WINTERSPRING, 10, 150, MOONGLADE))
NS.Data.passes = realPasses
PS.Reset()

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
-- ...and riding on from a landing is timed the same way: a warp putting the player where they stand never looks
-- quicker than riding from there (a warp and a flight back to the flight master the player stood at, looping)
TR.AddTeleports(function()
    return { { key = "warpHere", label = "Warp", seconds = 0, saving = 0, map = 1, x = 60, y = 30,
        cast = function() end } }
end)
opts.zone = FELWOOD
check("no warp to where you stand around a cliff", TR.Plan(1, 60, 30, 1, 10, 150, opts) == nil)
table.remove(TR.teleportHooks)

-- Looking up, measuring and leading make no garbage
collectgarbage("collect")
collectgarbage("stop")
local before = collectgarbage("count")
for _ = 1, 2000 do
    RG.Yards(1, 60, 30, 10, 150, FELWOOD)
    RG.Lead(1, 60, 30, 115, 170, FELWOOD)
    RG.Path(1, 60, 30, 10, 150, FELWOOD, out, 0)
    RG.Nearest(1, 60, 30, twoPoints, FELWOOD)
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
    -- /qgps debug regions says the player's region in Felwood, and that there are none where there's no zone
    local said, realPrint, realPlayer = {}, NS.Print, NS.Position.Player
    NS.Print = function(text) said[#said + 1] = text end
    NS.Position.Player = function() return 5475, -823, 1, key end
    SlashCmdList.QUESTGPS("debug regions")
    NS.Position.Player = function() return nil end
    SlashCmdList.QUESTGPS("debug regions")
    NS.Print, NS.Position.Player = realPrint, realPlayer
    check("debug regions", (said[1] or ""):find("^Region %d+ of %d+ in Felwood") ~= nil
        and (said[#said] or ""):find("^No regions here") ~= nil, said[1])
    -- a ridge in central Felwood and the valley 80 yards under it to the north (about 2,700 yards' walk over the
    -- navmesh's polygons); the ridge's far side at 5755, -889 is a top the navmesh joins to nothing
    Cliff("felwood cliff", FELWOOD, 5383, -768, 5376, -506)
    -- Un'Goro's crater floor below the northwestern wall and the rim 55 yards above it (about 1,440 yards' walk)
    Cliff("un'goro cliff", UNGORO, -7916, -487, -7785, -286)

    -- Walking a Felwood way past a connection crosses cells of the region left behind for over 150 yards; the arrow
    -- never leads back to a connection already passed
    local function LeadsBack(ax, ay, bx, by)
        local pts = { ax, ay }
        local n = RG.Path(1, ax, ay, bx, by, FELWOOD, pts, 2)
        pts[n + 1], pts[n + 2] = bx, by
        local back = 0
        for k = 1, n, 2 do
            local sx, sy, ex, ey = pts[k], pts[k + 1], pts[k + 2], pts[k + 3]
            local len = Dist(sx, sy, ex, ey)
            for d = 0, len, 5 do
                local px, py = sx + (ex - sx) * d / len, sy + (ey - sy) * d / len
                RG.SetPlayer(px, py, false)
                local lx, ly = RG.Lead(1, px, py, bx, by, FELWOOD)
                for q = 3, k, 2 do
                    local passed = lx == pts[q] and ly == pts[q + 1] and Dist(px, py, lx, ly) > RG.REACHED
                    back = back + (passed and 1 or 0)
                end
            end
        end
        return back
    end
    local passedYards = RG.PASSED
    RG.PASSED = 0
    local backBefore = LeadsBack(6000, -400, 6500, -800)
    RG.PASSED = passedYards
    RG.Reset()
    local backNow = LeadsBack(6000, -400, 6500, -800)
    check("no lead back past a connection", backBefore > 5 and backNow == 0, backBefore .. " then " .. backNow)
    -- The minimap redraws a route's legs ten times a second: drawing one again is quick and makes no garbage. This
    -- Winterspring leg starts in a region of 51 connections: it took 48 ms a call when Path searched from each of
    -- them and kept only 32 of those searches.
    do
        local pts = {}
        RG.Path(1, 7188, -4283, 6664, -2674, 618, pts, 0)
        collectgarbage("collect")
        collectgarbage("stop")
        local before, clock = collectgarbage("count"), os.clock()
        for _ = 1, 100 do
            RG.Path(1, 7188, -4283, 6664, -2674, 618, pts, 0)
        end
        local took, made = (os.clock() - clock) * 10, collectgarbage("count") - before
        collectgarbage("restart")
        check("path drawn again quickly", took < 0.5 and made < 1, ("%.3f ms, %.1f KB"):format(took, made))
    end
    -- At Jaedenar the walk starts where the line from the player is open, not at their cell's node behind them: the
    -- arrow aims down the way on (about 135 degrees), not along a zigzag back to it (153)
    do
        local jx, jy = 4879.3, -583.6
        NS.Walk.Reset()
        RG.SetPlayer(jx, jy, false)
        NS.Walk.Track(1, jx, jy, FELWOOD)
        local ax, ay = NS.Walk.Ahead(1, jx, jy, 5197, -561, FELWOOD)
        local bearing = ax and math.deg(math.atan2(ay - jy, ax - jx))
        check("walk starts toward the way on", bearing and bearing > 125 and bearing < 145, bearing)
        RG.SetPlayer(nil, nil, false)
    end
    -- A spawn 9 yards from the player is 9 yards on foot, so the arrow says In the Area (through the walk's nodes,
    -- from where its last search started, it measured 32)
    do
        local wx, wy = 6772.5, -4143.6
        RG.SetPlayer(wx - 50, wy, false)
        NS.Walk.Track(1, wx - 50, wy, 618)
        RG.Yards(1, wx - 50, wy, 6764, -4148, 618)
        RG.SetPlayer(wx, wy, false)
        NS.Walk.Track(1, wx, wy, 618)
        local beside = RG.Yards(1, wx, wy, 6764, -4148, 618)
        check("spawn beside the player on foot", math.abs(beside - Dist(wx, wy, 6764, -4148)) < 0.01, beside)
        RG.SetPlayer(nil, nil, false)
    end
    -- In Shadow Hold under Jaedenar (no cave map) the player indoors stands on the cave floor, a few yards from the
    -- Brazier of Hatred, read from the cell's lower layer; outdoors on the ground over the hold, 50 yards up, it's a
    -- long walk round to it (the rock top right over the brazier is ground the navmesh joins to nothing)
    RG.Reset()
    RG.SetPlayer(5023, -451, true)
    local indoors = RG.Yards(1, 5023, -451, 5018, -456, FELWOOD)
    local g, r = RG.At(1, 5023, -451, FELWOOD)
    local fromLayer = g and RG.CaveCells(g)[(math.floor(5023 / 30) - g.x0) * g.w + math.floor(-451 / 30) - g.y0] == r
    RG.SetPlayer(5061, -495, false)
    local inHold = RG.Yards(1, 5061, -495, 5018, -456, FELWOOD)
    RG.SetPlayer(nil, nil, false)
    check("player in shadow hold", indoors < 20 and fromLayer and inHold > 100, indoors .. " / " .. inHold)

    function GetQuestGreenRange() return 5 end
    WorldMapFrame = WorldMapFrame or CreateFrame()
    local felwood = NS.Spawns.MapArea(key)
    local st = NS.Player.state
    st.level, st.race, st.class = 50, NS.RACE_BIT.NightElf, NS.CLASS_BIT.WARRIOR
    st.rewarded, st.log, st.objectives = {}, {}, {}
    local fx, fy = 5000, -800
    -- building the stops looks up the region of every spawn (camps, nearest givers): still quick
    local clock = os.clock()
    local route = RT.Build(st, felwood, key, fx, fy, { completionist = true })
    local buildTime = os.clock() - clock
    check("felwood route builds quickly", buildTime < 0.5, ("%.3f s"):format(buildTime))
    -- planning it again, as every quest log change does, keeps the givers' points and the tries' tables: about
    -- 1 MB of garbage, not 6
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    RT.Order(RT.Build(st, felwood, key, fx + 1, fy, { completionist = true }), fx, fy, 1, FELWOOD)
    local made = collectgarbage("count") - before
    collectgarbage("restart")
    check("felwood replan makes little garbage", made < 2048, ("%.0f KB"):format(made))
    -- An objective done (markers worked out again) keeps the givers' points: a replan unpacks few spawns again
    local unpacks, Unpack = 0, NS.Spawns.Unpack
    NS.Spawns.Unpack = function(...) unpacks = unpacks + 1 return Unpack(...) end
    st.events = {}
    RT.Build(st, felwood, key, fx, fy, { completionist = true })
    local first = unpacks
    NS.MapPins.Invalidate()
    unpacks = 0
    RT.Build(st, felwood, key, fx, fy, { completionist = true })
    NS.Spawns.Unpack = Unpack
    check("giver points kept across marker changes", unpacks * 4 < first, unpacks .. " of " .. first)
    -- Ordered again with the player moved, each stop's search is kept: only the player's runs again
    local spreads, Spread = 0, RG.Spread
    RG.Spread = function(...) spreads = spreads + 1 return Spread(...) end
    RT.Order(route, fx, fy, 1, FELWOOD)
    spreads = 0
    RT.Order(route, fx + 5, fy, 1, FELWOOD)
    RG.Spread = Spread
    check("stops' searches kept between plans", spreads <= 1, spreads)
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

    -- At Bloodvenom Post's flight master with instant flights, a moonwell 230 yards off but 1,100 on foot: warping
    -- to Orgrimmar and flying back here isn't quicker than riding from here (it looped: warp, fly back, warp again)
    local bv, org
    for id, n in pairs(NS.Data.taxiNodes) do
        bv = tostring(n[4]):find("^Bloodvenom Post") and id or bv
        org = n[4] == "Orgrimmar, Durotar" and id or org
    end
    local bvNode, orgNode = NS.Data.taxiNodes[bv], NS.Data.taxiNodes[org]
    TR.AddFlightTime(function() return 0 end)
    TR.AddTeleports(function()
        return { { key = "warpOrg", label = "Warp to Orgrimmar", seconds = 12, map = 1, x = orgNode[2] + 30,
            y = orgNode[3] + 30, cast = function() end } }
    end)
    local wellX, wellY = 4841, -379
    local atPost = { speed = TR.RideSpeed(80), known = { [bv] = true, [org] = true }, side = 1, flights = true,
        zone = FELWOOD, rideYards = RG.Yards(1, bvNode[2], bvNode[3], wellX, wellY, FELWOOD) }
    check("no warp and flight back to where you stand", TR.Plan(1, bvNode[2], bvNode[3], 1, wellX, wellY, atPost) == nil)
    -- From Jaedenar, Bloodvenom Post's flight master is 320 yards off but 720 on foot, up a path: to Emerald
    -- Sanctuary, warping to Orgrimmar and flying beats riding there to fly
    local es
    for id, n in pairs(NS.Data.taxiNodes) do
        es = tostring(n[4]):find("^Emerald Sanctuary") and id or es
    end
    local esNode = NS.Data.taxiNodes[es]
    local jx, jy = NS.Position.ToWorld(NS.Spawns.MapArea(key), 0.398, 0.565)
    local sx, sy = esNode[2] + 150, esNode[3] + 150
    local fromJaedenar = { speed = TR.RideSpeed(80), known = { [bv] = true, [org] = true, [es] = true }, side = 1,
        flights = true, zone = FELWOOD, rideYards = RG.Yards(1, jx, jy, sx, sy, FELWOOD) }
    local jaedenar = TR.Plan(1, jx, jy, 1, sx, sy, fromJaedenar)
    check("warp beats riding up to the flight master", jaedenar and jaedenar.kind == "teleport",
        jaedenar and jaedenar.kind)
    -- Flying to Bloodvenom Post for Winterspring, the ride on goes through Timbermaw Hold (3,400 yards), not over
    -- the mountains (2,600): the flight master's walks to Felwood's passes come with the data
    local wsX, wsY = 6800, -2300
    local through = NS.Passes.Way(1, bvNode[2], bvNode[3], bvNode[6], wsX, wsY, 618, bvNode[7])
    local toWinterspring = TR.Plan(1, orgNode[2], orgNode[3], 1, wsX, wsY, { speed = TR.RideSpeed(80),
        known = { [bv] = true, [org] = true }, side = 1, flights = true, zone = 618, across = true, rideYards = 1e6 })
    local rideOn = through and through * TR.RIDE_DETOUR / TR.RideSpeed(80)
    check("ride on from a flight master through the passes", bvNode[6] == FELWOOD and through and through > 3000
        and toWinterspring and math.abs(toWinterspring.seconds - TR.FLIGHT_OVERHEAD - rideOn) < 1,
        toWinterspring and toWinterspring.seconds)
    -- From Stonard to Andron Gant in Undercity, a module's Undercity warp lands beside the bat handler, a floor under
    -- the ruins its landing's cell reads: ridden on from the bat handler, it beats warping to Stonard's own spot and
    -- flying (it rode 1,633 yards from the ruins and lost)
    TR.AddTeleports(function()
        return { { key = "warpUC", label = "Warp to Undercity", seconds = 5, map = 0, x = 1584, y = 240,
            cast = function() end } }
    end)
    local stonard = NS.Data.taxiNodes[56]
    local toAndron = TR.Plan(0, stonard[2], stonard[3], 0, 1389, 347, { speed = TR.RideSpeed(80),
        known = { [56] = true, [11] = true }, side = 1, flights = true, zone = 1497, across = true, rideYards = 20447 })
    table.remove(TR.teleportHooks)
    check("undercity warp rides on from the bat handler", toAndron and toAndron.kind == "teleport"
        and toAndron.seconds < 60, toAndron and (toAndron.kind .. " " .. toAndron.seconds))
    -- Undercity lies under the ruins: a point in it, such as the player standing where the warp lands, is on the
    -- city's floor, walking about straight to Andron Gant (it read the ruins and walked 1,633 yards, so it warped
    -- away; with the city's ground split at its walls the walk goes by a connection, a little longer)
    RG.SetPlayer(1584, 240, false)
    local inCity = RG.Yards(0, 1584, 240, 1389, 347, 1497)
    RG.SetPlayer(nil, nil, false)
    check("undercity is under the ruins", inCity < Dist(1584, 240, 1389, 347) * 1.3, inCity)
    -- Just warped in beside the bat handler and bound for Hillsbrad, the player flies from there: the warp to Swamp of
    -- Sorrows and a flight back isn't quicker. In game the bat handler 31 yards off walked about 1,280 yards from the
    -- player (2026-11-23), which the walk here doesn't reproduce, so the walk is made that long
    TR.AddTeleports(function()
        return { { key = "warpSwamp", label = "Warp to Swamp of Sorrows", seconds = 5, map = 0, x = -10334,
            y = -3510, cast = function() end } }
    end)
    local hordeEK = {}
    for _, id in ipairs({ 10, 11, 13, 17, 18, 20, 21, 56, 68, 70, 75, 76 }) do
        hordeEK[id] = true
    end
    local realYards = RG.Yards
    RG.Yards = function(map, ax, ay, ...)
        return (ax == 1586 and ay == 241) and 1280 or realYards(map, ax, ay, ...)
    end
    local toHillsbrad = TR.Plan(0, 1586, 241, 0, -40, -937, { speed = TR.RideSpeed(80), known = hordeEK, side = 1,
        flights = true, zone = 267, fromZone = 1497, across = true, rideYards = 3079 })
    RG.Yards = realYards
    table.remove(TR.teleportHooks)
    check("flies from beside the bat handler", toHillsbrad and toHillsbrad.kind == "flight",
        toHillsbrad and (toHillsbrad.kind .. " " .. toHillsbrad.seconds))
    table.remove(TR.teleportHooks)
    table.remove(TR.flightTimeHooks)
    -- Part of the Royal Quarter (1350-1400, 290-320) has no floor under the ruins in the data: it takes the nearest
    -- floor around, so every spot between the Apothecarium and Sylvanas is a short walk from her (it read the ruins,
    -- 2,200 yards off, and the route warped back to Undercity on the way)
    do
        local highest, farthest = -math.huge, 0
        RG.Coarse(true)
        for y = 290, 440, 10 do
            for x = 1270, 1450, 10 do
                RG.SetPlayer(x, y, false)
                highest = math.max(highest, RG.HeightAt(0, x, y, 1497) or -math.huge)
                farthest = math.max(farthest, RG.Yards(0, x, y, 1290, 316, 1497) or 0)
            end
        end
        RG.SetPlayer(nil, nil, false)
        RG.Coarse(false)
        -- (under 500: the walks around the city's walls are a little longer than the straight line)
        check("royal quarter on the floor", highest < 0 and farthest < 500,
            ("highest %.0f, farthest %.0f yd"):format(highest, farthest))
    end

    -- The walk tracker on the ruins' node over the Apothecarium (region 2, the cells' top): the player stays on the
    -- floor, and Testing for Corruption's turn-in is a short walk (it read 1,862 yards, so the route warped)
    do
        local playerRegion = NS.Walk.PlayerRegion
        NS.Walk.PlayerRegion = function() return 2 end
        RG.SetPlayer(1482, 449, false)
        local _, r = RG.At(0, 1482, 449, 1497)
        local yards = RG.Yards(0, 1482, 449, 1408, 414, 1497)
        RG.SetPlayer(nil, nil, false)
        NS.Walk.PlayerRegion = playerRegion
        check("walk tracker kept off the ruins", r ~= 2 and yards < 400, ("region %s, %.0f yd"):format(r, yards))
    end

    -- The build's walks between passes are the ones worked out here
    NS.Data.regions = realRegions
    RG.Reset()
    local passes, worst, legs = NS.Data.passes[1], 0, 0
    for _, p in ipairs(passes) do
        for k = 1, 2 do
            local n = 0
            for _, q in ipairs(passes) do
                if q[1] == p[k] or q[2] == p[k] then
                    n = n + 1
                    local built = p[5 + k] and p[5 + k][n]
                    legs = legs + (built and 1 or 0)
                    worst = math.max(worst, built and math.abs(built - RG.Yards(1, p[3], p[4], q[3], q[4], p[k])) or 0)
                end
            end
        end
    end
    check("pass legs from the build", legs > 100 and worst < 1, ("%d legs, %.1f yd apart at most"):format(legs, worst))

    -- A quest log's distances across Kalimdor, the first time: a few zones set up, no lasting stall
    RG.Reset()
    NS.Passes.Reset()
    local log = {}
    for qid, q in pairs(NS.Data.quests) do
        if #log < 25 and (q[NS.Q.LEVEL] or 0) >= 45 and (q[NS.Q.LEVEL] or 0) <= 55 then
            log[#log + 1] = qid
            st.log[qid] = NS.STATUS.INCOMPLETE
        end
    end
    local clock = os.clock()
    collectgarbage("collect")
    local before = collectgarbage("count")
    for _, qid in ipairs(log) do
        NS.Tracker.Distance(st, qid, 1, fx, fy, FELWOOD)
    end
    local took = os.clock() - clock
    collectgarbage("collect")
    check("log distances quickly", took < 0.3, ("%.3f s, %.0f KB kept, %d zones set up"):format(took,
        collectgarbage("count") - before, RG.Built(1)))
    -- going through every zone of Kalimdor a minute apart keeps only those looked up in within RG.IDLE seconds (all
    -- of them took about 1.3 MB), and a zone let go is set up again when looked up in
    local realGetTime, clockNow = GetTime, 0
    function GetTime() return clockNow end
    local function Visit(rec)
        local found = false
        for i = 0, rec[5] - 1 do
            for j = 0, rec[4] - 1 do
                found = found or RG.At(1, (rec[2] + i) * 30 + 15, (rec[3] + j) * 30 + 15, rec[1]) ~= nil
            end
        end
        return found
    end
    for _, rec in ipairs(realRegions[1]) do
        clockNow = clockNow + 60
        RG.SetPlayer(nil, nil, false)
        Visit(rec)
    end
    collectgarbage("collect")
    local all = collectgarbage("count") - before
    local kept = RG.Built(1)
    local fresh = math.floor(RG.IDLE / 60) + 1
    check("kalimdor's zones in little memory", all < 700 and kept == fresh, ("%.0f KB, %d zones"):format(all, kept))
    local felwoodWalk = RG.Yards(1, 5383, -768, 5376, -506, FELWOOD)
    check("zone set up again", felwoodWalk > Dist(5383, -768, 5376, -506) * 1.5 and RG.Built(1) == fresh + 1,
        felwoodWalk)
    -- a quest log across many zones looks them all up on every refresh: none is let go and set up again, so walking
    -- on makes no more garbage than keeping every zone would
    local wide, zonesSeen = {}, {}
    for qid, q in pairs(NS.Data.quests) do
        local z, poi = q[NS.Q.ZONES] and q[NS.Q.ZONES][1], q[NS.Q.POI]
        if z and not zonesSeen[z] and #wide < 25 and poi and poi[1] and poi[1][2] == 1 then
            zonesSeen[z] = true
            wide[#wide + 1] = qid
            st.log[qid] = NS.STATUS.INCOMPLETE
        end
    end
    local function Refreshes()
        RG.Reset()
        NS.Passes.Reset()
        for _, qid in ipairs(wide) do NS.Tracker.Distance(st, qid, 1, 5000, -800, FELWOOD) end
        collectgarbage("collect")
        collectgarbage("stop")
        local start = collectgarbage("count")
        for step = 1, 5 do
            clockNow = clockNow + 1
            RG.SetPlayer(nil, nil, false)
            for _, qid in ipairs(wide) do NS.Tracker.Distance(st, qid, 1, 5000 + step * 20, -800, FELWOOD) end
        end
        local made = collectgarbage("count") - start
        collectgarbage("restart")
        return made
    end
    local idle = RG.IDLE
    Refreshes()
    RG.IDLE = 1e9
    local keepingAll = Refreshes()
    RG.IDLE = idle
    local withRelease = Refreshes()
    check("wide log keeps its zones", withRelease < keepingAll + 20,
        ("%.0f KB against %.0f KB, %d zones set up"):format(withRelease, keepingAll, RG.Built(1)))
    for _, qid in ipairs(wide) do st.log[qid] = nil end
    GetTime = realGetTime
    RG.SetPlayer(nil, nil, false)
end

-- In Gadgetzan a walk to the anvil planned 55 yards southeast of where the player ends up goes around a building;
-- walked from there, the arrow must not keep that old way (it said 125 yards to an anvil 61 yards off, aiming south
-- past the building): the walk is searched again every W.RESEARCH_YARDS walked
do
    local realGetTime, clockNow = GetTime, 0
    function GetTime() return clockNow end
    local W = NS.Walk
    local px, py, ax, ay = -7179, -3823, -7197, -3764
    local sx, sy = px - 40, py - 40
    W.Reset()
    local yards
    for s = 0, 1, 0.02 do
        clockNow = clockNow + 0.25
        local x, y = sx + (px - sx) * s, sy + (py - sy) * s
        RG.SetPlayer(x, y, false)
        yards = select(3, W.Ahead(1, x, y, ax, ay, 440))
    end
    check("walk searched again on the way", yards and yards < 70, yards)
    GetTime = realGetTime
    RG.SetPlayer(nil, nil, false)
end
