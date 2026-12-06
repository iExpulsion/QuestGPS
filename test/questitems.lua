-- Quest items: which quests each item serves, when a character is done with one (every quest turned in for good
-- or closed to them), its tooltip line, the bag scan for the clean-up window and deleting what it lists

NS.Fire("ADDON_LOADED", "QuestGPS")
local QI, T, S, Q = NS.QuestItems, NS.Tooltips, NS.STATUS, NS.Q

local quest = {}
function GetAuctionItemClasses() return "Weapon", "Armor", "Trade Goods", "Quest" end
function GetItemInfo(id)
    local rec = NS.Data.items[id]
    return rec and rec[1], nil, 1, nil, nil, quest[id] and "Quest" or "Trade Goods"
end

local function State(fields)
    local st = { level = 60, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, log = {},
        objectives = {}, skills = {}, rep = {}, events = {}, dailyDone = {} }
    for k, v in pairs(fields or {}) do st[k] = v end
    return st
end

-- An objective item that serves exactly one quest, of no class and no repeats: the first found
local function SoleObjective(classes)
    local idx = QI.Index()
    for qid, q in pairs(NS.Data.quests) do
        local o = q[Q.ITEM_OBJECTIVES] and q[Q.ITEM_OBJECTIVES][1]
        local st = State({ class = classes ~= 0 and classes or NS.CLASS_BIT.WARRIOR })
        local ok = o and #idx[o[1]] == 1 and bit.band(q[Q.FLAGS] or 0, 31) == 0 and (q[Q.CLASSES] or 0) == classes
            and NS.Availability.CanTake(st, qid)
        if ok then
            return o[1], qid
        end
    end
end

-- Mooncloth for The Moonwell's quest is crafted: its reagent and the pattern serve that quest too
local idx = QI.Index()
local function Serves(item, qid)
    for _, q in ipairs(idx[item] or {}) do
        if q == qid then return true end
    end
    return false
end
check("objective item serves its quest", Serves(14342, 8782))
check("crafted objective's reagent serves it", Serves(14256, 8782))
check("crafted objective's recipe serves it", Serves(14526, 8782))

local item, qid = SoleObjective(0)
quest[item] = true
-- taken or still to take: needed; turned in: done with
check("needed while takeable", QI.Needed(State(), item) == true, qid)
check("needed while in the log", QI.Needed(State({ log = { [qid] = S.INCOMPLETE } }), item) == true)
check("done once turned in", QI.Needed(State({ rewarded = { [qid] = true } }), item) == false)
-- an item QuestGPS knows nothing of has no verdict
check("unknown item has no verdict", QI.Needed(State(), 999999) == nil)

-- a class quest's item for another class is done with
local mageItem, mageQuest = SoleObjective(NS.CLASS_BIT.MAGE)
quest[mageItem] = true
check("other class's quest item done", mageItem ~= nil and QI.Needed(State(), mageItem) == false, mageQuest)
check("own class keeps it", QI.Needed(State({ class = NS.CLASS_BIT.MAGE }), mageItem) == true)

-- tooltips: done with in orange, else which quest still wants it; a non-quest item (Runecloth) says nothing
local doneState = State({ rewarded = { [qid] = true } })
check("tooltip says done", T.ItemVerdict(doneState, item) == T.NOT_NEEDED)
check("tooltip says still needed", T.ItemVerdict(State(), item) == "Still needed for " .. NS.Data.quests[qid][Q.NAME])
check("reagent gets no verdict", T.ItemVerdict(doneState, 14047) == nil)

-- the bag scan finds the done-with stacks, adds up their counts, and leaves the rest
local bags = { [0] = { item, 2, 14047, item }, [1] = { mageItem } }
NUM_BAG_SLOTS = 4
function GetContainerNumSlots(bag) return bags[bag] and #bags[bag] or 0 end
function GetContainerItemLink(bag, slot)
    local id = bags[bag] and bags[bag][slot]
    return id and ("|Hitem:%d:0:0:0|h[x]|h"):format(id)
