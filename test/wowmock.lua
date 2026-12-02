-- The parts of the 3.3.5 API QuestGPS's files touch while loading, for running them outside the game

bit = bit or {}
if not bit.band then
    function bit.band(a, b)
        local r, p = 0, 1
        a, b = a % 4294967296, b % 4294967296
        while a > 0 and b > 0 do
            if a % 2 == 1 and b % 2 == 1 then
                r = r + p
            end
            a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
        end
        return r
    end
end

-- Frames take any method call (capitalized, as the client's methods are; a missing lowercase field stays nil, as
-- in the client); the ones tests look at keep what they're given
local FrameMethods = {
    SetScript = function(self, k, fn) self.scripts[k] = fn end,
    Show = function(self) self.shown = true end,
    Hide = function(self) self.shown = false end,
    IsShown = function(self) return self.shown and 1 or nil end,
}
local function noop() end
local FrameMeta = { __index = function(_, k)
    local method = FrameMethods[k]
    if not method and type(k) == "string" and k:find("^%u") then method = noop end
    return method
end }
CREATED_FRAMES = {}
FrameMethods.CreateTexture = function() return setmetatable({ scripts = {} }, FrameMeta) end
FrameMethods.CreateFontString = FrameMethods.CreateTexture
FrameMethods.GetScript = function(self, k) return self.scripts[k] end
FrameMethods.GetFrameLevel = function() return 1 end
FrameMethods.GetStringWidth = function() return 100 end
FrameMethods.GetWidth = function() return 140 end
FrameMethods.GetHeight = function() return 140 end
FrameMethods.SetAttribute = function(self, k, v)
    local a = rawget(self, "attributes") or {}
    self.attributes = a
    a[k] = v
end
FrameMethods.GetAttribute = function(self, k) return (rawget(self, "attributes") or {})[k] end
FrameMethods.EnableMouse = function(self, on) self.mouse_ = on and true or false end
FrameMethods.IsMouseEnabled = function(self) return rawget(self, "mouse_") and 1 or nil end
FrameMethods.SetText = function(self, text) self.text_ = text end
FrameMethods.GetText = function(self) return rawget(self, "text_") end
FrameMethods.SetParent = function(self, p) self.parent_ = p end
FrameMethods.GetParent = function(self) return rawget(self, "parent_") end
FrameMethods.HookScript = function(self, k, fn)
    local old = self.scripts[k]
    self.scripts[k] = old and function(...) old(...) fn(...) end or fn
