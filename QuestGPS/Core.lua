local addonName, NS = ...

QuestGPS = NS
NS.version = GetAddOnMetadata(addonName, "Version")

local handlers = {}
local frame = CreateFrame("Frame")
NS.frame = frame

-- Game events and QuestGPS's own messages (named QGPS_*) share one registry
function NS.On(event, fn)
    local list = handlers[event]
    if not list then
        list = {}
        handlers[event] = list
        if not event:find("^QGPS_") then
            frame:RegisterEvent(event)
        end
    end
    list[#list + 1] = fn
end

function NS.Fire(event, ...)
    local list = handlers[event]
    if list then
        for _, fn in ipairs(list) do
            fn(...)
        end
    end
end

frame:SetScript("OnEvent", function(_, event, ...)
    NS.Fire(event, ...)
end)

-- Server modules' marks on a quest: fn(qid) returns a short text to show after the quest's name (or nil) and a
-- color { r, g, b } to ring its giver's marker with (or nil)
NS.badges = {}
function NS.AddQuestBadge(fn)
    NS.badges[#NS.badges + 1] = fn
end

-- Server modules' lines for /qgps debug map: fn() returns one line of text, or nil
NS.debugLines = {}
function NS.AddDebugLine(fn)
    NS.debugLines[#NS.debugLines + 1] = fn
end

-- Every module's text for a quest, each after a space ("" for none), and the first ring color given
function NS.QuestBadge(qid)
    local text, ring = "", nil
    for _, fn in ipairs(NS.badges) do
        local t, c = fn(qid)
        text = t and (text .. " " .. t) or text
        ring = ring or c
    end
    return text, ring
end

-- A color of its own for each quest, { r, g, b }, the same every session: hues a golden-ratio step apart by quest
-- ID, so quests near each other in ID still look different. Made once per quest.
local questColors = {}
function NS.QuestColor(qid)
    local c = questColors[qid]
    if not c then
        local h = (qid * 0.618033988749895) % 1 * 6
        local i, f = math.floor(h), h - math.floor(h)
        local s = 0.7
        local p, q, t = 1 - s, 1 - s * f, 1 - s * (1 - f)
        c = ({ { 1, t, p }, { q, 1, p }, { p, 1, t }, { p, q, 1 }, { t, p, 1 }, { 1, p, q } })[i + 1]
        questColors[qid] = c
    end
    return c
end

function NS.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33bbffQuestGPS|r " .. msg)
end

-- The client stores a per-character file by name, so a new character reusing a deleted one's name would inherit
-- it. UnitGUID("player") is nil at ADDON_LOADED on a fresh login, so this runs again at PLAYER_LOGIN, when other
-- files already hold its subtables: a reset empties them in place.
local function claimCharFile(t)
    local guid = UnitGUID("player")
    if guid and t.guid and t.guid ~= guid then
        for k, v in pairs(t) do
            if type(v) == "table" then
                for key in pairs(v) do v[key] = nil end
            else
                t[k] = nil
            end
        end
    end
    t.guid = guid or t.guid
end

NS.On("ADDON_LOADED", function(name)
    if name == addonName then
        QuestGPSDB = QuestGPSDB or {}
        QuestGPSCharDB = QuestGPSCharDB or {}
        claimCharFile(QuestGPSCharDB)
        QuestGPSCharDB.daily = QuestGPSCharDB.daily or {}
        NS.db, NS.charDB = QuestGPSDB, QuestGPSCharDB
        NS.Fire("QGPS_DB_READY")
    end
end)

NS.On("PLAYER_LOGIN", function()
    claimCharFile(NS.charDB)
    NS.Player.Init()
end)

-- What other addons may use (docs/MODULES.md, "Other Addons"), looked up at use time; nothing else of QuestGPS's is
-- theirs to touch. `version` goes up when something is added.
local API = { version = 1 }
NS.API = API

-- What the quests in the log have to do on instance map `mapId` (NS.Objectives.InInstance)
function API.InstanceObjectives(mapId)
    return NS.InstanceObjectives(mapId)
end

-- Runs fn() whenever InstanceObjectives may answer differently: the log or its progress, the focus, or where to go
-- (an item got, a reputation step reached)
function API.OnInstanceObjectivesChanged(fn)
    local function Call() fn() end
    NS.On("QGPS_STATE_CHANGED", Call)
    NS.On("QGPS_FOCUS_CHANGED", Call)
    NS.On("QGPS_MARKERS_CHANGED", Call)
end

-- Whether QuestGPS's tracker shows inside dungeons (on, and not set to fold or hide there)
function API.TrackerInDungeon()
    local s = NS.db and NS.db.tracker
    return (s and s.enabled ~= false and s.inDungeon ~= "hide" and s.inDungeon ~= "minimize") and true or false
end

-- A card on top of QuestGPS's tracker (NS.TrackerFrame.AddCard), and redrawing the cards
function API.AddCard(fn)
    NS.TrackerFrame.AddCard(fn)
end
function API.RefreshCards()
    NS.TrackerFrame.RefreshCards()
end

-- Where a spawn inside an instance is from the player's map level (NS.AddLevelHook)
function API.AddLevelHook(fn)
    NS.AddLevelHook(fn)
end

-- An addon that guides inside instances says while it does: fn() returns true while its arrow leads, and QuestGPS's
-- arrow and its button step aside
function API.SetInstanceGuide(fn)
    NS.instanceGuide = fn
end
