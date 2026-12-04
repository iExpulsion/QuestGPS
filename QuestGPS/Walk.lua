local _, NS = ...

-- Paths on foot through the player's zone over its walk graph (NS.Data.regions' walk layers and walk nodes, from the
-- server's navmesh: a node is a cell's ground at one height, linked to its neighbors' where one walks between them).
-- The arrow follows the path a little ahead of the player, around trees, walls and cliffs, not just to the next way
-- up or down. Only the zone the player is in is unpacked, into arrays kept from zone to zone; searching and following
-- make no garbage.
local W = {}
NS.Walk = W

local floor, sqrt, byte = math.floor, math.sqrt, string.byte
-- The packing's constants, as tools/regions.py writes them: a node's place is one of NODE_STEPS x NODE_STEPS squares
-- of its cell; bit SAME_REGION of its links says its region is the node before's
local CELL, NODE_STEPS, SAME_REGION = 30, 8, 16
local NODE_STEP = CELL / NODE_STEPS
local LAYERS, NODES, ROOM_NAMES, ROOM_TAGS, CORNERS, SPAWN_NODES, INDOOR = 14, 15, 16, 17, 18, 19, 20
-- Nodes of one cell a link can reach, as tools/regions.py packs them (MAX_LAYERS); a spawn's key in the spawns'
-- nodes, as NS.Regions keys its low spawns: its yards from the grid's corner, x times this plus y
local MAX_LAYERS, SPAWN_KEY = 18, 262144
local SMALL, ONE_MORE, TWO_MORE, ROW_END = 62, byte("+"), byte("/"), byte(".")
local VALUE = {}
do
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for k = 1, 64 do
        VALUE[byte(alphabet, k)] = k - 1
    end
end

local function Num(s, i)
    local c = byte(s, i)
    if c == ONE_MORE then
        return SMALL + VALUE[byte(s, i + 1)], i + 2
    elseif c == TWO_MORE then
        return SMALL + 64 + VALUE[byte(s, i + 1)] * 64 + VALUE[byte(s, i + 2)], i + 3
    end
    return VALUE[c], i + 1
end

-- The arrow aims where the drawn line leaves a circle this many yards around the player
W.LOOK = 30
-- Yards from the path that count as having left it, and the seconds between searches made for that. A path is also
-- searched again once the player has walked W.RESEARCH_YARDS from where it was searched: one planned from elsewhere
-- (around a Gadgetzan building) was kept while they cut across within 45 yards of it, and said 127 yards for 61.
W.OFF_PATH, W.RESEARCH, W.RESEARCH_YARDS = 45, 1, 15
-- Nodes a search looks at before giving up (a zone has some thousands)
W.MAX_EXPAND = 40000

-- The unpacked zone: each node's cell (its index in the grid), x, y, region and room (a city's: its name's place in
-- the zone's room names times two, plus one indoors; elsewhere 1 indoors, 0 out), and its links (edgeFirst[n] up to
-- edgeFirst[n + 1] - 1 in edgeTo)
local grid, nodes, rooms = nil, 0, nil
local nodeCell, nodeX, nodeY, nodeRegion, nodeRoom = {}, {}, {}, {}, {}
-- Each node's height in yards, where the client gives the player's (NS.Data.walkHeights), and whether they're known
local nodeZ, heights = {}, false
local HEIGHT_UNIT = 2
local edgeFirst, edgeTo, fill = {}, {}, {}
-- A city's link corners by link (the earlier node times 65536 plus the later): where they start in cornerX and
-- cornerY, how many, and the yards they add over the straight line; and its spawns' nodes (Unpack)
local cornerFirst, cornerCount, cornerExtra, cornerX, cornerY = {}, {}, {}, {}, {}
local spawnNode = {}
local cornered = false

-- The first node of grid cell `index`, or nil: nodes are in cell order
local function FirstOf(index)
    local lo, hi = 1, nodes
    while lo < hi do
        local mid = floor((lo + hi) / 2)
        if nodeCell[mid] < index then
            lo = mid + 1
        else
            hi = mid
        end
    end
    return (lo <= nodes and nodeCell[lo] == index) and lo or nil
end

-- The room names of a zone that only says which nodes are indoors
local NO_NAMES = {}

