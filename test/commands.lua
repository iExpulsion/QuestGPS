-- Slash commands: /qgps why finds a quest by its ID or its name, in any case and with or without quotes

NS.Fire("ADDON_LOADED", "QuestGPS")
function GetQuestGreenRange() return 5 end
local said = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) said[#said + 1] = msg end }
local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives = {}, {}, {}

local function Why(arg)
    said = {}
    SlashCmdList.QUESTGPS("why " .. arg)
    return said[1] or ""
end

-- By ID, by name in another case, and by name in double or single quotes
check("why by id", Why("783"):find("A Threat Within (783)", 1, true) ~= nil, Why("783"))
check("why by name", Why("a threat within"):find("(783)", 1, true) ~= nil)
check("why quoted", Why("\"A Threat Within\""):find("(783)", 1, true) ~= nil, Why("\"A Threat Within\""))
check("why single quoted", Why("'A Threat Within'"):find("(783)", 1, true) ~= nil)

-- /qgps debug perf: recording, then the report: the time recorded and slowest frame, each addon's memory made per
-- minute (only growth counts), and QuestGPS's handlers by the time they took
local clock = 100
function GetTime() return clock end
ADDON_MEMORY = { { "QuestGPS", 1000 }, { "OtherAddon", 500 } }
said = {}
SlashCmdList.QUESTGPS("debug perf")
local recording = NS.perf ~= nil
NS.Fire("QGPS_STATE_CHANGED")
local watch
for _, f in ipairs(CREATED_FRAMES) do
    watch = f.scripts.OnUpdate and f.shown == true and f or watch
end
ADDON_MEMORY[1][2], ADDON_MEMORY[2][2] = 1300, 400
watch.scripts.OnUpdate(watch, 0.05)
clock = clock + 1
watch.scripts.OnUpdate(watch, 1)
clock = 160
said = {}
SlashCmdList.QUESTGPS("debug perf")
local report = table.concat(said, "\n")
check("perf records", recording and NS.perf == nil and report:find("Recorded 60 s; slowest frame 1000 ms.", 1, true)
    and report:find("QuestGPS: 300 KB", 1, true) and report:find("OtherAddon: 0 KB", 1, true)
    and report:find("QGPS_STATE_CHANGED Mock.lua:1", 1, true), report)
GetTime = function() return 0 end

-- It also says what QuestGPS has read of the quest and the ones before it, and where focus would start: Kobold Camp
-- Cleanup (7) with A Threat Within (783) in the log
st.log = { [783] = NS.STATUS.INCOMPLETE }
Why("7")
check("why reads the log", said[2] and said[2]:find("7 not taken; before it: 783 in the log, status 3", 1, true) ~= nil,
    said[2])
check("why names the first step", said[3] and said[3]:find("first step to it: 783", 1, true) ~= nil, said[3])
st.log = {}
