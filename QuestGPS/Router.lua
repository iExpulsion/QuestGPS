local _, NS = ...

-- Plans a route through one zone (the player's, or one chosen from a quest): picking quests up, doing their objectives and turning them in, in
-- an order RouteUtils works out. RouteView.lua shows it.
--
-- A stop is { key, kind = "pickup" | "objective" | "turnin" | "travel", qid, x, y (world yards), radius, stay,
-- after = { keys of stops that come first }, label, place (the NPC, area or flight master's town) }.

local Q, QF, NPC, OBJ, STATUS = NS.Q, NS.QF, NS.NPC, NS.OBJ, NS.STATUS
local MK = NS.Markers.KIND
local band = bit.band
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
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local lists, zoneLists = {}, {}
    if rec then
        local spawns = rec[gkind == "n" and NPC.SPAWNS or OBJ.SPAWNS]
        local zones = rec[gkind == "n" and NPC.SPAWN_ZONES or OBJ.SPAWN_ZONES]
        lists[1], zoneLists[1] = spawns and spawns[area[1]], zones and zones[area[1]]
        for event, byMap in pairs(rec[gkind == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS] or {}) do
            if events and events[event] then
                lists[#lists + 1] = byMap[area[1]]
            end
        end
    end
    for n, packed in pairs(lists) do
        local pts = NS.Spawns.Unpack(packed)
        local zone = zoneLists[n] and NS.Spawns.Unpack(zoneLists[n]) or {}
        for i = 1, #pts, 2 do
            local z = zone[(i + 1) / 2] or 0
            if InZone(area, pts[i], pts[i + 1]) and (z == 0 or z == area[2]) then
                out[#out + 1] = pts[i]
                out[#out + 1] = pts[i + 1]
            end
        end
    end
    return out
end

-- The spell that opens a profession's window: its name, but Smelting for Mining
local PROFESSION_SPELL = { [186] = "Smelting" }
function RT.ProfessionSpell(skill)
    return PROFESSION_SPELL[skill] or NS.Data.skills[skill]
end

-- A source's dungeon doors, for ObjectiveStops: reused
local doors = {}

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

-- The points of pts in the zone `area` someone can walk to, leaving out ground no one reaches (a mesa top) when
-- there's other ground (NS.Regions)
local function Reachable(pts, area)
    return NS.Passes.Applies(area[1]) and NS.Regions.Reachable(area[1], pts, area[2]) or pts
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
function RT.Camp(pts, px, py, map, zone, need)
    local walk = map and zone and NS.Passes.Applies(map)
    local cells, list = {}, {}
    for i = 1, #pts, 2 do
        local region = walk and select(2, NS.Regions.At(map, pts[i], pts[i + 1], zone)) or 0
        -- a number rather than a string: cells across a continent, regions below 2^13
        local key = ((math.floor(pts[i] / RT.CELL) + 4096) * 8192 + math.floor(pts[i + 1] / RT.CELL) + 4096)
            * REGION_SPAN + region
        local c = cells[key]
        if not c then
            c = { n = 0, sx = 0, sy = 0, key = key }
            cells[key] = c
            list[#list + 1] = c
        end
        c.n, c.sx, c.sy = c.n + 1, c.sx + pts[i], c.sy + pts[i + 1]
    end
    local best, bestScore, bestDist
    for _, c in ipairs(list) do
        local around = 0
        for di = -1, 1 do
            for dj = -1, 1 do
                local other = cells[c.key + di * ROW_SPAN + dj * REGION_SPAN]
                around = around + (other and other.n or 0)
            end
        end
        local cx, cy = c.sx / c.n, c.sy / c.n
        local d = walk and NS.Regions.Yards(map, px, py, cx, cy, zone) or math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2)
        local score = around * RT.CAMP_WALK - math.max(0, (need or 0) - around) * RT.CAMP_SHORT - d
        if not best or score > bestScore or (score == bestScore and d < bestDist) then
            best, bestScore, bestDist = c, score, d
        end
    end
    return best and best.sx / best.n, best and best.sy / best.n
end

-- How many are still needed, from a log line such as "Kobold Vermin slain: 3/8"
local function Remaining(line, count)
    local have, need
    if line then
        have, need = line.text:match("(%d+)%s*/%s*(%d+)")
    end
    return have and (tonumber(need) - tonumber(have)) or (count or 1)
end

local function Centroid(packed)
    local pts = NS.Spawns.Unpack(packed)
    local sx, sy = 0, 0
    for i = 1, #pts, 2 do
        sx, sy = sx + pts[i], sy + pts[i + 1]
    end
    return sx / (#pts / 2), sy / (#pts / 2)
end

-- Objective stops for a quest; lines are its quest log lines (none for a quest not picked up yet). Also says
-- whether every unfinished objective got a stop: one done in another zone keeps the turn-in out of the route.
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

-- "Use Fresh Carcass" for a target a bait summons (Preserved Threshadon Meat, Then Preserved Pheromone Mixture for
-- Lar'korwi), from the first of its sources that has one
local function BaitNote(sources)
    local note
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        local bait = rec and rec[NPC.BAIT]
        -- what to do there, when the server's code acts on it ("Use Warts-B-Gone Lip Balm, Then /kiss a Lake Frog")
        note = note or (rec and rec[NPC.NOTE]) or (bait and ("Use " .. table.concat(bait, ", Then ")))
    end
    return note
end

-- The stops of a quest done for an item another quest needs (NS.Objectives.Helper), defined below; returns the keys
-- that quest's turn-in waits on and whether any are in this zone
local HelperStops
local NoteItem

-- Getting the key an objective's objects need, or the reagents or tool using its item takes (NS.Objectives.LockNeed):
-- a "key" stop at the nearest place in the zone it comes from, done once enough are held. Its key, or nil when it
-- comes from nowhere in this zone.
function RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
    local pts, doors = {}, {}
    local instance, wing, board
    for _, s in ipairs(keyTarget.sources) do
        GiverPoints(s[1], s[2], area, state.events, pts)
        -- found only inside a dungeon or raid, or aboard a ship (Maraudos, for the Gem of the Fourth Khan): its
        -- entrance, when that's in this zone
        local name, w, ship = NS.Spawns.AddEntrances(doors, s[1], s[2], area[1])
        if #doors > 0 then
            instance, wing, board = instance or name, wing or w, board or ship
        end
    end
    local inZone = 0
    for d = 1, #doors, 2 do
        if InZone(area, doors[d], doors[d + 1]) then
            pts[#pts + 1], pts[#pts + 2] = doors[d], doors[d + 1]
            inZone = inZone + 1
        end
    end
    -- only the door: the stop is the entrance, named for the instance
    instance = inZone > 0 and #pts == inZone * 2 and instance or nil
    local key
    pts = Reachable(pts, area)
    if #pts > 0 then
        local x, y = RT.Camp(pts, px, py, area[1], area[2])
        -- who it comes from: the source with a spawn nearest the stop, a vendor's name as its place ("At Qia")
        local from, best = nil, math.huge
        for _, s in ipairs(keyTarget.sources) do
            local own = GiverPoints(s[1], s[2], area, state.events, {})
            for k = 1, #own, 2 do
                local d = (own[k] - x) ^ 2 + (own[k + 1] - y) ^ 2
                if d < best then
                    from, best = s, d
                end
            end
        end
        local rec = from and (from[1] == "n" and NS.Data.npcs or NS.Data.objects)[from[2]]
        local vendor = from and from[3] == "vendor"
        key = "k" .. qid .. ":" .. i
        stops[#stops + 1] = { key = key, kind = "key", qid = qid, item = keyTarget.item, count = keyTarget.count,
            x = x, y = y, radius = 40, stay = 0, after = after, points = pts,
            label = (vendor and "Buy " or "Get ") .. (keyTarget.count > 1 and (keyTarget.count .. " ") or "")
                .. keyTarget.name,
            place = vendor and rec and rec[1] or nil,
            -- what to do there, when the creature takes an item first (the Amulet of Spirits, on Spirit of Gelk)
            note = BaitNote({ from }) or (not vendor and rec and ("From " .. rec[1])) or nil,
            inside = instance, wing = instance and wing or nil }
        local stop = stops[#stops]
        local q = NS.Data.quests[qid]
        stop.useItem = not instance and q and NoteItem(q, NS.Objectives.Targets(qid), stop.note) or nil
        if instance then
            stop.note = (board and "Aboard: " or "Inside: ") .. stop.label
            stop.label = (board and "Board " or "Enter ") .. instance
        end
    end
    return key
end

-- The paths its creatures patrol in the zone (NPC.PATROLS), each a list of world points in walking order, or nil
local function Patrols(sources, area)
    local out
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        local byMap = rec and rec[NPC.PATROLS]
        for _, packed in ipairs(byMap and byMap[area[1]] or NONE) do
            local pts = NS.Spawns.Unpack(packed)
            if InZone(area, pts[1], pts[2]) then
                out = out or {}
                out[#out + 1] = pts
            end
        end
    end
    return out
end

-- The item a "Use ..." note starts with, among the quest's own items (the one it hands over, its objectives' items and
-- what they're made from), for the button beside the arrow: the Filled Cerulean Vial of "Use Filled Cerulean Vial on
-- a Vylestem Vine"
local itemByName
function NoteItem(q, targets, note)
    local found
    local used = note and note:match("^Use (.+)")
    -- else any item by the name before " on " or a comma (the Amulet of Spirits, used on Spirit of Kolk for the Gem
    -- of the First Khan), from an index built the first time one's needed
    local named = used and (used:match("^(.-) on ") or used:match("^(.-),") or used)
    if named and not itemByName then
        itemByName = {}
        for id, rec in pairs(NS.Data.items) do
            itemByName[rec[NS.ITEM.NAME]] = itemByName[rec[NS.ITEM.NAME]] or id
        end
    end
    found = named and itemByName[named] or nil
    for i = 0, used and #targets or -1 do
        local t = targets[i]
        local a, b = i == 0 and q[Q.SOURCE_ITEM] or t.item, t and t.made and t.made.item
        for _, item in ipairs({ a or 0, b or 0 }) do
            local name = NS.Data.items[item] and NS.Data.items[item][NS.ITEM.NAME]
            local after = name and used:sub(#name + 1, #name + 1)
            found = found or (name and used:sub(1, #name) == name and (after == "" or after == " " or after == ",")
                and item) or nil
        end
    end
    return found
end

-- What an objective's stop says to use ("Use Filled Cerulean Vial on a Vylestem Vine") and that item, for addons that
-- guide where QuestGPS has no stops (InstanceGPS inside dungeons); nil when it's nothing to use
function RT.UseNote(qid, targets, t, sources)
    local using = t.made and sources ~= t.made.get and t.made.useNote
    local note = using or BaitNote(sources)
    local item = note and NoteItem(NS.Data.quests[qid], targets, note)
    return note and note:find("^Use ") and note or nil, item
end

local function ObjectiveStops(stops, qid, state, area, mapKey, px, py, after)
    local q = NS.Data.quests[qid]
    local targets = NS.Objectives.Targets(qid)
    local keys = {}
    local counts = {}
    for _, o in ipairs(q[Q.NPC_OBJECTIVES] or {}) do counts[o[3]] = o[2] end
    for _, o in ipairs(q[Q.ITEM_OBJECTIVES] or {}) do counts[o[3]] = o[2] end
    local covered, unplaced, unplacedOther, slots, helperSlots = {}, {}, false, {}, {}
    for i, t in ipairs(targets) do
        if t.slot then
            slots[t.slot] = true
        end
        local line = state.log[qid] and NS.Objectives.Line(state, qid, targets, i)
        local open = not (line and line.done) and not RT.Held(state, qid, t)
        local helper = open and NS.Objectives.Helper(state, t)
        -- what an objective's item is made from comes in a container you're holding (the Book of Aquor in the
        -- Eridan's Supplies the quest hands over): opening it, where you stand, comes first
        local made = open and t.made
        local box = made and made.box and RT.HeldCount(made.item) < 1 and RT.HeldCount(made.box) > 0 and made.box
        if box then
            local key = "k" .. qid .. ":" .. i
            stops[#stops + 1] = { key = key, kind = "key", qid = qid, item = made.item, count = 1, x = px, y = py,
                radius = 40, stay = 0, after = after, label = "Open " .. made.boxName, place = t.name,
                note = "For the " .. made.name }
            keys[#keys + 1] = key
            if t.slot then
                covered[t.slot] = true
            end
        elseif helper then
            local helperKeys, placed = HelperStops(stops, helper, state, area, mapKey, px, py, after)
            for _, k in ipairs(helperKeys) do
                keys[#keys + 1] = k
            end
            if t.slot then
                covered[t.slot] = placed or nil
                unplaced[t.slot] = not placed or nil
                -- its objective area is where the item is used, not got: no stop there
                helperSlots[t.slot] = true
            end
        elseif open then
            local pts = {}
            if t.point and t.point[1] == area[1] and InZone(area, t.point[2], t.point[3]) then
                pts[1], pts[2] = t.point[2], t.point[3]
            end
            local sources = NS.Objectives.Sources(t)
            local instance, wing, board
            local dungeonQuest = NS.QUEST_TYPE.DUNGEON[q[Q.TYPE] or 0] == true
            local doorPts = {}
            for _, s in ipairs(sources) do
                GiverPoints(s[1], s[2], area, state.events, pts)
                -- found only inside a dungeon or raid, or aboard a ship: its entrance, when it's in this zone (for a
                -- dungeon quest, also when found outside, weighed by how many are inside)
                for d = #doors, 1, -1 do
                    doors[d] = nil
                end
                local name, w, ship = NS.Spawns.AddEntrances(doors, s[1], s[2], area[1], dungeonQuest)
                for d = 1, #doors, 2 do
                    if InZone(area, doors[d], doors[d + 1]) then
                        pts[#pts + 1], pts[#pts + 2] = doors[d], doors[d + 1]
                        doorPts[#doorPts + 1], doorPts[#doorPts + 2] = doors[d], doors[d + 1]
                        board = instance == nil and ship or board
                        instance, wing = instance or name, wing or w
                    end
                end
            end
            -- objects the character can't open yet: say what they take, and get their key first when it's known
            -- where the key comes from
            local lockText, keyTarget, blocked = NS.Objectives.LockNeed(state, t)
            local keyStop = #pts > 0 and keyTarget and RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
            -- crafted anywhere, or made by using an item held that's used anywhere (the Gem of the First Khan, with
            -- the other four gems): the missing reagents are its stops; with all of them held, it's made where you stand
            local usedAnywhere = t.made ~= nil and t.made.use == nil and RT.HeldCount(t.made.item) > 0
            local craftedAnywhere = (t.craft ~= nil or usedAnywhere) and #pts == 0
            local fetchKey = craftedAnywhere and keyTarget
                and RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
            pts = Reachable(pts, area)
            -- a recipe still to get elsewhere (Pattern: Mooncloth, sold in Everlook): no stop where it's made yet
            if #pts > 0 and not (blocked and not keyStop) then
                local x, y = RT.Camp(pts, px, py, area[1], area[2], Remaining(line, counts[t.slot]))
                -- the camp is out in the zone, not at a door: no "Enter" there
                local atDoor = false
                for d = 1, #doorPts, 2 do
                    atDoor = atDoor or (doorPts[d] - x) ^ 2 + (doorPts[d + 1] - y) ^ 2 < RT.CELL * RT.CELL
                end
                instance, wing, board = atDoor and instance or nil, atDoor and wing or nil, atDoor and board or nil
                -- an item made from another is two steps: getting that item, then using it; each its own stop
                local phase = t.made and (sources == t.made.get and "get" or "use") or nil
                -- and one led to its credit (a Tamed Kodo, to Smeed) is a step of its own while it follows
                local key = "o" .. qid .. ":" .. i .. (phase or "") .. (NS.Objectives.Leading(t) and "led" or "")
                local stay = t.kind == NS.Objectives.KIND.EXPLORE and 0 or Remaining(line, counts[t.slot]) * RT.STAY_PER_COUNT
                -- a quest not taken yet has no log line: its count as the log would show it, items already held
                -- counted ("Corrupted Soul Shard: 2/6")
                local label = line and line.text
                    or (not line and t.item and (t.count or 0) > 1
                        and ("%s: %d/%d"):format(t.name, math.min(RT.HeldCount(t.item), t.count), t.count))
                    or t.name
                -- used on creatures, the stop keeps the count and says what to do in its note
                local useNote = phase == "use" and t.made.useNote or nil
                if phase and not useNote then
                    label = (phase == "get" and "Get " or "Use ") .. t.made.name
                end
                label = t.craft and ((t.verb or "Craft") .. " " .. t.name) or label
                -- the objective is inside: the stop is the door, named for the instance
                label = instance and ((board and "Board " or "Enter ") .. instance) or label
                local patrols = not instance and Patrols(sources, area) or nil
                stops[#stops + 1] = {
                    key = key, kind = "objective", qid = qid, target = i, x = x, y = y,
                    radius = t.point and (t.point[4] + 5) or 40,
                    stay = stay, after = keyStop and { keyStop } or after, label = label, place = t.name, points = pts,
                    phase = phase, useNote = useNote,
                    note = instance and ((board and "Aboard: " or "Inside: ") .. (line and line.text or t.name))
                        or lockText or useNote
                        or (NS.Objectives.Leading(t) and t.led.note)
                        or NS.Objectives.RepNote(state, t)
                        or RT.StepNote(qid, sources) or BaitNote(sources) or t.gather or t.hint
                        or (t.craft and ("With " .. (NS.Data.skills[t.craft[1]] or "a Profession")))
                        or (patrols and "Walks a Patrol")
                        -- and which quest it's for, when that's not in the log ("For Salve via Hunting")
                        or (not line and ("For " .. q[Q.NAME])),
                    patrols = patrols,
                    inside = instance,
                    wing = wing,
                    -- an escort under way comes first (RT.NextOf)
                    escort = t.escort ~= nil and line ~= nil,
                    -- the profession's spell, opening its window from a button beside the arrow
                    craftSpell = t.craft and not t.verb and not blocked and RT.ProfessionSpell(t.craft[1]) or nil,
                }
                stops[#stops].useItem = not instance and NoteItem(q, targets, stops[#stops].note) or nil
                keys[#keys + 1] = key
                if t.slot then
                    covered[t.slot] = true
                end
            elseif craftedAnywhere and (fetchKey or not lockText) then
                keys[#keys + 1] = fetchKey or nil
                if t.slot then
                    covered[t.slot] = true
                end
            elseif t.slot then
                unplaced[t.slot] = true
            else
                unplacedOther = true
            end
        elseif t.slot then
            covered[t.slot] = true
        end
    end
    -- Objectives nothing above could place: Blizzard's objective area on this map. An area numbered for none of
    -- the quest's objectives (The Sacred Flame's 10) only counts while an objective without a number is unplaced.
    for _, poi in ipairs(q[Q.POI] or {}) do
        local slot = poi[1]
        if slot >= 0 and not covered[slot] and not helperSlots[slot] and (slots[slot] or unplacedOther)
            and poi[2] == area[1]
            and poi[3] == mapKey - 1 then
            local x, y = Centroid(poi[5])
            if InZone(area, x, y) then
                local key = "a" .. qid .. ":" .. slot
                covered[slot] = true
                local label, place = RT.AreaTarget(q, targets, slot, area[1], x, y)
                local areaOnly = label == "Objective Area"
                -- nothing known stands there: named for its objective's log line, else the quest
                local named
                if areaOnly then
                    label = q[Q.NAME]
                    for i, t in ipairs(targets) do
                        local line = t.slot == slot and state.log[qid] and NS.Objectives.Line(state, qid, targets, i)
                        label = t.slot == slot and (line and line.text or t.name) or label
                        named = t.slot == slot and i or named
                    end
                end
                -- a creature an item calls up there (Shy-Rotam): "Use Sacred Frostsaber Meat", after getting it
                local callText, keyStop, callItem
                for i, t in ipairs(targets) do
                    if t.slot == slot and t.calledBy and not callText then
                        local keyTarget
                        callText, keyTarget = NS.Objectives.LockNeed(state, t)
                        keyStop = keyTarget and RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
                        callItem = RT.HeldCount(t.calledBy) > 0 and t.calledBy or nil
                    end
                end
                stops[#stops + 1] = { key = key, kind = "objective", qid = qid, x = x, y = y, radius = 40, stay = 0,
                    after = keyStop and { keyStop } or after, label = label, place = place, slot = slot,
                    named = named,
                    -- an item made by using another there says how ("Use Felhas Ruby, Then Kill It")
                    note = callText or (place and place:find("^Use ") and place)
                        or (named and targets[named].made and targets[named].made.useNote)
                        or (named and targets[named].rewardedBy and NS.Objectives.FromText(state, targets[named]))
                        or (areaOnly and RT.AREA_ONLY) or nil, useItem = callItem }
                stops[#stops].useItem = callItem or NoteItem(q, targets, stops[#stops].note)
                keys[#keys + 1] = key
            end
        end
    end
    local allPlaced = not unplacedOther
    for slot in pairs(unplaced) do
        allPlaced = allPlaced and covered[slot] == true
    end
    return keys, allPlaced
end

-- The first of these creatures that no one spawns and an item summons (an orphan, by its whistle): it and the item
local function SummonedBy(npcs)
    for _, npc in ipairs(npcs or NONE) do
        local rec = NS.Data.npcs[npc]
        local items = rec and rec[NPC.SUMMONED_BY]
        if items then
            return npc, items[1]
        end
    end
    return nil, nil
end

-- A giver or turn-in an item summons is wherever the character uses the item: with the item held, a stop at `x, y`
-- that says to use it; without it, getting the item first (a key stop) when this zone has it. The stop's key
-- (prefix p or t), or nil when the item comes from nowhere here.
local function SummonedStop(stops, qid, npcs, prefix, label, area, events, x, y, after)
    local npc, item = SummonedBy(npcs)
    local key
    if item then
        local fetch = RT.HeldCount(item) < 1
            and RT.KeyStop(stops, qid, prefix, NS.Objectives.ItemTarget(item, 1) or { sources = NONE },
                { events = events }, area, x, y, after)
        if fetch or RT.HeldCount(item) > 0 then
            key = prefix .. qid
            local rec = NS.Data.items[item]
            stops[#stops + 1] = { key = key, kind = prefix == "t" and "turnin" or "pickup", qid = qid, x = x, y = y,
                radius = 40, stay = 0, after = fetch and { fetch } or after, label = label,
                place = NS.Data.npcs[npc][NPC.NAME], note = "Use " .. (rec and rec[NS.ITEM.NAME] or "the Item"),
                useItem = not fetch and item or nil }
        end
    end
    return key
end

-- Of these givers or turn-ins, one a held item calls up in zone `zone` (an AreaTable zone; nil: the player's), and
-- the item, or nil. It's met wherever the character uses the item, whatever spot it has: such a creature has no
-- spawn of its own, and a server module's spot for it is where it was once seen (a server places the Venomhide
-- Hatchling at Marshal's Refuge). An item that works only in some zones (the hatchling's: Un'Goro Crater, Tanaris
-- and Silithus) calls it up only there; elsewhere its spot is the way.
function RT.CalledHere(npcs, zone)
    local npc, item = SummonedBy(npcs)
    local rec = item and NS.Data.items[item]
    local zones = rec and rec[NS.ITEM.USE_ZONES]
    local usable = zones == nil
    zone = zone or (zones and NS.Position.LastZone())
    for _, z in ipairs(not usable and zones or NONE) do
        usable = usable or z == zone
    end
    local here = item ~= nil and usable and RT.HeldCount(item) > 0
    return here and npc or nil, here and item or nil
end

-- A quest's turn-in NPCs and objects, as { "n", id } and { "o", id }
local function Ends(q)
    local list = {}
    for _, n in ipairs(q[Q.END_NPCS] or NONE) do list[#list + 1] = { "n", n } end
    for _, o in ipairs(q[Q.END_OBJECTS] or NONE) do list[#list + 1] = { "o", o } end
    return list
end

local function TurnInStop(stops, qid, area, events, near, after)
    local q = NS.Data.quests[qid]
    local pts, name = {}, nil
    local called = RT.CalledHere(q[Q.END_NPCS], area[2])
    for _, npc in ipairs(not called and q[Q.END_NPCS] or NONE) do
        GiverPoints("n", npc, area, events, pts)
        name = name or (#pts > 0 and NS.Data.npcs[npc] and NS.Data.npcs[npc][NPC.NAME])
    end
    for _, obj in ipairs(not called and q[Q.END_OBJECTS] or NONE) do
        GiverPoints("o", obj, area, events, pts)
        name = name or (#pts > 0 and NS.Data.objects[obj] and NS.Data.objects[obj][OBJ.NAME])
    end
    -- turned in only inside a dungeon or raid (The Madness Within's Shen'dralar Ancient): the stop is its door
    local instance, wing, board
    for _, e in ipairs(#pts == 0 and not called and Ends(q) or NONE) do
        local doors = {}
        local dn, w, ship = NS.Spawns.AddEntrances(doors, e[1], e[2], area[1])
        for d = 1, #doors, 2 do
            if InZone(area, doors[d], doors[d + 1]) then
                pts[#pts + 1], pts[#pts + 2] = doors[d], doors[d + 1]
                board = instance == nil and ship or board
                instance, wing = instance or dn, wing or w
                name = name or (e[1] == "n" and NS.Data.npcs[e[2]][NPC.NAME] or NS.Data.objects[e[2]][OBJ.NAME])
            end
        end
    end
    local key
    if #pts > 0 then
        local x, y = Nearest(pts, near[1], near[2], area)
        key = "t" .. qid
        local label = "Turn In " .. q[Q.NAME]
        stops[#stops + 1] = { key = key, kind = "turnin", qid = qid, x = x, y = y, radius = instance and 40 or 6,
            stay = 0, after = after, label = instance and ((board and "Board " or "Enter ") .. instance) or label,
            place = name, note = instance and ((board and "Aboard: " or "Inside: ") .. label) or RT.DeadNote(qid, name),
            inside = instance, wing = wing }
    else
        key = SummonedStop(stops, qid, q[Q.END_NPCS], "t", "Turn In " .. q[Q.NAME], area, events, near[1], near[2],
            after)
    end
    return key
end

-- What a pickup or turn-in stop says when its giver is seen only by the dead: "At Gaeriyan, Seen Only by the Dead",
-- with the item to use when it can be used anywhere (one with a place of its own gets a stop there, RT.DeadUseStop);
-- nil for any other
function RT.DeadNote(qid, name)
    local entry = NS.Data.deadOnly and NS.Data.deadOnly[qid]
    local rec = entry and entry[1] ~= 0 and #entry == 1 and NS.Data.items[entry[1]]
    return entry and (("At %s, Seen Only by the Dead"):format(name or "?")
        .. (rec and ("  ·  Use " .. rec[NS.ITEM.NAME]) or "")) or nil
end

-- Before a turn-in only the dead see, using the item that kills the character where it has to be used (the Videre
-- Elixir at the Tanaris graveyard): a "use" stop, done once the character is dead. Its key, or nil when there's
-- none here or the character is dead already.
function RT.DeadUseStop(stops, qid, state, area, px, py)
    local item, _, at = NS.Objectives.DeadOnly(state, qid)
    local pts, key = {}, nil
    for i = 2, at and not UnitIsDeadOrGhost("player") and #at or 0 do
        GiverPoints("o", at[i], area, state.events, pts)
    end
    if #pts > 0 then
        local x, y = Nearest(pts, px, py, area)
        key = "u" .. qid
        stops[#stops + 1] = { key = key, kind = "use", qid = qid, x = x, y = y, radius = 30, stay = 0,
            label = "Use " .. NS.Data.items[item][NS.ITEM.NAME], place = "Then Turn In " .. NS.Data.quests[qid][Q.NAME],
            useItem = item }
    end
    return key
end

local function PickupStop(stops, qid, area, events, px, py, after)
    local q = NS.Data.quests[qid]
    local pts, name, giverNote = {}, nil, nil
    local called = RT.CalledHere(q[Q.START_NPCS], area[2])
    for _, npc in ipairs(not called and q[Q.START_NPCS] or NONE) do
        if NS.Markers.OffersQuests("n", npc) and NS.Availability.Friendly(NS.Player.state, npc) then
            GiverPoints("n", npc, area, events, pts)
            local rec = NS.Data.npcs[npc]
            name = name or (#pts > 0 and rec and rec[NPC.NAME])
            -- a giver offering it only at a stop of its walk (the Gizelton Caravan's): when
            giverNote = giverNote or (#pts > 0 and rec and rec[NPC.NOTE]) or nil
        end
    end
    for _, obj in ipairs(not called and q[Q.START_OBJECTS] or NONE) do
        GiverPoints("o", obj, area, events, pts)
        name = name or (#pts > 0 and NS.Data.objects[obj] and NS.Data.objects[obj][OBJ.NAME])
    end
    local key
    if #pts > 0 then
        local x, y = Nearest(pts, px, py, area)
        key = "p" .. qid
        stops[#stops + 1] = { key = key, kind = "pickup", qid = qid, x = x, y = y, radius = 6, stay = 0, after = after,
            label = "Pick Up " .. q[Q.NAME], place = name, note = RT.DeadNote(qid, name) or giverNote }
    else
        key = RT.ItemStartStop(stops, qid, q, area, events, px, py, after)
            or SummonedStop(stops, qid, q[Q.START_NPCS], "p", "Pick Up " .. q[Q.NAME], area, events, px, py, after)
    end
    return key
end

-- A quest only an item starts is picked up by looting the item: the nearest creature or object here that drops it
-- as often as the item-starter markers ask (NS.Markers.ITEM_DROP_MIN). With the item already in the bags, by using
-- it where the player is (QuestGPS uses it on its own when it can: NS.Automation.UseStartItems), the item on the
-- route card's button.
function RT.ItemStartStop(stops, qid, q, area, events, px, py, after)
    local held
    for _, item in ipairs(q[Q.START_ITEMS] or NONE) do
        held = held or ((GetItemCount(item) or 0) > 0 and NS.Data.items[item] and item)
    end
    local key
    if held then
        key = "p" .. qid
        stops[#stops + 1] = { key = key, kind = "pickup", qid = qid, x = px, y = py, radius = 30, stay = 0,
            after = after, label = "Use " .. NS.Data.items[held][NS.ITEM.NAME], item = held, useHere = true,
            useItem = held, note = "Starts " .. q[Q.NAME] }
    else
        key = RT.LootStartStop(stops, qid, q, area, events, px, py, after)
    end
    return key
end

-- Where the item that starts a quest drops: the nearest creature or object in the zone, or, for one found only
-- inside a dungeon or raid (Baron Aquanis in Blackfathom Deeps), its entrance when that's in the zone
function RT.LootStartStop(stops, qid, q, area, events, px, py, after)
    local best, bx, by, bitem, bname, binstance, bwing, bsource
    for _, item in ipairs(q[Q.START_ITEMS] or NONE) do
        local rec = NS.Data.items[item]
        if rec then
            for gkind, list in pairs({ n = rec[NS.ITEM.DROPS], o = rec[NS.ITEM.OBJECTS] }) do
                for i = 1, #list, 2 do
                    if list[i + 1] >= NS.Markers.ITEM_DROP_MIN then
                        local pts = GiverPoints(gkind, list[i], area, events, {})
                        local instance, wing
                        if #pts == 0 then
                            local doors = {}
                            local dn, w = NS.Spawns.AddEntrances(doors, gkind, list[i], area[1])
                            for d = 1, #doors, 2 do
                                if InZone(area, doors[d], doors[d + 1]) then
                                    pts[#pts + 1], pts[#pts + 2] = doors[d], doors[d + 1]
                                    instance, wing = dn, w
                                end
                            end
                        end
                        local x, y, d = Nearest(pts, px, py, area)
                        if d and (not best or d < best) then
                            local giver = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[list[i]]
                            best, bx, by, bitem, bname = d, x, y, rec, giver and giver[1]
                            binstance, bwing, bsource = instance, wing, giver
                        end
                    end
                end
            end
        end
    end
    local key
    if best then
        key = "p" .. qid
        local label = RT.LootText(bitem, bsource)
        stops[#stops + 1] = { key = key, kind = "pickup", qid = qid, x = bx, y = by, radius = binstance and 40 or 30,
            stay = 0, after = after, label = binstance and ("Enter " .. binstance) or label, place = bname,
            note = binstance and ("Inside: " .. label) or ("Use it to start " .. q[Q.NAME]),
            inside = binstance, wing = bwing }
    end
    return key
end

-- "Loot Strange Water Globe", or with the creature called up by using something first (its bait), "Use Fathom
-- Stone, Then Loot Strange Water Globe"; `source` is the creature's or object's record
function RT.LootText(item, source)
    local bait = source and source[NPC.BAIT]
    return (bait and ("Use " .. table.concat(bait, ", Then ") .. ", Then ") or "") .. "Loot " .. item[NS.ITEM.NAME]
end

local function Center(stops, keys, fallback)
    local sx, sy, n = 0, 0, 0
    local byKey = {}
    for _, s in ipairs(stops) do byKey[s.key] = s end
    for _, k in ipairs(keys) do
        local s = byKey[k]
        sx, sy, n = sx + s.x, sy + s.y, n + 1
    end
    return n > 0 and { sx / n, sy / n } or fallback
end

-- A quest the route picks up: its pickup, objectives and turn-in. A quest the server hands in straight away
-- (auto-complete: never in the log, such as The Super Egg-O-Matic) has no pickup, so nothing ties it to the zone
-- but its hand-in: it joins only when its turn-in and every item it still needs are in the zone (The Spectral
-- Chalice's Gold Bars aren't fetched in Tanaris for a hand-in in Blackrock Depths).
-- A focused one (`partial`) is planned a zone at a time instead: its items where they are (the Hippogryph Eggs), its
-- hand-in once they're held.
-- Returns the first stop's key, and the turn-in key if it's in the zone and so are all its objectives.
local function AddNewQuest(stops, qid, state, area, mapKey, px, py, after, partial)
    local handIn = band(NS.Data.quests[qid][Q.FLAGS] or 0, QF.AUTOCOMPLETE) ~= 0
    local pickup = not handIn and PickupStop(stops, qid, area, state.events, px, py, after) or nil
    local own = handIn and {} or stops
    local first, turnIn
    if pickup or handIn then
        local start = pickup and { pickup } or after
        local objectives, allPlaced = ObjectiveStops(own, qid, state, area, mapKey, px, py, start)
        local afterAll = {}
        for _, k in ipairs(start or {}) do afterAll[#afterAll + 1] = k end
        for _, k in ipairs(objectives) do afterAll[#afterAll + 1] = k end
        if allPlaced then
            turnIn = TurnInStop(own, qid, area, state.events, Center(own, objectives, { px, py }),
                #afterAll > 0 and afterAll or nil)
        end
        first = pickup or objectives[1] or turnIn
    end
    if handIn and (turnIn or (partial and #own > 0)) then
        for _, s in ipairs(own) do stops[#stops + 1] = s end
        first = first or own[1].key
    elseif handIn then
        first = nil
    end
    return first, turnIn
end

-- A quest done for an item another quest needs: in the log, or handed in straight away (auto-complete, such as
-- Gregan's Videre Elixir for an Evoroot), its objectives then its turn-in, each zone its own part; just the turn-in
-- once complete; not yet taken, its pickup first. Its turn-in key, or else its other keys, are what the other
-- quest's turn-in waits on.
HelperStops = function(stops, rq, state, area, mapKey, px, py, after)
    local keys, placed, turnIn = {}, false, nil
    local status = state.log[rq]
    local handIn = band(NS.Data.quests[rq][Q.FLAGS] or 0, QF.AUTOCOMPLETE) ~= 0
    if status == STATUS.COMPLETE then
        turnIn = TurnInStop(stops, rq, area, state.events, { px, py }, after)
    elseif status or handIn then
        local objectives, allPlaced = ObjectiveStops(stops, rq, state, area, mapKey, px, py, after)
        for _, k in ipairs(objectives) do keys[#keys + 1] = k end
        placed = #objectives > 0
        turnIn = allPlaced and TurnInStop(stops, rq, area, state.events, Center(stops, objectives, { px, py }),
            #objectives > 0 and objectives or after) or nil
    else
        local first
        first, turnIn = AddNewQuest(stops, rq, state, area, mapKey, px, py, after)
        keys[#keys + 1] = first
        placed = first ~= nil
    end
    if turnIn then
        keys = { turnIn }
    end
    return keys, placed or turnIn ~= nil
end

local function Repeatable(q)
    return band(q[Q.FLAGS] or 0, QF.DAILY + QF.WEEKLY + QF.MONTHLY + QF.REPEATABLE) ~= 0
end

-- Server modules' say on which quests Completionist Assist picks up: fn(qid) returns false to leave one out
RT.pickupFilters = {}
function RT.AddPickupFilter(fn)
    RT.pickupFilters[#RT.pickupFilters + 1] = fn
end

-- The Routes page's say: which quest types (NS.Markers.Type) Completionist Assist picks up, by their opts field
local PICK_FIELD = { Event = "pickEvent", PvP = "pickPvP", Dungeon = "pickDungeon", Profession = "pickProfession" }

-- Whether a follow-up can be taken once the route's quests are done (`sim`). A quest whose starting item is only got
-- while another is in the log (Q.START_DURING) counts that one as in the log when the route plans it: the route does
-- it while it's there, though `sim` has it turned in already.
-- The quests naming a quest as a previous one (either sign) or as the one their starting item needs in the log,
-- indexed once: a route's follow-ups are looked for among them
local followersOf
local function FollowersOf(qid)
    if not followersOf then
        followersOf = {}
        local function Add(of, id)
            local list = followersOf[of] or {}
            list[#list + 1] = id
            followersOf[of] = list
        end
        for id, q in pairs(NS.Data.quests) do
            for _, p in ipairs(q[Q.PREV] or NONE) do
                Add(math.abs(p), id)
            end
            for _, g in ipairs(q[Q.START_DURING] or NONE) do
                Add(g, id)
            end
        end
    end
    return followersOf[qid] or NONE
end

-- The follow-up passes' turned-in quests and log, reused by every plan
local simRewarded, simLog = {}, {}
local function Refill(t, from)
    for k in pairs(t) do
        t[k] = nil
    end
    for k, v in pairs(from) do
        t[k] = v
    end
    return t
end

local function SimCanTake(sim, qid, q, planned)
    local saved = {}
    for _, g in ipairs(q[Q.START_DURING] or NONE) do
        if planned[g] then
            saved[#saved + 1] = { g, sim.log[g], sim.rewarded[g] }
            sim.log[g], sim.rewarded[g] = STATUS.INCOMPLETE, nil
        end
    end
    local ok = NS.Availability.CanTake(sim, qid)
    for _, s in ipairs(saved) do
        sim.log[s[1]], sim.rewarded[s[1]] = s[2], s[3]
    end
    return ok
end

-- Server modules' say on factions whose standing can't drop: fn(faction, value) returns true for one (a server that
-- locks reputation at Exalted). A rival locked that way costs nothing to grind against.
RT.repLocks = {}
function RT.AddRepLock(fn)
    RT.repLocks[#RT.repLocks + 1] = fn
end

local function Locked(faction, value)
    local locked = false
    for _, fn in ipairs(RT.repLocks) do
        locked = locked or fn(faction, value) == true
    end
    return locked
end

-- Whether faction `other` leads its rival `faction` in standings `rep`: stands higher, or the same with the lower
-- ID; one whose standing can't drop never leads, since grinding against it costs nothing
function RT.RivalLeads(faction, other, rep)
    local mine, theirs = rep[faction] or 0, rep[other] or 0
    return (theirs > mine or (theirs == mine and other < faction)) and not Locked(other, theirs)
end

-- Of two rival factions' reputation goals (Gelkis and Magram: each side's kills cost the other five times what they
-- earn), a route picks up only the side the character stands higher with, the lower faction ID on a tie; the other
-- side's quests are left to focus by hand. A side the player picked (NS.Sides) decides instead.
function RT.RivalSide(qid)
    local goal = NS.Data.quests[qid] and NS.Data.quests[qid][Q.REP_GOAL]
    local rivals = goal and NS.Data.repRivals and NS.Data.repRivals[goal[1]] or NONE
    local rep = NS.Player.state.rep or NONE
    local losing = false
    for _, other in ipairs(rivals) do
        losing = losing or RT.RivalLeads(goal[1], other, rep)
    end
    local decided, otherSide = NS.Sides.Decided(NS.Player.state, qid)
    return (decided and otherSide) or (not decided and losing)
end

-- A pickup of a side not picked yet asks the player to pick one (NS.Sides), once a session
local function Wanted(qid, opts, low)
    local field = PICK_FIELD[NS.Markers.Type(qid, MK.AVAILABLE)]
    local state = NS.Player.state
    local wanted = not (low and opts.pickLow == false) and not (field and opts[field] == false)
        and not RT.RivalSide(qid) and not NS.Sides.Excluded(state, qid)
    for _, fn in ipairs(RT.pickupFilters) do
        wanted = wanted and fn(qid) ~= false
    end
    if wanted then
        NS.Sides.AskIfUndecided(state, qid)
    end
    return wanted
end

-- Every stop for the zone. opts: completionist (pick up the zone's quests on offer, low-level ones included,
-- and their follow-ups). With `only`, just that quest's stops; with `chain` too (the quests from `only` on to an
-- Upcoming quest focused, ZQ.Chain), each later one's after the one before it, while their turn-ins are in the zone.
function RT.Build(state, area, mapKey, px, py, opts, only, chain)
    local stops = {}
    local planned, turnIns = {}, {}
    for qid, status in pairs(state.log) do
        if NS.Data.quests[qid] and (only == nil or qid == only) then
            planned[qid] = true
            if status == STATUS.INCOMPLETE then
                local objectives, allPlaced = ObjectiveStops(stops, qid, state, area, mapKey, px, py, nil)
                if allPlaced then
                    turnIns[qid] = TurnInStop(stops, qid, area, state.events, Center(stops, objectives, { px, py }),
                        objectives)
                end
            elseif status == STATUS.COMPLETE then
                -- a turn-in only the dead see waits for the item that lets the character see it, got by its quest
                -- first when it isn't held (Meet at the Grave: another Videre Elixir from Gregan)
                local _, helper = NS.Objectives.DeadOnly(state, qid)
                local helperKeys, placed
                if helper then
                    helperKeys, placed = HelperStops(stops, helper, state, area, mapKey, px, py, nil)
                end
                local use = not helper and RT.DeadUseStop(stops, qid, state, area, px, py)
                if not helper or placed then
                    turnIns[qid] = TurnInStop(stops, qid, area, state.events, { px, py },
                        use and { use } or helperKeys)
                end
            end
        end
    end
    -- one quest not taken yet (a focus from Zone Quests): its pickup, then the rest
    if only and not planned[only] and NS.Data.quests[only] and not state.rewarded[only]
        and NS.Availability.CanTakeSoon(state, only) then
        planned[only] = true
        turnIns[only] = select(2, AddNewQuest(stops, only, state, area, mapKey, px, py, nil, true))
    end
    -- the chain on from it: each quest picked up once the one before is turned in here
    local before = only
    for _, qid in ipairs(chain or NONE) do
        local follows = qid ~= only and before and turnIns[before] and not planned[qid] and NS.Data.quests[qid]
        if follows then
            planned[qid] = true
            turnIns[qid] = select(2, AddNewQuest(stops, qid, state, area, mapKey, px, py, { turnIns[before] }))
        end
        before = (qid == only or follows) and qid or nil
    end
    if opts.completionist and only == nil then
        for _, s in ipairs(stops) do
            if s.kind == "turnin" then turnIns[s.qid] = s.key end
        end
        for qid, kind in pairs(NS.MapPins.Classified()) do
            local q = NS.Data.quests[qid]
            if not planned[qid] and (kind == MK.AVAILABLE or kind == MK.LOW) and not Repeatable(q)
                and Wanted(qid, opts, kind == MK.LOW) then
                planned[qid] = true
                local _, turnIn = AddNewQuest(stops, qid, state, area, mapKey, px, py, nil)
                turnIns[qid] = turnIn
            end
        end
        -- Follow-ups: what opens once the route's turn-ins are done and its pickups taken
        local sim = {}
        for k, v in pairs(state) do sim[k] = v end
        -- copied once into kept tables: a main's thousands of turned-in quests, three times a plan, were most of a
        -- plan's garbage. Each pass only adds to what the one before planned, so it goes on top.
        local rewarded, log = Refill(simRewarded, state.rewarded), Refill(simLog, state.log)
        for _ = 1, RT.FOLLOW_UP_DEPTH do
            for qid in pairs(planned) do
                if turnIns[qid] then
                    rewarded[qid], log[qid] = true, nil
                elseif not rewarded[qid] then
                    log[qid] = log[qid] or STATUS.INCOMPLETE
                end
            end
            sim.rewarded, sim.log = rewarded, log
            local added = false
            -- only a quest following a planned one can open up: its previous quest, or the one its item needs
            local candidates = {}
            for p in pairs(planned) do
                for _, id in ipairs(FollowersOf(p)) do
                    candidates[id] = true
                end
            end
            for qid in pairs(candidates) do
                local q = NS.Data.quests[qid]
                if not planned[qid] and (q[Q.PREV] or q[Q.START_DURING]) and NS.Availability.IsOffered(q)
                    and not Repeatable(q)
                    and Wanted(qid, opts, NS.Markers.IsLow(q, state.level, GetQuestGreenRange()))
                    and NS.Availability.HasGiver(sim, q) and SimCanTake(sim, qid, q, planned) then
                    local after = {}
                    for _, p in ipairs(q[Q.PREV] or NONE) do
                        local key = p > 0 and turnIns[p] or (p < 0 and ("p" .. -p))
                        if key then after[#after + 1] = key end
                    end
                    -- its starting item is only got while that quest is in the log: after its pickup
                    for _, g in ipairs(q[Q.START_DURING] or NONE) do
                        if planned[g] then after[#after + 1] = "p" .. g end
                    end
                    if #after > 0 then
                        planned[qid] = true
                        local pickup, turnIn = AddNewQuest(stops, qid, sim, area, mapKey, px, py, after)
                        turnIns[qid] = turnIn
                        added = added or pickup ~= nil
                    end
                end
            end
            if not added then
                break
            end
        end
    end
    -- a quest done for another's item can also be in the log or on offer itself: its stops once
    local seen, unique = {}, {}
    for _, s in ipairs(stops) do
        if not seen[s.key] then
            seen[s.key] = true
            unique[#unique + 1] = s
        end
    end
    return unique
end

-- Counts of items a server keeps for the character outside the bags and counts toward quests (module hook)
local heldCounts = {}
function RT.AddHeldCount(fn)
    heldCounts[#heldCounts + 1] = fn
end

function RT.HeldCount(item)
    local count = GetItemCount(item) or 0
    for i = 1, #heldCounts do
        count = count + (heldCounts[i](item) or 0)
    end
    return count
end

-- An item objective of a quest not in the log whose items the character already has
function RT.Held(state, qid, t)
    return state.log[qid] == nil and t.item ~= nil and RT.HeldCount(t.item) >= t.count
end

-- Flights taken: each flight stop's key and when it was taken, from the flight map's click (TakeTaxiNode, hooked
-- in Travel.lua) or seeing the player on a taxi. instant flights (a server) flights land at once, so the player
-- may never be seen on one; and with the world map open on another map the position stays where the flight left
-- from. A flight taken counts as done, and isn't offered again, for RT.FLOWN_FOR seconds, or until the player is
-- seen RT.FLOWN_LEFT yards from where it left (RT.ForgetLeftFlights): back there after that (Orgrimmar to Valormok
-- for one delivery, back for the next), the same flight is the way again.
RT.FLOWN_FOR, RT.FLOWN_LEFT = 300, 500
local flown, flownMap, flownX, flownY = {}, {}, {}, {}

local function Flown(key)
    local at = flown[key]
    return at ~= nil and GetTime() - at < RT.FLOWN_FOR
end

local function MarkFlown(plan)
    for _, s in ipairs(plan and plan.route or NONE) do
        if s.kind == "travel" and s.toNode and not Flown(s.key) then
            flown[s.key], flownMap[s.key], flownX[s.key], flownY[s.key] = GetTime(), s.landMap, s.x, s.y
        end
    end
end

function RT.ForgetLeftFlights(map, x, y)
    for key in pairs(flown) do
        if map ~= flownMap[key] or NS.Route.Distance(x, y, flownX[key], flownY[key]) > RT.FLOWN_LEFT then
            flown[key], flownMap[key], flownX[key], flownY[key] = nil, nil, nil, nil
        end
    end
end

-- The player took a flight: the flights planned (the route's and the focused quest's) are done, and the way on is
-- planned again from where it lands
function RT.TookFlight()
    MarkFlown(RT.active and RT or nil)
    MarkFlown(NS.RouteView.FocusedPlan())
    NS.RouteView.TravelChanged()
    RT.Soon(nil, true)
end

-- For tests: forget the flights taken
function RT.ForgetFlights()
    flown, flownMap, flownX, flownY = {}, {}, {}, {}
end

-- Whether the character has done a stop
function RT.IsDone(stop, state)
    local status = state.log[stop.qid]
    local done
    if stop.kind == "key" then
        done = RT.HeldCount(stop.item) >= (stop.count or 1) or state.rewarded[stop.qid] == true
    elseif stop.kind == "use" then
        done = UnitIsDeadOrGhost("player") == 1 or state.log[stop.qid] == nil
    elseif stop.kind == "travel" and stop.toZone then
        local _, _, _, key = NS.Position.Player()
        local area = key and NS.Spawns.MapArea(key)
        done = area ~= nil and area[2] == stop.toZone
    elseif stop.kind == "travel" and stop.toMap then
        -- a ship or portal: done once on the other side
        local x, y, map = NS.Position.Player()
        done = map == stop.toMap and (map ~= stop.fromMap or NS.Route.Distance(x, y, stop.toX, stop.toY) < 300)
    elseif stop.kind == "travel" then
        done = UnitOnTaxi("player") == 1 or Flown(stop.key)
    elseif stop.kind == "pickup" then
        done = status ~= nil or state.rewarded[stop.qid] == true
    elseif stop.kind == "turnin" then
        done = status == nil and state.rewarded[stop.qid] == true
    else
        done = status == STATUS.COMPLETE or (status == nil and state.rewarded[stop.qid] == true)
        local i = stop.target
        local targets = NS.Objectives.Targets(stop.qid)
        if not done and status == STATUS.INCOMPLETE then
            local line = i and targets[i] and NS.Objectives.Line(state, stop.qid, targets, i)
            done = line and line.done or false
        elseif not done and i and targets[i] then
            done = RT.Held(state, stop.qid, targets[i])
        end
    end
    return done
end

-- RT.Order's legs between the stops (index 0 the start): the way around cliffs where the zone has regions
-- (NS.Regions), else nil for the straight line
local function RegionLegs(list, px, py, map, zone)
    local RG = NS.Regions
    local grid, start = RG.At(map, px, py, zone)
    local at, found = {}, start ~= nil
    for i, s in ipairs(list) do
        local g, r = RG.At(map, s.x, s.y, zone)
        at[i] = g == grid and r or nil
        found = found or at[i] ~= nil
    end
    -- one search from each stop, to every connection, prices all its legs (asked for one stop's legs after another)
    local from, row
    return found and grid and function(a, b)
        local ra, ax, ay = a == 0 and start or at[a], a == 0 and px or list[a].x, a == 0 and py or list[a].y
        local rb, s = at[b], list[b]
        local yards
        if ra and rb then
            row = from == a and row or RG.LegsFrom(grid, ra, ax, ay)
            from = a
            yards = RG.Reach(grid, row, ra, ax, ay, rb, s.x, s.y)
        end
        return yards
    end or nil
end

-- Orders the stops from (px, py); stops whose `after` names a stop that isn't there are free of that rule. With
-- the continent `map` and AreaTable `zone`, legs go around the zone's cliffs (NS.Regions).
function RT.Order(stops, px, py, map, zone)
    local index = {}
    for i, s in ipairs(stops) do index[s.key] = i end
    local list = {}
    for i, s in ipairs(stops) do
        local after = {}
        for _, k in ipairs(s.after or {}) do
            if index[k] then after[#after + 1] = index[k] end
        end
        list[i] = { x = s.x, y = s.y, stay = s.stay, after = after }
    end
    local out = {}
    local legs = map and zone and NS.Passes.Applies(map) and RegionLegs(list, px, py, map, zone) or nil
    for _, i in ipairs(NS.Route.Order(list, px, py, #list > 50 and 2 or 4, legs)) do
        out[#out + 1] = stops[i]
    end
    return out
end

------------------------------------------------------------------------ the active route

RT.active = false
RT.route = {}
RT.skipped = {}

local function KeySet(stops, state, skipped)
    local keys = {}
    for _, s in ipairs(stops) do
        if not skipped[s.key] and not RT.IsDone(s, state) then
            keys[#keys + 1] = s.key
        end
    end
    table.sort(keys)
    return table.concat(keys, ",")
end

-- The way to (tx, ty on continent tmap) when riding isn't quickest: a "travel" stop, with where it lands (landX,
-- landY, landMap). A flight's stop is at the flight master and done once in the air; a teleport's is cast where
-- the player stands, by clicking the arrow (stop.cast). Nil in flight. `across`: the target is in another zone,
-- the one with map key `zoneKey`; the player is in the one with `playerKey`. Riding there goes through the passes
-- between zones (NS.Passes): when riding is quickest, the first pass on the way is the stop ("To Winterspring",
-- "Through Timbermaw Hold"), done once the player is in the zone past it; inside one zone it goes around the zone's
-- cliffs (NS.Regions). `owner`: the plan it's for (RT.NewPlan),
-- the route by default.
-- With `log` (a table), how each way was weighed goes into it (TR.Plan's opts.log), for /qgps debug travel.
function RT.TravelStop(state, map, x, y, tmap, tx, ty, across, zoneKey, playerKey, owner, log)
    owner = owner or RT
    local TR = NS.Travel
    local area = zoneKey and NS.Spawns.MapArea(zoneKey)
    local zone = area and area[2] or nil
    local here = playerKey and NS.Spawns.MapArea(playerKey)
    local pzone = here and here[2] or nil
    -- already standing in the target's zone, whatever map key the zone came by
    across = across and not (zone and pzone == zone)
    local flying = UnitOnTaxi("player") == 1
    if flying then
        MarkFlown(owner)
    end
    -- every way weighed is reckoned the same way, over the regions, the player's own ride included (NS.Regions.Coarse)
    NS.Regions.Coarse(true)
    local yards, pass, blocked
    if not flying and map == tmap and NS.Passes.Applies(map) then
        if across then
            yards, pass, blocked = NS.Passes.Way(map, x, y, pzone, tx, ty, zone)
            -- no riding out from where the player stands: only a flight or a warp leaves
            yards = blocked and math.huge or yards
        else
            yards = NS.Regions.Yards(map, x, y, tx, ty, pzone)
        end
    end
    -- a follower out with the character (a summoned saber) is left behind by a warp or a flight: on foot
    local plan = not flying and not NS.Objectives.Escorting(state) and TR.Plan(map, x, y, tmap, tx, ty, {
        flights = NS.db.route.flights, side = TR.Side(), speed = TR.RideSpeed(state.level or 1),
        known = NS.charDB.taxi, across = across, zone = zone, fromZone = pzone, rideYards = yards, log = log }) or nil
    NS.Regions.Coarse(false)
    if log then
        table.insert(log, 1, ("From %.0f, %.0f (map %s, zone %s) to %.0f, %.0f (map %s, zone %s), %s"):format(x, y,
            tostring(map), tostring(pzone), tx, ty, tostring(tmap), tostring(zone),
            across and "into another zone" or "inside the zone"))
    end
    local stop
    local crossing = plan and plan.kind == "crossing" and NS.Data.crossings[plan.crossing]
    -- a ship or portal far off is flown toward first; the crossing is planned again from the landing
    if crossing and plan.reach then
        plan = plan.reach
    elseif crossing then
        local land = plan.land
        stop = { key = "cross" .. plan.crossing, kind = "travel", qid = owner.quest, x = crossing[TR.C_X],
            y = crossing[TR.C_Y], radius = 20, label = TR.CrossingLabel(crossing), place = crossing[TR.C_FROM],
            fromMap = map, toMap = crossing[TR.C_TO_MAP], toX = crossing[TR.C_TO_X], toY = crossing[TR.C_TO_Y],
            landX = land[TR.C_TO_X], landY = land[TR.C_TO_Y], landMap = land[TR.C_TO_MAP] }
        plan = nil
    end
    if plan and plan.kind == "flight" then
        local from, to = NS.Data.taxiNodes[plan.from], NS.Data.taxiNodes[plan.to]
        stop = { key = "fly" .. plan.from .. "-" .. plan.to, kind = "travel", qid = owner.quest, x = from[2],
            y = from[3], radius = 8, label = "Fly to " .. TR.ShortName(plan.to), place = TR.ShortName(plan.from),
            landX = to[2], landY = to[3], landMap = map, toNode = plan.to }
        -- a flight just taken: planned again from a position still where it left from, it isn't the way on
        stop = not Flown(stop.key) and stop or nil
    elseif plan then
        local t = plan.teleport
        stop = { key = t.key, kind = "travel", qid = owner.quest, x = x, y = y, radius = math.huge, label = t.label,
            hint = t.hint, cast = t.cast, landX = t.x, landY = t.y, landMap = t.map }
    elseif pass then
        local p = NS.Data.passes[map][pass]
        local label, place, toZone = NS.Passes.Label(map, pass, pzone)
        stop = { key = "pass" .. map .. ":" .. pass, kind = "travel", qid = owner.quest, x = p[3], y = p[4],
            radius = 30, label = label, place = place, toZone = toZone, landX = p[3], landY = p[4], landMap = map }
    end
    return stop and not owner.skipped[stop.key] and stop or nil
end

local FirstStop

-- For /qgps debug travel: how the way to the shown plan's next stop is weighed from where the player is now, as
-- lines to print
function RT.DebugTravel()
    local plan = NS.RouteView.ShownPlan()
    local state = NS.Player.state
    local x, y, map, playerKey = NS.Position.Player()
    local first = plan and x and FirstStop(plan, state)
    local lines = {}
    if first then
        local mapKey = plan.mapKey or playerKey
        local tmap = plan.area and plan.area[1] or map
        local travel = RT.TravelStop(state, map, x, y, tmap, first.x, first.y, mapKey ~= playerKey, mapKey, playerKey,
            plan, lines)
        table.insert(lines, 1, ("Next stop: %s; the plan's zone key %s, yours %s; it leads with %s"):format(
            first.label or first.key, tostring(mapKey), tostring(playerKey), tostring(plan.leadKey)))
        lines[#lines + 1] = "The way now: " .. (travel and travel.label or "riding")
    else
        lines[1] = "No route or focused quest with a stop ahead, or no position to plan from."
    end
    lines[#lines + 1] = ("Quest log updates this session: %d, %d of them changed the log"):format(
        NS.Player.logUpdates, NS.Player.logChanges)
    return lines
end

-- A plan of its own for one quest, zone after zone to its turn-in: the focused quest's (RouteView). The zone route
-- is a plan too, RT itself, with no quest: { quest, zoneKey, skipped, route, keys, mapKey, area, picked }.
function RT.NewPlan(qid)
    return { quest = qid, skipped = {}, route = {} }
end

-- The first stop of a planned route still to do, past its travel
FirstStop = function(plan, state)
    for _, s in ipairs(plan.route or NONE) do
        if s.kind ~= "travel" and not plan.skipped[s.key] and not RT.IsDone(s, state) then
            return s
        end
    end
    return nil
end

-- Orders a plan's stops again from (x, y) on `map` when that puts first a stop RT.REORDER_GAIN yards nearer on foot
-- than the one next now (Raging Owlbeasts walked into on the way to the Ragged ones); a smaller gain keeps the order,
-- so the arrow doesn't flip. Only a quest's own plan, and not while it leads with travel; a zone route's order is a
-- tour of the zone. Returns whether it did.
RT.REORDER_GAIN = 100
function RT.Reorder(plan, x, y, map)
    local state = NS.Player.state
    local area = plan.area
    local first = plan.quest and x and area and area[1] == map and not plan.leadKey and FirstStop(plan, state)
    local todo = {}
    for _, s in ipairs(first and plan.route or NONE) do
        if not plan.skipped[s.key] and not RT.IsDone(s, state) then
            todo[#todo + 1] = s
        end
    end
    local route = first and RT.Order(todo, x, y, map, area[2])
    local lead = route and route[1]
    local better = lead and lead ~= first and NS.Regions.Yards(map, x, y, lead.x, lead.y, area[2]) + RT.REORDER_GAIN
        < NS.Regions.Yards(map, x, y, first.x, first.y, area[2])
    if better then
        plan.route = route
    end
    return better or false
end

-- Plans `plan` again when the set of stops still to do changed (one finished, one appeared, one skipped, a flight
-- worth taking or no longer); otherwise the order stays as it is so the arrow doesn't flip while the player walks.
-- Returns whether it did. Plans from the player's position, or from (x, y) on `map` in zone `playerKey` when given.
function RT.Replan(plan, force, x, y, map, playerKey)
    local changed = false
    if not x then
        x, y, map, playerKey = NS.Position.Player()
    end
    local state = NS.Player.state
    -- a quest's route follows it: the zone it leads to now, so it moves on once a zone's part is done
    local mapKey, tx, ty, tmap
    if plan.quest then
        mapKey, _, tx, ty, tmap = RT.QuestZone(state, plan.quest, map, x, y)
    end
    mapKey = mapKey or plan.zoneKey or playerKey
    local area = mapKey and NS.Spawns.MapArea(mapKey)
    local travel = x and tx and RT.TravelStop(state, map, x, y, tmap, tx, ty, mapKey ~= playerKey, mapKey,
        playerKey, plan)
    -- the stops are ordered from where the trip lands
    local ox, oy, omap = x, y, map
    if travel then
        ox, oy, omap = travel.landX, travel.landY, travel.landMap
    elseif ox and area and area[1] ~= omap then
        -- a zone on another continent with no way there known: ordered from where the quest goes next, or a zone
        -- route's middle; the arrow says to travel there (RV.Target)
        local far = tx and tmap == area[1]
        ox = far and tx or (area[6] + area[7]) / 2
        oy = far and ty or (area[4] + area[5]) / 2
        omap = area[1]
    end
    local tmap = area and area[1] or map
    if ox and area and area[1] == omap then
        local stops = RT.Build(state, area, mapKey, ox, oy, NS.db.route, plan.quest, plan.chain)
        local base = KeySet(stops, state, plan.skipped)
        -- a zone route's way to its first stop is checked again from where the player is now, so a flight planned
        -- from where the route started doesn't stay once the player has gone another way
        local first = not plan.quest and FirstStop(plan, state)
        travel = travel or (first and RT.TravelStop(state, map, x, y, tmap, first.x, first.y, mapKey ~= playerKey,
            mapKey, playerKey, plan))
        local keys = base .. (travel and ("," .. travel.key) or "")
        if force or keys ~= plan.keys or mapKey ~= plan.mapKey then
            local todo = {}
            for _, s in ipairs(stops) do
                if not plan.skipped[s.key] and not RT.IsDone(s, state) then
                    todo[#todo + 1] = s
                end
            end
            local route = RT.Order(todo, ox, oy, omap, area[2])
            -- a zone route travels to its first stop when that's quicker (a warp landing across the zone)
            if not plan.quest then
                travel = route[1] and RT.TravelStop(state, map, x, y, tmap, route[1].x, route[1].y,
                    mapKey ~= playerKey, mapKey, playerKey, plan)
            end
            if travel then
                table.insert(route, 1, travel)
            end
            plan.route, plan.mapKey, plan.area = route, mapKey, area
            plan.keys = base .. (travel and ("," .. travel.key) or "")
            plan.leadKey = travel and travel.key or nil
            changed = true
        else
            -- the same stops in the same order, their camps from where the player is now (RT.Camp weighs the walk)
            local byKey = {}
            for _, s in ipairs(stops) do
                byKey[s.key] = s
            end
            for _, s in ipairs(plan.route) do
                local fresh = s.kind == "objective" and byKey[s.key]
                if fresh and (fresh.x ~= s.x or fresh.y ~= s.y) then
                    s.x, s.y, s.points = fresh.x, fresh.y, fresh.points
                    changed = true
                end
            end
            changed = (not travel and RT.Reorder(plan, ox, oy, omap)) or changed
        end
    end
    return changed
end

-- As the player moves, whether the way to the zone route's first stop (a flight, a warp, a pass) is still the one
-- planned: a flight planned from where the route started drops once the player has gone another way. Only that way
-- is worked out, not the stops (a whole plan takes a noticeable moment); the route is planned again when it changed.
function RT.CheckWay()
    local state = NS.Player.state
    local x, y, map, playerKey = NS.Position.Player()
    if x then
        RT.ForgetLeftFlights(map, x, y)
    end
    -- a chain route travels as a quest's own plan does: planned again from here, which keeps the order unless its
    -- stops or the way to the chain's next zone changed
    local chain = RT.active and RT.goal ~= nil
    local first = RT.active and not chain and x and FirstStop(RT, state)
    local tmap = RT.area and RT.area[1] or map
    local travel = first and RT.TravelStop(state, map, x, y, tmap, first.x, first.y, RT.mapKey ~= playerKey,
        RT.mapKey, playerKey, RT)
    local changed = first and (travel and travel.key or nil) ~= RT.leadKey
    if changed then
        RT.Update(true)
    elseif chain then
        changed = RT.Update()
    end
    return changed or false
end

function RT.Update(force)
    local changed = RT.active and RT.Replan(RT, force)
    if changed then
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
    return changed
end

-- The continents' map IDs, from the continent maps (no AreaTable zone)
local continents
local function Continents()
    if not continents then
        continents = {}
        for _, area in pairs(NS.Data.maps) do
            if area[2] == 0 then
                continents[#continents + 1] = area[1]
            end
        end
        table.sort(continents)
    end
    return continents
end

-- Where the quest goes next, as a world point and its continent: the nearest next point on the player's
-- continent, or the first one found on another
-- The quest's next point (nearest on the player's continent, else on another), its continent, and the terrain
-- zone of the spawn it is when that's known
local function NextPoint(state, qid, pmap, px, py)
    local bx, by, best, bi
    local pts = (pmap and px) and NS.Tracker.Points(state, qid, pmap) or {}
    for i = 1, #pts, 2 do
        local dx, dy = pts[i] - px, pts[i + 1] - py
        local d = dx * dx + dy * dy
        if not best or d < best then
            bx, by, best, bi = pts[i], pts[i + 1], d, i
        end
    end
    if bx then
        return bx, by, pmap, pts.zones and pts.zones[bi]
    end
    for _, c in ipairs(Continents()) do
        pts = c ~= pmap and NS.Tracker.Points(state, qid, c) or {}
        if pts[1] then
            return pts[1], pts[2], c, pts.zones and pts.zones[1]
        end
    end
    -- given or turned in by a creature no one spawns that a held item calls up (the Venomhide Hatchling): wherever
    -- the player is
    local q = NS.Data.quests[qid]
    local status = state.log[qid]
    local npcs = q and (status == STATUS.COMPLETE and q[Q.END_NPCS] or status == nil and q[Q.START_NPCS]) or nil
    local zone = px and NS.Spawns.GuessZone(pmap, px, py)
    if zone and RT.CalledHere(npcs, zone) then
        return px, py, pmap, zone
    end
    return nil
end

-- The zone a route for this quest covers, as a map key: the zone map holding where the quest goes next, the one
-- for the terrain zone the point's spawn is in first (map rectangles overlap: Tanaris's takes in the edge of
-- Un'Goro Crater), then the quest's own zone, then the smallest, so a city wins over the zone around it; or the
-- quest's own zone when it has no point at all. Also says whether that zone is on the player's continent, and
-- gives the point (x, y, continent) when there is one.
function RT.QuestZone(state, qid, pmap, px, py)
    local q = NS.Data.quests[qid]
    local questZone = q and (q[Q.SORT] or 0) > 0 and q[Q.SORT] or nil
    local bx, by, bmap, terrain = NextPoint(state, qid, pmap, px, py)
    local key, keyArea, size
    for id, area in pairs(NS.Data.maps) do
        local fits
        if bx then
            fits = area[1] == bmap and area[2] ~= 0 and InZone(area, bx, by)
        else
            fits = questZone ~= nil and area[2] == questZone
        end
        if fits then
            local s = (terrain and area[2] == terrain and -1) or (area[2] == questZone and 0)
                or math.abs((area[4] - area[5]) * (area[6] - area[7]))
            if not size or s < size then
                key, keyArea, size = id + 1, area, s
            end
        end
    end
    return key, keyArea ~= nil and keyArea[1] == pmap, bx, by, bmap
end

-- The zone route's quests that finish elsewhere: in the log, filed under the route's zone (the Zone Quests list's
-- zones), with where they go next in another zone (RT.QuestZone), nearest first, those on another continent last.
-- Words of the High Chief, from Winterspring, is turned in to Kelek Skykeeper in Felwood. The route goes on to them
-- once its zone's own stops are done (RouteView's tail).
function RT.Elsewhere(state, x, y, map)
    local zone = RT.area and RT.area[2]
    local found, far = {}, {}
    for qid in pairs(zone and state.log or NONE) do
        local filed = false
        for _, z in ipairs(NS.Data.quests[qid] and NS.Data.quests[qid][Q.ZONES] or NONE) do
            filed = filed or z == zone
        end
        local key, _, tx, ty, tmap
        if filed and not RT.tailSkipped[qid] then
            key, _, tx, ty, tmap = RT.QuestZone(state, qid, map, x, y)
        end
        if key and key ~= RT.mapKey then
            found[#found + 1] = qid
            far[qid] = tmap == map and tx and NS.Route.Distance(x, y, tx, ty) or math.huge
        end
    end
    table.sort(found, function(a, b) return far[a] < far[b] or (far[a] == far[b] and a < b) end)
    return found
end

-- The next stop not done yet, and how many are left
-- The next stop not done yet (the one picked on the map with RT.GoNext first, while it's still to do, then an
-- escort's: the creature walking with the player won't wait), and how many are left
function RT.NextOf(plan)
    local state = NS.Player.state
    local left, first, picked, escort = 0, nil, nil, nil
    for _, s in ipairs(plan.route) do
        if not plan.skipped[s.key] and not RT.IsDone(s, state) then
            left = left + 1
            first = first or s
            picked = picked or (s.key == plan.picked and s) or nil
            escort = escort or (s.escort and s) or nil
        end
    end
    return picked or escort or first, left
end

function RT.Next()
    return RT.NextOf(RT)
end

-- Whether the active route still means to pick this quest up; makes no garbage, for hooks called on a timer
function RT.IsPlannedPickup(qid)
    local route = RT.active and RT.route or NONE
    for i = 1, #route do
        local s = route[i]
        if s.kind == "pickup" and s.qid == qid and not RT.skipped[s.key] then
            return true
        end
    end
    return false
end

-- Takes the route to this stop next, then on in its order
function RT.GoNext(stop, plan)
    (plan or RT).picked = stop.key
    NS.Fire("QGPS_ROUTE_CHANGED")
end

-- Starts a route through the zone with this map key (GetCurrentMapAreaID's numbering), or through whichever
-- zone the player is in when it's nil
-- Starting a route hands it the arrow: a quest left focused from before would keep it otherwise
local function Unfocus()
    if NS.Tracker.focus then
        NS.Tracker.SetFocus(nil)
    end
end

-- A route through "this zone" keeps that zone: a stop out of it (a door, a city) would otherwise replan the route
-- for wherever the player goes
local function ClearChain()
    RT.goal, RT.quest, RT.chain, RT.chainLeft = nil, nil, nil, nil
end

function RT.Start(zoneKey)
    zoneKey = zoneKey or NS.Position.Zone()
    RT.active, RT.skipped, RT.keys, RT.zoneKey, RT.picked = true, {}, nil, zoneKey, nil
    RT.tailSkipped = {}
    ClearChain()
    Unfocus()
    RT.Update(true)
end

-- A chain route: through the quest chain leading to quest `goal`, zone after zone, each quest picked up once the one
-- before is turned in. The route runs as a quest's own plan does (RT.quest the chain's first quest still to do,
-- RT.chain the steps on to `goal`, ZoneQuests.Chain), moves on as each is turned in, and ends with `goal`'s turn-in.
-- RT.chainLeft counts the chain's quests still to do. Returns false, starting nothing, when the chain is out of reach.
local function ChainStep(state)
    local step = NS.ZoneQuests.FirstStep(state, RT.goal)
    local chain = step and NS.ZoneQuests.Chain(state, RT.goal)
    RT.quest, RT.chain, RT.chainLeft = step, chain, chain and #chain or 0
    return step ~= nil
end

function RT.StartChain(goal)
    RT.goal = goal
    local ok = ChainStep(NS.Player.state)
    if ok then
        RT.active, RT.skipped, RT.keys, RT.zoneKey, RT.picked = true, {}, nil, nil, nil
        RT.tailSkipped = {}
        Unfocus()
        RT.Update(true)
    else
        ClearChain()
    end
    return ok
end

function RT.Stop()
    RT.active, RT.route, RT.keys, RT.zoneKey, RT.picked = false, {}, nil, nil, nil
    ClearChain()
    NS.Fire("QGPS_ROUTE_CHANGED")
end

-- A chain route goes on to the next quest as one is turned in (or taken, for one that opens on taking it), and ends
-- once its goal is turned in or the rest is out of reach
NS.On("QGPS_STATE_CHANGED", function()
    local state = NS.Player.state
    local goal = RT.active and RT.goal
    local before, left = RT.quest, RT.chainLeft
    local finished = goal and state.rewarded[goal] and not state.log[goal]
    if finished or (goal and not ChainStep(state)) then
        RT.Stop()
    elseif goal and (RT.quest ~= before or RT.chainLeft ~= left) then
        RT.Update(true)
    end
end)

-- Skips the next stop of `plan` (a focused quest's), or of the route
function RT.Skip(plan)
    plan = plan or RT
    local s = RT.NextOf(plan)
    if s and plan == RT then
        RT.skipped[s.key] = true
        RT.Update(true)
    elseif s then
        plan.skipped[s.key] = true
        RT.Replan(plan, true)
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
end

NS.On("QGPS_DB_READY", function()
    NS.db.route = NS.db.route or {}
    for k, v in pairs(RT.defaults) do
        if NS.db.route[k] == nil then
            NS.db.route[k] = v
        end
    end
end)

-- Quest log updates come in bursts: plan once they settle
local wait, forced = 0, false
local timer = CreateFrame("Frame")
timer:Hide()
RT.timer = timer
timer:SetScript("OnUpdate", function(self, elapsed)
    wait = wait - elapsed
    if wait <= 0 then
        self:Hide()
        local force = forced
        forced = false
        RT.Update(force)
    end
end)

-- Plans again shortly, or after `delay` seconds; `force` plans from scratch even when no stop changed (a
-- teleport's cast and landing, which moves the player without finishing a stop)
function RT.Soon(delay, force)
    if RT.active then
        wait = type(delay) == "number" and delay or 0.5
        forced = forced or force == true
        timer:Show()
    end
end

-- An objective stop's label is its quest log line ("Kobold Vermin slain: 3/8"), read again as the count goes up;
-- the route itself is only planned again once a stop is done. `plan`: a focused quest's (RT.NewPlan), else the
-- route's.
function RT.RefreshLabels(state, plan)
    local route = plan and plan.route or (RT.active and RT.route) or NONE
    for _, stop in ipairs(route) do
        -- an objective area with nothing known in it is named for its line too ("Infused Burning Gem: 7/15")
        local index = stop.target or stop.named
        local targets = stop.kind == "objective" and index and (not stop.phase or stop.useNote) and not stop.inside
            and NS.Objectives.Targets(stop.qid)
        local t = targets and targets[index]
        local line = t and state.log[stop.qid] and NS.Objectives.Line(state, stop.qid, targets, index)
        -- a quest not taken yet counts the items held ("Corrupted Soul Shard: 3/6")
        local held = t and not state.log[stop.qid] and t.item and (t.count or 0) > 1 and not t.craft
            and ("%s: %d/%d"):format(t.name, math.min(RT.HeldCount(t.item), t.count), t.count)
        stop.label = line and line.text or held or stop.label
        -- kills toward a standing count down as reputation comes in, without planning again
        stop.note = t and t.rep and NS.Objectives.RepNote(state, t) or stop.note
    end
end

-- Adds to the set `out` the quests not in the log that the route, or the focused quest's plan, has objective stops
-- of with no pickup on the way first (Salve via Hunting's soul shards, collected before it's handed in): their
-- targets get markers like the log's quests do. Most drops come only with the quest taken (Kim'jael's "Missing"
-- Equipment's Some Rune), so a quest still to pick up gets none.
function RT.PlannedQuests(state, out)
    local shown = NS.RouteView and NS.RouteView.ShownPlan()
    for _, plan in ipairs({ RT.active and RT or NONE, shown or NONE }) do
        for _, stop in ipairs(plan.route or NONE) do
            if stop.kind == "objective" and stop.qid and state.log[stop.qid] == nil then
                out[stop.qid] = true
            end
        end
        for _, stop in ipairs(plan.route or NONE) do
            if stop.kind == "pickup" and stop.qid and state.log[stop.qid] == nil then
                out[stop.qid] = nil
            end
        end
    end
    return out
end

local function Relabel()
    RT.RefreshLabels(NS.Player.state)
    -- the focused quest's own plan shows its counts on the arrow just the same
    local shown = NS.RouteView and NS.RouteView.ShownPlan()
    if shown and shown ~= RT then
        RT.RefreshLabels(NS.Player.state, shown)
    end
end
NS.On("QGPS_STATE_CHANGED", Relabel)
NS.On("QGPS_MARKERS_CHANGED", function()
    RT.Soon()
end)
-- Looting the items a hand-in quest needs (the Hippogryph Egg) finishes its objective stop
local escorting = false
-- A follower summoned (its item used up) or led (a Tamed Kodo, its aura on the player) moves its step to where it's
-- taken, and travel goes on foot
local function CheckEscort()
    local now = NS.Objectives.Escorting(NS.Player.state)
    if now ~= escorting then
        escorting = now
        NS.Tracker.InvalidatePoints()
        NS.RouteView.TravelChanged()
        RT.Soon(nil, true)
    end
end

-- The auras that mean a creature follows the player (NPC.LED_TO), from the data once; only those are looked for as
-- the player's auras change, which they do often in a fight
local leadAuras
local function LeadAuraHeld()
    if not leadAuras then
        leadAuras = {}
        for _, rec in pairs(NS.Data.npcs) do
            local led = rec[NS.NPC.LED_TO]
            if led then
                leadAuras[#leadAuras + 1] = led[1]
            end
        end
    end
    local held = false
    for i = 1, #leadAuras do
        held = held or NS.Objectives.HasAura(leadAuras[i])
    end
    return held
end

local leadHeld = false
NS.On("UNIT_AURA", function(unit)
    local held = unit == "player" and LeadAuraHeld()
    if unit == "player" and held ~= leadHeld then
        leadHeld = held
        CheckEscort()
    end
end)

-- The items held changed (bags, or a store a module counts, such as a server's item bank): labels count up, and
-- the route is planned again only when that finished a stop of a quest not taken yet. Planning on every loot took
-- ~80 ms and 1 MB with 25 quests in Desolace.
function RT.ItemsChanged()
    local state = NS.Player.state
    -- items for a quest not taken yet count up as they're looted
    Relabel()
    CheckEscort()
    for _, stop in ipairs(RT.active and RT.route or {}) do
        if stop.kind == "objective" and state.log[stop.qid] == nil and RT.IsDone(stop, state) then
            RT.Soon()
            break
        end
    end
end
NS.On("BAG_UPDATE", function() RT.ItemsChanged() end)
NS.On("ZONE_CHANGED_NEW_AREA", RT.Soon)
-- Taking off drops the flight from the route, landing plans the rest from where the flight ended
NS.On("PLAYER_CONTROL_LOST", RT.Soon)
NS.On("PLAYER_CONTROL_GAINED", RT.Soon)
