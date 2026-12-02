-- Objective items made by using another item: The Sacred Flame's Filled Etched Phial is the Etched Phial filled at
-- the Ashenvale Moonwell. Markers and routes go to the Laughing Sisters for the phial first, then to the moonwell
-- once it's in the bags, and looting it plans the route again.

NS.Fire("ADDON_LOADED", "QuestGPS")
local O, RT, S = NS.Objectives, NS.Router, NS.STATUS
local SACRED_FLAME, ETCHED_PHIAL, LAUGHING_SISTER, MOONWELL = 1195, 5867, 4054, 20806
local ASHENVALE = 44
local ashenvale = NS.Spawns.MapArea(ASHENVALE)
local st = NS.Player.state
st.level, st.race, st.class = 25, NS.RACE_BIT.Troll, NS.CLASS_BIT.WARRIOR
st.rewarded, st.events, st.readAt = {}, {}, 500
st.log = { [SACRED_FLAME] = S.INCOMPLETE }
st.objectives = { [SACRED_FLAME] = { { text = "Filled Etched Phial: 0/1", type = "item", done = false } } }

-- The data links the filled phial to the Etched Phial and the moonwell it's filled at
local t = O.Targets(SACRED_FLAME)[1]
local usesMoonwell = false
for _, s in ipairs(t.made and t.made.use or {}) do
    usesMoonwell = usesMoonwell or (s[1] == "o" and s[2] == MOONWELL)
end
check("made from", t.made and t.made.item == ETCHED_PHIAL and t.made.name == "Etched Phial" and usesMoonwell)

-- Without the phial, its sources are the Laughing Sisters that drop it
local function Has(sources, kind, id)
    for _, s in ipairs(sources) do
        if s[1] == kind and s[2] == id then return true end
    end
    return false
end
check("get it first", Has(O.Sources(t), "n", LAUGHING_SISTER) and not Has(O.Sources(t), "o", MOONWELL))

-- The route through Ashenvale gets the phial from the Laughing Sisters
local cx, cy = (ashenvale[6] + ashenvale[7]) / 2, (ashenvale[4] + ashenvale[5]) / 2
local function Stop(stops)
    for _, s in ipairs(stops) do
        if s.qid == SACRED_FLAME and s.kind == "objective" then return s end
    end
end
local get = Stop(RT.Build(st, ashenvale, ASHENVALE, cx, cy, {}))
check("route gets it", get and get.label == "Get Etched Phial" and get.phase == "get", get and get.label)

-- Looting it is noticed once, and the route then uses it at the moonwell. The log here is made by hand, so reading
-- the game's log again is only counted.
local reads, realReadLog = 0, NS.Player.ReadLog
NS.Player.ReadLog = function() reads = reads + 1 end
O.CheckMakers(st)
reads = 0
ITEM_COUNTS[ETCHED_PHIAL] = 1
check("loot noticed", O.CheckMakers(st) == true and O.CheckMakers(st) == false)
check("maker loot doesn't reread the log", reads == 0, reads)
-- A change in the objective item's own count reads the log again once, since the log can lag behind the bags
ITEM_COUNTS[t.item] = 1
check("objective item rereads the log", O.CheckMakers(st) == true and reads == 1 and O.CheckMakers(st) == false,
    reads)
-- With the item in the bags, its objective counts as done even while the log still reads "0/1"
local targets = O.Targets(SACRED_FLAME)
check("bags beat a lagging log", O.Line(st, SACRED_FLAME, targets, 1).done == true)
st.objectives[SACRED_FLAME][1].done = false
ITEM_COUNTS[t.item] = nil
O.CheckMakers(st)
NS.Player.ReadLog = realReadLog
check("then use it", Has(O.Sources(t), "o", MOONWELL) and not Has(O.Sources(t), "n", LAUGHING_SISTER))
local use = Stop(RT.Build(st, ashenvale, ASHENVALE, cx, cy, {}))
local well = NS.Data.objects[MOONWELL]
local wx, wy = NS.Spawns.Unpack(well[NS.OBJ.SPAWNS][1])[1], NS.Spawns.Unpack(well[NS.OBJ.SPAWNS][1])[2]
check("route uses it", use and use.label == "Use Etched Phial" and use.key ~= get.key
    and NS.Route.Distance(use.x, use.y, wx, wy) < 60, use and use.label)

