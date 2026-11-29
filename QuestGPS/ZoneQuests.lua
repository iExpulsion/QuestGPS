local _, NS = ...

-- Every quest of a zone, grouped by where the character stands with it. A quest's zones come from the data build
-- (its quest log zone, or where its givers stand); UI/ZoneQuestsFrame.lua shows them.

local Q, QF, STATUS = NS.Q, NS.QF, NS.STATUS
local A = NS.Availability
local R = A.REASON
local band = bit.band

local ZQ = {}
NS.ZoneQuests = ZQ

-- The groups, in the order shown
ZQ.GROUPS = {
    { key = "progress", title = "In Progress" },
    { key = "available", title = "Available" },
    { key = "repeatable", title = "Repeatable" },
    { key = "upcoming", title = "Upcoming" },
    { key = "unavailable", title = "Unavailable" },
    { key = "completed", title = "Completed" },
}

-- Reasons that mean the quest was never meant for this character: left out rather than listed as unavailable
local NOT_FOR_YOU = { [R.CLASS] = true, [R.RACE] = true, [R.MISSING] = true, [R.SERVER] = true }

local REPEATS = QF.DAILY + QF.WEEKLY + QF.MONTHLY + QF.REPEATABLE

local index
-- Zone area ID -> the quests filed under it
function ZQ.Index()
    if not index then
        index = {}
        for id, q in pairs(NS.Data.quests) do
            for _, zone in ipairs(q[Q.ZONES] or {}) do
                local list = index[zone] or {}
                index[zone] = list
                list[#list + 1] = id
            end
        end
    end
    return index
end

-- Reasons a quest opens later by playing on: an earlier quest to do first, the one before it to turn in, or the quest
-- its item needs in the log to take
local OPENS_LATER = { [R.PREVIOUS] = true, [R.PREV_CHAIN] = true, [R.START_DURING] = true }
local MAX_CHAIN = 12

local Reachable
-- The earlier quest this one waits on: nil when it waits on none, the quest's ID when that one can still be done (in
-- the log, takeable now, or opening later itself), false when it can't (locked out, its chain's start out of reach)
function ZQ.WaitsOn(state, id, depth)
    local q = NS.Data.quests[id]
    depth = depth or 0
    local waits
    -- previous quests: any one of them done (positive) or taken (negative) is enough
    local prev = q and q[Q.PREV]
    if prev and #prev > 0 then
        local met = false
        for _, p in ipairs(prev) do
            local pid = math.abs(p)
            met = met or (p > 0 and state.rewarded[pid] == true) or (p < 0 and A.Status(state, pid) ~= STATUS.NONE)
        end
        for _, p in ipairs(met and {} or prev) do
            local pid = math.abs(p)
            if not waits and Reachable(state, pid, depth + 1) then
                waits = pid
            end
        end
        if waits == nil and not met then
            waits = false
        end
    end
    -- the quest before it in the chain, still in the log
    for _, c in ipairs(waits == nil and q and q[Q.PREV_CHAIN] or {}) do
        if not waits and state.log[c] then
            waits = c
        end
    end
    -- the quest its starting item is only got during
    local during = waits == nil and q and q[Q.START_DURING]
    if during then
        local open = false
        for _, g in ipairs(during) do
            open = open or state.log[g] ~= nil
        end
        for _, g in ipairs(open and {} or during) do
            if not waits and not state.rewarded[g] and Reachable(state, g, depth + 1) then
                waits = g
            end
        end
        if waits == nil and not open then
            waits = false
        end
    end
    return waits
end

-- Whether the character can still get to a quest: in the log, takeable, opening at a higher level, or after a quest
-- they can get to in turn (followed down at most MAX_CHAIN quests)
Reachable = function(state, id, depth)
    local reachable = state.log[id] ~= nil
    if not reachable and depth <= MAX_CHAIN and NS.Data.quests[id] and state.rewarded[id] ~= true then
        local ok, reason = A.CanTake(state, id)
        reachable = ok or ((reason == R.LEVEL_LOW or OPENS_LATER[reason]) and ZQ.WaitsOn(state, id, depth) ~= false)
    end
    return reachable
end

-- Whether focusing a quest leads somewhere: in the log, one the character can take, or one opening at a higher level
-- (its giver, with the level said)
local function Focusable(state, id)
    return state.log[id] ~= nil or (state.rewarded[id] ~= true and A.CanTakeSoon(state, id))
end

-- The quest to do first on the way to quest `id`: itself when focusing it leads somewhere, else the earliest of the
-- chain it waits on (ZQ.WaitsOn) that does: for Wild Guardians (59), the Wild Guardians before it in the log. Nil
-- when the way is out of reach.
function ZQ.FirstStep(state, id)
    local step, depth = id, 0
    while step and not Focusable(state, step) and depth <= MAX_CHAIN do
        step, depth = ZQ.WaitsOn(state, step) or nil, depth + 1
    end
    return step and Focusable(state, step) and step or nil
end

-- The quests still to do on the way to quest `id`, in order: ZQ.FirstStep's first, `id` last
function ZQ.Chain(state, id)
    local steps, step, depth = {}, id, 0
    while step and depth <= MAX_CHAIN do
        table.insert(steps, 1, step)
        step, depth = not Focusable(state, step) and ZQ.WaitsOn(state, step) or nil, depth + 1
    end
    return steps
end