local function Unpack(g)
    local rec = g.rec
    local layers, packed = rec[LAYERS] or "", rec[NODES] or ""
    local w, h = g.w, g.h
    local x0, y0 = g.x0 * CELL, g.y0 * CELL
    -- each cell's nodes from its count, row by row
    local n, pos, i, j = 0, 1, 0, 0
    while pos <= #layers and i < h do
        if byte(layers, pos) == ROW_END then
            i, j, pos = i + 1, 0, pos + 1
        else
            local count, length
            count, pos = Num(layers, pos)
            length, pos = Num(layers, pos)
            for c = j, j + length do
                for _ = 1, count do
                    n = n + 1
                    nodeCell[n] = i * w + c
                end
            end
            j = j + length + 1
            if j >= w then
                i, j = i + 1, 0
            end
        end
    end
    nodes = n
    -- each node's place, region and links to its later neighbors, read twice: first counting each node's links (in
    -- fill), then writing them both ways, in order by node
    for k = 1, nodes do
        fill[k] = 0
    end
    for pass = 1, 2 do
        local region, below = 0, 1
        pos = 1
        for k = 1, nodes do
            local index = nodeCell[k]
            local ci, cj = floor(index / w), index % w
            local place = VALUE[byte(packed, pos)]
            local mask = VALUE[byte(packed, pos + 1)]
            pos = pos + 2
            if mask < SAME_REGION then
                region, pos = Num(packed, pos)
            end
            nodeX[k] = x0 + ci * CELL + (floor(place / NODE_STEPS) + 0.5) * NODE_STEP
            nodeY[k] = y0 + cj * CELL + (place % NODE_STEPS + 0.5) * NODE_STEP
            nodeRegion[k] = region
            -- the next row's nodes from the cell before this one's column on (nodes are in cell order, so this only
            -- moves on)
            while below <= nodes and nodeCell[below] < index + w - 1 do
                below = below + 1
            end
            for d = 0, 3 do
                if floor(mask / 2 ^ d) % 2 == 1 then
                    local ni = ci + (d == 0 and 0 or 1)
                    local nj = cj + (d == 0 and 1 or (d == 1 and -1 or (d == 2 and 0 or 1)))
                    local cell = ni * w + nj
                    local first = d == 0 and k + 1 or below
                    while first <= nodes and nodeCell[first] < cell do
                        first = first + 1
                    end
                    first = (first <= nodes and nodeCell[first] == cell) and first or nil
                    local count = 0
                    while first and first + count <= nodes and nodeCell[first + count] == cell do
                        count = count + 1
                    end
                    -- which of the cell's nodes: a character for each six (a city's crowded cells take more)
                    local which = 1
                    if count > 1 then
                        local width = floor((math.min(count, MAX_LAYERS) + 5) / 6)
                        which = 0
                        for _ = 1, width do
                            which, pos = which * 64 + VALUE[byte(packed, pos)], pos + 1
                        end
                    end
                    for m = 0, (first and count or 0) - 1 do
                        if m < MAX_LAYERS and floor(which / 2 ^ m) % 2 == 1 then
                            local b = first + m
                            if pass == 1 then
                                fill[k], fill[b] = fill[k] + 1, fill[b] + 1
                            else
                                edgeTo[fill[k]], fill[k] = b, fill[k] + 1
                                edgeTo[fill[b]], fill[b] = k, fill[b] + 1
                            end
                        end
                    end
                end
            end
        end
        if pass == 1 then
            -- where each node's links start; fill then counts on from there as they're written
            local at = 1
            for k = 1, nodes do
                edgeFirst[k] = at
                at = at + fill[k]
                fill[k] = edgeFirst[k]
            end
            edgeFirst[nodes + 1] = at
        end
    end
    local tags, inside = rec[ROOM_TAGS] or "", rec[INDOOR] or ""
    rooms = #tags > 0 and rec[ROOM_NAMES] or (#inside > 0 and NO_NAMES or nil)
    pos = 1
    for k = 1, nodes do
        local tag = 0
        if pos <= #tags then
            tag, pos = Num(tags, pos)
        end
        nodeRoom[k] = tag
    end
    -- outside the cities, the runs of nodes indoors, each the nodes outdoors before it and its length
    local k = 0
    pos = 1
    while pos <= #inside do
        local gap, length
        gap, pos = Num(inside, pos)
        length, pos = Num(inside, pos)
        for m = k + gap + 1, k + gap + length do
            nodeRoom[m] = 1
        end
        k = k + gap + length
    end
    -- heights: a cell's top node's counted on from the last cell's (twice the step, or less one of its size down), the
    -- others' from the one above
    local zones = NS.Data.walkHeights and NS.Data.walkHeights[g.map]
    local tall = zones and zones[g.zone] or ""
    heights = #tall > 0
    local top, z = 0, 0
    pos = 1
    for m = 1, heights and nodes or 0 do
        local v
        v, pos = Num(tall, pos)
        if m == 1 or nodeCell[m] ~= nodeCell[m - 1] then
            top = top + (v % 2 == 0 and v / 2 or -(v + 1) / 2)
            z = top
        else
            z = z - v
        end
        nodeZ[m] = z * HEIGHT_UNIT
    end
    -- a city's links whose straight line would cross a wall: the corners on the way, from the earlier node to the
    -- later, and the yards they add
    for key in pairs(cornerFirst) do
        cornerFirst[key], cornerCount[key], cornerExtra[key] = nil, nil, nil
    end
    local corners, ox, oy = rec[CORNERS] or "", g.x0 * CELL, g.y0 * CELL
    cornered = #corners > 0
    local a, at = 0, 0
    pos = 1
    while pos <= #corners do
        local da, db, count
        da, pos = Num(corners, pos)
        db, pos = Num(corners, pos)
        count, pos = Num(corners, pos)
        a = a + da
        local b = a + 1 + db
        local key = (a + 1) * 65536 + b + 1
        cornerFirst[key], cornerCount[key] = at + 1, count
        local px, py, walked = nodeX[a + 1], nodeY[a + 1], 0
        for _ = 1, count do
            at = at + 1
            cornerX[at] = ox + VALUE[byte(corners, pos)] * 64 + VALUE[byte(corners, pos + 1)]
            cornerY[at] = oy + VALUE[byte(corners, pos + 2)] * 64 + VALUE[byte(corners, pos + 3)]
            pos = pos + 4
            walked = walked + sqrt((cornerX[at] - px) ^ 2 + (cornerY[at] - py) ^ 2)
            px, py = cornerX[at], cornerY[at]
        end
        walked = walked + sqrt((nodeX[b + 1] - px) ^ 2 + (nodeY[b + 1] - py) ^ 2)
        cornerExtra[key] = walked - sqrt((nodeX[b + 1] - nodeX[a + 1]) ^ 2 + (nodeY[b + 1] - nodeY[a + 1]) ^ 2)
    end
    -- which node a spawn stands on, where its region alone gives another, by its yards from the corner (TargetNodeAt)
    for key in pairs(spawnNode) do
        spawnNode[key] = nil
    end
    local spawns = rec[SPAWN_NODES] or ""
    pos = 1
    while pos <= #spawns do
        local rx = VALUE[byte(spawns, pos)] * 4096 + VALUE[byte(spawns, pos + 1)] * 64 + VALUE[byte(spawns, pos + 2)]
        local ry = VALUE[byte(spawns, pos + 3)] * 4096 + VALUE[byte(spawns, pos + 4)] * 64
            + VALUE[byte(spawns, pos + 5)]
        spawnNode[rx * SPAWN_KEY + ry], pos = Num(spawns, pos + 6)
    end
    grid = g
