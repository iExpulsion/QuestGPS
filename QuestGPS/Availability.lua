local _, NS = ...

-- Decides whether a character can take a quest, following the server's Player::CanTakeQuest check by check.
--
-- A state table describes the character (Player.lua builds it from the game):
--   level, race, class        level and the race/class bits of NS.RACE_BIT / NS.CLASS_BIT
--   rewarded[id]              quests the server lists as completed (GetQuestsCompleted)
--   log[id]                   NS.STATUS of quests in the quest log
--   skills[id], rep[id]       skill values and reputation points (0 = start of Neutral); nil = unknown
--   events[id]                game events known to be running
--   dailyDone[id], weeklyDone[id], monthlyDone[id], seasonalDone[id]   turned in during the current period

local Q, QF, STATUS = NS.Q, NS.QF, NS.STATUS
local band, abs = bit.band, math.abs

local A = {}
NS.Availability = A

-- Reasons CanTake returns when a check fails
A.REASON = {
    MISSING = "missing", STATUS = "status", EXCLUSIVE = "exclusive", CLASS = "class", RACE = "race",
    LEVEL_LOW = "levelLow", LEVEL_HIGH = "levelHigh", SKILL = "skill", REPUTATION = "reputation",
    PREVIOUS = "previous", TIMED = "timed", NEXT_CHAIN = "nextChain", PREV_CHAIN = "prevChain",
    BREADCRUMB = "breadcrumb", PERIOD = "period", EVENT = "event", CONDITIONS = "conditions",
    NOT_OFFERED = "notOffered", START_DURING = "startDuring", START_GONE = "startGone", UNAVAILABLE = "unavailable",
    MAILED = "mailed",
    -- reasons a server module's verdict can give: the server turned the quest off, or counts it as done
    SERVER = "server", DONE = "done",
}

-- Each reason as the rest of a sentence after the quest's name ("Frostmaw needs a higher level")
A.REASON_TEXT = {
    missing = "isn't in QuestGPS's database",
    status = "is already in your log or turned in",
    exclusive = "is locked out by another quest you took",
    class = "is for another class",
    race = "is for another race or faction",
    levelLow = "needs a higher level",
    levelHigh = "is for lower levels",
    skill = "needs a higher profession skill",
    reputation = "needs a different reputation",
    previous = "needs an earlier quest first",
    timed = "can't be taken while you have another timed quest",
    nextChain = "is skipped: you're past it in the chain",
    prevChain = "opens once you turn in the quest before it",
    breadcrumb = "is a lead-in to a quest you already have or did",
    period = "was already done today",
    event = "is only offered during a world event",
    conditions = "has a requirement you don't meet",
    notOffered = "isn't offered by anyone",
    startDuring = "needs another quest in your log first",
    startGone = "can't be started any more",
    unavailable = "can't be done on AzerothCore",
    mailed = "starts from an item that only comes by mail, and you have none",
    server = "is turned off on this server",
    done = "is already done, by the server's count",
}

