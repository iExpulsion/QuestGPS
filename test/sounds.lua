-- Quest sounds: comparing two reads of the log finds a quest turned ready, an objective done or progress (the
-- most important wins, quests just taken don't count), and the picked sound plays on a state change

NS.Fire("ADDON_LOADED", "QuestGPS")
local SND, S = NS.Sounds, NS.STATUS
local played = {}
function PlaySound(name) played[#played + 1] = "sound:" .. name end
function PlaySoundFile(file) played[#played + 1] = "file:" .. file end

local function Read(status, lines)
    return { status = status, lines = lines }
end
local function Line(text, done)
    return { text = text, done = done }
end

local before = { [7] = Read(S.INCOMPLETE, { Line("Kobold Vermin slain: 3/8", false) }) }
-- One more kill is progress
check("progress", SND.Change(before, { [7] = Read(S.INCOMPLETE, { Line("Kobold Vermin slain: 4/8", false) }) })
    == "progress")
-- The last kill finishes the objective
check("objective done", SND.Change(before, { [7] = Read(S.INCOMPLETE, { Line("Kobold Vermin slain: 8/8", true) }) })
    == "objectiveComplete")
-- A quest turned ready wins over another quest's progress
local after = {
    [7] = Read(S.COMPLETE, { Line("Kobold Vermin slain: 8/8", true) }),
    [18] = Read(S.INCOMPLETE, { Line("Red Burlap Bandana: 2/12", false) }),
}
before[18] = Read(S.INCOMPLETE, { Line("Red Burlap Bandana: 1/12", false) })
check("quest done wins", SND.Change(before, after) == "questComplete")
-- A quest just taken, and a read with nothing new, play nothing
check("new quest quiet", SND.Change({}, { [33] = Read(S.INCOMPLETE, { Line("Gray Wolf slain: 0/10", false) }) }) == nil)
check("no change quiet", SND.Change(before, before) == nil)

-- On a state change the chosen sound plays: Job's Done is a file, Map Ping a client sound
NS.db.sounds.questComplete, NS.db.sounds.objectiveComplete = "peon", "ping"
local st = NS.Player.state
st.log, st.objectives = { [7] = S.INCOMPLETE }, { [7] = { Line("Kobold Vermin slain: 7/8", false) } }
NS.Fire("QGPS_STATE_CHANGED")
st.log, st.objectives = { [7] = S.INCOMPLETE }, { [7] = { Line("Kobold Vermin slain: 8/8", true) } }
NS.Fire("QGPS_STATE_CHANGED")
st.log = { [7] = S.COMPLETE }
NS.Fire("QGPS_STATE_CHANGED")
check("sounds played", played[1] == "sound:MapPing" and played[2] and played[2]:find("PeonBuildingComplete", 1, true),
    table.concat(played, ", "))
-- Off plays nothing
played = {}
SND.Play("off")
check("off silent", #played == 0)
