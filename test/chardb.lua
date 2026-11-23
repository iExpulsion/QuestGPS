-- Each character's data lives in the account file by GUID, so characters sharing a name (and the client's
-- per-character file) keep their own. With the GUID unknown at load (a fresh login), it's found at PLAYER_LOGIN and
-- copied into the tables other files already hold.

local me = PLAYER_GUID

-- with the GUID known at load, this character's saved data is used and another's is left alone
QuestGPSDB = { chars = { [me] = { daily = { [9000] = 1 } }, ["0x00000000000000B0"] = { daily = { [9001] = 1 } } } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("own data at load:", tostring(NS.charDB.daily[9000] == 1 and NS.charDB.daily[9001] == nil))
print("same table saved:", tostring(QuestGPSDB.chars[me] == NS.charDB))
print("other character kept:", tostring(QuestGPSDB.chars["0x00000000000000B0"].daily[9001] == 1))

-- a new character starts empty and is saved under its GUID
QuestGPSDB = { chars = { ["0x00000000000000B0"] = { daily = { [9001] = 1 } } } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("new character empty:", tostring(next(NS.charDB.daily) == nil and QuestGPSDB.chars[me] == NS.charDB))

-- with no GUID at load nothing is saved yet
PLAYER_GUID = nil
QuestGPSDB = { chars = { [me] = { daily = { [9000] = os.time() + 3600 }, taxi = { [2] = true } } } }
NS.Fire("ADDON_LOADED", "QuestGPS")
local daily = NS.charDB.daily
print("unknown at load, empty:", tostring(next(daily) == nil and QuestGPSDB.chars[me] ~= NS.charDB))
PLAYER_GUID = me
-- what the other login handlers need
function GetQuestGreenRange() return 5 end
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
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function InCombatLockdown() return false end
function GetQuestLogSpecialItemInfo() end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
WorldMapButton = CreateFrame()
WatchFrame = CreateFrame()
GameTooltip, ItemRefTooltip, WorldMapTooltip = CreateFrame(), CreateFrame(), CreateFrame()
NS.Fire("PLAYER_LOGIN")
-- at PLAYER_LOGIN the saved data fills the tables in place, and the live table is what's saved
print("filled at login in place:", tostring(daily[9000] ~= nil and NS.charDB.daily == daily
    and NS.charDB.taxi[2] == true and QuestGPSDB.chars[me] == NS.charDB))
