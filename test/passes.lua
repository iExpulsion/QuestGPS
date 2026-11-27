-- Zone passes: the way between two zones goes through the passes the build found in the navmesh (Felwood to
-- Winterspring through Timbermaw Hold), the arrow's travel stop is the first one, done once in the zone past it,
-- the travel planner times riding by the passes' way, and the search makes no garbage

NS.Fire("ADDON_LOADED", "QuestGPS")
local PS, RT, TR = NS.Passes, NS.Router, NS.Travel
local FELWOOD, WINTERSPRING, MOONGLADE, ASHENVALE = 361, 618, 493, 331
local function KeyOf(zone)
    for id, area in pairs(NS.Data.maps) do
        if area[2] == zone then return id + 1 end
    end
end

-- A made-up set of passes on Kalimdor, so the test doesn't hang on the generated data: Timbermaw Hold joins
-- Felwood, Winterspring and Moonglade; Ashenvale meets Felwood in the south
local realPasses = NS.Data.passes
NS.Data.passes = { [1] = {
    { FELWOOD, WINTERSPRING, 6997, -2203, "Timbermaw Hold" },
    { FELWOOD, MOONGLADE, 7094, -2119, "Moonglade" },
    { ASHENVALE, FELWOOD, 3564, -1558, "Nightsong Woods" },
} }
PS.Reset()

-- From southern Felwood to Donova Snowden in Winterspring: through Timbermaw Hold, longer than the straight line
local fx, fy, dx, dy = 6200, -1900, 6720, -2400
local yards, first = PS.Way(1, fx, fy, FELWOOD, dx, dy, WINTERSPRING)
check("way through timbermaw", first == 1 and yards > math.sqrt((fx - dx) ^ 2 + (fy - dy) ^ 2), yards)
check("label", select(2, PS.Label(1, first, FELWOOD)) == "Through Timbermaw Hold"
    and PS.Label(1, first, FELWOOD) == "To Winterspring")
-- From Ashenvale it takes two passes; the first on the way is Ashenvale's
local _, fromAshenvale = PS.Way(1, 2500, -1500, ASHENVALE, dx, dy, WINTERSPRING)
check("two passes", fromAshenvale == 3)
-- A pass named for one of its zones names no place of its own
check("no place of its own", PS.Label(1, 2, FELWOOD) == "To Moonglade" and select(2, PS.Label(1, 2, FELWOOD)) == nil)
-- One zone, or zones no pass joins, has no way
check("same zone", PS.Way(1, fx, fy, FELWOOD, dx, dy, FELWOOD) == nil)
check("no pass", PS.Way(1, fx, fy, FELWOOD, -7000, -3000, 440) == nil)

-- The arrow's way to Winterspring from Felwood is that pass, by riding; done once the player is in Winterspring
function UnitOnTaxi() return nil end
NS.db.route.flights = false
local felwoodKey, wintersKey = KeyOf(FELWOOD), KeyOf(WINTERSPRING)
local stop = RT.TravelStop(NS.Player.state, 1, fx, fy, 1, dx, dy, true, wintersKey, felwoodKey)
check("pass stop", stop and stop.label == "To Winterspring" and stop.place == "Through Timbermaw Hold"
    and stop.x == 6997 and stop.toZone == WINTERSPRING, stop and stop.label)
-- The arrow says the pass's place as it is, not "At Through Timbermaw Hold"
local passHint = select(3, NS.RouteView.ArrowText({ title = stop.label, place = stop.place, stop = stop, left = 2 }, 40))
check("pass hint", passHint:find("^Through Timbermaw Hold") ~= nil, passHint)
local realPlayer = NS.Position.Player
NS.Position.Player = function() return fx, fy, 1, felwoodKey end
check("pass not done in felwood", not RT.IsDone(stop, NS.Player.state))
NS.Position.Player = function() return 6800, -2250, 1, wintersKey end
check("pass done in winterspring", RT.IsDone(stop, NS.Player.state))
NS.Position.Player = realPlayer

-- Riding is timed by the passes' way: a warp landing at the pass beats riding around through it, though it saves
-- little over the straight line
TR.AddTeleports(function()
    return { { key = "warpT", label = "Warp", seconds = 5, map = 1, x = 6990, y = -2210, cast = function() end } }
end)
local opts = { speed = TR.RideSpeed(80), across = true, zone = WINTERSPRING, known = {} }
opts.rideYards = PS.Way(1, fx, fy, FELWOOD, dx, dy, WINTERSPRING)
check("timed by the passes", (TR.Plan(1, fx, fy, 1, dx, dy, opts) or {}).kind == "teleport")
table.remove(TR.teleportHooks)

