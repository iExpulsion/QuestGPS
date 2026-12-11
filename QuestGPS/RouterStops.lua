local _, NS = ...

-- A quest's stops in one zone (NS.Router): its pickup, objectives and turn-in, and what comes before them (a key, an
-- item that calls a creature up, an instance's door)

local Q, QF, NPC, OBJ, STATUS = NS.Q, NS.QF, NS.NPC, NS.OBJ, NS.STATUS
local band = bit.band
local NONE = {}

local RT = NS.Router
local I = RT.internal
local InZone, GiverPoints, Reachable, Nearest, Remaining = I.InZone, I.GiverPoints, I.Reachable, I.Nearest,
    I.Remaining
local Centroid = NS.Spawns.Centroid

local BaitNote = NS.Objectives.BaitNote

-- The item a stop's "Use ..." note names (NS.Objectives.ItemNamed), for the button beside the arrow
local function NoteItem(qid, note)
    return NS.Objectives.ItemNamed(qid, note)
end

-- The stops of a quest done for an item another quest needs (NS.Objectives.Helper), defined below; returns the keys
-- that quest's turn-in waits on, whether any are in this zone, and the key of its own turn-in when that's planned
local HelperStops
-- The stops of an item a pool of repeatable hand-ins gives (NS.Objectives.Pool), defined below
local PoolStops

