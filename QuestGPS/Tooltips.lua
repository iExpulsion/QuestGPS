local _, NS = ...

-- Quest lines on the tooltips of creatures, objects and items: what they're needed for, with progress

local Q, ITEM, STATUS = NS.Q, NS.ITEM, NS.STATUS
local OK = NS.Objectives.KIND
local MK = NS.Markers.KIND

local T = {}
NS.Tooltips = T

local byNpc, byObject, byItem
-- the object each name in byObject stands for, to tell the map level of the game's own minimap icon for it
local objectOf = {}

-- A line goes on a key once: objects are keyed by name, and the ~150 kinds of object named Anvil each gave Show Your
-- Work's Big Iron Bomb line again
local function Add(index, key, qid, text)
    local list = index[key]
    if not list then
        list = {}
        index[key] = list
    end
    local seen = false
    for _, e in ipairs(list) do
        seen = seen or (e.qid == qid and e.text == text)
    end
    if not seen then
        list[#list + 1] = { qid = qid, text = text }
    end
end

-- Who and what matters to the quests in the log, rebuilt when the character's state changes
function T.Build(state)
    byNpc, byObject, byItem, objectOf = {}, {}, {}, {}
    for qid, status in pairs(state.log) do
        local q = NS.Data.quests[qid]
        if q and status == STATUS.INCOMPLETE then
            local targets = NS.Objectives.Targets(qid)
            for i, t in ipairs(targets) do
                local step = NS.Objectives.Step(state, qid, i)
                local line = step.line
                if not step.done then
                    local text = line and line.text or t.name
                    for _, s in ipairs(NS.Objectives.Marked(step)) do
                        local note = (t.kind == OK.LOOT and s[3]) and (text .. " |cff999999(" .. s[3] .. ")|r") or text
                        if s[1] == "n" then
                            Add(byNpc, s[2], qid, note)
                        else
                            local rec = NS.Data.objects[s[2]]
                            if rec then
                                Add(byObject, rec[1], qid, note)
                                objectOf[rec[1]] = objectOf[rec[1]] or s[2]
                            end
                        end
                    end
                end
            end
            for _, o in ipairs(q[Q.ITEM_OBJECTIVES] or {}) do
                local index
                for i, t in ipairs(targets) do
                    if t.kind == OK.LOOT and t.slot == o[3] then
                        index = i
                    end
                end
                local line = index and NS.Objectives.Line(state, qid, targets, index)
                Add(byItem, o[1], qid, line and line.text or ("Needed: " .. o[2]))
            end
        elseif q and status == STATUS.COMPLETE then
            for _, npc in ipairs(q[Q.END_NPCS] or {}) do
                Add(byNpc, npc, qid, "Turn in here")
            end
            for _, obj in ipairs(q[Q.END_OBJECTS] or {}) do
                local rec = NS.Data.objects[obj]
                if rec then
                    Add(byObject, rec[1], qid, "Turn in here")
                    objectOf[rec[1]] = objectOf[rec[1]] or obj
                end
            end
        end
    end
    -- Quests the giver offers now, low-level ones too when their markers are on (Classified leaves them out
    -- otherwise). They get their title alone: its difficulty color tells low-level ones apart.
    for qid, kind in pairs(NS.MapPins.Classified()) do
        if kind == MK.AVAILABLE or kind == MK.REPEATABLE or kind == MK.LOW then
            for _, npc in ipairs(NS.Data.quests[qid][Q.START_NPCS] or {}) do
                Add(byNpc, npc, qid, "")
            end
        end
    end
end

local function Index()
    if not byNpc then
        T.Build(NS.Player.state)
    end
end

-- A tooltip's quest lines: each quest's title in its difficulty color, then its lines (none for a quest on offer)
local function AddLines(tip, list)
    local level = NS.Player.state.level
    local lastQuest
    for _, e in ipairs(list) do
        if e.qid ~= lastQuest then
            local q = NS.Data.quests[e.qid]
            local ql = NS.Markers.QuestLevel(q, level)
            local color = GetQuestDifficultyColor(ql)
            local prefix = NS.db.tooltipLevels and ("[" .. ql .. "] ") or ""
            tip:AddLine(prefix .. q[Q.NAME] .. NS.QuestBadge(e.qid), color.r, color.g, color.b)
            lastQuest = e.qid
        end
        if e.text ~= "" then
            tip:AddLine("  " .. e.text, 0.85, 0.85, 0.85)
        end
    end
end

T.AddLines = AddLines

-- 3.3.5 creature and vehicle GUIDs ("0xF130..." / "0xF150...") carry the creature ID in hex digits 7-12
function T.NpcId(guid)
    local kind = guid and guid:sub(3, 5)
    return (kind == "F13" or kind == "F15") and tonumber(guid:sub(7, 12), 16) or nil
end

-- Lines for a creature, item or object name; nil when none
function T.ForNpc(id)
    Index()
    return id and byNpc[id]
end

function T.ForItem(id)
    Index()
    local list = id and byItem[id]
    local rec = id and NS.Data.items[id]
    local starts = rec and rec[ITEM.STARTS_QUEST] or 0
    if starts ~= 0 and NS.Data.quests[starts] and NS.Availability.Status(NS.Player.state, starts) == STATUS.NONE then
        list = { { qid = starts, text = "Starts this quest" }, unpack(list or {}) }
    end
    return list
end

function T.ForObject(name)
    Index()
    return name and byObject[name]
end

local function OnUnit(tip)
    local _, unit = tip:GetUnit()
    local list = unit and NS.db.tooltips and T.ForNpc(T.NpcId(UnitGUID(unit)))
    if list then
        AddLines(tip, list)
        tip.qgpsDone = true
    end
end

-- A quest item no quest in the log lists: whether a quest still wants it ("Still needed for The Videre Elixir"), or
-- none does any more (NS.QuestItems); nil for other items and quest items QuestGPS knows no use of
T.NOT_NEEDED = "No longer needed by any quest"
T.NOT_NEEDED_COLOR = { 1, 0.6, 0.18 }
T.KEPT_COLOR = { 0.6, 0.6, 0.6 }
function T.ItemVerdict(state, id)
    local QI = NS.QuestItems
    local needed, by
    if QI.IsQuestItem(id) then
        needed, by = QI.Needed(state, id)
    end
    local q = by and NS.Data.quests[by]
    return (needed == false and T.NOT_NEEDED) or (q and ("Still needed for " .. q[Q.NAME])) or nil
end

local function OnItem(tip)
    local _, link = tip:GetItem()
    local id = link and tonumber(link:match("item:(%d+)"))
    local list = NS.db.tooltips and T.ForItem(id)
    local verdict = NS.db.tooltips and not list and id and T.ItemVerdict(NS.Player.state, id)
    if list then
        AddLines(tip, list)
        tip.qgpsDone = true
    elseif verdict then
        tip:AddLine(verdict, unpack(verdict == T.NOT_NEEDED and T.NOT_NEEDED_COLOR or T.KEPT_COLOR))
        tip.qgpsDone = true
    end
end

local LEVEL_TEXT = { above = "Above you, on level %d", below = "Below you, on level %d", other = "On level %d" }

-- Inside an instance, where an object a quest needs is from the map level the player is on, when an addon that
-- knows the instance's levels can tell (NS.AddLevelHook): "Below you, on level 4". The game's own minimap icons
-- show every level's objects alike, and an addon can't fade them, so their tooltip says it.
function T.LevelLine(name)
    Index()
    local id = name and objectOf[name]
    local rec = id and NS.Data.objects[id]
    local m
    for map in pairs(rec and rec[NS.OBJ.SPAWNS] or {}) do
        m = m or (not NS.Spawns.CONTINENTS[map] and map) or nil
    end
    local pts = m and NS.Spawns.Unpack(rec[NS.OBJ.SPAWNS][m]) or {}
    local z = pts[1] and NS.Spawns.HeightAt("o", id, m, pts[1], pts[2])
    local where, level = NS.Spawns.LevelOf(m, pts[1], pts[2], z or nil, GetCurrentMapDungeonLevel())
    return where and LEVEL_TEXT[where] and level and LEVEL_TEXT[where]:format(level) or nil
end

-- World objects show a plain tooltip with only their name, and so do the game's minimap icons
local function OnShow(tip)
    if not tip.qgpsDone and NS.db.tooltips and not tip:GetUnit() and not tip:GetItem() then
        local first = _G[tip:GetName() .. "TextLeft1"]
        local list = first and T.ForObject(first:GetText())
        if list and tip:NumLines() == 1 then
            tip.qgpsDone = true
            AddLines(tip, list)
            local level = tip:GetOwner() == Minimap and IsInInstance() and T.LevelLine(first:GetText())
            if level then
                tip:AddLine(level, 0.6, 0.8, 1)
            end
            tip:Show()
        end
    end
end

local function OnCleared(tip)
    tip.qgpsDone = nil
end

NS.On("PLAYER_LOGIN", function()
    GameTooltip:HookScript("OnTooltipSetUnit", OnUnit)
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
        tip:HookScript("OnTooltipSetItem", OnItem)
        tip:HookScript("OnTooltipCleared", OnCleared)
    end
    GameTooltip:HookScript("OnShow", OnShow)
end)

-- the lines carry the log's counts ("Stranglethorn Tiger slain: 4/10"), which change with no marker changing
local function Invalidate()
    byNpc = nil
end
NS.On("QGPS_MARKERS_CHANGED", Invalidate)
NS.On("QGPS_STATE_CHANGED", Invalidate)

NS.On("QGPS_DB_READY", function()
    if NS.db.tooltips == nil then
        NS.db.tooltips = true
    end
end)
