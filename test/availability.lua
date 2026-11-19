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

-- An Invitation, of Sorts... starts Drakuru's chain from the Unliving Choker
Expect("12631 open at 76", Character("Human", "WARRIOR", 76), 12631, true, nil)
-- Come the Drak'Tharon way (Darkness Calling to Suit Up!), the Choker's opening is skipped: its Dressing Down is
-- locked out by Suit Up!
local drakTharon = { [12238] = true, [12633] = true, [12638] = true, [12643] = true, [12649] = true, [12661] = true,
    [12669] = true, [12677] = true, [12676] = true }
Expect("12631 skipped after the other opening", Character("Human", "WARRIOR", 76, drakTharon,
    { [12713] = S.INCOMPLETE }), 12631, false, R.NEXT_CHAIN)
-- Betrayal in the log alone puts the character past the chain's start too
Expect("12631 skipped with 12713 in the log", Character("Human", "WARRIOR", 76, {}, { [12713] = S.INCOMPLETE }),
    12631, false, R.NEXT_CHAIN)
-- One opening done doesn't hide an unrelated chain start: Darkness Calling still opens after Cleansing Drak'Tharon
Expect("12633 open after 12238", Character("Human", "WARRIOR", 76, { [12238] = true }), 12633, true, nil)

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

-- Givers that attack the character's faction give them nothing: The Enchanted Glade has no race limit, but its
-- giver is a Darnassian sentinel, so a troll can't get it and a night elf can
local troll, elf = Character("Troll", "WARRIOR", 11), Character("NightElf", "WARRIOR", 11)
local glade = NS.Data.quests[937]
check("sentinel attacks horde", not A.Friendly(troll, 3519) and A.Friendly(elf, 3519))
check("no giver for horde", not A.HasGiver(troll, glade) and A.HasGiver(elf, glade))
-- An NPC both sides can talk to (no side in the data) is friendly to either
local neutral
for id, n in pairs(NS.Data.npcs) do
    if not neutral and n[NS.NPC.SIDE] == nil and n[NS.NPC.QUEST_GIVER] == 1 then neutral = id end
end
check("neutral giver", A.Friendly(troll, neutral) and A.Friendly(elf, neutral), neutral)
-- So the troll gets no marker for it, and the night elf does
local opts = { greenRange = 5, lowRange = 100, upcomingLevels = 2 }
check("no horde marker", NS.Markers.Classify(troll, opts)[937] == nil and NS.Markers.Classify(elf, opts)[937] ~= nil)

-- A giver of a reputation faction won't talk below Neutral: the Kurenai's Puluu gives The Terror of Marshlight Lake
-- at Neutral or better, or before the faction is met, and nothing to someone Unfriendly
local kurenai = NS.Data.npcs[18009][NS.NPC.REP_FACTION]
local terror = NS.Data.quests[9902]
local human = Character("Human", "WARRIOR", 64)
local unmet = A.HasGiver(human, terror)
human.rep[kurenai] = 0
local neutralOk = A.HasGiver(human, terror)
human.rep[kurenai] = -1
check("unfriendly faction giver", kurenai == 978 and unmet and neutralOk and not A.HasGiver(human, terror)
    and not A.Friendly(human, 18009), kurenai)

-- A giver standing in a quest's phase: King Jokkum shows only once Forging an Alliance is taken, so You Can't Miss
-- Him stays closed while only Mending Fences is in the log
local fences = Character("Human", "WARRIOR", 80, { [13064] = true }, { [12915] = S.INCOMPLETE })
Expect("phased giver hidden", fences, 12966, false, R.CONDITIONS)
local forging = Character("Human", "WARRIOR", 80, { [13064] = true, [12915] = true }, { [12924] = S.INCOMPLETE })
Expect("phased giver shown", forging, 12966, true)

-- A quest only an Alliance-only item starts is the Alliance's: the Moss-twined Heart drops for a night elf, not a
-- blood elf
Expect("item quest for the alliance", Character("NightElf", "WARRIOR", 12), 927, true)
Expect("item quest not for the horde", Character("BloodElf", "WARRIOR", 12), 927, false, R.RACE)
