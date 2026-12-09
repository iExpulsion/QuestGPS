local _, NS = ...

-- Accepts quests and turns them in on their own when the options say so. Holding the Skip key leaves an NPC to
-- you; a reward with a choice always waits for you to pick; quests shared by players are never accepted. Items
-- that start a quest the route picks up are used, and their quest taken.

local Q, QF = NS.Q, NS.QF
local band = bit.band

local AU = {}
NS.Automation = AU

AU.defaults = { accept = false, turnIn = false, skipKey = "alt", repeatable = true, low = false,
    useStartItems = true }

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
-- title (one per faction), one this NPC gives wins, then one the character can take. A server may add a note in
-- parentheses to the title ("Corruptor's Scourgestones (low level)"): without an exact match, the title without it.
function AU.QuestByTitle(title, npcId)
    local found = AU.FindByTitle(title, npcId)
    local bare = not found and title and title:match("^(.-)%s*%b()$")
    return found or (bare and bare ~= "" and AU.FindByTitle(bare, npcId)) or nil
end

function AU.FindByTitle(title, npcId)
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

-- Whether the accept rules take a quest: repeatable and low-level ones only when their switches are on, or when the
-- route plans to take it (Testing for Corruption, repeated for A Sample of Slime...'s samples).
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
    local planned = qid ~= nil and NS.Router.IsPlannedPickup(qid)
    return planned or ((s.repeatable or not repeatable) and (s.low or not trivial))
end

-- Whether a quest handed in straight from the gossip list (repeatable and auto-complete, never in the log) can be
-- handed in now: the items it takes are held. Corruptor's Scourgestones with none left is passed over for Invader's.
function AU.HandInReady(qid)
    local q = qid and NS.Data.quests[qid]
    local handIn = q ~= nil and band(q[Q.FLAGS] or 0, QF.AUTOCOMPLETE) ~= 0 and q[Q.ITEM_OBJECTIVES] ~= nil
    return not handIn or NS.Objectives.HandIns(qid) > 0
end

-- Titles whose hand-in window opened without its items (one QuestGPS can't tell from its data), passed over in the
-- gossip list until the bags change: picked again, the same window opened each time the NPC was talked to
AU.short = {}

NS.On("QGPS_ITEMS_CHANGED", function()
    for title in pairs(AU.short) do
        AU.short[title] = nil
    end
end)

local function NpcId()
    return NS.Tooltips.NpcId(UnitGUID("npc"))
end

-- Accepting runs for quests from NPCs and objects, not from players sharing theirs (a quest an item starts has no
-- other player behind it)
local function CanAccept()
    local s = Settings()
    return s.accept and not AU.Skipping() and not (UnitIsPlayer("npc") and not UnitIsUnit("npc", "player"))
end

-------------------------------------------------------------------------------- quests from items

-- Seconds before an item QuestGPS used is tried again, when its quest didn't come into the log
AU.RETRY_SECONDS = 10
-- Windows open while using an item would do something else with it (sell, bank, trade or mail it)
AU.BUSY_FRAMES = { "MerchantFrame", "BankFrame", "GuildBankFrame", "TradeFrame", "SendMailFrame", "AuctionFrame" }

-- Quests QuestGPS opened from an item (taken without asking, as the route planned them), and when
AU.started = {}

local function Busy()
    local busy = InCombatLockdown() and true or false
    for _, name in ipairs(AU.BUSY_FRAMES) do
        local f = _G[name]
        busy = busy or (f ~= nil and f:IsVisible() == 1)
    end
    return busy
end

-- The quest an item in the bags starts, by QuestGPS's data
local function StartsQuest(bag, slot)
    local link = select(7, GetContainerItemInfo(bag, slot))
    local item = link and tonumber(link:match("item:(%d+)"))
    local rec = item and NS.Data.items[item]
    local qid = rec and rec[NS.ITEM.STARTS_QUEST]
    return qid and qid > 0 and qid or nil
end

-- Uses an item in the bags that starts a quest the route picks up (Ursangous's Paw, looted on the way), as though
-- the player had: the quest window opens, and QuestGPS takes the quest (AU.OnDetail). Not in combat or with a
-- window open that would do something else with the item; once per quest until it's had RETRY_SECONDS to arrive.
function AU.UseStartItems()
    local state, now = NS.Player.state, GetTime()
    local used = false
    for bag = 0, Settings().useStartItems and not Busy() and (NUM_BAG_SLOTS or 4) or -1 do
        for slot = 1, GetContainerNumSlots(bag) do
            local qid = not used and StartsQuest(bag, slot)
            local tried = qid and AU.started[qid]
            if qid and not state.log[qid] and not state.rewarded[qid] and NS.Router.IsPlannedPickup(qid)
                and not (tried and now - tried < AU.RETRY_SECONDS) then
                AU.started[qid] = now
                UseContainerItem(bag, slot)
                used = true
            end
        end
    end
    return used
end

-- Bags change in bursts (BAG_UPDATE once per bag), and the route plans again after them: checked once they settle
local pendingUse = 0
local useTimer = CreateFrame("Frame")
useTimer:Hide()
useTimer:SetScript("OnUpdate", NS.Timed(function(self, elapsed)
    pendingUse = pendingUse - elapsed
    if pendingUse <= 0 then
        self:Hide()
        AU.UseStartItems()
    end
end))

function AU.UseSoon()
    pendingUse = 0.5
    useTimer:Show()
end

NS.On("QGPS_ITEMS_CHANGED", AU.UseSoon)
NS.On("QGPS_ROUTE_CHANGED", AU.UseSoon)
NS.On("QGPS_FOCUS_CHANGED", AU.UseSoon)
NS.On("PLAYER_REGEN_ENABLED", AU.UseSoon)
NS.On("MERCHANT_CLOSED", AU.UseSoon)
NS.On("BANKFRAME_CLOSED", AU.UseSoon)
NS.On("TRADE_CLOSED", AU.UseSoon)
NS.On("MAIL_CLOSED", AU.UseSoon)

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
            local open = not picked and not AU.short[title]
            local qid = open and AU.QuestByTitle(title, NpcId()) or nil
            if open and AU.HandInReady(qid) and AU.Wanted(qid, trivial and true or false,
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
        local title = GetAvailableTitle(i)
        local open = not picked and not AU.short[title]
        local qid = open and AU.QuestByTitle(title, NpcId()) or nil
        if open and AU.HandInReady(qid) and AU.Wanted(qid) then
            SelectAvailableQuest(i)
            picked = true
        end
    end
end

-- A quest QuestGPS just opened from an item is taken whatever Auto-Accept says: the route planned it
function AU.OnDetail()
    local qid = AU.QuestByTitle(GetTitleText(), NpcId())
    local opened = qid and AU.started[qid]
    local ours = opened and GetTime() - opened < AU.RETRY_SECONDS and not AU.Skipping()
    if ours or (CanAccept() and AU.Wanted(qid)) then
        AcceptQuest()
    end
end

function AU.OnProgress()
    if CanTurnIn() and IsQuestCompletable() then
        CompleteQuest()
    elseif CanTurnIn() then
        AU.short[GetTitleText()] = true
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
