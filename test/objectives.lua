-- Objective markers on Elwynn: kill, loot and explore targets, finished objectives dropping out,
-- quest log lines matched by name or by order, and Blizzard's objective areas as the fallback

local O, K, S = NS.Objectives, NS.Objectives.KIND, NS.STATUS
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)

local function Char(log, objectives)
    return {
        level = 5, race = NS.RACE_BIT.Human, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, log = log,
        objectives = objectives or {}, skills = {}, rep = {}, events = {}, dailyDone = {},
    }
end

local function Marks(state, qid, kind)
    local n, sample = 0, nil
    for _, m in ipairs(O.Collect(state, elwynn, KEY, {})) do
        for _, e in ipairs(m.entries) do
            if e.qid == qid and e.kind == kind then
                n = n + 1
                sample = sample or m
            end
        end
    end
    return n, sample
end

-- Kobold Camp Cleanup: kill markers on the kobolds near Northshire, labelled with the log line
local open = Char({ [7] = S.INCOMPLETE }, { [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } } })
local n, m = Marks(open, 7, K.KILL)
check("kobold kill markers", n > 0 and m.sources["Kobold Vermin"] ~= nil, n)
check("kobold markers in northshire", m and m.x > 0.4 and m.x < 0.6 and m.y > 0.3 and m.y < 0.5, m and (m.x .. "," .. m.y))
check("log line shown", m and m.entries[1].text == "Kobold Vermin slain: 3/8")
-- A kill moves the count without the markers being made again: the tooltip reads the line as it is now
open.objectives[7][1].text = "Kobold Vermin slain: 4/8"
check("tooltip count current", m and O.EntryText(open, m.entries[1]) == "Kobold Vermin slain: 4/8",
    m and O.EntryText(open, m.entries[1]))
-- Finished objectives lose their markers
local done = Char({ [7] = S.INCOMPLETE }, { [7] = { { text = "Kobold Vermin slain: 8/8", type = "monster", done = true } } })
check("finished objective hidden", Marks(done, 7, K.KILL) == 0)
-- A line that doesn't start with the target's name is matched by its place among lines of its type
local renamed = Char({ [7] = S.INCOMPLETE }, { [7] = { { text = "Vermin culled: 8/8", type = "monster", done = true } } })
check("line matched by order", Marks(renamed, 7, K.KILL) == 0)
-- A finished quest only gets its turn-in marker
check("complete quest has no objective markers", Marks(Char({ [7] = S.COMPLETE }), 7, K.KILL) == 0)

-- Brotherhood of Thieves: Red Burlap Bandanas come from Defias Thugs, with the drop chance
local n2, m2 = Marks(Char({ [18] = S.INCOMPLETE }), 18, K.LOOT)
local thug = m2 and m2.sources["Defias Thug"]
check("bandana loot markers", n2 > 0 and type(thug) == "string" and thug:find("%%") ~= nil, tostring(thug))

-- The Fargodeep Mine: an explore marker at its area trigger
local n3, m3 = Marks(Char({ [62] = S.INCOMPLETE }), 62, K.EXPLORE)
check("fargodeep explore marker", n3 == 1 and m3.x > 0.3 and m3.x < 0.5 and m3.y > 0.7, m3 and (m3.x .. "," .. m3.y))

-- An objective whose target has no spawns falls back to its Blizzard objective area
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function Pack(v)
    local n = v + 20000
    local function c(i) return ALPHABET:sub(i + 1, i + 1) end
    return c(math.floor(n / 4096)) .. c(math.floor(n / 64) % 64) .. c(n % 64)
end
local area = Pack(-9460) .. Pack(60) .. Pack(-9470) .. Pack(70) .. Pack(-9450) .. Pack(80)
NS.Data.quests[900100] = { "Area Test", 5, 1, 0, 12, 0, 0, 0, { 1 }, [NS.Q.NPC_OBJECTIVES] = { { 29, 1, 0 } },
    [NS.Q.POI] = { { 0, 0, KEY - 1, 0, area } } }
local n4, m4 = Marks(Char({ [900100] = S.INCOMPLETE }), 900100, K.AREA)
check("objective area fallback", n4 == 1, n4)
-- ...centered on the area's points, near Goldshire
local gx, gy = NS.Spawns.ToZone(elwynn, -9460, 70)
check("area centered", m4 and math.abs(m4.x - gx) < 0.01 and math.abs(m4.y - gy) < 0.01)

-- With two quests in the log, every marker belongs to one quest: its entries are that quest's alone
local two = Char({ [7] = S.INCOMPLETE, [18] = S.INCOMPLETE }, {
    [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } },
    [18] = { { text = "Red Burlap Bandana: 2/12", type = "item", done = false } } })
local ownQuest, seen = true, {}
for _, mark in ipairs(O.Collect(two, elwynn, KEY, {})) do
    seen[mark.qid] = true
    for _, e in ipairs(mark.entries) do
        ownQuest = ownQuest and e.qid == mark.qid
    end
end
check("one quest per marker", ownQuest and seen[7] and seen[18])
-- A quest's color is the same each time it's asked for, and quests next to each other in ID differ
local c7, c8 = NS.QuestColor(7), NS.QuestColor(8)
check("quest colors", NS.QuestColor(7) == c7 and (c7[1] ~= c8[1] or c7[2] ~= c8[2] or c7[3] ~= c8[3]))

