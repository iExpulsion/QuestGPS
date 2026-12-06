local _, NS = ...

-- The route under way (NS.Router): its next stop, starting, stopping and skipping, chain routes, and planning again
-- as the log, bags, auras and zone change

local Q, STATUS = NS.Q, NS.STATUS
local NONE = {}

local RT = NS.Router
local InZone = RT.internal.InZone
local Continents = NS.Spawns.Continents

-- The quest's next point (nearest on the player's continent, else on another), its continent, and the terrain
-- zone of the spawn it is when that's known
local function NextPoint(state, qid, pmap, px, py)
    local bx, by, best, bi
    local pts = (pmap and px) and NS.Tracker.Points(state, qid, pmap) or {}
    for i = 1, #pts, 2 do
        local dx, dy = pts[i] - px, pts[i + 1] - py
        local d = dx * dx + dy * dy
        if not best or d < best then
            bx, by, best, bi = pts[i], pts[i + 1], d, i
        end
    end
    if bx then
        return bx, by, pmap, pts.zones and pts.zones[bi]
    end
    for _, c in ipairs(Continents()) do
        pts = c ~= pmap and NS.Tracker.Points(state, qid, c) or {}
        if pts[1] then
            return pts[1], pts[2], c, pts.zones and pts.zones[1]
        end
    end
    -- given or turned in by a creature no one spawns that a held item calls up (the Venomhide Hatchling): wherever
    -- the player is
    local q = NS.Data.quests[qid]
    local status = state.log[qid]
    local npcs = q and (status == STATUS.COMPLETE and q[Q.END_NPCS] or status == nil and q[Q.START_NPCS]) or nil
    local zone = px and NS.Spawns.GuessZone(pmap, px, py)
    if zone and RT.CalledHere(npcs, zone) then
        return px, py, pmap, zone
    end
    return nil
end

-- The zone a route for this quest covers, as a map key: the zone map holding where the quest goes next, the one
-- for the terrain zone the point's spawn is in first (map rectangles overlap: Tanaris's takes in the edge of
-- Un'Goro Crater), then the quest's own zone, then the smallest, so a city wins over the zone around it; or the
-- quest's own zone when it has no point at all. Also says whether that zone is on the player's continent, and
-- gives the point (x, y, continent) when there is one.
function RT.QuestZone(state, qid, pmap, px, py)
    local q = NS.Data.quests[qid]
    local questZone = q and (q[Q.SORT] or 0) > 0 and q[Q.SORT] or nil
    local bx, by, bmap, terrain = NextPoint(state, qid, pmap, px, py)
    local key, keyArea, size
    for id, area in pairs(NS.Data.maps) do
        local fits
        if bx then
            fits = area[1] == bmap and area[2] ~= 0 and InZone(area, bx, by)
        else
            fits = questZone ~= nil and area[2] == questZone
        end
        if fits then
            local s = (terrain and area[2] == terrain and -1) or (area[2] == questZone and 0)
                or math.abs((area[4] - area[5]) * (area[6] - area[7]))
            if not size or s < size then
                key, keyArea, size = id + 1, area, s
            end
        end
    end
    return key, keyArea ~= nil and keyArea[1] == pmap, bx, by, bmap
end

-- The zone route's quests that go on elsewhere, so the route can finish every quest of its zone. In the log, filed
-- under the route's zone (the Zone Quests list's zones), with where they go next in another zone (RT.QuestZone):
-- Words of the High Chief, from Winterspring, is turned in to Kelek Skykeeper in Felwood. And the zone's Upcoming
-- quests that open after a chain whose first open quest can be taken now, by that quest, wherever it is: The Star,
-- the Hand and the Heart opens after quests elsewhere. Nearest first, those on another continent last. Returns the
-- quests to do, for a chain's quest the zone quest it's for, and the zone each goes on in: { qid },
-- { [qid] = goal }, { [qid] = map key }. The route goes on to them once its zone's own stops are done (RouteView's
-- tail).
local function Filed(qid, zone)
    local filed = false
    for _, z in ipairs(NS.Data.quests[qid] and NS.Data.quests[qid][Q.ZONES] or NONE) do
        filed = filed or z == zone
    end
    return filed
