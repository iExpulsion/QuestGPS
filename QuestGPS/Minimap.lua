local _, NS = ...

-- The world map's giver, turn-in and objective markers, on the minimap

local MM = {}
NS.Minimap = MM

local sin, cos, abs = math.sin, math.cos, math.abs

-- Minimap diameter in yards per zoom level, indoors and outdoors
MM.INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
MM.OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 6, 200, 133 + 1 / 3 }
-- Objective spawns closer than this (yards) share a minimap marker; the world map's clusters span a zone's share
-- (Objectives.CELL), too wide at minimap scale, where they put a marker between spawns with nothing there
MM.SPAWN_MERGE = 4

-- World point -> pixels from the minimap's center (x right, y up). With rotation on, the map turns
-- so the way the player faces is up.
function MM.Screen(px, py, wx, wy, scale, c, s)
    local east, north = py - wy, wx - px
    return (east * c + north * s) * scale, (north * c - east * s) * scale
end

function MM.Inside(sx, sy, radius, margin, square)
    local r = radius - margin
    return square and (abs(sx) <= r and abs(sy) <= r) or (sx * sx + sy * sy <= r * r)
end

local frame = CreateFrame("Frame", "QuestGPSMinimap", Minimap)
frame:SetAllPoints(Minimap)
frame:SetFrameLevel(Minimap:GetFrameLevel() + 5)
-- The markers sit a frame deeper: minimap button collectors and skinners (DragonUI's) take the Buttons on the
-- minimap and on its child frames for launcher icons, and resized, faded and retextured the markers
local layer = CreateFrame("Frame", nil, frame)
layer:SetAllPoints(frame)

-- Markers for the player's zone, in world yards: { wx, wy, texture, desaturated, r, g, b, size, pin, giver }
local marks, markCount = {}, 0
local builtFor, dirty = nil, true
local pool, used = {}, 0
local px, py

local function ShowTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    if self.giver then
        NS.MapPins.FillGiver(GameTooltip, self.pin)
    else
        NS.MapPins.FillObjective(GameTooltip, self.pin)
    end
    GameTooltip:Show()
end

local function HideTooltip()
    GameTooltip:Hide()
end

local function Mark(area, pin, look, giver, size)
    markCount = markCount + 1
    local m = marks[markCount]
    if not m then
        m = {}
        marks[markCount] = m
    end
    m.wx, m.wy = NS.Position.ToWorld(area, pin.x, pin.y)
    m.texture, m.desaturated, m.pin, m.giver = look[1], giver and look[2] or false, pin, giver
    size = NS.Tracker.IsFocused(pin) and size * 1.5 or size
    m.ring = giver and NS.MapPins.GiverRing(pin) or nil
    if giver then
        m.r, m.g, m.b, m.size = look[3], look[4], look[5], size
    else
        local c = NS.MarkerColor(pin.qid)
        m.r, m.g, m.b, m.size = c[1], c[2], c[3], size * look[2]
    end
    m.edge = not giver and NS.MarkerEdge()
    m.layer = NS.MapPins.Layer(pin, giver)
end

local function Build(key)
    markCount = 0
    local s = NS.db.markers
    local area = NS.Spawns.MapArea(key)
    if s.enabled and s.minimap and area then
        local state = NS.Player.state
        local P = NS.MapPins
        local size = 12 * (s.minimapScale or 1)
        if s.miniObjectives then
            local cell = MM.SPAWN_MERGE / math.max(abs(area[4] - area[5]), 1)
            for _, pin in ipairs(NS.Objectives.Collect(state, area, key, state.events, s.trackedOnly, cell)) do
                Mark(area, pin, P.OBJECTIVE_LOOK[pin.kind], false, size)
            end
        end
        for _, pin in ipairs(NS.Markers.Collect(P.Classified(), area, key, state.events, "mini")) do
            Mark(area, pin, P.LOOK[pin.kind], true, size)
        end
    end
    builtFor, dirty = key, false
end

local function Button()
    used = used + 1
    local b = pool[used]
    if not b then
        b = CreateFrame("Button", nil, layer)
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetAllPoints()
        b.edge = b:CreateTexture(nil, "BORDER")
        b.edge:SetPoint("CENTER")
        b.edge:SetVertexColor(0, 0, 0)
        b.ring = b:CreateTexture(nil, "ARTWORK")
        b.ring:SetTexture("Interface\\AddOns\\QuestGPS\\Media\\Ring")
        b.ring:SetPoint("CENTER")
        b:SetScript("OnEnter", ShowTooltip)
        b:SetScript("OnLeave", HideTooltip)
        pool[used] = b
    end
    return b
end

-- The client doesn't say whether the minimap uses its indoor or outdoor zoom: change the other zoom
-- setting for a moment and see which one the minimap follows (as InstanceGPS does)
local indoors, checking = false, false
local placedX, placedY, placedFacing, placedZoom, placedWidth
local function CheckIndoors()
    if not checking then
        checking = true
        local zoom = Minimap:GetZoom()
        if GetCVar("minimapZoom") == GetCVar("minimapInsideZoom") then
            Minimap:SetZoom(zoom < 2 and zoom + 1 or zoom - 1)
        end
        indoors = tonumber(GetCVar("minimapZoom")) ~= Minimap:GetZoom()
        Minimap:SetZoom(zoom)
        checking = false
        placedX = nil
    end
end

function MM.Place()
    local lastUsed = used
    used = 0
    if px then
        local width = frame:GetWidth()
        local diameter = (indoors and MM.INDOOR or MM.OUTDOOR)[Minimap:GetZoom()] or 300
        local scale, radius = width / diameter, width / 2
        local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
        local c, s = 1, 0
        if GetCVar("rotateMinimap") == "1" then
            local facing = GetPlayerFacing() or 0
            c, s = cos(facing), sin(facing)
        end
        -- stacked by NS.MapPins.Layer, as on the world map
        for i = 1, markCount do
            local m = marks[i]
            local sx, sy = MM.Screen(px, py, m.wx, m.wy, scale, c, s)
            if MM.Inside(sx, sy, radius, m.size / 2, square) then
                local b = Button()
                b.pin, b.giver = m.pin, m.giver
                b:SetFrameLevel(frame:GetFrameLevel() + m.layer)
                b:SetSize(m.size, m.size)
                b:ClearAllPoints()
                b:SetPoint("CENTER", frame, "CENTER", sx, sy)
                b.icon:SetTexture(m.texture)
                b.icon:SetDesaturated(m.desaturated)
                b.icon:SetVertexColor(m.r, m.g, m.b)
                NS.MapPins.SetRing(b, m.size, m.ring)
                NS.MapPins.SetEdge(b, m.size, m.texture, m.edge)
                b:Show()
            end
        end
    end
    for i = used + 1, lastUsed do
        pool[i]:Hide()
    end
end

-- Position and placement every frame so markers glide; placement only when something moved
function MM.Tick()
    local x, y, _, key = NS.Position.Player()
    px, py = x, y
    local rebuilt = key and (dirty or key ~= builtFor)
    if rebuilt then
        Build(key)
    end
    local facing = GetCVar("rotateMinimap") == "1" and (GetPlayerFacing() or 0) or 0
    local zoom, width = Minimap:GetZoom(), frame:GetWidth()
    if rebuilt or px ~= placedX or py ~= placedY or facing ~= placedFacing or zoom ~= placedZoom
        or width ~= placedWidth then
        placedX, placedY, placedFacing, placedZoom, placedWidth = px, py, facing, zoom, width
        MM.Place()
    end
end
MM.frame = frame
frame:SetScript("OnUpdate", NS.Timed(MM.Tick))

-- A new route can mark a quest it plans before it's taken (NS.Router.PlannedQuests), and with Only Tracked Quests a
-- route changes which of the log's are marked, as tracking one does (the game restores the tracked list after a
-- /reload, once the markers were built without it): only a change in those builds the markers again; the focused
-- quest's plan reports a change on most kills, and each build made ~45 KB. Two tables swapped, so comparing makes no
-- garbage.
local planned, plannedBefore = {}, {}
local function CheckQuests()
    for k in pairs(plannedBefore) do
        plannedBefore[k] = nil
    end
    planned, plannedBefore = plannedBefore, planned
    local state = NS.Player.state
    NS.Router.PlannedQuests(state, planned)
    if NS.db and NS.db.markers and NS.db.markers.trackedOnly then
        for qid in pairs(state.log) do
            planned[qid] = NS.Router.MarkersShown(state, qid) or nil
        end
    end
    local same = true
    for qid in pairs(planned) do
        same = same and plannedBefore[qid] == true
    end
    for qid in pairs(plannedBefore) do
        same = same and planned[qid] == true
    end
    dirty = dirty or not same
end
NS.On("QGPS_ROUTE_CHANGED", CheckQuests)
NS.On("QGPS_STATE_CHANGED", CheckQuests)
-- Makes the markers again on the next tick (a setting changed how they look)
function MM.Redraw()
    dirty = true
end
NS.On("QGPS_MARKERS_CHANGED", MM.Redraw)
NS.On("MINIMAP_UPDATE_ZOOM", CheckIndoors)
NS.On("ZONE_CHANGED_INDOORS", CheckIndoors)
NS.On("PLAYER_ENTERING_WORLD", CheckIndoors)
