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
check("new goal is announced once", #msg == 1 and msg[1][1] == "sr_goal_newAll" and msg[1][2]:find("^missions:") ~= nil and #G.update(1, {}) == 0)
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
check("month change brings another goal", msg[1][1] == "sr_goal_newAll" and msg[1][2] == "sales:60000" and g.target == 60000 and g.reward == 3000 and g.streak == 1 and g.sales == 0)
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
local at, row
for i, e in ipairs(list) do
    if e.header and e.title == "sr_today_bonus" then at = i end
    if e.key == "hof:sr:ziel:1" then row = e end
end
local progress = false
for _, r in ipairs(row ~= nil and row.rows or {}) do progress = progress or r[3] ~= nil and r[3]:find("26 %%") ~= nil end
check("goal of the farm in the block bonus", at ~= nil and list[at + 1] == row and progress and row.right == "sr_goal_money")
check("no task buttons on the goal", #U.buttons("todo", row, false, m) == 0)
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

---------------------------------------------------------------------------------------------------
-- side goals and special task of the winter
B.reset()
paid = {}
local oldManager, oldGoalRoles = g_missionManager, ServerRulesRoles
ServerRulesRoles = nil
local function job(name, farmId) return { farmId = farmId or 1, type = { name = name } } end
local rich = { fields = { field(2) }, productions = { prod("off"), prod("off") }, stables = { {} } }
local function kinds(list) local t = {} for _, e in ipairs(list or {}) do t[#t + 1] = e.kind end return table.concat(t, ",") end
local function sum(list) local s = 0 for _, e in ipairs(list or {}) do s = s + e.reward end return s end
local function has(list, kind) for _, k in ipairs(list) do if k == kind then return true end end return false end

g_missionManager = { missions = {} }
env.currentPeriod, env.currentYear = 11, 7
check("no forest contract: not offered", not has(G.sideOptions(1, rich, 11, "sales"), "forest"))
g_missionManager = { missions = { job("treeTransportMission", 0) } }
check("forest contract offered", has(G.sideOptions(1, rich, 11, "sales"), "forest"))
local bare = G.sideOptions(1, {}, 6, "missions")
check("nothing that cannot be done", #bare == 2 and bare[1] == "forest" and bare[2] == "variety")
check("no pair next to the contract goal", not has(G.sideOptions(1, rich, 6, "missions"), "pair") and has(G.sideOptions(1, rich, 6, "sales"), "pair"))
check("seasons", not has(G.sideOptions(1, rich, 6, "sales"), "wood") and not has(G.sideOptions(1, rich, 11, "sales"), "variety") and not has(G.sideOptions(1, rich, 2, "sales"), "bales"))

-- caps, winter task only in periods 10 to 12 and once a winter, fixed choice
local capped, onlyWinter, oncePerWinter, fixed, distinct, two = true, true, true, true, true, true
for farmId = 1, 6 do
    for year = 1, 4 do
        local specials, f = 0, { wins = 0 }
        for period = 1, 12 do
            env.currentPeriod, env.currentYear = period, year
            local month = year * 12 + period
            local list = G.nextExtra(farmId, f, rich, month)
            local special = false
            for _, e in ipairs(list) do if G.SIDE[e.kind].special then special = true; specials = specials + 1 end end
            if special and period < 10 then onlyWinter = false end
            if sum(list) > (special and 4500 or 3000) then capped = false end
            if #list ~= 2 then two = false end
            if #list == 2 and list[1].kind == list[2].kind then distinct = false end
            local again = G.nextExtra(farmId, { wins = 0, sonderJahr = special and 0 or f.sonderJahr }, rich, month)
            if kinds(again) ~= kinds(list) then fixed = false end
        end
        if specials ~= 1 then oncePerWinter = false end
    end
end
check("side goals: at most 3000, with special task 4500", capped)
check("special task only in winter", onlyWinter)
check("special task once per winter", oncePerWinter)
check("same farm and month: same choice", fixed)
check("two different side goals", two and distinct)

-- every winter month has something around wood (or own products), and the years differ
local winterWork, tasks, months = true, {}, {}
for year = 1, 12 do
    local f = { wins = 0 }
    for period = 1, 12 do
        env.currentPeriod, env.currentYear = period, year
        local list = G.nextExtra(1, f, rich, year * 12 + period)
        local any = false
        for _, e in ipairs(list) do
            any = any or e.kind == "wood" or e.kind == "forest" or e.kind == "products" or e.kind == "winterwood"
            if G.SIDE[e.kind].special then tasks[e.kind] = true end
        end
        if period >= 10 and not any then winterWork = false end
        months[period] = months[period] or {}
        months[period][kinds(list)] = true
    end
end
check("every winter month: work with wood or own products", winterWork)
check("both special tasks come up over the years", tasks.winterjobs and tasks.winterwood)
local varied = 0
for period = 1, 12 do
    local n = 0
    for _ in pairs(months[period]) do n = n + 1 end
    if n >= 2 then varied = varied + 1 end
end
check("the same month differs between the years", varied == 12)

-- savegame from before: mid month, main goal running
B.reset()
paid = {}
env.currentPeriod, env.currentYear = 6, 8
G.farms[1] = { month = 102, kind = "sales", target = 90000, progress = 100, reward = 4500, done = false, wins = 1, streak = 0, sales = 100, salesMonth = 102 }
local m1 = G.update(1, rich)
local f = G.farms[1]
check("old savegame gets side goals at once", #m1 == 1 and m1[1][1] == "sr_goal_newAll" and #m1[1] == 3 and #f.extra == 2)
check("running main goal stays", f.target == 90000 and f.reward == 4500 and f.progress == 100)
check("only once", #G.update(1, rich) == 0)
check("one text for all goals", G.newText(m1[1]):find("sr_goal_newMany") ~= nil)

-- counting and paying, two farms apart
env.currentPeriod = 11
f.extra, f.extraMonth = { { kind = "wood", target = 5000, progress = 0, reward = 1500, done = false }, { kind = "animals", target = 5000, progress = 0, reward = 1000, done = false } }, 107
f.month, f.count = 107, nil
G.farms[2] = { month = 107, kind = "sales", target = 90000, progress = 0, reward = 4500, done = false, wins = 0, streak = 0, sales = 0, extraMonth = 107,
    extra = { { kind = "wood", target = 5000, progress = 0, reward = 1500, done = false }, { kind = "forest", target = 1, progress = 0, reward = 1500, done = false } } }
MoneyType.WOOD = { statistic = "soldWood" }
MoneyType.ANIMALS = { statistic = "soldAnimals" }
MoneyType.BUY = { statistic = "newAnimalsCost" }
MoneyType.MILK = { statistic = "soldMilk" }
G.onMoney({ farmId = 1 }, 6000, MoneyType.WOOD)
G.onMoney({ farmId = 1 }, -10000, MoneyType.BUY)
G.onMoney({ farmId = 1 }, 8000, MoneyType.ANIMALS)
check("bought animals are deducted", f.extra[2].progress == 0)
G.onMoney({ farmId = 1 }, 1500, MoneyType.MILK)
check("milk counts", f.extra[2].progress == 1500)
check("other farm untouched", G.farms[2].extra[1].progress == 0)
paid = {}
local m2 = G.update(1, rich)
check("side goal paid", #m2 == 1 and m2[1][1] == "sr_goal_done" and #paid == 1 and paid[1][1] == 1500 and paid[1][2] == 1)
check("paid once", #G.update(1, rich) == 0 and #paid == 1)
G.onMissionFinished(job("plowMission", 2), MissionFinishState.SUCCESS)
check("plowing is no forest work", G.farms[2].extra[2].progress == 0)
G.onMissionFinished(job("deadwoodMission", 2), MissionFinishState.SUCCESS)
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
B.save(); B.reset(); B.load()
check("side goals are saved", kinds(G.farms[1].extra) == "wood,animals" and G.farms[1].extra[1].done and G.farms[1].extra[2].progress == 1500 and G.farms[1].extraMonth == 107)
check("counters are saved", G.farms[1].count.milk == 1500 and G.farms[1].count.stock == -2000 and G.farms[2].jobKinds.deadwoodMission and G.farms[2].count.jobs == 2)
check("no second payment after loading", #G.update(1, rich) == 0 and #paid == 1)
local m3 = G.update(2, rich)
check("forest contract paid to its farm", #m3 == 1 and #paid == 2 and paid[2][1] == 1500 and paid[2][2] == 2)
G.onMoney({ farmId = 1 }, 3500, MoneyType.MILK)
check("progress goes on after loading", G.farms[1].extra[2].progress == 5000 and #G.update(1, rich) == 1 and #paid == 3)

-- reached just before the month ended; special task counts as a win
G.farms[1] = { month = 107, kind = "sales", target = 90000, progress = 0, reward = 4500, done = false, wins = 2, streak = 0, sales = 0, extraMonth = 107,
    extra = { { kind = "winterjobs", target = 3, progress = 3, reward = 3000, done = false } } }
env.currentPeriod = 12
paid = {}
local m4 = G.update(1, rich)
check("late side bonus", #paid == 1 and paid[1][1] == 3000 and m4[1][1] == "sr_goal_done" and G.farms[1].wins == 3 and G.farms[1].extraMonth == 108)

-- network and menu, joining in the middle of a month and changing the farm
B.farms[1] = D.collect(1)
G.farms[1] = { month = 108, kind = "sales", target = 45000, progress = 0, reward = 2500, done = false, wins = 0, streak = 0, sales = 0, extraMonth = 108,
    extra = { { kind = "wood", target = 5000, progress = 1200, reward = 1500, done = false }, { kind = "winterwood", target = 12000, progress = 0, reward = 3000, done = false } } }
local model = U.model(B.records(1, user))
check("records of the side goals", model.sideGoals ~= nil and #model.sideGoals == 2 and model.sideGoals[1].progress == 1200)
local l = U.entries("todo", model)
local at
for i, e in ipairs(l) do
    if e.header and e.title == "sr_today_bonus" then at = i break end
end
check("own entries in one block", at ~= nil and l[at + 1].key == "hof:sr:ziel:1" and l[at + 2].key == "hof:sr:ziel:2:wood" and l[at + 3].key == "hof:sr:ziel:3:winterwood")
check("special task has its own title", l[at + 3].title:find("sr_goal_special", 1, true) ~= nil and l[at + 2].title:find("sr_goal_wood", 1, true) ~= nil)
check("side of the goal in front", l[at + 2].title:find("sr_today_revier_feld", 1, true) == 1)
check("other farm sees only its own", U.model(B.records(2, { uid = "u3", farmId = 2, name = "Ben" })).sideGoals == nil or #G.sideRecords(2) == #(G.farms[2] and G.farms[2].extra or {}))
env.currentPeriod = 1
env.currentYear = 9
check("no side goals of an old month", #G.sideRecords(1) == 0)
MoneyType.WOOD, MoneyType.ANIMALS, MoneyType.BUY, MoneyType.MILK = nil, nil, nil, nil
g_missionManager, ServerRulesRoles = oldManager, oldGoalRoles
g_currentMission.addMoney, MoneyType, MissionFinishState = oldMoney, oldType, oldState
env.currentPeriod, env.currentYear = nil, nil
B.reset()

---------------------------------------------------------------------------------------------------
-- stones, garden, honey and fish: only with the good or a building, counted in litres sold
do
    local oldType2 = MoneyType
    MoneyType = { OTHER = { statistic = "other" } }
    local oldFills, oldPlaceables, oldVehicles, oldRoles2, oldMission = g_fillTypeManager, g_currentMission.placeableSystem.placeables,
        g_currentMission.vehicleSystem.vehicles, ServerRulesRoles, g_missionManager
    ServerRulesRoles, g_missionManager = nil, { missions = {} }
    local names = { "STONE", "LETTUCE", "HONEY", "FISH", "WHEAT" }
    g_fillTypeManager = { getFillTypeByIndex = function(_, i) return names[i] and { index = i, name = names[i] } or nil end }
    g_currentMission.placeableSystem.placeables, g_currentMission.vehicleSystem.vehicles = {}, {}
    local function only(kinds_) local t = {} for _, k in ipairs(G.sideOptions(1, kinds_, 6, "sales")) do t[k] = true end return t end
    local o = only({})
    check("nothing owned: no stone, garden, honey or fish", not o.stone and not o.garden and not o.honey and not o.fish)
    check("stones on a field", only({ fields = { { stones = true } } }).stone == true)
    local function making(ft) return { productions = { { recipes = { { outputs = { { ft = ft } } } } } } } end
    check("greenhouse and fish farm", only(making(2)).garden == true and only(making(4)).fish == true and not only(making(5)).garden)
    g_currentMission.placeableSystem.placeables = { { spec_beehive = {}, getOwnerFarmId = function() return 1 end } }
    check("beehive of the farm", only({}).honey == true)
    g_currentMission.placeableSystem.placeables = { { spec_beehive = {}, getOwnerFarmId = function() return 2 end },
        { spec_silo = { storages = { { fillLevels = { [1] = 900 } } } }, getOwnerFarmId = function() return 1 end } }
    o = only({})
    check("other farm's hive does not count, stones in the silo do", not o.honey and o.stone == true)
    g_currentMission.placeableSystem.placeables = {}

    B.reset()
    paid = {}
    g_currentMission.addMoney = function(_, amount, farmId) paid[#paid + 1] = { amount, farmId } end
    env.currentPeriod, env.currentYear = 6, 1
    G.farms[1] = { month = 18, extraMonth = 18, wins = 0, extra = { { kind = "honey", target = 300, progress = 0, reward = 2000, done = false } } }
    G.onSold(1, 3, 200)
    check("litres of honey count", G.farms[1].extra[1].progress == 200)
    G.onSold(1, 5, 500); G.onSold(1, 3, -5); G.onSold(0, 3, 100)
    check("other goods, nothing and no farm do not count", G.farms[1].extra[1].progress == 200)
    local seen = {}
    local result = G.sellFillType({}, function(_, farmId, liters) seen = { farmId, liters } return 42, nil, "x" end, 1, 150, 3)
    local a, b, c = G.sellFillType({}, function() return 42, nil, "x" end, 1, 0, 3)
    check("the sale of the game keeps its result", result == 42 and a == 42 and b == nil and c == "x" and seen[1] == 1 and seen[2] == 150)
    check("counted through the hook", G.farms[1].count.honey == 350)
    G.update(1, {})
    check("goal paid once", #paid == 1 and paid[1][1] == 2000 and G.farms[1].extra ~= nil)
    g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
    B.loaded, B.blocked, B.source = true, false, nil
    B.save(); B.reset(); B.load()
    check("new counters are saved", G.farms[1].count.honey == 350 and G.farms[1].count.stone == 0)
    -- a savegame of 0.23.0 without the new counters
    writeFile(TMP .. "/tempsavegame/serverRules-board.xml", '<serverRulesBoard version="1" nextId="1"><goal farmId="1" month="18" target="3" reward="4500" wins="0" streak="0" salesMonth="18" bought="0" kind="missions" progress="1" sales="0" prevSales="0" done="false" extraMonth="18"><extra kind="wood" target="5000" reward="1500" progress="100" done="false"/><count month="18" wood="100" products="0" milk="0" stock="0" bales="0" jobs="1" forest="0" kinds=""/></goal></serverRulesBoard>')
    B.reset(); B.load()
    check("old savegame: new counters at zero, goals unchanged", G.farms[1].count.honey == 0 and G.farms[1].count.wood == 100 and G.farms[1].extra[1].kind == "wood" and G.farms[1].extra[1].progress == 100 and G.farms[1].progress == 1)
    g_currentMission.addMoney, MoneyType = oldMoney, oldType2
    g_fillTypeManager, g_currentMission.placeableSystem.placeables, g_currentMission.vehicleSystem.vehicles = oldFills, oldPlaceables, oldVehicles
    ServerRulesRoles, g_missionManager = oldRoles2, oldMission
    env.currentPeriod, env.currentYear = nil, nil
    B.reset()
end
