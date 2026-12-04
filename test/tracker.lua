-- The quest tracker: zone groups with the current zone first, view modes, collapsed headings, turn-in and
-- fading objective lines, distances and sorting, and the window: rows, the quest menu, item buttons that stay
-- put in combat, and the stock watch frame moved out of sight; tracked achievements with their criteria

local T, S = NS.Tracker, NS.STATUS
NS.Fire("ADDON_LOADED", "QuestGPS")

local st = NS.Player.state
st.level, st.race, st.class = 5, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded = { [783] = true }
st.log = { [7] = S.COMPLETE, [18] = S.INCOMPLETE, [33] = S.INCOMPLETE, [36] = S.INCOMPLETE }
st.objectives = {
    [7] = {},
    [18] = { { text = "Red Burlap Bandana: 4/12", type = "item", done = false } },
    [33] = { { text = "Tough Wolf Meat: 8/8", type = "item", done = true } },
    [36] = { { text = "Stringy Vulture Meat: 1/3", type = "item", done = false } },
}
st.entries = {
    [7] = { index = 2, title = "Kobold Camp Cleanup", level = 2, header = "Elwynn Forest" },
    [18] = { index = 3, title = "Brotherhood of Thieves", level = 4, header = "Elwynn Forest" },
    [33] = { index = 4, title = "Wolves Across the Border", level = 2, header = "Elwynn Forest" },
    [36] = { index = 6, title = "Westfall Stew", level = 14, header = "Westfall" },
}
st.order = { 7, 18, 33, 36 }
st.readAt = 1

local function Opts(extra)
    local o = { mode = "all", zone = "Elwynn Forest", collapsed = {}, distances = {}, now = 10,
        doneAt = {}, fade = 4 }
    for k, v in pairs(extra or {}) do
        o[k] = v
    end
    return o
end

