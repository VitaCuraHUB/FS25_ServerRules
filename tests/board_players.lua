-- "Unser Hof" with six players on two farms: contention, notices and states only to the own farm, leaving
local B = ServerRulesBoard
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end
local oldUsers, oldFarms, oldSettings = USERS, g_farmManager.getFarmByUserId, ServerRules and ServerRules.settings
ServerRules = ServerRules or {}
ServerRules.settings = { board = { enabled = true, warnings = true, goals = false } }
local conns, users, farmOf = {}, {}, {}
for i = 1, 6 do
    local c = { events = {}, sendEvent = function(self, e) table.insert(self.events, e) end, getIsServer = function() return false end }
    conns[i], farmOf[20 + i] = c, i <= 3 and 1 or 2
    users[i] = { getId = function() return 20 + i end, getUniqueUserId = function() return "six" .. i end, getNickname = function() return "P" .. i end,
        getConnection = function() return c end, getIsMasterUser = function() return false end }
end
USERS = users
g_farmManager.getFarmByUserId = function(_, id) return { farmId = farmOf[id], isUserFarmManager = function() return false end } end
B.reset()
local oldCarry = ServerRulesHandCarry
ServerRulesHandCarry = ServerRulesHandCarry or { DEFAULT_MAX_MASS = 500 }
local function clear() for i = 1, 6 do conns[i].events = {} end; B.sent = {} end
local function notes(i) local n = 0 for _, e in ipairs(conns[i].events) do if e.message ~= nil then n = n + 1 end end return n end
local function states(i) local n, farm = 0, nil for _, e in ipairs(conns[i].events) do if e.records ~= nil then n, farm = n + 1, e.farmId end end return n, farm end

clear()
B.handle(conns[1], "add", "", "Zaun")
B.handle(conns[4], "add", "", "Stall")
local id1, id2 = B.custom[1][1].id, B.custom[2][1].id
check("six: every farm has its own task", id1 ~= id2 and #B.custom[1] == 1 and #B.custom[2] == 1)
clear()
for i = 1, 6 do B.handle(conns[i], "claim", id1, "") end
check("six: the first one gets the task", B.claims[1][id1].name == "P1")
check("six: the other farm cannot take it", B.claims[2] == nil or B.claims[2][id1] == nil)
check("six: the two others are told once", notes(2) == 1 and notes(3) == 1 and notes(1) == 0)
check("six: nobody on the other farm is told", notes(4) + notes(5) + notes(6) == 0)
local own = true
for i = 1, 6 do
    local n, farm = states(i)
    if n > 0 and farm ~= farmOf[20 + i] then own = false end
end
check("six: states only of the own farm", own)
check("six: the losers get the true state back", states(2) >= 1 and states(3) >= 1)
B.handle(conns[2], "release", id1, "")
B.handle(conns[2], "delete", id1, "")
check("six: not mine, not my task: nothing changes", B.claims[1][id1].name == "P1" and #B.custom[1] == 1)
-- player 1 moves to the other farm: the promise on farm 1 is freed, nothing of farm 1 reaches him any more
farmOf[21] = 2
B.dropAbsentClaims(B.users())
check("six: switching farms frees the task", B.claims[1][id1] == nil)
clear()
B.handle(conns[2], "claim", id1, "")
check("six: nothing of the old farm after switching", notes(1) == 0 and select(1, states(1)) == 0)
USERS = { users[1], users[4], users[5], users[6] }
B.dropAbsentClaims(B.users())
check("six: claim of a player who left is freed", B.claims[1][id1] == nil)

USERS, g_farmManager.getFarmByUserId, ServerRules.settings = oldUsers, oldFarms, oldSettings
B.reset()
ServerRulesHandCarry = oldCarry
