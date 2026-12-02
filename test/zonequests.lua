-- Zone quests: quests are filed under their zones (their quest log zone, a dungeon's entrance zone, or where
-- their givers stand), grouped by where the character stands with them, and shown in the Zone Quests window

NS.Fire("ADDON_LOADED", "QuestGPS")
local ZQ, ZF, S = NS.ZoneQuests, NS.ZoneQuestsFrame, NS.STATUS
function GetQuestGreenRange() return 5 end
function GetQuestDifficultyColor() return { r = 1, g = 1, b = 0 } end
WorldMapFrame = CreateFrame()
GameTooltip = CreateFrame()
GameTooltip.IsOwned = function() return false end
local ELWYNN, THUNDER_BLUFF, TIRISFAL, WESTFALL = 12, 1638, 85, 40

-- The data files quests by zone: Elwynn's own, A Future Task in Thunder Bluff, and Compendium of the Fallen, a
-- Scarlet Monastery quest, in Tirisfal where the dungeon's entrance is
local function Has(zone, id)
    for _, q in ipairs(ZQ.Index()[zone] or {}) do
        if q == id then return true end
    end
    return false
end
check("elwynn quest", Has(ELWYNN, 783) and Has(ELWYNN, 7))
check("city quest", Has(THUNDER_BLUFF, 2968))
check("dungeon quest at its entrance", Has(TIRISFAL, 1049))
check("not elsewhere", not Has(WESTFALL, 783))

-- A level 1 human: A Threat Within is available, Kobold Camp Cleanup waits for it (upcoming, after it), higher
-- quests are upcoming at their level, and the Horde's quests aren't listed at all
local st = NS.Player.state
st.level, st.race, st.class = 1, NS.RACE_BIT.Human, NS.CLASS_BIT.WARRIOR
st.rewarded, st.log, st.objectives, st.entries = {}, {}, {}, {}
local function In(groups, key, id)
    for _, q in ipairs(groups[key]) do
        if q == id then return true end
    end
    return false
end
local g = ZQ.ForZone(st, ELWYNN)
check("available", In(g, "available", 783))
check("after an earlier quest", In(g, "upcoming", 7) and ZQ.Note(st, 7, "upcoming") == "After A Threat Within",
    ZQ.Note(st, 7, "upcoming"))
local leveled
for _, id in ipairs(g.upcoming) do
    leveled = leveled or (ZQ.Note(st, id, "upcoming"):find("^Level %d+") and id)
end
check("upcoming at a level", leveled ~= nil)
-- With A Threat Within out of reach (here: as if locked out), Kobold Camp Cleanup can't open: unavailable, and why
local realCanTake = NS.Availability.CanTake
NS.Availability.CanTake = function(state, id)
    if id == 783 then return false, NS.Availability.REASON.EXCLUSIVE end
    return realCanTake(state, id)
end
local blocked = ZQ.ForZone(st, ELWYNN)
check("earlier quest out of reach", In(blocked, "unavailable", 7)
    and ZQ.Note(st, 7, "unavailable") == "Needs an earlier quest first", ZQ.Note(st, 7, "unavailable"))
NS.Availability.CanTake = realCanTake
local horde = false
for _, list in pairs(g) do
    for _, id in ipairs(list) do
        horde = horde or NS.Data.quests[id][NS.Q.RACES] == 690
    end
end
check("other faction left out", not horde)
-- Taken it's in progress; turned in it's completed and Kobold Camp Cleanup opens
st.log[783] = S.INCOMPLETE
check("in progress", In(ZQ.ForZone(st, ELWYNN), "progress", 783))
st.log[783], st.rewarded[783] = nil, true
g = ZQ.ForZone(st, ELWYNN)
check("completed", In(g, "completed", 783) and In(g, "available", 7))
-- Each group is in level order
local ordered = true
for _, list in pairs(g) do
    for i = 2, #list do
        ordered = ordered and (NS.Data.quests[list[i - 1]][2] or 0) <= (NS.Data.quests[list[i]][2] or 0)
    end
