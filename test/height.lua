-- The player's height from GetPlayerWorldPosition(), which a client patch can add (run.py defines it before the addon
-- loads, as the patch does): it tells the Slag Pit's two mine floors and the hill over them apart with nothing followed
-- before, and gives a position off the zone's map. Without the function nothing changes, which every other test covers.

NS.Fire("ADDON_LOADED", "QuestGPS")
local RG, W, Pos = NS.Regions, NS.Walk, NS.Position
local GORGE = 51
-- One cell with the pit's floor (141 yards high), the upper mine's (212) and the hill (363) in it
local X, Y, PIT, MINE, HILL = -6495, -1360, 141, 212, 363

local gorge, kalimdor
for id, a in pairs(NS.Data.maps) do
    gorge = a[2] == GORGE and id + 1 or gorge
    kalimdor = a[1] == 1 and a[2] == 0 and id + 1 or kalimdor
end
local area = NS.Spawns.MapArea(gorge)
local clock, shown, zooms = 100, gorge, 0
local here = { map = 0 }
local zx, zy
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
function GetTime() return clock end
function GetPlayerWorldPosition() return here.x, here.y, here.z, here.map end
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return shown end
function GetCurrentMapZone() return shown == gorge and 1 or 0 end
function GetCurrentMapContinent() return 2 end
function GetCurrentMapDungeonLevel() return 0 end
function SetMapZoom() zooms = zooms + 1 end
function SetMapToCurrentZone() end

local function Stand(x, y, z)
    here.x, here.y, here.z = x, y, z
    zx, zy = NS.Spawns.ToZone(area, x, y)
    INDOORS = z < 250 and 1 or nil
    Pos.Player()
    return RG.HeightAt(0, x, y, GORGE)
end

-- Both mine floors are indoors, so a /reload there couldn't tell them apart
W.Reset()
local pit = Stand(X, Y, PIT)
W.Reset()
local mine = Stand(X, Y, MINE)
W.Reset()
local hill = Stand(X, Y, HILL)
local height, ground = W.Heights()
check("heights for the debug line", height == HILL and math.abs(ground - HILL) < 5, ground)
check("floors told apart", pit < 160 and mine > 170 and mine < 230 and hill > 300,
    ("%d %d %d"):format(pit, mine, hill))

-- Moved straight up or down (a fall, a summon), the player is on the new floor at once
local down = Stand(X, Y, PIT)
local up = Stand(X, Y, MINE)
check("moved between floors", down == pit and up == mine, ("%d %d"):format(down, up))

-- ...and the walk and the distance to a target are worked out again from there: to Overseer Maltorius in the upper mine
do
    local tx, ty = -6634, -1233
    W.Reset()
    Stand(X, Y, MINE)
    local near = RG.Yards(0, X, Y, tx, ty, GORGE)
    local _, _, nearWalk = W.Ahead(0, X, Y, tx, ty, GORGE)
    clock = clock + 5
    Stand(X, Y, PIT)
    local far = RG.Yards(0, X, Y, tx, ty, GORGE)
    local _, _, farWalk = W.Ahead(0, X, Y, tx, ty, GORGE)
    check("walk from the new floor", math.abs(far - near) > 50 and math.abs(farWalk - nearWalk) > 50,
        ("%d %d, %d %d"):format(near, far, nearWalk, farWalk))
end

-- Right over a Dark Iron Slaver on the mine's lower ledge (180 yards high), the way is the walk around, not the 3 yards
-- down through the floor; beside the slaver it's the straight line
do
    local tx, ty = -6521, -1281
    W.Reset()
    Stand(tx + 3, ty, 203)
    local over = RG.Yards(0, tx + 3, ty, tx, ty, GORGE)
    local _, _, overWalk = W.Ahead(0, tx + 3, ty, tx, ty, GORGE)
    W.Reset()
    Stand(tx + 3, ty, 181)
    local beside = RG.Yards(0, tx + 3, ty, tx, ty, GORGE)
    check("target under the player", over > 80 and overWalk > 30 and beside < 4,
        ("%d %d %d"):format(over, overWalk, beside))
end

-- A jump or a slope a few yards off the floor's height stays on it
local kept = true
W.Reset()
Stand(X, Y, MINE)
for z = MINE - 6, MINE + 6 do
    kept = kept and Stand(X, Y, z) == mine
end
check("jumps stay on the floor", kept)

-- A position far from the map's, or on another continent, isn't taken: the player is found as without it
W.Reset()
Stand(X, Y, MINE)
here.x = X + 500
W.Reset()
local x = Pos.Player()
local disagree = RG.HeightAt(0, x, Y, GORGE)
here.x, here.map = X, 1
W.Reset()
x = Pos.Player()
check("other positions not taken", math.abs(x - X) < 1 and disagree < 250 and RG.HeightAt(0, x, Y, GORGE) == disagree,
    disagree)
here.map = 0

-- Past the zone map's edge the position is the exact one, without turning the world map to the continent
Stand(X, Y, MINE)
zx, zy, here.x, here.y = 0, 0, X + 10, Y + 5
local ex, ey, emap, ekey = Pos.Player()
check("off the map", ex == X + 10 and ey == Y + 5 and emap == 0 and ekey == gorge and zooms == 0, zooms)

-- With the world map open on another continent the position goes on
WorldMapFrame:Show()
shown, here.x = kalimdor, X + 20
ex, ey, emap, ekey = Pos.Player()
check("other map open", ex == X + 20 and emap == 0 and ekey == gorge, ex)
WorldMapFrame:Hide()
shown = gorge

-- Walking, falling and flying over the floors make no garbage
local step = 0
local function Move()
    step = step + 1
    here.x, here.y, here.z = X + step % 60, Y, step % 400
    zx, zy = NS.Spawns.ToZone(area, here.x, here.y)
    Pos.Player()
end
for _ = 1, 800 do Move() end
collectgarbage("collect")
collectgarbage("stop")
local made
for _ = 1, 2 do
    local before = collectgarbage("count")
    for _ = 1, 800 do Move() end
    made = math.min(made or math.huge, collectgarbage("count") - before)
end
collectgarbage("restart")
check("height makes none", made < 1, ("%.1f KB"):format(made))