-- Which group a quest goes in for this character, or nil when it isn't for them. Upcoming holds what opens by
-- playing on: a higher level, or an earlier quest the character can still get to; the rest that can't be taken
-- are Unavailable.
function ZQ.GroupOf(state, id)
    local q = NS.Data.quests[id]
    local status = A.Status(state, id)
    local group
    if status == STATUS.INCOMPLETE or status == STATUS.COMPLETE or status == STATUS.FAILED then
        group = "progress"
    elseif status == STATUS.REWARDED then
        group = "completed"
    elseif A.IsOffered(q) and A.HasGiver(state, q) then
        local ok, reason = A.CanTake(state, id)
        if ok then
            group = band(q[Q.FLAGS] or 0, REPEATS) ~= 0 and "repeatable" or "available"
        elseif reason == R.LEVEL_LOW or OPENS_LATER[reason] then
            group = ZQ.WaitsOn(state, id) == false and "unavailable" or "upcoming"
        elseif reason == R.DONE then
            group = "completed"
        elseif not NOT_FOR_YOU[reason] then
            group = "unavailable"
        end
    end
    return group
end

local function ByLevel(a, b)
    local qa, qb = NS.Data.quests[a], NS.Data.quests[b]
    local la, lb = qa[Q.LEVEL] or 0, qb[Q.LEVEL] or 0
    return la ~= lb and la < lb or (la == lb and qa[Q.NAME] < qb[Q.NAME])
end

-- The zone's quests for this character: { [group key] = { quest IDs by level, then name } }
function ZQ.ForZone(state, zone)
    local groups = {}
    for _, g in ipairs(ZQ.GROUPS) do
        groups[g.key] = {}
    end
    for _, id in ipairs(ZQ.Index()[zone] or {}) do
        local key = ZQ.GroupOf(state, id)
        if key then
            local list = groups[key]
            list[#list + 1] = id
        end
    end
    for _, list in pairs(groups) do
        table.sort(list, ByLevel)
    end
    return groups
end

-- The zones with a quest list on continent `map` as the world map shows it (Quel'Thalas in the Eastern Kingdoms), as
-- { { zone, name } } by name
function ZQ.Zones(map)
    local out, seen = {}, {}
    local idx = ZQ.Index()
    for _, area in pairs(NS.Data.maps) do
        local shown = area[2] ~= 0 and NS.Spawns.ShownContinent(area[1], area[2]) == map
        if shown and idx[area[2]] and not seen[area[2]] then
            seen[area[2]] = true
            out[#out + 1] = { zone = area[2], name = area[8] }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- A short note for the quest's row: what it opens after ("Level 58", "After Corrupted Sabers", or both), or why it
-- can't be taken
function ZQ.Note(state, id, group)
    local note = ""
    local q = NS.Data.quests[id]
    if group == "upcoming" then
        local waits = ZQ.WaitsOn(state, id)
        local level = state.level < (q[Q.MIN_LEVEL] or 0) and ("Level %d"):format(q[Q.MIN_LEVEL]) or nil
        local after = waits and NS.Data.quests[waits] and ("After " .. NS.Data.quests[waits][Q.NAME]) or nil
        note = (level and after and (level .. ", " .. after)) or level or after or ""
    elseif group == "unavailable" then
        local _, reason = A.CanTake(state, id)
        -- below the level and after a quest out of reach: the quest is what keeps it closed
        reason = reason == R.LEVEL_LOW and R.PREVIOUS or reason
        note = A.REASON_TEXT[reason] or ""
        note = note:sub(1, 1):upper() .. note:sub(2)
    end
    return note
end

-- Quest types (QuestInfo.dbc) by QuestInfoID, as the quest log tags them
local TYPE_TEXT = { [1] = "Group", [41] = "PvP", [62] = "Raid", [81] = "Dungeon", [82] = "World Event",
    [83] = "Legendary", [84] = "Escort", [85] = "Heroic", [88] = "Raid (10)", [89] = "Raid (25)" }

-- Quest sorts (AreaTable IDs) of the battlegrounds: Alterac Valley, Warsong Gulch, Arathi Basin, Eye of the Storm,
-- Strand of the Ancients, Isle of Conquest
local BATTLEGROUND_SORTS = { [2597] = true, [3277] = true, [3358] = true, [3820] = true, [4384] = true, [4710] = true }

-- The quest's type for its row ("Dungeon", "PvP", "Raid (10)"), with Daily or Weekly after one that repeats so;
-- "" for a plain quest. World PvP quests carry only the PvP flag, and some battleground quests nothing at all
-- (Proving Grounds): one filed under a battleground counts as PvP.
function ZQ.TypeText(id)
    local q = NS.Data.quests[id]
    local flags = q[Q.FLAGS] or 0
    local pvp = band(flags, QF.PVP) ~= 0 or BATTLEGROUND_SORTS[q[Q.SORT] or 0]
    local kind = TYPE_TEXT[q[Q.TYPE] or 0] or (pvp and "PvP") or nil
    local every = (band(flags, QF.DAILY) ~= 0 and "Daily") or (band(flags, QF.WEEKLY) ~= 0 and "Weekly") or nil
    return (kind and every and (kind .. ", " .. every)) or kind or every or ""
end

-- The zone's Upcoming quests a route leaves out (none of its stops is theirs), by level: { { id, note } }, the note
-- what each waits on ("After Wild Guardians", "Level 58"). Those opening more than ZQ.LATER_LEVELS above the
-- character are left out: a new character's zone has dozens.
ZQ.LATER_LEVELS = 3
function ZQ.Later(state, zone, route)
    local routed = {}
    for _, s in ipairs(route or {}) do
        routed[s.qid or 0] = true
    end
    local out = {}
    for _, id in ipairs(ZQ.ForZone(state, zone).upcoming) do
        if not routed[id] and (NS.Data.quests[id][Q.MIN_LEVEL] or 0) <= state.level + ZQ.LATER_LEVELS then
            out[#out + 1] = { id = id, note = ZQ.Note(state, id, "upcoming") }
        end
    end
    return out
end

-- The data changed (a server module placed givers): file the quests again
function ZQ.Invalidate()
    index = nil
end
