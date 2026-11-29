-- Which quest givers and turn-ins get a map marker, of what kind, and where on the zone map, and that spawns the
-- terrain puts in another zone stay off it

local M, K, S, Q = NS.Markers, NS.Markers.KIND, NS.STATUS, NS.Q
local ELWYNN_KEY = 31
local elwynn = NS.Spawns.MapArea(ELWYNN_KEY)

local function Char(race, level, rewarded, log)
    return {
        level = level, race = NS.RACE_BIT[race], class = NS.CLASS_BIT.WARRIOR,
        rewarded = rewarded or {}, log = log or {}, skills = {}, rep = {}, events = {}, dailyDone = {},
    }
end
local OPTS = { greenRange = 5, lowRange = 100, upcomingLevels = 2 }

local function FindPin(pins, giverId)
    for _, pin in ipairs(pins) do
        if pin.giverId == giverId then
            return pin
        end
    end
    return nil
end

-- The WorldMapArea record comes from the in-game map ID minus one
check("elwynn map", elwynn and elwynn[3] == "Elwynn")

local fresh = M.Classify(Char("Human", 1), OPTS)
-- A new human gets A Threat Within as a normal quest to pick up
check("783 available", fresh[783] == K.AVAILABLE)
local pins = M.Collect(fresh, elwynn, ELWYNN_KEY)
local willem = FindPin(pins, 823)
-- Deputy Willem's marker sits in Northshire and offers 783
check("willem pin", willem and willem.quests[783] == K.AVAILABLE and willem.kind == K.AVAILABLE)
check("willem in northshire", willem and willem.x > 0.4 and willem.x < 0.55 and willem.y > 0.35 and willem.y < 0.5,
    willem and (willem.x .. "," .. willem.y))

-- Quests a few levels up are marked as upcoming, and nothing beyond the range
local upcoming, tooFar = 0, 0
for id, kind in pairs(fresh) do
    if kind == K.UPCOMING then
        upcoming = upcoming + 1
        if NS.Data.quests[id][Q.MIN_LEVEL] > 3 then
            tooFar = tooFar + 1
        end
    end
end
check("upcoming marked", upcoming > 0 and tooFar == 0, upcoming .. " upcoming, " .. tooFar .. " too far")

-- A finished quest in the log puts a turn-in marker on its ender, above anything else he offers
local turnIn = M.Classify(Char("Human", 4, { [783] = true }, { [7] = S.COMPLETE }), OPTS)
local mcbride = FindPin(M.Collect(turnIn, elwynn, ELWYNN_KEY), 197)
check("mcbride turn-in", mcbride and mcbride.quests[7] == K.COMPLETE and mcbride.kind == K.COMPLETE)

-- Level 20: Northshire's quests are low level, and hidden when low-level markers are off
local high = Char("Human", 20)
check("783 low at 20", M.Classify(high, OPTS)[783] == K.LOW)
check("low hidden", M.Classify(high, { greenRange = 5, lowRange = 0, upcomingLevels = 0 })[783] == nil)
-- A range keeps quests down to that many levels below: 783 (level 2) is 18 below a level 20
check("low in range", M.Classify(high, { greenRange = 5, lowRange = 20, upcomingLevels = 0 })[783] == K.LOW)
check("low out of range", M.Classify(high, { greenRange = 5, lowRange = 10, upcomingLevels = 0 })[783] == nil)

-- Quest types: a turn-in, a plain quest, a repeatable one and a world event one each fall in their own type, and
-- a type turned off for the minimap keeps its markers on the world map only
NS.Fire("ADDON_LOADED", "QuestGPS")
check("types", M.Type(7, K.COMPLETE) == "TurnIn" and M.Type(783, K.AVAILABLE) == "Available"
    and M.Type(783, K.REPEATABLE) == "Repeatable" and M.Type(7946, K.AVAILABLE) == "Event", M.Type(7946, K.AVAILABLE))
-- Profession quests: a Cooking quest by its sort, and the quests only a required profession skill marks (no
-- profession sort) all fall in Profession
local bySkillOnly, allProfession = 0, true
for id, q in pairs(NS.Data.quests) do
    if NS.PROFESSION_SKILLS[q[Q.SKILL] or 0] and not NS.PROFESSION_SORTS[q[Q.SORT]] and not NS.EVENT_SORTS[q[Q.SORT]]
        and (q[Q.EVENT] or 0) == 0 and not NS.QUEST_TYPE.DUNGEON[q[Q.TYPE] or 0] then
        bySkillOnly = bySkillOnly + 1
        allProfession = allProfession and M.Type(id, K.AVAILABLE) == "Profession"
    end
end
check("profession by sort", M.Type(384, K.AVAILABLE) == "Profession")
check("profession by skill", bySkillOnly > 0 and allProfession, bySkillOnly)
-- PvP quests: every quest with the PvP flag or quest type that isn't a world event's falls in PvP
local pvpCount, allPvP = 0, true
for id, q in pairs(NS.Data.quests) do
    local pvp = bit.band(q[Q.FLAGS] or 0, NS.QF.PVP) ~= 0 or q[Q.TYPE] == NS.QUEST_TYPE.PVP
    if pvp and M.Type(id, K.AVAILABLE) ~= "Event" then
        pvpCount = pvpCount + 1
        allPvP = allPvP and M.Type(id, K.AVAILABLE) == "PvP"
    end
