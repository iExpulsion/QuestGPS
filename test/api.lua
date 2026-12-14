-- QuestGPS.API, what other addons may use (docs/MODULES.md, "Other Addons"): the functions are all there, the
-- dungeon tracker setting is read for them, the change callback runs on each change that can alter the instance
-- objectives, and those come back in the documented shape. InstanceGPS's test mock (its
-- test/fixtures/questgps_mock.lua) stands in for this table, so a change here goes there too.

NS.Fire("ADDON_LOADED", "QuestGPS")
local API = QuestGPS.API
local S = NS.STATUS

-- Everything documented is there, and versioned
local names = { "InstanceObjectives", "OnInstanceObjectivesChanged", "TrackerInDungeon", "AddCard", "RefreshCards",
    "AddLevelHook", "SetInstanceGuide", "InstanceStopsChanged", "RouteLeadsInto" }
local missing = {}
for _, name in ipairs(names) do
    if type(API[name]) ~= "function" then missing[#missing + 1] = name end
end
check("api complete", #missing == 0 and API.version == 3, table.concat(missing, ", "))

-- The tracker in dungeons: shown unless it's off or set to fold or hide there
NS.db.tracker.enabled, NS.db.tracker.inDungeon = true, "show"
local shows = API.TrackerInDungeon()
NS.db.tracker.inDungeon = "hide"
local hides = API.TrackerInDungeon()
NS.db.tracker.inDungeon, NS.db.tracker.enabled = "show", false
local off = API.TrackerInDungeon()
NS.db.tracker.enabled = true
check("tracker in dungeon", shows == true and hides == false and off == false)

-- The change callback runs on the log, the focus and where to go changing (at least once each: a log or focus
-- change can bring a where-to-go change with it)
local calls = 0
API.OnInstanceObjectivesChanged(function() calls = calls + 1 end)
local function Calls(fn)
    calls = 0
    fn()
    return calls
end
check("changes reported", Calls(function() NS.Fire("QGPS_STATE_CHANGED") end) >= 1
    and Calls(function() NS.Fire("QGPS_FOCUS_CHANGED", 7) end) >= 1
    and Calls(function() NS.Objectives.StepsChanged() end) >= 1)

-- An entry inside Maraudon, in the documented shape: the fourth Khan's gem with three held
local st = NS.Player.state
local itemCount = GetItemCount
local held = { [17761] = 1, [17757] = 1, [17762] = 1, [17763] = 1 }
GetItemCount = function(id) return held[id] or 0 end
st.level, st.log = 48, { [7067] = S.INCOMPLETE }
st.objectives = { [7067] = { { text = "Amulet of Union: 0/1", type = "item", done = false } } }
st.entries = { [7067] = { index = 1, title = "The Pariah's Instructions" } }
local entry = API.InstanceObjectives(349)[1]
GetItemCount = itemCount
check("entry shape", entry ~= nil and entry.id == "7067:1" and entry.qid == 7067 and entry.index == 1
    and type(entry.title) == "string" and type(entry.text) == "string" and entry.kind == "objective"
    and #entry.points >= 2 and #entry.heights * 2 == #entry.points
    and entry.note == "Use Amulet of Spirits on Spirit of Maraudos" and entry.item == 17757
    and type(entry.where) == "string", tostring(entry and entry.where))

-- A route stop the instance guide covers, asked by its InstanceObjectives id; nothing is covered without a guide
local asked
API.SetInstanceGuide(function() return true end, function(id) asked = id return id == "7067:1" end)
local TF = NS.TrackerFrame
local coversObjective = TF.GuideCovers({ kind = "objective", qid = 7067, target = 1 }) and asked == "7067:1"
local coversTurnIn = TF.GuideCovers({ kind = "turnin", qid = 7067 })
local turnInAsked = asked
API.SetInstanceGuide(nil, nil)
check("guide covers", coversObjective and not coversTurnIn and turnInAsked == "7067:0"
    and not TF.GuideCovers({ kind = "objective", qid = 7067, target = 1 }))

-- The route leads into an instance while it has a stop still to do in there (or in one of its wings), not once
-- that stop is done or skipped, and not into another instance
local RV = NS.RouteView
local realShown = RV.ShownPlan
local inside = { kind = "turnin", qid = 7067, key = "in", inside = NS.Data.instances[349][4] }
local plan = { route = { inside }, skipped = {} }
RV.ShownPlan = function() return plan end
st.log = { [7067] = S.INCOMPLETE }
local leads = API.RouteLeadsInto(349)
local elsewhere = API.RouteLeadsInto(36)
plan.skipped["in"] = true
local skipped = API.RouteLeadsInto(349)
RV.ShownPlan = function() return nil end
local noPlan = API.RouteLeadsInto(349)
RV.ShownPlan = realShown
check("route leads into", leads and not elsewhere and not skipped and not noPlan)

-- QuestGPS.Module, what a server module may use (docs/MODULES.md): versioned, the data and layouts to read
local Module = QuestGPS.Module
check("module api", Module.version == 4 and Module.CanQueue ~= nil and Module.Patch.AddQuest ~= nil and Module.Patch.Trigger ~= nil and Module.Data == NS.Data and Module.Q == NS.Q and Module.REASON ~= nil
    and Module.Options == NS.Options)
-- Skipping follows the Hold to Skip key (Alt by default)
do
    local saved = IsAltKeyDown
    IsAltKeyDown = function() return 1 end
    local held = Module.Skipping()
    IsAltKeyDown = function() return nil end
    check("module skipping", held and not Module.Skipping())
    IsAltKeyDown = saved
end
-- every documented hook kind is taken, and one that isn't is refused
local kinds = { "verdict", "pickupFilter", "badge", "repLock", "heldCount", "flightTime", "teleports", "shortcuts",
    "debugLine", "trackerSection", "menuOption" }
local refused = {}
for _, kind in ipairs(kinds) do
    if not pcall(Module.Provide, kind, function() end) then refused[#refused + 1] = kind end
end
check("provide kinds", #refused == 0 and not pcall(Module.Provide, "nothing", function() end),
    table.concat(refused, ", "))
check("changed kinds refused", not pcall(Module.Changed, "nothing"))
-- a held count provided counts as held
local itemCount = GetItemCount
GetItemCount = function() return 0 end
Module.Provide("heldCount", function(item) return item == 990001 and 3 or nil end)
check("held count provided", NS.Player.Held(990001) == 3)
GetItemCount = itemCount
-- Patch.Quest moving the quest a chain leads to keeps the previous-chain lists in step
local Q = NS.Q
NS.Data.quests[990010] = { "Patch From" }
NS.Data.quests[990011] = { "Old Next", [Q.PREV_CHAIN] = { 990010 } }
NS.Data.quests[990012] = { "New Next" }
NS.Data.quests[990010][Q.NEXT_CHAIN] = 990011
local changed = Module.Patch.Quest(990010, { [Q.NEXT_CHAIN] = 990012 })
local unchanged = Module.Patch.Quest(990010, { [Q.NEXT_CHAIN] = 990012 })
check("patch chain", changed and not unchanged and NS.Data.quests[990011][Q.PREV_CHAIN] == nil
    and NS.Data.quests[990012][Q.PREV_CHAIN][1] == 990010)
-- a starter added is one of the quest's givers
Module.Patch.AddStarter(990010, "n", 990020)
check("patch starter", NS.Data.quests[990010][Q.START_NPCS][1] == 990020)
