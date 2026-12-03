-- Creatures a repeatable hand-in calls up (NPC.CALLED_BY): Hematus and Blacklash come when Seal of the Earth takes its
-- three runestones, Mokk the Savage when Witch Doctor Unbagwa takes a Gorilla Fang. Routes get the items, hand them
-- in, then go for the creature; once handed in, straight to the creature while it stays.

NS.Fire("ADDON_LOADED", "QuestGPS")
local O, RT, S, NPC = NS.Objectives, NS.Router, NS.STATUS, NS.NPC
local BROKEN, SEAL_HORDE, HEMATUS, BLACKLASH = 793, 795, 2759, 2757
local AMETHYST, OPAL, DIAMOND, SIGN, BINDINGS, CHAINS = 4843, 4844, 4845, 4640, 4615, 4645
local FEVER, FANGS, MOKK, UNBAGWA, FIZRACKET, FANG = 348, 349, 1514, 1449, 2486, 2799

local function MapKey(zone)
    local key
    for id, a in pairs(NS.Data.maps) do key = a[2] == zone and id + 1 or key end
    return key
end
local badlands, stranglethorn = MapKey(3), MapKey(33)

local held, now = {}, 1000
NS.Player.Held = function(id) return held[id] or 0 end
function GetTime() return now end
local st = NS.Player.state
st.level, st.race, st.class = 80, NS.RACE_BIT.BloodElf, NS.CLASS_BIT.DEATHKNIGHT
st.rewarded, st.events, st.readAt = { [782] = true }, {}, 700

