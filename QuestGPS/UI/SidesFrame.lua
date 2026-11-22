local _, NS = ...

-- Picking a side (NS.Sides): a small window a route opens the first time it reaches a choice not decided, with a
-- button for each side the character could take and Decide Later. After a pick, the other sides' quests in the log
-- are offered for abandoning, named in a confirmation; nothing is abandoned without it. Zone Quests' Sides list
-- (UI/ZoneQuestsFrame.lua) picks through here too. A choice reached in combat waits for the fight to end.

local S = NS.Style
local Q = NS.Q
local SD = NS.Sides

local SF = {}
NS.SidesFrame = SF

local W = 380
-- Quest names the abandon confirmation lists before "and N more"
SF.CONFIRM_NAMES = 10

local frame, shown
local buttons = {}

function SF.ConfirmText(qids)
    local names = {}
    for i = 1, math.min(#qids, SF.CONFIRM_NAMES) do
        local q = NS.Data.quests[qids[i]]
        names[#names + 1] = q and q[Q.NAME] or ("Quest " .. qids[i])
    end
    local rest = #qids - #names
    return ("Abandon the other side's quests in your log?\n\n%s%s"):format(table.concat(names, "\n"),
        rest > 0 and ("\nand %d more"):format(rest) or "")
end

StaticPopupDialogs.QUESTGPS_ABANDON_SIDE = {
    text = "%s",
    button1 = ABANDON_QUEST_ABBREV or "Abandon", button2 = CANCEL,
    OnAccept = function(_, qids)
        local n = SD.Abandon(NS.Player.state, qids or {})
        NS.Print(("Abandoned %s."):format(S.Count(n, "Quest")))
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
}

-- Picks side `index` of choice `c` (nil: decide later), then offers to abandon the other sides' quests in the log
function SF.Pick(c, index)
    SD.Pick(c, index)
    local others = index and SD.OthersInLog(NS.Player.state, c, index) or {}
    if #others > 0 then
        StaticPopup_Show("QUESTGPS_ABANDON_SIDE", SF.ConfirmText(others), nil, others)
    end
end

local function Create()
    local f = NS.Window.New({ name = "QuestGPSSides", subtitle = "Pick a Side", width = W, height = 200,
        positionKey = "sidesPoint" })
    f.text = S.Wrapped(f.main, "normal")
    f.stack = S.Stack(f.main, {
        onLayout = function(bottom)
            f:SetHeight(NS.Window.TITLE_H + bottom + S.PAD + 2 * S.metrics.edge)
        end,
    })
    f.later = S.Button(f.main, "Decide Later", "ghost", W - 2 * S.PAD, function()
        f:Hide()
    end, "Ask again next session. Zone Quests' Sides list can pick one any time.")
    return f
end

local function Show(c)
    frame = frame or Create()
    shown = c
    local stack = frame.stack
    stack.rows = {}
    frame.text:SetText(("These quest lines rule each other out: %s. Pick yours, and the others' quests leave your " ..
        "routes and map."):format(c.title))
    stack:Add(frame.text, { fill = true })
    local state = NS.Player.state
    local n = 0
    for _, b in ipairs(buttons) do
        b:Hide()
    end
    for i, o in ipairs(c.options) do
        if SD.Open(state, o) then
            n = n + 1
            local b = buttons[n]
            if not b then
                b = S.Button(frame.main, "", "primary", W - 2 * S.PAD, function(self)
                    frame:Hide()
                    SF.Pick(shown, self.index)
                end)
                buttons[n] = b
            end
            b.index = i
            b.label:SetText(o.label)
            b:Show()
            stack:Add(b, { gap = n == 1 and S.PAD or S.GAP })
        end
    end
    stack:Add(frame.later, { gap = S.PAD })
    stack:Layout()
    NS.Window.Show(frame)
end

-- Opens the window for choice `c`, now or once out of combat
local waiting
local regen = CreateFrame("Frame")
regen:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
    if waiting then
        local c = waiting
        waiting = nil
        Show(c)
    end
end)
function SF.Open(c)
    if InCombatLockdown() then
        waiting = c
        regen:RegisterEvent("PLAYER_REGEN_ENABLED")
    else
        Show(c)
    end
end

NS.On("QGPS_SIDE_NEEDED", SF.Open)
