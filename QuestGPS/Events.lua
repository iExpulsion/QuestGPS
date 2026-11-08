local _, NS = ...

-- Which game events are running, read from the in-game calendar. The calendar shows what the server
-- sends, so servers that run holidays on their own schedule (a server's take three months) still match.

local E = {}
NS.Events = E

-- Calendar holiday (title, texture) -> AzerothCore event IDs. Title and texture together tell the three
-- Darkmoon Faires apart; either alone is the fallback (texture for other client languages).
function E.Match(title, texture)
    local byBoth, byTitle, byTexture
    texture = (texture or ""):lower()
    for _, h in ipairs(NS.Data.holidays) do
        local sameTitle, sameTexture = h[1] == title, h[2] ~= "" and h[2]:lower() == texture
        if sameTitle and sameTexture then
            byBoth = byBoth or h[3]
        elseif sameTitle then
            byTitle = byTitle or h[3]
        elseif sameTexture then
            byTexture = byTexture or h[3]
        end
    end
    return byBoth or byTitle or byTexture
end

-- Is a holiday that starts or ends today running at this hour and minute?
function E.RunningNow(sequenceType, hour, minute, nowHour, nowMinute)
    local now, at = nowHour * 60 + nowMinute, hour * 60 + minute
    return (sequenceType == "START" and now >= at) or (sequenceType == "END" and now < at)
        or sequenceType == "ONGOING" or sequenceType == ""
end

-- Today's holidays from the calendar: { {title, eventIds} } and the set of running event IDs
function E.ReadCalendar()
    local _, month, day, year = CalendarGetDate()
    local shownMonth, shownYear = CalendarGetMonth(0)
    -- Day lookups are relative to the month the calendar is showing, which the player may have paged
    local offset = (year - shownYear) * 12 + (month - shownMonth)
    local nowHour, nowMinute = GetGameTime()
    local running, list = {}, {}
    for i = 1, CalendarGetNumDayEvents(offset, day) do
        local title, hour, minute, calendarType, sequenceType, _, texture = CalendarGetDayEvent(offset, day, i)
        if calendarType == "HOLIDAY" and E.RunningNow(sequenceType or "", hour or 0, minute or 0, nowHour, nowMinute) then
            local events = E.Match(title, texture)
            list[#list + 1] = { title = title, events = events }
            for _, id in ipairs(events or {}) do
                running[id] = true
            end
        end
    end
    return running, list
end

local function Same(a, b)
    local same = true
    for k in pairs(a) do
        same = same and b[k] ~= nil
    end
    for k in pairs(b) do
        same = same and a[k] ~= nil
    end
    return same
end

function E.Update()
    local running, list = E.ReadCalendar()
    E.today = list
    local state = NS.Player.state
    if not Same(running, state.events) then
        state.events = running
        NS.Fire("QGPS_STATE_CHANGED")
    end
end

-- The calendar fills in once the server answers OpenCalendar; holidays start and end on the hour,
-- so a check every few minutes catches them
local elapsedSince = 0
local ticker = CreateFrame("Frame")
ticker:Hide()
ticker:SetScript("OnUpdate", function(_, elapsed)
    elapsedSince = elapsedSince + elapsed
    if elapsedSince >= 300 then
        elapsedSince = 0
        E.Update()
    end
end)

NS.On("PLAYER_LOGIN", function()
    OpenCalendar()
    ticker:Show()
end)
NS.On("CALENDAR_UPDATE_EVENT_LIST", E.Update)
