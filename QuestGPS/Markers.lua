local _, NS = ...

-- Works out which quest givers and turn-ins to mark on a zone map. Drawing is in MapPins.lua.

local Q, QF, NPC, OBJ, STATUS, ITEM = NS.Q, NS.QF, NS.NPC, NS.OBJ, NS.STATUS, NS.ITEM
local band = bit.band
local NONE = {}

local M = {}
NS.Markers = M

-- Marker kinds, most important first: a giver with several quests shows the first kind it has
M.KIND = { COMPLETE = 1, AVAILABLE = 2, REPEATABLE = 3, LOW = 4, UPCOMING = 5, UNFINISHED = 6 }
local K = M.KIND

-- What each marker shows as on the world map ("map") and minimap ("mini"): kinds of quest givers and turn-ins,
-- and objectives; lowRange is how many levels below the character low-level quests still get markers (0 none)
M.TYPES = { "Available", "Repeatable", "Event", "PvP", "Dungeon", "Profession", "TurnIn", "Unfinished",
    "Objectives" }
M.defaults = { enabled = true, minimap = true, zoomedOut = true, lowRange = 100, upcomingLevels = 2, scale = 1,
    minimapScale = 1, trackedOnly = false, colors = "quest" }
-- the settings field for each type and where: TYPE_FIELD.map.TurnIn is "mapTurnIn"
M.TYPE_FIELD = { map = {}, mini = {} }
for _, t in ipairs(M.TYPES) do
    for where, fields in pairs(M.TYPE_FIELD) do
        fields[t] = where .. t
        M.defaults[where .. t] = true
    end
end
-- Creatures and objects that drop an item starting a quest get that quest's marker too ("mapFromItem",
-- "miniFromItem"), when they drop it at least this often (percent), so rare world drops stay off the map
M.FROM_ITEM_FIELD = { map = "mapFromItem", mini = "miniFromItem" }
M.defaults.mapFromItem, M.defaults.miniFromItem = true, true
M.ITEM_DROP_MIN = 10

local function QuestLevel(q, level)
    local ql = q[Q.LEVEL] or 0
    return ql > 0 and ql or level
end
M.QuestLevel = QuestLevel

-- Too low to give much experience: more than the green range below the character
function M.IsLow(q, level, greenRange)
    return level - QuestLevel(q, level) > greenRange
end

-- Every quest the character could pick up now or within opts.upcomingLevels levels, with its kind
function M.Classify(state, opts)
    local A = NS.Availability
    local out = {}
    local level = state.level
    for id, q in pairs(NS.Data.quests) do
        if A.IsOffered(q) and A.HasGiver(state, q) then
            local ok, reason = A.CanTake(state, id)
            local kind
            if ok then
                if band(q[Q.FLAGS] or 0, QF.DAILY + QF.WEEKLY + QF.MONTHLY + QF.REPEATABLE) ~= 0 then
                    kind = K.REPEATABLE
                elseif M.IsLow(q, level, opts.greenRange) then
                    kind = level - QuestLevel(q, level) <= (opts.lowRange or 0) and K.LOW or nil
                else
                    kind = K.AVAILABLE
                end
            elseif reason == A.REASON.LEVEL_LOW and (q[Q.MIN_LEVEL] or 0) <= level + (opts.upcomingLevels or 0) then
                -- Only if nothing else stands in the way once the level is reached
                state.level = q[Q.MIN_LEVEL]
                kind = A.CanTake(state, id) and K.UPCOMING or nil
                state.level = level
            end
            if kind then
                out[id] = kind
            end
        end
    end
    for id, status in pairs(state.log) do
        if NS.Data.quests[id] then
            out[id] = status == STATUS.COMPLETE and K.COMPLETE or K.UNFINISHED
        end
    end
    return out
end

local KIND_TYPE = { [K.COMPLETE] = "TurnIn", [K.UNFINISHED] = "Unfinished" }

