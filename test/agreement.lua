-- Consumer agreement: for each fixture objective, every part of QuestGPS that says where to go or what to use (the
-- route, map markers, tracker distances, tooltips, nameplates, the arrow's item, InstanceGPS's stops) gives the same
-- answer. Disagreements found are compared with GAPS, the ones known when this test was written: a new one fails,
-- and so does a gap that's gone, so the list only shrinks (projects/GPS-Redesign.md, Phase 1).

NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()
function GetQuestGreenRange() return 5 end
function GetCurrentMapDungeonLevel() return 0 end
local S, O, RT = NS.STATUS, NS.Objectives, NS.Router

-- Known disagreements, "fixture: what differs"
local GAPS = {
    "khan gems: tooltips [] vs map [Gelk]",
    "khan gems: nameplates miss Gelk",
    "khan gems: item arrow=17757 tracker=17761",
    "khan gems banked: item arrow=17757 tracker=nil",
    "khan gems banked: tooltips [] vs map [Gelk]",
    "khan gems banked: nameplates miss Gelk",
}

local function MapKey(zone)
    local key
    for id, a in pairs(NS.Data.maps) do key = a[2] == zone and id + 1 or key end
    return key
end

-- A spawn of a creature or object on the area's map, inside the zone, to stand at
local function SpawnIn(area, kind, id)
    local rec = (kind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local packed = rec and rec[kind == "n" and NS.NPC.SPAWNS or NS.OBJ.SPAWNS]
    local pts = packed and packed[area[1]] and NS.Spawns.Unpack(packed[area[1]]) or {}
    for i = 1, #pts, 2 do
        if NS.Spawns.ToZone(area, pts[i], pts[i + 1]) then return pts[i], pts[i + 1] end
    end
end

-- Whether a creature or object is one of the quest's givers or turn-ins (their tooltip lines aren't objectives)
local function GiverOrEnder(qid, kind, id)
    local q = NS.Data.quests[qid]
    local Q = NS.Q
    local lists = kind == "n" and { q[Q.START_NPCS], q[Q.END_NPCS] } or { q[Q.START_OBJECTS], q[Q.END_OBJECTS] }
    for _, list in ipairs(lists) do
        for _, v in ipairs(list or {}) do
            if v == id then return true end
        end
    end
    return false
end

-- Whether a creature or object has a spawn on the area's map (one only inside an instance is the door's)
local function OnMap(area, kind, id)
    return SpawnIn(area, kind, id) ~= nil
end

local function Set(list)
    local out = {}
    for _, v in ipairs(list) do out[v] = true end
    return out