-- Blizzard's objective area numbered for none of the quest's objectives (10) adds no stop of its own
local count = 0
for _, s in ipairs(RT.Build(st, ashenvale, ASHENVALE, cx, cy, {})) do
    if s.qid == SACRED_FLAME and s.kind == "objective" then count = count + 1 end
end
check("no stray objective area", count == 1, count)

-- The tracker's distance goes to the moonwell now
NS.Tracker.InvalidatePoints()
local pts = NS.Tracker.Points(st, SACRED_FLAME, 1)
check("tracker points at the well", #pts == 2 and NS.Route.Distance(pts[1], pts[2], wx, wy) < 60, #pts)
ITEM_COUNTS[ETCHED_PHIAL] = nil

-- The third Sacred Flame's Ancient Brazier, standing just off the navmesh by the Barrens' border, is filed under the
-- Thousand Needles ground beside it, so the route goes to the brazier itself: without the quest's Filled Etched
-- Phial the stop says it's needed, and with it, it no longer does
local NEEDLES
for id, a in pairs(NS.Data.maps) do
    if a[8] == "Thousand Needles" then NEEDLES = id + 1 end
end
local needles = NS.Spawns.MapArea(NEEDLES)
local FILLED_PHIAL = 5868
local bx, by = NS.Spawns.Unpack(NS.Data.objects[20807][NS.OBJ.SPAWNS][1])[1],
    NS.Spawns.Unpack(NS.Data.objects[20807][NS.OBJ.SPAWNS][1])[2]
st.log = { [1197] = S.INCOMPLETE }
st.objectives = { [1197] = { { text = "Cloven Hoof: 0/1", type = "item", done = false } } }
local function Brazier()
    st.readAt = st.readAt + 1
    local brazier
    for _, s in ipairs(RT.Build(st, needles, NEEDLES, -4900, -2300, {})) do
        if s.qid == 1197 and s.kind == "objective" then brazier = s end
    end
    return brazier
end
st.readAt = 501
local without = Brazier()
ITEM_COUNTS[FILLED_PHIAL] = 1
local with = Brazier()
ITEM_COUNTS[FILLED_PHIAL] = nil
check("at the brazier", without and NS.Route.Distance(without.x, without.y, bx, by) < 20, without and without.label)
check("brazier needs the phial", without and without.note == "Needs Filled Etched Phial", without and without.note)
check("brazier with the phial", with and with.note ~= "Needs Filled Etched Phial"
    and NS.Route.Distance(with.x, with.y, bx, by) < 20, with and with.note or "no note")

-- Compendium of the Fallen is found only inside Scarlet Monastery: it leads to the instance's entrance in Tirisfal,
-- not to its turn-in in Thunder Bluff; Kalimdor has nowhere to go for it
local COMPENDIUM = 1049
st.log = { [COMPENDIUM] = S.INCOMPLETE }
st.objectives = { [COMPENDIUM] = { { text = "Compendium of the Fallen: 0/1", type = "item", done = false } } }
st.readAt = 502
NS.Tracker.InvalidatePoints()
local ek = NS.Tracker.Points(st, COMPENDIUM, 0)
-- It's in the Library wing (its teleporter's inside point is the nearest), so the Library's own door
check("entrance point", #ek == 2 and NS.Route.Distance(ek[1], ek[2], 2860, -825) < 5, #ek)
check("not the turn-in", #NS.Tracker.Points(st, COMPENDIUM, 1) == 0)
-- The route through Tirisfal makes it an "Enter Scarlet Monastery - Library" stop at the door, which queues for
-- the Library in the Dungeon Finder
local TIRISFAL
for id, a in pairs(NS.Data.maps) do
    if a[8] == "Tirisfal Glades" then TIRISFAL = id + 1 end
end
local tirisfal = NS.Spawns.MapArea(TIRISFAL)
local door
for _, s in ipairs(RT.Build(st, tirisfal, TIRISFAL, 2200, 0, {})) do
    if s.qid == COMPENDIUM and s.kind == "objective" then door = s end
end
check("enter stop", door and door.label == "Enter Scarlet Monastery - Library"
    and door.note:find("Inside", 1, true) == 1 and door.wing and door.wing[1] == 165, door and door.label)
-- And Tirisfal's map gets a marker on the door
local marked = false
for _, m in ipairs(O.Collect(st, tirisfal, TIRISFAL, {})) do
    marked = marked or m.sources["Inside Scarlet Monastery - Library"] ~= nil
end
check("door marker", marked)
-- The quest knows its wing, and queuing for it clears the Dungeon Finder's picks, picks the Library and joins
check("quest wing", NS.Travel.QuestWing(st, COMPENDIUM)[1] == 165)
local calls = {}
function ClearAllLFGDungeons() calls[#calls + 1] = "clear" end
function SetLFGDungeon(id) calls[#calls + 1] = "set " .. id end
function JoinLFG() calls[#calls + 1] = "join" end
LFGLockList = {}
NS.Travel.Queue(door.wing)
check("queued", table.concat(calls, ",") == "clear,set 165,join", table.concat(calls, ","))
-- A locked entry isn't queued for
calls, LFGLockList = {}, { [165] = 1 }
check("locked", NS.Travel.Queue(door.wing) == false and #calls == 0)
LFGLockList = {}
-- A raid is listed in the Dungeon Finder but entered at its door: Molten Core is never queued for
local moltenCore
for _, w in ipairs(NS.Data.wings[409] or {}) do moltenCore = w end
check("raid can't queue", moltenCore and not NS.Travel.CanQueue(moltenCore) and NS.Travel.CanQueue(door.wing),
    moltenCore and moltenCore[2])
calls = {}
check("raid not queued", moltenCore and NS.Travel.Queue(moltenCore) == false and #calls == 0)
LFGLockList = nil

-- A credit bunny an item's use credits: Poached, Scrambled, Or Raw? counts Silithid Eggs fed to a Venomhide
-- Hatchling, credited by using the egg looted from the egg mounds in Tanaris's Gaping Chasm. The route gets eggs at
-- the mounds first, and with
-- eggs in the bags the tracker shows the egg to use
local POACHED, EGG, EGG_MOUND, TANARIS = 13904, 46382, 195037, 162
local tanaris = NS.Spawns.MapArea(TANARIS)
st.level, st.log = 52, { [POACHED] = S.INCOMPLETE }
st.objectives = { [POACHED] = { { text = "Silithid Eggs fed to Venomhide Hatchling: 0/12", type = "monster",
    done = false } } }
local feed = O.Targets(POACHED)[1]
check("credit made from egg", feed.made and feed.made.item == EGG and Has(O.Sources(feed), "o", EGG_MOUND))
local eggStop
for _, s in ipairs(RT.Build(st, tanaris, TANARIS, -7500, -3500, {})) do
    eggStop = s.qid == POACHED and s.kind == "objective" and s or eggStop
end
check("route gets eggs", eggStop and eggStop.label == "Get Silithid Egg", eggStop and eggStop.label)
ITEM_COUNTS[EGG] = 1
check("egg to use", NS.Tracker.SourceItem(st, POACHED) == EGG)
-- An egg is used anywhere, so holding one still leads to the mounds for more, never to the hatchling's turn-in
check("eggs in bags still lead to mounds", Has(O.Sources(feed), "o", EGG_MOUND))
ITEM_COUNTS[EGG] = nil

-- An item one quest of its own gives: The Videre Elixir (3909) needs the elixir that Gregan Brewspewer's quest of the
-- same name (4041) rewards: a repeatable hand-in, an Evoroot for the elixir. Without the Evoroot, Feralas's route gets
-- it from the Evoroot plants, then hands it in to Gregan (no stop on 3909's objective area); with it in the bags,
-- just the hand-in. 3909's turn-in stays in Winterspring.
local VIDERE, HELPER, GREGAN, FERALAS = 3909, 4041, 7775, 357
local feralasKey
for id, a in pairs(NS.Data.maps) do
    if a[2] == FERALAS then feralasKey = id + 1 end
end
local feralas = NS.Spawns.MapArea(feralasKey)
local gx, gy = NS.Spawns.Unpack(NS.Data.npcs[GREGAN][NS.NPC.SPAWNS][1])[1], NS.Spawns.Unpack(NS.Data.npcs[GREGAN][NS.NPC.SPAWNS][1])[2]
st.level, st.rewarded = 52, { [3908] = true }
st.log = { [VIDERE] = S.INCOMPLETE }
st.objectives = { [VIDERE] = { { text = "Videre Elixir: 0/1", type = "item", done = false } } }
check("helper quest", O.Helper(st, O.Targets(VIDERE)[1]) == HELPER)
local function Plan()
    local out = {}
    for _, s in ipairs(RT.Build(st, feralas, feralasKey, gx + 50, gy, {}, VIDERE)) do
        out[#out + 1] = s.kind .. ":" .. s.qid
    end
    return table.concat(out, " ")
end
check("evoroot then gregan", Plan() == "objective:" .. HELPER .. " turnin:" .. HELPER, Plan())
st.readAt = 900
local evo = NS.Tracker.Points(st, VIDERE, 1)
local evoroot = NS.Spawns.Unpack(NS.Data.objects[164798][NS.OBJ.SPAWNS][1])
check("leads to the evoroot", #evo >= 2 and evo[1] == evoroot[1] and evo[2] == evoroot[2])
-- With the Evoroot: hand it in to Gregan
ITEM_COUNTS[11242], st.readAt = 1, 901
check("hand in to gregan", Plan() == "turnin:" .. HELPER, Plan())
local near = NS.Tracker.Points(st, VIDERE, 1)
check("points at gregan", #near >= 2 and NS.Route.Distance(near[1], near[2], gx, gy) < 5)
ITEM_COUNTS[11242] = nil
st.log, st.rewarded = { [VIDERE] = S.INCOMPLETE }, {}

-- Meet at the Grave (3912) is turned in to Gaeriyan, whom only the dead see: drinking a Videre Elixir lets the
-- character see him, drunk at its spell focus in the Tanaris graveyard. Without one, its turn-in waits for Gregan's
-- hand-in first; with one, the route drinks it at the graveyard (the tracker's button uses it), then turns in to
-- him, and once dead it's just the turn-in.
local GRAVE, ELIXIR, GAERIYAN, FOCUS = 3912, 11243, 9299, 164799
check("dead only data", NS.Data.deadOnly[GRAVE][1] == ELIXIR and NS.Data.deadOnly[GRAVE][2] == FOCUS)
st.level, st.rewarded = 52, { [3908] = true, [3909] = true }
st.log, st.objectives, st.readAt = { [GRAVE] = S.COMPLETE }, { [GRAVE] = {} }, 950
local _, needHelper = O.DeadOnly(st, GRAVE)
check("elixir first", needHelper == HELPER)
local gp = NS.Tracker.Points(st, GRAVE, 1)
local evo2 = NS.Spawns.Unpack(NS.Data.objects[164798][NS.OBJ.SPAWNS][1])
check("leads to evoroot first", #gp >= 2 and gp[1] == evo2[1] and gp[2] == evo2[2])
ITEM_COUNTS[ELIXIR], st.readAt = 1, 951
check("elixir held", select(2, O.DeadOnly(st, GRAVE)) == nil and NS.Tracker.SourceItem(st, GRAVE) == ELIXIR)
local gaer = NS.Spawns.Unpack(NS.Data.npcs[GAERIYAN][NS.NPC.SPAWNS][1])
local tanaris162 = NS.Spawns.MapArea(162)
local function GravePlan()
    local kinds, use, turn = {}, nil, nil
    for _, s in ipairs(RT.Build(st, tanaris162, 162, gaer[1] + 100, gaer[2], {}, GRAVE)) do
        kinds[#kinds + 1] = s.kind
        use = s.kind == "use" and s or use
        turn = s.kind == "turnin" and s or turn
    end
    return table.concat(kinds, " "), use, turn
end
local kinds, use, turn = GravePlan()
local focus = NS.Spawns.Unpack(NS.Data.objects[FOCUS][NS.OBJ.SPAWNS][1])
check("drink then turn in", kinds == "use turnin" and use.label == "Use Videre Elixir" and use.x == focus[1]
    and turn.after[1] == use.key, kinds)
check("dead note", turn and turn.note == "At Gaeriyan, Seen Only by the Dead", turn and turn.note)
st.readAt = 952
local fp = NS.Tracker.Points(st, GRAVE, 1)
check("points at the graveyard", fp[1] == focus[1] and fp[2] == focus[2])
-- Dead: the drink is done, and the way leads to Gaeriyan
function UnitIsDeadOrGhost() return 1 end
check("dead: just the turn-in", GravePlan() == "turnin" and RT.IsDone(use, st), (GravePlan()))
function UnitIsDeadOrGhost() return nil end
ITEM_COUNTS[ELIXIR] = nil
st.log, st.rewarded = { [VIDERE] = S.INCOMPLETE }, {}

-- Aquementas (4005): the Silver Totem has no source in the data; the server's code hands it over once the Book of
-- Aquor, from the Eridan's Supplies the quest gives, summons Aquementas at the circle in Tanaris (the book's spell
-- focus). With the book in the bags, the route uses it there.
local AQUEMENTAS, BOOK = 4005, 11169
local totem = O.Targets(AQUEMENTAS)[1]
check("totem from the book", totem.made and totem.made.item == BOOK and totem.made.use ~= nil)
st.log, st.objectives, st.readAt = { [AQUEMENTAS] = S.INCOMPLETE }, { [AQUEMENTAS] = {
    { text = "Silver Totem of Aquementas: 0/1", type = "item", done = false } } }, 960
ITEM_COUNTS[BOOK] = 1
local circle
for _, s in ipairs(RT.Build(st, NS.Spawns.MapArea(162), 162, -7500, -3500, {}, AQUEMENTAS)) do
    circle = s.kind == "objective" and s or circle
end
check("use the book at the circle", circle and circle.label == "Use Book of Aquor", circle and circle.label)
ITEM_COUNTS[BOOK] = nil
st.log = { [VIDERE] = S.INCOMPLETE }

-- A creature no one spawns that an item calls up: Shy-Rotam comes to Frostsaber Rock for Sacred Frostsaber Meat,
-- which Frostsabers drop. Without the meat the route gets it first and the stop says what it needs; with it, the stop
-- says to use it
do
    local wsKey
    for id, area in pairs(NS.Data.maps) do wsKey = area[2] == 618 and id + 1 or wsKey end
    local hunter = { level = 60, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
        log = { [5056] = S.INCOMPLETE }, skills = {}, rep = {}, events = {}, dailyDone = {},
        objectives = { [5056] = { { text = "Shy-Rotam slain: 0/1", type = "monster", done = false } } } }
    local itemCount, held = GetItemCount, 0
    GetItemCount = function(id) return id == 12733 and held or 0 end
    local function Stops()
        local key, area
        for _, s in ipairs(RT.Build(hunter, NS.Spawns.MapArea(wsKey), wsKey, 6725, -4655, {})) do
            key = key or (s.kind == "key" and s.qid == 5056 and s)
            area = area or (s.kind == "objective" and s.qid == 5056 and s)
        end
        return key, area
    end
    local key, area = Stops()
    check("meat got first", key and key.label == "Get Sacred Frostsaber Meat" and area
        and area.note == "Needs Sacred Frostsaber Meat" and area.after[1] == key.key, area and area.note)
    held = 1
    key, area = Stops()
    check("meat used at the rock", not key and area and area.note == "Use Sacred Frostsaber Meat", area and area.note)
    GetItemCount = itemCount
end

-- With the meat in the bags, Shy-Rotam's quest offers it on the tracker's item button; without it, nothing
do
    local itemCount = GetItemCount
    local st = { log = { [5056] = S.INCOMPLETE }, objectives = { [5056] = { { text = "Shy-Rotam slain: 0/1",
        type = "monster", done = false } } }, rewarded = {} }
    GetItemCount = function(id) return id == 12733 and 1 or 0 end
    check("meat on the item button", NS.Tracker.SourceItem(st, 5056) == 12733)
    GetItemCount = function() return 0 end
    check("no button without meat", NS.Tracker.SourceItem(st, 5056) == nil)
    GetItemCount = itemCount
end

-- The Pariah's Instructions' Amulet of Union is made by using the Gem of the First Khan, anywhere, with the other four
-- Khans' gems held: with the first gem held, the route and the map go after the next gem (it planned nothing)
do
    local desKey
    for id, area in pairs(NS.Data.maps) do desKey = area[2] == 405 and id + 1 or desKey end
    local desolace = NS.Spawns.MapArea(desKey)
    local pariah = { level = 48, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
        log = { [7067] = S.INCOMPLETE }, skills = {}, rep = {}, events = {}, dailyDone = {}, entries = {},
        objectives = { [7067] = { { text = "Amulet of Union: 0/1", type = "item", done = false } } } }
    local itemCount, held = GetItemCount, { [17761] = 1, [17757] = 1 }
    GetItemCount = function(id) return held[id] or 0 end
    local key
    for _, s in ipairs(RT.Build(pariah, desolace, desKey, -1509, 2853, {})) do
        key = key or (s.kind == "key" and s.qid == 7067 and s)
    end
    local gelk = false
    for _, m in ipairs(O.Collect(pariah, desolace, desKey, {})) do
        gelk = gelk or (m.qid == 7067 and m.sources.Gelk ~= nil)
    end
    -- ...saying to use the Amulet of Spirits on the spirit first, with the amulet on the item button
    check("next gem routed", key and key.note == "Use Amulet of Spirits on Spirit of Gelk" and key.useItem == 17757
        and gelk, key and key.note)
    -- Inside Maraudon, with three gems held, InstanceGPS is given the fourth Khan's spirit (the route had ended)
    held[17762], held[17763] = 1, 1
    local inside
    for _, e in ipairs(O.InInstance(pariah, 349)) do
        inside = inside or (e.qid == 7067 and e)
    end
    check("next gem inside", inside and inside.text == "Get Gem of the Fourth Khan"
        and inside.note == "Use Amulet of Spirits on Spirit of Maraudos" and inside.item == 17757,
        inside and inside.text)
    -- ...and the zone's route goes to the entrance for it (it had ended)
    local door
    for _, s in ipairs(RT.Build(pariah, desolace, desKey, -1509, 2853, {})) do
        door = door or (s.kind == "key" and s.qid == 7067 and s)
    end
    check("next gem at the door", door and door.label:find("^Enter Maraudon") ~= nil
        and door.note == "Inside: Get Gem of the Fourth Khan" and door.inside ~= nil, door and door.label)
    -- Looting the fourth gem sends the route on to the fifth (it stayed on Maraudos)
    O.CheckMakers(pariah)
    held[17764] = 1
    check("gem loot noticed", O.CheckMakers(pariah) == true and O.CheckMakers(pariah) == false)
    GetItemCount = itemCount
end

-- The arrow offers the item the tracker shows for the stop's quest when its note names none: the quest log's own item
-- (Orwin's Shovel for Gordunni Cobalt), not on a turn-in; a note's item comes first
do
    local special, itemCount = GetQuestLogSpecialItemInfo, GetItemCount
    local saved = NS.Player.state.entries
    NS.Player.state.entries = { [2867] = { index = 4 } }
    function GetQuestLogSpecialItemInfo(index) return index == 4 and "|cffffffff|Hitem:9466:0|h[Orwin's Shovel]|h|r" or nil end
    local stop = { kind = "objective", qid = 2867 }
    local dig = NS.RouteView.StopItem(stop)
    local turnIn = NS.RouteView.StopItem({ kind = "turnin", qid = 2867 })
    local noted = NS.RouteView.StopItem({ kind = "objective", qid = 2867, useItem = 17757 })
    check("log item on the arrow", dig == 9466 and turnIn == nil and noted == 17757, dig)
    GetQuestLogSpecialItemInfo, GetItemCount = special, itemCount
    NS.Player.state.entries = saved
end

-- Every item a step depends on is watched: looting the Sacred Frostsaber Meat that calls up Shy-Rotam plans again
-- (the watch once covered only what objective items are made from)
do
    local itemCount, held = GetItemCount, 0
    local st = { log = { [5056] = S.INCOMPLETE }, objectives = { [5056] = { { text = "Shy-Rotam slain: 0/1",
        type = "monster", done = false } } }, rewarded = {}, entries = {} }
    GetItemCount = function(id) return id == 12733 and held or 0 end
    O.CheckMakers(st)
    held = 1
    check("caller loot noticed", O.CheckMakers(st) == true and O.CheckMakers(st) == false)
    GetItemCount = itemCount
end

-- What a quest giving the objective item takes is watched too: the first Un'Goro Slime Sample looted for ... and a
-- Batch of Ooze plans again (its way goes on to Testing for Impurities in Undercity; the route said Route Done)
do
    local itemCount, held = GetItemCount, 0
    local st = { log = { [4294] = S.INCOMPLETE }, objectives = { [4294] = { { text = "Pure Un'Goro Sample: 0/5",
        type = "item", done = false } } }, rewarded = {}, entries = {} }
    GetItemCount = function(id) return id == 12235 and held or 0 end
    O.CheckMakers(st)
    held = 1
    check("helper quest's item noticed", O.CheckMakers(st) == true and O.CheckMakers(st) == false)
    GetItemCount = itemCount
end

-- An item only a bait-summoned creature drops (the Hand of Dagun, from Dagun the Ravenous, called up with
-- Enchanted Sea Kelp at the Seaworn Altar): the kelp first, where Mirefin Oracles drop it, then using it at the altar
do
    local STAR, KELP = 736, 4639
    local st = { level = 44, log = { [STAR] = S.INCOMPLETE }, rewarded = {}, events = {}, readAt = 900,
        objectives = { [STAR] = { { text = "Star of Xil'yeh: 1/1", type = "item", done = true },
            { text = "Hand of Dagun: 0/1", type = "item", done = false },
            { text = "The Legacy Heart: 1/1", type = "item", done = true } } } }
    local dwKey
    for id, area in pairs(NS.Data.maps) do dwKey = area[2] == 15 and id + 1 or dwKey end
    local area = NS.Spawns.MapArea(dwKey)
    local held, kelp = NS.Player.Held, 0
    NS.Player.Held = function(id) return id == KELP and kelp or 0 end
    local function Stop()
        NS.Tracker.InvalidatePoints()
        st.readAt = st.readAt + 1
        local stops = RT.Build(st, area, dwKey, -2361, -4102, NS.db.route, STAR, nil)
        local found
        for _, s in ipairs(stops) do found = found or (s.kind == "objective" and s) end
        return found
    end
    local get = Stop()
    kelp = 1
    O.CheckMakers(st)
    local use = Stop()
    check("bait got first", get and get.label == "Get Enchanted Sea Kelp" and use
        and use.label == "Use Enchanted Sea Kelp", get and get.label, use and use.label)
    -- the kelp used up: Dagun is out, so the stop stays on him rather than going back for more kelp, until a while
    -- passes with no Hand
    local getTime, now = GetTime, 1000
    GetTime = function() return now end
    kelp = 0
    O.CheckMakers(st)
    local fight = Stop()
    now = now + O.SUMMON_SECONDS + 1
    local again = Stop()
    GetTime = getTime
    NS.Player.Held = held
    check("summoned creature kept", fight and fight.label == "Hand of Dagun: 0/1" and not fight.note
        and math.abs(fight.x - use.x) < 50 and math.abs(fight.y - use.y) < 50
        and again and again.label == "Get Enchanted Sea Kelp", fight and fight.label, again and again.label)
end
