local _, NS = ...

-- The Zone Quests window: every quest of a zone (NS.ZoneQuests). A search box and the continent and zone pickers
-- along the top; a rail of groups (All, In Progress, Available, Repeatable, Upcoming, Unavailable, Completed, then
-- Skipped and Sides) with
-- their counts beside a sortable table of the chosen group's quests; a status line and the click hint below.

local S = NS.Style
local C = S.colors
local Q = NS.Q
local ZQ = NS.ZoneQuests

local ZF = {}
NS.ZoneQuestsFrame = ZF

local W, H, RAIL_W = 870, 460, 170
local SEARCH_DELAY = 0.15
local ALL = "all"
local CONTINENTS = {
    { value = 1, text = "Kalimdor" }, { value = 0, text = "Eastern Kingdoms" },
    { value = 530, text = "Outland" }, { value = 571, text = "Northrend" },
}
-- What each group's list says when it's empty
local EMPTY = {
    all = "No Quests Here", progress = "No Quests in Progress", available = "Nothing Available Here",
    repeatable = "No Repeatable Quests", upcoming = "No Upcoming Quests", unavailable = "Nothing Unavailable",
    completed = "None Completed Yet", sides = "No Sides to Pick Here", skipped = "Nothing Skipped Here",
}
-- The status column's heading for a group, and no column where there's nothing to say
local NOTE_LABEL = { all = "Status", upcoming = "Opens", unavailable = "Why", sides = "Status", skipped = "Skipped" }
-- The rail's last entries: the zone's quests routes leave out (skipped from the arrow, NS.Router.SkipQuest), planned
-- again by a click, and its quest lines that rule each other out (NS.Sides), a side picked by a click
local SKIPPED, SIDES = "skipped", "sides"
local SKIPPABLE = { progress = true, available = true, upcoming = true }
local HINT = { [SIDES] = "Click: Pick This Side   Right-Click: Decide Later",
    [SKIPPED] = "Click: Plan Again   Right-Click: Focus" }
local QUEST_HINT = "Click: Show on Map   Right-Click: Focus"

ZF.defaults = { group = "available", sortKey = "level", sortDesc = false }

local frame
local shownMap, shownZone

local function Settings()
    return NS.db.zoneQuests
end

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
    return "Pick a Zone"
end

-- The map key of a zone, by its AreaTable ID
local function ZoneKey(zone)
    local key
    for id, area in pairs(NS.Data.maps) do
        if area[2] == zone then
            key = id + 1
        end
    end
    return key
end

-- The world map turned to a zone, by its AreaTable ID
local function ShowZoneMap(zone)
    local key = ZoneKey(zone)
    local zoom = key and NS.TrackerFrame.MapZoom(key)
    ShowUIPanel(WorldMapFrame)
    if zoom then
        SetMapZoom(zoom[1], zoom[2])
    end
end

-- Whether the quest is focused, itself or as the goal of the chain focused
local function Focused(id)
    return NS.Tracker.focus == id or NS.Tracker.goal == id
end

-- Right-click focuses a quest the arrow can lead to, an Upcoming one by the first quest of its chain the arrow can
-- lead to, or stops focusing it; it does nothing for the others
function ZF.ToggleFocus(id)
    local T = NS.Tracker
    local step = NS.ZoneQuests.FirstStep(NS.Player.state, id)
    if Focused(id) then
        T.SetFocus(nil)
    elseif step then
        T.SetFocus(step, id)
    end
end

-- A side's row: its first quests, and what a click does
local function SideTooltip(tip, item)
    local o = item.side.options[item.index]
    tip:AddLine(o.label, unpack(C.heading))
    tip:AddLine(item.side.title, unpack(C.muted))
    for _, id in ipairs(o.starts) do
        local q = NS.Data.quests[id]
        tip:AddLine("Starts with " .. q[Q.NAME], unpack(C.text))
    end
    tip:AddLine(item.picked and "Your side: the others' quests are left off your routes and map."
        or "Picking it drops the others' quests from routes and map, and offers to abandon theirs in your log.",
        C.muted[1], C.muted[2], C.muted[3], true)
    tip:AddLine("Click: Pick This Side", unpack(C.heading))
    tip:AddLine("Right-Click: Decide Later", unpack(C.heading))
end

