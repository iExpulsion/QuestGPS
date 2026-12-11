local _, NS = ...

-- The quest tracker window: NS.Tracker's rows in a movable panel that replaces the stock watch frame

local S = NS.Style
local C = S.colors
local T = NS.Tracker
local STATUS = NS.STATUS

local TF = {}
NS.TrackerFrame = TF

local TITLE_H, PAD, SCROLL_STEP = 24, 6, 16
-- The route card's height, with its third line and without, and an objective's progress bar
local CARD_H, SHORT_CARD_H, BAR_H = 56, 43, 3
-- How much nearer an open heading sits to its first card, and how much farther one below a card sits from it, so a
-- heading reads as its own cards' and not the ones above
local HEADER_SHIFT = 4
-- A quest card: the gap above it, the padding under its last line, its difficulty edge, and its level badge and
-- title, where its objectives line up too (with badges off as well, leaving the badge's column for its item button)
local CARD_GAP, CARD_PAD, EDGE_W = 4, 4, 3
local BADGE_X, BADGE_W = PAD + EDGE_W + 5, 20
local TITLE_X = BADGE_X + BADGE_W + 5
local HEADER_X = PAD + 14
-- Set by each refresh from the settings: where titles start (after the level badge, or in its place when badges are
-- off) and an objective line's height
local titleX, objectiveH = TITLE_X, 14

-- A font string at a size of its own, in the style kit's face
local function SizeFont(fs, kind, size)
    S.SetFont(fs, kind)
    local face, _, flags = fs:GetFont()
    fs:SetFont(face, size, flags)
end
local CHECK_ICON = "Interface\\RAIDFRAME\\ReadyCheck-Ready"
local SWATCH = 8
-- the color of an objective's "From 4 Daily Quests", grayer than the line itself
local FROM_COLOR = "|cff7f7f7f"
local ROUTE_ROWS = 3
-- a quest's item button sits in its card under the level badge, as wide as the badge
local ITEM_SIZE, ITEM_GAP = BADGE_W, 3
-- the middle of the route card's item button, below the card's top: where a quest card's sits at the default title
-- size, since the route card's text doesn't follow that setting
local ROUTE_ITEM_Y = CARD_GAP + 3 + 16 + ITEM_GAP + ITEM_SIZE / 2
-- the scroll bar's width and its gap from the rows
local SCROLL_W = 10

local frame, title, chip, chipText, minimize, menu
local scroll, content, scrollBar, routeButton
local barWanted = false
local rows, rowPool, visible = {}, {}, {}
local itemButtons = {}
local doneAt = {}
local itemsPending = false

local function Settings()
    return NS.db.tracker
end

-- How far in from the panel's edges its content starts: past a painted theme's border and corners
local function Edge()
    local inset = S.metrics.wellInset
    return inset > 0 and inset + 2 or 0
end

-- With Nearest First, the zone groups' order by their nearest quest (heading -> place), worked out on entering a
-- zone, on choosing the setting, and when a heading appears that has no place yet; held in between, so the groups
-- don't swap while the player walks
local groupRank, rankStale = {}, true
local function RankGroups(state, distances)
    local nearest, headers = {}, {}
    for qid, entry in pairs(state.entries) do
        local header = entry.header ~= "" and entry.header or "Other"
        local d = distances[qid] or math.huge
        if not nearest[header] then
            headers[#headers + 1] = header
        end
        nearest[header] = math.min(nearest[header] or math.huge, d)
    end
    table.sort(headers, function(a, b)
        return nearest[a] ~= nearest[b] and nearest[a] < nearest[b] or (nearest[a] == nearest[b] and a < b)
    end)
    groupRank = {}
    for i, h in ipairs(headers) do
        groupRank[h] = i
    end
    rankStale = false
end

local function RankMissing(state)
    local missing = false
    for _, entry in pairs(state.entries) do
        missing = missing or groupRank[entry.header ~= "" and entry.header or "Other"] == nil
    end
    return missing
end

-- The groups are placed again on entering a zone (as the tracker's settings change, TrackerChanged refreshes it)
function TF.RankStale()
    rankStale = true
end

-- Mode, pins, collapsed headings and the order they're shown in
-- Yards to a route stop: the arrow's walk for the stop it points at, so the two agree (the walk graph knows stacked
-- cave ground the regions don't); else on foot, around the cliffs of the player's zone (`here`, its map record)
function TF.StopDistance(stop, x, y, map, here)
    local shown = NS.RouteView.ShownTarget()
    return not stop.useHere and x and ((shown and shown.stop == stop and shown.yards)
        or (here and NS.Passes.Applies(map) and NS.Regions.Yards(map, x, y, stop.x, stop.y, here[2])
        or NS.Route.Distance(x, y, stop.x, stop.y))) or nil
end

-- Whether an instance guide (InstanceGPS, through QuestGPS.API.SetInstanceGuide) leads to a stop inside itself, by
-- the stop's InstanceObjectives id
function TF.GuideCovers(stop)
    local covers = NS.instanceCovers
    local index = (stop.kind == "turnin" and 0) or (stop.kind == "pickup" and "start")
        or (stop.kind == "objective" and stop.target) or nil
    return (covers and index and stop.qid and covers(stop.qid .. ":" .. index) == true) or false
end

local function Options()
    local s = Settings()
    local state = NS.Player.state
    local distances = {}
    local x, y, map, key = NS.Position.Player()
    local here = key and NS.Spawns.MapArea(key)
    if x then
        for qid in pairs(state.entries) do
            distances[qid] = T.Distance(state, qid, map, x, y, here and here[2] or nil)
        end
    end
    local nearestFirst = s.sort == "distance"
    if nearestFirst and x and (rankStale or RankMissing(state)) then
        RankGroups(state, distances)
    elseif not nearestFirst then
        rankStale = true
    end
    local route
    local RT = NS.Router
    if RT.active then
        -- once the zone is done, its tail: a quest from the zone that finishes elsewhere
        local plan = NS.RouteView.Tail() or RT
        local _, left = RT.NextOf(plan)
        route = { left = left, quests = plan == RT and RT.goal and RT.chainLeft or nil, goal = plan.goal, stops = {} }
        -- inside an instance, what's to do in there comes first, and the rest after it; a stop the instance guide
        -- leads to itself (InstanceGPS's card) is left to it
        local inside, others, coveredIn = {}, {}, nil
        for _, stop in ipairs(plan.route or {}) do
            local open = not plan.skipped[stop.key] and not RT.IsDone(stop, state)
            local label = open and RT.InsideLabel(stop, state) or nil
            local guided = label ~= nil and TF.GuideCovers(stop)
            coveredIn = coveredIn or (guided and stop.inside) or nil
            if open and not guided then
                local list = label and inside or others
                if #list < ROUTE_ROWS then
                    list[#list + 1] = { label = label or stop.label, stop = stop,
                        place = label and stop.innerNote
                            or (not label and (stop.kind ~= "objective" and stop.place or stop.note)) or nil,
                        qid = stop.kind == "objective" and stop.qid or nil, item = stop.useHere and stop.item or nil }
                end
            end
        end
        for i = 1, math.min(#inside + #others, ROUTE_ROWS) do
            local r = inside[i] or others[i - #inside]
            r.distance = TF.StopDistance(r.stop, x, y, map, here)
            route.stops[i] = r
        end
        -- with the guide's card leading in here, the route card says what comes after the instance, or goes
        route.after = coveredIn and #inside == 0 and coveredIn or nil
        if coveredIn and #route.stops == 0 then
            route = nil
        end
    end
    return {
        mode = s.mode, zone = GetRealZoneText(), collapsed = NS.db.collapsed,
        distances = distances, focus = T.focus, now = GetTime(), doneAt = doneAt, fade = s.fade, sort = s.sort,
        groupRank = nearestFirst and groupRank or nil,
        finished = s.finished,
        route = route, cards = TF.Cards(), sections = TF.Sections(),
    }
end

-- Lists above the quests, each under a heading of its own: the tracked achievements, then modules' (a server's
-- tasks), then Later in This Zone, which sits with the quest headings below it. fn() returns { title, entries } while it has entries to show, else nil. An entry is a card: { name, icon,
-- progress (text on its right), completed, completedText, lines = { { text, have, need, count } }, click(entry,
-- shift), menu(entry) returning the right-click menu's items, tooltip(entry, GameTooltip) }; lines past the first
-- few are summed up as "+N More". Call TF.Refresh when what a section shows changes.
TF.sectionHooks = {}
function TF.AddSection(fn)
    TF.sectionHooks[#TF.sectionHooks + 1] = fn
end

-- With a zone route on, the zone's Upcoming quests it leaves out (NS.ZoneQuests.Later): what's still to do there
-- after the route, each waiting on an earlier quest (one in another zone, perhaps) or a level. Click focuses one
-- (an earlier quest's chain first). Made again only when the route or the quest log changes.
local later = { title = "Later in This Zone", entries = {} }
local laterStale = true

local function LaterTooltip(e, tip)
    local q = NS.Data.quests[e.qid]
    tip:AddLine(q[NS.Q.NAME])
    tip:AddLine(("Level %d, from level %d"):format(q[NS.Q.LEVEL] or 0, q[NS.Q.MIN_LEVEL] or 0), unpack(C.muted))
    local opens = e.lines[1].text:gsub("After", "after"):gsub("Level", "at level")
    tip:AddLine("Opens " .. opens .. ".", unpack(C.muted))
    tip:AddLine((T.focus == e.qid or T.goal == e.qid) and "Click: Stop Focusing" or "Click: Focus", unpack(C.heading))
    tip:AddLine("Right-Click: Options", unpack(C.heading))
end

local function LaterMenu(e)
    local focused = T.focus == e.qid or T.goal == e.qid
    return {
        { text = focused and "Stop Focusing" or "Focus", action = function() NS.ZoneQuestsFrame.ToggleFocus(e.qid) end },
        { text = "Show on Map", action = function() TF.ShowOnMap(e.qid) end },
    }
end

local function LaterSection()
    local RT = NS.Router
    if laterStale then
        laterStale = false
        local entries = {}
        local zoneRoute = RT.active and not RT.goal and RT.area
        for _, l in ipairs(zoneRoute and NS.ZoneQuests.Later(NS.Player.state, RT.area[2], RT.route) or {}) do
            entries[#entries + 1] = { qid = l.id, name = NS.Data.quests[l.id][NS.Q.NAME],
                progress = tostring(NS.Data.quests[l.id][NS.Q.LEVEL] or ""), lines = { { text = l.note } },
                click = function(e) NS.ZoneQuestsFrame.ToggleFocus(e.qid) end, menu = LaterMenu,
                tooltip = LaterTooltip }
        end
        later.entries = entries
    end
    return RT.active and not RT.goal and later or nil
end

function TF.LaterStale()
    laterStale = true
end
for _, event in ipairs({ "QGPS_ROUTE_CHANGED", "QGPS_STATE_CHANGED" }) do
    NS.On(event, TF.LaterStale)
end

local sectionList = {}
function TF.Sections()
    for i = #sectionList, 1, -1 do
        sectionList[i] = nil
    end
    local achievements = NS.Achievements.section
    if Settings().achievements and #achievements.entries > 0 then
        sectionList[1] = achievements
    end
    for _, fn in ipairs(TF.sectionHooks) do
        local section = fn()
        if section and #section.entries > 0 then
            sectionList[#sectionList + 1] = section
        end
    end
    local zoneLater = LaterSection()
    if zoneLater and #zoneLater.entries > 0 then
        sectionList[#sectionList + 1] = zoneLater
    end
    return sectionList
end

-- Cards other addons put on top of the tracker: fn() returns { title, right, where, later, menu } while it has
-- something to show (menu() returns the right-click menu's items, { text, action, disabled, danger }), else nil.
-- Call TF.RefreshCards when what it shows changes, which redraws the whole tracker only when a card comes or goes
-- or its last line does.
TF.cardHooks = {}
function TF.AddCard(fn)
    TF.cardHooks[#TF.cardHooks + 1] = fn
end

-- The name and record of a creature or object that spawns inside the instance named `here`, or nil
local function SpawnsIn(gkind, id, here)
    local rec = (gkind == "n" and NS.Data.npcs or NS.Data.objects)[id]
    local spawns = rec and rec[gkind == "n" and NS.NPC.SPAWNS or NS.OBJ.SPAWNS] or {}
    for m in pairs(spawns) do
        local inst = NS.Data.instances and NS.Data.instances[m]
        if inst and inst[4] and inst[4]:find(here, 1, true) == 1 then
            return rec[1], rec
        end
    end
    return nil
end

-- What to do inside the instance named `here` to start a quest that starts in it: "Inside: Loot Strange Water
-- Globe  ·  Baron Aquanis", or nil. Worked out from the data, not the focus's plan: QuestGPS has no position inside
-- (InstanceGPS's arrow leads there), so after a /reload in here no plan is made.
local function StartsInside(q, here)
    for _, npc in ipairs(q[NS.Q.START_NPCS] or {}) do
        local name = SpawnsIn("n", npc, here)
        if name then return "Inside: Pick Up " .. q[NS.Q.NAME] .. "  ·  " .. name end
    end
    for _, obj in ipairs(q[NS.Q.START_OBJECTS] or {}) do
        local name = SpawnsIn("o", obj, here)
        if name then return "Inside: Pick Up " .. q[NS.Q.NAME] .. "  ·  " .. name end
    end
    for _, item in ipairs(q[NS.Q.START_ITEMS] or {}) do
        local rec = NS.Data.items[item]
        for gkind, drops in pairs(rec and { n = rec[NS.ITEM.DROPS], o = rec[NS.ITEM.OBJECTS] } or {}) do
            for i = 1, #drops, 2 do
                local name, source
                if drops[i + 1] >= NS.Markers.ITEM_DROP_MIN then
                    name, source = SpawnsIn(gkind, drops[i], here)
                end
                if name then return "Inside: " .. NS.Router.LootText(rec, source) .. "  ·  " .. name end
            end
        end
    end
    return nil
end

-- A focused quest not in the log yet (focused from Zone Quests) has no entry of its own, so it gets a card: where
-- the arrow leads first, and how the quest starts. It goes once the quest is taken.
local focusCard = {}
local function FocusCard()
    local qid = T.focus
    local state = NS.Player.state
    local q = qid and state.log[qid] == nil and NS.Data.quests[qid]
    local card
    if q then
        local plan = NS.RouteView.FocusedPlan()
        local stop = plan and NS.Router.NextOf(plan)
        local here = NS.Spawns.InstanceHere()
        local item = q[NS.Q.START_ITEMS] and NS.Data.items[q[NS.Q.START_ITEMS][1]]
        local npc = q[NS.Q.START_NPCS] and NS.Data.npcs[q[NS.Q.START_NPCS][1]]
        focusCard.title = q[NS.Q.NAME]
        focusCard.right = "Focused"
        focusCard.where = (here and StartsInside(q, here))
            or (stop and (stop.place and (stop.label .. "  ·  " .. stop.place) or stop.label))
            or "No Way There Found Yet"
        focusCard.later = (item and ("Starts from " .. item[NS.ITEM.NAME]))
            or (npc and ("Given by " .. npc[NS.NPC.NAME])) or ""
        -- a step on the way to an Upcoming quest says which
        local goal = T.goal and NS.Data.quests[T.goal]
        if goal then
            focusCard.later = "For " .. goal[NS.Q.NAME] .. (focusCard.later ~= "" and ("  ·  " .. focusCard.later) or "")
        end
        -- one not open yet says the level it opens at
        local opens = NS.Availability.OpensAtLevel(state, qid)
        focusCard.right = opens and ("Level " .. opens) or "Focused"
        focusCard.menu = focusCard.menu or function()
            local id = T.focus
            return {
                { text = "Stop Focusing", action = function() T.SetFocus(nil) end },
                { text = "Show on Map", action = function() TF.ShowOnMap(id) end },
            }
        end
        card = focusCard
    end
    return card
end

local cardList = {}
function TF.Cards()
    for i = #cardList, 1, -1 do
        cardList[i] = nil
    end
    cardList[1] = FocusCard()
    for _, fn in ipairs(TF.cardHooks) do
        cardList[#cardList + 1] = fn()
    end
    return cardList
end

------------------------------------------------------------------------ menu

-- Runs fn with the quest selected in the log, then puts the player's own selection back
local function WithSelected(index, fn)
    local previous = GetQuestLogSelection()
    SelectQuestLogEntry(index)
    fn()
    SelectQuestLogEntry(previous)
end

local function LinkQuest(qid)
    local entry = NS.Player.state.entries[qid]
    local link = entry and GetQuestLink(entry.index)
    if link then
        ChatEdit_InsertLink(link)
    end
end

function TF.MenuOptions(qid)
    local entry = NS.Player.state.entries[qid]
    local tracked = T.IsTracked(NS.Player.state, qid)
    local options = {
        { text = T.focus == qid and "Stop Focusing" or "Focus", action = function()
            T.SetFocus(T.focus ~= qid and qid or nil)
        end },
    }
    -- an objective inside a dungeon or raid: queue for it (its wing) in the Dungeon Finder
    local wing = NS.Travel.QuestWing(NS.Player.state, qid)
    if wing then
        options[#options + 1] = { text = "Queue for " .. wing[2], action = function() NS.Travel.Queue(wing) end }
    end
    local more = {
        { text = "Show on Map", action = function() TF.ShowOnMap(qid) end },
        { text = tracked and "Untrack" or "Track", action = function() T.ToggleTracked(qid) end },
        { text = "Link to Chat", action = function() LinkQuest(qid) end },
    }
    for _, opt in ipairs(more) do
        options[#options + 1] = opt
    end
    for _, fn in ipairs(TF.menuHooks) do
        options[#options + 1] = fn(qid)
    end
    local rest = {
        { text = "Share", action = function()
            WithSelected(entry.index, function()
                if GetQuestLogPushable() then
                    QuestLogPushQuest()
                end
            end)
        end },
        { text = "Abandon", danger = true, action = function()
            WithSelected(entry.index, function()
                SetAbandonQuest()
                StaticPopup_Show("ABANDON_QUEST", GetAbandonQuestName())
            end)
        end },
    }
    for _, opt in ipairs(rest) do
        options[#options + 1] = opt
    end
    return options
end

-- Server modules' items for a quest's menu: fn(qid) returns { text, action, disabled } or nil. They go before
-- Share and Abandon.
TF.menuHooks = {}
function TF.AddMenuOption(fn)
    TF.menuHooks[#TF.menuHooks + 1] = fn
end

-- SetMapZoom's continent index for each continent's map ID
local CONTINENT_INDEX = { [1] = 1, [0] = 2, [530] = 3, [571] = 4 }
local zoomFor = {}

-- The zone's index in its continent's zone list, by its name
local function ZoneIndex(c, name)
    for z, zone in ipairs({ GetMapZones(c) }) do
        if zone == name then
            return z
        end
    end
    return nil
end

-- Every continent's zones in turn until one is this map key
local function SearchZoom(key)
    for c = 1, select("#", GetMapContinents()) do
        for z = 1, select("#", GetMapZones(c)) do
            SetMapZoom(c, z)
            if GetCurrentMapAreaID() == key then
                return { c, z }
            end
        end
    end
    return nil
end

-- SetMapZoom's continent and zone for this map key, found by name; failing that by trying every zone, which
-- fires a map update each time, so it runs before the map opens and is remembered
function TF.MapZoom(key)
    local found = zoomFor[key]
    if not found then
        local area = NS.Spawns.MapArea(key)
        local c = area and CONTINENT_INDEX[area[1]]
        local z = c and ZoneIndex(c, area[8])
        if z then
            SetMapZoom(c, z)
        end
        if z and GetCurrentMapAreaID() == key then
            found = { c, z }
        else
            found = SearchZoom(key)
        end
        zoomFor[key] = found or false
    end
    return found or nil
end

-- Opens the world map on the zone the quest leads to, or the player's own zone when it has none
function TF.ShowOnMap(qid)
    local x, y, map = NS.Position.Player()
    local key = NS.Router.QuestZone(NS.Player.state, qid, map, x, y)
    local zoom = key and TF.MapZoom(key)
    ShowUIPanel(WorldMapFrame)
    if zoom then
        SetMapZoom(zoom[1], zoom[2])
    else
        SetMapToCurrentZone()
    end
end

-- The route rows' menu
function TF.RouteMenuOptions()
    local RT = NS.Router
    return {
        { text = "Skip for Now", tooltip = NS.RouteView.SKIP_NOW_TIP, action = RT.Skip },
        { text = "Plan Again", action = RT.PlanAgain },
        { text = "Stop Route", action = RT.Stop },
    }
end

-- The menu opens on the side away from the screen edge the tracker sits on
local function OpenMenu(row, options)
    menu:Open(row, options, TF.Corner():find("LEFT") and "RIGHT" or "LEFT")
end

------------------------------------------------------------------------ rows

-- What a click on a quest does, by the tracker's Click, Shift-Click and Ctrl-Click settings
TF.CLICK_ACTIONS = {
    focus = function(qid) T.SetFocus(T.focus ~= qid and qid or nil) end,
    link = LinkQuest,
    map = function(qid) TF.ShowOnMap(qid) end,
    log = function(qid)
        local entry = NS.Player.state.entries[qid]
        if entry then
            QuestLog_OpenToQuest(entry.index)
        end
    end,
    track = function(qid) T.ToggleTracked(qid) end,
    none = function() end,
}

local function ClickAction(s)
    local key = (IsShiftKeyDown() and s.shiftClick) or (IsControlKeyDown() and s.ctrlClick) or s.click
    return TF.CLICK_ACTIONS[key] or TF.CLICK_ACTIONS.none
end

local function OnRowClick(self, button)
    local r = self.row
    local e = r.entry
    if e and button == "RightButton" then
        if e.menu then
            OpenMenu(self, e.menu(e))
        end
    elseif e then
        if e.click then
            e.click(e, IsShiftKeyDown() and true or false)
        end
    elseif r.kind == "header" then
        NS.db.collapsed[r.text] = not NS.db.collapsed[r.text] or nil
        TF.Refresh()
    elseif r.kind == "route" then
        OpenMenu(self, TF.RouteMenuOptions())
    elseif r.kind == "card" then
        if r.card.menu then
            OpenMenu(self, r.card.menu())
        end
    elseif button == "RightButton" then
        OpenMenu(self, TF.MenuOptions(r.qid))
    else
        ClickAction(Settings())(r.qid)
    end
end

-- The route card: a panel with the next stop (arrow, label, distance), where it is and how many stops are left,
-- and the two stops after it. It's a child frame, so its text lives on it to draw above its own panel. It's laid
-- out as a quest card: the arrow in the level badge's place, the lines where titles start, the next stop's item
-- button under the arrow.
local function NewCard(b)
    local card = CreateFrame("Frame", nil, b)
    card:SetPoint("TOPLEFT", PAD, -3)
    card:SetPoint("BOTTOMRIGHT", -PAD, 3)
    S.Panel(card, C.panel, C.border)
    card.arrow = card:CreateTexture(nil, "ARTWORK")
    card.arrow:SetTexture(NS.Route.MEDIA .. "Arrow")
    card.arrow:SetSize(12, 12)
    card.arrow:SetPoint("TOP", card, "TOPLEFT", BADGE_X + BADGE_W / 2 - PAD, -5)
    card.arrow:SetVertexColor(unpack(C.accent))
    card.distance = S.Text(card, "small", C.muted)
    card.distance:SetJustifyH("RIGHT")
    card.distance:SetPoint("TOPRIGHT", -4, -5)
    card.title = S.Text(card, "normal", C.accent)
    card.title:SetPoint("TOPLEFT", TITLE_X - PAD, -4)
    card.title:SetPoint("RIGHT", card.distance, "LEFT", -4, 0)
    card.title:SetHeight(14)
    card.where = S.Text(card, "small", C.muted)
    card.where:SetPoint("TOPLEFT", TITLE_X - PAD, -20)
    card.where:SetPoint("RIGHT", -4, 0)
    card.where:SetHeight(12)
    card.later = S.Text(card, "small", C.muted)
    card.later:SetPoint("TOPLEFT", TITLE_X - PAD, -33)
    card.later:SetPoint("RIGHT", -4, 0)
    card.later:SetHeight(12)
    return card
end

-- An objective for an item only quests reward lists them: done today, in the log, or still to do
local function RowOnEnter(self)
    local r = self.row
    if r and r.entry and r.entry.tooltip then
        GameTooltip:SetOwner(self, TF.Corner():find("LEFT") and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        r.entry.tooltip(r.entry, GameTooltip)
        GameTooltip:Show()
    elseif r and r.reward then
        local state = NS.Player.state
        GameTooltip:SetOwner(self, TF.Corner():find("LEFT") and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        GameTooltip:AddLine(r.reward.name)
        GameTooltip:AddLine("Rewarded by these quests:", unpack(C.muted))
        for _, id in ipairs(NS.Objectives.RewardQuests(state, r.reward)) do
            local done, inLog = state.dailyDone and state.dailyDone[id], state.log[id]
            local c = done and C.disabled or inLog and C.good or C.text
            GameTooltip:AddDoubleLine(NS.Data.quests[id][NS.Q.NAME], done and "Done Today" or inLog and "In Your Log" or "",
                c[1], c[2], c[3], c[1], c[2], c[3])
        end
        GameTooltip:Show()
    end
end

local function NewRow()
    local b = CreateFrame("Button", nil, content)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    S.Highlight(b)
    b.bg = S.Solid(b, "BACKGROUND", C.panel)
    b.tint = S.Solid(b, "BORDER", C.selected)
    b.difficulty = S.Solid(b, "ARTWORK", C.text)
    b.difficulty:SetWidth(EDGE_W)
    b.badgeBg = S.Solid(b, "ARTWORK", C.text)
    b.badgeBg:SetWidth(BADGE_W)
    b.badge = S.Text(b, "small")
    b.badge:SetJustifyH("CENTER")
    b.badge:SetPoint("TOPLEFT", b.badgeBg)
    b.badge:SetPoint("BOTTOMRIGHT", b.badgeBg)
    -- the quest's own color, as its objective markers on the map have it
    b.swatch = b:CreateTexture(nil, "ARTWORK")
    b.swatch:SetTexture("Interface\\AddOns\\QuestGPS\\Media\\Dot")
    b.swatch:SetSize(SWATCH, SWATCH)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetTexture(CHECK_ICON)
    b.icon:SetSize(12, 12)
    -- a section entry's icon (a tracked achievement's), in the level badge's place
    b.entryIcon = b:CreateTexture(nil, "ARTWORK")
    b.entryIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.toggle = S.Text(b, "normal", C.muted)
    b.toggle:SetWidth(12)
    b.toggle:SetJustifyH("CENTER")
    b.rule, b.ruleH = S.Divider(b, "heading")
    b.text = S.Text(b, "normal")
    b.right = S.Text(b, "small", C.muted)
    b.right:SetJustifyH("RIGHT")
    b.progress = S.ProgressBar(b, 1, BAR_H)
    b.slice = { b.bg, b.difficulty, b.tint }
    b.card = NewCard(b)
    b.parts = { b.card, b.bg, b.tint, b.difficulty, b.badgeBg, b.badge, b.swatch, b.icon, b.entryIcon, b.toggle, b.rule,
        b.progress }
    b:SetScript("OnClick", OnRowClick)
    b:SetScript("OnEnter", RowOnEnter)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta) TF.Scroll(-delta * 2) end)
    return b
end

-- The item a quest's button uses: the quest log's own item for the quest, else one it has you use from the bags.
-- Returns its link, icon and, for a bag item, its ID.
local function QuestItem(qid)
    local entry = NS.Player.state.entries[qid]
    local link, icon, itemId
    local made = entry and NS.Objectives.MadeItem(NS.Player.state, qid)
    if entry and not made then
        link, icon = GetQuestLogSpecialItemInfo(entry.index)
    end
    if entry and not link then
        itemId = made or T.SourceItem(NS.Player.state, qid)
        link, icon = itemId and ("item:" .. itemId), itemId and GetItemIcon(itemId)
    end
    return link, icon, itemId
end

-- Whether a route card or another addon's card has no third line to show. One with an item button keeps its full
-- height, for the button under the arrow.
local function IsShort(r)
    local short
    if r.kind == "card" then
        short = (r.card.later or "") == ""
    else
        short = r.kind == "route" and (r.done or #r.later == 0) and not r.item and not (r.qid and QuestItem(r.qid))
    end
    return short
end

-- r.last marks a card's last line, which takes the card's bottom padding; r.pad is room added under it for the
-- card's item button; r.below marks a heading right under a card
local function RowHeight(r, rowH)
    local height = rowH
    if r.kind == "route" or r.kind == "card" then
        height = r.short and SHORT_CARD_H or CARD_H
    elseif r.kind == "header" then
        height = rowH + 6 + (r.below and HEADER_SHIFT or 0) - (r.collapsed and 0 or HEADER_SHIFT)
    elseif r.kind == "quest" or r.kind == "entry" then
        height = CARD_GAP + rowH + 6
    elseif r.kind == "objective" then
        height = objectiveH + 2 + (r.need and BAR_H + 3 or 0)
    end
    return height + (r.last and CARD_PAD or 0) + (r.pad or 0)
end

-- A card with an item button is at least tall enough for the badge, the button under it and the card's padding:
-- what it lacks goes under its last line
local function MakeRoomForItems(list, rowH)
    local i = 1
    while i <= #list do
        local r = list[i]
        local j = i
        if r.kind == "quest" and QuestItem(r.qid) then
            local height = RowHeight(r, rowH)
            while list[j + 1] and list[j + 1].kind == "objective" do
                j = j + 1
                height = height + RowHeight(list[j], rowH)
            end
            local needed = CARD_GAP + 3 + rowH + ITEM_GAP + ITEM_SIZE + CARD_PAD
            list[j].pad = needed > height and (needed - height) or nil
        end
        i = j + 1
    end
end

local function DrawCard(card, r)
    if r.kind == "card" then
        local c = r.card
        card.title:SetText(c.title or "")
        card.distance:SetText(c.right or "")
        card.where:SetText(c.where or "")
        card.later:SetText(c.later or "")
    elseif r.done then
        card.title:SetText("Route Done")
        card.distance:SetText("")
        card.where:SetText("Right-Click to Plan Again or Stop")
        card.later:SetText("")
    else
        card.title:SetText(r.text)
        card.distance:SetText(T.FormatTrip(r.distance, NS.Player.state.level))
        local left = NS.RouteView.LeftText(r.left, r.quests)
        -- the tail following a chain says which of the zone's quests it opens
        local goal = r.goal and NS.Data.quests[r.goal]
        left = goal and (left .. "  ·  For " .. goal[NS.Q.NAME]) or left
        left = r.place and (r.place .. "  ·  " .. left) or left
        card.where:SetText(r.after and ("After " .. r.after .. "  ·  " .. left) or left)
        card.later:SetText(#r.later > 0 and ("Then: " .. table.concat(r.later, "  ·  ")) or "")
    end
end

-- A quest and its objectives draw as one card: each of its rows paints its slice of the card's background and
-- difficulty edge, the quest row starting CARD_GAP below its top. A section entry's card has the accent color's edge.
local accentEdge = {}
local function DrawCardSlice(b, r)
    local entry = r.qid and NS.Player.state.entries[r.qid]
    local c
    if r.entry then
        accentEdge.r, accentEdge.g, accentEdge.b = C.accent[1], C.accent[2], C.accent[3]
        c = accentEdge
    else
        c = GetQuestDifficultyColor(entry and entry.level or r.level or 1)
    end
    local top = (r.kind == "quest" or r.kind == "entry") and -CARD_GAP or 0
    for _, t in ipairs(b.slice) do
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", PAD, top)
        t:SetPoint("BOTTOMLEFT", PAD, 0)
    end
    b.bg:SetPoint("RIGHT", -PAD, 0)
    b.tint:SetPoint("RIGHT", -PAD, 0)
    b.bg:Show()
    b.difficulty:SetVertexColor(c.r, c.g, c.b)
    b.difficulty:Show()
    if r.qid and T.focus == r.qid then
        b.tint:Show()
    end
    return c
end

-- A zone heading: + or - toggle, name, a rule to its count
local function DrawHeader(b, r, s, width, rowH)
    local mid = -(rowH + 6) / 2 - (r.below and HEADER_SHIFT or 0)
    b.toggle:SetText(r.collapsed and "+" or "-")
    b.toggle:ClearAllPoints()
    b.toggle:SetPoint("LEFT", b, "TOPLEFT", PAD, mid)
    b.toggle:Show()
    S.SetFont(b.text, "small")
    b.text:SetTextColor(unpack(r.here and C.heading or C.muted))
    b.text:SetText(r.text)
    b.text:SetHeight(rowH)
    b.text:SetPoint("LEFT", b, "TOPLEFT", HEADER_X, mid)
    b.right:SetText(r.count)
    b.right:SetHeight(rowH)
    b.right:SetPoint("RIGHT", b, "TOPRIGHT", -PAD, mid)
    b.rule:ClearAllPoints()
    b.rule:SetHeight(b.ruleH)
    b.rule:SetPoint("LEFT", b, "TOPLEFT", HEADER_X + b.text:GetStringWidth() + 6, mid)
    b.rule:SetPoint("RIGHT", b.right, "LEFT", -6, 0)
    b.rule:Show()
end

-- A quest: level badge, title, distance or time left, its color swatch
local function DrawQuest(b, r, s, width, rowH)
    local c = DrawCardSlice(b, r)
    local top = -(CARD_GAP + 3)
    if s.levels then
        b.badgeBg:ClearAllPoints()
        b.badgeBg:SetPoint("TOPLEFT", BADGE_X, top - 1)
        b.badgeBg:SetHeight(rowH - 2)
        b.badgeBg:SetVertexColor(c.r, c.g, c.b, 0.22)
        b.badgeBg:Show()
        b.badge:SetText(r.level)
        b.badge:SetTextColor(c.r, c.g, c.b)
        b.badge:Show()
    end
    SizeFont(b.text, "normal", s.titleSize)
    b.text:SetTextColor(unpack(r.status == STATUS.FAILED and C.bad or r.focused and C.accent or C.text))
    b.text:SetText(r.text .. NS.QuestBadge(r.qid))
    b.right:SetText(r.timeLeft and T.FormatTime(r.timeLeft) or T.FormatDistance(r.distance))
    -- a fixed height keeps long titles to one line, cut with an ellipsis
    b.text:SetHeight(rowH)
    b.right:SetHeight(rowH)
    local qc = NS.MarkerColor(r.qid)
    b.swatch:ClearAllPoints()
    b.swatch:SetPoint("RIGHT", b, "TOPRIGHT", -PAD - 4, top - rowH / 2)
    b.swatch:SetVertexColor(qc[1], qc[2], qc[3])
    b.swatch:Show()
    b.right:SetPoint("TOPRIGHT", -PAD - 8 - SWATCH, top)
    b.text:SetPoint("TOPLEFT", titleX, top)
    b.text:SetPoint("RIGHT", b.right, "LEFT", -4, 0)
end

-- A module's entry (an achievement, a task): its icon, name and progress
local function DrawEntry(b, r, s, width, rowH)
    DrawCardSlice(b, r)
    local top = -(CARD_GAP + 3)
    b.entryIcon:ClearAllPoints()
    b.entryIcon:SetSize(rowH - 2, rowH - 2)
    b.entryIcon:SetPoint("TOP", b, "TOPLEFT", BADGE_X + BADGE_W / 2, top - 1)
    b.entryIcon:SetTexture(r.icon)
    b.entryIcon:Show()
    SizeFont(b.text, "normal", s.titleSize)
    b.text:SetTextColor(unpack(r.completed and C.good or C.text))
    b.text:SetText(r.text)
    b.right:SetText(r.progress or "")
    b.text:SetHeight(rowH)
    b.right:SetHeight(rowH)
    b.right:SetPoint("TOPRIGHT", -PAD - 4, top)
    b.text:SetPoint("TOPLEFT", TITLE_X, top)
    b.text:SetPoint("RIGHT", b.right, "LEFT", -4, 0)
end

-- An objective: a check on turn-ins, label, count, progress bar
local function DrawObjective(b, r, s, width)
    DrawCardSlice(b, r)
    local x = TITLE_X
    if r.turnIn then
        b.icon:ClearAllPoints()
        b.icon:SetPoint("TOPLEFT", x, -2)
        b.icon:Show()
        x = x + 14
    end
    SizeFont(b.text, "small", s.objectiveSize)
    b.text:SetTextColor(unpack(r.turnIn and C.good or r.failed and C.bad or r.done and C.disabled or C.muted))
    b.text:SetText(r.from and (r.text .. "  " .. FROM_COLOR .. r.from .. "|r") or r.text)
    b.text:SetHeight(objectiveH)
    b.right:SetHeight(objectiveH)
    b.right:SetPoint("TOPRIGHT", -PAD - 4, -1)
    b.text:SetPoint("TOPLEFT", x, -1)
    b.text:SetPoint("RIGHT", b.right, "LEFT", -4, 0)
    if r.need then
        b.right:SetText(r.count or (r.have .. "/" .. r.need))
        b.right:SetTextColor(unpack(r.done and C.good or C.muted))
        b.progress:ClearAllPoints()
        b.progress:SetPoint("TOPLEFT", TITLE_X, -(objectiveH + 3))
        b.progress:SetWidth(width - TITLE_X - PAD - 4)
        b.progress:SetValue(r.have, r.need)
        b.progress:Show()
    end
end

local function DrawCardRow(b, r)
    b.card:Show()
    DrawCard(b.card, r)
end

local DRAW = { route = DrawCardRow, card = DrawCardRow, header = DrawHeader, quest = DrawQuest, entry = DrawEntry }

-- One row drawn for its kind, its parts from the last row it showed hidden first
local function DrawRow(b, r, s, width, rowH)
    for _, part in ipairs(b.parts) do
        part:Hide()
    end
    b.text:SetText("")
    b.right:SetText("")
    b.text:ClearAllPoints()
    b.right:ClearAllPoints()
    b.right:SetTextColor(unpack(C.muted))
    local draw = DRAW[r.kind] or DrawObjective
    draw(b, r, s, width, rowH)
end

------------------------------------------------------------------------ quest item buttons

-- On UIParent rather than the tracker: a frame with secure children can't be moved, sized or hidden in combat
local function ItemButton(i)
    local b = itemButtons[i]
    if not b then
        b = CreateFrame("Button", "QuestGPSTrackerItem" .. i, UIParent, "SecureActionButtonTemplate")
        b:SetSize(ITEM_SIZE, ITEM_SIZE)
        b:SetAttribute("type", "item")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.cooldown = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
        b.cooldown:SetAllPoints()
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, self.onLeft and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            if self.itemId then
                GameTooltip:SetHyperlink("item:" .. self.itemId)
            else
                GameTooltip:SetQuestLogSpecialItem(self.logIndex)
            end
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        itemButtons[i] = b
    end
    return b
end

-- Secure buttons can't move or change in combat: they're laid out again once it ends. They sit on the screen over
-- their quest's card, under its level badge (or where it would be, with badges off), for the cards scrolled into
-- view.
local function PlaceItems()
    if InCombatLockdown() then
        itemsPending = true
    else
        itemsPending = false
        local n = 0
        local left, top = frame:GetLeft(), frame:GetTop()
        local onLeft = TF.Corner():find("LEFT") ~= nil
        local scale = left and frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local viewTop = top and (top - Edge() - TITLE_H)
        local scrolled, viewH = scroll:GetVerticalScroll(), scroll:GetHeight()
        local below = CARD_GAP + 3 + Settings().titleSize + 4 + ITEM_GAP + ITEM_SIZE / 2
        for _, b in ipairs(frame:IsShown() and left and visible or {}) do
            local r = b.row
            -- the route card's next stop: an objective's quest item, or an item to use from the bags (one that
            -- starts a quest)
            local onRoute = r.kind == "route" and (r.qid ~= nil or r.item ~= nil)
            local mid = b.y - (onRoute and ROUTE_ITEM_Y or below) + scrolled
            local inView = mid <= 0 and mid >= -viewH
            local entry = (r.kind == "quest" or onRoute) and inView and r.qid and NS.Player.state.entries[r.qid]
            local link, icon, itemId = nil, nil, nil
            if entry then
                link, icon, itemId = QuestItem(r.qid)
            elseif onRoute and inView and r.item then
                link, icon, itemId = "item:" .. r.item, GetItemIcon(r.item), r.item
            end
            if link then
                n = n + 1
                local ib = ItemButton(n)
                ib.logIndex, ib.itemId = entry and entry.index, itemId
                ib:SetAttribute("item", link:match("(item:[%d:%-]+)") or link)
                ib.icon:SetTexture(icon)
                local start, duration, enable
                if itemId then
                    start, duration, enable = GetItemCooldown(itemId)
                else
                    start, duration, enable = GetQuestLogSpecialItemCooldown(entry.index)
                end
                CooldownFrame_SetTimer(ib.cooldown, start or 0, duration or 0, enable or 0)
                ib:ClearAllPoints()
                -- on UIParent, so it copies the layer of the card it sits on: just above it, never above what covers it
                ib:SetFrameStrata(frame:GetFrameStrata())
                ib:SetFrameLevel(b:GetFrameLevel() + 1)
                ib.onLeft = onLeft
                ib:SetSize(ITEM_SIZE * scale, ITEM_SIZE * scale)
                ib:SetPoint("CENTER", UIParent, "BOTTOMLEFT", (left + Edge() + BADGE_X + BADGE_W / 2) * scale,
                    (viewTop + mid) * scale)
                ib:Show()
            end
        end
        for i = n + 1, #itemButtons do
            itemButtons[i]:Hide()
        end
    end
end

------------------------------------------------------------------------ layout

-- A title bar icon: muted at rest, full color under the mouse, the accent color while b.lit() says so
local function PaintIcon(b)
    local lit = b.lit and b.lit()
    b.icon:SetDesaturated(not (b.hovered and b.crop))
    b.icon:SetVertexColor(unpack(b.hovered and C.text or lit and C.accent or C.muted))
end

local function Toggle(region, on)
    if on then
        region:Show()
    else
        region:Hide()
    end
end

-- Scrolls by delta lines of text
function TF.Scroll(delta)
    local range = scroll:GetVerticalScrollRange() or 0
    scroll:SetVerticalScroll(math.max(0, math.min(range, scroll:GetVerticalScroll() + delta * SCROLL_STEP)))
end

-- In combat or an instance, the In Combat and In Dungeons settings can fold the tracker to its title or hide it
local inCombat, inInstance = false, false
TF.SetSituation = function(combat, instance)
    inCombat, inInstance = combat, instance
    TF.Refresh()
end

local function Situation(s)
    local combat = inCombat and s.inCombat or "show"
    local instance = inInstance and s.inDungeon or "show"
    return combat == "hide" or instance == "hide", s.minimized or combat == "minimize" or instance == "minimize"
end

-- Where every card sits and how tall it is, as one number: the same number means the same layout
local function Layout(list, rowH)
    local sum = #list
    for i, r in ipairs(list) do
        sum = (sum * 31 + i * RowHeight(r, rowH) + (r.qid or 0) + #r.kind) % 2147483647
    end
    return sum
end

local function ItemsShown()
    local any = false
    for _, b in ipairs(itemButtons) do
        any = any or b:IsShown()
    end
    return any
end

-- In combat the item buttons can't move, so while one shows the cards keep their places: a refresh that would move
-- them waits for combat to end
local shownLayout, layoutHeld = nil, false
local refreshWanted = false

-- Events ask for a redraw this way, so several in one frame (a kill rereads the log, the route and the reputation)
-- redraw once, on the next frame
function TF.RefreshSoon()
    refreshWanted = true
end

function TF.RefreshPending()
    if refreshWanted then
        TF.Refresh()
    end
end

-- The rows to show, each card's last row marked, with room made for the item buttons
local function BuildRows(s, rowH)
    local list = T.Rows(NS.Player.state, Options())
    for i, r in ipairs(list) do
        local nextRow = list[i + 1]
        r.last = (r.kind == "quest" or r.kind == "entry" or r.kind == "objective")
            and not (nextRow and nextRow.kind == "objective")
        r.below = r.kind == "header" and i > 1 and list[i - 1].last
        r.short = IsShort(r)
    end
    MakeRoomForItems(list, rowH)
    return list
end

-- Sizes the frame and its scroll view for the rows: the rows scroll inside a view at most the room high, with the
-- scroll bar beside them when they don't fit. Returns the view's height, the rows' width and their total height.
local function SizeFrame(s, folded, rowH)
    local edge = Edge()
    titleX = s.levels and TITLE_X or BADGE_X
    local room = s.maxHeight - TITLE_H - PAD - 2 * edge
    local total = 0
    for _, r in ipairs(rows) do
        total = total + RowHeight(r, rowH)
    end
    local viewH = folded and 0 or math.min(total, room)
    barWanted = viewH > 0 and total > room
    local barW = barWanted and SCROLL_W or 0
    local width = s.width - 2 * edge - barW
    frame:SetWidth(s.width)
    frame:SetHeight(TITLE_H + 2 * edge + (viewH > 0 and (viewH + PAD) or 0))
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", edge, -edge - TITLE_H)
    scroll:SetPoint("TOPRIGHT", -edge - barW, -edge - TITLE_H)
    scroll:SetHeight(math.max(1, viewH))
    content:SetWidth(width)
    content:SetHeight(math.max(1, total))
    Toggle(scroll, viewH > 0)
    Toggle(scrollBar, barWanted)
    chipText:SetText(#NS.Player.state.order .. " / " .. (MAX_QUESTLOG_QUESTS or 25))
    chip:SetWidth(chipText:GetStringWidth() + 10)
    minimize.label:SetText(folded and "+" or "-")
    PaintIcon(routeButton)
    return viewH, width, total
end

-- Lays the rows down the scroll view from the row pool, the pool's spare rows hidden
local function PlaceRows(s, viewH, width, total, rowH)
    for i = #visible, 1, -1 do
        visible[i] = nil
    end
    local y = 0
    for i = 1, viewH > 0 and #rows or 0 do
        local r = rows[i]
        local b = rowPool[i]
        if not b then
            b = NewRow()
            rowPool[i] = b
        end
        local h = RowHeight(r, rowH)
        b.row = r
        b.y, b.h = y, h
        b:SetHeight(h)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
        b:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
        DrawRow(b, r, s, width, rowH)
        b:Show()
        visible[i] = b
        y = y - h
    end
    for i = #visible + 1, #rowPool do
        rowPool[i]:Hide()
    end
    scroll:UpdateScrollChildRect()
    local most = math.max(0, total - viewH)
    if scroll:GetVerticalScroll() > most then
        scroll:SetVerticalScroll(most)
    end
end

function TF.Refresh()
    refreshWanted = false
    if frame then
        local s = Settings()
        local hidden, folded = Situation(s)
        local shown = s.enabled and (#NS.Player.state.order > 0 or NS.Router.active or #TF.Cards() > 0
            or #TF.Sections() > 0) and not hidden
        local rowH = s.titleSize + 4
        objectiveH = s.objectiveSize + 4
        local newRows = shown and BuildRows(s, rowH)
        local layout = newRows and Layout(newRows, rowH) or 0
        layoutHeld = InCombatLockdown() and ItemsShown() and layout ~= shownLayout
        if layoutHeld then
            itemsPending = true
        elseif shown then
            shownLayout = layout
            rows = newRows
            frame:Show()
            local viewH, width, total = SizeFrame(s, folded, rowH)
            PlaceRows(s, viewH, width, total, rowH)
            PlaceItems()
        else
            frame:Hide()
            for i = #visible, 1, -1 do
                visible[i] = nil
            end
            PlaceItems()
        end
    end
end

function TF.RefreshCards()
    local cards = TF.Cards()
    local shownCount, sameHeights = 0, true
    for _, r in ipairs(rows) do
        if r.kind == "card" then
            shownCount = shownCount + 1
            local c = cards[shownCount]
            sameHeights = sameHeights and c ~= nil and r.short == ((c.later or "") == "")
        end
    end
    if frame and frame:IsShown() and shownCount == #cards and sameHeights then
        for i, b in ipairs(visible) do
            if b.row.kind == "card" then
                b.row.card = cards[i]
                DrawCard(b.card, b.row)
            end
        end
    else
        TF.Refresh()
    end
end

-- The corner of the tracker that stays put while it grows and shrinks: the one the Anchor setting names, or for
-- Auto the one facing the nearest screen corner, so a tracker at the bottom grows upward
TF.ANCHORS = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }

function TF.CornerFor(anchor, cx, cy, screenW, screenH)
    local corner = anchor
    if anchor == nil or anchor == "auto" then
        corner = (cy > screenH / 2 and "TOP" or "BOTTOM") .. (cx > screenW / 2 and "RIGHT" or "LEFT")
    end
    return corner
end

function TF.Corner()
    local p = Settings().point
    return p and p[1] or "TOPRIGHT"
end

-- Pins the tracker by its anchor corner where it now stands, and saves that. A pixel-scaled tracker measures in
-- its own units, so the screen's size is taken in them too, and the offsets land on whole pixels.
function TF.Reanchor()
    local left = frame and frame:GetLeft()
    local right, top, bottom = left and frame:GetRight(), left and frame:GetTop(), left and frame:GetBottom()
    if left and top then
        local cx, cy = frame:GetCenter()
        local k = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
        local w, h = UIParent:GetWidth() * k, UIParent:GetHeight() * k
        local corner = TF.CornerFor(Settings().anchor, cx, cy, w, h)
        local x = corner:find("LEFT") and left or (right - w)
        local y = corner:find("TOP") and (top - h) or bottom
        if NS.db.pixelScale then
            x, y = S.Snap(frame, x), S.Snap(frame, y)
        end
        Settings().point = { corner, corner, x, y }
        frame:ClearAllPoints()
        frame:SetPoint(corner, UIParent, corner, x, y)
    end
end

local function PlaceFrame()
    local p = Settings().point or { "TOPRIGHT", "TOPRIGHT", -80, -230 }
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

function TF.ResetPosition()
    Settings().point = nil
    if frame then
        PlaceFrame()
        TF.Reanchor()
        TF.Refresh()
    end
end

-- The background is a panel of its own under the rows, so it fades alone in every theme
function TF.ApplyOpacity()
    if frame then
        frame.panel:SetAlpha(Settings().opacity)
    end
end

-- An icon button in the title bar (PaintIcon above), with tooltip() as its tooltip. crop trims a stock icon's
-- border.
local function TitleIcon(bar, texture, crop, onClick, tooltip)
    local b = CreateFrame("Button", nil, bar)
    b:SetSize(14, 14)
    b.crop = crop
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexture(texture)
    if crop then
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    b:SetScript("OnClick", function(self)
        onClick()
        PaintIcon(self)
        GameTooltip:SetText(tooltip())
    end)
    b:SetScript("OnEnter", function(self)
        self.hovered = true
        PaintIcon(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(tooltip())
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.hovered = false
        PaintIcon(self)
        GameTooltip:Hide()
    end)
    PaintIcon(b)
    return b
end

function TF.Build()
    frame = CreateFrame("Frame", "QuestGPSTracker", UIParent)
    frame:SetFrameStrata("LOW")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    NS.PixelScale(frame, TF.Reanchor)
    PlaceFrame()
    -- always on the screen, so it's a quiet panel rather than a window
    frame.panel = CreateFrame("Frame", nil, frame)
    frame.panel:SetFrameLevel(math.max(0, frame:GetFrameLevel() - 1))
    frame.panel:SetAllPoints()
    S.Well(frame.panel)
    TF.ApplyOpacity()
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta) TF.Scroll(-delta * 2) end)

    local edge = Edge()
    local bar = CreateFrame("Button", nil, frame)
    bar:SetPoint("TOPLEFT", edge, -edge)
    bar:SetPoint("TOPRIGHT", -edge, -edge)
    bar:SetHeight(TITLE_H)
    S.Rule(bar, "BOTTOM", "header")
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function()
        if not Settings().locked then
            frame:StartMoving()
        end
    end)
    bar:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        TF.Reanchor()
        TF.Refresh()
    end)
    title = S.Text(bar, "normal", C.heading)
    title:SetPoint("LEFT", PAD, 0)
    title:SetText("Quests")
    minimize = S.Button(bar, "-", "ghost", 20, function()
        Settings().minimized = not Settings().minimized
        TF.Refresh()
    end, "Minimize or expand the tracker.")
    minimize:SetHeight(TITLE_H - 4)
    minimize:SetPoint("RIGHT", -2, 0)
    local gear = TitleIcon(bar, "Interface\\Icons\\INV_Misc_Gear_01", true, function() NS.Options.Toggle() end,
        function() return "QuestGPS Options" end)
    gear:SetPoint("RIGHT", minimize, "LEFT", -4, 0)
    TF.gear = gear
    -- Route This Zone, or Stop Route while one runs, lit in the accent color then
    routeButton = TitleIcon(bar, "Interface\\Icons\\INV_Misc_Map_01", true, function()
        if NS.Router.active then
            NS.Router.Stop()
        else
            NS.Router.Start(nil)
        end
    end, function() return NS.Router.active and "Stop Route" or "Route This Zone" end)
    routeButton:SetPoint("RIGHT", gear, "LEFT", -6, 0)
    routeButton.lit = function() return NS.Router.active end
    TF.routeButton = routeButton
    local zoneButton = TitleIcon(bar, "Interface\\Icons\\INV_Misc_Book_09", true,
        function() NS.ZoneQuestsFrame.Toggle() end, function() return "Zone Quests" end)
    zoneButton:SetPoint("RIGHT", routeButton, "LEFT", -6, 0)
    TF.zoneButton = zoneButton
    local cleanupButton = TitleIcon(bar, "Interface\\Icons\\INV_Misc_Bag_08", true,
        function() NS.CleanupFrame.Toggle() end, function() return "Quest Item Clean-Up" end)
    cleanupButton:SetPoint("RIGHT", zoneButton, "LEFT", -6, 0)
    TF.cleanupButton = cleanupButton
    -- the quest count in a chip beside the title
    chip = CreateFrame("Frame", nil, bar)
    chip:SetHeight(14)
    chip:SetPoint("LEFT", title, "RIGHT", 6, 0)
    local chipBg = S.Solid(chip, "BACKGROUND", C.selected)
    chipBg:SetAllPoints()
    chipText = S.Text(chip, "small", C.muted)
    chipText:SetPoint("CENTER")

    -- the rows scroll in a scroll frame with the style kit's flat bar, shown only while they don't fit; the
    -- template shows its bar again whenever the range changes
    scroll = CreateFrame("ScrollFrame", "QuestGPSTrackerScroll", frame, "UIPanelScrollFrameTemplate")
    content = CreateFrame("Frame", nil, scroll)
    scroll:SetScrollChild(content)
    scrollBar = S.ScrollBar(scroll, "QuestGPSTrackerScroll")
    scroll:SetScript("OnMouseWheel", function(_, delta) TF.Scroll(-delta * 2) end)
    scroll:HookScript("OnVerticalScroll", PlaceItems)
    scroll:HookScript("OnScrollRangeChanged", function() Toggle(scrollBar, barWanted) end)

    menu = S.ContextMenu()
    frame:HookScript("OnHide", function() menu:Hide() end)
    TF.frame = frame
end

------------------------------------------------------------------------ the stock watch frame

local hiddenParent = CreateFrame("Frame")
hiddenParent:Hide()

-- Moves the stock tracker out of sight while ours is on (its item buttons are secure, so out of combat only)
function TF.ApplyStockTracker()
    if WatchFrame and not InCombatLockdown() then
        WatchFrame:SetParent(Settings().enabled and hiddenParent or UIParent)
    end
end

------------------------------------------------------------------------ events

-- Whether the once-a-second refresh would change anything: a quest is timed, or a finished line is still fading
-- out. Events refresh the rest, and the player moving only changes distances (TF.UpdateDistances), so standing still
-- or walking makes next to no garbage.
local tickedX, tickedY
local NONE = {}
function TF.NeedsTick()
    local needed = false
    for _, entry in pairs(NS.Player.state.entries) do
        needed = needed or entry.timeLeft ~= nil
    end
    local now, fade = GetTime(), Settings().fade + 1
    -- lines kept for good never fade, so they need no tick
    for _, at in pairs(fade <= NS.Tracker.KEEP_DONE and doneAt or NONE) do
        needed = needed or now - at < fade
    end
    return needed
end

-- A distance as its text shows it (FormatDistance: whole yards, tenths of a thousand past a thousand), and the
-- minutes FormatTrip adds, without making the text
local function ShownAs(d, level)
    local seconds = d and d * NS.Travel.RIDE_DETOUR / NS.Travel.RideSpeed(level or 1) or 0
    return d and ((d >= 1000 and math.floor(d / 100 + 0.5) * 100 or math.floor(d))
        + (seconds >= 60 and math.floor(seconds / 60 + 0.5) * 1e7 or 0)) or -1
end

-- The player moved: the shown rows' distances are written again where their text changes (a full refresh made ~30
-- KB a second while walking). Returns false when that isn't enough: with Nearest First, a quest now nearer than the
-- one above it in its heading needs the rows sorted again.
function TF.UpdateDistances()
    local state = NS.Player.state
    local x, y, map, key = NS.Position.Player()
    local here = key and NS.Spawns.MapArea(key)
    local nearest = Settings().sort == "distance"
    local inOrder, above = true, nil
    for _, b in ipairs(x and visible or NONE) do
        local r = b.row
        if r.kind == "quest" and not r.timeLeft then
            local d = T.Distance(state, r.qid, map, x, y, here and here[2] or nil)
            if ShownAs(d) ~= ShownAs(r.distance) then
                r.distance = d
                b.right:SetText(T.FormatDistance(d))
            end
            inOrder = inOrder and not (nearest and above and (d or math.huge) < above)
            above = d or math.huge
        elseif r.kind == "route" and r.stop then
            local d = TF.StopDistance(r.stop, x, y, map, here)
            if ShownAs(d, state.level) ~= ShownAs(r.distance, state.level) then
                r.distance = d
                b.card.distance:SetText(T.FormatTrip(d, state.level))
            end
        elseif r.kind == "header" then
            above = nil
        end
    end
    return inOrder
end

local sinceTick = 0
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", NS.Timed(function(_, elapsed)
    TF.RefreshPending()
    sinceTick = sinceTick + elapsed
    if sinceTick >= 1 then
        sinceTick = 0
        local x, y = NS.Position.Player()
        local moved = x ~= tickedX or y ~= tickedY
        tickedX, tickedY = x, y
        if TF.NeedsTick() or (moved and not TF.UpdateDistances()) then
            TF.Refresh()
        end
    end
end))

NS.On("QGPS_DB_READY", function()
    NS.db.tracker = NS.db.tracker or {}
    for k, v in pairs(T.defaults) do
        if NS.db.tracker[k] == nil then
            NS.db.tracker[k] = v
        end
    end
    NS.db.collapsed = NS.db.collapsed or {}
end)

NS.On("PLAYER_LOGIN", function()
    TF.Build()
    TF.ApplyStockTracker()
    TF.Refresh()
    TF.Reanchor()
end)

NS.On("QGPS_STATE_CHANGED", TF.RefreshSoon)
NS.On("QGPS_FOCUS_CHANGED", TF.RefreshSoon)
NS.On("QGPS_ROUTE_CHANGED", TF.RefreshSoon)
NS.On("QGPS_ACHIEVEMENTS_CHANGED", TF.RefreshSoon)
local function InInstance()
    local inside, kind = IsInInstance()
    return inside and (kind == "party" or kind == "raid") or false
end

-- entering or leaving a dungeon also changes what a focused quest's card says
-- a new zone also places the zone groups again for Nearest First
-- Refreshed once, on the next frame: SetSituation's refresh and another here worked every quest's distance out twice
-- in the frame the minimap and the route also take on the new zone (73 ms in game)
local function ZoneChanged()
    inInstance = InInstance()
    TF.RankStale()
    TF.RefreshSoon()
end
NS.On("ZONE_CHANGED_NEW_AREA", ZoneChanged)
NS.On("PLAYER_ENTERING_WORLD", ZoneChanged)
NS.On("PLAYER_REGEN_DISABLED", function() TF.SetSituation(true, inInstance) end)
NS.On("PLAYER_REGEN_ENABLED", function()
    TF.SetSituation(false, inInstance)
    TF.ApplyStockTracker()
    if layoutHeld then
        TF.Refresh()
    end
end)
NS.On("BAG_UPDATE_COOLDOWN", TF.RefreshSoon)