-- Which of M.TYPES a classified quest shows as: turn-ins by their kind, then world event, PvP (battlegrounds and
-- world PvP, by its flag, quest type or a battleground sort), dungeon and raid, profession (by its sort or a profession skill it
-- requires), repeatable, and the rest available
function M.Type(qid, kind)
    local q = NS.Data.quests[qid]
    local qtype = q[Q.TYPE] or 0
    local event = (q[Q.EVENT] or 0) ~= 0 or qtype == NS.QUEST_TYPE.WORLD_EVENT or NS.EVENT_SORTS[q[Q.SORT]]
    local pvp = bit.band(q[Q.FLAGS] or 0, NS.QF.PVP) ~= 0 or qtype == NS.QUEST_TYPE.PVP
        or NS.BATTLEGROUND_SORTS[q[Q.SORT]]
    return KIND_TYPE[kind] or event and "Event" or pvp and "PvP" or NS.QUEST_TYPE.DUNGEON[qtype] and "Dungeon"
        or M.ForProfession(q) and "Profession" or kind == K.REPEATABLE and "Repeatable" or "Available"
end

function M.ForProfession(q)
    return (NS.PROFESSION_SORTS[q[Q.SORT]] or NS.PROFESSION_SKILLS[q[Q.SKILL] or 0]) == true
end

-- Whether a quest gets a marker on the world map (where "map") or the minimap ("mini"): its type is on there,
-- and with Only Tracked Quests a quest in the log is tracked, focused or on the route. A repeatable quest of another type (Bring Me Another
-- Shrubbery! is a dungeon quest) also needs Repeatable on, and a dungeon quest for a profession (The Spectral Chalice,
-- Mining) Profession. No where shows them all. A quest of a side the player
-- didn't pick (NS.Sides) gets none on either, nor does one not taken that the player skipped (NS.Router.QuestSkipped,
-- with its follow-ups).
function M.Wanted(qid, kind, where)
    local s = where and NS.db.markers
    local state = NS.Player.state
    local inLog = state.log[qid] ~= nil
    local fields = s and M.TYPE_FIELD[where]
    local shownAs = s and M.Type(qid, kind)
    return not s or (s[fields[shownAs]] ~= false
        and (kind ~= K.REPEATABLE or s[fields.Repeatable] ~= false)
        and (shownAs ~= "Dungeon" or s[fields.Profession] ~= false or not M.ForProfession(NS.Data.quests[qid]))
        and not (s.trackedOnly and inLog and not NS.Router.MarkersShown(state, qid))
        and not NS.Sides.Excluded(state, qid)
        and (inLog or not NS.Router.QuestSkipped(qid)))
end

