local _, NS = ...

local Q = NS.Q
local REASON_TEXT = NS.Availability.REASON_TEXT

local function FindQuest(arg)
    local id = tonumber(arg)
    if not id then
        local wanted = arg:lower():gsub("^[\"']+", ""):gsub("[\"']+$", "")
        for qid, q in pairs(NS.Data.quests) do
            if q[Q.NAME]:lower() == wanted then
                id = qid
            end
        end
    end
    return id
end

local function Why(arg)
    local id = FindQuest(arg)
    local q = id and NS.Data.quests[id]
    if q then
        local state = NS.Player.state
        local ok, reason = NS.Availability.CanTake(state, id)
        local name = ("%s (%d)"):format(q[Q.NAME], id)
        NS.Print(ok and (name .. " can be taken now.") or (name .. " " .. REASON_TEXT[reason] .. "."))
        -- what QuestGPS has read of it, and of the quests before it: a wrong read sends focus down a chain too soon
        local function Read(qid)
            local status = state.log[qid]
            return ("%d %s"):format(qid, status and ("in the log, status " .. status)
                or (state.rewarded[qid] and "turned in" or "not taken"))
        end
        local before = {}
        for _, p in ipairs(q[Q.PREV] or {}) do
            before[#before + 1] = Read(math.abs(p))
        end
        NS.Print("  Read: " .. Read(id) .. (#before > 0 and ("; before it: " .. table.concat(before, ", ")) or ""))
        local focus, goal = NS.Tracker.focus, NS.Tracker.goal
        NS.Print(("  Focus: %s, goal: %s, first step to it: %s"):format(tostring(focus), tostring(goal),
            tostring(NS.ZoneQuests.FirstStep(state, id))))
    else
        NS.Print(("No quest called %s."):format(arg))
    end
end

-- Quests you can pick up in the zone you're in, by the zone their quest log entry files them under
local function Here()
    if not WorldMapFrame:IsShown() then
        SetMapToCurrentZone()
    end
    local area = NS.Spawns.MapArea(GetCurrentMapAreaID())
    local zone = area and area[2]
    local names = {}
    if zone and zone ~= 0 then
        for _, id in ipairs(NS.Availability.Available(NS.Player.state)) do
            local q = NS.Data.quests[id]
            if q[Q.SORT] == zone then
                names[#names + 1] = ("%s [%d]"):format(q[Q.NAME], q[Q.LEVEL])
            end
        end
    end
    table.sort(names)
    NS.Print(#names == 1 and "1 quest to pick up here." or ("%d quests to pick up here."):format(#names))
    for i = 1, math.min(#names, 20) do
        NS.Print("  " .. names[i])
    end
end

local function OnOff(v)
    return v and "on" or "off"
end

-- /qgps markers [low | unfinished | objectives | minimap | upcoming <levels> | size <percent>]
local function Markers(arg)
    local s = NS.db.markers
    local opt, value = arg:lower():match("^(%S*)%s*(.-)$")
    if opt == "" then
        s.enabled = not s.enabled
        NS.Print("Map markers " .. OnOff(s.enabled) .. ".")
    elseif opt == "low" then
        s.lowRange = s.lowRange > 0 and 0 or 100
        NS.Print("Low-level quests " .. OnOff(s.lowRange > 0) .. ".")
    elseif opt == "unfinished" then
        s.mapUnfinished = not s.mapUnfinished
        s.miniUnfinished = s.mapUnfinished
        NS.Print("Turn-ins for unfinished quests " .. OnOff(s.mapUnfinished) .. ".")
    elseif opt == "objectives" then
        s.mapObjectives = not s.mapObjectives
        s.miniObjectives = s.mapObjectives
        NS.Print("Objective markers " .. OnOff(s.mapObjectives) .. ".")
    elseif opt == "minimap" then
        s.minimap = not s.minimap
        NS.Print("Minimap markers " .. OnOff(s.minimap) .. ".")
    elseif opt == "upcoming" and tonumber(value) then
        s.upcomingLevels = math.max(0, math.floor(tonumber(value)))
        NS.Print(("Quests up to %d levels above you shown."):format(s.upcomingLevels))
    elseif opt == "size" and tonumber(value) then
        s.scale = math.min(300, math.max(50, tonumber(value))) / 100
        NS.Print(("Marker size %d%%."):format(s.scale * 100))
    else
        NS.Print("/qgps markers [low | unfinished | objectives | minimap | upcoming <levels> | size <percent>]")
    end
    NS.MapPins.Invalidate()
    if WorldMapFrame:IsShown() then
        NS.MapPins.Draw()
    end
end

-- /qgps tracker [on | off | all | zone | tracked | lock | sort | width <px> | height <px> | opacity <percent> | font <size> | reset]
local TRACKER_HELP = "/qgps tracker [on | off | all | zone | tracked | lock | sort | width <px> | height <px> | opacity <percent> | font <size> | reset]"
local function Tracker(arg)
    local s = NS.db.tracker
    local opt, value = arg:lower():match("^(%S*)%s*(.-)$")
    local n = tonumber(value)
    if opt == "" or opt == "on" or opt == "off" then
        if opt == "" then
            s.enabled = not s.enabled
        else
            s.enabled = opt == "on"
        end
        NS.TrackerFrame.ApplyStockTracker()
        NS.Print("Quest tracker " .. OnOff(s.enabled) .. (InCombatLockdown() and " (the stock tracker follows after combat)." or "."))
    elseif opt == "all" or opt == "zone" or opt == "tracked" then
        s.mode = opt
        NS.Print(({ all = "Listing every quest in your log.", zone = "Listing the quests of this zone.",
            tracked = "Listing the quests you track." })[opt])
    elseif opt == "lock" then
        s.locked = not s.locked
        NS.Print("Tracker " .. (s.locked and "locked." or "unlocked."))
    elseif opt == "sort" then
        s.sort = s.sort == "distance" and "log" or "distance"
        NS.Print(s.sort == "distance" and "Quests sorted by distance." or "Quests in quest log order.")
    elseif opt == "width" and n then
        s.width = math.min(500, math.max(160, math.floor(n)))
    elseif opt == "height" and n then
        s.maxHeight = math.min(900, math.max(80, math.floor(n)))
    elseif opt == "opacity" and n then
        s.opacity = math.min(100, math.max(0, n)) / 100
        NS.TrackerFrame.ApplyOpacity()
    elseif opt == "font" and n then
        s.titleSize = math.min(20, math.max(8, math.floor(n)))
        s.objectiveSize = math.min(s.titleSize, s.objectiveSize)
    elseif opt == "reset" then
        NS.TrackerFrame.ResetPosition()
    else
        NS.Print(TRACKER_HELP)
    end
    NS.TrackerFrame.Refresh()
end

-- /qgps route [start | stop | skip | again | completionist | arrow]
local function Route(arg)
    local RT = NS.Router
    local opt = arg:lower()
    if opt == "" then
        if RT.active then
            RT.Stop()
        else
            RT.Start()
        end
        NS.Print(RT.active and "Route through this zone started." or "Route stopped.")
    elseif opt == "start" then
        RT.Start()
        NS.Print("Route through this zone started.")
    elseif opt == "stop" then
        RT.Stop()
        NS.Print("Route stopped.")
    elseif opt == "skip" then
        RT.Skip(NS.RouteView.Tail())
    elseif opt == "again" then
        RT.Update(true)
    elseif opt == "completionist" then
        NS.db.route.completionist = not NS.db.route.completionist
        NS.Print("Completionist Assist " .. OnOff(NS.db.route.completionist) ..
            (NS.db.route.completionist and ": the route picks up every quest in the zone on offer, and their follow-ups." or "."))
        RT.Update(true)
    elseif opt == "arrow" then
        NS.db.routeView.arrow = not NS.db.routeView.arrow
        NS.Print("Arrow " .. OnOff(NS.db.routeView.arrow) .. ".")
    else
        NS.Print("/qgps route [start | stop | skip | again | completionist | arrow]")
    end
end

-- How many flight paths QuestGPS knows the character has, per continent
local CONTINENT_NAMES = { [0] = "Eastern Kingdoms", [1] = "Kalimdor", [530] = "Outland", [571] = "Northrend" }
local function Flights()
    local counts = NS.Travel.KnownCounts()
    local any = false
    for _, map in ipairs({ 0, 1, 530, 571 }) do
        if counts[map] then
            any = true
            NS.Print(("  %s: %d known"):format(CONTINENT_NAMES[map], counts[map]))
        end
    end
    NS.Print(any and "Open a flight master's map to update these." or
        "No flight paths learned yet: open any flight master's map once per continent.")
end

-- Holidays the calendar shows as running now, and the events QuestGPS takes them for
local function Events()
    NS.Events.Update()
    local today = NS.Events.today or {}
    NS.Print(#today == 0 and "No holidays running now." or "Holidays running now:")
    for _, h in ipairs(today) do
        NS.Print("  " .. h.title .. (h.events and (" (event " .. table.concat(h.events, ", ") .. ")")
            or " |cffff6060(not matched to an event)|r"))
    end
end

-- /qgps debug regions: the player's region of the zone (NS.Regions) and where the arrow leads around a cliff, for
-- checking the regions in game
local function DebugRegions()
    local x, y, map, key = NS.Position.Player()
    local area = key and NS.Spawns.MapArea(key)
    local region, count, cut, ways, under
    if area and NS.Passes.Applies(map) then
        region, count, cut, ways, under = NS.Regions.Describe(map, x, y, area[2])
    end
    if region then
        NS.Print(("Region %d of %d in %s, %d ways out%s%s, at %d, %d.")
            :format(region, count, area[8] or "this zone", ways, under and ", under the ground" or "",
                cut and ", ground no one walks to" or "", x, y))
        local height, ground = NS.Walk.Heights()
        NS.Print(height and ("  Your height is %d, on ground at %d."):format(height, ground)
            or "  Your height isn't known: the client doesn't give it.")
        local t = NS.RouteView.ShownTarget()
        if t and t.way then
            NS.Print(("  The arrow leads first to %d, %d (%s), %d yards on foot to the stop.")
                :format(t.x, t.y, t.way, t.yards or 0))
        elseif t and t.x then
            NS.Print(("  The arrow's target, %d, %d, is straight ahead on foot."):format(t.x, t.y))
        end
    else
        NS.Print("No regions here: no zone map, flying allowed, or no ground data for this zone.")
    end
end

-- /qgps debug mouse: while the world map is open, says which frame has the mouse, how often the map redraws,
-- and the error a QuestGPS marker's tooltip hits, if any
local mapUpdates, mouseWatch = 0, nil
NS.On("WORLD_MAP_UPDATE", function()
    mapUpdates = mapUpdates + 1
end)

local function FrameText(f)
    local name = f and (f:GetName() or (f.pin and "QuestGPS marker") or (f.stops and "QuestGPS route ring") or "unnamed")
    local parent = f and f:GetParent()
    return f and ("%s (level %d, strata %s, parent %s, mouse %s)"):format(name, f:GetFrameLevel(), f:GetFrameStrata(),
        parent and (parent:GetName() or "unnamed") or "none", tostring(f:IsMouseEnabled())) or "nothing"
end

local function DebugMouse()
    if mouseWatch and mouseWatch:IsShown() then
        mouseWatch:Hide()
        NS.Print("Mouse debug off.")
    else
        mouseWatch = mouseWatch or CreateFrame("Frame")
        local last, lastFocus, since, tested = nil, nil, 0, nil
        mapUpdates = 0
        mouseWatch:SetScript("OnUpdate", function(_, elapsed)
            since = since + elapsed
            if WorldMapFrame:IsShown() then
                local mouse = GetMouseFocus()
                local focus = NS.MapPins.PinUnderMouse() or mouse
                if focus ~= last then
                    last = focus
                    NS.Print("Mouse over: " .. FrameText(focus))
                end
                if mouse ~= lastFocus then
                    lastFocus = mouse
                    NS.Print(("Mouse focus: %s, markers hover under it: %s"):format(FrameText(mouse),
                        tostring(NS.MapPins.MapUnder(mouse))))
                end
                if focus and (focus.pin or focus.stops) and tested ~= focus then
                    tested = focus
                    local ok, err = pcall(focus:GetScript("OnEnter"), focus)
                    local tip = NS.MapPins.Tooltip()
                    NS.Print(ok and ("Tooltip %s: shown %s, visible %s, %d lines, strata %s, alpha %.2f, scale %.2f"):format(
                        tip:GetName(), tostring(tip:IsShown()), tostring(tip:IsVisible()), tip:NumLines(),
                        tip:GetFrameStrata(), tip:GetAlpha(), tip:GetEffectiveScale())
                        or ("Its tooltip failed: " .. tostring(err)))
                end
            end
            if since >= 5 then
                if WorldMapFrame:IsShown() then
                    NS.Print(("World map updates in the last 5 seconds: %d"):format(mapUpdates))
                end
                since, mapUpdates = 0, 0
            end
        end)
        mouseWatch:Show()
        NS.Print("Mouse debug on: open the world map and hover a marker. /qgps debug mouse again to stop.")
    end
end

-- /qgps debug perf: started, records QuestGPS's handlers and timers (NS.perf), the slowest frame, and every addon's
-- memory once a second; run again, prints what cost the most. For frame spikes and memory climbing in play.
NS.PERF_LINES = 8
local perfWatch, perfStart, perfWorst, perfMem, perfGrowth, perfSince
local function AddonMemory(out)
    UpdateAddOnMemoryUsage()
    for i = 1, GetNumAddOns() do
        out[i] = GetAddOnMemoryUsage(i)
    end
    return out
end

local function PerfReport()
    local seconds = math.max(GetTime() - perfStart, 1)
    local lines = { ("Recorded %.0f s; slowest frame %.0f ms."):format(seconds, perfWorst * 1000) }
    local grew = {}
    for i, kb in pairs(perfGrowth) do
        grew[#grew + 1] = { name = GetAddOnInfo(i), kb = kb }
    end
    table.sort(grew, function(a, b) return a.kb > b.kb end)
    lines[#lines + 1] = "Memory made per minute, by addon:"
    for i = 1, math.min(5, #grew) do
        lines[#lines + 1] = ("  %s: %.0f KB"):format(grew[i].name, grew[i].kb * 60 / seconds)
    end
    local costs = {}
    for label, rec in pairs(NS.perf or {}) do
        costs[#costs + 1] = { label = label, rec = rec }
    end
    table.sort(costs, function(a, b) return a.rec.ms > b.rec.ms end)
    lines[#lines + 1] = "QuestGPS's costliest handlers (total ms, calls, slowest ms, KB):"
    for i = 1, math.min(NS.PERF_LINES, #costs) do
        local r = costs[i].rec
        lines[#lines + 1] = ("  %s: %.0f ms, %d, %.0f ms, %.0f KB"):format(costs[i].label, r.ms, r.n, r.max, r.kb)
    end
    return lines
end

function NS.DebugPerf()
    if NS.perf then
        for _, line in ipairs(PerfReport()) do
            NS.Print(line)
        end
        NS.perf = nil
        perfWatch:Hide()
    else
        NS.perf = {}
        perfStart, perfWorst, perfSince, perfGrowth = GetTime(), 0, 0, {}
        perfMem = AddonMemory({})
        perfWatch = perfWatch or CreateFrame("Frame")
        perfWatch:SetScript("OnUpdate", function(_, elapsed)
            perfWorst = math.max(perfWorst, elapsed)
            perfSince = perfSince + elapsed
            if perfSince >= 1 then
                perfSince = 0
                local now = AddonMemory({})
                for i, kb in pairs(now) do
                    perfGrowth[i] = (perfGrowth[i] or 0) + math.max(kb - (perfMem[i] or kb), 0)
                end
                perfMem = now
            end
        end)
        perfWatch:Show()
        NS.Print("Recording: play as usual, then /qgps debug perf again for the report.")
    end
end

SLASH_QUESTGPS1, SLASH_QUESTGPS2 = "/qgps", "/questgps"
SlashCmdList.QUESTGPS = function(msg)
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "" or cmd == "options" then
        NS.Options.Toggle()
    elseif cmd == "why" and arg ~= "" then
        Why(arg)
    elseif cmd == "here" then
        Here()
    elseif cmd == "markers" then
        Markers(arg)
    elseif cmd == "events" then
        Events()
    elseif cmd == "tracker" then
        Tracker(arg)
    elseif cmd == "route" then
        Route(arg)
    elseif cmd == "flights" then
        Flights()
    elseif cmd == "zone" then
        NS.ZoneQuestsFrame.Toggle()
    elseif cmd == "cleanup" then
        NS.CleanupFrame.Toggle()
    elseif cmd == "debug" and arg == "mouse" then
        DebugMouse()
    elseif cmd == "debug" and arg == "perf" then
        NS.DebugPerf()
    elseif cmd == "debug" and arg == "arrow" then
        NS.RouteView.debugAim = not NS.RouteView.debugAim
        NS.Print(NS.RouteView.debugAim and "Arrow debug on: a red line on the minimap runs to where the arrow aims."
            or "Arrow debug off.")
    elseif cmd == "debug" and arg == "travel" then
        for _, line in ipairs(NS.Router.DebugTravel()) do
            NS.Print(line)
        end
    elseif cmd == "debug" and arg == "items" then
        for _, line in ipairs(NS.QuestItems.Report(NS.Player.state)) do
            NS.Print(line)
        end
    elseif cmd == "debug" and arg == "regions" then
        DebugRegions()
    elseif cmd == "debug" and arg == "map" then
        local d = NS.MapPins.lastDraw
        NS.Print(("Last map draw: map %s (%s), %d quests classified, %d objective markers, %d giver and turn-in markers, %d drawn in all, markers %s.")
            :format(tostring(d.mapId), d.mapName or "none", d.classified, d.objectives, d.givers, d.used,
                d.drawn and "on" or "off or not on this map"))
        local K = NS.Markers.KIND
        local kinds = d.kinds or {}
        NS.Print(("  for level %s, %s completed quests known; available %d, repeatable %d, low level %d, upcoming %d, ready %d, in progress %d.")
            :format(tostring(d.level), tostring(d.rewarded), kinds[K.AVAILABLE] or 0, kinds[K.REPEATABLE] or 0,
                kinds[K.LOW] or 0, kinds[K.UPCOMING] or 0, kinds[K.COMPLETE] or 0, kinds[K.UNFINISHED] or 0))
        for _, fn in ipairs(NS.debugLines) do
            local line = fn()
            if line then
                NS.Print("  " .. line)
            end
        end
    elseif cmd == "tooltips" then
        NS.db.tooltips = not NS.db.tooltips
        NS.Print("Quest lines on tooltips " .. OnOff(NS.db.tooltips) .. ".")
    else
        NS.Print("Commands:")
        NS.Print("  /qgps - the options window")
        NS.Print("  /qgps here - quests you can pick up in this zone")
        NS.Print("  /qgps zone - every quest of a zone, by where you stand with it")
        NS.Print("  /qgps cleanup - quest items in your bags no quest needs any more, to delete")
        NS.Print("  /qgps events - holidays running now, as QuestGPS reads them from the calendar")
        NS.Print("  /qgps tooltips - quest lines on creature, object and item tooltips on or off")
        NS.Print("  /qgps tracker - the quest tracker on or off; /qgps tracker help for its settings")
        NS.Print("  /qgps route - start or stop a route through this zone; /qgps route help for more")
        NS.Print("  /qgps flights - the flight paths QuestGPS knows you have")
        NS.Print("  /qgps why <quest ID or name> - whether you can take a quest, and if not, why")
        NS.Print("  /qgps markers - map markers on or off")
        NS.Print("  /qgps markers low | unfinished | objectives | minimap - low-level quests, turn-ins for unfinished quests, objectives, minimap markers on or off")
        NS.Print("  /qgps markers upcoming <levels> - also mark quests up to this many levels above you")
        NS.Print("  /qgps markers size <percent> - marker size")
    end
end