end
FrameMethods.GetVerticalScroll = function(self) return rawget(self, "vscroll") or 0 end
FrameMethods.SetVerticalScroll = function(self, v) self.vscroll = v end
FrameMethods.GetVerticalScrollRange = function() return 0 end
function CreateFrame(kind, name, parent, template)
    local f = setmetatable({ scripts = {}, parent_ = parent }, FrameMeta)
    -- a one-line edit box has no frame of its own around it (the style kit's tall ones do)
    if kind == "EditBox" then
        f.box = false
    end
    CREATED_FRAMES[#CREATED_FRAMES + 1] = f
    if name then
        _G[name] = f
        -- a scroll frame template's bar and its arrow buttons, by the names the client gives them
        if template == "UIPanelScrollFrameTemplate" then
            for _, part in ipairs({ "ScrollBar", "ScrollBarScrollUpButton", "ScrollBarScrollDownButton" }) do
                _G[name .. part] = CreateFrame()
            end
        end
    end
    return f
end
Minimap = CreateFrame()
UIParent = CreateFrame()
function GetMouseFocus() return nil end
-- what the vendored style kit (UI/Style.lua) touches while loading
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
function CreateFont(name)
    local f = CreateFrame()
    if name then
        _G[name] = f
    end
    return f
end
function IsMouseButtonDown() return false end
function MouseIsOver() return false end
function GetAddOnMetadata() return "test" end
function hooksecurefunc() end
SlashCmdList = {}
-- what the options window and the theme picker touch
StaticPopupDialogs, UISpecialFrames = {}, {}
tinsert = table.insert
function StaticPopup_Show(which, text) LAST_POPUP = { which, text } end
function InterfaceOptions_AddCategory(panel) OPTIONS_PANEL = panel end
function HideUIPanel() end
function PlaySound() end
-- flight paths: on the ground, an Alliance character, no flight map open
function UnitOnTaxi() return nil end
INDOORS = nil
function IsIndoors() return INDOORS end
function IsInInstance() return nil, "none" end
function GetInstanceInfo() return "", "none" end
-- the addons loaded besides QuestGPS: LOADED_ADDONS[name] = true
LOADED_ADDONS = {}
function IsAddOnLoaded(name) return LOADED_ADDONS[name] and 1 or nil end
function GetRealZoneText() return "" end
function GetSubZoneText() return "" end
function GetMinimapZoneText() return "" end
-- the world map's continent (0: none known) and zoom, and the clock; tests that need them set their own
function GetCurrentMapContinent() return 0 end
function SetMapZoom() end
function GetTime() return 0 end
-- a loot window is from fishing while FISHING_LOOT is set; a unit is under the mouse while MOUSEOVER is
function IsFishingLoot() return FISHING_LOOT end
function UnitExists(unit) return (unit == "player" or (unit == "mouseover" and MOUSEOVER)) and 1 or nil end
-- the profiler's clock and stack, and the addons' memory as ADDON_MEMORY = { { name, kb } } says
function debugprofilestop() return os.clock() * 1000 end
function debugstack() return "Interface\\AddOns\\QuestGPS\\Mock.lua:1: in main chunk" end
ADDON_MEMORY = {}
function UpdateAddOnMemoryUsage() end
function GetNumAddOns() return #ADDON_MEMORY end
function GetAddOnInfo(i) return ADDON_MEMORY[i][1] end
function GetAddOnMemoryUsage(i) return ADDON_MEMORY[i][2] end
function InCombatLockdown() return MOCK_COMBAT == true end
function UnitFactionGroup() return "Alliance", "Alliance" end
PLAYER_GUID = "0x0000000000000001"
function UnitGUID(unit) return unit == "player" and PLAYER_GUID or nil end
function NumTaxiNodes() return 0 end
-- the player's auras are the names PLAYER_AURAS holds, each "HELPFUL" or "HARMFUL"; a name is found only with its
-- own filter, helpful by default, as in the game
PLAYER_AURAS = {}
function UnitAura(unit, name, _, filter)
    return unit == "player" and PLAYER_AURAS[name] == (filter or "HELPFUL") and name or nil
end
-- the bags hold what ITEM_COUNTS says
ITEM_COUNTS = {}
function GetItemCount(id) return ITEM_COUNTS[id] or 0 end
-- the character is alive unless a test says otherwise (1 or nil, as the client returns)
function UnitIsDeadOrGhost() return nil end
-- no quest gives an item of its own unless a test says so
function GetQuestLogSpecialItemInfo() return nil end
-- the bags hold BAGS = { [bag] = { [slot] = itemId } }; USED lists the "bag:slot" of each item used
BAGS, USED = {}, {}
NUM_BAG_SLOTS = 4
function GetContainerNumSlots(bag) return BAGS[bag] and 16 or 0 end
function GetContainerItemInfo(bag, slot)
    local id = BAGS[bag] and BAGS[bag][slot]
    if id then
        return "icon", 1, nil, 1, nil, nil, "|Hitem:" .. id .. ":0:0:0|h[x]|h"
    end
end
function UseContainerItem(bag, slot) USED[#USED + 1] = bag .. ":" .. slot end
function UnitIsUnit(a, b) return a == b end
-- the quest log entries the game tracks, by log index (the Quest Log's Track button)
WATCHED = {}
MAX_WATCHABLE_QUESTS = 25
QUEST_WATCH_TOO_MANY = "You can only track %d quests at a time."
function IsQuestWatched(i) return WATCHED[i] end
function AddQuestWatch(i) WATCHED[i] = 1 end
function RemoveQuestWatch(i) WATCHED[i] = nil end
function GetNumQuestWatches()
    local n = 0
    for _ in pairs(WATCHED) do n = n + 1 end
    return n
end
-- the achievements the character tracks, as ACHIEVEMENTS describes them: { [id] = { name, completed, description,
-- flags, icon, criteria = { { text, completed, have, need, flags, count } } } } and TRACKED = { id, ... }
ACHIEVEMENTS, TRACKED = {}, {}
function GetTrackedAchievements() return unpack(TRACKED) end
function GetAchievementInfo(id)
    local a = ACHIEVEMENTS[id]
    if a then
        return id, a.name, 10, a.completed, nil, nil, nil, a.description or "", a.flags or 0, a.icon
    end
end
function GetAchievementNumCriteria(id) return #((ACHIEVEMENTS[id] or {}).criteria or {}) end
function GetAchievementCriteriaInfo(id, i)
    local c = ACHIEVEMENTS[id].criteria[i]
    return c.text, 0, c.completed, c.have or 0, c.need or 0, nil, c.flags or 0, 0, c.count or "", i
end
function GetAchievementLink(id) return "|Hachievement:" .. id .. "|h[x]|h" end
function RemoveTrackedAchievement(id)
    for i = #TRACKED, 1, -1 do
        if TRACKED[i] == id then table.remove(TRACKED, i) end
    end
end
function GetItemIcon() return nil end
function GetItemCooldown() return 0, 0, 1 end
function GetSpellCooldown() return 0, 0, 1 end
function CooldownFrame_SetTimer() end
-- given a file path, the thumb is a texture of its own, as in the client
FrameMethods.SetThumbTexture = function(self, tex)
    self.thumb_ = type(tex) == "table" and tex or self:CreateTexture()
end
FrameMethods.GetThumbTexture = function(self) return rawget(self, "thumb_") end
FrameMethods.GetEffectiveScale = function() return 1 end
FrameMethods.SetSize = function(self, w, h) self.w_, self.h_ = w, h end
FrameMethods.CreateAnimationGroup = function() return CreateFrame() end
FrameMethods.CreateAnimation = function() return CreateFrame() end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) print(msg) end }

-- Results the tests check: "name<TAB>true/false"; a false line makes run.py fail
function check(name, ok, detail)
    print(name .. ":\t" .. tostring(ok and true or false) .. (detail and ("\t" .. tostring(detail)) or ""))
end