end
check("by level", ordered)
-- The Eastern Kingdoms' zones with quests include Elwynn, by name
local names = {}
for _, z in ipairs(ZQ.Zones(0)) do names[z.name] = z.zone end
check("zone list", names["Elwynn Forest"] == ELWYNN and names["Thunder Bluff"] == nil)
-- Quel'Thalas is listed with the Eastern Kingdoms and the Draenei isles with Kalimdor, as the world map shows them,
-- not with Outland, whose map they're on
local kalimdor, outland = {}, {}
for _, z in ipairs(ZQ.Zones(1)) do kalimdor[z.name] = true end
for _, z in ipairs(ZQ.Zones(530)) do outland[z.name] = true end
check("zones by shown continent", names["Eversong Woods"] and names["Silvermoon City"] and kalimdor["Azuremyst Isle"]
    and kalimdor["The Exodar"] and outland["Hellfire Peninsula"] and not outland["Azuremyst Isle"]
    and not outland["Eversong Woods"])

-- The window opens on the player's zone, Available first, one row per quest; another group shows its own
local elwynn = NS.Spawns.MapArea(31)
local zx, zy = NS.Spawns.ToZone(elwynn, -8933, -136)
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
ZF.Open()
local f = ZF.frame
check("opens on your zone", f:IsShown() and f.zonePicker.label:GetText() == "Elwynn Forest",
    f.zonePicker.label:GetText())
