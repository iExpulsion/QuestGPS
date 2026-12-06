-- Routes: a new human in Northshire with Completionist Assist plans pickups, follow-up chains, objectives and
-- turn-ins in a valid order; finished stops drop out, skipped ones go, and the arrow points at the next stop

local RT, S = NS.Router, NS.STATUS
NS.Fire("ADDON_LOADED", "QuestGPS")

function GetQuestGreenRange() return 5 end
WorldMapFrame = CreateFrame()
-- Standing at Deputy Willem in Northshire
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)
local wx, wy = -8933, -136
local zx, zy = NS.Spawns.ToZone(elwynn, wx, wy)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end

local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives = {}, {}, {}
NS.MapPins.Invalidate()

local t = os.clock()
local stops = RT.Build(st, elwynn, KEY, wx, wy, { completionist = true })
local buildTime = os.clock() - t
local byKey = {}
for _, s in ipairs(stops) do byKey[s.key] = s end

-- A Threat Within is picked up from Willem and turned in to McBride
check("pickup 783", byKey.p783 and byKey.p783.place == "Deputy Willem")
check("turn in 783", byKey.t783 and byKey.t783.place == "Marshal McBride")
-- Its follow-ups join the route after that turn-in, and Kobold Camp Cleanup's kobolds come after its pickup
local function After(key, wanted)
    for _, k in ipairs(byKey[key] and byKey[key].after or {}) do
        if k == wanted then return true end
    end
    return false
end
check("follow-up 7", byKey.p7 and After("p7", "t783"))
check("follow-up 5261", byKey.p5261 and After("p5261", "t783"))
check("kobolds after pickup", byKey["o7:1"] and After("o7:1", "p7"))
-- Two steps down the chain: Wolves Across the Border after Eagan Peltskinner
check("chain depth 2", byKey.p33 and After("p33", "t5261"))
-- Paladin-only follow-ups stay out for a warrior
check("no paladin quest", byKey.p3101 == nil)

local function Picks(opts)
    local out = {}
    for _, s in ipairs(RT.Build(st, elwynn, KEY, wx, wy, opts)) do out[s.key] = s end
    return out
end
-- The Routes page's quest types leave theirs out of the pickups: A Threat Within taken for a profession quest
local realType = NS.Markers.Type
NS.Markers.Type = function(qid, kind) return qid == 783 and "Profession" or realType(qid, kind) end
check("profession left out", Picks({ completionist = true, pickProfession = false }).p783 == nil)
check("profession picked up", Picks({ completionist = true, pickProfession = true }).p783 ~= nil)
-- The same quest taken for a PvP quest follows PvP Quests
NS.Markers.Type = function(qid, kind) return qid == 783 and "PvP" or realType(qid, kind) end
check("pvp left out", Picks({ completionist = true, pickPvP = false }).p783 == nil)
check("pvp picked up", Picks({ completionist = true, pickPvP = true }).p783 ~= nil)
NS.Markers.Type = realType
-- At level 20 Northshire's quests are low-level, and Low-Level Quests off leaves them out
st.level = 20
NS.MapPins.Invalidate()
check("low left out", Picks({ completionist = true, pickLow = false }).p783 == nil)
check("low picked up", Picks({ completionist = true }).p783 ~= nil)
st.level = 1
NS.MapPins.Invalidate()
-- A quest only an item starts is picked up by looting the item from the nearest creature that drops it often
-- (Kobold Vermin, 100%, not Kobold Workers at 5%); none while the item is already in the bags
NS.Data.quests[990500] = { "Claw of the Test", 1, 1, 0, 12, 0, 0, 0, nil, nil, { 990501 } }
NS.Data.items[990501] = { "Test Claw", { 6, 100, 257, 5 } }
NS.MapPins.Invalidate()
local loot = Picks({ completionist = true }).p990500
check("item quest loot stop", loot and loot.label == "Loot Test Claw" and loot.place == "Kobold Vermin"
    and loot.note == "Use it to start Claw of the Test", loot and (loot.label .. " / " .. tostring(loot.place)))
-- With the item looted, the stop is to use it where the player stands, the item on the route card's button and the
-- arrow's
ITEM_COUNTS[990501] = 1
local use = Picks({ completionist = true }).p990500
check("item in bags, use stop", use and use.label == "Use Test Claw" and use.item == 990501 and use.useHere
    and use.useItem == 990501 and use.x == wx and use.y == wy, use and use.label)
ITEM_COUNTS[990501] = nil
NS.Data.quests[990500], NS.Data.items[990501] = nil, nil
NS.MapPins.Invalidate()

-- The order keeps every rule
t = os.clock()
local route = RT.Order(stops, wx, wy)
local orderTime = os.clock() - t
local at = {}
for i, s in ipairs(route) do at[s.key] = i end
local broken = 0
for _, s in ipairs(route) do
    for _, k in ipairs(s.after or {}) do
        if at[k] and at[k] > at[s.key] then broken = broken + 1 end
    end
