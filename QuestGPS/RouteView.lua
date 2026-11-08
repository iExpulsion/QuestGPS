local _, NS = ...

-- Shows the route: the arrow (the route's next stop, or the focused quest's nearest objective when no route is
-- running), dots toward the next stops on the minimap, and the route on the world map with numbered stops

local R, RT = NS.Route, NS.Router
local STATUS = NS.STATUS

local RV = {}
NS.RouteView = RV

RV.defaults = { arrow = true }
local MINIMAP_STOPS = 4

local arrow, minimapPath, mapPath
local px, py, pmap, pkey
local target

-- What the arrow points at now: { x, y, radius, title, place, left } or nil
function RV.Target(state, x, y, map)
    local t
    if RT.active then
        local s, left = RT.Next()
        if s then
            local tx, ty = s.x, s.y
            -- inside a camp, point at the nearest of its spawns
            if s.points and R.Distance(x, y, s.x, s.y) < s.radius + 40 then
                local best
                for i = 1, #s.points, 2 do
                    local d = R.Distance(x, y, s.points[i], s.points[i + 1])
                    if not best or d < best then
                        best, tx, ty = d, s.points[i], s.points[i + 1]
                    end
                end
            end
            t = { x = tx, y = ty, radius = s.kind == "objective" and 10 or s.radius, title = s.label, place = s.place,
                left = left, stop = s }
        else
            t = { done = true }
        end
    elseif NS.Tracker.focus and map then
        local qid = NS.Tracker.focus
        local pts = NS.Tracker.Points(state, qid, map)
        local best, bx, by
        for i = 1, #pts, 2 do
            local d = R.Distance(x, y, pts[i], pts[i + 1])
            if not best or d < best then
                best, bx, by = d, pts[i], pts[i + 1]
            end
        end
        local entry = state.entries[qid]
        if bx then
            t = { x = bx, y = by, radius = 10, title = entry and entry.title or "",
                place = state.log[qid] == STATUS.COMPLETE and "turn-in" or nil }
        end
    end
    return t
end

local function ArrowText(t, dist)
    local hint = ""
    if t.left then
        hint = (t.place and t.stop and t.stop.kind ~= "objective") and ("at " .. t.place) or ""
        hint = hint .. (hint ~= "" and "  " or "") .. ("|cffaaaaaa%d left|r"):format(t.left)
    elseif t.place then
        hint = t.place
    end
    return t.title, R.FormatDistance(dist), hint
end

local sincePosition, sinceMinimap = 1, 1
local pathPoints, pathCount = {}, 0
local drawnX, drawnY, drawnFacing, drawnCount
local function Tick(_, elapsed)
    sincePosition, sinceMinimap = sincePosition + elapsed, sinceMinimap + elapsed
    px, py, pmap, pkey = NS.Position.Player()
    if sincePosition >= 0.2 then
        sincePosition = 0
        target = px and RV.Target(NS.Player.state, px, py, pmap)
    end
    local show = NS.db.routeView.arrow and target ~= nil
    if show then
        arrow:Show()
        if target.done then
            arrow:Idle()
            arrow:SetText("Route done", "", "Right-click to stop")
        elseif px then
            local facing = GetPlayerFacing() or 0
            local dist = R.Distance(px, py, target.x, target.y)
            arrow:Point(px, py, facing, target.x, target.y, dist <= target.radius)
            arrow:SetText(ArrowText(target, dist))
        end
    else
        arrow:Hide()
    end
    local pts = pathPoints
    if sinceMinimap >= 0.1 then
        sinceMinimap = 0
        pathCount, drawnCount = 0, nil
        if RT.active and px and NS.db.markers.minimap then
            pathCount = 2
            local state, shown = NS.Player.state, 0
            for _, s in ipairs(RT.route) do
                if shown < MINIMAP_STOPS and not RT.skipped[s.key] and not RT.IsDone(s, state) then
                    shown = shown + 1
                    pts[pathCount + 1], pts[pathCount + 2], pathCount = s.x, s.y, pathCount + 2
                end
            end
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
end

------------------------------------------------------------------------ world map

local pins = {}

local function PinOnEnter(self)
    local tip = NS.MapPins.Tooltip()
    tip:SetOwner(self, "ANCHOR_RIGHT")
    for i = 1, self.count do
        local s = self.stops[i]
        tip:AddLine(self.orders[i] .. ". " .. s.label, 1, 1, 1)
        if s.place and s.place ~= (self.stops[i + 1] or {}).place then
            tip:AddLine(s.place, 0.8, 0.8, 0.8)
        end
    end
    NS.MapPins.FillUnderMouse(tip, true)
    tip:Show()
end

-- Stops this close together on the map share one ring
local SHARED_PIXELS = 10

