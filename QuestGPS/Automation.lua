local _, NS = ...

-- Accepts quests and turns them in on their own when the options say so. Holding the Skip key leaves an NPC to
-- you; a reward with a choice always waits for you to pick; quests shared by players are never accepted.

local Q, QF = NS.Q, NS.QF
local band = bit.band

local AU = {}
NS.Automation = AU

AU.defaults = { accept = false, turnIn = false, skipKey = "shift", repeatable = true, low = false }

local function Settings()
    return NS.db.automation
end

local KEY_DOWN = { shift = "IsShiftKeyDown", ctrl = "IsControlKeyDown", alt = "IsAltKeyDown" }

-- Whether the Skip key is held now
function AU.Skipping()
    local down = _G[KEY_DOWN[Settings().skipKey] or ""]
    return down ~= nil and down() == 1
end

-- The quest the NPC talking to the player offers by this title, from QuestGPS's data. Among quests sharing a
-- title (one per faction), one this NPC gives wins, then one the character can take.
function AU.QuestByTitle(title, npcId)
    local found, foundRank = nil, 0
    for id, q in pairs(NS.Data.quests) do
        if q[Q.NAME] == title then
            local fromNpc = false
            for _, n in ipairs(q[Q.START_NPCS] or {}) do
                fromNpc = fromNpc or n == npcId
            end
            local rank = fromNpc and 3 or (NS.Availability.CanTake(NS.Player.state, id) and 2 or 1)
            if rank > foundRank then
                found, foundRank = id, rank
            end
        end
    end
    return found
end

-- The quest in the player's log with this title: turn-ins go by the log, since several quests can share a title
-- (one per faction) and the NPC taking it in may not be the one who gave it
function AU.LogQuestByTitle(title)
    for qid, entry in pairs(NS.Player.state.entries or {}) do
        if entry.title == title then
            return qid
        end
    end
    return nil
end

-- Whether the accept rules take a quest: repeatable and low-level ones only when their switches are on.
-- trivial and repeatable come from the game when it says (gossip lists), otherwise from the data.
function AU.Wanted(qid, trivial, repeatable)
    local s = Settings()
    local q = qid and NS.Data.quests[qid]
    if q and repeatable == nil then
        repeatable = band(q[Q.FLAGS] or 0, QF.DAILY + QF.WEEKLY + QF.MONTHLY + QF.REPEATABLE) ~= 0
    end
    if q and trivial == nil then
        trivial = NS.Markers.IsLow(q, NS.Player.state.level, GetQuestGreenRange())
    end
    return (s.repeatable or not repeatable) and (s.low or not trivial)
end

local function NpcId()
    return NS.Tooltips.NpcId(UnitGUID("npc"))
end

-- Accepting runs for quests from NPCs and objects, not from players sharing theirs
local function CanAccept()
    local s = Settings()
    return s.accept and not AU.Skipping() and not UnitIsPlayer("npc")
end

local function CanTurnIn()
    return Settings().turnIn and not AU.Skipping()
end

-- 3.3.5 gossip lists five values per available quest (title, level, low level, daily, repeatable) and four per
-- active one (title, level, low level, complete)
local AVAILABLE_STRIDE, ACTIVE_STRIDE = 5, 4

-- A function's returns with their count: false flags come back as nil, which a plain table would cut short at
local function Pack(...)
    return { n = select("#", ...), ... }
end

function AU.OnGossip()
    local picked = false
    if CanTurnIn() then
        local active = Pack(GetGossipActiveQuests())
        for i = 1, active.n / ACTIVE_STRIDE do
            if not picked and active[(i - 1) * ACTIVE_STRIDE + 4] then
                SelectGossipActiveQuest(i)
                picked = true
            end
        end
    end
    if not picked and CanAccept() then
        local available = Pack(GetGossipAvailableQuests())
        for i = 1, available.n / AVAILABLE_STRIDE do
            local at = (i - 1) * AVAILABLE_STRIDE
            local title, trivial = available[at + 1], available[at + 3]
            local repeatable = available[at + 4] or available[at + 5]
            if not picked and AU.Wanted(AU.QuestByTitle(title, NpcId()), trivial and true or false,
                repeatable and true or false) then
                SelectGossipAvailableQuest(i)
                picked = true
            end
        end
    end
end

-- NPCs without gossip greet with a plain list: active quests are picked when QuestGPS's log says they're done
function AU.OnGreeting()
    local picked = false
    local state = NS.Player.state
    for i = 1, CanTurnIn() and GetNumActiveQuests() or 0 do
        local qid = AU.LogQuestByTitle(GetActiveTitle(i))
        if not picked and qid and state.log[qid] == NS.STATUS.COMPLETE then
            SelectActiveQuest(i)
            picked = true
        end
    end
    for i = 1, not picked and CanAccept() and GetNumAvailableQuests() or 0 do
        if not picked and AU.Wanted(AU.QuestByTitle(GetAvailableTitle(i), NpcId())) then
            SelectAvailableQuest(i)
            picked = true
        end
    end
end

function AU.OnDetail()
    if CanAccept() and AU.Wanted(AU.QuestByTitle(GetTitleText(), NpcId())) then
        AcceptQuest()
    end
end

function AU.OnProgress()
    if CanTurnIn() and IsQuestCompletable() then
        CompleteQuest()
    end
end

-- With one reward or none it's taken; with a choice it waits for the player
function AU.OnComplete()
    local choices = GetNumQuestChoices()
    if CanTurnIn() and choices <= 1 then
        GetQuestReward(choices)
    end
end

NS.On("GOSSIP_SHOW", AU.OnGossip)
NS.On("QUEST_GREETING", AU.OnGreeting)
NS.On("QUEST_DETAIL", AU.OnDetail)
NS.On("QUEST_PROGRESS", AU.OnProgress)
NS.On("QUEST_COMPLETE", AU.OnComplete)

NS.On("QGPS_DB_READY", function()
    NS.db.automation = NS.db.automation or {}
    for k, v in pairs(AU.defaults) do
        if NS.db.automation[k] == nil then
            NS.db.automation[k] = v
        end
    end
end)
