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