local function QuestTooltip(tip, item)
    local q = NS.Data.quests[item.id]
    tip:AddLine(item.name, item.color[1], item.color[2], item.color[3])
    tip:AddLine(q[Q.LEVEL] == -1 and ("Scales to your level, from level %d"):format(q[Q.MIN_LEVEL] or 0)
        or ("Level %d, from level %d"):format(q[Q.LEVEL] or 0, q[Q.MIN_LEVEL] or 0), unpack(C.text))
    for _, npc in ipairs(q[Q.START_NPCS] or {}) do
        local rec = NS.Data.npcs[npc]
        if rec then
            tip:AddLine("Given by " .. rec[1], unpack(C.muted))
        end
    end
    -- an item that starts it, and what drops it most often (drop lists are highest chance first)
    for _, starter in ipairs(q[Q.START_ITEMS] or {}) do
        local rec = NS.Data.items[starter]
        if rec then
            local drops, objects = rec[NS.ITEM.DROPS], rec[NS.ITEM.OBJECTS]
            local npc = drops and drops[1] and NS.Data.npcs[drops[1]]
            local obj = not npc and objects and objects[1] and NS.Data.objects[objects[1]]
            local from = npc and (", dropped by %s (%g%%)"):format(npc[1], drops[2])
                or obj and (", found in %s (%g%%)"):format(obj[1], objects[2]) or ""
            tip:AddLine("Starts from " .. rec[1] .. from, unpack(C.muted))
        end
    end
    -- its item only got while another quest is in the log (Baron Aquanis's globe, during Amongst the Ruins)
    for _, g in ipairs(q[Q.START_DURING] or {}) do
        local gq = NS.Data.quests[g]
        if gq then
            tip:AddLine("Only got while " .. gq[Q.NAME] .. " is in your log", unpack(C.muted))
        end
    end
    local _, reason = NS.Availability.CanTake(NS.Player.state, item.id)
    if item.group == "unavailable" and reason then
        tip:AddLine("It " .. NS.Availability.REASON_TEXT[reason] .. ".", C.bad[1], C.bad[2], C.bad[3], true)
    end
    local step = NS.ZoneQuests.FirstStep(NS.Player.state, item.id)
    local opens = step and NS.Player.state.log[step] == nil and NS.Availability.OpensAtLevel(NS.Player.state, step)
    if step and step ~= item.id then
        tip:AddLine("Focusing it leads through " .. NS.Data.quests[step][Q.NAME] .. " first.", unpack(C.muted))
    elseif opens then
        tip:AddLine(("Opens at level %d; focusing it leads to its giver until then."):format(opens), unpack(C.muted))
    end
    if item.skippedBy then
        tip:AddLine(item.skippedBy == item.id and "Skipped: routes leave it and its follow-ups out."
            or ("Skipped with %s: routes leave it out."):format(NS.Data.quests[item.skippedBy][Q.NAME]),
            C.muted[1], C.muted[2], C.muted[3], true)
    end
    tip:AddLine(item.skippedBy and "Click: Plan Again" or "Click: Show on Map", unpack(C.heading))
    if Focused(item.id) then
        tip:AddLine("Right-Click: Stop Focusing", unpack(C.heading))
    elseif step then
        tip:AddLine("Right-Click: Focus", unpack(C.heading))
    end
end

local function Tooltip(tip, item)
    if item.side then
        SideTooltip(tip, item)
    else
        QuestTooltip(tip, item)
    end
end

local function Cell(item, key)
    local text, color
    if key == "level" then
        text, color = item.levelText, C.muted
    elseif key == "name" then
        text, color = item.name, item.color
    elseif key == "type" then
        text, color = item.type, C.muted
    else
        text, color = item.note, C.muted
    end
    return text, color
end

-- Sorted by the table's column, then by level and name
local function Sort(items)
    local key, desc = Settings().sortKey, Settings().sortDesc
    table.sort(items, function(a, b)
        local x, y = a[key], b[key]
        local lt
        if x ~= y then
            lt = x < y
            if desc then lt = not lt end
        else
            lt = a.level ~= b.level and a.level < b.level or (a.level == b.level and a.name < b.name)
        end
        return lt
    end)
end

local function Item(state, id, group)
    local q = NS.Data.quests[id]
    -- a level of -1 scales to whoever takes it: "Any", sorted first, with no difficulty color
    local scales = (q[Q.LEVEL] or 0) < 0
    local level = scales and 0 or (q[Q.LEVEL] or 0)
    local d = GetQuestDifficultyColor(level)
    return { id = id, group = group, level = level, levelText = scales and "Any" or level, name = q[Q.NAME],
        type = ZQ.TypeText(id), note = ZQ.Note(state, id, group), color = scales and C.text or { d.r, d.g, d.b } }
end

-- How far through the zone the character is, beside the Route button: done out of the quests they can finish (not
-- the Unavailable, Repeatable or Skipped ones), a bar, and what's left by group, with how many were skipped after it
local PROGRESS_W = 120
-- The footer row's height, room for the progress line and what's left under it, and the space between the two
local FOOTER_H, LINE_GAP = 36, 5
local LEFT_PARTS = { { "progress", "%d in Progress" }, { "available", "%d Available" }, { "upcoming", "%d Upcoming" } }
function ZF.ShowProgress(groups)
    local skipped = groups[SKIPPED] and #groups[SKIPPED] or 0
    local done, left, parts = #groups.completed, 0, {}
    for _, p in ipairs(LEFT_PARTS) do
        local n = groups[p[1]] and #groups[p[1]] or 0
        left = left + n
        if n > 0 then
            parts[#parts + 1] = p[2]:format(n)
        end
    end
    local finishable = done + left
    frame.status:SetText(finishable > 0 and ("%d of %d Done"):format(done, finishable) or "Nothing to Finish Here")
    frame.progress:SetValue(done, finishable)
    if finishable > 0 then frame.progress:Show() else frame.progress:Hide() end
    frame.percent:SetText(finishable > 0 and ("%d%%"):format(math.floor(done / finishable * 100)) or "")
    frame.left:SetText((left > 0 and (("%d Left: "):format(left) .. table.concat(parts, "  ·  "))
        or (finishable > 0 and "All Done" or ""))
        .. (finishable > 0 and skipped > 0 and ("  ·  %d Skipped"):format(skipped) or ""))
    -- with no line under it, the status sits level with the button
    frame.status:ClearAllPoints()
    if finishable > 0 then
        frame.status:SetPoint("BOTTOMLEFT", frame.route, "RIGHT", S.PAD, LINE_GAP / 2)
    else
        frame.status:SetPoint("LEFT", frame.route, "RIGHT", S.PAD, 0)
    end
end

-- Draws the shown zone: the rail's counts, the chosen group's quests (every group under its heading for All),
-- the pickers and the progress line
function ZF.Refresh(keepScroll)
    if frame and frame:IsShown() and shownZone then
        local state, s = NS.Player.state, Settings()
        local query = (frame.search:GetText() or ""):lower()
        local groups = ZQ.ForZone(state, shownZone)
        -- a quest in progress, available or upcoming that routes leave out is listed under Skipped only, with the
        -- group it came from
        local skippedFrom = {}
        groups[SKIPPED] = {}
        for _, g in ipairs(ZQ.GROUPS) do
            local kept = {}
            for _, id in ipairs(groups[g.key]) do
                if SKIPPABLE[g.key] and NS.Router.QuestSkipped(id) then
                    groups[SKIPPED][#groups[SKIPPED] + 1], skippedFrom[id] = id, g.key
                else
                    kept[#kept + 1] = id
                end
            end
            groups[g.key] = kept
        end
        local lists, counts = {}, { [ALL] = 0 }
        for _, g in ipairs(ZQ.GROUPS) do
            local list = {}
            for _, id in ipairs(groups[g.key]) do
                local item = Item(state, id, g.key)
                if query == "" or item.name:lower():find(query, 1, true) then
                    list[#list + 1] = item
                end
            end
            Sort(list)
            lists[g.key], counts[g.key] = list, #list
            counts[ALL] = counts[ALL] + #list
        end
        -- the zone's sides: a heading for each choice, a row for each side the character could take
        local sides, choices = {}, NS.Sides.InZone(state, shownZone)
        for _, c in ipairs(choices) do
            local _, picked = NS.Sides.State(state, c)
            sides[#sides + 1] = { header = c.title }
            for i, o in ipairs(c.options) do
                if NS.Sides.Open(state, o) then
                    sides[#sides + 1] = { side = c, index = i, picked = picked == i, name = o.label, level = 0,
                        levelText = "", type = "", note = picked == i and "Your Side" or (picked and "Not Picked" or "Undecided"),
                        color = picked == i and C.heading or (picked and C.disabled or C.text) }
                end
            end
        end
        lists[SIDES], counts[SIDES] = sides, #choices
        -- the quests still to do that routes leave out, by the skipped quest each comes after
        local skipped = {}
        for _, id in ipairs(groups[SKIPPED]) do
            local by = NS.Router.SkippedBy(id)
            local item = Item(state, id, skippedFrom[id])
            item.skippedBy = by
            item.note = by == id and "Skipped" or ("After " .. NS.Data.quests[by][Q.NAME])
            if query == "" or item.name:lower():find(query, 1, true) then
                skipped[#skipped + 1] = item
            end
        end
        Sort(skipped)
        lists[SKIPPED], counts[SKIPPED] = skipped, #skipped
        counts[ALL] = counts[ALL] + #skipped
        local shownGroups = { unpack(ZQ.GROUPS) }
        shownGroups[#shownGroups + 1] = { key = SKIPPED, title = "Skipped" }
        local rail = { { key = ALL, label = "All" } }
        for _, g in ipairs(shownGroups) do
            rail[#rail + 1] = { key = g.key, label = g.title }
        end
        rail[#rail + 1] = { key = SIDES, label = "Sides" }
        for _, entry in ipairs(rail) do
            entry.count = counts[entry.key]
        end
        frame.rail:SetItems(rail, nil, true)

        local items = lists[s.group]
        if s.group == ALL then
            items = {}
            for _, g in ipairs(shownGroups) do
                if #lists[g.key] > 0 then
                    items[#items + 1] = { header = g.title }
                    for _, item in ipairs(lists[g.key]) do
                        items[#items + 1] = item
                    end
                end
            end
        end
        frame.table:SetColumnShown("note", NOTE_LABEL[s.group] ~= nil)
        frame.table:SetColumnLabel("note", NOTE_LABEL[s.group] or "")
        frame.table:SetItems(items or {}, query ~= "" and s.group ~= SIDES and "No Quests Match" or EMPTY[s.group],
            keepScroll)
        frame.hint:SetText(HINT[s.group] or QUEST_HINT)
        frame.zonePicker:SetText(ZoneName(shownMap, shownZone))
        frame.continentMenu:SetText(ContinentName(shownMap))
        ZF.ShowProgress(groups)
        frame.route:SetLabel(ZF.Routing() and "Stop Route" or "Route This Zone")
    end
end

-- Whether the zone route running is the shown zone's
function ZF.Routing()
    local RT = NS.Router
    return RT.active and RT.goal == nil and shownZone ~= nil and RT.area ~= nil and RT.area[2] == shownZone
end

-- Shows a zone (its AreaTable ID) on continent `map`
function ZF.SetZone(map, zone)
    shownMap, shownZone = map, zone
    ZF.Refresh()
end

local function SetContinent(map)
    local zones = ZQ.Zones(map)
    ZF.SetZone(map, zones[1] and zones[1].zone)
end

local function ZoneSpec()
    local items = {}
    for _, z in ipairs(ZQ.Zones(shownMap)) do
        items[#items + 1] = { value = z.zone, text = z.name }
    end
    return { items = items, placeholder = "Search Zones", emptyText = "No Zones Match",
        isSelected = function(zone) return zone == shownZone end,
        onPick = function(zone) ZF.SetZone(shownMap, zone) end }
end

local function Create()
    local f = NS.Window.New({ name = "QuestGPSZoneQuests", subtitle = "Zone Quests", width = W, height = H,
        positionKey = "zoneQuestsPoint" })
    frame = f
    ZF.frame = f
    local main = f.main
    local width, height = W, H - NS.Window.TITLE_H

    f.search = S.Input(main, "QuestGPSZoneQuestsSearch", 220, "Search Quests", 60)
    f.search:SetPoint("TOPLEFT", S.PAD, -S.PAD)
    f.search:HookScript("OnTextChanged", function(_, user)
        if user then
            f.pending = GetTime() + SEARCH_DELAY
            f.waiter:Show()
        end
    end)
    f.search:SetScript("OnEnterPressed", f.search.ClearFocus)
    -- the search waits for typing to pause; the waiter only runs while a search is pending
    f.waiter = CreateFrame("Frame", nil, main)
    f.waiter:Hide()
    f.waiter:SetScript("OnUpdate", function(self)
        if GetTime() >= f.pending then
            self:Hide()
            ZF.Refresh()
        end
    end)
    f.zonePicker = S.PickerButton(main, 180, ZoneSpec)
    f.zonePicker:SetPoint("TOPRIGHT", -S.PAD, -S.PAD)
    f.continentMenu = S.Dropdown(main, 140, SetContinent)
    f.continentMenu:SetPoint("RIGHT", f.zonePicker, "LEFT", -S.GAP, 0)
    f.continentMenu:SetOptions(CONTINENTS)

    local top = -S.PAD - S.CONTROL_H - S.GAP
    local footerH = S.PAD + FOOTER_H + S.PAD
    local listH = height + top - footerH
    f.rail = S.Table.New(main, "QuestGPSZoneQuestsGroups", RAIL_W, listH, {
        columns = { { key = "label", label = "Group", width = 110, sortable = false },
            { key = "count", label = "", width = 46, justify = "RIGHT", sortable = false } },
        cell = function(entry, key)
            local color = entry.count > 0 and C.text or C.disabled
            if entry.key == Settings().group then color = C.heading end
            if key == "label" then return entry.label, color end
            return entry.count > 0 and tostring(entry.count) or "", C.muted
        end,
        isSelected = function(entry) return entry.key == Settings().group end,
        onClick = function(entry)
            Settings().group = entry.key
            ZF.Refresh()
        end,
    })
    f.rail.frame:SetPoint("TOPLEFT", S.PAD, top)

    f.table = S.Table.New(main, "QuestGPSZoneQuestsTable", width - 2 * S.PAD - RAIL_W - S.GAP, listH, {
        columns = {
            { key = "level", label = "Level", width = 50 },
            { key = "name", label = "Quest", width = 220, stretch = true },
            { key = "type", label = "Type", width = 110 },
            { key = "note", label = "", width = 210 },
        },
        cell = Cell,
        tooltip = Tooltip,
        header = function(item) return item.header end,
        onClick = function(item, button)
            if item.side then
                NS.SidesFrame.Pick(item.side, button ~= "RightButton" and item.index or nil)
            elseif button == "RightButton" then
                ZF.ToggleFocus(item.id)
            elseif item.skippedBy then
                NS.Router.UnskipQuest(item.skippedBy)
                ZF.Refresh(true)
            else
                ShowZoneMap(shownZone)
            end
        end,
        onSort = function(key, desc)
            Settings().sortKey, Settings().sortDesc = key, desc
            ZF.Refresh(true)
        end,
    })
    f.table.frame:SetPoint("TOPLEFT", f.rail.frame, "TOPRIGHT", S.GAP, 0)
    f.table:SetSort(Settings().sortKey, Settings().sortDesc)
    ZF.table, ZF.rail = f.table, f.rail

    f.hint = S.Text(main, "small", C.muted)
    f.hint:SetPoint("RIGHT", main, "BOTTOMRIGHT", -S.PAD, S.PAD + FOOTER_H / 2)
    f.hint:SetText(QUEST_HINT)
    -- the shown zone's route, from wherever the player is: the route travels there first
    f.route = S.Button(main, "Route This Zone", "secondary", 120, function()
        local key = shownZone and ZoneKey(shownZone)
        if ZF.Routing() then
            NS.Router.Stop()
        elseif key then
            NS.Router.Start(key)
        end
        ZF.Refresh(true)
    end, "Plans a route through the zone shown, traveling there first.")
    f.route:SetPoint("LEFT", main, "BOTTOMLEFT", S.PAD, S.PAD + FOOTER_H / 2)
    -- the progress line above the button's middle, what's left below it
    f.status = S.Text(main, "small")
    f.progress = S.ProgressBar(main, PROGRESS_W)
    f.progress:SetPoint("LEFT", f.status, "RIGHT", S.GAP, 0)
    f.percent = S.Text(main, "small", C.muted)
    f.percent:SetPoint("LEFT", f.progress, "RIGHT", 6, 0)
    f.left = S.Text(main, "small", C.muted)
    f.left:SetPoint("TOPLEFT", f.route, "RIGHT", S.PAD, -LINE_GAP / 2)
    return f
end

-- Opens the window on the zone the player is in (or the first one of its continent with quests)
function ZF.Open()
    frame = frame or Create()
    local _, _, map = NS.Position.Player()
    local zoneKey = NS.Position.Zone()
    local area = zoneKey and NS.Spawns.MapArea(zoneKey)
    map = map or (area and area[1])
    local zone = area and area[2] ~= 0 and ZQ.Index()[area[2]] and area[2]
    NS.Window.Show(frame)
    if zone then
        ZF.SetZone(NS.Spawns.ShownContinent(area[1], zone), zone)
    else
        SetContinent(NS.Spawns.ShownContinent(map or 1, area and area[2]))
    end
end

function ZF.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        ZF.Open()
    end
end

NS.On("QGPS_DB_READY", function()
    NS.db.zoneQuests = NS.db.zoneQuests or {}
    for k, v in pairs(ZF.defaults) do
        if NS.db.zoneQuests[k] == nil then
            NS.db.zoneQuests[k] = v
        end
    end
end)
NS.On("QGPS_STATE_CHANGED", function() ZF.Refresh(true) end)
NS.On("QGPS_ROUTE_CHANGED", function() ZF.Refresh(true) end)