end

-- Where the player stands in a city whose walk nodes carry rooms: the place of their subzone among the zone's room
-- names (0 for none of them: the ground outside the rooms) and whether they're indoors
local function PlayerRoom()
    local sub, minimap, place = GetSubZoneText(), GetMinimapZoneText(), 0
    for k = 1, #rooms do
        if place == 0 and (rooms[k] == sub or rooms[k] == minimap) then
            place = k
        end
    end
    return place, IsIndoors() ~= nil
end

-- How well node n fits the player's room: 2 for indoors or out as they are, 1 more for its name
local function RoomFit(n, place, indoors)
    local tag = nodeRoom[n]
    return ((tag % 2 == 1) == indoors and 2 or 0) + (floor(tag / 2) == place and 1 or 0)
end

-- The node a point in grid cell (i, j) stands on: one of the cell's with region `r`, else the nearest with it in the
-- cells around (a spawn on a mine floor that all counts for the next cell), else the cell's top one, else the nearest
-- around
local function NodeAt(g, i, j, x, y, r)
    local w = g.w
    local first = (i >= 0 and i < g.h and j >= 0 and j < w) and FirstOf(i * w + j) or nil
    local found
    local k = first
    while k and k <= nodes and nodeCell[k] == i * w + j do
        found = found or (nodeRegion[k] == r and k or nil)
        k = k + 1
    end
    if not found then
        local best, bestMatch = first and -1 or math.huge, false
        found = first
        for di = -1, 1 do
            for dj = -1, 1 do
                local ci, cj = i + di, j + dj
                local m = (ci >= 0 and ci < g.h and cj >= 0 and cj < w) and FirstOf(ci * w + cj) or nil
                while m and m <= nodes and nodeCell[m] == ci * w + cj do
                    local dx, dy = nodeX[m] - x, nodeY[m] - y
                    local d = dx * dx + dy * dy
                    local match = nodeRegion[m] == r
                    if (match and not bestMatch) or (match == bestMatch and d < best) then
                        found, best, bestMatch = m, d, match
                    end
                    m = m + 1
                end
            end
        end
    end
    return found
end