end
check("pvp quests", pvpCount > 0 and allPvP, pvpCount)
-- Proving Grounds has neither, but is filed under Alterac Valley: PvP too
check("battleground quest is pvp", M.Type(7161, K.AVAILABLE) == "PvP", M.Type(7161, K.AVAILABLE))
NS.Player.state.log = {}
NS.db.markers.miniAvailable = false
check("type per map", M.Wanted(783, K.AVAILABLE, "map") and not M.Wanted(783, K.AVAILABLE, "mini"))
check("no filter without where", FindPin(M.Collect(fresh, elwynn, ELWYNN_KEY), 823) ~= nil
    and FindPin(M.Collect(fresh, elwynn, ELWYNN_KEY, nil, "mini"), 823) == nil)
NS.db.markers.miniAvailable = true
-- A repeatable dungeon quest (Bring Me Another Shrubbery!) is hidden by Repeatable and Daily as well as by Dungeon
local shrubDungeon = M.Type(9714, K.REPEATABLE) == "Dungeon" and M.Wanted(9714, K.REPEATABLE, "map")
NS.db.markers.mapRepeatable = false
check("repeatable dungeon quest", shrubDungeon and not M.Wanted(9714, K.REPEATABLE, "map")
    and M.Wanted(783, K.AVAILABLE, "map"))
NS.db.markers.mapRepeatable = true
-- Only Tracked Quests keeps a turn-in marker for a quest the game tracks and drops one it doesn't
NS.Player.state.log = { [7] = S.COMPLETE }
NS.Player.state.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", tracked = false } }
NS.db.markers.trackedOnly = true
check("untracked hidden", not M.Wanted(7, K.COMPLETE, "map"))
NS.Player.state.entries[7].tracked = true
check("tracked shown", M.Wanted(7, K.COMPLETE, "map"))
-- ...and one focused shows untracked
NS.Player.state.entries[7].tracked = false
NS.Tracker.focus = 7
check("focused shown", M.Wanted(7, K.COMPLETE, "map"))
NS.Tracker.focus = nil
NS.db.markers.trackedOnly, NS.Player.state.log, NS.Player.state.entries = false, {}, {}
-- A quest skipped from the arrow (Melding of Influences at Chemist Fuely) gets no Available marker, nor do its
-- follow-ups; taken anyway, it's marked like any quest in the log; unskipped, the marker comes back
NS.charDB = NS.charDB or {}
WorldMapFrame = WorldMapFrame or CreateFrame()
NS.Router.SkipQuest(783)
local skippedHidden = not M.Wanted(783, K.AVAILABLE, "map") and not M.Wanted(783, K.AVAILABLE, "mini")
NS.Player.state.log = { [783] = S.INCOMPLETE }
local takenShown = M.Wanted(783, K.UNFINISHED, "map")
NS.Player.state.log = {}
NS.Router.UnskipQuest(783)
check("skipped quest unmarked", skippedHidden and takenShown and M.Wanted(783, K.AVAILABLE, "map"))

-- An orc gets no marker on Deputy Willem
local orcPins = M.Collect(M.Classify(Char("Orc", 1), OPTS), elwynn, ELWYNN_KEY)
check("no willem for orcs", FindPin(orcPins, 823) == nil)

-- Chickens only offer CLUCK! after /chicken, so none of them gets a marker
check("no chicken markers", FindPin(pins, 620) == nil and fresh[3861] == nil)
-- Morja's script takes her quest giver flag away until Jubjub is found, so she offers no quests; her quest
-- still turns in to her
check("morja not a giver", not M.OffersQuests("n", 14871) and NS.Data.npcs[14871] ~= nil)

-- Darkmoon Faire givers only spawn during the Faire: Mulgore's Faire grounds are empty without event 5
local mulgore = NS.Spawns.MapArea(10)
local tauren = { level = 10, race = NS.RACE_BIT.Tauren, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, log = {},
    skills = {}, rep = {}, events = {}, dailyDone = {} }
local faireQuests = M.Classify(tauren, OPTS)
local function FaireGivers(events)
    local n = 0
    for _, pin in ipairs(M.Collect(faireQuests, mulgore, 10, events)) do
        local rec = NS.Data.npcs[pin.giverId]
        if pin.giverKind == "n" and rec[NS.NPC.EVENT_SPAWNS] and rec[NS.NPC.EVENT_SPAWNS][5] then
            n = n + 1
        end
    end
    return n
end
check("faire hidden off season", FaireGivers({}) == 0)
check("faire shown during the faire", FaireGivers({ [5] = true }) > 0, FaireGivers({ [5] = true }))

