-- Automation: quest dialogs accept by the rules (repeatable and low-level ones only when allowed, never from
-- players), finished quests are handed in, a reward choice waits, and the Skip key stops it all; items that start a
-- quest the route picks up are used and their quest taken

NS.Fire("ADDON_LOADED", "QuestGPS")
local AU, S = NS.Automation, NS.STATUS
function GetQuestGreenRange() return 5 end
local did = {}
local alt = nil
function IsAltKeyDown() return alt end
function UnitGUID() return "0xF130000337000001" end -- Deputy Willem, 823
local playerShares = false
function UnitIsPlayer() return playerShares end
function AcceptQuest() did[#did + 1] = "accept" end
function CompleteQuest() did[#did + 1] = "complete" end
function GetQuestReward(choice) did[#did + 1] = "reward " .. choice end
function SelectGossipActiveQuest(i) did[#did + 1] = "active " .. i end
function SelectGossipAvailableQuest(i) did[#did + 1] = "available " .. i end
local title, choices, completable = "A Threat Within", 0, 1
function GetTitleText() return title end
function GetNumQuestChoices() return choices end
function IsQuestCompletable() return completable end
-- The game's gossip lists, with nil for the false flags as the client sends them
local gossipActive, gossipAvailable = function() end, function() end
function GetGossipActiveQuests() return gossipActive() end
function GetGossipAvailableQuests() return gossipAvailable() end
local st = NS.Player.state
st.level, st.log = 1, {}
local s = NS.db.automation
local function Reset() did = {} end

-- Off by default: nothing happens
AU.OnDetail()
check("off by default", #did == 0)
-- On, Willem's quest is accepted; holding Shift (the Skip key) leaves it to the player
s.accept = true
AU.OnDetail()
check("accepts", did[1] == "accept")
Reset()
-- Holding the skip key, Alt by default (the key ScootsSpeedrun skips on too), takes nothing
alt = 1
AU.OnDetail()
check("skip key", #did == 0)
alt = nil
-- A quest a player shares is never taken
playerShares = true
AU.OnDetail()
check("not from players", #did == 0)
playerShares = false
-- At level 20 A Threat Within is low level: taken only with Low-Level Quests on
st.level = 20
AU.OnDetail()
check("low level skipped", #did == 0)
s.low = true
AU.OnDetail()
check("low level taken", did[1] == "accept")
Reset()
st.level = 1

-- Gossip: a finished quest is picked first; then the first wanted available one, past a repeatable when those
-- are off
s.turnIn = true
gossipActive = function() return "Kobold Camp Cleanup", 2, nil, nil, "A Threat Within", 2, nil, 1 end
AU.OnGossip()
check("gossip turn-in", did[1] == "active 2", table.concat(did, ","))
Reset()
gossipActive = function() end
s.repeatable = false
gossipAvailable = function() return "Some Daily", 1, nil, 1, nil, "A Threat Within", 2, nil, nil, nil end
AU.OnGossip()
check("gossip accept skips repeatable", did[1] == "available 2", table.concat(did, ","))
Reset()

-- Scourgestone hand-ins at an Argent Dawn officer: Corruptor's, listed first, is passed over with none held, and
-- Invader's taken; the server's "(low level)" note on the titles still finds the quests
s.repeatable, s.low = true, true
local held = {}
local realHeld = NS.Player.Held
NS.Player.Held = function(id) return held[id] or 0 end
held[12841] = 10
gossipAvailable = function()
    return "Corruptor's Scourgestones (low level)", 55, 1, nil, 1, "Invader's Scourgestones (low level)", 55, 1, nil, 1
end
AU.OnGossip()
check("hand-in without items passed over", did[1] == "available 2", table.concat(did, ","))
Reset()
-- A hand-in window that opens without its items marks its title, which gossip then passes over until the bags change
held[12841], held[12843] = 0, 1
title, completable = "Corruptor's Scourgestones (low level)", nil
AU.OnProgress()
check("short hand-in left open", #did == 0 and AU.short[title] == true)
held[12841] = 10
AU.OnGossip()
check("short title passed over", did[1] == "available 2", table.concat(did, ","))
Reset()
NS.Fire("QGPS_ITEMS_CHANGED")
AU.OnGossip()
check("bags changed, tried again", did[1] == "available 1", table.concat(did, ","))
Reset()
NS.Player.Held, gossipAvailable, title, completable = realHeld, function() end, "A Threat Within", 1
s.repeatable = false

-- A quest greeting (no gossip) at Sage Truthseeker lists an unfinished quest first and a finished one second:
-- the finished one is picked by the log, though another faction's quest shares its title and neither starts here
function SelectActiveQuest(i) did[#did + 1] = "greeting active " .. i end
function SelectAvailableQuest(i) did[#did + 1] = "greeting available " .. i end
local greeting = { "Compendium of the Fallen", "A Future Task" }
function GetNumActiveQuests() return #greeting end
function GetActiveTitle(i) return greeting[i] end
function GetNumAvailableQuests() return 0 end
function UnitGUID() return "0xF130000F8A000001" end -- Sage Truthseeker, 3978
st.log = { [1049] = S.INCOMPLETE, [2968] = S.COMPLETE }
st.entries = { [1049] = { title = "Compendium of the Fallen" }, [2968] = { title = "A Future Task" } }
AU.OnGreeting()
check("greeting turn-in by log", did[1] == "greeting active 2", table.concat(did, ","))
Reset()
-- With nothing finished, nothing is picked
st.log[2968] = S.INCOMPLETE
AU.OnGreeting()
check("greeting nothing finished", #did == 0, table.concat(did, ","))
Reset()

-- Turning in: a completable quest is completed, a single reward taken, a choice of rewards left alone
AU.OnProgress()
check("complete", did[1] == "complete")
Reset()
choices = 1
AU.OnComplete()
check("single reward", did[1] == "reward 1")
Reset()
choices = 3
AU.OnComplete()
check("choice waits", #did == 0)

-- Quests from items: Shadumbra's Head, looted on the way, starts a quest the route picks up, so it's used from the
-- bags at once and its quest taken, with Accept Quests off
s.accept = false
st.log, st.rewarded = {}, {}
function GetTime() return 100 end
function InCombatLockdown() return false end
BAGS[0] = { [3] = 16304 }
local planned = { [24] = true }
local isPlanned = NS.Router.IsPlannedPickup
NS.Router.IsPlannedPickup = function(qid) return planned[qid] == true end
AU.UseStartItems()
check("start item used", USED[1] == "0:3", table.concat(USED, ","))
title = "Shadumbra's Head"
AU.OnDetail()
check("item quest taken", did[1] == "accept", table.concat(did, ","))
Reset()
-- used once: not again while its quest is on its way
AU.UseStartItems()
check("used once", #USED == 1)
-- an item for a quest the route doesn't pick up stays in the bags
AU.started, USED, planned = {}, {}, {}
AU.UseStartItems()
check("not planned, not used", #USED == 0)
planned[24] = true
-- not in combat, nor with a vendor open (using it there would sell it)
function InCombatLockdown() return true end
AU.UseStartItems()
check("not in combat", #USED == 0)
function InCombatLockdown() return false end
MerchantFrame = CreateFrame()
MerchantFrame.IsVisible = function() return 1 end
AU.UseStartItems()
check("not at a vendor", #USED == 0)
MerchantFrame = nil
-- nor with the option off, nor once the quest is in the log
s.useStartItems = false
AU.UseStartItems()
check("option off", #USED == 0)
s.useStartItems = true
st.log[24] = S.INCOMPLETE
AU.UseStartItems()
check("already in the log", #USED == 0)
-- a quest window opened some other way is left alone with Accept Quests off
st.log, AU.started = {}, {}
AU.OnDetail()
check("other windows left alone", #did == 0)
-- A repeatable is taken with Repeatable Quests off when the route plans it (Testing for Corruption, repeated for A
-- Sample of Slime...'s samples), and only then
s.repeatable = false
planned = {}
local notPlanned = AU.Wanted(4661)
planned[4661] = true
check("planned repeatable taken", not notPlanned and AU.Wanted(4661) and AU.Wanted(4661, true, true))
s.repeatable = true
NS.Router.IsPlannedPickup, BAGS, USED = isPlanned, {}, {}

-- A Letter to Yvette in the bags while A Letter Undelivered is focused, with no zone route running: it's used, and
-- its quest taken
st.log, st.rewarded, AU.started, USED = {}, {}, {}, {}
BAGS[0] = { [5] = 2839 }
NS.Tracker.SetFocus(361)
AU.UseStartItems()
NS.Tracker.SetFocus(nil)
local focusUsed = table.concat(USED, ",")
AU.started, USED = {}, {}
AU.UseStartItems()
check("focused quest's start item used", focusUsed == "0:5" and #USED == 0, focusUsed)
BAGS, USED, AU.started = {}, {}, {}
