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
check("giver offers", Has(T.ForNpc(823), 783, "available"))
-- At level 20 it's low level: listed as such while low-level markers are on, and not once they're off
st.level = 20
NS.MapPins.Invalidate()
check("low-level offer", Has(T.ForNpc(823), 783, "Low-level quest available"))
NS.db.markers.low = false
NS.MapPins.Invalidate()
check("low-level off", not Has(T.ForNpc(823), 783))
NS.db.markers.low = true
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
