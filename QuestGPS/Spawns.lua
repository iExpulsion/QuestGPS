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

-- GetCurrentMapAreaID() is one more than the map's WorldMapArea.dbc ID (Warsong Gulch: 444 in game, 443 in the DBC)
function S.MapArea(apiMapId)
    return apiMapId and NS.Data.maps[apiMapId - 1]
end

-- World position -> 0..1 position on a zone map (NS.Data.maps record), or nil when it's off that map
function S.ToZone(area, x, y)
    local left, right, top, bottom = area[4], area[5], area[6], area[7]
    local zx, zy = (left - y) / (left - right), (top - x) / (top - bottom)
    local inside = zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1
    return inside and zx or nil, inside and zy or nil
end