local function Pin(i)
    local p = pins[i]
    if not p then
        p = CreateFrame("Button", nil, mapPath.frame)
        p:SetSize(18, 18)
        p:SetFrameLevel(mapPath.frame:GetFrameLevel() + 3)
        p.ring = p:CreateTexture(nil, "ARTWORK")
        p.ring:SetAllPoints()
        p.ring:SetTexture(R.MEDIA .. "Ring")
        p.num = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        p.num:SetPoint("CENTER")
        p.stops, p.orders = {}, {}
        p:SetScript("OnEnter", PinOnEnter)
        p:SetScript("OnLeave", function() NS.MapPins.Tooltip():Hide() end)
        pins[i] = p
    end
    return p
end

-- The ring among the first `used` already placed within SHARED_PIXELS of a map point
function RV.PinAt(used, sx, sy)
    for i = 1, used do
        local p = pins[i]
        local dx, dy = p.sx - sx, p.sy - sy
        if dx * dx + dy * dy <= SHARED_PIXELS * SHARED_PIXELS then
            return p
        end
    end
    return nil
end

function RV.DrawMap()
    local used = 0
    local key = GetCurrentMapAreaID()
    if RT.active and RT.area and key == RT.mapKey and GetCurrentMapDungeonLevel() == 0 then
        local area, state = RT.area, NS.Player.state
        local pts, n = {}, 0
        local x, y
        if px then
            x, y = NS.Spawns.ToZone(area, px, py)
        end
        if x then
            pts[1], pts[2], n = x, y, 2
        end
        local w, h = WorldMapButton:GetWidth(), WorldMapButton:GetHeight()
        local order = 0
        for _, s in ipairs(RT.route) do
            if not RT.skipped[s.key] and not RT.IsDone(s, state) then
                local zx, zy = NS.Spawns.ToZone(area, s.x, s.y)
                if zx then
                    pts[n + 1], pts[n + 2], n = zx, zy, n + 2
                    order = order + 1
                    local sx, sy = zx * w, zy * h
                    local p = RV.PinAt(used, sx, sy)
                    if p then
                        p.count = p.count + 1
                        p.num:SetText(p.orders[1] .. "+")
                    else
                        used = used + 1
                        p = Pin(used)
                        p.count, p.sx, p.sy = 1, sx, sy
                        p.stop, p.order = s, order
                        p.num:SetText(order)
                        p.ring:SetVertexColor(order == 1 and 1 or 0.9, order == 1 and 0.82 or 0.6, order == 1 and 0.1 or 0.2)
                        p:SetFrameLevel(mapPath.frame:GetFrameLevel() + 3)
                        p:ClearAllPoints()
                        p:SetPoint("CENTER", WorldMapButton, "TOPLEFT", sx, -sy)
                        p:Show()
                    end
                    p.stops[p.count], p.orders[p.count] = s, order
                end
            end
        end
        mapPath:Draw(pts, n)
    else
        mapPath:Clear()
    end
    for i = used + 1, #pins do
        pins[i]:Hide()
    end
end

------------------------------------------------------------------------ setup

NS.On("QGPS_DB_READY", function()
    NS.db.routeView = NS.db.routeView or {}
    for k, v in pairs(RV.defaults) do
        if NS.db.routeView[k] == nil then
            NS.db.routeView[k] = v
        end
    end
end)

NS.On("PLAYER_LOGIN", function()
    arrow = R.NewArrow({
        name = "QuestGPSArrow",
        position = NS.db.routeView.position,
        locked = function() return NS.db.tracker.locked end,
        onMoved = function(pos) NS.db.routeView.position = pos end,
        onMenu = function()
            if RT.active and target and not target.done then
                RT.Skip()
            elseif RT.active then
                RT.Stop()
            else
                NS.Tracker.SetFocus(nil)
            end
        end,
        onTooltip = function(tip)
            tip:AddLine("QuestGPS")
            if RT.active then
                tip:AddLine("Right-click: skip this stop", 1, 1, 1)
            else
                tip:AddLine("Right-click: stop pointing at this quest", 1, 1, 1)
            end
            tip:AddLine("Drag to move.", 0.8, 0.8, 0.8)
        end,
    })
    minimapPath = R.NewMinimapPath()
    mapPath = R.NewMapPath(WorldMapButton)
    RV.arrow = arrow
    local driver = CreateFrame("Frame")
    driver:SetScript("OnUpdate", Tick)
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
    sincePosition = 1
    if WorldMapFrame:IsShown() and mapPath then
        RV.DrawMap()
    end
end)
NS.On("QGPS_FOCUS_CHANGED", function()
    sincePosition = 1
end)
NS.On("WORLD_MAP_UPDATE", function()
    if WorldMapFrame:IsShown() and mapPath then
        RV.DrawMap()
    end
end)