end
check("order rules kept", broken == 0 and #route == #stops, #route .. " stops, " .. broken .. " broken")
check("starts at willem", route[1].key == "p783" or route[1].place == "Deputy Willem", route[1].label)
print("build seconds", buildTime, "order seconds", orderTime)

-- Without Completionist Assist only the log's quests are routed
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
local plain = RT.Build(st, elwynn, KEY, wx, wy, { completionist = false })
local kinds = {}
for _, s in ipairs(plain) do kinds[#kinds + 1] = s.key end
check("plain route", #plain == 2 and byKey["o7:1"] ~= nil, table.concat(kinds, ","))
-- The kill stop weighs the six kobolds still needed
local kobolds
for _, s in ipairs(plain) do
    if s.kind == "objective" then kobolds = s end
end
check("stay from progress", kobolds and kobolds.stay == 6 * RT.STAY_PER_COUNT, kobolds and kobolds.stay)

-- The active route: start, the arrow's target, a finished objective, a skip
NS.db.route.completionist = false
RT.Start()
local first = RT.Next()
check("next is kobolds", first and first.kind == "objective" and first.qid == 7)
local target = NS.RouteView.Target(st, wx, wy, 0)
check("arrow target", target and target.title == "Kobold Vermin slain: 2/8" and target.left == 2)
-- Finishing the kobolds leaves the turn-in, after the half-second wait
st.log[7] = S.COMPLETE
st.objectives[7] = { { text = "Kobold Vermin slain: 8/8", type = "monster", done = true } }
RT.Update(false)
local nextStop, left = RT.Next()
check("turn-in next", nextStop and nextStop.kind == "turnin" and left == 1)
-- Skipping it empties the route, and the arrow says it's done
RT.Skip()
check("skipped", RT.Next() == nil)
check("route done", NS.RouteView.Target(st, wx, wy, 0).done == true)
RT.Stop()
check("stopped", not RT.active and NS.RouteView.Target(st, wx, wy, 0) == nil)

-- Skip for Good: A Threat Within skipped leaves it and Kobold Camp Cleanup, which follows it, off a
-- Completionist route; planned again, both come back
do
local savedLog, savedObjectives, savedRewarded = st.log, st.objectives, st.rewarded
st.log, st.objectives, st.rewarded = {}, {}, {}
st.readAt = 120
NS.MapPins.Invalidate()
local function Keys(list)
    local set = {}
    for _, s in ipairs(list) do set[s.key] = true end
    return set
end
local before = Keys(RT.Build(st, elwynn, KEY, wx, wy, { completionist = true }))
RT.SkipQuest(783)
local skippedKeys = Keys(RT.Build(st, elwynn, KEY, wx, wy, { completionist = true }))
check("skip quest and follow-ups", before.p783 and before.p7 and not skippedKeys.p783 and not skippedKeys.p7
    and RT.SkippedBy(7) == 783 and NS.charDB.skippedQuests[783] == true)
RT.UnskipQuest(783)
local again = Keys(RT.Build(st, elwynn, KEY, wx, wy, { completionist = true }))
check("planned again", again.p783 and again.p7 and RT.SkippedBy(7) == nil)
-- Skipping a stop for now leaves out what waits on it: with A Threat Within's turn-in skipped, Kobold Camp
-- Cleanup can't be picked up, so its stops go too
NS.db.route.completionist = true
RT.Start()
local hadFollowUp = false
for _, s in ipairs(RT.route) do hadFollowUp = hadFollowUp or s.key == "p7" end
RT.skipped.t783 = true
RT.Update(true)
local leftFollowUp = false
for _, s in ipairs(RT.route) do leftFollowUp = leftFollowUp or s.qid == 7 end
check("skip for now drops follow-ups", hadFollowUp and not leftFollowUp and #RT.route > 0)
RT.Stop()
NS.db.route.completionist = false
-- A skipped quest in the log is left out of the route too
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
RT.SkipQuest(7)
check("skipped log quest", next(RT.Build(st, elwynn, KEY, wx, wy, { completionist = false })) == nil)
RT.UnskipQuest(7)
st.log, st.objectives, st.rewarded = savedLog, savedObjectives, savedRewarded

-- One skip covers every quest's stop for the same thing (a rare drop three dungeon quests need)
local savedReplan, savedIsDone = RT.Replan, RT.IsDone
RT.Replan, RT.IsDone = function() end, function() return false end
local shared = { quest = 1, skipped = {}, route = {
    { key = "o1:1", kind = "objective", qid = 1, place = "Fang" },
    { key = "o2:1", kind = "objective", qid = 2, place = "Fang" },
    { key = "o3:2", kind = "objective", qid = 3, place = "Claw" },
} }
RT.Skip(shared)
check("shared objective skipped once", shared.skipped["o1:1"] and shared.skipped["o2:1"] and not shared.skipped["o3:2"])
RT.Replan, RT.IsDone = savedReplan, savedIsDone

-- The arrow's menu on a route: skip the stop, skip the quest and its follow-ups, or stop the route
st.log[7] = S.INCOMPLETE
st.objectives[7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } }
NS.db.route.completionist = false
RT.Start()
local labels = {}
for _, o in ipairs(NS.RouteView.MenuOptions(NS.RouteView.Target(st, wx, wy, 0))) do labels[#labels + 1] = o.text end
check("arrow menu", table.concat(labels, ",") == "Skip for Now,Skip for Good,Stop Route",
    table.concat(labels, ","))
RT.Stop()
end

-- With no route, the arrow follows the focused quest's own plan: its stop is the kobold
-- camp, named for the log line, then the turn-in
st.log[7] = S.INCOMPLETE
st.objectives[7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } }
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
st.readAt = 99
NS.Tracker.SetFocus(7)
local focused = NS.RouteView.Target(st, wx, wy, 0)
check("focus target", focused and focused.title == "Kobold Vermin slain: 2/8" and focused.x ~= nil
    and focused.left == 2, focused and focused.title)
-- The map line and rings show the focused quest's plan
check("focus plan shown", NS.RouteView.ShownPlan() and NS.RouteView.ShownPlan().quest == 7)
-- As the count goes up, the focused arrow says so, as a route's does
st.objectives[7][1].text = "Kobold Vermin slain: 3/8"
NS.Fire("QGPS_STATE_CHANGED")
local counted = NS.RouteView.Target(st, wx, wy, 0)
check("focus count follows", counted and counted.title == "Kobold Vermin slain: 3/8", counted and counted.title)
-- Its stops are skipped as a route's are. Skipping the camp also leaves out the turn-in, which can't be done
-- without it, so the quest has nothing left
RT.Skip(NS.RouteView.ShownPlan())
check("focus done", NS.RouteView.Target(st, wx, wy, 0).done == true)
-- Killing the kobolds anyway brings the turn-in back
st.log[7] = S.COMPLETE
st.objectives[7] = { { text = "Kobold Vermin slain: 8/8", type = "monster", done = true } }
st.readAt = 100
NS.Fire("QGPS_STATE_CHANGED")
local back = NS.RouteView.Target(st, wx, wy, 0)
check("turn-in back once done", back and back.stop and back.stop.kind == "turnin", back and back.title)
st.log[7] = S.INCOMPLETE
st.objectives[7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } }
st.readAt = 101
NS.Fire("QGPS_STATE_CHANGED")
NS.Tracker.SetFocus(nil)
NS.RouteView.Target(st, wx, wy, 0)
check("unfocused plan gone", NS.RouteView.ShownPlan() == nil)

-- Logging in builds the arrow, minimap path and map layer; a tick points the arrow, and the map shows the route
function UnitRace() return "Human", "Human" end
function UnitClass() return "Warrior", "WARRIOR" end
function UnitLevel() return 1 end
function GetNumQuestLogEntries() return 0 end
function GetQuestTimers() end
function GetTime() return 100 end
function GetNumSkillLines() return 0 end
function GetFactionInfoByID() end
function QueryQuestsCompleted() end
function GetQuestsCompleted() end
function GetQuestResetTime() return 3600 end
function time() return os.time() end
function OpenCalendar() end
function GetRealZoneText() return "Elwynn Forest" end
function GetPlayerFacing() return 0 end
function GetCVar() return "0" end
function GetMinimapShape() return "ROUND" end
Minimap.GetZoom = function() return 0 end
Minimap.GetWidth = function() return 140 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function InCombatLockdown() return false end
WorldMapButton = CreateFrame()
WorldMapButton.GetWidth = function() return 1000 end
WorldMapButton.GetHeight = function() return 667 end
WatchFrame = CreateFrame()
GameTooltip, ItemRefTooltip, WorldMapTooltip = CreateFrame(), CreateFrame(), CreateFrame()
NS.Fire("PLAYER_LOGIN")
-- the login read an empty log: put the kobold quest back
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
st.order = { 7 }
RT.Start()
NS.RouteView.Tick(nil, 1)
check("arrow shown", NS.RouteView.arrow.shown == true)
-- With no position to read (zoned into an instance) the arrow hides on the next frame, not the next 0.2 s tick
local realPlayer = NS.Position.Player
NS.Position.Player = function() return nil end
NS.RouteView.Tick(nil, 0.01)
check("arrow hides without position", NS.RouteView.arrow.shown == false)
NS.Position.Player = realPlayer
NS.RouteView.Tick(nil, 0.2)
check("arrow back with position", NS.RouteView.arrow.shown == true)
-- An instance guide leading (InstanceGPS, through QuestGPS.API.SetInstanceGuide) has the arrow to itself
do
    local guiding = true
    QuestGPS.API.SetInstanceGuide(function() return guiding end)
    NS.RouteView.Tick(nil, 0.01)
    local stepsAside = NS.RouteView.arrow.shown == false
    guiding = false
    NS.RouteView.Tick(nil, 0.01)
    check("arrow steps aside for a guide", stepsAside and NS.RouteView.arrow.shown == true)
    QuestGPS.API.SetInstanceGuide(nil)
end
WorldMapFrame:Show()
NS.RouteView.DrawMap()
-- The shown rings on the map, in the order they were added
local function Rings()
    local out = {}
    for _, p in ipairs(NS.RouteView.mapStops.rings) do
        if p.shown then out[#out + 1] = p end
    end
    return out
end
local rings = Rings()
check("route on map", #rings == 2, #rings)
-- The next stop's ring is the large gold one, the others red
check("next stop ring", rings[1].state == "next" and rings[2].state == "stop", rings[1].state)
-- Clicking the later ring takes the arrow there next; the map redraws with it as the next stop
rings[2].scripts.OnClick(rings[2], "LeftButton")
check("go here next", RT.Next() == rings[2].stops[1])
NS.RouteView.DrawMap()
rings = Rings()
check("picked is next", rings[2].state == "next" and rings[1].state == "stop")
RT.picked = nil

-- With the world map on the Eastern Kingdoms, the position stays the last one read in Elwynn, and a route
-- started then plans Elwynn only, not the whole continent
local EK = 15
check("continent in data", NS.Spawns.MapArea(EK) and NS.Spawns.MapArea(EK)[2] == 0)
WorldMapFrame:Show()
NS.Position.Player()
function GetCurrentMapAreaID() return EK end
function GetCurrentMapZone() return 0 end
function GetPlayerMapPosition() return 0.45, 0.8 end
local cx, cy, _, ckey = NS.Position.Player()
check("continent keeps zone position", ckey == KEY and math.abs(cx - wx) < 1 and math.abs(cy - wy) < 1, ckey)
NS.db.route.completionist = true
RT.Start()
check("route stays in zone", RT.mapKey == KEY and #RT.route < 100, RT.mapKey .. " " .. #RT.route)
RT.Stop()
NS.db.route.completionist = false
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetPlayerMapPosition() return zx, zy end
RT.Start()
-- A route through this zone keeps it when the player steps into another zone on the way (Westfall here)
check("route pins its zone", RT.zoneKey == KEY, RT.zoneKey)
function GetCurrentMapAreaID() return 40 end
function GetCurrentMapZone() return 11 end
function GetPlayerMapPosition() return 0.5, 0.5 end
RT.Update(true)
check("route kept across zones", RT.mapKey == KEY, RT.mapKey)
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetPlayerMapPosition() return zx, zy end
RT.Update(true)

-- Two stops on the same spot share one ring, numbered by the first, and its tooltip lists both
local copy = {}
for k, v in pairs(RT.route[1]) do copy[k] = v end
copy.key, copy.label = "same-spot", "Same Spot"
table.insert(RT.route, 2, copy)
NS.RouteView.DrawMap()
local shown, shared = Rings(), nil
for _, p in ipairs(shown) do
    if p.count == 2 then shared = p end
end
check("shared ring", #shown == 2 and shared and shared.orders[1] == 1 and shared.orders[2] == 2
    and shared.num:GetText() == "1+", #shown)

-- Which zone a quest leads to: Westfall's on this continent, Durotar's on another
RT.Stop()
st.log = { [7] = S.INCOMPLETE, [12] = S.INCOMPLETE, [790] = S.INCOMPLETE }
st.objectives, st.readAt = {}, 200
local WESTFALL = 40
local key12, same12 = RT.QuestZone(st, 12, 0, wx, wy)
check("westfall zone", key12 == WESTFALL and same12 == true, key12)
local key790, same790 = RT.QuestZone(st, 790, 0, wx, wy)
local DUROTAR = 5
check("durotar other continent", key790 == DUROTAR and same790 == false, key790)
local TF = NS.TrackerFrame
-- A quest's menu offers Focus and no single-quest route
local menu12 = TF.MenuOptions(12)
check("menu focus, no route", menu12[1].text == "Focus" and menu12[2].text == "Show on Map", menu12[2].text)
-- Show on Map finds Westfall by name in the Eastern Kingdoms' zone list with one zoom (each zoom redraws every
-- addon's map markers), opens the map there, and remembers it; with no continent listing it, the player's zone
local zoomed, current, zooms
local saved = { GetMapContinents, GetMapZones, SetMapZoom, GetCurrentMapAreaID, SetMapToCurrentZone }
function GetMapContinents() return "Kalimdor", "Eastern Kingdoms" end
function GetMapZones(c) return "A", "Westfall", "C" end
function SetMapZoom(c, z) zoomed, zooms = c * 100 + z, zooms + 1 end
function GetCurrentMapAreaID() return zoomed == 202 and WESTFALL or 1 end
function SetMapToCurrentZone() current = true end
ShowUIPanel = ShowUIPanel or function() end
zooms = 0
TF.ShowOnMap(12)
check("map westfall by name", zoomed == 202 and not current and zooms == 2, zooms)
zooms = 0
TF.ShowOnMap(12)
check("map remembered", zoomed == 202 and zooms == 1, zooms)
TF.ShowOnMap(790)
check("map fallback", current == true)
GetMapContinents, GetMapZones, SetMapZoom, GetCurrentMapAreaID, SetMapToCurrentZone = unpack(saved, 1, 5)
-- Focusing the Westfall quest from Elwynn plans its stops in Westfall alone, none of Elwynn's quest or pickups,
-- and stays there while the player is in Elwynn
local plan12 = RT.NewPlan(12)
RT.Replan(plan12, true)
local westfall = NS.Spawns.MapArea(WESTFALL)
local onlyQuest = #plan12.route > 0
for _, s in ipairs(plan12.route) do
    onlyQuest = onlyQuest and s.qid == 12 and (s.kind == "travel" or NS.Spawns.ToZone(westfall, s.x, s.y) ~= nil)
end
check("quest plan in westfall", plan12.mapKey == WESTFALL and onlyQuest, plan12.mapKey .. " " .. #plan12.route)
RT.Replan(plan12, true)
check("stays on westfall", plan12.mapKey == WESTFALL)
RT.Stop()
check("stop clears zone", RT.zoneKey == nil)

-- Frostmaw's mane comes from Alterac: routing Thunder Bluff with it unfinished leaves out its turn-in to Melor
-- Stonehoof, and puts it back once the quest is done
local bluffKey = 363
local bluff = NS.Spawns.MapArea(bluffKey)
local frostmaw = { level = 37, race = NS.RACE_BIT.Tauren, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
    log = { [1136] = S.INCOMPLETE }, objectives = { [1136] = { { text = "Frostmaw's Mane: 0/1", done = false } } },
    events = {}, entries = {} }
local function HasTurnIn(stopList)
    local found = false
    for _, s in ipairs(stopList) do
        found = found or s.key == "t1136"
    end
    return found
end
check("no turn-in while unfinished", not HasTurnIn(RT.Build(frostmaw, bluff, bluffKey, -1280, 130, {})))
-- Unfinished, it has nowhere to go on Kalimdor (its mane is in Alterac, not its turn-in), so it leads to the
-- Eastern Kingdoms and isn't on Kalimdor's plans
frostmaw.readAt = 301
local KALIMDOR, EASTERN_KINGDOMS = 1, 0
local _, sameFrostmaw = RT.QuestZone(frostmaw, 1136, KALIMDOR, -1280, 130)
check("frostmaw not on kalimdor", #NS.Tracker.Points(frostmaw, 1136, KALIMDOR) == 0
    and #NS.Tracker.Points(frostmaw, 1136, EASTERN_KINGDOMS) > 0 and sameFrostmaw == false)
frostmaw.log[1136], frostmaw.readAt = S.COMPLETE, 302
check("turn-in once done", HasTurnIn(RT.Build(frostmaw, bluff, bluffKey, -1280, 130, {})))

-- An objective stop's label follows the quest log as the count goes up, without planning the route again
local labelState = { log = { [7] = S.INCOMPLETE }, objectives = { [7] = {
    { text = "Kobold Vermin slain: 0/8", type = "monster", done = false } } } }
RT.active, RT.route = true, { { key = "o7:1", kind = "objective", qid = 7, target = 1, label = "Kobold Vermin slain: 0/8" } }
labelState.objectives[7][1].text = "Kobold Vermin slain: 3/8"
RT.RefreshLabels(labelState)
check("label follows count", RT.route[1].label == "Kobold Vermin slain: 3/8", RT.route[1].label)
RT.active, RT.route = false, {}

-- A quest the active route picks up is a planned pickup, and so is one it hands in on taking (a turn-in of a quest
-- not in the log); one in the log it only turns in, one it doesn't have, and a skipped pickup aren't, and nothing is
-- once the route stops
RT.active, RT.skipped = true, {}
RT.route = { { key = "p7", kind = "pickup", qid = 7 }, { key = "t33", kind = "turnin", qid = 33 },
    { key = "p34", kind = "pickup", qid = 34 }, { key = "t35", kind = "turnin", qid = 35 } }
RT.skipped.p34 = true
do
    local logBefore = NS.Player.state.log
    NS.Player.state.log = { [33] = S.COMPLETE }
    check("planned pickup", RT.IsPlannedPickup(7) == true and RT.IsPlannedPickup(33) == false
        and RT.IsPlannedPickup(8) == false and RT.IsPlannedPickup(34) == false and RT.IsPlannedPickup(35) == true)
    NS.Player.state.log = logBefore
end
RT.active = false
check("no route, no pickup", RT.IsPlannedPickup(7) == false)
RT.route, RT.skipped = {}, {}

-- The arrow points at an objective's camp from afar, at its nearest target once one is within 120 yards even
-- outside the camp, and at the nearest target inside the camp
local RV = NS.RouteView
local next = RT.NextOf
local camp = { key = "o99:1", kind = "objective", x = 0, y = 0, radius = 40, label = "Camp",
    points = { 0, 0, 10, 10, 300, 0 } }
local function CampNext(plan)
    if plan == RT then return camp, 3 end
    return next(plan)
end
RT.NextOf = CampNext
RT.active = true
NS.Tracker.focus = nil
local far = RV.Target(st, 1000, 1000, 0)
check("far: camp middle", far.x == 0 and far.y == 0)
local near = RV.Target(st, 380, 0, 0)
check("target close by", near.x == 300 and near.y == 0, near.x .. "," .. near.y)
local inside = RV.Target(st, 12, 12, 0)
check("inside: nearest target", inside.x == 10 and inside.y == 10)
-- Inside the camp, or within 40 yards of one of its targets, the player is in the area (the arrow points down at
-- them); 80 yards from the lone target outside it isn't
check("inside: in the area", inside.here == true and select(2, RV.ArrowText(inside, 5)) == "In the Area")
check("by an outlying target: in the area", RV.Target(st, 330, 0, 0).here == true)
check("near but not there: pointing", RV.Target(st, 380, 0, 0).here == false
    and RV.Target(st, 1000, 1000, 0).here == false)
-- A pickup or turn-in stop always points at its NPC
camp.kind = "pickup"
check("pickup never in the area", RV.Target(st, 12, 12, 0).here == false)
camp.kind = "objective"
RT.NextOf, RT.active = next, false

-- Focusing a quest during a route takes the arrow to its own plan; unfocusing hands it back to the route's next stop
RT.NextOf = CampNext
RT.active = true
st.log[7], st.readAt = S.INCOMPLETE, (st.readAt or 0) + 1
st.objectives[7] = { { text = "Kobold Vermin slain: 0/8", type = "monster", done = false } }
st.entries[7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" }
NS.Tracker.focus = 7
RV.TravelChanged()
local focused = RV.Target(st, -8900, -150, 0)
check("focus takes the arrow", focused.title == "Kobold Vermin slain: 0/8" and focused.stop ~= camp, focused.title)
NS.Tracker.focus = nil
RV.TravelChanged()
local back = RV.Target(st, -8900, -150, 0)
check("route back after unfocus", back.stop == camp)
RT.NextOf, RT.active = next, false
st.log[7], st.objectives[7], st.entries[7] = nil, nil, nil

-- A quest the server hands in without taking it (The Super Egg-O-Matic in Tanaris) gets no pickup. Its Hippogryph
-- Eggs are in Feralas: a Tanaris route leaves it out until an egg is in the bags, then turns it in
local function Keys(key, x, y)
    local out = {}
    for _, s in ipairs(RT.Build(st, NS.Spawns.MapArea(key), key, x, y, { completionist = true })) do out[s.key] = s end
    return out
end
local TANARIS, FERALAS = 162, 122
local machine = NS.Spawns.Unpack(NS.Data.objects[142071][NS.OBJ.SPAWNS][1])
local eggs = NS.Spawns.Unpack(NS.Data.objects[141931][NS.OBJ.SPAWNS][1])
st.level, st.log, st.rewarded = 45, {}, {}
NS.MapPins.Invalidate()
local tanarisStops = Keys(TANARIS, machine[1], machine[2])
check("hand-in: no pickup", tanarisStops.p2741 == nil)
check("hand-in: no turn-in without an egg", tanarisStops.t2741 == nil)
-- Nor does Feralas's route gather an egg for a hand-in in Tanaris
local feralasStops = Keys(FERALAS, eggs[1], eggs[2])
check("hand-in: nothing away from its turn-in", feralasStops["o2741:1"] == nil and feralasStops.t2741 == nil)
-- The Spectral Chalice is handed in inside Blackrock Depths: a miner's Tanaris route doesn't hunt its Gold Bars
st.skills = { [186] = 230 }
NS.MapPins.Invalidate()
check("chalice on offer", NS.MapPins.Classified()[4083] ~= nil)
local chalice = 0
for k in pairs(Keys(TANARIS, machine[1], machine[2])) do
    if k:find("4083") then chalice = chalice + 1 end
end
check("hand-in elsewhere: no item stops", chalice == 0, chalice)
st.skills = nil
NS.MapPins.Invalidate()
-- An egg stop is done once an egg is in the bags; with one, Tanaris's route turns it in at the Egg-O-Matic
ITEM_COUNTS[8564] = 1
check("egg held: stop done", RT.IsDone({ kind = "objective", qid = 2741, target = 1 }, st))
tanarisStops = Keys(TANARIS, machine[1], machine[2])
check("egg held: turn-in", tanarisStops.t2741 and tanarisStops.t2741.place == "Egg-O-Matic"
    and tanarisStops["o2741:1"] == nil)
ITEM_COUNTS[8564] = nil
st.level = 1
NS.MapPins.Invalidate()

-- The arrow's shortcut shows as a button on its right: a warp to Westfall beside the arrow to The People's Militia,
-- clicked to cast it, gone once the quest is unfocused
local WESTFALL
for id, area in pairs(NS.Data.maps) do
    if area[8] == "Westfall" then WESTFALL = id + 1 end
end
local shortcutCasts = 0
NS.Travel.AddShortcuts(function(zoneKey)
    return zoneKey == WESTFALL and { key = "warp22", label = "Warp to Westfall", icon = "warp",
        cast = function() shortcutCasts = shortcutCasts + 1 end } or nil
end)
st.log[12], st.readAt = S.INCOMPLETE, (st.readAt or 0) + 1
NS.Tracker.focus = 12
NS.Fire("QGPS_FOCUS_CHANGED")
NS.RouteView.Tick(nil, 1)
local warpButton = NS.RouteView.shortcutButton
check("warp button shown", warpButton:IsShown())
warpButton:GetScript("OnClick")(warpButton)
check("warp button casts", shortcutCasts == 1)
-- A stop with an item to use takes the place beside the arrow from the warp
do
    local realStopItem, realInBags = NS.RouteView.StopItem, NS.Player.InBags
    NS.RouteView.StopItem = function() return 10689 end
    NS.Player.InBags = function() return 1 end
    NS.RouteView.Tick(nil, 1)
    check("item over warp", not warpButton:IsShown())
    NS.RouteView.StopItem, NS.Player.InBags = realStopItem, realInBags
    NS.RouteView.Tick(nil, 1)
    check("warp back without the item", warpButton:IsShown())
end
NS.Tracker.focus = nil
NS.Fire("QGPS_FOCUS_CHANGED")
NS.RouteView.Tick(nil, 1)
check("warp button gone unfocused", not warpButton:IsShown())
table.remove(NS.Travel.shortcutHooks)
st.log[12] = nil

-- A quest's zone follows the terrain under its next point, not just a map's rectangle: Bungle in the Jungle is a
-- Tanaris quest whose nearest Gorishi from Waterspring Field sit where Tanaris's map overlaps Un'Goro Crater's,
-- and they lead to Un'Goro
local TANARIS_KEY, UNGORO_KEY = 162, 202
local wx2, wy2 = NS.Position.ToWorld(NS.Spawns.MapArea(TANARIS_KEY), 0.604, 0.322)
st.log[4496], st.readAt = S.INCOMPLETE, (st.readAt or 0) + 1
local bungleZone = RT.QuestZone(st, 4496, 1, wx2, wy2)
check("terrain zone wins", bungleZone == UNGORO_KEY, bungleZone)
st.log[4496] = nil

-- A crafted objective: an alchemist on Elixir of Agony with no reagents is sent for the first missing one, and a
-- blacksmith holding the bars for Stone Is Better than Cloth crafts the bracers at an anvil in the Badlands
local function KeyOfZone(zone)
    for id, a in pairs(NS.Data.maps) do
        if a[2] == zone then return id + 1 end
    end
end
local function Crafter(qid, line, skill)
    return { level = 40, race = NS.RACE_BIT.Human, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, events = {},
        log = { [qid] = S.INCOMPLETE }, objectives = { [qid] = { { text = line, type = "item", done = false } } },
        entries = {}, skills = skill, rep = {}, dailyDone = {} }
end
-- both crafters have seen their professions' recipes
local function SpellOf(item) return NS.Data.items[item][NS.ITEM.CRAFT][5] end
local recipesBefore = NS.charDB.recipes
NS.charDB.recipes = { [171] = { [SpellOf(3388)] = true }, [164] = { [SpellOf(2868)] = true } }
local hillsKey = KeyOfZone(267)
local hwx, hwy = NS.Position.ToWorld(NS.Spawns.MapArea(hillsKey), 0.5, 0.5)
local alchemistSt = Crafter(515, "Strong Troll's Blood Elixir: 0/1", { [171] = 150 })
local fetch
for _, s in ipairs(RT.Build(alchemistSt, NS.Spawns.MapArea(hillsKey), hillsKey, hwx, hwy, {})) do
    fetch = fetch or (s.kind == "key" and s.qid == 515 and s)
end
check("craft sends for a reagent", fetch and (fetch.label:find("^Get ") or fetch.label:find("^Buy "))
    and (fetch.place or fetch.note) ~= nil, fetch and fetch.label)
local badKey = KeyOfZone(3)
local bwx, bwy = NS.Position.ToWorld(NS.Spawns.MapArea(badKey), 0.5, 0.5)
local smithSt = Crafter(716, "Patterned Bronze Bracers: 0/1", { [164] = 125 })
ITEM_COUNTS[2841], ITEM_COUNTS[3478] = 5, 2
local craftStop
for _, s in ipairs(RT.Build(smithSt, NS.Spawns.MapArea(badKey), badKey, bwx, bwy, {})) do
    craftStop = craftStop or (s.kind == "objective" and s.qid == 716 and s)
end
check("craft at an anvil", craftStop and craftStop.label == "Craft Patterned Bronze Bracers"
    and craftStop.note == "With Blacksmithing", craftStop and (craftStop.label .. " / " .. tostring(craftStop.note)))
-- the arrow offers the profession beside it, as it does a warp
check("craft stop opens blacksmithing", craftStop and craftStop.craftSpell == "Blacksmithing",
    craftStop and craftStop.craftSpell)
-- that button is a secure spell button, changed only out of combat
do
local realLockdown = InCombatLockdown
local arrowFrame = NS.RouteView.arrow
arrowFrame.GetRight = function() return 500 end
arrowFrame.GetCenter = function() return 480, 300 end
GetSpellInfo = GetSpellInfo or function(name) return name, nil, "Interface\\Icons\\Trade_BlackSmithing" end
NS.RouteView.ShowCraft("Blacksmithing")
local craftButton = NS.RouteView.craftButton
local shownWith = craftButton and craftButton:IsShown() and craftButton:GetAttribute("spell")
InCombatLockdown = function() return true end
NS.RouteView.ShowCraft(nil)
local keptInCombat = craftButton and craftButton:IsShown()
InCombatLockdown = function() return false end
NS.RouteView.ShowCraft(nil)
InCombatLockdown = realLockdown
check("profession button", shownWith == "Blacksmithing" and keptInCombat and not craftButton:IsShown(), shownWith)
end
ITEM_COUNTS[2841], ITEM_COUNTS[3478] = nil, nil
NS.charDB.recipes = recipesBefore

-- A turn-in at a creature no one spawns that an item summons: Children's Week is turned in to the Human Orphan,
-- whom the whistle the quest hands over calls, so with the whistle held the turn-in is where the player stands
local childSt = Crafter(1468, "", {})
childSt.log[1468], childSt.objectives[1468] = S.COMPLETE, {}
ITEM_COUNTS[18598] = 1
local orphanStop
for _, s in ipairs(RT.Build(childSt, elwynn, KEY, wx, wy, {})) do
    orphanStop = orphanStop or (s.kind == "turnin" and s.qid == 1468 and s)
end
check("turn in by the whistle", orphanStop and orphanStop.note == "Use Human Orphan Whistle"
    and orphanStop.x == wx and orphanStop.y == wy, orphanStop and orphanStop.note)
ITEM_COUNTS[18598] = nil

-- The Venomhide Hatchling, whom no one spawns, takes the Un'Goro dailies wherever its owner calls it up; a server
-- module's spot for it (at Marshal's Refuge) doesn't send a player in Tanaris back to Un'Goro Crater
do
    local position, mapId = GetPlayerMapPosition, GetCurrentMapAreaID
    local function StandIn(key, zx, zy)
        function GetPlayerMapPosition() return zx, zy end
        function GetCurrentMapAreaID() return key end
        NS.Position.Player()
        return NS.Position.ToWorld(NS.Spawns.MapArea(key), zx, zy)
    end
    local tanarisKey = KeyOfZone(440)
    local tx, ty = StandIn(tanarisKey, 0.404, 0.646)
    NS.Spawns.Add("n", 34320, "Venomhide Hatchling", 1, { -6117, -1146 })
    local hatchSt = Crafter(13905, "", {})
    hatchSt.log[13905], hatchSt.objectives[13905], hatchSt.readAt = S.COMPLETE, {}, 900
    ITEM_COUNTS[46362] = 1
    -- the hatchling's egg works in Un'Goro Crater, Tanaris and Silithus only (its spell's area group)
    local zones = NS.Data.items[46362][NS.ITEM.USE_ZONES]
    check("hatchling zones", zones and table.concat(zones, ",") == "440,490,1377", zones and table.concat(zones, ","))
    local key = RT.QuestZone(hatchSt, 13905, 1, tx, ty)
    check("hatchling turn-in in the player's zone", key == tanarisKey, key)
    local turnIn
    for _, s in ipairs(RT.Build(hatchSt, NS.Spawns.MapArea(tanarisKey), tanarisKey, tx, ty, {})) do
        turnIn = turnIn or (s.kind == "turnin" and s.qid == 13905 and s)
    end
    check("hatchling turn-in where the player stands", turnIn and turnIn.x == tx and turnIn.y == ty
        and turnIn.note == "Use Venomhide Hatchling", turnIn and turnIn.note)
    -- in a zone the egg works in, the arrow says to use it where you stand rather than leading anywhere
    check("hatchling used here", turnIn and turnIn.useHere == true)
    -- the button beside the arrow uses the hatchling's egg, then opens a profession again for a craft stop
    check("hatchling item on the stop", turnIn and turnIn.useItem == 46362, turnIn and turnIn.useItem)
    NS.RouteView.ShowCraft(nil, 46362)
    local b = NS.RouteView.craftButton
    check("arrow button uses the item", b:IsShown() and b:GetAttribute("type") == "item"
        and b:GetAttribute("item") == "item:46362", b:GetAttribute("type"))
    NS.RouteView.ShowCraft("Blacksmithing")
    check("arrow button opens a profession again", b:GetAttribute("type") == "spell"
        and b:GetAttribute("spell") == "Blacksmithing" and b:GetAttribute("item") == nil)
    NS.RouteView.ShowCraft(nil)
    -- in Thousand Needles, where the egg doesn't work, the turn-in is at the hatchling's spot in Un'Goro Crater
    local nx, ny = StandIn(KeyOfZone(400), 0.5, 0.5)
    check("hatchling spot outside its zones", RT.QuestZone(hatchSt, 13905, 1, nx, ny) == KeyOfZone(490),
        RT.QuestZone(hatchSt, 13905, 1, nx, ny))
    -- and Thousand Needles' own route has no stop for it where the player stands (it showed "0 yd" in Hillsbrad)
    local needlesKey = KeyOfZone(400)
    local strayStop
    for _, s in ipairs(RT.Build(hatchSt, NS.Spawns.MapArea(needlesKey), needlesKey, nx, ny, {})) do
        strayStop = strayStop or (s.qid == 13905 and s.x == nx and s.y == ny and s)
    end
    check("no hatchling stop where its egg doesn't work", not strayStop, strayStop and strayStop.label)
    -- without the hatchling in the bags, its spot is all there is to go by
    tx, ty = StandIn(tanarisKey, 0.404, 0.646)
    ITEM_COUNTS[46362] = nil
    hatchSt.readAt = 901
    check("hatchling spot without the item", RT.QuestZone(hatchSt, 13905, 1, tx, ty) ~= tanarisKey)
    GetPlayerMapPosition, GetCurrentMapAreaID = position, mapId
    NS.Position.Player()
end

-- Aquementas' totem is made by using the Book of Aquor, which comes only in the Eridan's Supplies the quest hands
-- over: holding the supplies, the route opens them where the player stands; with the book, Tanaris's route uses it at
-- the Circle of Aquementas
local ungoroKey = KeyOfZone(490)
local uwx, uwy = NS.Position.ToWorld(NS.Spawns.MapArea(ungoroKey), 0.5, 0.5)
local aquaSt = Crafter(4005, "Silver Totem of Aquementas: 0/1", {})
ITEM_COUNTS[11617] = 1
local openStop
for _, s in ipairs(RT.Build(aquaSt, NS.Spawns.MapArea(ungoroKey), ungoroKey, uwx, uwy, {})) do
    openStop = openStop or (s.qid == 4005 and s.kind == "key" and s)
end
check("open the supplies", openStop and openStop.label == "Open Eridan's Supplies" and openStop.x == uwx,
    openStop and openStop.label)
-- the item button offers the supplies to open
check("supplies on the button", NS.Tracker.SourceItem(aquaSt, 4005) == 11617, NS.Tracker.SourceItem(aquaSt, 4005))
ITEM_COUNTS[11617], ITEM_COUNTS[11169] = nil, 1
aquaSt.readAt = (aquaSt.readAt or 0) + 1
local tanarisKey = KeyOfZone(440)
local twx, twy = NS.Position.ToWorld(NS.Spawns.MapArea(tanarisKey), 0.5, 0.5)
local circleStop
for _, s in ipairs(RT.Build(aquaSt, NS.Spawns.MapArea(tanarisKey), tanarisKey, twx, twy, {})) do
    circleStop = circleStop or (s.qid == 4005 and s.kind == "objective" and s)
end
check("use the book at the circle", circleStop and circleStop.label == "Use Book of Aquor",
    circleStop and circleStop.label)
-- The Madness Within's quest area AzerothCore files on Eastern Kingdoms (Dire Maul's inside coordinates, which fall
-- in Alterac) is left out, so from Northrend the quest leads to Dire Maul in Feralas
local madSt = Crafter(7461, "Immol'thar slain: 0/1", {})
local madKey, _, _, _, madMap = RT.QuestZone(madSt, 7461, 571, 5800, 600)
check("dungeon quest not in Alterac", madMap == 1 and NS.Spawns.MapArea(madKey)[2] == 357,
    madKey and NS.Spawns.MapArea(madKey)[8])
-- Finished, it's turned in to the Shen'dralar Ancient, found only inside Dire Maul: its stop is the wing's door
madSt.log[7461], madSt.objectives[7461] = S.COMPLETE, {}
local doneKey, _, dtx, dty = RT.QuestZone(madSt, 7461, 571, 5800, 600)
local enterStop
for _, s in ipairs(RT.Build(madSt, NS.Spawns.MapArea(doneKey), doneKey, dtx, dty, {}, 7461)) do
    enterStop = enterStop or (s.kind == "turnin" and s.qid == 7461 and s)
end
check("turn-in inside a dungeon", enterStop and enterStop.label == "Enter Dire Maul - West"
    and enterStop.wing ~= nil and enterStop.note == "Inside: Turn In The Madness Within", enterStop and enterStop.label)
-- A quest turned in aboard Orgrim's Hammer, the gunship over Icecrown, has its stop at the ship: "Board", not "Enter"
local shipSt = Crafter(13238, "", {})
shipSt.log[13238], shipSt.objectives[13238] = S.COMPLETE, {}
local icecrownKey = KeyOfZone(210)
local iwx, iwy = NS.Position.ToWorld(NS.Spawns.MapArea(icecrownKey), 0.5, 0.5)
local boardStop
for _, s in ipairs(RT.Build(shipSt, NS.Spawns.MapArea(icecrownKey), icecrownKey, iwx, iwy, {}, 13238)) do
    boardStop = boardStop or (s.kind == "turnin" and s.qid == 13238 and s)
end
check("board the gunship", boardStop and boardStop.label == "Board Orgrim's Hammer"
    and boardStop.note == "Aboard: Turn In Good For Something?", boardStop and boardStop.label)
-- More Armor Scraps is turned in inside Alterac Valley: its scraps say to queue, and come only from the creatures
-- there, not Warmaster Laggrond standing outside in Alterac Mountains
local scraps = NS.Objectives.Targets(6781)[1]
local outsideOnly = false
for _, s in ipairs(scraps.sources) do
    outsideOnly = outsideOnly or s[2] == 13840
end
check("battleground queue note", scraps.hint == "Queue for Alterac Valley" and #scraps.sources > 0 and not outsideOnly,
    scraps.hint)
check("battleground turn-in", NS.Objectives.QuestBattleground(6781) == "Alterac Valley"
    and NS.Objectives.QuestBattleground(7461) == nil)
-- once opened, the button offers the book instead
check("book on the button", NS.Tracker.SourceItem(aquaSt, 4005) == 11169, NS.Tracker.SourceItem(aquaSt, 4005))
ITEM_COUNTS[11169] = nil

-- Focusing a quest on another continent during a zone route in Ashenvale takes the arrow: its stops are planned and
-- the arrow leads to the boat across, from Theramore to Menethil Harbor (it hid, then gave way to the route)
function GetPlayerMapPosition() return 0.598, 0.625 end
function GetCurrentMapAreaID() return 44 end
function GetCurrentMapZone() return 1 end
st.level, st.race, st.class = 80, NS.RACE_BIT.BloodElf, NS.CLASS_BIT.DEATHKNIGHT
st.rewarded, st.log = {}, { [105] = S.INCOMPLETE }
st.objectives = { [105] = { { text = "Andorhal: 0/1", type = "item", done = false } } }
st.entries = { [105] = { index = 1, title = "Alas, Andorhal", level = 58, header = "Western Plaguelands" } }
st.order, st.readAt = { 105 }, 1001
NS.MapPins.Invalidate()
local ax, ay, amap, akey = NS.Position.Player()
NS.db.route.completionist = true
RT.Start()
local routeTarget = NS.RouteView.Target(st, ax, ay, amap, akey)
local routeTitle = routeTarget and routeTarget.title
NS.Tracker.SetFocus(105)
NS.RouteView.TravelChanged()
-- the focused plan now draws on the shown map, which asks for the map's name
function GetMapInfo() return nil end
do
    local kept = NS.RouteView.Target(st, ax, ay, amap, akey)
    check("focus elsewhere takes the arrow", routeTitle ~= nil and kept ~= nil
        and kept.title == "Take the Boat to Menethil Harbor" and not kept.done, kept and kept.title)
end
-- Starting a route clears a focus left from before, so the route has the arrow, map line and minimap dots
RT.Stop()
RT.Start()
check("route start clears focus", NS.Tracker.focus == nil and NS.RouteView.ShownPlan() == RT)
RT.Stop()

-- Baron Aquanis, not taken yet, starts from an item only Baron Aquanis drops, inside Blackfathom Deeps: focused from
-- Zoram'gar Outpost, the arrow leads to the dungeon's entrance, and a route's loot stop is that entrance too
local ASHENVALE
for id, a in pairs(NS.Data.maps) do
    if a[2] == 331 then ASHENVALE = id + 1 end
end
function GetPlayerMapPosition() return 0.115, 0.34 end
function GetCurrentMapAreaID() return ASHENVALE end
function GetCurrentMapZone() return 1 end
st.level, st.race, st.class = 30, NS.RACE_BIT.Orc, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.entries, st.readAt = {}, {}, {}, {}, 2001
NS.MapPins.Invalidate()
-- The Fathom Stone opens only for a player who needs its Fathom Core (Amongst the Ruins), and opening it calls up
-- the Baron: so Baron Aquanis waits for Amongst the Ruins in the log, and can't be started once that's turned in
local A, R = NS.Availability, NS.Availability.REASON
check("start window from the data", NS.Data.quests[6922][NS.Q.START_DURING][1] == 6921)
local _, waitReason = A.CanTake(st, 6922)
check("needs the other quest first", waitReason == R.START_DURING, waitReason)
-- Zone Quests lists it as upcoming, after Amongst the Ruins, while that can still be taken
local ZQ = NS.ZoneQuests
check("upcoming after its gate", ZQ.GroupOf(st, 6922) == "upcoming"
    and ZQ.Note(st, 6922, "upcoming") == "After Amongst the Ruins", ZQ.Note(st, 6922, "upcoming"))
st.rewarded[6921] = true
local _, goneReason = A.CanTake(st, 6922)
check("gone once it's turned in", goneReason == R.START_GONE and ZQ.GroupOf(st, 6922) == "unavailable", goneReason)
st.rewarded[6921] = nil
st.log[6921] = S.INCOMPLETE
check("open while it's in the log", A.CanTake(st, 6922))
NS.Tracker.SetFocus(6922)
NS.RouteView.TravelChanged()
local bx, by, bmap, bkey = NS.Position.Player()
local baron = NS.RouteView.Target(st, bx, by, bmap, bkey)
check("item from a dungeon: its entrance", baron and baron.title == "Enter Blackfathom Deeps"
    and baron.place == "Baron Aquanis", baron and baron.title)
local lootStops = {}
RT.LootStartStop(lootStops, 6922, NS.Data.quests[6922], NS.Spawns.MapArea(ASHENVALE), {}, bx, by, nil)
-- Baron Aquanis comes when the Fathom Stone is used (its script summons him), so the stop says so
local GLOBE = "Use Fathom Stone, Then Loot Strange Water Globe"
check("loot stop at the entrance", lootStops[1] and lootStops[1].inside == "Blackfathom Deeps"
    and lootStops[1].note == "Inside: " .. GLOBE, lootStops[1] and lootStops[1].note)
-- Not in the log, the focused quest gets a card on the tracker: where the arrow leads first, and how it starts
local focusCard = NS.TrackerFrame.Cards()[1]
check("focus card", focusCard and focusCard.title == "Baron Aquanis"
    and focusCard.where == "Enter Blackfathom Deeps  ·  Baron Aquanis"
    and focusCard.later == "Starts from Strange Water Globe", focusCard and focusCard.where)
local cardMenu = focusCard and focusCard.menu()
check("focus card menu", cardMenu and cardMenu[1].text == "Stop Focusing" and cardMenu[2].text == "Show on Map")
-- Inside Blackfathom Deeps, InstanceGPS is told where the item drops (Baron Aquanis's spawn), and the card says what
-- to do in there rather than the way in
local BFD = 48
local startEntry
for _, e in ipairs(NS.Objectives.InInstance(st, BFD)) do
    if e.id == "6922:start" then startEntry = e end
end
check("start inside for InstanceGPS", startEntry and startEntry.kind == "pickup"
    and startEntry.text == GLOBE and #startEntry.points >= 2
    and #startEntry.heights == #startEntry.points / 2, startEntry and startEntry.text)
-- (with no plan for the focus, as after a /reload in there: QuestGPS has no position inside)
local realInInstance, realInfo, realFocusedPlan = IsInInstance, GetInstanceInfo, NS.RouteView.FocusedPlan
function IsInInstance() return 1, "party" end
function GetInstanceInfo() return "Blackfathom Deeps", "party" end
NS.RouteView.FocusedPlan = function() return nil end
check("focus card inside", NS.TrackerFrame.Cards()[1].where == "Inside: " .. GLOBE .. "  ·  Baron Aquanis",
    NS.TrackerFrame.Cards()[1].where)
-- In another dungeon it says nothing of Blackfathom Deeps
function GetInstanceInfo() return "Deadmines", "party" end
check("focus card elsewhere", NS.TrackerFrame.Cards()[1].where == "No Way There Found Yet",
    NS.TrackerFrame.Cards()[1].where)
IsInInstance, GetInstanceInfo, NS.RouteView.FocusedPlan = realInInstance, realInfo, realFocusedPlan
-- Not focused, it isn't on InstanceGPS's list
NS.Tracker.focus = nil
local unfocused = true
for _, e in ipairs(NS.Objectives.InInstance(st, BFD)) do
    unfocused = unfocused and e.qid ~= 6922
end
check("no start inside unfocused", unfocused)
NS.Tracker.focus = 6922
-- Taken, it's in the log with an entry of its own, and the card goes; unfocused, so does any card
st.log[6922], st.readAt = S.INCOMPLETE, 2002
check("no card once taken", NS.TrackerFrame.Cards()[1] == nil)
st.log[6922], st.readAt = nil, 2003
cardMenu[1].action()
check("no card unfocused", NS.Tracker.focus == nil and NS.TrackerFrame.Cards()[1] == nil)

-- With neither taken, a Completionist route through Ashenvale picks up Amongst the Ruins and plans Baron Aquanis
-- after that pickup, its globe got at Blackfathom Deeps' entrance
st.log, st.rewarded, st.readAt = {}, {}, 2004
NS.MapPins.Invalidate()
local ashStops = RT.Build(st, NS.Spawns.MapArea(ASHENVALE), ASHENVALE, bx, by, { completionist = true })
local ruins, globe
for _, s in ipairs(ashStops) do
    if s.key == "p6921" then ruins = s end
    if s.key == "p6922" then globe = s end
end
local afterRuins = false
for _, k in ipairs(globe and globe.after or {}) do
    afterRuins = afterRuins or k == "p6921"
end
check("gated quest after its gate", ruins ~= nil and globe ~= nil and afterRuins and globe.inside == "Blackfathom Deeps",
    tostring(ruins) .. " " .. tostring(globe))

-- In Timbermaw Hold's tunnel, north of Felwood's map, the zone map gives 0, 0 but Kalimdor's map has the player:
-- the position comes from there, the zone stays Felwood, and the continent is read again only after a second; in an
-- instance with no map there's still no position
local FELWOOD, KALIMDOR_KEY
for id, a in pairs(NS.Data.maps) do
    if a[2] == 361 then FELWOOD = id + 1 end
    if a[1] == 1 and a[2] == 0 then KALIMDOR_KEY = id + 1 end
end
local tunnelX, tunnelY = 6950, -2250
local kcx, kcy = NS.Spawns.ToZone(NS.Spawns.MapArea(KALIMDOR_KEY), tunnelX, tunnelY)
local shownMap, zooms, now = FELWOOD, 0, 100
WorldMapFrame:Hide()
function GetCurrentMapAreaID() return shownMap end
function GetCurrentMapZone() return shownMap == FELWOOD and 3 or 0 end
function GetCurrentMapContinent() return 1 end
function GetCurrentMapDungeonLevel() return 0 end
function SetMapZoom() shownMap, zooms = KALIMDOR_KEY, zooms + 1 end
function SetMapToCurrentZone() shownMap = FELWOOD end
function GetPlayerMapPosition() if shownMap == FELWOOD then return 0, 0 end return kcx, kcy end
function GetTime() return now end
local tx, ty, tmap, tkey = NS.Position.Player()
check("tunnel position from the continent", tx and math.abs(tx - tunnelX) < 1 and math.abs(ty - tunnelY) < 1
    and tmap == 1 and tkey == FELWOOD and shownMap == FELWOOD, tx and (tx .. ", " .. ty) or "none")
now = now + 0.5
NS.Position.Player()
check("continent read once a second", zooms == 1, zooms)
now = now + 1
NS.Position.Player()
check("read again after a second", zooms == 2, zooms)
local realInInstance = IsInInstance
function IsInInstance() return 1, "party" end
now = now + 2
check("none in an instance", NS.Position.Player() == nil)
IsInInstance = realInInstance
function GetTime() return 0 end

-- A kill that only moves an objective's count (several quest log updates come with each) works out neither the
-- markers nor the route again: both take a noticeable moment. One that finishes an objective does.
NS.Position.Player = realPlayer or NS.Position.Player
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.readAt = {}, 3001
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 2/8", type = "monster", done = false } } }
st.entries = { [7] = { index = 1, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" } }
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
NS.Fire("QGPS_STATE_CHANGED")
RT.Start(KEY)
local classifies, builds = 0, 0
local realClassify, realBuild = NS.Markers.Classify, RT.Build
NS.Markers.Classify = function(...) classifies = classifies + 1 return realClassify(...) end
RT.Build = function(...) builds = builds + 1 return realBuild(...) end
local function Kill(text, done)
    st.objectives[7][1].text, st.objectives[7][1].done = text, done
    st.readAt = st.readAt + 1
    NS.Fire("QGPS_STATE_CHANGED")
    NS.Fire("QGPS_STATE_CHANGED")
    NS.MapPins.Classified()
    -- the route's plan runs from its timer, only when something armed it
    if RT.timer:IsShown() then
        RT.timer:GetScript("OnUpdate")(RT.timer, 1)
    end
end
RT.timer:Hide()
Kill("Kobold Vermin slain: 3/8", false)
check("count change: nothing reworked", classifies == 0 and builds == 0, classifies .. " " .. builds)
Kill("Kobold Vermin slain: 8/8", true)
-- ...and an objective done plans the route again once, without classifying every quest again (what's offered
-- doesn't depend on it)
check("objective done: reworked once", classifies == 0 and builds == 1, classifies .. " " .. builds)
NS.Markers.Classify, RT.Build = realClassify, realBuild
RT.Stop()

-- Uniform Supplies' Mooncloth, made at a moonwell: a tailor without the pattern (sold in Everlook, not Felwood) gets
-- no stop at a Felwood moonwell; once the recipe is known the moonwell is a stop
local felwoodKey
for id, area in pairs(NS.Data.maps) do felwoodKey = area[2] == 361 and id + 1 or felwoodKey end
local felwood = NS.Spawns.MapArea(felwoodKey)
local tailor = { level = 60, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
    log = { [8782] = S.INCOMPLETE }, skills = { [197] = 300 }, rep = {}, events = {}, dailyDone = {},
    objectives = { [8782] = { { text = "Mooncloth: 0/2", type = "item", done = false } } } }
local function MoonwellStop()
    local found = false
    for _, s in ipairs(RT.Build(tailor, felwood, felwoodKey, 5000, -800, { completionist = true })) do
        found = found or (s.qid == 8782 and s.label == "Craft Mooncloth")
    end
    return found
end
-- An objective of a quest not taken yet says how many and what for, and counts what's held as it's looted: Wolves
-- Across the Border's wolf pelts, planned two steps down Elwynn's chain
do
local pelts = byKey["o33:1"]
local t = NS.Objectives.Targets(33)[1]
check("planned objective says what for", pelts and pelts.label == ("%s: 0/%d"):format(t.name, t.count)
    and pelts.note == "For Wolves Across the Border", pelts and (pelts.label .. " / " .. tostring(pelts.note)))
ITEM_COUNTS[t.item] = 2
RT.RefreshLabels(st, { route = { pelts } })
ITEM_COUNTS[t.item] = nil
check("planned objective counts up", pelts and pelts.label == ("%s: 2/%d"):format(t.name, t.count),
    pelts and pelts.label)
-- ...and while the route has it, its targets get markers like a quest in the log
local function Marked()
    local found = false
    for _, pin in ipairs(NS.Objectives.Collect(st, elwynn, KEY, st.events)) do
        found = found or pin.qid == 33
    end
    return found
end
local unrouted = Marked()
local wasActive, wasRoute = RT.active, RT.route
RT.active, RT.route = true, { pelts }
local routed = Marked()
-- With its pickup still on the route, its drops only come once it's taken: no markers yet
RT.route = { { key = "p33", kind = "pickup", qid = 33 }, pelts }
check("not marked before its pickup", not Marked())
RT.active, RT.route = wasActive, wasRoute
check("planned objective marked", not unrouted and routed)
end

local savedRecipes = NS.charDB.recipes
NS.charDB.recipes = { [197] = {} }
check("no moonwell stop without the pattern", not MoonwellStop())
NS.charDB.recipes = { [197] = { [18560] = true } }
check("moonwell stop with the recipe", MoonwellStop())
-- In Everlook, without the pattern, the stop is buying it from the vendor who sells it, named: "At Qia"
do
    NS.charDB.recipes = { [197] = {} }
    local wsKey
    for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
    local buy
    for _, s in ipairs(RT.Build(tailor, NS.Spawns.MapArea(wsKey), wsKey, 6734, -4598, {})) do
        buy = buy or (s.kind == "key" and s.qid == 8782 and s)
    end
    check("buy the pattern from qia", buy and buy.label == "Buy Pattern: Mooncloth" and buy.place == "Qia",
        buy and (buy.label .. " / " .. tostring(buy.place)))
end
NS.charDB.recipes = savedRecipes

-- As the player walks, an objective's camp is picked again from where they are, from the points it was built with:
-- near the west camp it's the west one, near the east camp the east one; never while travel leads, nor for a stop
-- without a count to camp for (one by a door)
do
    local pts = { 0, 0, 10, 0, 0, 10, 2000, 0, 2010, 0, 2000, 10 }
    local s = { key = "o1:1", kind = "objective", qid = 1, x = 2005, y = 0, points = pts, campNeed = 3 }
    local plan = { quest = 1, skipped = {}, area = { 99, 12 }, route = { s } }
    check("camp near the player", RT.Recamp(plan, 50, 0, 99) and s.x < 100, s.x)
    check("camp kept near it", not RT.Recamp(plan, 60, 0, 99) and s.x < 100, s.x)
    check("camp moves with the player", RT.Recamp(plan, 1950, 0, 99) and s.x > 1900, s.x)
    plan.leadKey = "fly1-2"
    check("not while travel leads", not RT.Recamp(plan, 50, 0, 99) and s.x > 1900)
    plan.leadKey, s.campNeed = nil, nil
    check("not without a count", not RT.Recamp(plan, 50, 0, 99) and s.x > 1900)
end

-- A planned order is kept while the stops left were all in it, and dropped once a turn-in's objectives are done
-- ahead of their turn
do
    local KeptOrder = RT.internal.KeptOrder
    local a, o, b, t = { key = "a" }, { key = "o1:1" }, { key = "b" }, { key = "t1", after = { "o1:1" } }
    local plan = { route = { a, o, b, t } }
    -- a stop done that nothing waits on leaves the rest in order
    local kept = KeptOrder(plan, { b, t, o })
    check("order kept", kept and kept[1] == o and kept[2] == b and kept[3] == t)
    -- the objective done in its turn leaves the turn-in where it was
    plan.route = { o, b, t }
    kept = KeptOrder(plan, { b, t })
    check("done in turn, kept", kept and kept[1] == b and kept[2] == t)
    -- done early, before the stop ahead of it, it frees the turn-in to come sooner
    plan.route = { a, o, b, t }
    check("freed turn-in orders anew", KeptOrder(plan, { a, b, t }) == nil)
end

-- The Super Egg-O-Matic (2741) is handed in straight away at a machine in Gadgetzan, for a Hippogryph Egg from nests
-- in Thousand Needles. Focused in Gadgetzan without an egg it leads to the eggs (it planned nothing there and said
-- No Way There Found Yet); with one in the bags, to the machine. (Its own function: the file is at Lua's local limit.)
(function()
    local tanaris
    for id, a in pairs(NS.Data.maps) do tanaris = a[2] == 440 and id + 1 or tanaris end
    local area = NS.Spawns.MapArea(tanaris)
    local zx, zy = NS.Spawns.ToZone(area, -7150, -3780)
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt }
    function GetCurrentMapAreaID() return tanaris end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt = 80, (st.readAt or 0) + 1
    RT.Stop()
    NS.Tracker.SetFocus(2741)
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local toEgg = false
    for _, s in ipairs(plan and plan.route or {}) do
        toEgg = toEgg or (s.kind == "objective" and s.label == "Hippogryph Egg")
    end
    ITEM_COUNTS[8564] = 1
    st.readAt = st.readAt + 1
    NS.RouteView.TravelChanged()
    local t = NS.RouteView.Target(st, x, y, map, key)
    local last = plan and plan.route[#plan.route]
    check("egg-o-matic: eggs, then the machine", toEgg and t and last and last.kind == "turnin"
        and plan.mapKey == tanaris, t and t.title)
    ITEM_COUNTS[8564] = nil
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt = unpack(saved)
end)()

-- Show Your Work (3639) for a level 80 engineer whose Engineering window QuestGPS hasn't seen yet: Big Iron Bomb is a
-- trainer's recipe, so it counts as known and the plan crafts it at an anvil (it planned nothing, and the arrow
-- pointed at the nearest anvil under the quest's title)
;(function()
    local tanaris
    for id, a in pairs(NS.Data.maps) do tanaris = a[2] == 440 and id + 1 or tanaris end
    local zx, zy = NS.Spawns.ToZone(NS.Spawns.MapArea(tanaris), -7150, -3780)
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.skills,
        st.log, st.objectives, NS.charDB.recipes }
    function GetCurrentMapAreaID() return tanaris end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.skills, NS.charDB.recipes = 80, (st.readAt or 0) + 1, { [202] = 300 }, {}
    st.log = { [3639] = S.INCOMPLETE }
    st.objectives = { [3639] = {
        { text = "Big Iron Bomb: 0/20", type = "item", done = false },
        { text = "Solid Dynamite: 0/20", type = "item", done = false },
        { text = "Explosive Sheep: 0/5", type = "item", done = false },
    } }
    RT.Stop()
    NS.Tracker.SetFocus(3639)
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local crafts = false
    for _, s in ipairs(plan and plan.route or {}) do
        crafts = crafts or s.label == "Craft Big Iron Bomb"
    end
    check("trainer recipe crafted unseen", crafts, plan and #plan.route)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.skills, st.log,
        st.objectives, NS.charDB.recipes = unpack(saved)
end)()

-- Disharmony of Flame (3906) from Blackchar Cave in Searing Gorge: Overmaster Pyron is down by the Blackrock Depths
-- door inside Blackrock Mountain, Burning Steppes' ground though under Searing Gorge's map, so the way leads through
-- the mountain to him (his floor was ground no one walks to, filed under Searing Gorge, and the arrow led "Path Down"
-- into the cave above him)
;(function()
    local gorge
    for id, a in pairs(NS.Data.maps) do gorge = a[2] == 51 and id + 1 or gorge end
    local zx, zy = NS.Spawns.ToZone(NS.Spawns.MapArea(gorge), -7282.6, -793.7)
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives }
    function GetCurrentMapAreaID() return gorge end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt = 80, (st.readAt or 0) + 1
    st.log = { [3906] = S.INCOMPLETE }
    st.objectives = { [3906] = { { text = "Overmaster Pyron slain: 0/1", type = "monster", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(3906)
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    local t = NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local first = plan and plan.route[1]
    local _, _, cut = NS.Regions.Describe(0, -7231, -881, 46)
    check("pyron through the mountain", first and first.label == "To Burning Steppes"
        and first.place == "Through Blackrock Mountain" and t and t.title == "To Burning Steppes" and cut == false,
        first and first.label)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log, st.objectives =
        unpack(saved)
end)()

-- Reclaimed Treasures (2342) from Stonesplinter Valley: the Garrett Family Chest stands 15 yards off the navmesh in
-- Uldaman's outer cave, Badlands' ground under Loch Modan's hills, so the way leads into Badlands and in through the
-- cave's mouth (filed under Loch Modan by its own square alone, the arrow pointed 55 yards into the hill above it)
;(function()
    local loch
    for id, a in pairs(NS.Data.maps) do loch = a[2] == 38 and id + 1 or loch end
    local zx, zy = NS.Spawns.ToZone(NS.Spawns.MapArea(loch), -6198, -2875)
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.race }
    function GetCurrentMapAreaID() return loch end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.race = 43, (st.readAt or 0) + 1, NS.RACE_BIT.Scourge
    st.log = { [2342] = S.INCOMPLETE }
    st.objectives = { [2342] = { { text = "Garrett Family Treasure: 0/1", type = "item", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(2342)
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    local t = NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local first = plan and plan.route[1]
    check("garrett chest through uldaman's mouth", first and first.label == "To Badlands" and t
        and t.title == "To Badlands", first and first.label)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log, st.objectives,
        st.race = unpack(saved)
end)()

-- Kodo Roundup (5561): with no Tamed Kodo following, the step is at the wild kodos with the Kombobulator's note; with
-- one following (the Kombobulator aura on the player), it moves beside Smeed Scrabblescrew to talk to the kodo there,
-- and travel goes on foot (the arrow went on leading to the kodos 430 yards off)
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local zx, zy = 0.5, 0.5
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, GetSpellInfo, st.level, st.readAt,
        st.log, st.objectives }
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    function GetSpellInfo(id) return id == 18172 and "Kodo Kombobulator" or nil end
    st.level, st.readAt = 80, (st.readAt or 0) + 1
    st.log = { [5561] = S.INCOMPLETE }
    st.objectives = { [5561] = { { text = "Kodos Tamed: 0/5", type = "monster", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(5561)
    NS.Tracker.InvalidatePoints()
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local wild
    for _, s in ipairs(plan and plan.route or {}) do wild = wild or (s.kind == "objective" and s) end
    local tame = wild and wild.note == "Use Kodo Kombobulator on an Aged, Dying or Ancient Kodo"
    -- (a harmful aura in game, which UnitAura finds only when asked for harmful ones)
    PLAYER_AURAS["Kodo Kombobulator"] = "HARMFUL"
    NS.Fire("UNIT_AURA", "player")
    NS.RouteView.TravelChanged()
    NS.RouteView.Target(st, x, y, map, key)
    plan = NS.RouteView.FocusedPlan()
    local led
    for _, s in ipairs(plan and plan.route or {}) do led = led or (s.kind == "objective" and s) end
    local smeed = NS.Spawns.Unpack(NS.Data.npcs[11596][NS.NPC.SPAWNS][1])
    local beside = led and math.abs(led.x - smeed[1]) < 1 and math.abs(led.y - smeed[2]) < 1
    check("kodo led to smeed", tame and beside and led.note == "Talk to the Tamed Kodo Beside Smeed"
        and NS.Objectives.Escorting(st), ("%s %s %s %s"):format(tostring(tame), tostring(beside),
        tostring(NS.Objectives.Escorting(st)), tostring(wild and wild.note)))
    PLAYER_AURAS["Kodo Kombobulator"] = nil
    NS.Fire("UNIT_AURA", "player")
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, GetSpellInfo, st.level, st.readAt, st.log,
        st.objectives = unpack(saved)
end)()

-- Bodyguard for Hire (5821): Cork Gizelton walks the caravan's loop and offers it only at the southbound hire stop,
-- so the pickup is there and says when (it led to where the caravan's loop starts, and Cork offered nothing)
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log }
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return 0.5, 0.5 end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.log = 40, (st.readAt or 0) + 1, {}
    RT.Stop()
    NS.Tracker.SetFocus(5821)
    NS.Tracker.InvalidatePoints()
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local pickup = plan and plan.route[1]
    check("caravan hire stop", pickup and pickup.kind == "pickup" and math.abs(pickup.x + 684.6) < 1
        and math.abs(pickup.y - 1232.1) < 1 and pickup.note == "Offered for 4 Minutes When the Caravan Stops Here Heading South",
        pickup and (pickup.x .. ", " .. pickup.y .. " " .. tostring(pickup.note)))
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log = unpack(saved)
end)()

-- Gelkis Alliance (1368) needs Friendly with the Gelkis Clan Centaur: at Neutral the route kills Magram centaurs
-- (+20 Gelkis each) before its turn-in, saying about how many kills are left (it went straight to the turn-in, which
-- Uthek refused); of the rival Gelkis and Magram, a route picks up only the side standing higher, Gelkis on a tie
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.rep }
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return 0.5, 0.5 end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.rep = 40, (st.readAt or 0) + 1, { [92] = 0, [93] = 0 }
    st.log = { [1368] = S.INCOMPLETE }
    st.objectives = { [1368] = { { text = "Gelkis Clan Centaur: Neutral / Friendly", type = "reputation", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(1368)
    NS.Tracker.InvalidatePoints()
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local kills, turnIn
    for k, s in ipairs(plan and plan.route or {}) do
        kills = kills or (s.kind == "objective" and s.note == "About 150 Kills to Friendly" and k) or nil
        turnIn = turnIn or (s.kind == "turnin" and k) or nil
    end
    check("reputation grind before turn-in", kills and turnIn and kills < turnIn,
        plan and plan.route[1] and (plan.route[1].label .. " / " .. tostring(plan.route[1].note)))
    local tie = not RT.RivalSide(1368) and RT.RivalSide(1367)
    st.rep[93] = 500
    local magram = RT.RivalSide(1368) and not RT.RivalSide(1367)
    check("one side of rival factions", tie and magram)
    -- A kill's reputation counts the kills left down without planning the route again; only a standing that turns a
    -- quest's verdict, or the rival side changing lead, changes the state the route plans from (each kill planned
    -- all of Desolace again, a spike of ~160 ms and 1.6 MB)
    st.rep[92], st.rep[93] = 2000, -7000
    NS.RouteView.TravelChanged()
    NS.RouteView.Target(st, x, y, map, key)
    local stateKey = NS.MapPins.StateKey(st)
    st.rep[92], st.rep[93] = 2110, -7450
    local sameKey = NS.MapPins.StateKey(st) == stateKey
    RT.RefreshLabels(st, plan)
    local note
    for _, s in ipairs(plan and plan.route or {}) do
        note = note or (s.kind == "objective" and s.qid == 1368 and s.note) or nil
    end
    st.rep[93] = 2200
    check("kill reputation replans nothing", sameKey and NS.MapPins.StateKey(st) ~= stateKey
        and note == "About 45 Kills to Friendly", note)
    -- The target says what to kill, and the kills left go by the gain last seen per kill (a server gives +110 where
    -- AzerothCore says +20)
    local target = NS.Objectives.Targets(1368)[1]
    check("named for what to kill", target.name == "Kill Magram Clan Centaur", target.name)
    NS.Player.repGain[92] = 110
    local seen = NS.Objectives.RepNote(st, target)
    NS.Player.repGain[92] = nil
    check("kills by the gain seen", seen == "About 9 Kills to Friendly", seen)
    -- ...and reaching that cap is a change of step, so the markers and route are worked out again
    local below = NS.Availability.RepStep(92, 20998)
    check("kill cap is a step", NS.Availability.RepStep(92, 20999) == below + 1)
    -- Magram kills raise the Gelkis only up to Honored (MaxStanding 5): past it they lead nowhere
    local capped = { rep = { [92] = 20999 } }
    check("kills below their cap", #NS.Objectives.RepSources(st, target) > 0
        and #NS.Objectives.RepSources(capped, target) == 0
        and #NS.Objectives.RepSources({ rep = { [92] = 20998 } }, target) > 0)
    -- Khan Hratha (1380) keeps Friendly with the Gelkis as a goal the log lists no line for: done once it's reached,
    -- so the route stops sending a Friendly character to kill Magram
    local hratha = NS.Objectives.Targets(1380)
    local repIndex
    for i, t in ipairs(hratha) do repIndex = repIndex or (t.rep and i) or nil end
    local lines = { { text = "Maraudine Key Fragment: 0/1", type = "item", done = false } }
    st.objectives[1380], st.log[1380] = lines, S.INCOMPLETE
    st.rep[92] = 2900
    local short = NS.Objectives.Line(st, 1380, hratha, repIndex)
    st.rep[92] = 3110
    local reached = NS.Objectives.Line(st, 1380, hratha, repIndex)
    st.objectives[1380], st.log[1380] = nil, nil
    check("reputation reached is done", repIndex and not short and reached and reached.done)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log, st.objectives,
        st.rep = unpack(saved)
end)()

-- The Burning of Spirits (1435): an Infused Burning Gem comes from a Burning Blade that dies with the Burning Gem's
-- spell on it, so with the gem held the stop is at the Burning Blade the quest's text names, says so, and counts up
-- without planning again (it stayed at 0/15 once loot stopped replanning)
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, GetItemCount }
    local realCount = GetItemCount
    function GetItemCount(id) return id == 6436 and 1 or realCount(id) end
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return 0.5, 0.5 end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt = 40, (st.readAt or 0) + 1
    st.log = { [1435] = S.INCOMPLETE }
    st.objectives = { [1435] = { { text = "Infused Burning Gem: 0/15", type = "item", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(1435)
    NS.Tracker.InvalidatePoints()
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local function GemStop()
        for _, s in ipairs(plan and plan.route or {}) do
            if s.kind == "objective" and s.qid == 1435 then return s end
        end
    end
    local before = GemStop()
    st.objectives[1435][1].text = "Infused Burning Gem: 7/15"
    RT.RefreshLabels(st, plan)
    local after = GemStop()
    check("used on, then killed", before and before.note == "Use Burning Gem on a Burning Blade, Then Kill It",
        before and before.note)
    check("use stop counts up", after and after.label == "Infused Burning Gem: 7/15", after and after.label)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, GetItemCount = unpack(saved)
end)()

-- Vyletongue Corruption (7029), standing at the one Vylestem Vine in Shadowprey Village with a Filled Cerulean Vial:
-- with five heals to go the stop is Maraudon's door, where eight more vines are; with one to go it's the vine here,
-- saying to use the vial on it, with the vial on the arrow's button
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local area = NS.Spawns.MapArea(desolace)
    local vx, vy = NS.Spawns.ToZone(area, -1656.58, 3195.25)
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, GetItemCount, st.race }
    local realCount = GetItemCount
    function GetItemCount(id) return id == 17696 and 1 or realCount(id) end
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return vx, vy end
    function GetCurrentMapZone() return 1 end
    st.level, st.race = 45, NS.RACE_BIT.Troll
    local function VineStop(have)
        st.readAt = (st.readAt or 0) + 1
        st.log = { [7029] = S.INCOMPLETE }
        st.objectives = { [7029] = { { text = "Vylestem Vines healed: " .. have .. "/8", type = "monster", done = false } } }
        RT.Stop()
        NS.Tracker.SetFocus(nil)
        NS.Tracker.SetFocus(7029)
        NS.Tracker.InvalidatePoints()
        NS.RouteView.TravelChanged()
        local x, y, map, key = NS.Position.Player()
        NS.RouteView.Target(st, x, y, map, key)
        local plan = NS.RouteView.FocusedPlan()
        RT.Replan(plan, true, x, y, map, key)
        local found
        for _, s in ipairs(plan and plan.route or {}) do
            found = found or (s.key == "o7029:1" and s) or nil
        end
        return found or {}
    end
    local many = VineStop(3)
    check("denser vines behind the door", many.label == "Enter Maraudon - Orange Crystals", many.label)
    local one = VineStop(7)
    check("last vine here", one.label == "Vylestem Vines healed: 7/8"
        and one.note == "Use Filled Cerulean Vial on a Vylestem Vine", one.label, one.note)
    check("vial on the button", one.useItem == 17696, one.useItem)
    -- inside Maraudon, InstanceGPS's arrow gets the same note and item from InstanceObjectives
    local inside
    for _, e in ipairs(NS.InstanceObjectives(349)) do
        inside = inside or (e.id == "7029:1" and e) or nil
    end
    check("note inside the dungeon", inside and inside.note == "Use Filled Cerulean Vial on a Vylestem Vine"
        and inside.item == 17696, inside and inside.note)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, GetItemCount, st.race = unpack(saved)
end)()

-- Catch of the Day (5386): Bloodbelly Fish come only from handing in Fish in a Bucket (5421). When that quest can't
-- be planned (a server calling it done), the objective area's stop says where the fish come from rather than
-- "Quest Area, Exact Spot Unknown"
;(function()
    local desolace
    for id, a in pairs(NS.Data.maps) do desolace = a[2] == 405 and id + 1 or desolace end
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, NS.Objectives.Helper, st.race }
    function GetCurrentMapAreaID() return desolace end
    function GetPlayerMapPosition() return 0.22, 0.73 end
    function GetCurrentMapZone() return 1 end
    function NS.Objectives.Helper() return nil end
    st.level, st.readAt, st.race = 40, (st.readAt or 0) + 1, NS.RACE_BIT.Troll
    st.log = { [5386] = S.INCOMPLETE }
    st.objectives = { [5386] = { { text = "Bloodbelly Fish: 1/2", type = "item", done = false } } }
    RT.Stop()
    NS.Tracker.SetFocus(5386)
    NS.Tracker.InvalidatePoints()
    NS.RouteView.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    NS.RouteView.Target(st, x, y, map, key)
    local plan = NS.RouteView.FocusedPlan()
    local fish
    for _, s in ipairs(plan and plan.route or {}) do
        fish = fish or (s.kind == "objective" and s.qid == 5386 and s) or nil
    end
    check("reward-only item says its quest", fish and fish.note == "From Fish in a Bucket", fish and fish.note)
    NS.Tracker.SetFocus(nil)
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, NS.Objectives.Helper, st.race = unpack(saved)
end)()

-- Wild Leather Leggings (2859) at Camp Mojache, a leatherworker holding every reagent: the Turtle Scale Helms and
-- Bracers are crafted where the player stands before the turn-in, which came first with no stop for them
;(function()
    local feralas
    for id, a in pairs(NS.Data.maps) do feralas = a[2] == 357 and id + 1 or feralas end
    local node = NS.Data.taxiNodes[1]
    for _, n in pairs(NS.Data.taxiNodes) do
        node = n[4] == "Camp Mojache, Feralas" and n or node
    end
    local zx, zy = NS.Spawns.ToZone(NS.Spawns.MapArea(feralas), node[2], node[3])
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.race, st.class, st.skills }
    function GetCurrentMapAreaID() return feralas end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.race, st.class = 80, (st.readAt or 0) + 1, NS.RACE_BIT.BloodElf, NS.CLASS_BIT.DEATHKNIGHT
    st.skills = { [165] = 300 }
    ITEM_COUNTS[4304], ITEM_COUNTS[8167], ITEM_COUNTS[8343] = 22, 36, 2
    st.log = { [2859] = S.INCOMPLETE }
    st.objectives = { [2859] = {
        { text = "Turtle Scale Helm: 0/2", type = "item", done = false },
        { text = "Turtle Scale Bracers: 0/2", type = "item", done = false },
        { text = "Wildvine: 2/2", type = "item", done = true } } }
    RT.Stop()
    RT.Start(nil)
    local at = {}
    for i, s in ipairs(RT.route) do at[s.key] = i end
    local helm = RT.route[at["o2859:1"] or 0]
    check("craft held reagents first", at["o2859:1"] and at["o2859:2"] and at.t2859
        and at["o2859:1"] < at.t2859 and at["o2859:2"] < at.t2859 and helm.label == "Craft Turtle Scale Helm"
        and helm.useHere == true, helm and helm.label)
    RT.Stop()
    ITEM_COUNTS[4304], ITEM_COUNTS[8167], ITEM_COUNTS[8343] = nil, nil, nil
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.race, st.class, st.skills = unpack(saved)
end)()

-- At Camp Mojache's flight master with Dire Maul's Elven Legends (7481) and Pusillin (7441) done: Sage Korolusk is
-- 30 yards off, Azj'Tordin 340 down the road. A tour ending back at the camp found Elven Legends the same length
-- now or last, and left it near the end; it's handed in as the route passes, before Azj'Tordin
;(function()
    local feralas
    for id, a in pairs(NS.Data.maps) do feralas = a[2] == 357 and id + 1 or feralas end
    local node = NS.Data.taxiNodes[1]
    for _, n in pairs(NS.Data.taxiNodes) do
        node = n[4] == "Camp Mojache, Feralas" and n or node
    end
    local zx, zy = NS.Spawns.ToZone(NS.Spawns.MapArea(feralas), node[2], node[3])
    local saved = { GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.race, st.class }
    function GetCurrentMapAreaID() return feralas end
    function GetPlayerMapPosition() return zx, zy end
    function GetCurrentMapZone() return 1 end
    st.level, st.readAt, st.race, st.class = 80, (st.readAt or 0) + 1, NS.RACE_BIT.BloodElf, NS.CLASS_BIT.DEATHKNIGHT
    st.log = { [7441] = S.COMPLETE, [7481] = S.COMPLETE }
    st.objectives = {}
    RT.Stop()
    RT.Start(nil)
    local legends, pusillin
    for i, s in ipairs(RT.route) do
        legends = s.key == "t7481" and i or legends
        pusillin = s.key == "t7441" and i or pusillin
    end
    check("passing turn-in done now", legends and pusillin and legends < pusillin, legends, pusillin)
    -- Sage Korolusk walks the camp: his turn-in carries his path, so the arrow leads along it to meet him;
    -- Azj'Tordin stands still
    local walker, still = RT.route[legends], RT.route[pusillin]
    check("walking ender's path", walker.patrols ~= nil and #walker.patrols > 0 and walker.note == "Walks a Patrol"
        and still.patrols == nil, walker.note)
    local lx, ly, on = NS.RouteView.PatrolLead(walker, walker.patrols[1][1], walker.patrols[1][2])
    check("led along his path", on and lx ~= nil and ly ~= nil)
    RT.Stop()
    GetCurrentMapAreaID, GetPlayerMapPosition, GetCurrentMapZone, st.level, st.readAt, st.log,
        st.objectives, st.race, st.class = unpack(saved)
end)()

-- Nathanos' Ruse (6146) ready to turn in: Crusader Lord Valdelmar attacks anyone not under the Rotten Apple's Scarlet
-- Illusion, so the turn-in says to use the apple first, with it on the arrow's button; under the illusion, it doesn't
;(function()
    local epl
    for id, a in pairs(NS.Data.maps) do epl = a[2] == 139 and id + 1 or epl end
    local area = NS.Spawns.MapArea(epl)
    local saved = { st.level, st.readAt, st.log, st.objectives, st.race, GetSpellInfo }
    function GetSpellInfo(id) return id == 19690 and "Scarlet Illusion" or nil end
    st.level, st.readAt, st.race = 60, (st.readAt or 0) + 1, NS.RACE_BIT.Scourge
    st.log = { [6146] = S.COMPLETE }
    st.objectives = { [6146] = { { text = "The Grand Crusader's Command: 1/1", type = "item", done = true } } }
    ITEM_COUNTS[15875] = 1
    local function TurnIn()
        local found
        for _, s in ipairs(RT.Build(st, area, epl, 2400, -5000, {})) do
            found = s.qid == 6146 and s.kind == "turnin" and s or found
        end
        return found
    end
    local before = TurnIn()
    PLAYER_AURAS["Scarlet Illusion"] = "HELPFUL"
    local under = TurnIn()
    PLAYER_AURAS["Scarlet Illusion"] = nil
    ITEM_COUNTS[15875] = nil
    check("disguise first", before and before.note == "Use Rotten Apple First" and before.useItem == 15875
        and under and under.note ~= "Use Rotten Apple First" and under.useItem == nil,
        before and tostring(before.note) .. " / " .. tostring(under and under.note))
    st.level, st.readAt, st.log, st.objectives, st.race, GetSpellInfo = unpack(saved)
end)()

-- The Test of Skulls, Chronalis (6584) ready to turn in: Emberstrife, a Black Dragonflight drake, takes it only from
-- those under the Amulet of Draconic Subversion that Emberstrife (6570) handed over, so the disguise carries on to
-- its turn-in, but not to slaying Chronalis
;(function()
    local dustwallow
    for id, a in pairs(NS.Data.maps) do dustwallow = a[2] == 15 and id + 1 or dustwallow end
    local area = NS.Spawns.MapArea(dustwallow)
    local saved = { st.level, st.readAt, st.log, st.objectives, st.race, st.rewarded, GetSpellInfo }
    function GetSpellInfo(id) return id == 19937 and "Draconic Subversion" or nil end
    st.level, st.readAt, st.race = 60, (st.readAt or 0) + 1, NS.RACE_BIT.Orc
    st.rewarded = setmetatable({ [6570] = true }, { __index = saved[6] })
    st.log = { [6584] = S.COMPLETE }
    st.objectives = { [6584] = { { text = "Chronalis' Skull: 1/1", type = "item", done = true } } }
    ITEM_COUNTS[16787], ITEM_COUNTS[16871] = 1, 1
    local found
    for _, s in ipairs(RT.Build(st, area, dustwallow, 3000, -4000, {})) do
        found = s.qid == 6584 and s.kind == "turnin" and s or found
    end
    ITEM_COUNTS[16787], ITEM_COUNTS[16871] = nil, nil
    check("carried disguise at the turn-in", found and found.note == "Use Amulet of Draconic Subversion First"
        and found.useItem == 16787, found and tostring(found.note))
    check("carried disguise not at its objectives", RT.Disguise(6584) == nil)
    st.level, st.readAt, st.log, st.objectives, st.race, st.rewarded, GetSpellInfo = unpack(saved)
end)()

-- Message in a Bottle (594) starts from the Carefully Folded Note, in 25% of Stranglethorn's 12 Half-Buried Bottles
-- (respawn 900 s). The stop says the chance; a bottle looted moves it on to the next nearest, and with every bottle
-- looted it waits at the one back first, counting down. Fishing or a corpse under the mouse marks nothing.
;(function()
    local stv
    for id, a in pairs(NS.Data.maps) do stv = a[2] == 33 and id + 1 or stv end
    local area = NS.Spawns.MapArea(stv)
    local saved = { GetTime, NS.Position.Player, RT.active, RT.route }
    local now = 100
    function GetTime() return now end
    local px, py = -13735, -255
    NS.Position.Player = function() return px, py, 0, stv end
    local function Stop()
        local out = {}
        RT.LootStartStop(out, 594, NS.Data.quests[594], area, {}, px, py, nil)
        return out[1]
    end
    local first = Stop()
    check("bottle stop says its chance", first and first.label == "Loot Carefully Folded Note"
        and first.place == "Half-Buried Bottle" and first.x == px and first.y == py
        and first.note == "25% chance  ·  Use it to start Message in a Bottle" and first.lootObjects[1] == 2560,
        first and first.note)
    RT.active, RT.route = true, { first }
    -- a corpse under the mouse, or a fishing catch, is no bottle
    MOUSEOVER = true
    local corpse = RT.LootOpened(now)
    MOUSEOVER, FISHING_LOOT = nil, true
    local fish = RT.LootOpened(now)
    FISHING_LOOT = nil
    check("corpse or fish marks nothing", not corpse and not fish and NS.Spawns.looted[2560] == nil)
    -- looted, the bottle is gone for 15 minutes and the stop moves on
    check("bottle looted", RT.LootOpened(now) and NS.Spawns.BackAt(2560, 0, px, py, now) == now + 900)
    local second = Stop()
    check("next bottle", second and (second.x ~= px or second.y ~= py) and second.backAt == nil,
        second and (second.x .. ", " .. second.y))
    -- every bottle looted, one a second: the stop waits at the first, 15 minutes off
    local pts = NS.Spawns.Points("o", 2560, 0, {}, {})
    for i = 1, #pts, 2 do
        now = now + 1
        px, py = pts[i], pts[i + 1]
        RT.LootOpened(now)
    end
    px, py = -13735, -255
    local waiting = Stop()
    check("waits for the first bottle back", waiting and waiting.x == -13735 and waiting.y == -255
        and waiting.backAt == 1000 and waiting.note == "Back in 15 min  ·  25% chance  ·  Use it to start "
        .. "Message in a Bottle", waiting and waiting.note)
    -- the countdown rewrites the note as the minutes pass; once that bottle is back it's up again
    RT.route = { waiting }
    RT.LootTick(1000 - 150)
    local counted = waiting.note
    RT.LootTick(1001)
    check("counts down, then back", counted:find("^Back in 3 min") ~= nil
        and NS.Spawns.BackAt(2560, 0, -13735, -255, 1001) == nil and Stop().backAt == nil, counted)
    -- the countdown's ticks between minutes make no garbage
    RT.LootTick(1001.5)
    collectgarbage("stop")
    local kb = collectgarbage("count")
    for _ = 1, 2000 do RT.LootTick(1001.5) end
    local grown = collectgarbage("count") - kb
    collectgarbage("restart")
    check("countdown makes no garbage", grown < 4, grown)
    -- Skip for Now at a bottle someone else took counts it taken and moves on; with every bottle taken it skips
    NS.Spawns.looted = {}
    local up = Stop()
    local took = RT.TakeSpawn(up, 0, now)
    local moved = Stop()
    check("skip takes the bottle", took and NS.Spawns.BackAt(2560, 0, up.x, up.y, now) == now + 900
        and moved and (moved.x ~= up.x or moved.y ~= up.y))
    check("skip of a waiting stop skips", not RT.TakeSpawn(waiting, 0, now))
    NS.Spawns.looted = {}
    GetTime, NS.Position.Player, RT.active, RT.route = unpack(saved)
end)()

-- At Thorium Point with the Lava Spiders still to kill: Taskmaster Scrange, 28 yards off, is ready to turn in to. The
-- route comes back to the camp for the spiders' turn-in, so handing in now or then is about the same length; what's
-- beside the player goes first. One waiting on an objective, and one farther than RT.AT_HAND, keep their places.
;(function()
    local stops = {
        { key = "o1", kind = "objective", qid = 1, x = -400, y = 0, stay = 0 },
        { key = "t1", kind = "turnin", qid = 1, x = 10, y = 5, stay = 0, after = { "o1" } },
        { key = "t2", kind = "turnin", qid = 2, x = 28, y = 0, stay = 0 },
        { key = "p3", kind = "pickup", qid = 3, x = 45, y = 0, stay = 0, after = { "t2" } },
        { key = "t4", kind = "turnin", qid = 4, x = 300, y = 0, stay = 0 },
    }
    local at = {}
    for i, s in ipairs(RT.Order(stops, 0, 0)) do at[s.key] = i end
    check("turn-ins at hand first", at.t2 == 1 and at.p3 == 2 and at.t1 > at.o1 and at.t4 > 2,
        at.t2, at.p3, at.o1, at.t1, at.t4)
end)()

-- The Spectral Chalice (Mining 230), its metals and gems all held: it's handed in inside Blackrock Depths' Upper City
-- without ever being in the log. The way there is the queue for the Upper City, though the Prison has the same door, and
-- says what for; inside, InstanceGPS gets the turn-in and what to do first.
;(function()
    local DEPTHS = 230
    local gorge
    for id, a in pairs(NS.Data.maps) do gorge = a[2] == 51 and id + 1 or gorge end
    local saved = { NS.Position.Player, st.level, st.log, st.rewarded, st.skills, st.entries, NS.Tracker.focus,
        NS.db.route.pickProfession, NS.Player.Held, IsInInstance, st.race, st.class }
    st.race, st.class = NS.RACE_BIT.BloodElf, NS.CLASS_BIT.DEATHKNIGHT
    local hooks = #NS.Travel.teleportHooks
    NS.Position.Player = function() return -6600, -1100, 0, gorge end
    NS.Player.Held = function(item)
        return (item == 7910 or item == 3577 or item == 6037) and 100 or 0
    end
    st.level, st.log, st.entries, st.skills, NS.Tracker.focus = 80, {}, {}, { [186] = 230 }, nil
    st.rewarded = {}
    for id in pairs(NS.Data.quests) do st.rewarded[id] = id ~= 4083 or nil end
    local asked
    NS.Travel.AddTeleports(function(map, x, y, wing)
        asked = wing
        return wing and { { key = "queue" .. wing[1], label = "Queue for " .. wing[2], seconds = 1, map = map, x = x,
            y = y, saving = 0, cast = function() end } } or nil
    end)
    local function Plan(profession)
        NS.db.route.pickProfession = profession
        st.readAt = (st.readAt or 0) + 1
        NS.MapPins.Invalidate()
        RT.Start(gorge)
        return RT.route[1], RT.route[2]
    end
    local queue, door = Plan(true)
    check("queue for the stop's own wing", queue and queue.label == "Queue for Blackrock Depths - Upper City"
        and door and door.wing == asked, queue and queue.label)
    check("queue says what for", queue and queue.note == "Inside: Turn In The Spectral Chalice", queue and queue.note)
    function IsInInstance() return 1, "party" end
    local list = NS.InstanceObjectives(DEPTHS)
    check("hand-in inside for InstanceGPS", #list == 1 and list[1].id == "4083:0" and list[1].kind == "turnin"
        and list[1].note == "Ask Gloom'rel for His Secrets First" and #list[1].points == 2, #list)
    -- skipped, it goes
    RT.skipped[door.key] = true
    check("skipped hand-in gone", #NS.InstanceObjectives(DEPTHS) == 0)
    IsInInstance = saved[10]
    -- a dungeon quest, but for a profession: Profession Quests off leaves it out
    check("profession off leaves it out", Plan(false) == nil)
    RT.Stop()
    NS.Travel.teleportHooks[hooks + 1] = nil
    NS.Position.Player, st.level, st.log, st.rewarded, st.skills, st.entries, NS.Tracker.focus = unpack(saved, 1, 7)
    NS.db.route.pickProfession, NS.Player.Held, st.race, st.class = saved[8], saved[9], saved[11], saved[12]
    NS.MapPins.Invalidate()
end)()
