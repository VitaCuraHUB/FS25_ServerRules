-- goal of the month
local B, D, U, G = ServerRulesBoard, ServerRulesBoardData, ServerRulesBoardMenu, ServerRulesBoardGoal
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "goal: " .. name) end
end
local env = g_currentMission.environment
local paid = {}
local oldMoney, oldType, oldState = g_currentMission.addMoney, MoneyType, MissionFinishState
g_currentMission.addMoney = function(_, amount, farmId, mt) paid[#paid + 1] = { amount, farmId, mt } end
MoneyType = { OTHER = { statistic = "other" }, HARVEST = { statistic = "harvestIncome" }, SHOP = { statistic = "soldVehicles" } }
MissionFinishState = { SUCCESS = 2, FAILED = 3 }
local function prod(state) return { state = state } end
local function field(area) return { area = area } end

env.currentPeriod, env.currentYear = nil, nil
B.reset()
check("no calendar: no goal", #G.update(1, {}) == 0 and G.record(1) == nil)

env.currentPeriod, env.currentYear = 12, 5
-- which goals fit
local o = G.options(1, {}, 0)
check("new farm: contracts only", o.missions ~= nil and o.sales == nil and o.factories == nil)
o = G.options(1, { productions = { prod("running"), prod("missing"), prod("off"), prod("off"), prod("off") }, fields = { field(2) } }, 0)
check("factories: three more", o.factories[1] == 4 and o.factories[2] == 7500)
check("first sales goal by area", o.sales[1] == 30000 and o.sales[2] == 2000)
check("sales goal by last month", G.options(1, { fields = { field(1) } }, 100000).sales[1] == 120000)
check("sales goal has limits", G.options(1, { fields = { field(1) } }, 5000000).sales[1] == 400000 and G.options(1, { fields = { field(1) } }, 5000000).sales[2] == 20000)
check("all factories running: no such goal", G.options(1, { productions = { prod("running"), prod("running") } }, 0).factories == nil)

-- contracts
local msg = G.update(1, {})
local g = G.farms[1]
check("new goal is announced once", #msg == 1 and msg[1][1] == "sr_goal_new_missions" and #G.update(1, {}) == 0)
G.onMissionFinished({ farmId = 1 }, MissionFinishState.FAILED)
G.onMissionFinished({ farmId = 2 }, MissionFinishState.SUCCESS)
G.onMissionFinished({}, MissionFinishState.SUCCESS)
check("only own successful contracts count", g.progress == 0)
for _ = 1, g.target do G.onMissionFinished({ farmId = 1 }, MissionFinishState.SUCCESS) end
msg = G.update(1, {})
check("reached and paid once", #msg == 1 and msg[1][1] == "sr_goal_done" and #paid == 1 and paid[1][1] == g.reward and paid[1][2] == 1)
G.onMissionFinished({ farmId = 1 }, MissionFinishState.SUCCESS)
check("no second bonus", #G.update(1, {}) == 0 and #paid == 1 and g.wins == 1 and g.streak == 1)

-- income of the month, also before the first look at a farm
G.onMoney({ farmId = 1 }, 50000, MoneyType.HARVEST)
G.onMoney({ farmId = 1 }, 9000, MoneyType.SHOP)
G.onMoney({ farmId = 1 }, -700, MoneyType.HARVEST)
G.onMoney({ farmId = 1 }, 700, nil)
G.onMoney({ farmId = 3 }, 1000, MoneyType.HARVEST)
check("sales of the month", g.sales == 50000 and G.farms[3].sales == 1000 and G.record(3) == nil)

-- next month (over the turn of the year): other kind, sales by last month
env.currentPeriod, env.currentYear = 1, 6
msg = G.update(1, { fields = { field(2) } })
g = G.farms[1]
check("month change brings another goal", msg[1][1] == "sr_goal_new_sales" and g.target == 60000 and g.reward == 3000 and g.streak == 1 and g.sales == 0)
G.onMoney({ farmId = 1 }, 59999.7, MoneyType.HARVEST)
check("not yet", #G.update(1, {}) == 0 and not g.done)
local rec = { G.record(1) }
check("record", rec[1] == "Z" and rec[2] == "sales" and rec[4] == 59999)

-- save and load
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
check("save", B.save())
B.reset()
B.load()
g = G.farms[1]
check("load", g ~= nil and g.kind == "sales" and g.target == 60000 and g.reward == 3000 and g.progress == 60000 and g.month == 73 and g.wins == 1 and g.streak == 1 and not g.done)
check("load without goal kind", G.farms[3] ~= nil and G.farms[3].kind == nil and G.farms[3].sales == 1000)
msg = G.update(1, {})
check("reached after loading", msg[1][1] == "sr_goal_done" and paid[2][1] == 3000 and g.wins == 2 and g.streak == 2)
B.save(); B.reset(); B.load()
check("saved as done: no second bonus", #G.update(1, {}) == 0 and #paid == 2 and G.farms[1].done)

-- factories; a month without a success ends the row
env.currentPeriod = 2
G.farms[1].kind = "sales"
local snap = { productions = { prod("missing"), prod("off") } }
for _ = 1, 30 do G.update(1, snap); if G.farms[1].kind ~= "factories" then G.farms[1].month = 0; G.farms[1].kind = "missions" end end
g = G.farms[1]
check("factories goal", g.kind == "factories" and g.target == 2)
G.update(1, { productions = { prod("running"), prod("off") } })
check("progress goes up and down", g.progress == 1 and #G.update(1, snap) == 0 and g.progress == 0)
env.currentPeriod = 3
G.update(1, snap)
check("missed month: row ends, wins stay", G.farms[1].streak == 0 and G.farms[1].wins == 2)

-- reached just before the month ended: bonus and row are not lost
env.currentPeriod = 4
G.farms[1] = { month = 75, kind = "missions", target = 3, progress = 3, reward = 4500, done = false, wins = 2, streak = 1, sales = 0 }
local before = #paid
msg = G.update(1, { fields = { field(2) } })
check("late bonus", #paid == before + 1 and paid[#paid][1] == 4500 and msg[1][1] == "sr_goal_done" and msg[2][1]:find("sr_goal_new") ~= nil)
check("late bonus keeps the row", G.farms[1].wins == 3 and G.farms[1].streak == 2 and not G.farms[1].done and #G.update(1, { fields = { field(2) } }) == 0)
-- nobody online for months: sales of one month only, nothing of a later month counts for the old goal
G.farms[1] = { month = 76, kind = "sales", target = 90000, progress = 10000, reward = 4500, done = false, wins = 0, streak = 0, sales = 10000, salesMonth = 76 }
env.currentPeriod = 5
G.onMoney({ farmId = 1 }, 80000, MoneyType.HARVEST)
env.currentPeriod = 6
G.onMoney({ farmId = 1 }, 30000, MoneyType.HARVEST)
g = G.farms[1]
check("sales per month", g.progress == 10000 and g.sales == 30000 and g.prevSales == 80000)
before = #paid
G.update(1, { fields = { field(2) } })
check("old goal missed, new month starts with its own sales", #paid == before and G.farms[1].sales == 30000 and G.farms[1].prevSales == 80000)
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked = true, false
B.save(); B.reset(); B.load()
check("months of the sales are saved", G.farms[1].salesMonth == 78 and G.farms[1].prevSales == 80000)
-- contracts forbidden by the role
local oldRoles = ServerRulesRoles
ServerRulesRoles = { getRoleOfFarm = function() return { missionsDefault = "deny", missionRules = {} } end, getMode = function() return "block" end }
check("no contract goal for a farm without contracts", G.options(1, {}, 0).missions == nil)
G.farms[1] = nil
check("nothing fits: no goal, no message", #G.update(1, {}) == 0 and G.record(1) == nil and #G.update(1, {}) == 0)
ServerRulesRoles.getRoleOfFarm = function() return { missionsDefault = "deny", missionRules = { { action = "allow", type = "harvest" } } } end
check("one kind of contract allowed", G.options(1, {}, 0).missions ~= nil)
ServerRulesRoles = oldRoles
check("a factory with one running recipe counts", G.options(1, { productions = { { state = "missing", anyRunning = true }, prod("off") } }, 0).factories[1] == 2 and G.options(1, { productions = { { state = "missing", anyRunning = true }, prod("off") } }, 0).factories[2] == 2500)
-- deleted farm
G.farms[7], B.custom[7], B.claims[7] = { sales = 5 }, { { id = "c1" } }, { x = {} }
G.onFarmDeleted(7)
check("deleted farm leaves nothing", G.farms[7] == nil and B.custom[7] == nil and B.claims[7] == nil)
env.currentPeriod = 3

-- display
G.farms[1] = { month = 75, kind = "sales", target = 45000, progress = 12000, reward = 2500, wins = 2, streak = 2, sales = 0 }
B.farms[1] = D.collect(1)
local user = { uid = "u2", farmId = 1, name = "Anna" }
local m = U.model(B.records(1, user))
check("model", m.goal ~= nil and m.goal.target == 45000 and m.goal.progress == 12000 and not m.goal.done)
local list = U.entries("todo", m)
check("first entry of the page", list[1].header and list[1].title == "sr_goal_group" and list[2].key == "goal" and list[2].rows[1][3]:find("26 %%") ~= nil)
check("no task buttons on the goal", #U.buttons("todo", list[2], false, m) == 1)
ServerRules = ServerRules or {}
local oldSettings = ServerRules.settings
ServerRules.settings = { board = { enabled = true, warnings = true, goals = false } }
check("switched off", G.record(1) == nil and #G.update(1, {}) == 0)
ServerRules.settings = oldSettings
CONN.anna.events = {}
env.currentPeriod = 4
B.refreshFarm(1)
local note = false
for _, e in ipairs(CONN.anna.events) do if e.message ~= nil and e.message[1]:find("sr_goal_new") ~= nil then note = true end end
check("message reaches the players", note)
g_currentMission.addMoney, MoneyType, MissionFinishState = oldMoney, oldType, oldState
env.currentPeriod, env.currentYear = nil, nil
B.reset()
