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
    [K.COMPLETE] = "ready to turn in",
    [K.UNFINISHED] = "in progress",
    [K.REPEATABLE] = "repeatable",
}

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

local function ShowTooltip(self)
    local pin = self.pin
    local tip = WorldMapTooltip
    local level = NS.Player.state.level
    tip:SetOwner(self, "ANCHOR_RIGHT")
    tip:AddLine(M.GiverName(pin), 1, 1, 1)
    for _, id in ipairs(SortedQuests(pin)) do
        local q, kind = NS.Data.quests[id], pin.quests[id]
        local ql = M.QuestLevel(q, level)
        local color = GetQuestDifficultyColor(ql)
        local note = kind == K.UPCOMING and ("level " .. q[Q.MIN_LEVEL]) or NOTE[kind]
        local text = ("[%d] %s"):format(ql, q[Q.NAME]) .. (note and (" |cff999999(" .. note .. ")|r") or "")
        tip:AddLine(text, color.r, color.g, color.b)
    end
    tip:Show()
end

local function HideTooltip()
    WorldMapTooltip:Hide()
end

local function NewPin()
    local f = CreateFrame("Button", nil, WorldMapButton)
    f:SetFrameLevel(WorldMapButton:GetFrameLevel() + 5)
    f.icon = f:CreateTexture(nil, "OVERLAY")
    f.icon:SetAllPoints()
    f:SetScript("OnEnter", ShowTooltip)
    f:SetScript("OnLeave", HideTooltip)
    return f
end

local function Place(pin, w, h, size)
    used = used + 1
    local f = pool[used]
    if not f then
        f = NewPin()
        pool[used] = f
    end
    local look = LOOK[pin.kind]
    f.pin = pin
    f:SetSize(size, size)
    f:ClearAllPoints()
    f:SetPoint("CENTER", WorldMapButton, "TOPLEFT", pin.x * w, -pin.y * h)
    f.icon:SetTexture(look[1])
    f.icon:SetDesaturated(look[2])
    f.icon:SetVertexColor(look[3], look[4], look[5])
    f:Show()
end

-- Rework which quests to mark after the character's state changed
function P.Invalidate()
    classified = nil
end

function P.Draw()
    for i = 1, used do
        pool[i]:Hide()
    end
    used = 0
    local s = Settings()
    local mapId = GetCurrentMapAreaID()
    local area = NS.Spawns.MapArea(mapId)
    if s.enabled and area and GetCurrentMapDungeonLevel() == 0 then
        if not classified then
            classified = M.Classify(NS.Player.state, {
                greenRange = GetQuestGreenRange(), low = s.low, upcomingLevels = s.upcomingLevels,
                unfinished = s.unfinished,
            })
        end
        local w, h = WorldMapButton:GetWidth(), WorldMapButton:GetHeight()
        -- Draw the important kinds last so they sit on top
        local pins = M.Collect(classified, area, mapId, NS.Player.state.events)
        table.sort(pins, function(a, b) return a.kind > b.kind end)
        local size = 16 * (s.scale or 1)
        for _, pin in ipairs(pins) do
            Place(pin, w, h, size)
        end
    end
end

-- State changes come in bursts (QUEST_LOG_UPDATE fires several times): redraw once they settle
local pending = 0
local timer = CreateFrame("Frame")
timer:Hide()
timer:SetScript("OnUpdate", function(self, elapsed)
    pending = pending - elapsed
    if pending <= 0 then
        self:Hide()
        if WorldMapFrame:IsShown() then
            P.Draw()
        end
    end
end)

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

NS.On("QGPS_STATE_CHANGED", function()
    P.Invalidate()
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
