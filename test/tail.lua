-- The route's tail: once a zone route's own stops are done, it goes on to the zone's quests that finish in another
-- zone, nearest first (Words of the High Chief, from Winterspring, turned in to Kelek Skykeeper in Felwood), those
-- going on in the same zone in one plan; one whose stops were all skipped is passed over, and the setting turns the
-- tail off

NS.Fire("ADDON_LOADED", "QuestGPS")
local RT, RV, S = NS.Router, NS.RouteView, NS.STATUS
WorldMapFrame = CreateFrame()
function GetQuestGreenRange() return 5 end
local WORDS, SECRETS = 5128, 4883

local wsKey
for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
local X, Y = 6725, -4655
local st = NS.Player.state
st.level, st.race, st.class = 60, NS.RACE_BIT.Orc, NS.CLASS_BIT.WARRIOR
st.log = { [WORDS] = S.COMPLETE, [SECRETS] = S.COMPLETE }
st.objectives = { [WORDS] = { { text = "Words of the High Chief: 1/1", type = "item", done = true } },
    [SECRETS] = { { text = "Blue-feathered Necklace: 1/1", type = "item", done = true } } }
st.rewarded = {}

-- the zone route is done: no stops of its own left
RT.active, RT.route, RT.skipped, RT.tailSkipped = true, {}, {}, {}
RT.mapKey, RT.area = wsKey, NS.Spawns.MapArea(wsKey)
-- the quests in the log first; the zone's Upcoming quests' chains are checked at the end
local realForZone = NS.ZoneQuests.ForZone
NS.ZoneQuests.ForZone = function() return { upcoming = {} } end

