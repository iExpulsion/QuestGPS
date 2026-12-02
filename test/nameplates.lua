-- Nameplate icons: WorldFrame children with a health bar and a name are taken on as nameplates, a creature a quest
-- still needs gets a kill icon (and its count, on the target only when set), others none, and watching the
-- WorldFrame makes no garbage while nothing changes

NS.Fire("ADDON_LOADED", "QuestGPS")
local NP, S = NS.Nameplates, NS.STATUS
local st = NS.Player.state
st.level = 3
st.log = { [7] = S.INCOMPLETE }
st.objectives = { [7] = { { text = "Kobold Vermin slain: 3/8", type = "monster", done = false } } }
local hasTarget = false
function UnitExists() return hasTarget end

-- A nameplate as the client makes it: an unnamed frame with a health bar child and its regions, the name text
-- among them
local function Typed(kind, text)
    local r = CreateFrame()
    r.GetObjectType = function() return kind end
    r.GetText = function() return text end
    return r
end
local function Plate(name)
    local p = CreateFrame()
    p.GetName = function() return nil end
    p.bar = Typed("StatusBar")
    p.level = Typed("FontString", "52")
    p.level:Show()
    p.GetChildren = function() return p.bar end
    p.GetRegions = function() return Typed("Texture"), Typed("FontString", name), p.level end
    p.GetAlpha = function() return 1 end
    p:Show()
    return p
end
local kobold, wolf = Plate("Kobold Vermin"), Plate("Young Wolf")
local named = CreateFrame()
named.GetName = function() return "ChatFrame1" end
local children = { named, kobold, wolf }
WorldFrame = CreateFrame()
WorldFrame.GetNumChildren = function() return #children end
WorldFrame.GetChildren = function() return unpack(children) end

NP.Watch(nil, 1)
-- The kobold's plate gets the kill icon; the wolf's and the named frame get nothing
check("kill icon", kobold.qgpsMark and kobold.qgpsMark.shown == true)
-- By default it sits to the right, past Blizzard's level badge; with a skull in its place, past the bar
local placed
kobold.qgpsMark.SetPoint = function(_, ...) placed = { ... } end
NP.Refresh()
check("right of level", placed[1] == "LEFT" and placed[2] == kobold.level and placed[3] == "RIGHT"
    and placed[4] == 7, placed[4])
kobold.level:Hide()
NP.Refresh()
check("right of bar without level", placed[2] == kobold.bar)
kobold.level:Show()
-- Below, Right puts it under the bar's right end, clear of the border; Above puts it over the bar
NS.db.nameplates.anchor = "belowRight"
NP.Refresh()
check("below right", placed[1] == "TOPRIGHT" and placed[2] == kobold.bar and placed[3] == "BOTTOMRIGHT"
    and placed[5] == -7, placed[5])
NS.db.nameplates.anchor = "above"
NP.Refresh()
check("above", placed[1] == "BOTTOM" and placed[3] == "TOP")
NS.db.nameplates.anchor = "right"
-- With ElvUI's own health bar on the plate, the icon goes beside that one, with no border to clear
local elvBar = CreateFrame()
rawset(kobold, "UnitFrame", { Health = elvBar })
NP.Refresh()
check("elvui bar", placed[2] == elvBar and placed[4] == 4)
rawset(kobold, "UnitFrame", nil)
-- DragonUI hides the level text by making it see-through and 0.001 wide (it stays shown): the icon goes past the bar
kobold.bar.GetMinMaxValues = function() return 0, 3000 end
kobold.level.GetAlpha = function() return 0 end
kobold.level.GetWidth = function() return 0.001 end
NP.Refresh()
check("right of bar past hidden level", placed[2] == kobold.bar and placed[4] == 7)
-- ...and draws its own health bar a frame down, mirroring the plate bar's range: the icon goes beside that one,
-- not beside its cast bar or a hidden bar
local function Bar(max, shown)
    local b = Typed("StatusBar")
    b.GetMinMaxValues = function() return 0, max end
    if shown then b:Show() end
    return b
