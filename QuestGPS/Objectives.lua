local _, NS = ...

-- Works out where the objectives of the quests in the log are on a zone map. Drawing is in MapPins.lua.

local Q, ITEM, NPC, OBJ, STATUS = NS.Q, NS.ITEM, NS.NPC, NS.OBJ, NS.STATUS

local O = {}
NS.Objectives = O

-- Kinds, drawn in this order of importance when targets share a spot
O.KIND = { KILL = 1, OBJECT = 2, LOOT = 3, EXPLORE = 4, AREA = 5 }
local K = O.KIND
local LINE_TYPE = { [K.KILL] = "monster", [K.OBJECT] = "object", [K.LOOT] = "item" }
-- Blizzard's objective area for an objective a script completes
local SCRIPTED_SLOT = 16

-- The quest log line type a target's line has: a scripted objective's is an event
local REP_DONE = { text = "Reputation Reached", type = "reputation", done = true }

local function LineType(t)
    return (t.rep and "reputation") or (t.scripted and "event") or LINE_TYPE[t.kind]
end

-- An item that works farther than this (yards) from its place says so: there's no exact spot to look for
O.WIDE_REACH = 40

-- Objectives within this share of the map's width or height make one marker
O.CELL = 0.025

local function Name(gkind, id)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    return rec and rec[1] or "?"
end

