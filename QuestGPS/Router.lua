local _, NS = ...

-- Plans a route through one zone (the player's, or one chosen from a quest): picking quests up, doing their objectives and turning them in, in
-- an order RouteUtils works out. RouteView.lua shows it. This file has the points helpers; RouterStops.lua makes
-- each quest's stops, RouterBuild.lua a zone's, RouterPlan.lua orders them and the way there, RouterActive.lua runs
-- the route.
--
-- A stop is { key, kind = "pickup" | "objective" | "turnin" | "travel", qid, x, y (world yards), radius, stay,
-- after = { keys of stops that come first }, label, place (the NPC, area or flight master's town) }.

local Q, NPC, OBJ = NS.Q, NS.NPC, NS.OBJ
local NONE = {}

local RT = {}
NS.Router = RT

RT.defaults = { completionist = true, flights = true, pickLow = true, pickEvent = true, pickPvP = true,
    pickDungeon = true, pickProfession = true, elsewhere = true }
-- The zone's quests that finish elsewhere the route has passed over (a tail quest whose stops were all skipped)
RT.tailSkipped = {}

-- The cells (yards) objective spawns are counted in for their camps (RT.Camp)
RT.CELL = 80
-- Rough yards of walking each kill or item is worth, so a big objective weighs more than a single NPC
RT.STAY_PER_COUNT = 25
RT.FOLLOW_UP_DEPTH = 3

local function InZone(area, x, y)
    return NS.Spawns.ToZone(area, x, y) ~= nil
end

-- World points of an NPC's or object's spawns in the zone: on its map, and not put in another zone by the terrain
local function UnpackGiver(gkind, id, area, events, out)
    local pts = NS.Spawns.Points(gkind, id, area[1], events, {})
    local zones = pts.zones or NONE
    for i = 1, #pts, 2 do
        local z = zones[i] or 0
        if InZone(area, pts[i], pts[i + 1]) and (z == 0 or z == area[2]) then
            out[#out + 1] = pts[i]
            out[#out + 1] = pts[i + 1]
        end
    end
    return out
end

-- The spell that opens a profession's window: its name, but Smelting for Mining
local PROFESSION_SPELL = { [186] = "Smelting" }
function RT.ProfessionSpell(skill)
    return PROFESSION_SPELL[skill] or NS.Data.skills[skill]
end

-- GiverPoints' lists, kept for the zone planned last and the world events running then: a route is planned again
-- on every quest log change, and unpacking every source's spawns each time made megabytes of garbage. Spawns a
-- module adds (NS.Spawns.Add) count up NS.Spawns.added, and the lists are read again.
local giverPoints, giverArea, giverEvents, giverAdded = {}, nil, nil, nil
local function GiverPoints(gkind, id, area, events, out)
    if area ~= giverArea or events ~= giverEvents or NS.Spawns.added ~= giverAdded then
        giverPoints, giverArea, giverEvents, giverAdded = {}, area, events, NS.Spawns.added
    end
    local key = gkind == "n" and id or -id
    local pts = giverPoints[key]
    if not pts then
        pts = UnpackGiver(gkind, id, area, events, {})
        giverPoints[key] = pts
    end
    for i = 1, #pts do
        out[#out + 1] = pts[i]
    end
    return out
end

-- What's worked out from a set of spawn points alone, kept by the set's contents: spawns don't move, and a route is
-- planned again with its stops' points mostly as they were, while looking up each point's region is most of a
-- plan's cost. Cleared when it grows past RT.POINT_SETS.
RT.POINT_SETS = 2000
local pointSets, pointSetCount = {}, 0
local function PointSet(pts, map, zone)
    local sx, sy = 0, 0
    for i = 1, #pts, 2 do
        sx, sy = sx + pts[i], sy + pts[i + 1]
    end
    local key = tostring(map) .. ":" .. tostring(zone) .. ":" .. #pts .. ":" .. sx .. ":" .. sy
    local set = pointSets[key]
    if not set then
        if pointSetCount >= RT.POINT_SETS then
            pointSets, pointSetCount = {}, 0
        end
        set = {}
        pointSets[key], pointSetCount = set, pointSetCount + 1
    end
    return set
end
-- a zone's point sets are no use in the next one
function RT.ForgetPointSets()
    pointSets, pointSetCount = {}, 0
end
NS.On("ZONE_CHANGED_NEW_AREA", RT.ForgetPointSets)

-- The points of pts in the zone `area` someone can walk to, leaving out ground no one reaches (a mesa top) when
-- there's other ground (NS.Regions)
local function Reachable(pts, area)
    local reachable = pts
    if NS.Passes.Applies(area[1]) then
        local set = PointSet(pts, area[1], area[2])
        set.reachable = set.reachable or NS.Regions.Reachable(area[1], pts, area[2])
        reachable = set.reachable
    end
    return reachable
end

-- The point of pts nearest (x, y) on foot in the zone `area`, around its cliffs (NS.Regions), and its yards; points
-- no one walks to only when there are no others
local function Nearest(pts, x, y, area)
    local walk = NS.Passes.Applies(area[1])
    pts = Reachable(pts, area)
    local i, yards = NS.Regions.Nearest(walk and area[1] or nil, x, y, pts, area[2])
    return i and pts[i], i and pts[i + 1], yards
end

-- The best camp of points: the grid cell with the most around it (its own and the eight cells next to it) for the
-- walk there, at its points' center. Each point around is worth RT.CAMP_WALK yards of walking, so spawns spread thin
-- over a zone (Winterspring's owlbeasts) lead to the ones near the player, not to a far cell that happens to hold a
-- third; a camp much denser is still worth a ride. With the continent `map` and AreaTable `zone`, a camp keeps to
-- one region of the zone (NS.Regions), so it never spans a cliff with its middle on the cliff face, and the walk
-- goes around cliffs. With `need` (how many are still to get), a camp holding fewer pays RT.CAMP_SHORT yards for each
-- one short: they'd come from a respawn wait or another trip (one Vylestem Vine in Shadowprey Village against eight
-- behind Maraudon's door, five heals to go).
RT.CAMP_WALK, RT.CAMP_SHORT = 150, 600
local REGION_SPAN, ROW_SPAN = 8192, 8192 * 8192
-- The middle of a cell's points; on a continent, where that reads another region than they stand in (a mine's
-- creatures, whose middle is no spawn and so reads the hill over it) or may read another floor of it, the point of
-- theirs nearest it
local function CellMiddle(c, map, zone, walk)
    local x, y = c.sx / c.n, c.sy / c.n
    local astray = walk and (select(2, NS.Regions.At(map, x, y, zone)) or 0) ~= c.region
    for i = 1, walk and #c.points or 0, 2 do
        astray = astray or NS.Regions.OwnFloor(map, c.points[i], c.points[i + 1], zone)
    end
    if astray then
        local mx, my, best = x, y, math.huge
        for i = 1, #c.points, 2 do
            local d = (c.points[i] - mx) ^ 2 + (c.points[i + 1] - my) ^ 2
            if d < best then
                x, y, best = c.points[i], c.points[i + 1], d
            end
        end
    end
    return x, y
end

-- The cells of a set of points, worked out once per set (PointSet): { { x, y, around }, ... }, each cell's middle
-- and how many points are in it and the eight cells next to it, in the same region
local function Cells(pts, map, zone, walk)
    local cells, list = {}, {}
    for i = 1, #pts, 2 do
        local region = walk and select(2, NS.Regions.At(map, pts[i], pts[i + 1], zone)) or 0
        -- a number rather than a string: cells across a continent, regions below 2^13
        local key = ((math.floor(pts[i] / RT.CELL) + 4096) * 8192 + math.floor(pts[i + 1] / RT.CELL) + 4096)
            * REGION_SPAN + region
        local c = cells[key]
        if not c then
            c = { n = 0, sx = 0, sy = 0, key = key, region = region, points = {} }
            cells[key] = c
            list[#list + 1] = c
        end
        c.n, c.sx, c.sy = c.n + 1, c.sx + pts[i], c.sy + pts[i + 1]
        c.points[#c.points + 1], c.points[#c.points + 2] = pts[i], pts[i + 1]
    end
    local out = {}
    for _, c in ipairs(list) do
        local around = 0
        for di = -1, 1 do
            for dj = -1, 1 do
                local other = cells[c.key + di * ROW_SPAN + dj * REGION_SPAN]
                around = around + (other and other.n or 0)
            end
        end
        local x, y = CellMiddle(c, map, zone, walk)
        out[#out + 1] = { x, y, around }
    end
    return out
end

function RT.Camp(pts, px, py, map, zone, need)
    local walk = map and zone and NS.Passes.Applies(map)
    local set = PointSet(pts, map, zone)
    set.cells = set.cells or Cells(pts, map, zone, walk)
    local bestX, bestY, bestScore, bestDist
    for _, c in ipairs(set.cells) do
        local cx, cy, around = c[1], c[2], c[3]
        local d = walk and NS.Regions.Yards(map, px, py, cx, cy, zone) or math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2)
        local score = around * RT.CAMP_WALK - math.max(0, (need or 0) - around) * RT.CAMP_SHORT - d
        if not bestX or score > bestScore or (score == bestScore and d < bestDist) then
            bestX, bestY, bestScore, bestDist = cx, cy, score, d
        end
    end
    return bestX, bestY
end

-- How many are still needed, from a log line such as "Kobold Vermin slain: 3/8"
local function Remaining(line, count)
    local have, need
    if line then
        have, need = line.text:match("(%d+)%s*/%s*(%d+)")
    end
    return have and (tonumber(need) - tonumber(have)) or (count or 1)
end

-- Yards from an objective area within which one of the objective's own creatures or objects is what's there
RT.AREA_TARGET = 40
-- Said under a target that's only Blizzard's objective area, the creature or object having no known spawn
RT.AREA_ONLY = "Quest Area, Exact Spot Unknown"

-- What stands at an objective area (x, y on continent map): the name of the objective's creature or object
-- spawned there, such as the Ancient Brazier just across the Barrens' border by the terrain's count, with the
-- quest's own item to use as the place when it gives one; "Objective Area" and the quest's name otherwise
function RT.AreaTarget(q, targets, slot, map, x, y)
    local label, place = "Objective Area", q[Q.NAME]
    for _, t in ipairs(targets) do
        for _, s in ipairs(t.slot == slot and NS.Objectives.Sources(t) or {}) do
            local rec = (s[1] == "n" and NS.Data.npcs or NS.Data.objects)[s[2]]
            local packed = rec and rec[s[1] == "n" and NPC.SPAWNS or OBJ.SPAWNS]
            local pts = packed and packed[map] and NS.Spawns.Unpack(packed[map]) or {}
            for i = 1, #pts, 2 do
                if label == "Objective Area" and NS.Route.Distance(pts[i], pts[i + 1], x, y) <= RT.AREA_TARGET then
                    label = rec[1]
                    local given = (q[Q.SOURCE_ITEM] or 0) > 0 and NS.Data.items[q[Q.SOURCE_ITEM]]
                    place = given and ("Use " .. given[NS.ITEM.NAME]) or t.name
                end
            end
        end
    end
    return label, place
end

-- The gossip option to choose at a target for this quest, which it offers only while the quest is in progress
-- (NS.Data.gossipNotes): 'Choose "Can you tell me about this shard?"', cut short when long; nil when there's none
RT.GOSSIP_NOTE_LENGTH = 60
function RT.GossipNote(qid, sources)
    local byKind = NS.Data.gossipNotes and NS.Data.gossipNotes[qid]
    local text, who
    for _, s in ipairs(byKind and sources or NONE) do
        text = text or (byKind[s[1]] and byKind[s[1]][s[2]])
    end
    if type(text) == "table" then
        text, who = text[1], text[2]
    end
    if text and #text > RT.GOSSIP_NOTE_LENGTH then
        text = text:sub(1, RT.GOSSIP_NOTE_LENGTH - 3):gsub("%s+%S*$", "") .. "..."
    end
    return text and ((who and ("Talk to " .. who .. ', Choose "') or 'Choose "') .. text .. '"') or nil
end

-- What to do at a target for this quest: the emote it answers (NS.Data.emoteNotes), then its gossip option.
-- '/beckon at "Plucky" Johnson, Then Talk to Them' when he talks after the emote and has no option text to give
function RT.StepNote(qid, sources)
    local byNpc = NS.Data.emoteNotes and NS.Data.emoteNotes[qid]
    local emote, at
    for _, s in ipairs(byNpc and sources or NONE) do
        if not emote and s[1] == "n" and byNpc[s[2]] then
            emote, at = byNpc[s[2]], NS.Data.npcs[s[2]]
        end
    end
    local gossip = RT.GossipNote(qid, sources)
    local said = emote and ("/" .. emote[1] .. " at " .. (at and at[NPC.NAME] or "Them"))
    if said and (gossip or emote[2] == 1) then
        said = said .. ", Then " .. (gossip or "Talk to Them")
    end
    return said or gossip
end

-- The helpers the other Router files share; RouterStops.lua adds its own
RT.internal = { InZone = InZone, GiverPoints = GiverPoints, Reachable = Reachable, Nearest = Nearest,
    Remaining = Remaining }