end

function RT.Elsewhere(state, x, y, map)
    local zone = RT.area and RT.area[2]
    local found, far, goals, zones = {}, {}, {}, {}
    local function Add(qid, goal)
        local key, _, tx, ty, tmap = RT.QuestZone(state, qid, map, x, y)
        if key and key ~= RT.mapKey and far[qid] == nil then
            found[#found + 1] = qid
            far[qid], goals[qid] = tmap == map and tx and NS.Route.Distance(x, y, tx, ty) or math.huge, goal
            zones[qid] = key
        end
    end
    for qid in pairs(zone and state.log or NONE) do
        if Filed(qid, zone) and not RT.tailSkipped[qid] and not RT.QuestSkipped(qid) then
            Add(qid, nil)
        end
    end
    -- a chain quest in the zone itself is the zone route's to plan, by its settings
    for _, goal in ipairs(zone and NS.ZoneQuests.ForZone(state, zone).upcoming or NONE) do
        local step = not RT.tailSkipped[goal] and not RT.QuestSkipped(goal) and NS.ZoneQuests.FirstStep(state, goal)
        if step and step ~= goal and not RT.QuestSkipped(step) and (state.log[step] ~= nil or NS.Availability.CanTake(state, step)) then
            Add(step, goal)
        end
    end
    table.sort(found, function(a, b) return far[a] < far[b] or (far[a] == far[b] and a < b) end)
    return found, goals, zones
end

-- The next stop not done yet (the one picked on the map with RT.GoNext first, while it's still to do, then an
-- escort's: the creature walking with the player won't wait), and how many are left
function RT.NextOf(plan)
    local state = NS.Player.state
    local left, first, picked, escort = 0, nil, nil, nil
    for _, s in ipairs(plan.route) do
        if not plan.skipped[s.key] and not RT.IsDone(s, state) then
            left = left + 1
            first = first or s
            picked = picked or (s.key == plan.picked and s) or nil
            escort = escort or (s.escort and s) or nil
        end
    end
    return picked or escort or first, left
end

function RT.Next()
    return RT.NextOf(RT)
end

local function PicksUp(plan, qid, taken)
    local route = plan and plan.route or NONE
    for i = 1, #route do
        local s = route[i]
        if (s.kind == "pickup" or (s.kind == "turnin" and not taken)) and s.qid == qid and not plan.skipped[s.key] then
            return true
        end
    end
    return false
end

-- Whether the active route still means to pick this quest up, in its zone or in the tail after it (a chain to an
-- Upcoming quest), or it's the focused quest or a step of the focused plan (A Letter to Yvette looted while A Letter
-- Undelivered is focused is used and taken); a turn-in of a quest not in the log counts, as one handed in on taking
-- it (Testing for Corruption at the Testing Equipment). Makes no garbage, for hooks called on a timer.
function RT.IsPlannedPickup(qid)
    local taken = NS.Player.state.log[qid] ~= nil
    return (NS.Tracker.focus == qid and not taken) or PicksUp(NS.RouteView.FocusedPlan(), qid, taken)
        or (RT.active and (PicksUp(RT, qid, taken) or PicksUp(NS.RouteView.Tail(), qid, taken))) or false
end

-- Takes the route to this stop next, then on in its order
function RT.GoNext(stop, plan)
    (plan or RT).picked = stop.key
    NS.Fire("QGPS_ROUTE_CHANGED")
end

-- Starting a route hands it the arrow: a quest left focused from before would keep it otherwise
local function Unfocus()
    if NS.Tracker.focus then
        NS.Tracker.SetFocus(nil)
    end
end

