local _, NS = ...

-- Ways on foot inside a zone, around cliffs and drops: the build splits a zone's ground into regions where walking
-- goes about straight (tools/regions.py), joined at connection points (a ramp, a road down a ridge, a cave mouth)
-- whose walking distances it measured. In one region the way is the straight line; between two it goes through
-- their connection points. NS.Data.regions[map] lists the zones that have them (docs/DATA.md).

local RG = {}
NS.Regions = RG

local floor, sqrt, byte, huge = math.floor, math.sqrt, string.byte, math.huge
-- The packing's constants, as tools/regions.py writes them
local CELL, CONN_UNIT, EXCESS_UNIT, HEIGHT_UNIT, HEIGHT_FLOOR = 30, 4, 8, 2, -2000
local ZONE, X0, Y0, WIDTH, HEIGHT, CELLS, CONNS, WALKS, HEIGHTS = 1, 2, 3, 4, 5, 6, 7, 8, 9
local CAVE_CELLS, LOW_SPAWNS, CUT_OFF, SPLIT, SPAWN_NODES = 10, 11, 12, 13, 19
-- A split cell's sub-cells: SUB x SUB of them, SUB_YARDS a side
local SUB, SUB_YARDS = 3, 10
-- A spawn's key in a grid's lowSpawn: its yards from the grid's corner, x times this plus y
local LOW_KEY = 262144
local SMALL, ONE_MORE, TWO_MORE, ROW_END = 62, byte("+"), byte("/"), byte(".")

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local VALUE = {}
for i = 1, #ALPHABET do
    VALUE[byte(ALPHABET, i)] = i - 1
end

-- A whole number packed in three characters
local function Letters(v)
    local a, b, c = floor(v / 4096) + 1, floor(v / 64) % 64 + 1, v % 64 + 1
    return ALPHABET:sub(a, a) .. ALPHABET:sub(b, b) .. ALPHABET:sub(c, c)
end

local function Two(s, i)
    local a, b = byte(s, i, i + 1)
    return VALUE[a] * 64 + VALUE[b]
end

-- A packed number at s[i] and where the next thing starts: one character below SMALL, "+" and one more for the
-- next 64, "/" and two more above
local function Num(s, i)
    local c = byte(s, i)
    local v, nxt
    if c == ONE_MORE then
        v, nxt = SMALL + VALUE[byte(s, i + 1)], i + 2
    elseif c == TWO_MORE then
        v, nxt = SMALL + 64 + Two(s, i + 1), i + 3
    else
        v, nxt = VALUE[c], i + 1
    end
    return v, nxt
end

local function Dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return sqrt(dx * dx + dy * dy)
end

