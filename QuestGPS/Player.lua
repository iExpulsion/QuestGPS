local _, NS = ...

-- Builds the character state NS.Availability reads, from the game's quest, skill and reputation APIs.

local STATUS = NS.STATUS
local NONE = {}
local P = {}
NS.Player = P

local state = {
    level = 1, race = 0, class = 0,
    rewarded = {}, log = {}, objectives = {}, entries = {}, order = {}, skills = {}, rep = {}, events = {},
    dailyDone = {},
}
P.state = state

-- Items: Held is what the character has, bags and any store a server keeps for it outside them (a module's
-- AddHeldCount, such as a server's item bank), for every "do I have it"; InBags is what can be used now, for buttons.
local heldCounts = {}
function P.AddHeldCount(fn)
    heldCounts[#heldCounts + 1] = fn
end

function P.InBags(item)
    return GetItemCount(item) or 0
end

function P.Held(item)
    local count = GetItemCount(item) or 0
    for i = 1, #heldCounts do
        count = count + (heldCounts[i](item) or 0)
    end
    return count
end

function P.ReadIdentity()
    local _, race = UnitRace("player")
    local _, class = UnitClass("player")
    state.level = UnitLevel("player")
    state.race = NS.RACE_BIT[race] or 0
    state.class = NS.CLASS_BIT[class] or 0
end

local function Status(isComplete)
    return (isComplete == 1 and STATUS.COMPLETE) or (isComplete == -1 and STATUS.FAILED) or STATUS.INCOMPLETE
end

-- Whether the game's log still says what the last read did, timers aside (they count down from readAt on their
-- own). Lines are compared by what the log said (`logDone`): Objectives.Line marks a held item's line done itself.
-- Makes no garbage.
local function LogUnchanged()
    local same, header, seen = state.readAt ~= nil, "", 0
    for i = 1, same and GetNumQuestLogEntries() or 0 do
        local title, level, _, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
        if isHeader then
            header = title or ""
        elseif questID and same then
            seen = seen + 1
            local e, lines = state.entries[questID], state.objectives[questID]
            same = e ~= nil and lines ~= nil and state.log[questID] == Status(isComplete) and e.index == i
                and e.title == (title or "") and e.level == (level or 0) and e.header == header
                and e.tracked == (IsQuestWatched(i) and true or false) and #lines == GetNumQuestLeaderBoards(i)
            for j = 1, same and #lines or 0 do
                local text, kind, finished = GetQuestLogLeaderBoard(j, i)
                local line = lines[j]
                same = same and line.text == (text or "") and line.type == kind
                    and line.logDone == (finished and true or false)
            end
        end
    end
    return same and seen == #state.order
end

-- Whether a new read has the same quests, statuses and finished lines as state's, counts aside ("Centaur Ear: 5/15"
-- after 4/15): state.shape counts the reads that changed more than counts, so what's worked out from where quests
-- stand (the tracker's points) is kept across a kill
local function SameShape(log, objectives)
    local same = true
    for qid, status in pairs(log) do
        local old, new = state.objectives[qid], objectives[qid]
        same = same and state.log[qid] == status and old ~= nil and #old == #new
        for j = 1, same and #new or 0 do
            same = same and old[j].logDone == new[j].logDone
        end
    end
    for qid in pairs(same and state.log or NONE) do
        same = same and log[qid] ~= nil
    end
    return same
end

local function ReadWholeLog()
    local log, objectives, entries, order = {}, {}, {}, {}
    local header = ""
    local timers = { GetQuestTimers() }
    local timed = 0
    for i = 1, GetNumQuestLogEntries() do
        local title, level, _, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
        if isHeader then
            header = title or ""
        elseif questID then
            log[questID] = Status(isComplete)
            local lines = {}
            for j = 1, GetNumQuestLeaderBoards(i) do
                local text, kind, finished = GetQuestLogLeaderBoard(j, i)
                local done = finished and true or false
                lines[j] = { text = text or "", type = kind, done = done, logDone = done }
            end
            objectives[questID] = lines
            local entry = { index = i, title = title or "", level = level or 0, header = header,
                tracked = IsQuestWatched(i) and true or false }
            -- GetQuestTimers lists the timed quests' seconds left in quest log order
            local q = NS.Data.quests[questID]
            if q and bit.band(q[NS.Q.FLAGS] or 0, NS.QF.TIMED) ~= 0 then
                timed = timed + 1
                entry.timeLeft = timers[timed]
            end
            entries[questID] = entry
            order[#order + 1] = questID
        end
    end
    state.shape = (state.shape or 0) + (SameShape(log, objectives) and 0 or 1)
    state.log = log
    state.objectives = objectives
    state.entries = entries
    state.order = order
    state.readAt = GetTime()
end

-- Quest log entries and their objective lines ("Kobold Vermin slain: 3/8", type, finished), plus what the
-- tracker shows: state.entries[id] = { index, title, level, header (the log's zone heading), timeLeft, tracked
-- (in the game's own tracked list: the Quest Log's Track button) }. Returns whether anything changed since the last
-- read; when nothing did, the state stays as it was.
function P.ReadLog()
    local changed = not LogUnchanged()
    if changed then
        ReadWholeLog()
    end
    return changed
end

-- The server answers QueryQuestsCompleted with QUEST_QUERY_COMPLETE
function P.ReadCompleted()
    local done = {}
    GetQuestsCompleted(done)
    state.rewarded = done
end

local skillIds
local function SkillIds()
    if not skillIds then
        skillIds = {}
        for id, name in pairs(NS.Data.skills) do
            skillIds[name] = id
        end
    end
    return skillIds
end

-- A change to the known recipes: routes, the focused quest's plan and the tracker are worked out again
local function RecipesChanged()
    NS.Fire("QGPS_STATE_CHANGED")
    NS.Objectives.StepsChanged(true)
end

-- The recipes the character knows, by profession, from the profession window as it opens and changes: each
-- recipe seen is kept, so one a search or a closed heading hides at one look still counts. A profession not yet
-- seen there knows only its trainers' recipes (P.KnowsRecipe).
function P.ReadRecipes()
    local skill = SkillIds()[GetTradeSkillLine() or ""]
    local linked = IsTradeSkillLinked and IsTradeSkillLinked()
    if skill and not linked and NS.charDB then
        NS.charDB.recipes = NS.charDB.recipes or {}
        local known = NS.charDB.recipes[skill]
        local added = known == nil
        known = known or {}
        for i = 1, GetNumTradeSkills() do
            local link = GetTradeSkillRecipeLink(i)
            local spell = link and tonumber(link:match("enchant:(%d+)"))
            if spell and not known[spell] then
                known[spell], added = true, true
            end
        end
        NS.charDB.recipes[skill] = known
        if added then
            RecipesChanged()
        end
    end
end

-- Whether the character knows the recipe of a craft (an item's craft field): true for one that comes with the
-- profession. While its profession hasn't been seen in the profession window, which the chat asks to open once a
-- session, a trainer's recipe at the character's rank counts as known (Show Your Work's Big Iron Bomb planned nothing
-- for a level 80 engineer) and one from a recipe item doesn't.
local asked = {}
function P.KnowsRecipe(craft)
    local spell = craft[5] or 0
    local recipes = NS.charDB and NS.charDB.recipes or NONE
    local known = spell == 0 or (recipes[craft[1]] and recipes[craft[1]][spell] == true)
        or (recipes[craft[1]] == nil and (craft[6] or 0) == 0)
    if spell ~= 0 and not recipes[craft[1]] and not asked[craft[1]] then
        asked[craft[1]] = true
        local name = NS.Data.skills[craft[1]] or "profession"
        NS.Print(("Open %s once so routes know which %s recipes you have."):format(
            NS.Router.ProfessionSpell(craft[1]) or name, name))
    end
    return known == true
end

-- "You have learned how to create a new item: Mooncloth.": the crafts making an item of that name are known
local learned
function P.OnSystemMessage(text)
    learned = learned or ERR_LEARN_RECIPE_S
        and ("^" .. ERR_LEARN_RECIPE_S:gsub("%.", "%%."):gsub("%%s", "(.+)") .. "$")
    local name = learned and text and text:match(learned)
    local recipes = name and NS.charDB and NS.charDB.recipes
    if recipes then
        for _, item in pairs(NS.Data.items) do
            local craft = item[NS.ITEM.CRAFT]
            local spell = craft and craft[5] or 0
            if spell ~= 0 and recipes[craft[1]] and GetSpellInfo(spell) == name then
                recipes[craft[1]][spell] = true
            end
        end
        RecipesChanged()
    end
end
NS.On("CHAT_MSG_SYSTEM", P.OnSystemMessage)
NS.On("TRADE_SKILL_SHOW", P.ReadRecipes)
NS.On("TRADE_SKILL_UPDATE", P.ReadRecipes)

function P.ReadSkills()
    SkillIds()
    local skills = {}
    for i = 1, GetNumSkillLines() do
        local name, isHeader, _, rank = GetSkillLineInfo(i)
        local id = not isHeader and skillIds[name]
        if id then
            skills[id] = rank
        end
    end
    state.skills = skills
end

-- Reputation points as the server counts them: 0 is the start of Neutral
-- Returns whether any standing changed: UPDATE_FACTION also comes with nothing changed (the reputation panel's
-- headers opened or closed). Read into a spare table swapped with state.rep on a change, so reading makes no garbage.
local spareRep = {}
P.repGain = {}
function P.ReadReputation()
    local rep = spareRep
    for id in pairs(rep) do
        rep[id] = nil
    end
    if GetFactionInfoByID then
        for id in pairs(NS.Data.factions) do
            local name, _, _, _, _, value = GetFactionInfoByID(id)
            if name then
                rep[id] = value
            end
        end
    else
        local byName = {}
        for id, name in pairs(NS.Data.factions) do
            byName[name] = id
        end
        for i = 1, GetNumFactions() do
            local name, _, _, _, _, value, _, _, isHeader = GetFactionInfo(i)
            local id = byName[name]
            if id and not isHeader then
                rep[id] = value
            end
        end
    end
    local old = state.rep or {}
    local changed = false
    for id, value in pairs(rep) do
        changed = changed or old[id] ~= value
        -- each gain kept for its faction: what a kill gives here (NS.Objectives.RepNote)
        local gained = old[id] and value - old[id] or 0
        if gained > 0 then
            P.repGain[id] = gained
        end
    end
    for id in pairs(old) do
        changed = changed or rep[id] == nil
    end
    if changed or not state.rep then
        state.rep, spareRep = rep, old
    end
    return changed
end

-- Dailies turned in before the next daily reset (saved per character, since the client can't ask)
function P.ReadDailies()
    local saved = NS.charDB.daily
    local now, done = time(), {}
    for id, expires in pairs(saved) do
        if expires > now then
            done[id] = true
        else
            saved[id] = nil
        end
    end
    state.dailyDone = done
end

function P.FindLogQuest(title)
    for i = 1, GetNumQuestLogEntries() do
        local logTitle, _, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
        if not isHeader and logTitle == title then
            return questID
        end
    end
    return nil
end

-- Turned in: counts as rewarded at once, without waiting for the next QueryQuestsCompleted
function P.OnTurnIn(questID)
    local q = questID and NS.Data.quests[questID]
    if q then
        state.rewarded[questID] = true
        if bit.band(q[NS.Q.FLAGS] or 0, NS.QF.DAILY) ~= 0 then
            NS.charDB.daily[questID] = time() + GetQuestResetTime()
            state.dailyDone[questID] = true
        end
        NS.Fire("QGPS_STATE_CHANGED")
    end
end

-- Finishing the quest window: one whose hand-in calls up a creature is never in the log, and can share its title with
-- the quest that wants that creature dead, which isn't turned in by it (Stranglethorn Fever)
function P.RewardTaken()
    local title = GetTitleText()
    local caller = NS.Objectives.CallerHandedIn(title, NS.Tooltips.NpcId(UnitGUID("npc")))
    if caller then
        NS.Objectives.HandedIn(caller)
    else
        P.OnTurnIn(P.FindLogQuest(title))
    end
end

function P.Init()
    P.ReadIdentity()
    P.ReadLog()
    P.ReadSkills()
    P.ReadReputation()
    P.ReadDailies()
    -- QUEST_QUERY_COMPLETE may not come when another addon already queried this session
    P.ReadCompleted()
    QueryQuestsCompleted()
    hooksecurefunc("GetQuestReward", P.RewardTaken)
    -- tracking or untracking a quest (the Quest Log's Track button, Shift-click, QuestGPS's menu) brings no event
    hooksecurefunc("AddQuestWatch", P.WatchChanged)
    hooksecurefunc("RemoveQuestWatch", P.WatchChanged)
end

function P.WatchChanged()
    P.ReadLog()
    NS.Fire("QGPS_STATE_CHANGED")
end

NS.On("QUEST_QUERY_COMPLETE", function()
    P.ReadCompleted()
    NS.Fire("QGPS_STATE_CHANGED")
end)
-- QUEST_LOG_UPDATE comes many times a second in busy places with nothing changed; each QGPS_STATE_CHANGED prices
-- the arrow's trip again (to another continent: every warp, ~20 ms)
P.logUpdates, P.logChanges = 0, 0
NS.On("QUEST_LOG_UPDATE", function()
    P.logUpdates = P.logUpdates + 1
    if P.ReadLog() then
        P.logChanges = P.logChanges + 1
        NS.Fire("QGPS_STATE_CHANGED")
    end
end)
NS.On("SKILL_LINES_CHANGED", function()
    P.ReadSkills()
    NS.Fire("QGPS_STATE_CHANGED")
end)
NS.On("UPDATE_FACTION", function()
    if P.ReadReputation() then
        NS.Fire("QGPS_STATE_CHANGED")
    end
end)
NS.On("PLAYER_LEVEL_UP", function(level)
    state.level = level
    NS.Fire("QGPS_STATE_CHANGED")
end)
