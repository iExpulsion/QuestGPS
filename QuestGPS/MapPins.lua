local _, NS = ...

-- Draws NS.Markers' pins on the world map

local M, K, Q = NS.Markers, NS.Markers.KIND, NS.Q

local AVAILABLE = "Interface\\GossipFrame\\AvailableQuestIcon"
local ACTIVE = "Interface\\GossipFrame\\ActiveQuestIcon"
local DAILY = "Interface\\GossipFrame\\DailyQuestIcon"

-- texture, desaturated, r, g, b
local LOOK = {
    [K.COMPLETE] = { ACTIVE, false, 1, 1, 1 },
    [K.AVAILABLE] = { AVAILABLE, false, 1, 1, 1 },
    [K.REPEATABLE] = { DAILY, false, 1, 1, 1 },
    [K.LOW] = { AVAILABLE, true, 0.75, 0.75, 0.75 },
    [K.UPCOMING] = { AVAILABLE, false, 1, 0.35, 0.3 },
    [K.UNFINISHED] = { ACTIVE, true, 0.75, 0.75, 0.75 },
}

local NOTE = {
    [K.COMPLETE] = "Ready to Turn In",
    [K.UNFINISHED] = "In Progress",
    [K.REPEATABLE] = "Repeatable",
}

-- Tooltip colors per marker kind, as hex: the quest's name, then its note
local GOLD, WHITE, GRAY, BLUE, RED, GREEN = "ffd100", "ffffff", "9d9d9d", "6fb7ff", "ff6b5e", "5fe36a"
local KIND_COLOR = {
    [K.COMPLETE] = { GOLD, GREEN },
    [K.AVAILABLE] = { WHITE, GRAY },
    [K.REPEATABLE] = { BLUE, BLUE },
    [K.LOW] = { GRAY, GRAY },
    [K.UPCOMING] = { RED, RED },
    [K.UNFINISHED] = { GRAY, GRAY },
}