-- A route through "this zone" keeps that zone: a stop out of it (a door, a city) would otherwise replan the route
-- for wherever the player goes
local function ClearChain()
    RT.goal, RT.quest, RT.chain, RT.chainLeft, RT.tripKey = nil, nil, nil, nil, nil
end

-- Starts a route through the zone with this map key (GetCurrentMapAreaID's numbering), or through whichever
-- zone the player is in when it's nil
function RT.Start(zoneKey)
    zoneKey = zoneKey or NS.Position.Zone()
    RT.active, RT.skipped, RT.keys, RT.zoneKey, RT.picked = true, {}, nil, zoneKey, nil
    RT.tailSkipped = {}
    ClearChain()
    Unfocus()
    RT.Update(true)
end

-- A chain route: through the quest chain leading to quest `goal`, zone after zone, each quest picked up once the one
-- before is turned in. The route runs as a quest's own plan does (RT.quest the chain's first quest still to do,
-- RT.chain the steps on to `goal`, ZoneQuests.Chain), moves on as each is turned in, and ends with `goal`'s turn-in.
-- RT.chainLeft counts the chain's quests still to do. Returns false, starting nothing, when the chain is out of reach.
local function ChainStep(state)
    local step = NS.ZoneQuests.FirstStep(state, RT.goal)
    local chain = step and NS.ZoneQuests.Chain(state, RT.goal)
    RT.quest, RT.chain, RT.chainLeft = step, chain, chain and #chain or 0
    return step ~= nil
end

function RT.StartChain(goal)
    RT.goal = goal
    local ok = ChainStep(NS.Player.state)
    if ok then
        RT.active, RT.skipped, RT.keys, RT.zoneKey, RT.picked, RT.tripKey = true, {}, nil, nil, nil, nil
        RT.tailSkipped = {}
        Unfocus()
        RT.Update(true)
    else
        ClearChain()
    end
    return ok
end

function RT.Stop()
    RT.active, RT.route, RT.keys, RT.zoneKey, RT.picked = false, {}, nil, nil, nil
    ClearChain()
    NS.Fire("QGPS_ROUTE_CHANGED")
end

-- A chain route goes on to the next quest as one is turned in (or taken, for one that opens on taking it), and ends
-- once its goal is turned in or the rest is out of reach
NS.On("QGPS_STATE_CHANGED", function()
    local state = NS.Player.state
    local goal = RT.active and RT.goal
    local before, left = RT.quest, RT.chainLeft
    local finished = goal and state.rewarded[goal] and not state.log[goal]
    if finished or (goal and not ChainStep(state)) then
        RT.Stop()
    elseif goal and (RT.quest ~= before or RT.chainLeft ~= left) then
        RT.Update(true)
    end
end)