-- Every stop's way into an instance: for places found only inside a dungeon or raid, or aboard a ship
-- (NS.Spawns.AddEntrances), their doors in this zone are added to `pts` (and to `doorPts` when given). `inside`: a
-- dungeon quest's, counting doors once per spawn inside even when it's also found outside. Returns the first
-- instance's name, its wing (Dungeon Finder entry) and whether it's a ship to board, and how many doors it added.
local doorBuf = {}
local function AddDoors(pts, area, sources, inside, doorPts)
    local instance, wing, board, added = nil, nil, nil, 0
    for _, s in ipairs(sources) do
        for d = #doorBuf, 1, -1 do
            doorBuf[d] = nil
        end
        local name, w, ship = NS.Spawns.AddEntrances(doorBuf, s[1], s[2], area[1], inside)
        for d = 1, #doorBuf, 2 do
            if InZone(area, doorBuf[d], doorBuf[d + 1]) then
                pts[#pts + 1], pts[#pts + 2] = doorBuf[d], doorBuf[d + 1]
                if doorPts then
                    doorPts[#doorPts + 1], doorPts[#doorPts + 2] = doorBuf[d], doorBuf[d + 1]
                end
                board = instance == nil and ship or board
                instance, wing = instance or name, wing or w
                added = added + 1
            end
        end
    end
    return instance, wing, board, added
end

-- A stop that's an instance's door: "Enter Maraudon - Purple Crystals" (or "Board" a ship), what's done inside as
-- its note ("Inside: Get Gem of the Fourth Khan"), and the instance and wing for the instance guide and queuing.
-- Nothing to use at the door.
local function AsDoor(stop, instance, wing, board, inner)
    stop.inner = inner or stop.label
    stop.note = (board and "Aboard: " or "Inside: ") .. stop.inner
    stop.label = (board and "Board " or "Enter ") .. instance
    stop.inside, stop.wing, stop.useItem = instance, wing, nil
    stop.radius = 40
    return stop
end

-- What to do at a door stop once inside its instance ("Miner's Union Card: 0/1"), counted as the log has it now, or
-- nil when the player isn't in there
function RT.InsideLabel(stop, state)
    local here = stop.inside and NS.Spawns.InstanceHere()
    local name = here and NS.Spawns.WingInstance(stop.wing) or stop.inside
    local label
    if here and name:find(here, 1, true) == 1 then
        local line = stop.target
            and NS.Objectives.Line(state, stop.qid, NS.Objectives.Targets(stop.qid), stop.target)
        label = line and line.text or stop.inner
    end
    return label
end

-- Whether the shown plan has an open stop inside the instance named `name` (NS.Data.instances' name, which a wing's
-- instance starts with)
function RT.LeadsInto(state, name)
    local plan = NS.RouteView.ShownPlan()
    for _, s in ipairs(name and plan and plan.route or NONE) do
        local inside = s.inside and (NS.Spawns.WingInstance(s.wing) or s.inside)
        if inside and inside:find(name, 1, true) == 1 and not plan.skipped[s.key] and not RT.IsDone(s, state) then
            return true
        end
    end
    return false
end

-- The shown plan's stops inside an instance for quests not in the log, when they can be done now: not those waiting on
-- another stop (a turn-in whose quest is still to pick up)
function RT.UntakenInside(state)
    local plan = NS.RouteView.ShownPlan()
    local left, out = {}, {}
    for _, s in ipairs(plan and plan.route or NONE) do
        left[s.key] = not RT.IsDone(s, state) or nil
    end
    for _, s in ipairs(plan and plan.route or NONE) do
        local free = s.inside and left[s.key] and not plan.skipped[s.key] and state.log[s.qid] == nil
        for _, k in ipairs(free and s.after or NONE) do
            free = free and not left[k]
        end
        out[#out + 1] = free and s or nil
    end
    return out
end

-- Getting the key an objective's objects need, or the reagents or tool using its item takes (NS.Objectives.LockNeed):
-- a "key" stop at the nearest place in the zone it comes from, done once enough are held. Its key, or nil when it
-- comes from nowhere in this zone.
function RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
    local pts = {}
    for _, s in ipairs(keyTarget.sources) do
        GiverPoints(s[1], s[2], area, state.events, pts)
    end
    -- found only inside a dungeon or raid (Maraudos, for the Gem of the Fourth Khan): its entrance; only doors
    -- makes the stop the entrance
    local outside = #pts
    local instance, wing, board = AddDoors(pts, area, keyTarget.sources)
    instance = outside == 0 and instance or nil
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
            note = BaitNote({ from }) or (not vendor and rec and ("From " .. rec[1])) or nil }
        local stop = stops[#stops]
        stop.useItem = NoteItem(qid, stop.note)
        if instance then
            AsDoor(stop, instance, wing, board)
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

-- The paths a quest giver or ender among `npcs` walks in the zone (Sage Korolusk around Camp Mojache), as Patrols
local function GiverPatrols(npcs, area)
    local sources = {}
    for _, n in ipairs(npcs or NONE) do
        sources[#sources + 1] = { "n", n }
    end
    return Patrols(sources, area)
end

-- Objective stops for a quest; lines are its quest log lines (none for a quest not picked up yet). Also says
-- whether every unfinished objective got a stop: one done in another zone keeps the turn-in out of the route.
-- `times`: how many hand-ins its items are got for at once (a repeatable helper, NS.Objectives.HelperTimes).
local function ObjectiveStops(stops, qid, state, area, mapKey, px, py, after, times)
    local q = NS.Data.quests[qid]
    local targets = NS.Objectives.Targets(qid)
    local keys = {}
    local counts = {}
    times = times or 1
    for _, o in ipairs(q[Q.NPC_OBJECTIVES] or {}) do counts[o[3]] = o[2] * times end
    for _, o in ipairs(q[Q.ITEM_OBJECTIVES] or {}) do counts[o[3]] = o[2] * times end
    local covered, unplaced, unplacedOther, slots, helperSlots, elsewhere = {}, {}, false, {}, {}, {}
    for i, t in ipairs(targets) do
        if t.slot then
            slots[t.slot] = true
        end
        local step = NS.Objectives.Step(state, qid, i)
        local line = state.log[qid] and step.line
        local need = (t.count or 1) * times
        local open = not (line and line.done) and not RT.Held(state, qid, t, need)
        local pool = open and NS.Objectives.Pool(state, t)
        local helper = open and not pool and NS.Objectives.Helper(state, t)
        -- what an objective's item is made from comes in a container you're holding (the Book of Aquor in the
        -- Eridan's Supplies the quest hands over): opening it, where you stand, comes first
        local made = open and t.made
        local box = made and made.box and NS.Player.Held(made.item) < 1 and NS.Player.Held(made.box) > 0 and made.box
        local helperKeys, placed, handedIn
        if helper and not box then
            helperKeys, placed, handedIn = HelperStops(stops, helper, state, area, mapKey, px, py, after,
                NS.Objectives.HelperTimes(t, helper))
        end
        -- a creature handing that quest in calls up (Hematus, for Seal of the Earth) is then killed, after the hand-in;
        -- an item it gives is had by then
        handedIn = t.handIns and handedIn or nil
        local after = handedIn and { handedIn } or after
        if box then
            local key = "k" .. qid .. ":" .. i
            stops[#stops + 1] = { key = key, kind = "key", qid = qid, item = made.item, count = 1, x = px, y = py,
                radius = 40, stay = 0, after = after, label = "Open " .. made.boxName, place = t.name,
                note = "For the " .. made.name }
            keys[#keys + 1] = key
            if t.slot then
                covered[t.slot] = true
            end
        elseif pool then
            local poolKeys = PoolStops(stops, qid, i, t, pool, state, area, px, py, after)
            for _, k in ipairs(poolKeys) do
                keys[#keys + 1] = k
            end
            if t.slot then
                covered[t.slot] = #poolKeys > 0 or nil
                unplaced[t.slot] = #poolKeys == 0 or nil
                helperSlots[t.slot] = true
            end
        elseif helper and not handedIn then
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
            local sources = step.own
            for _, s in ipairs(sources) do
                GiverPoints(s[1], s[2], area, state.events, pts)
            end
            -- found only inside a dungeon or raid, or aboard a ship: its entrance, when it's in this zone (for a
            -- dungeon quest, also when found outside, weighed by how many are inside)
            local dungeonQuest = NS.QUEST_TYPE.DUNGEON[q[Q.TYPE] or 0] == true
            local doorPts = {}
            local instance, wing, board = AddDoors(pts, area, sources, dungeonQuest, doorPts)
            -- objects the character can't open yet: say what they take, and get their key first when it's known
            -- where the key comes from
            local lockText, keyTarget, blocked = step.lockText, step.need, step.blocked
            local keyStop = #pts > 0 and keyTarget and RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
            -- crafted anywhere, or made by using an item held that's used anywhere (the Gem of the First Khan, with
            -- the other four gems): the missing reagents are its stops; with all of them held, it's made where you stand
            local usedAnywhere = t.made ~= nil and t.made.use == nil and NS.Player.Held(t.made.item) > 0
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
                -- (a bait just used up: neither, its creature is out)
                local summoned = handedIn ~= nil or NS.Objectives.Summoned(t)
                local phase = t.made and not summoned and (sources == t.made.get and "get" or "use") or nil
                -- and one led to its credit (a Tamed Kodo, to Smeed) is a step of its own while it follows
                local key = "o" .. qid .. ":" .. i .. (phase or "") .. (NS.Objectives.Leading(t) and "led" or "")
                local stay = t.kind == NS.Objectives.KIND.EXPLORE and 0 or Remaining(line, counts[t.slot]) * RT.STAY_PER_COUNT
                -- a quest not taken yet has no log line: its count as the log would show it, items already held
                -- counted ("Corrupted Soul Shard: 2/6")
                local label = line and line.text
                    or (not line and t.item and need > 1
                        and ("%s: %d/%d"):format(t.name, math.min(NS.Player.Held(t.item), need), need))
                    or t.name
                -- used on creatures, the stop keeps the count and says what to do in its note
                local useNote = phase == "use" and t.made.useNote or nil
                if phase and not useNote then
                    label = (phase == "get" and "Get " or "Use ") .. t.made.name
                end
                label = t.craft and ((t.verb or "Craft") .. " " .. t.name) or label
                local patrols = not instance and Patrols(sources, area) or nil
                stops[#stops + 1] = {
                    key = key, kind = "objective", qid = qid, target = i, x = x, y = y,
                    need = times > 1 and need or nil,
                    -- an item that works only so near its place: there once within that
                    radius = t.point and (t.point[4] + 5) or t.reach or 40, reach = t.reach,
                    stay = stay, after = keyStop and { keyStop } or after, label = label, place = t.spot or t.name,
                    points = pts,
                    phase = phase, useNote = useNote,
                    -- how many are still to get, for picking its camp again as the player moves (RT.Recamp); none
                    -- with a door near, whose camp also says whether to enter
                    campNeed = #doorPts == 0 and Remaining(line, counts[t.slot]) or nil,
                    note = RT.Disguise(qid) or lockText or useNote
                        or (NS.Objectives.Leading(t) and t.led.note)
                        or NS.Objectives.RepNote(state, t)
                        or RT.StepNote(qid, sources) or (not summoned and BaitNote(sources)) or t.gather or t.hint
                        or (t.craft and ("With " .. (NS.Data.skills[t.craft[1]] or "a Profession")))
                        or (patrols and "Walks a Patrol")
                        -- and which quest it's for, when that's not in the log ("For Salve via Hunting")
                        or (not line and ("For " .. q[Q.NAME])),
                    patrols = patrols,
                    -- an escort under way comes first (RT.NextOf)
                    escort = t.escort ~= nil and line ~= nil,
                    -- the profession's spell, opening its window from a button beside the arrow
                    craftSpell = t.craft and not t.verb and not blocked and RT.ProfessionSpell(t.craft[1]) or nil,
                }
                -- the step's own item there, or the one its note names ("Use Felhas Ruby, Then Kill It")
                stops[#stops].useItem = select(2, RT.Disguise(qid)) or (not keyTarget and step.item)
                    or NoteItem(qid, stops[#stops].note)
                -- the objective is inside: the stop is the door, named for the instance
                if instance then
                    AsDoor(stops[#stops], instance, wing, board, line and line.text or t.name)
                end
                keys[#keys + 1] = key
                if t.slot then
                    covered[t.slot] = true
                end
            elseif craftedAnywhere and (fetchKey or not lockText) then
                -- made where the player stands once its reagents are in hand: a stop of its own, so the turn-in
                -- doesn't come first (Turtle Scale Helms for Wild Leather Leggings)
                local key = "o" .. qid .. ":" .. i
                stops[#stops + 1] = { key = key, kind = "objective", qid = qid, target = i, x = px, y = py,
                    radius = 30, stay = 0, after = fetchKey and { fetchKey } or after,
                    label = t.craft and ((t.verb or "Craft") .. " " .. t.name)
                        or ((t.opens and "Open " or "Use ") .. (t.made and t.made.name or t.name)),
                    place = t.name, useHere = true,
                    note = t.craft and ("With " .. (NS.Data.skills[t.craft[1]] or "a Profession")) or nil,
                    craftSpell = t.craft and not t.verb and RT.ProfessionSpell(t.craft[1]) or nil,
                    useItem = not t.craft and usedAnywhere and step.item or nil }
                keys[#keys + 1] = fetchKey or nil
                keys[#keys + 1] = key
                if t.slot then
                    covered[t.slot] = true
                end
            elseif t.slot then
                unplaced[t.slot] = true
                elsewhere[t.slot] = NS.Objectives.Placed(step) or nil
            else
                unplacedOther = true
            end
        elseif t.slot then
            covered[t.slot] = true
        end
    end
    -- Objectives nothing above could place: Blizzard's objective area on this map. An area numbered for none of
    -- the quest's objectives (The Sacred Flame's 10) only counts while an objective without a number is unplaced.
    -- One placed in another zone is done there, not at an area here with nothing of it (NS.Objectives.Placed); an
    -- area its spawn stands at still leads to it (the Ancient Brazier, on ground the terrain counts as the Barrens).
    for _, poi in ipairs(q[Q.POI] or {}) do
        local slot = poi[1]
        if slot >= 0 and not covered[slot] and not helperSlots[slot]
            and (slots[slot] or unplacedOther)
            and poi[2] == area[1]
            and poi[3] == mapKey - 1 then
            local x, y = Centroid(poi[5])
            local label, place
            if InZone(area, x, y) then
                label, place = RT.AreaTarget(q, targets, slot, area[1], x, y)
            end
            local areaOnly = label == "Objective Area"
            if label and not (areaOnly and elsewhere[slot]) then
                local key = "a" .. qid .. ":" .. slot
                covered[slot] = true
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
                    callItem = callItem or (t.slot == slot and t.uses and NS.Player.Held(t.uses) > 0 and t.uses) or nil
                    if t.slot == slot and t.calledBy and not callText then
                        local keyTarget
                        callText, keyTarget = NS.Objectives.LockNeed(state, t)
                        keyStop = keyTarget and RT.KeyStop(stops, qid, i, keyTarget, state, area, px, py, after)
                        callItem = NS.Player.Held(t.calledBy) > 0 and t.calledBy or nil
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
                stops[#stops].useItem = callItem or NoteItem(qid, stops[#stops].note)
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

-- Whether an item works in zone `zone` (an AreaTable zone): anywhere, or one of its use zones
local function WorksIn(item, zone)
    local rec = NS.Data.items[item]
    local zones = rec and rec[NS.ITEM.USE_ZONES]
    local usable = zones == nil
    for _, z in ipairs(not usable and zones or NONE) do
        usable = usable or z == zone
    end
    return usable
end

-- A giver or turn-in an item summons is wherever the character uses the item, in a zone it works in (not Hillsbrad
-- for the Venomhide Hatchling): with the item held, a stop at `x, y` that says to use it; without it, getting the
-- item first (a key stop) when this zone has it. The stop's key (prefix p or t), or nil when the item comes from
-- nowhere here or doesn't work here.
local function SummonedStop(stops, qid, npcs, prefix, label, area, events, x, y, after)
    local npc, item = SummonedBy(npcs)
    local key
    if item and WorksIn(item, area[2]) then
        local fetch = NS.Player.Held(item) < 1
            and RT.KeyStop(stops, qid, prefix, NS.Objectives.ItemTarget(item, 1) or { sources = NONE },
                { events = events }, area, x, y, after)
        if fetch or NS.Player.Held(item) > 0 then
            key = prefix .. qid
            local rec = NS.Data.items[item]
            -- held, in a zone it works in: called up where the character stands, so the arrow says Here
            local here = not fetch and RT.CalledHere(npcs, area[2]) ~= nil
            stops[#stops + 1] = { key = key, kind = prefix == "t" and "turnin" or "pickup", qid = qid, x = x, y = y,
                radius = 40, stay = 0, after = fetch and { fetch } or after, label = label,
                place = NS.Data.npcs[npc][NPC.NAME], note = "Use " .. (rec and rec[NS.ITEM.NAME] or "the Item"),
                useItem = not fetch and item or nil, useHere = here or nil }
        end
    end
    return key
end

-- Of these givers or turn-ins, one a held item calls up in zone `zone` (an AreaTable zone; nil: the player's), and
-- the item, or nil. It's met wherever the character uses the item, whatever spot it has: such a creature has no
-- spawn of its own, and a server module's spot for it is where it was once seen (the Venomhide Hatchling at
-- Marshal's Refuge). An item that works only in some zones (the hatchling's: Un'Goro Crater, Tanaris
-- and Silithus) calls it up only there; elsewhere its spot is the way.
function RT.CalledHere(npcs, zone)
    local npc, item = SummonedBy(npcs)
    local here = item ~= nil and WorksIn(item, zone or NS.Position.LastZone()) and NS.Player.Held(item) > 0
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
    local ends = #pts == 0 and not called and Ends(q) or NONE
    if #ends > 0 then
        instance, wing, board = AddDoors(pts, area, ends)
        local e = instance and ends[1]
        name = name or (e and (e[1] == "n" and NS.Data.npcs[e[2]][NPC.NAME] or NS.Data.objects[e[2]][OBJ.NAME]))
    end
    local key
    if #pts > 0 then
        local x, y = Nearest(pts, near[1], near[2], area)
        key = "t" .. qid
        local patrols = not called and GiverPatrols(q[Q.END_NPCS], area) or nil
        local disguise, disguiseItem = RT.Disguise(qid, 2)
        stops[#stops + 1] = { key = key, kind = "turnin", qid = qid, x = x, y = y, radius = 6, stay = 0,
            after = after, label = "Turn In " .. q[Q.NAME], place = name, patrols = patrols,
            note = disguise or RT.DeadNote(qid, name) or (patrols and "Walks a Patrol") or nil,
            useItem = disguiseItem }
        if instance then
            AsDoor(stops[#stops], instance, wing, board)
            stops[#stops].innerNote = NS.Objectives.TurnInNote(q)
        end
    else
        key = SummonedStop(stops, qid, q[Q.END_NPCS], "t", "Turn In " .. q[Q.NAME], area, events, near[1], near[2],
            after)
    end
    return key
end

-- A quest's disguise (Q.DISGUISE) while the character isn't wearing it: what its stops say ("Use Rotten Apple
-- First", for Nathanos' Ruse, whose turn-in Crusader Lord Valdelmar attacks anyone not under Scarlet Illusion), and
-- the item for the arrow's button when it's in the bags; nil once the disguise is on. One carried on from an earlier
-- quest counts only at the stop it names (`at`: 1 the pickup, 2 the turn-in): The Test of Skulls' turn-ins at
-- Emberstrife, not the dragons slain for it.
function RT.Disguise(qid, at)
    local q = NS.Data.quests[qid]
    local d = q and q[Q.DISGUISE]
    local here = d and (d[3] == nil or band(d[3], at or 0) ~= 0)
    local rec = here and not NS.Objectives.HasAura(d[2]) and NS.Data.items[d[1]]
    return rec and ("Use " .. rec[NS.ITEM.NAME] .. " First") or nil, rec and NS.Player.Held(d[1]) > 0 and d[1] or nil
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
        local patrols = not called and GiverPatrols(q[Q.START_NPCS], area) or nil
        local disguise, disguiseItem = RT.Disguise(qid, 1)
        stops[#stops + 1] = { key = key, kind = "pickup", qid = qid, x = x, y = y, radius = 6, stay = 0, after = after,
            label = "Pick Up " .. q[Q.NAME], place = name, patrols = patrols,
            note = disguise or RT.DeadNote(qid, name) or giverNote or (patrols and "Walks a Patrol") or nil,
            useItem = disguiseItem }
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
        held = held or (NS.Player.Held(item) > 0 and NS.Data.items[item] and item)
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
-- inside a dungeon or raid (Baron Aquanis in Blackfathom Deeps), its entrance when that's in the zone. A zone route
-- only farms droppers as often as the item-starter markers ask (NS.Markers.ITEM_DROP_MIN), so no one spends their
-- time on a rare drop (A Letter to Yvette, 3-4% from Tirisfal's Scarlets and Darkeyes); a focused quest takes every
-- dropper the data has (it leaves out drops under 1%).
function RT.StartDropMin(qid)
    return NS.Tracker.focus == qid and 0 or NS.Markers.ITEM_DROP_MIN
end

-- A spawn looted (NS.Spawns.looted) is left out until it's back, so the stop moves on to the next nearest; with
-- every spawn looted it waits at the one back first, and its note counts down (RT.BackText). An item that drops
-- under RT.FARM_CHANCE from a source with several spawns says its chance ("25% chance": a Half-Buried Bottle holds
-- the Carefully Folded Note one time in four). The stop's `lootObjects` are the objects looting beside marks.
RT.FARM_CHANCE = 50

function RT.BackText(seconds)
    return ("Back in %d min"):format(math.max(1, math.ceil(seconds / 60)))
end

function RT.LootStartStop(stops, qid, q, area, events, px, py, after)
    local best, bx, by, bitem, bname, binstance, bwing, bboard, bsource, bchance, bspawns, bback, bhint
    local dropMin = RT.StartDropMin(qid)
    local now, objects = GetTime(), nil
    for _, item in ipairs(q[Q.START_ITEMS] or NONE) do
        local rec = NS.Data.items[item]
        if rec then
            for gkind, list in pairs({ n = rec[NS.ITEM.DROPS], o = rec[NS.ITEM.OBJECTS] }) do
                for i = 1, #list, 2 do
                    if list[i + 1] >= dropMin then
                        local pts = GiverPoints(gkind, list[i], area, events, {})
                        local spawns, back = #pts / 2, nil
                        if gkind == "o" then
                            objects = objects or {}
                            objects[#objects + 1] = list[i]
                            pts, back = NS.Spawns.Unlooted(list[i], area[1], pts, now)
                        end
                        local instance, wing, board
                        if #pts == 0 then
                            instance, wing, board = AddDoors(pts, area, { { gkind, list[i] } })
                        end
                        local x, y, d = Nearest(pts, px, py, area)
                        -- a source up now beats one waiting, whatever the walk
                        local wait, bwait = back or 0, bback or 0
                        if d and (not best or wait < bwait or (wait == bwait and d < best)) then
                            local giver = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[list[i]]
                            best, bx, by, bitem, bname = d, x, y, rec, giver and giver[1]
                            binstance, bwing, bboard, bsource = instance, wing, board, giver
                            bchance, bspawns, bback = list[i + 1], spawns, back
                            bhint = NS.Data.targetNotes and NS.Data.targetNotes[gkind .. list[i]]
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
        -- how to get at the source where it isn't simply there (Pillaclencher's Ornate Pillow) matters more
        local note = bhint or "Use it to start " .. q[Q.NAME]
        if bchance > 0 and bchance < RT.FARM_CHANCE and bspawns > 1 then
            note = ("%d%% chance  ·  %s"):format(math.floor(bchance + 0.5), note)
        end
        stops[#stops + 1] = { key = key, kind = "pickup", qid = qid, x = bx, y = by, radius = 30, stay = 0,
            after = after, label = label, place = bname, note = note, lootObjects = objects, backAt = bback,
            noteAfterBack = note }
        if bback then
            stops[#stops].note = RT.BackText(bback - now) .. "  ·  " .. note
        end
        if binstance then
            AsDoor(stops[#stops], binstance, bwing, bboard)
        end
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
HelperStops = function(stops, rq, state, area, mapKey, px, py, after, times)
    local keys, placed, turnIn = {}, false, nil
    local before = #stops
    local status = state.log[rq]
    local handIn = band(NS.Data.quests[rq][Q.FLAGS] or 0, QF.AUTOCOMPLETE) ~= 0
    if status == STATUS.COMPLETE then
        turnIn = TurnInStop(stops, rq, area, state.events, { px, py }, after)
    elseif status or handIn then
        -- handed in straight away, its items for every hand-in are got first
        local objectives, allPlaced = ObjectiveStops(stops, rq, state, area, mapKey, px, py, after,
            not status and times or nil)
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
    -- a repeatable helper (Testing for Corruption, a fifth of the samples a time) handed in before is done again
    local again = band(NS.Data.quests[rq][Q.FLAGS] or 0, QF.REPEATABLE) ~= 0
    for k = before + 1, again and #stops or 0 do
        stops[k].again = stops[k].qid == rq or nil
    end
    return keys, placed or turnIn ~= nil, turnIn
end

-- A pool's item (the Argent Dawn Valor Token): until the items held make enough hand-ins, one stop among the
-- droppers of every item worth farming (Minion's and Invader's Scourgestones together), counting the tokens they
-- make ("Argent Dawn Valor Token: 4/10"); once they do, the hand-in of each quest held items for, at its nearest
-- giver. Returns the keys made.
PoolStops = function(stops, qid, i, t, pool, state, area, px, py, after)
    local made, missing = NS.Objectives.PoolMade(state, t, pool)
    local keys = {}
    if made >= missing then
        for _, id in ipairs(pool) do
            local best, bestYards
            for _, copy in ipairs(NS.Objectives.HandIns(id) > 0 and NS.Objectives.Copies(state, t, id) or NONE) do
                local own = {}
                local key = TurnInStop(own, copy, area, state.events, { px, py }, after)
                local s = key and own[#own]
                local yards = s and NS.Route.Distance(px, py, s.x, s.y)
                if s and (not bestYards or yards < bestYards) then
                    best, bestYards = s, yards
                end
            end
            local times = NS.Objectives.HandIns(id)
            if best then
                best.again = true
                best.note = best.note or (times > 1 and ("Hand In %d Times"):format(times)) or nil
                stops[#stops + 1] = best
                keys[#keys + 1] = best.key
            end
        end
    else
        local pts, names = {}, {}
        for _, id in ipairs(NS.Objectives.PoolFarm(pool)) do
            for _, ht in ipairs(NS.Objectives.Targets(id)) do
                for _, s in ipairs(ht.item and ht.sources or NONE) do
                    if s[1] == "n" then
                        GiverPoints("n", s[2], area, state.events, pts)
                    end
                end
                names[#names + 1] = ht.item and ht.name or nil
            end
        end
        pts = Reachable(pts, area)
        if #pts > 0 then
            local x, y = RT.Camp(pts, px, py, area[1], area[2])
            local key = "o" .. qid .. ":" .. i
            stops[#stops + 1] = { key = key, kind = "objective", qid = qid, target = i, x = x, y = y, radius = 40,
                stay = (missing - made) * RT.STAY_PER_COUNT, after = after, points = pts,
                label = ("%s: %d/%d"):format(t.name, (t.count or 1) - missing + made, t.count or 1),
                place = t.name, note = "Loot " .. table.concat(names, " or ") }
            keys[1] = key
        end
    end
    return keys
end

I.ObjectiveStops, I.TurnInStop, I.Center, I.AddNewQuest, I.HelperStops = ObjectiveStops, TurnInStop, Center,
    AddNewQuest, HelperStops
