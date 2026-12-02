local _, NS = ...

-- Quest objective icons over the nameplates of creatures a quest in the log still needs: crossed swords for a
-- kill, a bag for loot, and the objective's count beside it when that's on. 3.3.5 nameplates have no unit token:
-- they're unnamed children of WorldFrame with a health bar, known by the name on them.

local OK = NS.Objectives.KIND
local NONE = {}

local NP = {}
NS.Nameplates = NP

NP.defaults = { enabled = true, text = false, textTargetOnly = false, anchor = "right", x = 0, y = 0, scale = 1,
    style = "game" }
-- Where the icon sits on the plate: its point, the plate's point, and a nudge so it clears the bar's edge
NP.ANCHORS = {
    right = { "LEFT", "RIGHT", 4, 0 },
    belowRight = { "TOPRIGHT", "BOTTOMRIGHT", 0, -4 },
    above = { "BOTTOM", "TOP", 0, 4 },
}
NP.ICON = {
    [OK.KILL] = "Interface\\Icons\\Ability_DualWield",
    [OK.LOOT] = "Interface\\Icons\\INV_Misc_Bag_10",
}
local ICON_SIZE = 18

-- Other looks for those two icons: the art of a UI the player has loaded, drawn from that addon's own files (none ship
-- here). Each icon is { texture, left, right, top, bottom, width for its height (1 when not given) }; `size` makes up
-- for cut-out art looking smaller than the game's square icons. ElvUI's are its retail look, a skull for a kill and a
-- yellow "!" for the rest; its 3.3.5 version has both files but no quest icons on nameplates.
local DRAGON = "Interface\\AddOns\\DragonUI\\Textures\\Nameplates\\Quests\\"
local ELVUI = "Interface\\AddOns\\ElvUI\\Media\\Textures\\"
NP.STYLES = {
    { value = "dragonui", text = "DragonUI", addon = "DragonUI", size = 1.2, icons = {
        [OK.KILL] = { DRAGON .. "Kill\\kill_sword", 1, 0, 0, 1 },
        [OK.LOOT] = { DRAGON .. "Loot\\loot_bag", 0.086, 1, 0.055, 0.969 },
    } },
    { value = "elvui", text = "ElvUI", addon = "ElvUI", size = 1.1, icons = {
        [OK.KILL] = { ELVUI .. "SkullIcon", 0.03, 0.98, 0.03, 0.98 },
        [OK.LOOT] = { ELVUI .. "bagQuestIcon", 0, 0.453, 0.047, 1, 0.475 },
    } },
}

-- The style set, while its addon is loaded, or nil for the game's icons
function NP.Style()
    local chosen
    for _, style in ipairs(NP.STYLES) do
        if style.value == NS.db.nameplates.style and IsAddOnLoaded(style.addon) then
            chosen = style
        end
    end
    return chosen
end

