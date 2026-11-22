local _, NS = ...

-- What the quest tracker lists: the log's quests grouped under their zone headings, the current zone first,
-- each with its objective lines and the distance to its nearest unfinished goal. TrackerFrame.lua draws it.

local Q, NPC, OBJ, STATUS = NS.Q, NS.NPC, NS.OBJ, NS.STATUS

local T = {}
NS.Tracker = T

-- finished: what a quest ready to turn in shows ("full" its turn-in line, "title" its title alone, "hide" nothing);
-- inCombat, inDungeon: "show", "minimize" or "hide" the tracker then
T.defaults = {
    enabled = true, mode = "all", width = 260, maxHeight = 420, titleSize = 12, objectiveSize = 10, opacity = 0.6,
    locked = false, minimized = false, fade = 4, anchor = "auto", levels = true, finished = "full",
    inCombat = "show", inDungeon = "show", click = "focus", shiftClick = "link", ctrlClick = "map",
    achievements = true,
}

-- World points (x1, y1, x2, y2, ...) on continent `map` for where the quest goes next: its unfinished
-- objectives, or its turn-in once it's complete. Cached until the quest log is read again.
local pointCache, pointsStamp, pointsZone = {}, nil, nil

-- An item in the bags the quest has you use for an objective still to do (the Etched Phial filled at the
-- moonwell, the Sacred Frostsaber Meat that calls up Shy-Rotam) or the container it comes in (Eridan's Supplies, for the Book of Aquor), or for a quest ready to turn in to someone only the dead see, the item that lets the character see them
-- (Meet at the Grave's Videre Elixir), for a quest the log gives no item button of its own; nil when there's none
function T.SourceItem(state, qid)
    local found
    local targets = NS.Data.quests[qid] and NS.Objectives.Targets(qid) or {}
    for i, t in ipairs(targets) do
        local line = NS.Objectives.Line(state, qid, targets, i)
        local open = not found and not (line and line.done)
        local made = open and t.made
        -- the item that calls up the objective's creature (Sacred Frostsaber Meat for Shy-Rotam)
        local caller = open and t.calledBy
        if made and NS.Player.InBags(made.item) > 0 then
            found = made.item
        elseif made and made.box and NS.Player.InBags(made.box) > 0 then
            found = made.box
        elseif caller and NS.Player.InBags(caller) > 0 then
            found = caller
        end
    end
    local dead = not found and state.log[qid] == STATUS.COMPLETE and NS.Data.deadOnly and NS.Data.deadOnly[qid]
    if dead and dead[1] ~= 0 and NS.Player.InBags(dead[1]) > 0 then
        found = dead[1]
    end
    return found
end

-- The item a quest's tracker button uses, as an ID: the quest log's own item (Orwin's Shovel), else one it has you
-- use from the bags (T.SourceItem). A turn-in gets only the latter (an item that lets the dead see the turn-in).
function T.QuestItemId(state, qid, turnIn)
    local entry = state.entries and state.entries[qid]
    local link = entry and not turnIn and GetQuestLogSpecialItemInfo(entry.index)
    local id = link and tonumber(link:match("item:(%d+)"))
    return id or (entry and T.SourceItem(state, qid)) or nil
end

-- Forgets the points worked out, for when where to go changes without the log being read (an item looted)
function T.InvalidatePoints()
    pointCache = {}
end
-- ...or a module placed spawns QuestGPS had none for
NS.On("QGPS_MARKERS_CHANGED", function() T.InvalidatePoints() end)

local function AddSpawns(out, gkind, id, map, events)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    if rec then
        local spawns = rec[gkind == "n" and NPC.SPAWNS or OBJ.SPAWNS]
        local packed = spawns and spawns[map]
        local list = { packed }
        local eventSpawns = rec[gkind == "n" and NPC.EVENT_SPAWNS or OBJ.EVENT_SPAWNS]
        for event, byMap in pairs(eventSpawns or {}) do
            if events and events[event] and byMap[map] then
                list[#list + 1] = byMap[map]
            end
        end
        -- the usual spawns' terrain zones, kept in out.zones by the index of each point's x
        local zoneLists = rec[gkind == "n" and NPC.SPAWN_ZONES or OBJ.SPAWN_ZONES]
        local zones = zoneLists and zoneLists[map] and NS.Spawns.Unpack(zoneLists[map]) or {}
        for n, p in pairs(list) do
            local pts = NS.Spawns.Unpack(p)
            for i = 1, #pts, 2 do
                local z = n == 1 and zones[(i + 1) / 2] or 0
                if z ~= 0 then
                    out.zones = out.zones or {}
                    out.zones[#out + 1] = z
                end
                out[#out + 1], out[#out + 2] = pts[i], pts[i + 1]
            end
        end
    end
end

local function Centroid(packed)
    local pts = NS.Spawns.Unpack(packed)
    local sx, sy = 0, 0
    for i = 1, #pts, 2 do
        sx, sy = sx + pts[i], sy + pts[i + 1]
    end
    return sx / (#pts / 2), sy / (#pts / 2)
end

-- The continents' map IDs (the maps with no AreaTable zone)
local continents
local function Continents()
    if not continents then
        continents = {}
        for _, area in pairs(NS.Data.maps) do
            if area[2] == 0 then
                continents[#continents + 1] = area[1]
            end
        end
    end
    return continents
end

-- Where a quest not taken yet starts: its givers, else what drops or holds the item that starts it, unless that
-- item is in the bags already
local function StartPoints(out, state, q, map)
    -- a giver a held item calls up is met where the player is (NS.Router.CalledHere): no place to lead to
    local called = NS.Router.CalledHere(q[Q.START_NPCS])
    for _, npc in ipairs(not called and q[Q.START_NPCS] or {}) do
        AddSpawns(out, "n", npc, map, state.events)
    end
    for _, obj in ipairs(not called and q[Q.START_OBJECTS] or {}) do
        AddSpawns(out, "o", obj, map, state.events)
    end
    for _, item in ipairs(#out == 0 and q[Q.START_ITEMS] or {}) do
        local rec = NS.Data.items[item]
        if rec and NS.Player.Held(item) == 0 then
            for gkind, list in pairs({ n = rec[NS.ITEM.DROPS], o = rec[NS.ITEM.OBJECTS] }) do
                for i = 1, #list, 2 do
                    if list[i + 1] >= NS.Markers.ITEM_DROP_MIN then
                        AddSpawns(out, gkind, list[i], map, state.events)
                        NS.Spawns.AddEntrances(out, gkind, list[i], map)
                    end
                end
            end
        end
    end
end

-- Where a quest done for another's item leads (NS.Objectives.Helper): its points while it's in the log; one handed
-- in straight away (Gregan's elixir for an Evoroot) to the items it takes first, then its giver; else its giver
local function HelperPoints(out, state, helper, map)
    if state.log[helper] then
        for _, v in ipairs(T.Points(state, helper, map)) do
            out[#out + 1] = v
        end
    else
        local hq = NS.Data.quests[helper]
        local handIn = bit.band(hq[Q.FLAGS] or 0, NS.QF.AUTOCOMPLETE) ~= 0
        local needed = false
        for _, ht in ipairs(handIn and NS.Objectives.Targets(helper) or {}) do
            if not (ht.item and NS.Player.Held(ht.item) >= (ht.count or 1)) then
                needed = true
                for _, s in ipairs(NS.Objectives.Sources(ht)) do
                    AddSpawns(out, s[1], s[2], map, state.events)
                end
            end
        end
        for _, npc in ipairs(not needed and hq[Q.START_NPCS] or {}) do
            AddSpawns(out, "n", npc, map, state.events)
        end
        for _, obj in ipairs(not needed and hq[Q.START_OBJECTS] or {}) do
            AddSpawns(out, "o", obj, map, state.events)
        end
    end
end

-- An unfinished quest's objective points on `map`, or Blizzard's objective areas there for objectives with
-- nothing to place (escorts, scripted events). Cached with the rest.
local function ObjectivePoints(state, qid, q, map)
    local key = "o" .. qid .. ":" .. map
    local out = pointCache[key]
    if not out then
        out = {}
        local targets = NS.Objectives.Targets(qid)
        -- an objective only quests reward is done by doing those, so it leads nowhere; while it's all that's left the
        -- quest doesn't fall back to its turn-in either
        local rewarded, other = 0, 0
        for i, t in ipairs(targets) do
            local line = NS.Objectives.Line(state, qid, targets, i)
            -- an item one quest of its own gives (NS.Objectives.Helper) leads to that quest: its points while it's
            -- in the log, its givers before
            local helper = not (line and line.done) and NS.Objectives.Helper(state, t)
            if helper then
                other = other + 1
                HelperPoints(out, state, helper, map)
            elseif not (line and line.done) then
                rewarded, other = rewarded + (t.rewardedBy and 1 or 0), other + (t.rewardedBy and 0 or 1)
                if t.point and t.point[1] == map then
                    out[#out + 1] = t.point[2]
                    out[#out + 1] = t.point[3]
                end
                -- objects the character can't open lead to their key first (NS.Objectives.LockNeed)
                local _, keyTarget = NS.Objectives.LockNeed(state, t)
                for _, s in ipairs(keyTarget and keyTarget.sources or NS.Objectives.Sources(t)) do
                    AddSpawns(out, s[1], s[2], map, state.events)
                    -- found only inside a dungeon or raid: its entrance
                    NS.Spawns.AddEntrances(out, s[1], s[2], map)
                end
            end
        end
        out.rewardOnly = rewarded > 0 and other == 0
        for _, poi in ipairs(#out == 0 and q[Q.POI] or {}) do
            if poi[1] >= 0 and poi[2] == map and NS.Objectives.AreaCounts(targets, poi[1]) then
                local x, y = Centroid(poi[5])
                out[#out + 1] = x
                out[#out + 1] = y
                out.areaOnly = true
            end
        end
        pointCache[key] = out
    end
    return out
end

-- Whether an unfinished quest's objectives can be placed on some continent other than `map`
local function PlacedElsewhere(state, qid, q, map)
    for _, c in ipairs(Continents()) do
        if c ~= map and #ObjectivePoints(state, qid, q, c) > 0 then
            return true
        end
    end
    return false
end

function T.Points(state, qid, map)
    -- a creature a held item calls up only in some zones (NS.Router.CalledHere) has points or none by the zone
    local zone = NS.Position.LastZone()
    -- kept while the log's shape stays (NS.Player); a state not read from the log has none and goes by its read time
    local stamp = state.shape or state.readAt
    if pointsStamp ~= stamp or pointsZone ~= zone then
        pointCache, pointsStamp, pointsZone = {}, stamp, zone
    end
    local key = qid .. ":" .. map
    local out = pointCache[key]
    if not out then
        out = {}
        local q = NS.Data.quests[qid]
        local status = state.log[qid]
        -- a turn-in only the dead see, without the item to see it, leads to that item's quest first
        -- with the item in the bags, to where it has to be used, until the character is dead
        local deadHelper, deadAt
        if q and status == STATUS.COMPLETE then
            _, deadHelper, deadAt = NS.Objectives.DeadOnly(state, qid)
            deadAt = not deadHelper and not UnitIsDeadOrGhost("player") and deadAt or nil
        end
        if deadHelper then
            HelperPoints(out, state, deadHelper, map)
        elseif deadAt then
            for i = 2, #deadAt do
                AddSpawns(out, "o", deadAt[i], map, state.events)
            end
        elseif q and status == STATUS.COMPLETE then
            -- turned in only inside a dungeon or raid: its entrance; to a creature a held item calls up: nowhere
            local called = NS.Router.CalledHere(q[Q.END_NPCS])
            for _, npc in ipairs(not called and q[Q.END_NPCS] or {}) do
                AddSpawns(out, "n", npc, map, state.events)
                NS.Spawns.AddEntrances(out, "n", npc, map)
            end
            for _, obj in ipairs(not called and q[Q.END_OBJECTS] or {}) do
                AddSpawns(out, "o", obj, map, state.events)
                NS.Spawns.AddEntrances(out, "o", obj, map)
            end
        elseif q and status == STATUS.INCOMPLETE then
            local objective = ObjectivePoints(state, qid, q, map)
            for _, v in ipairs(objective) do
                out[#out + 1] = v
            end
            for i, z in pairs(objective.zones or {}) do
                out.zones = out.zones or {}
                out.zones[i] = z
            end
            out.areaOnly = objective.areaOnly
            -- Objectives placed nowhere at all go by where the quest is turned in; ones on another continent
            -- leave this one with nothing
            if #out == 0 and not objective.rewardOnly and not PlacedElsewhere(state, qid, q, map) then
                for _, npc in ipairs(q[Q.END_NPCS] or {}) do
                    AddSpawns(out, "n", npc, map, state.events)
                end
            end
        elseif q and status == nil and not state.rewarded[qid] and NS.Availability.CanTakeSoon(state, qid)
                and bit.band(q[Q.FLAGS] or 0, NS.QF.AUTOCOMPLETE) ~= 0 then
            -- one handed in straight away (The Super Egg-O-Matic): the items it takes first, then where it's handed in
            HelperPoints(out, state, qid, map)
        elseif q and status == nil and not state.rewarded[qid] and NS.Availability.CanTakeSoon(state, qid) then
            -- not taken yet (focused or routed from Zone Quests, or focused before the level it opens at): where
            -- it starts, its giver or what drops the item that starts it
            StartPoints(out, state, q, map)
        end
        pointCache[key] = out
    end
    return out
end

-- Whether the quest's points on `map` are only Blizzard's objective areas, its targets' spots not being known
function T.AreaOnly(state, qid, map)
    return T.Points(state, qid, map).areaOnly == true
end

local function Distance(map, px, py, pzone, pts)
    local walk = pzone and NS.Passes.Applies(map)
    local bi, yards = NS.Regions.Nearest(walk and map or nil, px, py, pts, pzone)
    if yards and walk then
        -- each point's zone, from its spawn's terrain zone or guessed from the zone maps, kept with the points
        local known = pts.zones and pts.zones[bi]
        if not known then
            pts.guessed = pts.guessed or {}
            known = pts.guessed[bi] or NS.Spawns.GuessZone(map, pts[bi], pts[bi + 1])
            pts.guessed[bi] = known
        end
        local way = known ~= 0 and known ~= pzone
            and NS.Passes.Way(map, px, py, pzone, pts[bi], pts[bi + 1], known) or nil
        yards = way or yards
    end
    return yards
end

-- Yards from (px, py) to the quest's nearest next point on the same continent, or nil when it has none there. With
-- the player's zone `pzone`, a point in another zone is as far as the way there through the passes between zones
-- (NS.Passes), as the arrow leads, and one in the player's zone as far as the way around its cliffs (NS.Regions).
-- Kept until the player moves T.MOVED yards or the quest's points change: the tracker refreshes often.
T.MOVED = 10
local distanceOf = {}
function T.Distance(state, qid, map, px, py, pzone)
    local pts = T.Points(state, qid, map)
    local d = distanceOf[qid]
    if not (d and d.pts == pts and d.map == map and d.zone == pzone
            and (px - d.x) ^ 2 + (py - d.y) ^ 2 < T.MOVED * T.MOVED) then
        d = d or {}
        distanceOf[qid] = d
        d.pts, d.map, d.zone, d.x, d.y = pts, map, pzone, px, py
        d.yards = Distance(map, px, py, pzone, pts)
    end
    return d.yards
end

local function TurnInName(q)
    local npc = q[Q.END_NPCS] and NS.Data.npcs[q[Q.END_NPCS][1]]
    local obj = q[Q.END_OBJECTS] and NS.Data.objects[q[Q.END_OBJECTS][1]]
    return (npc and npc[NPC.NAME]) or (obj and obj[OBJ.NAME])
end

-- The fade setting's top step: finished lines stay until the quest is turned in
T.KEEP_DONE = 11

-- The quest's lines under its title. doneAt remembers when each objective was first seen done, so a done
-- line stays (grayed) for `fade` seconds and then goes, or for good at T.KEEP_DONE. A quest ready to turn in
-- gets its turn-in line unless `finished` says its title alone.
local function QuestLines(rows, state, qid, now, doneAt, fade, finished)
    local status = state.log[qid]
    local q = NS.Data.quests[qid]
    if status == STATUS.COMPLETE then
        if finished ~= "title" then
            local name = q and TurnInName(q)
            local bg = NS.Objectives.QuestBattleground(qid)
            rows[#rows + 1] = { kind = "objective", qid = qid, turnIn = true,
                text = name and ("Turn In to " .. name) or "Ready to Turn In", from = bg and ("Queue for " .. bg) }
        end
    elseif status == STATUS.FAILED then
        rows[#rows + 1] = { kind = "objective", qid = qid, text = "Failed", failed = true }
    else
        -- lines for items only quests reward say where they come from
        local targets = q and NS.Objectives.Targets(qid) or {}
        local rewardOf = {}
        for i, t in ipairs(targets) do
            local line = (t.rewardedBy or t.hint) and NS.Objectives.Line(state, qid, targets, i)
            if line then
                rewardOf[line] = t
            end
        end
        for j, line in ipairs(state.objectives[qid] or {}) do
            local key = qid .. "#" .. j
            local show = true
            if line.done then
                doneAt[key] = doneAt[key] or now
                show = fade >= T.KEEP_DONE or now - doneAt[key] < fade
            else
                doneAt[key] = nil
            end
            if show then
                -- "Kobold Vermin slain: 3/8" splits into its label and count, for the count column and progress bar
                local label, have, need = line.text:match("^(.-):%s*(%d+)%s*/%s*(%d+)$")
                local reward = rewardOf[line]
                -- under the line: the quest that gives its item, or what to do ("Win Arathi Basin")
                rows[#rows + 1] = { kind = "objective", qid = qid, text = label or line.text, done = line.done,
                    have = tonumber(have), need = tonumber(need), reward = reward and reward.rewardedBy and reward,
                    from = reward and (reward.rewardedBy and NS.Objectives.FromText(state, reward) or reward.hint) }
            end
        end
    end
end

-- Lines shown under a section's entry before "+N More"
T.MAX_LINES = 5

-- A section (tracked achievements, a module's tasks) under its own heading, each entry a card with its icon, its
-- progress and its lines, the first few of them and how many more. section = { title, entries = { { name, icon,
-- progress, completed, completedText, lines = { { text, have, need, count } } } } }
local function SectionRows(rows, section, collapsed)
    rows[#rows + 1] = { kind = "header", text = section.title, count = #section.entries, collapsed = collapsed }
    for _, e in ipairs(not collapsed and section.entries or {}) do
        rows[#rows + 1] = { kind = "entry", entry = e, text = e.name, icon = e.icon, progress = e.progress,
            completed = e.completed }
        for i, line in ipairs(e.lines or {}) do
            if i <= T.MAX_LINES then
                rows[#rows + 1] = { kind = "objective", entry = e, text = line.text, have = line.have,
                    need = line.need, count = line.count }
            end
        end
        local more = #(e.lines or {}) - T.MAX_LINES
        if more > 0 then
            rows[#rows + 1] = { kind = "objective", entry = e, text = ("+%d More"):format(more) }
        end
        if e.completed then
            rows[#rows + 1] = { kind = "objective", entry = e, text = e.completedText or "Done", turnIn = true }
        end
    end
end

-- Whether the quest is in the game's own tracked list (the Quest Log's Track button)
function T.IsTracked(state, qid)
    local entry = state.entries[qid]
    return entry ~= nil and entry.tracked == true
end

-- Whether a quest's markers show when they're limited to tracked quests: tracked, or focused
function T.MarkersShown(state, qid)
    return T.IsTracked(state, qid) or T.focus == qid or T.goal == qid
end

-- Tracks or untracks the quest in the game's own list, as the Quest Log's Shift-click does: the game tracks at most
-- MAX_WATCHABLE_QUESTS, and says so when that's reached
function T.ToggleTracked(qid)
    local entry = NS.Player.state.entries[qid]
    if entry and IsQuestWatched(entry.index) then
        RemoveQuestWatch(entry.index)
    elseif entry and GetNumQuestWatches() >= MAX_WATCHABLE_QUESTS then
        UIErrorsFrame:AddMessage(QUEST_WATCH_TOO_MANY:format(MAX_WATCHABLE_QUESTS), 1.0, 0.1, 0.1, 1.0)
    elseif entry then
        AddQuestWatch(entry.index)
    end
end

-- Rows to draw, top to bottom. opts: mode ("all", "zone" or "tracked"), zone (the current zone's name, as the
-- log's headings have it), collapsed[heading], distances[qid], focus, now, doneAt, fade, sort ("log" or
-- "distance"), finished ("full", "title" or "hide": quests ready to turn in), sections (lists above the quests,
-- such as tracked achievements: NS.TrackerFrame.Sections)
function T.Rows(state, opts)
    local groups, byHeader = {}, {}
    for _, qid in ipairs(state.order or {}) do
        local entry = state.entries[qid]
        local wanted = entry and (opts.mode ~= "tracked" or entry.tracked)
            and (opts.mode ~= "zone" or entry.header == opts.zone)
            and not (opts.finished == "hide" and state.log[qid] == STATUS.COMPLETE)
        if wanted then
            local header = entry.header ~= "" and entry.header or "Other"
            local group = byHeader[header]
            if not group then
                group = { header = header, quests = {}, here = header == opts.zone }
                byHeader[header] = group
                groups[#groups + 1] = group
            end
            group.quests[#group.quests + 1] = qid
        end
    end
    -- The current zone first, the rest in log order, or with Nearest First by opts.groupRank (heading -> place, set
    -- when the player enters a zone); table.sort isn't stable, so keep the position
    for i, g in ipairs(groups) do
        g.at = i
    end
    local rank = opts.groupRank
    table.sort(groups, function(a, b)
        local ra, rb = rank and rank[a.header] or math.huge, rank and rank[b.header] or math.huge
        local before
        if a.here ~= b.here then
            before = a.here
        elseif ra ~= rb then
            before = ra < rb
        else
            before = a.at < b.at
        end
        return before
    end)
    local distances = opts.distances or {}
    local rows = {}
    -- Cards other addons add (InstanceGPS's dungeon route) lead: opts.cards = { { title, right, where, later,
    -- menu } }
    for _, c in ipairs(opts.cards or {}) do
        rows[#rows + 1] = { kind = "card", card = c }
    end
    -- The route as one card on top: its next stop, and the two after it. opts.route = { left = n, quests = n or nil
    -- (a chain route's quests left), stops = { {label, place, distance, qid} } }, qid being the quest of an objective
    -- stop, whose item the card carries
    if opts.route then
        local first, later = opts.route.stops[1], {}
        for i = 2, #opts.route.stops do
            later[#later + 1] = opts.route.stops[i].label
        end
        rows[#rows + 1] = { kind = "route", text = first and first.label, place = first and first.place,
            qid = first and first.qid, item = first and first.item,
            distance = first and first.distance, left = opts.route.left, quests = opts.route.quests, later = later,
            done = first == nil }
    end
    for _, section in ipairs(opts.sections or {}) do
        SectionRows(rows, section, opts.collapsed and opts.collapsed[section.title])
    end
    for _, g in ipairs(groups) do
        if opts.sort == "distance" then
            local at = {}
            for i, qid in ipairs(g.quests) do
                at[qid] = i
            end
            table.sort(g.quests, function(a, b)
                local da, db = distances[a] or math.huge, distances[b] or math.huge
                if da ~= db then
                    return da < db
                end
                return at[a] < at[b]
            end)
        end
        local collapsed = opts.collapsed and opts.collapsed[g.header]
        rows[#rows + 1] = { kind = "header", text = g.header, count = #g.quests, collapsed = collapsed, here = g.here }
        if not collapsed then
            for _, qid in ipairs(g.quests) do
                local entry = state.entries[qid]
                -- the seconds left were read with the log; count them down from then
                local left = entry.timeLeft and math.max(0, entry.timeLeft - ((opts.now or 0) - (state.readAt or 0)))
                rows[#rows + 1] = {
                    kind = "quest", qid = qid, text = entry.title, level = entry.level,
                    status = state.log[qid], distance = distances[qid], timeLeft = left,
                    tracked = entry.tracked, focused = opts.focus == qid,
                }
                QuestLines(rows, state, qid, opts.now or 0, opts.doneAt or {}, opts.fade or 4, opts.finished)
            end
        end
    end
    return rows
end

-- "12 yd", "1.2k yd" (distances past a thousand yards don't need the precision)
function T.FormatDistance(d)
    return d and (d >= 1000 and ("%.1fk yd"):format(d / 1000) or ("%d yd"):format(d)) or ""
end

-- "1.2k yd  ·  3 min": the distance, and how long riding it takes at the character's speed when that's a minute or
-- more (distances are on foot, around cliffs; the detour is the planner's own)
function T.FormatTrip(d, level)
    local text = T.FormatDistance(d)
    local seconds = d and d * NS.Travel.RIDE_DETOUR / NS.Travel.RideSpeed(level or 1)
    return seconds and seconds >= 60 and ("%s  ·  %d min"):format(text, math.floor(seconds / 60 + 0.5)) or text
end

function T.FormatTime(seconds)
    return seconds and ("%d:%02d"):format(math.floor(seconds / 60), math.floor(seconds % 60)) or ""
end

-- Whether a map pin belongs to the focused quest: objective pins list entries, giver pins quests
function T.IsFocused(pin)
    local focus = T.focus
    local hit = false
    if focus then
        hit = pin.quests and pin.quests[focus] ~= nil
        for _, e in ipairs(pin.entries or {}) do
            hit = hit or e.qid == focus
        end
    end
    return hit
end

-- Focuses quest `qid`, as a step of the chain leading to quest `goal` when given (an Upcoming quest focused from Zone
-- Quests): T.goal, nil when the focus is the goal itself
function T.SetFocus(qid, goal)
    T.focus, T.goal = qid, qid and goal ~= qid and goal or nil
    NS.Fire("QGPS_FOCUS_CHANGED", qid)
end

-- On the way to a goal, focus moves to the chain's next step as each is turned in (or taken, for one that opens on
-- taking it); a focused quest turned in is otherwise done and focus ends (a quest not in the log can be focused, so
-- leaving the log isn't it)
NS.On("QGPS_STATE_CHANGED", function()
    local state = NS.Player.state
    local step = T.goal and NS.ZoneQuests.FirstStep(state, T.goal)
    if step and step ~= T.focus then
        T.SetFocus(step, T.goal)
    elseif T.focus and state.rewarded[T.focus] and not state.log[T.focus] then
        T.SetFocus(nil)
    end
end)
