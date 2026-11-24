local _, NS = ...

-- Spawn and POI points are packed by tools/luawrite.py: three characters per world coordinate (yards).
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local OFFSET = 20000
local byte = string.byte

local VALUE = {}
for i = 1, #ALPHABET do
    VALUE[byte(ALPHABET, i)] = i - 1
end

local S = {}
NS.Spawns = S
local NONE = {}

-- "xxxyyy..." -> { x1, y1, x2, y2, ... } in world yards
function S.Unpack(packed)
    local out, n = {}, 0
    for i = 1, #packed, 3 do
        local a, b, c = byte(packed, i, i + 2)
        n = n + 1
        out[n] = VALUE[a] * 4096 + VALUE[b] * 64 + VALUE[c] - OFFSET
    end
    return out
end

-- { x1, y1, x2, y2, ... } in world yards -> "xxxyyy...", the inverse of S.Unpack
function S.Pack(points)
    local parts = {}
    for i = 1, #points do
        local n = math.floor(points[i] + 0.5) + OFFSET
        parts[i] = ALPHABET:sub(math.floor(n / 4096) + 1, math.floor(n / 4096) + 1)
            .. ALPHABET:sub(math.floor(n / 64) % 64 + 1, math.floor(n / 64) % 64 + 1)
            .. ALPHABET:sub(n % 64 + 1, n % 64 + 1)
    end
    return table.concat(parts)
end