-- The styles to choose from: the game's, and those of the UIs loaded
function NP.StyleChoices()
    local list = { { value = "game", text = "Game Icons" } }
    for _, style in ipairs(NP.STYLES) do
        if IsAddOnLoaded(style.addon) then
            list[#list + 1] = { value = style.value, text = style.text }
        end
    end
    return list
end

local function Settings()
    return NS.db.nameplates
end

-- Creature name -> the first unfinished kill or loot objective that needs it: { kind, count, icon }. A creature the
-- objective needs an item used on first (Zorbin's Ultra-Shrinker on a Shore Strider, for the residue the zapped
-- giant drops) shows that item's icon, so the plate says what to use on it; icon is nil for the kind's own.
local needs
local function Put(sources, kind, count, icon)
    for _, s in ipairs(sources) do
        local rec = s[1] == "n" and NS.Data.npcs[s[2]]
        if rec and not needs[rec[1]] then
            needs[rec[1]] = { kind = kind, count = count, icon = icon }
        end
    end
end

function NP.Build(state)
    needs = {}
    for qid, status in pairs(state.log) do
        local targets = NS.Data.quests[qid] and status == NS.STATUS.INCOMPLETE and NS.Objectives.Targets(qid) or {}
        for i, t in ipairs(targets) do
            local step = NP.ICON[t.kind] and NS.Objectives.Step(state, qid, i)
            local wanted = step and not step.done
            if wanted then
                local count = step.line and step.line.text:match("(%d+%s*/%s*%d+)%s*$") or ""
                Put(step.own, t.kind, count)
                local used = step.item and GetItemIcon(step.item) or nil
                Put(step.need and step.need.sources or NONE, t.kind, count, used)
                -- the creatures a source is made from by using the item on them
                for _, s in ipairs(step.own) do
                    local rec = s[1] == "n" and NS.Data.npcs[s[2]]
                    for _, on in ipairs(rec and rec[NS.NPC.USED_ON] or NONE) do
                        needs[on] = needs[on] or { kind = t.kind, count = count, icon = used }
                    end
                end
            end
        end
    end
    return needs
end

function NP.Need(name)
    if not needs then
        NP.Build(NS.Player.state)
    end
    return name and needs[name]
end

-- A WorldFrame child is a nameplate when it has no name, a health bar child and a name text among its regions.
-- Its text regions are the name, then the level in the badge past the bar's right end.
local function Texts(...)
    local name, level
    for i = 1, select("#", ...) do
        local region = select(i, ...)
        if region:GetObjectType() == "FontString" then
            if not name then
                name = region
            elseif not level then
                level = region
            end
        end
    end
    return name, level
end

-- The plate's own health bar: its first StatusBar child, or nil
local function HealthBar(...)
    local bar
    for i = 1, select("#", ...) do
        local child = select(i, ...)
        if not bar and child:GetObjectType() == "StatusBar" then
            bar = child
        end
    end
    return bar
end

-- Blizzard's border art reaches this far past its health bar's edges; ElvUI's bar has none outside it
local BLIZZARD_BORDER = 3

-- DragonUI hides Blizzard's level text by making it see-through and 0.001 wide, which leaves it shown
local function Drawn(region)
    return region:IsShown() and (region:GetAlpha() or 1) > 0 and (region:GetWidth() or 0) >= 1
end

-- Another addon's health bar drawn in place of the plate's own (DragonUI's): a drawn StatusBar on the plate or one
-- frame down whose range mirrors the plate bar's, which a cast bar's doesn't
local function MirrorBar(stock, top, nested, ...)
    for i = 1, select("#", ...) do
        local child = select(i, ...)
        local bar
        if child:GetObjectType() == "StatusBar" then
            local _, max = child:GetMinMaxValues()
            bar = child ~= stock and max == top and Drawn(child) and child
        elseif not nested then
            bar = MirrorBar(stock, top, true, child:GetChildren())
        end
        if bar then
            return bar
        end
    end
    return nil
end

-- What the icon is placed against, and the room its border takes: ElvUI's own bar (plate.UnitFrame.Health) or
-- another addon's bar mirroring the plate's when one is drawn, else the plate's bar, or on its right side the level
-- badge past the bar's end. Looked up each time, since those addons may set up their bars after QuestGPS takes the
-- plate on, and hide or move Blizzard's parts. The last mirroring bar found is kept for the plate: one shown for a new
-- creature still has the last one's range at first. Returns that other bar too, nil for Blizzard's parts.
local function VisibleBar(plate, anchor)
    local elv = rawget(plate, "UnitFrame")
    local stock = plate.qgpsBar
    local _, top = stock:GetMinMaxValues()
    local mirror = top and MirrorBar(stock, top, false, plate:GetChildren()) or plate.qgpsMirror
    plate.qgpsMirror = mirror
    local over = (type(elv) == "table" and rawget(elv, "Health")) or (mirror and Drawn(mirror) and mirror) or nil
    local level = anchor == "right" and plate.qgpsLevel
    local blizzard = (level and Drawn(level) and level) or stock
    return over or blizzard, over and 0 or BLIZZARD_BORDER, over
end

local plates = {}

local function Mark(plate)
    local m = plate.qgpsMark
    if not m then
        m = CreateFrame("Frame", nil, plate)
        m.icon = m:CreateTexture(nil, "OVERLAY")
        m.icon:SetPoint("CENTER")
        m.text = NS.Style.Text(m, "small", NS.Style.colors.text)
        m.text:SetPoint("LEFT", m, "RIGHT", 3, 0)
        plate.qgpsMark = m
    end
    return m
end

-- Shows or hides a plate's icon for the creature it names now
function NP.Update(plate)
    local s = Settings()
    local need = s.enabled and plate:IsShown() and NP.Need(plate.qgpsName:GetText())
    local m = plate.qgpsMark
    if need then
        m = Mark(plate)
        -- an item to use keeps its own icon in every style
        local style = not need.icon and NP.Style() or nil
        local art = style and style.icons[need.kind]
        local size = ICON_SIZE * s.scale * (art and style.size or 1)
        m:SetSize(size, size)
        m.icon:SetSize(size * (art and art[6] or 1), size)
        local anchor = NP.ANCHORS[s.anchor] and s.anchor or "right"
        local a = NP.ANCHORS[anchor]
        m:ClearAllPoints()
        -- the anchor's nudge points away from the bar; the border adds to it the same way
        local bar, border, over = VisibleBar(plate, anchor)
        -- on another addon's bar itself, so it fades, scales and layers with it: those addons fade their own parts
        -- and not the plate
        local parent = over or plate
        if m:GetParent() ~= parent then
            m:SetParent(parent)
        end
        m.bar = bar
        local bx = a[3] == 0 and 0 or (a[3] > 0 and border or -border)
        local by = a[4] == 0 and 0 or (a[4] > 0 and border or -border)
        m:SetPoint(a[1], bar, a[2], a[3] + bx + s.x, a[4] + by + s.y)
        -- the count goes on the icon's inner side, so at the bar's right end it stays under the bar
        m.text:ClearAllPoints()
        if a[1] == "TOPRIGHT" then
            m.text:SetPoint("RIGHT", m, "LEFT", -3, 0)
        else
            m.text:SetPoint("LEFT", m, "RIGHT", 3, 0)
        end
        if art then
            m.icon:SetTexture(art[1])
            m.icon:SetTexCoord(art[2], art[3], art[4], art[5])
        else
            m.icon:SetTexture(need.icon or NP.ICON[need.kind])
            m.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        local targeted = UnitExists("target") and plate:GetAlpha() >= 0.99
        m.text:SetText((s.text and (targeted or not s.textTargetOnly)) and need.count or "")
        m:Show()
    elseif m then
        m:Hide()
    end
end

-- A plate just shown is looked at again on the next frame, once an addon drawing its own bar has filled it in
local justShown = false
local function OnPlateShow(plate)
    NP.Update(plate)
    justShown = true
end

-- Places again the icons whose plate now draws another bar than the one they're on
local function FollowBars()
    local s = Settings()
    for _, plate in ipairs(s and s.enabled and plates or NONE) do
        local m = plate.qgpsMark
        if m and m:IsShown() and plate:IsShown() and VisibleBar(plate, s.anchor) ~= m.bar then
            NP.Update(plate)
        end
    end
end

-- Takes a WorldFrame child on as a nameplate if it is one
local function Adopt(frame)
    local bar = frame:GetName() == nil and HealthBar(frame:GetChildren())
    local name, level
    if bar then
        name, level = Texts(frame:GetRegions())
    end
    if name then
        frame.qgpsName, frame.qgpsMark, frame.qgpsBar, frame.qgpsLevel = name, false, bar, level or false
        frame:HookScript("OnShow", OnPlateShow)
        frame:HookScript("OnHide", OnPlateShow)
        plates[#plates + 1] = frame
        NP.Update(frame)
    end
end

-- Children are only added, never removed, so only the new ones need a look
local seen = 0
local function Scan(...)
    for i = seen + 1, select("#", ...) do
        Adopt(select(i, ...))
    end
end

function NP.Refresh()
    for _, plate in ipairs(plates) do
        NP.Update(plate)
    end
end

local wait = 0
function NP.Watch(_, elapsed)
    wait = wait - elapsed
    if justShown or wait <= 0 then
        justShown = false
        FollowBars()
    end
    if wait <= 0 then
        wait = 0.25
        local count = WorldFrame:GetNumChildren()
        if count > seen then
            Scan(WorldFrame:GetChildren())
            seen = count
        end
        -- the targeted plate turns opaque a moment after the target changes
        local s = Settings()
        if s and s.text and s.textTargetOnly then
            NP.Refresh()
        end
    end
end

local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", NS.Timed(NP.Watch))

-- Which creatures need what changes only as an objective finishes or the log changes (QGPS_MARKERS_CHANGED); a kill
-- changes only the counts, so the needs are built again on every state change only while counts are shown (each
-- build made ~23 KB, several times a kill)
NS.On("QGPS_STATE_CHANGED", function()
    if NS.db and NS.db.nameplates and NS.db.nameplates.text then
        needs = nil
    end
    NP.Refresh()
end)
NS.On("QGPS_MARKERS_CHANGED", function()
    needs = nil
    NP.Refresh()
end)
NS.On("PLAYER_TARGET_CHANGED", NP.Refresh)

NS.On("QGPS_DB_READY", function()
    NS.db.nameplates = NS.db.nameplates or {}
    for k, v in pairs(NP.defaults) do
        if NS.db.nameplates[k] == nil then
            NS.db.nameplates[k] = v
        end
    end
end)