local function Kinds(rows)
    local out = {}
    for _, r in ipairs(rows) do
        out[#out + 1] = r.kind == "header" and ("#" .. r.text) or (r.kind == "quest" and tostring(r.qid) or ".")
    end
    return table.concat(out, " ")
end

-- The current zone's heading comes first, whatever the log order
local rows = T.Rows(st, Opts({ zone = "Westfall" }))
check("current zone first", rows[1].kind == "header" and rows[1].text == "Westfall", Kinds(rows))
-- Zone mode keeps only this zone's quests; tracked mode only the ones the game tracks
check("zone mode", Kinds(T.Rows(st, Opts({ mode = "zone", zone = "Westfall" }))) == "#Westfall 36 .")
st.entries[18].tracked = true
check("tracked mode", Kinds(T.Rows(st, Opts({ mode = "tracked" }))) == "#Elwynn Forest 18 .")
-- ...and the focused quest, tracked or not, as the markers' Only Tracked Quests has it
T.focus = 36
local focusRows = Kinds(T.Rows(st, Opts({ mode = "tracked" })))
T.focus = nil
check("tracked mode keeps focus", focusRows:find("36", 1, true) ~= nil and focusRows:find("18", 1, true) ~= nil,
    focusRows)
st.entries[18].tracked = nil
-- A collapsed heading hides its quests and shows how many there are
local collapsed = T.Rows(st, Opts({ collapsed = { ["Elwynn Forest"] = true } }))
check("collapsed", collapsed[1].collapsed and collapsed[1].count == 3 and collapsed[2].text == "Westfall", Kinds(collapsed))

-- A finished quest says where to turn it in
local turnIn
for _, r in ipairs(rows) do
    if r.qid == 7 and r.kind == "objective" then
        turnIn = r
    end
end
check("turn-in line", turnIn and turnIn.turnIn and turnIn.text == "Turn In to Marshal McBride", turnIn and turnIn.text)
-- Quests ready to turn in can show their title alone, or not at all
check("finished title only", Kinds(T.Rows(st, Opts({ finished = "title", collapsed = { Westfall = true } })))
    == "#Elwynn Forest 7 18 . 33 . #Westfall", Kinds(T.Rows(st, Opts({ finished = "title" }))))
check("finished hidden", not Kinds(T.Rows(st, Opts({ finished = "hide" }))):find(" 7 ", 1, true))
-- Zone groups follow the order setting: in log order away from both zones; with Nearest First by their places
-- (worked out on entering a zone), the zone the player is in still first
local function Headers(rowList)
    local out = {}
    for _, r in ipairs(rowList) do
        if r.kind == "header" then out[#out + 1] = r.text end
    end
    return table.concat(out, ",")
end
local rank = { Westfall = 1, ["Elwynn Forest"] = 2 }
check("groups in log order", Headers(T.Rows(st, Opts({ zone = "Duskwood" }))) == "Elwynn Forest,Westfall",
    Headers(T.Rows(st, Opts({ zone = "Duskwood" }))))
check("groups nearest first", Headers(T.Rows(st, Opts({ zone = "Duskwood", sort = "distance", groupRank = rank })))
    == "Westfall,Elwynn Forest")
check("own zone still first", Headers(T.Rows(st, Opts({ sort = "distance", groupRank = rank })))
    == "Elwynn Forest,Westfall")
-- A timed quest counts down from when the log was read: 600 seconds read at 1 are 591 at 10, and 0 once past
st.entries[18].timeLeft = 600
local function TimeLeft(now)
    for _, r in ipairs(T.Rows(st, Opts({ now = now }))) do
        if r.qid == 18 and r.kind == "quest" then return r.timeLeft end
    end
end
check("timer counts down", TimeLeft(10) == 591 and TimeLeft(700) == 0, TimeLeft(10))
st.entries[18].timeLeft = nil

-- A done objective stays grayed for the fade time, then goes
local doneAt = {}
local function HasMeatLine(now)
    for _, r in ipairs(T.Rows(st, Opts({ now = now, doneAt = doneAt }))) do
        if r.qid == 33 and r.kind == "objective" then
            return r.done
        end
    end
    return nil
end
check("done line shown", HasMeatLine(10) == true and HasMeatLine(13) == true)
check("done line gone", HasMeatLine(14.5) == nil)
-- At Always, a done objective stays for good
local function KeptLine(now)
    for _, r in ipairs(T.Rows(st, Opts({ now = now, doneAt = doneAt, fade = T.KEEP_DONE }))) do
        if r.qid == 33 and r.kind == "objective" then
            return r.done
        end
    end
    return nil
end
check("done line kept", KeptLine(1000) == true)

-- Distances: the bandana-dropping Defias are a short walk from Goldshire; McBride is in Northshire
local gx, gy = NS.Position.ToWorld(NS.Spawns.MapArea(31), 0.42, 0.65)
local d18 = T.Distance(st, 18, 0, gx, gy)
local d7 = T.Distance(st, 7, 0, gx, gy)
check("objective distance", d18 and d18 < 1500, d18)
check("turn-in distance", d7 and d7 > 500, d7)
-- Tooga's Quest is an escort with nothing to place: its objective area, at Torta in Tanaris, stands in
st.log[1560], st.readAt = S.INCOMPLETE, 2
local tooga = T.Points(st, 1560, 1)
check("escort goes by objective area", #tooga == 2 and tooga[1] < -7000 and tooga[1] > -8000,
    tooga[1] and (tooga[1] .. "," .. tooga[2]))
st.log[1560] = nil
check("format", T.FormatDistance(42.4) == "42 yd" and T.FormatDistance(1530) == "1.5k yd" and T.FormatTime(75) == "1:15")
-- Sorted by distance, the nearer quest moves up within its zone
local sorted = T.Rows(st, Opts({ sort = "distance", distances = { [7] = 900, [18] = 100, [33] = 500 } }))
check("sorted by distance", Kinds(sorted):find("^#Elwynn Forest 18 . 33 . 7 .") ~= nil, Kinds(sorted))

-- Quest rows carry the plain title; an objective's "label: have/need" splits for its count and progress bar,
-- and a line without a count keeps its text whole
local bandana, quest18
for _, r in ipairs(T.Rows(st, Opts())) do
    if r.qid == 18 and r.kind == "objective" then bandana = r end
    if r.qid == 18 and r.kind == "quest" then quest18 = r end
end
check("plain title", quest18.text == "Brotherhood of Thieves" and quest18.level == 4)
check("objective count", bandana.text == "Red Burlap Bandana" and bandana.have == 4 and bandana.need == 12)
st.objectives[18][1].text = "Explore the mine"
local plainLine
for _, r in ipairs(T.Rows(st, Opts())) do
    if r.qid == 18 and r.kind == "objective" then plainLine = r end
end
check("objective without count", plainLine.text == "Explore the mine" and plainLine.need == nil)
st.objectives[18][1].text = "Red Burlap Bandana: 4/12"
-- A route is one card on top: the next stop with its place and distance, the stops left, and the next two after it
local routed = T.Rows(st, Opts({ route = { left = 8, stops = {
    { label = "Turn In Seek Out Tabetha", place = "Tabetha", distance = 256 },
    { label = "Pick Up Raze Direhorn Post!" }, { label = "East Tent" } } } }))
local card = routed[1]
check("route card", card.kind == "route" and card.text == "Turn In Seek Out Tabetha" and card.place == "Tabetha"
    and card.left == 8 and #card.later == 2 and routed[2].kind == "header")
check("route done card", T.Rows(st, Opts({ route = { left = 0, stops = {} } }))[1].done == true)
-- Another addon's cards come first, ahead of the route card
local carded = T.Rows(st, Opts({ cards = { { title = "Deadmines" } }, route = { left = 0, stops = {} } }))
check("external card first", carded[1].kind == "card" and carded[1].card.title == "Deadmines" and carded[2].kind == "route")

------------------------------------------------------------------------ the window

function GetRealZoneText() return "Elwynn Forest" end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
function GetPlayerMapPosition() return 0.42, 0.65 end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
function GetTime() return 10 end
WorldMapFrame = CreateFrame()
local combat = false
function InCombatLockdown() return combat end
function GetQuestLogSpecialItemInfo(index) if index == 3 then return "|cffffffff|Hitem:752:0:0:0|h[x]|h|r", "icon" end end
function GetQuestLogSpecialItemCooldown() return 0, 0, 1 end
function CooldownFrame_SetTimer() end
local calls = {}
function GetQuestLogSelection() return 1 end
function SelectQuestLogEntry(i) calls[#calls + 1] = "select " .. i end
function SetAbandonQuest() calls[#calls + 1] = "abandon" end
function GetAbandonQuestName() return "Brotherhood of Thieves" end
function StaticPopup_Show(which) calls[#calls + 1] = "popup " .. which end
WatchFrame = CreateFrame()
function IsShiftKeyDown() return false end
function IsControlKeyDown() return nil end

NS.TrackerFrame.Build()
local tf = NS.TrackerFrame.frame

-- The background is a panel behind the rows, and the opacity setting fades it alone
do
    local faded
    tf.panel.SetAlpha = function(_, alpha) faded = alpha end
    tf.SetAlpha = function() faded = "the whole tracker" end
    NS.TrackerFrame.ApplyOpacity()
    check("opacity fades the panel", tf.panel.parent_ == tf and faded == NS.db.tracker.opacity, faded)
    tf.panel.SetAlpha, tf.SetAlpha = nil, nil
end

-- With Nearest First the tracker places the zone groups by their nearest quest when it's set, and holds that order
-- while the player walks (the groups don't swap); entering a zone places them again
do
    local realRows, realDistance, seen = T.Rows, T.Distance, nil
    T.Rows = function(state, o) seen = o.groupRank return realRows(state, o) end
    local near = { Westfall = 100, ["Elwynn Forest"] = 900 }
    T.Distance = function(state, qid) return near[st.entries[qid].header] end
    NS.db.tracker.sort = "distance"
    NS.TrackerFrame.Refresh()
    local placed = seen and seen.Westfall == 1 and seen["Elwynn Forest"] == 2
    near = { Westfall = 900, ["Elwynn Forest"] = 100 }
    NS.TrackerFrame.Refresh()
    local held = seen and seen.Westfall == 1
    NS.Fire("ZONE_CHANGED_NEW_AREA")
    -- the zone change refreshes on the next frame
    NS.TrackerFrame.RefreshPending()
    local moved = seen and seen["Elwynn Forest"] == 1
    check("groups placed, held, placed again", placed and held and moved)
    NS.db.tracker.sort = "log"
    NS.TrackerFrame.Refresh()
    check("no places in log order", seen == nil)
    T.Rows, T.Distance = realRows, realDistance
end
tf.GetLeft = function() return 1500 end
tf.GetTop = function() return 800 end
tf.GetEffectiveScale = function() return 1 end
UIParent.GetEffectiveScale = function() return 1 end
NS.TrackerFrame.Refresh()

local shownRows, questRow = 0, nil
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "row") and f.shown then
        shownRows = shownRows + 1
        if f.row.qid == 18 and f.row.kind == "quest" then
            questRow = f
        end
    end
end
-- Every row fits: 2 headings, 4 quests and their lines
check("rows drawn", shownRows == #T.Rows(st, Opts()), shownRows)
check("quest row text", questRow and questRow.text:GetText() == "Brotherhood of Thieves")
-- Each quest is a card: a difficulty edge and a level badge on the quest row, a check on the turn-in line of a
-- quest ready to turn in, and a progress bar under counted objectives (4 of 12 bandanas)
local koboldTurnIn, bandanaRow
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "row") and f.shown then
        if f.row.qid == 7 and f.row.turnIn then koboldTurnIn = f end
        if f.row.qid == 18 and f.row.kind == "objective" then bandanaRow = f end
    end
end
check("card", questRow.difficulty.shown and questRow.bg.shown and questRow.badge.shown and not questRow.icon.shown)
-- The quest row shows its quest's color as a swatch, matching its markers on the map
check("quest swatch", questRow.swatch.shown == true)
check("turn-in check", koboldTurnIn.icon.shown and koboldTurnIn.bg.shown)
check("progress bar", bandanaRow.progress.shown and bandanaRow.right:GetText() == "4/12"
    and math.abs(bandanaRow.progress:GetValue() - 4 / 12) < 1e-9)
-- The last line of a card takes its bottom padding
check("card end", koboldTurnIn.row.last and not questRow.row.last)
-- The title bar's route button routes the zone, then stops the route, its tooltip saying which it'll do
local RT, routeCalls = NS.Router, {}
local start, stop = RT.Start, RT.Stop
RT.Start = function(key) routeCalls[#routeCalls + 1] = "start " .. tostring(key) RT.active = true end
RT.Stop = function() routeCalls[#routeCalls + 1] = "stop" RT.active = false end
GameTooltip = GameTooltip or CreateFrame()
GameTooltip.SetText = function(_, text) routeCalls[#routeCalls + 1] = text end
local routeButton = NS.TrackerFrame.routeButton
routeButton:GetScript("OnClick")(routeButton)
routeButton:GetScript("OnClick")(routeButton)
check("route button", table.concat(routeCalls, ",") == "start nil,Stop Route,stop,Route This Zone",
    table.concat(routeCalls, ","))
RT.Start, RT.Stop, GameTooltip.SetText = start, stop, nil
-- The title bar's bag button opens the Quest Item Clean-Up window
local toggle, toggled = NS.CleanupFrame.Toggle, 0
NS.CleanupFrame.Toggle = function() toggled = toggled + 1 end
local cleanupButton = NS.TrackerFrame.cleanupButton
cleanupButton:GetScript("OnClick")(cleanupButton)
check("clean-up button", toggled == 1)
NS.CleanupFrame.Toggle = toggle
-- The scroll bar shows only while the rows don't fit the tracker's height
local scrollBar = QuestGPSTrackerScrollScrollBar
check("no bar when it fits", not scrollBar.shown)
local maxHeight = NS.db.tracker.maxHeight
NS.db.tracker.maxHeight = 80
NS.TrackerFrame.Refresh()
check("bar when it overflows", scrollBar.shown)
NS.db.tracker.maxHeight = maxHeight
NS.TrackerFrame.Refresh()

-- Right-click opens the menu; Abandon asks the game's own confirmation for that quest
questRow.scripts.OnClick(questRow, "RightButton")
local menuItems = {}
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "action") and f.shown then
        menuItems[f.text:GetText()] = f
    end
end
check("menu", menuItems.Focus and menuItems.Abandon and menuItems.Share and menuItems.Track ~= nil)
menuItems.Abandon.scripts.OnClick(menuItems.Abandon)
check("abandon", table.concat(calls, ",") == "select 3,abandon,popup ABANDON_QUEST,select 1", table.concat(calls, ","))
-- Left-click focuses the quest
questRow.scripts.OnClick(questRow, "LeftButton")
check("focus", T.focus == 18)
-- Ctrl-click does what its setting says: here Track or Untrack, through the game's own tracked list (log index 3)
function IsControlKeyDown() return 1 end
NS.db.tracker.ctrlClick = "track"
questRow.scripts.OnClick(questRow, "LeftButton")
check("ctrl-click tracks", WATCHED[3] ~= nil and T.focus == 18)
questRow.scripts.OnClick(questRow, "LeftButton")
check("ctrl-click untracks", WATCHED[3] == nil)
-- A focused quest stays focused while it's out of the log untaken, and focus ends once it's turned in
do
    local logBefore, rewardedBefore = st.log, st.rewarded
    st.log, st.rewarded = {}, {}
    NS.Fire("QGPS_STATE_CHANGED")
    local kept = T.focus == 18
    st.rewarded = { [18] = true }
    NS.Fire("QGPS_STATE_CHANGED")
    check("focus ends on turn-in", kept and T.focus == nil)
    st.log, st.rewarded = logBefore, rewardedBefore
    T.focus = 18
end
-- at the game's limit it says so and tracks nothing more
for i = 100, 99 + MAX_WATCHABLE_QUESTS do WATCHED[i] = 1 end
local errors = {}
UIErrorsFrame = { AddMessage = function(_, text) errors[#errors + 1] = text end }
questRow.scripts.OnClick(questRow, "LeftButton")
check("tracking limit", WATCHED[3] == nil and errors[1] == "You can only track 25 quests at a time.", errors[1])
WATCHED = {}
function IsControlKeyDown() return nil end

-- Hovering a line for an item only quests reward lists those quests: the tooltip names each
local lines, saved = {}, questRow.row
GameTooltip = GameTooltip or CreateFrame()
GameTooltip.AddDoubleLine = function(_, left) lines[#lines + 1] = left end
for _, t in ipairs(NS.Objectives.Targets(13906)) do
    questRow.row = t.rewardedBy and { kind = "objective", reward = t } or questRow.row
end
st.race = NS.RACE_BIT.Orc
questRow:GetScript("OnEnter")(questRow)
check("reward tooltip", #lines == 4 and GameTooltip.shown, #lines)
questRow.row, GameTooltip.AddDoubleLine, st.race = saved, nil, NS.RACE_BIT.Human
GameTooltip:Hide()

-- The quest's usable item gets a secure button in its card
local function ItemButtons()
    local list = {}
    for _, f in ipairs(CREATED_FRAMES) do
        if rawget(f, "logIndex") then
            list[#list + 1] = f
        end
    end
    return list
end
local items = ItemButtons()
check("item button", #items == 1 and items[1].shown and items[1]:GetAttribute("item") == "item:752:0:0:0")
-- A quest with no item of its own whose objective is made by using an item in the bags (The Sacred Flame's Etched
-- Phial) gets that item's button; without the phial in the bags it gets none
function GetItemIcon() return "phial icon" end
function GetItemCooldown() return 0, 0, 1 end
-- the only quest in the log, so its row is in view; no focus left on quest 18, which would get a card once it's
-- out of the log
T.focus = nil
local savedLog, savedObjectives, savedEntries = st.log, st.objectives, st.entries
st.log = { [1195] = S.INCOMPLETE }
st.objectives = { [1195] = { { text = "Filled Etched Phial: 0/1", type = "item", done = false } } }
st.entries = { [1195] = { index = 4, title = "The Sacred Flame", level = 25, header = "Thunder Bluff" } }
st.order = { 1195 }
NS.TrackerFrame.Refresh()
local function PhialButton()
    for _, b in ipairs(ItemButtons()) do
        if b.shown and b.itemId == 5867 then return b end
    end
end
check("no phial, no button", PhialButton() == nil)
ITEM_COUNTS[5867] = 1
NS.TrackerFrame.Refresh()
local phial = PhialButton()
check("phial button", phial and phial:GetAttribute("item") == "item:5867" and phial.icon.texture_ ~= false,
    phial and phial:GetAttribute("item"))
-- It sits in the card under the level badge, as wide as the badge, and the card is tall enough to hold it
check("in the card", rawget(phial, "w_") == 20, rawget(phial, "w_"))
-- With level badges off it stays in the card, in the badge's column (the tracker's left edge is at 1500)
phial.SetPoint = function(self, point, _, _, x) self.point_, self.x_ = point, x end
NS.db.tracker.levels = false
NS.TrackerFrame.Refresh()
check("in the card without badges", phial.point_ == "CENTER" and phial.x_ > 1500 and phial.x_ < 1540,
    tostring(phial.point_) .. " " .. tostring(phial.x_))
NS.db.tracker.levels = true
phial.SetPoint = nil
NS.TrackerFrame.Refresh()
-- With the route's next stop an objective of that quest, the route card carries the item too, and its lines make
-- room for it; a stop of another kind doesn't
local savedNext, savedDone = RT.Next, RT.IsDone
RT.active, RT.skipped, RT.Next, RT.IsDone = true, {}, function() return nil, 1 end, function() return false end
RT.route = { { key = "o1195", kind = "objective", qid = 1195, label = "Use Etched Phial", x = 0, y = 0 } }
NS.TrackerFrame.Refresh()
local phials, routeCard = 0, nil
for _, b in ipairs(ItemButtons()) do
    phials = phials + ((b.shown and b.itemId == 5867) and 1 or 0)
end
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "row") and f.shown and f.row.kind == "route" then routeCard = f.card end
end
check("route card item", phials == 2 and routeCard ~= nil, phials)
RT.route[1].kind = "turnin"
NS.TrackerFrame.Refresh()
phials = 0
for _, b in ipairs(ItemButtons()) do
    phials = phials + ((b.shown and b.itemId == 5867) and 1 or 0)
end
check("no item on a turn-in stop", phials == 1, phials)
RT.active, RT.route, RT.Next, RT.IsDone = false, {}, savedNext, savedDone
NS.TrackerFrame.Refresh()
-- Inside a dungeon the route card drops the queue that got there (no plan is made in there) and leads with what's to
-- do inside, with the count as the log has it, before the stops outside; in another dungeon the door is a door
do
    local realInInstance, realInfo, realRows, realRoute = IsInInstance, GetInstanceInfo, T.Rows, RT.route
    local savedObj = st.objectives[1195]
    st.objectives[1195] = { { text = "Filled Etched Phial: 1/2", type = "item", done = false } }
    local deadmines = NS.Data.wings[36][1]
    local seen
    T.Rows = function(state, o) seen = o.route return realRows(state, o) end
    local function Labels()
        NS.TrackerFrame.Refresh()
        local out = {}
        for i, s in ipairs(seen.stops) do out[i] = s.label end
        return table.concat(out, " | "), seen.left
    end
    RT.active, RT.skipped = true, {}
    RT.route = {
        { key = "queue6", kind = "travel", label = "Queue for Deadmines", x = 0, y = 0, cast = function() end },
        { key = "t9", kind = "turnin", qid = 9, label = "Turn In Outside", x = 0, y = 0 },
        { key = "o1", kind = "objective", qid = 1195, target = 1, label = "Enter Deadmines", inside = "Deadmines",
            wing = deadmines, inner = "Filled Etched Phial: 0/2", x = 0, y = 0 },
    }
    check("queue shown outside", Labels() == "Queue for Deadmines | Turn In Outside | Enter Deadmines", (Labels()))
    function IsInInstance() return 1, "party" end
    function GetInstanceInfo() return "Deadmines", "party" end
    local inside, left = Labels()
    check("no queue once inside", inside == "Filled Etched Phial: 1/2 | Turn In Outside" and left == 2, inside)
    function GetInstanceInfo() return "Ragefire Chasm", "party" end
    check("another dungeon's door", Labels() == "Turn In Outside | Enter Deadmines", (Labels()))
    IsInInstance, GetInstanceInfo, T.Rows, RT.route, RT.active = realInInstance, realInfo, realRows, realRoute, false
    st.objectives[1195] = savedObj
    NS.TrackerFrame.Refresh()
end
-- A wing's instance is its map's: Upper Blackrock Spire is in Blackrock Spire
check("wing's instance", NS.Spawns.WingInstance(NS.Data.wings[229][1]) == "Blackrock Spire")
-- In combat it stays as it is, and so do the cards: a refresh that would move them waits; once combat ends the
-- tracker catches up and the button goes with its quest
combat = true
st.log, st.entries, st.order = { [7] = S.INCOMPLETE }, { [7] = savedEntries[7] }, { 7 }
NS.TrackerFrame.Refresh()
check("item kept in combat", phial.shown)
combat = false
NS.Fire("PLAYER_REGEN_ENABLED")
check("item hidden after combat", not phial.shown)
ITEM_COUNTS[5867] = nil
st.log, st.objectives, st.entries = savedLog, savedObjectives, savedEntries
st.log[18], st.entries[18] = nil, nil
st.order = { 7, 33, 36 }
NS.TrackerFrame.Refresh()

-- In Combat set to Hide puts the tracker away during a fight and back after; Fold to Its Title keeps the title bar
NS.db.tracker.inCombat = "hide"
NS.TrackerFrame.SetSituation(true, false)
check("hidden in combat", not tf.shown)
NS.db.tracker.inCombat = "minimize"
NS.TrackerFrame.Refresh()
check("folded in combat", tf.shown and not QuestGPSTrackerScroll.shown)
NS.TrackerFrame.SetSituation(false, false)
check("open after combat", tf.shown and QuestGPSTrackerScroll.shown)
NS.db.tracker.inCombat = "show"

-- The stock watch frame goes out of sight while the tracker is on, and comes back when it's off
NS.TrackerFrame.ApplyStockTracker()
check("stock hidden", WatchFrame.parent_ ~= UIParent and WatchFrame.parent_ ~= nil)
NS.db.tracker.enabled = false
NS.TrackerFrame.ApplyStockTracker()
check("stock back", WatchFrame.parent_ == UIParent)
NS.TrackerFrame.Refresh()
check("tracker hidden", not tf.shown)

-- A card another addon adds with AddCard draws on the tracker, and goes when its hook returns nothing
local external = { title = "Deadmines", right = "40 yd", where = "Boss 2 of 6" }
NS.db.tracker.enabled = true
NS.TrackerFrame.AddCard(function() return external end)
NS.TrackerFrame.Refresh()
local function CardRow()
    for _, f in ipairs(CREATED_FRAMES) do
        if rawget(f, "row") and f.shown and f.row.kind == "card" then
            return f
        end
    end
end
check("external card drawn", CardRow() ~= nil)
-- RefreshCards redraws just the card when it changes, keeping the other rows where they are
local refreshes, realRefresh = 0, NS.TrackerFrame.Refresh
NS.TrackerFrame.Refresh = function() refreshes = refreshes + 1 realRefresh() end
external = { title = "Deadmines", right = "25 yd", where = "Boss 3 of 6" }
NS.TrackerFrame.RefreshCards()
check("card redrawn alone", refreshes == 0 and CardRow().card.distance:GetText() == "25 yd"
    and CardRow().card.where:GetText() == "Boss 3 of 6")
-- A card gaining a last line grows for it, which moves the rows under it: the whole tracker is redrawn
local shortH = CardRow().h
external = { title = "Deadmines", right = "25 yd", where = "Boss 3 of 6", later = "Then: Mr. Smite" }
NS.TrackerFrame.RefreshCards()
check("card grows for its last line", refreshes == 1 and CardRow().h > shortH, shortH .. " " .. CardRow().h)
refreshes = 0
-- An open heading under a card stands off from it and near its own cards: as tall as a closed one between headings,
-- with the closed one under a card taller
do
    local heights = {}
    local function Read()
        for _, f in ipairs(CREATED_FRAMES) do
            if rawget(f, "row") and f.shown and f.row.kind == "header" then
                heights[(f.row.collapsed and "closed" or "open") .. (f.row.below and " below" or "")] = f.h
            end
        end
    end
    local collapsed = NS.db.collapsed
    Read()
    NS.db.collapsed = { Westfall = true }
    realRefresh()
    Read()
    NS.db.collapsed = { Westfall = true, ["Elwynn Forest"] = true }
    realRefresh()
    Read()
    NS.db.collapsed = collapsed
    realRefresh()
    check("heading spacing", heights["open below"] == heights.closed and heights.open < heights.closed
        and heights["closed below"] > heights.closed, heights.closed)
end
-- ...and the whole tracker when the card goes
external = nil
NS.TrackerFrame.RefreshCards()
check("card going refreshes all", refreshes == 1)
NS.TrackerFrame.Refresh = realRefresh
check("external card gone", CardRow() == nil)

-- Tracked achievements: a heading above the quests, each achievement a card with its icon, how many criteria are
-- done, and lines for the unfinished ones only (a counted one with its count and bar, the game's own text for it)
ACHIEVEMENTS = {
    [46] = { name = "Universal Explorer", icon = "explorer", criteria = {
        { text = "Elwynn Forest", completed = true },
        { text = "Westfall" },
        { text = "Duskwood" },
        { text = "Hidden One", flags = 2 },
    } },
    [2556] = { name = "Pest Control", icon = "pests", criteria = {
        { text = "Rat", flags = 1, have = 3, need = 10, count = "3/10" },
    } },
    [1176] = { name = "Got My Mind On My Money", icon = "gold", flags = 0x80, description = "Loot 100 gold.",
        criteria = { { text = "", have = 4210, need = 1000000, count = "42g" } } },
    [7] = { name = "Earned One", icon = "done", completed = true },
}
TRACKED = { 46, 2556, 1176 }
NS.Achievements.Read()
local ACH = NS.Achievements.section
local rows2 = T.Rows(st, Opts({ sections = { ACH } }))
check("achievements first", rows2[1].kind == "header" and rows2[1].text == "Achievements" and rows2[1].count == 3
    and rows2[2].kind == "entry" and rows2[2].entry.id == 46, Kinds(rows2))
-- Universal Explorer: 1 of 3 shown criteria done, its two unfinished zones listed, the hidden one left out
check("explorer lines", rows2[2].progress == "1/3" and rows2[3].text == "Westfall" and rows2[4].text == "Duskwood"
    and rows2[5].kind == "entry", tostring(rows2[2].progress))
-- a counted criterion carries its count and bar; a progress bar achievement its description and the game's amount
check("counted criterion", rows2[6].need == 10 and rows2[6].have == 3 and rows2[6].count == "3/10")
check("bar achievement", rows2[8].text == "Loot 100 gold." and rows2[8].count == "42g" and rows2[7].progress == nil)
-- A collapsed heading keeps just the heading and its count
local folded = T.Rows(st, Opts({ sections = { ACH }, collapsed = { Achievements = true } }))
check("achievements collapsed", folded[1].count == 3 and folded[2].kind == "header" and folded[2].text ~= "Achievements")
-- Past the line limit the rest are summed up in one line
for i = 1, 8 do
    ACHIEVEMENTS[46].criteria[#ACHIEVEMENTS[46].criteria + 1] = { text = "Zone " .. i }
end
NS.Achievements.Read()
local long = T.Rows(st, Opts({ sections = { ACH } }))
check("more line", long[3 + T.MAX_LINES].text == "+5 More", long[3 + T.MAX_LINES].text)
-- An earned achievement still tracked says so
TRACKED = { 7 }
NS.Achievements.Read()
local earned = T.Rows(st, Opts({ sections = { ACH } }))
check("earned line", earned[3].text == "Earned" and earned[3].turnIn and earned[2].completed)

-- In the window: the achievement card draws its icon, and with no quests at all the tracker still shows for it
TRACKED = { 2556 }
local savedOrder = st.order
st.order = {}
NS.Achievements.Read()
NS.TrackerFrame.RefreshPending()
local achRow, pestLine
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "row") and f.shown and f.row.entry and f.row.entry.id == 2556 then
        if f.row.kind == "entry" then achRow = f else pestLine = f end
    end
end
check("achievement drawn", tf.shown and achRow ~= nil and achRow.entryIcon.shown and not achRow.badge.shown
    and not achRow.tint.shown)
check("achievement line", pestLine ~= nil and pestLine.right:GetText() == "3/10" and pestLine.progress.shown)
-- Right-click opens its menu, and Stop Tracking takes it off the tracker
achRow.scripts.OnClick(achRow, "RightButton")
local achMenu = {}
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "action") and f.shown then achMenu[f.text:GetText()] = f end
end
check("achievement menu", achMenu["Open Achievement"] and achMenu["Link in Chat"] and achMenu["Stop Tracking"] ~= nil)
achMenu["Stop Tracking"].scripts.OnClick(achMenu["Stop Tracking"])
NS.TrackerFrame.RefreshPending()
-- Several events in one frame redraw the tracker once, on the next frame
do
    local TF, draws = NS.TrackerFrame, 0
    local realRefresh = TF.Refresh
    TF.Refresh = function() draws = draws + 1 return realRefresh() end
    NS.Fire("QGPS_STATE_CHANGED")
    NS.Fire("QGPS_ROUTE_CHANGED")
    NS.Fire("QGPS_STATE_CHANGED")
    local before = draws
    TF.RefreshPending()
    TF.RefreshPending()
    TF.Refresh = realRefresh
    check("one redraw per frame", before == 0 and draws == 1, before, draws)
end
check("untracked", #NS.Achievements.list == 0 and not tf.shown)
-- The setting turns the section off
TRACKED = { 2556 }
NS.Achievements.Read()
NS.db.tracker.achievements = false
NS.TrackerFrame.Refresh()
check("achievements off", not tf.shown)
NS.db.tracker.achievements = true
TRACKED = {}
NS.Achievements.Read()

-- A module's section (AddSection) draws below the achievements, and a click on its entry runs its own click with
-- whether Shift was held; a section with no entries isn't shown
local clicked
local taskEntry = { name = "Bloodlust", icon = "icon", progress = "3/10", lines = { { text = "Kill 10 rare elites." } },
    click = function(e, shift) clicked = e.name .. tostring(shift) end }
local moduleSection = { title = "Perk Tasks", entries = { taskEntry } }
NS.TrackerFrame.AddSection(function() return moduleSection end)
NS.TrackerFrame.Refresh()
local taskRow
for _, f in ipairs(CREATED_FRAMES) do
    if rawget(f, "row") and f.shown and f.row.kind == "entry" and f.row.entry == taskEntry then taskRow = f end
end
check("module section", tf.shown and taskRow ~= nil and taskRow.right:GetText() == "3/10")
taskRow.scripts.OnClick(taskRow, "LeftButton")
check("module click", clicked == "Bloodlustfalse", tostring(clicked))
moduleSection.entries = {}
NS.TrackerFrame.Refresh()
check("empty section hidden", not tf.shown)
st.order = savedOrder
NS.TrackerFrame.Refresh()