-- Markers of one quest never sit on top of each other: no two closer than the merge distance (a pack across a
-- grid line used to show as two markers side by side)
local kobolds = {}
for _, mark in ipairs(O.Collect(open, elwynn, KEY, {})) do
    if mark.qid == 7 then kobolds[#kobolds + 1] = mark end
end
local closest = math.huge
for i = 1, #kobolds do
    for j = i + 1, #kobolds do
        local dx, dy = kobolds[i].x - kobolds[j].x, kobolds[i].y - kobolds[j].y
        closest = math.min(closest, math.sqrt(dx * dx + dy * dy))
    end
end
check("no overlapping markers", #kobolds > 1 and closest >= O.CELL * 0.8, #kobolds .. " markers, closest " .. closest)

-- For InstanceGPS: a quest's open objectives inside an instance map come back with their spawn points there
NS.Data.npcs[900200] = { "Vault Keeper", nil, 30, 30, { [189] = Pack(100) .. Pack(200) .. Pack(110) .. Pack(210) },
    [NS.NPC.SPAWN_HEIGHTS] = { [189] = Pack(-12) .. Pack(30) } }
NS.Data.npcs[900201] = { "Vault Warden", nil, 30, 30, { [189] = Pack(50) .. Pack(60) } }
NS.Data.quests[900200] = { "Vault Test", 30, 25, 0, 12, 0, 0, 0, { 1 }, [NS.Q.END_NPCS] = { 900201 },
    [NS.Q.NPC_OBJECTIVES] = { { 900200, 2, 0 } } }
local inside = O.InInstance(Char({ [900200] = S.INCOMPLETE },
    { [900200] = { { text = "Vault Keeper slain: 0/2", type = "monster", done = false } } }), 189)
check("instance objective", #inside == 1 and inside[1].kind == "objective" and inside[1].qid == 900200
    and inside[1].text == "Vault Keeper slain: 0/2" and #inside[1].points == 4 and inside[1].points[1] == 100)
-- Each point has its height, for telling floors apart, and the entry an id that holds while the text changes
check("instance heights", #inside[1].heights == 2 and inside[1].heights[1] == -12 and inside[1].heights[2] == 30)
check("instance id", inside[1].id == "900200:1" and inside[1].index == 1)
-- A finished objective drops out, and another instance's map gets nothing
local doneInside = Char({ [900200] = S.INCOMPLETE },
    { [900200] = { { text = "Vault Keeper slain: 2/2", type = "monster", done = true } } })
check("instance objective done", #O.InInstance(doneInside, 189) == 0)
check("other instance empty", #O.InInstance(Char({ [900200] = S.INCOMPLETE }), 36) == 0)
-- A finished quest whose turn-in stands inside gets a turn-in entry there
local turnin = O.InInstance(Char({ [900200] = S.COMPLETE }), 189)
check("instance turn-in", #turnin == 1 and turnin[1].kind == "turnin" and turnin[1].points[1] == 50
    and turnin[1].text == "Turn In Vault Test" and turnin[1].id == "900200:0" and turnin[1].heights[1] == 0)

-- The Northern Pylon is done by a script when you choose the pylon's gossip: a marker on the pylon, and its
-- objective area 16 stays off since the pylon is placed
local ungoro = NS.Spawns.MapArea(202)
local pylon = Char({ [4285] = S.INCOMPLETE })
local uses, rings, at = 0, 0, nil
for _, mark in ipairs(O.Collect(pylon, ungoro, 202, {})) do
    if mark.qid == 4285 then
        uses = uses + (mark.kind == K.OBJECT and 1 or 0)
        rings = rings + (mark.kind == K.AREA and 1 or 0)
        at = mark.kind == K.OBJECT and mark or at
    end
end
check("pylon marker", uses == 1 and rings == 0 and at.entries[1].text == "Use Northern Crystal Pylon",
    uses .. " " .. rings .. " " .. tostring(at and at.entries[1].text))
-- ...and the tracker has a point for it
check("pylon point", #NS.Tracker.Points(pylon, 4285, 1) == 2 and not NS.Tracker.AreaOnly(pylon, 4285, 1))
-- ...and a route through Un'Goro makes the pylon a stop
local pylonStop = false
for _, s in ipairs(NS.Router.Build(pylon, ungoro, 202, -7100, -1100, {})) do
    pylonStop = pylonStop or (s.qid == 4285 and s.kind == "objective")
end
check("pylon route stop", pylonStop)
-- The Bait for Lar'korwi: he has no spawn, but the event his bait sends at Un'Goro Flat Rock, the bait's spell focus,
-- summons him, so the stop is at the rock, where the bait is used (not his summon spot 20 yards off, nor his
-- objective area)
local bait = Char({ [4292] = S.INCOMPLETE }, { [4292] = { { text = "Lar'korwi's Head: 0/1", type = "item", done = false } } })
local baitStop
for _, s in ipairs(NS.Router.Build(bait, ungoro, 202, -7100, -1100, {})) do
    baitStop = s.qid == 4292 and s.kind == "objective" and s or baitStop
end
check("summoned target placed", baitStop and NS.Route.Distance(baitStop.x, baitStop.y, -7198, -2425) < 5,
    baitStop and (baitStop.x .. "," .. baitStop.y))
-- ...and the stop says which bait to use there, the meat first since it leaves the carcass the mixture needs
check("bait note", baitStop and baitStop.note == "Use Preserved Threshadon Meat, Then Preserved Pheromone Mixture",
    baitStop and baitStop.note)

-- Toxic Tolerance counts a credit bunny no one spawns; the server credits it while fighting Venomhide Ravasaurs, so
-- the ravasaurs get its markers (tools/overrides.py)
local toxic = Char({ [13850] = S.INCOMPLETE }, { [13850] = { { text = "Splashed with Venomhide blood: 0/20",
    type = "monster", done = false } } })
local ravasaurs = 0
for _, mark in ipairs(O.Collect(toxic, ungoro, 202, {})) do
    ravasaurs = ravasaurs + ((mark.qid == 13850 and mark.sources["Venomhide Ravasaur"]) and 1 or 0)
end
check("credit from ravasaurs", ravasaurs > 0, ravasaurs)

-- They Grow Up So Fast: Venomhide Baby Teeth only come as rewards of the hatchling dailies, one title each for the
-- Horde and Alliance copies, so the line says so and the quest has nowhere to point while they're all that's left
local teeth = Char({ [13906] = S.INCOMPLETE }, { [13906] = {
    { text = "Venomhide Hatchling: 1/1", type = "item", done = true },
    { text = "Venomhide Baby Tooth: 3/20", type = "item", done = false },
    { text = "Runecloth: 20/20", type = "item", done = true },
    { text = "Rugged Leather: 20/20", type = "item", done = true } } })
teeth.race = NS.RACE_BIT.Orc
local tooth
for _, t in ipairs(O.Targets(13906)) do
    tooth = t.rewardedBy and t or tooth
end
check("tooth reward only", tooth and tooth.name == "Venomhide Baby Tooth" and #O.RewardQuests(teeth, tooth) == 4)
check("tooth from text", tooth and O.FromText(teeth, tooth) == "From 4 Daily Quests", tooth and O.FromText(teeth, tooth))
check("no turn-in fallback", #NS.Tracker.Points(teeth, 13906, 1) == 0 and NS.Tracker.Distance(teeth, 13906, 1, 0, 0) == nil)
-- ...and its tracker line carries the text and the reward quests
local toothRow
teeth.entries = { [13906] = { index = 1, title = "They Grow Up So Fast", level = 53, header = "Un'Goro Crater" } }
teeth.order = { 13906 }
for _, r in ipairs(NS.Tracker.Rows(teeth, { mode = "all", collapsed = {}, distances = {}, now = 0,
    doneAt = {}, fade = 0 })) do
    toothRow = r.reward and r or toothRow
end
check("tooth row", toothRow and toothRow.from == "From 4 Daily Quests" and toothRow.text == "Venomhide Baby Tooth")

-- The Green Hills of Stranglethorn's chapters are each Chapter quest's reward: Barnil's "misplaced Chapter I" option,
-- offered only once Chapter I is turned in, replaces a lost one and is no source
do
    local chapter, byBarnil = nil, false
    for _, t in ipairs(O.Targets(338)) do
        chapter = t.item == 2756 and t or chapter
    end
    for _, s in ipairs(chapter and chapter.sources or {}) do byBarnil = byBarnil or (s[1] == "n" and s[2] == 716) end
    check("chapter from its quest", chapter and chapter.rewardedBy ~= nil and not byBarnil
        and NS.Router.GossipNote(338, { { "n", 716 } }) == nil)
end

-- Mantles of the Dawn's Argent Dawn Valor Tokens come from three repeatable hand-ins, worked as one pool: every
-- Scourgestone counts, whichever quest takes it. Until the stones held make the tokens still needed, one stop among
-- the droppers of Minion's and Invader's (not Corruptor's: dungeon bosses and rares), counting tokens; once they do,
-- each quest's hand-in at its nearest giver, as many times as the stones make
local mantles = Char({ [5504] = S.INCOMPLETE }, { [5504] = {
    { text = "Argent Dawn Valor Token: 0/10", type = "item", done = false } } })
mantles.race, mantles.level = NS.RACE_BIT.Orc, 60
local token
for _, t in ipairs(O.Targets(5504)) do token = t.rewardedBy and t or token end
local pool = token and O.Pool(mantles, token)
local farmNames = {}
for _, id in ipairs(pool and O.PoolFarm(pool) or {}) do farmNames[#farmNames + 1] = NS.Data.quests[id][1] end
table.sort(farmNames)
check("token pool", pool and #pool == 3 and table.concat(farmNames, ", ") == "Invader's Scourgestones, Minion's Scourgestones",
    table.concat(farmNames, ", "))
check("token from text", token and O.FromText(mantles, token) == "From 3 Quests", token and O.FromText(mantles, token))
local eplArea = NS.Data.maps[23]
local function TokenStops(x, y)
    local out = {}
    for _, s in ipairs(NS.Router.Build(mantles, eplArea, 24, x, y, { completionist = false })) do
        local forToken = s.qid == 5504 and (s.label or ""):find("^Argent Dawn Valor Token") ~= nil
        if forToken or (s.kind == "turnin" and s.again) then out[#out + 1] = s end
    end
    return out
end
local lightsHope = { 2280, -5310 }
local farming = TokenStops(lightsHope[1], lightsHope[2])
check("farm stop", #farming == 1 and farming[1].label == "Argent Dawn Valor Token: 0/10" and #farming[1].points > 0
    and farming[1].note == "Loot Minion's Scourgestone or Invader's Scourgestone", farming[1] and farming[1].label)
-- 60 Minion's and 40 Invader's make 3 and 4 tokens: counted together
local heldBefore = NS.Player.Held
NS.Player.Held = function(item) return (item == 12840 and 60) or (item == 12841 and 40) or heldBefore(item) end
check("stones count together", O.FromText(mantles, token) == "From 3 Quests  ·  7 Ready", O.FromText(mantles, token))
local partway = TokenStops(lightsHope[1], lightsHope[2])
check("still farming", #partway == 1 and partway[1].label == "Argent Dawn Valor Token: 7/10", partway[1] and partway[1].label)
-- 140 Minion's and 30 Invader's make 7 and 3: enough, so each is handed in at Light's Hope
NS.Player.Held = function(item) return (item == 12840 and 140) or (item == 12841 and 30) or heldBefore(item) end
local handIns = TokenStops(lightsHope[1], lightsHope[2])
local notes = {}
for _, s in ipairs(handIns) do notes[#notes + 1] = s.kind .. " " .. NS.Data.quests[s.qid][1] .. " " .. (s.note or "") end
table.sort(notes)
NS.Player.Held = heldBefore
check("hand in once covered", table.concat(notes, "; ")
    == "turnin Invader's Scourgestones Hand In 3 Times; turnin Minion's Scourgestones Hand In 7 Times",
    table.concat(notes, "; "))
-- the hatchling dailies, for a character who can take them, lead to one not done today
teeth.level, teeth.rewarded = 60, { [13887] = true, [13889] = true, [13903] = true, [13904] = true, [13905] = true }
local daily = tooth and O.Helper(teeth, tooth)
local dailyFlags = daily and NS.Data.quests[daily][NS.Q.FLAGS] or 0
check("tooth daily", daily ~= nil and bit.band(dailyFlags, NS.QF.DAILY) ~= 0, daily and NS.Data.quests[daily][1])
-- they're one pool the server offers one of a day (pool_quest): with one done today, none of the others is offered
teeth.dailyDone = { [daily or 0] = true }
local next = tooth and O.Helper(teeth, tooth)
local _, why = NS.Availability.CanTake(teeth, 13903)
check("pool done today", next == nil and why ~= nil and O.FromText(teeth, tooth) == "From 4 Daily Quests",
    (next and NS.Data.quests[next][1] or "none") .. " / " .. tostring(why))

-- Objectives the build traces from the server's scripts: a creature a script turns into the target (Felblood
-- Initiates becoming Emaciated Felbloods), one whose death frees it (Webbed Creatures), and one summoned where an
-- object is used (Sangrias Stillblade at the Gilded Brazier, with the brazier as its bait)
local function SourcesOf(qid)
    local names = {}
    for _, t in ipairs(O.Targets(qid)) do
        for _, s in ipairs(t.sources or {}) do
            local rec = (s[1] == "n" and NS.Data.npcs or NS.Data.objects)[s[2]]
            names[rec and rec[1] or "?"] = rec and rec[s[1] == "n" and NS.NPC.SPAWNS or NS.OBJ.SPAWNS] ~= nil
        end
    end
    return names
end
check("felblood from initiates", SourcesOf(11515)["Felblood Initiate"] == true)
check("researcher from webbed creatures", SourcesOf(9749)["Webbed Creature"] == true)
local stillblade = NS.Data.npcs[17716]
check("stillblade at the brazier", stillblade[NS.NPC.SPAWNS] ~= nil and stillblade[NS.NPC.BAIT][1] == "Gilded Brazier")
-- Noxxious Scions come when the Filled Cerulean Vial's spell hits a Vylestem Vine (Vyletongue Corruption): the bait
-- names the item and what it's used on, not the vine alone
local scionBait = NS.Data.npcs[13696][NS.NPC.BAIT]
-- Kolk is what the Amulet of Spirits' spell turns Spirit of Kolk into (The Pariah's Instructions): his bait says so
local kolkBait = NS.Data.npcs[13742][NS.NPC.BAIT]
check("amulet on the spirit", kolkBait and kolkBait[1] == "Amulet of Spirits on Spirit of Kolk", kolkBait and kolkBait[1])
check("vial on the vine",scionBait and scionBait[1] == "Filled Cerulean Vial on a Vylestem Vine", scionBait and scionBait[1])
-- A Gargantuan Ooze comes from a Primal Ooze's script once the Encased Corrupt Ooze's spell hits it (Melding of
-- Influences; the hit sets a phase, a later row summons): the bait names both, and the Merged Ooze Sample's stop
-- says to use it
local oozeBait = NS.Data.npcs[9621][NS.NPC.BAIT]
check("ooze on a primal ooze", oozeBait and oozeBait[1] == "Encased Corrupt Ooze on a Primal Ooze", oozeBait and oozeBait[1])
local melding = Char({ [4642] = S.INCOMPLETE }, { [4642] = { { text = "Merged Ooze Sample: 0/1", type = "item",
    done = false } } })
check("melding says to use it", O.Step(melding, 4642, 1).note == "Use Encased Corrupt Ooze on a Primal Ooze",
    O.Step(melding, 4642, 1).note)

-- Frostmaw has no spawn, but placing the Fresh Carcass in Growless Cave summons him there: with a carcass held, a
-- loot marker in the cave, and no objective area (his 4 is covered, his 11 belongs to no objective); without one,
-- where the carcass drops first
local alterac = NS.Spawns.MapArea(16)
local frost = Char({ [1136] = S.INCOMPLETE }, { [1136] = { { text = "Frostmaw's Mane: 0/1", type = "item", done = false } } })
local playerHeld = NS.Player.Held
NS.Player.Held = function(id) return id == 5810 and 1 or 0 end
local areas, loot = 0, nil
for _, mark in ipairs(O.Collect(frost, alterac, 16, {})) do
    if mark.qid == 1136 then
        areas = areas + (mark.kind == K.AREA and 1 or 0)
        loot = mark.kind == K.LOOT and mark or loot
    end
end
check("frostmaw no area", areas == 0, areas)
check("frostmaw in growless cave", loot and math.abs(loot.x - 0.375) < 0.03 and math.abs(loot.y - 0.67) < 0.03,
    loot and (loot.x .. "," .. loot.y))
check("frostmaw not area only", not NS.Tracker.AreaOnly(frost, 1136, 0))
NS.Player.Held = function() return 0 end
local carcass = O.Step(frost, 1136, 1)
check("carcass got first", carcass.now == O.Targets(1136)[1].made.get)
NS.Player.Held = playerHeld

-- A route's stop on an objective area with nothing known there is named for the objective's log line, not
-- "Objective Area", and says the exact spot is unknown
local areaChar = Char({ [900100] = S.INCOMPLETE }, { [900100] = { { text = "Mystery Target slain: 0/1",
    type = "monster", done = false } } })
local areaStop
for _, s in ipairs(NS.Router.Build(areaChar, elwynn, KEY, -9460, 60, {})) do
    areaStop = s.qid == 900100 and s.kind == "objective" and s or areaStop
end
check("area stop named", areaStop and areaStop.label == "Mystery Target slain: 0/1"
    and areaStop.note == NS.Router.AREA_ONLY, areaStop and areaStop.label)

-- Gauging the Resonant Frequency: the scanners it hands over (its item objective, held) are dropped at the Singing
-- Ridge, and the server's code completes it. Its event line keeps the turn-in back, with a stop at the quest's
-- objective area that has the scanners on the button
local bem = NS.Spawns.MapArea(476)
local gauge = Char({ [10594] = S.INCOMPLETE }, { [10594] = {
    { text = "Oscillating Frequency Scanners: 1/1", type = "item", done = true },
    { text = "Singing crystal resonant frequency gauged", type = "event", done = false } } })
local heldBefore = NS.Player.Held
NS.Player.Held = function(id) return id == 30701 and 1 or 0 end
local gaugeArea, gaugeTurnIn
for _, s in ipairs(NS.Router.Build(gauge, bem, 476, 1914.84, 5578.61, {})) do
    gaugeArea = s.qid == 10594 and s.kind == "objective" and s or gaugeArea
    gaugeTurnIn = s.qid == 10594 and s.kind == "turnin" and s or gaugeTurnIn
end
check("gauging goes to the ridge", gaugeArea and gaugeArea.label == "Singing crystal resonant frequency gauged"
    and gaugeArea.useItem == 30701, gaugeArea and gaugeArea.label)
check("gauging turn-in waits", gaugeTurnIn == nil or (gaugeTurnIn.after or {})[1] ~= nil, gaugeTurnIn and gaugeTurnIn.key)
-- Done, the event line no longer holds anything back
gauge.objectives[10594][2].done = true
local gaugeDone
for _, s in ipairs(NS.Router.Build(gauge, bem, 476, 1914.84, 5578.61, {})) do
    gaugeDone = gaugeDone or (s.qid == 10594 and s.kind == "objective")
end
check("gauged needs no stop", not gaugeDone)
NS.Player.Held = heldBefore

-- Grim Message is done by using Nimboya's Laden Pike within 100 yards of either Witherbark Village (the spell's
-- focus objects), not at Blizzard's objective area. The pike handed over makes it, with 20 skulls: those come first,
-- then the pike is used, then the laden one is, which takes the button from the pike still held
do
    local hinter, held = NS.Spawns.MapArea(27), { [15002] = 1 }
    local grim = Char({ [2932] = S.INCOMPLETE },
        { [2932] = { { text = "Place the grim message.", type = "event", done = false } } })
    grim.entries = { [2932] = { index = 1, title = "Grim Message" } }
    NS.Player.Held = function(id) return held[id] or 0 end
    local realBags, realSpecial = NS.Player.InBags, GetQuestLogSpecialItemInfo
    NS.Player.InBags = NS.Player.Held
    GetQuestLogSpecialItemInfo = function() return "|Hitem:15002:0|h[Nimboya's Pike]|h", "icon" end
    local function Stops()
        local found = {}
        for _, s in ipairs(NS.Router.Build(grim, hinter, 27, -60, -2780, {})) do
            if s.qid == 2932 or s.kind == "key" then found[s.kind] = s end
        end
        return found
    end
    local skulls = Stops()
    check("skulls first", skulls.key and skulls.objective and skulls.objective.after[1] == skulls.key.key
        and skulls.objective.note == "Needs 20 Witherbark Skull", skulls.objective and skulls.objective.note)
    held[9320] = 20
    local make = Stops()
    check("then the pike is used", make.key == nil and make.objective.note == "Use Nimboya's Pike"
        and make.objective.useItem == 15002 and O.QuestItem(grim, 2932) == 15002, make.objective.note)
    held[9320], held[9319] = nil, 1
    local place = Stops().objective
    check("grim message at the village", place and math.abs(place.x + 21.77) < 5 and math.abs(place.y + 2802.7) < 5
        and place.reach == 100 and place.radius == 100 and place.place == "Witherbark Village"
        and place.label == "Place the grim message.", place and (place.x .. "," .. place.y))
    check("anywhere near", place and place.note == "Anywhere Within 100 yd" and place.useItem == 9319, place and place.note)
    check("laden pike on the button", O.QuestItem(grim, 2932) == 9319, O.QuestItem(grim, 2932))
    check("not area only", not NS.Tracker.AreaOnly(grim, 2932, 0) and #NS.Tracker.Points(grim, 2932, 0) == 4)
    NS.Player.InBags, GetQuestLogSpecialItemInfo, NS.Player.Held = realBags, realSpecial, heldBefore
end

-- A place an item works only right beside has no such note: Winterhoof Cleansing's well, within 15 yards
do
    local well
    for _, t in ipairs(O.Targets(754)) do well = t.reach and t or well end
    check("well's own spot", well and well.reach == 15 and well.hint == nil and well.uses == 5411
        and well.spot == "Winterhoof Water Well", well and well.spot)
end

-- Zapper Fuel: the giver hands over the Unloaded Zapper, which the log lists no line for, so it's no target; the
-- zapper in the bags never marks the Atal'ai Haze line done, and Un'Goro's route has no early turn-in at Larion
local zapper = Char({ [4146] = S.INCOMPLETE }, { [4146] = { { text = "Atal'ai Haze: 0/5", type = "item", done = false } } })
ITEM_COUNTS[11319] = 1
local zapperTargets = O.Targets(4146)
local hazeLine = O.Line(zapper, 4146, zapperTargets, 1)
check("source item no target", #zapperTargets == 1 and zapperTargets[1].item == 11318, #zapperTargets)
check("haze not done", hazeLine and not hazeLine.done)
local zapperTurnIn = false
for _, s in ipairs(NS.Router.Build(zapper, ungoro, 202, -6100, -1100, {})) do
    zapperTurnIn = zapperTurnIn or (s.qid == 4146 and s.kind == "turnin")
end
check("no early turn-in", not zapperTurnIn)
ITEM_COUNTS[11319] = nil

-- An item a module says the server holds for the character (a bank of its own) counts for a log line that lags
-- behind, as items in the bags do
local held = {}
NS.Router.AddHeldCount(function(item) return held[item] end)
local banked = Char({ [768] = S.INCOMPLETE }, { [768] = { { text = "Light Leather: 0/12", type = "item", done = false } } })
check("lagging line open", not O.Line(banked, 768, O.Targets(768), 1).done)
held[2318] = 12
check("held elsewhere counts", O.Line(banked, 768, O.Targets(768), 1).done)
held[2318] = nil

-- Locked objects: a quest item from the Worn Chest in Kalimdor, which needs the Wooden Key creatures drop. Without
-- the key the objective says so and leads to the key's droppers first; with it, to the chest. An ore vein says which
-- skill it takes.
NS.Data.items[990801] = { "Test Coin", nil, { 19022, 100 } }
NS.Data.quests[990800] = { "Test Chest", 10, 1, 0, 40, 0, 0, 0, nil, nil, nil, nil, nil, nil, nil, 0, 0, 0, 0, 0, 0,
    0, nil, nil, { { 990801, 1, 4 } } }
local chestChar = Char({ [990800] = S.INCOMPLETE }, { [990800] = { { text = "Test Coin: 0/1", type = "item",
    done = false } } })
local coin = O.Targets(990800)[1]
local need, key = O.LockNeed(chestChar, coin)
check("needs the key", need == "Needs Wooden Key" and key and key.item == 5475 and key.sources[1][1] == "n", need)
chestChar.readAt = 970
local keyPts = NS.Tracker.Points(chestChar, 990800, 1)
local chest = NS.Spawns.Unpack(NS.Data.objects[19022][NS.OBJ.SPAWNS][1])
local atChest = false
for i = 1, #keyPts, 2 do
    atChest = atChest or (keyPts[i] == chest[1] and keyPts[i + 1] == chest[2])
end
check("leads to the key", #keyPts > 0 and not atChest, #keyPts)
ITEM_COUNTS[5475] = 1
check("key held", O.LockNeed(chestChar, coin) == nil)
ITEM_COUNTS[5475] = nil
NS.Data.items[990802] = { "Test Ore", nil, { 1610, 100 } }
NS.Data.quests[990803] = { "Test Ore", 10, 1, 0, 40, 0, 0, 0, nil, nil, nil, nil, nil, nil, nil, 0, 0, 0, 0, 0, 0,
    0, nil, nil, { { 990802, 1, 4 } } }
local ore = O.Targets(990803)[1]
check("needs mining", O.LockNeed(chestChar, ore) == "Needs Mining 65", (O.LockNeed(chestChar, ore)))
chestChar.skills = { [186] = 70 }
check("miner opens it", O.LockNeed(chestChar, ore) == nil)
NS.Data.items[990801], NS.Data.items[990802], NS.Data.quests[990800], NS.Data.quests[990803] = nil, nil, nil, nil

-- An item made by using another takes what that use takes: the Shredder Operating Manual's first chapter is made
-- from its first page, which needs the next pages too. Holding the first page, the use says it needs the second and
-- gets it first; holding them all, nothing's missing.
NS.Data.quests[990804] = { "Test Manual", 25, 1, 0, 17, 0, 0, 0, nil, nil, nil, nil, nil, nil, nil, 0, 0, 0, 0, 0, 0,
    0, nil, nil, { { 16642, 1, 4 } } }
local manual = O.Targets(990804)[1]
ITEM_COUNTS[16645] = 1
local pageNeed, page = O.LockNeed(chestChar, manual)
check("needs the second page", pageNeed == "Needs Shredder Operating Manual - Page 2"
    and (page == nil or page.item == 16646), pageNeed)
for _, n in ipairs(NS.Data.items[16645][NS.ITEM.USE_NEEDS]) do ITEM_COUNTS[n[1]] = n[2] end
check("pages held", O.LockNeed(chestChar, manual) == nil)
for _, n in ipairs(NS.Data.items[16645][NS.ITEM.USE_NEEDS]) do ITEM_COUNTS[n[1]] = nil end
ITEM_COUNTS[16645], NS.Data.quests[990804] = nil, nil

-- What the server's scripts need (tools/overrides.py SCRIPT_NEEDS, scripts_scan.py): Terokk's Downfall's Terokk comes
-- only for a Time-Lost Offering at the Ancient Skull Pile; the Book of Aquor needs the claws and the heart held; the
-- Twilight Corrupter, summoned by Twilight Grove's script, has a spot in Duskwood
local terokk = O.Targets(11073)[1]
check("terokk needs an offering", O.LockNeed(chestChar, terokk) == "Needs Time-Lost Offering",
    (O.LockNeed(chestChar, terokk)))
ITEM_COUNTS[32720] = 1
check("offering held", O.LockNeed(chestChar, terokk) == nil)
ITEM_COUNTS[32720] = nil
check("book needs the claws", O.UseNeed(11169) == "Needs 11 Silvery Claws", (O.UseNeed(11169)))
check("corrupter placed", NS.Data.npcs[15625][NS.NPC.SPAWNS] and NS.Data.npcs[15625][NS.NPC.SPAWNS][0] ~= nil)

-- Read from the scripts rather than hand lists: a dying Webbed Creature's script credits the Expedition
-- Researcher, and the Gilded Brazier's script summons Sangrias Stillblade at its written-out spot, the brazier its bait
local function SourcedAt(targets, kind, id)
    for _, t in ipairs(targets) do
        for _, s in ipairs(t.sources or {}) do
            if s[1] == kind and s[2] == id then return t end
        end
    end
end
local researcher = SourcedAt(O.Targets(9670), "n", 17680)
check("researcher from webbed creatures", researcher ~= nil)
local sangrias = NS.Data.npcs[17716]
check("sangrias by the brazier", sangrias[NS.NPC.SPAWNS] and sangrias[NS.NPC.SPAWNS][530] ~= nil
    and sangrias[NS.NPC.BAIT] and sangrias[NS.NPC.BAIT][1] == "Gilded Brazier")

-- The Apexis games and the frog kiss (tools/overrides.py, from Blade's Edge's and Grizzly Hills' scripts): An Apexis
-- Relic is done at a relic for one shard, Guardian of the Monument's head comes from a guardian summoned for 35, and A
-- Blade Fit For A Champion's Ashwood Brand from a quest Lake Frog, with the lip balm and /kiss
local relic = O.Targets(11058)
local atRelic = false
for _, t in ipairs(relic) do
    for _, s in ipairs(t.sources or {}) do atRelic = atRelic or (s[1] == "o" and s[2] == 185890) end
end
check("relic is where it's done", atRelic)
local relicNeed
for _, t in ipairs(relic) do relicNeed = relicNeed or O.LockNeed(chestChar, t) end
check("relic needs a shard", relicNeed == "Needs Apexis Shard", relicNeed)
check("guardian needs 35", O.LockNeed(chestChar, O.Targets(11059)[1]) == "Needs 35 Apexis Shard",
    (O.LockNeed(chestChar, O.Targets(11059)[1])))
local brand = O.Targets(13603)[1]
check("brand from a frog", brand.sources[1][1] == "n" and brand.sources[1][2] == 33224
    and NS.Data.npcs[33224][NS.NPC.NOTE] == "Use Warts-B-Gone Lip Balm, Then /kiss a Lake Frog")

-- Stave of the Ancients' demons stand where their disguises do, with a note to talk to them first; On Nethery Wings'
-- Void Conduit is credited by the Nether Drake's flight, with a note to fly
local artorius = NS.Data.npcs[14535]
check("demon where its disguise stands", artorius[NS.NPC.SPAWNS] and artorius[NS.NPC.SPAWNS][1] ~= nil
    and artorius[NS.NPC.NOTE] == "Talk to Artorius the Amiable")
local conduit, byDrake = O.Targets(10438)[1], false
for _, s in ipairs(conduit.sources) do byDrake = byDrake or s[2] == 20903 end
check("conduit by the drake", byDrake and NS.Data.npcs[20903][NS.NPC.NOTE] == "Talk to the Nether Drake and Fly")

-- A gossip option offered only while a quest is in progress is its step there: The Glowing Shard asks Sputtervalve
-- about the shard (from the database's gossip conditions), Captain Saeed's escort starts from his script's option,
-- and a long option is cut short
check("gossip note", NS.Router.GossipNote(6981, { { "n", 3442 } }) == 'Choose "Can you tell me about this shard?"',
    NS.Router.GossipNote(6981, { { "n", 3442 } }))
check("script gossip note", NS.Router.GossipNote(10439, { { "n", 20985 } })
    == [[Choose "I am that fleshling, Saeed. Let's go!"]], NS.Router.GossipNote(10439, { { "n", 20985 } }))
local long = NS.Router.GossipNote(3627, { { "n", 7572 } })
check("long note cut", long and #long <= NS.Router.GOSSIP_NOTE_LENGTH + 10 and long:find('%.%.%."$') ~= nil, long)

-- A script's quest-gated option that credits the quest makes its owner the step: Making Peace is done at Shaman
-- Vekjik, with his option as the note
local vekjik = SourcedAt(O.Targets(12573), "n", 28315)
check("peace offered at vekjik", vekjik and vekjik.scripted)
check("vekjik note", (NS.Router.GossipNote(12573, { { "n", 28315 } }) or ""):find('^Choose "Shaman Vekjik') ~= nil,
    NS.Router.GossipNote(12573, { { "n", 28315 } }))

-- A quest a spell completes at a spell focus, with no log line, is done at the focus: A Bijou for Zanza at the Altar
-- of Zanza, named without "Spell Focus", with what to use there
do
    local altar = SourcedAt(O.Targets(8240), "o", 180375)
    check("bijou at the altar", altar and altar.scripted and altar.name == "Altar of Zanza", altar and altar.name)
    check("bijou note", altar and altar.hint == "Use Any Hakkari Bijou at the Altar of Zanza", altar and altar.hint)
end

-- Adversarial Blood's descendants come from the Skull Piles' options: each stands at the piles, says which option
-- calls it, and needs the 10 Time-Lost Scrolls the summon takes
local gezzarak = NS.Data.npcs[23163]
check("gezzarak at the piles", gezzarak[NS.NPC.SPAWNS] and gezzarak[NS.NPC.SPAWNS][530] ~= nil)
check("gezzarak note", NS.Router.GossipNote(11885, { { "n", 23163 } }) == 'Choose "<Call forth Gezzarak the Huntress.>"',
    NS.Router.GossipNote(11885, { { "n", 23163 } }))
local descendant = SourcedAt(O.Targets(11885), "n", 23165)
check("karrog needs scrolls", descendant and O.LockNeed(chestChar, descendant) == "Needs 10 Time-Lost Scroll",
    descendant and O.LockNeed(chestChar, descendant))

-- Crafted objectives (Spell.dbc's create-item spells that trainers or recipes teach): Elixir of Agony's Strong Troll's
-- Blood Elixir needs Alchemy 125, then its reagents, the first missing one to get; Stone Is Better than Cloth's
-- Patterned Bronze Bracers are made at an anvil
local elixir
for _, t in ipairs(O.Targets(515)) do elixir = elixir or (t.item == 3388 and t) end
check("elixir is crafted", elixir and elixir.craft ~= nil)
check("needs alchemy", O.LockNeed({ skills = {} }, elixir) == "Needs Alchemy 125", (O.LockNeed({ skills = {} }, elixir)))
local alchemist = { skills = { [171] = 150 } }
local charDBBefore = NS.charDB
NS.charDB = { recipes = { [171] = { [elixir.craft[5]] = true } } }
local reagentText, reagent = O.LockNeed(alchemist, elixir)
check("first reagent to get", reagentText ~= nil and reagentText:find("^Needs 2 ") ~= nil and reagent ~= nil
    and reagent.item == elixir.craft[3][1][1], reagentText)
for _, n in ipairs(elixir.craft[3]) do ITEM_COUNTS[n[1]] = n[2] end
check("reagents held", O.LockNeed(alchemist, elixir) == nil)
for _, n in ipairs(elixir.craft[3]) do ITEM_COUNTS[n[1]] = nil end
NS.charDB = charDBBefore
local bracers
for _, t in ipairs(O.Targets(716)) do bracers = bracers or (t.item == 2868 and t) end
check("bracers at an anvil", bracers and bracers.craft and #bracers.sources > 0 and bracers.sources[1][1] == "o"
    and NS.Data.objects[bracers.sources[1][2]] ~= nil)

-- Corrupted Sabers is done by talking to the saber that follows you, which offers its option only beside Winna
-- Hazzard (its script's near-a-creature event): the step is at Winna, saying whom to talk to
local saber = O.Targets(4506)[1]
local saberNote = saber and NS.Router.GossipNote(4506, saber.sources)
check("saber released beside winna", saber and saber.sources[1][1] == "n" and saber.sources[1][2] == 9996
    and saberNote == 'Talk to Corrupted Saber, Choose "I want to release the saber to Winna."', saberNote)
-- With Winna's Kitten Carrier still held, the step is at the moonwell where it's used; once it's used up the saber
-- follows you, the step is at Winna, and travel goes on foot (a warp or a flight would leave the saber behind)
local catcher = Char({ [4506] = S.INCOMPLETE },
    { [4506] = { { text = "Return the corrupted cat to Winna Hazzard", type = "event", done = false } } })
ITEM_COUNTS[12565] = 1
local atWell = O.Sources(saber)[1]
local useText = O.LockNeed(catcher, saber)
local beforeUse = O.Escorting(catcher)
ITEM_COUNTS[12565] = nil
local atWinna = O.Sources(saber)[1]
check("carrier used at the moonwell", atWell[2] == 9937 and useText == "Use Winna's Kitten Carrier" and not beforeUse,
    useText)
check("saber out: on foot to winna", atWinna[2] == 9996 and O.Escorting(catcher)
    and not O.Escorting(Char({}, {})))

-- Cold Hearted's credits come from the server's code: the prisoners freed from a Captive Proto-Drake, credited once
-- it's flown home, so the prisoners and the drakes are where to go, each saying how
local function HasSource(t, id)
    local found = false
    for _, s in ipairs(t and t.sources or {}) do found = found or (s[1] == "n" and s[2] == id) end
    return found
end
local cold = O.Targets(12856)
local prisonerNote = NS.Data.npcs[29639] and NS.Data.npcs[29639][NS.NPC.NOTE]
check("cold hearted prisoners and drakes", HasSource(cold[1], 29639) and HasSource(cold[2], 29708)
    and NS.Data.npcs[29708] ~= nil and prisonerNote == "Free From a Captive Proto-Drake, Fly Back to Brunnhildar Village",
    prisonerNote)

-- Rescue From Jaedenar is an escort: Captured Arko'narin sets off as it's taken and the quest's done where her walk
-- ends, at Shadow Hold's way out; while it's in the log and not done, travel stays on foot
local arko
for _, t in ipairs(O.Targets(5203)) do arko = arko or (t.escort and t) end
check("escort's end", arko and arko.escort == 11016 and arko.point[1] == 1
    and math.abs(arko.point[2] - 4874) < 5 and arko.hint == "Stay With Captured Arko'narin", arko and arko.hint)
local rescuing = Char({ [5203] = S.INCOMPLETE },
    { [5203] = { { text = "Protect Arko'narin out of Shadow Hold", type = "event", done = false } } })
check("escorting on foot", O.Escorting(rescuing) and not O.Escorting(Char({ [5203] = S.COMPLETE }, {})),
    tostring(O.Escorting(rescuing)))
-- ...and the escort's stop comes before the route's first, unless another was picked on the map
do
    local realDone = NS.Router.IsDone
    NS.Router.IsDone = function() return false end
    local first, walkWith = { key = "first" }, { key = "escort", escort = true }
    local nextUp = NS.Router.NextOf({ route = { first, walkWith }, skipped = {} })
    local pickedUp = NS.Router.NextOf({ route = { first, walkWith }, skipped = {}, picked = "first" })
    NS.Router.IsDone = realDone
    check("escort's stop first", nextUp == walkWith and pickedUp == first)
end

-- Corrupted Soul Shards drop only while a Cenarion Beacon is held (a loot condition): the beacon first, from Maybess
-- Riverbreeze, and nothing to kill for the shards until then; with it, the shards' droppers as usual
local shard
for _, t in ipairs(O.Targets(5882)) do shard = shard or (t.item == 11515 and t) end
local hunter = Char({}, {})
local beaconText, beacon, beaconBlocked = O.LockNeed(hunter, shard)
local fromMaybess = false
for _, s in ipairs(beacon and beacon.sources or {}) do fromMaybess = fromMaybess or (s[1] == "n" and s[2] == 9529) end
check("shards need the beacon", beaconText == "Needs Cenarion Beacon" and fromMaybess and beaconBlocked == true,
    beaconText)
ITEM_COUNTS[11511] = 1
check("beacon held", O.LockNeed(hunter, shard) == nil)
ITEM_COUNTS[11511] = nil

-- Other loot conditions: Scourgestones only drop while the Argent Dawn Commission (or its Seal or Rune) is worn; one
-- held but not worn is equipped where you stand. The Ashenvale Hunt's trophies drop once it's turned in, and
-- Unfired Plate Gauntlets only for a blacksmith of 225.
local function LootOf(item) return NS.Data.items[item][NS.ITEM.LOOT_NEEDS] end
local commission = O.LootNeed(hunter, LootOf(12840))
ITEM_COUNTS[12846] = 1
local equipText, _, equipBlocked = O.LootNeed(hunter, LootOf(12840))
IsEquippedItem = function(id) return id == 12846 and 1 or nil end
local worn = O.LootNeed(hunter, LootOf(12840))
IsEquippedItem, ITEM_COUNTS[12846] = nil, nil
check("scourgestones need the commission", commission == "Needs Argent Dawn Commission"
    and equipText == "Equip Argent Dawn Commission" and equipBlocked == false and worn == nil,
    commission .. " / " .. tostring(equipText))
hunter.rewarded[6383] = nil
local hunt = O.LootNeed(hunter, LootOf(16303))
hunter.rewarded[6383] = true
check("trophies after the hunt", hunt == "After The Ashenvale Hunt" and O.LootNeed(hunter, LootOf(16303)) == nil, hunt)
hunter.skills[164] = 200
local smith = O.LootNeed(hunter, LootOf(12812))
hunter.skills[164] = 225
check("gauntlets for a smith", smith == "Needs Blacksmithing 225" and O.LootNeed(hunter, LootOf(12812)) == nil, smith)
-- of several ways (an OR group), any one met is enough: Gurf's Dignity drops with Murlocs... Why Here? Why Now?
-- taken or turned in
hunter.log[9562] = S.INCOMPLETE
check("one way of several", O.LootNeed(hunter, LootOf(23850)) == nil)
hunter.log[9562] = nil

-- Uniform Supplies' Mooncloth is made at a moonwell from Pattern: Mooncloth, which Qia sells in Everlook: a tailor
-- whose profession window was seen without it needs the pattern first, from Qia, and has no stop at a moonwell in a
-- zone that doesn't sell it; one holding the pattern uses it; one whose window wasn't seen yet is taken to know it
local mooncloth
for _, t in ipairs(O.Targets(8782)) do mooncloth = mooncloth or (t.item == 14342 and t) end
local tailor = Char({ [8782] = S.INCOMPLETE }, { [8782] = { { text = "Mooncloth: 0/2", type = "item", done = false } } })
tailor.skills[197] = 300
local savedCharDB = NS.charDB
NS.charDB = { recipes = { [197] = {} } }
local needText, pattern, blocked = O.LockNeed(tailor, mooncloth)
local fromQia = false
for _, s in ipairs(pattern and pattern.sources or {}) do fromQia = fromQia or (s[1] == "n" and s[2] == 11189) end
check("needs the pattern", needText == "Needs Pattern: Mooncloth" and fromQia and blocked == true, needText)
ITEM_COUNTS[14526] = 1
check("pattern held", O.LockNeed(tailor, mooncloth) == "Use Pattern: Mooncloth", (O.LockNeed(tailor, mooncloth)))
ITEM_COUNTS[14526] = nil
NS.charDB.recipes[197][mooncloth.craft[5]] = true
check("pattern known", select(3, O.LockNeed(tailor, mooncloth)) == nil)
-- A profession never seen in its window knows nothing yet, and the chat asks once to open it
NS.charDB.recipes = {}
local said, realPrint = {}, NS.Print
NS.Print = function(text) said[#said + 1] = text end
local unseen = select(3, O.LockNeed(tailor, mooncloth))
O.LockNeed(tailor, mooncloth)
check("unseen profession unknown, asked once", unseen == true and #said == 1
    and said[1] == "Open Tailoring once so routes know which Tailoring recipes you have.", said[1])
-- Mining's window opens from Smelting, so that's what the ask names
NS.Player.KnowsRecipe({ 186, 0, 0, 0, 2657 })
NS.Print = realPrint
check("mining asks for smelting", said[2] == "Open Smelting once so routes know which Mining recipes you have.",
    said[2])
-- The profession window lists what's known, and the route and the focused quest are planned again at once; the
-- learned message marks a recipe at once
local replans, realSoon = 0, NS.Router.Soon
NS.Router.Soon = function(_, force) replans = replans + (force and 1 or 0) end
function GetTradeSkillLine() return "Tailoring" end
function GetNumTradeSkills() return 1 end
function GetTradeSkillRecipeLink() return "|cffffd000|Henchant:3908|h[Tailoring: Frostweave Bolt]|h|r" end
NS.Player.ReadRecipes()
NS.Player.ReadRecipes()
NS.Router.Soon = realSoon
check("window read", NS.charDB.recipes[197][3908] == true and select(3, O.LockNeed(tailor, mooncloth)) == true)
check("replanned once on a new recipe", replans == 1, replans)
ERR_LEARN_RECIPE_S = ERR_LEARN_RECIPE_S or "You have learned how to create a new item: %s."
local realSpellInfo = GetSpellInfo
GetSpellInfo = function(id) return id == mooncloth.craft[5] and "Mooncloth" or (realSpellInfo and realSpellInfo(id)) end
NS.Player.OnSystemMessage(ERR_LEARN_RECIPE_S:format("Mooncloth"))
GetSpellInfo = realSpellInfo
check("learned message", NS.charDB.recipes[197][mooncloth.craft[5]] == true)
NS.charDB = savedCharDB

-- Never-spawned sources: Murmur's heroic copy (difficulty_entry_1) takes his spawns in the Shadow Labyrinth;
-- Majordomo Executus's script calls Ragnaros at a named spot in Molten Core (its header's NPC_RAGNAROS, the dungeon's
-- map from its instance script); the Rugged Armor Kit, whose droppers never spawn, is crafted instead
local murmur = NS.Data.npcs[20657]
check("heroic murmur placed", murmur[NS.NPC.SPAWNS] ~= nil and murmur[NS.NPC.SPAWNS][555] ~= nil)
local rag = NS.Data.npcs[11502]
check("ragnaros in molten core", rag[NS.NPC.SPAWNS] ~= nil and rag[NS.NPC.SPAWNS][409] ~= nil)
local kit
for _, t in ipairs(O.Targets(9185)) do kit = kit or t end
check("armor kit crafted", kit ~= nil and kit.craft ~= nil and NS.Data.skills[kit.craft[1]] == "Leatherworking",
    kit and kit.craft and NS.Data.skills[kit.craft[1]])

-- A dungeon's own instance script calls the Frozen Halls' Lady Jaina Proudmoore, who gives The Path to the Citadel:
-- she has a spot in the Pit of Saron
local jaina = NS.Data.npcs[36993]
check("jaina in the pit", jaina[NS.NPC.SPAWNS] ~= nil and jaina[NS.NPC.SPAWNS][658] ~= nil)
-- Stratholme's instance script calls Ramstein at a named spot passed last (SummonCreature(NPC_RAMSTEIN_THE_GORGER,
-- SlaughterPos)): he's in Slaughter Square, not where the Service Entrance lands
local ramstein = NS.Data.npcs[10439][NS.NPC.SPAWNS][329]
local rx, ry = NS.Spawns.Unpack(ramstein)[1], NS.Spawns.Unpack(ramstein)[2]
check("ramstein in slaughter square", math.abs(rx - 4032) < 5 and math.abs(ry + 3378) < 5, rx .. ", " .. ry)
-- Stratholme sets the Enchanted Scarlet Thread out at one of four spots (gameobject_summon_groups, the map's own)
local thread = NS.Data.objects[175966][NS.OBJ.SPAWNS][329]
check("scarlet thread at its four spots", thread ~= nil and #NS.Spawns.Unpack(thread) == 8)
-- Icecrown Citadel names its instance script with a #define: Uther, who takes The Lightbringer's Redemption, is placed
check("uther in icecrown", NS.Data.npcs[38608][NS.NPC.SPAWNS] ~= nil and NS.Data.npcs[38608][NS.NPC.SPAWNS][631] ~= nil)

-- Battleground code's own spawn tables: Alterac Valley's Stormpike Quartermaster and Wintergrasp's Siege Master
-- Stouthandle have spots no database table gives
check("av quartermaster placed", NS.Data.npcs[12096][NS.NPC.SPAWNS] ~= nil and NS.Data.npcs[12096][NS.NPC.SPAWNS][30] ~= nil)
check("wintergrasp siege master placed", NS.Data.npcs[31108][NS.NPC.SPAWNS] ~= nil
    and NS.Data.npcs[31108][NS.NPC.SPAWNS][571] ~= nil)

-- Pilgrim's Bounty's Spice Bread Stuffing proxy is credited for learning the recipe: the recipe stands in, learned
-- anywhere
local stuffing
for _, t in ipairs(O.Targets(14023)) do stuffing = stuffing or t end
check("stuffing by its recipe", stuffing and stuffing.made and stuffing.made.item == 44860 and stuffing.made.anywhere,
    stuffing and stuffing.made and stuffing.made.item)

-- Gathered items: Salve via Skinning's Patch of Tainted Skin comes from skinning; Felblood Fillet's snapper is fished
-- in Hellfire Peninsula; Libram of Rapidity's Large Brilliant Shard is disenchanted, with Enchanting
local function TargetNamed(qid, name)
    for _, t in ipairs(O.Targets(qid)) do
        if t.name == name then return t end
    end
end
local patch = TargetNamed(4106, "Patch of Tainted Skin")
check("skinned patch", patch and patch.sources[1] and (patch.sources[1][3] or ""):find("^skin") ~= nil)
local snapper = TargetNamed(11669, "Monstrous Felblood Snapper")
check("fished snapper", snapper and snapper.point and snapper.point[1] == 530
    and snapper.gather == "Fish in Hellfire Peninsula", snapper and snapper.gather)
local shard = TargetNamed(7483, "Large Brilliant Shard")
check("disenchanted shard", shard and shard.verb == "Disenchant for"
    and O.LockNeed({ skills = {} }, shard) == "Needs Enchanting", shard and (O.LockNeed({ skills = {} }, shard)))

-- Chains with nothing spawned at the start: the Blade of Drak'Mar is set out at a written-out spot by a Maiden no one
-- spawns, its continent the one its quest's giver stands on; Morrowgrain is only in the casing an Evergreen Pouch makes
check("blade in northrend", NS.Data.objects[194238][NS.OBJ.SPAWNS] ~= nil and NS.Data.objects[194238][NS.OBJ.SPAWNS][571] ~= nil)
local grain = TargetNamed(3791, "Morrowgrain")
check("morrowgrain from the pouch", grain and grain.made and grain.made.item == 11020, grain and grain.made and grain.made.item)

-- Quests no one can finish are hidden: Black Ram Exchange wants a retired mount item nothing gives, and the Goldshire
-- Gift Voucher starts its own quest only; The Path of the Adept stays, its insignia made by a spell AzerothCore adds in
-- spell_dbc
local UNAVAILABLE = NS.QF.UNAVAILABLE
check("mount exchange hidden", bit.band(NS.Data.quests[7674][NS.Q.FLAGS], UNAVAILABLE) ~= 0)
check("gift voucher hidden", bit.band(NS.Data.quests[5805][NS.Q.FLAGS], UNAVAILABLE) ~= 0)
check("adept stays", bit.band(NS.Data.quests[9692][NS.Q.FLAGS], UNAVAILABLE) == 0)

-- C++ spell scripts count: Brann's Communicator's script casts Contact Brann, so Brann is summoned by the communicator.
-- Research fills what nothing else says: the Lunar Fireworks credit marker has a note on what to do, Ahune's Ice Chest
-- a spot in the Slave Pens, and Alterac Valley's Begin the Attack!, whose commander AzerothCore never spawns, is hidden
local brann = NS.Data.npcs[29579]
check("brann by his communicator", brann[NS.NPC.SUMMONED_BY] ~= nil and brann[NS.NPC.SUMMONED_BY][1] == 40971)
local rocketMarker
for _, t in ipairs(O.Targets(8867)) do rocketMarker = rocketMarker or (t.hint and t) end
check("fireworks note", rocketMarker ~= nil and rocketMarker.hint:find("Rockets") ~= nil, rocketMarker and rocketMarker.hint)
check("ahune chest placed", NS.Data.objects[188192][NS.OBJ.SPAWNS] ~= nil and NS.Data.objects[188192][NS.OBJ.SPAWNS][547] ~= nil)
check("unspawned commander hidden", bit.band(NS.Data.quests[6846][NS.Q.FLAGS], NS.QF.UNAVAILABLE) ~= 0)
-- The Gordok Taste Test's Stomper Kreeg never turns friendly on AzerothCore: the quest is hidden, not routed into
-- Dire Maul
local tasteOk, tasteWhy = NS.Availability.CanTake({ level = 60, race = NS.RACE_BIT.Orc, class = NS.CLASS_BIT.WARRIOR,
    rewarded = {}, log = {}, objectives = {}, skills = {}, rep = {}, events = {} }, 5528)
check("taste test hidden", bit.band(NS.Data.quests[5528][NS.Q.FLAGS], NS.QF.UNAVAILABLE) ~= 0 and not tasteOk
    and tasteWhy == NS.Availability.REASON.UNAVAILABLE, tasteWhy)

-- Items a script hands over: Jaina's Autograph comes from Lady Jaina's database script on a gossip option, which is
-- the step's note; Linen Bandage, which First Aid has from the start, is crafted with no rank to name
local autograph
for _, t in ipairs(O.Targets(558)) do autograph = autograph or t end
local fromJaina = false
for _, s in ipairs(autograph and autograph.sources or {}) do fromJaina = fromJaina or (s[1] == "n" and s[2] == 4968) end
check("autograph from jaina", fromJaina)
check("autograph note", (NS.Router.GossipNote(558, { { "n", 4968 } }) or ""):find('^Choose "Lady Jaina') ~= nil,
    NS.Router.GossipNote(558, { { "n", 4968 } }))
local bandage
for _, t in ipairs(O.Targets(8517)) do bandage = bandage or t end
check("bandage needs first aid", bandage and bandage.craft and O.LockNeed({ skills = {} }, bandage) == "Needs First Aid",
    bandage and (O.LockNeed({ skills = {} }, bandage)))

-- Emotes a quest has players make: "Plucky" Johnson answers a /beckon from his script and then gives the phrase
-- through his gossip option; Innkeeper Firebrew's candy comes from the database's script for a /chicken; Shattered
-- Salute's /salute credits the quest
check("plucky beckon", NS.Router.StepNote(1950, { { "n", 6626 } })
    == '/beckon at "Plucky" Johnson, Then Choose "Please tell me the Phrase.."',
    NS.Router.StepNote(1950, { { "n", 6626 } }))
check("innkeeper chicken", NS.Router.StepNote(8353, { { "n", 5111 } }) == "/chicken at Innkeeper Firebrew",
    NS.Router.StepNote(8353, { { "n", 5111 } }))
check("salute at shenthul", SourcedAt(O.Targets(2460), "n", 3401) ~= nil
    and NS.Router.StepNote(2460, { { "n", 3401 } }) == "/salute at Shenthul", NS.Router.StepNote(2460, { { "n", 3401 } }))
check("emote then option", NS.Router.StepNote(12573, { { "n", 28315 } }) == NS.Router.GossipNote(12573, { { "n", 28315 } }))

-- A Suitable Disguise's tabard is in the Clean Laundry Shandy Glossgleam's script sets out: it's placed in Dalaran,
-- and each faction's quest names its own option
check("laundry placed", NS.Data.objects[201384][NS.OBJ.SPAWNS] and NS.Data.objects[201384][NS.OBJ.SPAWNS][571] ~= nil)
check("horde laundry note", NS.Router.GossipNote(24556, { { "o", 201384 } })
    == 'Talk to Shandy Glossgleam, Choose "Magister Hathorel said you might be able to lend me a..."',
    NS.Router.GossipNote(24556, { { "o", 201384 } }))
check("alliance laundry note", (NS.Router.GossipNote(20438, { { "o", 201384 } }) or ""):find("Arcanist Tybalin") ~= nil,
    NS.Router.GossipNote(20438, { { "o", 201384 } }))

-- Scripts followed from creature to creature (data sets, actions done, timers, phases) to what the player does: an
-- item's spell on another creature (Negatron, whom Doctor Vomisa summons once the Scrap Reaver is hit), an object an
-- item sets out (Valthalak's lieutenants, from the Brazier of Beckoning), an object used (Zelfrax, after the
-- Witchbane Torch), a gossip option somewhere else (the Black Knight, whom Squire Cavin summons), a death
local function NpcField(id, field) return NS.Data.npcs[id] and NS.Data.npcs[id][field] end
check("negatron bait", (NpcField(19851, NS.NPC.BAIT) or {})[1] == "Scrap Reaver X6000 Controller on a Scrap Reaver X6000")
check("lieutenant bait", (NpcField(16080, NS.NPC.BAIT) or {})[1] == "Brazier of Beckoning")
check("zelfrax bait", (NpcField(23864, NS.NPC.BAIT) or {})[1] == "Witchbane Torch")
check("black knight note", NS.Router.GossipNote(13664, { { "n", 33785 } })
    == 'Talk to Squire Cavin, Choose "Ask Cavin to summon the Black Knight."', NS.Router.GossipNote(13664, { { "n", 33785 } }))
check("redpath after a death", NpcField(10936, NS.NPC.NOTE) == "After Redpath the Corrupted Dies")
-- a creature calling up the next of its kind as it dies, which its summoner's own script also calls for, gets no note
check("mana surge no note", NpcField(6550, NS.NPC.NOTE) == nil)

-- Elven Legends is done by hearing Lorekeeper Lydros out in Dire Maul, credited by an action list of his: he's its
-- objective (with none, the route went straight to the turn-in)
do
    local lydros = false
    for _, t in ipairs(NS.Objectives.Targets(7481)) do
        for _, s in ipairs(t.sources or {}) do
            lydros = lydros or (s[1] == "n" and s[2] == 14368)
        end
    end
    check("action list credit", lydros)
end

-- Ogre Tannin leads only to the basket that always holds it, not to Knot Thimblejack's Cache nearer by, which holds
-- it a third of the time
do
    local basket, cache = false, false
    for _, t in ipairs(O.Targets(5518)) do
        for _, s in ipairs(t.item == 18240 and O.Sources(t) or {}) do
            basket = basket or (s[1] == "o" and s[2] == 179499)
            cache = cache or (s[1] == "o" and s[2] == 179501)
        end
    end
    check("sure object over a chance one", basket and not cache)
end

-- Zorbin's Ultra-Shrinker zaps five kinds of giant: the note names the first and counts the rest, and the item is
-- still found from it; two creatures are both named
do
    local note = O.BaitNote({ { "n", 14603 }, { "n", 14604 }, { "n", 14638 }, { "n", 14639 }, { "n", 14640 } })
    check("several used-on counted", note == "Use Zorbin's Ultra-Shrinker on a Shore Strider or 4 Others", note)
    check("item from counted note", O.ItemNamed(7003, note) == 18904)
    note = O.BaitNote({ { "n", 14603 }, { "n", 14604 } })
    check("two used-on named", note == "Use Zorbin's Ultra-Shrinker on a Shore Strider or a Land Walker", note)
    -- one creature made from four (Discordant Surge) is counted the same way
    note = O.BaitNote({ { "n", 13279 } })
    check("one made from many", note == "Use Aspect of Neptulon on a Blighted Horror or 3 Others", note)
    -- one alone keeps its own note
    check("one used-on alone", O.BaitNote({ { "n", 14603 } }) == "Use Zorbin's Ultra-Shrinker on a Shore Strider")
end

-- A quest in the log that the data doesn't have (a server's own quest) has no targets and doesn't break the escort
-- check
do
    local custom = Char({ [27012] = S.INCOMPLETE }, {})
    check("unknown quest has no targets", NS.Data.quests[27012] == nil and #O.Targets(27012) == 0)
    check("unknown quest not escorting", not O.Escorting(custom))
end

-- A module adds a server's own quest with an area to explore at a dungeon's door: its objective is that area, even
-- after its objectives were looked up while the data didn't have it, and a quest the data has isn't replaced
do
    local P = NS.Module.Patch
    local before = #O.Targets(990600)
    local trigger = P.Trigger(571, 5675, 481, 30)
    local added = P.AddQuest(990600, "Test Dungeon: Followup", { [NS.Q.MIN_LEVEL] = 80, [NS.Q.TRIGGERS] = { trigger } })
    local t = O.Targets(990600)[1]
    check("added quest record", before == 0 and added and NS.Data.quests[990600][NS.Q.NAME] == "Test Dungeon: Followup"
        and NS.Data.quests[990600][NS.Q.MIN_LEVEL] == 80 and NS.Data.quests[990600][NS.Q.LEVEL] == -1)
    check("added quest explore target", t ~= nil and t.kind == K.EXPLORE and t.point[1] == 571 and t.point[2] == 5675
        and t.point[4] == 30)
    check("known quest not replaced", P.AddQuest(7, "Other", {}) == false and NS.Data.quests[7][NS.Q.NAME] ~= "Other")
    check("added quest not escorting", not O.Escorting(Char({ [990600] = S.INCOMPLETE }, {})))
    NS.Data.quests[990600] = nil
    O.Forget(990600)
end
