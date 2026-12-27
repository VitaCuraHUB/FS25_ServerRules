-- second goal of the month: all farms together (0.18.0)
local B, U, G, C = ServerRulesBoard, ServerRulesBoardMenu, ServerRulesBoardGoal, ServerRulesBoardCommon
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "common: " .. name) end
end
local env = g_currentMission.environment
local oldMoney, oldType, oldState, oldGetFarm = g_currentMission.addMoney, MoneyType, MissionFinishState, g_farmManager.getFarmById
local paid, gone = {}, {}
g_currentMission.addMoney = function(_, amount, farmId) paid[#paid + 1] = { farmId, amount } end
MoneyType = { OTHER = { statistic = "other" }, HARVEST = { statistic = "harvestIncome" }, SHOP = { statistic = "soldVehicles" } }
MissionFinishState = { SUCCESS = 2, FAILED = 3 }
g_farmManager.getFarmById = function(_, id)
    if gone[id] then return nil end
    return { farmId = id, name = "Hof " .. id, players = { {}, {} } }
end
local function money(farmId) local n = 0 for _, p in ipairs(paid) do if p[1] == farmId then n = n + p[2] end end return n end
local function keys(out) local t = {} for _, n in ipairs(out) do t[#t + 1] = n[1] .. ":" .. n[2][1] end table.sort(t) return table.concat(t, " ") end

env.currentPeriod, env.currentYear = nil, nil
B.reset()
check("no calendar: nothing", #C.update({ 1, 2 }) == 0 and C.goal == nil)
env.currentPeriod, env.currentYear = 11, 5 -- month 71

-- needs two farms with players
G.onMoney({ farmId = 1 }, 30000, MoneyType.HARVEST)
check("one farm: no common goal", #C.update({ 1 }) == 0 and C.goal == nil and C.record(1) == nil)
check("spectators are no farm", #C.update({ 1, 0 }) == 0)
local out = C.update({ 2 })
check("second farm comes: goal for both, also when not online at the same time", keys(out) == "1:sr_common_new_sales 2:sr_common_new_sales")
check("target and bonus", C.goal.kind == "sales" and C.goal.target == 44000 and C.goal.pot == 4000)
check("sales of this month already count", C.goal.parts[1] == 30000 and C.goal.parts[2] == nil)
check("announced once", #C.update({ 1, 2 }) == 0)

-- every farm adds
G.onMoney({ farmId = 2 }, 9999, MoneyType.HARVEST)
G.onMoney({ farmId = 2 }, 50000, MoneyType.SHOP)
G.onMoney({ farmId = 1 }, -5000, MoneyType.HARVEST)
G.onMissionFinished({ farmId = 2 }, MissionFinishState.SUCCESS)
check("only sales count", C.goal.parts[2] == 9999 and C.goal.parts[1] == 30000 and #C.update({ 1, 2 }) == 0 and #paid == 0)
check("own goals are separate", G.farms[1].sales == 30000 and G.farms[2].sales == 9999)

-- record and page
local x = {}
for i, v in ipairs(C.record(2)) do x[i] = tostring(v) end
check("record: own farm first", x[1] == "Y" and x[9] == "Hof 2" and x[10] == "9999" and x[11] == "Hof 1")
B.farms[2] = { auto = {} }
local m = U.model(B.records(2, { uid = "u4", farmId = 2 }))
check("model", m.common ~= nil and m.common.progress == 39999 and m.common.share == 1000 and m.common.takesPart)
local function commonRow(list)
    for _, e in ipairs(list) do if e.key == "hof:sr:ziel:alle" then return e end end
end
local function has(e, text)
    for _, r in ipairs(e.rows) do if r[2] ~= nil and string.find(r[2] .. (r[3] or ""), text) then return true end end
    return false
end
local row = commonRow(U.entries("todo", m))
check("common goal in the block bonus", row ~= nil and row.block == "dorf" and has(row, "90 %%"))
check("no buttons for a goal", #U.buttons("todo", row, false, m) == 0)
m = U.model(B.records(3, { uid = "u9", farmId = 3 }))
check("a farm without a part sees it too", m.common ~= nil and not m.common.takesPart and #commonRow(U.entries("todo", m)).rows > 3)

-- save, restart, reached
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
check("save", B.save())
B.reset()
check("reset", C.goal == nil and next(C.seen) == nil)
B.load()
check("load", C.goal ~= nil and C.goal.kind == "sales" and C.goal.target == 44000 and C.goal.pot == 4000 and C.goal.month == 71 and C.goal.parts[1] == 30000
    and C.goal.parts[2] == 9999 and C.seen[1] == 71 and C.seen[2] == 71 and C.lastKind == "sales" and not C.goal.done)
check("nothing new after a restart", #C.update({ 1 }) == 0)
C.update({ 3 }) -- a third farm that only looks on
G.onMoney({ farmId = 2 }, 10001, MoneyType.HARVEST)
out = C.update({ 1, 3 })
check("reached: messages", keys(out) == "1:sr_common_done 2:sr_common_done 3:sr_common_doneOthers")
check("bonus by share, also for the farm that is offline", money(1) == 2400 and money(2) == 1600 and money(3) == 0 and C.wins == 1)
G.onMoney({ farmId = 2 }, 90000, MoneyType.HARVEST)
check("paid once", #C.update({ 1, 2, 3 }) == 0 and #paid == 2)
B.save(); B.reset(); B.load()
check("done is saved: no second bonus", #C.update({ 1, 2, 3 }) == 0 and #paid == 2 and C.goal.done and C.goal.paid[2] == 1600 and C.wins == 1)
m = U.model(B.records(2, { uid = "u4", farmId = 2 }))
check("page shows what the farm got", m.common.done and m.common.share == 1600)

-- next month (over the turn of the year in between): the other kind
env.currentPeriod = 12
out = C.update({ 1 })
check("month change: contracts, for all farms of the last month", C.goal.kind == "missions" and C.goal.target == 9 and C.goal.pot == 13500 and #out == 3 and not C.goal.done and next(C.goal.parts) == nil)
for _ = 1, 4 do G.onMissionFinished({ farmId = 1 }, MissionFinishState.SUCCESS) end
G.onMissionFinished({ farmId = 2 }, MissionFinishState.FAILED)
G.onMissionFinished({}, MissionFinishState.SUCCESS)
G.onMoney({ farmId = 2 }, 50000, MoneyType.HARVEST)
check("only finished contracts count", C.goal.parts[1] == 4 and C.goal.parts[2] == nil)

-- a farm is deleted: its part is gone, the goal stays for the others
G.onMissionFinished({ farmId = 3 }, MissionFinishState.SUCCESS)
G.onFarmDeleted(3)
check("deleted farm leaves nothing", C.goal.parts[3] == nil and C.seen[3] == nil)
gone[3] = true
C.goal.parts[3], C.seen[3] = 5, 72 -- deleted without a message (e.g. while the server was off)
C.update({ 1, 2 })
check("unknown farm is dropped", C.goal ~= nil and C.goal.parts[3] == nil and #C.activeFarms(72) == 2)

-- missed: costs nothing, next goal
local before = #paid
env.currentPeriod, env.currentYear = 1, 6
out = C.update({ 1, 2 })
check("missed: no money, new goal over the turn of the year", #paid == before and C.goal.month == 73 and C.goal.kind == "sales" and #out == 2 and C.wins == 1)
check("sales goal follows the last month", C.goal.target == 77000 and C.goal.pot == 4000)

-- reached just before the month ended: the bonus still comes
G.onMoney({ farmId = 1 }, 77000, MoneyType.HARVEST)
env.currentPeriod = 2
G.onMoney({ farmId = 2 }, 500, MoneyType.HARVEST)
out = C.update({ 1, 2 })
check("late bonus, sale of the new month does not count for the old goal", #paid == before + 1 and paid[#paid][1] == 1 and paid[#paid][2] == 4000
    and C.goal.month == 74 and C.goal.kind == "missions" and C.wins == 2)

-- farms that stay away
env.currentPeriod = 4
check("nobody else for two months: no common goal", #C.update({ 1 }) == 0 and C.goal == nil and C.record(1) == nil)
out = C.update({ 2 })
check("comes back: goal in the middle of the month", C.goal ~= nil and #out == 2)
G.onFarmDeleted(2)
gone[2] = true
C.update({ 1 })
check("only one farm left: goal ends", C.goal == nil)
gone = {}

-- contracts forbidden for one of two farms: sales again
local oldRoles = ServerRulesRoles
ServerRulesRoles = { getRoleOfFarm = function(id) return id == 2 and { missionsDefault = "deny", missionRules = {} } or nil end, getMode = function() return "block" end }
C.lastKind, C.goal = "sales", nil
C.update({ 1, 2 })
check("no contract goal if a farm may not take contracts", C.goal.kind == "sales")
ServerRulesRoles = oldRoles

-- small helpers get something, limits hold
check("least share", C.share({ pot = 4000, parts = { [1] = 99999, [2] = 1 } }, 2) == C.MIN_SHARE and C.share({ pot = 4000, parts = { [1] = 5 } }, 2) == 0)
G.farms[1], G.farms[2] = { sales = 5000000, salesMonth = 75, prevSales = 0 }, { sales = 5000000, salesMonth = 75, prevSales = 0 }
local goal = C.next({ 1, 2 }, 76)
C.lastKind = "missions"
goal = C.next({ 1, 2 }, 76)
check("target and bonus have limits", goal.target == C.MAX_SALES and goal.pot == C.MAX_POT)

-- off switch, messages through the cycle
ServerRules = ServerRules or {}
local oldSettings = ServerRules.settings
ServerRules.settings = { board = { enabled = true, warnings = true, goals = false } }
check("switched off", #C.update({ 1, 2 }) == 0 and C.record(1) == nil)
ServerRules.settings = oldSettings
B.reset()
CONN.anna.events, CONN.carl.events = {}, {}
for _ = 1, 10 do B.update(1000) end
local function got(conn) for _, e in ipairs(conn.events) do if e.message ~= nil and e.message[1]:find("sr_common_new") ~= nil then return true end end return false end
check("both farms are told", got(CONN.anna) and got(CONN.carl) and not B.failed)

-- buying animals and selling them again is no sale
do
    G.farms[1] = { sales = 0 }
    G.onMoney({ farmId = 1 }, 30000, MoneyType.HARVEST)
    G.onMoney({ farmId = 1 }, -20000, { statistic = "newAnimalsCost" })
    G.onMoney({ farmId = 1 }, 20000, { statistic = "soldAnimals" })
    check("bought animals are deducted from the sales goal", G.farms[1].sales == 30000)
    G.onMoney({ farmId = 1 }, -90000, { statistic = "newAnimalsCost" })
    check("never below zero", G.farms[1].sales == 0)
    -- the usual order: buy first, then sell
    G.onMoney({ farmId = 1 }, 50000, { statistic = "soldAnimals" })
    check("sales cover the animals bought before", G.farms[1].sales == 0 and G.farms[1].bought == 10000)
    G.onMoney({ farmId = 1 }, 25000, MoneyType.HARVEST)
    check("only the rest counts", G.farms[1].sales == 15000 and G.farms[1].bought == 0)
    -- the common goal gets the same amounts: no share below zero, nobody gets more than the pot
    local oldGoal = C.goal
    C.goal = { kind = "sales", month = G.month(), target = 100000, pot = 5000, done = false, parts = {}, paid = {} }
    G.farms[1], G.farms[2] = { sales = 0 }, { sales = 0 }
    G.onMoney({ farmId = 2 }, -80000, { statistic = "newAnimalsCost" })
    G.onMoney({ farmId = 1 }, 180000, MoneyType.HARVEST)
    check("common goal: buying animals takes nothing from the others", (C.goal.parts[2] or 0) == 0 and C.goal.parts[1] == 180000 and C.share(C.goal, 1) == 5000)
    C.goal = oldGoal
end

g_currentMission.addMoney, MoneyType, MissionFinishState, g_farmManager.getFarmById = oldMoney, oldType, oldState, oldGetFarm
env.currentPeriod, env.currentYear = nil, nil
B.reset()
