-- Chain routes (RT.StartChain): a level 1 human in Northshire routed through A Threat Within to Kobold Camp Cleanup.
-- The route plans each quest's pickup after the one before is turned in, takes the arrow from a focused quest, counts
-- the chain's quests left on the arrow, skips and stops like a zone route, moves on as each
-- quest is turned in, ends with the goal, and starts nothing for a chain out of reach

NS.Fire("ADDON_LOADED", "QuestGPS")
local RT, RV, S, T = NS.Router, NS.RouteView, NS.STATUS, NS.Tracker
function GetQuestGreenRange() return 5 end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()
local KEY = 31
local elwynn = NS.Spawns.MapArea(KEY)
local zx, zy = NS.Spawns.ToZone(elwynn, -8933, -136)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return KEY end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end

local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.entries = {}, {}, {}, {}
NS.MapPins.Invalidate()

local function Keys()
    local at = {}
    for i, s in ipairs(RT.route or {}) do at[s.key] = i end
    return at
end
local function Arrow()
    RV.TravelChanged()
    local x, y, map, key = NS.Position.Player()
    local t = RV.Target(st, x, y, map, key)
    local _, _, hint = RV.ArrowText(t, 10)
    return t, hint
end

-- starting it takes the arrow from a focused quest, and plans the whole chain in order
T.SetFocus(783)
check("chain starts", RT.StartChain(7) == true and RT.active and RT.goal == 7 and RT.quest == 783)
check("focus handed over", T.focus == nil)
local at = Keys()
local pickupAfter = false
for _, s in ipairs(RT.route or {}) do
    if s.key == "p7" then
        for _, k in ipairs(s.after or {}) do pickupAfter = pickupAfter or k == "t783" end
    end
end
check("chain planned in order", at.p783 and at.t783 and at.p7 and at.t7 and at.p783 < at.t783 and at.t783 < at.p7
    and at.p7 < at.t7 and pickupAfter, #(RT.route or {}))

-- the arrow and the tracker's card count the chain's quests, not its stops, and say what it's for
local _, hint = Arrow()
check("arrow counts quests", hint and hint:find("2 Quests Left", 1, true) ~= nil, hint)
check("arrow names the goal", hint and hint:find("For Kobold Camp Cleanup", 1, true) ~= nil, hint)
check("left text", RV.LeftText(5, nil) == "5 Stops Left" and RV.LeftText(5, 1) == "1 Quest Left"
    and RV.LeftText(1, nil) == "1 Stop Left")

-- no zone tail or Later in This Zone while on a chain
check("no tail", RV.Tail() == nil)

-- skipping drops the next stop as on a zone route
local first = RT.NextOf(RT)
RT.Skip()
check("skip", first and RT.skipped[first.key] == true, first and first.key)
RT.skipped = {}
RT.Update(true)

-- taking the first quest keeps it; turning it in moves on to the goal
st.log[783] = S.INCOMPLETE
NS.Fire("QGPS_STATE_CHANGED")
check("step taken stays", RT.active and RT.quest == 783 and RT.chainLeft == 2)
st.log[783], st.rewarded[783] = nil, true
NS.Fire("QGPS_STATE_CHANGED")
check("chain moves on", RT.active and RT.quest == 7 and RT.chainLeft == 1, tostring(RT.quest))
_, hint = Arrow()
check("arrow counts one quest", hint and hint:find("1 Quest Left", 1, true) ~= nil, hint)

-- the goal turned in ends the route
st.rewarded[7] = true
NS.Fire("QGPS_STATE_CHANGED")
check("goal done ends route", not RT.active and RT.goal == nil and RT.quest == nil)

-- a chain out of reach starts nothing; Stop Route clears a chain, and a zone route started after has none
st.rewarded[7], st.rewarded[783] = nil, nil
check("unreachable chain", RT.StartChain(4641) == false and not RT.active and RT.goal == nil)
RT.StartChain(7)
RT.Stop()
check("stop clears chain", not RT.active and RT.goal == nil and RT.chainLeft == nil)
RT.StartChain(7)
RT.Start(KEY)
check("zone route clears chain", RT.active and RT.goal == nil and RT.quest == nil)
RT.Stop()
