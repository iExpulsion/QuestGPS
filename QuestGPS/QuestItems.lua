local _, NS = ...

-- Quest items the character is done with: every quest an item serves (its objectives, the item its giver hands over,
-- the item that starts it, what an objective item is made or crafted from, what using those takes, what its loot
-- drops only to, the keys and summoning items of its places, its disguise, and items whose own use leads to the
-- quest, from the build's itemQuests) is turned in
-- for good or closed to them. Their tooltips say so, and /qgps cleanup (UI/CleanupFrame.lua) lists the ones in the
-- bags to delete. Only items the game files as quest items are judged: a reagent such as Runecloth has other uses.

local Q, QF, ITEM, NPC, OBJ = NS.Q, NS.QF, NS.ITEM, NS.NPC, NS.OBJ
local A = NS.Availability
local R = A.REASON
local band = bit.band
local NONE = {}

local QI = {}
NS.QuestItems = QI

local REPEATS = QF.DAILY + QF.WEEKLY + QF.MONTHLY + QF.REPEATABLE
local COND_ITEM = 2
local PLACES = { { Q.START_NPCS, "n" }, { Q.END_NPCS, "n" }, { Q.START_OBJECTS, "o" }, { Q.END_OBJECTS, "o" } }
-- Reasons a quest is closed to the character for good; the others (level, reputation, an earlier quest, a world
-- event) can still open it
local CLOSED = {
    [R.CLASS] = true, [R.RACE] = true, [R.EXCLUSIVE] = true, [R.LEVEL_HIGH] = true, [R.NEXT_CHAIN] = true,
    [R.BREADCRUMB] = true, [R.NOT_OFFERED] = true, [R.START_GONE] = true, [R.SERVER] = true, [R.DONE] = true,
}

local served
local function Serve(item, qid)
    if item and item > 0 then
        local list = served[item] or {}
        served[item] = list
        if list[#list] ~= qid then
            list[#list + 1] = qid
        end
    end
end

-- What reaching a creature or object takes: the keys of its lock, the items that summon it, and what the server's
-- code checks for there
local function ServePlace(kind, id, qid)
    local rec = kind == "n" and NS.Data.npcs[id] or kind == "o" and NS.Data.objects[id]
    for _, w in ipairs(kind == "o" and rec and rec[OBJ.LOCK] or NONE) do
        if w[1] == 0 then Serve(w[2], qid) end
    end
    for _, item in ipairs(kind == "n" and rec and rec[NPC.SUMMONED_BY] or NONE) do
        Serve(item, qid)
    end
    local byKind = NS.Data.scriptNeeds and NS.Data.scriptNeeds[kind]
    for _, n in ipairs(byKind and byKind[id] or NONE) do
        Serve(n[1], qid)
    end
end

-- An item a quest uses, and what using or making it takes
local function ServeWithParts(item, qid)
    local rec = NS.Data.items[item]
    Serve(item, qid)
    for _, n in ipairs(rec and rec[ITEM.USE_NEEDS] or NONE) do
        Serve(n[1], qid)
    end
    -- what its loot drops only to (the Cenarion Beacon, without which no Corrupted Soul Shard drops), and the keys of
    -- the chests it's in
    for _, group in ipairs(rec and rec[ITEM.LOOT_NEEDS] or NONE) do
        for _, n in ipairs(group) do
            for k = 2, (n[1] == NS.Objectives.LOOT.HELD and 2) or (n[1] == NS.Objectives.LOOT.AURA and #n) or 1 do
                Serve(n[k], qid)
            end
        end
    end
    local objects = rec and rec[ITEM.OBJECTS]
    for i = 1, objects and #objects or 0, 2 do
        ServePlace("o", objects[i], qid)
    end
    local made = rec and rec[ITEM.MADE_FROM]
    if made then
        Serve(made[1], qid)
        local maker = NS.Data.items[made[1]]
        for _, n in ipairs(maker and maker[ITEM.USE_NEEDS] or NONE) do
            Serve(n[1], qid)
        end
    end
    local craft = rec and rec[ITEM.CRAFT]
    if craft then
        for _, r in ipairs(craft[3] or NONE) do
            Serve(r[1], qid)
        end
        Serve(craft[6], qid)
    end
end

-- Item ID -> the quests it serves
function QI.Index()
    if not served then
        served = {}
        for qid, q in pairs(NS.Data.quests) do
            for _, o in ipairs(q[Q.ITEM_OBJECTIVES] or NONE) do
                ServeWithParts(o[1], qid)
            end
            if (q[Q.SOURCE_ITEM] or 0) > 0 then
                ServeWithParts(q[Q.SOURCE_ITEM], qid)
            end
            -- the item used at its place (Nimboya's Laden Pike), when it's another
            local focus = q[Q.FOCUS]
            if focus and focus[2] > 0 and focus[2] ~= q[Q.SOURCE_ITEM] then
                Serve(focus[2], qid)
            end
            for _, item in ipairs(q[Q.START_ITEMS] or NONE) do
                Serve(item, qid)
            end
            -- what reaching its creatures and objects takes, its givers' and turn-ins' included
            for _, o in ipairs(q[Q.NPC_OBJECTIVES] or NONE) do
                ServePlace(o[1] > 0 and "n" or "o", math.abs(o[1]), qid)
            end
            for _, field in ipairs(PLACES) do
                for _, id in ipairs(q[field[1]] or NONE) do
                    ServePlace(field[2], id, qid)
                end
            end
            -- an item it's offered only while holding, the one its giver or turn-in is seen only after using (the
            -- Videre Elixir), and its disguise (Emberstrife's later quests need the Amulet of Draconic Subversion)
            for _, group in ipairs(q[Q.CONDITIONS] or NONE) do
                for _, c in ipairs(group) do
                    if c[1] == COND_ITEM and c[4] ~= 1 then Serve(c[2], qid) end
                end
            end
            for _, item in ipairs(NS.Data.deadOnly and NS.Data.deadOnly[qid] or NONE) do
                Serve(item, qid)
            end
            Serve(q[Q.DISGUISE] and q[Q.DISGUISE][1], qid)
        end
        -- quest items whose use leads to a quest (the build's itemQuests: Map Fragments make a map that starts one)
        for item, quests in pairs(NS.Data.itemQuests or NONE) do
            for _, qid in ipairs(quests) do
                Serve(item, qid)
            end
        end
    end
    return served
end

-- Whether the character may still want a quest: in the log, repeatable, or not turned in and not closed to them
function QI.QuestOpen(state, qid)
    local q = NS.Data.quests[qid]
    local open = state.log[qid] ~= nil
    if not open and q then
        local repeats = band(q[Q.FLAGS] or 0, REPEATS) ~= 0
        local _, reason = A.CanTake(state, qid)
        local closed = CLOSED[reason] or (reason == R.STATUS and state.log[qid] == nil)
        open = not closed and (repeats or state.rewarded[qid] ~= true)
            and not (reason and reason ~= R.LEVEL_LOW and NS.ZoneQuests.WaitsOn(state, qid) == false)
    end
    return open
end

-- An item's verdict: true and the first quest still wanting it, false when every quest it serves is done with, or
-- nil when QuestGPS knows no quest it serves
function QI.Needed(state, item)
    local quests = QI.Index()[item]
    local needed, by
    if quests then
        needed = false
        for _, qid in ipairs(quests) do
            if not needed and QI.QuestOpen(state, qid) then
                needed, by = true, qid
            end
        end
    end
    return needed, by
end

-- The game's name for the quest item class ("Quest"), the last auction house class
local questClass
local function QuestClass()
    if not questClass then
        local classes = { GetAuctionItemClasses() }
        questClass = classes[#classes] or "Quest"
    end
    return questClass
end

-- Whether the game files an item as a quest item; nil while it isn't cached
function QI.IsQuestItem(item)
    local name, _, _, _, _, class = GetItemInfo(item)
    local quest
    if name then
        quest = class == QuestClass()
    end
    return quest
end

-- Whether a quest item in the bags can go: a quest item QuestGPS knows every use of, all of them done with
function QI.Unneeded(state, item)
    return QI.IsQuestItem(item) == true and QI.Needed(state, item) == false
end

-- The quest items in the bags no quest wants any more (or those `wanted(state, item)` picks): { { item, name,
-- count, slots = { bag, slot, ... }, quests = { quest IDs it served } } }, by name
function QI.InBags(state, wanted)
    local byItem, out = {}, {}
    wanted = wanted or QI.Unneeded
    for bag = 0, NUM_BAG_SLOTS do
        for slot = 1, GetContainerNumSlots(bag) or 0 do
            local link = GetContainerItemLink(bag, slot)
            local item = link and tonumber(link:match("item:(%d+)"))
            if item and wanted(state, item) then
                local e = byItem[item]
                if not e then
                    e = { item = item, name = GetItemInfo(item), count = 0, slots = {}, quests = QI.Index()[item] }
                    byItem[item] = e
                    out[#out + 1] = e
                end
                local _, count = GetContainerItemInfo(bag, slot)
                e.count = e.count + (count or 1)
                e.slots[#e.slots + 1] = bag
                e.slots[#e.slots + 1] = slot
            end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- For /qgps debug items: every bag item the game files as a quest item with QuestGPS's verdict, then the bag items
-- quests use that the game doesn't file as quest items (never judged). Returns the lines.
function QI.Report(state)
    local lines, counts = {}, { needed = 0, done = 0, unknown = 0 }
    local quests = QI.InBags(state, function(_, item) return QI.IsQuestItem(item) == true end)
    for _, e in ipairs(quests) do
        local needed, by = QI.Needed(state, e.item)
        local q = by and NS.Data.quests[by]
        local verdict = needed and ("needed for " .. (q and q[Q.NAME] or by))
            or (needed == false and "done with") or "no quest known"
        local kind = needed and "needed" or (needed == false and "done") or "unknown"
        counts[kind] = counts[kind] + 1
        lines[#lines + 1] = ("  %s x%d (%d): %s"):format(e.name or "?", e.count, e.item, verdict)
    end
    table.insert(lines, 1, ("%d quest items in your bags: %d needed, %d done with, %d with no quest known.")
        :format(#quests, counts.needed, counts.done, counts.unknown))
    local others = QI.InBags(state, function(_, item)
        return QI.IsQuestItem(item) == false and QI.Index()[item] ~= nil
    end)
    if #others > 0 then
        lines[#lines + 1] = ("%d other items quests use (not judged):"):format(#others)
        for _, e in ipairs(others) do
            lines[#lines + 1] = ("  %s x%d (%d)"):format(e.name or "?", e.count, e.item)
        end
    end
    return lines
end

-- Deletes these entries' stacks from the bags (out of combat, nothing on the cursor). Returns how many stacks.
function QI.Delete(entries)
    local deleted = 0
    if not InCombatLockdown() and not CursorHasItem() then
        for _, e in ipairs(entries) do
            for i = 1, #e.slots, 2 do
                local link = GetContainerItemLink(e.slots[i], e.slots[i + 1])
                if link and tonumber(link:match("item:(%d+)")) == e.item then
                    PickupContainerItem(e.slots[i], e.slots[i + 1])
                    DeleteCursorItem()
                    deleted = deleted + 1
                end
            end
        end
    end
    return deleted
end

-- The data changed (a server module added quests): index the items again
function QI.Invalidate()
    served = nil
end
