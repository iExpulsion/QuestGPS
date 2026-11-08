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

function NS.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33bbffQuestGPS|r " .. msg)
end

NS.On("ADDON_LOADED", function(name)
    if name == addonName then
        QuestGPSDB = QuestGPSDB or {}
        QuestGPSCharDB = QuestGPSCharDB or {}
        QuestGPSCharDB.daily = QuestGPSCharDB.daily or {}
        NS.db, NS.charDB = QuestGPSDB, QuestGPSCharDB
        NS.Fire("QGPS_DB_READY")
    end
end)

NS.On("PLAYER_LOGIN", function()
    NS.Player.Init()
end)
