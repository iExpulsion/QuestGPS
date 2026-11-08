-- Drawing the markers on a mocked world map: pins appear for Elwynn, the tooltip lists the giver's
-- quests, and turning markers off clears them

NS.db = {}
NS.Fire("QGPS_DB_READY")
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

-- Turned off, the next draw hides them all
NS.db.markers.enabled = false
NS.MapPins.Draw()
check("pins cleared", #ShownPins() == 0)