-- Server modules' verdicts, run after QuestGPS's own checks: fn(state, id, reason) returns the reason to use,
-- nil for "can take"
A.verdicts = {}
function A.AddVerdict(fn)
    A.verdicts[#A.verdicts + 1] = fn
end
local R = A.REASON

local exclusiveGroups, breadcrumbsFor, followers
local NONE = {}
-- how far down a chain Behind looks for a quest the character has reached
local CHAIN_DEPTH = 30

-- Whether previous quests `prev` are one step of a chain: one quest to turn in, or alternatives from one exclusive
-- group (Dressing Down or Suit Up! before Infiltrating Voltarus)
local function OneStep(quests, prev)
    local first = quests[prev[1]]
    local group = first and first[Q.EXCLUSIVE] or 0
    local ok = prev[1] > 0 and (#prev == 1 or group > 0)
    for i = 2, #prev do
        local pq = quests[prev[i]]
        ok = ok and prev[i] > 0 and pq ~= nil and pq[Q.EXCLUSIVE] == group
    end
    return ok
end

local function BuildIndex()
    exclusiveGroups, breadcrumbsFor, followers = {}, {}, {}
    local quests = NS.Data.quests
    for id, q in pairs(quests) do
        local prev = q[Q.PREV]
        if prev and OneStep(quests, prev) then
            for _, p in ipairs(prev) do
                local list = followers[p]
                if not list then
                    list = {}
                    followers[p] = list
                end
                list[#list + 1] = id
            end
        end
        local group = q[Q.EXCLUSIVE]
        if group and group ~= 0 then
            local list = exclusiveGroups[group]
            if not list then
                list = {}
                exclusiveGroups[group] = list
            end
            list[#list + 1] = id
        end
        local target = q[Q.BREADCRUMB_FOR]
        if target and target ~= 0 then
            local list = breadcrumbsFor[target]
            if not list then
                list = {}
                breadcrumbsFor[target] = list
            end
            list[#list + 1] = id
        end
    end
end

function A.Reset()
    exclusiveGroups, breadcrumbsFor, followers = nil, nil, nil
end

local function Has(q, flag)
    return band(q[Q.FLAGS] or 0, flag) ~= 0
end

local function OwnDone(state, id, q)
    local done = (Has(q, QF.DAILY) and state.dailyDone and state.dailyDone[id])
        or (Has(q, QF.WEEKLY) and state.weeklyDone and state.weeklyDone[id])
        or (Has(q, QF.MONTHLY) and state.monthlyDone and state.monthlyDone[id])
    return done and true or false
end

-- A quest pool's quests ({pool, limit}, Q.POOL), indexed once: the server offers only `limit` of them a period, so
-- once that many are done the others are too (the hatchling dailies: Hungry, Hungry Hatchling done today, Gorishi
-- Grub isn't offered)
local poolMembers
local function PoolDone(state, q)
    local pool = q[Q.POOL]
    if pool and not poolMembers then
        poolMembers = {}
        for qid, rec in pairs(NS.Data.quests) do
            local p = rec[Q.POOL]
            if p then
                poolMembers[p[1]] = poolMembers[p[1]] or {}
                table.insert(poolMembers[p[1]], qid)
            end
        end
    end
    local done = 0
    for _, other in ipairs(pool and poolMembers[pool[1]] or NONE) do
        done = done + (OwnDone(state, other, NS.Data.quests[other]) and 1 or 0)
    end
    return pool ~= nil and done >= pool[2]
end

local function DoneThisPeriod(state, id, q)
    return OwnDone(state, id, q) or PoolDone(state, q)
end

-- Player::GetQuestRewardStatus
local function RewardStatus(state, id, q)
    local rewarded
    if q and Has(q, QF.SEASONAL) then
        rewarded = state.seasonalDone and state.seasonalDone[id] or false
    elseif q and Has(q, QF.REPEATABLE) then
        rewarded = false
    else
        rewarded = state.rewarded[id] or false
    end
    return rewarded and true or false
end

-- Player::GetQuestStatus
function A.Status(state, id)
    local s = state.log[id]
    if not s then
        s = RewardStatus(state, id, NS.Data.quests[id]) and STATUS.REWARDED or STATUS.NONE
    end
    return s
end
local Status = A.Status

local REP_RANKS = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }
local function RepRank(value)
    local rank = 0
    for i = 2, #REP_RANKS do
        if value >= REP_RANKS[i] then
            rank = i - 1
        end
    end
    return rank
end

-- The reputation values where some quest's or NPC's verdict turns, by faction: a quest's minimum and maximum, an
-- NPC talking from Neutral up (A.Friendly), and every rank for conditions on a rank. Worked out once from the data.
local repThresholds
local function AddThreshold(faction, value)
    local list = repThresholds[faction] or {}
    repThresholds[faction] = list
    local seen = false
    for _, v in ipairs(list) do
        seen = seen or v == value
    end
    if not seen then
        list[#list + 1] = value
    end
end
local function RepThresholds()
    if not repThresholds then
        repThresholds = {}
        for _, q in pairs(NS.Data.quests) do
            local minFaction, maxRep = q[Q.MIN_REP_FACTION] or 0, q[Q.MAX_REP] or NONE
            if minFaction ~= 0 then
                AddThreshold(minFaction, q[Q.MIN_REP_VALUE] or 0)
            end
            for i = 1, #maxRep, 2 do
                AddThreshold(maxRep[i], maxRep[i + 1])
            end
            for _, group in ipairs(q[Q.CONDITIONS] or NONE) do
                for _, c in ipairs(group) do
                    for i = 2, c[1] == 5 and #REP_RANKS or 0 do
                        AddThreshold(c[2], REP_RANKS[i])
                    end
                end
            end
        end
        for _, rec in pairs(NS.Data.npcs) do
            local faction = rec[NS.NPC.REP_FACTION]
            if faction then
                AddThreshold(faction, 0)
            end
        end
        -- where to go for a reputation goal changes as it's reached, and as each kill's highest standing is (the
        -- Magram's kills stop raising the Gelkis at the top of Honored)
        for _, q in pairs(NS.Data.quests) do
            local goal = q[Q.REP_GOAL]
            if goal then
                AddThreshold(goal[1], goal[2])
            end
        end
        for faction, kills in pairs(NS.Data.repKills or NONE) do
            for k = 3, #kills, 3 do
                AddThreshold(faction, kills[k])
            end
        end
    end
    return repThresholds
end

-- How many of `faction`'s thresholds `value` has reached: availability can only change when this does, so standing
-- moving within a step (each kill's reputation) leaves the quests offered as they were
function A.RepStep(faction, value)
    local step = 0
    for _, t in ipairs(RepThresholds()[faction] or NONE) do
        step = step + (value >= t and 1 or 0)
    end
    return step
end

-- One row of `conditions` (ConditionMgr); a condition QuestGPS can't see from the client passes
local function Condition(state, c)
    local t, v1, v2 = c[1], c[2], c[3]
    local ok = true
    if t == 8 then
        ok = state.rewarded[v1] and true or false
    elseif t == 9 then
        ok = state.log[v1] == STATUS.INCOMPLETE
    elseif t == 14 then
        ok = Status(state, v1) == STATUS.NONE
    elseif t == 28 then
        ok = state.log[v1] == STATUS.COMPLETE
    elseif t == 47 then
        ok = band(2 ^ Status(state, v1), v2) ~= 0
    elseif t == 15 then
        ok = band(v1, state.class) ~= 0
    elseif t == 16 then
        ok = band(v1, state.race) ~= 0
    elseif t == 12 then
        ok = state.events and state.events[v1] and true or false
    elseif t == 7 then
        local value = state.skills and state.skills[v1]
        ok = value == nil or value >= v2
    elseif t == 5 then
        local value = state.rep and state.rep[v1]
        ok = value == nil or band(v2, 2 ^ RepRank(value)) ~= 0
    end
    if c[4] == 1 then
        ok = not ok
    end
    return ok
end

-- Groups are alternatives (ElseGroup); every condition in a group must hold
local function Conditions(state, groups)
    for _, group in ipairs(groups) do
        local all = true
        for _, c in ipairs(group) do
            if all and not Condition(state, c) then
                all = false
            end
        end
        if all then
            return true
        end
    end
    return false
end

-- Player::SatisfyQuestPreviousQuest
local function PreviousQuests(state, prev)
    local quests = NS.Data.quests
    for _, p in ipairs(prev) do
        local pid = abs(p)
        local pq = quests[pid]
        if pq then
            local group = pq[Q.EXCLUSIVE] or 0
            if p > 0 and state.rewarded[pid] and not (Has(pq, QF.SEASONAL) and not (state.seasonalDone and state.seasonalDone[pid])) then
                if group >= 0 then
                    return true
                end
                for _, other in ipairs(exclusiveGroups[group]) do
                    if other ~= pid then
                        local oq = quests[other]
                        local seasonalOpen = Has(oq, QF.SEASONAL) and not (state.seasonalDone and state.seasonalDone[other])
                        if not state.rewarded[other] or seasonalOpen then
                            return false
                        end
                    end
                end
                return true
            end
            if p < 0 and Status(state, pid) ~= STATUS.NONE then
                if group >= 0 then
                    return true
                end
                for _, other in ipairs(exclusiveGroups[group]) do
                    if other ~= pid and Status(state, other) ~= STATUS.NONE then
                        return false
                    end
                end
                return true
            end
        end
    end
    return false
end

-- Player::SatisfyQuestExclusiveGroup
local function ExclusiveGroup(state, id, q)
    local quests = NS.Data.quests
    local group = q[Q.EXCLUSIVE] or 0
    local ok = true
    if group > 0 then
        for _, other in ipairs(exclusiveGroups[group]) do
            if ok and other ~= id then
                local oq = quests[other]
                local bothRepeatable = Has(q, QF.REPEATABLE) and Has(oq, QF.REPEATABLE)
                if DoneThisPeriod(state, other, oq)
                    or (Has(oq, QF.SEASONAL) and state.seasonalDone and state.seasonalDone[other])
                    or state.log[other]
                    or (not bothRepeatable and not Has(oq, QF.SEASONAL) and state.rewarded[other]) then
                    ok = false
                end
            end
        end
    end
    return ok
end

-- Player::SatisfyQuestBreadcrumb
-- A quest whose starting item can only be got while another quest is in the log (Q.START_DURING: Baron Aquanis's
-- globe, from the Baron the Fathom Stone calls up only for Amongst the Ruins): nil when one of those is in the log;
-- else START_GONE once they're all turned in, START_DURING while one can still be taken
local function StartWindow(state, during)
    local reason
    if during then
        local open, gone = false, true
        for _, g in ipairs(during) do
            open = open or state.log[g] ~= nil
            gone = gone and state.rewarded[g] == true
        end
        reason = not open and (gone and R.START_GONE or R.START_DURING) or nil
    end
    return reason
end

local function Breadcrumb(state, id, q)
    local target = q[Q.BREADCRUMB_FOR] or 0
    local ok = not (target ~= 0 and (Status(state, target) ~= STATUS.NONE or state.rewarded[target]))
    local crumbs = breadcrumbsFor[id]
    if ok and crumbs then
        for _, crumb in ipairs(crumbs) do
            if state.log[crumb] then
                ok = false
            end
        end
    end
    return ok
end

local function HasTimedQuest(state)
    local quests = NS.Data.quests
    for id in pairs(state.log) do
        local q = quests[id]
        if q and Has(q, QF.TIMED) then
            return true
        end
    end
    return false
end

local function ReputationOk(state, q)
    local rep = state.rep or {}
    local minFaction = q[Q.MIN_REP_FACTION] or 0
    local ok = minFaction == 0 or (rep[minFaction] or 0) >= (q[Q.MIN_REP_VALUE] or 0)
    local maxRep = q[Q.MAX_REP]
    if ok and maxRep then
        for i = 1, #maxRep, 2 do
            if (rep[maxRep[i]] or 0) >= maxRep[i + 1] then
                ok = false
            end
        end
    end
    return ok
end

-- Whether the character has taken this quest or, for one in an exclusive group, another of its group
local function Reached(state, id)
    local group = NS.Data.quests[id][Q.EXCLUSIVE] or 0
    local found = Status(state, id) ~= STATUS.NONE
    for _, other in ipairs(group > 0 and exclusiveGroups[group] or NONE) do
        found = found or Status(state, other) ~= STATUS.NONE
    end
    return found
end

-- Whether the character is past this quest's chain: a quest further down it is in the log or turned in, or locked
-- out by the other quest of its exclusive group. The server looks only one step ahead (nextChain), so a chain with
-- two openings stays open from the one not taken: Drakuru's starts from the Unliving Choker (An Invitation, of
-- Sorts...) or from Drak'Tharon (Darkness Calling), and they meet at Dressing Down / Suit Up!.
local function Behind(state, id, depth)
    local found = false
    for _, later in ipairs(followers[id] or NONE) do
        found = found or Reached(state, later) or (depth < CHAIN_DEPTH and Behind(state, later, depth + 1))
    end
    return found
end

local function PrevChainActive(state, q)
    local prevChain = q[Q.PREV_CHAIN]
    if prevChain then
        for _, p in ipairs(prevChain) do
            if state.log[p] then
                return true
            end
        end
    end
    return false
end

-- Can the character take this quest right now, by the server's rules? Returns ok, reason.
-- The checks run in CanTakeQuest's order, so the reason is the first one the server would refuse on.
-- Whether the quest starts only from items that come by mail and none is in the bags: AzerothCore mails the Riding
-- Training Pamphlet once, at level 20 and to one race, so Learn to Ride in Tirisfal Glades can't be started otherwise
local function MailedOnly(q)
    local items = q[Q.START_ITEMS]
    local mailed = items ~= nil and q[Q.START_NPCS] == nil and q[Q.START_OBJECTS] == nil
    for _, item in ipairs(items or NONE) do
        local rec = NS.Data.items[item]
        mailed = mailed and rec ~= nil and rec[NS.ITEM.MAILED] ~= nil and NS.Player.Held(item) == 0
    end
    return mailed
end

function A.CanTake(state, id)
    if not exclusiveGroups then
        BuildIndex()
    end
    local q = NS.Data.quests[id]
    local reason
    if not q then
        reason = R.MISSING
    else
        local classes, races = q[Q.CLASSES] or 0, q[Q.RACES] or 0
        local maxLevel, skill = q[Q.MAX_LEVEL] or 0, q[Q.SKILL] or 0
        local nextChain, event = q[Q.NEXT_CHAIN] or 0, q[Q.EVENT] or 0
        local prev, conditions = q[Q.PREV], q[Q.CONDITIONS]
        if Status(state, id) ~= STATUS.NONE then
            reason = R.STATUS
        elseif Has(q, QF.UNAVAILABLE) then
            reason = R.UNAVAILABLE
        elseif not ExclusiveGroup(state, id, q) then
            reason = R.EXCLUSIVE
        elseif classes ~= 0 and band(classes, state.class) == 0 then
            reason = R.CLASS
        elseif races ~= 0 and band(races, state.race) == 0 then
            reason = R.RACE
        elseif state.level < (q[Q.MIN_LEVEL] or 0) then
            reason = R.LEVEL_LOW
        elseif maxLevel > 0 and state.level > maxLevel then
            reason = R.LEVEL_HIGH
        elseif skill ~= 0 and ((state.skills and state.skills[skill]) or 0) < (q[Q.SKILL_POINTS] or 0) then
            reason = R.SKILL
        elseif not ReputationOk(state, q) then
            reason = R.REPUTATION
        elseif prev and not PreviousQuests(state, prev) then
            reason = R.PREVIOUS
        elseif Has(q, QF.TIMED) and HasTimedQuest(state) then
            reason = R.TIMED
        elseif (nextChain ~= 0 and Status(state, nextChain) ~= STATUS.NONE) or Behind(state, id, 1) then
            reason = R.NEXT_CHAIN
        elseif PrevChainActive(state, q) then
            reason = R.PREV_CHAIN
        elseif not Breadcrumb(state, id, q) then
            reason = R.BREADCRUMB
        elseif DoneThisPeriod(state, id, q) then
            reason = R.PERIOD
        elseif event ~= 0 and not (state.events and state.events[event]) then
            reason = R.EVENT
        elseif conditions and not Conditions(state, conditions) then
            reason = R.CONDITIONS
        elseif MailedOnly(q) then
            reason = R.MAILED
        else
            reason = StartWindow(state, q[Q.START_DURING])
        end
        for _, verdict in ipairs(A.verdicts) do
            reason = verdict(state, id, reason)
        end
    end
    return reason == nil, reason
end

-- The level a quest opens at when nothing but the character's level keeps them from taking it, else nil. The level
-- check comes before the earlier quests' in CanTake, so it asks again at that level.
function A.OpensAtLevel(state, id)
    local ok, reason = A.CanTake(state, id)
    local level
    if not ok and reason == R.LEVEL_LOW then
        local real = state.level
        state.level = NS.Data.quests[id][Q.MIN_LEVEL]
        level = A.CanTake(state, id) and state.level or nil
        state.level = real
    end
    return level
end

-- Whether the arrow can lead to a quest not taken yet: one the character can take now, or will at a higher level
function A.CanTakeSoon(state, id)
    return A.CanTake(state, id) == true or A.OpensAtLevel(state, id) ~= nil
end

-- The races of the Horde, as AllowableRaces bits; everyone else is Alliance
A.HORDE_RACES = 2 + 16 + 32 + 128 + 512

-- The NPC side bit the character's faction is (1 Horde, 2 Alliance)
function A.Side(state)
    return band(state.race or 0, A.HORDE_RACES) ~= 0 and 1 or 2
end

-- Whether an NPC talks to the character rather than attacking it: an Alliance sentinel doesn't give a Horde
-- character quests, though the quest itself has no race limit, and an NPC of a reputation faction (the Kurenai's
-- Puluu) won't talk to someone Unfriendly or worse with it
function A.Friendly(state, npc)
    local rec = NS.Data.npcs[npc]
    local side = rec and rec[NS.NPC.SIDE]
    local faction = rec and rec[NS.NPC.REP_FACTION]
    local standing = faction and state.rep and state.rep[faction]
    return (side == nil or band(side, A.Side(state)) ~= 0) and (standing == nil or standing >= 0)
end

-- Whether the character can get the quest from anyone: an NPC that talks to them, an object, or an item
function A.HasGiver(state, q)
    local found = q[Q.START_OBJECTS] ~= nil or q[Q.START_ITEMS] ~= nil
    for _, npc in ipairs(q[Q.START_NPCS] or {}) do
        found = found or A.Friendly(state, npc)
    end
    return found
end

-- Quests that can only be picked up by script, hidden tracking quests and Dungeon Finder rewards get no marker
function A.IsOffered(q)
    return not Has(q, QF.TRACKING) and not Has(q, QF.DUNGEON_FINDER) and not Has(q, QF.NO_GIVER_MARKER)
        and (q[Q.START_NPCS] or q[Q.START_OBJECTS] or q[Q.START_ITEMS]) ~= nil
end

-- Quests the character could pick up now, as a list of IDs
function A.Available(state)
    local out = {}
    for id, q in pairs(NS.Data.quests) do
        if A.IsOffered(q) and A.CanTake(state, id) then
            out[#out + 1] = id
        end
    end
    return out
end
