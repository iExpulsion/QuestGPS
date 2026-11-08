-- World events from the calendar: matching holidays to AzerothCore events, holidays that start or end
-- today, the calendar being paged to another month, and the effect on markers and event quests

local E, R, Q = NS.Events, NS.Availability.REASON, NS.Q

-- Title and texture together pick the right Darkmoon Faire; texture alone works for other languages
local mulgore = E.Match("Darkmoon Faire", "Calendar_DarkmoonFaireMulgore")
check("faire by title and texture", mulgore and mulgore[1] == 5)
local brew = E.Match("Braufest", "CALENDAR_BREWFEST")
check("brewfest by texture", brew and brew[1] == 24)
check("unknown holiday", E.Match("Nothing", "") == nil)

-- A holiday starting at 20:00 isn't running at 19:59; one ending at 06:00 is at 05:00 but not at 06:00
check("starts later today", not E.RunningNow("START", 20, 0, 19, 59) and E.RunningNow("START", 20, 0, 20, 0))
check("ends later today", E.RunningNow("END", 6, 0, 5, 0) and not E.RunningNow("END", 6, 0, 6, 0))

-- Today is 7 November 2026, but the calendar window is paged to December: lookups use month offset -1
local askedOffset
function CalendarGetDate() return 7, 11, 7, 2026 end
function CalendarGetMonth() return 12, 2026 end
function GetGameTime() return 19, 0 end
local dayEvents = {
    { "Darkmoon Faire", 0, 0, "HOLIDAY", "ONGOING", 0, "Calendar_DarkmoonFaireMulgore" },
    { "Brewfest", 20, 0, "HOLIDAY", "START", 0, "Calendar_Brewfest" },
    { "Raid night", 20, 0, "PLAYER", "", 0, "" },
}
function CalendarGetNumDayEvents(offset, day)
    askedOffset = offset
    return day == 7 and #dayEvents or 0
end
function CalendarGetDayEvent(_, _, i) return unpack(dayEvents[i]) end

local fired = false
NS.On("QGPS_STATE_CHANGED", function() fired = true end)
E.Update()
local st = NS.Player.state
check("paged month offset", askedOffset == -1, askedOffset)
-- Only the Faire is running: Brewfest starts at 20:00 and player events don't count
check("running events", st.events[5] == true and st.events[24] == nil, #E.today)
check("state change fired", fired)

-- Darkmoon Faire givers now get markers on Mulgore
st.level, st.race, st.class = 10, NS.RACE_BIT.Tauren, NS.CLASS_BIT.WARRIOR
local classified = NS.Markers.Classify(st, { greenRange = 5, lowRange = 100, upcomingLevels = 0 })
local faire = 0
for _, pin in ipairs(NS.Markers.Collect(classified, NS.Spawns.MapArea(10), 10, st.events)) do
    local rec = pin.giverKind == "n" and NS.Data.npcs[pin.giverId]
    if rec and rec[NS.NPC.EVENT_SPAWNS] and rec[NS.NPC.EVENT_SPAWNS][5] then
        faire = faire + 1
    end
end
check("faire givers marked", faire > 0, faire)

-- A Hallow's End quest (event 12) is refused for the event while it's off, and not once it runs
local hallows
for id, q in pairs(NS.Data.quests) do
    if q[Q.EVENT] == 12 and (q[Q.RACES] or 0) == 0 and not q[Q.PREV] and (q[Q.MIN_LEVEL] or 0) <= 10 then
        hallows = hallows or id
    end
end
local _, offReason = NS.Availability.CanTake(st, hallows)
st.events = { [12] = true }
local _, onReason = NS.Availability.CanTake(st, hallows)
check("event quest gated", offReason == R.EVENT and onReason ~= R.EVENT, tostring(hallows) .. " " .. tostring(onReason))
