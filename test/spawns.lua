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

-- An instance with several wings puts each spawn in the wing it's in, by the wings' own teleporters: Dire Maul's
-- Eldreth Spirits haunt the West wing, Alzzin the Wildshaper is in the East, King Gordok in the North
local function Wing(id)
    local w = NS.Spawns.InstanceWing("n", id)
    return w and w[2]
end
check("dire maul wings", Wing(11472) == "Dire Maul - West" and Wing(11492) == "Dire Maul - East"
    and Wing(11501) == "Dire Maul - North", tostring(Wing(11472)) .. " / " .. tostring(Wing(11492)) .. " / "
    .. tostring(Wing(11501)))
-- And each wing has its own door outside
local dm = NS.Data.wings[429]
check("dire maul doors", dm and dm[1][6] ~= dm[2][6] and dm[2][6] ~= dm[3][6])
-- Wings with no teleporter of their own stand on a boss: Princess Theradras is in Maraudon's Pristine Waters,
-- Emperor Dagran Thaurissan in Blackrock Depths' Upper City, High Interrogator Gerstahn in its Prison
check("stand-in wings", Wing(12201) == "Maraudon - Pristine Waters" and Wing(9019) == "Blackrock Depths - Upper City"
    and Wing(9018) == "Blackrock Depths - Prison", tostring(Wing(12201)) .. " / " .. tostring(Wing(9019)))

-- The Testing Equipment stands in Undercity and Ironforge: a Horde character is led to Undercity's only (the route
-- warped to Loch Modan for Ironforge's), an Alliance one to Ironforge's, and one with no race known yet to both
do
    local state = NS.Player.state
    local race = state.race
    local function Xs()
        local out = NS.Spawns.Points("o", 175265, 0, nil, {})
        local xs = {}
        for i = 1, #out, 2 do xs[#xs + 1] = out[i] end
        return xs
    end
    state.race = NS.RACE_BIT.Orc
    local horde = Xs()
    state.race = NS.RACE_BIT.Dwarf
    local alliance = Xs()
    state.race = nil
    local unknown = Xs()
    state.race = race
    check("enemy capital left out", #horde == 1 and horde[1] > 0 and #alliance == 1 and alliance[1] < 0
        and #unknown == 2, table.concat(horde, ",") .. " / " .. table.concat(alliance, ","))
end
