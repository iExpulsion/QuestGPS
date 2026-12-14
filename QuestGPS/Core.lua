local addonName, NS = ...

QuestGPS = NS
NS.version = GetAddOnMetadata(addonName, "Version")

local handlers = {}
local frame = CreateFrame("Frame")
NS.frame = frame

-- /qgps debug perf records, while on (NS.perf), the time and memory each handler and timer takes, by where it was
-- registered (file:line, from the stack at load); off, a handler costs one check and makes no garbage
NS.perf = nil
local sites = {}
local function Site()
    return ((debugstack and debugstack(3, 1, 0)) or ""):match("([^\\/]+%.lua:%d+)") or "?"
end
local function Measured(label, fn, ...)
    local t, m = debugprofilestop(), collectgarbage("count")
    fn(...)
    local ms, kb = debugprofilestop() - t, math.max(collectgarbage("count") - m, 0)
    local rec = NS.perf and NS.perf[label]
    if NS.perf and not rec then
        rec = { ms = 0, kb = 0, n = 0, max = 0 }
        NS.perf[label] = rec
    end
    if rec then
        rec.ms, rec.kb, rec.n, rec.max = rec.ms + ms, rec.kb + kb, rec.n + 1, math.max(rec.max, ms)
    end
end

-- An OnUpdate script `fn` that /qgps debug perf measures as `name` (where it was made, when not given)
function NS.Timed(fn, name)
    local label = "OnUpdate " .. (name or Site())
    return function(...)
        if NS.perf then
            Measured(label, fn, ...)
        else
            fn(...)
        end
    end
end

