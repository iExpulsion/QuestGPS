local _, NS = ...

-- The Zone Quests window: every quest of a zone (NS.ZoneQuests), in a sidebar of groups (In Progress, Available,
-- Repeatable, Upcoming, Unavailable, Completed) beside a sortable table of the chosen group's quests. Pick another
-- zone with the continent and zone menus on its title bar.

local S = NS.Style
local C = S.colors
local Q = NS.Q
local ZQ = NS.ZoneQuests

local ZF = {}
NS.ZoneQuestsFrame = ZF

local W, H, TITLE_H, NAV_W, NAV_H = 600, 440, 30, 150, 26
local CONTINENTS = {
    { value = 1, text = "Kalimdor" }, { value = 0, text = "Eastern Kingdoms" },
    { value = 530, text = "Outland" }, { value = 571, text = "Northrend" },
}

local frame
local shownMap, shownZone, shownGroup

local function ContinentName(map)
    for _, c in ipairs(CONTINENTS) do
        if c.value == map then
            return c.text
        end
    end
    return ""
end

local function ZoneName(map, zone)
    for _, z in ipairs(ZQ.Zones(map)) do
        if z.zone == zone then
            return z.name
        end
    end
    return ""
end

-- The world map turned to a zone, by its AreaTable ID
local function ShowZoneMap(zone)
    local key
    for id, area in pairs(NS.Data.maps) do
        if area[2] == zone then
            key = id + 1
        end
    end
    local zoom = key and NS.TrackerFrame.MapZoom(key)
    ShowUIPanel(WorldMapFrame)
    if zoom then
        SetMapZoom(zoom[1], zoom[2])
    end
end

local function Tooltip(tip, item)
    local q = NS.Data.quests[item.id]
    tip:AddLine(item.name, item.color[1], item.color[2], item.color[3])
    tip:AddLine(q[Q.LEVEL] == -1 and ("Scales to your level, from level %d"):format(q[Q.MIN_LEVEL] or 0)
        or ("Level %d, from level %d"):format(q[Q.LEVEL] or 0, q[Q.MIN_LEVEL] or 0), 1, 1, 1)
    for _, npc in ipairs(q[Q.START_NPCS] or {}) do
        local rec = NS.Data.npcs[npc]
        if rec then
            tip:AddLine("Given by " .. rec[1], 0.8, 0.8, 0.8)
        end
    end
    local _, reason = NS.Availability.CanTake(NS.Player.state, item.id)
    if item.group == "unavailable" and reason then
        tip:AddLine("It " .. NS.Availability.REASON_TEXT[reason] .. ".", 1, 0.5, 0.4, true)
    end
    tip:AddLine("Click to show the zone's map.", 0.6, 0.6, 0.6)
end

local function Cell(item, key)
    local text, color
    if key == "level" then
        text, color = item.levelText, C.muted
    elseif key == "name" then
        text, color = item.name, item.color
    else
        text, color = item.note, C.muted
    end
    return text, color
end

-- Sorted by the table's column, then by level and name
local sortKey, sortDesc = "level", false
local function Sort(items)
    table.sort(items, function(a, b)
        local x, y = a[sortKey], b[sortKey]
        local lt
        if x ~= y then
            lt = x < y
            if sortDesc then lt = not lt end
        else
            lt = a.level ~= b.level and a.level < b.level or (a.level == b.level and a.name < b.name)
        end
        return lt
    end)
end

-- The status column names what it shows for the group, and goes when there's nothing to show
local NOTE_LABEL = { upcoming = "Opens At", unavailable = "Why" }

