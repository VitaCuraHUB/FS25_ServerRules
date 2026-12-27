-- "you can also" (g_currentMission.hofTun): goals first, then fields and stables, from the state the server last sent
local D, U, B, H = ServerRulesBoardData, ServerRulesBoardMenu, ServerRulesBoard, ServerRulesHeute
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "heute: " .. name) end
end
local oldState = B.clientState

B.clientState = nil
check("no state yet: nothing", #H.list(1) == 0)
B.clientState = {farmId = 1, records = {
    {"Z", "sales", "4000", "0", "2000", "0", "0", "0"},
    {"N", "forest", "1", "0", "1500", "0"},
    {"N", "variety", "2", "2", "1500", "1"},
    {"S", "Kuhstall", "5", "20", "80", "10", "10", "water", "s1"},
    {"T", "a:st:s1:water", "water", "", "0", "0", "", "Kuhstall", "10"},
    {"T", "a:st:s2:food", "food", "", "0", "0", "", "Weide", "12"},
    {"T", "a:f:3:harvest", "field", "Alex", "0", "0", "", "3", "harvest", "1", "ripe"},
    {"T", "a:f:4:fert", "field", "", "0", "0", "", "4", "fert", "1", "x"},
    {"T", "a:m:1", "mission", "", "0", "0", "", "Dreschen", "7", "50", "1"},
    {"T", "a:rep:1", "repair", "", "0", "0", "", "Traktor", "40"},
}}
local list = H.list(1)
check("two open goals, one field, one stable: " .. #list, #list == 4)
check("main goal with its state", list[1].text == ServerRulesBoardGoal.title("sales", 4000)
    and list[1].stand == D.text("sr_goal_ofMoney", "0", D.thousands(4000)))
check("side goal; the reached one is left out", list[2].text == ServerRulesBoardGoal.title("forest", 1))
check("field with who does it", list[3].stand == D.text("sr_board_does", "Alex") and string.find(list[3].text, "sr_board_task_field", 1, true) == 1)
check("stable hint; the lacking one of 'before sleeping' is not repeated", list[4].text == D.text("sr_board_task_food", "Weide"))
check("place", list[1].ort == D.text("sr_board_name") .. ", " .. D.text("sr_board_tab_todo") and list[4].ort == list[1].ort)
check("other farm and no farm: nothing", #H.list(2) == 0 and #H.list(0) == 0 and #H.list(nil) == 0)
table.insert(B.clientState.records, {"X"})
check("board switched off: nothing", #H.list(1) == 0)
B.clientState = oldState

-- registration: players' PCs only
local oldClient, oldServer, oldDed, oldInstall = g_client, g_server, g_dedicatedServer, U.install
U.install = function() end
g_server, g_currentMission.hofTun = nil, nil
g_client, g_dedicatedServer = {}, {}
B.onMissionLoaded()
check("dedicated server: not registered", g_currentMission.hofTun == nil)
g_dedicatedServer = nil
B.onMissionLoaded()
check("player PC: registered", g_currentMission.hofTun.serverRules == H.list)
g_client, g_server, g_dedicatedServer, U.install = oldClient, oldServer, oldDed, oldInstall
g_currentMission.hofTun, g_currentMission.hofOffen = nil, nil

-- missing goods of a factory: wood belongs to the field side, everything else to the animals side
do
    local Y, names = ServerRulesToday, { [10] = "WOOD", [11] = "WOOL" }
    local oldManager = g_fillTypeManager
    g_fillTypeManager = setmetatable({ getFillTypeNameByIndex = function(_, i) return names[i] end, getFillTypeByIndex = function(_, i) return { name = names[i], title = names[i] } end }, { __index = oldManager })
    local function side(ft)
        local old = B.clientState
        B.clientState = {farmId = 1, records = { {"T", "a:in:1:" .. ft, "input", "", "0", "0", "", ft, "Werk"} }}
        local got
        for _, r in ipairs(Y.rows(U.model(B.clientState.records))) do if r.ziel == "srFactories" then got = r.revier end end
        B.clientState = old
        return got
    end
    check("wood is missing: field", side("10") == "feld")
    check("wool is missing: animals", side("11") == "tiere")
    g_fillTypeManager = oldManager
end
