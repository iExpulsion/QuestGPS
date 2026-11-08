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
