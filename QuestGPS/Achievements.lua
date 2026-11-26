local _, NS = ...

-- The achievements the character tracks (Shift-click one in the Achievements window), read for the tracker with
-- the criteria still to do. The stock tracker showed them; QuestGPS's takes its place.

local AC = {}
NS.Achievements = AC

local band = bit.band
-- GetAchievementInfo's flag for an achievement shown as one bar (Blizzard's ACHIEVEMENT_FLAGS_HAS_PROGRESS_BAR), and
-- GetAchievementCriteriaInfo's for a counted criterion and a hidden one
local HAS_BAR, CRITERIA_BAR, CRITERIA_HIDDEN = 0x80, 1, 2

AC.list = {}
AC.section = { title = "Achievements", entries = AC.list }

-- An entry's mouse: a click opens the achievement (Shift links it), right-click its menu, hover its tooltip
local function Click(e, shift)
    if shift then
        AC.Link(e.id)
    else
        AC.Open(e.id)
    end
end

local function Menu(e)
    return {
        { text = "Open Achievement", action = function() AC.Open(e.id) end },
        { text = "Link in Chat", action = function() AC.Link(e.id) end },
        { text = "Stop Tracking", action = function() AC.Untrack(e.id) end },
    }
end

local function Tooltip(e, tip)
    tip:SetHyperlink(GetAchievementLink(e.id))
end

-- An achievement and what's left of it, as a tracker section's entry: lines { text, have, need, count } for its
-- unfinished criteria (have and need for counted ones, count the game's own text for the amount, such as gold),
-- and how many of its criteria are done
local function Entry(id, name, completed, description, flags, icon)
    local lines, done, total = {}, 0, 0
    if band(flags or 0, HAS_BAR) ~= 0 then
        local _, _, finished, have, need, _, _, _, count = GetAchievementCriteriaInfo(id, 1)
        if not finished then
            lines[1] = { text = description, have = have, need = need, count = count }
        end
    else
        local n = GetAchievementNumCriteria(id) or 0
        for j = 1, n do
            local text, _, finished, have, need, _, cflags, _, count = GetAchievementCriteriaInfo(id, j)
            if band(cflags or 0, CRITERIA_HIDDEN) == 0 then
                total = total + 1
                done = done + (finished and 1 or 0)
                local bar = band(cflags or 0, CRITERIA_BAR) ~= 0 and (need or 0) > 0
                if not finished then
                    lines[#lines + 1] = { text = text ~= "" and text or description, have = bar and have or nil,
                        need = bar and need or nil, count = bar and count or nil }
                end
            end
        end
        if n == 0 and not completed then
            lines[1] = { text = description }
        end
    end
    return { id = id, name = name, icon = icon, completed = completed and true or false, completedText = "Earned",
        done = done, total = total, progress = total > 1 and (done .. "/" .. total) or nil, lines = lines,
        click = Click, menu = Menu, tooltip = Tooltip }
end

-- Reads the tracked achievements again into AC.list
function AC.Read()
    local list = {}
    for _, id in ipairs({ GetTrackedAchievements() }) do
        local _, name, _, completed, _, _, _, description, flags, icon = GetAchievementInfo(id)
        if name then
            list[#list + 1] = Entry(id, name, completed, description, flags, icon)
        end
    end
    AC.list = list
    AC.section.entries = list
    NS.Fire("QGPS_ACHIEVEMENTS_CHANGED")
end

-- Criteria progress comes often (any kill, any gold), so it's read at most twice a second
local timer = CreateFrame("Frame")
timer:Hide()
local wait = 0
timer:SetScript("OnUpdate", NS.Timed(function(self, elapsed)
    wait = wait - elapsed
    if wait <= 0 then
        self:Hide()
        AC.Read()
    end
end))

function AC.Soon()
    if not timer:IsShown() then
        wait = 0.5
        timer:Show()
    end
end

-- Opens the Achievements window on the achievement, or closes it when it already shows that one (as the stock
-- tracker does)
function AC.Open(id)
    if not AchievementFrame then
        AchievementFrame_LoadUI()
    end
    if not AchievementFrame:IsShown() then
        AchievementFrame_ToggleAchievementFrame()
        AchievementFrame_SelectAchievement(id)
    elseif AchievementFrameAchievements.selection ~= id then
        AchievementFrame_SelectAchievement(id)
    else
        AchievementFrame_ToggleAchievementFrame()
    end
end

function AC.Link(id)
    ChatEdit_InsertLink(GetAchievementLink(id))
end

function AC.Untrack(id)
    RemoveTrackedAchievement(id)
    AC.Read()
end

NS.On("PLAYER_LOGIN", function()
    AC.Read()
    -- the Achievements window tracks and untracks without an event: it updates the stock tracker by hand
    hooksecurefunc("AddTrackedAchievement", AC.Soon)
    hooksecurefunc("RemoveTrackedAchievement", AC.Soon)
end)
NS.On("CRITERIA_UPDATE", AC.Soon)
NS.On("TRACKED_ACHIEVEMENT_UPDATE", AC.Soon)
NS.On("ACHIEVEMENT_EARNED", AC.Soon)
