local _, NS = ...

-- Flight paths: which ones the character knows, read from the flight map whenever it opens, and the quickest
-- way to a point on the same continent that takes a flight: riding to a known flight master, flying (through
-- other known ones, as the game does), and riding on.

local R = NS.Route
local band = bit.band

local TR = {}
NS.Travel = TR

-- Seconds each flight costs beyond the flying: reaching the flight master, picking the destination, landing
TR.FLIGHT_OVERHEAD = 20
-- How much longer riding is than the straight line, going around cliffs and along roads
TR.RIDE_DETOUR = 1.3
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

-- The quickest trip from (px, py) to (tx, ty) on continent `map` that takes a flight from the nearest known
-- flight master, as { from, to, seconds }, when it beats riding the whole way; nil otherwise. `known` is a set of
-- node IDs. Straight lines can't tell a road from a cliff, so riding to a farther flight master to save a
-- connection is never planned: players take the one they're at.
function TR.Plan(map, px, py, tx, ty, side, speed, known)
    local nodes = NS.Data.taxiNodes
    local all = Edges()
    local time, origin, done = {}, {}, {}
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
    if start then
        time[start], origin[start] = startDist * TR.RIDE_DETOUR / speed + TR.FLIGHT_OVERHEAD, start
    end
    local u = Closest(time, done)
    while u do
        done[u] = true
        local list = all[u] or NONE
        for i = 1, #list, 2 do
            local v, t = list[i], time[u] + list[i + 1]
            if time[v] and not done[v] and t < time[v] then
                time[v], origin[v] = t, origin[u]
            end
        end
        u = Closest(time, done)
    end
    local plan
    local ride = TR.RIDE_DETOUR / speed
    local best = R.Distance(px, py, tx, ty) * ride
    for id, t in pairs(time) do
        local n = nodes[id]
        local total = t + R.Distance(n[X], n[Y], tx, ty) * ride
        if origin[id] ~= id and total < best then
            best, plan = total, { from = origin[id], to = id, seconds = total }
        end
    end
    return plan
end

NS.On("QGPS_DB_READY", function()
    NS.charDB.taxi = NS.charDB.taxi or {}
end)

NS.On("TAXIMAP_OPENED", function()
    local added = TR.Learn()
    if added > 0 then
        NS.Print(added == 1 and "Learned 1 flight path." or ("Learned %d flight paths."):format(added))
        NS.Router.Soon()
    end
end)