-- Points inside the map's bounds. A zone map leaves out those the terrain puts in another zone (zones, aligned with
-- the points, may be missing or shorter for spawns a module added: those count as unknown, and stay); continent
-- and world maps keep them all.
local function AddOnMap(pos, area, packed, zones)
    if packed then
        local pts = NS.Spawns.Unpack(packed)
        local own = area[2]
        local zone = own ~= 0 and zones and NS.Spawns.Unpack(zones) or {}
        for i = 1, #pts, 2 do
            local x, y = NS.Spawns.ToZone(area, pts[i], pts[i + 1])
            local z = zone[(i + 1) / 2] or 0
            if x and (z == 0 or z == own) then
                pos[#pos + 1] = x
                pos[#pos + 1] = y
            end
        end
    end
end

-- Spawns of one NPC or object on a zone map, as 0..1 positions. The usual spawns are cached per map record (each
-- floor of a map drawn in floors has its own) since they don't move; spawns that only exist during a game event
-- are added while that event runs.
local cache = {}
local function Positions(kind, id, area, _, events)
    local key = kind .. id
    local perMap = cache[area]
    if not perMap then
        perMap = {}
        cache[area] = perMap
    end
    local rec = (kind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local pos = perMap[key]
    if not pos then
        pos = {}
        local spawns = rec and rec[kind == "n" and NPC.SPAWNS or OBJ.SPAWNS]
        local zones = rec and rec[kind == "n" and NPC.SPAWN_ZONES or OBJ.SPAWN_ZONES]
        AddOnMap(pos, area, spawns and spawns[area[1]], zones and zones[area[1]])
        perMap[key] = pos
    end
    local eventSpawns = rec and rec[kind == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS]
    if eventSpawns and events then
        local extended
        for event, byMap in pairs(eventSpawns) do
            if events[event] and byMap[area[1]] then
                if not extended then
                    extended = {}
                    for i = 1, #pos do
                        extended[i] = pos[i]
                    end
                end
                AddOnMap(extended, area, byMap[area[1]])
            end
        end
        pos = extended or pos
    end
    return pos
end

M.Positions = Positions

function M.ClearCache()
    cache = {}
end

-- NPCs that only turn into quest givers by script (the chickens of CLUCK!) have no quest giver flag
local function OffersQuests(gkind, gid)
    local rec = gkind == "n" and NS.Data.npcs[gid]
    return gkind ~= "n" or (rec and rec[NPC.QUEST_GIVER] == 1)
end

M.OffersQuests = OffersQuests

local function HasBounds(area)
    return area and area[4] ~= area[5] and area[6] ~= area[7]
end

-- Creatures and objects that are only on the map for dropping a quest-starting item come in packs (Winterspring's
-- Moontouched Owlbeasts), so they're shown by camp like objective markers: spawns within M.CAMP of a camp's middle
-- join it, and camps closer than most of that become one. Real givers and turn-ins keep a pin per spawn.
M.CAMP = 0.025

-- The quests a giver entry is on the map only to drop items for, as a key ("qid,qid"), or nil when it's a giver or
-- turn-in for any of them
local function DropOnlyKey(entry)
    local ids = {}
    for qid in pairs(entry.quests) do
        if not (entry.items and entry.items[qid]) then
            return nil
        end
        ids[#ids + 1] = qid
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

local function AddToCamp(camps, key, entry, x, y)
    local group = camps[key] or {}
    camps[key] = group
    local best, bestD
    for _, camp in ipairs(group) do
        local dx, dy = camp.sx / camp.count - x, camp.sy / camp.count - y
        local d = dx * dx + dy * dy
        if d < M.CAMP * M.CAMP and (not bestD or d < bestD) then
            best, bestD = camp, d
        end
    end
    if not best then
        best = { sx = 0, sy = 0, count = 0, names = {}, entry = entry }
        group[#group + 1] = best
    end
    best.sx, best.sy, best.count = best.sx + x, best.sy + y, best.count + 1
    best.names[M.GiverName({ giverKind = entry.gkind, giverId = entry.gid })] = true
end

local function MergeCamps(group)
    local out = {}
    for _, camp in ipairs(group) do
        local into
        for _, kept in ipairs(out) do
            local dx = kept.sx / kept.count - camp.sx / camp.count
            local dy = kept.sy / kept.count - camp.sy / camp.count
            if not into and dx * dx + dy * dy < (M.CAMP * 0.8) ^ 2 then
                into = kept
            end
        end
        if into then
            into.sx, into.sy, into.count = into.sx + camp.sx, into.sy + camp.sy, into.count + camp.count
            for name in pairs(camp.names) do
                into.names[name] = true
            end
        else
            out[#out + 1] = camp
        end
    end
    return out
end

-- Pins for one zone map (an NS.Data.maps record, keyed mapKey): { {x, y, kind, giverKind, giverId, quests = {id = kind}} }
-- (a camp of droppers also has names and count)
-- events: the game events running now, for givers that only spawn during one; where: "map" or "mini", whose
-- marker settings pick the quests (M.Wanted)
function M.Collect(classified, area, mapKey, events, where)
    local pins = {}
    if HasBounds(area) then
        local byGiver = {}
        -- `item`: the quest comes from an item this creature or object drops, rather than from talking to it
        local function Add(gkind, gid, qid, kind, item)
            local key = gkind .. gid
            local turnIn = kind == K.COMPLETE or kind == K.UNFINISHED
            if turnIn or item or OffersQuests(gkind, gid) then
                local entry = byGiver[key]
                if not entry then
                    entry = { gkind = gkind, gid = gid, quests = {}, kind = kind }
                    byGiver[key] = entry
                end
                entry.quests[qid] = kind
                if item then
                    entry.items = entry.items or {}
                    entry.items[qid] = item
                end
                if kind < entry.kind then
                    entry.kind = kind
                end
            end
        end
        local fromItems = not where or NS.db.markers[M.FROM_ITEM_FIELD[where]] ~= false
        -- the focused quest's droppers show however rarely they drop it (A Letter to Yvette, 3-4%)
        local function AddDroppers(list, gkind, qid, kind, item)
            local dropMin = NS.Tracker.focus == qid and 0 or M.ITEM_DROP_MIN
            for i = 1, #(list or NONE), 2 do
                if list[i + 1] >= dropMin then
                    Add(gkind, list[i], qid, kind, item)
                end
            end
        end
        for qid, kind in pairs(classified) do
            local q = NS.Data.quests[qid]
            local turnIn = kind == K.COMPLETE or kind == K.UNFINISHED
            -- the focused quest shows everything, whatever the marker settings leave out
            local focused = NS.Tracker.focus == qid
            local wanted = focused or M.Wanted(qid, kind, where)
            local npcs = wanted and q[turnIn and Q.END_NPCS or Q.START_NPCS]
            local objects = wanted and q[turnIn and Q.END_OBJECTS or Q.START_OBJECTS]
            -- a giver that would attack the character gets no marker, though another of the quest's does
            for _, gid in ipairs(npcs or {}) do
                if turnIn or NS.Availability.Friendly(NS.Player.state, gid) then
                    Add("n", gid, qid, kind)
                end
            end
            if objects then
                for _, gid in ipairs(objects) do
                    Add("o", gid, qid, kind)
                end
            end
            if wanted and not turnIn and (fromItems or focused) then
                for _, item in ipairs(q[Q.START_ITEMS] or NONE) do
                    local rec = NS.Data.items[item]
                    if rec then
                        AddDroppers(rec[ITEM.DROPS], "n", qid, kind, item)
                        AddDroppers(rec[ITEM.OBJECTS], "o", qid, kind, item)
                    end
                end
            end
        end
        local camps = {}
        for _, entry in pairs(byGiver) do
            local pos = Positions(entry.gkind, entry.gid, area, mapKey, events)
            local campKey = DropOnlyKey(entry)
            for i = 1, #pos, 2 do
                if campKey then
                    AddToCamp(camps, campKey, entry, pos[i], pos[i + 1])
                else
                    pins[#pins + 1] = {
                        x = pos[i], y = pos[i + 1], kind = entry.kind,
                        giverKind = entry.gkind, giverId = entry.gid, quests = entry.quests, items = entry.items,
                    }
                end
            end
        end
        for _, group in pairs(camps) do
            for _, camp in ipairs(MergeCamps(group)) do
                local names = {}
                for name in pairs(camp.names) do
                    names[#names + 1] = name
                end
                table.sort(names)
                pins[#pins + 1] = {
                    x = camp.sx / camp.count, y = camp.sy / camp.count, kind = camp.entry.kind,
                    giverKind = camp.entry.gkind, giverId = camp.entry.gid, quests = camp.entry.quests,
                    items = camp.entry.items, names = names, count = camp.count,
                }
            end
        end
    end
    return pins
end

-- The name a pin's tooltip opens with; a camp of droppers lists each kind of creature or object in it
function M.GiverName(pin)
    local name
    if pin.names then
        name = table.concat(pin.names, ", ")
    else
        local rec = (pin.giverKind == "n" and NS.Data.npcs or NS.Data.objects)[pin.giverId]
        name = rec and rec[1] or "?"
    end
    return name
end