-- The node a target at (x, y) in grid g stands on, region r there: a spawn's own node where the build found that its
-- region alone gives another floor (Faranell on the Apothecarium's lower one); else NodeAt's
local function TargetNodeAt(g, x, y, r)
    local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
    local rx, ry = x - g.x0 * CELL, y - g.y0 * CELL
    local stands = rx % 1 == 0 and ry % 1 == 0 and spawnNode[rx * SPAWN_KEY + ry]
    local own
    if stands then
        -- its node's place in the node's cell, and which of the 3 x 3 cells around the spawn's that is
        local m, around = floor(stands / 9), stands % 9
        local cell = (i + floor(around / 3) - 1) * g.w + j + around % 3 - 1
        local first = FirstOf(cell)
        own = first and first + m <= nodes and nodeCell[first + m] == cell and first + m
    end
    return own or NodeAt(g, i, j, x, y, r)
end

-- The node the player stands on in grid cell (i, j), in a zone with rooms or indoor ground: the cell's node that fits
-- their room best (RoomFit), its region `r` breaking ties, then the top one; with none in the cell, the nearest
-- fitting best in the cells around. Elsewhere NodeAt's.
local function PlayerNodeAt(g, i, j, x, y, r)
    local found
    if rooms then
        local place, indoors = PlayerRoom()
        local w = g.w
        local best, bestD = -1, math.huge
        for di = -1, 1 do
            for dj = -1, 1 do
                local ci, cj = i + di, j + dj
                local own = di == 0 and dj == 0
                local m = (ci >= 0 and ci < g.h and cj >= 0 and cj < w) and FirstOf(ci * w + cj) or nil
                -- the cell's own nodes before any around it
                local bonus = own and 8 or 0
                while m and m <= nodes and nodeCell[m] == ci * w + cj do
                    local score = bonus + RoomFit(m, place, indoors) * 2 + (nodeRegion[m] == r and 1 or 0)
                    local dx, dy = nodeX[m] - x, nodeY[m] - y
                    local d = own and 0 or dx * dx + dy * dy
                    if score > best or (score == best and d < bestD) then
                        found, best, bestD = m, score, d
                    end
                    m = m + 1
                end
            end
        end
    else
        found = NodeAt(g, i, j, x, y, r)
    end
    return found
end

-- The player's node, followed along the links: where they stand (trackX, trackY) and the grid. Ground stacked in a
-- cell (a cave under a hill, a road under a bridge) is told apart by which of it they walked onto; only with nothing
-- to follow (a warp, a flight, a new zone) is it worked out from their region (NS.Regions, `locating` meanwhile),
-- and from the room they're in or whether they're indoors. A followed node indoors while they're out (or the other
-- way) for W.ROOM_SETTLE seconds, with one in the cell fitting their room wholly, is given up for that one: the
-- tracking began on the ground above (a warp's landing) or took the wrong layer on a ramp or at a mine's mouth.
-- Where the client gives the player's height (trackZ), that picks the layer instead (NodeByHeight).
local tracked, trackedGrid, trackX, trackY, trackZ, locating = nil, nil, nil, nil, nil, false
W.ROOM_SETTLE = 1.5
local misfitSince = nil
-- Counts the times the player's node became one no link leads to from the last (a lift, the layer put right): paths
-- and distances from the old one are worked out again
local jumps = 0

-- Whether node b is node a or linked to it, directly or through one node between
local function Near(a, b)
    local found = a == b
    for e = edgeFirst[a], edgeFirst[a + 1] - 1 do
        local m = edgeTo[e]
        found = found or m == b
        for f = edgeFirst[m], edgeFirst[m + 1] - 1 do
            found = found or edgeTo[f] == b
        end
    end
    return found
end

-- Whether a link joins nodes a and b
local function Linked(a, b)
    local found = false
    for e = edgeFirst[a], edgeFirst[a + 1] - 1 do
        found = found or edgeTo[e] == b
    end
    return found
end

-- The node the player at (x, y), in grid g's cell (i, j), walked onto from `last` (nil with nothing to follow), by the
-- links and by their room
local function NodeByLinks(map, g, i, j, x, y, last)
    local index = i * g.w + j
    local first = FirstOf(index)
    local pick
    local place, indoors = 0, false
    if rooms then
        place, indoors = PlayerRoom()
    end
    if last and nodeCell[last] == index then
        pick = last
    elseif last and first then
        -- of the cell's nodes linked to the last, the one fitting their room best, then one linked straight to it
        -- before one through a node between (where a mine's mouth meets the hill over it), then the top one
        local k, fit = first, -1
        while k <= nodes and nodeCell[k] == index do
            local f = Near(last, k) and (rooms and RoomFit(k, place, indoors) * 2 or 0)
                + (Linked(last, k) and 1 or 0) or -1
            if f > fit then
                pick, fit = k, f
            end
            k = k + 1
        end
    elseif last then
        -- a cell with no ground of its own (between polygons): still on the last while near it
        local dx, dy = nodeX[last] - x, nodeY[last] - y
        pick = dx * dx + dy * dy < W.OFF_PATH * W.OFF_PATH and last or nil
    end
    local misfit = false
    if pick and rooms and (nodeRoom[pick] % 2 == 1) ~= indoors then
        local k = first
        while k and k <= nodes and nodeCell[k] == index do
            misfit = misfit or RoomFit(k, place, indoors) == 3
            k = k + 1
        end
    end
    if misfit then
        local now = GetTime()
        misfitSince = misfitSince or now
        pick = now - misfitSince < W.ROOM_SETTLE and pick or nil
    end
    misfitSince = misfit and pick and misfitSince or nil
    if not pick then
        locating = true
        local _, r = NS.Regions.At(map, x, y, g.zone)
        locating = false
        pick = PlayerNodeAt(g, i, j, x, y, r)
    end
    return pick
end

-- What a node counts against it as the player's, in NodeByHeight: W.HEIGHT_COST for each yard it's off their height
-- past W.SLOPE (a node's height is its cell's mean), W.UNLINKED where no link leads to it from their last node (half
-- of it through a node between), up to 3 for another room, and a tenth of its distance. Nodes of the cells around are
-- looked at only when the cell's best counts more than W.AROUND (a mine floor that all counts for the next cell),
-- and count that much more.
W.SLOPE, W.HEIGHT_COST, W.UNLINKED, W.AROUND = 3, 2, 6, 10

local function HeightOff(n, z)
    local off = math.abs(nodeZ[n] - z) - W.SLOPE
    return off > 0 and off * W.HEIGHT_COST or 0
end

-- The node of grid cell `cell` with the least against it, `extra` for being in it counted in, and how much: `found`
-- and `best` where none beats that
local function BestInCell(cell, extra, x, y, z, last, place, indoors, found, best)
    local m = FirstOf(cell)
    while m and m <= nodes and nodeCell[m] == cell do
        local dx, dy = nodeX[m] - x, nodeY[m] - y
        local cost = extra + HeightOff(m, z) + sqrt(dx * dx + dy * dy) / 10
            + (rooms and 3 - RoomFit(m, place, indoors) or 0)
        if cost < best and last and m ~= last and not Linked(last, m) then
            cost = cost + (Near(last, m) and W.UNLINKED / 2 or W.UNLINKED)
        end
        if cost < best then
            found, best = m, cost
        end
        m = m + 1
    end
    return found, best
end

-- The node the player at (x, y), height z, stands on in grid g's cell (i, j) or the cells around, coming from `last`
local function NodeByHeight(g, i, j, x, y, z, last)
    local cell = i * g.w + j
    local found, best = nil, math.huge
    if last and nodeCell[last] == cell and HeightOff(last, z) == 0 then
        found = last
    else
        local place, indoors = 0, false
        if rooms then
            place, indoors = PlayerRoom()
        end
        found, best = BestInCell(cell, 0, x, y, z, last, place, indoors, found, best)
        if best > W.AROUND then
            for ci = i > 0 and i - 1 or 0, i < g.h - 1 and i + 1 or g.h - 1 do
                for cj = j > 0 and j - 1 or 0, j < g.w - 1 and j + 1 or g.w - 1 do
                    if ci ~= i or cj ~= j then
                        found, best = BestInCell(ci * g.w + cj, W.AROUND, x, y, z, last, place, indoors, found, best)
                    end
                end
            end
        end
    end
    return found
end

local function Follow(map, x, y, zone, z)
    local g = NS.Regions.GridAt(map, x, y, zone)
    local pick
    if g and g.rec[NODES] and #g.rec[NODES] > 0 then
        if grid ~= g then
            Unpack(g)
        end
        local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
        local last = trackedGrid == g and tracked or nil
        pick = heights and z and NodeByHeight(g, i, j, x, y, z, last) or NodeByLinks(map, g, i, j, x, y, last)
        if last and pick and pick ~= last and not Near(last, pick) then
            jumps = jumps + 1
        end
    end
    tracked, trackedGrid, trackX, trackY, trackZ = pick, pick and g or nil, x, y, heights and z or nil
end

-- Follows the player to (x, y) in zone `zone` of continent `map` (NS.Position, after NS.Regions.SetPlayer), at height
-- z where the client gives it; nothing to do where they haven't moved
function W.Track(map, x, y, zone, z)
    if x ~= trackX or y ~= trackY or (z and heights and z ~= trackZ) then
        Follow(map, x, y, zone, z)
    end
end

-- The region of the ground the player walked onto in grid g's cell (i, j) where they stand, or nil
function W.PlayerRegion(g, i, j)
    local r
    if not locating and tracked and trackedGrid == g and grid == g then
        local index = i * g.w + j
        local dx, dy = nodeX[tracked] - trackX, nodeY[tracked] - trackY
        -- in a cell around theirs when theirs has no ground, or by their height none of its own
        if nodeCell[tracked] == index
            or ((trackZ or not FirstOf(index)) and dx * dx + dy * dy < W.OFF_PATH * W.OFF_PATH) then
            r = nodeRegion[tracked]
        end
    end
    return r
end

-- For /qgps debug regions: the player's height and that of the ground they're taken to be on, or nil where the client
-- doesn't give it
function W.Heights()
    local known = tracked and trackZ
    return known and trackZ or nil, known and nodeZ[tracked] or nil
end

-- The search's state, kept between searches: best yards found to each node, the node before it, which search last
-- reached it and closed it, and the open nodes' heap (by yards so far plus the straight line on)
local cost, before, reached, closed = {}, {}, {}, {}
local heapNode, heapKey, heapSize = {}, {}, 0
local stamp = 0

local function Push(n, key)
    heapSize = heapSize + 1
    local c = heapSize
    while c > 1 do
        local p = floor(c / 2)
        if heapKey[p] <= key then
            break
        end
        heapNode[c], heapKey[c] = heapNode[p], heapKey[p]
        c = p
    end
    heapNode[c], heapKey[c] = n, key
end

local function Pop()
    local top = heapNode[1]
    local lastNode, lastKey = heapNode[heapSize], heapKey[heapSize]
    heapSize = heapSize - 1
    local c, size = 1, heapSize
    while true do
        local l = c * 2
        if l > size then
            break
        end
        if l < size and heapKey[l + 1] < heapKey[l] then
            l = l + 1
        end
        if lastKey <= heapKey[l] then
            break
        end
        heapNode[c], heapKey[c] = heapNode[l], heapKey[l]
        c = l
    end
    heapNode[c], heapKey[c] = lastNode, lastKey
    return top
end

local function Dist(a, b)
    local dx, dy = nodeX[a] - nodeX[b], nodeY[a] - nodeY[b]
    return sqrt(dx * dx + dy * dy)
end

-- The yards walked over the link between nodes a and b: the straight line, plus what a city's corners add
local function LinkYards(a, b)
    local extra = cornered and cornerExtra[a < b and a * 65536 + b or b * 65536 + a] or 0
    return Dist(a, b) + extra
end

-- The path found last, from its start: its points (the nodes and a city's link corners between them), the node each
-- is or follows, and the yards along it to each; and its bends, for drawing: the points kept where a straight line
-- from the last bend would stray W.BEND yards from it. walked holds the nodes found, from the start, while it's made.
local pathX, pathY, pathNode, along, pathCount = {}, {}, {}, {}, 0
local walked = {}
local bend, bends = {}, 0
W.BEND = 6

-- Whether the path's points between places a and c all lie within W.BEND yards of the line between those two
local function Straight(a, c)
    local ax, ay = pathX[a], pathY[a]
    local dx, dy = pathX[c] - ax, pathY[c] - ay
    local len = sqrt(dx * dx + dy * dy)
    local fits = true
    for k = a + 1, c - 1 do
        local px, py = pathX[k] - ax, pathY[k] - ay
        local off = len > 0 and math.abs(px * dy - py * dx) / len or sqrt(px * px + py * py)
        fits = fits and off <= W.BEND
    end
    return fits
end

local function Simplify()
    bends = 1
    bend[1] = 1
    local a = 1
    while a < pathCount do
        local b = a + 1
        while b < pathCount and Straight(a, b + 1) do
            b = b + 1
        end
        bends = bends + 1
        bend[bends] = b
        a = b
    end
end

-- Whether (x, y) on node n can be on the player's floor: where their height is known, n's no more than W.STEP yards off
-- it plus W.RISE for each yard to the point (a ramp two links long joins a mine's floors)
W.STEP, W.RISE = 8, 0.5
local function OneFloor(n, x, y)
    local dx, dy = x - trackX, y - trackY
    return not trackZ or math.abs(nodeZ[n] - trackZ) <= W.STEP + W.RISE * sqrt(dx * dx + dy * dy)
end

-- Whether the way from the player, on node a, to (x, y) on node b is the straight line: one region, two links apart or
-- fewer, one floor
local function Beside(a, b, x, y)
    return nodeRegion[a] == nodeRegion[b] and Near(a, b) and OneFloor(b, x, y)
end

-- A node to start from, at `c` yards from the player
local function Seed(n, c, to)
    if reached[n] ~= stamp or c < cost[n] then
        cost[n], before[n], reached[n] = c, nil, stamp
        Push(n, c + Dist(n, to))
    end
end

-- A node to start from when it's of the region and floor of the player's node `from` and in their cell `cell` or one
-- next to it, at its straight line from the player at (x, y)
local function SeedNear(n, from, cell, x, y, to)
    local w = grid.w
    local d = nodeCell[n] - cell
    local di, dj = floor((d + 1) / w), (d + 1) % w - 1
    if nodeRegion[n] == nodeRegion[from] and di >= -1 and di <= 1 and dj <= 1 and OneFloor(n, nodeX[n], nodeY[n]) then
        local dx, dy = nodeX[n] - x, nodeY[n] - y
        Seed(n, sqrt(dx * dx + dy * dy), to)
    end
end

-- Searches from the player at (x, y), on node `from`, to node `to`; fills the path and returns whether one was found.
-- The walk may start at from or a node two links from it or nearer, of its region and in the cells around the
-- player's, at its straight line from the player: starting at from itself made a zigzag near them (at Jaedenar, 22
-- yards one way and 19 another, where the line from the player was open).
local function Search(from, to, x, y)
    stamp = stamp + 1
    heapSize = 0
    local cell = (floor(x / CELL) - grid.x0) * grid.w + floor(y / CELL) - grid.y0
    -- (not in a city with corners: the straight line there can cross a wall)
    for e = edgeFirst[from], cornered and edgeFirst[from] - 1 or edgeFirst[from + 1] - 1 do
        local m = edgeTo[e]
        for f = edgeFirst[m], edgeFirst[m + 1] - 1 do
            SeedNear(edgeTo[f], from, cell, x, y, to)
        end
        SeedNear(m, from, cell, x, y, to)
    end
    local dx, dy = nodeX[from] - x, nodeY[from] - y
    Seed(from, sqrt(dx * dx + dy * dy), to)
    local expanded, found = 0, false
    while heapSize > 0 and not found and expanded < W.MAX_EXPAND do
        local n = Pop()
        if closed[n] ~= stamp then
            closed[n] = stamp
            expanded = expanded + 1
            found = n == to
            for e = edgeFirst[n], edgeFirst[n + 1] - 1 do
                local m = edgeTo[e]
                local c = cost[n] + LinkYards(n, m)
                if closed[m] ~= stamp and (reached[m] ~= stamp or c < cost[m]) then
                    cost[m], before[m], reached[m] = c, n, stamp
                    Push(m, c + Dist(m, to))
                end
            end
        end
    end
    pathCount = 0
    if found then
        local n, count = to, 0
        while n do
            count = count + 1
            n = before[n]
        end
        n = to
        for k = count, 1, -1 do
            walked[k] = n
            n = before[n]
        end
        -- the points: each node, after the corners of the link from the one before
        for k = 1, count do
            local b = walked[k]
            local a = k > 1 and walked[k - 1] or nil
            local key = a and (a < b and a * 65536 + b or b * 65536 + a)
            local first, many = key and cornerFirst[key], key and cornerCount[key] or 0
            for s = 1, many do
                local at = a < b and first + s - 1 or first + many - s
                pathCount = pathCount + 1
                pathX[pathCount], pathY[pathCount], pathNode[pathCount] = cornerX[at], cornerY[at], a
            end
            pathCount = pathCount + 1
            pathX[pathCount], pathY[pathCount], pathNode[pathCount] = nodeX[b], nodeY[b], b
        end
        along[1] = 0
        for k = 2, pathCount do
            local dx, dy = pathX[k] - pathX[k - 1], pathY[k] - pathY[k - 1]
            along[k] = along[k - 1] + sqrt(dx * dx + dy * dy)
        end
        Simplify()
    end
    return found
end

-- The walk from the player's node to every node within W.REACH yards on foot, for the distances from the player
-- (NS.Regions' yards from the player go this way where it reaches): searched again once the player has moved
-- W.SPREAD_MOVE yards onto another node, at most every W.SPREAD_EVERY seconds
W.REACH, W.SPREAD_MOVE, W.SPREAD_EVERY = 2000, 60, 2
local spreadYards, spreadReached, spreadClosed, spreadStamp = {}, {}, {}, 0
local spreadFrom, spreadGrid, spreadAt, spreadX, spreadY, spreadJumps = nil, nil, -math.huge, 0, 0, 0

local function Spread(from)
    spreadStamp = spreadStamp + 1
    heapSize = 0
    spreadYards[from], spreadReached[from] = 0, spreadStamp
    Push(from, 0)
    while heapSize > 0 do
        local n = Pop()
        if spreadClosed[n] ~= spreadStamp then
            spreadClosed[n] = spreadStamp
            local d = spreadYards[n]
            for e = edgeFirst[n], d < W.REACH and edgeFirst[n + 1] - 1 or 0 do
                local m = edgeTo[e]
                local c = d + LinkYards(n, m)
                if spreadClosed[m] ~= spreadStamp and (spreadReached[m] ~= spreadStamp or c < spreadYards[m]) then
                    spreadYards[m], spreadReached[m] = c, spreadStamp
                    Push(m, c)
                end
            end
        end
    end
end

-- Yards on foot from the player to (x, y) in grid g, region r there, or nil where the walk doesn't reach
function W.FromPlayer(g, x, y, r)
    local yards
    if tracked and trackedGrid == g and grid == g then
        local now = GetTime()
        local mx, my = trackX - spreadX, trackY - spreadY
        local moved = spreadJumps ~= jumps or mx * mx + my * my > W.SPREAD_MOVE * W.SPREAD_MOVE
        local stale = spreadGrid ~= g or (spreadFrom ~= tracked and moved and now - spreadAt > W.SPREAD_EVERY)
        if stale then
            Spread(tracked)
            spreadFrom, spreadGrid, spreadAt, spreadX, spreadY = tracked, g, now, trackX, trackY
            spreadJumps = jumps
        end
        local to = TargetNodeAt(g, x, y, r)
        local sx, sy = x - trackX, y - trackY
        -- on the player's node or two links from it, the straight line: the way through the nodes and from where the
        -- search started (up to W.SPREAD_MOVE behind) would swamp a spawn 10 yards off
        if to and Beside(tracked, to, x, y) then
            yards = sqrt(sx * sx + sy * sy)
        elseif to and spreadClosed[to] == spreadStamp then
            local ax, ay = nodeX[spreadFrom] - trackX, nodeY[spreadFrom] - trackY
            local bx, by = nodeX[to] - x, nodeY[to] - y
            yards = sqrt(ax * ax + ay * ay) + spreadYards[to] + sqrt(bx * bx + by * by)
        end
    end
    return yards
end

-- What the path was found for, where along it the player was last (the nearest node, and the yards along the path to
-- the nearest point on the legs either side of it), and when it was last searched
local goalX, goalY, goalGrid, progress, placeAlong, searchedAt = nil, nil, nil, 1, 0, -math.huge
-- where the player was at that search: a path is searched again once they've walked W.RESEARCH_YARDS from there
local searchX, searchY, searchJumps = 0, 0, 0

-- The point of the path's legs either side of point `progress` nearest (x, y): its yards along the path and from
-- (x, y). A node behind the player (the walk's nodes sit up to 20 yards from them) then isn't walked back to.
local function OnPath(x, y)
    local nx, ny = pathX[progress] - x, pathY[progress] - y
    local bestS, bestD = along[progress], nx * nx + ny * ny
    for k = progress > 1 and progress - 1 or 1, progress < pathCount and progress or 0 do
        local ax, ay = pathX[k], pathY[k]
        local dx, dy = pathX[k + 1] - ax, pathY[k + 1] - ay
        local len2 = dx * dx + dy * dy
        local t = len2 > 0 and ((x - ax) * dx + (y - ay) * dy) / len2 or 0
        t = t < 0 and 0 or (t > 1 and 1 or t)
        local qx, qy = ax + dx * t - x, ay + dy * t - y
        local d = qx * qx + qy * qy
        if d < bestD then
            bestS, bestD = along[k] + t * (along[k + 1] - along[k]), d
        end
    end
    return bestS, sqrt(bestD)
end

-- The line the map and minimap draw from the player at (x, y) to the target (W.WayPoints), and the point where it
-- first leaves a circle of `look` yards around the player, or nil when it never does. On the line that's along it;
-- off it, the line's first leg runs back onto the path; at a bend the point turns with the line, not before.
local line = {}
local function Pursue(x, y, tx, ty, look)
    line[1], line[2] = x, y
    local n = W.WayPoints(line, 2, x, y, tx, ty)
    line[n + 1], line[n + 2], n = tx, ty, n + 2
    local l2 = look * look
    for k = 3, n, 2 do
        local bx, by = line[k], line[k + 1]
        local ex, ey = bx - x, by - y
        if ex * ex + ey * ey > l2 then
            local ax, ay = line[k - 2], line[k - 1]
            local dx, dy = bx - ax, by - ay
            local fx, fy = ax - x, ay - y
            local a, b, c = dx * dx + dy * dy, 2 * (fx * dx + fy * dy), fx * fx + fy * fy - l2
            local disc = b * b - 4 * a * c
            local t = a > 0 and (-b + sqrt(disc > 0 and disc or 0)) / (2 * a) or 1
            t = t < 0 and 0 or (t > 1 and 1 or t)
            return ax + dx * t, ay + dy * t
        end
    end
    return nil
end

-- Where the arrow points from (x, y) toward (tx, ty), both in zone `zone` of continent `map`: where the drawn line
-- leaves W.LOOK yards around the player (Pursue), and the yards of the whole walk; nil where there's no walk graph,
-- no path, or the line stays within W.LOOK (the arrow then points at the target itself).
function W.Ahead(map, x, y, tx, ty, zone)
    W.Track(map, x, y, zone)
    local g, r = NS.Regions.At(map, x, y, zone)
    local gb, rb = nil, nil
    if g then
        gb, rb = NS.Regions.At(map, tx, ty, g.zone)
    end
    local ax, ay, yards
    if g and gb == g and g.rec[NODES] and #g.rec[NODES] > 0 then
        if grid ~= g then
            Unpack(g)
            goalGrid = nil
        end
        local now = GetTime()
        local same = goalGrid == g and goalX == tx and goalY == ty
        -- where along the path the player is: the nearest of its nodes from the last place on, their height counted
        -- where it's known (a path that comes back over itself)
        local near, nearD = progress, math.huge
        local z = trackedGrid == g and trackZ or nil
        for k = same and progress or 1, same and pathCount or 0 do
            local dx, dy, dz = pathX[k] - x, pathY[k] - y, z and HeightOff(pathNode[k], z) or 0
            local d = dx * dx + dy * dy + dz * dz
            if d < nearD then
                near, nearD = k, d
            end
        end
        -- searched again for a new target at once; off the path, with none found, or walked W.RESEARCH_YARDS since,
        -- at most every W.RESEARCH
        local off = pathCount == 0 or nearD > W.OFF_PATH * W.OFF_PATH
        local sx, sy = x - searchX, y - searchY
        local moved = searchJumps ~= jumps or sx * sx + sy * sy > W.RESEARCH_YARDS * W.RESEARCH_YARDS
        if not same or ((off or moved) and now - searchedAt > W.RESEARCH) then
            searchX, searchY, searchJumps = x, y, jumps
            local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
            local from = trackedGrid == g and tracked or NodeAt(g, i, j, x, y, r)
            local to = TargetNodeAt(g, tx, ty, rb)
            searchedAt, goalGrid, goalX, goalY = now, g, tx, ty
            near = 1
            if not (from and to and Search(from, to, x, y)) then
                pathCount = 0
            end
        end
        progress = near
        if pathCount > 0 then
            local p = pathNode[progress]
            local fromPath
            placeAlong, fromPath = OnPath(x, y)
            local last = pathNode[pathCount]
            local ex, ey = tx - pathX[pathCount], ty - pathY[pathCount]
            yards = fromPath + along[pathCount] - placeAlong + sqrt(ex * ex + ey * ey)
            if Beside(p, last, tx, ty) then
                local sx, sy = tx - x, ty - y
                yards = sqrt(sx * sx + sy * sy)
            end
            ax, ay = Pursue(x, y, tx, ty, W.LOOK)
        end
    end
    return ax, ay, yards
end

-- For the map and minimap lines: when the path the arrow follows runs from the player at (ax, ay) to the stop at
-- (bx, by) (its target, the stop's nearest, within W.STOP_NEAR yards of it), its bends from the player's place on it,
-- written into `pts` from index n + 1 as x, y pairs, each through `project` when given (points off the map left out).
-- Returns the new n, whether any number changed, and whether the path was used. Makes no garbage.
W.STOP_NEAR = 200
-- Each bend is drawn as a curve starting up to W.ROUND yards before it and ending as far after (half a shorter leg at
-- most), through W.CURVE points
W.ROUND, W.CURVE = 12, 4

local function Put(pts, n, changed, x, y, project)
    if project then
        x, y = project(x, y)
    end
    if x then
        changed = changed or pts[n + 1] ~= x or pts[n + 2] ~= y
        pts[n + 1], pts[n + 2], n = x, y, n + 2
    end
    return n, changed
end

-- The bend at (cx, cy) between (px, py) and (qx, qy), rounded: a curve from the leg in to the leg out, with the
-- corner as its control point
local function Round(pts, n, changed, px, py, cx, cy, qx, qy, project)
    local ix, iy, ox, oy = px - cx, py - cy, qx - cx, qy - cy
    local li, lo = sqrt(ix * ix + iy * iy), sqrt(ox * ox + oy * oy)
    local r = math.min(W.ROUND, li / 2, lo / 2)
    if r < 1 then
        return Put(pts, n, changed, cx, cy, project)
    end
    local sx, sy = cx + ix / li * r, cy + iy / li * r
    local ex, ey = cx + ox / lo * r, cy + oy / lo * r
    for s = 0, W.CURVE - 1 do
        local t = s / (W.CURVE - 1)
        local u = 1 - t
        n, changed = Put(pts, n, changed, u * u * sx + 2 * u * t * cx + t * t * ex,
            u * u * sy + 2 * u * t * cy + t * t * ey, project)
    end
    return n, changed
end

function W.WayPoints(pts, n, ax, ay, bx, by, project)
    local gx, gy = (goalX or 0) - bx, (goalY or 0) - by
    local used = pathCount > 0 and goalGrid == grid and ax == trackX and ay == trackY
        and gx * gx + gy * gy < W.STOP_NEAR * W.STOP_NEAR
    local changed = false
    -- each bend is drawn once the point after it is known; the last one bends toward the stop
    local px, py, cx, cy = ax, ay, nil, nil
    for b = 1, used and bends or 0 do
        local k = bend[b]
        if along[k] > placeAlong then
            local x, y = pathX[k], pathY[k]
            if cx then
                n, changed = Round(pts, n, changed, px, py, cx, cy, x, y, project)
                px, py = cx, cy
            end
            cx, cy = x, y
        end
    end
    if cx then
        n, changed = Round(pts, n, changed, px, py, cx, cy, bx, by, project)
    end
    return n, changed, used
end

-- For tests: forget the zone unpacked, the player's node and the path
function W.Reset()
    grid, nodes, pathCount, goalGrid, progress, placeAlong, searchedAt = nil, 0, 0, nil, 1, 0, -math.huge
    tracked, trackedGrid, trackX, trackY, trackZ, spreadGrid, spreadFrom = nil, nil, nil, nil, nil, nil, nil
    misfitSince = nil
end
