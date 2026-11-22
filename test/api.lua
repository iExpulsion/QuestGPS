-- QuestGPS.API, what other addons may use (docs/MODULES.md, "Other Addons"): the functions are all there, the
-- dungeon tracker setting is read for them, the change callback runs on each change that can alter the instance
-- objectives, and those come back in the documented shape. InstanceGPS's test mock (its
-- test/fixtures/questgps_mock.lua) stands in for this table, so a change here goes there too.

NS.Fire("ADDON_LOADED", "QuestGPS")
local API = QuestGPS.API
local S = NS.STATUS

-- Everything documented is there, and versioned
local names = { "InstanceObjectives", "OnInstanceObjectivesChanged", "TrackerInDungeon", "AddCard", "RefreshCards",
    "AddLevelHook", "SetInstanceGuide" }
local missing = {}
for _, name in ipairs(names) do
    if type(API[name]) ~= "function" then missing[#missing + 1] = name end
end
check("api complete", #missing == 0 and API.version == 1, table.concat(missing, ", "))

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
    and entry.note == "Use Amulet of Spirits on Spirit of Maraudos" and entry.item == 17757)
