-- The hooks server modules use: verdicts on CanTake, quest badges and marker rings, quest menu items,
-- Completionist Assist's pickup filter, and extra spawns

NS.Fire("ADDON_LOADED", "QuestGPS")
local A, R, S = NS.Availability, NS.Availability.REASON, NS.STATUS
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
-- standing at Deputy Willem in Northshire
function GetPlayerMapPosition() return NS.Spawns.ToZone(NS.Spawns.MapArea(31), -8933, -136) end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end

local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives = {}, {}, {}

-- A verdict sees QuestGPS's reason and can turn a quest off, or let one through
check("plain verdict", A.CanTake(st, 783) == true)
A.AddVerdict(function(_, id, reason)
    if id == 783 then
        return R.SERVER
    elseif id == 3101 and reason == R.CLASS then
        return nil
    end
    return reason
end)
local ok, why = A.CanTake(st, 783)
check("turned off", ok == false and why == R.SERVER)
check("let through", A.CanTake(st, 3101) == true)
check("others untouched", select(2, A.CanTake(st, 7)) == R.PREVIOUS)
A.verdicts = {}

-- Badges join after a quest's name, and the first ring color wins
NS.AddQuestBadge(function(qid) if qid == 783 then return "*", { 0, 1, 0 } end end)
NS.AddQuestBadge(function(qid) if qid == 783 then return "+", { 1, 0, 0 } end end)
local text, ring = NS.QuestBadge(783)
check("badge text", text == " * +", text)
check("badge ring", ring[2] == 1)
check("no badge", NS.QuestBadge(7) == "")
-- A giver pin rings when any of its quests has a ring color
check("giver ring", NS.MapPins.GiverRing({ quests = { [7] = 1, [783] = 1 } })[2] == 1
    and NS.MapPins.GiverRing({ quests = { [7] = 1 } }) == nil)
NS.badges = {}

-- Menu hooks add items before Share and Abandon
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
NS.TrackerFrame.AddMenuOption(function(qid) return { text = "Extra " .. qid, action = function() end } end)
NS.TrackerFrame.AddMenuOption(function() return nil end)
local menu = NS.TrackerFrame.MenuOptions(7)
check("menu item", menu[#menu - 2].text == "Extra 7" and menu[#menu].text == "Abandon", menu[#menu - 2].text)

-- A pickup filter keeps quests out of Completionist Assist's pickups
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)
local wx, wy = -8933, -136
NS.MapPins.Invalidate()
local before = NS.Router.Build(st, elwynn, KEY, wx, wy, { completionist = true })
NS.Router.AddPickupFilter(function(qid) return qid ~= 783 end)
local after = NS.Router.Build(st, elwynn, KEY, wx, wy, { completionist = true })
local function Has(stops, key)
    for _, s in ipairs(stops) do
        if s.key == key then return true end
    end
    return false
end
check("filtered pickup", Has(before, "p783") and not Has(after, "p783"))
NS.Router.pickupFilters = {}

-- Packing round-trips, and added spawns join an NPC's own or make a new quest giver
local packed = NS.Spawns.Pack({ -8913.2, -137.6, 16000, -17000 })
local back = NS.Spawns.Unpack(packed)
check("pack round trip", back[1] == -8913 and back[2] == -138 and back[3] == 16000 and back[4] == -17000)
local willem = NS.Data.npcs[823][NS.NPC.SPAWNS][0]
NS.Spawns.Add("n", 823, nil, 0, { -9000, -100 })
check("spawn added", #NS.Data.npcs[823][NS.NPC.SPAWNS][0] == #willem + 6)
NS.Spawns.Add("n", 990001, "Custom Giver", 0, { -8940, -140 }, true)
local custom = NS.Data.npcs[990001]
check("new giver", custom[NS.NPC.NAME] == "Custom Giver" and custom[NS.NPC.QUEST_GIVER] == 1
    and NS.Markers.OffersQuests("n", 990001))
-- Added spawns keep their zones lined up with their points: Willem's own spawns keep theirs, his added one gets
-- Elwynn (12)
local willemZones = NS.Spawns.Unpack(NS.Data.npcs[823][NS.NPC.SPAWN_ZONES][0])
check("zones lined up", #willemZones == #NS.Spawns.Unpack(NS.Data.npcs[823][NS.NPC.SPAWNS][0]) / 2
    and willemZones[#willemZones] == 12, #willemZones)
-- Rigger Gizelton's spot in Desolace lies inside Mulgore's map rectangle, but deeper inside Desolace's (405), so
-- an NPC added there stays off Mulgore's map
check("guessed zone", NS.Spawns.GuessZone(1, -1266, 1231) == 405, NS.Spawns.GuessZone(1, -1266, 1231))
NS.Spawns.Add("n", 990002, "Desolace Giver", 1, { -1266, 1231 }, true)
local mulgore = NS.Spawns.MapArea(10)
check("off mulgore", NS.Spawns.ToZone(mulgore, -1266, 1231) ~= nil
    and #NS.Markers.Positions("n", 990002, mulgore, 10, {}) == 0)
