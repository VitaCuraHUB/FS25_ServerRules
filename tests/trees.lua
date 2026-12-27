-- Planted trees grow faster: factor, shortest total time, trees that are growing, everything back on reset
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local T = ServerRulesTrees
local function near(a, b) return math.abs(a - b) < 1e-6 end
check(near(T.hours(300, 6, 3, 432), 100), "aspen: 1800 hours become 600")
check(near(T.hours(114, 5, 3, 432) * 5, 432), "oak: not below the shortest total time")
check(near(T.hours(60, 5, 3, 432), 60), "a species quicker than the shortest time keeps its own")
check(near(T.hours(300, 0, 3, 432), 300), "one stage only: unchanged")
local function species(hours, stages)
    local t = {growthTimeHours = hours, stages = {}}
    for i = 1, stages do t.stages[i] = {} end
    return t
end
local saved = {g_treePlantManager, g_currentMission, g_server, ServerRules.settings}
local aspen, oak, dead = species("300", 7), species("114", 6), species("382", 1)      -- the game reads the hours as text
local tree1 = {treeType = 1, nextGrowthTargetHour = 1000 + 290}
local tree2 = {treeType = 1, nextGrowthTargetHour = 1000 + 20}
local tree3 = {treeType = 2}
g_treePlantManager = {indexToTreeType = {aspen, oak, dead}, treesData = {growingTrees = {tree1, tree2, tree3}}}
g_currentMission = {environment = {getMonotonicHour = function() return 1000 end}}
g_server = {}
ServerRules.settings = {}
T.reset()
T.apply()
check(aspen.growthTimeHours == "300" and tree1.nextGrowthTargetHour == 1290, "without the switch nothing is touched")
ServerRules.settings = {trees = {factor = 3, minHours = 432}}
local n, m = T.apply()
check(n == 2 and m == 1, "two species, one waiting tree")
check(near(aspen.growthTimeHours, 100) and near(oak.growthTimeHours * 5, 432), "hours of the species")
check(dead.growthTimeHours == "382", "dead wood does not grow")
check(tree1.nextGrowthTargetHour == 1100, "a growing tree waits at most one new stage time")
check(tree2.nextGrowthTargetHour == 1020, "a tree that is nearly there keeps its date")
T.apply()
check(near(aspen.growthTimeHours, 100), "applying twice does not divide twice")
ServerRules.settings = {}
T.apply()
check(near(aspen.growthTimeHours, 300), "switch removed: hours as in the game")
ServerRules.settings = {trees = {factor = 3, minHours = 432}}
T.apply()
T.reset()
check(aspen.growthTimeHours == 300 and T.lastFactor == nil, "map unloaded: hours as in the game")
g_server = nil
local a = species("300", 7)
g_treePlantManager.indexToTreeType = {a}
T.apply()
check(a.growthTimeHours == "300", "players do not change anything")
g_treePlantManager, g_currentMission, g_server, ServerRules.settings = saved[1], saved[2], saved[3], saved[4]
