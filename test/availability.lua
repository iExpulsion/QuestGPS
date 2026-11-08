-- Availability on the real AzerothCore data: the Northshire chain, class, race and level gates,
-- and how long a full scan of the database takes.

local A, R, S = NS.Availability, NS.Availability.REASON, NS.STATUS

local function Character(race, class, level, rewarded, log)
    return {
        level = level, race = NS.RACE_BIT[race], class = NS.CLASS_BIT[class],
        rewarded = rewarded or {}, log = log or {}, skills = {}, rep = {}, events = {}, dailyDone = {},
    }
end

local function Expect(name, state, id, wantOk, wantReason)
    local ok, reason = A.CanTake(state, id)
    check(name, ok == wantOk and reason == wantReason, tostring(reason))
end

print("load seconds", LOAD_SECONDS)

local fresh = Character("Human", "WARRIOR", 1)
-- A Threat Within starts the Northshire chain
Expect("783 open to a new human", fresh, 783, true, nil)
-- Kobold Camp Cleanup needs A Threat Within first
Expect("7 needs 783", fresh, 7, false, R.PREVIOUS)
-- Orcs can't take Alliance quests
Expect("783 closed to orcs", Character("Orc", "WARRIOR", 1), 783, false, R.RACE)

local after783 = Character("Human", "WARRIOR", 2, { [783] = true })
-- Turning in 783 opens 7, 18 and 5261
Expect("7 after 783", after783, 7, true, nil)
Expect("18 after 783", after783, 18, true, nil)
Expect("5261 after 783", after783, 5261, true, nil)
-- 783 itself can't be taken twice
Expect("783 done", after783, 783, false, R.STATUS)

-- Eagan Peltskinner leads to Wolves Across the Border: holding 33 skips 5261
Expect("5261 skipped once 33 is taken", Character("Human", "WARRIOR", 2, { [783] = true }, { [33] = S.INCOMPLETE }),
    5261, false, R.NEXT_CHAIN)

-- Consecrated Letter is the paladin follow-up of 7
local after7 = { [783] = true, [7] = true }
Expect("3101 for a paladin", Character("Human", "PALADIN", 3, after7), 3101, true, nil)
Expect("3101 not for a warrior", Character("Human", "WARRIOR", 3, after7), 3101, false, R.CLASS)

-- Hotter than Hell needs level 68
Expect("10764 at level 60", Character("Human", "WARRIOR", 60, { [10763] = true }), 10764, false, R.LEVEL_LOW)

local t = os.clock()
local available = A.Available(fresh)
local seconds = os.clock() - t
local has783, tooHigh = false, 0
for _, id in ipairs(available) do
    if id == 783 then
        has783 = true
    end
    if (NS.Data.quests[id][NS.Q.MIN_LEVEL] or 0) > 1 then
        tooHigh = tooHigh + 1
    end
end
-- A new human sees 783 among the quests to pick up, and nothing above level 1
check("fresh human list has 783", has783, #available .. " quests")
check("fresh human list is level 1", tooHigh == 0, tooHigh)
print("full scan seconds", seconds)