end
local function Names(set)
    local out = {}
    for k in pairs(set) do out[#out + 1] = k end
    table.sort(out)
    return table.concat(out, ", ")
end
local function Same(a, b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

-- A character state with one quest in the log
local function State(fx)
    local st = { level = fx.level or 60, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {},
        log = { [fx.qid] = S.INCOMPLETE }, skills = {}, rep = fx.rep or {}, events = {}, dailyDone = {},
        entries = { [fx.qid] = { index = 1, title = NS.Data.quests[fx.qid][NS.Q.NAME], tracked = true } },
        objectives = { [fx.qid] = fx.lines }, readAt = 9000 + fx.n, shape = 9000 + fx.n }
    return st
end

-- What each consumer says for the fixture
local function Probe(fx)
    local key = fx.key or MapKey(fx.zone)
    local area = NS.Spawns.MapArea(key)
    fx.x, fx.y = SpawnIn(area, fx.near[1], fx.near[2])
    local st = State(fx)
    local saved, count, special = NS.Player.state, GetItemCount, GetQuestLogSpecialItemInfo
    NS.Player.state = st
    function GetItemCount(id) return (fx.held or {})[id] or 0 end
    function GetQuestLogSpecialItemInfo(index) return fx.logItem and ("|Hitem:" .. fx.logItem .. ":0|h[x]|h") or nil end
    NS.Tracker.InvalidatePoints()
    local out = {}
    -- the route: a stop for the objective (not the turn-in), and the item beside the arrow at it
    local stop
    for _, s in ipairs(RT.Build(st, area, key, fx.x, fx.y, {})) do
        stop = stop or ((s.kind == "objective" or s.kind == "key") and s.qid == fx.qid and s) or nil
    end
    out.route = stop ~= nil
    out.arrowItem = stop and NS.RouteView.StopItem(stop) or nil
    out.trackerItem = NS.Tracker.QuestItemId(st, fx.qid) or nil
    -- map markers: any for the quest, and the creatures and objects they name (an instance door names the instance)
    out.map, out.mapped = {}, false
    for _, m in ipairs(O.Collect(st, area, key, {})) do
        out.mapped = out.mapped or m.qid == fx.qid
        for name in pairs(m.qid == fx.qid and m.sources or {}) do
            if not name:find("^Inside ") and not name:find("^Aboard ") then out.map[name] = true end
        end
    end
    -- tracker distances: has points on the zone's map
    out.tracker = #NS.Tracker.Points(st, fx.qid, area[1]) > 0
    -- tooltips: creatures and objects in this zone with an objective line for the quest (not its givers and turn-ins)
    NS.Tooltips.Build(st)
    out.tips, out.tipCreatures = {}, {}
    for id, rec in pairs(NS.Data.npcs) do
        for _, e in ipairs(NS.Tooltips.ForNpc(id) or {}) do
            if e.qid == fx.qid and not GiverOrEnder(fx.qid, "n", id) then
                out.tipCreatures[rec[1]] = true
                out.tips[rec[1]] = OnMap(area, "n", id) or nil
            end
        end
    end
    for id, rec in pairs(NS.Data.objects) do
        for _, e in ipairs(NS.Tooltips.ForObject(rec[1]) or {}) do
            if e.qid == fx.qid and not GiverOrEnder(fx.qid, "o", id) and OnMap(area, "o", id) then
                out.tips[rec[1]] = true
            end
        end
    end
    -- nameplates: creatures marked
    out.plates = {}
    for name in pairs(NS.Nameplates.Build(st)) do out.plates[name] = true end
    -- InstanceGPS's stops inside, for a fixture inside an instance
    if fx.inside then
        out.inside = false
        for _, e in ipairs(O.InInstance(st, fx.inside)) do
            out.inside = out.inside or e.qid == fx.qid
        end
    end
    NS.Player.state, GetItemCount, GetQuestLogSpecialItemInfo = saved, count, special
    return out
end

CREATURE_NAMES = {}
for _, rec in pairs(NS.Data.npcs) do CREATURE_NAMES[rec[1]] = true end

-- Disagreements in a probe, as "fixture: what differs"
local function Disagreements(fx, p)
    local out = {}
    local function Add(text) out[#out + 1] = fx.name .. ": " .. text end
    if p.route ~= p.mapped or p.route ~= p.tracker then
        Add(("presence route=%s map=%s tracker=%s"):format(tostring(p.route), tostring(p.mapped), tostring(p.tracker)))
    end
    if not Same(p.map, p.tips) then
        Add("tooltips [" .. Names(p.tips) .. "] vs map [" .. Names(p.map) .. "]")
    end
    if fx.plates and not Same(p.plates, p.tipCreatures) then
        Add("nameplates [" .. Names(p.plates) .. "] vs tooltips [" .. Names(p.tipCreatures) .. "]")
    end
    -- every creature on the map is marked on its nameplate
    local creatures = {}
    for name in pairs(fx.plates and p.map or {}) do
        creatures[name] = CREATURE_NAMES[name]
    end
    for name in pairs(creatures) do
        if not p.plates[name] then Add("nameplates miss " .. name) end
    end
    if p.arrowItem ~= p.trackerItem then
        Add(("item arrow=%s tracker=%s"):format(tostring(p.arrowItem), tostring(p.trackerItem)))
    end
    if p.inside == false then
        Add("nothing inside")
    end
    return out
end

local FIXTURES = {
    -- the Gem of the First Khan held with the Amulet of Spirits: next, the Gem of the Second Khan from Spirit of Gelk
    -- (near: a creature or object to stand at)
    { name = "khan gems", qid = 7067, zone = 405, near = { "n", 13718 }, level = 48, plates = true,
        held = { [17761] = 1, [17757] = 1 }, lines = { { text = "Amulet of Union: 0/1", type = "item", done = false } } },
    -- ...with three gems, the fourth is inside Maraudon
    { name = "khan gems inside", qid = 7067, zone = 405, near = { "n", 13718 }, level = 48, inside = 349,
        held = { [17761] = 1, [17757] = 1, [17762] = 1, [17763] = 1 },
        lines = { { text = "Amulet of Union: 0/1", type = "item", done = false } } },
    -- ...with the first gem in a store a module counts (a server's item bank), the amulet in the bags
    { name = "khan gems banked", qid = 7067, zone = 405, near = { "n", 13718 }, level = 48, plates = true,
        held = { [17757] = 1 }, banked = { [17761] = 1 },
        lines = { { text = "Amulet of Union: 0/1", type = "item", done = false } } },
    -- Gordunni Cobalt: dug with Orwin's Shovel, the quest log's own item, near the Gordunni ogres
    { name = "gordunni cobalt", qid = 2987, zone = 357, near = { "n", 5229 }, level = 43, logItem = 9466,
        held = { [9466] = 1 },
        lines = { { text = "Gordunni Cobalt: 1/12", type = "item", done = false } } },
    -- Elven Legends: Lorekeeper Lydros, inside Dire Maul, from Camp Mojache
    { name = "elven legends", qid = 7481, zone = 357, near = { "n", 14373 }, level = 60, inside = 429, lines = {} },
    -- Gelkis Alliance at Neutral: Magram kills
    { name = "gelkis neutral", qid = 1368, zone = 405, near = { "n", 5412 }, level = 33, plates = true,
        rep = { [92] = 0 }, lines = { { text = "Gelkis Clan Centaur: Neutral / Friendly", type = "reputation", done = false } } },
    -- The Sacred Flame without the phial: the Laughing Sisters drop it
    { name = "sacred flame", qid = 1195, key = 44, near = { "n", 4054 }, level = 25, plates = true,
        lines = { { text = "Filled Etched Phial: 0/1", type = "item", done = false } } },
}

-- a module's store of items outside the bags, as a server's item bank (QuestGPS.Router.AddHeldCount)
local banked = {}
RT.AddHeldCount(function(item) return banked[item] end)

local found = {}
for n, fx in ipairs(FIXTURES) do
    banked = fx.banked or {}
    fx.n = n
    for _, d in ipairs(Disagreements(fx, Probe(fx))) do
        found[#found + 1] = d
    end
end
local known = Set(GAPS)
local new, gone = {}, {}
for _, d in ipairs(found) do
    if not known[d] then new[#new + 1] = d end
end
local seen = Set(found)
for _, g in ipairs(GAPS) do
    if not seen[g] then gone[#gone + 1] = g end
end
check("no new disagreements", #new == 0, table.concat(new, " | "))
check("known gaps still there (remove fixed ones from GAPS)", #gone == 0, table.concat(gone, " | "))
