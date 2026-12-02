local _, NS = ...

-- Shows the route: the arrow (the route's next stop, or the focused quest's nearest objective when no route is
-- running), dots toward the next stops on the minimap, and the route on the world map with numbered stops

local R, RT = NS.Route, NS.Router
local STATUS = NS.STATUS

local RV = {}
NS.RouteView = RV

RV.defaults = { arrow = true, zoneMap = true }
local MINIMAP_STOPS = 4
-- Yards within which the arrow turns to an objective's nearest target even outside its camp
RV.NEAR_TARGET = 120
-- Yards from an objective's nearest target within which the player is in its area: the arrow points down at them
RV.IN_AREA = 40

local arrow, minimapPath, mapPath, patrolPath
-- The dots of a patrol's path on the world map
RV.PATROL_COLOR = { 0.55, 0.8, 1 }
local px, py, pmap, pkey
local target

-- The arrow asks five times a second, so its answer is one table, filled again each time
local found = {}
-- `here`: the player is already where the stop is done (in an objective's area), so the arrow points down at them
local function Found(x, y, radius, title, place, left, stop, done, here)
    found.x, found.y, found.radius, found.title, found.place = x, y, radius, title, place
    found.left, found.stop, found.done, found.here, found.way, found.yards = left, stop, done, here, nil, nil
    found.patrol = nil
    return found
end

-- The arrow follows the walk to the target (NS.Walk): it points a little ahead along the path, and the distance is
-- the path's. Where there's no walk graph, a target across a cliff leads first to the way up, down or around it
-- (NS.Regions). A way up or down coming is said either way (t.way); the stop's title stays.
RV.WAY_TEXT = { Up = "Path Up", Down = "Path Down" }
function RV.AroundCliffs(t, x, y, map, playerKey)
    local area = t and t.x and not t.done and not t.here and not (t.stop and t.stop.cast) and playerKey
        and NS.Passes.Applies(map) and NS.Spawns.MapArea(playerKey)
    local lx, ly, climb, ax, ay, walked
    if area then
        lx, ly, climb = NS.Regions.Lead(map, x, y, t.x, t.y, area[2])
        ax, ay, walked = NS.Walk.Ahead(map, x, y, t.x, t.y, area[2])
    end
    if walked then
        t.yards = walked
        -- a way up or down at the stop itself (a step onto Spirit of Kolk's dais in Maraudon) isn't said
        local atStop = lx and (lx - t.x) ^ 2 + (ly - t.y) ^ 2 < NS.Regions.REACHED * NS.Regions.REACHED
        t.way = lx and not atStop and RV.WAY_TEXT[climb] or nil
        if ax then
            t.x, t.y, t.radius = ax, ay, NS.Regions.REACHED
        end
    elseif lx then
        -- the distance said is the whole walk to the stop, not to the way up
        t.yards = NS.Regions.Yards(map, x, y, t.x, t.y, area[2])
        t.x, t.y, t.radius, t.way = lx, ly, NS.Regions.REACHED, RV.WAY_TEXT[climb] or "Way Around"
    end
    return t
end

-- The focused quest's nearest place to go on this continent, or nil
local NONE = {}
-- The point of `pts` nearest (x, y) on foot, around the cliffs of the player's zone `zone` where one walks
-- (NS.Regions): its index and yards
local function Nearest(pts, x, y, map, zone)
    local walk = zone and NS.Passes.Applies(map)
    return NS.Regions.Nearest(walk and map or nil, x, y, pts, zone)
end

local function FocusTarget(state, x, y, map, zone)
    local t
    local qid = map and NS.Tracker.focus
    local pts = qid and NS.Tracker.Points(state, qid, map) or NONE
    local bi, best = Nearest(pts, x, y, map, zone)
    local bx, by = bi and pts[bi], bi and pts[bi + 1]
    if bx then
        local entry = state.entries[qid]
        local turnIn = state.log[qid] == STATUS.COMPLETE
        local place = turnIn and "Turn-In" or (pts.areaOnly and RT.AREA_ONLY) or nil
        t = Found(bx, by, 10, entry and entry.title or "", place, nil, nil, nil, not turnIn and best < RV.IN_AREA)
    end
    return t
end

-- The focused quest is planned in a plan of its own (RT.NewPlan): its travel (a flight,
-- a warp, the passes into its zone), then its objectives by camp in route order, then its turn-in. Planned again
-- when it may have changed (`stale`: a new focus, the quest's progress, a flight taken or ended, a zone entered), not
-- on every look; every 100 yards in between it only follows (RT.Follow), planned again when the way there changed.
-- The order only changes when a stop is new.
RV.TRAVEL_RECHECK = 100
local focusPlan, travelStale, travelX, travelY
function RV.FocusPlan(_, x, y, map, playerKey, stale)
    local qid = NS.Tracker.focus
    if qid and x then
        local goal = NS.Tracker.goal
        if not focusPlan or focusPlan.quest ~= qid or focusPlan.goal ~= goal then
            focusPlan = RT.NewPlan(qid)
            -- a step on the way to an Upcoming quest plans the rest of the chain after it
            focusPlan.goal = goal
            focusPlan.chain = goal and NS.ZoneQuests.Chain(NS.Player.state, goal) or nil
        end
        if RT.Follow(focusPlan, stale, x, y, map, playerKey) then
            if WorldMapFrame:IsShown() and mapPath then
                RV.DrawMap()
            end
            -- the tracker's card for a focused quest not taken yet says where its plan leads first
            NS.TrackerFrame.RefreshCards()
        end
    elseif not qid then
        focusPlan = nil
    end
    return focusPlan
end

-- The focused quest's own plan, once made, or nil
function RV.FocusedPlan()
    return NS.Tracker.focus and focusPlan and focusPlan.quest == NS.Tracker.focus and focusPlan or nil
end

-- The route's tail: once the zone's own stops are done, the route goes on to its zone's quests that go on elsewhere
-- (RT.Elsewhere), nearest zone first. The log's quests going on in the same zone are planned there together (a plan
-- with `quests`), so Hillsbrad's four quests in Alterac Mountains are one trip, not four; a chain leading to one of
-- the zone's Upcoming quests is followed quest by quest, as focusing that quest would (plan.goal, plan.chain). Quests
-- whose stops were all skipped are passed over (RT.tailSkipped). Off with the route's `elsewhere` setting.
local tailPlan

-- Whether the tail is done with its plan: its quests left the log (a chain's: the chain moved past it), or its stops
-- are all done or skipped; and whether to pass quests over: those with a stop skipped, or all when none was placed
-- (an objective just finished leaves only done stops until the quest's next zone is planned)
local function TailPassed(state, plan)
    local current = plan.goal ~= nil and NS.ZoneQuests.FirstStep(state, plan.goal) == plan.quest
    for qid in pairs(plan.quests or NONE) do
        current = current or state.log[qid] ~= nil
    end
    local empty = current and RT.NextOf(plan) == nil
    return not current or empty, empty and (next(plan.skipped) ~= nil or #plan.route == 0)
end

-- Passes over the plan's chain, or its quests with a stop skipped (every one when it placed none)
local function SkipTail(plan)
    local all = #plan.route == 0
    for _, s in ipairs(plan.route) do
        if plan.skipped[s.key] and s.qid then
            RT.tailSkipped[s.qid] = true
        end
    end
    for qid in pairs(all and plan.quests or NONE) do
        RT.tailSkipped[qid] = true
    end
    if plan.goal then
        RT.tailSkipped[plan.goal] = true
    end
end

local function NextTail(state, x, y, map)
    local list, goals, zones = RT.Elsewhere(state, x, y, map)
    local qid = list[1]
    local plan = qid and RT.NewPlan(qid) or nil
    if plan and goals[qid] then
        plan.goal, plan.chain = goals[qid], NS.ZoneQuests.Chain(state, goals[qid])
    elseif plan then
        local quests = {}
        for _, other in ipairs(list) do
            if not goals[other] and zones[other] == zones[qid] then
                quests[other] = true
            end
        end
        plan.quest, plan.zoneKey, plan.quests = nil, zones[qid], quests
    end
    return plan
end

function RV.TailPlan(state, x, y, map, playerKey, stale)
    local zoneDone = RT.active and not RT.goal and NS.db.route.elsewhere and x and not NS.Tracker.focus
        and RT.mapKey ~= nil
        and RT.NextOf(RT) == nil
    if zoneDone then
        local passed, skipped = false, false
        if tailPlan then
            passed, skipped = TailPassed(state, tailPlan)
        end
        if skipped then
            SkipTail(tailPlan)
        end
        local fresh = not tailPlan or passed
        local changed, unplaced = false, false
        repeat
            if fresh then
                tailPlan = NextTail(state, x, y, map)
            end
            changed = tailPlan and RT.Follow(tailPlan, stale, x, y, map, playerKey) or changed
            -- a new plan that places no stop is passed over now, not once the player has moved on
            unplaced = fresh and tailPlan ~= nil and #tailPlan.route == 0
            if unplaced then
                SkipTail(tailPlan)
            end
        until not unplaced
        if changed then
            NS.TrackerFrame.Refresh()
        end
    else
        tailPlan = nil
    end
    return tailPlan
end

-- The tail's plan while the route is on it, or nil
function RV.Tail()
    return RT.active and not NS.Tracker.focus and tailPlan or nil
end

-- The plan the arrow, the minimap dots and the map line show: the focused quest's, else the route's (its tail once
-- its zone is done), or nil
local planned
function RV.ShownPlan()
    return NS.Tracker.focus and planned or (RT.active and (RV.Tail() or RT)) or nil
end

-- A server module's way into the zone the arrow leads to (a warp to click beside the arrow), when that's another
-- zone than the player's: the focused quest's zone, or a route's. Nil when the arrow's own stop is a teleport to
-- click already (that way, or a quicker one landing elsewhere, such as Un'Goro's warp to Tanaris's Gaping Chasm),
-- so the two never offer different ones.
local shortcut
function RV.ShortcutFor(state, x, y, map, playerKey)
    local qid = NS.Tracker.focus
    local plan = RV.ShownPlan()
    -- the zone the shown plan leads to: a route's tail goes on to another zone than the route's own
    local zoneKey = plan and plan.mapKey
        or (qid and RT.QuestZone(state, qid, map, x, y) or (RT.active and RT.mapKey)) or nil
    -- none while a follower is out with the character, which a warp would leave behind
    local s = zoneKey and zoneKey ~= playerKey and not NS.Objectives.Escorting(state) and NS.Travel.Shortcut(zoneKey)
        or nil
    local own = plan and RT.NextOf(plan) or nil
    return s and not (own and (own.key == s.key or own.cast)) and s or nil
end

local lastShown
local function PlanFor(state, x, y, map, playerKey)
    if x and (travelStale or not travelX or R.Distance(x, y, travelX, travelY) > RV.TRAVEL_RECHECK) then
        local stale = travelStale
        travelStale, travelX, travelY = false, x, y
        RT.CheckWay()
        planned = RV.FocusPlan(state, x, y, map, playerKey, stale)
        RV.TailPlan(state, x, y, map, playerKey, stale)
        shortcut = RV.ShortcutFor(state, x, y, map, playerKey)
    end
    local shown = RV.ShownPlan()
    -- focusing or unfocusing swaps the map line for the other plan's
    if shown ~= lastShown then
        lastShown = shown
        if WorldMapFrame:IsShown() and mapPath then
            RV.DrawMap()
        end
    end
    return shown
end

function RV.Shortcut()
    return shortcut
end

-- What the arrow points at now (RV.Target's table), for /qgps debug regions
function RV.ShownTarget()
    return target
end

function RV.TravelChanged()
    travelStale = true
end

-- What the arrow points at now: { x, y, radius, title, place, left, stop, done } or nil. The table is reused.
-- A focused quest takes the arrow with its own plan's next stop, a route's next stop otherwise; unfocusing hands it
-- back to the route. A focused quest its plan has no stop for (an objective in another zone it can't place) points
-- at its nearest point.
-- A creature walking a patrol (a stop's `patrols`, Router.lua): within RV.ON_PATROL yards of its path the player is
-- on it, and the arrow leads RV.PATROL_LEAD yards back along it, against the way the creature walks, to meet it
RV.ON_PATROL = 40
RV.PATROL_LEAD = 60
-- Points back and ahead of the last one led from that are searched first for the player's place: a path walked out
-- and back crosses the same ground both ways, and the nearest point overall can be on the other way
local PATROL_BACK, PATROL_AHEAD = 8, 2

-- The point of a closed path (x1, y1, ...) nearest (x, y) among points first..last (wrapping), and its squared yards
local function NearestOnPath(pts, x, y, first, last)
    local n = #pts / 2
    local bi, best
    for j = first, last do
        local k = (j - 1) % n + 1
        local d = (pts[2 * k - 1] - x) ^ 2 + (pts[2 * k] - y) ^ 2
        if not best or d < best then
            bi, best = k, d
        end
    end
    return bi, best
end

-- Where to lead along a stop's patrols from (x, y): a point, whether the player is on a path, and the yards to the
-- path. Remembers the path and point (s.patrolPath, s.patrolAt) so the lead keeps its way. Makes no garbage.
local function PatrolLead(s, x, y)
    local path, at, best = s.patrolPath, nil, nil
    if path and s.patrols[path] then
        at, best = NearestOnPath(s.patrols[path], x, y, s.patrolAt - PATROL_BACK, s.patrolAt + PATROL_AHEAD)
    end
    if not best or best > RV.ON_PATROL ^ 2 then
        best = nil
        for p, pts in ipairs(s.patrols) do
            local k, d = NearestOnPath(pts, x, y, 1, #pts / 2)
            if not best or d < best then
                path, at, best = p, k, d
            end
        end
    end
    s.patrolPath, s.patrolAt = path, at
    local pts = s.patrols[path]
    local on, n = best <= RV.ON_PATROL ^ 2, #pts / 2
    local k, walked, steps = at, 0, 0
    while on and walked < RV.PATROL_LEAD and steps < n do
        local j = (k - 2) % n + 1
        walked = walked + math.sqrt((pts[2 * j - 1] - pts[2 * k - 1]) ^ 2 + (pts[2 * j] - pts[2 * k]) ^ 2)
        k, steps = j, steps + 1
    end
    return pts[2 * k - 1], pts[2 * k], on, math.sqrt(best)
end
RV.PatrolLead = PatrolLead

-- A plan's next stop as the arrow's target: inside a camp, or with one of its targets close by on the way there, the
-- nearest target rather than the camp's middle; near and nearest on foot, around cliffs. A creature on patrol is
-- looked for along its path.
local function StopTarget(s, left, x, y, map, zone)
    local tx, ty = s.x, s.y
    local bi, best = Nearest(s.points or NONE, x, y, map, zone)
    local bx, by = bi and s.points[bi], bi and s.points[bi + 1]
    local walk = zone and NS.Passes.Applies(map)
    local toCamp = walk and NS.Regions.Yards(map, x, y, s.x, s.y, zone) or R.Distance(x, y, s.x, s.y)
    if best and (best < RV.NEAR_TARGET or toCamp < s.radius + 40) then
        tx, ty = bx, by
    end
    local patrolling = false
    if s.patrols then
        local lx, ly, on, toPath = PatrolLead(s, x, y)
        if on or toPath < R.Distance(x, y, tx, ty) then
            tx, ty = lx, ly
        end
        patrolling = on
    end
    local objective = s.kind == "objective"
    -- an item to use from the bags is used where the player stands
    local here = s.useHere
        or (objective and not patrolling and (toCamp < s.radius or (best ~= nil and best < (s.reach or RV.IN_AREA))))
    local t = Found(tx, ty, objective and 10 or s.radius, s.label, s.place, left, s, nil, here)
    t.patrol = patrolling
    return t
end

-- With a route on, a focused quest the arrow can't lead to from here (on another continent with no way there
-- planned) leaves the arrow to the route rather than hiding it
function RV.Target(state, x, y, map, playerKey)
    local plan = PlanFor(state, x, y, map, playerKey)
    local s, left
    if plan then
        s, left = RT.NextOf(plan)
    end
    local t
    local area = playerKey and NS.Spawns.MapArea(playerKey)
    local zone = area and area[2] or nil
    -- a focused quest whose stops were all skipped is done, as a route is
    if not s and NS.Tracker.focus and not (plan and next(plan.skipped)) then
        t = FocusTarget(state, x, y, map, zone)
        local routeStop, routeLeft
        if not t and RT.active then
            routeStop, routeLeft = RT.NextOf(RT)
        end
        if routeStop then
            t = StopTarget(routeStop, routeLeft, x, y, map, zone)
        end
    elseif s and s.kind ~= "travel" and plan.area and plan.area[1] ~= map then
        -- a zone on another continent with no warp or flight there: nothing to point at from here
        t = Found(x, y, math.huge, "Travel to " .. plan.area[8], nil, left, nil, nil, true)
    elseif s then
        t = StopTarget(s, left, x, y, map, zone)
    elseif plan then
        t = Found(nil, nil, nil, nil, nil, nil, nil, true)
    end
    return RV.AroundCliffs(t, x, y, map, playerKey)
end

-- How many of a chain route's quests are still to do while the arrow shows it (RT.StartChain), else nil
function RV.ChainLeft()
    return RT.active and RT.goal and RV.ShownPlan() == RT and RT.chainLeft or nil
end

-- "1 Stop Left", "8 Stops Left"; a chain route counts its quests ("3 Quests Left")
function RV.LeftText(stops, quests)
    local n, one, many = quests or stops, quests and "Quest" or "Stop", quests and "Quests" or "Stops"
    return n == 1 and ("1 " .. one .. " Left") or (n .. " " .. many .. " Left")
end

-- A stop cast where you stand (a server's teleport) says how to cast it in place of a distance
function RV.ArrowText(t, dist)
    local hint = ""
    local cast = t.stop and t.stop.cast
    local chainLeft = RV.ChainLeft()
    if t.left then
        -- a stop's note (what to use there) or where a pickup or turn-in is
        hint = t.stop and t.stop.note or ((t.place and t.stop and t.stop.kind ~= "objective") and ("At " .. t.place) or "")
        hint = hint .. (hint ~= "" and "  ·  " or "") .. "|cffaaaaaa" .. RV.LeftText(t.left, chainLeft) .. "|r"
    elseif t.place then
        hint = t.place
    end
    if t.way then
        hint = t.way .. (hint ~= "" and "  ·  " or "") .. hint
    end
    -- a step on the way to an Upcoming quest (NS.Tracker.goal) or a chain route's goal says which; a focused quest not
    -- open yet says the level it opens at (the player stops focusing it when they like)
    local state, focus = NS.Player.state, NS.Tracker.focus
    local tail = RV.Tail()
    local goalId = NS.Tracker.goal or (chainLeft and RT.goal) or (tail and RV.ShownPlan() == tail and tail.goal)
    local goal = goalId and NS.Data.quests[goalId]
    local opens = focus and state.log[focus] == nil and NS.Availability.OpensAtLevel(state, focus)
    if goal then
        hint = hint .. (hint ~= "" and "  ·  " or "") .. "For " .. goal[NS.Q.NAME]
    end
    if opens then
        hint = "|cffff9a2eOpens at Level " .. opens .. "|r" .. (hint ~= "" and "  ·  " or "") .. hint
    end
    local useHere = t.stop and t.stop.useHere
    return t.title, cast and (t.stop.hint or "Click to Travel") or (useHere and "Use It From Your Bags")
        or (t.here and "In the Area") or (t.patrol and "Along Its Patrol")
        or NS.Tracker.FormatTrip(dist, NS.Player.state.level),
        hint
end

-- This runs every frame, so it makes no garbage: the arrow's text is only written again when what it says changes
-- (the target, or the distance it shows), and the route's minimap dots only when the player or the stops moved.
local sincePosition, sinceMinimap = 1, 1
local pathPoints, pathCount = {}, 0

-- Adds to pts (n numbers so far) the points on the way from (ax, ay) to (bx, by) in zone `zone`, each through
-- `project` when given (a map's projection; points off it are left out): from the player to the stop the arrow
-- follows, the walk's bends (NS.Walk); otherwise the connection points around the cliffs (NS.Regions). Returns the
-- new n and whether any number changed. Makes no garbage.
local way = {}
local function AddWay(pts, n, map, zone, ax, ay, bx, by, project)
    local walkedN, changed, walked = NS.Walk.WayPoints(pts, n, ax, ay, bx, by, project)
    n = walkedN
    local m = not walked and zone and NS.Passes.Applies(map) and NS.Regions.Path(map, ax, ay, bx, by, zone, way, 0)
        or 0
    for k = 1, m, 2 do
        local x, y = way[k], way[k + 1]
        if project then
            x, y = project(x, y)
        end
        if x then
            changed = changed or pts[n + 1] ~= x or pts[n + 2] ~= y
            pts[n + 1], pts[n + 2], n = x, y, n + 2
        end
    end
    return n, changed
end
local drawnX, drawnY, drawnFacing, drawnCount
local patrolMinimap, drawnPatrol, patrolX, patrolY, patrolFacing
local shownStop, shownTitle, shownPlace, shownLeft, shownYards, shownDone, shownHere, shownWay, shownPatrol
local shownChain
local shortcutButton, shownShortcut

function RV.ShowShortcut(s)
    shownShortcut = s
    if s then
        shortcutButton.icon:SetTexture(s.icon or "Interface\\Icons\\Spell_Arcane_TeleportMoonglade")
        -- a child sits a level above its parent, enough to show over a windowed world map the arrow stays under
        shortcutButton:SetFrameLevel(arrow:GetFrameLevel())
        shortcutButton:Show()
    else
        shortcutButton:Hide()
    end
end
-- A craft stop's profession beside the arrow (Tailoring at a moonwell), or the item a stop says to use (the Venomhide
-- Hatchling, to turn in to it), where a warp's shortcut goes: RouteUtils' arrow button
local craftButton

-- `spell`: a profession to open; else `item`, an item ID to use while it's in the bags. Returns whether either shows.
function RV.ShowCraft(spell, item)
    craftButton = craftButton or R.NewArrowButton(arrow, "QuestGPSArrowCraft")
    RV.craftButton = craftButton
    item = not spell and item and NS.Player.InBags(item) > 0 and item or nil
    craftButton:Set(spell and "spell" or (item and "item") or nil, spell or item)
    return (spell or item) ~= nil
end

-- The way to the arrow's aim eases to each new reading over RV.ARROW_EASE seconds instead of jumping, so small changes
-- don't twitch it; a new stop snaps it. The player's own turning still moves it at once.
RV.ARROW_EASE = 0.2
local aim, aimStop
function RV.Ease(from, to, elapsed)
    local d = (to - from + math.pi) % (2 * math.pi) - math.pi
    return from + d * math.min(1, elapsed / RV.ARROW_EASE)
end

-- /qgps debug arrow: a red dotted line on the minimap from the player to the point the arrow aims at
RV.debugAim = false
local aimPath, aimShown
local aimPts = { 0, 0, 0, 0 }
function RV.ShowAim(x, y)
    local on = RV.debugAim and x ~= nil and target ~= nil and target.x ~= nil and not target.done
    if on then
        aimPath = aimPath or R.NewMinimapPath({ 1, 0.25, 0.25 })
        aimPts[1], aimPts[2], aimPts[3], aimPts[4] = x, y, target.x, target.y
        aimPath:Draw(x, y, GetPlayerFacing() or 0, aimPts, 4, true)
        aimShown = true
    elseif aimShown then
        aimShown = false
        aimPath:Clear()
    end
end

-- The item beside the arrow for a stop: the one its note says to use, else the item the tracker shows for its quest
-- (Orwin's Shovel for Gordunni Cobalt). Worked out again only when the stop, the log or the bags change.
local itemStop, itemFor, itemDirty = nil, nil, true
function RV.StopItem(stop)
    if stop ~= itemStop or itemDirty then
        itemStop, itemDirty = stop, false
        itemFor = stop and (stop.useItem
            or (stop.qid and stop.kind ~= "pickup"
                and NS.Tracker.QuestItemId(NS.Player.state, stop.qid, stop.kind == "turnin"))) or nil
    end
    return itemFor
end
local function ItemsChanged() itemDirty = true end
NS.On("QGPS_STATE_CHANGED", ItemsChanged)
NS.On("QGPS_ITEMS_CHANGED", ItemsChanged)
-- where to go changed: the focused quest's plan is made again on the next look, not only followed
NS.On("QGPS_MARKERS_CHANGED", function()
    ItemsChanged()
    RV.TravelChanged()
end)

local function Tick(_, elapsed)
    sincePosition, sinceMinimap = sincePosition + elapsed, sinceMinimap + elapsed
    px, py, pmap, pkey = NS.Position.Player()
    if sincePosition >= 0.2 or not px then
        sincePosition = 0
        target = px and RV.Target(NS.Player.state, px, py, pmap, pkey)
    end
    -- an instance guide leading (InstanceGPS, through QuestGPS.API.SetInstanceGuide) has the arrow to itself
    local show = NS.db.routeView.arrow and target ~= nil and not (NS.instanceGuide and NS.instanceGuide() == true)
    -- the stop's profession or item and a warp share the place beside the arrow: what to do here comes first
    local stop = show and not target.done and target.stop or nil
    local using = RV.ShowCraft(stop and stop.craftSpell or nil, RV.StopItem(stop))
    local wanted = show and not target.done and not using and shortcut or nil
    if wanted ~= shownShortcut then
        RV.ShowShortcut(wanted)
    end
    if show then
        arrow:Show()
        if target.done then
            aim = nil
            arrow:Idle()
            if not shownDone then
                shownDone, shownTitle = true, nil
                arrow:SetText("Route Done", "", "Right-Click to Stop")
            end
        elseif px then
            local facing = GetPlayerFacing() or 0
            local dist = R.Distance(px, py, target.x, target.y)
            -- a teleport is cast where the player stands, and in an objective's area the targets are all around, so
            -- the arrow points down at the player rather than at one spot
            if target.here or (target.stop and target.stop.cast) then
                aim = nil
                arrow:Here()
            else
                local bearing = math.atan2(target.y - py, target.x - px)
                aim = (aim and aimStop == target.stop) and RV.Ease(aim, bearing, elapsed) or bearing
                aimStop = target.stop
                arrow:Point(px, py, facing, px + math.cos(aim) * dist, py + math.sin(aim) * dist, dist <= target.radius)
            end
            -- led around a cliff, the arrow says the whole walk to the stop
            local said = target.yards or dist
            local yards = said >= 1000 and math.floor(said / 100) * 100 or math.floor(said)
            if shownDone or yards ~= shownYards or target.title ~= shownTitle or target.place ~= shownPlace
                or target.left ~= shownLeft or target.stop ~= shownStop or target.here ~= shownHere
                or target.way ~= shownWay or target.patrol ~= shownPatrol or RV.ChainLeft() ~= shownChain then
                shownDone, shownYards, shownTitle, shownPlace = false, yards, target.title, target.place
                shownLeft, shownStop, shownHere, shownWay = target.left, target.stop, target.here, target.way
                shownPatrol, shownChain = target.patrol, RV.ChainLeft()
                arrow:SetText(RV.ArrowText(target, said))
            end
        end
    else
        aim = nil
        arrow:Hide()
        shownTitle, shownDone = nil, false
    end
    RV.ShowAim(px, py)
    local pts = pathPoints
    if sinceMinimap >= 0.1 then
        sinceMinimap = 0
        local count, changed = 0, false
        local plan = RV.ShownPlan()
        if plan and px and NS.db.markers.minimap then
            count = 2
            local state, shown = NS.Player.state, 0
            -- the dots follow the way around cliffs in the plan's zone, from the player on
            local zone = plan.area and plan.area[1] == pmap and plan.area[2] or nil
            local lx, ly = px, py
            for _, s in ipairs(plan.route) do
                if shown < MINIMAP_STOPS and not plan.skipped[s.key] and not RT.IsDone(s, state) then
                    shown = shown + 1
                    local bent
                    count, bent = AddWay(pts, count, pmap, zone, lx, ly, s.x, s.y)
                    changed = changed or bent or pts[count + 1] ~= s.x or pts[count + 2] ~= s.y
                    pts[count + 1], pts[count + 2], count = s.x, s.y, count + 2
                    lx, ly = s.x, s.y
                end
            end
        end
        if changed or count ~= pathCount then
            pathCount, drawnCount = count, nil
        end
    end
    local facing = GetPlayerFacing() or 0
    if pathCount >= 4 and px then
        if px ~= drawnX or py ~= drawnY or facing ~= drawnFacing or pathCount ~= drawnCount then
            drawnX, drawnY, drawnFacing, drawnCount = px, py, facing, pathCount
            pts[1], pts[2] = px, py
            minimapPath:Draw(px, py, facing, pts, pathCount)
        end
    elseif drawnCount ~= 0 then
        drawnCount = 0
        minimapPath:Clear()
    end
    -- the arrow's creature on patrol: the path it walks, where the minimap shows it
    local stop = target and not target.done and target.stop
    local patrol = stop and stop.patrols and stop.patrols[stop.patrolPath or 1]
    if patrol and px and NS.db.markers.minimap then
        if px ~= patrolX or py ~= patrolY or facing ~= patrolFacing or patrol ~= drawnPatrol then
            patrolX, patrolY, patrolFacing, drawnPatrol = px, py, facing, patrol
            patrolMinimap:Draw(px, py, facing, patrol, #patrol, true)
        end
    elseif drawnPatrol then
        drawnPatrol = nil
        patrolMinimap:Clear()
    end
end

------------------------------------------------------------------------ world map

-- The route's stops still to do on the zone map in RouteUtils' rings, as InstanceGPS draws a dungeon's bosses: the
-- next stop large and gold, later ones red and numbered. Stops this close together share one ring ("3+"). The
-- dotted line is bright from the player to the next stop and faint after.
local SHARED_PIXELS = 10
local mapStops

local function RingOnEnter(self)
    local tip = NS.MapPins.Tooltip()
    tip:SetOwner(self, "ANCHOR_RIGHT")
    for i = 1, self.count do
        local s = self.stops[i]
        tip:AddLine(self.orders[i] .. ". " .. s.label, 1, 1, 1)
        if s.place and s.place ~= (self.stops[i + 1] or {}).place then
            tip:AddLine(s.place, 0.8, 0.8, 0.8)
        end
    end
    if self.state == "stop" then
        tip:AddLine("Click: Go Here Next", unpack(NS.Style.colors.heading))
    end
    NS.MapPins.FillUnderMouse(tip, true)
    if self.state ~= "stop" then
        NS.MapPins.AddClickHintUnderMouse(tip)
    end
    tip:Show()
end
RV.RingOnEnter = RingOnEnter

-- Clicking a ring takes the arrow to its first stop next; a ring with no stop to go to (the next one) passes the
-- click to the marker under it
local function RingOnClick(self, button)
    local plan = RV.ShownPlan()
    if button == "LeftButton" and self.state == "stop" and plan then
        RT.GoNext(self.stops[1], plan)
    elseif button == "LeftButton" then
        NS.MapPins.ClickUnderMouse()
    elseif button == "RightButton" then
        WorldMapButton:GetScript("OnClick")(WorldMapButton, button)
    end
end
RV.RingOnClick = RingOnClick

-- The group already made this draw within SHARED_PIXELS of a map point
function RV.GroupAt(groups, sx, sy)
    for _, g in ipairs(groups) do
        local dx, dy = g.sx - sx, g.sy - sy
        if dx * dx + dy * dy <= SHARED_PIXELS * SHARED_PIXELS then
            return g
        end
    end
    return nil
end

local function Group(groups, s, order, state, sx, sy)
    local g = RV.GroupAt(groups, sx, sy)
    if not g then
        g = { sx = sx, sy = sy, state = state, stops = {}, orders = {} }
        groups[#groups + 1] = g
    end
    g.stops[#g.stops + 1], g.orders[#g.orders + 1] = s, order
    -- the next stop makes its ring the next one
    g.state = state == "next" and "next" or g.state
end

-- Draws the groups' rings: a shared ring shows its first number with a +
local function Rings(groups)
    for _, g in ipairs(groups) do
        local p = mapStops:Add(g.sx, g.sy, g.state, g.orders[1] .. (#g.stops > 1 and "+" or ""))
        p.stops, p.orders, p.count, p.sx, p.sy = g.stops, g.orders, #g.stops, g.sx, g.sy
    end
end

-- The dotted line and the rings, made the first time the map is drawn
local function MapParts()
    if not mapStops then
        mapPath = R.NewMapPath(WorldMapButton)
        patrolPath = R.NewMapPath(WorldMapButton, RV.PATROL_COLOR, 7)
        mapStops = R.NewMapStops(WorldMapButton, {
            onEnter = RingOnEnter,
            onLeave = NS.MapPins.HideTooltip,
            onClick = RingOnClick,
        })
        RV.mapStops = mapStops
    end
end

-- How a world point on continent `map` lands on the map shown (GetCurrentMapAreaID's `key`, `floor`), as a function
-- returning 0..1 map coordinates or nil off it; nil when that map can't show the continent. Any zone map on it (its
-- bounds, the shown floor's for a map drawn in floors such as Dalaran's), the continent's own map, or Azeroth's world
-- map with the continent placed on it as the markers are.
function RV.Projection(map, key, floor)
    local shown = NS.Spawns.MapArea(key, floor)
    local project
    if shown and shown[1] == map and NS.Spawns.Placeable(key, floor) then
        project = function(x, y) return NS.Spawns.ToZone(shown, x, y) end
    elseif NS.MapPins.IsWorldMap() then
        for k in pairs(NS.Data.world) do
            local continent = NS.Data.maps[k]
            if continent[1] == map then
                project = function(x, y)
                    local zx, zy = NS.Spawns.ToZone(continent, x, y)
                    if zx then
                        return NS.Spawns.ToWorldMap(k, zx, zy)
                    end
                    return nil
                end
            end
        end
    end
    return project
end

-- The plan's next stop as a map shows it: a teleport is cast where the player stands, so it's no place on the map,
-- and the stop after it leads
function RV.MapNextStop(plan, state)
    local nextStop = RT.NextOf(plan)
    if nextStop and nextStop.cast then
        nextStop = nil
        for _, s in ipairs(plan.route) do
            if not nextStop and not s.cast and not plan.skipped[s.key] and not RT.IsDone(s, state) then
                nextStop = s
            end
        end
    end
    return nextStop
end

function RV.DrawMap()
    MapParts()
    local key = GetCurrentMapAreaID()
    local floor = GetCurrentMapDungeonLevel()
    mapStops:Begin()
    local plan = RV.ShownPlan()
    -- every map that shows the plan's continent draws its stops there and the line through them, as the minimap
    -- does: the flight out of Tanaris on Tanaris's map though the quest is in Un'Goro, and the whole way on
    -- Kalimdor's map or Azeroth's
    local project = plan and plan.area and RV.Projection(plan.area[1], key, floor)
    if project then
        local state = NS.Player.state
        local w, h = WorldMapButton:GetWidth(), WorldMapButton:GetHeight()
        local nextStop = RV.MapNextStop(plan, state)
        -- the line runs from the player to the next stop, then on through the others in route order
        local pts, n = {}, 0
        local x, y
        if px and pmap == plan.area[1] then
            x, y = project(px, py)
        end
        if x then
            pts[1], pts[2], n = x, y, 2
        end
        -- each leg bends around the cliffs of the plan's zone (NS.Regions), as the arrow leads
        local zone, map = plan.area[2], plan.area[1]
        local nx, ny
        if nextStop then
            nx, ny = project(nextStop.x, nextStop.y)
        end
        if nx then
            if x then
                n = AddWay(pts, n, map, zone, px, py, nextStop.x, nextStop.y, project)
            end
            pts[n + 1], pts[n + 2], n = nx, ny, n + 2
        end
        local active = x and nx and n or 0
        local order = 0
        local groups = {}
        local lastStop = nx and nextStop or nil
        for _, s in ipairs(plan.route) do
            if not s.cast and not plan.skipped[s.key] and not RT.IsDone(s, state) then
                order = order + 1
                local zx, zy = project(s.x, s.y)
                if zx then
                    Group(groups, s, order, s == nextStop and "next" or "stop", zx * w, zy * h)
                    if s ~= nextStop then
                        if lastStop then
                            n = AddWay(pts, n, map, zone, lastStop.x, lastStop.y, s.x, s.y, project)
                        end
                        pts[n + 1], pts[n + 2], n = zx, zy, n + 2
                        lastStop = s
                    end
                end
            end
        end
        Rings(groups)
        mapPath:Draw(pts, n, active)
        -- the next stop's creature on patrol: its path, closed as it walks it
        patrolPath:Begin()
        for _, path in ipairs(nextStop and nextStop.patrols or NONE) do
            local way, m = {}, 0
            for k = 1, #path + 2, 2 do
                local i = (k - 1) % #path + 1
                local zx, zy = project(path[i], path[i + 1])
                if zx then
                    way[m + 1], way[m + 2], m = zx, zy, m + 2
                end
            end
            patrolPath:Add(way, m)
        end
        patrolPath:Finish()
    else
        mapPath:Clear()
        patrolPath:Clear()
    end
    mapStops:Finish()
end

------------------------------------------------------------------------ zone map

-- The Zone Map (Blizzard_BattlefieldMinimap, loaded on demand, Shift+M) shows the map the world map is set to,
-- stretched over its frame: the next stop's gold ring and the way there from the player, as the world map draws them.
-- Its layer is a child of the window, so it hides with it and its OnUpdate stops while the window is closed. The way
-- is worked out again every RV.ZONE_MAP_RATE seconds and drawn only when a point or the window's size changed. The
-- layer keeps full opacity when the window's map is faded, like the window's own player arrow.
RV.ZONE_MAP_RATE = 0.1
-- Pixels: the dots' size and spacing, and the ring's size
RV.ZONE_MAP_DOT, RV.ZONE_MAP_GAP, RV.ZONE_MAP_RING = 4, 6, 14
local zoneMap, zoneDots, zoneRing
local zonePts, zonePixels, zoneCount = {}, {}, 0
local zoneProject, zoneProjMap, zoneProjKey, zoneProjFloor
local zoneSince = math.huge
local drawnStop, drawnW, drawnH
local DOT_COLOR, RING_LOOK = { 1, 0.82, 0.1 }, R.STOP_LOOK.next

local function ZoneDot(x, y)
    local t = zoneDots:Get()
    t:SetSize(RV.ZONE_MAP_DOT, RV.ZONE_MAP_DOT)
    t:SetVertexColor(DOT_COLOR[1], DOT_COLOR[2], DOT_COLOR[3])
    t:SetPoint("CENTER", zoneMap, "TOPLEFT", x, -y)
end

-- Places the dots and the ring from zonePts (0..1 map points: the player, the walk's bends, the stop last) on a
-- w x h window
function RV.DrawZoneMap(w, h)
    zoneDots:Begin()
    if zoneCount >= 2 then
        for i = 1, zoneCount, 2 do
            zonePixels[i], zonePixels[i + 1] = zonePts[i] * w, zonePts[i + 1] * h
        end
        R.Sample(zonePixels, zoneCount, RV.ZONE_MAP_GAP, math.huge, ZoneDot)
        zoneRing:ClearAllPoints()
        zoneRing:SetPoint("CENTER", zoneMap, "TOPLEFT", zonePixels[zoneCount - 1], -zonePixels[zoneCount])
        zoneRing.stop = drawnStop
        zoneRing:Show()
    else
        zoneRing.stop = nil
        zoneRing:Hide()
    end
    zoneDots:Finish()
end

-- The shown plan's next stop and the way to it on the map the window shows; nothing when the plan's continent isn't
-- on it, or the stop is off it (another zone's map). Makes no garbage while the player walks.
function RV.ZoneMapUpdate()
    local plan = NS.db.routeView.zoneMap and RV.ShownPlan() or nil
    local map = plan and plan.area and plan.area[1] or nil
    local key, floor = GetCurrentMapAreaID(), GetCurrentMapDungeonLevel()
    if map ~= zoneProjMap or key ~= zoneProjKey or floor ~= zoneProjFloor then
        zoneProjMap, zoneProjKey, zoneProjFloor = map, key, floor
        zoneProject = map and RV.Projection(map, key, floor) or nil
    end
    local stop = zoneProject and RV.MapNextStop(plan, NS.Player.state) or nil
    local sx, sy
    if stop then
        sx, sy = zoneProject(stop.x, stop.y)
    end
    local n, changed = 0, false
    if sx then
        local x, y
        if px and pmap == map then
            x, y = zoneProject(px, py)
        end
        if x then
            changed = zonePts[1] ~= x or zonePts[2] ~= y
            zonePts[1], zonePts[2] = x, y
            local bent
            n, bent = AddWay(zonePts, 2, map, plan.area[2], px, py, stop.x, stop.y, zoneProject)
            changed = changed or bent
        end
        changed = changed or zonePts[n + 1] ~= sx or zonePts[n + 2] ~= sy
        zonePts[n + 1], zonePts[n + 2], n = sx, sy, n + 2
    end
    local w, h = zoneMap:GetWidth(), zoneMap:GetHeight()
    if changed or n ~= zoneCount or stop ~= drawnStop or w ~= drawnW or h ~= drawnH then
        zoneCount, drawnStop, drawnW, drawnH = n, stop, w, h
        RV.DrawZoneMap(w, h)
    end
end

function RV.ZoneMapTick(_, elapsed)
    zoneSince = zoneSince + elapsed
    if zoneSince >= RV.ZONE_MAP_RATE then
        zoneSince = 0
        RV.ZoneMapUpdate()
    end
end

local function ZoneRingOnEnter(self)
    local s = self.stop
    if s then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(s.label, 1, 1, 1)
        if s.place then
            GameTooltip:AddLine(s.place, 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
    end
end

-- Lays QuestGPS's layer over the Zone Map once its addon has loaded
function RV.HookZoneMap()
    if BattlefieldMinimap and not zoneMap then
        zoneMap = CreateFrame("Frame", nil, BattlefieldMinimap)
        zoneMap:SetAllPoints(BattlefieldMinimap)
        zoneDots = R.Pool(zoneMap, R.MEDIA .. "Dot", "ARTWORK")
        zoneRing = CreateFrame("Button", nil, zoneMap)
        zoneRing:SetSize(RV.ZONE_MAP_RING, RV.ZONE_MAP_RING)
        zoneRing.ring = zoneRing:CreateTexture(nil, "OVERLAY")
        zoneRing.ring:SetAllPoints()
        zoneRing.ring:SetTexture(R.MEDIA .. "Ring")
        zoneRing.ring:SetVertexColor(RING_LOOK[2], RING_LOOK[3], RING_LOOK[4])
        zoneRing:SetScript("OnEnter", ZoneRingOnEnter)
        zoneRing:SetScript("OnLeave", function() GameTooltip:Hide() end)
        zoneRing:Hide()
        -- opening the window draws at once
        zoneMap:SetScript("OnShow", function() zoneSince = math.huge end)
        zoneMap:SetScript("OnUpdate", NS.Timed(RV.ZoneMapTick))
        RV.zoneMap, RV.zoneDots, RV.zoneRing = zoneMap, zoneDots, zoneRing
    end
end

NS.On("ADDON_LOADED", function(name)
    if name == "Blizzard_BattlefieldMinimap" then
        RV.HookZoneMap()
    end
end)

------------------------------------------------------------------------ setup

NS.On("QGPS_DB_READY", function()
    NS.db.routeView = NS.db.routeView or {}
    for k, v in pairs(RV.defaults) do
        if NS.db.routeView[k] == nil then
            NS.db.routeView[k] = v
        end
    end
end)

-- The arrow's right-click menu: skip the stop (a focused quest's as a route's), skip its quest and the follow-ups
-- for good (RT.SkipQuest), or stop pointing
local arrowMenu
RV.SKIP_NOW_TIP = "Skips this stop and the quests waiting on it until the route restarts."
function RV.MenuOptions(shown)
    local plan = RV.ShownPlan()
    local stop = shown and not shown.done and shown.stop or nil
    local qid = stop and (stop.qid or (plan and plan.quest)) or NS.Tracker.focus
    local options = {}
    -- skipping a loot-start stop at a spawn that's up moves it to the next spawn (RT.TakeSpawn)
    local another = stop and stop.lootObjects and not stop.backAt and not stop.inside
    local tip = another and ("Counts this %s as taken until it's back and leads to the next one."):format(
        stop.place or "spot") or RV.SKIP_NOW_TIP
    if stop then
        options[#options + 1] = { text = "Skip for Now", tooltip = tip, action = function()
            RT.Skip(NS.Tracker.focus and plan or RV.Tail())
        end }
    end
    if qid then
        options[#options + 1] = { text = "Skip for Good",
            tooltip = "Leaves this quest and its follow-ups out of routes. Zone Quests' Skipped list brings it back.",
            action = function() RT.SkipQuest(qid) end }
    end
    if NS.Tracker.focus or not RT.active then
        options[#options + 1] = { text = "Stop Pointing Here", action = function() NS.Tracker.SetFocus(nil) end }
    else
        options[#options + 1] = { text = "Stop Route", action = RT.Stop }
    end
    return options
end

NS.On("PLAYER_LOGIN", function()
    arrow = R.NewArrow({
        name = "QuestGPSArrow",
        position = NS.db.routeView.position,
        locked = function() return NS.db.tracker.locked end,
        onMoved = function(pos) NS.db.routeView.position = pos end,
        onClick = function()
            local stop = target and target.stop
            if stop and stop.cast then
                RT.CommitTrip(RV.ShownPlan())
                stop.cast()
                RT.Soon(15, true)
            elseif stop and NS.Travel.CanQueue(stop.wing) then
                RT.CommitTrip(RV.ShownPlan())
                NS.Travel.Queue(stop.wing)
            end
        end,
        onMenu = function(self)
            arrowMenu = arrowMenu or NS.Style.ContextMenu()
            local side = (self:GetCenter() or 0) * self:GetEffectiveScale() > UIParent:GetWidth()
                * UIParent:GetEffectiveScale() / 2 and "LEFT" or "RIGHT"
            arrowMenu:Open(self, RV.MenuOptions(target), side)
        end,
        onTooltip = function(tip)
            local hint = NS.Style.colors.heading
            tip:AddLine(NS.Window.Title())
            if target and target.stop and target.stop.cast then
                tip:AddLine("Click: Cast It", unpack(hint))
            elseif target and target.stop and NS.Travel.CanQueue(target.stop.wing) then
                tip:AddLine("Click: Queue for " .. target.stop.wing[2], unpack(hint))
            end
            tip:AddLine("Right-Click: Skip or Stop", unpack(hint))
            if not NS.db.tracker.locked then
                tip:AddLine("Drag: Move", unpack(hint))
            end
        end,
    })
    shortcutButton = CreateFrame("Button", "QuestGPSArrowShortcut", arrow)
    shortcutButton:SetSize(30, 30)
    shortcutButton:SetPoint("LEFT", arrow, "RIGHT", 6, 0)
    shortcutButton.icon = shortcutButton:CreateTexture(nil, "ARTWORK")
    shortcutButton.icon:SetAllPoints()
    shortcutButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    shortcutButton:Hide()
    shortcutButton:SetScript("OnClick", function()
        if shownShortcut then
            RT.CommitTrip(RV.ShownPlan())
            shownShortcut.cast()
            RT.Soon(15, true)
        end
    end)
    shortcutButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(shownShortcut and shownShortcut.label or "")
        GameTooltip:AddLine("Click: Cast It", unpack(NS.Style.colors.heading))
        GameTooltip:Show()
    end)
    shortcutButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    RV.shortcutButton = shortcutButton
    minimapPath = R.NewMinimapPath()
    patrolMinimap = R.NewMinimapPath(RV.PATROL_COLOR)
    RV.patrolMinimap = patrolMinimap
    MapParts()
    -- the Zone Map's addon loads on demand, and may have loaded already
    RV.HookZoneMap()
    RV.arrow = arrow
    local driver = CreateFrame("Frame")
    driver:SetScript("OnUpdate", NS.Timed(Tick))
    RV.Tick = Tick
end)

-- Puts the arrow back at its default place, bottom center
function RV.ResetArrow()
    NS.db.routeView.position = nil
    if arrow then
        arrow:ClearAllPoints()
        arrow:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 310)
    end
end

NS.On("QGPS_ROUTE_CHANGED", function()
    sincePosition, travelStale = 1, true
    if WorldMapFrame:IsShown() and mapPath then
        RV.DrawMap()
    end
end)
NS.On("QGPS_FOCUS_CHANGED", function()
    sincePosition, travelStale = 1, true
end)
-- Zoning into an instance hands the arrow to InstanceGPS's at once, not on the next 0.2 s tick
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
    NS.On(event, function()
        sincePosition, travelStale = 1, true
    end)
end
-- Dying or coming back changes where a turn-in only the dead see leads (RT.DeadUseStop)
for _, event in ipairs({ "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do
    NS.On(event, function()
        NS.Objectives.StepsChanged(true)
    end)
end
for _, event in ipairs({ "QGPS_STATE_CHANGED", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }) do
    NS.On(event, RV.TravelChanged)
end
NS.On("WORLD_MAP_UPDATE", function()
    if WorldMapFrame:IsShown() and mapPath then
        RV.DrawMap()
    end
end)
