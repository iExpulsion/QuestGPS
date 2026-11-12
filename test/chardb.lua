-- The per-character file follows the character GUID: one left by another character with this name (a deleted
-- character's name reused) is reset, at load or at PLAYER_LOGIN when the GUID isn't known at load (a fresh login),
-- this character's own is kept, and either way it's stamped.

QuestGPSCharDB = { guid = "0x00000000000000B0", daily = { [9000] = 1 }, collapsed = { Westfall = true } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("other character's file reset:", tostring(NS.charDB.daily[9000] == nil
    and not (NS.charDB.collapsed and NS.charDB.collapsed.Westfall)))
print("stamped:", tostring(NS.charDB.guid == PLAYER_GUID and QuestGPSCharDB == NS.charDB))

QuestGPSCharDB = { guid = PLAYER_GUID, daily = { [9000] = 1 } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("own file kept:", tostring(NS.charDB.daily[9000] == 1))

QuestGPSCharDB = { daily = { [9000] = 1 } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("unstamped file adopted:", tostring(NS.charDB.daily[9000] == 1 and NS.charDB.guid == PLAYER_GUID))

local me = PLAYER_GUID
PLAYER_GUID = nil
QuestGPSCharDB = { guid = "0x00000000000000B0", daily = { [9000] = 1 } }
NS.Fire("ADDON_LOADED", "QuestGPS")
local daily = NS.charDB.daily
print("unknown at load, kept:", tostring(daily[9000] == 1))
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
print("reset at login in place:", tostring(daily[9000] == nil and NS.charDB.daily == daily and NS.charDB.guid == me))
