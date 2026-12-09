local _, NS = ...

-- The options window: a sidebar of pages in groups, each page sections of settings that apply as they change,
-- with a line under each saying what it does. /qgps, the tracker's gear and Interface Options > AddOns > QuestGPS
-- open it.

local S = NS.Style
local C = S.colors

local O = {}
NS.Options = O

local W, H, NAV_W, NAV_H = 640, 480, 150, 26
local ROW_H, PLAIN_H, SECTION_H, GRID_H, CONTROL_W, INDENT = 40, 30, 30, 24, 200, 16
-- a page's width inside its padding and scroll bar, less a few pixels: the scroll frame clips at its edge, and a
-- check box's outline reaches just past its bounds
local CLIP_MARGIN = 4
local CONTENT_W = W - NAV_W - 2 * S.PAD - 10 - CLIP_MARGIN
-- the Map and Minimap columns of a grid section, from the right edge
local COLUMN_W = 64
-- The sidebar's groups, top to bottom; pages server modules add go under Modules at the bottom
local GROUP_ORDER = { "General", "Questing", "In the World", "Modules" }

local frame, current

------------------------------------------------------------------------ the settings

local function MarkersChanged()
    NS.MapPins.Invalidate()
    if WorldMapFrame:IsShown() then
        NS.MapPins.Draw()
    end
end

-- Objective Colors also color the minimap's markers and the tracker's dots
local function ColorsChanged()
    MarkersChanged()
    NS.Minimap.Redraw()
    NS.TrackerFrame.RefreshSoon()
end

-- Settings tables with their defaults, for Reset This Page
local function Markers()
    return NS.db.markers, NS.Markers.defaults
end

local function Tracker()
    return NS.db.tracker, NS.Tracker.defaults
end

local function Route()
    return NS.db.route, NS.Router.defaults
end

local function RouteChanged()
    if NS.Router.active then
        NS.Router.Update(true)
    end
end

local function Completionist()
    return NS.db.route.completionist
end

local function RouteView()
    return NS.db.routeView, NS.RouteView.defaults
end

local GENERAL_DEFAULTS = { tooltips = true, tooltipLevels = false, pixelScale = true }
local function General()
    return NS.db, GENERAL_DEFAULTS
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

local function Field(settings, field, apply, k)
    return function() return settings()[field] end, function(v)
        settings()[field] = v
        apply()
    end, function()
        local tbl, defaults = settings()
        tbl[field] = defaults[field]
        apply()
    end, k
end

-- A check, slider or dropdown on a field of a settings table, applied by `apply` after each change. A settings
-- function returns the table and its defaults, which Reset This Page puts back.
local function Check(label, tip, settings, field, apply, enabledIf)
    local get, set, reset = Field(settings, field, apply)
    return { kind = "check", label = label, tip = tip, enabledIf = enabledIf, get = get, set = set, reset = reset }
end

local function Slider(label, tip, settings, field, min, max, step, format, apply, enabledIf, scale)
    local k = scale or 1
    local get, set, reset = Field(settings, field, apply)
    return {
        kind = "slider", label = label, tip = tip, enabledIf = enabledIf, min = min, max = max, step = step,
        format = format, reset = reset,
        get = function() return math.floor(get() * k + 0.5) end,
        set = function(v) set(v / k) end,
    }
end

local function Dropdown(label, tip, settings, field, choices, default, apply, enabledIf)
    local get, set, reset = Field(settings, field, apply)
    return {
        kind = "dropdown", label = label, tip = tip, enabledIf = enabledIf, reset = reset,
        choices = function() return choices end,
        get = function() return get() or default end,
        set = set,
    }
end

