-- Zone quests: quests are filed under their zones (their quest log zone, a dungeon's entrance zone, or where
-- their givers stand), grouped by where the character stands with them, and shown in the Zone Quests window

NS.Fire("ADDON_LOADED", "QuestGPS")
local ZQ, ZF, S = NS.ZoneQuests, NS.ZoneQuestsFrame, NS.STATUS
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
WorldMapFrame = CreateFrame()
local ELWYNN, THUNDER_BLUFF, TIRISFAL, WESTFALL = 12, 1638, 85, 40

-- The data files quests by zone: Elwynn's own, A Future Task in Thunder Bluff, and Compendium of the Fallen, a
-- Scarlet Monastery quest, in Tirisfal where the dungeon's entrance is
local function Has(zone, id)
    for _, q in ipairs(ZQ.Index()[zone] or {}) do
        if q == id then return true end
    end
    return false
end
check("elwynn quest", Has(ELWYNN, 783) and Has(ELWYNN, 7))
check("city quest", Has(THUNDER_BLUFF, 2968))
check("dungeon quest at its entrance", Has(TIRISFAL, 1049))
check("not elsewhere", not Has(WESTFALL, 783))

-- A level 1 human: A Threat Within is available, Kobold Camp Cleanup waits for it (unavailable, with why),
-- higher quests are upcoming, and the Horde's quests aren't listed at all
local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.entries = {}, {}, {}, {}
local function In(groups, key, id)
    for _, q in ipairs(groups[key]) do
        if q == id then return true end
    end
    return false
end
local g = ZQ.ForZone(st, ELWYNN)
check("available", In(g, "available", 783))
check("unavailable", In(g, "unavailable", 7) and ZQ.Note(st, 7, "unavailable") == "Needs an earlier quest first",
    ZQ.Note(st, 7, "unavailable"))
check("upcoming", #g.upcoming > 0 and ZQ.Note(st, g.upcoming[1], "upcoming"):find("^Level %d+$") ~= nil)
local horde = false
for _, list in pairs(g) do
    for _, id in ipairs(list) do
        horde = horde or NS.Data.quests[id][NS.Q.RACES] == 690
    end
end
check("other faction left out", not horde)
-- Taken it's in progress; turned in it's completed and Kobold Camp Cleanup opens
st.log[783] = S.INCOMPLETE
check("in progress", In(ZQ.ForZone(st, ELWYNN), "progress", 783))
st.log[783], st.rewarded[783] = nil, true
g = ZQ.ForZone(st, ELWYNN)
check("completed", In(g, "completed", 783) and In(g, "available", 7))
-- Each group is in level order
local ordered = true
for _, list in pairs(g) do
    for i = 2, #list do
        ordered = ordered and (NS.Data.quests[list[i - 1]][2] or 0) <= (NS.Data.quests[list[i]][2] or 0)
    end
end
check("by level", ordered)
-- The Eastern Kingdoms' zones with quests include Elwynn, by name
local names = {}
for _, z in ipairs(ZQ.Zones(0)) do names[z.name] = z.zone end
check("zone list", names["Elwynn Forest"] == ELWYNN and names["Thunder Bluff"] == nil)

-- The window opens on the player's zone, Available first, one row per quest; another group shows its own
local elwynn = NS.Spawns.MapArea(31)
local zx, zy = NS.Spawns.ToZone(elwynn, -8933, -136)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
ZF.Open()
local f = ZF.frame
check("opens on your zone", f:IsShown() and f.zoneMenu.label:GetText() == "Elwynn Forest", f.zoneMenu.label:GetText())
local function Shown()
    local n = 0
    for _, r in ipairs(ZF.rows) do
        if r:IsShown() then n = n + 1 end
    end
    return n
end
check("rows", Shown() == #g.available and ZF.rows[1].title:GetText() == NS.Data.quests[g.available[1]][1],
    Shown() .. " of " .. #g.available)
check("counts in sidebar", f.nav[2].label:GetText():find("Available", 1, true) ~= nil)
f.nav[6]:GetScript("OnClick")(f.nav[6])
check("completed group", Shown() == #g.completed and ZF.rows[1].qid == 783, ZF.rows[1].qid)
-- Another zone from the menu
ZF.SetZone(0, WESTFALL)
check("other zone", f.zoneMenu.label:GetText() == "Westfall")
ZF.Toggle()
check("closes", not f:IsShown())
