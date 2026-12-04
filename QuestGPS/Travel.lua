local _, NS = ...

-- Getting somewhere faster than riding: flight paths (which ones the character knows, read from the flight map
-- whenever it opens; riding to a known flight master, flying through other known ones as the game does, and
-- riding on), and the teleports server modules add.

local R = NS.Route
local band = bit.band

local TR = {}
NS.Travel = TR

-- Seconds each flight costs beyond the flying: reaching the flight master, picking the destination, landing
TR.FLIGHT_OVERHEAD = 20
-- How much longer riding is than the straight line, going around cliffs and along roads
TR.RIDE_DETOUR = 1.3
-- The same for riding straight into another zone, which has to find a pass between them: Tanaris to Un'Goro
-- Crater's Gorishi hives goes around the crater wall the straight line runs over
TR.RIDE_ACROSS = 1.8
-- Seconds a teleport has to save over riding or flying before a route asks you to stop and cast it, unless it says
-- otherwise (its `saving`: a dungeon queue, started from anywhere, needs none)
TR.TELEPORT_SAVING = 10
-- Yards from the player within which a teleport lands where they already are: never worth casting
TR.TELEPORT_NEAR = 60
local MAP, X, Y, NAME, SIDE, ZONE, LEGS = 1, 2, 3, 4, 5, 6, 7
local NONE = {}

-- Yards per second riding at this level, on the mounts 3.3.5 allows then
function TR.RideSpeed(level)
    return level >= 40 and 14 or (level >= 20 and 11.2 or 7)
end

-- The taxi node side bit the character's faction uses (1 Horde, 2 Alliance)
function TR.Side()
    local faction = UnitFactionGroup("player")
    return faction == "Horde" and 1 or (faction == "Alliance" and 2 or 0)
end

-- "Thunder Bluff" from "Thunder Bluff, Mulgore"
function TR.ShortName(id)
    local name = NS.Data.taxiNodes[id][NAME]
    return name:match("^([^,]+)") or name
end

