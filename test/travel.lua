-- Flight paths: the flight map's known nodes are learned by name and faction, the planner flies only when that
-- beats riding and only between known nodes, and a focused quest's plan puts the flight first, dropping it once in
-- the air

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
-- Silvermoon (map 530) is on the Eastern Kingdoms flight map and The Exodar on Kalimdor's, not Outland's
check("quel'thalas and the isles", TR.FlightMap(82) == 0 and TR.FlightMap(94) == 1 and TR.FlightMap(99) == 530)

-- From Stormwind's flight master to Sentinel Hill's at level 1, flying wins; a short trip, or nothing known, rides
local sw, sh = nodes[STORMWIND], nodes[SENTINEL_HILL]
local function Opts(side, speed, knownSet)
    return { flights = true, side = side, speed = speed, known = knownSet }
end
local plan = TR.Plan(0, sw[2], sw[3], 0, sh[2], sh[3], Opts(2, TR.RideSpeed(1), known))
check("fly to westfall", plan and plan.kind == "flight" and plan.from == STORMWIND and plan.to == SENTINEL_HILL,
    plan and plan.to)
check("ride short trip", TR.Plan(0, sw[2], sw[3], 0, sw[2] + 200, sw[3], Opts(2, TR.RideSpeed(1), known)) == nil)
check("nothing known", TR.Plan(0, sw[2], sw[3], 0, sh[2], sh[3], Opts(2, 7, {})) == nil)
-- The Horde can't use Alliance nodes, and with flights off none are used
check("wrong side", TR.Plan(0, sw[2], sw[3], 0, sh[2], sh[3], Opts(1, 7, known)) == nil)
local off = Opts(2, 7, known)
off.flights = false
check("flights off", TR.Plan(0, sw[2], sw[3], 0, sh[2], sh[3], off) == nil)
-- Another continent can't be reached by riding or flying, only by a ship or a portal: from Stormwind to Mulgore it's
-- a boat over to Kalimdor, and with none known nothing
local crossings = NS.Data.crossings
local ship = TR.Plan(0, sw[2], sw[3], 1, -1197, 26, Opts(2, 7, known))
local shipC = ship and ship.kind == "crossing" and crossings[ship.crossing]
check("other continent by ship", shipC and shipC[1] == "boat" and shipC[TR.C_MAP] == 0 and shipC[TR.C_TO_MAP] == 1,
    shipC and TR.CrossingLabel(shipC))
NS.Data.crossings = {}
check("other continent", TR.Plan(0, sw[2], sw[3], 1, -1197, 26, Opts(2, 7, known)) == nil)
NS.Data.crossings = crossings
-- The Horde in Orgrimmar takes the zeppelin to Undercity for Tirisfal, never an Alliance boat; the Alliance at
-- Valgarde takes two boats to Theramore, by way of Menethil Harbor
local zep = TR.Plan(1, 1500, -4400, 0, 2000, 300, Opts(1, 14, {}))
local zepC = zep and crossings[zep.crossing]
check("zeppelin to undercity", zepC and TR.CrossingLabel(zepC) == "Take the Zeppelin to Undercity"
    and zepC[TR.C_FROM] == "Orgrimmar", zepC and TR.CrossingLabel(zepC))
local hop = TR.Plan(571, 584, -5119, 1, -3800, -4500, Opts(2, 14, {}))
local hopC = hop and crossings[hop.crossing]
check("two boats", hopC and TR.CrossingLabel(hopC) == "Take the Boat to Menethil Harbor"
    and TR.CrossingLabel(hop.land) == "Take the Boat to Theramore Isle",
    hopC and TR.CrossingLabel(hopC) .. " then " .. TR.CrossingLabel(hop.land))
local horde = TR.Plan(0, sw[2], sw[3], 1, -1197, 26, Opts(1, 7, {}))
check("no alliance boat for the horde", not horde or crossings[horde.crossing][2] ~= 2)

-- A server's instant flights leave a flight just its overhead
check("timed flight", plan.seconds > TR.FLIGHT_OVERHEAD + 30, plan.seconds)
TR.AddFlightTime(function() return 0 end)
local instant = TR.Plan(0, sw[2], sw[3], 0, sh[2], sh[3], Opts(2, 14, known))
check("instant flight", instant and instant.kind == "flight" and instant.seconds == TR.FLIGHT_OVERHEAD,
    instant and instant.seconds)
table.remove(TR.flightTimeHooks)

-- A server's teleport beats riding and flying when it lands closer, and reaches another continent
local cast = 0
local function Warps(map, x, y)
    return map == 1 and { { key = "warp36", label = "Warp to Thunder Bluff", seconds = 12, map = 1, x = x, y = y,
        cast = function() cast = cast + 1 end, hint = "Click to Warp" } } or nil
end
TR.AddTeleports(Warps)
local warp = TR.Plan(0, sw[2], sw[3], 1, -1197, 26, Opts(2, 7, known))
check("teleport across", warp and warp.kind == "teleport" and warp.teleport.key == "warp36" and warp.seconds == 12,
    warp and warp.seconds)