-- A creature's or object's spawns on continent `map`, its usual ones and those of the world events running
-- (`events`), added to `out` as world points; the usual spawns' terrain zones go in out.zones, by the index of each
-- point's x. An object's spawns in the other side's capital are left out: out of reach (Ironforge's Testing
-- Equipment for a Horde character, who has Undercity's).
function S.Points(gkind, id, map, events, out)
    local NPC, OBJ = NS.NPC, NS.OBJ
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local state = NS.Player.state
    local side = gkind == "o" and (state.race or 0) ~= 0 and NS.Availability.Side(state) or nil
    local capitals = side and NS.Data.capitals or NONE
    if rec then
        local spawns = rec[gkind == "n" and NPC.SPAWNS or OBJ.SPAWNS]
        local list = { spawns and spawns[map] }
        for event, byMap in pairs(rec[gkind == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS] or NONE) do
            if events and events[event] and byMap[map] then
                list[#list + 1] = byMap[map]
            end
        end
        local zoneLists = rec[gkind == "n" and NPC.SPAWN_ZONES or OBJ.SPAWN_ZONES]
        local zones = zoneLists and zoneLists[map] and S.Unpack(zoneLists[map]) or NONE
        for n, packed in pairs(list) do
            local pts = S.Unpack(packed)
            for i = 1, #pts, 2 do
                local z = n == 1 and zones[(i + 1) / 2] or 0
                local reach = capitals[z] == nil or capitals[z] == side
                if reach and z ~= 0 then
                    out.zones = out.zones or {}
                    out.zones[#out + 1] = z
                end
                if reach then
                    out[#out + 1], out[#out + 2] = pts[i], pts[i + 1]
                end
            end
        end
    end
    return out
end

-- The middle of a packed point list (a quest POI's outline)
function S.Centroid(packed)
    local pts = S.Unpack(packed)
    local sx, sy, n = 0, 0, #pts / 2
    for i = 1, #pts, 2 do
        sx, sy = sx + pts[i], sy + pts[i + 1]
    end
    return sx / n, sy / n
end

-- The continents' map IDs, in order, from the continent maps (no AreaTable zone)
local continents
function S.Continents()
    if not continents then
        continents = {}
        for _, area in pairs(NS.Data.maps) do
            if area[2] == 0 then
                continents[#continents + 1] = area[1]
            end
        end
        table.sort(continents)
    end
    return continents
end

-- The zone a point on continent `map` most likely lies in, for spawns that come without one: of the zone maps
-- holding it, the one it sits deepest inside (a point near the edge of one zone's map is usually well inside its
-- neighbor's). 0 when no zone map holds it.
function S.GuessZone(map, x, y)
    local zone, depth = 0, -1
    for _, area in pairs(NS.Data.maps) do
        if area[1] == map and area[2] ~= 0 and area[4] ~= area[5] and area[6] ~= area[7] then
            local zx, zy = S.ToZone(area, x, y)
            local d = zx and math.min(zx, 1 - zx, zy, 1 - zy)
            if d and d > depth then
                zone, depth = area[2], d
            end
        end
    end
    return zone
end

-- Adds spawns a server module knows and the data doesn't: kind "n" (NPC) or "o" (object), on continent `map`, as
-- { x1, y1, ... } world yards. An NPC or object missing from the data gets a record with `name`; `questGiver`
-- marks a new NPC as one. Each point gets the zone whose ground it's on, else the one S.GuessZone gives it, so zone
-- maps leave out those across their borders. Markers built before this are worked out again.
function S.Add(kind, id, name, map, points, questGiver)
    local npc = kind == "n"
    local list = npc and NS.Data.npcs or NS.Data.objects
    local rec = list[id]
    if not rec then
        rec = npc and { name, "", 0, 0, {}, questGiver and 1 or nil } or { name, 0, {} }
        list[id] = rec
    end
    local field = npc and NS.NPC.SPAWNS or NS.OBJ.SPAWNS
    local zoneField = npc and NS.NPC.SPAWN_ZONES or NS.OBJ.SPAWN_ZONES
    rec[field] = rec[field] or {}
    rec[zoneField] = rec[zoneField] or {}
    -- the zones line up with the points: those already there without one count as unknown (0)
    local zones = S.Unpack(rec[zoneField][map] or "")
    for i = #zones + 1, #S.Unpack(rec[field][map] or "") / 2 do
        zones[i] = 0
    end
    for i = 1, #points, 2 do
        -- the zone whose ground is there (NS.Regions) before the zone maps' guess: Marshal's Refuge is deeper inside
        -- Thousand Needles' map than Un'Goro Crater's
        local g = NS.Regions.At(map, points[i], points[i + 1])
        zones[#zones + 1] = g and g.zone or S.GuessZone(map, points[i], points[i + 1])
    end
    rec[field][map] = (rec[field][map] or "") .. S.Pack(points)
    rec[zoneField][map] = S.Pack(zones)
    S.added = S.added + 1
    NS.Markers.ClearCache()
end
S.added = 0

-- The continents' map IDs, where spawns are placed as they are; anywhere else is inside an instance
S.CONTINENTS = { [0] = true, [1] = true, [530] = true, [571] = true, [609] = true }

-- Zones on map 530 that the game's maps show with another continent: Quel'Thalas with the Eastern Kingdoms, the
-- Draenei isles with Kalimdor
local SHOWN_WITH = { [3430] = 0, [3433] = 0, [3487] = 0, [4080] = 0, [3524] = 1, [3525] = 1, [3557] = 1 }

-- The continent the world map and flight map list zone `zone` of map `map` under
function S.ShownContinent(map, zone)
    return map == 530 and SHOWN_WITH[zone] or map
end

-- The wing of instance map `m` that a spawn there is in: the Dungeon Finder entry { id, name, inside x, inside y,
-- door map, door x, door y } whose inside point is nearest the spawn (the only one for most instances), or nil.
-- A wing with no inside point (0, 0) doesn't compete.
function S.WingOf(m, packed)
    local wings = NS.Data.wings and NS.Data.wings[m]
    -- only the first spawn counts: read it in place rather than unpacking them all
    local x, y = nil, nil
    if wings and packed and #packed >= 6 then
        local a, b, c, d, e, f = byte(packed, 1, 6)
        x = VALUE[a] * 4096 + VALUE[b] * 64 + VALUE[c] - OFFSET
        y = VALUE[d] * 4096 + VALUE[e] * 64 + VALUE[f] - OFFSET
    end
    local best, wing = nil, wings and wings[1]
    for _, w in ipairs(x and wings or NONE) do
        if w[3] ~= 0 or w[4] ~= 0 then
            local dx, dy = w[3] - x, w[4] - y
            local d = dx * dx + dy * dy
            if not best or d < best then
                best, wing = d, w
            end
        end
    end
    return wing
end

-- For an NPC or object found only inside dungeons or raids, their entrances on continent `map`: x, y added to
-- `out`, the door of the wing it's in where the instance has several. Returns the first one's name and its
-- Dungeon Finder entry, or nil when there's none to add, and whether it's a ship to board (a transport) rather
-- than an instance to enter. With `inside` (a dungeon quest's targets), the entrances count even when it also
-- spawns outside, once per spawn inside, so a door to many weighs more than a lone spawn out in the zone (Vyletongue
-- Corruption's twelve Vylestem Vines in Maraudon against the one in Shadowprey Village).
function S.AddEntrances(out, gkind, id, map, inside)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local spawns = rec and rec[gkind == "n" and NS.NPC.SPAWNS or NS.OBJ.SPAWNS] or NONE
    local outside = false
    for m in pairs(spawns) do
        outside = outside or (S.CONTINENTS[m] == true and not inside)
    end
    local name, wingOf, board
    for m, packed in pairs(outside and NONE or spawns) do
        local inst = not S.CONTINENTS[m] and NS.Data.instances and NS.Data.instances[m]
        local wing = not S.CONTINENTS[m] and S.WingOf(m, packed) or nil
        local dm, dx, dy, dn = inst and inst[1], inst and inst[2], inst and inst[3], inst and inst[4]
        if wing then
            dm, dx, dy, dn = wing[5], wing[6], wing[7], wing[2]
        end
        for _ = 1, dm == map and (inside and math.floor(#packed / 6) or 1) or 0 do
            out[#out + 1], out[#out + 2] = dx, dy
        end
        if dm == map then
            if not name then
                board = not wing and inst[5] == 1
            end
            name, wingOf = name or dn, wingOf or wing
        end
    end
    return name, wingOf, board
end

-- The height of an NPC's or object's spawn on map `m` nearest world point (x, y), or nil when it isn't known
function S.HeightAt(gkind, id, m, x, y)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local spawns = rec and rec[gkind == "n" and NS.NPC.SPAWNS or NS.OBJ.SPAWNS]
    local heights = rec and rec[gkind == "n" and NS.NPC.SPAWN_HEIGHTS or NS.OBJ.SPAWN_HEIGHTS]
    local pts = spawns and heights and spawns[m] and heights[m] and S.Unpack(spawns[m]) or {}
    local zs = #pts > 0 and S.Unpack(heights[m]) or {}
    local best, z
    for i = 1, #pts, 2 do
        local dx, dy = pts[i] - x, pts[i + 1] - y
        local d = dx * dx + dy * dy
        if zs[(i + 1) / 2] and (not best or d < best) then
            best, z = d, zs[(i + 1) / 2]
        end
    end
    return z
end

-- Addons that know an instance's map levels (InstanceGPS) say where a point is from the level the player is on:
-- fn(map, x, y, z, level) returns "here", "above", "below" or "other", and the point's level; nil when it can't tell
S.levelHooks = {}
function NS.AddLevelHook(fn)
    S.levelHooks[#S.levelHooks + 1] = fn
end

function S.LevelOf(m, x, y, z, level)
    local where, at
    for _, fn in ipairs(z and not S.CONTINENTS[m] and S.levelHooks or {}) do
        if not where then
            where, at = fn(m, x, y, z, level)
        end
    end
    return where, at
end

-- The Dungeon Finder entry for the wing an NPC or object found only inside an instance is in, or nil
function S.InstanceWing(gkind, id)
    local doors = {}
    local wing
    for _, map in ipairs({ 0, 1, 530, 571 }) do
        local _, w = S.AddEntrances(doors, gkind, id, map)
        wing = wing or w
    end
    return wing
end

-- The Dungeon Finder entry whose door is at world point (x, y) on continent `map`, or nil
function S.WingAt(map, x, y)
    for _, wings in pairs(NS.Data.wings or {}) do
        for _, w in ipairs(wings) do
            if w[5] == map and math.abs(w[6] - x) < 1 and math.abs(w[7] - y) < 1 then
                return w
            end
        end
    end
    return nil
end

-- GetCurrentMapAreaID() is one more than the map's WorldMapArea.dbc ID (Warsong Gulch: 444 in game, 443 in the DBC).
-- With a floor (GetCurrentMapDungeonLevel) of a zone map drawn in floors, such as Dalaran's Underbelly, the record
-- carries that floor's bounds. A cave map from WDM's client patch (NS.Data.caves) is its own bounds inside its zone.
local floorAreas = {}
function S.MapArea(apiMapId, floor)
    local area = apiMapId and (NS.Data.maps[apiMapId - 1] or NS.Data.caves and NS.Data.caves[apiMapId - 1])
    local bounds = area and floor and floor > 0 and NS.Data.floors and NS.Data.floors[apiMapId - 1]
    bounds = bounds and bounds[floor]
    if bounds then
        local key = apiMapId * 100 + floor
        floorAreas[key] = floorAreas[key]
            or { area[1], area[2], area[3], bounds[1], bounds[2], bounds[3], bounds[4], area[8] }
        area = floorAreas[key]
    end
    return area
end

-- The map key of the zone a map belongs to: a cave's zone (The Slithering Scar's is Un'Goro Crater), else the map's own
function S.ZoneKey(apiMapId)
    local cave = apiMapId and NS.Data.caves and NS.Data.caves[apiMapId - 1]
    return cave and cave[9] + 1 or apiMapId
end

-- Whether a map shown at this floor can have things placed on it: floor 0, or a floor QuestGPS knows the bounds of
function S.Placeable(apiMapId, floor)
    local floors = NS.Data.floors and NS.Data.floors[(apiMapId or 0) - 1]
    return floor == 0 or (floors ~= nil and floors[floor] ~= nil)
end

-- Azeroth's world map in WorldMapContinent's units (tiles at the continents' scale), fitted to where the client
-- draws the player
S.WORLD_W, S.WORLD_H = 62.625, 41.75
local TILE = 1600 / 3

-- 0..1 position on a continent map (key: its NS.Data.maps key) -> 0..1 position on Azeroth's world map
function S.ToWorldMap(key, x, y)
    local area, place = NS.Data.maps[key], NS.Data.world[key]
    local wy = area[4] - x * (area[4] - area[5])
    local wx = area[6] - y * (area[6] - area[7])
    return 0.5 + (place[1] - place[3] * wy / TILE) / S.WORLD_W, 0.5 + (place[2] - place[3] * wx / TILE) / S.WORLD_H
end

-- World position -> 0..1 position on a zone map (NS.Data.maps record), or nil when it's off that map
function S.ToZone(area, x, y)
    local left, right, top, bottom = area[4], area[5], area[6], area[7]
    local zx, zy = (left - y) / (left - right), (top - x) / (top - bottom)
    local inside = zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1
    return inside and zx or nil, inside and zy or nil
end
