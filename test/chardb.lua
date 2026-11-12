-- The per-character file follows the character GUID: one left by another character with this name (a deleted
-- character's name reused) is reset at load, this character's own is kept, and either way it's stamped.

QuestGPSCharDB = { guid = "0x00000000000000B0", daily = { [9000] = 1 }, pinned = { [1] = true } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("other character's file reset:", tostring(NS.charDB.daily[9000] == nil and not (NS.charDB.pinned and NS.charDB.pinned[1])))
print("stamped:", tostring(NS.charDB.guid == PLAYER_GUID and QuestGPSCharDB == NS.charDB))

QuestGPSCharDB = { guid = PLAYER_GUID, daily = { [9000] = 1 } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("own file kept:", tostring(NS.charDB.daily[9000] == 1))

QuestGPSCharDB = { daily = { [9000] = 1 } }
NS.Fire("ADDON_LOADED", "QuestGPS")
print("unstamped file adopted:", tostring(NS.charDB.daily[9000] == 1 and NS.charDB.guid == PLAYER_GUID))
