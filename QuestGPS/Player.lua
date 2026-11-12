local _, NS = ...

-- Builds the character state NS.Availability reads, from the game's quest, skill and reputation APIs.

local STATUS = NS.STATUS
local P = {}
NS.Player = P

local state = {
    level = 1, race = 0, class = 0,
    rewarded = {}, log = {}, objectives = {}, entries = {}, order = {}, skills = {}, rep = {}, events = {},
    dailyDone = {},
}
P.state = state

function P.ReadIdentity()
    local _, race = UnitRace("player")
    local _, class = UnitClass("player")
    state.level = UnitLevel("player")
    state.race = NS.RACE_BIT[race] or 0
    state.class = NS.CLASS_BIT[class] or 0
end

-- Quest log entries and their objective lines ("Kobold Vermin slain: 3/8", type, finished), plus what the
-- tracker shows: state.entries[id] = { index, title, level, header (the log's zone heading), timeLeft, tracked
-- (in the game's own tracked list: the Quest Log's Track button) }
function P.ReadLog()
    local log, objectives, entries, order = {}, {}, {}, {}
    local header = ""
    local timers = { GetQuestTimers() }
    local timed = 0
    for i = 1, GetNumQuestLogEntries() do
        local title, level, _, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
        if isHeader then
            header = title or ""
        elseif questID then
            log[questID] = (isComplete == 1 and STATUS.COMPLETE) or (isComplete == -1 and STATUS.FAILED)
                or STATUS.INCOMPLETE
            local lines = {}
            for j = 1, GetNumQuestLeaderBoards(i) do
                local text, kind, finished = GetQuestLogLeaderBoard(j, i)
                lines[j] = { text = text or "", type = kind, done = finished and true or false }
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
    state.log = log
    state.objectives = objectives
    state.entries = entries
    state.order = order
    state.readAt = GetTime()
end

-- The server answers QueryQuestsCompleted with QUEST_QUERY_COMPLETE
function P.ReadCompleted()
    local done = {}
    GetQuestsCompleted(done)
    state.rewarded = done
end

local skillIds
function P.ReadSkills()
    if not skillIds then
        skillIds = {}
        for id, name in pairs(NS.Data.skills) do
            skillIds[name] = id
        end
    end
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
function P.ReadReputation()
    local rep = {}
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
    state.rep = rep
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

function P.Init()
    P.ReadIdentity()
    P.ReadLog()
    P.ReadSkills()
    P.ReadReputation()
    P.ReadDailies()
    -- QUEST_QUERY_COMPLETE may not come when another addon already queried this session
    P.ReadCompleted()
    QueryQuestsCompleted()
    hooksecurefunc("GetQuestReward", function()
        P.OnTurnIn(P.FindLogQuest(GetTitleText()))
    end)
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
NS.On("QUEST_LOG_UPDATE", function()
    P.ReadLog()
    NS.Fire("QGPS_STATE_CHANGED")
end)
NS.On("SKILL_LINES_CHANGED", function()
    P.ReadSkills()
    NS.Fire("QGPS_STATE_CHANGED")
end)
NS.On("UPDATE_FACTION", function()
    P.ReadReputation()
    NS.Fire("QGPS_STATE_CHANGED")
end)
NS.On("PLAYER_LEVEL_UP", function(level)
    state.level = level
    NS.Fire("QGPS_STATE_CHANGED")
end)
