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

-- Outside every zone map's rectangle the zone map gives 0, 0 (Timbermaw Hold's tunnel runs north of Felwood's map),
-- but the continent's map still has the player. Reading it turns the world map there and back, which every addon
-- listening to WORLD_MAP_UPDATE hears, so it's read at most once every OFF_MAP_EVERY seconds; in between the last
-- reading stands. Returns whether there's a position for the zone with map key `zoneKey`.
Pos.OFF_MAP_EVERY = 1
local offMapAt = -math.huge
local function OffTheMap(zoneKey)
    local now = GetTime()
    local held = now - offMapAt < Pos.OFF_MAP_EVERY and last.key == zoneKey and last.x ~= nil
    local continent = GetCurrentMapContinent()
    if not held and continent and continent > 0 and not IsInInstance() then
        offMapAt = now
        SetMapZoom(continent)
        local cx, cy = GetPlayerMapPosition("player")
        local area = NS.Spawns.MapArea(GetCurrentMapAreaID(), 0)
        SetMapToCurrentZone()
        if area and area[2] == 0 and area[4] ~= area[5] and cx and (cx ~= 0 or cy ~= 0) then
            last.x, last.y = Pos.ToWorld(area, cx, cy)
            last.map, last.key = area[1], zoneKey
            held = true
        end
    end
    return held
end

-- The player's exact x, y and height on continent `map`, from GetPlayerWorldPosition() (x, y, z, map ID), which a client
-- patch can add; nil without it or on another map
local function Exact(map)
    local x, y, z, at
    if GetPlayerWorldPosition then
        x, y, z, at = GetPlayerWorldPosition()
    end
    if at and at == map then
        return x, y, z
    end
end
-- Yards the map's position and the exact one can differ and still both count: past that (one read a moment before a
-- teleport) the height isn't taken
Pos.AGREE = 20

-- x, y, continent map ID and the zone's map key, or nil when the game gives no position (instances
-- without a map). Only a zone map the player is on counts: while the world map shows a continent or
-- another zone, this is where the player was last seen on their own zone's map, unless the client gives
-- their exact position.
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
    local offMap = not onZone and not mapShown and area and area[2] ~= 0 and zx == 0 and zy == 0
    -- off their zone's map (past its edge, or the world map on another), the exact position is in the zone they're in
    -- or were last seen in
    local there = onZone or offMap
    local map = there and area[1] or (mapShown and last.key and last.map) or nil
    local ex, ey, ez = Exact(map)
    if onZone or ex then
        if onZone then
            last.x, last.y = Pos.ToWorld(area, zx, zy)
            if ex and (ex - last.x) ^ 2 + (ey - last.y) ^ 2 > Pos.AGREE ^ 2 then
                ez = nil
            end
        else
            last.x, last.y = ex, ey
        end
        last.map, last.key = map, there and NS.Spawns.ZoneKey(apiKey) or last.key
        -- indoors (where mounts can't go) or on one of WDM's cave maps, the player is in the cave under the ground
        -- the terrain shows
        NS.Regions.SetPlayer(last.x, last.y, IsIndoors() ~= nil
            or (there and NS.Data.caves ~= nil and NS.Data.caves[apiKey - 1] ~= nil))
        NS.Walk.Track(last.map, last.x, last.y, there and area[2] or Pos.LastZone(), ez)
    elseif not (offMap and OffTheMap(NS.Spawns.ZoneKey(apiKey))) and not mapShown then
        last.x, last.y, last.map, last.key = nil, nil, nil, nil
        NS.Regions.SetPlayer(nil, nil, false)
    end
    return last.x, last.y, last.map, last.key
end

-- The AreaTable zone of the player's last read position, or nil; reads nothing new
function Pos.LastZone()
    local area = last.key and NS.Spawns.MapArea(last.key)
    return area and area[2] or nil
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
