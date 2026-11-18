-- The game adapter: quest log, completed quests, skills, reputation and dailies read into the state

local S = NS.STATUS
NS.charDB = { daily = { [9000] = os.time() + 3600, [9001] = os.time() - 10 } }
function time() return os.time() end
function UnitRace() return "Human", "Human" end
function UnitClass() return "Paladin", "PALADIN" end
function UnitLevel() return 12 end
local logRows = {
    { "Elwynn Forest", nil, nil, nil, 1 },
    { "Kobold Camp Cleanup", 2, nil, nil, nil, nil, nil, nil, 7 },
    { "Brotherhood of Thieves", 4, nil, nil, nil, nil, 1, nil, 18 },
    { "A Failed One", 4, nil, nil, nil, nil, -1, nil, 33 },
}
function GetNumQuestLogEntries() return #logRows end
function GetNumQuestLeaderBoards(i) return i == 2 and 1 or 0 end
function GetQuestTimers() return end
function GetTime() return 100 end
function GetQuestLogLeaderBoard() return "Kobold Vermin slain: 3/8", "monster", nil end
function GetQuestLogTitle(i) return unpack(logRows[i], 1, 9) end
function GetQuestsCompleted(t) t[783] = true end
local skillRows = { { "Professions", 1 }, { "Tailoring", nil, nil, 75 }, { "Not In Data", nil, nil, 5 } }
function GetNumSkillLines() return #skillRows end
function GetSkillLineInfo(i) return unpack(skillRows[i], 1, 4) end
function GetFactionInfoByID(id)
    if id == 21 then
        return "Booty Bay", "", 5, 3000, 9000, 4200
    end
    return nil
end

local P = NS.Player
P.ReadIdentity()
WATCHED[3] = 1
P.ReadLog()
WATCHED = {}
P.ReadCompleted()
P.ReadSkills()
P.ReadReputation()
P.ReadDailies()
local st = P.state

-- Race, class and level
check("identity", st.level == 12 and st.race == NS.RACE_BIT.Human and st.class == NS.CLASS_BIT.PALADIN)
-- Headers are skipped; complete and failed entries are told apart
check("log", st.log[7] == S.INCOMPLETE and st.log[18] == S.COMPLETE and st.log[33] == S.FAILED)
check("completed", st.rewarded[783] == true)
-- Each quest keeps its log index, title, level and the zone heading above it, in log order
local e = st.entries[18]
check("log entries", e and e.index == 3 and e.title == "Brotherhood of Thieves" and e.header == "Elwynn Forest"
    and st.order[1] == 7 and st.order[3] == 33)
-- ...and whether the game tracks it (the Quest Log's Track button): Brotherhood of Thieves is, Kobold Camp Cleanup not
check("tracked from the log", e.tracked == true and st.entries[7].tracked == false)
-- Objective lines are kept per quest, unfinished unless the game says so
local obj = st.objectives[7] and st.objectives[7][1]
check("objective lines", obj and obj.type == "monster" and obj.done == false and obj.text:find("3/8", 1, true) ~= nil
    and #st.objectives[18] == 0)
-- Reading a log with nothing changed keeps the state as read and says so (QUEST_LOG_UPDATE then tells no one: busy
-- cities send it many times a second, and each change prices the arrow's trip again); a new objective count or a
-- quest untracked is a change
check("tracking dropped is a change", P.ReadLog() == true and st.entries[18].tracked == false)
local logBefore, objectivesBefore = st.log, st.objectives
check("same log", P.ReadLog() == false and st.log == logBefore and st.objectives == objectivesBefore)
-- An unchanged log is read again with no garbage (after a warm-up), many times a second as it comes
P.ReadLog()
collectgarbage("collect")
collectgarbage("stop")
local was = collectgarbage("count")
for _ = 1, 1000 do P.ReadLog() end
local garbage = collectgarbage("count") - was
collectgarbage("restart")
check("same log makes no garbage", garbage < 1, garbage)
-- A line QuestGPS marked done itself (an item already held while the log still reads 0/1) is no change
st.objectives[7][1].done = true
check("held item line no change", P.ReadLog() == false and st.objectives == objectivesBefore)
st.objectives[7][1].done = false
local readCount = GetQuestLogLeaderBoard
function GetQuestLogLeaderBoard() return "Kobold Vermin slain: 4/8", "monster", nil end
check("new count", P.ReadLog() == true and st.objectives[7][1].text:find("4/8", 1, true) ~= nil)
GetQuestLogLeaderBoard = readCount
P.ReadLog()
-- Skills are matched by name to the IDs quests use
check("skills", st.skills[197] == 75)
-- Factions quests ask about are read by ID; the rest are left out
check("reputation", st.rep[21] == 4200 and st.rep[59] == nil, tostring(st.rep[21]))
-- An expired daily is dropped, a current one kept
check("dailies", st.dailyDone[9000] == true and st.dailyDone[9001] == nil and NS.charDB.daily[9001] == nil)
-- Turn-in by quest log title marks the quest rewarded at once
check("turn-in", P.FindLogQuest("Kobold Camp Cleanup") == 7)
P.OnTurnIn(7)
check("turned in", st.rewarded[7] == true)
-- Init reads the completed quests the client already has, since QUEST_QUERY_COMPLETE may never come
local queried = false
function QueryQuestsCompleted() queried = true end
st.rewarded = {}
P.Init()
check("completed read at init", queried and P.state.rewarded[783] == true)