-- The nameplate icons' look: the styles on offer depend on which UIs are loaded, so they're asked for when shown, and
-- one whose addon is gone reads as the game's icons
local function PlateStyle()
    local NP = NS.Nameplates
    local row = Dropdown("Icon Style", "The game's own icons, or those of another UI you have loaded.",
        function() return NS.db.nameplates, NP.defaults end, "style", nil, "game", function() NP.Refresh() end,
        function() return NS.db.nameplates.enabled and #NP.StyleChoices() > 1 end)
    row.choices = NP.StyleChoices
    row.get = function()
        local style = NP.Style()
        return style and style.value or "game"
    end
    return row
end

-- A row of two checks under a section's Map and Minimap columns
local function Grid(label, tip, settings, mapField, minimapField, apply, enabledIf)
    local mapGet, mapSet, mapReset = Field(settings, mapField, apply)
    local miniGet, miniSet, miniReset = Field(settings, minimapField, apply)
    return {
        kind = "grid", label = label, tip = tip, enabledIf = enabledIf,
        cells = { { get = mapGet, set = mapSet }, { get = miniGet, set = miniSet } },
        reset = function()
            mapReset()
            miniReset()
        end,
    }
end

local function Section(label, columns)
    return { kind = "section", label = label, columns = columns }
end

-- style: the button kind ("secondary" unless given, "danger" for one that undoes settings)
local function Button(label, text, tip, action, style)
    return { kind = "button", label = label, text = text, tip = tip, set = action, style = style }
end

local function Indent(setting)
    setting.indent = true
    return setting
end

local function TrackerChanged()
    NS.TrackerFrame.Refresh()
end

local function Sounds()
    return NS.db.sounds, NS.Sounds.defaults
end

local function Automation()
    return NS.db.automation, NS.Automation.defaults
end

local function Accepting()
    return Automation().accept
end

local function Nameplates()
    return NS.db.nameplates, NS.Nameplates.defaults
end

local function NameplatesChanged()
    NS.Nameplates.Refresh()
end

local function PlatesOn()
    return Nameplates().enabled
end

local function PlateTextOn()
    return Nameplates().enabled and Nameplates().text
end

local CLICK_CHOICES = {
    { value = "focus", text = "Focus" },
    { value = "link", text = "Link to Chat" },
    { value = "map", text = "Show on Map" },
    { value = "log", text = "Open in Quest Log" },
    { value = "track", text = "Track or Untrack" },
    { value = "none", text = "Nothing" },
}

-- A sound picker; picking one plays it
local function SoundPick(label, tip, field)
    return Dropdown(label, tip, Sounds, field, NS.Sounds.LIST, "off",
        function() NS.Sounds.Play(NS.db.sounds[field]) end)
end

-- For server modules' own pages, which they add to O.PAGES before the window first opens
O.Check, O.Slider, O.Dropdown, O.Grid, O.Section, O.Button, O.Indent = Check, Slider, Dropdown, Grid, Section,
    Button, Indent
O.MarkersChanged = MarkersChanged

O.PAGES = {
    {
        key = "markers", title = "Map Markers", group = "In the World",
        settings = {
            Section("Show"),
            Check("Show Markers", "Quest givers, turn-ins and objectives on the world map.", Markers, "enabled",
                MarkersChanged),
            Indent(Check("Minimap Markers", "The same markers on the minimap, for what's around you.", Markers,
                "minimap", MarkersChanged, MarkersOn)),
            Indent(Check("On Continent and World Maps", "Every zone's markers when the map is zoomed out.", Markers,
                "zoomedOut", MarkersChanged, MarkersOn)),
            Indent(Check("Only Tracked Quests",
                "Turn-ins and objectives only for the quests you track, the one you focus and those on your route.",
                Markers, "trackedOnly", MarkersChanged, MarkersOn)),
            Section("Quest Givers", { "Map", "Minimap" }),
            Grid("Available Quests", "Quest givers with a quest for you.", Markers, "mapAvailable", "miniAvailable",
                MarkersChanged, MarkersOn),
            Grid("Repeatable and Daily", "Givers of quests you can do again.", Markers, "mapRepeatable",
                "miniRepeatable", MarkersChanged, MarkersOn),
            Grid("Dungeon and Raid Quests", "Givers of quests that send you into an instance.", Markers,
                "mapDungeon", "miniDungeon", MarkersChanged, MarkersOn),
            Grid("Profession Quests", "Givers of quests for a profession, such as Cooking or Blacksmithing.",
                Markers, "mapProfession", "miniProfession", MarkersChanged, MarkersOn),
            Grid("PvP Quests", "Givers of battleground and world PvP quests.", Markers, "mapPvP", "miniPvP",
                MarkersChanged, MarkersOn),
            Grid("World Event Quests", "Givers of holiday and world event quests.", Markers, "mapEvent", "miniEvent",
                MarkersChanged, MarkersOn),
            Grid("Quests from Items", "Creatures and objects that often drop an item starting a quest for you.",
                Markers, "mapFromItem", "miniFromItem", MarkersChanged, MarkersOn),
            Section("Quest Progress", { "Map", "Minimap" }),
            Grid("Objectives", "Where the quests in your log send you: creatures, objects, loot.", Markers,
                "mapObjectives", "miniObjectives", MarkersChanged, MarkersOn),
            Grid("Turn-Ins", "Where finished quests are turned in.", Markers, "mapTurnIn", "miniTurnIn",
                MarkersChanged, MarkersOn),
            Grid("Turn-Ins for Unfinished Quests", "Gray markers where quests you haven't finished go.", Markers,
                "mapUnfinished", "miniUnfinished", MarkersChanged, MarkersOn),
            Section("Levels"),
            Dropdown("Low-Level Quests", "Gray markers for quests below your level, down to how far.", Markers,
                "lowRange", {
                    { value = 0, text = "Off" },
                    { value = 5, text = "Down to 5 Levels Below" },
                    { value = 10, text = "Down to 10 Levels Below" },
                    { value = 20, text = "Down to 20 Levels Below" },
                    { value = 100, text = "All" },
                }, 100, MarkersChanged, MarkersOn),
            Slider("Quests Above Your Level", "Red markers for quests a few levels ahead.", Markers,
                "upcomingLevels", 0, 5, 1, function(v) return v == 0 and "Off" or ("+" .. v) end, MarkersChanged,
                MarkersOn),
            Section("Colors"),
            Dropdown("Objective Colors", "How objective markers and the tracker's dots are colored. Color-Blind "
                .. "Safe uses colors that stay apart with red-green or blue-yellow color blindness; One Color shows "
                .. "every quest alike, the marker's shape saying what to do. Both draw a dark edge around markers.",
                Markers, "colors", {
                    { value = "quest", text = "A Color per Quest" },
                    { value = "safe", text = "Color-Blind Safe" },
                    { value = "yellow", text = "One Color: Yellow" },
                    { value = "white", text = "One Color: White" },
                    { value = "cyan", text = "One Color: Cyan" },
                }, "quest", ColorsChanged, MarkersOn),
            Section("Size"),
            Slider("Map Marker Size", "How big the markers are on the world map.", Markers, "scale", 50, 200, 5,
                Percent, MarkersChanged, MarkersOn, 100),
            Slider("Minimap Marker Size", "How big the markers are on the minimap.", Markers, "minimapScale", 50,
                200, 5, Percent, MarkersChanged, MarkersOn, 100),
        },
    },
    {
        key = "nameplates", title = "Nameplates", group = "In the World",
        settings = {
            Section("Show"),
            Check("Objective Icons", "An icon over the nameplates of creatures your quests need to kill or loot.",
                Nameplates, "enabled", NameplatesChanged),
            Indent(Check("Objective Count", "The objective's count beside the icon, as in 3/8.", Nameplates, "text",
                NameplatesChanged, PlatesOn)),
            Indent(Check("Only on Your Target", "The count shows on your target's nameplate alone.", Nameplates,
                "textTargetOnly", NameplatesChanged, PlateTextOn)),
            PlateStyle(),
            Section("Place"),
            Dropdown("Position", "Where the icon sits on the nameplate.", Nameplates, "anchor", {
                { value = "right", text = "Right Side" },
                { value = "belowRight", text = "Below, Right" },
                { value = "above", text = "Above" },
            }, "right", NameplatesChanged, PlatesOn),
            Slider("Icon Size", "How big the icon is.", Nameplates, "scale", 50, 200, 10, Percent,
                NameplatesChanged, PlatesOn, 100),
            Slider("Across", "Nudges the icon left or right of its position.", Nameplates, "x", -100, 100, 2,
                nil, NameplatesChanged, PlatesOn),
            Slider("Up", "Nudges the icon up or down from its position.", Nameplates, "y", -40, 60, 2, nil,
                NameplatesChanged, PlatesOn),
        },
    },
    {
        key = "tracker", title = "Tracker", group = "Questing",
        settings = {
            Section("Show"),
            Check("Show Tracker", "QuestGPS's tracker in place of the stock one, which comes back when it's off.",
                Tracker, "enabled", function()
                    NS.TrackerFrame.ApplyStockTracker()
                    TrackerChanged()
                end),
            Dropdown("Quests", "Which quests the tracker lists.", Tracker, "mode", {
                { value = "all", text = "Every Quest" },
                { value = "zone", text = "This Zone's Quests" },
                { value = "tracked", text = "Tracked Quests" },
            }, "all", TrackerChanged, TrackerOn),
            Dropdown("Order", "How zones and their quests are ordered. Nearest First sorts zones as you enter them; your zone always comes first.", Tracker, "sort", {
                { value = "log", text = "Quest Log Order" },
                { value = "distance", text = "Nearest First" },
            }, "log", TrackerChanged, TrackerOn),
            Check("Tracked Achievements",
                "Achievements you track (Shift-click in the Achievements window), with what's left, above your quests.",
                Tracker, "achievements", TrackerChanged, TrackerOn),
            Section("Finished"),
            Slider("Finished Lines Stay",
                "Seconds a finished objective stays, grayed out: 0 drops it at once, Always keeps it until turn-in.",
                Tracker, "fade", 0, NS.Tracker.KEEP_DONE, 1,
                function(v) return v >= NS.Tracker.KEEP_DONE and "Always" or (v .. "s") end, TrackerChanged, TrackerOn),
            Dropdown("Quests Ready to Turn In", "What a quest you can turn in shows.", Tracker, "finished", {
                { value = "full", text = "Title and Turn-In" },
                { value = "title", text = "Title Only" },
                { value = "hide", text = "Hidden" },
            }, "full", TrackerChanged, TrackerOn),
            Section("Combat and Dungeons"),
            Dropdown("In Combat", "What the tracker does while you fight.", Tracker, "inCombat", {
                { value = "show", text = "Stay Open" },
                { value = "minimize", text = "Fold to Its Title" },
                { value = "hide", text = "Hide" },
            }, "show", TrackerChanged, TrackerOn),
            Dropdown("In Dungeons", "What the tracker does inside a dungeon or raid.", Tracker, "inDungeon", {
                { value = "show", text = "Stay Open" },
                { value = "minimize", text = "Fold to Its Title" },
                { value = "hide", text = "Hide" },
            }, "show", TrackerChanged, TrackerOn),
            Section("Clicks on a Quest"),
            Dropdown("Click", "What clicking a quest does. Right-click always opens its menu.", Tracker, "click",
                CLICK_CHOICES, "focus", function() end, TrackerOn),
            Dropdown("Shift-Click", "What clicking a quest with Shift held does.", Tracker, "shiftClick",
                CLICK_CHOICES, "link", function() end, TrackerOn),
            Dropdown("Ctrl-Click", "What clicking a quest with Ctrl held does.", Tracker, "ctrlClick", CLICK_CHOICES,
                "map", function() end, TrackerOn),
            Section("Look"),
            Check("Level Badges", "Each quest's level in a badge before its title.", Tracker, "levels",
                TrackerChanged, TrackerOn),
            Slider("Title Size", "The size of quest titles.", Tracker, "titleSize", 8, 20, 1, nil, TrackerChanged,
                TrackerOn),
            Slider("Objective Size", "The size of objective lines.", Tracker, "objectiveSize", 8, 18, 1, nil,
                TrackerChanged, TrackerOn),
            Slider("Width", "The tracker's width.", Tracker, "width", 160, 500, 10, nil, TrackerChanged, TrackerOn),
            Slider("Height Before Scrolling", "How tall the tracker grows before it scrolls.", Tracker,
                "maxHeight", 80, 900, 20, nil, TrackerChanged, TrackerOn),
            Slider("Background Opacity", "How solid the tracker's background is.", Tracker, "opacity", 0, 100, 5,
                Percent, function() NS.TrackerFrame.ApplyOpacity() end, TrackerOn, 100),
            Section("Position"),
            Dropdown("Anchor", "The corner that stays put as it grows. Auto picks the nearest screen corner.",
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
            Check("Lock Tracker and Arrow", "Stops the tracker and the route arrow from being dragged.", Tracker,
                "locked", function() end),
            Button("Tracker Position", "Reset", "Puts the tracker back at its default place.",
                function() NS.TrackerFrame.ResetPosition() end),
        },
    },
    {
        key = "tooltips", title = "Tooltips", group = "In the World",
        settings = {
            Section("Show"),
            Check("Quest Lines on Tooltips",
                "Creatures, objects and items say which quest needs them; quest givers list their quests.",
                General, "tooltips", function() end),
            Indent(Check("Quest Levels", "Each quest's level before its name, as in [42] Frostmaw.", General,
                "tooltipLevels", function() end, function() return NS.db.tooltips end)),
        },
    },
    {
        key = "routes", title = "Routes", group = "Questing",
        settings = {
            Section("Planning"),
            Check("Completionist Assist",
                "Routes also pick up every quest in the zone you can take, and the follow-ups they open.", Route,
                "completionist", RouteChanged),
            Indent(Check("Low-Level Quests", "Quests far below your level are picked up too.", Route, "pickLow",
                RouteChanged, Completionist)),
            Indent(Check("Dungeon and Raid Quests", "Quests that send you into an instance are picked up too.",
                Route, "pickDungeon", RouteChanged, Completionist)),
            Indent(Check("Profession Quests", "Quests for a profession, such as Cooking or Blacksmithing, are "
                .. "picked up too.", Route, "pickProfession", RouteChanged, Completionist)),
            Indent(Check("PvP Quests", "Battleground and world PvP quests are picked up too.", Route, "pickPvP",
                RouteChanged, Completionist)),
            Indent(Check("World Event Quests", "Holiday and world event quests are picked up too.", Route,
                "pickEvent", RouteChanged, Completionist)),
            Check("Finish Quests Elsewhere",
                "After the zone, the route goes on to its quests that finish elsewhere, nearest first.", Route, "elsewhere", function()
                    RouteChanged()
                    NS.RouteView.TravelChanged()
                end),
            Check("Use Flight Paths",
                "Routes and focused quests fly when it's quicker, on flight paths you know. Open a flight master's "
                    .. "map once per continent so QuestGPS learns them.", Route,
                "flights", RouteChanged),
            Section("Arrow"),
            Check("Show Arrow", "The arrow pointing at the next stop, or at the quest you've focused.", RouteView,
                "arrow", function() end),
            Button("Arrow Position", "Reset", "Puts the arrow back at the bottom center of the screen.",
                function() NS.RouteView.ResetArrow() end),
            Check("Next Stop on the Zone Map",
                "The next stop and the way there on the small Zone Map window (Shift+M).", RouteView, "zoneMap",
                function() end),
        },
    },
    {
        key = "automation", title = "Automation", group = "Questing",
        settings = {
            Section("Quest Dialogs"),
            Check("Accept Quests", "Takes the quests NPCs offer, by the rules below. Never quests players share.",
                Automation, "accept", function() end),
            Indent(Check("Repeatable Quests", "Dailies and other quests you can do again are taken too.",
                Automation, "repeatable", function() end, Accepting)),
            Indent(Check("Low-Level Quests", "Quests far below your level are taken too.", Automation, "low",
                function() end, Accepting)),
            Check("Turn In Quests", "Hands in finished quests. A choice of rewards waits for you to pick.",
                Automation, "turnIn", function() end),
            Dropdown("Hold to Skip", "Hold this key while talking to an NPC to do it yourself.", Automation,
                "skipKey", {
                    { value = "shift", text = "Shift" },
                    { value = "ctrl", text = "Ctrl" },
                    { value = "alt", text = "Alt" },
                    { value = "none", text = "None" },
                }, "alt", function() end),
            Section("Items"),
            Check("Start Route Quests from Items",
                "Uses a looted item that starts a quest your route picks up, and takes the quest, out of combat.",
                Automation, "useStartItems", function() NS.Automation.UseSoon() end),
        },
    },
    {
        key = "sounds", title = "Sounds", group = "Questing",
        settings = {
            Section("Play a Sound When"),
            SoundPick("A Quest Is Ready to Turn In", "Plays when the last objective of a quest is done.",
                "questComplete"),
            SoundPick("An Objective Is Done", "Plays when one of a quest's objectives is done.",
                "objectiveComplete"),
            SoundPick("An Objective Moves On", "Plays on each kill or item an objective counts.", "progress"),
        },
    },
    {
        key = "general", title = "General", group = "General",
        settings = {
            Section("Look"),
            {
                kind = "dropdown", label = "Theme",
                tip = "How QuestGPS's windows and menus look. Applies after a reload.",
                choices = S.Settings.SkinOptions,
                get = function() return NS.db.skin end,
                set = function(v) NS.SetSkin(v) end,
            },
            {
                kind = "dropdown", label = "Window Size",
                tip = "How big QuestGPS's windows, menus and tracker are.",
                choices = function()
                    local list = {}
                    for _, scale in ipairs(NS.WINDOW_SCALES) do
                        list[#list + 1] = { value = scale, text = NS.ScaleLabel(scale) }
                    end
                    return list
                end,
                get = function() return NS.db.windowScale end,
                set = function(v) NS.SetWindowScale(v) end,
                reset = function() NS.SetWindowScale(1) end,
            },
            Check("Snap to Screen Pixels",
                "Keeps QuestGPS's edges and thin lines sharp at any UI scale.",
                General, "pixelScale", function() NS.SetPixelScale(NS.db.pixelScale) end),
            Button("Window Positions", "Reset", "Puts the Options and Zone Quests windows back at their default place.",
                function() O.ResetPosition() end),
            Section("Reset"),
            Button("Every Setting", "Reset All", "Puts every QuestGPS setting, on every page, back to its default.",
                function() StaticPopup_Show("QUESTGPS_RESET_ALL") end, "danger"),
        },
    },
}

StaticPopupDialogs.QUESTGPS_RESET_ALL = {
    text = "Put every QuestGPS setting back to its default?",
    button1 = YES, button2 = NO,
    OnAccept = function() O.ResetAll() end,
    timeout = 0, whileDead = true, hideOnEscape = true,
}

------------------------------------------------------------------------ rows

local function ChoiceText(setting, value)
    for _, c in ipairs(setting.choices()) do
        if c.value == value then
            return c.text
        end
    end
    return ""
end

local function Usable(setting)
    return not setting.enabledIf or setting.enabledIf()
end

-- Puts a row's controls in line with its setting's values and whether it can be changed now
local function RefreshRow(row)
    local setting, control = row.setting, row.control
    local usable = Usable(setting)
    if row.label then
        row.label:SetTextColor(unpack(usable and C.text or C.disabled))
    end
    if row.desc then
        row.desc:SetTextColor(unpack(usable and C.muted or C.disabled))
    end
    if setting.kind == "check" then
        control:SetChecked(setting.get())
        control:SetEnabled(usable)
    elseif setting.kind == "grid" then
        for i, cell in ipairs(setting.cells) do
            row.cells[i]:SetChecked(cell.get())
            row.cells[i]:SetEnabled(usable)
        end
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

-- How tall a setting's row is
local function RowHeight(setting)
    local h = setting.tip and ROW_H or PLAIN_H
    if setting.kind == "section" then
        h = SECTION_H
    elseif setting.kind == "grid" then
        h = GRID_H
    end
    return h
end

-- A section heading: small text with a rule to the right edge, or to the column labels when it has columns
local function NewSection(page, setting, y)
    local row = CreateFrame("Frame", nil, page.content)
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    row:SetHeight(SECTION_H)
    row.setting = setting
    local inset = setting.columns and (#setting.columns * COLUMN_W) or 0
    S.SectionHeading(row, setting.label, 0, -12, inset)
    for i, text in ipairs(setting.columns or {}) do
        local col = S.Text(row, "small", C.muted)
        col:SetWidth(COLUMN_W)
        col:SetJustifyH("CENTER")
        col:SetPoint("TOPRIGHT", -(#setting.columns - i) * COLUMN_W, -12)
        col:SetText(text)
    end
    return row
end

local function NewRow(page, setting, y)
    local row = CreateFrame("Frame", nil, page.content)
    local x = setting.indent and INDENT or 0
    row:SetPoint("TOPLEFT", x, y)
    row:SetPoint("TOPRIGHT", 0, y)
    row:SetHeight(RowHeight(setting))
    row.setting = setting
    row.desc = false
    row.label = S.Text(row, "normal")
    row.label:SetText(setting.label)
    local function changed(v)
        setting.set(v)
        RefreshPage(page)
    end
    local control
    if setting.kind == "check" then
        control = S.Check(row, nil, function(box) changed(not box.on) end)
        control:SetPoint("RIGHT", 0, 0)
    elseif setting.kind == "grid" then
        row.cells = {}
        for i, cell in ipairs(setting.cells) do
            local box = S.Check(row, nil, function(b)
                cell.set(not b.on)
                RefreshPage(page)
            end)
            box:SetPoint("CENTER", row, "RIGHT", -(#setting.cells - i + 0.5) * COLUMN_W, 0)
            box.tooltipText = setting.tip
            row.cells[i] = box
        end
        control = row.cells[1]
    elseif setting.kind == "slider" then
        control = S.Slider(row, CONTROL_W - S.SLIDER_VALUE_W - S.GAP, setting.min, setting.max, setting.step,
            changed, setting.format)
        control:SetPoint("RIGHT", -(S.SLIDER_VALUE_W + S.GAP), 0)
    elseif setting.kind == "dropdown" then
        control = S.Dropdown(row, CONTROL_W, changed)
        control:SetOptions(setting.choices())
        control:SetPoint("RIGHT", 0, 0)
    else
        control = S.Button(row, setting.text, setting.style or "secondary", 90, function() setting.set() end)
        control:SetPoint("RIGHT", 0, 0)
    end
    control.tooltipText = setting.tip
    row.control = control
    -- the label and its line run up to their own control: a check or button takes less room than a dropdown
    local controlW = (setting.kind == "check" and S.CHECK_H) or (setting.kind == "button" and 90) or CONTROL_W
    local textRight = setting.kind == "grid" and (#setting.cells * COLUMN_W) or (controlW + 2 * S.GAP)
    local textW = CONTENT_W - x - textRight
    row.label:SetWidth(textW)
    row.label:SetJustifyH("LEFT")
    if setting.tip and setting.kind ~= "grid" then
        row.label:SetPoint("TOPLEFT", 0, -4)
        -- a width alone, no right anchor, so a long line wraps and the row grows to fit it
        row.desc = S.Text(row, "small", C.muted)
        row.desc:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -3)
        row.desc:SetWidth(textW)
        row.desc:SetJustifyH("LEFT")
        row.desc:SetText(setting.tip)
        local lines = (row.label:GetStringHeight() or 12) + (row.desc:GetStringHeight() or 12)
        row:SetHeight(math.max(ROW_H, lines + 14))
    else
        row.label:SetPoint("LEFT", 0, 0)
    end
    return row
end

-- Puts every setting on a page back to its default
local function ResetPage(page)
    for _, row in ipairs(page.rows) do
        if row.setting.reset then
            row.setting.reset()
        end
    end
    RefreshPage(page)
end

local function NewPage(def)
    local page = CreateFrame("Frame", nil, frame.main)
    page:SetAllPoints(frame.main)
    local name = "QuestGPSOptionsScroll" .. def.key
    page.scroll = CreateFrame("ScrollFrame", name, page, "UIPanelScrollFrameTemplate")
    page.scroll:SetPoint("TOPLEFT", S.PAD, -S.PAD)
    page.scroll:SetPoint("BOTTOMRIGHT", -S.PAD - 10, S.PAD)
    page.content = CreateFrame("Frame", nil, page.scroll)
    page.content:SetWidth(CONTENT_W)
    page.scroll:SetScrollChild(page.content)
    page.bar = S.ScrollBar(page.scroll, name)
    -- Reset This Page sits across from the heading, in the danger color, a little inside the content's top edge:
    -- the scroll frame clips anything past it
    local top = 2
    local reset = S.Button(page.content, "Reset This Page", "danger", 120, function() ResetPage(page) end,
        "Puts this page's settings back to their defaults.")
    reset:SetPoint("TOPRIGHT", 0, -top)
    page.reset = reset
    local heading = S.Text(page.content, "large", C.heading)
    heading:SetPoint("LEFT", page.content, "TOPLEFT", 0, -top - S.CONTROL_H / 2)
    heading:SetText(def.title)
    page.rows = {}
    local y = -top - S.CONTROL_H - 12
    for _, setting in ipairs(def.settings) do
        local row = setting.kind == "section" and NewSection(page, setting, y) or NewRow(page, setting, y)
        if setting.kind ~= "section" then
            page.rows[#page.rows + 1] = row
        end
        y = y - (setting.kind == "section" and SECTION_H or row:GetHeight())
    end
    page.content:SetHeight(-y)
    local fits = -y <= H - 2 * S.PAD
    if fits then
        page.bar:Hide()
    end
    page.scroll:HookScript("OnScrollRangeChanged", function()
        if fits then
            page.bar:Hide()
        end
    end)
    page:Hide()
    return page
end

------------------------------------------------------------------------ the window

-- A page's sidebar group: its own when it's one of GROUP_ORDER's, Modules otherwise (pages server modules add)
function O.GroupOf(def)
    local group = "Modules"
    for _, g in ipairs(GROUP_ORDER) do
        if def.group == g then
            group = g
        end
    end
    return group
end

-- The sidebar: pages under their group's heading, in GROUP_ORDER; a group with no pages (Modules, with no server
-- module loaded) is left out
local function BuildNav(side)
    local inset = 1 + S.metrics.navInset
    local y = -S.GAP
    frame.nav = {}
    local first = true
    for _, group in ipairs(GROUP_ORDER) do
        local pages = {}
        for _, def in ipairs(O.PAGES) do
            if O.GroupOf(def) == group then
                pages[#pages + 1] = def
            end
        end
        if #pages > 0 then
            y = y - (first and 0 or S.GAP)
            first = false
            S.SectionHeading(side, group, inset + S.PAD - 1, y - 4)
            y = y - NS.Window.SECTION_H
        end
        for _, def in ipairs(pages) do
            local b = CreateFrame("Button", nil, side)
            b:SetHeight(NAV_H)
            b:SetPoint("TOPLEFT", inset, y)
            b:SetPoint("TOPRIGHT", -inset, y)
            S.NavEntry(b, def.title)
            b.key = def.key
            b:SetScript("OnClick", function() O.Open(def.key) end)
            frame.nav[#frame.nav + 1] = b
            y = y - NAV_H
        end
    end
end

local function Create()
    local f = NS.Window.New({ name = "QuestGPSOptions", subtitle = "Options", width = W, height = H,
        positionKey = "optionsPoint", sidebar = true })
    frame = f
    O.frame = f
    BuildNav(f.side)
    f.pages = {}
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

O.ResetPage = ResetPage

-- QuestGPS's windows back at the default spot every window of the style kit opens at, forgetting the saved ones
function O.ResetPosition()
    NS.Window.ResetPositions()
end

-- Every page's settings back to their defaults, and the tracker and arrow back in place
function O.ResetAll()
    for _, def in ipairs(O.PAGES) do
        for _, setting in ipairs(def.settings) do
            if setting.reset then
                setting.reset()
            end
        end
    end
    NS.TrackerFrame.ResetPosition()
    NS.RouteView.ResetArrow()
    O.ResetPosition()
    if frame and frame.pages[current] then
        RefreshPage(frame.pages[current])
    end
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
