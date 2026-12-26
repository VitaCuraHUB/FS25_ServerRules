-- "still open before sleeping": lacking stables and contracts that end today (display only)
local D, U, B = ServerRulesBoardData, ServerRulesBoardMenu, ServerRulesBoard
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "offen: " .. name) end
end
local oldMission, oldState, oldText = g_currentMission.akIsContractMission, B.clientState, D.text
local oldEnv = g_currentMission.environment
g_currentMission.environment = {daysPerPeriod = 1, currentMonotonicDay = 10}

check("no end date: not today", D.endsToday({}) == false)
check("ends today", D.endsToday({endDate = {endDay = 10, endDayTime = 5}}) == true)
check("ends at midnight", D.endsToday({endDate = {endDay = 11, endDayTime = 0}}) == true)
check("ends tomorrow", D.endsToday({endDate = {endDay = 11, endDayTime = 5}}) == false)
g_currentMission.akIsContractMission = function(m) return m.chain == true end
check("contract of the chain mod is left out", D.endsToday({chain = true, endDate = {endDay = 10}}) == false)
check("other contract stays", D.endsToday({endDate = {endDay = 10}}) == true)
g_currentMission.akIsContractMission = function() error("broken") end
check("broken question: the contract stays", D.endsToday({endDate = {endDay = 10}}) == true)
g_currentMission.environment = nil
check("no calendar", D.endsToday({endDate = {endDay = 10}}) == false)

B.clientState = nil
check("no state yet: nothing", #U.offen(1) == 0)
B.clientState = {farmId = 1, records = {
    {"S", "Kuhstall", "5", "20", "80", "10", "10", "water,straw", "s1"},
    {"S", "Weide", "5", "20", "80", "80", "10", "straw", "s2"},
    {"S", "Huehner", "5", "20", "80", "80", "80", "", "s3"},
    {"T", "a:m:1", "mission", "", "0", "0", "", "Dreschen", "7", "50", "1"},
    {"T", "a:m:2", "mission", "", "0", "0", "", "Pflügen", "8", "10", "0"},
}}
local list = U.offen(1)
check("two stables and one contract", #list == 3)
check("stable text and consequence", list[1].text == D.text("sr_board_offen_stall", "Kuhstall",
    D.text("sr_board_offen_water") .. D.text("sr_board_offen_and") .. D.text("sr_board_offen_straw"))
    and list[1].folge == D.text("sr_board_offen_animals") and list[1].ort == D.text("sr_board_offen_ort_stalls"))
check("straw only", list[2].folge == D.text("sr_board_offen_manure"))
check("contract", list[3].folge == D.text("sr_board_offen_nopay")
    and list[3].text == D.text("sr_board_offen_mission", D.text("sr_board_offen_field", "Dreschen", "7"), "50"))
check("other farm and no farm: nothing", #U.offen(2) == 0 and #U.offen(0) == 0 and #U.offen(nil) == 0)
table.insert(B.clientState.records, {"X"})
check("board switched off: nothing", #U.offen(1) == 0)

g_currentMission.akIsContractMission, B.clientState, g_currentMission.environment = oldMission, oldState, oldEnv

-- registration: players' PCs only, also without Hofwirtschaft
local oldClient, oldServer, oldDed, oldInstall = g_client, g_server, g_dedicatedServer, U.install
U.install = function() end
g_server, g_currentMission.hofOffen = nil, nil
g_client, g_dedicatedServer = {}, {}
B.onMissionLoaded()
check("dedicated server: not registered", g_currentMission.hofOffen == nil)
g_dedicatedServer = nil
B.onMissionLoaded()
check("player PC: registered", g_currentMission.hofOffen.serverRules == U.offen)
g_client, g_server, g_dedicatedServer, U.install, g_currentMission.hofOffen = oldClient, oldServer, oldDed, oldInstall, nil