-- Per continent, built at first use: each zone's grid { zone, x0, y0, w, h, cells, rows (where each row starts in
-- cells), n connections with their x, y, two regions (ra, rb) and place among each region's (pa, pb, from 0),
-- regFirst and regCount (where each region's connections start in regConn, ascending, and how many), regPair (where
-- its walks start in `walk`), walk (two bytes a pair: the excess over the straight line, NO_WAY for none),
-- heights }. Flat arrays and a string rather than a table per connection: a zone takes a fifth of
-- the memory.
local grids = {}
-- The zones set up and when each was last looked up in (the game time of the player's last position, RG.SetPlayer):
-- as another is set up, those not looked up in for RG.IDLE seconds are let go (Settle, below), set up again from
-- their data if needed. Not a count: a quest log's distances look up a dozen zones on every refresh.
RG.IDLE = 300
local readyGrids, now, Settle = {}, 0, nil
local NO_WAY = 65535

-- The walks the build keeps, for each region in turn between every two of its connections (the straight line
-- between the two, plus the excess packed in EXCESS_UNIT yards; "/" for no way), into two bytes a pair
local function Link(g, walks)
    local pos, out, pair = 1, {}, 1
    for r = 1, #g.heights / 2 do
        local k = g.regCount[r] or 0
        g.regPair[r] = pair
        for _ = 1, k * (k - 1) / 2 do
            local c, excess = byte(walks, pos), NO_WAY
            if c == ONE_MORE then
                excess, pos = Two(walks, pos + 1), pos + 3
            elseif c == TWO_MORE then
                pos = pos + 1
            else
                excess, pos = VALUE[c], pos + 1
            end
            out[#out + 1] = string.char(floor(excess / 256), excess % 256)
            pair = pair + 2
        end
    end
    g.walk = table.concat(out)
end

-- The walk between the connections at places a and b (from 0) of region r's, or nil for no way
local function Walk(g, r, a, b)
    if a > b then
        a, b = b, a
    end
    local k = g.regCount[r]
    local at = g.regPair[r] + 2 * (a * k - a * (a + 1) / 2 + b - a - 1)
    local hi, lo = byte(g.walk, at, at + 1)
    local excess = hi * 256 + lo
    local i, j = g.regConn[g.regFirst[r] + a], g.regConn[g.regFirst[r] + b]
    return excess ~= NO_WAY and Dist(g.cx[i], g.cy[i], g.cx[j], g.cy[j]) + excess * EXCESS_UNIT or nil
end
local function Grids(map)
    local list = grids[map]
    if list == nil then
        list = {}
        for _, rec in ipairs(NS.Data.regions and NS.Data.regions[map] or {}) do
            list[#list + 1] = { map = map, zone = rec[ZONE], x0 = rec[X0], y0 = rec[Y0], w = rec[WIDTH], h = rec[HEIGHT],
                rec = rec }
        end
        grids[map] = list
    end
    return list
end

-- The rest of a grid, made the first time a point is looked up in it, so only zones the player goes to take memory
local function Ready(g)
    local rec = g.rec
    g.cells, g.heights, g.rows, g.cx, g.cy, g.ra, g.rb = rec[CELLS], rec[HEIGHTS], {}, {}, {}, {}, {}
    g.pa, g.pb, g.regFirst, g.regCount, g.regConn, g.regPair = {}, {}, {}, {}, {}, {}
    -- each row is runs of a region and a length, ended early by ROW_END where the rest has no ground
    local cells, pos, col, row = g.cells, 1, 0, 1
    g.rows[1] = 1
    while pos <= #cells do
        if byte(cells, pos) == ROW_END then
            col, pos = g.w, pos + 1
        else
            local _, nxt = Num(cells, pos)
            local run
            run, pos = Num(cells, nxt)
            col = col + run + 1
        end
        if col >= g.w then
            row, col = row + 1, 0
            g.rows[row] = pos
        end
    end
    -- each connection: x and y from the grid's corner, its first region after the last one's, its second after that
    local conns, prevA = rec[CONNS], 0
    local x0, y0, i = g.x0 * CELL, g.y0 * CELL, 0
    pos = 1
    while pos <= #conns do
        i = i + 1
        g.cx[i], g.cy[i] = x0 + Two(conns, pos) * CONN_UNIT, y0 + Two(conns, pos + 2) * CONN_UNIT
        local da, db
        da, pos = Num(conns, pos + 4)
        db, pos = Num(conns, pos)
        g.ra[i] = prevA + da
        g.rb[i], prevA = g.ra[i] + 1 + db, g.ra[i]
        g.pa[i] = g.regCount[g.ra[i]] or 0
        g.regCount[g.ra[i]] = g.pa[i] + 1
        g.pb[i] = g.regCount[g.rb[i]] or 0
        g.regCount[g.rb[i]] = g.pb[i] + 1
    end
    g.n = i
    -- each region's connections in a row of regConn, ascending
    local at = 1
    for r = 1, #g.heights / 2 do
        g.regFirst[r] = at
        at = at + (g.regCount[r] or 0)
    end
    for c = 1, g.n do
        g.regConn[g.regFirst[g.ra[c]] + g.pa[c]] = c
        g.regConn[g.regFirst[g.rb[c]] + g.pb[c]] = c
    end
    Link(g, rec[WALKS])
    -- under the ground: cave floors' regions by cell (CaveCells, read the first time the player is indoors there),
    -- and spawns standing on a lower layer than their cell's top, by their yards from the grid's corner
    g.caves, g.lowSpawn, g.ground = rec[CAVE_CELLS] or "", {}, {}
    local lows = rec[LOW_SPAWNS] or ""
    pos = 1
    while pos <= #lows do
        local rx = VALUE[byte(lows, pos)] * 4096 + Two(lows, pos + 1)
        local ry = VALUE[byte(lows, pos + 3)] * 4096 + Two(lows, pos + 4)
        g.lowSpawn[rx * LOW_KEY + ry], pos = Num(lows, pos + 6)
    end
    -- regions no one walks to (a mesa top), each counted on from the last
    g.cutoff = {}
    local cut, region = rec[CUT_OFF] or "", 0
    pos = 1
    while pos <= #cut do
        local step
        step, pos = Num(cut, pos)
        region = region + step
        g.cutoff[region] = true
    end
    -- cells split in sub-cells (a cliff's top and foot): where each one's sub-cells start, by the cell's index
    -- (counted on from the last); one other region and a mask of its sub-cells, or 0 and every sub-cell's region
    g.split, g.splitText = {}, rec[SPLIT] or ""
    local split, index = g.splitText, 0
    pos = 1
    while pos <= #split do
        local step, other
        step, pos = Num(split, pos)
        index = index + step
        g.split[index] = pos
        other, pos = Num(split, pos)
        if other > 0 then
            pos = pos + 2
        else
            for _ = 1, SUB * SUB do
                local _, nxt = Num(split, pos)
                pos = nxt
            end
        end
    end
end

-- Grid g's cave floors' regions by cell index (counted on from the last in the data), read once
function RG.CaveCells(g)
    local cells = g.caveCell
    if not cells then
        cells = {}
        local caves, index, pos = g.caves, 0, 1
        while pos <= #caves do
            local step, region
            step, pos = Num(caves, pos)
            region, pos = Num(caves, pos)
            index = index + step
            -- region 0 only steps over a long gap
            cells[index] = region > 0 and region or nil
        end
        g.caveCell = cells
    end
    return cells
end

-- The region of cell (i, j) of grid g, 0 for none: its row's runs, read in place
local function CellOf(g, i, j)
    local cells, pos, col = g.cells, g.rows[i + 1], 0
    local last = g.rows[i + 2] or (#cells + 1)
    while pos < last do
        -- the packed region and length, read here rather than by Num: the route planner looks cells up deep in
        -- other calls
        local c = byte(cells, pos)
        local region, run = 0, 0
        if c == ONE_MORE then
            region, pos = SMALL + VALUE[byte(cells, pos + 1)], pos + 2
        elseif c == TWO_MORE then
            region, pos = SMALL + 64 + Two(cells, pos + 1), pos + 3
        elseif c ~= ROW_END then
            region, pos = VALUE[c], pos + 1
        else
            pos = last
        end
        local l = pos < last and byte(cells, pos) or nil
        if l == ONE_MORE then
            run, pos = SMALL + VALUE[byte(cells, pos + 1)] + 1, pos + 2
        elseif l == TWO_MORE then
            run, pos = SMALL + 64 + Two(cells, pos + 1) + 1, pos + 3
        elseif l then
            run, pos = VALUE[l] + 1, pos + 1
        end
        if j < col + run then
            return region
        end
        col = col + run
    end
    return 0
end

-- The region at (rx, ry) yards from grid g's corner, in its cell (i, j): the sub-cell's where the cell is split,
-- else the cell's
local function PointOf(g, i, j, rx, ry)
    local r = CellOf(g, i, j)
    local pos = g.split[i * g.w + j]
    if pos then
        local text = g.splitText
        local a = floor((rx - i * CELL) / SUB_YARDS)
        local b = floor((ry - j * CELL) / SUB_YARDS)
        local k = (a < SUB and a or SUB - 1) * SUB + (b < SUB and b or SUB - 1)
        local other, at = Num(text, pos)
        local sub = 0
        if other > 0 then
            sub = floor(Two(text, at) / 2 ^ k) % 2 == 1 and other or 0
        else
            for _ = 1, k do
                local _, nxt = Num(text, at)
                at = nxt
            end
            sub = Num(text, at)
        end
        r = sub > 0 and sub or r
    end
    return r
end

-- The player's region where their cell's top is ground no one walks to (rock over a cave with no cave map, such as
-- Shadow Hold under Jaedenar): the region of the nearest spawn standing under its cell's top within RG.GROUND
-- yards, else the nearest cell's around that isn't cut off. Kept per cell; `r` when there's none.
RG.GROUND = 60
local function PlayerGround(g, i, j, rx, ry, r)
    local key = i * g.w + j
    local ground = g.ground[key]
    if not ground then
        local best = RG.GROUND
        ground = r
        for k, lr in pairs(g.lowSpawn) do
            local d = Dist(rx, ry, floor(k / LOW_KEY), k % LOW_KEY)
            if d < best and not g.cutoff[lr] then
                best, ground = d, lr
            end
        end
        local reach = ground == r and floor(RG.GROUND / CELL) or 0
        best = huge
        for di = -reach, reach do
            for dj = -reach, reach do
                local ci, cj = i + di, j + dj
                local cr = ci >= 0 and ci < g.h and cj >= 0 and cj < g.w and CellOf(g, ci, cj) or 0
                local d = di * di + dj * dj
                if cr > 0 and not g.cutoff[cr] and d < best then
                    best, ground = d, cr
                end
            end
        end
        g.ground[key] = ground
    end
    return ground
end

-- Where the player is, and whether they're in a cave (on one of WDM's cave maps): their own position reads the cave
-- floor's region where the cell has one. NS.Position sets it.
local playerX, playerY, playerInCave
-- The connection the player last reached (RG.Lead) and the regions it joins: a walk on past it often crosses cells
-- of the region left behind, which would lead back to it, so the player counts as across it while within
-- RG.PASSED yards of it and the cells read the side they came from
local passedGrid, passedConn, passedFrom, passedTo
RG.PASSED = 250
function RG.SetPlayer(x, y, inCave)
    playerX, playerY, playerInCave, now = x, y, inCave, GetTime()
end

-- Zones wholly under another's ground, by the height in yards no ground of theirs reaches: Undercity under the ruins
-- of Lordaeron (Tirisfal's). Their cells' top is the ruins, so every point looked up in them, the player and a warp's
-- landing included, reads the floor below. Where the data has no floor under a cell, the nearest floor around is
-- taken: part of the Royal Quarter read the ruins, 2,200 yards' walk from Sylvanas, so the route warped away.
RG.UNDERGROUND = { [1497] = 0 }
-- Cells around (each way) searched for an underground zone's floor
RG.FLOOR_REACH = 3

local function RegionHeight(g, r)
    return Two(g.heights, (r - 1) * 2 + 1) * HEIGHT_UNIT + HEIGHT_FLOOR
end

-- The floor region nearest cell (i, j) of underground grid g, lying under `ceiling`: the cave floor of a cell
-- around, else its top; nil when none is within RG.FLOOR_REACH. Kept per cell.
local function FloorNear(g, i, j, ceiling)
    g.floorNear = g.floorNear or {}
    local index = i * g.w + j
    local found = g.floorNear[index]
    if found == nil then
        local caves = RG.CaveCells(g)
        found = false
        for k = 1, RG.FLOOR_REACH do
            for ci = i - k, i + k do
                for cj = j - k, j + k do
                    local edge = ci == i - k or ci == i + k or cj == j - k or cj == j + k
                    if not found and edge and ci >= 0 and ci < g.h and cj >= 0 and cj < g.w then
                        local r = caves[ci * g.w + cj] or CellOf(g, ci, cj)
                        found = r > 0 and RegionHeight(g, r) < ceiling and r or false
                    end
                end
            end
        end
        g.floorNear[index] = found
    end
    return found or nil
end

-- The zone grid holding (x, y) on continent `map` and its region there, or nil. With `zone` (an AreaTable zone),
-- only that zone's grid; otherwise the first with ground at the point. A spawn the build found standing under its
-- cell's top (in a cave, under a bridge) has the region it stands in, and so has the player in a cave.
function RG.At(map, x, y, zone)
    local list = map and x and Grids(map)
    for k = 1, list and #list or 0 do
        local g = list[k]
        if zone == nil or g.zone == zone then
            local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
            if i >= 0 and i < g.h and j >= 0 and j < g.w then
                g.used = now
                if not g.rows then
                    Ready(g)
                    Settle(g)
                end
                local rx, ry = x - g.x0 * CELL, y - g.y0 * CELL
                local isPlayer = x == playerX and y == playerY
                local ceiling = RG.UNDERGROUND[g.zone]
                local below = (playerInCave and isPlayer) or ceiling
                local under = (rx % 1 == 0 and ry % 1 == 0 and g.lowSpawn[rx * LOW_KEY + ry])
                    or (below and RG.CaveCells(g)[i * g.w + j])
                local r = under or PointOf(g, i, j, rx, ry)
                if ceiling and not under and r > 0 and RegionHeight(g, r) >= ceiling then
                    under = FloorNear(g, i, j, ceiling)
                    r = under or r
                end
                if isPlayer and not under and r > 0 and g.cutoff[r] then
                    r = PlayerGround(g, i, j, rx, ry, r)
                end
                if isPlayer and g == passedGrid and r == passedFrom
                    and Dist(x, y, g.cx[passedConn], g.cy[passedConn]) < RG.PASSED then
                    r = passedTo
                end
                -- the ground the player walked onto, followed along the walk graph's links (NS.Walk), before all
                -- of the above; never the ground over an underground zone (the ruins above Undercity, where the
                -- walk can pick up the cell's top node)
                local walked = isPlayer and NS.Walk.PlayerRegion(g, i, j)
                r = walked and not (ceiling and RegionHeight(g, walked) >= ceiling) and walked or r
                if r > 0 then
                    return g, r
                end
            end
        end
    end
    return nil
end

-- A shortest-path search over a grid's connections: `row` holds each connection's starting yards (huge for none)
-- and ends with its walking yards. The heap's arrays are kept and reused, so a search makes no garbage.
local heapD, heapV, heapN = {}, {}, 0

local function Push(d, v)
    heapN = heapN + 1
    local i = heapN
    local p = floor(i / 2)
    while i > 1 and heapD[p] > d do
        heapD[i], heapV[i] = heapD[p], heapV[p]
        i, p = p, floor(p / 2)
    end
    heapD[i], heapV[i] = d, v
end

local function Pop()
    local d, v = heapD[1], heapV[1]
    local lastD, lastV = heapD[heapN], heapV[heapN]
    heapN = heapN - 1
    local i, c = 1, 2
    if c < heapN and heapD[c + 1] < heapD[c] then
        c = c + 1
    end
    while c <= heapN and heapD[c] < lastD do
        heapD[i], heapV[i] = heapD[c], heapV[c]
        i, c = c, c * 2
        if c < heapN and heapD[c + 1] < heapD[c] then
            c = c + 1
        end
    end
    if heapN > 0 then
        heapD[i], heapV[i] = lastD, lastV
    end
    return d, v
end

local function Search(g, row)
    heapN = 0
    for i = 1, g.n do
        if row[i] < huge then
            Push(row[i], i)
        end
    end
    local cx, cy, regConn, regFirst, regCount, regPair, walk = g.cx, g.cy, g.regConn, g.regFirst, g.regCount,
        g.regPair, g.walk
    local ra, rb, pa, pb = g.ra, g.rb, g.pa, g.pb
    while heapN > 0 do
        local d, u = Pop()
        if d <= row[u] then
            -- the connections sharing either of u's two regions, and the walk to each
            local ux, uy = cx[u], cy[u]
            for side = 1, 2 do
                local r, p = ra[u], pa[u]
                if side == 2 then
                    r, p = rb[u], pb[u]
                end
                local k, first, pair = regCount[r], regFirst[r], regPair[r]
                for q = 0, k - 1 do
                    if q ~= p then
                        local a, b = p, q
                        if a > b then
                            a, b = b, a
                        end
                        local at = pair + 2 * (a * k - a * (a + 1) / 2 + b - a - 1)
                        local hi, lo = byte(walk, at, at + 1)
                        local excess = hi * 256 + lo
                        if excess ~= NO_WAY then
                            local v = regConn[first + q]
                            local dx, dy = ux - cx[v], uy - cy[v]
                            local alt = d + sqrt(dx * dx + dy * dy) + excess * EXCESS_UNIT
                            if alt < row[v] then
                                row[v] = alt
                                Push(alt, v)
                            end
                        end
                    end
                end
            end
        end
    end
end

-- The connection before j on the shortest way searched in `row`: the neighbor whose walk plus the step to j gives
-- j's (the search added them up the same way)
local function Back(g, row, j)
    local before
    for side = 1, 2 do
        local r, p = g.ra[j], g.pa[j]
        if side == 2 then
            r, p = g.rb[j], g.pb[j]
        end
        for q = 0, g.regCount[r] - 1 do
            local walk = q ~= p and Walk(g, r, q, p)
            local v = g.regConn[g.regFirst[r] + q]
            if not before and walk and math.abs(row[v] + walk - row[j]) < 1e-6 then
                before = v
            end
        end
    end
    return before
end

-- Fills `row` with the walking yards from (ax, ay) in region ra of grid g to each of its connections, for many ways
-- from one point (a route's legs): RG.Reach then reads one. Returns row.
function RG.Spread(g, ra, ax, ay, row)
    for i = 1, g.n do
        row[i] = huge
    end
    local first = g.regFirst[ra]
    for a = first, first + (g.regCount[ra] or 0) - 1 do
        local i = g.regConn[a]
        row[i] = Dist(ax, ay, g.cx[i], g.cy[i])
    end
    Search(g, row)
    return row
end

-- The way from RG.Spread's point (in region ra) to (bx, by) in region rb, or nil when no connection joins them
function RG.Reach(g, row, ra, ax, ay, rb, bx, by)
    local best = ra == rb and Dist(ax, ay, bx, by) or huge
    local first = g.regFirst[rb]
    for b = first, first + (ra ~= rb and g.regCount[rb] or 0) - 1 do
        local j = g.regConn[b]
        local total = row[j] + Dist(g.cx[j], g.cy[j], bx, by)
        if total < best then
            best = total
        end
    end
    return best < huge and best or nil
end

-- RG.Spread from a point, kept: the last RG.SPREADS points searched from (the player, a stop's target, a warp's
-- landing), the least recently used giving its table to the next. Many ways from one point cost one search.
-- A route's stops are kept apart, RG.LEG_SPREADS of them (RG.LegsFrom): it's planned again on every quest log
-- change with its stops mostly where they were, so only the player's search is new.
RG.SPREADS = 8
RG.LEG_SPREADS = 48
local function Kept()
    return { row = {}, grid = {}, region = {}, x = {}, y = {}, used = {}, n = 0 }
end
local points, legs, clock = Kept(), Kept(), 0
local function Keep(c, size, g, ra, x, y)
    clock = clock + 1
    local s
    for k = 1, c.n do
        if not s and c.grid[k] == g and c.x[k] == x and c.y[k] == y and c.region[k] == ra then
            s = k
        end
    end
    if not s then
        if c.n < size then
            c.n = c.n + 1
            s = c.n
            c.row[s] = {}
        else
            s = 1
            for k = 2, c.n do
                if c.used[k] < c.used[s] then
                    s = k
                end
            end
        end
        RG.Spread(g, ra, x, y, c.row[s])
        c.grid[s], c.region[s], c.x[s], c.y[s] = g, ra, x, y
    end
    c.used[s] = clock
    return c.row[s]
end

local function From(g, ra, x, y)
    return Keep(points, RG.SPREADS, g, ra, x, y)
end

-- RG.Spread from a route stop's point, kept as From's are
function RG.LegsFrom(g, ra, x, y)
    return Keep(legs, RG.LEG_SPREADS, g, ra, x, y)
end

local function Forget(c, g)
    for s = 1, c.n do
        if c.grid[s] == g then
            c.grid[s], c.used[s] = nil, 0
        end
    end
end

-- The way in grid g from (ax, ay) in region ra to (bx, by) in region rb (another): one search from (ax, ay), kept
-- (From), its row, the last connection on the way and the way's yards (nil and huge when none joins them)
local function Last(g, ra, ax, ay, rb, bx, by)
    local row = From(g, ra, ax, ay)
    local last, best = nil, huge
    local at = g.regFirst[rb] or 1
    for b = at, at + (g.regCount[rb] or 0) - 1 do
        local j = g.regConn[b]
        local total = row[j] + Dist(g.cx[j], g.cy[j], bx, by)
        if total < best then
            last, best = j, total
        end
    end
    return row, last, best
end

-- Back from connection j along Last's way to the connection it starts at (on region ra, at its straight-line yards
-- from (ax, ay)): that connection and how many the way passes, or nil
local function Trace(g, row, ra, ax, ay, j)
    local count = 1
    while j and not ((g.ra[j] == ra or g.rb[j] == ra) and math.abs(row[j] - Dist(ax, ay, g.cx[j], g.cy[j])) < 1e-6)
        and count <= g.n do
        j, count = Back(g, row, j), count + 1
    end
    return j, count
end

-- The way in grid g from (ax, ay) in region ra to (bx, by) in region rb: its yards and the first and last
-- connections on it (nil in one region). Nil yards when no connection joins them.
function RG.Between(g, ra, ax, ay, rb, bx, by)
    local yards, first, last
    if ra == rb then
        yards = Dist(ax, ay, bx, by)
    else
        local row, best
        row, last, best = Last(g, ra, ax, ay, rb, bx, by)
        first = last and Trace(g, row, ra, ax, ay, last)
        yards = last and best or nil
    end
    return yards, first, last
end

-- Writes into `out` from index n + 1 the connection points on the way from (ax, ay) to (bx, by) in zone `zone`
-- (none in one region), as x, y pairs in order, and returns the new n: for drawing the way, not just its start
function RG.Path(map, ax, ay, bx, by, zone, out, n)
    local g, ra = RG.At(map, ax, ay, zone)
    local gb, rb = nil, nil
    if g then
        gb, rb = RG.At(map, bx, by, g.zone)
    end
    local row, last
    if g and gb == g and ra ~= rb then
        row, last = Last(g, ra, ax, ay, rb, bx, by)
    end
    local first, count = nil, 0
    if last then
        first, count = Trace(g, row, ra, ax, ay, last)
    end
    local j = first and last
    for k = j and count or 0, 1, -1 do
        out[n + 2 * k - 1], out[n + 2 * k] = g.cx[j], g.cy[j]
        j = k > 1 and Back(g, row, j) or j
    end
    return first and n + 2 * count or n
end

-- While on (RG.Coarse), ways from the player are reckoned over the regions like ways from anywhere else, not along
-- the walk graph. Travel planning weighs the player's ride against rides on from warp landings and flight masters,
-- which only the regions can measure: from Everlook the walk to Frostsaber Rock read 2061 yards against 1589 from the
-- warp landing 17 yards away, so a warp to Orgrimmar and an instant flight back looked quicker than riding.
local coarse = false
function RG.Coarse(on)
    coarse = on
end

-- Yards on foot from (ax, ay) in grid g's region ra to (x, y), or nil when no walk joins them in the grid; and
-- whether the grid holds both, so that nil means there's none (g nil, or (x, y) off it: the regions can't say)
local function WalkFrom(map, g, ra, ax, ay, x, y)
    local gb, rb = nil, nil
    if g then
        gb, rb = RG.At(map, x, y, g.zone)
    end
    local inGrid = g ~= nil and gb == g
    -- from the player, the walk on the walk graph where it reaches (NS.Walk)
    local walked = not coarse and inGrid and ax == playerX and ay == playerY and NS.Walk.FromPlayer(g, x, y, rb)
    local yards = walked or (inGrid and RG.Reach(g, From(g, ra, ax, ay), ra, ax, ay, rb, x, y)) or nil
    return yards, inGrid
end

-- Yards on foot from (ax, ay) in grid g's region ra (g nil: the straight line) to (x, y)
local function FromPoint(map, g, ra, ax, ay, x, y)
    return WalkFrom(map, g, ra, ax, ay, x, y) or Dist(ax, ay, x, y)
end

-- The zone grid holding (x, y) on continent `map` (only zone `zone`'s, when given), set up, or nil: the cell's
-- ground, with no region read (NS.Walk follows the player's region itself)
function RG.GridAt(map, x, y, zone)
    local list = map and x and Grids(map)
    local found
    for k = 1, list and #list or 0 do
        local g = list[k]
        local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
        if not found and (zone == nil or g.zone == zone) and i >= 0 and i < g.h and j >= 0 and j < g.w then
            g.used = now
            if not g.rows then
                Ready(g)
                Settle(g)
            end
            found = CellOf(g, i, j) > 0 and g or nil
        end
    end
    return found
end

-- Walking yards from (ax, ay) to (bx, by) on continent `map` inside zone `zone` (nil: whichever zone grid holds
-- the first point): around cliffs where the zone has regions, else the straight line. Ways from one point (the
-- player) search once.
function RG.Yards(map, ax, ay, bx, by, zone)
    local g, ra = RG.At(map, ax, ay, zone)
    return FromPoint(map, g, ra, ax, ay, bx, by)
end

-- As RG.Yards, but nil where the zone's regions hold both points and no walk joins them (Dalaran's floating city
-- and the forest floor under it)
function RG.Walk(map, ax, ay, bx, by, zone)
    local g, ra = RG.At(map, ax, ay, zone)
    local yards, inGrid = WalkFrom(map, g, ra, ax, ay, bx, by)
    return yards or (not inGrid and Dist(ax, ay, bx, by)) or nil
end

-- Of the points in the flat list pts (x1, y1, x2, y2, ...), the one nearest (px, py) on foot in zone `zone`: its
-- index (of its x) and yards, or nil for no points. Walking is never shorter than the straight line, so only points
-- nearer in a straight line than the best walk so far are measured on foot.
function RG.Nearest(map, px, py, pts, zone)
    local bi, best = nil, huge
    for i = 1, #pts, 2 do
        local d = Dist(px, py, pts[i], pts[i + 1])
        if d < best then
            bi, best = i, d
        end
    end
    if bi then
        local g, ra = RG.At(map, px, py, zone)
        best = FromPoint(map, g, ra, px, py, pts[bi], pts[bi + 1])
        for i = 1, #pts, 2 do
            if i ~= bi and Dist(px, py, pts[i], pts[i + 1]) < best then
                local walk = FromPoint(map, g, ra, px, py, pts[i], pts[i + 1])
                if walk < best then
                    bi, best = i, walk
                end
            end
        end
    end
    return bi, bi and best or nil
end

-- Whether (x, y) in zone `zone` is on ground no one walks to (a mesa top, a ledge: the build's cut-off regions)
function RG.CutOff(map, x, y, zone)
    local g, r = RG.At(map, x, y, zone)
    return g ~= nil and g.cutoff[r] == true
end

-- The points of the flat list pts that someone can walk to, as a new list, when some are on cut-off ground and
-- some aren't; otherwise pts itself (all reachable, or none: better a mesa top than nothing). For planning, not
-- every frame.
function RG.Reachable(map, pts, zone)
    local cut, kept = 0, nil
    for i = 1, #pts, 2 do
        cut = cut + (RG.CutOff(map, pts[i], pts[i + 1], zone) and 1 or 0)
    end
    if cut > 0 and cut < #pts / 2 then
        kept = {}
        for i = 1, #pts, 2 do
            if not RG.CutOff(map, pts[i], pts[i + 1], zone) then
                kept[#kept + 1], kept[#kept + 2] = pts[i], pts[i + 1]
            end
        end
    end
    return kept or pts
end

-- For /qgps debug regions: at (x, y) in zone `zone`, the region, how many the zone has, whether it's ground no one
-- walks to, how many connections the region has, and whether a cave floor or a spawn's layer gave it; nil without one
function RG.Describe(map, x, y, zone)
    local g, r = RG.At(map, x, y, zone)
    local under
    if g then
        local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
        under = r ~= CellOf(g, i, j)
    end
    return r, g and #g.heights / 2, g and g.cutoff[r] == true, g and g.regCount[r] or 0, under
end

-- Yards within which the arrow counts a connection as reached and leads on past it
RG.REACHED = 25

-- Where the arrow leads first from the player at (px, py) toward (tx, ty), both in zone `zone`: the connection
-- point's x, y and whether it climbs ("Up"), drops ("Down") or neither, or nil when the straight line is the way. A
-- connection already reached leads on from its far side.
local lastGrid, lastRegion
-- The player's cells reading another region than last time: crossed at the nearest connection joining the two,
-- when one is within RG.PASSED yards (cells can turn before the connection is reached)
local function Crossed(g, r, x, y)
    if g == lastGrid and r ~= lastRegion then
        local best, conn = RG.PASSED, nil
        local first = g.regFirst[r]
        for a = first, first + (g.regCount[r] or 0) - 1 do
            local i = g.regConn[a]
            local other = g.ra[i] == r and g.rb[i] or g.ra[i]
            local d = other == lastRegion and Dist(x, y, g.cx[i], g.cy[i]) or huge
            if d < best then
                best, conn = d, i
            end
        end
        if conn then
            passedGrid, passedConn, passedFrom, passedTo = g, conn, lastRegion, r
        end
    end
    lastGrid, lastRegion = g, r
end

-- Lets grid g go: its unpacked tables and the searches kept for it, back to what Grids made
local function Release(g)
    g.cells, g.heights, g.rows, g.cx, g.cy, g.ra, g.rb, g.n = nil, nil, nil, nil, nil, nil, nil, nil
    g.pa, g.pb, g.regFirst, g.regCount, g.regConn, g.regPair = nil, nil, nil, nil, nil, nil
    g.walk, g.caves, g.caveCell, g.lowSpawn, g.ground, g.cutoff = nil, nil, nil, nil, nil, nil
    g.split, g.splitText, g.floorNear = nil, nil, nil
    Forget(points, g)
    Forget(legs, g)
    passedGrid = passedGrid ~= g and passedGrid or nil
    lastGrid = lastGrid ~= g and lastGrid or nil
end

-- A grid just set up joins those kept, and those not looked up in for RG.IDLE seconds are let go
Settle = function(g)
    for k = #readyGrids, 1, -1 do
        local old = readyGrids[k]
        if now - old.used > RG.IDLE then
            Release(table.remove(readyGrids, k))
        end
    end
    readyGrids[#readyGrids + 1] = g
end

function RG.Lead(map, px, py, tx, ty, zone)
    local g, ra = RG.At(map, px, py, zone)
    if g and px == playerX and py == playerY then
        Crossed(g, ra, px, py)
    end
    local gb, rb = RG.At(map, tx, ty, g and g.zone)
    local lx, ly, climb
    if g and g == gb and ra ~= rb then
        local _, first = RG.Between(g, ra, px, py, rb, tx, ty)
        if first and Dist(px, py, g.cx[first], g.cy[first]) < RG.REACHED then
            local beyond = g.ra[first] == ra and g.rb[first] or g.ra[first]
            if px == playerX and py == playerY then
                passedGrid, passedConn, passedFrom, passedTo = g, first, ra, beyond
            end
            ra = beyond
            if beyond ~= rb then
                _, first = RG.Between(g, beyond, g.cx[first], g.cy[first], rb, tx, ty)
            else
                first = nil
            end
        end
        if first then
            lx, ly = g.cx[first], g.cy[first]
            local beyond = g.ra[first] == ra and g.rb[first] or g.ra[first]
            local rise = (Two(g.heights, (beyond - 1) * 2 + 1) - Two(g.heights, (ra - 1) * 2 + 1)) * HEIGHT_UNIT
            climb = rise > RG.CLIMB and "Up" or (rise < -RG.CLIMB and "Down" or nil)
        end
    end
    return lx, ly, climb
end

-- Yards between two regions' mean heights that make a way between them a way up or down
RG.CLIMB = 15

-- Whether the spawn at (x, y) in zone `zone` has a floor of its own in the data, as its region alone gives another
-- (NS.Walk's spawns' nodes). Looked for in the packed text, which can match across two spawns: harmless, as it only
-- makes a camp stand at a spawn (NS.Router). For planning, not every frame.
function RG.OwnFloor(map, x, y, zone)
    local g = RG.At(map, x, y, zone)
    local spawns = g and g.rec[SPAWN_NODES] or ""
    local found = false
    if #spawns > 0 and x % 1 == 0 and y % 1 == 0 then
        local rx, ry = x - g.x0 * CELL, y - g.y0 * CELL
        found = spawns:find(Letters(rx) .. Letters(ry), 1, true) ~= nil
    end
    return found
end

-- The mean height in yards of the region at (x, y) in zone `zone`'s grid, or nil off the grid
function RG.HeightAt(map, x, y, zone)
    local g, r = RG.At(map, x, y, zone)
    return g and RegionHeight(g, r) or nil
end

-- For tests: how many of continent `map`'s zone grids are set up, of how many
function RG.Built(map)
    local list, built = Grids(map), 0
    for k = 1, #list do
        built = built + (list[k].rows and 1 or 0)
    end
    return built, #list
end

-- For tests: forget the grids built so far
function RG.Reset()
    grids = {}
    readyGrids = {}
    points, legs = Kept(), Kept()
    passedGrid = nil
end
