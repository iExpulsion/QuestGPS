local _, NS = ...

-- Sides: quest lines that rule each other out, where the character picks one (Aldor or Scryers, Gelkis or Magram,
-- Gnome or Goblin Engineering, the Violet Eye's paths). From the data:
-- * a quest exclusive group (taking one closes the rest) whose quests lead on to lines of their own, its quests
--   merged by name (one quest's copies for each race or faction are one side);
-- * each pair of rival reputations (each side's kills cost the other): the quests with a reputation goal for each.
-- A side is its first quests and every quest following them; a quest following more than one side is no side's.
-- Only sides the character could take count: a choice split by faction (Orgrim's Hammer or The Skybreaker) or class
-- offers one side, so it's no choice. The pick is saved per character, or read from what the character has done
-- already; the other sides' quests then leave routes and the map, and those in the log can be abandoned.

local Q = NS.Q
local NONE = {}

local SD = {}
NS.Sides = SD

-- How many quests a side's line is followed for
SD.MAX_LINE = 80

local choices, choiceOf

-- Each quest's followers: quests naming it as a previous one (either sign) or the one before them in a chain
local function Followers()
    local out = {}
    local function Add(from, to)
        local list = out[from] or {}
        out[from] = list
        list[#list + 1] = to
    end
    for id, q in pairs(NS.Data.quests) do
        for _, p in ipairs(q[Q.PREV] or NONE) do
            Add(math.abs(p), id)
        end
        for _, c in ipairs(q[Q.PREV_CHAIN] or NONE) do
            Add(c, id)
        end
        local nextId = q[Q.NEXT_CHAIN] or 0
        if nextId > 0 then
            Add(id, nextId)
        end
    end
    return out
end

-- The set of `starts` and the quests following them, not past another side's first quests (`stop`), and how many
-- followed
local function Line(follow, starts, stop)
    local set, queue, n = {}, {}, 0
    for _, id in ipairs(starts) do
        set[id] = true
        queue[#queue + 1] = id
    end
    local k = 1
    while k <= #queue and n < SD.MAX_LINE do
        for _, f in ipairs(follow[queue[k]] or NONE) do
            if not set[f] and not stop[f] then
                set[f], n = true, n + 1
                queue[#queue + 1] = f
            end
        end
        k = k + 1
    end
    return set, n
end

local function Candidates()
    local out, groups = {}, {}
    for id, q in pairs(NS.Data.quests) do
        local g = q[Q.EXCLUSIVE] or 0
        if g > 0 then
            groups[g] = groups[g] or {}
            table.insert(groups[g], id)
        end
    end
    for g, list in pairs(groups) do
        table.sort(list)
        local byName, options = {}, {}
        for _, id in ipairs(list) do
            local name = NS.Data.quests[id][Q.NAME]
            local o = byName[name]
            if not o then
                o = { label = name, starts = {} }
                byName[name] = o
                options[#options + 1] = o
            end
            table.insert(o.starts, id)
        end
        out[#out + 1] = { key = "x" .. g, options = options }
    end
    for faction, rivals in pairs(NS.Data.repRivals or NONE) do
        for _, other in ipairs(rivals) do
            if faction < other then
                local options = {}
                for _, f in ipairs({ faction, other }) do
                    local o = { label = NS.Data.factions[f] or ("Faction " .. f), starts = {}, faction = f }
                    for id, q in pairs(NS.Data.quests) do
                        local goal = q[Q.REP_GOAL]
                        if goal and goal[1] == f then
                            table.insert(o.starts, id)
                        end
                    end
                    table.sort(o.starts)
                    options[#options + 1] = o
                end
                out[#out + 1] = { key = "r" .. faction .. "-" .. other, options = options, rivals = true }
            end
        end
    end
    return out
end

-- The choices, worked out once: { { key, zones = { [AreaTable zone] = true }, title, options = { { label, starts,
-- quests = { [id] = true } } } } }, by key
function SD.Choices()
    if not choices then
        choices, choiceOf = {}, {}
        local follow = Followers()
        for _, c in ipairs(Candidates()) do
            local stop, count, leading = {}, {}, 0
            for _, o in ipairs(c.options) do
                for _, id in ipairs(o.starts) do
                    stop[id] = true
                end
            end
            -- a side picked by a faction's standing also has the quests rewarding it (Misc `sideLines`: Frenzyheart
            -- or the Oracles)
            local lines = NS.Data.sideLines or NONE
            for _, o in ipairs(c.options) do
                local seeds = {}
                for _, id in ipairs(o.starts) do
                    seeds[#seeds + 1] = id
                    for _, more in ipairs(lines[id] or NONE) do
                        seeds[#seeds + 1] = more
                    end
                end
                o.quests = Line(follow, seeds, stop)
                for id in pairs(o.quests) do
                    count[id] = (count[id] or 0) + 1
                end
            end
            -- a side leads somewhere of its own once shared quests are taken out: breadcrumbs to one quest (Find
            -- Kurun! or An Expedient Ally) are no choice
            for _, o in ipairs(c.options) do
                local own = 0
                for id in pairs(o.quests) do
                    o.quests[id] = count[id] == 1 or nil
                    own = own + (o.quests[id] and 1 or 0)
                end
                leading = leading + ((own > #o.starts or (c.rivals and #o.starts > 0)) and 1 or 0)
            end
            if #c.options >= 2 and leading >= 2 then
                local labels = {}
                c.zones = {}
                for i, o in ipairs(c.options) do
                    for id in pairs(o.quests) do
                        choiceOf[id] = choiceOf[id] or { c, i }
                    end
                    for _, id in ipairs(o.starts) do
                        for _, zone in ipairs(NS.Data.quests[id][Q.ZONES] or NONE) do
                            c.zones[zone] = true
                        end
                    end
                    labels[#labels + 1] = o.label
                end
                c.title = table.concat(labels, " or ")
                choices[#choices + 1] = c
            end
        end
        table.sort(choices, function(a, b) return a.key < b.key end)
    end
    return choices
end

-- The choice a quest belongs to and which side, or nil
function SD.ChoiceOf(qid)
    SD.Choices()
    local entry = choiceOf[qid]
    return entry and entry[1], entry and entry[2]
end

local function Saved()
    return NS.charDB and NS.charDB.sides or NONE
end

-- Whether the character could take side `o`: one of its first quests isn't kept from them by race or class
local NOT_FOR_YOU = { [NS.Availability.REASON.RACE] = true, [NS.Availability.REASON.CLASS] = true,
    [NS.Availability.REASON.MISSING] = true, [NS.Availability.REASON.SERVER] = true }
local function Open(state, o)
    local open = false
    for _, id in ipairs(o.starts) do
        local _, reason = NS.Availability.CanTake(state, id)
        open = open or not NOT_FOR_YOU[reason]
    end
    return open
end
SD.Open = Open

-- How many sides of choice `c` the character could take (2 or more makes it a choice for them), and the side picked:
-- the one saved, else the only one the character has done or taken a quest of. Rival reputations count only a saved
-- pick: where reputation locks at Exalted (QuestGPS.Router.AddRepLock) both sides can be done, one after the other.
-- Kept per log read.
function SD.State(state, c)
    if c.readAt ~= state.readAt or c.pickVersion ~= SD.version then
        c.readAt, c.pickVersion = state.readAt, SD.version
        local open, picked, started = 0, nil, nil
        local saved = Saved()[c.key]
        for i, o in ipairs(c.options) do
            open = open + (Open(state, o) and 1 or 0)
            picked = picked or (o.label == saved and i) or nil
            local begun = false
            for id in pairs(o.quests) do
                begun = begun or state.rewarded[id] == true or state.log[id] ~= nil
            end
            started = begun and not c.rivals and (started == nil and i or false) or started
        end
        c.open, c.picked = open, picked or started or nil
    end
    return c.open, c.picked
end

-- Whether a quest belongs to a side the character didn't pick (in the log it still counts as theirs)
function SD.Excluded(state, qid)
    local c, i = SD.ChoiceOf(qid)
    local open, picked = 0, nil
    if c and state.log[qid] == nil then
        open, picked = SD.State(state, c)
    end
    return open >= 2 and picked ~= nil and picked ~= i
end

-- Whether a quest's choice is decided for this character, and if so whether the quest is on another side
function SD.Decided(state, qid)
    local c, i = SD.ChoiceOf(qid)
    local open, picked = 0, nil
    if c then
        open, picked = SD.State(state, c)
    end
    local decided = open >= 2 and picked ~= nil
    return decided, decided and picked ~= i
end

-- Whether one of choice `c`'s first quests can be taken now: until then a side's quests can come first without
-- deciding (Sholazar's tribes each have quests before the choice)
local function Reached(state, c)
    local reached = false
    for _, o in ipairs(c.options) do
        for _, id in ipairs(o.starts) do
            reached = reached or NS.Availability.CanTake(state, id) == true
        end
    end
    return reached
end

-- A route reaching a quest of a choice not decided, once the choice can be made, asks once a session
-- (QGPS_SIDE_NEEDED, UI/SidesFrame.lua)
local asked = {}
function SD.AskIfUndecided(state, qid)
    local c = SD.ChoiceOf(qid)
    local open, picked = 0, nil
    if c and not asked[c.key] then
        open, picked = SD.State(state, c)
    end
    if open >= 2 and picked == nil and Reached(state, c) then
        asked[c.key] = true
        NS.Fire("QGPS_SIDE_NEEDED", c)
    end
end

-- The choices with a side offered in zone `zone` (an AreaTable ID) that the character could pick between
function SD.InZone(state, zone)
    local out = {}
    for _, c in ipairs(SD.Choices()) do
        if c.zones[zone] and SD.State(state, c) >= 2 then
            out[#out + 1] = c
        end
    end
    return out
end

-- The quests in the log on sides of `c` other than side `index`
function SD.OthersInLog(state, c, index)
    local out = {}
    for i, o in ipairs(c.options) do
        for id in pairs(i ~= index and o.quests or NONE) do
            if state.log[id] ~= nil then
                out[#out + 1] = id
            end
        end
    end
    table.sort(out)
    return out
end

-- Picks side `index` of choice `c` (nil: decide later), and works out routes, markers and the tracker again
SD.version = 0
function SD.Pick(c, index)
    NS.charDB.sides = NS.charDB.sides or {}
    NS.charDB.sides[c.key] = index and c.options[index].label or nil
    asked[c.key] = true
    SD.version = SD.version + 1
    -- which quests are marked changes, and with it where to go (MapPins.Invalidate fires QGPS_MARKERS_CHANGED)
    NS.MapPins.Invalidate()
    NS.Fire("QGPS_STATE_CHANGED")
    NS.Fire("QGPS_SIDES_CHANGED", c)
end

-- Abandons quests in the log, as the quest log's own Abandon does, last log line first so the others keep their
-- place. Returns how many it abandoned.
function SD.Abandon(state, qids)
    local lines = {}
    for _, id in ipairs(qids) do
        local entry = state.entries and state.entries[id]
        if entry and entry.index then
            lines[#lines + 1] = entry.index
        end
    end
    table.sort(lines, function(a, b) return a > b end)
    for _, index in ipairs(lines) do
        SelectQuestLogEntry(index)
        SetAbandonQuest()
        AbandonQuest()
    end
    return #lines
end

-- For tests and module data changes: work the choices out again
function SD.Invalidate()
    choices, choiceOf = nil, nil
    SD.version = SD.version + 1
end

NS.On("QGPS_DB_READY", function()
    NS.charDB.sides = NS.charDB.sides or {}
end)
