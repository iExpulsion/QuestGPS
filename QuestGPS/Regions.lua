local _, NS = ...

-- Ways on foot inside a zone, around cliffs and drops: the build splits a zone's ground into regions where walking
-- goes about straight (tools/regions.py), joined at connection points (a ramp, a road down a ridge, a cave mouth)
-- whose walking distances it measured. In one region the way is the straight line; between two it goes through
-- their connection points. NS.Data.regions[map] lists the zones that have them (docs/DATA.md).

local RG = {}
NS.Regions = RG

local floor, sqrt, byte, huge = math.floor, math.sqrt, string.byte, math.huge
local CELL, WALK_UNIT, NO_WAY = 30, 4, 4095
local ZONE, X0, Y0, WIDTH, HEIGHT, CELLS, CONNS, WALKS, HEIGHTS = 1, 2, 3, 4, 5, 6, 7, 8, 9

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

local function Coord(s, i)
    local a, b, c = byte(s, i, i + 2)
    return VALUE[a] * 4096 + VALUE[b] * 64 + VALUE[c] - 20000
end

-- Per continent, built at first use: each zone's grid { zone, x0, y0, w, h, cells, rows (where each row starts in
-- cells), n connections with their x, y and two regions, byRegion (the connections each region has), walks,
-- heights }
local grids = {}
local function Grids(map)
    local list = grids[map]
    if list == nil then
        list = {}
        for _, rec in ipairs(NS.Data.regions and NS.Data.regions[map] or {}) do
            local g = { zone = rec[ZONE], x0 = rec[X0], y0 = rec[Y0], w = rec[WIDTH], h = rec[HEIGHT],
                cells = rec[CELLS], walks = rec[WALKS], heights = rec[HEIGHTS], rows = {}, cx = {}, cy = {},
                ra = {}, rb = {}, byRegion = {} }
            local pos, col, row = 1, 0, 1
            g.rows[1] = 1
            while pos <= #g.cells do
                col = col + VALUE[byte(g.cells, pos + 2)] + 1
                pos = pos + 3
                if col >= g.w then
                    row, col = row + 1, 0
                    g.rows[row] = pos
                end
            end
            local conns = rec[CONNS]
            g.n = #conns / 10
            for i = 1, g.n do
                local at = (i - 1) * 10 + 1
                g.cx[i], g.cy[i] = Coord(conns, at), Coord(conns, at + 3)
                g.ra[i], g.rb[i] = Two(conns, at + 6), Two(conns, at + 8)
                for k = 1, 2 do
                    local r = k == 1 and g.ra[i] or g.rb[i]
                    local own = g.byRegion[r] or {}
                    own[#own + 1] = i
                    g.byRegion[r] = own
                end
            end
            list[#list + 1] = g
        end
        grids[map] = list
    end
    return list
end

-- The region of cell (i, j) of grid g, 0 for none: its row's runs, read in place
local function CellOf(g, i, j)
    local cells, pos, col = g.cells, g.rows[i + 1], 0
    local last = g.rows[i + 2] or (#cells + 1)
    while pos < last do
        local a, b, c = byte(cells, pos, pos + 2)
        local run = VALUE[c] + 1
        if j < col + run then
            return VALUE[a] * 64 + VALUE[b]
        end
        col, pos = col + run, pos + 3
    end
    return 0
end

-- The zone grid holding (x, y) on continent `map` and its region there, or nil. With `zone` (an AreaTable zone),
-- only that zone's grid; otherwise the first with ground at the point.
function RG.At(map, x, y, zone)
    local list = map and x and Grids(map)
    for k = 1, list and #list or 0 do
        local g = list[k]
        if zone == nil or g.zone == zone then
            local i, j = floor(x / CELL) - g.x0, floor(y / CELL) - g.y0
            if i >= 0 and i < g.h and j >= 0 and j < g.w then
                local r = CellOf(g, i, j)
                if r > 0 then
                    return g, r
                end
            end
        end
    end
    return nil
end

local function Dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return sqrt(dx * dx + dy * dy)
end

-- The way in grid g from (ax, ay) in region ra to (bx, by) in region rb: its yards and the first connection on it
-- (nil in one region). Nil yards when no connection joins them. The walk between two connections is read in place
-- (few nested calls: the route planner calls this thousands of times, deep in other code).
function RG.Between(g, ra, ax, ay, rb, bx, by)
    local yards, first
    if ra == rb then
        yards = Dist(ax, ay, bx, by)
    else
        local from, to, walks, n, cx, cy = g.byRegion[ra], g.byRegion[rb], g.walks, g.n, g.cx, g.cy
        local best = huge
        for a = 1, from and to and #from or 0 do
            local i = from[a]
            local dx, dy = ax - cx[i], ay - cy[i]
            local lead = sqrt(dx * dx + dy * dy)
            for b = 1, #to do
                local j = to[b]
                local walk = 0
                if i ~= j then
                    local lo, hi = i < j and i or j, i < j and j or i
                    local pos = ((lo - 1) * n - (lo - 1) * lo / 2 + (hi - lo)) * 2 - 1
                    local c1, c2 = byte(walks, pos, pos + 1)
                    walk = VALUE[c1] * 64 + VALUE[c2]
                    walk = walk == NO_WAY and huge or walk * WALK_UNIT
                end
                dx, dy = cx[j] - bx, cy[j] - by
                local total = lead + walk + sqrt(dx * dx + dy * dy)
                if total < best then
                    best, first = total, i
                end
            end
        end
        yards = best < huge and best or nil
    end
    return yards, first
end

-- Walking yards from (ax, ay) to (bx, by) on continent `map` inside zone `zone` (nil: whichever zone grid holds
-- the first point): around cliffs where the zone has regions, else the straight line
function RG.Yards(map, ax, ay, bx, by, zone)
    local g, ra = RG.At(map, ax, ay, zone)
    local gb, rb = RG.At(map, bx, by, g and g.zone)
    local yards = g and g == gb and RG.Between(g, ra, ax, ay, rb, bx, by)
    return yards or Dist(ax, ay, bx, by)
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
            local rise = Coord(g.heights, (beyond - 1) * 3 + 1) - Coord(g.heights, (ra - 1) * 3 + 1)
            climb = rise > RG.CLIMB and "Up" or (rise < -RG.CLIMB and "Down" or nil)
        end
    end
    return lx, ly, climb
end

-- Yards between two regions' mean heights that make a way between them a way up or down
RG.CLIMB = 15

-- For tests: forget the grids built so far
function RG.Reset()
    grids = {}
end