-- The tracker's distance to a quest in another zone follows the passes too, as the arrow does; in the same zone,
-- or without the player's zone, it's the straight line
local realPoints = NS.Tracker.Points
NS.Tracker.Points = function() return { dx, dy, zones = { [1] = WINTERSPRING } } end
local straight = math.sqrt((fx - dx) ^ 2 + (fy - dy) ^ 2)
check("tracker distance by passes", math.abs(NS.Tracker.Distance(NS.Player.state, 1, 1, fx, fy, FELWOOD) - yards) < 1,
    NS.Tracker.Distance(NS.Player.state, 1, 1, fx, fy, FELWOOD))
check("tracker distance same zone", math.abs(NS.Tracker.Distance(NS.Player.state, 1, 1, fx, fy, WINTERSPRING)
    - straight) < 1 and math.abs(NS.Tracker.Distance(NS.Player.state, 1, 1, fx, fy) - straight) < 1)
NS.Tracker.Points = realPoints

-- Searching again makes no garbage. A collection can shrink Lua's stack, and the first search after it, whose region
-- lookups (NS.Regions) call deeper, grows it back by about 2 KB once, however many searches follow; garbage would
-- grow with them (a table a search would be some 800 KB here)
collectgarbage("collect")
collectgarbage("stop")
local before = collectgarbage("count")
for _ = 1, 20000 do
    PS.Way(1, fx, fy, FELWOOD, dx, dy, WINTERSPRING)
end
local made = collectgarbage("count") - before
collectgarbage("restart")
check("search makes none", made < 4, ("%.2f KB"):format(made))

NS.Data.passes = realPasses
PS.Reset()

-- The Thondroril River bridge is a pass of its own between the Plaguelands, not folded into the hillside crossing
-- 300 yards south of it
local bridge = false
for _, p in ipairs(NS.Data.passes[0]) do
    bridge = bridge or (p[1] == 28 and p[2] == 139 and math.abs(p[3] - 1927) < 30 and math.abs(p[4] + 2581) < 30)
end
check("plaguelands bridge pass", bridge)

-- Dalaran floats over Crystalsong Forest, whose floor under the city is Dalaran's zone too, so the build's passes
-- join the two there. From the city none of them can be walked to: no pass leads out, the way says it's blocked, and
-- the arrow's travel stop rides nowhere (a flight or a warp, when there is one, leaves instead)
local DALARAN, BOREAN = 4395, 3537
local cityX, cityY, coldarraX, coldarraY = 5804, 624, 3809, 6686
NS.Regions.SetPlayer(cityX, cityY, false)
local way, firstPass, blocked = PS.Way(571, cityX, cityY, DALARAN, coldarraX, coldarraY, BOREAN)
check("no pass out of dalaran", way == nil and firstPass == nil and blocked == true, tostring(firstPass))
-- From Crystalsong's own ground the passes still lead on; so do they from inside Warsong Hold, which the walk data
-- cuts off at its gates but which stands on the ground
NS.Regions.SetPlayer(5600, 900, false)
local _, fromForest, forestBlocked = PS.Way(571, 5600, 900, 2817, coldarraX, coldarraY, BOREAN)
check("forest floor not blocked", fromForest ~= nil and forestBlocked == false, tostring(fromForest))
NS.Regions.SetPlayer(2920, 6240, false)
local _, fromHold, holdBlocked = PS.Way(571, 2920, 6240, BOREAN, 5600, 900, 2817)
check("warsong hold not blocked", fromHold ~= nil and holdBlocked == false, tostring(fromHold))
NS.Regions.SetPlayer(cityX, cityY, false)
local dalaranKey, boreanKey = KeyOf(DALARAN), KeyOf(BOREAN)
local out = RT.TravelStop(NS.Player.state, 571, cityX, cityY, 571, coldarraX, coldarraY, true, boreanKey, dalaranKey)
check("no walking stop out of dalaran", out == nil or out.toZone == nil, out and out.label)

-- The Flame of Uzel (Helcular's Revenge) is on the Hillsbrad map but on Alterac Mountains' ground: from Alterac,
-- Hillsbrad's route walks there inside Alterac rather than back through a pass into Hillsbrad
local ALTERAC, HILLSBRAD = 36, 267
local hillsKey, alteracKey = KeyOf(HILLSBRAD), KeyOf(ALTERAC)
NS.Regions.SetPlayer(-85, -275, false)
local toFlame = RT.TravelStop(NS.Player.state, 0, -85, -275, 0, 263, -268, true, hillsKey, alteracKey, { skipped = {} })
check("flame of uzel walked to in alterac", toFlame == nil or toFlame.toZone == nil, toFlame and toFlame.label)
-- A point on Hillsbrad's own ground, 100 yards south, is still reached through a pass
local toHills = RT.TravelStop(NS.Player.state, 0, -85, -275, 0, -380, -275, true, hillsKey, alteracKey, { skipped = {} })
check("hillsbrad ground through a pass", toHills and toHills.toZone == HILLSBRAD, toHills and toHills.label)
