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
TR.TELEPORT_SAVING = 30
local MAP, X, Y, NAME, SIDE = 1, 2, 3, 4, 5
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
    return added
end

-- How many known nodes are on each continent: { [map] = count }
function TR.KnownCounts()
    local counts = {}
    for id in pairs(NS.charDB.taxi) do
        local n = NS.Data.taxiNodes[id]
        if n then
            counts[n[MAP]] = (counts[n[MAP]] or 0) + 1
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

-- fn(map, x, y) returns the teleports that land on continent `map` on the way to (x, y), each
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

-- Every teleport the hooks offer toward (x, y) on continent `map`
function TR.Teleports(map, x, y)
    local list = {}
    for _, fn in ipairs(TR.teleportHooks) do
        for _, t in ipairs(fn(map, x, y) or NONE) do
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
local function RideYards(map, x, y, tx, ty, zone)
    return zone and NS.Passes.Applies(map) and NS.Regions.Yards(map, tx, ty, x, y, zone) or R.Distance(x, y, tx, ty)
end

-- The quickest flight from (px, py) to (tx, ty) on continent `map` from the known flight master nearest on foot, as
-- { kind = "flight", from, to, seconds }, or nil when none beats `best` seconds. Riding to a farther flight master
-- to save a connection is never planned: players take the one they're at.
local function Flight(map, px, py, tx, ty, side, speed, known, best, zone)
    local nodes = NS.Data.taxiNodes
    local all = Edges()
    local time, origin, done = {}, {}, {}
    local start, startDist
    for id in pairs(known) do
        local n = nodes[id]
        if n and n[MAP] == map and band(n[SIDE], side) ~= 0 then
            time[id] = math.huge
            -- on foot around the cliffs of the zone the trip starts in (NS.Regions, one search for every node)
            local d = NS.Passes.Applies(map) and NS.Regions.Yards(map, px, py, n[X], n[Y])
                or R.Distance(px, py, n[X], n[Y])
            if all[id] and (not startDist or d < startDist) then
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
    local plan
    local ride = TR.RIDE_DETOUR / speed
    for id, t in pairs(time) do
        local n = nodes[id]
        local total = t + RideYards(map, n[X], n[Y], tx, ty, zone) * ride
        if origin[id] ~= id and total < best then
            best, plan = total, { kind = "flight", from = origin[id], to = id, seconds = total }
        end
    end
    return plan
end

-- The quickest way from (px, py) on continent `map` to (tx, ty) on continent `tmap` that isn't riding all the way:
-- a flight (`flights` on, same continent) or a teleport the server modules offer, whichever beats riding. A
-- teleport counts the quicker of riding and flying on from where it lands (a warp set by a flight master, then a
-- flight); the flight itself is planned after landing. With opts.across (the target is in another zone) riding
-- straight there is reckoned at TR.RIDE_ACROSS, and so is riding on from a teleport landing outside the target's
-- zone (opts.zone, an AreaTable ID), or a warp to where the player already stands would look quicker. Where the
-- passes between zones join the two (NS.Passes), riding goes their way instead: opts.rideYards from the player,
-- worked out here from a landing.
-- Returns { kind = "flight", from, to, seconds } or { kind = "teleport", teleport, seconds }, or nil.
function TR.Plan(map, px, py, tmap, tx, ty, opts)
    local ride = TR.RIDE_DETOUR / opts.speed
    local direct = (opts.across and TR.RIDE_ACROSS or TR.RIDE_DETOUR) / opts.speed
    local best = map == tmap and (opts.rideYards and opts.rideYards * ride or R.Distance(px, py, tx, ty) * direct)
        or math.huge
    local plan = map == tmap and opts.flights
        and Flight(map, px, py, tx, ty, opts.side, opts.speed, opts.known, best, opts.zone) or nil
    best = plan and plan.seconds or best
    local chosen = math.huge
    for _, t in ipairs(TR.Teleports(tmap, tx, ty)) do
        local landZone = opts.across and opts.zone and NS.Spawns.GuessZone(t.map, t.x, t.y)
        local outside = landZone and landZone ~= opts.zone
        local way = outside and NS.Passes.Applies(t.map) and NS.Passes.Way(t.map, t.x, t.y, landZone, tx, ty, opts.zone)
        local onward = way and way * ride or (outside and R.Distance(t.x, t.y, tx, ty) * direct)
            or RideYards(tmap, t.x, t.y, tx, ty, t.map == tmap and opts.zone or nil) * ride
        local fly = opts.flights and t.map == tmap
            and Flight(tmap, t.x, t.y, tx, ty, opts.side, opts.speed, opts.known, onward, opts.zone) or nil
        local total = t.seconds + (fly and fly.seconds or onward)
        if t.map == tmap and total < best - (t.saving or TR.TELEPORT_SAVING) and total < chosen then
            chosen, plan = total, { kind = "teleport", teleport = t, seconds = total }
        end
    end
    return plan
end

NS.On("QGPS_DB_READY", function()
    NS.charDB.taxi = NS.charDB.taxi or {}
end)

------------------------------------------------------------------------ the Dungeon Finder

-- Queues for one Dungeon Finder entry (a dungeon, or one wing of one), as the Dungeon Finder's own Find Group does
-- for a single dungeon. Returns whether it queued: not while the Dungeon Finder says the entry is locked.
function TR.Queue(wing)
    local locked = LFGLockList and LFGLockList[wing[1]]
    if locked then
        NS.Print(("You can't queue for %s yet."):format(wing[2]))
    else
        ClearAllLFGDungeons()
        SetLFGDungeon(wing[1])
        JoinLFG()
    end
    return not locked
end

-- The Dungeon Finder entry for the instance a quest's next unfinished objective is inside, or nil
function TR.QuestWing(state, qid)
    local targets = NS.Data.quests[qid] and NS.Objectives.Targets(qid) or {}
    local wing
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
NS.On("TAXIMAP_CLOSED", function()
    if mark then
        mark.pulse:Stop()
        mark:Hide()
    end
end)
