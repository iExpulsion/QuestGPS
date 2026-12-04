local _, NS = ...

-- Plans (NS.Router): a zone's stops in order, the way there (a flight, a warp, a pass), and planning again as the
-- player moves and the log changes

local STATUS = NS.STATUS
local NONE = {}

local RT = NS.Router

-- Flights taken: each flight stop's key and when it was taken, from the flight map's click (TakeTaxiNode, hooked
-- in Travel.lua) or seeing the player on a taxi. Instant flights (a server's) land at once, so the player
-- may never be seen on one; and with the world map open on another map the position stays where the flight left
-- from. A flight taken counts as done, and isn't offered again, for RT.FLOWN_FOR seconds, or until the player is
-- seen RT.FLOWN_LEFT yards from where it left (RT.ForgetLeftFlights): back there after that (Orgrimmar to Valormok
-- for one delivery, back for the next), the same flight is the way again.
RT.FLOWN_FOR, RT.FLOWN_LEFT = 300, 500
local flown, flownMap, flownX, flownY = {}, {}, {}, {}

local function Flown(key)
    local at = flown[key]
    return at ~= nil and GetTime() - at < RT.FLOWN_FOR
end

local function MarkFlown(plan)
    for _, s in ipairs(plan and plan.route or NONE) do
        if s.kind == "travel" and s.toNode and not Flown(s.key) then
            flown[s.key], flownMap[s.key], flownX[s.key], flownY[s.key] = GetTime(), s.landMap, s.x, s.y
        end
    end
end

function RT.ForgetLeftFlights(map, x, y)
    for key in pairs(flown) do
        if map ~= flownMap[key] or NS.Route.Distance(x, y, flownX[key], flownY[key]) > RT.FLOWN_LEFT then
            flown[key], flownMap[key], flownX[key], flownY[key] = nil, nil, nil, nil
        end
    end
end

-- The player took a flight: the flights planned (the route's and the focused quest's) are done, and the way on is
-- planned again from where it lands
function RT.TookFlight()
    MarkFlown(RT.active and RT or nil)
    MarkFlown(NS.RouteView.FocusedPlan())
    RT.CommitTrip(RT.active and RT or nil)
    RT.CommitTrip(NS.RouteView.FocusedPlan())
    NS.RouteView.TravelChanged()
    RT.Soon(nil, true)
end

-- For tests: forget the flights taken
function RT.ForgetFlights()
    flown, flownMap, flownX, flownY = {}, {}, {}, {}
end

-- Whether the character has done a stop
function RT.IsDone(stop, state)
    local status = state.log[stop.qid]
    local done
    if stop.kind == "key" then
        done = NS.Player.Held(stop.item) >= (stop.count or 1) or state.rewarded[stop.qid] == true
    elseif stop.kind == "use" then
        done = UnitIsDeadOrGhost("player") == 1 or state.log[stop.qid] == nil
    elseif stop.kind == "travel" and IsInInstance() then
        -- no plan is made inside an instance, so the way there (a dungeon's queue) would stay the next stop
        done = true
    elseif stop.kind == "travel" and stop.toZone then
        local _, _, _, key = NS.Position.Player()
        local area = key and NS.Spawns.MapArea(key)
        done = area ~= nil and area[2] == stop.toZone
    elseif stop.kind == "travel" and stop.toMap then
        -- a ship or portal: done once on the other side
        local x, y, map = NS.Position.Player()
        done = map == stop.toMap and (map ~= stop.fromMap or NS.Route.Distance(x, y, stop.toX, stop.toY) < 300)
    elseif stop.kind == "travel" then
        done = UnitOnTaxi("player") == 1 or Flown(stop.key)
    elseif stop.kind == "pickup" then
        done = status ~= nil or (not stop.again and state.rewarded[stop.qid] == true)
    elseif stop.kind == "turnin" then
        done = status == nil and not stop.again and state.rewarded[stop.qid] == true
    else
        done = status == STATUS.COMPLETE or (status == nil and not stop.again and state.rewarded[stop.qid] == true)
        local i = stop.target
        local targets = NS.Objectives.Targets(stop.qid)
        if not done and status == STATUS.INCOMPLETE then
            local line = i and targets[i] and NS.Objectives.Line(state, stop.qid, targets, i)
            done = line and line.done or false
        elseif not done and i and targets[i] then
            done = RT.Held(state, stop.qid, targets[i], stop.need)
        end
    end
    return done
end

-- RT.Order's legs between the stops (index 0 the start): the way around cliffs where the zone has regions
-- (NS.Regions), else nil for the straight line
local function RegionLegs(list, px, py, map, zone)
    local RG = NS.Regions
    local grid, start = RG.At(map, px, py, zone)
    local at, found = {}, start ~= nil
    for i, s in ipairs(list) do
        local g, r = RG.At(map, s.x, s.y, zone)
        at[i] = g == grid and r or nil
        found = found or at[i] ~= nil
    end
    -- one search from each stop, to every connection, prices all its legs (asked for one stop's legs after another)
    local from, row
    return found and grid and function(a, b)
        local ra, ax, ay = a == 0 and start or at[a], a == 0 and px or list[a].x, a == 0 and py or list[a].y
        local rb, s = at[b], list[b]
        local yards
        if ra and rb then
            row = from == a and row or RG.LegsFrom(grid, ra, ax, ay)
            from = a
            yards = RG.Reach(grid, row, ra, ax, ay, rb, s.x, s.y)
        end
        return yards
    end or nil
end

-- A pickup or turn-in the route passes close by is done as it passes, not on a later visit: a tour coming back to
-- where it started finds a camp's turn-ins the same length now or at its end, and left to the end they wait for no
-- reason. One moves up when doing it there costs at most RT.PASS_BY yards more, and nothing it waits for is after.
RT.PASS_BY = 30
local function PassBy(out, px, py)
    local D = NS.Route.Distance
    local inRoute, placed = {}, {}
    for _, s in ipairs(out) do
        inRoute[s.key] = true
    end
    for k = 1, #out do
        local cx, cy = k > 1 and out[k - 1].x or px, k > 1 and out[k - 1].y or py
        local nx, ny = out[k].x, out[k].y
        local best, bestCost
        for j = k + 1, #out do
            local s, prev, nxt = out[j], out[j - 1], out[j + 1]
            local ready = s.kind == "turnin" or s.kind == "pickup"
            for _, a in ipairs(ready and s.after or NONE) do
                ready = ready and (placed[a] or not inRoute[a])
            end
            if ready then
                local saving = D(prev.x, prev.y, s.x, s.y)
                    + (nxt and D(s.x, s.y, nxt.x, nxt.y) - D(prev.x, prev.y, nxt.x, nxt.y) or 0)
                local cost = D(cx, cy, s.x, s.y) + D(s.x, s.y, nx, ny) - D(cx, cy, nx, ny) - saving
                if cost <= RT.PASS_BY and (not bestCost or cost < bestCost) then
                    best, bestCost = j, cost
                end
            end
        end
        if best then
            table.insert(out, k, table.remove(out, best))
        end
        placed[out[k].key] = true
    end
    return out
end

-- The pickups and turn-ins around the start, nearest first, before the route sets off: a camp it comes back to later
-- costs little more then, so PassBy left Taskmaster Scrange, 28 yards off, for the way back to Thorium Point. Those
-- within RT.AT_HAND yards' walk of (px, py), and waiting on nothing but each other.
RT.AT_HAND = 60
local function AtHandFirst(out, px, py, map, zone)
    local walk = map and zone and NS.Passes.Applies(map)
    local inRoute, placed, near = {}, {}, {}
    for _, s in ipairs(out) do
        inRoute[s.key] = true
        local ready = (s.kind == "turnin" or s.kind == "pickup")
            and NS.Route.Distance(px, py, s.x, s.y) <= RT.AT_HAND
        near[s.key] = ready and (not walk or NS.Regions.Yards(map, px, py, s.x, s.y, zone) <= RT.AT_HAND) or nil
    end
    local k, cx, cy = 1, px, py
    while k <= #out do
        local best, bestD
        for j = k, #out do
            local s = out[j]
            local ready = near[s.key]
            for _, a in ipairs(ready and s.after or NONE) do
                ready = ready and (placed[a] or not inRoute[a])
            end
            local d = ready and NS.Route.Distance(cx, cy, s.x, s.y)
            if d and (not bestD or d < bestD) then
                best, bestD = j, d
            end
        end
        if not best then
            break
        end
        local s = table.remove(out, best)
        table.insert(out, k, s)
        placed[s.key] = true
        k, cx, cy = k + 1, s.x, s.y
    end
    return out
end

-- Orders the stops from (px, py); stops whose `after` names a stop that isn't there are free of that rule. With
-- the continent `map` and AreaTable `zone`, legs go around the zone's cliffs (NS.Regions).
function RT.Order(stops, px, py, map, zone)
    local index = {}
    for i, s in ipairs(stops) do index[s.key] = i end
    local list = {}
    for i, s in ipairs(stops) do
        local after = {}
        for _, k in ipairs(s.after or {}) do
            if index[k] then after[#after + 1] = index[k] end
        end
        list[i] = { x = s.x, y = s.y, stay = s.stay, after = after }
    end
    local out = {}
    local legs = map and zone and NS.Passes.Applies(map) and RegionLegs(list, px, py, map, zone) or nil
    for _, i in ipairs(NS.Route.Order(list, px, py, #list > 50 and 2 or 4, legs)) do
        out[#out + 1] = stops[i]
    end
    return AtHandFirst(PassBy(out, px, py), px, py, map, zone)
end

------------------------------------------------------------------------ the active route

RT.active = false
RT.route = {}
RT.skipped = {}

-- The stops a plan leaves out: those skipped and not done, every stop waiting on one (a turn-in after its skipped
-- objective, a follow-up's pickup after a skipped turn-in), and every stop of a quest whose pickup is left out. A
-- skipped stop done after all (the objective finished on the way) brings back what waited on it. Reused tables, so
-- read the result before the next call.
local leftOut, notTaken = {}, {}
local function Clear(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function LeftOut(stops, state, skipped)
    Clear(leftOut)
    Clear(notTaken)
    local grew = false
    for _, s in ipairs(stops) do
        if skipped[s.key] and not RT.IsDone(s, state) then
            leftOut[s.key], grew = true, true
            notTaken[s.qid or 0] = s.kind == "pickup" or nil
        end
    end
    while grew do
        grew = false
        for _, s in ipairs(stops) do
            local out = leftOut[s.key] or (s.qid ~= nil and notTaken[s.qid]) or false
            for _, a in ipairs(not out and s.after or NONE) do
                out = out or leftOut[a] or false
            end
            if out and not leftOut[s.key] then
                leftOut[s.key], grew = true, true
                if s.kind == "pickup" and s.qid then
                    notTaken[s.qid] = true
                end
            end
        end
    end
    return leftOut
end

local function KeySet(stops, state, skipped)
    local keys = {}
    local out = LeftOut(stops, state, skipped)
    for _, s in ipairs(stops) do
        if not out[s.key] and not RT.IsDone(s, state) then
            keys[#keys + 1] = s.key
        end
    end
    table.sort(keys)
    return table.concat(keys, ",")
end

-- A trip once started (a warp cast from the arrow, a flight taken) goes on to the stop it was for: planned again
-- from where it lands, a nearer stop or another way there would win (a warp to Orgrimmar for the flight to Camp
-- Mojache, then from Orgrimmar a stop in Dire Maul and its dungeon queue). Held RT.TRIP_FOR seconds, or until that
-- stop is done (RT.CommitTrip).
RT.TRIP_FOR = 300
local function TripKey(plan)
    return plan.tripKey and GetTime() - plan.tripAt < RT.TRIP_FOR and plan.tripKey or nil
end

-- The trip's stop put first in a newly ordered route, when nothing it waits for is still ahead of it
local function KeepTrip(plan, route)
    local key = TripKey(plan)
    local at
    for i, s in ipairs(key and route or NONE) do
        if s.key == key then
            at = i
            break
        end
    end
    local trip = at and route[at]
    local free = at ~= nil and at > 1
    if free then
        local ahead = {}
        for _, s in ipairs(route) do
            ahead[s.key] = true
        end
        for _, k in ipairs(trip.after or NONE) do
            free = free and not ahead[k]
        end
    end
    if free then
        table.remove(route, at)
        table.insert(route, 1, trip)
    end
    if not at then
        plan.tripKey = nil
    end
    return route
end

-- The way to (tx, ty on continent tmap) when riding isn't quickest: a "travel" stop, with where it lands (landX,
-- landY, landMap). A flight's stop is at the flight master and done once in the air; a teleport's is cast where
-- the player stands, by clicking the arrow (stop.cast). Nil in flight. `across`: the target is in another zone,
-- the one with map key `zoneKey`; the player is in the one with `playerKey`. Riding there goes through the passes
-- between zones (NS.Passes): when riding is quickest, the first pass on the way is the stop ("To Winterspring",
-- "Through Timbermaw Hold"), done once the player is in the zone past it; inside one zone it goes around the zone's
-- cliffs (NS.Regions). `owner`: the plan it's for (RT.NewPlan),
-- the route by default.
-- With `log` (a table), how each way was weighed goes into it (TR.Plan's opts.log), for /qgps debug travel.
-- `first`: the stop it leads to, when known: to an instance's door, the wing it's for (Blackrock Depths' two share a
-- door, and a queue for the other wing starts far from it); a quest's plan goes by its quest.
function RT.TravelStop(state, map, x, y, tmap, tx, ty, across, zoneKey, playerKey, owner, log, first)
    owner = owner or RT
    local TR = NS.Travel
    local wing = first and first.wing
        or (owner.quest and NS.Spawns.WingAt(tmap, tx, ty) and TR.QuestWing(state, owner.quest)) or nil
    wing = wing and wing[5] == tmap and math.abs(wing[6] - tx) < 1 and math.abs(wing[7] - ty) < 1 and wing or nil
    local area = zoneKey and NS.Spawns.MapArea(zoneKey)
    local zone = area and area[2] or nil
    local here = playerKey and NS.Spawns.MapArea(playerKey)
    local pzone = here and here[2] or nil
    -- already standing in the target's zone, whatever map key the zone came by, or the target stands on the
    -- ground of the player's zone and not the target zone's, though the target zone's map shows it (Helcular's
    -- Revenge's Flame of Uzel, on the Hillsbrad map, up in Alterac Mountains): walked to inside it, not back through
    -- a pass. Ground of the target zone under the player's (Overmaster Pyron, under Searing Gorge) is still across.
    local onOwn = across and zone and pzone and map == tmap and NS.Regions.GridAt(map, tx, ty, zone) == nil
        and NS.Regions.GridAt(map, tx, ty, pzone) ~= nil
    across = across and not (zone and pzone == zone) and not onOwn
    local flying = UnitOnTaxi("player") == 1
    if flying then
        MarkFlown(owner)
    end
    -- every way weighed is reckoned the same way, over the regions, the player's own ride included (NS.Regions.Coarse)
    NS.Regions.Coarse(true)
    local yards, pass, blocked
    if not flying and map == tmap and NS.Passes.Applies(map) then
        if across then
            yards, pass, blocked = NS.Passes.Way(map, x, y, pzone, tx, ty, zone)
            -- no riding out from where the player stands: only a flight or a warp leaves
            yards = blocked and math.huge or yards
        else
            yards = NS.Regions.Yards(map, x, y, tx, ty, pzone)
        end
    end
    -- a follower out with the character (a summoned saber) is left behind by a warp or a flight: on foot
    local plan = not flying and not NS.Objectives.Escorting(state) and TR.Plan(map, x, y, tmap, tx, ty, {
        flights = NS.db.route.flights, side = TR.Side(), speed = TR.RideSpeed(state.level or 1),
        known = NS.charDB.taxi, across = across, zone = zone, fromZone = pzone, rideYards = yards, log = log,
        wing = wing }) or nil
    NS.Regions.Coarse(false)
    if log then
        table.insert(log, 1, ("From %.0f, %.0f (map %s, zone %s) to %.0f, %.0f (map %s, zone %s), %s"):format(x, y,
            tostring(map), tostring(pzone), tx, ty, tostring(tmap), tostring(zone),
            across and "into another zone" or "inside the zone"))
    end
    local stop
    local crossing = plan and plan.kind == "crossing" and NS.Data.crossings[plan.crossing]
    -- a ship or portal far off is flown toward first; the crossing is planned again from the landing
    if crossing and plan.reach then
        plan = plan.reach
    elseif crossing then
        local land = plan.land
        stop = { key = "cross" .. plan.crossing, kind = "travel", qid = owner.quest, x = crossing[TR.C_X],
            y = crossing[TR.C_Y], radius = 20, label = TR.CrossingLabel(crossing), place = crossing[TR.C_FROM],
            fromMap = map, toMap = crossing[TR.C_TO_MAP], toX = crossing[TR.C_TO_X], toY = crossing[TR.C_TO_Y],
            landX = land[TR.C_TO_X], landY = land[TR.C_TO_Y], landMap = land[TR.C_TO_MAP] }
        plan = nil
    end
    if plan and plan.kind == "flight" then
        local from, to = NS.Data.taxiNodes[plan.from], NS.Data.taxiNodes[plan.to]
        stop = { key = "fly" .. plan.from .. "-" .. plan.to, kind = "travel", qid = owner.quest, x = from[2],
            y = from[3], radius = 8, label = "Fly to " .. TR.ShortName(plan.to), place = TR.ShortName(plan.from),
            landX = to[2], landY = to[3], landMap = map, toNode = plan.to }
        -- a flight just taken: planned again from a position still where it left from, it isn't the way on
        stop = not Flown(stop.key) and stop or nil
    elseif plan then
        local t = plan.teleport
        stop = { key = t.key, kind = "travel", qid = owner.quest, x = x, y = y, radius = math.huge, label = t.label,
            hint = t.hint, cast = t.cast, landX = t.x, landY = t.y, landMap = t.map }
    elseif pass then
        local p = NS.Data.passes[map][pass]
        local label, place, toZone = NS.Passes.Label(map, pass, pzone)
        stop = { key = "pass" .. map .. ":" .. pass, kind = "travel", qid = owner.quest, x = p[3], y = p[4],
            radius = 30, label = label, place = place, note = place, toZone = toZone, landX = p[3], landY = p[4],
            landMap = map }
    end
    return stop and not owner.skipped[stop.key] and stop or nil
end

local FirstStop

-- For /qgps debug travel: how the way to the shown plan's next stop is weighed from where the player is now, as
-- lines to print
function RT.DebugTravel()
    local plan = NS.RouteView.ShownPlan()
    local state = NS.Player.state
    local x, y, map, playerKey = NS.Position.Player()
    local first = plan and x and FirstStop(plan, state)
    local lines = {}
    if first then
        local mapKey = plan.mapKey or playerKey
        local tmap = plan.area and plan.area[1] or map
        local travel = RT.TravelStop(state, map, x, y, tmap, first.x, first.y, mapKey ~= playerKey, mapKey, playerKey,
            plan, lines, first)
        table.insert(lines, 1, ("Next stop: %s; the plan's zone key %s, yours %s; it leads with %s"):format(
            first.label or first.key, tostring(mapKey), tostring(playerKey), tostring(plan.leadKey)))
        lines[#lines + 1] = "The way now: " .. (travel and travel.label or "riding")
    else
        lines[1] = "No route or focused quest with a stop ahead, or no position to plan from."
    end
    lines[#lines + 1] = ("Quest log updates this session: %d, %d of them changed the log"):format(
        NS.Player.logUpdates, NS.Player.logChanges)
    return lines
end

-- A plan of its own for one quest, zone after zone to its turn-in: the focused quest's (RouteView). The zone route
-- is a plan too, RT itself, with no quest: { quest, zoneKey, skipped, route, keys, mapKey, area, picked }. A route's
-- tail through another zone is one with no quest, its zoneKey and `quests` (a set): those quests' stops there.
function RT.NewPlan(qid)
    return { quest = qid, skipped = {}, route = {} }
end

-- The first stop of a planned route still to do, past its travel
FirstStop = function(plan, state)
    for _, s in ipairs(plan.route or NONE) do
        if s.kind ~= "travel" and not plan.skipped[s.key] and not RT.IsDone(s, state) then
            return s
        end
    end
    return nil
end

-- The player set off on the plan's trip: its first stop stays first until reached (KeepTrip)
function RT.CommitTrip(plan)
    local first = plan and FirstStop(plan, NS.Player.state)
    if first then
        plan.tripKey, plan.tripAt = first.key, GetTime()
    end
end

-- The stops still to do in the plan's own order, when every one of them was in it already: stops done, skipped or
-- gone leave the rest as they were. A stop that wasn't there, one freed by a stop it waited on done ahead of its turn
-- (a turn-in placed after objectives that finished early, along the way), another zone or Plan Again orders anew.
local function KeptOrder(plan, todo)
    local at, left = {}, {}
    for i, s in ipairs(plan.route or NONE) do
        at[s.key] = i
    end
    local first = math.huge
    for _, s in ipairs(todo) do
        left[s.key] = true
        first = math.min(first, at[s.key] or math.huge)
    end
    local kept = #todo > 0
    for _, s in ipairs(todo) do
        kept = kept and at[s.key] ~= nil
        for _, k in ipairs(s.after or NONE) do
            kept = kept and not (at[k] and at[k] > first and not left[k])
        end
    end
    if kept then
        table.sort(todo, function(a, b) return at[a.key] < at[b.key] end)
    end
    return kept and todo or nil
end
RT.internal.KeptOrder = KeptOrder

-- Each objective stop's camp picked again from (x, y) on `map`, as the player moves (RT.Camp weighs the walk), from
-- the points it was built with; not while the plan leads with travel, whose camps are picked from where it lands.
-- Returns whether one moved.
function RT.Recamp(plan, x, y, map)
    local area = plan.area
    local here = x and area and area[1] == map and not plan.leadKey
    local changed = false
    for _, s in ipairs(here and plan.route or NONE) do
        if s.kind == "objective" and s.campNeed and s.points and #s.points > 0 then
            local cx, cy = RT.Camp(s.points, x, y, map, area[2], s.campNeed)
            if cx ~= s.x or cy ~= s.y then
                s.x, s.y, changed = cx, cy, true
            end
        end
    end
    return changed
end

-- Plans `plan` again when the set of stops still to do changed (one finished, one appeared, one skipped, a flight
-- worth taking or no longer); otherwise the order stays as it is so the arrow doesn't flip while the player walks.
-- Planned again, the stops left keep their order (KeptOrder) unless one is new, the zone changed or `plan.reorder`
-- (Plan Again) asks for a new one.
-- Returns whether it did. Plans from the player's position, or from (x, y) on `map` in zone `playerKey` when given.
function RT.Replan(plan, force, x, y, map, playerKey)
    local changed = false
    if not x then
        x, y, map, playerKey = NS.Position.Player()
    end
    local state = NS.Player.state
    -- a quest's route follows it: the zone it leads to now, so it moves on once a zone's part is done
    local mapKey, tx, ty, tmap
    if plan.quest then
        mapKey, _, tx, ty, tmap = RT.QuestZone(state, plan.quest, map, x, y)
    end
    mapKey = mapKey or plan.zoneKey or playerKey
    local area = mapKey and NS.Spawns.MapArea(mapKey)
    local travel = x and tx and RT.TravelStop(state, map, x, y, tmap, tx, ty, mapKey ~= playerKey, mapKey,
        playerKey, plan)
    -- the stops are ordered from where the trip lands
    local ox, oy, omap = x, y, map
    if travel then
        ox, oy, omap = travel.landX, travel.landY, travel.landMap
    elseif ox and area and area[1] ~= omap then
        -- a zone on another continent with no way there known: ordered from where the quest goes next, or a zone
        -- route's middle; the arrow says to travel there (RV.Target)
        local far = tx and tmap == area[1]
        ox = far and tx or (area[6] + area[7]) / 2
        oy = far and ty or (area[4] + area[5]) / 2
        omap = area[1]
    end
    local tmap = area and area[1] or map
    if ox and area and area[1] == omap then
        local stops = RT.Build(state, area, mapKey, ox, oy, NS.db.route, plan.quest, plan.chain, plan.quests)
        local base = KeySet(stops, state, plan.skipped)
        -- a zone route's way to its first stop is checked again from where the player is now, so a flight planned
        -- from where the route started doesn't stay once the player has gone another way
        local first = not plan.quest and FirstStop(plan, state)
        travel = travel or (first and RT.TravelStop(state, map, x, y, tmap, first.x, first.y, mapKey ~= playerKey,
            mapKey, playerKey, plan, nil, first))
        local keys = base .. (travel and ("," .. travel.key) or "")
        if force or plan.reorder or keys ~= plan.keys or mapKey ~= plan.mapKey then
            -- in the trip's zone the trip is over: the stops beside where it landed may go first
            local here = playerKey and NS.Spawns.MapArea(playerKey)
            plan.tripKey = not (here and here[2] == area[2]) and plan.tripKey or nil
            local todo = {}
            local out = LeftOut(stops, state, plan.skipped)
            for _, s in ipairs(stops) do
                if not out[s.key] and not RT.IsDone(s, state) then
                    todo[#todo + 1] = s
                end
            end
            local route = not plan.reorder and mapKey == plan.mapKey and KeptOrder(plan, todo)
                or KeepTrip(plan, RT.Order(todo, ox, oy, omap, area[2]))
            plan.reorder = nil
            -- a zone route travels to its first stop when that's quicker (a warp landing across the zone)
            if not plan.quest then
                travel = route[1] and RT.TravelStop(state, map, x, y, tmap, route[1].x, route[1].y,
                    mapKey ~= playerKey, mapKey, playerKey, plan, nil, route[1])
            end
            -- no stop placed where the trip goes (the quest's next point is one the route leaves out): no trip
            travel = route[1] and travel or nil
            if travel then
                -- one straight into an instance says what for ("Inside: Turn In The Spectral Chalice")
                local door = route[1].inside and travel.landMap == tmap and travel.landX == route[1].x
                    and travel.landY == route[1].y
                travel.note = door and route[1].note or travel.note
                table.insert(route, 1, travel)
            end
            plan.route, plan.mapKey, plan.area = route, mapKey, area
            plan.keys = base .. (travel and ("," .. travel.key) or "")
            plan.leadKey = travel and travel.key or nil
            changed = true
        else
            -- the same stops in the same order, their camps from where the player is now (RT.Camp weighs the walk)
            local byKey = {}
            for _, s in ipairs(stops) do
                byKey[s.key] = s
            end
            for _, s in ipairs(plan.route) do
                local fresh = s.kind == "objective" and byKey[s.key]
                if fresh and (fresh.x ~= s.x or fresh.y ~= s.y) then
                    s.x, s.y, s.points, s.campNeed = fresh.x, fresh.y, fresh.points, fresh.campNeed
                    changed = true
                end
            end
        end
    end
    return changed
end

-- The way a plan's next leg goes from (x, y) now, as Replan would plan it: its travel stop's key or nil, and the
-- zone the plan is for. A quest's plan travels to where the quest goes next, a zone route to its first stop.
local function WayKey(plan, state, x, y, map, playerKey)
    local mapKey, tx, ty, tmap, _
    if plan.quest then
        mapKey, _, tx, ty, tmap = RT.QuestZone(state, plan.quest, map, x, y)
    end
    mapKey = mapKey or plan.zoneKey or playerKey
    local first = not plan.quest and FirstStop(plan, state)
    if first then
        tx, ty, tmap = first.x, first.y, plan.area and plan.area[1] or map
    end
    local travel = tx and RT.TravelStop(state, map, x, y, tmap, tx, ty, mapKey ~= playerKey, mapKey, playerKey, plan,
        nil, first or nil)
    return travel and travel.key or nil, mapKey
end

-- As the player moves, a plan follows without being made again: only the way to its next stop (a flight, a warp, a
-- pass) is worked out, and its camps picked again from here (RT.Recamp). It's planned again when that way changed (a
-- flight planned from where it started, once the player has gone another way), or when `stale`: its stops may have
-- changed. Returns whether anything did.
function RT.Follow(plan, stale, x, y, map, playerKey)
    local way, mapKey = WayKey(plan, NS.Player.state, x, y, map, playerKey)
    local changed
    if stale or way ~= plan.leadKey or mapKey ~= plan.mapKey then
        changed = RT.Replan(plan, not stale, x, y, map, playerKey)
    else
        changed = RT.Recamp(plan, x, y, map)
    end
    return changed
end

-- The route's Follow as the player moves; its stops changing plans it on their own (RT.Soon)
function RT.CheckWay()
    local x, y, map, playerKey = NS.Position.Player()
    if x then
        RT.ForgetLeftFlights(map, x, y)
    end
    local changed = RT.active and x and RT.Follow(RT, false, x, y, map, playerKey) or false
    if changed then
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
    return changed
end

-- Plan Again: the route and the focused quest's plan ordered anew from where the player is, the trip under way
-- dropped too
function RT.PlanAgain()
    local focus = NS.RouteView.FocusedPlan()
    RT.reorder, RT.tripKey = true, nil
    if focus then
        focus.reorder, focus.tripKey = true, nil
    end
    NS.RouteView.TravelChanged()
    RT.Update(true)
end

function RT.Update(force)
    local changed = RT.active and RT.Replan(RT, force)
    if changed then
        -- the tail goes when the zone has stops again (a quest finished elsewhere comes back to be turned in)
        NS.RouteView.TravelChanged()
        NS.Fire("QGPS_ROUTE_CHANGED")
    end
    return changed
end
