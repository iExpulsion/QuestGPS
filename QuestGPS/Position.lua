local _, NS = ...

-- Where the player is, in world yards, from the zone map the game puts them on

local Pos = {}
NS.Position = Pos

-- 0..1 zone map position -> world yards (the inverse of NS.Spawns.ToZone)
function Pos.ToWorld(area, zx, zy)
    local left, right, top, bottom = area[4], area[5], area[6], area[7]
    return top - zy * (top - bottom), left - zx * (left - right)
end

-- x, y, continent map ID and the zone's map key, or nil when the game gives no position (instances
-- without a map, or the world map showing another zone)
function Pos.Player()
    local x, y, map, key
    local zx, zy = GetPlayerMapPosition("player")
    -- Only move the map back to the player's zone when it's on a continent or another zone: setting it
    -- every time would fire WORLD_MAP_UPDATE for every addon listening
    if not WorldMapFrame:IsShown() and ((zx == 0 and zy == 0) or GetCurrentMapZone() == 0) then
        SetMapToCurrentZone()
        zx, zy = GetPlayerMapPosition("player")
    end
    local apiKey = GetCurrentMapAreaID()
    local area = NS.Spawns.MapArea(apiKey)
    if area and zx and (zx ~= 0 or zy ~= 0) and area[4] ~= area[5] and GetCurrentMapDungeonLevel() == 0 then
        x, y = Pos.ToWorld(area, zx, zy)
        map, key = area[1], apiKey
    end
    return x, y, map, key
end
