local _, NS = ...

-- The options window: a sidebar of pages, each a column of settings that apply as they change. /qgps, the
-- tracker's gear and Interface Options > AddOns > QuestGPS open it.

local S = NS.Style
local C = S.colors

local O = {}
NS.Options = O

local W, H, TITLE_H, NAV_W, NAV_H = 600, 450, 30, 150, 28
local ROW_H, LABEL_W, CONTROL_W = 32, 200, 220

local frame, current

------------------------------------------------------------------------ the settings

local function MarkersChanged()
    NS.MapPins.Invalidate()
    if WorldMapFrame:IsShown() then
        NS.MapPins.Draw()
    end
end

local function Markers()
    return NS.db.markers
end

local function Tracker()
    return NS.db.tracker
end

local function MarkersOn()
    return Markers().enabled
end

local function TrackerOn()
    return Tracker().enabled
end

local function Percent(v)
    return v .. "%"
end

-- A check, slider or dropdown on a field of a settings table, applied by `apply` after each change
local function Check(label, tip, settings, field, apply, enabledIf)
    return {
        kind = "check", label = label, tip = tip, enabledIf = enabledIf,
        get = function() return settings()[field] end,
        set = function(v)
            settings()[field] = v
            apply()
        end,
    }
end

local function Slider(label, tip, settings, field, min, max, step, format, apply, enabledIf, scale)
    local k = scale or 1
    return {
        kind = "slider", label = label, tip = tip, enabledIf = enabledIf, min = min, max = max, step = step,
        format = format,
        get = function() return math.floor(settings()[field] * k + 0.5) end,
        set = function(v)
            settings()[field] = v / k
            apply()
        end,
    }
end

local function Dropdown(label, tip, settings, field, choices, default, apply, enabledIf)
    return {
        kind = "dropdown", label = label, tip = tip, enabledIf = enabledIf,
        choices = function() return choices end,
        get = function() return settings()[field] or default end,
        set = function(v)
            settings()[field] = v
            apply()
        end,
    }
end

local function TrackerChanged()
    NS.TrackerFrame.Refresh()
end

-- For server modules' own pages, which they add to O.PAGES before the window first opens
O.Check, O.Slider, O.Dropdown, O.MarkersChanged = Check, Slider, Dropdown, MarkersChanged

