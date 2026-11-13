-- Run by tools/coverage.py with the addon loaded: for every quest anyone can do, whether its giver, each objective
-- and its turn-in can be placed, through the addon's own objective code. Fills COVERAGE.
local O, Q, NPC, OBJ, ITEM = NS.Objectives, NS.Q, NS.NPC, NS.OBJ, NS.ITEM

-- spawned somewhere a route can lead: on a continent, or inside an instance or on a transport with a known way in
local function Spawned(kind, id)
    local rec = kind == "n" and NS.Data.npcs[id] or kind == "o" and NS.Data.objects[id] or nil
    local found = false
    for _, f in ipairs(rec and (kind == "n" and { NPC.SPAWNS, NPC.EVENT_SPAWNS } or { OBJ.SPAWNS, OBJ.EVENT_SPAWNS })
            or {}) do
        for k, v in pairs(rec[f] or {}) do
            local maps = (f == NPC.EVENT_SPAWNS or f == OBJ.EVENT_SPAWNS) and v or { [k] = true }
            for m in pairs(maps) do
                found = found or NS.Spawns.CONTINENTS[m] == true or NS.Data.instances[m] ~= nil
            end
        end
    end
    return found
end

local function AnySpawned(list)
    for _, s in ipairs(list or {}) do
        if Spawned(s[1], s[2]) then
            return true
        end
    end
    return false
end

-- whether an item can be got: from something placed, a container that can be, another quest's reward, the mail
-- (a riding pamphlet), or made from an item that can be (a Darkmoon deck from its cards)
local function ItemPlaced(item, depth)
    local rec = NS.Data.items[item]
    local found = rec ~= nil and (rec[ITEM.REWARDED_BY] ~= nil or rec[ITEM.MAILED] ~= nil or rec[ITEM.CRAFT] ~= nil
        or rec[ITEM.GATHER] ~= nil)
    for _, f in ipairs(rec and depth < 4 and { ITEM.DROPS, ITEM.OBJECTS, ITEM.CONTAINERS, ITEM.VENDORS } or {}) do
        local list = rec[f] or {}
        local step = f == ITEM.VENDORS and 1 or 2
        for i = 1, #list, step do
            found = found or (f == ITEM.CONTAINERS and ItemPlaced(list[i], depth + 1))
                or (f ~= ITEM.CONTAINERS and Spawned(f == ITEM.OBJECTS and "o" or "n", list[i]))
        end
    end
    local made = rec and depth < 4 and rec[ITEM.MADE_FROM]
    return found or (made and ItemPlaced(made[1], depth + 1)) or false
end

local function Category(q)
    local flags, sort, qtype = q[Q.FLAGS] or 0, q[Q.SORT] or 0, q[Q.TYPE] or 0
    return NS.QUEST_TYPE.DUNGEON[qtype] and "dungeon"
        or ((NS.EVENT_SORTS[sort] or qtype == NS.QUEST_TYPE.WORLD_EVENT or bit.band(flags, NS.QF.SEASONAL) ~= 0)
            and "event")
        or (NS.PROFESSION_SORTS[sort] and "profession")
        or (sort < 0 and "class")
        or "zone"
end

local function HasArea(q, slot)
    for _, p in ipairs(q[Q.POI] or {}) do
        if p[1] == slot or (slot == nil and p[1] >= 0) then
            return true
        end
    end
    return false
end

-- a giver or turn-in no one spawns that an item summons is placed when that item can be got, or the quest gives it
local function Summonable(q, npcs)
    local found = false
    for _, npc in ipairs(npcs or {}) do
        local rec = NS.Data.npcs[npc]
        for _, item in ipairs(rec and rec[NPC.SUMMONED_BY] or {}) do
            found = found or item == q[Q.SOURCE_ITEM] or ItemPlaced(item, 0)
        end
    end
    return found
end

