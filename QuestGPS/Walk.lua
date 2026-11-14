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
local LAYERS, NODES = 14, 15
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

-- How far ahead along the path the arrow points, in yards
W.AHEAD = 40
-- Yards from the path that count as having left it, and the seconds between searches made for that
W.OFF_PATH, W.RESEARCH = 45, 1
-- Nodes a search looks at before giving up (a zone has some thousands)
W.MAX_EXPAND = 40000

-- The unpacked zone: each node's cell (its index in the grid), x, y and region, and its links (edgeFirst[n] up to
-- edgeFirst[n + 1] - 1 in edgeTo)
local grid, nodes = nil, 0
local nodeCell, nodeX, nodeY, nodeRegion = {}, {}, {}, {}
local edgeFirst, edgeTo, fill = {}, {}, {}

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
                    local which = 1
                    if count > 1 then
                        which = VALUE[byte(packed, pos)]
                        pos = pos + 1
                    end
                    for m = 0, (first and count or 0) - 1 do
                        if m < 6 and floor(which / 2 ^ m) % 2 == 1 then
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
    grid = g
end

-- The node a point in grid cell (i, j) stands on: one of the cell's with region `r`, else the cell's top one, else
-- the nearest in the cells around (with region `r` first)
local function NodeAt(g, i, j, x, y, r)
    local w = g.w
    local first = (i >= 0 and i < g.h and j >= 0 and j < w) and FirstOf(i * w + j) or nil
    local found
    local k = first
    while k and k <= nodes and nodeCell[k] == i * w + j do
        found = found or (nodeRegion[k] == r and k or nil)
        k = k + 1
    end
    found = found or first
    if not found then
        local best, bestMatch = math.huge, false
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

-- The path found last, from its start: its nodes and the yards along it to each
local path, along, pathCount = {}, {}, 0

-- Searches from node `from` to node `to`; fills the path and returns whether one was found
local function Search(from, to)
    stamp = stamp + 1
    heapSize = 0
    cost[from], before[from], reached[from] = 0, nil, stamp
    Push(from, Dist(from, to))
    local expanded, found = 0, false
    while heapSize > 0 and not found and expanded < W.MAX_EXPAND do
        local n = Pop()
        if closed[n] ~= stamp then
            closed[n] = stamp
            expanded = expanded + 1
            found = n == to
            for e = edgeFirst[n], edgeFirst[n + 1] - 1 do
                local m = edgeTo[e]
                local c = cost[n] + Dist(n, m)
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
            path[k] = n
            n = before[n]
        end
        pathCount = count
        along[1] = 0
        for k = 2, count do
            along[k] = along[k - 1] + Dist(path[k - 1], path[k])
        end
    end
    return found
end

-- What the path was found for, where along it the player was last, and when it was last searched
local goalX, goalY, goalGrid, progress, searchedAt = nil, nil, nil, 1, -math.huge

-- Where the arrow points from (x, y) toward (tx, ty), both in zone `zone` of continent `map`: a point W.AHEAD yards
-- along the walk, and the yards of the whole walk; nil where there's no walk graph, no path, or the target is
-- nearer than W.AHEAD along it (the arrow then points at the target itself).
function W.Ahead(map, x, y, tx, ty, zone)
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
        -- where along the path the player is: the nearest of its nodes from the last place on
        local near, nearD = progress, math.huge
        for k = same and progress or 1, same and pathCount or 0 do
            local dx, dy = nodeX[path[k]] - x, nodeY[path[k]] - y
            local d = dx * dx + dy * dy
            if d < nearD then
                near, nearD = k, d
            end
        end
        -- searched again for a new target at once; off the path, or with none found, at most every W.RESEARCH
        local off = pathCount == 0 or nearD > W.OFF_PATH * W.OFF_PATH
        if not same or (off and now - searchedAt > W.RESEARCH) then
            local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
            local from = NodeAt(g, i, j, x, y, r)
            local to = NodeAt(g, floor(tx / CELL) - g.x0, floor(ty / CELL) - g.y0, tx, ty, rb)
            searchedAt, goalGrid, goalX, goalY = now, g, tx, ty
            near = 1
            if not (from and to and Search(from, to)) then
                pathCount = 0
            end
        end
        progress = near
        if pathCount > 0 then
            local p = path[progress]
            local dx, dy = nodeX[p] - x, nodeY[p] - y
            local last = path[pathCount]
            local ex, ey = tx - nodeX[last], ty - nodeY[last]
            yards = sqrt(dx * dx + dy * dy) + along[pathCount] - along[progress] + sqrt(ex * ex + ey * ey)
            -- the point AHEAD yards on, from the player's place on the path
            local want = along[progress] + W.AHEAD
            local k = progress
            while k < pathCount and along[k + 1] < want do
                k = k + 1
            end
            if k < pathCount then
                local a, b = path[k], path[k + 1]
                local f = (want - along[k]) / (along[k + 1] - along[k])
                ax, ay = nodeX[a] + (nodeX[b] - nodeX[a]) * f, nodeY[a] + (nodeY[b] - nodeY[a]) * f
            end
        end
    end
    return ax, ay, yards
end

-- For tests: forget the zone unpacked and the path
function W.Reset()
    grid, nodes, pathCount, goalGrid, progress, searchedAt = nil, 0, 0, nil, 1, -math.huge
end