local t, rail = ZF.table, ZF.rail
check("rows", #t.items == #g.available and t.items[1].name == NS.Data.quests[g.available[1]][1],
    #t.items .. " of " .. #g.available)
-- The rail lists All first, then each group with its count; the status line counts the zone's quests
local function RailEntry(key)
    for _, entry in ipairs(rail.items) do
        if entry.key == key then return entry end
    end
end
local total = 0
for _, list in pairs(g) do total = total + #list end
check("rail counts", rail.items[1].key == "all" and RailEntry("all").count == total
    and RailEntry("available").count == #g.available, RailEntry("all").count)
-- The progress line counts done out of what can be finished (not Unavailable or Repeatable), fills the bar to it,
-- and lists what's left by group
local finishable = #g.completed + #g.progress + #g.available + #g.upcoming
check("progress line", f.status:GetText() == ("%d of %d Done"):format(#g.completed, finishable)
    and math.abs(f.progress:GetValue() - #g.completed / finishable) < 1e-9
    and f.left:GetText():find(("%d Available"):format(#g.available), 1, true) ~= nil,
    f.status:GetText() .. " / " .. tostring(f.left:GetText()))
-- A zone with nothing to finish says so level with the button, with no bar and no line under it
local placed = {}
f.status.SetPoint = function(_, point, to, toPoint) placed[1], placed[2], placed[3] = point, to, toPoint end
ZF.ShowProgress({ completed = {}, progress = {}, available = {}, upcoming = {} })
check("nothing to finish", f.status:GetText() == "Nothing to Finish Here" and not f.progress:IsShown()
    and f.left:GetText() == "" and placed[1] == "LEFT" and placed[2] == f.route and placed[3] == "RIGHT",
    tostring(placed[1]))
-- With a line under it, the status sits above the button's middle
ZF.ShowProgress(g)
check("status above the middle", placed[1] == "BOTTOMLEFT" and placed[3] == "RIGHT", tostring(placed[1]))
f.status.SetPoint = nil
local function Pick(key) rail.onClick(RailEntry(key)) end
-- Available quests have no status column; Unavailable shows why
local function NoteShown()
    for _, col in ipairs(t.columns) do
        if col.key == "note" then return not col.hidden end
    end
end
check("no status column", not NoteShown())
Pick("unavailable")
check("why column", NoteShown() and t.items[1].note ~= "")
-- A quest's type shows as the quest log tags it, with how often it repeats after it: The Battle of Alterac is a PvP
-- quest, Hungry, Hungry Hatchling a plain daily, Wanted: Shattered Hand Centurions a dungeon daily
check("pvp type", ZQ.TypeText(7141) == "PvP", ZQ.TypeText(7141))
check("plain daily", ZQ.TypeText(13889) == "Daily", ZQ.TypeText(13889))
check("dungeon daily", ZQ.TypeText(11364) == "Dungeon, Daily", ZQ.TypeText(11364))
-- Proving Grounds has no type or PvP flag in the data, but is filed under Alterac Valley: PvP all the same
check("battleground quest", ZQ.TypeText(7161) == "PvP", ZQ.TypeText(7161))
check("type column", t.items[1].type ~= nil)
-- All lists every group under its heading
Pick("all")
local headers, rows = 0, 0
for _, item in ipairs(t.items) do
    if item.header then headers = headers + 1 else rows = rows + 1 end
end
check("all group", headers >= 3 and rows == total and t.items[1].header == "Available", t.items[1].header)
-- Searching narrows every group to matching titles, after a pause in typing
local now = 100
GetTime = function() return now end
f.search:SetText("kobold")
f.search:GetScript("OnTextChanged")(f.search, true)
now = now + 1
f.waiter:GetScript("OnUpdate")(f.waiter)
local matches = true
for _, item in ipairs(t.items) do
    matches = matches and (item.header ~= nil or item.name:lower():find("kobold", 1, true) ~= nil)
end
check("search", matches and RailEntry("all").count > 0 and RailEntry("all").count < total, RailEntry("all").count)
f.search:SetText("")
ZF.Refresh()
-- Right-clicking an available quest (Kobold Camp Cleanup, A Threat Within done) focuses it, with no menu between;
-- the arrow points at its pickup, though it isn't in the log
Pick("available")
local avail
for _, item in ipairs(t.items) do
    if item.id == 7 then avail = item end
end
-- Right-clicks the table row showing a quest, as the game would
local function RightClick(item)
    for _, row in ipairs(t.rows) do
        if row.item == item then
            row:GetScript("OnClick")(row, "RightButton")
            return row
        end
    end
end
check("right-click row found", RightClick(avail) ~= nil and NS.Tracker.focus == avail.id)
local saved = { GetPlayerMapPosition, GetCurrentMapAreaID, GetCurrentMapZone, GetCurrentMapDungeonLevel }
local nzx, nzy = NS.Spawns.ToZone(NS.Spawns.MapArea(31), -8933, -136)
function GetPlayerMapPosition() return nzx, nzy end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
NS.RouteView.TravelChanged()
local fx, fy, fmap, fkey = NS.Position.Player()
local ft = NS.RouteView.Target(st, fx, fy, fmap, fkey)
check("focus not taken", NS.Tracker.focus == avail.id and ft and ft.title == "Pick Up " .. avail.name,
    ft and ft.title)
GetPlayerMapPosition, GetCurrentMapAreaID, GetCurrentMapZone, GetCurrentMapDungeonLevel = unpack(saved)
-- Right-clicking it again stops focusing it
RightClick(avail)
check("right-click unfocuses", NS.Tracker.focus == nil)
-- A quest skipped from the arrow is listed under Skipped; clicking it plans it again
NS.Router.SkipQuest(7)
Pick("available")
local stillAvailable = false
for _, item in ipairs(t.items) do stillAvailable = stillAvailable or item.id == 7 end
-- It leaves Available, and the line under the bar says it was skipped
check("skipped leaves available", not stillAvailable and f.left:GetText():find("Skipped", 1, true) ~= nil,
    f.left:GetText())
-- Skipped quests don't count toward the zone's progress: with the rest done, it's all done
ZF.ShowProgress({ completed = { 1, 2 }, progress = {}, available = {}, upcoming = {}, skipped = { 3 } })
check("skipped not counted", f.status:GetText() == "2 of 2 Done" and f.left:GetText() == "All Done  ·  1 Skipped",
    f.status:GetText() .. " / " .. f.left:GetText())
Pick("skipped")
local skippedRow, followUp
for _, item in ipairs(t.items) do
    if item.id == 7 then skippedRow = item else followUp = followUp or item end
end
check("skipped listed", skippedRow and skippedRow.note == "Skipped" and followUp
    and followUp.note == "After Kobold Camp Cleanup", skippedRow and skippedRow.note)
for _, row in ipairs(t.rows) do
    if row.item == skippedRow then row:GetScript("OnClick")(row, "LeftButton") end
end
check("click plans it again", not NS.Router.QuestSkipped(7) and RailEntry("skipped").count == 0)
-- A completed quest can't be led to, so right-clicking it focuses nothing
Pick("completed")
RightClick(t.items[1])
check("completed not focused", NS.Tracker.focus == nil)
-- An Upcoming quest is focused by the first quest of its chain the arrow can lead to: Kobold Camp Cleanup by A Threat
-- Within, then itself once that's turned in; turned in itself, focus ends. One opening at a higher level is focused
-- itself, its giver with the level it opens at said.
local T = NS.Tracker
st.rewarded[783] = nil
ZF.ToggleFocus(7)
check("upcoming focused by its first step", T.focus == 783 and T.goal == 7, tostring(T.focus))
-- Its plan holds the whole chain: A Threat Within's pickup and turn-in, then Kobold Camp Cleanup's pickup after that
-- turn-in, its objectives and its turn-in
NS.RouteView.TravelChanged()
local cx, cy, cmap, ckey = NS.Position.Player()
NS.RouteView.Target(st, cx, cy, cmap, ckey)
local chainPlan = NS.RouteView.FocusedPlan()
local at = {}
for i, s in ipairs(chainPlan and chainPlan.route or {}) do at[s.key] = i end
local pickupAfter = false
for _, s in ipairs(chainPlan and chainPlan.route or {}) do
    if s.key == "p7" then
        for _, k in ipairs(s.after or {}) do pickupAfter = pickupAfter or k == "t783" end
    end
end
check("chain planned whole", at.p783 and at.t783 and at.p7 and at.t7 and at.p783 < at.t783 and at.t783 < at.p7
    and at.p7 < at.t7 and pickupAfter, chainPlan and #chainPlan.route)
st.log[783] = S.INCOMPLETE
NS.Fire("QGPS_STATE_CHANGED")
check("step taken stays focused", T.focus == 783 and T.goal == 7)
st.log[783], st.rewarded[783] = nil, true
NS.Fire("QGPS_STATE_CHANGED")
check("chain moves on", T.focus == 7 and T.goal == nil, tostring(T.focus))
st.rewarded[7] = true
NS.Fire("QGPS_STATE_CHANGED")
check("goal done ends focus", T.focus == nil)
st.rewarded[7] = nil
-- right-clicking a quest focused as the chain's goal stops focusing it
st.rewarded[783] = nil
ZF.ToggleFocus(7)
ZF.ToggleFocus(7)
check("goal unfocused", T.focus == nil and T.goal == nil)
st.rewarded[783] = true
-- (a quest only the level holds back, given by an NPC always standing in Elwynn)
local gated
for _, id in ipairs(g.upcoming) do
    local npc = (NS.Data.quests[id][NS.Q.START_NPCS] or {})[1]
    local spawns = npc and NS.Data.npcs[npc] and NS.Data.npcs[npc][NS.NPC.SPAWNS]
    gated = gated or (ZQ.WaitsOn(st, id) == nil and spawns and spawns[0] and id)
end
ZF.ToggleFocus(gated)
local opensAt = NS.Data.quests[gated][NS.Q.MIN_LEVEL]
local said = select(3, NS.RouteView.ArrowText({ title = "Pick Up", left = 1 }, 100))
check("level gate focused with its level", T.focus == gated and NS.Availability.OpensAtLevel(st, gated) == opensAt
    and said:find("Opens at Level " .. opensAt, 1, true) ~= nil and st.level == 1, said)
NS.RouteView.TravelChanged()
local gx, gy, gmap, gkey = NS.Position.Player()
local gt = NS.RouteView.Target(st, gx, gy, gmap, gkey)
local pickup = false
for _, s in ipairs(NS.RouteView.FocusedPlan() and NS.RouteView.FocusedPlan().route or {}) do
    pickup = pickup or (s.kind == "pickup" and s.qid == gated)
end
check("level gate leads to its giver", gt ~= nil and pickup, gt and gt.title)
ZF.ToggleFocus(gated)
-- With Elwynn routed, the tracker lists the zone's Upcoming quests the route leaves out: not Kobold Camp Cleanup, which
-- the route picks up after A Threat Within, but those opening at a higher level; clicking one focuses it
do
    st.rewarded[783] = nil
    local RT, TF = NS.Router, NS.TrackerFrame
    local moduleSection = { title = "Module", entries = { { name = "Card", lines = {} } } }
    local hooks = #TF.sectionHooks
    TF.AddSection(function() return moduleSection end)
    RT.Start()
    local section
    local sections = TF.Sections()
    for _, s in ipairs(sections) do
        if s.title == "Later in This Zone" then section = s end
    end
    -- Later in This Zone sits last, with the quest headings: a module's section goes above it
    check("later below modules", sections[#sections] == section and sections[#sections - 1] == moduleSection)
    TF.sectionHooks[hooks + 1] = nil
    local listed, leveledShown = {}, false
    for _, e in ipairs(section and section.entries or {}) do
        listed[e.qid] = true
        leveledShown = leveledShown or (e.lines[1].text:find("^Level %d+") ~= nil)
    end
    local routed7 = false
    for _, s in ipairs(RT.route) do routed7 = routed7 or s.qid == 7 end
    check("later in this zone", section ~= nil and routed7 and not listed[7] and not listed[783] and leveledShown,
        section and #section.entries)
    local first = section and section.entries[1]
    if first then first.click(first) end
    check("later entry focuses", first ~= nil and (T.focus == first.qid or T.goal == first.qid), first and first.qid)
    T.SetFocus(nil)
    RT.Stop()
    check("no list without a route", #TF.Sections() == 0 or TF.Sections()[#TF.Sections()].title ~= "Later in This Zone")
    st.rewarded[783] = true
end
-- Sorting by quest name, then back by level; the choice is kept
Pick("available")
t.onSort("name", false)
local byName = true
for i = 2, #t.items do byName = byName and t.items[i - 1].name <= t.items[i].name end
check("sort by name", byName and NS.db.zoneQuests.sortKey == "name")
t.onSort("level", false)
Pick("completed")
check("completed group", #t.items == #g.completed and t.items[1].id == 783 and NS.db.zoneQuests.group == "completed",
    t.items[1] and t.items[1].id)
-- The zone picker lists the continent's zones and switches to the one picked
f.zonePicker:GetScript("OnClick")(f.zonePicker)
local picker = _G.QuestGPSPicker
check("zone picker", picker and picker:IsShown() and #picker.list.items > 10, picker and #picker.list.items)
for _, item in ipairs(picker.list.items) do
    if item.text == "Westfall" then picker.list.onClick(item) end
end
check("picked zone", f.zonePicker.label:GetText() == "Westfall" and not picker:IsShown())
-- A holiday quest's level of -1 shows as "Any", sorted as 0, never as a negative level
st.level = 30
local scaled
for id, q in pairs(NS.Data.quests) do
    if q[2] == -1 and not scaled and q[NS.Q.ZONES] and NS.ZoneQuests.GroupOf(st, id) then scaled = id end
end
local zone = NS.Data.quests[scaled][NS.Q.ZONES][1]
ZF.SetZone(0, zone)
Pick("all")
local allScaled, sawAny = true, false
for _, item in ipairs(t.items) do
    allScaled = allScaled and (item.header ~= nil or item.level >= 0)
    sawAny = sawAny or (item.id == scaled and item.levelText == "Any" and item.level == 0)
end
check("scaled level", allScaled and sawAny)
st.level = 1
-- Route This Zone routes the zone shown, Westfall, from Elwynn where the player stands; clicked again it stops
-- Westfall: AreaTable zone 40, map key 40 (WorldMapArea 39 + 1)
local WESTFALL, WESTFALL_KEY = 40, 40
ZF.SetZone(0, WESTFALL)
f.route:GetScript("OnClick")(f.route, "LeftButton")
local routed = NS.Router.active and NS.Router.zoneKey == WESTFALL_KEY and f.route.label:GetText() == "Stop Route"
f.route:GetScript("OnClick")(f.route, "LeftButton")
check("route this zone", routed and not NS.Router.active and f.route.label:GetText() == "Route This Zone",
    f.route.label:GetText())
-- Teldrassil (zone 141, map key 42) is on Kalimdor, across the sea from Elwynn where the player stands: the route
-- has its stops, led by the boat from Stormwind Harbor to Auberdine (then the one on to Rut'theran Village)
local saved = { GetPlayerMapPosition, GetCurrentMapAreaID, GetCurrentMapZone, GetCurrentMapDungeonLevel }
function GetPlayerMapPosition() return zx, zy end
function GetCurrentMapAreaID() return 31 end
function GetCurrentMapZone() return 12 end
function GetCurrentMapDungeonLevel() return 0 end
WorldMapFrame:Hide()
ZF.SetZone(1, 141)
f.route:GetScript("OnClick")(f.route, "LeftButton")
local px, py, pmap, pkey = NS.Position.Player()
local target = NS.RouteView.Target(st, px, py, pmap, pkey)
check("route another continent", NS.Router.zoneKey == 42 and #NS.Router.route > 1 and target and not target.done
    and target.title == "Take the Boat to Auberdine" and target.place == "Stormwind Harbor",
    #NS.Router.route .. " " .. tostring(target and target.title) .. " " .. tostring(target and target.place))
-- With no ship, portal, warp or flight there, the arrow says to travel to the zone rather than pointing
local crossings = NS.Data.crossings
NS.Data.crossings = {}
NS.Router.Update(true)
target = NS.RouteView.Target(st, px, py, pmap, pkey)
NS.Data.crossings = crossings
GetPlayerMapPosition, GetCurrentMapAreaID, GetCurrentMapZone, GetCurrentMapDungeonLevel = unpack(saved)
check("no way to another continent", target and not target.done and target.here
    and target.title == "Travel to Teldrassil", tostring(target and target.title))
f.route:GetScript("OnClick")(f.route, "LeftButton")
ZF.Toggle()
check("closes", not f:IsShown())

-- In Dalaran the map has floors and gives no position, but the window still opens on Dalaran, in Northrend
local DALARAN = 505
function GetCurrentMapAreaID() return DALARAN end
function GetCurrentMapDungeonLevel() return 1 end
function GetPlayerMapPosition() return 0.5, 0.5 end
function SetMapToCurrentZone() end
WorldMapFrame:Hide()
ZF.Open()
check("opens in dalaran", f.zonePicker.label:GetText() == "Dalaran" and f.continentMenu.label:GetText() == "Northrend",
    f.zonePicker.label:GetText() .. " / " .. tostring(f.continentMenu.label:GetText()))

-- Dalaran's floors have bounds of their own, so a position is read on each: the middle of the city's floor and the
-- middle of the Underbelly's are both in Dalaran, on Northrend, but not the same spot
local px1, py1, pmap, pkey = NS.Position.Player()
check("position in dalaran", px1 and pmap == 571 and pkey == DALARAN and math.abs(px1 - 5790) < 20
    and math.abs(py1 - 637) < 20, tostring(px1) .. ", " .. tostring(py1))
function GetCurrentMapDungeonLevel() return 2 end
local px2, py2 = NS.Position.Player()
check("underbelly position", px2 and (px2 ~= px1 or py2 ~= py1) and math.abs(px2 - 5787) < 20, px2)
-- Each floor gets its own map record; the map itself has the city floor's bounds
local city, under, plain = NS.Spawns.MapArea(DALARAN, 1), NS.Spawns.MapArea(DALARAN, 2), NS.Spawns.MapArea(DALARAN)
check("floor records", city ~= under and city[4] == plain[4] and under[4] ~= plain[4]
    and NS.Spawns.Placeable(DALARAN, 2) and not NS.Spawns.Placeable(31, 1))

-- WANTED: Murkdeep! (4740), in Darkshore on Kalimdor, focused from Dalaran: its stops are planned, and the arrow
-- leads to the portal to Stormwind (then the boat to Auberdine)
function GetCurrentMapDungeonLevel() return 1 end
st.level = 80
NS.Tracker.SetFocus(4740)
local dx, dy, dmap, dkey = NS.Position.Player()
local far = NS.RouteView.Target(st, dx, dy, dmap, dkey)
local focusPlan = NS.RouteView.FocusedPlan()
check("focus another continent", far and far.title == "Take the Portal to Stormwind" and focusPlan
    and #focusPlan.route > 0, far and far.title)
NS.Tracker.SetFocus(nil)
st.level = 1

-- Learn to Ride in Tirisfal Glades starts only from the Riding Training Pamphlet, which AzerothCore mails once: a
-- level 80 Undead without it can't start the quest (Unavailable, saying why), and with it in the bags can
;(function()
    local saved = { st.level, st.race, st.class, st.rewarded, st.log }
    st.level, st.race, st.class, st.rewarded, st.log = 80, NS.RACE_BIT.Scourge, NS.CLASS_BIT.WARRIOR, {}, {}
    local without = ZQ.GroupOf(st, 14089)
    local note = ZQ.Note(st, 14089, "unavailable")
    ITEM_COUNTS[46881] = 1
    local with = ZQ.GroupOf(st, 14089)
    ITEM_COUNTS[46881] = nil
    check("pamphlet by mail only", without == "unavailable"
        and note == "Starts from an item that only comes by mail, and you have none", tostring(without) .. " " .. note)
    check("pamphlet in the bags", with == "available", with)
    -- Focused, an Unavailable quest stays locked: there's no way to do it
    NS.Tracker.SetFocus(14089)
    local focused = ZQ.GroupOf(st, 14089)
    NS.Tracker.SetFocus(nil)
    check("focus keeps the mail lock", focused == "unavailable", focused)

    -- A Letter Undelivered starts from A Letter to Yvette, at most 4% from any dropper: a zone route doesn't spend
    -- time farming it, while the quest focused goes to loot it from the nearest, as do the tracker's points
    local tirisfal
    for id, a in pairs(NS.Data.maps) do tirisfal = a[2] == TIRISFAL and id + 1 or tirisfal end
    local area = NS.Spawns.MapArea(tirisfal)
    local function Letter(only)
        local letter
        NS.MapPins.Invalidate()
        for _, s in ipairs(NS.Router.Build(st, area, tirisfal, 2000, 0, NS.Router.defaults, only)) do
            letter = s.qid == 361 and s.kind == "pickup" and s or letter
        end
        return letter
    end
    local zoneLetter = Letter(nil)
    NS.Tracker.SetFocus(361)
    local focusLetter = Letter(361)
    NS.Tracker.SetFocus(nil)
    NS.Tracker.InvalidatePoints()
    check("zone route skips a rare start drop", zoneLetter == nil, zoneLetter and zoneLetter.label)
    -- (the note says the drop's chance, from droppers with several spawns)
    check("focus routes a rare start drop", focusLetter ~= nil
        and focusLetter.note == "3% chance  ·  Use it to start A Letter Undelivered", focusLetter and focusLetter.note)
    check("tracker points at rare start droppers", #NS.Tracker.Points(st, 361, 0) > 0)
    st.level, st.race, st.class, st.rewarded, st.log = unpack(saved)
    NS.MapPins.Invalidate()
end)()
