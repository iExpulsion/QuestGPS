-- Packed coordinates decode to what the build packed, and zone map placement

local pts = NS.Spawns.Unpack(PACKED_SAMPLE)
-- (-8913.2, -137.6), (16000, -17000), (0, 0), rounded to yards
check("unpack", #pts == 6 and pts[1] == -8913 and pts[2] == -138 and pts[3] == 16000 and pts[4] == -17000
    and pts[5] == 0 and pts[6] == 0, table.concat(pts, ","))

-- Northshire Abbey sits inside the Elwynn Forest map (WorldMapArea 30)
local elwynn = NS.Data.maps[30]
local x, y = NS.Spawns.ToZone(elwynn, -8913, -137)
check("northshire on elwynn", x and x > 0.3 and x < 0.6 and y > 0.2 and y < 0.5, tostring(x) .. "," .. tostring(y))
-- Orgrimmar is not on it
check("orgrimmar off elwynn", NS.Spawns.ToZone(elwynn, 1600, -4400) == nil)

-- Every NPC spawn string has whole coordinate pairs
local broken = 0
for _, npc in pairs(NS.Data.npcs) do
    for _, packed in pairs(npc[NS.NPC.SPAWNS] or {}) do
        if #packed % 6 ~= 0 then
            broken = broken + 1
        end
    end
end
check("spawn strings whole", broken == 0, broken)