end
local cast, hiddenHp, dragonHp = Bar(1.5, true), Bar(3000, false), Bar(3000, true)
local root = Typed("Frame")
root.GetChildren = function() return cast, hiddenHp, dragonHp end
kobold.GetChildren = function() return kobold.bar, root end
NP.Refresh()
check("mirroring bar", placed[2] == dragonHp and placed[4] == 4)
-- It's on that bar itself, so it fades and scales with it
check("icon on the drawn bar", kobold.qgpsMark:GetParent() == dragonHp)
-- The plate shown for another creature: DragonUI's bar still has the last one's range, and the icon stays beside it
kobold.bar.GetMinMaxValues = function() return 0, 5000 end
NP.Update(kobold)
check("kept while the range catches up", placed[2] == dragonHp)
-- With DragonUI's bar hidden (a name alone), it's back on the plate at Blizzard's bar
dragonHp:Hide()
NP.Watch(nil, 0.3)
check("hidden bar left", placed[2] == kobold.bar and kobold.qgpsMark:GetParent() == kobold)
dragonHp:Show()
NP.Watch(nil, 0.3)
check("back on the bar once drawn", placed[2] == dragonHp)
-- A plate shown for the first time, before its bar has the creature's range: placed again on the next frame
kobold.qgpsMirror = nil
kobold.scripts.OnShow(kobold)
local early = placed[2] == kobold.bar
dragonHp.GetMinMaxValues = function() return 0, 5000 end
NP.Watch(nil, 0.001)
check("first showing catches up", early and placed[2] == dragonHp)
kobold.qgpsMirror = nil
kobold.GetChildren = function() return kobold.bar end
kobold.bar.GetMinMaxValues, kobold.level.GetAlpha, kobold.level.GetWidth = nil, nil, nil
check("no icon for others", wolf.qgpsMark == false and rawget(named, "qgpsName") == nil)
-- The count shows when turned on; with Only on Your Target, only once there's a target
NS.db.nameplates.text = true
NP.Refresh()
check("count shown", kobold.qgpsMark.text:GetText() == "3/8", kobold.qgpsMark.text:GetText())
NS.db.nameplates.textTargetOnly = true
NP.Refresh()
check("count waits for target", kobold.qgpsMark.text:GetText() == "")
hasTarget = true
NP.Refresh()
check("count on target", kobold.qgpsMark.text:GetText() == "3/8")
-- Once the kobolds are done the icon goes
st.objectives[7][1] = { text = "Kobold Vermin slain: 8/8", type = "monster", done = true }
NS.Fire("QGPS_STATE_CHANGED")
check("done hides", not kobold.qgpsMark.shown)
-- Turned off, no icons
st.objectives[7][1] = { text = "Kobold Vermin slain: 3/8", type = "monster", done = false }
NS.Fire("QGPS_STATE_CHANGED")
NS.db.nameplates.enabled = false
NP.Refresh()
check("off hides", not kobold.qgpsMark.shown)
NS.db.nameplates.enabled, NS.db.nameplates.textTargetOnly = true, false

-- Watching with nothing new makes no garbage
for _ = 1, 50 do NP.Watch(nil, 0.3) end
collectgarbage("stop")
local before = collectgarbage("count")
for _ = 1, 2000 do NP.Watch(nil, 0.3) end
local made = collectgarbage("count") - before
collectgarbage("restart")
check("watch makes none", made < 1, ("%.2f KB"):format(made))
-- ...nor with counts shown on the target only, which refreshes every plate four times a second (the placement spy
-- set above is a test's own garbage: put back the mock's)
kobold.qgpsMark.SetPoint = nil
NS.db.nameplates.textTargetOnly = true
for _ = 1, 50 do NP.Watch(nil, 0.3) end
collectgarbage("stop")
before = collectgarbage("count")
for _ = 1, 2000 do NP.Watch(nil, 0.3) end
made = collectgarbage("count") - before
collectgarbage("restart")
NS.db.nameplates.textTargetOnly = false
check("target-only watch makes none", made < 1, ("%.2f KB"):format(made))