end
function GetContainerItemInfo() return nil, 3 end
local found = QI.InBags(doneState)
table.sort(found, function(a, b) return a.item < b.item end)
local mine
for _, e in ipairs(found) do mine = mine or (e.item == item and e) end
check("bag scan finds done stacks", #found == 2 and mine and mine.count == 6 and #mine.slots == 4, #found)

-- deleting picks up each stack and deletes it; never in combat
local deleted = {}
function CursorHasItem() return false end
function PickupContainerItem(bag, slot) deleted[#deleted + 1] = bag * 100 + slot end
function DeleteCursorItem() end
function InCombatLockdown() return true end
check("nothing deleted in combat", QI.Delete({ mine }) == 0 and #deleted == 0)
function InCombatLockdown() return false end
check("deletes each stack", QI.Delete({ mine }) == 2 and deleted[1] == 1 and deleted[2] == 4)

-- the confirmation names the items, with counts, and how many more past the limit
local CF = NS.CleanupFrame
local many = {}
for i = 1, CF.CONFIRM_NAMES + 3 do many[i] = { name = "Item " .. i, count = i == 1 and 4 or 1 } end
local text = CF.ConfirmText(many)
check("confirm names items", text:find("Item 1 x4", 1, true) and text:find("and 3 more", 1, true)
    and text:find("can't be undone", 1, true), text)

-- the window opens on the bags' done-with items, and keeping one takes it off what Delete These deletes
NS.Player.state = doneState
GameTooltip = CreateFrame()
function GetItemIcon() return "Interface\\Icons\\INV_Misc_QuestionMark" end
CF.Open()
check("window lists the items", #CF.ToDelete() == 2, #CF.ToDelete())
NS.db.keptQuestItems = { [item] = true }
CF.Refresh()
check("kept item stays", #CF.ToDelete() == 1 and CF.ToDelete()[1].item == mageItem)
NS.db.keptQuestItems = nil

-- /qgps debug items: a summary, each bag quest item with its verdict, then the items quests use that aren't filed
-- as quest items (Runecloth in the bags, if a quest uses it)
local report = QI.Report(doneState)
local all = table.concat(report, "\n")
check("report counts", report[1]:find("^2 quest items in your bags: 0 needed, 2 done with, 0 with no quest known") ~= nil,
    report[1])
check("report lists verdicts", all:find("(" .. item .. "): done with", 1, true) ~= nil, all)
local runecloth = QI.Index()[14047] ~= nil
check("report lists other items quests use", (all:find("(14047)", 1, true) ~= nil) == runecloth, all)

-- items whose use leads to a quest: the Map Fragments make Cuergo's Treasure Map, which starts Cuergo's Gold;
-- Omokk's Head, used at Urok's Tribute Pile, sets up the Challenge to Urok, whose script list summons Urok Doomhowl
check("map fragment serves the map's quest", Serves(9251, 2882) and Serves(9252, 2882))
check("omokk's head serves urok's quest", Serves(12534, 4867), idx[12534] and table.concat(idx[12534], ","))
-- the Cenarion Beacon, without which no Corrupted Soul Shard drops, serves the Salve via Hunting quests
check("loot need serves the quest", Serves(11511, 4103) and Serves(11511, 5882), idx[11511] and table.concat(idx[11511], ","))
-- Emberstrife's Amulet of Draconic Subversion: once Emberstrife (6570) is turned in, the Test of Skulls quests at
-- Emberstrife still need its disguise, so it isn't done with until they are
quest[16787] = true
local skulls = State({ rewarded = { [6566] = true, [6567] = true, [6568] = true, [6569] = true, [6570] = true } })
check("disguise carries on", Serves(16787, 6584) and QI.Needed(skulls, 16787) == true,
    idx[16787] and table.concat(idx[16787], ","))
-- Yeh'kinya's Scroll calls up the Avatar of Hakkar, which no quest needs in AzerothCore's data: no verdict
check("scroll stays unknown", idx[10818] == nil)
