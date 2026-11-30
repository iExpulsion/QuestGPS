-- Quest lines for tooltips: creature IDs from GUIDs, objectives with progress, turn-ins, quests on offer,
-- and items that start a quest

local T, S, Q = NS.Tooltips, NS.STATUS, NS.Q
NS.Fire("ADDON_LOADED", "QuestGPS")
function GetQuestGreenRange() return 5 end

-- Creature and vehicle GUIDs carry the creature ID; players don't
check("creature guid", T.NpcId("0xF130001E3A0012AB") == 0x1E3A)
check("vehicle guid", T.NpcId("0xF150000006000001") == 6)
check("player guid", T.NpcId("0x0000000000ABCDEF") == nil)

local st = NS.Player.state
local function Has(list, qid, text)
    for _, e in ipairs(list or {}) do
        if e.qid == qid and (not text or e.text:find(text, 1, true)) then
            return true
        end
    end
    return false
end

-- A new human: Deputy Willem has A Threat Within on offer
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
NS.MapPins.Invalidate()
-- A quest on offer is its title alone, with no line under it
local function Offers(list, qid)
    local found = false
    for _, e in ipairs(list or {}) do
        found = found or (e.qid == qid and e.text == "")
    end
    return found
end
check("giver offers", Offers(T.ForNpc(823), 783))
local lines = {}
local tip = { AddLine = function(_, text) lines[#lines + 1] = text end }
GetQuestDifficultyColor = GetQuestDifficultyColor or function() return { r = 1, g = 1, b = 0 } end
T.AddLines(tip, T.ForNpc(823))
check("title alone", #lines == 1 and lines[1]:find("A Threat Within", 1, true) == 1, table.concat(lines, " | "))
-- At level 20 it's low level: listed while low-level markers are on, and not once they're off
st.level = 20
NS.MapPins.Invalidate()
check("low-level offer", Offers(T.ForNpc(823), 783))
NS.db.markers.lowRange = 0
NS.MapPins.Invalidate()
check("low-level off", not Has(T.ForNpc(823), 783))
NS.db.markers.lowRange = 100
st.level = 1
NS.MapPins.Invalidate()

st.level = 3
st.rewarded = { [783] = true }
st.log = { [7] = S.INCOMPLETE, [18] = S.INCOMPLETE }
st.objectives = {
    [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } },
    [18] = { { text = "Red Burlap Bandana: 1/12", type = "item", done = false } },
}
NS.MapPins.Invalidate()

-- Kobold Vermin: needed for Kobold Camp Cleanup, with progress
check("kill target", Has(T.ForNpc(6), 7, "3/8"))
-- Defias Thugs drop the bandanas, with the drop chance
check("loot source", Has(T.ForNpc(38), 18, "%"))
-- The bandana itself shows its progress
check("quest item", Has(T.ForItem(752), 18, "1/12"))
-- A kill counted, with no marker changing, shows the new count once the log is read again
st.objectives[7][1].text = "Kobold Vermin slain: 4/8"
NS.Fire("QGPS_STATE_CHANGED")
check("count updated", Has(T.ForNpc(6), 7, "4/8"))

-- Finishing the quest turns McBride's line into a turn-in, and the kobolds drop out
st.log[7] = S.COMPLETE
NS.MapPins.Invalidate()
check("turn-in", Has(T.ForNpc(197), 7, "Turn in"))
check("done objective gone", not Has(T.ForNpc(6), 7))

-- An item that starts a quest says so until the quest is taken
local item, starts
for id, rec in pairs(NS.Data.items) do
    local q = rec[NS.ITEM.STARTS_QUEST]
    if not item and q ~= 0 and NS.Data.quests[q] then
        item, starts = id, q
    end
end
check("starts a quest", Has(T.ForItem(item), starts, "Starts"), item)
st.rewarded[starts] = true
NS.MapPins.Invalidate()
check("started quest done", not Has(T.ForItem(item), starts, "Starts"))

-- Inside Dire Maul on level 2 with The Treasure of the Shen'dralar ready to turn in: an addon that knows the
-- instance's levels (InstanceGPS in game) says the Treasure is below, so the game's minimap icon for it says so
st.level = 60
st.log = { [7877] = S.COMPLETE }
st.objectives = { [7877] = {} }
NS.MapPins.Invalidate()
function GetCurrentMapDungeonLevel() return 2 end
check("no level hook, no line", T.LevelLine("Treasure of the Shen'dralar") == nil)
NS.AddLevelHook(function(m, _, _, z, level)
    return m == 429 and z and z < -40 and level ~= 4 and "below" or "here", 4
end)
check("level line", T.LevelLine("Treasure of the Shen'dralar") == "Below you, on level 4",
    tostring(T.LevelLine("Treasure of the Shen'dralar")))
-- standing on its level, nothing to say
function GetCurrentMapDungeonLevel() return 4 end
check("same level, no line", T.LevelLine("Treasure of the Shen'dralar") == nil)
-- An object name many kinds of object share gets a quest's line once: Show Your Work's Big Iron Bombs are made at an
-- anvil, and each of the ~150 kinds named Anvil gave the Anvil tooltip the line again
st.log = { [3639] = S.INCOMPLETE }
st.objectives = { [3639] = {
    { text = "Big Iron Bomb: 0/20", type = "item", done = false },
    { text = "Solid Dynamite: 0/20", type = "item", done = false },
    { text = "Explosive Sheep: 0/5", type = "item", done = false },
} }
NS.MapPins.Invalidate()
T.Build(st)
-- (Explosive Sheep is made at an anvil too, so it has its own line)
local bombs, anvil = 0, 0
for _, e in ipairs(T.ForObject("Anvil") or {}) do
    bombs = bombs + (e.text == "Big Iron Bomb: 0/20" and 1 or 0)
    anvil = anvil + 1
end
check("anvil line once", bombs == 1 and anvil == 2, anvil)