-- The stops for one quest in order, as "kind:quest ...", and its own last objective stop
local function Build(key, qid, x, y)
    NS.Tracker.InvalidatePoints()
    st.readAt = st.readAt + 1
    local kinds, kill = {}, nil
    for _, s in ipairs(RT.Order(RT.Build(st, NS.Spawns.MapArea(key), key, x, y, {}, qid), x, y)) do
        kinds[#kinds + 1] = s.kind .. ":" .. s.qid
        kill = s.kind == "objective" and s.qid == qid and s or kill
    end
    return table.concat(kinds, " "), kill
end

-- The data names the quests that call each one up, and no longer says to use the object
local function Called(npc)
    return table.concat(NS.Data.npcs[npc][NPC.CALLED_BY] or {}, ",")
end
check("called by the seal", Called(HEMATUS) == "300,779,795" and Called(BLACKLASH) == "300,779,795"
    and NS.Data.npcs[HEMATUS][NPC.BAIT] == nil, Called(HEMATUS))
check("called by the witch doctor", Called(MOKK) == "300,349", Called(MOKK))
check("other hand-ins", Called(1494) == "300,619" and Called(10836) == "300,5059", Called(1494), Called(10836))
-- One called by a quest done once (Prince Thunderaan, by the quest before his own) isn't
check("not by a quest done once", Called(14435) == "", Called(14435))
-- The whelps drop runestones only for a quest in the log, and this one never is: the pillars alone give them
local opal = NS.Data.items[OPAL]
check("runestones from pillars", opal[NS.ITEM.DROPS] == nil and opal[NS.ITEM.OBJECTS][1] == 2848)

-- Broken Alliances with Blacklash's Bindings looted: the three runestones, the hand-in of the Horde's copy, Hematus
st.log = { [BROKEN] = S.INCOMPLETE }
st.objectives = { [BROKEN] = { { text = "Blacklash's Bindings: 1/1", type = "item", done = true },
    { text = "Chains of Hematus: 0/1", type = "item", done = false } } }
held[BINDINGS], held[SIGN] = 1, 1
local chains
for _, t in ipairs(O.Targets(BROKEN)) do chains = t.item == CHAINS and t or chains end
check("helper is the horde's copy", O.Helper(st, chains) == SEAL_HORDE, O.Helper(st, chains))
local at = NS.Spawns.Unpack(NS.Data.npcs[HEMATUS][NPC.SPAWNS][0])
local hx, hy = at[1], at[2]
local RUNESTONE = "objective:" .. SEAL_HORDE
local SET = table.concat({ RUNESTONE, RUNESTONE, RUNESTONE, "turnin:" .. SEAL_HORDE }, " ")
local KILL, TURN_IN = " objective:" .. BROKEN, " turnin:" .. BROKEN
local plan, kill = Build(badlands, BROKEN, hx + 10, hy)
check("runestones, hand-in, hematus", plan == SET .. KILL .. TURN_IN, plan)
check("killed after the hand-in", kill and kill.after[1] == "t" .. SEAL_HORDE and not kill.note, kill and kill.note)

-- Both dragons still to kill: one set of runestones for the two
local bindings = st.objectives[BROKEN][1]
bindings.text, bindings.done, held[BINDINGS] = "Blacklash's Bindings: 0/1", false, 0
plan = Build(badlands, BROKEN, hx + 10, hy)
check("one hand-in for both", plan == SET .. KILL .. KILL .. TURN_IN, plan)
bindings.text, bindings.done, held[BINDINGS] = "Blacklash's Bindings: 1/1", true, 1

-- The tracker's distance goes to a pillar, not the Seal, and its line says what calls Hematus
local function Nearest()
    NS.Tracker.InvalidatePoints()
    local best = math.huge
    local p = NS.Tracker.Points(st, BROKEN, 0)
    for i = 1, #p, 2 do best = math.min(best, NS.Route.Distance(p[i], p[i + 1], hx, hy)) end
    return best
end
local pillar = Nearest()
check("tracker leads to the pillars", pillar > 200 and pillar < math.huge, pillar)
check("what calls it", O.HandInText(chains) == "After a Hand-In at Seal of the Earth", O.HandInText(chains))

-- With the runestones held, the hand-in is next
held[AMETHYST], held[OPAL], held[DIAMOND] = 1, 1, 1
plan = Build(badlands, BROKEN, hx + 10, hy)
check("hand in what's held", plan == "turnin:" .. SEAL_HORDE .. KILL .. TURN_IN, plan)

-- Finishing the quest window at the Seal is seen, and the route goes to Hematus rather than for a second set
local changes = 0
NS.On("QGPS_MARKERS_CHANGED", function() changes = changes + 1 end)
local title, npcGuid = "Seal of the Earth", nil
function GetTitleText() return title end
function UnitGUID(unit) return unit == "player" and PLAYER_GUID or npcGuid end
NS.Player.RewardTaken()
held[AMETHYST], held[OPAL], held[DIAMOND] = 0, 0, 0
check("hand-in noticed", changes > 0 and O.Summoned(chains) and O.Helper(st, chains) == nil
    and O.HandInText(chains) == nil)
plan, kill = Build(badlands, BROKEN, hx + 10, hy)
check("straight to hematus", " " .. plan == KILL .. TURN_IN and not kill.note
    and NS.Route.Distance(kill.x, kill.y, hx, hy) < 50, plan)
check("tracker leads to hematus", Nearest() < 50, Nearest())

-- Gone after 5 minutes: another set
now = now + 301
plan = Build(badlands, BROKEN, hx + 10, hy)
check("another set once gone", plan == SET .. KILL .. TURN_IN and not O.Summoned(chains), plan)

-- Stranglethorn Fever: the hand-in to Unbagwa shares its title with the quest in the log, which stays open by it
local function Guid(npc)
    return ("0xF130%06X%06X"):format(npc, 1)
end
st.rewarded = {}
st.log = { [FEVER] = S.INCOMPLETE }
st.objectives = { [FEVER] = { { text = "Heart of Mokk: 0/1", type = "item", done = false } } }
local mokk = NS.Spawns.Unpack(NS.Data.npcs[MOKK][NPC.SPAWNS][0])
plan = Build(stranglethorn, FEVER, mokk[1], mokk[2])
check("fang, unbagwa, mokk", plan:find(("objective:%d turnin:%d objective:%d"):format(FANGS, FANGS, FEVER), 1, true) == 1,
    plan)
-- The fang comes from gorillas standing about, not the one that same hand-in calls up
local summoned, others = false, 0
for _, s in ipairs(O.Targets(FANGS)[1].sources) do
    summoned = summoned or s[2] == 1511
    others = others + 1
end
check("fang not from the summoned gorilla", not summoned and others > 5, others)
function NS.Player.FindLogQuest() return FEVER end
title, npcGuid, held[FANG] = "Stranglethorn Fever", Guid(UNBAGWA), 1
NS.Player.RewardTaken()
check("the quest stays open", not st.rewarded[FEVER] and O.Summoned(O.Targets(FEVER)[1]))
-- ...and is turned in to its own ender, a spare fang in the bags or not
npcGuid = Guid(FIZRACKET)
NS.Player.RewardTaken()
check("turned in to its own ender", st.rewarded[FEVER] == true)

-- The two quests named Locked Away are told apart by the key held: only the Outhouse's calls Farmer Dalson
held = { [12739] = 1 }
check("cabinet isn't the outhouse", O.CallerHandedIn("Locked Away", nil) == nil)
held = { [12738] = 1 }
check("outhouse", O.CallerHandedIn("Locked Away", nil) == 5059)
