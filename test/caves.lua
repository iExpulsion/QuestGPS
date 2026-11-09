-- WDM's cave maps: a cave map counts as its zone (Echo Ridge Mine as Elwynn Forest) for the player's position,
-- routes and markers, which are drawn on the cave map within its own bounds

local O, K, S = NS.Objectives, NS.Objectives.KIND, NS.STATUS
local ELWYNN, MINE = 31, 1004
NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()

-- The mine's map is known, inside Elwynn, and belongs to Elwynn's zone
local mine = NS.Spawns.MapArea(MINE)
check("cave map known", mine ~= nil and mine[1] == 0 and mine[8] == "Echo Ridge Mine", mine and mine[8])
check("cave belongs to its zone", NS.Spawns.ZoneKey(MINE) == ELWYNN and mine[2] == NS.Spawns.MapArea(ELWYNN)[2])
-- A zone's own key stays itself
check("zone key of a zone", NS.Spawns.ZoneKey(ELWYNN) == ELWYNN)

-- Standing in the middle of the mine's map: the position is in world yards and the zone is Elwynn
function GetPlayerMapPosition() return 0.5, 0.5 end
function GetCurrentMapAreaID() return MINE end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
local x, y, map, key = NS.Position.Player()
check("position in the cave", map == 0 and key == ELWYNN and math.abs(x - (mine[6] + mine[7]) / 2) < 1
    and math.abs(y - (mine[4] + mine[5]) / 2) < 1, tostring(x) .. "," .. tostring(y) .. " " .. tostring(key))
check("zone in the cave", NS.Position.Zone() == ELWYNN)

-- Investigate Echo Ridge's Kobold Workers inside the mine get markers on the mine's map
local st = {
    level = 5, race = NS.RACE_BIT.Human, class = NS.CLASS_BIT.WARRIOR, rewarded = {}, log = { [15] = S.INCOMPLETE },
    objectives = { [15] = { { text = "Kobold Worker slain: 3/10", type = "monster", done = false } } },
    skills = {}, rep = {}, events = {}, dailyDone = {},
}
local kills = 0
for _, m in ipairs(O.Collect(st, mine, NS.Spawns.ZoneKey(MINE), {})) do
    kills = kills + ((m.qid == 15 and m.kind == K.KILL) and 1 or 0)
end
check("cave kill markers", kills > 0, kills)
