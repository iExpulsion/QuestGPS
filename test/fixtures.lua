-- Availability rules on made-up quests, one per server rule: exclusive groups, all-of groups,
-- quests that need another one active, breadcrumbs, repeatables, dailies, conditions, timed quests,
-- world events and maximum reputation.

local A, R, S, Q, QF = NS.Availability, NS.Availability.REASON, NS.STATUS, NS.Q, NS.QF

local function Quest(fields)
    local q = { "Test", 1, 1, 0, 0, 0, 0, 0, { 1 } }
    for k, v in pairs(fields) do
        q[Q[k]] = v
    end
    return q
end

local quests = NS.Data.quests
local base = 900000
local function id(n) return base + n end

quests[id(1)] = Quest({ EXCLUSIVE = 5 })
quests[id(2)] = Quest({ EXCLUSIVE = 5 })
quests[id(3)] = Quest({ EXCLUSIVE = -7 })
quests[id(4)] = Quest({ EXCLUSIVE = -7 })
quests[id(5)] = Quest({ PREV = { id(3) } })
quests[id(10)] = Quest({})
quests[id(6)] = Quest({ PREV = { -id(10) } })
quests[id(20)] = Quest({})
quests[id(7)] = Quest({ BREADCRUMB_FOR = id(20) })
quests[id(8)] = Quest({ FLAGS = QF.REPEATABLE })
quests[id(9)] = Quest({ FLAGS = QF.DAILY + QF.REPEATABLE })
quests[id(30)] = Quest({})
quests[id(11)] = Quest({ CONDITIONS = { { { 8, id(30), 0, 0 } }, { { 15, 2, 0, 0 } } } })
quests[id(12)] = Quest({ CONDITIONS = { { { 8, id(30), 0, 1 } } } })
quests[id(13)] = Quest({ CONDITIONS = { { { 0 } } } })
quests[id(14)] = Quest({ FLAGS = QF.TIMED })
quests[id(15)] = Quest({ FLAGS = QF.TIMED })
quests[id(16)] = Quest({ EVENT = 12 })
quests[id(17)] = Quest({ MAX_REP = { 72, 3000 } })
A.Reset()

local function Char(rewarded, log, extra)
    local s = {
        level = 10, race = NS.RACE_BIT.Human, class = NS.CLASS_BIT.WARRIOR,
        rewarded = rewarded or {}, log = log or {}, skills = {}, rep = {}, events = {}, dailyDone = {},
    }
    for k, v in pairs(extra or {}) do
        s[k] = v
    end
    return s
end

local function Expect(name, state, n, wantOk, wantReason)
    local ok, reason = A.CanTake(state, id(n))
    check(name, ok == wantOk and reason == wantReason, tostring(reason))
end

-- One of an exclusive group: holding or finishing one closes the other
Expect("exclusive open", Char(), 2, true, nil)
Expect("exclusive held", Char(nil, { [id(1)] = S.INCOMPLETE }), 2, false, R.EXCLUSIVE)
Expect("exclusive done", Char({ [id(1)] = true }), 2, false, R.EXCLUSIVE)
-- All of a negative group: the follow-up needs every member turned in
Expect("all-of group partly done", Char({ [id(3)] = true }), 5, false, R.PREVIOUS)
Expect("all-of group done", Char({ [id(3)] = true, [id(4)] = true }), 5, true, nil)
-- A negative previous quest must be active, not done
Expect("needs active quest", Char(), 6, false, R.PREVIOUS)
Expect("active quest held", Char(nil, { [id(10)] = S.INCOMPLETE }), 6, true, nil)
-- Breadcrumbs close once their target is taken, and the target waits while the breadcrumb is held
Expect("breadcrumb after target", Char(nil, { [id(20)] = S.INCOMPLETE }), 7, false, R.BREADCRUMB)
Expect("target while breadcrumb held", Char(nil, { [id(7)] = S.INCOMPLETE }), 20, false, R.BREADCRUMB)
-- Repeatables can be taken again; dailies not until the reset
Expect("repeatable again", Char({ [id(8)] = true }), 8, true, nil)
Expect("daily done today", Char(nil, nil, { dailyDone = { [id(9)] = true } }), 9, false, R.PERIOD)
-- Condition groups are alternatives; negative conditions flip
Expect("conditions none met", Char(), 11, false, R.CONDITIONS)
Expect("conditions first group", Char({ [id(30)] = true }), 11, true, nil)
Expect("conditions second group", Char(nil, nil, { class = NS.CLASS_BIT.PALADIN }), 11, true, nil)
Expect("negative condition", Char({ [id(30)] = true }), 12, false, R.CONDITIONS)
-- A condition the client can't check passes
Expect("unknown condition", Char(), 13, true, nil)
-- One timed quest at a time
Expect("second timed quest", Char(nil, { [id(14)] = S.INCOMPLETE }), 15, false, R.TIMED)
-- World event quests need their event
Expect("event off", Char(), 16, false, R.EVENT)
Expect("event on", Char(nil, nil, { events = { [12] = true } }), 16, true, nil)
-- Maximum reputation
Expect("rep under max", Char(nil, nil, { rep = { [72] = 2999 } }), 17, true, nil)
Expect("rep at max", Char(nil, nil, { rep = { [72] = 3000 } }), 17, false, R.REPUTATION)