O.PAGES = {
    {
        key = "general", title = "General",
        settings = {
            {
                kind = "dropdown", label = "Theme",
                tip = "How QuestGPS's windows and menus are drawn. A new theme applies after a reload.",
                choices = function()
                    local list = {}
                    for _, skin in ipairs(S.Skins()) do
                        list[#list + 1] = { value = skin.key, text = skin.label, tooltip = skin.credit }
                    end
                    return list
                end,
                get = function() return NS.db.skin end,
                set = function(v) NS.SetSkin(v) end,
            },
            Check("Quest Lines on Tooltips",
                "Creature, object and item tooltips say which quest in your log needs them and your progress, and quest givers list their quests.",
                function() return NS.db end, "tooltips", function() end),
        },
    },
    {
        key = "markers", title = "Map Markers",
        settings = {
            Check("Show Markers", "Quest givers, turn-ins and objectives on the world map.", Markers, "enabled",
                MarkersChanged),
            Check("Minimap Markers", "The same markers on the minimap, for what's around you.", Markers, "minimap",
                MarkersChanged, MarkersOn),
            Check("Objective Markers", "Dots where the quests in your log send you: creatures, objects, loot and places to explore.",
                Markers, "objectives", MarkersChanged, MarkersOn),
            Check("Low-Level Quests", "Gray markers for quests far below your level.", Markers, "low", MarkersChanged,
                MarkersOn),
            Check("Turn-Ins for Unfinished Quests", "Gray markers where quests you haven't finished yet are turned in.",
                Markers, "unfinished", MarkersChanged, MarkersOn),
            Slider("Quests Above Your Level", "Red markers for quests you can take once you're up to this many levels higher.",
                Markers, "upcomingLevels", 0, 5, 1, function(v) return v == 0 and "Off" or ("+" .. v) end,
                MarkersChanged, MarkersOn),
            Slider("Marker Size", "How big the markers are on the world map and minimap.", Markers, "scale", 50, 200, 5,
                Percent, MarkersChanged, MarkersOn, 100),
        },
    },
    {
        key = "tracker", title = "Tracker",
        settings = {
            Check("Show Tracker", "QuestGPS's quest tracker in place of the stock one. Turned off, the stock tracker comes back.",
                Tracker, "enabled", function()
                    NS.TrackerFrame.ApplyStockTracker()
                    TrackerChanged()
                end),
            Dropdown("Quests", "Which quests the tracker lists.", Tracker, "mode", {
                { value = "all", text = "Every Quest" },
                { value = "zone", text = "This Zone's Quests" },
                { value = "pinned", text = "Pinned Quests" },
            }, "all", TrackerChanged, TrackerOn),
            Dropdown("Order", "How quests are ordered under each zone.", Tracker, "sort", {
                { value = "log", text = "Quest Log Order" },
                { value = "distance", text = "Nearest First" },
            }, "log", TrackerChanged, TrackerOn),
            Dropdown("Text Size", "The size of quest titles; objective lines stay small.", Tracker, "font", {
                { value = "small", text = "Small" },
                { value = "normal", text = "Normal" },
            }, "normal", TrackerChanged, TrackerOn),
            Slider("Width", "The tracker's width.", Tracker, "width", 160, 500, 10, nil, TrackerChanged, TrackerOn),
            Slider("Height Before Scrolling", "How tall the tracker grows before it scrolls.", Tracker, "maxHeight", 80,
                900, 20, nil, TrackerChanged, TrackerOn),
            Slider("Background Opacity", "How solid the tracker's background is.", Tracker, "opacity", 0, 100, 5, Percent,
                function() NS.TrackerFrame.ApplyOpacity() end, TrackerOn, 100),
            Slider("Finished Lines Stay", "Seconds a finished objective stays, grayed out, before it drops off.", Tracker,
                "fade", 0, 10, 1, function(v) return v .. "s" end, TrackerChanged, TrackerOn),
            Dropdown("Anchor", "The corner that stays put while the tracker grows and shrinks. Auto picks the one nearest the screen corner it's in, so a tracker at the bottom grows upward.",
                Tracker, "anchor", {
                    { value = "auto", text = "Auto" },
                    { value = "TOPLEFT", text = "Top Left" },
                    { value = "TOPRIGHT", text = "Top Right" },
                    { value = "BOTTOMLEFT", text = "Bottom Left" },
                    { value = "BOTTOMRIGHT", text = "Bottom Right" },
                }, "auto", function()
                    NS.TrackerFrame.Reanchor()
                    TrackerChanged()
                end),
            Check("Lock Tracker and Arrow", "Stops the tracker and the route arrow from being dragged.", Tracker, "locked",
                function() end),
            {
                kind = "button", label = "Tracker Position", text = "Reset", tip = "Puts the tracker back at its default place.",
                set = function() NS.TrackerFrame.ResetPosition() end,
            },
        },
    },
    {
        key = "routes", title = "Routes",
        settings = {
            Check("Completionist Assist",
                "Routes also pick up every quest in the zone you can take, low-level ones included, and the follow-ups each turn-in opens.",
                function() return NS.db.route end, "completionist", function()
                    if NS.Router.active then
                        NS.Router.Update(true)
                    end
                end),
            Check("Show Arrow", "The arrow pointing at the next stop of a route, or at the quest you've focused.",
                function() return NS.db.routeView end, "arrow", function() end),
            {
                kind = "button", label = "Arrow Position", text = "Reset", tip = "Puts the arrow back at the bottom center of the screen.",
                set = function() NS.RouteView.ResetArrow() end,
            },
        },
    },
}

------------------------------------------------------------------------ rows

-- Beside the row's control, as the style kit's own controls place theirs; the row runs the page's full width, so
-- its own right edge would put the tooltip past the window
local function RowTooltip(self)
    GameTooltip:SetOwner(self.control or self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.setting.label, 1, 1, 1)
    GameTooltip:AddLine(self.setting.tip, nil, nil, nil, true)
    GameTooltip:Show()
end

local function ChoiceText(setting, value)
    for _, c in ipairs(setting.choices()) do
        if c.value == value then
            return c.text
        end
    end
    return ""
end

-- Puts a row's control in line with its setting's value and whether it can be changed now
local function RefreshRow(row)
    local setting, control = row.setting, row.control
    local usable = not setting.enabledIf or setting.enabledIf()
    row.label:SetTextColor(unpack(usable and C.text or C.disabled))
    if setting.kind == "check" then
        control:SetChecked(setting.get())
        control:SetEnabled(usable)
    elseif setting.kind == "slider" then
        control:SetValue(setting.get())
        control:SetEnabled(usable)
    elseif setting.kind == "dropdown" then
        control:SetText(ChoiceText(setting, setting.get()))
        if usable then
            control:Enable()
        else
            control:Disable()
        end
    end
end

local function RefreshPage(page)
    for _, row in ipairs(page.rows) do
        RefreshRow(row)
    end
end

local function NewRow(page, setting, y)
    local row = CreateFrame("Frame", nil, page)
    row:SetPoint("TOPLEFT", S.PAD, y)
    row:SetPoint("TOPRIGHT", -S.PAD, y)
    row:SetHeight(ROW_H)
    row:EnableMouse(true)
    row:SetScript("OnEnter", RowTooltip)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.setting = setting
    row.label = S.Text(row, "normal")
    row.label:SetPoint("LEFT")
    row.label:SetWidth(LABEL_W - S.GAP)
    row.label:SetText(setting.label)
    local control
    local function changed(v)
        setting.set(v)
        RefreshPage(page)
    end
    if setting.kind == "check" then
        control = S.Check(row, nil, function(box) changed(not box.on) end)
    elseif setting.kind == "slider" then
        control = S.Slider(row, CONTROL_W - S.SLIDER_VALUE_W - S.GAP, setting.min, setting.max, setting.step, changed,
            setting.format)
    elseif setting.kind == "dropdown" then
        control = S.Dropdown(row, CONTROL_W, changed)
        control:SetOptions(setting.choices())
    else
        control = S.Button(row, setting.text, "secondary", 90, function() setting.set() end)
    end
    control:SetPoint("LEFT", row, "LEFT", LABEL_W, 0)
    control.tooltipText = setting.tip
    row.control = control
    return row
end

local function NewPage(def)
    local page = CreateFrame("Frame", nil, frame.main)
    page:SetAllPoints(frame.main)
    local heading = S.Text(page, "large", C.heading)
    heading:SetPoint("TOPLEFT", S.PAD, -S.PAD)
    heading:SetText(def.title)
    page.rows = {}
    for i, setting in ipairs(def.settings) do
        page.rows[i] = NewRow(page, setting, -S.PAD - 32 - (i - 1) * ROW_H)
    end
    page:Hide()
    return page
end

------------------------------------------------------------------------ the window

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    NS.db.optionsPoint = { point, relPoint, x, y }
end

local function Create()
    S.RefreshFonts()
    local edge = S.metrics.edge
    local f = CreateFrame("Frame", "QuestGPSOptions", UIParent)
    frame = f
    O.frame = f
    f:SetSize(W + 2 * edge, H + 2 * edge)
    f:SetFrameStrata("MEDIUM")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    local p = NS.db.optionsPoint
    if p then
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        S.PlaceWindow(f)
    end
    S.Frame(f, "window")
    tinsert(UISpecialFrames, "QuestGPSOptions")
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
        SavePosition()
    end)
    S.Rule(bar, "BOTTOM")
    local title = S.Text(bar, "normal")
    title:SetPoint("LEFT", S.PAD, 0)
    title:SetText("Quest" .. S.Hex(C.accent, "GPS") .. " Options")
    local version = S.Text(bar, "small", C.muted)
    version:SetPoint("LEFT", title, "RIGHT", S.GAP, 0)
    version:SetText("v" .. (NS.version or ""))
    local close = S.Button(bar, "Close", "ghost", 56, function() f:Hide() end)
    close:SetPoint("RIGHT", -(TITLE_H - S.CONTROL_H) / 2, 0)

    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", edge, -edge - TITLE_H)
    side:SetPoint("BOTTOMLEFT", edge, edge)
    side:SetWidth(NAV_W)
    S.Sidebar(side)
    local inset = 1 + S.metrics.navInset
    f.nav = {}
    for i, def in ipairs(O.PAGES) do
        local b = CreateFrame("Button", nil, side)
        b:SetHeight(NAV_H)
        b:SetPoint("TOPLEFT", inset, -S.GAP - (i - 1) * NAV_H)
        b:SetPoint("TOPRIGHT", -inset, -S.GAP - (i - 1) * NAV_H)
        S.NavEntry(b, def.title)
        b.key = def.key
        b:SetScript("OnClick", function() O.Open(def.key) end)
        f.nav[i] = b
    end

    f.main = CreateFrame("Frame", nil, f)
    f.main:SetPoint("TOPLEFT", edge + NAV_W, -edge - TITLE_H)
    f.main:SetPoint("BOTTOMRIGHT", -edge, edge)
    f.pages = {}
    f:SetScript("OnShow", function() PlaySound("igCharacterInfoOpen") end)
    f:SetScript("OnHide", function()
        PlaySound("igCharacterInfoClose")
        S.Dismiss()
        f:StopMovingOrSizing()
    end)
    return f