-- Draws the shown zone: the groups' counts in the sidebar and the chosen group's quests in the table
function ZF.Refresh()
    if frame and frame:IsShown() and shownZone then
        local state = NS.Player.state
        local groups = ZQ.ForZone(state, shownZone)
        for _, b in ipairs(frame.nav) do
            b.label:SetText(("%s  %s"):format(b.title, S.Hex(C.muted, #groups[b.key])))
            b:SetSelected(b.key == shownGroup)
        end
        local items = {}
        for _, id in ipairs(groups[shownGroup] or {}) do
            local q = NS.Data.quests[id]
            -- a level of -1 scales to whoever takes it: "Any", sorted first, with no difficulty color
            local scales = (q[Q.LEVEL] or 0) < 0
            local level = scales and 0 or (q[Q.LEVEL] or 0)
            local d = GetQuestDifficultyColor(level)
            items[#items + 1] = { id = id, group = shownGroup, level = level, levelText = scales and "Any" or level,
                name = q[Q.NAME], note = ZQ.Note(state, id, shownGroup),
                color = scales and C.text or { d.r, d.g, d.b } }
        end
        Sort(items)
        frame.table:SetColumnShown("note", NOTE_LABEL[shownGroup] ~= nil)
        frame.table:SetColumnLabel("note", NOTE_LABEL[shownGroup] or "")
        frame.table:SetItems(items, "No quests here.", true)
        frame.zoneMenu:SetText(ZoneName(shownMap, shownZone))
        frame.continentMenu:SetText(ContinentName(shownMap))
    end
end

local function ZoneOptions(map)
    local options = {}
    for _, z in ipairs(ZQ.Zones(map)) do
        options[#options + 1] = { value = z.zone, text = z.name }
    end
    return options
end

-- Shows a zone (its AreaTable ID) on continent `map`
function ZF.SetZone(map, zone)
    shownMap, shownZone = map, zone
    frame.zoneMenu:SetOptions(ZoneOptions(map))
    ZF.Refresh()
end

local function SetContinent(map)
    local zones = ZQ.Zones(map)
    ZF.SetZone(map, zones[1] and zones[1].zone)
end

local function Create()
    S.RefreshFonts()
    local edge = S.metrics.edge
    local f = CreateFrame("Frame", "QuestGPSZoneQuests", UIParent)
    frame = f
    ZF.frame = f
    f:SetSize(W + 2 * edge, H + 2 * edge)
    f:SetFrameStrata("MEDIUM")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    NS.PixelScale(f)
    local p = NS.db.zoneQuestsPoint
    if p then
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        S.PlaceWindow(f)
    end
    NS.SnapPosition(f)
    S.Frame(f, "window")
    tinsert(UISpecialFrames, "QuestGPSZoneQuests")
    f:Hide()

    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", edge, -edge)
    bar:SetPoint("TOPRIGHT", -edge, -edge)
    bar:SetHeight(TITLE_H)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function()
        S.Dismiss()
        f:StartMoving()
    end)
    bar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        NS.SnapPosition(f)
        local point, _, relPoint, x, y = f:GetPoint(1)
        NS.db.zoneQuestsPoint = { point, relPoint, x, y }
    end)
    S.Rule(bar, "BOTTOM")
    local title = S.Text(bar, "normal")
    title:SetPoint("LEFT", S.PAD, 0)
    title:SetText("Zone Quests")
    local close = S.Button(bar, "Close", "ghost", 56, function() f:Hide() end)
    close:SetPoint("RIGHT", -(TITLE_H - S.CONTROL_H) / 2, 0)
    f.zoneMenu = S.Dropdown(bar, 170, function(zone) ZF.SetZone(shownMap, zone) end)
    f.zoneMenu:SetPoint("RIGHT", close, "LEFT", -S.GAP, 0)
    f.continentMenu = S.Dropdown(bar, 140, SetContinent)
    f.continentMenu:SetPoint("RIGHT", f.zoneMenu, "LEFT", -S.GAP, 0)
    f.continentMenu:SetOptions(CONTINENTS)

    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", edge, -edge - TITLE_H)
    side:SetPoint("BOTTOMLEFT", edge, edge)
    side:SetWidth(NAV_W)
    S.Sidebar(side)
    f.nav = {}
    local inset = 1 + S.metrics.navInset
    for i, g in ipairs(ZQ.GROUPS) do
        local b = CreateFrame("Button", nil, side)
        b:SetHeight(NAV_H)
        b:SetPoint("TOPLEFT", inset, -S.GAP - (i - 1) * NAV_H)
        b:SetPoint("TOPRIGHT", -inset, -S.GAP - (i - 1) * NAV_H)
        S.NavEntry(b, g.title)
        b.label:SetPoint("LEFT", 10, 0)
        b.key, b.title = g.key, g.title
        b:SetScript("OnClick", function()
            shownGroup = g.key
            ZF.Refresh()
        end)
        f.nav[i] = b
    end

    local main = CreateFrame("Frame", nil, f)
    main:SetPoint("TOPLEFT", edge + NAV_W, -edge - TITLE_H)
    main:SetPoint("BOTTOMRIGHT", -edge, edge)
    f.table = S.Table.New(main, "QuestGPSZoneQuestsTable", W - NAV_W - 2 * S.PAD, H - TITLE_H - 2 * S.PAD, {
        columns = {
            { key = "level", label = "Level", width = 44, justify = "RIGHT" },
            { key = "name", label = "Quest", width = 200, stretch = true },
            { key = "note", label = "", width = 190, justify = "RIGHT" },
        },
        cell = Cell,
        tooltip = Tooltip,
        onClick = function() ShowZoneMap(shownZone) end,
        onSort = function(key, desc)
            sortKey, sortDesc = key, desc
            ZF.Refresh()
        end,
    })
    f.table.frame:SetPoint("TOPLEFT", S.PAD, -S.PAD)
    f.table:SetSort(sortKey, sortDesc)
    ZF.table = f.table

    f:SetScript("OnShow", function() PlaySound("igCharacterInfoOpen") end)
    f:SetScript("OnHide", function()
        PlaySound("igCharacterInfoClose")
        S.Dismiss()
        f:StopMovingOrSizing()
    end)
    return f
end

-- Opens the window on the zone the player is in (or the first one of its continent with quests)
function ZF.Open()
    frame = frame or Create()
    shownGroup = shownGroup or "available"
    local _, _, map, playerKey = NS.Position.Player()
    local area = playerKey and NS.Spawns.MapArea(playerKey)
    local zone = area and area[2] ~= 0 and ZQ.Index()[area[2]] and area[2]
    frame:Show()
    frame:Raise()
    if zone then
        ZF.SetZone(area[1], zone)
    else
        SetContinent(map or 1)
    end
end

function ZF.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        ZF.Open()
    end
end

NS.On("QGPS_STATE_CHANGED", function() ZF.Refresh() end)
