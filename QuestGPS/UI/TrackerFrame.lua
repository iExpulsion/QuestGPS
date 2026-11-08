local _, NS = ...

-- The quest tracker window: NS.Tracker's rows in a movable panel that replaces the stock watch frame

local S = NS.Style
local C = S.colors
local T = NS.Tracker
local STATUS = NS.STATUS

local TF = {}
NS.TrackerFrame = TF

local TITLE_H, PAD = 22, 6
local ROW_H = { small = 14, normal = 16 }
local INDENT = { header = 4, quest = 10, objective = 22, routeHeader = 4, route = 10 }
local ROUTE_ROWS = 3
local ITEM_SIZE = 18

local frame, title, count, minimize, menu
local rows, rowPool = {}, {}
local itemButtons = {}
local offset = 0
local doneAt = {}
local itemsPending = false

local function Settings()
    return NS.db.tracker
end

-- Mode, pins, collapsed headings and the order they're shown in
local function Options()
    local s = Settings()
    local state = NS.Player.state
    local distances = {}
    local x, y, map = NS.Position.Player()
    if x then
        for qid in pairs(state.entries) do
            distances[qid] = T.Distance(state, qid, map, x, y)
        end
    end
    local route
    local RT = NS.Router
    if RT.active then
        local _, left = RT.Next()
        route = { left = left, stops = {} }
        for _, stop in ipairs(RT.route) do
            if #route.stops < ROUTE_ROWS and not RT.skipped[stop.key] and not RT.IsDone(stop, state) then
                route.stops[#route.stops + 1] = { label = stop.label, distance = x and NS.Route.Distance(x, y, stop.x, stop.y) }
            end
        end
    end
    return {
        mode = s.mode, zone = GetRealZoneText(), pinned = NS.charDB.pinned, collapsed = NS.charDB.collapsed,
        distances = distances, focus = T.focus, now = GetTime(), doneAt = doneAt, fade = s.fade, sort = s.sort,
        route = route,
    }
end

------------------------------------------------------------------------ menu

local MENU_W = 150
local function MenuItem(i)
    local item = menu.items[i]
    if not item then
        item = CreateFrame("Button", nil, menu)
        item:SetHeight(S.CONTROL_H)
        local m = S.metrics.menuInset
        item:SetPoint("TOPLEFT", m, -m - (i - 1) * S.CONTROL_H)
        item:SetPoint("TOPRIGHT", -m, -m - (i - 1) * S.CONTROL_H)
        S.Highlight(item)
        item.text = S.Text(item, "small")
        item.text:SetPoint("LEFT", 8, 0)
        item.text:SetPoint("RIGHT", -8, 0)
        item:SetScript("OnClick", function(self)
            menu:Hide()
            self.action()
        end)
        menu.items[i] = item
    end
    return item
end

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
    local pinned = NS.charDB.pinned[qid]
    local options = {
        { text = T.focus == qid and "Stop Focusing" or "Focus", action = function()
            T.SetFocus(T.focus ~= qid and qid or nil)
        end },
        TF.RouteOption(qid),
        { text = "Show on Map", action = function()
            ShowUIPanel(WorldMapFrame)
            SetMapToCurrentZone()
        end },
        { text = pinned and "Unpin" or "Pin", action = function()
            NS.charDB.pinned[qid] = not pinned or nil
            TF.Refresh()
        end },
        { text = "Link to Chat", action = function() LinkQuest(qid) end },
    }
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
        { text = "Abandon", action = function()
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

-- Stop Route while one runs; otherwise a route through the quest's zone, named, and greyed out when that zone
-- is on another continent
function TF.RouteOption(qid)
    local RT = NS.Router
    local option
    if RT.active then
        option = { text = "Stop Route", action = RT.Stop }
    else
        local x, y, map, playerKey = NS.Position.Player()
        local key, sameContinent = RT.QuestZone(NS.Player.state, qid, map, x, y)
        local area = key and NS.Spawns.MapArea(key)
        if not area or key == playerKey then
            option = { text = "Route This Zone", action = function() RT.Start(nil) end }
        elseif sameContinent then
            option = { text = "Route " .. area[8], action = function() RT.Start(key) end }
        else
            option = { text = "Route " .. area[8] .. " (Other Continent)", disabled = true }
        end
    end
    return option
end

-- The route rows' menu
function TF.RouteMenuOptions()
    local RT = NS.Router
    return {
        { text = "Skip This Stop", action = RT.Skip },
        { text = "Plan Again", action = function() RT.Update(true) end },
        { text = "Stop Route", action = RT.Stop },
    }
end

local function OpenMenu(row, options)
    local width = MENU_W
    for i, opt in ipairs(options) do
        local item = MenuItem(i)
        item.text:SetText(opt.text)
        item.text:SetTextColor(unpack(opt.disabled and C.disabled or opt.text == "Abandon" and C.bad or C.text))
        item.action = opt.action
        if opt.disabled then
            item:Disable()
        else
            item:Enable()
        end
        item:Show()
        width = math.max(width, item.text:GetStringWidth() + 16 + 2 * S.metrics.menuInset)
    end
    menu:SetWidth(width)
    for i = #options + 1, #menu.items do
        menu.items[i]:Hide()
    end
    menu:SetHeight(#options * S.CONTROL_H + 2 * S.metrics.menuInset)
    menu.owner = row
    menu:ClearAllPoints()
    if TF.Corner():find("LEFT") then
        menu:SetPoint("TOPLEFT", row, "TOPRIGHT", 2, 0)
    else
        menu:SetPoint("TOPRIGHT", row, "TOPLEFT", -2, 0)
    end
    S.CloseMenus()
    menu:Show()
end

------------------------------------------------------------------------ rows

local function OnRowClick(self, button)
    local r = self.row
    if r.kind == "header" then
        NS.charDB.collapsed[r.text] = not NS.charDB.collapsed[r.text] or nil
        TF.Refresh()
    elseif r.kind == "route" or r.kind == "routeHeader" then
        OpenMenu(self, TF.RouteMenuOptions())
    elseif IsShiftKeyDown() then
        LinkQuest(r.qid)
    elseif button == "RightButton" then
        OpenMenu(self, TF.MenuOptions(r.qid))
    else
        T.SetFocus(T.focus ~= r.qid and r.qid or nil)
    end
end

local function NewRow()
    local b = CreateFrame("Button", nil, frame)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    S.Highlight(b)
    b.focusBar = b:CreateTexture(nil, "ARTWORK")
    b.focusBar:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.focusBar:SetVertexColor(unpack(C.accent))
    b.focusBar:SetPoint("TOPLEFT", 0, 0)
    b.focusBar:SetPoint("BOTTOMLEFT", 0, 0)
    b.focusBar:SetWidth(2)
    b.text = S.Text(b, "normal")
    b.right = S.Text(b, "small", C.muted)
    b.right:SetJustifyH("RIGHT")
    b.right:SetPoint("RIGHT", -PAD, 0)
    b.text:SetPoint("RIGHT", b.right, "LEFT", -4, 0)
    b:SetScript("OnClick", OnRowClick)
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta) TF.Scroll(-delta * 2) end)
    return b
end

local function RowColor(r)
    local color
    if r.kind == "header" or r.kind == "routeHeader" then
        color = C.heading
    elseif r.kind == "route" then
        color = r.next and C.accent or C.text
    elseif r.kind == "quest" then
        local c = GetQuestDifficultyColor(r.level)
        color = { c.r, c.g, c.b, 1 }
    elseif r.turnIn then
        color = C.good
    elseif r.failed then
        color = C.bad
    elseif r.done then
        color = C.disabled
    else
        color = C.text
    end
    return color
end

local function RightText(r)
    local text = ""
    if r.kind == "header" then
        text = r.collapsed and ("+" .. r.count) or ""
    elseif r.kind == "routeHeader" then
        text = r.count .. " left"
    elseif r.kind == "route" then
        text = T.FormatDistance(r.distance)
    elseif r.kind == "quest" then
        text = r.timeLeft and T.FormatTime(r.timeLeft) or T.FormatDistance(r.distance)
    end
    return text
end

------------------------------------------------------------------------ quest item buttons

-- On UIParent rather than the tracker: a frame with secure children can't be moved, sized or hidden in combat
local function ItemButton(i)
    local b = itemButtons[i]
    if not b then
        b = CreateFrame("Button", "QuestGPSTrackerItem" .. i, UIParent, "SecureActionButtonTemplate")
        b:SetFrameStrata("MEDIUM")
        b:SetSize(ITEM_SIZE, ITEM_SIZE)
        b:SetAttribute("type", "item")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.cooldown = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
        b.cooldown:SetAllPoints()
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, self.onLeft and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            GameTooltip:SetQuestLogSpecialItem(self.logIndex)
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        itemButtons[i] = b
    end
    return b
end

-- Secure buttons can't move or change in combat: they're laid out again once it ends. They're placed at the
-- tracker rows' screen positions, outside the tracker's edge away from the screen side it's anchored to.
local function PlaceItems(visible)
    if InCombatLockdown() then
        itemsPending = true
    else
        itemsPending = false
        local n = 0
        local left, top = frame:GetLeft(), frame:GetTop()
        local onLeft = TF.Corner():find("LEFT") ~= nil
        local scale = left and frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
        for _, b in ipairs(frame:IsShown() and left and visible or {}) do
            local r = b.row
            local entry = r.kind == "quest" and NS.Player.state.entries[r.qid]
            local link, icon = nil, nil
            if entry then
                link, icon = GetQuestLogSpecialItemInfo(entry.index)
            end
            if link then
                n = n + 1
                local ib = ItemButton(n)
                ib.logIndex = entry.index
                ib:SetAttribute("item", link:match("(item:[%d:%-]+)") or link)
                ib.icon:SetTexture(icon)
                local start, duration, enable = GetQuestLogSpecialItemCooldown(entry.index)
                CooldownFrame_SetTimer(ib.cooldown, start or 0, duration or 0, enable or 0)
                ib:ClearAllPoints()
                ib.onLeft = onLeft
                if onLeft then
                    ib:SetPoint("LEFT", UIParent, "BOTTOMLEFT", (frame:GetRight() + 2) * scale, (top + b.y - b.h / 2) * scale)
                else
                    ib:SetPoint("RIGHT", UIParent, "BOTTOMLEFT", (left - 2) * scale, (top + b.y - b.h / 2) * scale)
                end
                ib:Show()
            end
        end
        for i = n + 1, #itemButtons do
            itemButtons[i]:Hide()
        end
    end
end

------------------------------------------------------------------------ layout

function TF.Scroll(delta)
    offset = math.max(0, offset + delta)
    TF.Refresh()
end

function TF.Refresh()
    if frame then
        local s = Settings()
        local shown = s.enabled and (#NS.Player.state.order > 0 or NS.Router.active)
        if shown then
            frame:Show()
            rows = T.Rows(NS.Player.state, Options())
            local rowH = ROW_H[s.font] or ROW_H.normal
            local fit = math.max(1, math.floor((s.maxHeight - TITLE_H - PAD) / rowH))
            offset = math.min(offset, math.max(0, #rows - fit))
            local visibleCount = s.minimized and 0 or math.min(fit, #rows - offset)
            frame:SetWidth(s.width)
            frame:SetHeight(TITLE_H + (visibleCount > 0 and (visibleCount * rowH + PAD) or 0))
            count:SetText(#NS.Player.state.order .. (offset > 0 and "  ^" or "") ..
                ((offset + visibleCount < #rows) and "  v" or ""))
            minimize.label:SetText(s.minimized and "+" or "-")
            local visible = {}
            for i = 1, visibleCount do
                local r = rows[offset + i]
                local b = rowPool[i]
                if not b then
                    b = NewRow()
                    rowPool[i] = b
                end
                b.row = r
                b.y, b.h = -TITLE_H - (i - 1) * rowH, rowH
                b:SetHeight(rowH)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, b.y)
                b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, b.y)
                S.SetFont(b.text, r.kind == "objective" and "small" or s.font)
                -- a fixed height keeps long titles to one line, cut with an ellipsis
                b.text:SetHeight(rowH)
                b.text:SetPoint("LEFT", INDENT[r.kind], 0)
                b.text:SetText(r.kind == "header" and (r.collapsed and "+ " or "- ") .. r.text
                    or r.kind == "quest" and r.text .. NS.QuestBadge(r.qid) or r.text)
                b.text:SetTextColor(unpack(RowColor(r)))
                b.right:SetText(RightText(r))
                if r.kind == "quest" and r.focused then
                    b.focusBar:Show()
                else
                    b.focusBar:Hide()
                end
                b:Show()
                visible[i] = b
            end
            for i = visibleCount + 1, #rowPool do
                rowPool[i]:Hide()
            end
            PlaceItems(visible)
        else
            frame:Hide()
            PlaceItems({})
        end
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

-- Pins the tracker by its anchor corner where it now stands, and saves that
function TF.Reanchor()
    local left = frame and frame:GetLeft()
    local right, top, bottom = left and frame:GetRight(), left and frame:GetTop(), left and frame:GetBottom()
    if left and top then
        local cx, cy = frame:GetCenter()
        local w, h = UIParent:GetWidth(), UIParent:GetHeight()
        local corner = TF.CornerFor(Settings().anchor, cx, cy, w, h)
        local x = corner:find("LEFT") and left or (right - w)
        local y = corner:find("TOP") and (top - h) or bottom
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

function TF.ApplyOpacity()
    if frame then
        local c = C.window
        frame:SetBackdropColor(c[1], c[2], c[3], Settings().opacity)
    end
end

function TF.Build()
    frame = CreateFrame("Frame", "QuestGPSTracker", UIParent)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    PlaceFrame()
    S.Panel(frame, C.window, nil)
    TF.ApplyOpacity()
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta) TF.Scroll(-delta * 2) end)

    local bar = CreateFrame("Button", nil, frame)
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("TOPRIGHT")
    bar:SetHeight(TITLE_H)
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
    end, "Minimize or expand the tracker")
    minimize:SetHeight(TITLE_H - 4)
    minimize:SetPoint("RIGHT", -2, 0)
    local gear = CreateFrame("Button", nil, bar)
    gear:SetSize(14, 14)
    gear:SetPoint("RIGHT", minimize, "LEFT", -4, 0)
    gear.icon = gear:CreateTexture(nil, "ARTWORK")
    gear.icon:SetAllPoints()
    gear.icon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
    gear.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    gear.icon:SetDesaturated(true)
    gear.icon:SetVertexColor(unpack(C.muted))
    gear:SetScript("OnClick", function() NS.Options.Toggle() end)
    gear:SetScript("OnEnter", function(self)
        self.icon:SetDesaturated(false)
        self.icon:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("QuestGPS Options")
        GameTooltip:Show()
    end)
    gear:SetScript("OnLeave", function(self)
        self.icon:SetDesaturated(true)
        self.icon:SetVertexColor(unpack(C.muted))
        GameTooltip:Hide()
    end)
    TF.gear = gear
    count = S.Text(bar, "small", C.muted)
    count:SetPoint("RIGHT", gear, "LEFT", -4, 0)

    menu = CreateFrame("Frame", nil, frame)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetWidth(MENU_W)
    S.Frame(menu, "menu")
    menu:EnableMouse(true)
    menu:Hide()
    menu.items = {}
    S.TrackPopup(menu)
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

-- Whether the once-a-second refresh would change anything: the player moved (distances), a quest is timed, or a
-- finished line is still fading out. Events refresh the rest, so standing still makes no garbage.
local tickedX, tickedY
local NONE = {}
function TF.NeedsTick()
    local x, y = NS.Position.Player()
    local needed = x ~= tickedX or y ~= tickedY
    tickedX, tickedY = x, y
    for _, entry in pairs(not needed and NS.Player.state.entries or NONE) do
        needed = needed or entry.timeLeft ~= nil
    end
    local now, fade = GetTime(), Settings().fade + 1
    for _, at in pairs(doneAt) do
        needed = needed or now - at < fade
    end
    return needed
end

local sinceTick = 0
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function(_, elapsed)
    sinceTick = sinceTick + elapsed
    if sinceTick >= 1 then
        sinceTick = 0
        if TF.NeedsTick() then
            TF.Refresh()
        end
    end
end)

NS.On("QGPS_DB_READY", function()
    NS.db.tracker = NS.db.tracker or {}
    for k, v in pairs(T.defaults) do
        if NS.db.tracker[k] == nil then
            NS.db.tracker[k] = v
        end
    end
    NS.charDB.pinned = NS.charDB.pinned or {}
    NS.charDB.collapsed = NS.charDB.collapsed or {}
end)

NS.On("PLAYER_LOGIN", function()
    TF.Build()
    TF.ApplyStockTracker()
    TF.Refresh()
    TF.Reanchor()
end)

NS.On("QGPS_STATE_CHANGED", TF.Refresh)
NS.On("QGPS_FOCUS_CHANGED", TF.Refresh)
NS.On("QGPS_ROUTE_CHANGED", TF.Refresh)
NS.On("ZONE_CHANGED_NEW_AREA", TF.Refresh)
NS.On("PLAYER_REGEN_ENABLED", function()
    if itemsPending then
        TF.Refresh()
    end
    TF.ApplyStockTracker()
end)
NS.On("BAG_UPDATE_COOLDOWN", TF.Refresh)