-- the zone's quests finishing elsewhere, nearest first: Felwood before Thunder Bluff
local list = RT.Elsewhere(st, X, Y, 1)
check("both quests finish elsewhere", #list == 2 and list[1] == WORDS and list[2] == SECRETS, table.concat(list, ","))

-- the tail takes the nearest: its plan leads into Felwood to turn it in
local tail = RV.TailPlan(st, X, Y, 1, wsKey)
local turnIn
for _, s in ipairs(tail and tail.route or {}) do
    turnIn = turnIn or (s.kind == "turnin" and s.qid == WORDS and s)
end
check("tail goes to the nearest", tail and tail.quests[WORDS] and not tail.quests[SECRETS] and turnIn ~= nil,
    tail and tail.mapKey)
check("shown plan is the tail", RV.ShownPlan() == tail)

-- turned in: on to the next
st.log[WORDS], st.rewarded[WORDS] = nil, true
tail = RV.TailPlan(st, X, Y, 1, wsKey)
check("then the next", tail and tail.quests[SECRETS], tail and tail.mapKey)

-- every stop skipped: passed over, and the route is done
for _, s in ipairs(tail.route) do tail.skipped[s.key] = true end
tail = RV.TailPlan(st, X, Y, 1, wsKey)
check("skipped quest passed over", tail == nil and RT.tailSkipped[SECRETS] == true and RV.ShownPlan() == RT)

-- with the setting off, no tail
RT.tailSkipped = {}
NS.db.route.elsewhere = false
check("setting turns it off", RV.TailPlan(st, X, Y, 1, wsKey) == nil and RV.ShownPlan() == RT)
NS.db.route.elsewhere = true

-- while the zone still has stops, no tail
RT.route = { { key = "x", kind = "pickup", qid = 99999, x = X, y = Y, after = {} } }
check("zone first", RV.TailPlan(st, X, Y, 1, wsKey) == nil)
RT.active = false

-- Undercity's slime quests need samples other quests give in Felwood and Un'Goro: they finish elsewhere, though
-- Blizzard marks their objective area in Undercity (that made the Undercity route end with both unfinished)
do
    local ucKey
    for id, area in pairs(NS.Data.maps) do ucKey = area[2] == 1497 and id + 1 or ucKey end
    st.log = { [4293] = S.INCOMPLETE, [4294] = S.INCOMPLETE }
    st.objectives = { [4293] = { { text = "Corrupted Felwood Sample: 0/1", type = "item", done = false } },
        [4294] = { { text = "Pure Un'Goro Sample: 0/1", type = "item", done = false } } }
    st.readAt = (st.readAt or 0) + 1
    RT.active, RT.route, RT.skipped, RT.tailSkipped = true, {}, {}, {}
    RT.mapKey, RT.area = ucKey, NS.Spawns.MapArea(ucKey)
    local slime = RT.Elsewhere(st, 1586, 240, 0)
    check("helper quests elsewhere", #slime == 2 and #NS.Tracker.Points(st, 4293, 0) == 0
        and #NS.Tracker.Points(st, 4293, 1) > 0, table.concat(slime, ","))
    RT.active = false
end

-- The slime sample got in Felwood: the tail's stops are all done, not skipped, and the Undercity route takes up the
-- turn-in at Undercity's Testing Equipment (not Ironforge's, for this Orc), rather than ending ("Route Done" until
-- the player rode on)
do
    local ucKey
    for id, area in pairs(NS.Data.maps) do ucKey = area[2] == 1497 and id + 1 or ucKey end
    local position = NS.Position.Player
    local FX, FY = 5450, -700
    NS.Position.Player = function() return FX, FY, 1, nil end
    local TESTING = 4661
    st.log = { [TESTING] = S.INCOMPLETE }
    st.objectives = { [TESTING] = { { text = "Felwood Slime Sample: 0/1", type = "item", done = false } } }
    st.readAt = (st.readAt or 0) + 1
    RT.Start(ucKey)
    for _, s in ipairs(RT.route) do RT.skipped[s.key] = true end
    RT.Update(true)
    RV.TravelChanged()
    RV.Target(st, FX, FY, 1, ucKey)
    local slimeTail = RV.Tail()
    st.log[TESTING] = S.COMPLETE
    st.objectives[TESTING][1].text, st.objectives[TESTING][1].done = "Felwood Slime Sample: 1/1", true
    st.readAt = st.readAt + 1
    NS.Tracker.InvalidatePoints()
    -- the route plans again on the log change, and the arrow looks again
    RT.Update(true)
    RV.TravelChanged()
    RV.Target(st, FX, FY, 1, ucKey)
    local stop = RT.NextOf(RV.ShownPlan())
    local turnIn
    for _, s in ipairs(RV.ShownPlan() and RV.ShownPlan().route or {}) do
        turnIn = turnIn or (s.kind == "turnin" and s.qid == TESTING and s)
    end
    check("turn-in after the sample", slimeTail and slimeTail.quests[TESTING] and not RT.tailSkipped[TESTING]
        and stop ~= nil and turnIn and turnIn.x > 0, stop and stop.label)
    RT.Stop()
    NS.Position.Player = position
end
-- A Sample of Slime... at 1/5 with Felwood Slime Samples for the other four in the bags and Testing for Corruption
-- (repeatable) handed in once: the Testing Equipment is still the way to the rest, not the turn-in
do
    local ucKey
    for id, area in pairs(NS.Data.maps) do ucKey = area[2] == 1497 and id + 1 or ucKey end
    local held = NS.Player.Held
    NS.Player.Held = function(id) return id == 12230 and 4 or (id == 12234 and 1 or 0) end
    st.log, st.rewarded = { [4293] = S.INCOMPLETE }, { [4661] = true }
    st.objectives = { [4293] = { { text = "Corrupted Felwood Sample: 1/5", type = "item", done = false } } }
    st.readAt = (st.readAt or 0) + 1
    NS.Tracker.InvalidatePoints()
    local stops = RT.Build(st, NS.Spawns.MapArea(ucKey), ucKey, 1482, 449, NS.db.route, 4293, nil)
    local testing = false
    for _, s in ipairs(stops) do testing = testing or (s.qid == 4661 and not RT.IsDone(s, st)) end
    check("repeatable helper again", testing)
    -- the last Corrupt Tested Sample still unopened: open it first (the next hand-in can't give another)
    NS.Player.Held = function(id) return (id == 12230 or id == 15103 or id == 12234) and 1 or 0 end
    NS.Tracker.InvalidatePoints()
    stops = RT.Build(st, NS.Spawns.MapArea(ucKey), ucKey, 1482, 449, NS.db.route, 4293, nil)
    local open, again = nil, false
    for _, s in ipairs(stops) do
        open = open or (s.qid == 4293 and s.useHere and s)
        again = again or s.qid == 4661
    end
    check("open the sample first", open and open.label == "Open Corrupt Tested Sample" and open.useItem == 15103
        and not again, open and open.label)
    NS.Player.Held = held
    st.rewarded = {}
end
NS.ZoneQuests.ForZone = realForZone

-- An Upcoming quest of the zone that opens after a chain elsewhere: once the zone is done, the tail takes the
-- chain's first quest, plans the chain on to it, and the route card says which zone quest it's for
do
    st.log, st.objectives, st.rewarded = {}, {}, {}
    st.readAt = (st.readAt or 0) + 1
    RT.active, RT.route, RT.skipped, RT.tailSkipped = true, {}, {}, {}
    RT.mapKey, RT.area = wsKey, NS.Spawns.MapArea(wsKey)
    local list, goals = RT.Elsewhere(st, X, Y, 1)
    local step = list[1]
    local goal = step and goals[step]
    check("chain elsewhere", goal ~= nil and NS.ZoneQuests.FirstStep(st, goal) == step
        and NS.ZoneQuests.GroupOf(st, goal) == "upcoming", table.concat(list, ","))
    local chainTail = RV.TailPlan(st, X, Y, 1, wsKey)
    check("tail follows the chain", chainTail and chainTail.quest == step and chainTail.goal == goal
        and chainTail.chain[#chainTail.chain] == goal and RV.Tail() == chainTail, chainTail and chainTail.quest)
    -- the chain's pickups count as planned, so a server's auto-accept perk takes them
    check("tail pickups planned", RT.IsPlannedPickup(step) == true and RT.IsPlannedPickup(goal) == false)
    -- every stop skipped: that zone quest is passed over, not its chain's quest
    for _, s in ipairs(chainTail.route) do chainTail.skipped[s.key] = true end
    RV.TailPlan(st, X, Y, 1, wsKey)
    check("skipped chain passed over", RT.tailSkipped[goal] == true and select(2, RT.Elsewhere(st, X, Y, 1))[step] ~= goal)
    RT.active = false
end

-- A quest whose stops the route can't place where it goes (Warp to Alterac Mountains led to nothing, the route's end):
-- no warp for it, and the tail goes on to the next in the same check, not once the player has moved on ("Route Done"
-- while standing in Undercity)
do
    st.log, st.rewarded = { [WORDS] = S.COMPLETE, [SECRETS] = S.COMPLETE }, {}
    st.objectives = { [WORDS] = { { text = "Words of the High Chief: 1/1", type = "item", done = true } },
        [SECRETS] = { { text = "Blue-feathered Necklace: 1/1", type = "item", done = true } } }
    st.readAt = (st.readAt or 0) + 1
    NS.ZoneQuests.ForZone = function() return { upcoming = {} } end
    RT.active = false
    RV.TailPlan(st, X, Y, 1, wsKey)
    RT.active, RT.route, RT.skipped, RT.tailSkipped, RT.goal = true, {}, {}, {}, nil
    RT.mapKey, RT.area = wsKey, NS.Spawns.MapArea(wsKey)
    local build, position = RT.Build, NS.Position.Player
    NS.Position.Player = function() return X, Y, 1, wsKey end
    RT.Build = function(state, area, mapKey, px, py, opts, quest, chain, quests)
        return quests and quests[WORDS] and {} or build(state, area, mapKey, px, py, opts, quest, chain, quests)
    end
    local nextTail = RV.TailPlan(st, X, Y, 1, wsKey)
    RT.Build, NS.Position.Player = build, position
    check("unplaced quest passed over", RT.tailSkipped[WORDS] == true and nextTail
        and nextTail.quests[SECRETS] and #nextTail.route > 0, nextTail and nextTail.mapKey)
    NS.ZoneQuests.ForZone = realForZone
    RT.active = false
end

-- The Star, the Hand and the Heart with the Star and the Heart got: only Dagun, in Kalimdor, is left, so the quest
-- leads there; the Star's objective area in Alterac (got there already) made the route warp to Alterac for nothing
do
    local STAR = 736
    st.log, st.rewarded = { [STAR] = S.INCOMPLETE }, {}
    st.objectives = { [STAR] = { { text = "Star of Xil'yeh: 1/1", type = "item", done = true },
        { text = "Hand of Dagun: 0/1", type = "item", done = false },
        { text = "The Legacy Heart: 1/1", type = "item", done = true } } }
    st.readAt = (st.readAt or 0) + 1
    NS.Tracker.InvalidatePoints()
    local _, _, _, _, tmap = RT.QuestZone(st, STAR, 0, 1586, 240)
    check("finished objective's area left out", #NS.Tracker.Points(st, STAR, 0) == 0
        and #NS.Tracker.Points(st, STAR, 1) > 0 and tmap == 1, tmap)
    st.log, st.objectives = {}, {}
end

-- Melding of Influences: its Merged Ooze Sample drops from Un'Goro's Gargantuan Oozes, so the quest leads to Un'Goro
-- and the Undercity route has no stop at the objective area Blizzard marks in the Apothecarium ("Quest Area, Exact
-- Spot Unknown")
do
    local MELDING = 4642
    local ucKey
    for id, area in pairs(NS.Data.maps) do ucKey = area[2] == 1497 and id + 1 or ucKey end
    st.log, st.rewarded = { [MELDING] = S.INCOMPLETE }, { [4293] = true, [4294] = true }
    st.objectives = { [MELDING] = { { text = "Merged Ooze Sample: 0/1", type = "item", done = false } } }
    st.readAt = (st.readAt or 0) + 1
    NS.Tracker.InvalidatePoints()
    local stops = RT.Build(st, NS.Spawns.MapArea(ucKey), ucKey, 1586, 240, NS.db.route, MELDING, nil)
    local area
    for _, s in ipairs(stops) do area = area or (s.qid == MELDING and s.kind == "objective" and s) end
    check("placed elsewhere, no area", area == nil and #NS.Tracker.Points(st, MELDING, 0) == 0
        and #NS.Tracker.Points(st, MELDING, 1) > 0, area and area.label)
    st.log, st.objectives, st.rewarded = {}, {}, {}
end

-- ... and a Batch of Ooze at 0/5 takes five hand-ins of Testing for Impurities (repeatable, handed in at once): all
-- five Un'Goro Slime Samples are got in Un'Goro before the trip to the Testing Equipment, not one per trip
do
    local OOZE, SLIME = 4294, 12235
    local ugKey
    for id, area in pairs(NS.Data.maps) do ugKey = area[2] == 490 and id + 1 or ugKey end
    st.log, st.rewarded = { [OOZE] = S.INCOMPLETE }, { [4561] = true }
    st.objectives = { [OOZE] = { { text = "Pure Un'Goro Sample: 0/5", type = "item", done = false } } }
    local held, slime = NS.Player.Held, 1
    NS.Player.Held = function(id) return id == SLIME and slime or 0 end
    local function Gather()
        st.readAt = (st.readAt or 0) + 1
        NS.Tracker.InvalidatePoints()
        local stops = RT.Build(st, NS.Spawns.MapArea(ugKey), ugKey, -7300, -1500, NS.db.route, OOZE, nil)
        local found
        for _, s in ipairs(stops) do found = found or (s.kind == "objective" and s.qid == 4561 and s) end
        return found, #NS.Tracker.Points(st, OOZE, 1), #NS.Tracker.Points(st, OOZE, 0)
    end
    local one, kalimdor = Gather()
    slime = 5
    local five, kalimdor5, kingdoms5 = Gather()
    NS.Player.Held = held
    check("all samples first", one and one.label == "Un'Goro Slime Sample: 1/5" and not RT.IsDone(one, st)
        and kalimdor > 0 and kalimdor5 == 0 and kingdoms5 > 0, one and one.label)
    st.log, st.objectives, st.rewarded = {}, {}, {}
end

-- Hillsbrad's quests out in Alterac Mountains (Lord Aliden Perenolde, Prison Break In, Bracers of Binding, WANTED:
-- Baron Vardus): once Hillsbrad is done, the tail plans them together in one trip with all their stops, not one
-- quest at a time
do
    local hillsKey, alteracKey
    for id, area in pairs(NS.Data.maps) do
        hillsKey = area[2] == 267 and id + 1 or hillsKey
        alteracKey = area[2] == 36 and id + 1 or alteracKey
    end
    local function Item(id, n)
        return { text = ("%s: 0/%d"):format(NS.Data.items[id][NS.ITEM.NAME], n), type = "item", done = false }
    end
    local ALIDEN, PRISON, BRACERS, VARDUS = 507, 544, 557, 566
    st.log = { [ALIDEN] = S.INCOMPLETE, [PRISON] = S.INCOMPLETE, [BRACERS] = S.INCOMPLETE, [VARDUS] = S.INCOMPLETE }
    st.objectives = {
        [ALIDEN] = { { text = NS.Data.npcs[2423][NS.NPC.NAME] .. " slain: 0/1", type = "monster", done = false } },
        [PRISON] = { Item(3691, 1), Item(3689, 1), Item(3690, 1), Item(3688, 1) },
        [BRACERS] = { Item(3715, 4) },
        [VARDUS] = { Item(3626, 1) },
    }
    st.rewarded = { [506] = true, [556] = true }
    st.readAt = (st.readAt or 0) + 1
    NS.Tracker.InvalidatePoints()
    NS.ZoneQuests.ForZone = function() return { upcoming = {} } end
    local position = NS.Position.Player
    -- at Strahnbrad, in Alterac Mountains
    local AX, AY = 300, -850
    NS.Position.Player = function() return AX, AY, 0, alteracKey end
    RT.active, RT.route, RT.skipped, RT.tailSkipped, RT.goal = true, {}, {}, {}, nil
    RT.mapKey, RT.area = hillsKey, NS.Spawns.MapArea(hillsKey)
    local hillsTail = RV.TailPlan(st, AX, AY, 0, alteracKey)
    local has, quests = {}, 0
    for _, s in ipairs(hillsTail and hillsTail.route or {}) do
        has[s.qid or 0] = true
    end
    for _ in pairs(hillsTail and hillsTail.quests or {}) do
        quests = quests + 1
    end
    check("one trip for alterac", hillsTail and quests == 4 and hillsTail.mapKey == alteracKey
        and has[ALIDEN] and has[PRISON] and has[BRACERS] and has[VARDUS], hillsTail and hillsTail.mapKey)
    NS.Position.Player = position
    NS.ZoneQuests.ForZone = realForZone
    RT.active = false
    st.log, st.objectives, st.rewarded = {}, {}, {}
end
