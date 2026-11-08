-- Minimap markers: where a world point lands on the minimap with and without rotation, round and
-- square edges, and markers placed around the player near Northshire

local MM = NS.Minimap

-- Facing north without rotation: north is up, east is right (east is lower world y)
local nx, ny = MM.Screen(0, 0, 10, 0, 1, 1, 0)
local ex, ey = MM.Screen(0, 0, 0, -10, 1, 1, 0)
check("north is up", math.abs(nx) < 1e-9 and math.abs(ny - 10) < 1e-9)
check("east is right", math.abs(ex - 10) < 1e-9 and math.abs(ey) < 1e-9)
-- Rotating, facing west: north is now to the right
local rx, ry = MM.Screen(0, 0, 10, 0, 1, math.cos(math.pi / 2), math.sin(math.pi / 2))
check("rotated", math.abs(rx - 10) < 1e-9 and math.abs(ry) < 1e-9)
-- A corner point is inside a square minimap but outside a round one
check("square corner", MM.Inside(60, 60, 70, 0, true) and not MM.Inside(60, 60, 70, 0, false))

-- Around the player in Northshire with Kobold Camp Cleanup in the log: markers appear on the minimap
NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()
function GetPlayerMapPosition() return 0.485, 0.40 end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function GetCVar() return "0" end
function GetMinimapShape() return "ROUND" end
Minimap.GetZoom = function() return 0 end
local tipLines = {}
GameTooltip = CreateFrame()
GameTooltip.AddLine = function(_, text) tipLines[#tipLines + 1] = text end

local st = NS.Player.state
st.level, st.race, st.class = 2, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded = { [783] = true }
st.log = { [7] = NS.STATUS.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } } }

MM.frame.GetWidth = function() return 140 end
MM.Tick(MM.frame, 1)
local shownGivers, shownObjectives, sample = 0, 0, nil
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "pin") and f.shown and rawget(f, "giver") ~= nil then
        if f.giver then
            shownGivers = shownGivers + 1
        else
            shownObjectives = shownObjectives + 1
            sample = sample or f
        end
    end
end
check("minimap givers", shownGivers > 0, shownGivers)
check("minimap objectives", shownObjectives > 0, shownObjectives)
sample.scripts.OnEnter(sample)
check("minimap tooltip", tipLines[1] == "Kobold Vermin", tostring(tipLines[1]))

-- Turned off, the next update clears them
NS.db.markers.minimap = false
NS.MapPins.Invalidate()
MM.Tick(MM.frame, 1)
local left = 0
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "giver") ~= nil and f.shown then
        left = left + 1
    end
end
check("minimap markers off", left == 0, left)