check("teleports listed", #TR.Teleports(1, 0, 0) == 1 and #TR.Teleports(0, 0, 0) == 0)
table.remove(TR.teleportHooks)
-- A warp landing by a flight master counts the flight on from there: from Kalimdor to Sentinel Hill, a warp to
-- Stormwind's flight master is priced with the flight to Westfall (instant here), not the ride
TR.AddTeleports(function(map)
    return map == 0 and { { key = "warpSW", label = "Warp to Stormwind", seconds = 12, map = 0, x = sw[2] + 5,
        y = sw[3], cast = function() end } } or nil
end)
TR.AddFlightTime(function() return 0 end)
local rideOn = NS.Route.Distance(sw[2], sw[3], sh[2], sh[3]) * TR.RIDE_DETOUR / 7
local markWarp = TR.Plan(1, -1197, 26, 0, sh[2], sh[3], Opts(2, 7, known))
check("warp then fly", markWarp and markWarp.teleport.key == "warpSW" and markWarp.seconds < 12 + rideOn / 2,
    markWarp and (markWarp.seconds .. " vs ride " .. (12 + rideOn)))
table.remove(TR.flightTimeHooks)
table.remove(TR.teleportHooks)
-- The quickest of several warps wins, not the first listed that beats riding: a warp landing 10 seconds' ride
-- farther away loses though it's listed first (Moonglade before Orgrimmar)
local nearX = sh[2] + 50
TR.AddTeleports(function(map)
    return map == 0 and {
        { key = "warpFar", label = "Warp Far", seconds = 12, map = 0, x = nearX + 10 * 7 / TR.RIDE_DETOUR, y = sh[3] },
        { key = "warpNear", label = "Warp Near", seconds = 12, map = 0, x = nearX, y = sh[3] },
    } or nil
end)
local quickest = TR.Plan(1, -1197, 26, 0, sh[2], sh[3], Opts(2, 7, {}))
check("quickest warp", quickest and quickest.teleport.key == "warpNear", quickest and quickest.teleport.key)
table.remove(TR.teleportHooks)
-- A Horde rider at Marshal's Refuge bound for Thunder Bluff flies from there, not from Freewind Post 1.5k yards
-- away across Un'Goro's walls, even though that line plus Freewind's direct flight looks quicker
local horde = {}
for _, id in ipairs({ 58, 30, 61, 69, 38, 77, 40, 42, 22, 23, 179, 48, 166, 25, 29, 72, 53, 79, 55, 80, 44 }) do
    horde[id] = true
end
local refuge, bluff = nodes[79], nodes[22]
local ungoro = TR.Plan(1, refuge[2] + 20, refuge[3] + 20, 1, bluff[2], bluff[3], Opts(1, TR.RideSpeed(80), horde))
check("fly from where you stand", ungoro and ungoro.from == 79 and ungoro.to == 22, ungoro and ungoro.from)

-- From Stormwind the Defias camps are quicker to ride to; from Ironforge's flight master, focusing The People's
-- Militia in Westfall starts its plan with the flight to Sentinel Hill (by way of Stormwind, as the game flies)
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
NS.Tracker.focus = 12
NS.Fire("QGPS_FOCUS_CHANGED")
NS.RouteView.Target(st, ironforge[2], ironforge[3], 0, KEY)
local plan = NS.RouteView.ShownPlan()
local first = plan and plan.route[1]
check("flight first", first and first.kind == "travel" and first.label == "Fly to Sentinel Hill"
    and first.place == "Ironforge", first and first.label)
check("arrow at flight master", RT.NextOf(plan) == first)
-- Opening the flight map rings Sentinel Hill's button, the flight the route takes; closing it takes the ring away
TaxiFrame = CreateFrame()
local taxiNames = { "Ironforge, Dun Morogh", "Stormwind, Elwynn", "Sentinel Hill, Westfall" }
for i in ipairs(taxiNames) do
    local b = CreateFrame()
    b.level = 3
    b.GetFrameLevel = function(self) return self.level end
    b.SetFrameLevel = function(self, l) self.level = l end
    _G["TaxiButton" .. i] = b
end
function NumTaxiNodes() return #taxiNames end
function TaxiNodeName(i) return taxiNames[i] end
function TaxiNodeGetType() return "REACHABLE" end
NS.Fire("TAXIMAP_OPENED")
local mark = TR.taxiMark
check("flight map ring", mark and mark.shown and TR.MarkTaxi() == TaxiButton3, mark and tostring(mark.shown))
-- The ring sits behind the button: the button is raised above the ring's level
local ringLevel
mark.SetFrameLevel = function(_, l) ringLevel = l end
TR.MarkTaxi()
check("ring behind button", ringLevel and TaxiButton3.level > ringLevel, ringLevel)
NS.Fire("TAXIMAP_CLOSED")
check("ring gone", not mark.shown)
-- The other faction's node of the same name is listed too, as unknown, and the game draws no button for it (both
-- sides' Moonglade): the ring passes it over for the node the character knows, rather than sitting on that
-- undrawn button in the corner
local twin = CreateFrame()
twin.level = 3
twin.GetFrameLevel = function(self) return self.level end
twin.SetFrameLevel = function(self, l) self.level = l end
TaxiButton4 = twin
local listed = { "Ironforge, Dun Morogh", "Sentinel Hill, Westfall", "Stormwind, Elwynn", "Sentinel Hill, Westfall" }
local types = { "REACHABLE", "NONE", "REACHABLE", "REACHABLE" }
local realNum, realName, realType = NumTaxiNodes, TaxiNodeName, TaxiNodeGetType
function NumTaxiNodes() return #listed end
function TaxiNodeName(i) return listed[i] end
function TaxiNodeGetType(i) return types[i] end
NS.Fire("TAXIMAP_OPENED")
check("other side's twin passed over", TR.MarkTaxi() == TaxiButton4)
NS.Fire("TAXIMAP_CLOSED")
NumTaxiNodes, TaxiNodeName, TaxiNodeGetType = realNum, realName, realType
-- Once in the air the flight is done and drops out when the plan is made again
function UnitOnTaxi() return 1 end
check("done in the air", RT.IsDone(first, st))
RT.Replan(plan, false)
check("dropped in the air", plan.route[1] and plan.route[1].kind ~= "travel")
function UnitOnTaxi() return nil end
-- With Use Flight Paths off, the plan rides, through the passes between zones (Dun Morogh's first)
NS.db.route.flights = false
RT.Replan(plan, true)
local ride = plan.route[1]
check("option off", ride and (ride.kind ~= "travel" or ride.toZone ~= nil) and not (ride.label or ""):find("^Fly"),
    ride and ride.label)
NS.db.route.flights = true
-- Skipping the flight rides instead
local skipPlan = RT.NewPlan(12)
RT.Replan(skipPlan, true)
RT.Skip(skipPlan)
check("skip flight", skipPlan.route[1] and skipPlan.route[1].kind ~= "travel")
NS.Tracker.focus = nil
NS.Fire("QGPS_FOCUS_CHANGED")

-- With the teleport to Kalimdor, a focused Durotar quest's plan from Dun Morogh starts with the teleport, cast where
-- the player stands, then the quest's stops in Durotar, ordered from where it lands
TR.AddTeleports(Warps)
st.log[790] = S.INCOMPLETE
st.readAt = 401
local warpPlan = RT.NewPlan(790)
RT.Replan(warpPlan, true)
local tp, after = warpPlan.route[1], warpPlan.route[2]
check("teleport first", tp and tp.kind == "travel" and tp.key == "warp36" and tp.cast ~= nil
    and tp.label == "Warp to Thunder Bluff", tp and tp.key)
check("stops after landing", after and after.qid == 790 and warpPlan.area[1] == 1, after and after.label)
tp.cast()
check("cast", cast == 1)
table.remove(TR.teleportHooks)

-- A teleport within the zone (a warp landing across it) has to save 10 seconds over riding: 600 yards
-- at a 100% mount is worth a 12-second cast, 200 yards isn't
local here = 0
local function HereWarp(map, x, y)
    return map == here and { { key = "warpHere", label = "Warp to Dun Morogh", seconds = 12, map = map, x = x, y = y,
        cast = function() cast = cast + 1 end, hint = "Click to Warp" } } or nil
end
TR.AddTeleports(HereWarp)
local px, py = ironforge[2], ironforge[3]
local opts = Opts(2, 14, {})
check("warp across the zone", TR.Plan(0, px, py, 0, px + 600, py, opts) ~= nil)
check("ride a short way", TR.Plan(0, px, py, 0, px + 200, py, opts) == nil)
-- A teleport that takes 50 seconds against about 56 seconds of riding saves too little to stop and cast, unless it
-- says it needs no saving (a dungeon queue, started from anywhere)
local slow = { { key = "slow", label = "Slow Way", seconds = 50, map = 0, x = px + 600, y = py, cast = function() end } }
local function Slow() return slow end
TR.AddTeleports(Slow)
here = -1
check("slow teleport rides", (TR.Plan(0, px, py, 0, px + 600, py, opts) or {}).teleport ~= slow[1])
slow[1].saving = 0
local quick = TR.Plan(0, px, py, 0, px + 600, py, opts)
check("no saving needed", quick and quick.teleport == slow[1], quick and quick.teleport and quick.teleport.key)
table.remove(TR.teleportHooks)
here = 0

-- A zone route warps to its first stop when that's far enough, and plans again from scratch once the warp is cast
-- and has had time to land, though no stop was done
st.log, st.readAt = {}, 402
NS.db.route.completionist = true
RT.Start(nil)
-- From Ironforge the zone's first stop is out in Dun Morogh, far enough to warp to: the warp comes first and lands
-- on that stop
local warpStop, firstStop = RT.route[1], RT.route[2]
check("zone route warps", warpStop and warpStop.key == "warpHere" and warpStop.cast ~= nil and firstStop
    and warpStop.landX == firstStop.x and NS.Route.Distance(px, py, firstStop.x, firstStop.y) > 400,
    warpStop and warpStop.key)
-- The warp is cast where the player stands, so the world map leaves it out: the stop it lands on is ring 1, the
-- large gold next one
WorldMapFrame = WorldMapFrame or CreateFrame()
WorldMapButton = WorldMapButton or CreateFrame()
WorldMapButton.GetWidth = function() return 1002 end
WorldMapButton.GetHeight = function() return 668 end
function GetCurrentMapDungeonLevel() return 0 end
WorldMapFrame:Show()
NS.RouteView.DrawMap()
local firstRing
for _, p in ipairs(NS.RouteView.mapStops.rings) do
    if p.shown and not firstRing then firstRing = p end
end
check("warp not on map", firstRing and firstRing.stops[1] == firstStop and firstRing.state == "next"
    and firstRing.num:GetText():find("^1%+?$") ~= nil, firstRing and firstRing.num:GetText())
-- As the player moves, only the way to the first stop is checked: while the warp is still it, the route stays as
-- it is and no plan is made (a whole plan takes a noticeable moment, and this runs every 100 yards)
local builds, realBuild = 0, RT.Build
RT.Build = function(...) builds = builds + 1 return realBuild(...) end
check("warp kept while still best", RT.CheckWay() == false and RT.route[1] == warpStop and builds == 0, builds)
-- Once the warp is no longer the way there (taken, or the player went another way, as riding from Valormok rather
-- than taking a flight planned from Ashenvale), the route is planned again and it drops, with no stop done
table.remove(TR.teleportHooks)
check("stale travel dropped", RT.CheckWay() == true and builds == 1 and RT.route[1] and RT.route[1].kind ~= "travel",
    RT.route[1] and RT.route[1].kind)
RT.Build = realBuild
RT.Stop()

-- A trip once started keeps the stop it was for: landing in another zone and planning anew from there still leads to
-- it (a warp to Orgrimmar for a flight to Camp Mojache, then a Dire Maul stop nearer the landing and its queue). In
-- the stop's own zone the trip is over, and the stops beside the landing go first (Camp Mojache's turn-ins).
RT.Start(nil)
local function FirstTodo()
    for _, s in ipairs(RT.route) do
        if s.kind ~= "travel" then return s end
    end
end
local bound = FirstTodo()
local other
for _, s in ipairs(RT.route) do
    if s.kind ~= "travel" and not other and NS.Route.Distance(s.x, s.y, bound.x, bound.y) > 400 then other = s end
end
RT.CommitTrip(RT)
local lochKey
for id, area in pairs(NS.Data.maps) do
    if area[8] == "Loch Modan" then lochKey = id + 1 end
end
RT.reorder = true
RT.Replan(RT, true, other.x, other.y, dunMorogh[1], lochKey)
check("trip kept", FirstTodo().key == bound.key and RT.tripKey == bound.key, FirstTodo().label)
zx, zy = NS.Spawns.ToZone(dunMorogh, other.x, other.y)
RT.reorder = true
RT.Update(true)
local near = FirstTodo()
check("trip ends in its zone", near.key ~= bound.key and RT.tripKey == nil, near.label)
-- Planned again from far off with the same stops, the order stays; Plan Again orders anew from there, the nearest
-- first
zx, zy = NS.Spawns.ToZone(dunMorogh, ironforge[2], ironforge[3])
RT.Update(true)
check("forced plan keeps the order", FirstTodo().key == near.key, FirstTodo().label)
RT.PlanAgain()
check("plan again, nearest first", FirstTodo().key ~= near.key and not RT.reorder, FirstTodo().label)
-- A stop skipped (or done) leaves the rest in the order they had
local order = {}
for _, s in ipairs(RT.route) do
    if s.kind ~= "travel" then order[#order + 1] = s.key end
end
RT.skipped[order[1]] = true
RT.Update(true)
-- (a skipped pickup takes its quest's other stops with it; the stops left keep their places)
local kept = {}
for _, s in ipairs(RT.route) do
    if s.kind ~= "travel" then kept[#kept + 1] = s.key end
end
local same, n = true, 0
for i = 2, #order do
    if n < #kept and order[i] == kept[n + 1] then n = n + 1 end
end
same = n == #kept and #kept > 0 and #kept < #order
check("done stop leaves the order", same, n .. " of " .. #kept)
zx, zy = NS.Spawns.ToZone(dunMorogh, ironforge[2], ironforge[3])
RT.Stop()

-- The arrow follows the focus's plan: from Ironforge's flight master, focusing The People's Militia points it at the
-- flight to Sentinel Hill, with no route running
local RV = NS.RouteView
local ifx, ify = ironforge[2], ironforge[3]
st.log, st.entries, st.readAt = { [12] = S.INCOMPLETE }, {}, 403
-- the flights the route took above are forgotten (the mock's clock never moves on)
RT.ForgetFlights()
NS.Tracker.focus = 12
NS.Fire("QGPS_FOCUS_CHANGED")
local ft = RV.Target(st, ifx, ify, 0)
check("focus flies", ft and ft.stop and ft.title == "Fly to Sentinel Hill" and ft.place == "Ironforge",
    ft and ft.title)
-- ...and the flight map rings Sentinel Hill for it, as it does for a route
check("focus flight ringed", TR.NextFlight() == SENTINEL_HILL and TR.MarkTaxi() == TaxiButton3)
-- The world map of the player's own zone, Dun Morogh, shows the flight master's stop though the quest is in Westfall
WorldMapFrame:Show()
NS.RouteView.DrawMap()
local flightRing
for _, p in ipairs(NS.RouteView.mapStops.rings) do
    if p.shown and p.stops[1].kind == "travel" then flightRing = p end
end
check("flight on own zone map", flightRing ~= nil and flightRing.state == "next")
-- The Eastern Kingdoms' map shows the whole way: the flight out of Dun Morogh and the quest's stops in Westfall
local function ShownRings()
    local n, kinds = 0, {}
    for _, p in ipairs(NS.RouteView.mapStops.rings) do
        if p.shown then
            n = n + 1
            kinds[p.stops[1].kind] = true
        end
    end
    return n, kinds
end
function GetCurrentMapAreaID() return 15 end
NS.RouteView.DrawMap()
local continentRings, continentKinds = ShownRings()
check("whole way on continent map", continentRings >= 2 and continentKinds.travel and continentKinds.objective,
    continentRings)
-- ...and Azeroth's world map, with the continent placed on it as the markers are
function GetCurrentMapAreaID() return 0 end
function GetCurrentMapContinent() return 0 end
function GetMapInfo() return nil end
NS.RouteView.DrawMap()
local worldRings = ShownRings()
check("whole way on world map", worldRings >= 2, worldRings)
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapContinent() return 2 end
function GetMapInfo() return "DunMorogh" end
-- Once in the air the flight drops out and the arrow leads to the quest itself
function UnitOnTaxi() return 1 end
NS.Fire("PLAYER_CONTROL_LOST")
ft = RV.Target(st, ifx, ify, 0)
check("focus in the air", ft and not (ft.stop and ft.stop.kind == "travel"), ft and ft.title)
function UnitOnTaxi() return nil end
-- Landing with the position still where the flight left from (the world map open on another map keeps the last one
-- read on the player's own zone): the flight just taken isn't offered again, so the arrow doesn't lead back to the
-- flight master
NS.Fire("PLAYER_CONTROL_GAINED")
ft = RV.Target(st, ifx, ify, 0)
check("landed: no flight back", ft and not (ft.stop and ft.stop.kind == "travel"), ft and ft.title)
-- An instant flight (a server's instant flights) never shows the player on a taxi: picking it on the flight map
-- takes it, so it's done and not offered again, from where it left or where it landed
RT.ForgetFlights()
NS.Fire("QGPS_FOCUS_CHANGED")
RV.TravelChanged()
ft = RV.Target(st, ifx + 1, ify, 0)
local offered = ft and ft.title
RT.TookFlight()
ft = RV.Target(st, ifx, ify, 0)
local fromOrigin = ft and not (ft.stop and ft.stop.kind == "travel")
local sentinel = TR.ShortName and NS.Data.taxiNodes[SENTINEL_HILL]
RV.TravelChanged()
ft = RV.Target(st, sentinel[2], sentinel[3], 0)
check("instant flight taken", offered == "Fly to Sentinel Hill" and fromOrigin
    and ft and not (ft.stop and ft.stop.kind == "travel"), offered)
-- Once the player is seen away from where it left (at Sentinel Hill), back there the same flight is the way again,
-- inside the five minutes (to Valormok for one delivery, back to Orgrimmar for the next, Valormok again)
RT.ForgetLeftFlights(sentinel[1], sentinel[2], sentinel[3])
RV.TravelChanged()
ft = RV.Target(st, ifx, ify, 0)
check("flight again after leaving", ft and ft.title == "Fly to Sentinel Hill", ft and ft.title)
RT.ForgetFlights()
-- A quest on another continent is reached by a warp, clicked from the arrow
TR.AddTeleports(Warps)
st.log[790] = S.INCOMPLETE
NS.Tracker.focus = 790
NS.Fire("QGPS_FOCUS_CHANGED")
ft = RV.Target(st, ifx, ify, 0)
check("focus warps", ft and ft.stop and ft.title == "Warp to Thunder Bluff" and ft.stop.cast ~= nil, ft and ft.title)
-- It isn't worked out again on every look, only once the player has moved on (here, landed 100+ yards away)
local plans = 0
local realFocusPlan = RV.FocusPlan
RV.FocusPlan = function(...) plans = plans + 1 return realFocusPlan(...) end
RV.Target(st, ifx + 5, ify, 0)
check("not planned on every look", plans == 0, plans)
table.remove(TR.teleportHooks)
RV.Target(st, ifx + 500, ify, 0)
check("planned again after moving", plans == 1, plans)
RV.FocusPlan = realFocusPlan
-- Unfocused, the arrow has nothing to travel to
NS.Tracker.focus = nil
NS.Fire("QGPS_FOCUS_CHANGED")
check("unfocused", RV.Target(st, ifx, ify, 0) == nil)
-- With nothing its plan can place, a focused quest's arrow points down at the player within 40 yards of an
-- objective spawn, and at the spawn from further off; never for a turn-in, which is one NPC
local realPoints = NS.Tracker.Points
NS.Tracker.Points = function() return { ifx + 30, ify } end
RV.FocusPlan = function() return nil end
st.log[12] = S.INCOMPLETE
NS.Tracker.focus = 12
NS.Fire("QGPS_FOCUS_CHANGED")
check("focus in the area", RV.Target(st, ifx, ify, 0).here == true)
check("focus outside the area", RV.Target(st, ifx - 30, ify, 0).here == false)
st.log[12] = S.COMPLETE
check("focus turn-in points", RV.Target(st, ifx, ify, 0).here == false)
st.log[12] = S.INCOMPLETE
NS.Tracker.Points, RV.FocusPlan, NS.Tracker.focus = realPoints, realFocusPlan, nil
NS.Fire("QGPS_FOCUS_CHANGED")

-- A server module's warp into the arrow's zone is offered beside the arrow, even while the arrow leads to a
-- flight: focusing The People's Militia from Ironforge, the arrow flies and the shortcut warps to Westfall
local WESTFALL
for id, area in pairs(NS.Data.maps) do
    if area[8] == "Westfall" then WESTFALL = id + 1 end
end
TR.AddShortcuts(function(zoneKey)
    return zoneKey == WESTFALL and { key = "warp22", label = "Warp to Westfall", cast = function() end } or nil
end)
st.log = { [12] = S.INCOMPLETE }
NS.Tracker.focus = 12
NS.Fire("QGPS_FOCUS_CHANGED")
local flyTarget = RV.Target(st, ifx, ify, 0, KEY)
check("shortcut beside flight", flyTarget.title == "Fly to Sentinel Hill" and RV.Shortcut()
    and RV.Shortcut().label == "Warp to Westfall", flyTarget.title)
-- When the arrow's own way is a teleport to click (a quicker warp landing in another zone), the button doesn't
-- offer a different one beside it
local warpPlan = RT.NewPlan(12)
warpPlan.route = { { key = "warp7", kind = "travel", label = "Warp to Elwynn Forest", x = ifx, y = ify,
    radius = math.huge, cast = function() end } }
RV.FocusPlan = function() return warpPlan end
RV.TravelChanged()
RV.Target(st, ifx, ify, 0, KEY)
check("no shortcut beside a warp", RV.Shortcut() == nil)
RV.FocusPlan = realFocusPlan
RV.TravelChanged()
RV.Target(st, ifx, ify, 0, KEY)
-- In Westfall itself there's no shortcut, and none once unfocused
check("no shortcut in its own zone", RV.ShortcutFor(st, ifx, ify, 0, WESTFALL) == nil)
-- The warp follows the zone the shown plan leads to: a plan already in the player's zone (a route's tail going on
-- to Azshara from an Undercity route) offers none
local realShown = RV.ShownPlan
local herePlan = RT.NewPlan(12)
herePlan.mapKey = KEY
RV.ShownPlan = function() return herePlan end
check("no shortcut when the plan is here", RV.ShortcutFor(st, ifx, ify, 0, KEY) == nil)
herePlan.mapKey = WESTFALL
check("shortcut to the plan's zone", (RV.ShortcutFor(st, ifx, ify, 0, KEY) or {}).label == "Warp to Westfall")
RV.ShownPlan = realShown
NS.Tracker.focus = nil
NS.Fire("QGPS_FOCUS_CHANGED")
RV.Target(st, ifx, ify, 0, KEY)
check("no shortcut unfocused", RV.Shortcut() == nil)
table.remove(TR.shortcutHooks)

-- Riding into another zone is reckoned longer than riding within one: from Waterspring Field (61.9, 35.6) in
-- Tanaris, with its Un'Goro Soil done, Bungle in the Jungle's Gorishi Scent Gland comes from southern Un'Goro's
-- hive, across the crater wall. Straight over the wall riding looks a few seconds quicker; going around it, a Horde
-- rider with instant flights flies from Gadgetzan to Marshal's Refuge
local TANARIS_KEY, UNGORO_KEY = 162, 202
local wfx, wfy = NS.Position.ToWorld(NS.Spawns.MapArea(TANARIS_KEY), 0.619, 0.356)
st.log, st.readAt = { [4496] = S.INCOMPLETE }, 404
st.objectives = { [4496] = { { text = "Gorishi Scent Gland: 0/1", type = "item", done = false },
    { text = "Un'Goro Soil: 25/25", type = "item", done = true } } }
local hiveZone, _, gx, gy = RT.QuestZone(st, 4496, 1, wfx, wfy)
check("hive in un'goro", hiveZone == UNGORO_KEY, hiveZone)
TR.AddFlightTime(function() return 0 end)
local within = Opts(1, TR.RideSpeed(80), horde)
check("straight line rides", TR.Plan(1, wfx, wfy, 1, gx, gy, within) == nil)
local across = Opts(1, TR.RideSpeed(80), horde)
across.across = true
local crater = TR.Plan(1, wfx, wfy, 1, gx, gy, across)
check("across the crater flies", crater and crater.kind == "flight" and crater.from == 40 and crater.to == 79,
    crater and crater.to)
table.remove(TR.flightTimeHooks)

-- Standing where Un'Goro's warp lands, with the target across the border in Tanaris (the Gaping Chasm's egg
-- mounds): riding on from the landing is reckoned across zones too, so the warp never looks quicker than riding
-- from where it puts you. A hasted 6-second cast, short enough that reckoning the landing within the zone made it
-- look 30 seconds quicker.
local landX, landY, eggX, eggY = -7497, -1700, -7935, -2780
TR.AddTeleports(function()
    return { { key = "warp30", label = "Warp to Un'Goro Crater", seconds = 6, map = 1, x = landX, y = landY,
        cast = function() end } }
end)
local onLanding = { speed = TR.RideSpeed(80), across = true, zone = 440, known = {} }
check("no warp to where you stand", TR.Plan(1, landX, landY, 1, eggX, eggY, onLanding) == nil)
-- From Marshal's Refuge, far from the landing, the warp still saves the trip
check("warp from afar", (TR.Plan(1, -6100, -1100, 1, eggX, eggY, onLanding) or {}).kind == "teleport")
table.remove(TR.teleportHooks)

-- In Everlook with the Winterspring warp landing there, a stop across the zone never says to warp: not when the
-- way there is reckoned as into another zone (cross-zone riding made the warp look minutes quicker), and not
-- through the zone's own key either
do
    TR.AddTeleports(function()
        return { { key = "warpEverlook", label = "Warp to Winterspring", seconds = 12, map = 1, x = 6723, y = -4655 } }
    end)
    local wsKey
    for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
    local across = TR.Plan(1, 6725, -4655, 1, 5019, -4564, { speed = TR.RideSpeed(80), across = true, zone = 618,
        fromZone = 618, known = {} })
    check("no warp landing where you stand", across == nil, across and across.kind)
    local stop = RT.TravelStop(NS.Player.state, 1, 6725, -4655, 1, 5019, -4564, true, wsKey, wsKey, { skipped = {} })
    check("same zone isn't across", stop == nil, stop and stop.label)
    table.remove(TR.teleportHooks)
end

-- Far south in Winterspring with Frostsaber Rock to reach, the Moonglade warp isn't the way: from Nighthaven the
-- ride goes out through the passes, not straight over the mountains (it was priced as a walk inside Winterspring)
do
    TR.AddTeleports(function()
        return { { key = "warpMoonglade", label = "Warp to Moonglade", seconds = 12, map = 1, x = 7646, y = -2225 } }
    end)
    local yards = NS.Regions.Yards(1, 5500, -4600, 8073, -3817, 618)
    local plan = TR.Plan(1, 5500, -4600, 1, 8073, -3817, { speed = TR.RideSpeed(80), zone = 618, fromZone = 618,
        known = {}, rideYards = yards })
    check("no warp out of the zone and back", plan == nil, plan and plan.teleport.label)
    table.remove(TR.teleportHooks)
end

-- A warp back to where the last one was cast is planned like any other when it's the quickest way: there's no guard
-- against it (one kept Warp to Undercity from a player bringing Un'Goro Slime Samples back, through the Swamp of
-- Sorrows instead); the loops it guarded against came from mispriced landings, priced right since
do
    TR.AddTeleports(function()
        return { { key = "warpBack", label = "Warp Back", seconds = 5, map = 1, x = 6723, y = -4655 } }
    end)
    local plan = TR.Plan(1, 1675, -4317, 1, 6700, -4600, { speed = TR.RideSpeed(80), known = {} })
    check("warp back planned", plan and plan.kind == "teleport" and plan.teleport.key == "warpBack",
        plan and plan.kind)
    table.remove(TR.teleportHooks)
end

-- Bound for Overmaster Pyron in Searing Gorge with instant flights, the warp to Undercity (landing beside the bat
-- handler, a floor under the ruins) beats the one to Swamp of Sorrows (260 yards from Stonard's flight master): the
-- landing is measured straight to the flight master, not walked down from the ruins above it
do
    TR.AddTeleports(function(map)
        return map == 0 and {
            { key = "warpSwamp", label = "Warp to Swamp of Sorrows", seconds = 12, map = 0, x = -10334, y = -3510 },
            { key = "warpUndercity", label = "Warp to Undercity", seconds = 12, map = 0, x = 1584, y = 240 },
        } or nil
    end)
    TR.AddFlightTime(function() return 0 end)
    local hordeEK = {}
    for _, id in ipairs({ 10, 11, 13, 17, 18, 20, 21, 56, 68, 70, 75, 76 }) do
        hordeEK[id] = true
    end
    local plan = TR.Plan(1, -1279, 126, 0, -7231, -881, { flights = true, side = 1, speed = TR.RideSpeed(80),
        known = hordeEK, across = true, zone = 51, fromZone = 1638 })
    check("warp beside a flight master", plan and plan.teleport.key == "warpUndercity",
        plan and plan.teleport and plan.teleport.key)
    table.remove(TR.flightTimeHooks)
    table.remove(TR.teleportHooks)
end

-- /qgps debug travel prints lines whether or not there's a stop ahead
check("debug travel runs", #NS.Router.DebugTravel() > 0, table.concat(NS.Router.DebugTravel(), " | "))

-- In Everlook the walk graph reckoned the ride to Frostsaber Rock at 2061 yards, where the regions (which rides on
-- from warp landings and flight masters use) said 1589 from 17 yards away: a warp to Orgrimmar and an instant flight
-- back looked quicker. Travel is weighed over the regions alone, the player's ride included.
do
    TR.AddTeleports(function()
        return { { key = "warpOrg", label = "Warp to Orgrimmar", seconds = 5, map = 1, x = 1675, y = -4317 } }
    end)
    TR.AddFlightTime(function() return 0 end)
    local taxi, flights = NS.charDB.taxi, NS.db.route.flights
    NS.charDB.taxi, NS.db.route.flights = {}, true
    for id, n in pairs(NS.Data.taxiNodes) do
        if n[1] == 1 then NS.charDB.taxi[id] = true end
    end
    local wsKey
    for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
    local fromPlayer, side, level = NS.Walk.FromPlayer, TR.Side, NS.Player.state.level
    NS.Walk.FromPlayer = function() return 2061 end
    TR.Side = function() return 1 end
    NS.Player.state.level = 80
    NS.Regions.SetPlayer(6724, -4672, false)
    local log = {}
    local stop = RT.TravelStop(NS.Player.state, 1, 6724, -4672, 1, 8072, -3833, false, wsKey, wsKey, { skipped = {} },
        log)
    check("no warp out and flight back", stop == nil, table.concat(log, " | "))
    check("walk graph still used outside travel", NS.Regions.Yards(1, 6724, -4672, 8072, -3833, 618) == 2061)
    NS.Walk.FromPlayer, TR.Side, NS.Player.state.level = fromPlayer, side, level
    NS.charDB.taxi, NS.db.route.flights = taxi, flights
    table.remove(TR.flightTimeHooks)
    table.remove(TR.teleportHooks)
end

-- A ship's or portal's stop is done once the player is on the other side: the zeppelin to Undercity once on the
-- Eastern Kingdoms, the Blasted Lands portal from Stormwind (the same continent) once beside where it lands
do
    local position = NS.Position.Player
    local zeppelin = { kind = "travel", fromMap = 1, toMap = 0, toX = 2062, toY = 293 }
    local portal = { kind = "travel", fromMap = 0, toMap = 0, toX = -11708, toY = -3168 }
    NS.Position.Player = function() return 1318, -4658, 1, nil end
    local waiting = not NS.Router.IsDone(zeppelin, NS.Player.state)
    NS.Position.Player = function() return 2100, 400, 0, nil end
    local across = NS.Router.IsDone(zeppelin, NS.Player.state) and not NS.Router.IsDone(portal, NS.Player.state)
    NS.Position.Player = function() return -11690, -3160, 0, nil end
    local through = NS.Router.IsDone(portal, NS.Player.state)
    NS.Position.Player = position
    check("crossing done on the other side", waiting and across and through)
end

-- Planning a crossing again from the same spot reuses its flight searches: from Dalaran to Darkshore with every
-- flight path known, a plan leaves under 2 KB (it left 150 KB when each dock ran its own search)
do
    local all = {}
    for id in pairs(NS.Data.taxiNodes) do all[id] = true end
    local opts = { flights = true, side = 1, speed = 14, known = all }
    TR.Plan(571, 5940, 590, 1, 6402, 504, opts)
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 10 do TR.Plan(571, 5940, 590, 1, 6402, 504, opts) end
    local kb = (collectgarbage("count") - before) / 10
    collectgarbage("restart")
    check("crossing plan garbage", kb < 2, ("%.2f KB"):format(kb))
end

-- A ride shorter than any warp's cast and the time it must save prices no warp (each needs walk searches from its
-- landing; a focused quest replanned on every kill at its camp priced dozens), while /qgps debug travel still lists
-- them all
do
    TR.AddTeleports(function(map)
        return map == 0 and { { key = "warpSW", label = "Warp to Stormwind", seconds = 12, map = 0, x = sw[2] + 5,
            y = sw[3], cast = function() end } } or nil
    end)
    local priced, realPrice = 0, TR.PriceTeleport
    TR.PriceTeleport = function(...) priced = priced + 1 return realPrice(...) end
    local near = TR.Plan(0, sh[2], sh[3], 0, sh[2] + 30, sh[3], Opts(2, 7, known))
    local nearPriced = priced
    local log = {}
    local opts = Opts(2, 7, known)
    opts.log = log
    TR.Plan(0, sh[2], sh[3], 0, sh[2] + 30, sh[3], opts)
    TR.PriceTeleport = realPrice
    table.remove(TR.teleportHooks)
    check("short ride prices no warp", near == nil and nearPriced == 0 and priced == 1, nearPriced .. " " .. priced)
end

-- What a warp costs on from its landing is kept for the target: planning the same trip again from elsewhere (each
-- kill replans a focused quest) searches no walks, and learning a flight master prices it again
do
    TR.AddTeleports(function(map)
        return map == 0 and { { key = "warpSW", label = "Warp to Stormwind", seconds = 12, map = 0, x = sw[2] + 5,
            y = sw[3], cast = function() end } } or nil
    end)
    local yards, realGuess = 0, NS.Spawns.GuessZone
    NS.Spawns.GuessZone = function(...) yards = yards + 1 return realGuess(...) end
    local far = Opts(2, 7, known)
    local first = TR.Plan(0, sh[2] - 3000, sh[3], 0, sh[2], sh[3], far)
    local afterFirst = yards
    TR.Plan(0, sh[2] - 3010, sh[3], 0, sh[2], sh[3], Opts(2, 7, known))
    local again = yards - afterFirst
    TR.learned = TR.learned + 1
    local before = yards
    TR.Plan(0, sh[2] - 3010, sh[3], 0, sh[2], sh[3], Opts(2, 7, known))
    local relearned = yards - before
    NS.Spawns.GuessZone = realGuess
    table.remove(TR.teleportHooks)
    check("warp prices kept", afterFirst > 0 and again == 0 and relearned > 0,
        afterFirst .. " " .. again .. " " .. relearned .. " " .. tostring(first and first.kind))
end