-- Skips the next stop of `plan` (a focused quest's), or of the route, with the other quests' stops for the same
-- thing (one rare drop three dungeon quests need)
local function SkipWith(plan, s)
    local skipped = plan == RT and RT.skipped or plan.skipped
    skipped[s.key] = true
    for _, o in ipairs(s.kind == "objective" and s.place and plan.route or {}) do
        if o.kind == "objective" and o.place == s.place then
            skipped[o.key] = true
        end
    end
end

function RT.Skip(plan)
    plan = plan or RT
    local s = RT.NextOf(plan)
    -- a loot-start stop's spawn someone else took moves the stop on (RT.TakeSpawn) rather than skipping it
    if s and not RT.TakeSpawn(s, plan.area and plan.area[1], GetTime()) then
        SkipWith(plan, s)
    end
    if s and plan == RT then
        RT.Update(true)
    elseif s then
        RT.Replan(plan, true)
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
end

-- Skips quest `qid` and its follow-ups for this character's routes (RT.QuestSkipped). Focus on one of them ends,
-- and so does a chain route through them.
function RT.SkipQuest(qid)
    NS.charDB.skippedQuests = NS.charDB.skippedQuests or {}
    NS.charDB.skippedQuests[qid] = true
    RT.SkippedChanged()
    -- its markers go too (NS.Markers.Wanted)
    NS.MapPins.Invalidate()
    local focus = NS.Tracker.focus
    if focus and RT.QuestSkipped(focus) then
        NS.Tracker.SetFocus(nil)
    end
    if RT.active and RT.goal and (RT.QuestSkipped(RT.goal) or (RT.quest and RT.QuestSkipped(RT.quest))) then
        RT.Stop()
    elseif RT.active then
        RT.Update(true)
    else
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
end

-- Plans a skipped quest and its follow-ups again
function RT.UnskipQuest(qid)
    NS.charDB.skippedQuests = NS.charDB.skippedQuests or {}
    NS.charDB.skippedQuests[qid] = nil
    RT.SkippedChanged()
    NS.MapPins.Invalidate()
    if RT.active then
        RT.Update(true)
    else
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
end

NS.On("PLAYER_LOGIN", function() RT.SkippedChanged() end)

NS.On("QGPS_DB_READY", function()
    NS.db.route = NS.db.route or {}
    for k, v in pairs(RT.defaults) do
        if NS.db.route[k] == nil then
            NS.db.route[k] = v
        end
    end
end)

-- Quest log updates come in bursts: plan once they settle
local wait, forced = 0, false
local timer = CreateFrame("Frame")
timer:Hide()
RT.timer = timer
timer:SetScript("OnUpdate", NS.Timed(function(self, elapsed)
    wait = wait - elapsed
    if wait <= 0 then
        self:Hide()
        local force = forced
        forced = false
        RT.Update(force)
    end
end))

-- Plans again shortly, or after `delay` seconds; `force` plans from scratch even when no stop changed (a
-- teleport's cast and landing, which moves the player without finishing a stop)
function RT.Soon(delay, force)
    if RT.active then
        wait = type(delay) == "number" and delay or 0.5
        forced = forced or force == true
        timer:Show()
    end
end

-- An objective stop's label is its quest log line ("Kobold Vermin slain: 3/8"), read again as the count goes up;
-- the route itself is only planned again once a stop is done. `plan`: a focused quest's (RT.NewPlan), else the
-- route's.
function RT.RefreshLabels(state, plan)
    local route = plan and plan.route or (RT.active and RT.route) or NONE
    for _, stop in ipairs(route) do
        -- an objective area with nothing known in it is named for its line too ("Infused Burning Gem: 7/15")
        local index = stop.target or stop.named
        local targets = stop.kind == "objective" and index and (not stop.phase or stop.useNote) and not stop.inside
            and NS.Objectives.Targets(stop.qid)
        local t = targets and targets[index]
        local line = t and state.log[stop.qid] and NS.Objectives.Line(state, stop.qid, targets, index)
        -- a quest not taken yet counts the items held ("Corrupted Soul Shard: 3/6")
        local held = t and not state.log[stop.qid] and t.item and (t.count or 0) > 1 and not t.craft
            and ("%s: %d/%d"):format(t.name, math.min(NS.Player.Held(t.item), t.count), t.count)
        stop.label = line and line.text or held or stop.label
        -- kills toward a standing count down as reputation comes in, without planning again
        stop.note = t and t.rep and NS.Objectives.RepNote(state, t) or stop.note
    end
end

-- Adds to the set `out` the quests not in the log that the route, or the focused quest's plan, has objective stops
-- of with no pickup on the way first (Salve via Hunting's soul shards, collected before it's handed in): their
-- targets get markers like the log's quests do. Most drops come only with the quest taken (Kim'jael's "Missing"
-- Equipment's Some Rune), so a quest still to pick up gets none.
function RT.PlannedQuests(state, out)
    local shown = NS.RouteView and NS.RouteView.ShownPlan()
    for _, plan in ipairs({ RT.active and RT or NONE, shown or NONE }) do
        for _, stop in ipairs(plan.route or NONE) do
            if stop.kind == "objective" and stop.qid and state.log[stop.qid] == nil then
                out[stop.qid] = true
            end
        end
        for _, stop in ipairs(plan.route or NONE) do
            if stop.kind == "pickup" and stop.qid and state.log[stop.qid] == nil then
                out[stop.qid] = nil
            end
        end
    end
    return out
end

local function HasStop(plan, qid)
    local found = false
    for i = 1, plan and plan.route and #plan.route or 0 do
        found = found or plan.route[i].qid == qid
    end
    return found
end

-- Whether a quest's markers show on the maps with Only Tracked Quests on: tracked, focused, or with a stop on the
-- route or the plan the arrow follows
function RT.MarkersShown(state, qid)
    return NS.Tracker.MarkersShown(state, qid) or (RT.active and HasStop(RT, qid))
        or HasStop(NS.RouteView and NS.RouteView.ShownPlan(), qid)
end

local function Relabel()
    RT.RefreshLabels(NS.Player.state)
    -- the focused quest's own plan shows its counts on the arrow just the same
    local shown = NS.RouteView and NS.RouteView.ShownPlan()
    if shown and shown ~= RT then
        RT.RefreshLabels(NS.Player.state, shown)
    end
end
NS.On("QGPS_STATE_CHANGED", Relabel)
NS.On("QGPS_MARKERS_CHANGED", function(travel)
    RT.Soon(nil, travel)
end)

-- A follower summoned (its item used up) or led (a Tamed Kodo, its aura on the player) moves its step to where it's
-- taken, and travel goes on foot
local escorting = false
local function CheckEscort()
    local now = NS.Objectives.Escorting(NS.Player.state)
    if now ~= escorting then
        escorting = now
        NS.Objectives.StepsChanged(true)
    end
end

-- The auras that mean a creature follows the player (NPC.LED_TO), from the data once; only those are looked for as
-- the player's auras change, which they do often in a fight
local leadAuras
local function LeadAuraHeld()
    if not leadAuras then
        leadAuras = {}
        for _, rec in pairs(NS.Data.npcs) do
            local led = rec[NS.NPC.LED_TO]
            if led then
                leadAuras[#leadAuras + 1] = led[1]
            end
        end
    end
    local held = false
    for i = 1, #leadAuras do
        held = held or NS.Objectives.HasAura(leadAuras[i])
    end
    return held
end

-- How many of the quests' disguises (Q.DISGUISE) the character wears: putting one on or losing it changes what their
-- stops say (RT.Disguise), pickups of quests not taken yet included
local disguiseSpells
local function DisguisesWorn()
    if not disguiseSpells then
        local seen = {}
        disguiseSpells = {}
        for _, q in pairs(NS.Data.quests) do
            local d = q[NS.Q.DISGUISE]
            if d and not seen[d[2]] then
                seen[d[2]] = true
                disguiseSpells[#disguiseSpells + 1] = d[2]
            end
        end
    end
    local worn = 0
    for _, spell in ipairs(disguiseSpells) do
        worn = worn + (NS.Objectives.HasAura(spell) and 1 or 0)
    end
    return worn
end

local leadHeld, disguised = false, 0
NS.On("UNIT_AURA", function(unit)
    local held = unit == "player" and LeadAuraHeld()
    if unit == "player" and held ~= leadHeld then
        leadHeld = held
        CheckEscort()
    end
    local worn = unit == "player" and DisguisesWorn() or disguised
    if worn ~= disguised then
        disguised = worn
        NS.Objectives.StepsChanged()
    end
end)

-- The items held changed (bags, or a store a module counts, such as a server's item bank): labels count up, and
-- the route is planned again only when that finished a stop of a quest not taken yet (looting the Hippogryph Eggs a
-- hand-in quest needs). Planning on every loot took ~80 ms and 1 MB with 25 quests in Desolace.
function RT.ItemsChanged()
    local state = NS.Player.state
    -- items for a quest not taken yet count up as they're looted
    Relabel()
    CheckEscort()
    for _, stop in ipairs(RT.active and RT.route or {}) do
        if stop.kind == "objective" and state.log[stop.qid] == nil and RT.IsDone(stop, state) then
            RT.Soon()
            break
        end
    end
end
NS.On("QGPS_ITEMS_CHANGED", function() RT.ItemsChanged() end)

-- Loot-start stops' spawns (RT.LootStartStop's lootObjects): a loot window opened beside one, not from fishing and
-- with no unit under the mouse (a corpse), marks that spawn looted, and where to go is worked out again so the stop
-- moves on. While a stop waits for its spawn to come back its note counts the minutes down, and once one is back
-- the stops are worked out again.
local LOOT_TICK = 5
local nextBack, sinceTick = nil, 0
local lootTimer = CreateFrame("Frame")
lootTimer:Hide()

local function LootPlans()
    local shown = NS.RouteView and NS.RouteView.ShownPlan()
    return RT.active and RT.route or NONE, shown and shown ~= RT and shown.route or NONE
end

-- Counts a waiting stop's minutes down, writing its note only when the minute changes
local function RefreshBackNotes(route, now)
    for _, stop in ipairs(route) do
        local minutes = stop.backAt and math.max(1, math.ceil((stop.backAt - now) / 60))
        if minutes and minutes ~= stop.backMinutes and not stop.inside then
            stop.backMinutes = minutes
            stop.note = RT.BackText(stop.backAt - now) .. "  ·  " .. stop.noteAfterBack
        end
    end
end

function RT.RefreshBackNotes(now)
    local route, shown = LootPlans()
    RefreshBackNotes(route, now)
    RefreshBackNotes(shown, now)
end

local function MarkLooted(route, map, x, y, now)
    local marked = false
    for _, stop in ipairs(route) do
        for _, id in ipairs(stop.lootObjects or NONE) do
            marked = NS.Spawns.MarkLooted(id, map, x, y, now) or marked
        end
    end
    return marked
end

local function Looted(now)
    nextBack = NS.Spawns.ForgetLooted(now)
    sinceTick = 0
    lootTimer:Show()
    NS.Objectives.StepsChanged(true)
end

function RT.LootOpened(now)
    local x, y, map = NS.Position.Player()
    local marked = false
    if x and not IsFishingLoot() and not UnitExists("mouseover") then
        local route, shown = LootPlans()
        marked = MarkLooted(route, map, x, y, now)
        marked = MarkLooted(shown, map, x, y, now) or marked
    end
    if marked then
        Looted(now)
    end
    return marked
end
NS.On("LOOT_OPENED", function() RT.LootOpened(GetTime()) end)

-- Skipping a loot-start stop at a spawn that's up (someone else took the Half-Buried Bottle) counts that spawn as
-- looted, so the stop moves on to the next nearest rather than going; returns whether it did. With every spawn
-- taken (the stop waiting) it's skipped as any other.
function RT.TakeSpawn(stop, map, now)
    local taken = false
    if stop.lootObjects and not stop.backAt and not stop.inside and map then
        taken = MarkLooted({ stop }, map, stop.x, stop.y, now)
    end
    if taken then
        Looted(now)
    end
    return taken
end

function RT.LootTick(now)
    if nextBack and now >= nextBack then
        nextBack = NS.Spawns.ForgetLooted(now)
        NS.Objectives.StepsChanged(true)
    end
    RT.RefreshBackNotes(now)
    if not nextBack then
        lootTimer:Hide()
    end
end
lootTimer:SetScript("OnUpdate", NS.Timed(function(_, elapsed)
    sinceTick = sinceTick + elapsed
    if sinceTick >= LOOT_TICK then
        sinceTick = 0
        RT.LootTick(GetTime())
    end
end))
NS.On("ZONE_CHANGED_NEW_AREA", RT.Soon)
-- Taking off drops the flight from the route, landing plans the rest from where the flight ended
NS.On("PLAYER_CONTROL_LOST", RT.Soon)
NS.On("PLAYER_CONTROL_GAINED", RT.Soon)