end

-- Opens the window on a page (default: the last one shown)
function O.Open(key)
    frame = frame or Create()
    S.Dismiss()
    current = key or current or O.PAGES[1].key
    for _, def in ipairs(O.PAGES) do
        local page = frame.pages[def.key]
        if def.key == current then
            page = page or NewPage(def)
            frame.pages[def.key] = page
            RefreshPage(page)
            page:Show()
        elseif page then
            page:Hide()
        end
    end
    for _, b in ipairs(frame.nav) do
        b:SetSelected(b.key == current)
    end
    frame:Show()
    frame:Raise()
end

function O.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        O.Open()
    end
end

function O.Page(key)
    return frame and frame.pages[key]
end

------------------------------------------------------------------------ Interface Options > AddOns

local panel = CreateFrame("Frame")
panel.name = "QuestGPS"
local panelTitle = S.Text(panel, "large", C.heading)
panelTitle:SetPoint("TOPLEFT", 16, -16)
panelTitle:SetText("QuestGPS")
local panelText = S.Text(panel, "small", C.muted)
panelText:SetPoint("TOPLEFT", panelTitle, "BOTTOMLEFT", 0, -8)
panelText:SetText("QuestGPS keeps its settings in its own window, also opened with /qgps.")
local open = S.Button(panel, "Open QuestGPS Options", "primary", 180, function()
    HideUIPanel(InterfaceOptionsFrame)
    HideUIPanel(GameMenuFrame)
    O.Open()
end)
open:SetPoint("TOPLEFT", panelText, "BOTTOMLEFT", 0, -12)
InterfaceOptions_AddCategory(panel)
