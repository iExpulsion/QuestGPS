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

-- Adds spawns a server module knows and the data doesn't: kind "n" (NPC) or "o" (object), on continent `map`, as
-- { x1, y1, ... } world yards. An NPC or object missing from the data gets a record with `name`; `questGiver`
-- marks a new NPC as one. Markers built before this are worked out again.
function S.Add(kind, id, name, map, points, questGiver)
    local npc = kind == "n"
    local list = npc and NS.Data.npcs or NS.Data.objects
    local rec = list[id]
    if not rec then
        rec = npc and { name, "", 0, 0, {}, questGiver and 1 or nil } or { name, 0, {} }
        list[id] = rec
    end
    local field = npc and NS.NPC.SPAWNS or NS.OBJ.SPAWNS
    rec[field] = rec[field] or {}
    rec[field][map] = (rec[field][map] or "") .. S.Pack(points)
    NS.Markers.ClearCache()
end

-- GetCurrentMapAreaID() is one more than the map's WorldMapArea.dbc ID (Warsong Gulch: 444 in game, 443 in the DBC)
function S.MapArea(apiMapId)
    return apiMapId and NS.Data.maps[apiMapId - 1]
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
