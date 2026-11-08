local _, NS = ...

-- Sounds when a quest in the log moves on: a quest ready to turn in, an objective done, or progress on one. Each
-- log read is compared with the last; only the most important change of a read plays.

local SND = {}
NS.Sounds = SND

-- A sound is a client sound name (PlaySound) or a file (PlaySoundFile)
SND.LIST = {
    { value = "off", text = "Off" },
    { value = "peon", text = "Job's Done", file = "Sound\\Creature\\Peon\\PeonBuildingComplete1.wav" },
    { value = "quest", text = "Quest Chime", name = "igQuestListComplete" },
    { value = "levelup", text = "Level Up", name = "LEVELUPSOUND" },
    { value = "ready", text = "Ready Check", name = "ReadyCheck" },
    { value = "warning", text = "Raid Warning", name = "RaidWarning" },
    { value = "ping", text = "Map Ping", name = "MapPing" },
    { value = "auction", text = "Auction Bell", name = "AuctionWindowOpen" },
    { value = "tick", text = "Tick", name = "igMainMenuOptionCheckBoxOn" },
    { value = "page", text = "Page Turn", name = "igQuestLogOpen" },
}
local BY_VALUE = {}
for _, s in ipairs(SND.LIST) do
    BY_VALUE[s.value] = s
end

SND.defaults = { questComplete = "off", objectiveComplete = "off", progress = "off" }

function SND.Play(value)
    local s = BY_VALUE[value]
    if s and s.file then
        PlaySoundFile(s.file)
    elseif s and s.name then
        PlaySound(s.name)
    end
end

-- What changed between two reads of the log: "questComplete" when a quest in both turned ready to turn in,
-- "objectiveComplete" when an objective line turned done, "progress" when a line's count moved. Quests only in
-- the new read (just taken) don't count.
function SND.Change(before, after)
    local change
    for qid, now in pairs(after) do
        local was = before[qid]
        if was and now.status == NS.STATUS.COMPLETE and was.status ~= NS.STATUS.COMPLETE then
            change = "questComplete"
        elseif was and change ~= "questComplete" then
            for j, line in ipairs(now.lines) do
                local old = was.lines[j]
                if old and line.done and not old.done then
                    change = "objectiveComplete"
                elseif old and line.text ~= old.text and not change then
                    change = "progress"
                end
            end
        end
    end
    return change
end

-- The log as Change compares it
function SND.Snapshot(state)
    local out = {}
    for qid, status in pairs(state.log) do
        out[qid] = { status = status, lines = state.objectives[qid] or {} }
    end
    return out
end

local last
NS.On("QGPS_STATE_CHANGED", function()
    local now = SND.Snapshot(NS.Player.state)
    local change = last and SND.Change(last, now)
    if change then
        SND.Play(NS.db.sounds[change])
    end
    last = now
end)

NS.On("QGPS_DB_READY", function()
    NS.db.sounds = NS.db.sounds or {}
    for k, v in pairs(SND.defaults) do
        if NS.db.sounds[k] == nil then
            NS.db.sounds[k] = v
        end
    end
end)