local function Hex(r, g, b)
    local floor = math.floor
    return ("%02x%02x%02x"):format(floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end

local pool, used = {}, 0
local classified
local P = {}
NS.MapPins = P

local function Settings()
    return NS.db.markers
end

local function SortedQuests(pin)
    local list = {}
    for id in pairs(pin.quests) do
        list[#list + 1] = id
    end
    table.sort(list, function(a, b)
        local ka, kb = pin.quests[a], pin.quests[b]
        if ka ~= kb then
            return ka < kb
        end
        return (NS.Data.quests[a][Q.LEVEL] or 0) < (NS.Data.quests[b][Q.LEVEL] or 0)
    end)
    return list
end

-- Tooltip text for a giver pin and an objective pin; the minimap markers use the same
function P.FillGiver(tip, pin)
    local level = NS.Player.state.level
    tip:AddLine(M.GiverName(pin), 1, 1, 1)
    for _, id in ipairs(SortedQuests(pin)) do
        local q, kind = NS.Data.quests[id], pin.quests[id]
        local ql = M.QuestLevel(q, level)
        local d = GetQuestDifficultyColor(ql)
        local colors = KIND_COLOR[kind] or KIND_COLOR[K.AVAILABLE]
        local note = kind == K.UPCOMING and ("Level " .. q[Q.MIN_LEVEL]) or NOTE[kind]
        tip:AddLine(("|cff%s[%d]|r |cff%s%s|r"):format(Hex(d.r, d.g, d.b), ql, colors[1], q[Q.NAME])
            .. (note and (" |cff%s(%s)|r"):format(colors[2], note) or "") .. NS.QuestBadge(id))
        local item = pin.items and pin.items[id]
        local itemRec = item and NS.Data.items[item]
        if itemRec then
            tip:AddLine("  Drops " .. itemRec[1] .. ", which starts it", 0.85, 0.85, 0.85)
        end
    end
end

-- The ring color a server module gives any of a giver pin's quests, or nil
function P.GiverRing(pin)
    for id in pairs(pin.quests) do
        local _, ring = NS.QuestBadge(id)
        if ring then
            return ring
        end
    end
    return nil
end

-- WorldMapTooltip is for the full-screen map, which hides UIParent and GameTooltip with it; on a windowed map
-- it doesn't show, so GameTooltip is used there
function P.Tooltip()
    return UIParent:IsShown() and GameTooltip or WorldMapTooltip
end

-- Clicking a pin on a zone map focuses its quests in turn, in their tooltip order, then stops focusing; quests the
-- arrow can't lead to (nor to an earlier quest of their chain) are left out. Zoomed-out maps keep their clicks for
-- zooming in.
local function Focused(id)
    return NS.Tracker.focus == id or NS.Tracker.goal == id
end

function P.PinQuests(pin)
    local list, seen, state = {}, {}, NS.Player.state
    for _, id in ipairs(pin.entries and {} or SortedQuests(pin)) do
        seen[id] = true
        list[#list + 1] = (Focused(id) or NS.ZoneQuests.FirstStep(state, id)) and id or nil
    end
    for _, e in ipairs(pin.entries or {}) do
        if not seen[e.qid] then
            seen[e.qid] = true
            list[#list + 1] = (Focused(e.qid) or NS.ZoneQuests.FirstStep(state, e.qid)) and e.qid or nil
        end
    end
    return list
end

-- The quest a click on the pin focuses, nil to stop focusing; and whether one of its quests is focused now
function P.ClickTarget(pin)
    local list, at = P.PinQuests(pin), 0
    for i, id in ipairs(list) do
        at = Focused(id) and i or at
    end
    return list[at + 1], at > 0
end

function P.Clickable()
    local area = NS.Spawns.MapArea(GetCurrentMapAreaID(), GetCurrentMapDungeonLevel())
    return area ~= nil and area[2] ~= 0
end

function P.Click(pin)
    local id, focused = P.ClickTarget(pin)
    if id then
        NS.Tracker.SetFocus(NS.ZoneQuests.FirstStep(NS.Player.state, id), id)
    elseif focused then
        NS.Tracker.SetFocus(nil)
    end
end

local function AddClickHint(tip, pin)
    local id, focused = P.ClickTarget(pin)
    if P.Clickable() and (id or focused) then
        local several = #P.PinQuests(pin) > 1
        tip:AddLine(not id and "Click: Stop Focusing"
            or several and ("Click: Focus " .. NS.Data.quests[id][Q.NAME]) or "Click: Focus", 1, 0.82, 0)
    end
end

-- A route ring over a marker passes on the clicks it has no use for, and says so in its tooltip
function P.ClickUnderMouse()
    local f = P.Clickable() and P.PinUnderMouse()
    if f then
        P.Click(f.pin)
    end
end

function P.AddClickHintUnderMouse(tip)
    local f = P.Clickable() and P.PinUnderMouse()
    if f then
        AddClickHint(tip, f.pin)
    end
end

local function ShowTooltip(self)
    local tip = P.Tooltip()
    tip:SetOwner(self, "ANCHOR_RIGHT")
    P.FillGiver(tip, self.pin)
    AddClickHint(tip, self.pin)
    tip:Show()
end

-- Hides whichever map tooltip the frame owns: UIParent can show or hide between showing and hiding it, as when
-- the full-screen map closes
function P.HideTooltip(owner)
    if GameTooltip:IsOwned(owner) then
        GameTooltip:Hide()
    end
    if WorldMapTooltip:IsOwned(owner) then
        WorldMapTooltip:Hide()
    end
end
local HideTooltip = P.HideTooltip

local OK, MEDIA = NS.Objectives.KIND, "Interface\\AddOns\\QuestGPS\\Media\\"
-- Objective markers take their quest's color (NS.MarkerColor) and a shape for what to do there: texture, size
-- multiplier. A dot to kill, a diamond to collect, a square to use, a ring to explore or for an objective area.
local OBJECTIVE_LOOK = {
    [OK.KILL] = { MEDIA .. "Dot", 0.7 },
    [OK.OBJECT] = { MEDIA .. "Square", 0.8 },
    [OK.LOOT] = { MEDIA .. "Diamond", 0.85 },
    [OK.EXPLORE] = { MEDIA .. "Ring", 0.8 },
    [OK.AREA] = { MEDIA .. "Ring", 1.6 },
}

P.LOOK, P.OBJECTIVE_LOOK = LOOK, OBJECTIVE_LOOK

function P.FillObjective(tip, pin)
    local level = NS.Player.state.level
    local names = {}
    for name, note in pairs(pin.sources) do
        names[#names + 1] = note == true and name or (name .. " |cff999999(" .. note .. ")|r")
    end
    table.sort(names)
    -- Targets in their marker's quest color, a little lighter so they read on the dark tooltip
    local c = NS.MarkerColor(pin.qid)
    local r, g, b = 0.4 + c[1] * 0.6, 0.4 + c[2] * 0.6, 0.4 + c[3] * 0.6
    for i = 1, math.min(#names, 4) do
        tip:AddLine(names[i], r, g, b)
    end
    if #names > 4 then
        tip:AddLine(("and %d more"):format(#names - 4), 0.6, 0.6, 0.6)
    end
    local lastQuest
    for _, e in ipairs(pin.entries) do
        if e.qid ~= lastQuest then
            local q = NS.Data.quests[e.qid]
            local ql = M.QuestLevel(q, level)
            local d = GetQuestDifficultyColor(ql)
            tip:AddLine(("|cff%s[%d]|r |cff%s%s|r"):format(Hex(d.r, d.g, d.b), ql, GOLD, q[Q.NAME])
                .. NS.QuestBadge(e.qid))
            lastQuest = e.qid
        end
        tip:AddLine("  " .. NS.Objectives.EntryText(NS.Player.state, e), 0.85, 0.85, 0.85)
    end
    if pin.kind == OK.AREA then
        tip:AddLine(NS.Router.AREA_ONLY, 0.6, 0.6, 0.6)
    end
end

local function ShowObjectiveTooltip(self)
    local tip = P.Tooltip()
    tip:SetOwner(self, "ANCHOR_RIGHT")
    P.FillObjective(tip, self.pin)
    AddClickHint(tip, self.pin)
    tip:Show()
end

-- The map's own click, unless it lands on a pin of a zone map: set on the first draw, when WorldMapButton exists
local mapClick
function P.MapClick(self, button, ...)
    local f = button == "LeftButton" and P.Clickable() and P.PinUnderMouse()
    if f then
        P.Click(f.pin)
    else
        mapClick(self, button, ...)
    end
end

-- On a zone map pins take the mouse, so they're clicked over the game's own icons (Auberdine's town icon under WANTED:
-- Murkdeep! took the click); a right-click still zooms out. On a continent or the world map they take none, so a click
-- reaches the map and zooms into the zone (3.3.5 can't take a hover and let the click through); the hover watcher below
-- shows their tooltips either way.
local takesMouse = false
local function PinClick(self, button)
    if button == "LeftButton" then
        P.Click(self.pin)
    else
        mapClick(WorldMapButton, button)
    end
end

local function NewPin()
    local f = CreateFrame("Button", nil, WorldMapButton)
    f:EnableMouse(false)
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f:SetScript("OnClick", PinClick)
    f.icon = f:CreateTexture(nil, "OVERLAY")
    f.icon:SetAllPoints()
    f.edge = f:CreateTexture(nil, "BORDER")
    f.edge:SetPoint("CENTER")
    f.edge:SetVertexColor(0, 0, 0)
    f.ring = f:CreateTexture(nil, "ARTWORK")
    f.ring:SetTexture(MEDIA .. "Ring")
    f.ring:SetPoint("CENTER")
    f:SetScript("OnLeave", HideTooltip)
    return f
end

-- A server module's ring around a marker, or none
local function SetRing(f, size, ring)
    if ring then
        f.ring:SetSize(size * 1.7, size * 1.7)
        f.ring:SetVertexColor(ring[1], ring[2], ring[3])
        f.ring:Show()
    else
        f.ring:Hide()
    end
end
P.SetRing = SetRing

-- A dark copy of an objective marker's shape behind it, a little bigger, so it reads on any ground (NS.MarkerEdge)
P.EDGE = 1.35
local function SetEdge(f, size, texture, edge)
    if edge then
        f.edge:SetTexture(texture)
        f.edge:SetSize(size * P.EDGE, size * P.EDGE)
        f.edge:Show()
    else
        f.edge:Hide()
    end
end
P.SetEdge = SetEdge

-- InstanceGPS's boss rings on the map being drawn (its API's BossMarks: x, y as 0..1, size in pixels, a ring each),
-- filled by P.Draw; a pin over one moves out to its edge, so both show (a quest's boss with its numbered ring)
local bossMarks, bossCount = {}, 0

local function OffRings(px, py, size, w, h)
    for i = 1, bossCount, 3 do
        local mx, my = bossMarks[i] * w, bossMarks[i + 1] * h
        local clear = (bossMarks[i + 2] + size) / 2
        local dx, dy = px - mx, py - my
        local d = math.sqrt(dx * dx + dy * dy)
        if d < clear then
            -- dead on the ring's middle: beside it, to the right
            px, py = d > 0.5 and mx + dx * clear / d or mx + clear, d > 0.5 and my + dy * clear / d or my
        end
    end
    return px, py
end

-- One pooled pin: texture, desaturated, color, frame level above the map, tooltip handler, optional ring color
local function Place(pin, w, h, size, texture, desaturated, r, g, b, levelOffset, onEnter, ring, edge)
    used = used + 1
    local f = pool[used]
    if not f then
        f = NewPin()
        pool[used] = f
    end
    f.pin, f.levelOffset = pin, levelOffset
    f:SetFrameLevel(WorldMapButton:GetFrameLevel() + levelOffset)
    f:EnableMouse(takesMouse)
    f:SetScript("OnEnter", onEnter)
    f:SetSize(size, size)
    f:ClearAllPoints()
    local px, py = OffRings(pin.x * w, pin.y * h, size, w, h)
    f:SetPoint("CENTER", WorldMapButton, "TOPLEFT", px, -py)
    f.icon:SetTexture(texture)
    f.icon:SetDesaturated(desaturated)
    f.icon:SetVertexColor(r, g, b)
    SetRing(f, size, ring)
    SetEdge(f, size, texture, edge)
    f:Show()
end

-- Which layer a marker sits on, 1 to 3: quest givers at the bottom, objectives above them (smaller, so a giver's
-- icon never hides one), and ready turn-ins and the focused quest's markers on top
function P.Layer(pin, giver)
    local top = NS.Tracker.IsFocused(pin) or (giver and pin.kind == K.COMPLETE)
    return top and 3 or giver and 1 or 2
end

-- The pin under the mouse, the topmost when several overlap (P.Layer), or nil
function P.PinUnderMouse()
    local top
    for i = 1, used do
        local f = pool[i]
        if f:IsShown() and f:IsMouseOver() and (not top or f.levelOffset > top.levelOffset) then
            top = f
        end
    end
    return top
end

-- Shows the tooltip of the pin under the mouse as it moves over the map, and hides it when it leaves; runs while
-- the map is open and makes no garbage. Pins take no mouse, so the game never sends them OnLeave when the map
-- closes: the watcher's OnHide does.
local hovered
local HOVER_EVERY = 0.05
local sinceHover = 0
-- the highest pins' level above WorldMapButton (Place's levelOffset for P.Layer's top layer)
local PIN_TOP = 7

-- The world map's window: WorldMapButton's ancestor just under UIParent (WorldMapFrame, or a map addon's own)
local function MapWindow()
    local top = WorldMapButton
    while top:GetParent() and top:GetParent() ~= UIParent do
        top = top:GetParent()
    end
    return top
end

local function Inside(f, window)
    while f and f ~= window do
        f = f:GetParent()
    end
    return f ~= nil
end

-- Whether the frame with the mouse leaves the markers under it hovered: nothing, or a part of the world map no
-- higher than the markers. Map addons lay frames over WorldMapButton that take the mouse (a zoom or scroll layer);
-- a route ring, a dropdown or another window over the map keeps the markers' tooltips away.
function P.MapUnder(over)
    return over == nil or over == WorldMapButton or (Inside(over, MapWindow())
        and over:GetFrameStrata() == WorldMapButton:GetFrameStrata()
        and over:GetFrameLevel() <= WorldMapButton:GetFrameLevel() + PIN_TOP)
end

function P.Hover(_, elapsed)
    sinceHover = sinceHover + elapsed
    if sinceHover >= HOVER_EVERY then
        sinceHover = 0
        local f = P.MapUnder(GetMouseFocus()) and P.PinUnderMouse() or nil
        if f ~= hovered then
            if hovered then
                hovered:GetScript("OnLeave")(hovered)
            end
            hovered = f
            if f then
                f:GetScript("OnEnter")(f)
            end
        end
    end
end

local hoverWatch = CreateFrame("Frame", nil, WorldMapButton)
hoverWatch:SetScript("OnUpdate", P.Hover)
hoverWatch:SetScript("OnHide", function()
    if hovered then
        HideTooltip(hovered)
    end
    hovered = nil
end)

-- Rework which quests to mark after the character's state changed
function P.Invalidate()
    classified = nil
    NS.Fire("QGPS_MARKERS_CHANGED")
end

-- The quests to mark and their kinds (NS.Markers.Classify), worked out once per state change
function P.Classified()
    if not classified then
        local s = Settings()
        classified = M.Classify(NS.Player.state, {
            greenRange = GetQuestGreenRange(), lowRange = s.lowRange, upcomingLevels = s.upcomingLevels,
        })
    end
    return classified
end

-- Adds every marker under the mouse to a tooltip, with a blank line before each (before the first too when
-- `separate`). Route rings sit on top of the markers, so they add these lines to their own tooltip.
function P.FillUnderMouse(tip, separate)
    local found = false
    for i = 1, used do
        local f = pool[i]
        if f:IsShown() and f:IsMouseOver() then
            if found or separate then
                tip:AddLine(" ")
            end
            if f:GetScript("OnEnter") == ShowTooltip then
                P.FillGiver(tip, f.pin)
            else
                P.FillObjective(tip, f.pin)
            end
            found = true
        end
    end
    return found
end

-- Pins already shown are reused in place rather than hidden first: hiding the pin under the mouse would
-- close its tooltip on every redraw
-- The markers of one map: the map shown, or on Azeroth's world map those of each continent moved onto it
local function Gather(collect, mapId, area)
    local out
    if area then
        out = collect(area, NS.Spawns.ZoneKey(mapId))
    else
        out = {}
        for key in pairs(NS.Data.world) do
            for _, pin in ipairs(collect(NS.Data.maps[key], key + 1)) do
                pin.x, pin.y = NS.Spawns.ToWorldMap(key, pin.x, pin.y)
                out[#out + 1] = pin
            end
        end
    end
    return out
end

-- GetMapInfo() gives no file name for Azeroth's world map (Blizzard's map code falls back to "World" itself)
function P.IsWorldMap()
    return GetCurrentMapContinent() == 0 and GetMapInfo() == nil
end

-- Route This Zone on a zone map, as in the Zone Quests window: a route through the zone shown, from wherever the
-- player is (it travels there first); Stop Route while that zone's route runs. Not on continent or world maps.
local routeButton
local function RoutingZone(zone, key)
    local RT = NS.Router
    return RT.active and RT.goal == nil and ((RT.area ~= nil and RT.area[2] == zone) or RT.zoneKey == key)
end

-- The button keeps one size while the map's own scale changes (windowed, maximized, zoomed). With DragonUI's map it
-- sits beside that map's round filter button, on the same parent, so both keep the same scale and place; else it's on
-- the map at the window's scale.
P.ROUTE_BUTTON_GAP = 6
function P.PlaceRouteButton()
    if routeButton then
        local filter = _G.DragonUIWorldMapFilterButton
        local window = filter and filter:GetParent()
        local beside = window and window:IsShown()
        local parent = beside and window or WorldMapButton
        if routeButton:GetParent() ~= parent then
            routeButton:SetParent(parent)
        end
        routeButton:ClearAllPoints()
        if beside then
            routeButton:SetScale(filter:GetScale())
            routeButton:SetPoint("RIGHT", filter, "LEFT", -P.ROUTE_BUTTON_GAP, 0)
        else
            routeButton:SetScale(WorldMapFrame:GetEffectiveScale() / WorldMapButton:GetEffectiveScale())
            routeButton:SetPoint("TOPRIGHT", WorldMapButton, "TOPRIGHT", -44, -8)
        end
        -- SetParent leaves it on the new parent's layer at that parent's level
        routeButton:SetFrameStrata(parent:GetFrameStrata())
        routeButton:SetFrameLevel(beside and filter:GetFrameLevel() or WorldMapButton:GetFrameLevel() + PIN_TOP + 2)
    end
end

function P.RouteButton(area, mapId)
    local zone = area and area[2] ~= 0 and area[2] or nil
    if zone and not routeButton then
        local S = NS.Style
        routeButton = S.Button(WorldMapButton, "Route This Zone", "secondary", 120, function()
            if RoutingZone(routeButton.zone, routeButton.key) then
                NS.Router.Stop()
            elseif routeButton.key then
                NS.Router.Start(routeButton.key)
            end
            P.RouteButton(NS.Spawns.MapArea(GetCurrentMapAreaID(), GetCurrentMapDungeonLevel()), GetCurrentMapAreaID())
        end, "Plans a route through the zone shown, traveling there first.")
        hooksecurefunc(WorldMapButton, "SetScale", P.PlaceRouteButton)
    end
    if routeButton then
        routeButton.zone, routeButton.key = zone, zone and NS.Spawns.ZoneKey(mapId) or nil
        P.PlaceRouteButton()
        routeButton:SetLabel(zone and RoutingZone(zone, routeButton.key) and "Stop Route" or "Route This Zone")
        if zone then
            routeButton:Show()
        else
            routeButton:Hide()
        end
    end
    return routeButton
end

NS.On("QGPS_ROUTE_CHANGED", function()
    if routeButton and WorldMapFrame:IsShown() then
        P.RouteButton(NS.Spawns.MapArea(GetCurrentMapAreaID(), GetCurrentMapDungeonLevel()), GetCurrentMapAreaID())
    end
end)

-- What the last draw had to go on, for /qgps debug map
P.lastDraw = { classified = 0, objectives = 0, givers = 0, used = 0 }

function P.Draw()
    if not mapClick then
        mapClick = WorldMapButton:GetScript("OnClick") or function() end
        WorldMapButton:SetScript("OnClick", P.MapClick)
    end
    local lastUsed = used
    used = 0
    local s = Settings()
    local mapId = GetCurrentMapAreaID()
    local floor = GetCurrentMapDungeonLevel()
    local area = NS.Spawns.MapArea(mapId, floor)
    local zoomedOut = not area or area[2] == 0
    takesMouse = not zoomedOut
    P.RouteButton(area, mapId)
    local d = P.lastDraw
    d.mapId, d.mapName, d.objectives, d.givers, d.classified = mapId, area and area[8], 0, 0, 0
    d.drawn = s.enabled and (area or P.IsWorldMap()) and NS.Spawns.Placeable(mapId, floor)
        and (s.zoomedOut or not zoomedOut)
    if d.drawn then
        P.Classified()
        d.kinds = d.kinds or {}
        for k in pairs(d.kinds) do
            d.kinds[k] = 0
        end
        for _, kind in pairs(classified) do
            d.classified = d.classified + 1
            d.kinds[kind] = (d.kinds[kind] or 0) + 1
        end
        d.level, d.rewarded = NS.Player.state.level, 0
        for _ in pairs(NS.Player.state.rewarded) do
            d.rewarded = d.rewarded + 1
        end
        local w, h = WorldMapButton:GetWidth(), WorldMapButton:GetHeight()
        local size = 16 * (s.scale or 1)
        local state = NS.Player.state
        -- InstanceGPS's boss rings, looked up now (it may load after QuestGPS, or not at all)
        local igps = type(_G.InstanceGPS) == "table" and _G.InstanceGPS.API
        bossCount = igps and (igps.version or 0) >= 1 and igps.BossMarks(bossMarks) or 0
        if s.mapObjectives then
            local marks = Gather(function(a, key)
                return NS.Objectives.Collect(state, a, key, state.events, s.trackedOnly)
            end, mapId, area)
            table.sort(marks, function(a, b) return a.kind > b.kind end)
            d.objectives = #marks
            local edge = NS.MarkerEdge()
            for _, pin in ipairs(marks) do
                local look, c = OBJECTIVE_LOOK[pin.kind], NS.MarkerColor(pin.qid)
                local grow = NS.Tracker.IsFocused(pin) and 1.5 or 1
                Place(pin, w, h, size * look[2] * grow, look[1], false, c[1], c[2], c[3], 1 + 2 * P.Layer(pin),
                    ShowObjectiveTooltip, nil, edge)
            end
        end
        -- Givers by P.Layer, and within one the important kinds last so they sit on top
        local pins = Gather(function(a, key) return M.Collect(classified, a, key, state.events, "map") end, mapId,
            area)
        table.sort(pins, function(a, b) return a.kind > b.kind end)
        d.givers = #pins
        for _, pin in ipairs(pins) do
            local look = LOOK[pin.kind]
            local grow = NS.Tracker.IsFocused(pin) and 1.5 or 1
            Place(pin, w, h, size * grow, look[1], look[2], look[3], look[4], look[5], 1 + 2 * P.Layer(pin, true),
                ShowTooltip, P.GiverRing(pin))
        end
    end
    d.used = used
    for i = used + 1, lastUsed do
        pool[i]:Hide()
    end
    for i = 1, used do
        local f = pool[i]
        if P.Tooltip():IsOwned(f) then
            f:GetScript("OnEnter")(f)
        end
    end
end

-- State changes come in bursts (QUEST_LOG_UPDATE fires several times): redraw once they settle
local pending = 0
local timer = CreateFrame("Frame")
timer:Hide()
timer:SetScript("OnUpdate", NS.Timed(function(self, elapsed)
    pending = pending - elapsed
    if pending <= 0 then
        self:Hide()
        if WorldMapFrame:IsShown() then
            P.Draw()
        end
    end
end))

local function Soon()
    pending = 0.3
    timer:Show()
end

NS.On("QGPS_DB_READY", function()
    NS.db.markers = NS.db.markers or {}
    for k, v in pairs(M.defaults) do
        if NS.db.markers[k] == nil then
            NS.db.markers[k] = v
        end
    end
end)

-- What the markers depend on, as a string: the level, quests turned in, each quest in the log with its status and
-- which objectives are done, running events, skills, each reputation's step (not its points: every kill in Felwood
-- raises Timbermaw Hold's without changing what's offered; NS.Availability.RepStep), and what's been done this day,
-- week and month. An objective's count going up changes none of it. Built only when the state changes, never while
-- idle. The route plans again only when this changes (QGPS_MARKERS_CHANGED).
local NONE = {}
local keyParts, keyIds = {}, {}
local function SortedKeys(t)
    for i = #keyIds, 1, -1 do keyIds[i] = nil end
    for k in pairs(t or {}) do keyIds[#keyIds + 1] = k end
    table.sort(keyIds)
    return keyIds
end
local function Count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end
-- `noDone`: without which objectives are done, what the quests' classes (NS.Markers.Classify) depend on
function P.StateKey(state, noDone)
    for i = #keyParts, 1, -1 do keyParts[i] = nil end
    keyParts[1] = state.level or 0
    keyParts[2] = Count(state.rewarded)
    for _, field in ipairs({ "dailyDone", "weeklyDone", "monthlyDone", "seasonalDone" }) do
        keyParts[#keyParts + 1] = Count(state[field])
    end
    for _, id in ipairs(SortedKeys(state.log)) do
        local done = ""
        for _, line in ipairs(not noDone and state.objectives and state.objectives[id] or NONE) do
            done = done .. (line.done and "d" or "-")
        end
        keyParts[#keyParts + 1] = id .. ":" .. tostring(state.log[id]) .. done
    end
    for _, id in ipairs(SortedKeys(state.events)) do
        keyParts[#keyParts + 1] = "e" .. tostring(id)
    end
    for _, id in ipairs(SortedKeys(state.skills)) do
        keyParts[#keyParts + 1] = "s" .. id .. "=" .. tostring(state.skills[id])
    end
    -- reputation only where it turns some quest's verdict, and which of two rival factions leads (NS.Router.RivalSide)
    for _, id in ipairs(SortedKeys(state.rep)) do
        keyParts[#keyParts + 1] = "r" .. id .. "=" .. NS.Availability.RepStep(id, state.rep[id])
    end
    for faction, rivals in pairs(NS.Data.repRivals or NONE) do
        for _, other in ipairs(rivals) do
            keyParts[#keyParts + 1] = not NS.Router.RivalLeads(faction, other, state.rep) and ("v" .. faction) or nil
        end
    end
    return table.concat(keyParts, ",")
end

-- A quest log update (several come with every kill) works the markers out again only when what they depend on
-- changed: reworking every quest's availability, and the route after it, takes a noticeable moment
-- An objective finished changes the markers but not which quests are offered: the quests aren't classified again
-- (~56 ms over every quest), the markers only redrawn
local stateKey, classKey
NS.On("QGPS_STATE_CHANGED", function()
    local state = NS.Player.state
    local key, class = P.StateKey(state), P.StateKey(state, true)
    if class ~= classKey then
        stateKey, classKey = key, class
        P.Invalidate()
    elseif key ~= stateKey then
        stateKey = key
        NS.Fire("QGPS_MARKERS_CHANGED")
    end
    Soon()
end)

NS.On("QGPS_FOCUS_CHANGED", function()
    NS.Fire("QGPS_MARKERS_CHANGED")
    Soon()
end)

-- a new route can mark a quest it plans before it's taken
NS.On("QGPS_ROUTE_CHANGED", function()
    Soon()
end)

NS.On("WORLD_MAP_UPDATE", function()
    if WorldMapFrame:IsShown() then
        P.Draw()
    end
end)

NS.On("PLAYER_LOGIN", function()
    WorldMapButton:HookScript("OnSizeChanged", Soon)
end)
