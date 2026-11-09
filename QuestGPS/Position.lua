local _, NS = ...

-- Where the player is, in world yards, from the zone map the game puts them on

local Pos = {}
NS.Position = Pos

-- 0..1 zone map position -> world yards (the inverse of NS.Spawns.ToZone)
function Pos.ToWorld(area, zx, zy)
    local left, right, top, bottom = area[4], area[5], area[6], area[7]
    return top - zy * (top - bottom), left - zx * (left - right)
end

-- The last position read from the player's own zone map
local last = {}

-- x, y, continent map ID and the zone's map key, or nil when the game gives no position (instances
-- without a map). Only a zone map the player is on counts: while the world map shows a continent or
-- another zone, this is where the player was last seen on their own zone's map.
function Pos.Player()
    local zx, zy = GetPlayerMapPosition("player")
    local mapShown = WorldMapFrame:IsShown()
    -- Only move the map back to the player's zone when it's on a continent or another zone: setting it
    -- every time would fire WORLD_MAP_UPDATE for every addon listening
    if not mapShown and ((zx == 0 and zy == 0) or GetCurrentMapZone() == 0) then
        SetMapToCurrentZone()
        zx, zy = GetPlayerMapPosition("player")
    end
    local apiKey = GetCurrentMapAreaID()
    local floor = GetCurrentMapDungeonLevel()
    local area = NS.Spawns.MapArea(apiKey, floor)
    local onZone = area and area[2] ~= 0 and area[4] ~= area[5] and zx and (zx ~= 0 or zy ~= 0)
        and NS.Spawns.Placeable(apiKey, floor)
    if onZone then
        last.x, last.y = Pos.ToWorld(area, zx, zy)
        last.map, last.key = area[1], NS.Spawns.ZoneKey(apiKey)
    elseif not mapShown then
        last.x, last.y, last.map, last.key = nil, nil, nil, nil
    end
    return last.x, last.y, last.map, last.key
end

-- The map key of the zone the player is in, even where there's no position to read (Dalaran's floors): the
-- position's zone when there is one, else the zone map the game puts them on. With the world map open on
-- another map, only the position's zone counts.
function Pos.Zone()
    local _, _, _, key = Pos.Player()
    if not key and not WorldMapFrame:IsShown() then
        SetMapToCurrentZone()
        key = NS.Spawns.ZoneKey(GetCurrentMapAreaID())
    end
    return key
end
