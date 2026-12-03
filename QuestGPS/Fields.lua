local _, NS = ...

-- Record layouts of NS.Data (tools/build.py writes them; docs/DATA.md describes them)
NS.Q = {
    NAME = 1, LEVEL = 2, MIN_LEVEL = 3, MAX_LEVEL = 4, SORT = 5, RACES = 6, CLASSES = 7, FLAGS = 8,
    START_NPCS = 9, START_OBJECTS = 10, START_ITEMS = 11, END_NPCS = 12, END_OBJECTS = 13,
    PREV = 14, PREV_CHAIN = 15, NEXT_CHAIN = 16, EXCLUSIVE = 17, BREADCRUMB_FOR = 18,
    SKILL = 19, SKILL_POINTS = 20, MIN_REP_FACTION = 21, MIN_REP_VALUE = 22, MAX_REP = 23,
    NPC_OBJECTIVES = 24, ITEM_OBJECTIVES = 25, TRIGGERS = 26, EVENT = 27, CONDITIONS = 28,
    SOURCE_ITEM = 29, POI = 30, TYPE = 31, ZONES = 32, SCRIPTED = 33, START_DURING = 34, ESCORT = 35, REP_GOAL = 36,
    DISGUISE = 37, POOL = 38, FOCUS = 39,
}

-- Quest types (QuestInfoID) that make a quest a dungeon or raid quest, and the world event and PvP types
NS.QUEST_TYPE = { DUNGEON = { [62] = true, [81] = true, [85] = true, [88] = true, [89] = true }, WORLD_EVENT = 82,
    PVP = 41 }
-- Quest sorts (field 5, positive: AreaTable IDs) of the battlegrounds: Alterac Valley, Warsong Gulch, Arathi Basin,
-- Eye of the Storm, Strand of the Ancients, Isle of Conquest. Some of their quests carry no PvP type or flag
-- (Proving Grounds), so being filed under one makes a quest PvP.
NS.BATTLEGROUND_SORTS = { [2597] = true, [3277] = true, [3358] = true, [3820] = true, [4384] = true, [4710] = true }
-- Quest sorts (field 5, negative: QuestSort.dbc) of holidays and world events
NS.EVENT_SORTS = { [-22] = true, [-41] = true, [-364] = true, [-366] = true, [-369] = true, [-370] = true,
    [-374] = true, [-375] = true, [-376] = true }
-- Quest sorts of professions (Herbalism, Fishing, Blacksmithing, Alchemy, Leatherworking, Engineering, Tailoring,
-- Cooking, First Aid, Inscription, Jewelcrafting), and the profession skill lines (SkillLine.dbc) a quest can require
NS.PROFESSION_SORTS = { [-24] = true, [-101] = true, [-121] = true, [-181] = true, [-182] = true, [-201] = true,
    [-264] = true, [-304] = true, [-324] = true, [-371] = true, [-373] = true }
NS.PROFESSION_SKILLS = { [129] = true, [164] = true, [165] = true, [171] = true, [182] = true, [185] = true,
    [186] = true, [197] = true, [202] = true, [333] = true, [356] = true, [393] = true, [755] = true, [773] = true }

NS.QF = {
    DAILY = 1, WEEKLY = 2, REPEATABLE = 4, SEASONAL = 8, MONTHLY = 16, TIMED = 32, AUTOCOMPLETE = 64,
    TRACKING = 128, UNAVAILABLE = 256, DUNGEON_FINDER = 512, EXPLORE = 1024, PVP = 2048, CAST = 4096,
    AUTO_ACCEPT = 8192, NO_GIVER_MARKER = 16384, EVENT_LINE = 32768,
}

NS.NPC = { NAME = 1, SUBNAME = 2, MIN_LEVEL = 3, MAX_LEVEL = 4, SPAWNS = 5, QUEST_GIVER = 6, EVENT_SPAWNS = 7,
    SPAWN_ZONES = 8, SIDE = 9, SPAWN_HEIGHTS = 10, BAIT = 11, NOTE = 12, SUMMONED_BY = 13, PATROLS = 14, REP_FACTION = 15,
    LED_TO = 16, USED_ON = 17, CALLED_BY = 18 }
NS.OBJ = { NAME = 1, TYPE = 2, SPAWNS = 3, EVENT_SPAWNS = 4, SPAWN_ZONES = 5, SPAWN_HEIGHTS = 6, LOCK = 7, RESPAWN = 8 }
NS.ITEM = { NAME = 1, DROPS = 2, OBJECTS = 3, CONTAINERS = 4, VENDORS = 5, STARTS_QUEST = 6, MADE_FROM = 7,
    REWARDED_BY = 8, USE_NEEDS = 9, CRAFT = 10, GATHER = 11, MAILED = 12, LOOT_NEEDS = 13, USE_ZONES = 14 }
NS.TRIGGER = { MAP = 1, X = 2, Y = 3, RADIUS = 4 }

-- Quest status the way the server's GetQuestStatus reports it
NS.STATUS = { NONE = 0, COMPLETE = 1, INCOMPLETE = 3, FAILED = 5, REWARDED = 6 }

-- Race and class bits of AllowableRaces / AllowableClasses, by UnitRace / UnitClass file name
NS.RACE_BIT = {
    Human = 1, Orc = 2, Dwarf = 4, NightElf = 8, Scourge = 16, Tauren = 32, Gnome = 64, Troll = 128,
    BloodElf = 512, Draenei = 1024,
}
NS.CLASS_BIT = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32, SHAMAN = 64, MAGE = 128,
    WARLOCK = 256, DRUID = 1024,
}
NS.RACE_ID = {
    Human = 1, Orc = 2, Dwarf = 3, NightElf = 4, Scourge = 5, Tauren = 6, Gnome = 7, Troll = 8,
    BloodElf = 10, Draenei = 11,
}
NS.CLASS_ID = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, DEATHKNIGHT = 6, SHAMAN = 7, MAGE = 8,
    WARLOCK = 9, DRUID = 11,
}
