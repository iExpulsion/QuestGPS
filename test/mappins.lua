-- Drawing the markers on a mocked world map: pins appear for Elwynn, the tooltip lists the giver's
-- quests, Azeroth's world map shows the continents' markers, and turning markers off clears them

NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapButton = CreateFrame()
WorldMapButton.GetWidth = function() return 1000 end
WorldMapButton.GetHeight = function() return 667 end
WorldMapFrame = CreateFrame()
WorldMapFrame:Show()
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapDungeonLevel() return 0 end
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
local lines = {}
WorldMapTooltip = CreateFrame()
WorldMapTooltip.AddLine = function(_, text) lines[#lines + 1] = text end

local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR

local function ShownPins()
    local list = {}
    for _, f in ipairs(CREATED_FRAMES) do
        if rawget(f, "pin") and f.shown then
            list[#list + 1] = f
        end
    end
    return list
end

NS.MapPins.Draw()
local shown = ShownPins()
local willem
for _, f in ipairs(shown) do
    if f.pin.giverId == 823 then
        willem = f
    end
end
-- Elwynn gets pins, Deputy Willem's among them
check("pins drawn", #shown > 0, #shown)
check("willem drawn", willem ~= nil)
-- Hovering lists his quests with their level
willem:GetScript("OnEnter")(willem)
check("tooltip", lines[1] == "Deputy Willem" and lines[2] and lines[2]:find("A Threat Within", 1, true) ~= nil,
    tostring(lines[2]))

-- A pin under one of InstanceGPS's boss rings (InstanceGPS.API.BossMarks) moves out to the ring's edge, so both show;
-- a pin clear of every ring stays where it is
do
    local function Record(f, _, _, _, x, y) rawset(f, "px", x) rawset(f, "py", y) end
    for _, f in ipairs(shown) do rawset(f, "SetPoint", Record) end
    local wx, wy = willem.pin.x * 1000, willem.pin.y * 667
    InstanceGPS = { API = { version = 1, BossMarks = function(out)
        out[1], out[2], out[3] = willem.pin.x, willem.pin.y, 26
        return 3
    end } }
    NS.MapPins.Draw()
    local other
    for _, f in ipairs(ShownPins()) do
        local far = math.abs(f.pin.x * 1000 - wx) > 40 or math.abs(f.pin.y * 667 - wy) > 40
        other = other or (far and f)
    end
    InstanceGPS = nil
    local moved = willem.px and math.sqrt((willem.px - wx) ^ 2 + (-willem.py - wy) ^ 2) or 0
    check("pin beside a boss ring", moved >= 20 and other and other.px == other.pin.x * 1000, moved)
    NS.MapPins.Draw()
end

-- With Kobold Camp Cleanup in the log, kobold objective markers are drawn and list the log line
st.log = { [7] = NS.STATUS.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } } }
NS.MapPins.Invalidate()
NS.MapPins.Draw()
local kobold
for _, f in ipairs(ShownPins()) do
    if f.pin.entries and f.pin.entries[1].qid == 7 then
        kobold = f
    end
end
check("objective drawn", kobold ~= nil)
lines = {}
kobold:GetScript("OnEnter")(kobold)
local hasLine = false
for _, l in ipairs(lines) do
    if l:find("3/8", 1, true) then
        hasLine = true
    end
end
check("objective tooltip", lines[1] == "Kobold Vermin" and hasLine, table.concat(lines, " | "))

-- A redraw keeps the hovered pin shown and fills its open tooltip again with the new progress
local owner
WorldMapTooltip.SetOwner = function(_, f) owner = f end
WorldMapTooltip.IsOwned = function(_, f) return f == owner end
kobold:GetScript("OnEnter")(kobold)
lines = {}
local hides = 0
kobold.Hide = function(self) hides = hides + 1; self.shown = false end
st.objectives[7][1].text = "Kobold Vermin slain: 4/8"
NS.MapPins.Invalidate()
NS.MapPins.Draw()
local refreshed = false
for _, l in ipairs(lines) do
    if l:find("4/8", 1, true) then
        refreshed = true
    end
end
check("hovered pin kept", hides == 0 and kobold.shown == true, hides)
check("tooltip refreshed", refreshed, table.concat(lines, " | "))
kobold.Hide = nil

-- A route ring over a marker adds the marker's lines under its own
kobold.IsMouseOver = function() return true end
lines = {}
check("under mouse", NS.MapPins.FillUnderMouse(WorldMapTooltip, true) and lines[1] == " "
    and lines[2] == "Kobold Vermin", table.concat(lines, " | "))
kobold.IsMouseOver = nil

-- Markers take no mouse, so clicks reach the map; the hover watcher finds the one under the mouse instead, the
-- topmost when a giver and an objective overlap (the objective, over a giver with a quest to take), and shows its
-- tooltip
local mcbridePin
for _, f in ipairs(ShownPins()) do
    if f.pin.giverId and f.pin.giverId ~= 823 then mcbridePin = mcbridePin or f end
end
kobold.IsMouseOver = function() return true end
mcbridePin.IsMouseOver = function() return true end
check("topmost under mouse", mcbridePin.pin.kind ~= NS.Markers.KIND.COMPLETE
    and NS.MapPins.PinUnderMouse() == kobold)
kobold.IsMouseOver = nil
check("giver alone under mouse", NS.MapPins.PinUnderMouse() == mcbridePin)
lines = {}
NS.MapPins.Hover(nil, 1)
check("hover shows tooltip", #lines > 0, table.concat(lines, " | "))
-- Closing the map while a marker is hovered hides its tooltip, which the game never sends OnLeave for
local watcher
for _, f in ipairs(CREATED_FRAMES) do
    if f.scripts.OnUpdate == NS.MapPins.Hover then watcher = f end
end
local gameOwner
GameTooltip = CreateFrame()
GameTooltip.SetOwner = function(_, f) gameOwner = f end
GameTooltip.IsOwned = function(_, f) return f == gameOwner end
UIParent:Show()
mcbridePin:GetScript("OnEnter")(mcbridePin)
GameTooltip:Show()
watcher:GetScript("OnHide")(watcher)
check("map close hides tooltip", gameOwner == mcbridePin and not GameTooltip.shown)
kobold.IsMouseOver, mcbridePin.IsMouseOver = nil, nil
NS.MapPins.Hover(nil, 1)

-- Clicking a pin on a zone map focuses its quest and a second click stops focusing
local hooked = WorldMapButton:GetScript("OnClick")
kobold.IsMouseOver = function() return true end
hooked(WorldMapButton, "LeftButton")
check("click focuses", NS.Tracker.focus == 7, NS.Tracker.focus)
UIParent:Hide()
lines = {}
kobold:GetScript("OnEnter")(kobold)
check("hint says stop", lines[#lines] == "Click: Stop Focusing", lines[#lines])
hooked(WorldMapButton, "LeftButton")
check("click again stops", NS.Tracker.focus == nil, NS.Tracker.focus)
kobold.IsMouseOver = nil
check("off the pins nothing focused", NS.MapPins.PinUnderMouse() == nil)
-- On a zone map markers take the mouse, so they get clicked over the game's own icons (Auberdine's town icon under
-- WANTED: Murkdeep! took the click); their own click focuses, and a right-click goes to the map to zoom out
check("markers take the mouse on a zone map", kobold:IsMouseEnabled())
kobold:GetScript("OnClick")(kobold, "LeftButton")
local pinFocused = NS.Tracker.focus == 7
NS.Tracker.SetFocus(nil)
check("marker click focuses", pinFocused)
-- Route This Zone sits on a zone map: it routes the zone shown (Elwynn, map key 31), then reads Stop Route and stops it
-- (no position: the route is only started and stopped here)
GetPlayerMapPosition = GetPlayerMapPosition or function() return 0, 0 end
local routeButton = NS.MapPins.RouteButton(NS.Spawns.MapArea(31), 31)
local offered = routeButton and routeButton:IsShown() and routeButton.label:GetText() == "Route This Zone"
routeButton:GetScript("OnClick")(routeButton, "LeftButton")
local routing = NS.Router.active and NS.Router.zoneKey == 31 and routeButton.label:GetText() == "Stop Route"
routeButton:GetScript("OnClick")(routeButton, "LeftButton")
check("route this zone on the map", offered and routing and not NS.Router.active, routeButton.label:GetText())
-- It keeps one size while the map's scale changes, and with DragonUI's map it sits beside that map's filter button, on
-- its parent; back on the map when that window is put away
do
    local scale, point
    routeButton.SetScale = function(_, v) scale = v end
    routeButton.SetPoint = function(_, ...) point = { ... } end
    local realScale = rawget(WorldMapButton, "GetEffectiveScale")
    WorldMapButton.GetEffectiveScale = function() return 1.6 end
    NS.MapPins.PlaceRouteButton()
    check("route button unscaled", math.abs(scale * 1.6 - WorldMapFrame:GetEffectiveScale()) < 0.001
        and routeButton:GetParent() == WorldMapButton, scale)
    local window = CreateFrame("Frame")
    window:Show()
    DragonUIWorldMapFilterButton = CreateFrame("Button", nil, window)
    DragonUIWorldMapFilterButton.GetScale = function() return 1 end
    NS.MapPins.PlaceRouteButton()
    check("route button beside the filter", scale == 1 and routeButton:GetParent() == window
        and point[2] == DragonUIWorldMapFilterButton)
    window:Hide()
    NS.MapPins.PlaceRouteButton()
    check("route button back on the map", routeButton:GetParent() == WorldMapButton and point[2] == WorldMapButton)
    DragonUIWorldMapFilterButton = nil
    routeButton.SetScale, routeButton.SetPoint = nil, nil
    WorldMapButton.GetEffectiveScale = realScale
end
-- With several quests the clicks go through them in tooltip order, then stop
local several = { quests = { [7] = 1, [NS.Availability.Available(st)[1]] = 1 } }
local order = NS.MapPins.PinQuests(several)
NS.MapPins.Click(several)
local first = NS.Tracker.focus
NS.MapPins.Click(several)
local second = NS.Tracker.focus
NS.MapPins.Click(several)
for _ = 3, #order do NS.MapPins.Click(several) end
check("cycles then stops", #order >= 2 and first == order[1] and second == order[2] and NS.Tracker.focus == nil,
    table.concat(order, ","))

-- The next stop's route ring over a marker passes its click on, and its tooltip says what it does; while the mouse
-- is on the ring, the marker's own tooltip stays away
local ring = CreateFrame()
ring.state, ring.count, ring.stops, ring.orders = "next", 1, { { label = "Kill Kobold Vermin" } }, { 1 }
kobold.IsMouseOver = function() return true end
NS.RouteView.RingOnClick(ring, "LeftButton")
check("ring passes click", NS.Tracker.focus == 7, NS.Tracker.focus)
lines = {}
NS.RouteView.RingOnEnter(ring)
check("ring hint", lines[#lines] == "Click: Stop Focusing", lines[#lines])
NS.RouteView.RingOnClick(ring, "LeftButton")
check("ring click unfocuses", NS.Tracker.focus == nil, NS.Tracker.focus)
local realFocus = GetMouseFocus
GetMouseFocus = function() return ring end
lines = {}
NS.MapPins.Hover(nil, 1)
check("ring keeps its tooltip", #lines == 0, table.concat(lines, " | "))
-- A map addon's layer over WorldMapButton that takes the mouse still lets the marker under it show its tooltip,
-- unless it sits above the markers
local layer = CreateFrame()
layer.GetParent = function() return WorldMapButton end
GetMouseFocus = function() return layer end
lines = {}
NS.MapPins.Hover(nil, 1)
local underLayer = #lines > 0
layer.GetFrameLevel = function() return 10 end
check("map layer lets markers hover", underLayer and not NS.MapPins.MapUnder(layer), table.concat(lines, " | "))
GetMouseFocus = realFocus
kobold.IsMouseOver = nil
NS.MapPins.Hover(nil, 1)

-- A Kalimdor spot lands where the client drew the player on Azeroth's world map (55.65, 67.88 -> 24.91, 70.05)
local wx, wy = NS.Spawns.ToWorldMap(13, 0.5565, 0.6788)
check("world map spot", math.abs(wx - 0.2491) < 0.0005 and math.abs(wy - 0.7005) < 0.0005, wx, wy)

-- Azeroth's world map gets the continents' markers, Elwynn's kobolds among them, inside the map
function GetCurrentMapAreaID() return 0 end
function GetCurrentMapContinent() return 0 end
function GetMapInfo() return nil end
NS.MapPins.Draw()
local inside, worldKobolds = true, false
for _, f in ipairs(ShownPins()) do
    inside = inside and f.pin.x >= 0 and f.pin.x <= 1 and f.pin.y >= 0 and f.pin.y <= 1
    worldKobolds = worldKobolds or (f.pin.entries and f.pin.entries[1].qid == 7)
end
check("world map pins", worldKobolds and inside, #ShownPins())
-- there they take no mouse, so a click reaches the map and zooms into the zone
local passable = true
for _, f in ipairs(ShownPins()) do
    passable = passable and not f:IsMouseEnabled()
end
check("markers let clicks through on the world map", passable)
-- and the world map has no Route This Zone
check("no route button on the world map", not NS.MapPins.RouteButton(nil, 0):IsShown())
-- With On Continent and World Maps off, the world view stays empty
NS.db.markers.zoomedOut = false
NS.MapPins.Draw()
check("zoomed out off", #ShownPins() == 0)
NS.db.markers.zoomedOut = true
-- The cosmic map (Azeroth and Outland) gets none
function GetCurrentMapContinent() return -1 end
NS.MapPins.Draw()
check("cosmic map empty", #ShownPins() == 0)
function GetCurrentMapAreaID() return 31 end

-- Turned off, the next draw hides them all
NS.db.markers.enabled = false
NS.MapPins.Draw()
check("pins cleared", #ShownPins() == 0)

-- Objective Colors: each quest its own color by default with no edge; Color-Blind Safe takes the Okabe-Ito colors by
-- the quest's place in the log, so neighbors in the log differ; One Color gives every quest the same color; both
-- of those draw a dark edge
NS.db.markers.enabled = true
check("per quest by default", NS.MarkerColor(783) == NS.QuestColor(783) and not NS.MarkerEdge())
NS.db.markers.colors = "safe"
st.entries = { [783] = { index = 1 }, [7] = { index = 2 } }
local a, b = NS.MarkerColor(783), NS.MarkerColor(7)
check("safe palette by log place", a == NS.SAFE_COLORS[2] and b == NS.SAFE_COLORS[3] and NS.MarkerEdge())
check("safe palette off the log", NS.MarkerColor(5) == NS.SAFE_COLORS[5 % #NS.SAFE_COLORS + 1])
NS.db.markers.colors = "cyan"
check("one color", NS.MarkerColor(783) == NS.ONE_COLORS.cyan and NS.MarkerColor(7) == NS.ONE_COLORS.cyan)
-- The edge is the marker's own shape in black behind it, a little bigger, and hides when off
local pin = CreateFrame()
pin.edge = pin:CreateTexture()
local size
pin.edge.SetSize = function(_, w) size = w end
NS.MapPins.SetEdge(pin, 10, "Dot", true)
check("edge shown", pin.edge.shown and size == 10 * NS.MapPins.EDGE)
NS.MapPins.SetEdge(pin, 10, "Dot", false)
check("edge hidden", not pin.edge.shown)
NS.db.markers.colors = "quest"

-- Layers: quest givers at the bottom, objectives above them, ready turn-ins and the focused quest's markers on top
local K = NS.Markers.KIND
local realFocused = NS.Tracker.IsFocused
local focused = false
NS.Tracker.IsFocused = function() return focused end
check("giver bottom", NS.MapPins.Layer({ kind = K.AVAILABLE }, true) == 1)
check("objective middle", NS.MapPins.Layer({ kind = 1 }) == 2)
check("turn-in top", NS.MapPins.Layer({ kind = K.COMPLETE }, true) == 3)
focused = true
check("focused top", NS.MapPins.Layer({ kind = 1 }) == 3 and NS.MapPins.Layer({ kind = K.AVAILABLE }, true) == 3)
NS.Tracker.IsFocused = realFocused
