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

-- Frames take any method call; the ones tests look at keep what they're given
local FrameMethods = {
    SetScript = function(self, k, fn) self.scripts[k] = fn end,
    Show = function(self) self.shown = true end,
    Hide = function(self) self.shown = false end,
    IsShown = function(self) return self.shown and 1 or nil end,
}
local function noop() end
local FrameMeta = { __index = function(_, k) return FrameMethods[k] or noop end }
CREATED_FRAMES = {}
FrameMethods.CreateTexture = function() return setmetatable({ scripts = {} }, FrameMeta) end
FrameMethods.GetScript = function(self, k) return self.scripts[k] end
FrameMethods.GetFrameLevel = function() return 1 end
function CreateFrame()
    local f = setmetatable({ scripts = {} }, FrameMeta)
    CREATED_FRAMES[#CREATED_FRAMES + 1] = f
    return f
end
Minimap = CreateFrame()
function GetAddOnMetadata() return "test" end
function hooksecurefunc() end
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) print(msg) end }

-- Results the tests check: "name<TAB>true/false"; a false line makes run.py fail
function check(name, ok, detail)
    print(name .. ":\t" .. tostring(ok and true or false) .. (detail and ("\t" .. tostring(detail)) or ""))
end
