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

-- Which group a quest goes in for this character, or nil when it isn't for them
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
        elseif reason == R.LEVEL_LOW then
            group = "upcoming"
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

-- The zones with a quest list on continent `map`, as { { zone, name } } by name
function ZQ.Zones(map)
    local out, seen = {}, {}
    local idx = ZQ.Index()
    for _, area in pairs(NS.Data.maps) do
        if area[1] == map and area[2] ~= 0 and idx[area[2]] and not seen[area[2]] then
            seen[area[2]] = true
            out[#out + 1] = { zone = area[2], name = area[8] }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- A short note for the quest's row: why it can't be taken yet, or the level it opens at
function ZQ.Note(state, id, group)
    local note = ""
    local q = NS.Data.quests[id]
    if group == "upcoming" then
        note = ("Level %d"):format(q[Q.MIN_LEVEL] or 0)
    elseif group == "unavailable" then
        local _, reason = A.CanTake(state, id)
        note = A.REASON_TEXT[reason] or ""
        note = note:sub(1, 1):upper() .. note:sub(2)
    end
    return note
end

-- The data changed (a server module placed givers): file the quests again
function ZQ.Invalidate()
    index = nil
end
