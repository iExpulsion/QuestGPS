-- Sides (Sides.lua, UI/SidesFrame.lua): quest lines that rule each other out, found from the data; the pick saved per
-- character or read from the quests done; the other sides' quests left out of routes and markers; one ask a session
-- when a route reaches a choice; and abandoning the other sides' quests in the log, last log line first

NS.Fire("ADDON_LOADED", "QuestGPS")
local SD, S = NS.Sides, NS.STATUS

local readAt = 0
local function State(fields)
    readAt = readAt + 1
    local st = { level = 70, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, log = {},
        objectives = {}, skills = {}, rep = {}, events = {}, dailyDone = {}, entries = {}, readAt = readAt }
    for k, v in pairs(fields or {}) do st[k] = v end
    return st
end

local aldor, i = SD.ChoiceOf(10551)
local _, j = SD.ChoiceOf(10552)
-- Aldor or Scryers is a choice of two sides, one quest each
check("aldor or scryers", aldor ~= nil and aldor.title == "Allegiance to the Aldor or Allegiance to the Scryers"
    and i ~= j, aldor and aldor.title)
-- Breadcrumbs to one quest are no choice
check("breadcrumbs left out", SD.ChoiceOf(11981) == nil)
-- Gnome or Goblin Engineering: the copies for each faction are one side
local eng = SD.ChoiceOf(3630)
check("copies merged", eng ~= nil and #eng.options == 2 and SD.ChoiceOf(3637) == eng, eng and #eng.options)

-- Frenzyheart or the Oracles: each side is the quests rewarding its tribe (Misc `sideLines`), not the quests both
-- tribes' chains lead through before the choice (Mischief in the Making)
local tribes, fi = SD.ChoiceOf(12582)
local _, oi = SD.ChoiceOf(12689)
local _, daily = SD.ChoiceOf(12703)
check("sholazar tribes", tribes ~= nil and fi ~= oi and daily == fi and SD.ChoiceOf(12535) == nil,
    tribes and tribes.title)
-- ...and nothing is asked before the choice quests can be taken
local early, asksEarly = State({ level = 76 }), 0
local function Count() asksEarly = asksEarly + 1 end
NS.On("QGPS_SIDE_NEEDED", Count)
SD.AskIfUndecided(early, 12703)
check("no ask before the choice", asksEarly == 0, asksEarly)

-- Orgrim's Hammer or The Skybreaker splits by faction: a Horde character has one side, so it's no choice for them
local horde = State()
local open = SD.State(horde, SD.ChoiceOf(13224))
check("faction split no choice", open == 1 and not SD.Excluded(horde, 13225), open)

-- Undecided, nothing is left out; a saved pick leaves the other side out, not its own
local st = State()
check("undecided", not SD.Excluded(st, 10552) and not SD.Excluded(st, 10551))
NS.charDB.sides[aldor.key] = "Allegiance to the Aldor"
SD.version = SD.version + 1
check("picked", SD.Excluded(st, 10552) and not SD.Excluded(st, 10551))
-- ...but a quest of the other side already in the log still counts
st.log[10552] = S.INCOMPLETE
check("in log kept", not SD.Excluded(st, 10552))
NS.charDB.sides[aldor.key] = nil
SD.version = SD.version + 1

-- A side the character has done a quest of is theirs without a pick
local done = State({ rewarded = { [10552] = true } })
local _, picked = SD.State(done, aldor)
check("picked by progress", picked == j and SD.Excluded(done, 10551), picked)

-- A rival reputation counts only a pick: with Gelkis Alliance in the log, Magram Alliance stays open (reputation can
-- lock at Exalted, so both can be done), and a pick for Magram turns the route's rival rule around
local saved = NS.Player.state
NS.Player.state = State({ log = { [1368] = S.INCOMPLETE }, rep = { [92] = 2000, [93] = -2000 } })
local rivals = SD.ChoiceOf(1367)
local before = NS.Router.RivalSide(1367)
for k, o in ipairs(rivals.options) do
    if o.faction == 93 then
        NS.charDB.sides[rivals.key] = o.label
        SD.version = SD.version + 1
        check("rival index", SD.ChoiceOf(1367) == rivals and select(2, SD.ChoiceOf(1367)) == k)
    end
end
check("rival pick decides", before and not NS.Router.RivalSide(1367) and NS.Router.RivalSide(1368))
NS.charDB.sides[rivals.key] = nil
SD.version = SD.version + 1
NS.Player.state = saved

-- A route reaching an undecided choice asks once a session
local asks = 0
NS.On("QGPS_SIDE_NEEDED", function() asks = asks + 1 end)
local ask = State({ rewarded = { [10211] = true } })
SD.AskIfUndecided(ask, 10551)
SD.AskIfUndecided(ask, 10552)
check("asked once", asks == 1, asks)

-- The other side's quests in the log, abandoned last log line first
local log = State({ log = { [10552] = S.INCOMPLETE, [10551] = S.INCOMPLETE },
    entries = { [10552] = { index = 3 }, [10551] = { index = 5 } } })
local others = SD.OthersInLog(log, aldor, i)
check("others in log", #others == 1 and others[1] == 10552, #others)
local selected, abandoned = {}, 0
function SelectQuestLogEntry(index) selected[#selected + 1] = index end
function SetAbandonQuest() end
function AbandonQuest() abandoned = abandoned + 1 end
local n = SD.Abandon(log, { 10551, 10552 })
check("abandoned last first", n == 2 and abandoned == 2 and selected[1] == 5 and selected[2] == 3)
-- The confirmation names them
check("confirm text", NS.SidesFrame.ConfirmText({ 10552 }):find("Allegiance to the Scryers", 1, true) ~= nil)