-- Zapped Giants (7003): the residue drops from a zapped giant once Zorbin's Ultra-Shrinker (18904) is used on a Shore
-- Strider. The strider's plate shows the Shrinker's icon, what to use on it; the zapped one's the loot bag.
do
    local saved = GetItemIcon
    function GetItemIcon(id) return id == 18904 and "shrinker icon" or nil end
    ITEM_COUNTS[18904] = 1
    st.level = 48
    st.log = { [7003] = S.INCOMPLETE }
    st.objectives = { [7003] = { { text = "Miniaturization Residue: 3/15", type = "item", done = false } } }
    local strider, zapped = Plate("Shore Strider"), Plate("Zapped Shore Strider")
    children[#children + 1] = strider
    children[#children + 1] = zapped
    NS.Fire("QGPS_STATE_CHANGED")
    NP.Watch(nil, 1)
    local function Icon(p)
        local tex
        p.qgpsMark.icon.SetTexture = function(_, t) tex = t end
        NP.Update(p)
        p.qgpsMark.icon.SetTexture = nil
        return tex
    end
    check("use item on its target", strider.qgpsMark and Icon(strider) == "shrinker icon",
        strider.qgpsMark and Icon(strider))
    check("loot from the zapped one", zapped.qgpsMark and Icon(zapped) == NP.ICON[NS.Objectives.KIND.LOOT])
    -- Icon Style draws the kill and loot icons with a loaded UI's art, an item to use keeping its own; without that UI
    -- the game's are back, and its style isn't offered
    local LOOT = NS.Objectives.KIND.LOOT
    local page
    for _, p in ipairs(NS.Options.PAGES) do page = p.key == "nameplates" and p or page end
    local row
    for _, r in ipairs(page.settings) do row = r.label == "Icon Style" and r or row end
    check("no other style without its UI", #NP.StyleChoices() == 1 and not row.enabledIf())
    LOADED_ADDONS.DragonUI = true
    check("style offered", #row.choices() == 2 and row.choices()[2].value == "dragonui" and row.enabledIf())
    row.set("dragonui")
    check("loot in that style", Icon(zapped) == NP.STYLES[1].icons[LOOT][1] and row.get() == "dragonui", Icon(zapped))
    check("item keeps its icon", Icon(strider) == "shrinker icon")
    LOADED_ADDONS.DragonUI = nil
    check("back to the game's without it", Icon(zapped) == NP.ICON[LOOT] and row.get() == "game", Icon(zapped))
    -- ElvUI's is offered with ElvUI alone, its "!" drawn narrow rather than stretched
    LOADED_ADDONS.ElvUI = true
    row.set("elvui")
    check("elvui style", #row.choices() == 2 and row.get() == "elvui" and Icon(zapped):find("bagQuestIcon", 1, true) ~= nil
        and zapped.qgpsMark.icon.w_ < zapped.qgpsMark.icon.h_, zapped.qgpsMark.icon.w_)
    LOADED_ADDONS.ElvUI = nil
    NS.db.nameplates.style = "game"
    GetItemIcon, ITEM_COUNTS[18904] = saved, nil
end
-- An item used on any of several creatures names them all: the Aspect of Neptulon makes a Discordant Surge (13279)
-- from four kinds of plagued creature, where only the last one read was kept
local surge = NS.Data.npcs[13279][NS.NPC.USED_ON]
check("used on every creature", surge and #surge == 4 and surge[1] == "Blighted Horror"
    and surge[4] == "Plague Ravager", surge and table.concat(surge, ", "))
