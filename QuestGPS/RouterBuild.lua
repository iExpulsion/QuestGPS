local _, NS = ...

-- Every stop of a zone (NS.Router): the log's quests, what the route picks up, and their follow-ups

local Q, QF, STATUS = NS.Q, NS.QF, NS.STATUS
local MK = NS.Markers.KIND
local band = bit.band
local NONE = {}

local RT = NS.Router
local I = RT.internal
local ObjectiveStops, TurnInStop, Center, AddNewQuest, HelperStops = I.ObjectiveStops, I.TurnInStop, I.Center,
    I.AddNewQuest, I.HelperStops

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

-- Quests the player skipped from the arrow, with every follow-up after them (charDB.skippedQuests holds the
-- skipped ones): routes leave them all out, so a broken quest no longer holds a zone route up. A focused quest is
-- still planned. The set, each quest by the skipped one it comes after, is worked out again when the list changes
-- (RT.SkippedChanged).
local skipSet
function RT.SkippedChanged()
    skipSet = nil
end

-- The skipped quest that leaves `qid` out (itself, or one it follows), or nil
function RT.SkippedBy(qid)
    if not skipSet then
        skipSet = {}
        local queue = {}
        for id in pairs(NS.charDB and NS.charDB.skippedQuests or NONE) do
            skipSet[id], queue[#queue + 1] = id, id
        end
        local i = 1
        while queue[i] do
            for _, id in ipairs(FollowersOf(queue[i])) do
                if not skipSet[id] then
                    skipSet[id], queue[#queue + 1] = skipSet[queue[i]], id
                end
            end
            i = i + 1
        end
    end
    return skipSet[qid]
end

function RT.QuestSkipped(qid)
    return RT.SkippedBy(qid) ~= nil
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
    -- a dungeon quest for a profession (The Spectral Chalice, Mining) needs both on
    local profession = field == "pickDungeon" and opts.pickProfession == false
        and NS.Markers.ForProfession(NS.Data.quests[qid])
    local wanted = not (low and opts.pickLow == false) and not (field and opts[field] == false) and not profession
        and not RT.RivalSide(qid) and not NS.Sides.Excluded(state, qid) and not RT.QuestSkipped(qid)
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
-- With `quests` (a set of quests in the log), just theirs: a route's tail through another zone.
function RT.Build(state, area, mapKey, px, py, opts, only, chain, quests)
    local stops = {}
    local planned, turnIns = {}, {}
    local whole = only == nil and quests == nil
    for qid, status in pairs(state.log) do
        local wanted = (whole and not RT.QuestSkipped(qid)) or qid == only or (quests ~= nil and quests[qid] == true)
        if NS.Data.quests[qid] and wanted then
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
    if opts.completionist and whole then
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

-- The module hook for items a server keeps outside the bags (NS.Player.Held counts them)
RT.AddHeldCount = NS.Player.AddHeldCount
RT.HeldCount = NS.Player.Held

-- An item objective of a quest not in the log whose items the character already has
function RT.Held(state, qid, t, need)
    return state.log[qid] == nil and t.item ~= nil and NS.Player.Held(t.item) >= (need or t.count)
end