-- Where an item comes from: { {gkind, id, note} } of the creatures that drop it, the objects that hold it and the
-- vendors that sell it. Objects holding it only by chance are left out when one always holds it: Ogre Tannin's
-- basket upstairs always has it, Knot Thimblejack's Cache nearer by a third of the time.
local function ItemSources(item)
    local sources = {}
    local drops, objects = item and item[ITEM.DROPS] or {}, item and item[ITEM.OBJECTS] or {}
    for i = 1, #drops, 2 do
        sources[#sources + 1] = { "n", drops[i], drops[i + 1] > 0 and (drops[i + 1] .. "%") or nil }
    end
    local sure = 0
    for i = 2, #objects, 2 do
        sure = objects[i] >= 100 and 100 or sure
    end
    for i = 1, #objects, 2 do
        if objects[i + 1] >= sure then
            sources[#sources + 1] = { "o", objects[i], objects[i + 1] > 0 and (objects[i + 1] .. "%") or nil }
        end
    end
    for _, vendor in ipairs(item and item[ITEM.VENDORS] or {}) do
        sources[#sources + 1] = { "n", vendor, "vendor" }
    end
    local skins = item and item[ITEM.GATHER] and item[ITEM.GATHER][1] or {}
    for i = 1, #skins, 2 do
        sources[#sources + 1] = { "n", skins[i], "skin " .. skins[i + 1] .. "%" }
    end
    return sources
end

-- A spot in a zone to fish in, its map's middle: { map, x, y, radius } like an area trigger, and the zone's name
local function ZonePoint(zone)
    local found, name
    for _, a in pairs(NS.Data.maps) do
        if not found and a[2] == zone then
            found, name = { a[1], (a[6] + a[7]) / 2, (a[4] + a[5]) / 2, 150 }, a[8] or a[3]
        end
    end
    return found, name
end

local GATHER_VERB = { [333] = "Disenchant for", [755] = "Prospect for", [773] = "Mill for" }

-- An objective item nothing drops or sells, made by using another item: made = { item, name, get = where that
-- item comes from, use = the objects it's used at, or nil, box = the container that item comes in when nothing else
-- gives it (the Book of Aquor, in the Eridan's Supplies the quest hands over), boxName }
-- What creatures an item is used on, named together: one by its name, with no article when it stands in one place
-- (Onyxia); several by the first two words or more their names share ("a Burning Blade"), else the last ("an Ooze"),
-- else two by both names, more by the first "or Similar"
function O.TargetPhrase(names, unique)
    local words = {}
    for i, name in ipairs(names) do
        words[i] = {}
        for w in name:gmatch("%S+") do words[i][#words[i] + 1] = w end
    end
    local first = words[1]
    local head, tail = #first, #first
    for i = 2, #words do
        local n = 0
        while first[n + 1] and first[n + 1] == words[i][n + 1] do n = n + 1 end
        local m = 0
        while first[#first - m] and first[#first - m] == words[i][#words[i] - m] do m = m + 1 end
        head, tail = math.min(head, n), math.min(tail, m)
    end
    local phrase = #names == 1 and names[1]
        or head >= 2 and table.concat(first, " ", 1, head)
        or tail >= 1 and table.concat(first, " ", #first - tail + 1)
        or #names == 2 and (names[1] .. " or " .. names[2])
        or names[1] .. " or Similar"
    return (#names == 1 and unique) and phrase or ((phrase:find("^[AEIOU]") and "an " or "a ") .. phrase)
end

local NO_SPAWNS = {}

-- made: {maker item, object or -creature, ...}, an objective item's MADE_FROM or a credit bunny's
-- NS.Data.creditItems entry. Used on creatures, it says so: "Use Burning Gem on a Burning Blade, Then Kill It"
-- (NS.Data.killAfterUse: the item comes when the creature dies with its spell on)
local function MadeFrom(made)
    local out
    if made then
        local maker = NS.Data.items[made[1]]
        local name = maker and maker[ITEM.NAME] or "?"
        local use, names, seen, spots = {}, {}, {}, 0
        for i = 2, #made do
            local creature = made[i] < 0 and NS.Data.npcs[-made[i]]
            use[#use + 1] = made[i] < 0 and { "n", -made[i] } or { "o", made[i] }
            if creature and not seen[creature[NPC.NAME]] then
                seen[creature[NPC.NAME]] = true
                names[#names + 1] = creature[NPC.NAME]
            end
            for _, packed in pairs(creature and creature[NPC.SPAWNS] or NO_SPAWNS) do
                spots = spots + #packed / 6
            end
        end
        local on = #names > 0 and O.TargetPhrase(names, spots <= 1) or nil
        local kill = NS.Data.killAfterUse and NS.Data.killAfterUse[made[1]]
        local get = ItemSources(maker)
        local boxes = #get == 0 and maker and maker[ITEM.CONTAINERS]
        local box = boxes and NS.Data.items[boxes[1]]
        out = { item = made[1], name = name, get = get,
            use = #use > 0 and use or nil, box = box and boxes[1] or nil, boxName = box and box[ITEM.NAME] or nil,
            useNote = (on or kill) and ("Use " .. name .. (on and (" on " .. on) or "")
                .. (kill and ", Then Kill It" or "")) or nil }
    end
    return out
end

-- Whether any of these sources has a spawn, usual or for an event
local function AnySpawned(sources)
    local found = false
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]] or s[1] == "o" and NS.Data.objects[s[2]] or nil
        found = found or (rec ~= nil and (rec[s[1] == "n" and NPC.SPAWNS or OBJ.SPAWNS] ~= nil
            or rec[s[1] == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS] ~= nil))
    end
    return found
end

-- Whether every one of these sources is a creature its bait calls up
local function AllBaited(sources)
    local all = #sources > 0
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        all = all and rec and rec[NPC.BAIT] ~= nil
    end
    return all and true or false
end

-- The repeatable quests whose hand-in calls up these creatures, when nothing else gives them, as NPC.CALLED_BY has it
-- ({ seconds they stay, quests... }): Seal of the Earth's two copies for Hematus. Nil otherwise.
local function HandInFor(sources)
    local called = sources and #sources > 0
    for _, s in ipairs(sources or {}) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        called = called and rec and rec[NPC.CALLED_BY] ~= nil
    end
    return called and NS.Data.npcs[sources[1][2]][NPC.CALLED_BY] or nil
end

-- These sources without the creatures a hand-in calls up
local function Standing(sources)
    local out = {}
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        if not (rec and rec[NPC.CALLED_BY]) then
            out[#out + 1] = s
        end
    end
    return out
end

-- The battleground every spawn of these NPCs and objects is in, as its name and map; false when one spawns
-- anywhere else, nil when none spawns at all
local NONE_TARGETS = {}
local NONE = {}
local function BattlegroundOf(list)
    local bgs = NS.Data.battlegrounds or {}
    local found
    for _, s in ipairs(list or {}) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]] or s[1] == "o" and NS.Data.objects[s[2]] or nil
        local maps = {}
        for m in pairs(rec and rec[s[1] == "n" and NPC.SPAWNS or OBJ.SPAWNS] or {}) do
            maps[#maps + 1] = m
        end
        for _, byMap in pairs(rec and rec[s[1] == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS] or {}) do
            for m in pairs(byMap) do
                maps[#maps + 1] = m
            end
        end
        for _, m in ipairs(maps) do
            found = found ~= false and bgs[m] and (found == nil or found == m) and m or false
        end
    end
    return found and NS.Data.battlegrounds[found] or found, found or nil
end

-- The battleground a quest is turned in inside of (Alterac Valley), as its name and map, or nil
function O.QuestBattleground(qid)
    local q = NS.Data.quests[qid]
    local ends = {}
    for _, n in ipairs(q and q[Q.END_NPCS] or {}) do ends[#ends + 1] = { "n", n } end
    for _, o in ipairs(q and q[Q.END_OBJECTS] or {}) do ends[#ends + 1] = { "o", o } end
    local name, map = BattlegroundOf(ends)
    return name or nil, name and map or nil
end

-- A quest's objectives, each { kind, slot, name, sources = { {gkind, id, note} }, point = {map, x, y}, made }.
-- O.Sources gives where to go for one now.
local targetCache = {}

-- Drops a quest's objectives worked out before, for one whose record was just added
function O.Forget(qid)
    targetCache[qid] = nil
end

function O.Targets(qid)
    local targets = targetCache[qid]
    if not targets then
        targets = {}
        local q = NS.Data.quests[qid] or NONE
        for _, o in ipairs(q[Q.NPC_OBJECTIVES] or {}) do
            local id, slot = o[1], o[3]
            if id > 0 then
                local sources = { { "n", id } }
                for i = 4, #o do
                    sources[#sources + 1] = { "n", o[i] }
                end
                -- a credit bunny an item's use credits (Silithid Eggs fed to a Venomhide Hatchling): get the item,
                -- then use it
                local credit = NS.Data.creditItems and NS.Data.creditItems[id]
                local made = credit and MadeFrom(credit) or nil
                if made and not made.use then
                    -- used anywhere: nowhere to go but for more of it, used from the tracker's item button
                    made.anywhere = true
                end
                -- a creature no one spawns that an item calls up (Shy-Rotam, with Sacred Frostsaber Meat at
                -- Frostsaber Rock): got first, then used at the objective's area (O.LockNeed)
                local rec = NS.Data.npcs[id]
                local calledBy = rec and rec[NPC.SUMMONED_BY] and not rec[NPC.SPAWNS] and not rec[NPC.EVENT_SPAWNS]
                    and rec[NPC.SUMMONED_BY][1] or nil
                -- one that follows the player to another creature for its credit (the Tamed Kodo, to Smeed)
                local led = rec and rec[NPC.LED_TO]
                targets[#targets + 1] = { kind = K.KILL, slot = slot, name = Name("n", id), sources = sources,
                    made = made, calledBy = calledBy,
                    led = led and { aura = led[1], at = { { "n", led[2] } }, note = led[3] } or nil }
            else
                targets[#targets + 1] = { kind = K.OBJECT, slot = slot, name = Name("o", -id), sources = { { "o", -id } } }
            end
        end
        -- a reputation goal (Gelkis Alliance: Friendly with the Gelkis Clan Centaur): its line in the log, done at the
        -- creatures whose kills raise it (Magram centaurs), the reputation most of them give kept for the kills left
        -- (+20; Khan Shaka's +25 is one kill)
        local goal = q[Q.REP_GOAL]
        if goal then
            local kills = NS.Data.repKills and NS.Data.repKills[goal[1]] or NONE
            local sources, count, usual = {}, {}, 0
            -- named for what to kill: the faction most of those creatures belong to ("Kill Magram Clan Centaur")
            local sides, side = {}, nil
            local tops = {}
            for k = 1, #kills, 3 do
                local value = kills[k + 1]
                sources[#sources + 1] = { "n", kills[k] }
                count[value] = (count[value] or 0) + 1
                usual = (count[value] > (count[usual] or 0) or (count[value] == count[usual] and value > usual))
                    and value or usual
                tops[kills[k + 2]] = true
                local rec = NS.Data.npcs[kills[k]]
                local f = rec and rec[NPC.REP_FACTION]
                if f then
                    sides[f] = (sides[f] or 0) + 1
                    side = (not side or sides[f] > sides[side]) and f or side
                end
            end
            -- kills raise the standing only up to a rank (the Magram's to Honored): for each highest standing, from
            -- the lowest, the creatures still raising it below that
            local byTop = {}
            for top in pairs(tops) do
                local list = {}
                for k = 1, #kills, 3 do
                    list[#list + 1] = kills[k + 2] >= top and sources[(k + 2) / 3] or nil
                end
                byTop[#byTop + 1] = { top = top, sources = list }
            end
            table.sort(byTop, function(a, b) return a.top < b.top end)
            local enemy = side and NS.Data.factions[side]
            -- matched to its log line by the faction's name ("Gelkis Clan Centaur: Neutral / Friendly")
            local faction = NS.Data.factions[goal[1]] or "Reputation"
            targets[#targets + 1] = { kind = K.KILL,
                name = enemy and ("Kill " .. enemy) or faction, lower = faction:lower(), sources = sources,
                rep = { faction = goal[1], value = goal[2], perKill = usual, byTop = byTop } }
        end
        -- the item the giver hands over is no objective of its own: the log lists no line for it (Zapper Fuel's
        -- Unloaded Zapper)
        for _, o in ipairs(q[Q.ITEM_OBJECTIVES] or {}) do
            if o[1] ~= q[Q.SOURCE_ITEM] then
                local item = NS.Data.items[o[1]]
                local sources = ItemSources(item)
                -- made from another item when nothing that gives it is placed (a Morrowgrain plant grows only from
                -- a used Evergreen Pouch)
                local made = not AnySpawned(sources) and item and MadeFrom(item[ITEM.MADE_FROM]) or nil
                -- or dropped only by a creature its bait calls up, when the bait comes from somewhere known: the bait
                -- got first, then used where the creature comes (Enchanted Sea Kelp at the Seaworn Altar for Dagun).
                -- That's the creature's own spot: MADE_FROM's place for a bait can be wrong (Frostmaw's names the
                -- Flame of Uzel, not Growless Cave).
                local called = not made and item and AllBaited(sources) and MadeFrom(item[ITEM.MADE_FROM]) or nil
                if called and #called.get > 0 then
                    called.use, called.bait, made = sources, true, called
                end
                -- unless what it's made from comes from nowhere placed while a profession can make or gather it
                -- (Lesser Nether Essence, from a Greater one only disenchanting gives)
                if made and not AnySpawned(made.get) and (item[ITEM.CRAFT] or item[ITEM.GATHER]) then
                    made = nil
                end
                -- made by a profession, when nothing that gives it is ever placed (Rugged Armor Kit's droppers never
                -- spawn): crafted at its spell focus (an anvil), or anywhere when it has none
                local placed = AnySpawned(sources)
                local craft = not made and not placed and item and item[ITEM.CRAFT] or nil
                if craft then
                    sources = {}
                    local stations = NS.Data.spellFocus and NS.Data.spellFocus[craft[4]]
                    for _, focus in ipairs(stations or {}) do
                        sources[#sources + 1] = { "o", focus }
                    end
                end
                -- gathered with nothing placed to loot it from: fished in its zone ("Fish in Stranglethorn Vale"),
                -- or disenchanted, prospected or milled anywhere with that profession
                local gather = not made and not craft and not placed and item and item[ITEM.GATHER] or nil
                local point, gatherNote, verb
                local fishZone = gather and gather[2] and gather[2][1]
                if fishZone then
                    local zoneName
                    point, zoneName = ZonePoint(fishZone)
                    gatherNote = point and ("Fish in " .. (zoneName or "Its Zone")) or nil
                end
                if gather and not point and (gather[3] or 0) > 0 then
                    craft, verb = { gather[3], 0, {}, 0 }, GATHER_VERB[gather[3]]
                end
                -- found only in a container: get the container and open it (the Extraordinary Egg, in an Egg Crate),
                -- the container's quest when a quest gives it
                local boxes = item and item[ITEM.CONTAINERS]
                local box = not (made or craft or point or placed) and boxes and NS.Data.items[boxes[1]] or nil
                if box then
                    made = MadeFrom({ boxes[1] })
                end
                targets[#targets + 1] = { kind = K.LOOT, slot = o[3], item = o[1], count = o[2],
                    name = item and item[ITEM.NAME] or "?", sources = sources, made = made, craft = craft,
                    verb = verb, point = point, gather = gatherNote, opens = box ~= nil or nil,
                    rewardedBy = item and item[ITEM.REWARDED_BY] or box and box[ITEM.REWARDED_BY] }
            end
        end
        for _, t in ipairs(q[Q.TRIGGERS] or {}) do
            local trigger = NS.Data.triggers[t]
            if trigger then
                targets[#targets + 1] = { kind = K.EXPLORE, name = q[Q.NAME], point = trigger }
            end
        end
        -- the creature or object whose script completes the quest: one to use or talk to, or to kill; done beside
        -- another creature when its script acts only there (the Corrupted Saber, following you, beside Winna Hazzard)
        for _, s in ipairs(q[Q.SCRIPTED] or {}) do
            local gkind, id = s[1] > 0 and "n" or "o", math.abs(s[1])
            local at = s[3] and { "n", s[3] } or { gkind, id }
            -- a follower an item summons (Winna's Kitten Carrier, used up at the moonwell): summoned first, where
            -- the item is used, while it's held (O.Sources)
            local rec = s[3] and gkind == "n" and NS.Data.npcs[id]
            local summon = rec and rec[NPC.SUMMONED_BY] and rec[NPC.SUMMONED_BY][1]
            targets[#targets + 1] = { kind = s[2] == 1 and K.KILL or K.OBJECT, slot = SCRIPTED_SLOT,
                name = Name(at[1], at[2]), sources = { at }, scripted = true,
                follower = summon and { { gkind, id } }, summon = summon }
        end
        -- what to do where no place is known (NS.Data.targetNotes: "Win Arathi Basin"), by the target's item, its
        -- creature or object, or its first source
        local notes = NS.Data.targetNotes or {}
        -- a quest turned in inside a battleground is done there: its targets are only those spawned there (not
        -- Alterac Valley's officers standing in Alterac Mountains), and each says to queue
        local questBg, bgMap = O.QuestBattleground(qid)
        for _, t in ipairs(bgMap and targets or NONE_TARGETS) do
            local kept = {}
            for _, s in ipairs(t.sources or {}) do
                local rec = s[1] == "n" and NS.Data.npcs[s[2]] or s[1] == "o" and NS.Data.objects[s[2]] or nil
                local spawns = rec and rec[s[1] == "n" and NPC.SPAWNS or OBJ.SPAWNS]
                if spawns and spawns[bgMap] then
                    kept[#kept + 1] = s
                end
            end
            t.sources = kept
        end
        for _, t in ipairs(targets) do
            local first = t.sources and t.sources[1]
            local bg = questBg or BattlegroundOf(t.sources) or nil
            t.hint = (t.item and notes["i" .. t.item]) or (first and notes[first[1] .. first[2]])
                or (bg and ("Queue for " .. bg)) or nil
        end
        -- an escort: done where the creature's walk ends, staying with it on the way (O.Escorting)
        local escort = q[Q.ESCORT]
        if escort and escort[2] then
            local who = Name("n", escort[1])
            targets[#targets + 1] = { kind = K.EXPLORE, slot = SCRIPTED_SLOT, name = who, scripted = true,
                point = { escort[2], escort[3], escort[4], 20 }, escort = escort[1], hint = "Stay With " .. who }
        end
        -- an event the server's own code completes, with nothing above to say where (Gauging the Resonant
        -- Frequency: the scanners it hands over, dropped at the Singing Ridge): its log line keeps the quest open,
        -- and Blizzard's objective area for it is the place, with the item it hands over on the button
        local event = bit.band(q[Q.FLAGS] or 0, NS.QF.EVENT_LINE) ~= 0 and not (q[Q.TRIGGERS] or NONE)[1]
            and not (q[Q.SCRIPTED] or NONE)[1] and not escort
        if event then
            -- one done by using an item near a place the server has for it (Grim Message: Nimboya's Laden Pike, within
            -- 100 yards of either Witherbark Village) is done there
            local focus = q[Q.FOCUS]
            local sources = focus and {} or nil
            for i = 4, focus and #focus or 0 do
                sources[#sources + 1] = { "o", focus[i] }
            end
            targets[#targets + 1] = { kind = K.EXPLORE, slot = SCRIPTED_SLOT, name = q[Q.NAME], scripted = true,
                uses = focus and focus[2] > 0 and focus[2] or q[Q.SOURCE_ITEM], sources = sources,
                reach = focus and focus[1], spot = focus and Name("o", focus[4]),
                usesMaker = focus and focus[3] > 0 and focus[3] or nil,
                hint = focus and focus[1] > O.WIDE_REACH and ("Anywhere Within %d yd"):format(focus[1]) or nil }
        end
        for _, t in ipairs(targets) do
            -- called up by handing in a repeatable quest: those quests, and the seconds it stays
            local called = not t.rewardedBy and not t.made and HandInFor(t.sources) or nil
            t.handIns = called and { select(2, unpack(called)) }
            t.stays = called and called[1]
            -- with others standing there to give it, the ones called up don't count: the Gorilla Fang that calls an
            -- Enraged Silverback Gorilla isn't got from it
            t.sources = t.sources and not called and Standing(t.sources) or t.sources
        end
        targetCache[qid] = targets
    end
    return targets
end

-- Whether Blizzard's objective area numbered `slot` belongs to one of the targets: one with that number, or one
-- with no number and nothing to place it by. Frostmaw's 11 and The Sacred Flame's 10 belong to none.
function O.AreaCounts(targets, slot)
    for _, t in ipairs(targets) do
        if t.slot == slot or (t.slot == nil and not t.point) then
            return true
        end
    end
    return false
end

-- Whether Blizzard's objective area numbered `slot` should stand in for one of the quest's targets: it belongs to
-- one (O.AreaCounts) that no other quest gives. One that does leads to that quest wherever it is: A Sample of
-- Slime's Corrupted Felwood Sample comes from a Felwood quest, and its area marked in Undercity made it look like an
-- Undercity quest, so a zone route there ended with it unfinished. Route stops skip such areas too (helperSlots).
function O.AreaNeeded(state, targets, slot)
    for _, t in ipairs(targets) do
        if (t.slot == slot or (t.slot == nil and not t.point)) and not O.Helper(state, t) and not O.Pool(state, t) then
            return true
        end
    end
    return false
end

-- Whether a bait was used up lately (O.CheckMakers saw the last one go) and none is held since: the creature it
-- calls up is out, so the step stays on it rather than sending the player off for more bait while Dagun is up
O.SUMMON_SECONDS = 300
local baitUsedAt = {}
-- The same once a quest whose hand-in calls it up (t.handIns) is handed in, for as long as the server keeps it there
local handedInAt = {}
function O.Summoned(t)
    local made = t.made
    local at = made and made.bait and baitUsedAt[made.item]
    local out = at and NS.Player.Held(made.item) < 1 and GetTime() - at < O.SUMMON_SECONDS
    for _, qid in ipairs(t.handIns or NONE) do
        out = out or (handedInAt[qid] and GetTime() - handedInAt[qid] < t.stays)
    end
    return out and true or false
end

-- The quests whose hand-in calls a creature up, as { [quest] = seconds it stays }
local callers
local function Callers()
    if not callers then
        callers = {}
        for _, rec in pairs(NS.Data.npcs) do
            local called = rec[NPC.CALLED_BY]
            for i = 2, called and #called or 0 do
                callers[called[i]] = math.max(callers[called[i]] or 0, called[1])
            end
        end
    end
    return callers
end

-- Which of them is being handed in, by its title, to NPC `npc` (nil at an object) with its items still held: others
-- share the title (Stranglethorn Fever to Fin Fizracket and to Witch Doctor Unbagwa, Locked Away at two objects)
function O.CallerHandedIn(title, npc)
    local found
    for qid in pairs(Callers()) do
        local q = NS.Data.quests[qid]
        local match = q ~= nil and q[Q.NAME] == title and (npc ~= nil) == (q[Q.END_NPCS] ~= nil)
        local here = npc == nil
        for _, n in ipairs(match and q[Q.END_NPCS] or NONE) do
            here = here or n == npc
        end
        for _, o in ipairs(match and q[Q.ITEM_OBJECTIVES] or NONE) do
            here = here and NS.Player.Held(o[1]) >= o[2]
        end
        found = found or (match and here and qid) or nil
    end
    return found
end

-- That quest handed in: its creature is out, so the way goes to it, and back to the hand-in once it's gone again
local goneIn = 0
local goneTimer = CreateFrame("Frame")
goneTimer:Hide()
goneTimer:SetScript("OnUpdate", NS.Timed(function(self, elapsed)
    goneIn = goneIn - elapsed
    if goneIn <= 0 then
        self:Hide()
        O.StepsChanged()
    end
end))

function O.HandedIn(qid)
    handedInAt[qid] = GetTime()
    goneIn = Callers()[qid] + 1
    goneTimer:Show()
    O.StepsChanged()
end

-- Where to go for a target now: its own sources, or for an item made from another, where that item comes from
-- until it's in your bags, then where it's used (nothing when that isn't known, so the objective area decides).
-- An item used anywhere keeps leading to where more of it comes from.
function O.Sources(t)
    local made = t.made
    local sources = t.sources or NONE
    if made then
        local held = not made.anywhere and NS.Player.Held(made.item) > 0
        sources = O.Summoned(t) and t.sources or (held and (made.use or NONE)) or made.get
    end
    -- a follower not summoned yet: where its item summons it
    if t.summon and NS.Player.Held(t.summon) > 0 then
        sources = t.follower
    end
    -- one following the player now: where it's brought
    if O.Leading(t) then
        sources = t.led.at
    end
    if t.rep then
        sources = O.RepSources(NS.Player.state, t)
    end
    return sources
end

-- "Use Fresh Carcass" for a target a bait summons (Preserved Threshadon Meat, Then Preserved Pheromone Mixture for
-- Lar'korwi), from the first of its sources that has one, or a source's own note when the server's code acts on it
-- ("Use Warts-B-Gone Lip Balm, Then /kiss a Lake Frog")
-- An item used on any of several creatures (Zorbin's Ultra-Shrinker on five kinds of giant, NPC.USED_ON) names the
-- first and counts the rest: "Use Zorbin's Ultra-Shrinker on a Shore Strider or 4 Others"; two are both named.
local function Article(name)
    return name:find("^[AEIOU]") and "an " or "a "
end

-- "After a Hand-In at Seal of the Earth", "After a Hand-In to Witch Doctor Unbagwa": for a creature a hand-in calls up
local function HandInNote(qid)
    local q = NS.Data.quests[qid]
    local npc, obj = q and q[Q.END_NPCS], q and q[Q.END_OBJECTS]
    return (npc and "After a Hand-In to " .. Name("n", npc[1])) or (obj and "After a Hand-In at " .. Name("o", obj[1]))
        or nil
end

-- ...for target t while its creature isn't out, nil otherwise
function O.HandInText(t)
    return t.handIns and not O.Summoned(t) and HandInNote(t.handIns[1]) or nil
end

function O.BaitNote(sources)
    local note, item
    local on, seen = {}, {}
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        local bait = rec and rec[NPC.BAIT]
        local used = rec and rec[NPC.USED_ON] and bait and #bait == 1 and bait[1]:match("^(.-) on ")
        item = item or (not note and used) or nil
        note = note or (rec and rec[NPC.NOTE]) or (bait and ("Use " .. table.concat(bait, ", Then ")))
            or (rec and rec[NPC.CALLED_BY] and HandInNote(rec[NPC.CALLED_BY][2])) or nil
        for _, name in ipairs(used and used == item and rec[NPC.USED_ON] or NONE) do
            if not seen[name] then
                seen[name] = true
                on[#on + 1] = name
            end
        end
    end
    if #on == 2 then
        note = ("Use %s on %s%s or %s%s"):format(item, Article(on[1]), on[1], Article(on[2]), on[2])
    elseif #on > 2 then
        note = ("Use %s on %s%s or %d Others"):format(item, Article(on[1]), on[1], #on - 1)
    end
    return note
end

-- The item a "Use ..." text starts with, by its name before " on " or a comma (the Amulet of Spirits, used on Spirit
-- of Kolk), among the quest's own items first (the one it hands over, its objectives' items and what they're made
-- from), else any item of that name. Nil for anything else.
local itemByName
function O.ItemNamed(qid, text)
    local used = text and text:match("^Use (.+)")
    local found
    if used then
        local q, targets = NS.Data.quests[qid], O.Targets(qid)
        for i = 0, q and #targets or -1 do
            local t = targets[i]
            local a, b = i == 0 and q[Q.SOURCE_ITEM] or (t and t.item), t and t.made and t.made.item
            for _, item in ipairs({ a or 0, b or 0 }) do
                local name = NS.Data.items[item] and NS.Data.items[item][ITEM.NAME]
                local after = name and used:sub(#name + 1, #name + 1)
                found = found or (name and used:sub(1, #name) == name and (after == "" or after == " " or after == ",")
                    and item) or nil
            end
        end
        if not found and not itemByName then
            itemByName = {}
            for id, rec in pairs(NS.Data.items) do
                itemByName[rec[ITEM.NAME]] = itemByName[rec[ITEM.NAME]] or id
            end
        end
        found = found or itemByName[used:match("^(.-) on ") or used:match("^(.-),") or used]
    end
    return found
end

-- A reputation goal's creatures whose kills still raise the standing, none once it's past every kill's rank
function O.RepSources(state, t)
    local standing = (state.rep or NONE)[t.rep.faction] or 0
    for _, tier in ipairs(t.rep.byTop) do
        if tier.top > standing then
            return tier.sources
        end
    end
    return NONE
end

-- Whether the player has an aura, helpful or harmful, by its spell's name (3.3.5's UnitAura takes names, and finds
-- only helpful ones unless told otherwise: the Kodo Kombobulator's is harmful), the names kept
local auraNames = {}
function O.HasAura(spell)
    local name = auraNames[spell] or GetSpellInfo(spell)
    auraNames[spell] = name
    return name ~= nil and (UnitAura("player", name) ~= nil or UnitAura("player", name, nil, "HARMFUL") ~= nil)
end

-- A reputation goal's kills left, as its stop's note ("About 150 Kills to Friendly"): the standing still to gain over
-- the most one kill gives, nil once reached
local STANDINGS = { { 42000, "Exalted" }, { 21000, "Revered" }, { 9000, "Honored" }, { 3000, "Friendly" },
    { 0, "Neutral" }, { -3000, "Unfriendly" }, { -6000, "Hostile" }, { -42000, "Hated" } }
-- Per kill, the gain last seen for the faction (a server can give more than the database says: +110 for a Magram
-- kill against AzerothCore's +20), else the data's
function O.RepNote(state, t)
    local goal = t.rep
    local left = goal and goal.value - ((state.rep or NONE)[goal.faction] or 0) or 0
    local perKill = goal and (NS.Player.repGain[goal.faction] or goal.perKill) or 0
    local note
    if left > 0 and perKill > 0 and #O.RepSources(state, t) > 0 then
        local name = "Hated"
        for k = #STANDINGS, 1, -1 do
            name = goal.value >= STANDINGS[k][1] and STANDINGS[k][2] or name
        end
        local kills = math.ceil(left / perKill)
        note = ("About %d %s to %s"):format(kills, kills == 1 and "Kill" or "Kills", name)
    end
    return note
end

-- Whether a target's creature is following the player to where its credit is given (t.led: the Tamed Kodo)
function O.Leading(t)
    return t.led ~= nil and O.HasAura(t.led.aura)
end

-- Whether a follower is out with the character: an item that summons one (Winna's Kitten Carrier) used up while its
-- quest's step with it is still open, a creature led to where it's credited (a Tamed Kodo), or an escort quest in the
-- log not yet done (Captured Arko'narin sets off as it's taken; it fails if she dies). Warps and flights would leave it behind, so travel goes on foot.
function O.Escorting(state)
    local escorting = false
    for qid, status in pairs(state.log) do
        local open = status == STATUS.INCOMPLETE
        escorting = escorting or (open and NS.Data.quests[qid] ~= nil and NS.Data.quests[qid][Q.ESCORT] ~= nil)
        local targets = open and not escorting and O.Targets(qid) or NONE
        for i, t in ipairs(targets) do
            local step = t.summon and not escorting and not (O.Line(state, qid, targets, i) or NONE).done
            escorting = escorting or (step and NS.Player.Held(t.summon) == 0) or O.Leading(t)
        end
    end
    return escorting
end

-- For an objective item only quests reward (Venomhide Baby Teeth): those quests the character's race can do, one
-- per title (the Horde and Alliance copies of a daily share theirs). The same for the quests whose hand-in calls up
-- its creature (t.handIns).
function O.RewardQuests(state, t)
    local list, seen = {}, {}
    for _, id in ipairs(t.rewardedBy or t.handIns or NONE) do
        local q = NS.Data.quests[id]
        local races = q and q[Q.RACES] or 0
        if q and not seen[q[Q.NAME]] and (races == 0 or bit.band(races, state.race or 0) ~= 0) then
            seen[q[Q.NAME]] = true
            list[#list + 1] = id
        end
    end
    return list
end

-- A helper quest's farming still to do: for each item it takes that isn't held yet, how many more divided by the
-- best chance a creature out in the world drops it (Invader's Scourgestones: 10 at 35%). An item whose droppers out in
-- the world have fewer than HELPER_SPAWNS spawn points between them costs HUGE (Corruptor's Scourgestones: five rares,
-- one spawn each, and dungeon bosses); one no creature drops (an object's, a vendor's) counts what's missing.
local HELPER_SPAWNS, POINT_CHARS, HUGE = 30, 6, math.huge
local function HelperCost(id)
    local cost = 0
    for _, ht in ipairs(O.Targets(id)) do
        local missing = ht.item and (ht.count or 1) - NS.Player.Held(ht.item) or 0
        local best, spawns, drops = 0, 0, 0
        for _, s in ipairs(missing > 0 and ht.sources or NONE) do
            local chance = s[1] == "n" and type(s[3]) == "string" and tonumber(s[3]:match("^(%d+)%%$"))
            local rec = chance and NS.Data.npcs[s[2]]
            local points = 0
            for m, packed in pairs(rec and rec[NPC.SPAWNS] or NONE) do
                points = points + (NS.Spawns.CONTINENTS[m] and #packed / POINT_CHARS or 0)
            end
            drops = drops + (chance and 1 or 0)
            if points > 0 then
                spawns, best = spawns + points, math.max(best, chance)
            end
        end
        cost = cost + ((missing <= 0 and 0) or (drops == 0 and missing)
            or (spawns >= HELPER_SPAWNS and missing * 100 / best) or HUGE)
    end
    return cost
end

-- The quest to do next for such an item (The Videre Elixir's elixir: Gregan Brewspewer hands it over for an Evoroot,
-- a repeatable hand-in), among those giving it that are in the log or open to take (not done already unless they
-- repeat, nor a daily done today): one in the log first; else the one whose items take the least farming out in the
-- world (HelperCost; one whose items are held, to hand in now, first). Several quests: the Argent Dawn Valor Token
-- comes from Minion's, Invader's or Corruptor's Scourgestones, repeatables done once a token; the Venomhide Baby
-- Tooth from four dailies, each once a day, the next one chosen as the last is handed in.
-- Or the quest whose hand-in calls up t's creature (Seal of the Earth, for Hematus), until it's out.
function O.Helper(state, t)
    -- what the quest gave is still to be opened first (a Corrupt Tested Sample, which the next hand-in can't add to)
    local opened = not (t.made and NS.Player.Held(t.made.item) > 0)
    local quests = (t.rewardedBy and opened) or (t.handIns and not O.Summoned(t))
    local best, bestCost, first
    for _, id in ipairs(quests and O.RewardQuests(state, t) or NONE) do
        local again = bit.band(NS.Data.quests[id][Q.FLAGS] or 0, NS.QF.REPEATABLE) ~= 0
        local open = state.log[id] ~= nil
            or ((again or not state.rewarded[id]) and NS.Availability.CanTake(state, id) == true)
        local cost = open and (state.log[id] ~= nil and -1 or HelperCost(id)) or nil
        first = first or (open and id) or nil
        if cost and cost < HUGE and (not bestCost or cost < bestCost) then
            best, bestCost = id, cost
        end
    end
    -- none easy to farm out in the world: the first open one still (a dungeon's drop, as before)
    return best or first
end

-- Repeatable hand-ins that all give t's item, worked as one pool (the Argent Dawn Valor Token from Minion's, Invader's
-- and Corruptor's Scourgestones): every item counts toward it whichever quest takes it. The pool's quests, one per
-- title, open to hand in, when two or more are; else nil.
local POOL_FLAGS = NS.QF.REPEATABLE + NS.QF.AUTOCOMPLETE
local PERIODIC = NS.QF.DAILY + NS.QF.WEEKLY + NS.QF.MONTHLY
function O.Pool(state, t)
    local pool
    for _, id in ipairs(t.rewardedBy and O.RewardQuests(state, t) or NONE) do
        local flags = NS.Data.quests[id][Q.FLAGS] or 0
        if bit.band(flags, POOL_FLAGS) == POOL_FLAGS and bit.band(flags, PERIODIC) == 0
            and NS.Availability.CanTake(state, id) == true then
            pool = pool or {}
            pool[#pool + 1] = id
        end
    end
    return pool and #pool >= 2 and pool or nil
end

-- How many hand-ins of quest `id` the items held make (100 Minion's Scourgestones: 5)
function O.HandIns(id)
    local n
    for _, ht in ipairs(O.Targets(id)) do
        if ht.item then
            local can = math.floor(NS.Player.Held(ht.item) / (ht.count or 1))
            n = n and math.min(n, can) or can
        end
    end
    return n or 0
end

-- What the pool's items held make, added up, and how many t still needs: covered once the first reaches the second
function O.PoolMade(_, t, pool)
    local made = 0
    for _, id in ipairs(pool) do
        made = made + O.HandIns(id)
    end
    return made, math.max((t.count or 1) - NS.Player.Held(t.item), 0)
end

-- The pool's quests worth farming for: those whose items creatures out in the world drop (HelperCost), not
-- Corruptor's Scourgestones' rares and dungeon bosses
function O.PoolFarm(pool)
    local farm = {}
    for _, id in ipairs(pool) do
        if HelperCost(id) < HUGE then
            farm[#farm + 1] = id
        end
    end
    return farm
end

-- Every copy of quest `id` the character can hand in (Minion's Scourgestones at Light's Hope, and their own side's
-- officer), so the nearest giver takes the hand-in
function O.Copies(state, t, id)
    local name, copies = NS.Data.quests[id][Q.NAME], {}
    for _, other in ipairs(t.rewardedBy or NONE) do
        local q = NS.Data.quests[other]
        local races = q and q[Q.RACES] or 0
        if q and q[Q.NAME] == name and (races == 0 or bit.band(races, state.race or 0) ~= 0) then
            copies[#copies + 1] = other
        end
    end
    return copies
end

-- How many times helper quest `helper` is to be done for target t: once for each of t's items still missing when it
-- repeats (five Pure Un'Goro Samples are five hand-ins of Testing for Impurities, whose slime samples are all got
-- first), else once; once too for a creature it calls up
function O.HelperTimes(t, helper)
    local flags = NS.Data.quests[helper] and NS.Data.quests[helper][Q.FLAGS] or 0
    local missing = t.item and not t.handIns and (t.count or 1) - NS.Player.Held(t.item) or 1
    return bit.band(flags, NS.QF.REPEATABLE) ~= 0 and math.max(missing, 1) or 1
end

-- A quest whose giver or turn-in only the dead see (Meet at the Grave's Gaeriyan): the item that kills the character
-- to see them (the Videre Elixir), or nil when the data names none; while that item isn't held, the quest that gives
-- it (O.Helper), to be done first; and the objects it has to be used at (its spell focus at the Tanaris graveyard),
-- or nil when it can be used anywhere
local itemTargets = {}
function O.DeadOnly(state, qid)
    local entry = NS.Data.deadOnly and NS.Data.deadOnly[qid]
    local item = entry and entry[1] ~= 0 and entry[1] or nil
    local at = item and #entry > 1 and entry or nil
    local helper
    if item and NS.Player.Held(item) < 1 then
        local t = itemTargets[item]
        if not t then
            local rec = NS.Data.items[item]
            t = { item = item, count = 1, rewardedBy = rec and rec[ITEM.REWARDED_BY] }
            itemTargets[item] = t
        end
        helper = O.Helper(state, t)
    end
    return item, helper, at
end

-- What a target's objects take to open that the character lacks, when every source of the target is such an
-- object (a chest that needs its key, an herb that needs Herbalism 150): what to say ("Needs Rod of Helcular",
-- "Needs Lockpicking 175"), and the key to get first when a key is one way in and the data knows where it comes
-- from, as a target of its own ({ item, count, name, sources }). Nil when nothing's missing.
local keyTargets = {}
local function KeyTarget(item, count)
    local key = item .. ":" .. (count or 1)
    local t = keyTargets[key]
    if t == nil then
        local rec = NS.Data.items[item]
        local sources = rec and ItemSources(rec) or NONE
        t = #sources > 0 and { item = item, count = count or 1, name = rec[ITEM.NAME], sources = sources } or false
        keyTargets[key] = t
    end
    return t or nil
end

-- An item to get as a target of its own (an orphan's whistle before its turn-in), nil when nothing gives it
function O.ItemTarget(item, count)
    return KeyTarget(item, count)
end

-- What a list of {item, count} needs the character lacks: what to say ("Needs 5 Intact Elemental Bracer", "Needs
-- Blacksmith Hammer"), and the first missing one to get, as a target of its own when the data knows where it comes
-- from. Nil when nothing's missing.
local function NeedsOf(list)
    local text, fetch
    for _, n in ipairs(list or NONE) do
        local want = math.max(n[2], 1)
        if not text and NS.Player.Held(n[1]) < want then
            local need = NS.Data.items[n[1]]
            text = "Needs " .. (n[2] > 1 and (n[2] .. " ") or "") .. (need and need[ITEM.NAME] or "an Item")
            fetch = KeyTarget(n[1], want)
        end
    end
    return text, fetch
end

-- What using an item takes that the character lacks: its spell's reagents and tools, and what the server's code
-- checks for (ITEM.USE_NEEDS)
function O.UseNeed(item)
    local rec = NS.Data.items[item]
    return NeedsOf(rec and rec[ITEM.USE_NEEDS])
end

local function Missing(state, ways)
    local open, key, skill = false, nil, nil
    for _, w in ipairs(ways) do
        if w[1] == 0 then
            open = open or NS.Player.Held(w[2]) > 0
            key = key or w[2]
        else
            local have = state.skills and state.skills[w[1]]
            open = open or (have ~= nil and have >= w[2])
            skill = skill or w
        end
    end
    return not open, key, skill
end

-- What crafting an item takes that the character lacks: the profession at the recipe's rank ("Needs Alchemy 175"),
-- else the recipe ("Needs Pattern: Mooncloth", to get first; "Use Pattern: Mooncloth" once held; a trainer's), else
-- the reagents and tools, the first missing one to get. Third, whether nothing can be done where it's made until
-- that's got (an unknown recipe not held).
local function CraftNeed(state, craft)
    local have = state.skills and state.skills[craft[1]]
    local name = NS.Data.skills[craft[1]] or "a Profession"
    local text, fetch, blocked
    if have == nil or have < craft[2] then
        text = "Needs " .. name .. (craft[2] > 0 and (" " .. craft[2]) or "")
    elseif not NS.Player.KnowsRecipe(craft) then
        local recipe = (craft[6] or 0) ~= 0 and NS.Data.items[craft[6]]
        if recipe and NS.Player.Held(craft[6]) > 0 then
            text = "Use " .. recipe[ITEM.NAME]
        elseif recipe then
            text, fetch, blocked = "Needs " .. recipe[ITEM.NAME], KeyTarget(craft[6], 1), true
        else
            text, blocked = "Learn It From a Trainer", true
        end
    else
        text, fetch = NeedsOf(craft[3])
    end
    return text, fetch, blocked
end

-- Loot needs' kinds (tools/build.py LOOT_*): an item held {item, count}, an aura one of these items worn gives
-- {items...}, a quest turned in, taken, taken or done {quest}, a skill {skill, rank}
O.LOOT = { HELD = 1, AURA = 2, REWARDED = 3, TAKEN = 4, TAKEN_OR_DONE = 5, SKILL = 6 }
local LOOT = O.LOOT

local function QuestName(qid)
    local q = NS.Data.quests[qid]
    return q and q[Q.NAME] or "Another Quest"
end

-- One loot need's lack: what to say, an item to get first, and whether nothing drops until then (wearing an item
-- held is done where you stand); nil when it's met
local function LootLack(state, need)
    local kind, text, fetch, blocked = need[1], nil, nil, true
    if kind == LOOT.HELD and NS.Player.Held(need[2]) < need[3] then
        local item = NS.Data.items[need[2]]
        text, fetch = "Needs " .. (item and item[ITEM.NAME] or "an Item"), KeyTarget(need[2], need[3])
    elseif kind == LOOT.AURA then
        local worn, held = false, nil
        for i = 2, #need do
            worn = worn or (IsEquippedItem and IsEquippedItem(need[i])) == 1
            held = held or (NS.Player.Held(need[i]) > 0 and need[i]) or nil
        end
        local item = NS.Data.items[held or need[2]]
        local name = item and item[ITEM.NAME] or "an Item"
        if not worn and held then
            text, blocked = "Equip " .. name, false
        elseif not worn then
            text, fetch = "Needs " .. name, KeyTarget(need[2], 1)
        end
    elseif kind == LOOT.REWARDED and not state.rewarded[need[2]] then
        text = "After " .. QuestName(need[2])
    elseif kind == LOOT.TAKEN and state.log[need[2]] == nil then
        text = "With " .. QuestName(need[2]) .. " Taken"
    elseif kind == LOOT.TAKEN_OR_DONE and state.log[need[2]] == nil and not state.rewarded[need[2]] then
        text = "With " .. QuestName(need[2]) .. " Taken"
    elseif kind == LOOT.SKILL and ((state.skills or NONE)[need[2]] or 0) < math.max(need[3], 1) then
        text = "Needs " .. (NS.Data.skills[need[2]] or "a Profession") .. (need[3] > 1 and (" " .. need[3]) or "")
    end
    return text, fetch, text ~= nil and blocked
end

-- What a character lacks for loot to drop (an item's LOOT_NEEDS, OR groups of needs, any group met being enough):
-- the first lack of the first group, an item to get first, and whether nothing drops until then; nil when met
function O.LootNeed(state, groups)
    local met = groups == nil
    for g = 1, groups and #groups or 0 do
        local lacks = false
        for _, need in ipairs(groups[g]) do
            lacks = lacks or LootLack(state, need) ~= nil
        end
        met = met or not lacks
    end
    local text, fetch, blocked
    for _, need in ipairs(not met and groups[1] or NONE) do
        if not text then
            text, fetch, blocked = LootLack(state, need)
        end
    end
    return text, fetch, blocked
end

function O.LockNeed(state, t)
    -- a follower still to summon: its item, used where it's summoned
    local summon = t.summon and NS.Player.Held(t.summon) > 0 and NS.Data.items[t.summon]
    if summon then
        return "Use " .. summon[ITEM.NAME]
    end
    -- a creature an item calls up: use it there, or get it first
    local caller = t.calledBy and NS.Data.items[t.calledBy]
    if caller then
        local held = NS.Player.Held(t.calledBy) > 0
        return (held and "Use " or "Needs ") .. caller[ITEM.NAME], not held and KeyTarget(t.calledBy, 1) or nil
    end
    if t.craft then
        return CraftNeed(state, t.craft)
    end
    -- an item to use at a place, not held yet: made by using the one the giver hands over (Nimboya's Pike, with 20
    -- Witherbark Skulls), or got where it comes from (the Shrine Bauble)
    if t.reach and NS.Player.Held(t.uses) < 1 then
        local maker = t.usesMaker and NS.Player.Held(t.usesMaker) > 0 and NS.Data.items[t.usesMaker]
        local text, fetch
        if maker then
            text, fetch = O.UseNeed(t.usesMaker)
            text = text or ("Use " .. maker[ITEM.NAME])
        else
            fetch = KeyTarget(t.uses, 1)
            text = fetch and ("Needs " .. fetch.name) or nil
        end
        return text, fetch
    end
    -- an item made by using another, with that one held: what using it takes (O.UseNeed)
    local made = t.made
    if made and NS.Player.Held(made.item) > 0 then
        return O.UseNeed(made.item)
    end
    -- loot that drops only for a character meeting conditions (Corrupted Soul Shards with a Cenarion Beacon held):
    -- what's missing first, and nothing to kill for it until then
    local rec = t.item and NS.Data.items[t.item]
    local lootText, lootFetch, lootBlocked = O.LootNeed(state, rec and rec[ITEM.LOOT_NEEDS])
    if lootText then
        return lootText, lootFetch, lootBlocked
    end
    local sources = O.Sources(t)
    -- a target the server's code lets happen only for items held (Terokk, summoned for a Time-Lost Offering)
    for _, s in ipairs(sources) do
        local byKind = NS.Data.scriptNeeds and NS.Data.scriptNeeds[s[1]]
        local text, fetch = NeedsOf(byKind and byKind[s[2]])
        if text then
            return text, fetch
        end
    end
    local locked, key, skill = #sources > 0, nil, nil
    for _, s in ipairs(sources) do
        local rec = s[1] == "o" and NS.Data.objects[s[2]]
        local ways = rec and rec[OBJ.LOCK]
        local missing, k, sk = false, nil, nil
        if ways then
            missing, k, sk = Missing(state, ways)
        end
        locked = locked and missing
        key, skill = key or k, skill or sk
    end
    local text
    if locked and key then
        local rec = NS.Data.items[key]
        text = "Needs " .. (rec and rec[ITEM.NAME] or "a Key")
    elseif locked and skill then
        local name = NS.Data.skills[skill[1]] or "a Profession"
        text = "Needs " .. name .. (skill[2] > 0 and (" " .. skill[2]) or "")
    end
    return text, locked and key and KeyTarget(key) or nil
end

-- The items an objective's step depends on, as { item, count } pairs: having that many or not changes where to go
-- (what it's made from and the box that comes in, what summons or calls its creature, what using its maker takes,
-- the conditions its loot drops under, a craft's reagents and recipe, its places' keys and what the server's code
-- asks there). Its own item's count is the log's to follow (O.CheckMakers).
local function Watched(t)
    local out = {}
    local function Add(item, count)
        if item and item ~= 0 then out[#out + 1] = { item, math.max(count or 1, 1) } end
    end
    local made = t.made
    Add(made and made.item)
    Add(made and made.box)
    Add(t.summon)
    Add(t.calledBy)
    Add(t.reach and t.uses)
    Add(t.usesMaker)
    local usesMaker = t.usesMaker and NS.Data.items[t.usesMaker]
    for _, n in ipairs(usesMaker and usesMaker[ITEM.USE_NEEDS] or NONE) do Add(n[1], n[2]) end
    local maker = made and NS.Data.items[made.item]
    for _, n in ipairs(maker and maker[ITEM.USE_NEEDS] or NONE) do Add(n[1], n[2]) end
    local rec = t.item and NS.Data.items[t.item]
    for _, group in ipairs(rec and rec[ITEM.LOOT_NEEDS] or NONE) do
        for _, n in ipairs(group) do
            if n[1] == O.LOOT.HELD then Add(n[2], n[3]) end
            for k = 2, n[1] == O.LOOT.AURA and #n or 1 do Add(n[k]) end
        end
    end
    for _, n in ipairs(t.craft and t.craft[3] or NONE) do Add(n[1], n[2]) end
    Add(t.craft and t.craft[6])
    -- what a quest giving the item takes (Testing for Impurities' Un'Goro Slime Sample), at every count up to what
    -- all of t's items take (O.HelperTimes): once enough are held, the way goes on to handing that quest in, in
    -- another zone
    for _, h in ipairs(t.rewardedBy or t.handIns or NONE) do
        local hq = NS.Data.quests[h]
        for _, o in ipairs(hq and hq[Q.ITEM_OBJECTIVES] or NONE) do
            for n = 1, math.min(o[2] * (t.count or 1), 40) do Add(o[1], n) end
            -- and each hand-in's worth beyond that, for a pool (200 Minion's Scourgestones, 20 a token)
            for n = 2 * o[2], o[2] * (t.count or 1), o[2] do Add(o[1], n) end
        end
    end
    for _, s in ipairs(t.sources or NONE) do
        local obj = s[1] == "o" and NS.Data.objects[s[2]]
        for _, w in ipairs(obj and obj[OBJ.LOCK] or NONE) do
            if w[1] == 0 then Add(w[2]) end
        end
        local byKind = NS.Data.scriptNeeds and NS.Data.scriptNeeds[s[1]]
        for _, n in ipairs(byKind and byKind[s[2]] or NONE) do Add(n[1], n[2]) end
    end
    return out
end

-- ...kept per target, since they come from the data alone
local watchedBy = {}
function O.WatchedBy(t)
    local list = watchedBy[t]
    if not list then
        list = Watched(t)
        watchedBy[t] = list
    end
    return list
end

-- One objective's step now, the one answer every part asks (the route, map and minimap markers, the tracker,
-- tooltips, nameplates, the arrow's item, an instance guide): {
--   t, line, done: the target, its log line, and whether that's done;
--   own: where the objective itself is done now (O.Sources), possibly nowhere (an item used anywhere);
--   need: what has to be got first, as a target of its own ({ item, count, name, sources }), or nil, with lockText
--     ("Needs Gem of the Second Khan", "Use Sacred Frostsaber Meat") and blocked (nothing to do there until then);
--   now: where to go now, the need's sources while there's one, else own;
--   note: what to do there ("Use Amulet of Spirits on Spirit of Gelk"), or nil;
--   item: the item to use there, or nil;
--   watch: the items whose counts change any of this }
function O.Step(state, qid, i)
    local targets = O.Targets(qid)
    local t = targets[i]
    local line = O.Line(state, qid, targets, i)
    local done = line ~= nil and line.done == true
    local own, lockText, need, blocked = NONE, nil, nil, nil
    if not done then
        own = O.Sources(t)
        lockText, need, blocked = O.LockNeed(state, t)
    end
    local now = need and need.sources or own
    local made = t.made
    local using = made and own ~= made.get and #own > 0 and made.useNote or nil
    local note = need and O.BaitNote(need.sources)
        or using
        or (lockText and lockText:find("^Use ") and lockText)
        or (not O.Summoned(t) and O.BaitNote(own))
        or nil
    local item
    if not done then
        item = need and O.ItemNamed(qid, note)
            or (t.summon and NS.Player.Held(t.summon) > 0 and t.summon)
            or (t.calledBy and NS.Player.Held(t.calledBy) > 0 and t.calledBy)
            or (t.uses and NS.Player.Held(t.uses) > 0 and t.uses)
            or (made and NS.Player.Held(made.item) > 0 and (own ~= made.get or made.anywhere) and made.item)
            or (made and made.box and NS.Player.Held(made.item) < 1 and NS.Player.Held(made.box) > 0 and made.box)
            or O.ItemNamed(qid, note)
            or nil
    end
    return { t = t, line = line, done = done, own = own, need = need, lockText = lockText, blocked = blocked,
        now = now, note = note, item = item, watch = O.WatchedBy(t) }
end

-- Whether a step's own places spawn somewhere, in any zone: then Blizzard's objective area doesn't stand in for it
-- (Melding of Influences marks the Apothecarium, while its Merged Ooze Sample drops from Un'Goro's Gargantuan Oozes)
function O.Placed(step)
    return AnySpawned(step.own)
end

-- The places a quest's step is marked at: its own and what it needs first (the map, tooltips and nameplates)
function O.Marked(step)
    local out = {}
    for _, s in ipairs(step.own) do out[#out + 1] = s end
    for _, s in ipairs(step.need and step.need.sources or NONE) do out[#out + 1] = s end
    return out
end

-- The item made from the one the quest log shows, once it's in the bags: what to use now (Nimboya's Laden Pike, not
-- Nimboya's Pike), or nil
function O.MadeItem(state, qid)
    local focus = state.log[qid] == STATUS.INCOMPLETE and NS.Data.quests[qid] and NS.Data.quests[qid][Q.FOCUS]
    return focus and focus[3] > 0 and NS.Player.InBags(focus[2]) > 0 and focus[2] or nil
end

-- The item a quest's button uses, as an ID, while it's in the bags: one made from the quest log's (O.MadeItem), else
-- the quest log's own item for the quest (Orwin's Shovel), else the item of its first open step, else for a turn-in only the dead see, the item that lets the
-- character see it (the Videre Elixir). A turn-in (`turnIn`) gets only that last.
function O.QuestItem(state, qid, turnIn)
    local entry = state.entries and state.entries[qid]
    local link = entry and not turnIn and GetQuestLogSpecialItemInfo(entry.index)
    local found = link and tonumber(link:match("item:(%d+)")) or nil
    return (entry and O.MadeItem(state, qid)) or found or (entry and O.StepItem(state, qid)) or nil
end

-- ...that item without the quest log's own: from the quest's first open step, or the dead-only turn-in's
function O.StepItem(state, qid)
    local found
    local open = state.log[qid] == STATUS.INCOMPLETE and NS.Data.quests[qid]
    for i = 1, open and #O.Targets(qid) or 0 do
        local item = not found and O.Step(state, qid, i).item
        found = found or (item and NS.Player.InBags(item) > 0 and item) or nil
    end
    local dead = not found and state.log[qid] == STATUS.COMPLETE and NS.Data.deadOnly and NS.Data.deadOnly[qid]
    if dead and dead[1] ~= 0 and NS.Player.InBags(dead[1]) > 0 then
        found = dead[1]
    end
    return found
end

-- Where such an item comes from, said short: "From Gorishi Grub", "From 4 Daily Quests"; with several, the one to
-- do next when there is one (O.Helper: "From Gorishi Grub"), or a pool's quests and what the items held make
-- ("From 3 Quests · 4 Ready")
function O.FromText(state, t)
    local pool = O.Pool(state, t)
    local made = pool and O.PoolMade(state, t, pool) or 0
    local helper = not pool and O.Helper(state, t)
    if pool then
        return ("From %d Quests"):format(#pool) .. (made > 0 and ("  ·  %d Ready"):format(made) or "")
    elseif helper then
        return "From " .. NS.Data.quests[helper][Q.NAME]
    end
    local list = O.RewardQuests(state, t)
    local daily = true
    for _, id in ipairs(list) do
        daily = daily and bit.band(NS.Data.quests[id][Q.FLAGS] or 0, NS.QF.DAILY) ~= 0
    end
    return #list == 1 and ("From " .. NS.Data.quests[list[1]][Q.NAME])
        or ("From %d %s"):format(#list, daily and "Daily Quests" or "Quests")
end

-- For an addon that guides inside instances (InstanceGPS): where the quests in the log have something to do on
-- instance map `m`, as { { id, qid, index, title, text, kind = "objective" | "turnin", points = { x1, y1, ... },
-- heights = { z1, ... }, where } }, the points in world yards on that map with one height per point, `where` the
-- name of the first creature or object found there (the turn-in's monument, the giver, what drops it). `index` is the
-- objective's place among the quest's targets (0 for the turn-in), and `id` ("qid:index") stays the same while
-- the quest is in the log. An objective's entry goes once it's done; a finished quest gets its turn-in if that's
-- inside. A focused quest not taken yet that starts in here gets kind "pickup", index "start": its giver, or what
-- drops the item that starts it ("Loot Strange Water Globe" at Baron Aquanis). So do the route's own stops for quests
-- not in the log (NS.Router.UntakenInside): one picked up in here, or one handed in without ever being in the log (The
-- Spectral Chalice), by its items, then its turn-in.
function O.InInstance(state, m)
    local list = {}
    -- adds a creature's or object's spawns on this map; returns `where`, else its name when it has any here
    local function Add(gkind, id, pts, heights, where)
        local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
        local spawns = rec and rec[gkind == "n" and NPC.SPAWNS or OBJ.SPAWNS]
        local zs = rec and rec[gkind == "n" and NPC.SPAWN_HEIGHTS or OBJ.SPAWN_HEIGHTS]
        local found = spawns and spawns[m] and NS.Spawns.Unpack(spawns[m]) or NONE
        local foundZ = zs and zs[m] and NS.Spawns.Unpack(zs[m]) or NONE
        for i = 1, #found, 2 do
            pts[#pts + 1], pts[#pts + 2] = found[i], found[i + 1]
            heights[#heights + 1] = foundZ[(i + 1) / 2] or 0
        end
        return where or (#found > 0 and rec[1]) or nil
    end
    local function Entry(qid, index, title, text, kind, pts, heights, note, item, where)
        list[#list + 1] = { id = qid .. ":" .. index, qid = qid, index = index, title = title, text = text,
            kind = kind, points = pts, heights = heights, note = note, item = item, where = where }
    end
    local function TurnIn(qid, q, title)
        local pts, heights, where = {}, {}, nil
        for _, npc in ipairs(q[Q.END_NPCS] or NONE) do where = Add("n", npc, pts, heights, where) end
        for _, obj in ipairs(q[Q.END_OBJECTS] or NONE) do where = Add("o", obj, pts, heights, where) end
        if #pts > 0 then
            Entry(qid, 0, title, "Turn In " .. title, "turnin", pts, heights, O.TurnInNote(q), nil, where)
        end
    end
    local function Objective(qid, i, t, title)
        local step = O.Step(state, qid, i)
        local pts, heights, where = {}, {}, nil
        for _, s in ipairs(step.now) do
            where = Add(s[1], s[2], pts, heights, where)
        end
        if #pts > 0 then
            -- what to use there ("Use Filled Cerulean Vial on a Vylestem Vine"), and the item
            local note = step.note and step.note:find("^Use ") and step.note or nil
            Entry(qid, i, title, step.need and ("Get " .. step.need.name) or (step.line and step.line.text)
                or t.name, "objective", pts, heights, note, step.item, where)
        end
    end
    -- a quest not taken yet that starts in here: its giver, or what drops the item that starts it
    local function Start(qid, q)
        local pts, heights, where = {}, {}, nil
        for _, npc in ipairs(q[Q.START_NPCS] or NONE) do where = Add("n", npc, pts, heights, where) end
        for _, obj in ipairs(q[Q.START_OBJECTS] or NONE) do where = Add("o", obj, pts, heights, where) end
        local text = "Pick Up " .. q[Q.NAME]
        for _, item in ipairs(#pts == 0 and q[Q.START_ITEMS] or NONE) do
            local rec = NS.Data.items[item]
            if rec and NS.Player.Held(item) == 0 then
                local source
                for gkind, drops in pairs({ n = rec[NS.ITEM.DROPS], o = rec[NS.ITEM.OBJECTS] }) do
                    for i = 1, #drops, 2 do
                        local before = #pts
                        if drops[i + 1] >= NS.Markers.ITEM_DROP_MIN then Add(gkind, drops[i], pts, heights) end
                        source = source or (#pts > before and (gkind == "n" and NS.Data.npcs or NS.Data.objects)[drops[i]])
                            or nil
                    end
                end
                text = NS.Router.LootText(rec, source)
                where = where or (source and source[1])
            end
        end
        if #pts > 0 then
            Entry(qid, "start", q[Q.NAME], text, "pickup", pts, heights, nil, nil, where)
        end
    end
    for qid, status in pairs(state.log) do
        local q = NS.Data.quests[qid]
        local entry = state.entries and state.entries[qid]
        local title = entry and entry.title or (q and q[Q.NAME])
        if q and status == STATUS.COMPLETE then
            TurnIn(qid, q, title)
        elseif q and status == STATUS.INCOMPLETE then
            for i, t in ipairs(O.Targets(qid)) do
                Objective(qid, i, t, title)
            end
        end
    end
    local focus = NS.Tracker and NS.Tracker.focus
    local fq = focus and state.log[focus] == nil and not state.rewarded[focus] and NS.Data.quests[focus]
    if fq and NS.Availability.CanTakeSoon(state, focus) then
        Start(focus, fq)
    end
    for _, s in ipairs(NS.Router.UntakenInside(state)) do
        local q = NS.Data.quests[s.qid]
        local t = s.kind == "objective" and s.target and O.Targets(s.qid)[s.target]
        if s.kind == "turnin" then
            TurnIn(s.qid, q, q[Q.NAME])
        elseif s.kind == "pickup" and s.qid ~= focus then
            Start(s.qid, q)
        elseif t then
            Objective(s.qid, s.target, t, q[Q.NAME])
        end
    end
    return list
end

-- What to do first to turn a quest in to its object ("Ask Gloom'rel for His Secrets First": the Spectral Chalice is
-- there only after that), or nil
function O.TurnInNote(q)
    local obj = q[Q.END_OBJECTS] and q[Q.END_OBJECTS][1]
    return obj and NS.Data.targetNotes and NS.Data.targetNotes["o" .. obj] or nil
end

function NS.InstanceObjectives(m) return O.InInstance(NS.Player.state, m) end

-- Looting or using an item another objective item is made from changes where to go: the markers, the tracker's
-- distances and the route are worked out again. Bag updates come often, so only the counts of those items in the
-- log's quests are compared. A change in an objective item's own count only reads the log again: its
-- QUEST_LOG_UPDATE can come before the count does, leaving the log read at "0/1" with no event after, and the log
-- finishing the objective plans the route again. Planning it on every item looted (a Centaur Ear per kill) took
-- ~160 ms and 1.6 MB in a busy zone. That count takes in what a module says the server keeps outside the bags; a
-- module calls this when that store changes.
local haveEnough, itemCounts = {}, {}
function O.CheckMakers(state)
    local changed, reread, regoal = false, false, false
    for qid in pairs(state.log) do
        for _, t in ipairs(NS.Data.quests[qid] and O.Targets(qid) or NONE) do
            -- every item a step depends on (O.WatchedBy: the Khans' gems, a key, a summoning item, reagents), by
            -- whether enough are held: each one got or used up can change where to go
            for _, w in ipairs(O.WatchedBy(t)) do
                local byCount = haveEnough[w[1]]
                if not byCount then
                    byCount = {}
                    haveEnough[w[1]] = byCount
                end
                local has = NS.Player.Held(w[1]) >= w[2]
                if not has and byCount[w[2]] and t.made and t.made.bait and t.made.item == w[1] then
                    baitUsedAt[w[1]] = GetTime()
                end
                if has ~= (byCount[w[2]] or false) then
                    byCount[w[2]] = has
                    changed = true
                end
            end
            local held = t.item and NS.Player.Held(t.item) or nil
            if held and held ~= itemCounts[t.item] then
                -- where to go changes only as the count leaves 0 or reaches the goal (O.Line marks it done)
                local before = itemCounts[t.item] or 0
                regoal = regoal or (before > 0) ~= (held > 0) or (before >= (t.count or 1)) ~= (held >= (t.count or 1))
                itemCounts[t.item] = held
                reread = true
            end
        end
    end
    local logChanged = reread and state == NS.Player.state and NS.Player.ReadLog()
    if regoal then
        NS.Tracker.InvalidatePoints()
    end
    if logChanged and not changed then
        NS.Fire("QGPS_STATE_CHANGED")
    end
    if changed then
        -- where to go changed with no quest's status or objective done: the markers are worked out again regardless
        -- (MapPins.Invalidate fires QGPS_MARKERS_CHANGED, O.StepsChanged's signal)
        NS.MapPins.Invalidate()
        NS.Fire("QGPS_STATE_CHANGED")
    end
    return changed or reread
end

-- Where to go changed with no quest's status or objective changing (an item got, a follower summoned, a recipe
-- learned, dying): everything that shows where to go works it out again, through QGPS_MARKERS_CHANGED (markers,
-- tracker points, tooltips, nameplates, the route). `travel`: how to get there changed too (going on foot with a
-- follower, a dead-only turn-in), so travel is worked out again and the route plans even if its stops stay.
function O.StepsChanged(travel)
    NS.Fire("QGPS_MARKERS_CHANGED", travel == true)
end

-- The bags changed, or a store a module keeps for the character (its AddHeldCount): the steps that depend on items
-- are checked first, then everything else that follows items hears QGPS_ITEMS_CHANGED (the route's stops for
-- quests not taken yet, the arrow's button, using quest starters)
function O.ItemsChanged()
    O.CheckMakers(NS.Player.state)
    NS.Fire("QGPS_ITEMS_CHANGED")
end
NS.On("BAG_UPDATE", O.ItemsChanged)

-- The quest log line for a target: by name first, then by its place among targets of the same type
function O.Line(state, qid, targets, index)
    local lines = state.objectives and state.objectives[qid]
    local target = targets[index]
    local wanted = LineType(target)
    local found, byName
    if lines and wanted then
        -- lowercased once per target and log line: the arrow asks five times a second, and new strings are garbage
        local name = target.lower or target.name:lower()
        target.lower = name
        for _, line in ipairs(lines) do
            local text = line.lower or line.text:lower()
            line.lower = text
            if not found and line.type == wanted and text:find(name, 1, true) == 1 then
                found = line
            end
        end
        byName = found ~= nil
        if not found then
            local nth = 0
            for i = 1, index do
                if LineType(targets[i]) == wanted then
                    nth = nth + 1
                end
            end
            for _, line in ipairs(lines) do
                if line.type == wanted then
                    nth = nth - 1
                    if nth == 0 and not found then
                        found = line
                    end
                end
            end
        end
    end
    -- the log can still read "0/1" for an item already in the bags (bought or looted before it caught up), so an
    -- item objective already held (in the bags, or where a module says the server keeps it) counts as done. Only a
    -- line found by name: one matched by order may be another item's.
    if byName and not found.done and target.item and NS.Player.Held(target.item) >= (target.count or 1) then
        found.done = true
    end
    -- a reputation goal the log lists no line for (Khan Hratha's Friendly with the Gelkis) is done once the standing
    -- is reached
    local goal = not found and target.rep
    local reached = goal and ((state.rep or NONE)[goal.faction] or 0) >= goal.value
    return found or (reached and REP_DONE) or nil
end

local function HasSpawns(gkind, id)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local spawns = rec and (rec[gkind == "n" and NPC.SPAWNS or OBJ.SPAWNS] or rec[gkind == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS])
    return spawns ~= nil and next(spawns) ~= nil
end

local Centroid = NS.Spawns.Centroid

local DEFAULT_TEXT = { [K.KILL] = "Kill %s", [K.OBJECT] = "Use %s", [K.LOOT] = "Collect %s", [K.EXPLORE] = "Explore the area", [K.AREA] = "Objective area" }

-- Markers for one zone map: { {x, y, kind, qid, count, sources = {name = note}, entries = { {qid, text, kind} }} };
-- each quest gets markers of its own, in its color. With trackedOnly, only for tracked or focused quests
-- and the route's (NS.Router.MarkersShown).
-- Points join a marker of their quest (areas apart from the rest) whose middle so far is within the cell size
-- (O.CELL on the world map), the nearest such; a fixed grid instead split packs that straddle its lines into
-- markers side by side
local function NearestCell(group, x, y, size)
    local best, bestD
    for _, cell in ipairs(group) do
        local dx, dy = cell.sx / cell.count - x, cell.sy / cell.count - y
        local d = dx * dx + dy * dy
        if d < size * size and (not bestD or d < bestD) then
            best, bestD = cell, d
        end
    end
    return best
end

-- Folds marker b into a
local function Merge(a, b)
    a.sx, a.sy, a.count = a.sx + b.sx, a.sy + b.sy, a.count + b.count
    a.kind = math.min(a.kind, b.kind)
    for name, note in pairs(b.sources) do
        a.sources[name] = a.sources[name] == nil and note or a.sources[name]
    end
    for _, e in ipairs(b.entries) do
        local entryKey = e.qid .. ":" .. e.text
        if not a.seen[entryKey] then
            a.seen[entryKey] = true
            a.entries[#a.entries + 1] = e
        end
    end
end

-- Markers whose middles ended up closer than most of a cell (a pack reached from two sides) become one
local function MergeClose(group, size)
    local out = {}
    for _, cell in ipairs(group) do
        local into
        for _, kept in ipairs(out) do
            local dx = kept.sx / kept.count - cell.sx / cell.count
            local dy = kept.sy / kept.count - cell.sy / cell.count
            if not into and dx * dx + dy * dy < (size * 0.8) ^ 2 then
                into = kept
            end
        end
        if into then
            Merge(into, cell)
        else
            out[#out + 1] = cell
        end
    end
    return out
end

-- A marker entry's line as the quest log has it now: counts go up without the markers being made again
function O.EntryText(state, e)
    local line = e.target and O.Line(state, e.qid, O.Targets(e.qid), e.target)
    return line and line.text or e.text
end

-- cellSize: how close points join one marker, as a share of the map's width (O.CELL when not given)
function O.Collect(state, area, mapKey, events, trackedOnly, cellSize)
    local groups, list = {}, {}
    local size = cellSize or O.CELL
    -- the objective the entries added now are for, so a tooltip reads its count when shown (O.EntryText)
    local target
    local function Add(x, y, kind, qid, text, sourceName, note)
        local key = qid .. (kind == K.AREA and "a" or "o")
        local group = groups[key]
        if not group then
            group = {}
            groups[key] = group
        end
        local cell = NearestCell(group, x, y, size)
        if not cell then
            cell = { sx = 0, sy = 0, count = 0, kind = kind, qid = qid, sources = {}, entries = {}, seen = {} }
            group[#group + 1] = cell
        end
        cell.sx, cell.sy, cell.count = cell.sx + x, cell.sy + y, cell.count + 1
        if kind < cell.kind then
            cell.kind = kind
        end
        if sourceName then
            cell.sources[sourceName] = note or cell.sources[sourceName] or true
        end
        local entryKey = qid .. ":" .. text
        if not cell.seen[entryKey] then
            cell.seen[entryKey] = true
            cell.entries[#cell.entries + 1] = { qid = qid, text = text, kind = kind, target = target }
        end
    end
    local hasBounds = area and area[4] ~= area[5] and area[6] ~= area[7]
    -- the quests in the log, and those the route has objectives of before they're taken (Salve via Hunting's soul
    -- shards, collected before it's picked up)
    local quests = {}
    for qid, status in pairs(hasBounds and state.log or NONE) do
        quests[qid] = status == STATUS.INCOMPLETE and (not trackedOnly or NS.Router.MarkersShown(state, qid)) or nil
    end
    if hasBounds then
        NS.Router.PlannedQuests(state, quests)
    end
    for qid in pairs(quests) do
        local q = NS.Data.quests[qid]
        if q then
            local targets = O.Targets(qid)
            local covered = {}
            for i, t in ipairs(targets) do
                target = i
                local step = O.Step(state, qid, i)
                local line = step.line
                local text = line and line.text or DEFAULT_TEXT[t.kind]:format(t.name)
                local spawned = false
                if not step.done then
                    if t.point then
                        spawned = true
                        if t.point[1] == area[1] then
                            local x, y = NS.Spawns.ToZone(area, t.point[2], t.point[3])
                            if x then
                                Add(x, y, t.kind, qid, text, nil)
                            end
                        end
                    end
                    for _, s in ipairs(O.Marked(step)) do
                        if HasSpawns(s[1], s[2]) then
                            spawned = true
                            local pos = NS.Markers.Positions(s[1], s[2], area, mapKey, events)
                            for p = 1, #pos, 2 do
                                Add(pos[p], pos[p + 1], t.kind, qid, text, Name(s[1], s[2]), s[3])
                            end
                            -- found only inside a dungeon or raid: a marker on its entrance
                            local doors = {}
                            local instance, _, board = NS.Spawns.AddEntrances(doors, s[1], s[2], area[1])
                            for d = 1, #doors, 2 do
                                local x, y = NS.Spawns.ToZone(area, doors[d], doors[d + 1])
                                if x then
                                    Add(x, y, t.kind, qid, text, (board and "Aboard " or "Inside ") .. instance, nil)
                                end
                            end
                        end
                    end
                end
                if t.slot and (spawned or (line and line.done)) then
                    covered[t.slot] = true
                end
            end
            target = nil
            -- Blizzard's objective areas, for objectives nothing above could place (summoned or scripted targets)
            for _, poi in ipairs(q[Q.POI] or {}) do
                local slot = poi[1]
                if slot >= 0 and not covered[slot] and O.AreaNeeded(state, targets, slot) and poi[2] == area[1]
                    and poi[3] == mapKey - 1 then
                    local wx, wy = Centroid(poi[5])
                    local x, y = NS.Spawns.ToZone(area, wx, wy)
                    local text = DEFAULT_TEXT[K.AREA]
                    for i, t in ipairs(targets) do
                        if t.slot == slot then
                            local line = O.Line(state, qid, targets, i)
                            text = line and line.text or DEFAULT_TEXT[t.kind]:format(t.name)
                            target = i
                        end
                    end
                    if x then
                        Add(x, y, K.AREA, qid, text, nil)
                    end
                    target = nil
                end
            end
        end
    end
    -- in quest order: two quests' markers on the same spot then stack the same way each time they're made, rather than
    -- by the table's order, which swapped which quest's color showed on top
    local keys = {}
    for key in pairs(groups) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        for _, cell in ipairs(MergeClose(groups[key], size)) do
            cell.x, cell.y = cell.sx / cell.count, cell.sy / cell.count
            cell.seen = nil
            list[#list + 1] = cell
        end
    end
    return list
end
