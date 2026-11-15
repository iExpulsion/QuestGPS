local _, NS = ...

-- The Quest Item Clean-Up window (/qgps cleanup): the quest items in the bags no quest wants any more
-- (NS.QuestItems), with the quests they were for. Right-click keeps an item off the list for this character; Delete
-- These deletes the rest after a confirmation naming them, which can't be undone.

local S = NS.Style
local C = S.colors
local Q = NS.Q
local QI = NS.QuestItems

local CF = {}
NS.CleanupFrame = CF

local W, H = 520, 360
-- Names the confirmation lists before "and N more"
CF.CONFIRM_NAMES = 12

local frame
local shown = {}

local function Kept()
    NS.charDB.keptQuestItems = NS.charDB.keptQuestItems or {}
    return NS.charDB.keptQuestItems
end

-- The entries Delete These takes: the shown ones not kept
function CF.ToDelete()
    local out = {}
    for _, e in ipairs(shown) do
        if not Kept()[e.item] then
            out[#out + 1] = e
        end
    end
    return out
end

local function WasFor(e)
    local q = e.quests and NS.Data.quests[e.quests[1]]
    local more = e.quests and #e.quests > 1 and (" +" .. (#e.quests - 1)) or ""
    return q and (q[Q.NAME] .. more) or ""
end

local function Cell(e, key)
    local kept = Kept()[e.item]
    local text, color
    if key == "name" then
        local _, _, quality = GetItemInfo(e.item)
        text, color = e.name or "?", kept and C.disabled or S.QualityColor(quality or 1)
    elseif key == "count" then
        text, color = tostring(e.count), kept and C.disabled or C.text
    else
        text, color = kept and "Kept" or WasFor(e), C.muted
    end
    return text, color
end

local function Tooltip(tip, e)
    tip:SetHyperlink("item:" .. e.item)
    tip:AddLine(" ")
    for _, qid in ipairs(e.quests or {}) do
        local q = NS.Data.quests[qid]
        if q then
            tip:AddLine("For " .. q[Q.NAME], unpack(C.muted))
        end
    end
    tip:AddLine(Kept()[e.item] and "Right-click to list it again." or "Right-click to keep it.", unpack(C.muted))
end

function CF.Refresh()
    if frame and frame:IsShown() then
        shown = QI.InBags(NS.Player.state)
        frame.table:SetItems(shown, "No Finished Quest Items in Your Bags", true)
        local n = #CF.ToDelete()
        frame.status:SetText(S.Count(n, "Item") .. " to Delete")
        if n > 0 then
            frame.delete:Enable()
        else
            frame.delete:Disable()
        end
    end
end

-- The confirmation's text: the items to delete by name, at most CF.CONFIRM_NAMES of them
function CF.ConfirmText(entries)
    local names = {}
    for i, e in ipairs(entries) do
        if i <= CF.CONFIRM_NAMES then
            names[#names + 1] = e.count > 1 and ("%s x%d"):format(e.name, e.count) or e.name
        end
    end
    local rest = #entries - #names
    return ("Delete these quest items? This can't be undone.\n\n%s%s"):format(table.concat(names, "\n"),
        rest > 0 and ("\nand %d more"):format(rest) or "")
end

StaticPopupDialogs.QUESTGPS_DELETE_QUEST_ITEMS = {
    text = "%s",
    button1 = DELETE, button2 = CANCEL,
    OnAccept = function()
        local deleted = QI.Delete(CF.ToDelete())
        NS.Print(deleted > 0 and ("Deleted %s."):format(S.Count(deleted, "stack"))
            or "Nothing deleted: that works out of combat, with nothing on the cursor.")
        CF.Refresh()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
}

local function Create()
    local f = NS.Window.New({ name = "QuestGPSCleanup", subtitle = "Quest Item Clean-Up", width = W, height = H,
        positionKey = "cleanupPoint" })
    frame = f
    local main = f.main
    local width, height = W, H - NS.Window.TITLE_H
    local footerH = S.PAD + S.CONTROL_H + S.PAD
    f.table = S.Table.New(main, "QuestGPSCleanupTable", width - 2 * S.PAD, height - S.PAD - footerH, {
        columns = {
            { key = "name", label = "Item", width = 200, stretch = true, sortable = false },
            { key = "count", label = "Count", width = 50, justify = "RIGHT", sortable = false },
            { key = "quest", label = "Was For", width = 210, sortable = false },
        },
        icons = true,
        icon = function(e) return GetItemIcon(e.item) end,
        cell = Cell,
        tooltip = Tooltip,
        onClick = function(e, button)
            if button == "RightButton" then
                Kept()[e.item] = not Kept()[e.item] or nil
                CF.Refresh()
            end
        end,
    })
    f.table.frame:SetPoint("TOPLEFT", S.PAD, -S.PAD)
    f.delete = S.Button(main, "Delete These", "danger", 110, function()
        local entries = CF.ToDelete()
        if #entries > 0 then
            StaticPopup_Show("QUESTGPS_DELETE_QUEST_ITEMS", CF.ConfirmText(entries))
        end
    end)
    f.delete:SetPoint("BOTTOMRIGHT", -S.PAD, S.PAD)
    f.status = S.Text(main, "small")
    f.status:SetPoint("LEFT", main, "BOTTOMLEFT", S.PAD, S.PAD + S.CONTROL_H / 2)
    local hint = S.Text(main, "small", C.muted)
    hint:SetPoint("RIGHT", f.delete, "LEFT", -S.GAP, 0)
    hint:SetText("Right-Click: Keep")
    return f
end

function CF.Open()
    frame = frame or Create()
    NS.Window.Show(frame)
    CF.Refresh()
end

function CF.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        CF.Open()
    end
end

NS.On("BAG_UPDATE", function() CF.Refresh() end)
NS.On("QGPS_STATE_CHANGED", function() CF.Refresh() end)
