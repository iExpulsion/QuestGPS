-- Drawing the markers on a mocked world map: pins appear for Elwynn, the tooltip lists the giver's
-- quests, and turning markers off clears them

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

-- Turned off, the next draw hides them all
NS.db.markers.enabled = false
NS.MapPins.Draw()
check("pins cleared", #ShownPins() == 0)