-- Game events and QuestGPS's own messages (named QGPS_*) share one registry
function NS.On(event, fn)
    local list = handlers[event]
    if not list then
        list = {}
        handlers[event] = list
        if not event:find("^QGPS_") then
            frame:RegisterEvent(event)
        end
    end
    list[#list + 1] = fn
    sites[fn] = sites[fn] or Site()
end

function NS.Fire(event, ...)
    local list = handlers[event]
    if list then
        for _, fn in ipairs(list) do
            if NS.perf then
                Measured(event .. " " .. sites[fn], fn, ...)
            else
                fn(...)
            end
        end
    end
end

frame:SetScript("OnEvent", function(_, event, ...)
    NS.Fire(event, ...)
end)

-- Server modules' marks on a quest: fn(qid) returns a short text to show after the quest's name (or nil) and a
-- color { r, g, b } to ring its giver's marker with (or nil)
NS.badges = {}
function NS.AddQuestBadge(fn)
    NS.badges[#NS.badges + 1] = fn
end

-- Server modules' lines for /qgps debug map: fn() returns one line of text, or nil
NS.debugLines = {}
function NS.AddDebugLine(fn)
    NS.debugLines[#NS.debugLines + 1] = fn
end

-- Every module's text for a quest, each after a space ("" for none), and the first ring color given
function NS.QuestBadge(qid)
    local text, ring = "", nil
    for _, fn in ipairs(NS.badges) do
        local t, c = fn(qid)
        text = t and (text .. " " .. t) or text
        ring = ring or c
    end
    return text, ring
end

-- A color of its own for each quest, { r, g, b }, the same every session: hues a golden-ratio step apart by quest
-- ID, so quests near each other in ID still look different. Made once per quest.
local questColors = {}
function NS.QuestColor(qid)
    local c = questColors[qid]
    if not c then
        local h = (qid * 0.618033988749895) % 1 * 6
        local i, f = math.floor(h), h - math.floor(h)
        local s = 0.7
        local p, q, t = 1 - s, 1 - s * f, 1 - s * (1 - f)
        c = ({ { 1, t, p }, { q, 1, p }, { p, 1, t }, { p, q, 1 }, { t, p, 1 }, { 1, p, q } })[i + 1]
        questColors[qid] = c
    end
    return c
end

-- Objective Colors (markers.colors): "quest" for NS.QuestColor; "safe" for the Okabe-Ito colors, which stay apart
-- for red-green and blue-yellow color blindness, by the quest's place in the log so neighbors differ; or one color
-- for every quest
NS.SAFE_COLORS = {
    { 0.9, 0.62, 0 }, { 0.34, 0.71, 0.91 }, { 0, 0.62, 0.45 }, { 0.94, 0.89, 0.26 }, { 0, 0.45, 0.7 },
    { 0.84, 0.37, 0 }, { 0.8, 0.47, 0.65 },
}
NS.ONE_COLORS = { yellow = { 1, 0.86, 0.1 }, white = { 1, 1, 1 }, cyan = { 0.2, 0.9, 1 } }

function NS.MarkerColor(qid)
    local mode = NS.db and NS.db.markers and NS.db.markers.colors or "quest"
    local entry = mode == "safe" and NS.Player.state.entries and NS.Player.state.entries[qid]
    local slot = entry and entry.index or qid
    return NS.ONE_COLORS[mode] or (mode == "safe" and NS.SAFE_COLORS[slot % #NS.SAFE_COLORS + 1])
        or NS.QuestColor(qid)
end

-- Whether markers get a dark edge: in every mode but the default, so they stand out on any ground
function NS.MarkerEdge()
    local mode = NS.db and NS.db.markers and NS.db.markers.colors or "quest"
    return mode ~= "quest"
end

function NS.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33bbffQuestGPS|r " .. msg)
end

-- Each character's data lives in the account file by GUID: characters can share a name, and with it the client's
-- per-character file. UnitGUID("player") is nil at ADDON_LOADED on a fresh login, so the data is found again at
-- PLAYER_LOGIN, when other files already hold its subtables: the saved entries are copied into them.
local function claimCharData()
    local guid = UnitGUID("player")
    local saved = guid and NS.db.chars[guid]
    if saved and saved ~= NS.charDB then
        for k, v in pairs(saved) do
            local live = NS.charDB[k]
            if type(v) == "table" and type(live) == "table" then
                for key, value in pairs(v) do live[key] = value end
            else
                NS.charDB[k] = v
            end
        end
    end
    if guid then NS.db.chars[guid] = NS.charDB end
end

NS.On("ADDON_LOADED", function(name)
    if name == addonName then
        QuestGPSDB = QuestGPSDB or {}
        QuestGPSDB.chars = QuestGPSDB.chars or {}
        NS.db, NS.charDB = QuestGPSDB, {}
        claimCharData()
        NS.charDB.daily = NS.charDB.daily or {}
        NS.Fire("QGPS_DB_READY")
    end
end)

NS.On("PLAYER_LOGIN", function()
    claimCharData()
    NS.Player.Init()
end)

-- What other addons may use (docs/MODULES.md, "Other Addons"), looked up at use time; nothing else of QuestGPS's is
-- theirs to touch. `version` goes up when something is added.
local API = { version = 3 }
NS.API = API

-- What the quests in the log and the route have to do on instance map `mapId` (NS.Objectives.InInstance)
function API.InstanceObjectives(mapId)
    return NS.InstanceObjectives(mapId)
end

-- Runs fn() whenever InstanceObjectives may answer differently: the log or its progress, the focus, the route, or
-- where to go (an item got, a reputation step reached)
function API.OnInstanceObjectivesChanged(fn)
    local function Call() fn() end
    NS.On("QGPS_STATE_CHANGED", Call)
    NS.On("QGPS_FOCUS_CHANGED", Call)
    NS.On("QGPS_ROUTE_CHANGED", Call)
    NS.On("QGPS_MARKERS_CHANGED", Call)
end

-- Whether QuestGPS's tracker shows inside dungeons (on, and not set to fold or hide there)
function API.TrackerInDungeon()
    local s = NS.db and NS.db.tracker
    return (s and s.enabled ~= false and s.inDungeon ~= "hide" and s.inDungeon ~= "minimize") and true or false
end

-- A card on top of QuestGPS's tracker (NS.TrackerFrame.AddCard), and redrawing the cards
function API.AddCard(fn)
    NS.TrackerFrame.AddCard(fn)
end
function API.RefreshCards()
    NS.TrackerFrame.RefreshCards()
end

-- Where a spawn inside an instance is from the player's map level (NS.AddLevelHook)
function API.AddLevelHook(fn)
    NS.AddLevelHook(fn)
end

-- An addon that guides inside instances says while it does: fn() returns true while its arrow leads, and QuestGPS's
-- arrow and its button step aside. covers(id), when given, returns true for an InstanceObjectives entry's id that
-- the guide leads to itself, and the route card leaves that stop to it.
function API.SetInstanceGuide(fn, covers)
    NS.instanceGuide, NS.instanceCovers = fn, covers
end

-- Whether the route (zone route, chain or focus) has a stop still to do inside instance map `mapId`
function API.RouteLeadsInto(mapId)
    local inst = NS.Data.instances and NS.Data.instances[mapId]
    return (inst and NS.Router.LeadsInto(NS.Player.state, inst[4])) or false
end

-- The guide's covered stops changed: the tracker draws the route card again
function API.InstanceStopsChanged()
    NS.TrackerFrame.RefreshSoon()
end

-- What a server module (docs/MODULES.md) may use: QuestGPS's data to read, by the layouts in Fields.lua
-- (docs/DATA.md), and to change only through Patch; its hooks through Provide; Changed to say what changed; and the
-- queries and actions below. `version` goes up when something is added. Looked up when used, so load order doesn't
-- matter.
local Module = { version = 4 }
NS.Module = Module

-- The data and its layouts, to read (Patch changes them). Set at load: NS.Data's tables are filled after Core.
-- (Options: the options window's page list and builders, for a module's page: Options.PAGES, Section, Check, ...)
local READ = { Data = true, Q = true, NPC = true, OBJ = true, ITEM = true, QF = true, STATUS = true, Options = true }
setmetatable(Module, { __index = function(_, k)
    return (READ[k] and NS[k]) or (k == "REASON" and NS.Availability and NS.Availability.REASON) or nil
end })

-- The character's state as QuestGPS reads it (NS.Player.state: level, race, class, log, rewarded, ...), to read
function Module.State()
    return NS.Player.state
end

-- Game events and QuestGPS's messages (QGPS_DB_READY, QGPS_STATE_CHANGED), as NS.On
function Module.On(event, fn)
    NS.On(event, fn)
end

function Module.Print(msg)
    NS.Print(msg)
end

-- Hooks, by kind (MODULES.md has what each fn is asked and how answers combine)
local PROVIDERS = {
    verdict = function(fn) NS.Availability.AddVerdict(fn) end,
    pickupFilter = function(fn) NS.Router.AddPickupFilter(fn) end,
    badge = function(fn) NS.AddQuestBadge(fn) end,
    repLock = function(fn) NS.Router.AddRepLock(fn) end,
    heldCount = function(fn) NS.Player.AddHeldCount(fn) end,
    flightTime = function(fn) NS.Travel.AddFlightTime(fn) end,
    teleports = function(fn) NS.Travel.AddTeleports(fn) end,
    shortcuts = function(fn) NS.Travel.AddShortcuts(fn) end,
    debugLine = function(fn) NS.AddDebugLine(fn) end,
    trackerSection = function(fn) NS.TrackerFrame.AddSection(fn) end,
    menuOption = function(fn) NS.TrackerFrame.AddMenuOption(fn) end,
}
function Module.Provide(kind, fn)
    local add = PROVIDERS[kind]
    if not add then
        error("QuestGPS.Module.Provide: no kind " .. tostring(kind), 2)
    end
    add(fn)
end

-- Changing the data. QuestGPS keeps what's derived from it in step: a quest's previous chain quests follow the
-- quests that lead on to it, and what's offered is worked out again (call Changed("data") once done).
local Patch = {}
Module.Patch = Patch

-- Sets fields of quest `qid` ({ [NS.Q field] = value }); true when any changed
function Patch.Quest(qid, fields)
    local quests, Q = NS.Data.quests, NS.Q
    local q = quests[qid]
    local changed = false
    for field, value in pairs(q and fields or {}) do
        if q[field] ~= value then
            -- the quest it leads straight on to moved: listed under the new one's previous chain quests instead
            if field == Q.NEXT_CHAIN then
                local old = quests[q[field] or 0] and quests[q[field]][Q.PREV_CHAIN]
                for i = #(old or {}), 1, -1 do
                    if old[i] == qid then table.remove(old, i) end
                end
                if old and not old[1] then quests[q[field]][Q.PREV_CHAIN] = nil end
                local target = quests[value]
                if target then
                    target[Q.PREV_CHAIN] = target[Q.PREV_CHAIN] or {}
                    table.insert(target[Q.PREV_CHAIN], qid)
                end
            end
            q[field] = value
            changed = true
        end
    end
    return changed
end

-- Adds a record for quest `qid`, one the data doesn't have (a server's own quest), named `name`, with `fields`
-- set as Patch.Quest sets them; true when added, false when the data already has it
function Patch.AddQuest(qid, name, fields)
    local quests, Q = NS.Data.quests, NS.Q
    local add = quests[qid] == nil
    if add then
        quests[qid] = { [Q.NAME] = name, [Q.LEVEL] = -1, [Q.MIN_LEVEL] = 0, [Q.MAX_LEVEL] = 0, [Q.SORT] = 0,
            [Q.RACES] = 0, [Q.CLASSES] = 0, [Q.FLAGS] = 0 }
        Patch.Quest(qid, fields or {})
        NS.Objectives.Forget(qid)
    end
    return add
end

-- Adds an area to explore, for a quest's field Q.TRIGGERS: continent `map`, world point (x, y) and a radius in
-- yards; returns its id
local lastTrigger = 0
function Patch.Trigger(map, x, y, radius)
    lastTrigger = lastTrigger - 1
    NS.Data.triggers[lastTrigger] = { map, x, y, radius }
    return lastTrigger
end

-- Adds a creature ("n") or object ("o") as one of quest `qid`'s givers
function Patch.AddStarter(qid, kind, id)
    local q, Q = NS.Data.quests[qid], NS.Q
    local field = kind == "n" and Q.START_NPCS or Q.START_OBJECTS
    if q then
        q[field] = q[field] or {}
        table.insert(q[field], id)
    end
end

-- Places spawns for a creature or object (NS.Spawns.Add): kind "n" or "o", its id and name, a continent map and
-- its points { x1, y1, ... } in world yards, and whether it's a quest giver
function Patch.Spawns(kind, id, name, map, points, questGiver)
    NS.Spawns.Add(kind, id, name, map, points, questGiver)
end

-- Something QuestGPS depends on changed outside it:
-- "data": quest records or spawns (after Patch): what's offered, the markers and the route are worked out again;
-- "items": a store of items it counts (a "heldCount" provider), as a bag update does;
-- "travel": warps, flights or shortcuts: travel and the route are worked out again;
-- "route": a setting that changes what the route picks up: planned again at once;
-- "display": a setting that changes what's shown: markers and the tracker are drawn again.
function Module.Changed(kind)
    if kind == "data" then
        NS.Availability.Reset()
        NS.MapPins.Invalidate()
    elseif kind == "items" then
        NS.Objectives.ItemsChanged()
    elseif kind == "travel" then
        NS.RouteView.TravelChanged()
        NS.Router.Soon(nil, true)
    elseif kind == "route" then
        if NS.Router.active then NS.Router.Update(true) end
    elseif kind == "display" then
        NS.MapPins.Invalidate()
        if WorldMapFrame:IsShown() then NS.MapPins.Draw() end
        NS.TrackerFrame.Refresh()
    else
        error("QuestGPS.Module.Changed: no kind " .. tostring(kind), 2)
    end
end

-- Queries
function Module.CanTake(qid) return NS.Availability.CanTake(NS.Player.state, qid) end
function Module.Targets(qid) return NS.Objectives.Targets(qid) end
function Module.Sources(t) return NS.Objectives.Sources(t) end
function Module.Step(qid, i) return NS.Objectives.Step(NS.Player.state, qid, i) end
function Module.PlayerPosition() return NS.Position.Player() end
function Module.Distance(x1, y1, x2, y2) return NS.Route.Distance(x1, y1, x2, y2) end
function Module.WingAt(map, x, y) return NS.Spawns.WingAt(map, x, y) end
function Module.IsPlannedPickup(qid) return NS.Router.IsPlannedPickup(qid) end
function Module.Skipping() return NS.Automation.Skipping() end
function Module.Chain(qid) return NS.ZoneQuests.Chain(NS.Player.state, qid) end
function Module.FirstStep(qid) return NS.ZoneQuests.FirstStep(NS.Player.state, qid) end
-- the focused quest and the Upcoming quest it's a step to, or nil
function Module.Focused() return NS.Tracker.focus, NS.Tracker.goal end
-- the quest a chain route leads to, while one runs
function Module.RouteGoal() return NS.Router.active and NS.Router.goal or nil end

-- Actions
function Module.Focus(qid, goal) NS.Tracker.SetFocus(qid, goal) end
function Module.StopRoute() NS.Router.Stop() end
function Module.StartChain(goal) NS.Router.StartChain(goal) end
function Module.CanQueue(wing) return NS.Travel.CanQueue(wing) end
function Module.QueueWing(wing) return NS.Travel.Queue(wing) end
function Module.RefreshTracker() NS.TrackerFrame.Refresh() end
