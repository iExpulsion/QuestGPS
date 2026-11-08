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

local registered = {}
function CreateFrame()
    local f = { scripts = {} }
    function f:RegisterEvent(e) registered[e] = true end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    return f
end
function GetAddOnMetadata() return "test" end
function hooksecurefunc() end
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) print(msg) end }

-- Results the tests check: "name<TAB>true/false"; a false line makes run.py fail
function check(name, ok, detail)
    print(name .. ":\t" .. tostring(ok and true or false) .. (detail and ("\t" .. tostring(detail)) or ""))
end
