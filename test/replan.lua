-- What planning a busy zone again costs: Desolace's completionist route for a fresh level-35 Horde character (about
-- 70 stops), planned once and then again a few yards on, as after a kill. The second plan reuses what spawn points
-- alone decide (each point set's regions and camps), so it's held to a memory budget: it made 1.1 MB building
-- before those were kept, 0.61 MB after; ordering made 0.18 MB either way.
-- Time is printed, not checked (it varies by machine).

NS.Fire("ADDON_LOADED", "QuestGPS")
WorldMapFrame = CreateFrame()
function GetQuestGreenRange() return 5 end
function GetCurrentMapDungeonLevel() return 0 end
function GetSpellInfo(id) return "Spell " .. id end
function UnitAura() return nil end
local RT = NS.Router

local key
for id, a in pairs(NS.Data.maps) do key = a[2] == 405 and id + 1 or key end
local area = NS.Spawns.MapArea(key)
local st = NS.Player.state
st.level, st.race, st.class = 35, NS.RACE_BIT.Orc, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.entries, st.readAt = {}, {}, {}, {}, 1
local px, py = -1509, 2853
NS.MapPins.Classified()

local first = RT.Build(st, area, key, px, py, { completionist = true })
RT.Order(first, px, py, area[1], area[2])

-- a few yards on, the same quests
px = px + 5
collectgarbage("collect")
collectgarbage("stop")
local t0, m0 = os.clock(), collectgarbage("count")
local stops = RT.Build(st, area, key, px, py, { completionist = true })
local buildMs, buildKb = (os.clock() - t0) * 1000, collectgarbage("count") - m0
local t1, m1 = os.clock(), collectgarbage("count")
RT.Order(stops, px, py, area[1], area[2])
local orderMs, orderKb = (os.clock() - t1) * 1000, collectgarbage("count") - m1
collectgarbage("restart")
print(("      planned again: %d stops, build %.0f ms %.0f KB, order %.0f ms %.0f KB")
    :format(#stops, buildMs, buildKb, orderMs, orderKb))
-- a route this busy still plans (the numbers above are worth a look if this many stops changes much)
check("busy zone planned", #stops > 50, #stops)
-- planning again keeps to its memory budget
check("build memory", buildKb < 750, ("%.0f KB"):format(buildKb))
check("order memory", orderKb < 250, ("%.0f KB"):format(orderKb))
-- what's kept between plans stays small, and goes on leaving the zone
collectgarbage("collect")
local with = collectgarbage("count")
NS.Fire("ZONE_CHANGED_NEW_AREA")
collectgarbage("collect")
local kept = with - collectgarbage("count")
print(("      point sets kept: %.0f KB"):format(kept))
check("point sets small", kept < 200, ("%.0f KB"):format(kept))
