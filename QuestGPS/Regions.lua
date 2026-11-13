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
local CAVE_CELLS, LOW_SPAWNS, CUT_OFF = 10, 11, 12
-- A spawn's key in a grid's lowSpawn: its yards from the grid's corner, x times this plus y
local LOW_KEY = 262144
local SMALL, ONE_MORE, TWO_MORE, ROW_END = 62, byte("+"), byte("/"), byte(".")

local VALUE = {}
do
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, #alphabet do
        VALUE[byte(alphabet, i)] = i - 1
    end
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
-- cells), n connections with their x, y and two regions, byRegion (the connections each region has, ascending),
-- nbr and len (each connection's neighbors, those sharing a region with it, and the walk to each), heights,
-- rowSlot (RowOf's cache) }
local grids = {}

-- The walks the build keeps: for each region in turn, between every two of its connections
-- (the straight line between the two, plus the excess packed in EXCESS_UNIT yards; "/" for no way)
local function Link(g, walks)
    local pos = 1
    for r = 1, #g.heights / 2 do
        local own = g.byRegion[r]
        for a = 1, own and #own or 0 do
            for b = a + 1, #own do
                local c, excess = byte(walks, pos), nil
                if c == ONE_MORE then
                    excess, pos = Two(walks, pos + 1), pos + 3
                elseif c == TWO_MORE then
                    pos = pos + 1
                else
                    excess, pos = VALUE[c], pos + 1
                end
                if excess then
                    local i, j = own[a], own[b]
                    local walk = Dist(g.cx[i], g.cy[i], g.cx[j], g.cy[j]) + excess * EXCESS_UNIT
                    local k = #g.nbr[i] + 1
                    g.nbr[i][k], g.len[i][k] = j, walk
                    k = #g.nbr[j] + 1
                    g.nbr[j][k], g.len[j][k] = i, walk
                end
            end
        end
    end
end
local function Grids(map)
    local list = grids[map]
    if list == nil then
        list = {}
        for _, rec in ipairs(NS.Data.regions and NS.Data.regions[map] or {}) do
            list[#list + 1] = { zone = rec[ZONE], x0 = rec[X0], y0 = rec[Y0], w = rec[WIDTH], h = rec[HEIGHT],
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
    g.byRegion, g.nbr, g.len, g.rowSlot = {}, {}, {}, {}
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
        g.nbr[i], g.len[i] = {}, {}
        for k = 1, 2 do
            local r = k == 1 and g.ra[i] or g.rb[i]
            local own = g.byRegion[r] or {}
            own[#own + 1] = i
            g.byRegion[r] = own
        end
    end
    g.n = i
    Link(g, rec[WALKS])
    -- under the ground: cave floors' regions by cell (counted on from the last), and spawns standing on a lower
    -- layer than their cell's top, by their yards from the grid's corner
    g.caveCell, g.lowSpawn = {}, {}
    local caves, index = rec[CAVE_CELLS] or "", 0
    pos = 1
    while pos <= #caves do
        local step, region
        step, pos = Num(caves, pos)
        region, pos = Num(caves, pos)
        index = index + step
        -- region 0 only steps over a long gap
        g.caveCell[index] = region > 0 and region or nil
    end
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

-- Where the player is, and whether they're in a cave (on one of WDM's cave maps): their own position reads the cave
-- floor's region where the cell has one. NS.Position sets it.
local playerX, playerY, playerInCave
function RG.SetPlayer(x, y, inCave)
    playerX, playerY, playerInCave = x, y, inCave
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
                if not g.rows then
                    Ready(g)
                end
                local rx, ry = x - g.x0 * CELL, y - g.y0 * CELL
                local r = (rx % 1 == 0 and ry % 1 == 0 and g.lowSpawn[rx * LOW_KEY + ry])
                    or (playerInCave and x == playerX and y == playerY and g.caveCell[i * g.w + j])
                    or CellOf(g, i, j)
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
    local nbr, len = g.nbr, g.len
    while heapN > 0 do
        local d, u = Pop()
        if d <= row[u] then
            local to, yards = nbr[u], len[u]
            for e = 1, #to do
                local v, alt = to[e], d + yards[e]
                if alt < row[v] then
                    row[v] = alt
                    Push(alt, v)
                end
            end
        end
    end
end

-- The walking yards from connection `src` of grid g to all the others, searched once and kept: the last RG.ROWS
-- searched, the least recently used giving its table to the next
RG.ROWS = 32
local slotRow, slotGrid, slotSrc, slotUsed, slots, clock = {}, {}, {}, {}, 0, 0
local function RowOf(g, src)
    clock = clock + 1
    local s = g.rowSlot[src]
    if not s then
        if slots < RG.ROWS then
            slots = slots + 1
            s = slots
            slotRow[s] = {}
        else
            s = 1
            for k = 2, slots do
                if slotUsed[k] < slotUsed[s] then
                    s = k
                end
            end
            slotGrid[s].rowSlot[slotSrc[s]] = nil
        end
        local row = slotRow[s]
        for i = 1, g.n do
            row[i] = huge
        end
        row[src] = 0
        Search(g, row)
        slotGrid[s], slotSrc[s] = g, src
        g.rowSlot[src] = s
    end
    slotUsed[s] = clock
    return slotRow[s]
end

-- The way in grid g from (ax, ay) in region ra to (bx, by) in region rb: its yards and the first connection on it
-- (nil in one region). Nil yards when no connection joins them.
function RG.Between(g, ra, ax, ay, rb, bx, by)
    local yards, first, last
    if ra == rb then
        yards = Dist(ax, ay, bx, by)
    else
        local from, to, cx, cy = g.byRegion[ra], g.byRegion[rb], g.cx, g.cy
        local best = huge
        for a = 1, from and to and #from or 0 do
            local i = from[a]
            local row = RowOf(g, i)
            local lead = Dist(ax, ay, cx[i], cy[i])
            for b = 1, #to do
                local j = to[b]
                local total = lead + row[j] + Dist(cx[j], cy[j], bx, by)
                if total < best then
                    best, first, last = total, i, j
                end
            end
        end
        yards = best < huge and best or nil
    end
    return yards, first, last
end

-- The connection before j on the shortest way searched in `row`: the neighbor whose walk plus the step to j gives
-- j's (the search added them up the same way)
local function Back(g, row, j)
    local to, yards = g.nbr[j], g.len[j]
    local before
    for e = 1, #to do
        if not before and math.abs(row[to[e]] + yards[e] - row[j]) < 1e-6 then
            before = to[e]
        end
    end
    return before
end

-- Writes into `out` from index n + 1 the connection points on the way from (ax, ay) to (bx, by) in zone `zone`
-- (none in one region), as x, y pairs in order, and returns the new n: for drawing the way, not just its start
function RG.Path(map, ax, ay, bx, by, zone, out, n)
    local g, ra = RG.At(map, ax, ay, zone)
    local gb, rb = nil, nil
    if g then
        gb, rb = RG.At(map, bx, by, g.zone)
    end
    local first, last
    if g and gb == g and ra ~= rb then
        local _, f, l = RG.Between(g, ra, ax, ay, rb, bx, by)
        first, last = f, l
    end
    if first then
        local row = RowOf(g, first)
        local count, j = 1, last
        while j and j ~= first and count <= g.n do
            j, count = Back(g, row, j), count + 1
        end
        j = j == first and last or nil
        for k = j and count or 0, 1, -1 do
            out[n + 2 * k - 1], out[n + 2 * k] = g.cx[j], g.cy[j]
            j = k > 1 and Back(g, row, j) or j
        end
        n = j and n + 2 * count or n
    end
    return n
end

-- Fills `row` with the walking yards from (ax, ay) in region ra of grid g to each of its connections, for many ways
-- from one point (a route's legs): RG.Reach then reads one. Returns row.
function RG.Spread(g, ra, ax, ay, row)
    for i = 1, g.n do
        row[i] = huge
    end
    local own = g.byRegion[ra]
    for a = 1, own and #own or 0 do
        local i = own[a]
        row[i] = Dist(ax, ay, g.cx[i], g.cy[i])
    end
    Search(g, row)
    return row
end

-- The way from RG.Spread's point (in region ra) to (bx, by) in region rb, or nil when no connection joins them
function RG.Reach(g, row, ra, ax, ay, rb, bx, by)
    local best = ra == rb and Dist(ax, ay, bx, by) or huge
    local to = ra ~= rb and g.byRegion[rb]
    for b = 1, to and #to or 0 do
        local j = to[b]
        local total = row[j] + Dist(g.cx[j], g.cy[j], bx, by)
        if total < best then
            best = total
        end
    end
    return best < huge and best or nil
end

-- Walking yards from (ax, ay) to (bx, by) on continent `map` inside zone `zone` (nil: whichever zone grid holds
-- the first point): around cliffs where the zone has regions, else the straight line
function RG.Yards(map, ax, ay, bx, by, zone)
    local g, ra = RG.At(map, ax, ay, zone)
    local gb, rb = RG.At(map, bx, by, g and g.zone)
    local yards = g and g == gb and RG.Between(g, ra, ax, ay, rb, bx, by)
    return yards or Dist(ax, ay, bx, by)
end

-- Yards on foot from (px, py) in grid g's region ra (g nil: the straight line) to (x, y)
local function FromPlayer(map, g, ra, px, py, x, y)
    local gb, rb = nil, nil
    if g then
        gb, rb = RG.At(map, x, y, g.zone)
    end
    return gb == g and g and RG.Between(g, ra, px, py, rb, x, y) or Dist(px, py, x, y)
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
        best = FromPlayer(map, g, ra, px, py, pts[bi], pts[bi + 1])
        for i = 1, #pts, 2 do
            if i ~= bi and Dist(px, py, pts[i], pts[i + 1]) < best then
                local walk = FromPlayer(map, g, ra, px, py, pts[i], pts[i + 1])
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
    return r, g and #g.heights / 2, g and g.cutoff[r] == true, g and g.byRegion[r] and #g.byRegion[r] or 0, under
end

-- Yards within which the arrow counts a connection as reached and leads on past it
RG.REACHED = 25

-- Where the arrow leads first from the player at (px, py) toward (tx, ty), both in zone `zone`: the connection
-- point's x, y and whether it climbs ("Up"), drops ("Down") or neither, or nil when the straight line is the way. A
-- connection already reached leads on from its far side.
function RG.Lead(map, px, py, tx, ty, zone)
    local g, ra = RG.At(map, px, py, zone)
    local gb, rb = RG.At(map, tx, ty, g and g.zone)
    local lx, ly, climb
    if g and g == gb and ra ~= rb then
        local _, first = RG.Between(g, ra, px, py, rb, tx, ty)
        if first and Dist(px, py, g.cx[first], g.cy[first]) < RG.REACHED then
            local beyond = g.ra[first] == ra and g.rb[first] or g.ra[first]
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
    for s = 1, slots do
        slotGrid[s], slotSrc[s] = nil, nil
    end
    slots = 0
end