-- Maps without world bounds (instances drawn from DungeonMap) get no pins
check("no pins without bounds", #M.Collect(fresh, { 0, 0, "X", 0, 0, 0, 0 }, -1) == 0)

-- A spawn inside Elwynn's map rectangle that the terrain puts in Westfall (40) stays off Elwynn's map; one in
-- Elwynn (12) and one with no known zone (0) show
NS.Data.npcs[990010] = { "Border Walker", "", 1, 1,
    { [0] = NS.Spawns.Pack({ -9000, -100, -9010, -110, -9020, -120 }) }, 1, nil,
    { [0] = NS.Spawns.Pack({ 12, 0, 40 }) } }
M.ClearCache()
local pos = M.Positions("n", 990010, elwynn, ELWYNN_KEY, {})
check("other zone left out", #pos == 4, #pos)
-- The continent map around Elwynn (zone 0) keeps all three
local continent = { elwynn[1], 0, "Eastern Kingdoms", elwynn[4] + 5000, elwynn[5] - 5000, elwynn[6] + 5000,
    elwynn[7] - 5000 }
check("continent keeps all", #M.Positions("n", 990010, continent, 9999, {}) == 6)
-- With no zones at all (data a module added), every point inside the rectangle shows
NS.Data.npcs[990010][NS.NPC.SPAWN_ZONES] = nil
M.ClearCache()
check("no zones keeps all", #M.Positions("n", 990010, elwynn, ELWYNN_KEY, {}) == 6)
-- J.D. Collie stands on a chunk the terrain gives no area, at the top edge of Un'Goro inside Tanaris's map
-- rectangle; the nearest chunk with an area puts him in Un'Goro, so Tanaris's map and routes leave him out
local tanaris, ungoro = NS.Spawns.MapArea(162), NS.Spawns.MapArea(202)
check("collie off tanaris", #M.Positions("n", 9117, tanaris, 162, {}) == 0
    and #M.Positions("n", 9117, ungoro, 202, {}) == 2)

-- A quest only an item starts gets its marker on the creatures that drop the item often (Kobold Vermin, 100%),
-- not on rare droppers (Kobold Workers, 5%); the pin says which item, and Quests from Items off hides it
NS.Data.quests[990500] = { "Claw of the Test", 1, 1, 0, 12, 0, 0, 0, nil, nil, { 990501 } }
NS.Data.items[990501] = { "Test Claw", { 6, 100, 257, 5 } }
M.ClearCache()
local itemPins = M.Collect(M.Classify(Char("Human", 1), OPTS), elwynn, ELWYNN_KEY, {}, "map")
local vermin, worker = FindPin(itemPins, 6), FindPin(itemPins, 257)
check("item quest on its dropper", vermin and vermin.quests[990500] == K.AVAILABLE and vermin.items[990500] == 990501)
check("rare dropper left out", worker == nil or worker.quests[990500] == nil)
local lines = {}
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
NS.MapPins.FillGiver({ AddLine = function(_, t) lines[#lines + 1] = t end }, vermin)
check("pin names the item", table.concat(lines, "\n"):find("Drops Test Claw, which starts it", 1, true) ~= nil)
-- The droppers are shown by camp: far fewer pins than Kobold Vermin spawns, each named for its creature, none
-- within most of a camp of another
local spawns, camps, apart = #M.Positions("n", 6, elwynn, ELWYNN_KEY, {}) / 2, 0, true
for _, p in ipairs(itemPins) do
    if p.giverId == 6 then
        camps = camps + 1
        apart = apart and p.names[1] == "Kobold Vermin"
        for _, q in ipairs(itemPins) do
            if q ~= p and q.giverId == 6 then
                apart = apart and (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 >= (M.CAMP * 0.8) ^ 2
            end
        end
    end
end
check("droppers by camp", camps >= 1 and camps < spawns and apart, camps .. " of " .. spawns)
-- Focused, the quest shows everything: its rare droppers get its marker too, even with Quests from Items off
NS.Tracker.SetFocus(990500)
local focusedWorker = FindPin(M.Collect(M.Classify(Char("Human", 1), OPTS), elwynn, ELWYNN_KEY, {}, "map"), 257)
NS.db.markers.mapFromItem = false
local focusedOff = FindPin(M.Collect(M.Classify(Char("Human", 1), OPTS), elwynn, ELWYNN_KEY, {}, "map"), 257)
NS.db.markers.mapFromItem = true
NS.Tracker.SetFocus(nil)
check("focused rare dropper shown", focusedWorker and focusedWorker.quests[990500] == K.AVAILABLE)
check("focused shown with items off", focusedOff and focusedOff.quests[990500] == K.AVAILABLE)
NS.db.markers.mapFromItem = false
M.ClearCache()
check("quests from items off", FindPin(M.Collect(M.Classify(Char("Human", 1), OPTS), elwynn, ELWYNN_KEY, {}, "map"), 6)
    == nil)
NS.db.markers.mapFromItem = true
NS.Data.quests[990500], NS.Data.items[990501] = nil, nil
M.ClearCache()