local edges
local function Edges()
    if not edges then
        edges = {}
        local p = NS.Data.taxiPaths
        for i = 1, #p, 3 do
            local list = edges[p[i]] or {}
            edges[p[i]] = list
            list[#list + 1], list[#list + 2] = p[i + 1], p[i + 2]
        end
    end
    return edges
end

-- Flight masters learned this session, so prices kept for a target (TR.PriceTeleport) are worked out again
TR.learned = 0

-- Records the known nodes on the open flight map (every node of this continent is listed; unknown ones as NONE).
-- Returns how many are new.
function TR.Learn()
    local side, added = TR.Side(), 0
    local byName = {}
    for id, n in pairs(NS.Data.taxiNodes) do
        if band(n[SIDE], side) ~= 0 then
            byName[n[NAME]] = id
        end
    end
    for i = 1, NumTaxiNodes() do
        local id = byName[TaxiNodeName(i)]
        if id and TaxiNodeGetType(i) ~= "NONE" and not NS.charDB.taxi[id] then
            NS.charDB.taxi[id], added = true, added + 1
        end
    end
    TR.learned = TR.learned + added
    return added
end

-- The continent whose flight map lists the node (0, 1, 530 or 571): Quel'Thalas's are the Eastern Kingdoms'
function TR.FlightMap(id)
    local n = NS.Data.taxiNodes[id]
    return n and NS.Spawns.ShownContinent(n[MAP], n[ZONE])
end

-- How many known nodes are on each continent's flight map: { [map] = count }
function TR.KnownCounts()
    local counts = {}
    for id in pairs(NS.charDB.taxi) do
        local map = TR.FlightMap(id)
        if map then
            counts[map] = (counts[map] or 0) + 1
        end
    end
    return counts
end

local function Closest(time, done)
    local best, id
    for k, t in pairs(time) do
        if not done[k] and (not best or t < best) then
            best, id = t, k
        end
    end
    return id
end

------------------------------------------------------------------------ server modules' hooks

-- fn(seconds) returns how long a flight of that many seconds really takes (0 for a server's instant flights)
TR.flightTimeHooks = {}
function TR.AddFlightTime(fn)
    TR.flightTimeHooks[#TR.flightTimeHooks + 1] = fn
end

local function FlightSeconds(seconds)
    for _, fn in ipairs(TR.flightTimeHooks) do
        seconds = fn(seconds)
    end
    return seconds
end

-- fn(map, x, y, wing) returns the teleports that land on continent `map` on the way to (x, y), each
-- { key, label, seconds (casting and loading), map, x, y (where it lands), cast = function, hint, saving (seconds
-- it must save, default TR.TELEPORT_SAVING) }, or nil
TR.teleportHooks = {}
function TR.AddTeleports(fn)
    TR.teleportHooks[#TR.teleportHooks + 1] = fn
end

-- fn(zoneKey) returns the ways a server module can take the player into that zone (a map key) on a click, landing
-- known or not, each { key, label, icon (texture), cast = function }, or nil. The arrow offers the first beside it.
TR.shortcutHooks = {}
function TR.AddShortcuts(fn)
    TR.shortcutHooks[#TR.shortcutHooks + 1] = fn
end

function TR.Shortcut(zoneKey)
    for _, fn in ipairs(TR.shortcutHooks) do
        local s = fn(zoneKey)
        if s then
            return s
        end
    end
    return nil
end

-- Every teleport the hooks offer toward (x, y) on continent `map`; `wing`: the Dungeon Finder entry gone there for,
-- when it's an instance's door (Blackrock Depths' two wings share one)
function TR.Teleports(map, x, y, wing)
    local list = {}
    for _, fn in ipairs(TR.teleportHooks) do
        for _, t in ipairs(fn(map, x, y, wing) or NONE) do
            list[#list + 1] = t
        end
    end
    return list
end

------------------------------------------------------------------------ planning

-- Yards riding from (x, y) to (tx, ty) in the target's zone `zone`: the way around its cliffs (NS.Regions, searched
-- once from the target for many starts), the straight line from outside the zone or without one. The ride from the
-- player is reckoned that way too (opts.rideYards), so a flight or warp landing where the player stands never looks
-- quicker than riding from there.
-- From another zone (`fromZone`, a flight master's with its walks to that zone's passes, `fromLegs`), through the
-- passes between the two (NS.Passes).
-- A point counts as in a zone when it stands on that zone's ground (NS.Regions), whatever zone the maps guess for it.
local function RideYards(map, x, y, tx, ty, zone, fromZone, fromLegs)
    local walk = zone and NS.Passes.Applies(map)
    local yards
    if walk and fromZone and fromZone ~= 0 and fromZone ~= zone and not NS.Regions.At(map, x, y, zone) then
        yards = NS.Passes.Way(map, x, y, fromZone, tx, ty, zone, fromLegs)
    elseif walk then
        yards = NS.Regions.Yards(map, tx, ty, x, y, zone)
    end
    return yards or R.Distance(x, y, tx, ty)
end

-- Yards on foot from (px, py) in zone `fromZone` to flight master n (taxiNodes: its zone and its walks to that
-- zone's passes): around cliffs on the node's zone's ground, through the passes from another zone
local function ToNode(map, px, py, fromZone, n)
    local walk = NS.Passes.Applies(map)
    local yards
    if walk and fromZone and fromZone ~= 0 and n[ZONE] and n[ZONE] ~= fromZone
            and not NS.Regions.At(map, px, py, n[ZONE]) then
        yards = NS.Passes.Way(map, px, py, fromZone, n[X], n[Y], n[ZONE], nil, n[LEGS])
    elseif walk then
        yards = NS.Regions.Yards(map, px, py, n[X], n[Y], n[ZONE])
    end
    return yards or R.Distance(px, py, n[X], n[Y])
end

-- Yards within which a point counts as beside a flight master: the straight line, not the walk. Points are x, y only,
-- so they read the cell's top ground, while Undercity's bat handler is a floor under the ruins: walked from the ruins,
-- the 31 yards from a warp's landing came to 1,730, and the player standing at the bat handler priced the flight
-- slower than warping to Swamp of Sorrows.
TR.LANDING_BESIDE = 40

-- Where a teleport landing at (x, y) is ridden on from: the flight master within TR.LANDING_BESIDE, which stands on
-- the ground the warp puts the player on (Undercity's bat handler, a floor under the ruins the landing's cell
-- reads: 1,633 yards to Andron Gant walked from the ruins, 318 from the bat handler), else the landing
local function LandedAt(map, x, y)
    local bx, by = x, y
    for _, n in pairs(NS.Data.taxiNodes) do
        if n[MAP] == map and R.Distance(x, y, n[X], n[Y]) <= TR.LANDING_BESIDE then
            bx, by = n[X], n[Y]
        end
    end
    return bx, by
end

local function ToNodeFrom(map, px, py, fromZone, n)
    local d = R.Distance(px, py, n[X], n[Y])
    return d <= TR.LANDING_BESIDE and d or ToNode(map, px, py, fromZone, n)
end

-- Yards riding on from flight master `id` to (tx, ty) in zone `zone` (RideYards), kept for the last target: a plan
-- asks for the same ones once for every warp it weighs
local rideOn, onX, onY, onZone = {}, nil, nil, nil
local function RideOn(map, id, n, tx, ty, zone)
    if tx ~= onX or ty ~= onY or zone ~= onZone then
        for k in pairs(rideOn) do
            rideOn[k] = nil
        end
        onX, onY, onZone = tx, ty, zone
    end
    local yards = rideOn[id]
    if not yards then
        yards = RideYards(map, n[X], n[Y], tx, ty, zone, n[ZONE], n[LEGS])
        rideOn[id] = yards
    end
    return yards
end

-- The quickest flight from (px, py) to (tx, ty) on continent `map` from the known flight master nearest on foot, as
-- { kind = "flight", from, to, seconds }, or nil when none beats `best` seconds. Riding to a farther flight master
-- to save a connection is never planned: players take the one they're at.
-- The search is split so several targets can share one: FlightTimes fills `s` (a reused { time, origin, done }) with
-- every known node's seconds from (px, py), FlightTo picks the best for one target.
local function Wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
    return t
end

local function FlightTimes(s, map, px, py, side, speed, known, fromZone)
    local nodes = NS.Data.taxiNodes
    local all = Edges()
    local time, origin, done = Wipe(s.time), Wipe(s.origin), Wipe(s.done)
    -- the flight master nearest on foot: walks are never shorter than the straight line, so only those nearer in a
    -- straight line than the nearest one's walk are walked to
    local start, startDist
    for id in pairs(known) do
        local n = nodes[id]
        if n and n[MAP] == map and band(n[SIDE], side) ~= 0 then
            time[id] = math.huge
            local d = R.Distance(px, py, n[X], n[Y])
            if all[id] and (not startDist or d < startDist) then
                start, startDist = id, d
            end
        end
    end
    startDist = start and ToNodeFrom(map, px, py, fromZone, nodes[start])
    for id in pairs(time) do
        local n = nodes[id]
        if all[id] and id ~= start and R.Distance(px, py, n[X], n[Y]) < startDist then
            local d = ToNodeFrom(map, px, py, fromZone, n)
            if d < startDist then
                start, startDist = id, d
            end
        end
    end
    if start then
        time[start], origin[start] = startDist * TR.RIDE_DETOUR / speed + TR.FLIGHT_OVERHEAD, start
    end
    local u = Closest(time, done)
    while u do
        done[u] = true
        local list = all[u] or NONE
        for i = 1, #list, 2 do
            local v, t = list[i], time[u] + FlightSeconds(list[i + 1])
            if time[v] and not done[v] and t < time[v] then
                time[v], origin[v] = t, origin[u]
            end
        end
        u = Closest(time, done)
    end
    return s
end

local function FlightTo(s, map, tx, ty, speed, best, zone)
    local nodes, time, origin = NS.Data.taxiNodes, s.time, s.origin
    local from, to
    local ride = TR.RIDE_DETOUR / speed
    for id, t in pairs(time) do
        local n = nodes[id]
        local total = origin[id] ~= id and t + R.Distance(n[X], n[Y], tx, ty) * ride < best
            and t + RideOn(map, id, n, tx, ty, zone) * ride
        if total and total < best then
            best, from, to = total, origin[id], id
        end
    end
    return to and best, from, to
end

local scratch = { time = {}, origin = {}, done = {} }
local function Flight(map, px, py, tx, ty, side, speed, known, best, zone, fromZone)
    FlightTimes(scratch, map, px, py, side, speed, known, fromZone)
    local seconds, from, to = FlightTo(scratch, map, tx, ty, speed, best, zone)
    return seconds and { kind = "flight", from = from, to = to, seconds = seconds } or nil
end

-- The quickest way from (px, py) on continent `map` to (tx, ty) on continent `tmap` that isn't riding all the way:
-- a flight (`flights` on, same continent) or a teleport the server modules offer, whichever beats riding. A
-- teleport counts the quicker of riding and flying on from where it lands (a warp set by a flight master, then a
-- flight); the flight itself is planned after landing. With opts.across (the target is in another zone) riding
-- straight there is reckoned at TR.RIDE_ACROSS, and so is riding on from a teleport landing outside the target's
-- zone (opts.zone, an AreaTable ID), or a warp to where the player already stands would look quicker. Where the
-- passes between zones join the two (NS.Passes), riding goes their way instead: opts.rideYards from the player,
-- worked out here from a landing.
-- With opts.log (a table), each way weighed adds a line to it, for /qgps debug travel.
-- Returns { kind = "flight", from, to, seconds } or { kind = "teleport", teleport, seconds }, or nil.

------------------------------------------------------------------------ ships and portals

-- A crossing (NS.Data.crossings, tools/build.py): a ship or a portal from one place to another, often another continent
local C_KIND, C_SIDE, C_MAP, C_X, C_Y, C_TO_MAP, C_TO_X, C_TO_Y, C_SECONDS, C_WAIT, C_PLACE, C_FROM =
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
TR.CROSSING_NAMES = { zeppelin = "Zeppelin", boat = "Boat", turtle = "Turtle", portal = "Portal" }
-- How many times faster than riding a flight can get somewhere, for skipping crossings that can't win
local FLIGHT_FASTER = 3

-- "Take the Zeppelin to Undercity"
function TR.CrossingLabel(c)
    return "Take the " .. (TR.CROSSING_NAMES[c[C_KIND]] or "Boat") .. " to " .. c[C_PLACE]
end

-- One flight search from the player serves every dock (fromPlayer), and the way on from each arrival is worked out once
-- (onwardFrom, by the crossing arriving there); both are reused from plan to plan
local fromPlayer, onwardSearch = { time = {}, origin = {}, done = {} }, { time = {}, origin = {}, done = {} }
local onwardFrom = {}

-- Seconds to reach (dx, dy) from the player, riding or flying, and the flight's nodes when that's quicker
local function Reach(map, px, py, dx, dy, opts, searched)
    local riding = R.Distance(px, py, dx, dy) * TR.RIDE_DETOUR / opts.speed
    local seconds, from, to
    if searched then
        seconds, from, to = FlightTo(fromPlayer, map, dx, dy, opts.speed, riding, nil)
    end
    return seconds or riding, from, to
end

-- Seconds on from crossing i's arrival to the target, riding or flying
local function Onward(i, c, tmap, tx, ty, opts)
    local seconds = onwardFrom[i]
    if not seconds then
        local ax, ay = c[C_TO_X], c[C_TO_Y]
        seconds = RideYards(tmap, ax, ay, tx, ty, opts.zone) * TR.RIDE_DETOUR / opts.speed
        if opts.flights then
            FlightTimes(onwardSearch, tmap, ax, ay, opts.side, opts.speed, opts.known)
            seconds = FlightTo(onwardSearch, tmap, tx, ty, opts.speed, seconds, opts.zone) or seconds
        end
        onwardFrom[i] = seconds
    end
    return seconds
end

-- The quickest way through one or two crossings (a portal to Orgrimmar, then the zeppelin to Undercity) from (px, py)
-- on `map` to (tx, ty) on `tmap`, under `best` seconds: { kind = "crossing", crossing = index, seconds, reach = the
-- flight to its departure or nil, land = the last crossing }, or nil
local function Crossing(map, px, py, tmap, tx, ty, opts, best)
    local list, side = NS.Data.crossings or NONE, opts.side or 0
    local found, land, foundFrom, foundTo
    local searched = false
    Wipe(onwardFrom)
    for i, c in ipairs(list) do
        local usable = c[C_MAP] == map and band(c[C_SIDE], side) ~= 0
        local lower = usable and R.Distance(px, py, c[C_X], c[C_Y]) * TR.RIDE_DETOUR / opts.speed / FLIGHT_FASTER
            + c[C_WAIT] + c[C_SECONDS]
        if lower and lower < best then
            if opts.flights and not searched then
                searched = true
                FlightTimes(fromPlayer, map, px, py, side, opts.speed, opts.known, opts.fromZone)
            end
            local reach, from, to = Reach(map, px, py, c[C_X], c[C_Y], opts, searched)
            local base = reach + c[C_WAIT] + c[C_SECONDS]
            if c[C_TO_MAP] == tmap and base < best then
                local total = base + Onward(i, c, tmap, tx, ty, opts)
                if total < best then
                    best, found, land, foundFrom, foundTo = total, i, c, from, to
                end
            end
            for j, d in ipairs(c[C_TO_MAP] ~= tmap and base < best and list or NONE) do
                local second = d[C_MAP] == c[C_TO_MAP] and d[C_TO_MAP] == tmap and band(d[C_SIDE], side) ~= 0
                local total = second and base + R.Distance(c[C_TO_X], c[C_TO_Y], d[C_X], d[C_Y]) * TR.RIDE_DETOUR
                    / opts.speed + d[C_WAIT] + d[C_SECONDS]
                if total and total < best then
                    total = total + Onward(j, d, tmap, tx, ty, opts)
                    if total < best then
                        best, found, land, foundFrom, foundTo = total, i, d, from, to
                    end
                end
            end
        end
    end
    return found and { kind = "crossing", crossing = found, seconds = best, land = land,
        reach = foundTo and { kind = "flight", from = foundFrom, to = foundTo, seconds = best } or nil } or nil
end
TR.Crossing = Crossing
TR.C_TO_MAP, TR.C_TO_X, TR.C_TO_Y, TR.C_MAP, TR.C_X, TR.C_Y, TR.C_FROM = C_TO_MAP, C_TO_X, C_TO_Y, C_MAP, C_X, C_Y,
    C_FROM

function TR.Plan(map, px, py, tmap, tx, ty, opts)
    local ride = TR.RIDE_DETOUR / opts.speed
    local direct = (opts.across and TR.RIDE_ACROSS or TR.RIDE_DETOUR) / opts.speed
    local best = map == tmap and (opts.rideYards and opts.rideYards * ride or R.Distance(px, py, tx, ty) * direct)
        or math.huge
    local log = opts.log
    -- every flight takes at least its overhead, and every teleport its cast and the time it must save: those that
    -- can't win aren't priced (each needs walk searches from its landing; with a kill replanning a focused quest
    -- standing at its camp, pricing 57 warps took ~65 ms a kill). /qgps debug travel (opts.log) prices them all.
    local plan = map == tmap and opts.flights and (log or best > TR.FLIGHT_OVERHEAD)
        and Flight(map, px, py, tx, ty, opts.side, opts.speed, opts.known, best, opts.zone, opts.fromZone) or nil
    if log then
        log[#log + 1] = ("Riding: %.0f s%s; best flight: %s"):format(map == tmap and (opts.rideYards and
            opts.rideYards * ride or R.Distance(px, py, tx, ty) * direct) or -1,
            opts.rideYards and (" (%.0f yd on foot)"):format(opts.rideYards) or " (straight line)",
            plan and ("%.0f s to node %d"):format(plan.seconds, plan.to) or "none")
    end
    best = plan and plan.seconds or best
    local chosen = math.huge
    for _, t in ipairs(TR.Teleports(tmap, tx, ty, opts.wing)) do
        local away = t.map ~= map or R.Distance(px, py, t.x, t.y) > TR.TELEPORT_NEAR
        local saving = t.saving or TR.TELEPORT_SAVING
        if log or (t.map == tmap and away and t.seconds < best - saving and t.seconds < chosen) then
            chosen, plan = TR.PriceTeleport(t, map, tmap, tx, ty, opts, ride, best, chosen, plan, away, saving)
        end
    end
    -- a ship or a portal, when it beats riding, flying and the teleports
    local bound = math.min(chosen, map == tmap and best - TR.TELEPORT_SAVING or best)
    local cross = Crossing(map, px, py, tmap, tx, ty, opts, bound)
    if log then
        local c = cross and NS.Data.crossings[cross.crossing]
        log[#log + 1] = "Ships and portals: " .. (c and ("%s from %s, %.0f s%s"):format(TR.CrossingLabel(c),
            c[C_FROM], cross.seconds, cross.reach and (", flying to it from node %d"):format(cross.reach.from) or "")
            or "none quicker")
    end
    return cross or plan
end

-- What a teleport costs on from its landing to a target doesn't depend on where the player is: kept per teleport for
-- the last target (and the speed, side, flights setting and flights known it was worked out with). After a kill
-- finished an objective, each replan toward the next, far stop priced every warp again (57: ~45 ms, 1.4 MB a kill).
local priced, pricedFor = {}, {}
local function PricedFor(tmap, tx, ty, opts)
    local same = pricedFor[1] == tmap and pricedFor[2] == tx and pricedFor[3] == ty and pricedFor[4] == opts.zone
        and pricedFor[5] == opts.speed and pricedFor[6] == (opts.flights and true or false)
        and pricedFor[7] == opts.side and pricedFor[8] == TR.learned and pricedFor[9] == opts.known
    if not same then
        for k in pairs(priced) do
            priced[k] = nil
        end
        pricedFor[1], pricedFor[2], pricedFor[3], pricedFor[4], pricedFor[5] = tmap, tx, ty, opts.zone, opts.speed
        pricedFor[6], pricedFor[7], pricedFor[8], pricedFor[9] = opts.flights and true or false, opts.side,
            TR.learned, opts.known
    end
    return priced
end

-- Teleport t's total seconds to (tx, ty): its cast, then the quicker of riding and flying on from where it lands.
-- Returns the quickest so far (`chosen` seconds, `plan`), this one when it beats them and riding by its saving.
function TR.PriceTeleport(t, map, tmap, tx, ty, opts, ride, best, chosen, plan, away, saving)
    local log = opts.log
    local kept = PricedFor(tmap, tx, ty, opts)
    local p = kept[t.key]
    if not (p and p.x == t.x and p.y == t.y and p.map == t.map) then
        p = p or {}
        kept[t.key] = p
        p.x, p.y, p.map = t.x, t.y, t.map
        local landZone = t.map == tmap and NS.Spawns.GuessZone(t.map, t.x, t.y) or nil
        -- a warp landing in another zone than the target's rides on through the passes, wherever the player is
        local outside = opts.zone and landZone and landZone ~= opts.zone
        local way = outside and NS.Passes.Applies(t.map)
            and NS.Passes.Way(t.map, t.x, t.y, landZone, tx, ty, opts.zone)
        local lx, ly = LandedAt(t.map, t.x, t.y)
        local onward = way and way * ride or (outside and R.Distance(t.x, t.y, tx, ty) * TR.RIDE_ACROSS / opts.speed)
            or RideYards(tmap, lx, ly, tx, ty, t.map == tmap and opts.zone or nil) * ride
        local fly = opts.flights and t.map == tmap
            and Flight(tmap, t.x, t.y, tx, ty, opts.side, opts.speed, opts.known, onward, opts.zone, landZone)
            or nil
        p.landZone, p.outside, p.way, p.onward = landZone, outside, way, onward
        p.flySeconds = fly and fly.seconds or nil
    end
    local landZone, outside, way, onward, flySeconds = p.landZone, p.outside, p.way, p.onward, p.flySeconds
    local fly = flySeconds and true or nil
    local total = t.seconds + (flySeconds or onward)
    if t.map == tmap and away and total < best - saving and total < chosen then
        chosen, plan = total, { kind = "teleport", teleport = t, seconds = total }
    end
    if log then
        log[#log + 1] = ("%s: lands %d, %d (zone %s%s), %.0f s cast, on by %s %.0f s, total %.0f s%s"):format(
            t.label or t.key, t.x, t.y, tostring(landZone), outside and ", outside" or "", t.seconds,
            fly and "flight" or (way and "passes" or (outside and "straight line" or "riding")),
            flySeconds or onward, total,
            not away and ", lands here" or "")
    end
    return chosen, plan
end

NS.On("QGPS_DB_READY", function()
    NS.charDB.taxi = NS.charDB.taxi or {}
end)

------------------------------------------------------------------------ the Dungeon Finder

-- Queues for one Dungeon Finder entry (a dungeon, or one wing of one), as the Dungeon Finder's own Find Group does
-- for a single dungeon. Returns whether it queued: not for a raid, which is entered at its door, nor while the
-- Dungeon Finder says the entry is locked.
function TR.CanQueue(wing)
    return wing ~= nil and wing[8] == nil
end

function TR.Queue(wing)
    local locked = LFGLockList and LFGLockList[wing[1]]
    local queued = TR.CanQueue(wing) and not locked
    if queued then
        ClearAllLFGDungeons()
        SetLFGDungeon(wing[1])
        JoinLFG()
    elseif TR.CanQueue(wing) then
        NS.Print(("You can't queue for %s yet."):format(wing[2]))
    end
    return queued
end

-- The Dungeon Finder entry for the instance a quest's next unfinished objective is inside, or a finished quest's
-- turn-in; nil for neither
function TR.QuestWing(state, qid)
    local q = NS.Data.quests[qid]
    local ready = q and state.log[qid] == NS.STATUS.COMPLETE
    local targets = q and not ready and NS.Objectives.Targets(qid) or {}
    local wing
    for _, npc in ipairs(ready and q[NS.Q.END_NPCS] or NONE) do
        wing = wing or NS.Spawns.InstanceWing("n", npc)
    end
    for _, obj in ipairs(ready and q[NS.Q.END_OBJECTS] or NONE) do
        wing = wing or NS.Spawns.InstanceWing("o", obj)
    end
    for i, t in ipairs(targets) do
        local line = NS.Objectives.Line(state, qid, targets, i)
        for _, s in ipairs(not (line and line.done) and NS.Objectives.Sources(t) or NONE) do
            wing = wing or NS.Spawns.InstanceWing(s[1], s[2])
        end
    end
    return wing
end

------------------------------------------------------------------------ the flight map

-- The flight master's map rings the flight the route takes next: a pulsing gold ring on its destination's button,
-- the game's own TaxiButton for that node
local mark

-- The node the arrow's plan flies to next (the focused quest's, else the route's), or nil
function TR.NextFlight()
    local plan = NS.RouteView.ShownPlan()
    local s = plan and NS.Router.NextOf(plan)
    return s and s.kind == "travel" and s.toNode or nil
end

-- The flight map's button for a node, found by its name as the map lists it. The other faction's node of the same
-- name is listed too, as unknown ("NONE"), with no button drawn (both sides' Moonglade): it's passed over.
function TR.TaxiButton(id)
    local name = id and NS.Data.taxiNodes[id] and NS.Data.taxiNodes[id][NAME]
    for i = 1, name and NumTaxiNodes() or 0 do
        if TaxiNodeName(i) == name and TaxiNodeGetType(i) ~= "NONE" then
            return _G["TaxiButton" .. i]
        end
    end
    return nil
end

local function Mark()
    if not mark then
        mark = CreateFrame("Frame", nil, TaxiFrame)
        mark:SetSize(34, 34)
        mark.ring = mark:CreateTexture(nil, "OVERLAY")
        mark.ring:SetAllPoints()
        mark.ring:SetTexture(R.MEDIA .. "Ring")
        mark.ring:SetVertexColor(1, 0.82, 0)
        local pulse = mark:CreateAnimationGroup()
        pulse:SetLooping("BOUNCE")
        local fade = pulse:CreateAnimation("Alpha")
        fade:SetChange(-0.6)
        fade:SetDuration(0.6)
        mark.pulse = pulse
        TR.taxiMark = mark
    end
    return mark
end

-- Rings the route's next flight on the open flight map, or clears the ring when there's none here
function TR.MarkTaxi()
    local button = TR.TaxiButton(TR.NextFlight())
    if button then
        local m = Mark()
        m:ClearAllPoints()
        m:SetPoint("CENTER", button, "CENTER")
        -- behind the button, over the map: the ring takes the button's level and the button moves up one
        local level = button:GetFrameLevel()
        m:SetFrameLevel(level)
        button:SetFrameLevel(level + 1)
        m:Show()
        m.pulse:Play()
    elseif mark then
        mark.pulse:Stop()
        mark:Hide()
    end
    return button
end

NS.On("TAXIMAP_OPENED", function()
    local added = TR.Learn()
    if added > 0 then
        NS.Print(added == 1 and "Learned 1 flight path." or ("Learned %d flight paths."):format(added))
        NS.Router.Soon()
    end
    TR.MarkTaxi()
end)
-- Picking a flight takes it: an instant one (a server's) may never show the player on a taxi
hooksecurefunc("TakeTaxiNode", function()
    NS.Router.TookFlight()
end)
NS.On("TAXIMAP_CLOSED", function()
    if mark then
        mark.pulse:Stop()
        mark:Hide()
    end
end)
