local _, NS = ...

-- Ways on foot between zones, through the passes the data build found in the navmesh (tools/passes.py): Felwood to
-- Winterspring goes through Timbermaw Hold, not over the mountains between them. NS.Data.passes[map] lists each
-- pass point as { zoneA, zoneB, x, y, name }.

local PS = {}
NS.Passes = PS

-- Per continent, built at first use: its points, which points border each zone, and the search's tables, reused
local graphs = {}
local function Graph(map)
    local g = graphs[map]
    if g == nil then
        local list = NS.Data.passes and NS.Data.passes[map]
        g = false
        if list and #list > 0 then
            g = { list = list, byZone = {}, place = {}, dist = {}, prev = {}, done = {}, legs = {} }
            for i, p in ipairs(list) do
                for k = 1, 2 do
                    local zone = g.byZone[p[k]] or {}
                    zone[#zone + 1] = i
                    g.byZone[p[k]] = zone
                    -- where pass i comes in its zone's list, for walks given in that order
                    g.place[p[k]] = g.place[p[k]] or {}
                    g.place[p[k]][i] = #zone
                end
            end
        end
        graphs[map] = g
    end
    return g or nil
end

local zoneNames
local function ZoneName(zone)
    if not zoneNames then
        zoneNames = {}
        for _, area in pairs(NS.Data.maps) do
            if area[2] ~= 0 and not zoneNames[area[2]] then
                zoneNames[area[2]] = area[8]
            end
        end
    end
    return zoneNames[zone]
end

-- Passes count where the character goes on foot: everywhere in Kalimdor and the Eastern Kingdoms (no flying there in
-- 3.3.5), elsewhere only where they can't fly
function PS.Applies(map)
    return map == 0 or map == 1 or not (IsFlyableArea and IsFlyableArea())
end

-- Yards on foot from pass u to pass v, the n-th pass bordering the k-th of u's two zones, through that zone: the
-- build's walk around its cliffs, else worked out the first time (NS.Regions) and kept
local function Leg(g, map, u, v, k, n)
    local a = g.list[u]
    local yards = a[5 + k] and a[5 + k][n]
    if not yards then
        local key = (u * (#g.list + 1) + v) * 2 + k
        yards = g.legs[key]
        if not yards then
            local b = g.list[v]
            yards = NS.Regions.Yards(map, a[3], a[4], b[3], b[4], a[k])
            g.legs[key] = yards
        end
    end
    return yards
end

-- The way from (px, py) in zone `pzone` to (tx, ty) in zone `tzone` on continent `map`, over the pass points: its
-- length in yards and the first pass on it (an index into NS.Data.passes[map]), or nil when the two are in one zone
-- or no passes join them. A shortest-path search between pass points, a pair joined when they border a zone in
-- common, walked through it around its cliffs (NS.Regions), as are the legs from the player to the first pass and
-- from the last to the target. `fromLegs` and `toLegs`, when given, are those first and last legs already known: a
-- flight master's walks to its zone's passes (taxiNodes), in the order the zone's passes come in the list.
-- The third return is true when the player stands high above ground no walk reaches every pass of their zone from
-- (PS.Floating: Dalaran's city over Crystalsong's floor, which is Dalaran's zone too); there's no way then.
function PS.Way(map, px, py, pzone, tx, ty, tzone, fromLegs, toLegs)
    local Yards = NS.Regions.Yards
    local g = pzone ~= tzone and pzone and tzone and Graph(map)
    local bestYards, bestFirst
    local blocked = g and not fromLegs and g.byZone[pzone] ~= nil and PS.Floating(map, px, py, pzone, g) or false
    if g and not blocked and g.byZone[pzone] and g.byZone[tzone] then
        local list, dist, prev, done = g.list, g.dist, g.prev, g.done
        for i = 1, #list do
            dist[i], prev[i], done[i] = math.huge, 0, false
        end
        for n, i in ipairs(g.byZone[pzone]) do
            dist[i] = fromLegs and fromLegs[n] or Yards(map, px, py, list[i][3], list[i][4], pzone)
        end
        local u = 0
        while u do
            u = nil
            local best = math.huge
            for i = 1, #list do
                if not done[i] and dist[i] < best then
                    u, best = i, dist[i]
                end
            end
            if u then
                done[u] = true
                local p = list[u]
                if (p[1] == tzone or p[2] == tzone) then
                    local last = toLegs and toLegs[g.place[tzone][u]] or Yards(map, tx, ty, p[3], p[4], tzone)
                    local total = best + last
                    if not bestYards or total < bestYards then
                        bestYards, bestFirst = total, u
                    end
                end
                for k = 1, 2 do
                    for n, v in ipairs(g.byZone[p[k]]) do
                        if not done[v] then
                            local alt = best + Leg(g, map, u, v, k, n)
                            if alt < dist[v] then
                                dist[v], prev[v] = alt, u
                            end
                        end
                    end
                end
            end
        end
        while bestFirst and prev[bestFirst] ~= 0 do
            bestFirst = prev[bestFirst]
        end
    end
    return bestYards, bestFirst, blocked
end

-- Whether (x, y) in zone `zone` stands PS.FLOAT yards or more above every pass of the zone that no walk reaches from
-- there. The regions' walk data drops links at locked gates too, so a pass out of reach alone isn't enough: inside
-- Warsong Hold, cut off that way, stands at most 206 yards above its passes; Dalaran's city 488 above its floor.
PS.FLOAT = 300
function PS.Floating(map, x, y, zone, g)
    local RG = NS.Regions
    local here = RG.HeightAt(map, x, y, zone)
    local floating = here ~= nil
    for _, i in ipairs(g.byZone[zone]) do
        local p = g.list[i]
        local below = floating and RG.HeightAt(map, p[3], p[4], zone)
        -- the heights first: a walk search from (x, y) is the costly part, and almost nowhere floats
        floating = floating and below ~= nil and here - below >= PS.FLOAT
            and RG.Walk(map, x, y, p[3], p[4], zone) == nil
    end
    return floating
end

-- What the arrow says for a pass, coming from zone `fromZone`: "To Winterspring", and "Through Timbermaw Hold"
-- under it where the pass has a place of its own (nil where it's named for either zone); and the zone it leads into
function PS.Label(map, index, fromZone)
    local p = NS.Data.passes[map][index]
    local toZone = p[1] == fromZone and p[2] or p[1]
    local toName = ZoneName(toZone) or "the Next Zone"
    local own = p[5] ~= "" and p[5] ~= toName and p[5] ~= ZoneName(fromZone)
    return "To " .. toName, own and ("Through " .. p[5]) or nil, toZone
end

-- For tests: forget the graphs built so far
function PS.Reset()
    graphs, zoneNames = {}, nil
end