local function Ends(q, first, second)
    local list = {}
    for _, n in ipairs(q[first] or {}) do list[#list + 1] = { "n", n } end
    for _, o in ipairs(q[second] or {}) do list[#list + 1] = { "o", o } end
    return list
end

-- an item made from another is placed when both halves are: the item to make it from can be got (from a placed
-- source, a container it comes in, or the quest handing it over) and there's a place to use it, or none is needed
local function Placed(t, q)
    local made = t.made
    local got = made ~= nil and (AnySpawned(made.get) or made.box ~= nil or made.anywhere == true
        or made.item == q[Q.SOURCE_ITEM] or ItemPlaced(made.item, 0))
    return t.point ~= nil or AnySpawned(t.sources)
        or (got and (made.use == nil or AnySpawned(made.use)))
        or t.rewardedBy ~= nil or (t.item ~= nil and ItemPlaced(t.item, 0)) or t.craft ~= nil
end

local C = { quests = 0, full = 0, giverMissing = 0, turnInMissing = 0, objectives = 0, byData = 0, byArea = 0,
    noted = 0, nowhere = 0, categories = {}, unplaced = {} }
for qid, q in pairs(NS.Data.quests) do
    if bit.band(q[Q.FLAGS] or 0, NS.QF.UNAVAILABLE) == 0 then
        local cat = Category(q)
        local row = C.categories[cat] or { quests = 0, full = 0, objectives = 0, nowhere = 0 }
        C.categories[cat] = row
        C.quests, row.quests = C.quests + 1, row.quests + 1
        local hasGiver = q[Q.START_NPCS] or q[Q.START_OBJECTS] or q[Q.START_ITEMS]
        local giver = AnySpawned(Ends(q, Q.START_NPCS, Q.START_OBJECTS))
        for _, item in ipairs(q[Q.START_ITEMS] or {}) do
            giver = giver or ItemPlaced(item, 0)
        end
        giver = giver or not hasGiver or Summonable(q, q[Q.START_NPCS])
        -- a quest with no one to turn it in to completes itself (a Candy Bucket, a hidden flag quest)
        local turnIn = AnySpawned(Ends(q, Q.END_NPCS, Q.END_OBJECTS)) or Summonable(q, q[Q.END_NPCS])
            or not (q[Q.END_NPCS] or q[Q.END_OBJECTS])
        C.giverMissing = C.giverMissing + (giver and 0 or 1)
        C.turnInMissing = C.turnInMissing + (turnIn and 0 or 1)
        local firstGiver = (q[Q.START_NPCS] and { "n", q[Q.START_NPCS][1] }) or (q[Q.START_OBJECTS]
            and { "o", q[Q.START_OBJECTS][1] }) or { "i", q[Q.START_ITEMS] and q[Q.START_ITEMS][1] or 0 }
        local firstEnder = (q[Q.END_NPCS] and { "n", q[Q.END_NPCS][1] }) or { "o", q[Q.END_OBJECTS] and q[Q.END_OBJECTS][1] or 0 }
        if not giver then
            C.unplaced[#C.unplaced + 1] = { cat, qid, q[Q.NAME], "(giver)", 0, firstGiver[1], firstGiver[2] }
        end
        if not turnIn then
            C.unplaced[#C.unplaced + 1] = { cat, qid, q[Q.NAME], "(turn-in)", 0, firstEnder[1], firstEnder[2] }
        end
        local full = giver and turnIn
        for _, t in ipairs(O.Targets(qid)) do
            C.objectives, row.objectives = C.objectives + 1, row.objectives + 1
            if Placed(t, q) then
                C.byData = C.byData + 1
            elseif HasArea(q, t.slot) then
                C.byArea = C.byArea + 1
            elseif t.hint then
                -- no place, but it says what to do ("Win Arathi Basin")
                C.noted = C.noted + 1
            else
                C.nowhere, row.nowhere, full = C.nowhere + 1, row.nowhere + 1, false
                local first = t.sources and t.sources[1]
                C.unplaced[#C.unplaced + 1] = { cat, qid, q[Q.NAME], t.name or "?", t.item or 0,
                    first and first[1] or "-", first and first[2] or 0 }
            end
        end
        C.full, row.full = C.full + (full and 1 or 0), row.full + (full and 1 or 0)
    end
end

-- creatures and objects every one of whose open-world spawns stands on ground no one walks to (a mesa top: the
-- regions' cut-off ground), which routes can only lead to when there's nowhere else
C.cutOff, C.cutOffList = 0, {}
for kind, recs in pairs({ n = NS.Data.npcs, o = NS.Data.objects }) do
    local spawnsField = kind == "n" and NPC.SPAWNS or OBJ.SPAWNS
    local zonesField = kind == "n" and NPC.SPAWN_ZONES or OBJ.SPAWN_ZONES
    for id, rec in pairs(recs) do
        local total, cut = 0, 0
        for m, packed in pairs(rec[spawnsField] or {}) do
            if NS.Spawns.CONTINENTS[m] then
                local pts = NS.Spawns.Unpack(packed)
                local zones = rec[zonesField] and rec[zonesField][m] and NS.Spawns.Unpack(rec[zonesField][m]) or {}
                for i = 1, #pts, 2 do
                    local z = zones[(i + 1) / 2]
                    total = total + 1
                    cut = cut + ((z and z ~= 0 and NS.Regions.CutOff(m, pts[i], pts[i + 1], z)) and 1 or 0)
                end
            end
        end
        if total > 0 and cut == total then
            C.cutOff = C.cutOff + 1
            C.cutOffList[#C.cutOffList + 1] = { kind, id, rec[kind == "n" and NPC.NAME or OBJ.NAME] or "?" }
        end
    end
end
COVERAGE = C
