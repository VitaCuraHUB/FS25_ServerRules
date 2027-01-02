-- help page, notifications on one line, carried animal purchases
local B, D, U, G, H = ServerRulesBoard, ServerRulesBoardData, ServerRulesBoardMenu, ServerRulesBoardGoal, ServerRulesGuide
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "guide: " .. name) end
end
local env = g_currentMission.environment
local old = { i18n = g_i18n, mods = g_modIsLoaded, farm = g_currentMission.getFarmId, note = g_currentMission.addIngameNotification,
    money = g_currentMission.addMoney, mt = MoneyType, mfs = MissionFinishState, period = env.currentPeriod, year = env.currentYear,
    dir = g_currentMission.missionInfo.savegameDirectory }
local farmId = 1
g_currentMission.getFarmId = function() return farmId end
g_currentMission.addMoney = function() end
MoneyType = { WHEAT = { statistic = "harvestIncome" }, ANIMALS = { statistic = "soldAnimals" }, BUY = { statistic = "newAnimalsCost" } }
MissionFinishState = { SUCCESS = 2 }
g_modIsLoaded = { FS25_Hofwirtschaft = true, FS25_Auftragsketten = true }

local function steps()
    local m = U.model(B.records(1, { uid = "u2" }))
    local list = U.entries("help", m)
    for _, e in ipairs(list) do if e.key == "guide:steps" then return e, list end end
    return nil, list
end

B.reset()
env.currentPeriod, env.currentYear, env.currentMonotonicDay = 6, 1, 1
H.update(1, {})
local e, list = steps()
check("empty farm: one of six", e ~= nil and #e.rows == 6 and e.rows[1][5] == "good" and e.rows[2][5] == nil and e.rows[5][5] == nil)
check("first steps on top", list[2] == e)
check("all entries with the other mods", #list == 4 + 1 + 4 + 15 + #H.TERMS + 3 and #H.QUESTIONS == 19 and #H.TERMS == 16 and #H.NEW == 12)
do
    g_modIsLoaded.FS25_Hofmarke = true
    local _, with = steps()
    local found = {}
    for _, x in ipairs(with) do
        if x.key and x.key:find("^guide:n:") then found[#found + 1] = x.key end
    end
    check("own buildings in the help with the mod", #found == 12 and found[1] == "guide:n:what")
    g_modIsLoaded.FS25_Hofmarke = nil
end
G.onMissionFinished({ farmId = 1 }, 2)
G.onMoney({ farmId = 1 }, 500, MoneyType.WHEAT)
G.farms[1].wins = 1
env.currentPeriod = 7
H.update(1, { fields = { { fruit = 3 } } })
e, list = steps()
check("full farm: all done, at the end", e.color == "good" and e.title == "sr_guide_stepsDone" and list[#list - 3] == e)
env.currentPeriod = 8
G.farms[1] = nil
H.update(1, {})
check("done stays done", steps().color == "good")
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
check("save", B.save())
B.reset(); B.load()
check("flags loaded", H.farms[1] ~= nil and H.farms[1].flags.j and H.farms[1].flags.s and H.farms[1].flags.o and H.farms[1].since == 18)
-- savegame of today, from before the page
writeFile(TMP .. "/tempsavegame/serverRules-board.xml", '<serverRulesBoard version="1" nextId="1"><goal farmId="1" month="19" target="25000" reward="2000" wins="1" streak="1" salesMonth="19" bought="0" kind="sales" progress="0" sales="0" prevSales="0" done="false"/></serverRulesBoard>')
B.reset(); B.load()
env.currentPeriod, env.currentMonotonicDay = 7, 2
H.update(1, {})
local f = H.farms[1].flags
check("running farm: goal and month known at once", f.g and f.m and not f.j and G.farms[1].boughtOld == 0 and G.farms[1].stockOld == 0)
g_currentMission.missionInfo.savegameDirectory = old.dir
farmId = 0
e, list = steps()
check("no farm: no first steps", e == nil and #list == 3 + 4 + 15 + #H.TERMS + 3)
farmId = 1
g_modIsLoaded = {}
e, list = steps()
check("without the other mods", #list == 3 + 4 + 6 + 2 + 2 + 3 and e.rows[2][3] == "sr_guide_p_jobGame")

local bad = {}
for _, lang in ipairs({ "de", "en" }) do
    for name, text in pairs(L10N[lang]) do
        if name:find("^sr_guide_") and (text:find("\226\130\172", 1, true) or text:find("%d%s*%%")) then bad[#bad + 1] = name end
    end
    local need = {}
    for _, q in ipairs(H.QUESTIONS) do
        need[#need + 1] = "sr_guide_q_" .. q.id
        for _, l in ipairs(q.lines) do need[#need + 1] = "sr_guide_a_" .. l[1] end
    end
    for _, w in ipairs(H.TERMS) do need[#need + 1] = "sr_guide_w_" .. w.id; need[#need + 1] = "sr_guide_t_" .. w.id end
    for _, n in ipairs(H.NEW) do need[#need + 1] = "sr_guide_n_" .. n.id; need[#need + 1] = "sr_guide_nt_" .. n.id end
    for _, s in ipairs(H.STEPS) do
        need[#need + 1] = "sr_guide_s_" .. s.id
        for _, p in ipairs(s.place) do need[#need + 1] = "sr_guide_p_" .. p[1] end
    end
    for _, n in ipairs(need) do if L10N[lang][n] == nil then bad[#bad + 1] = lang .. " " .. n end end
end
check("guide texts complete, no amounts: " .. table.concat(bad, ", "), #bad == 0)
-- help entry: a short heading and at most three sentences
do
    local long = {}
    for _, lang in ipairs({ "de", "en" }) do
        for _, n in ipairs(H.NEW) do
            local text = L10N[lang]["sr_guide_nt_" .. n.id]
            local _, sentences = string.gsub(text .. " ", "[%.%?!] ", "")
            if sentences > 3 or B.textLength(L10N[lang]["sr_guide_n_" .. n.id]) > 36 then long[#long + 1] = lang .. " " .. n.id end
        end
    end
    check("help entries short: " .. table.concat(long, ", "), #long == 0)
end

-- notifications are one line on the screen
local shown
g_currentMission.addIngameNotification = function(_, _, text) shown = text end
-- every message ends in the post, shown right away or not
local notice = B.showNotice
local function toPost(message)
    ServerRulesToday.reset()
    notice(message)
    shown = ServerRulesToday.post[1] ~= nil and ServerRulesToday.post[1].text or nil
end
local long = string.rep("M\195\164hdrescherhalle ", 5)
local keys = { "sr_board_note_claim", "sr_board_note_done", "sr_board_warn_prod", "sr_board_warn_stable", "sr_board_warn_many", "sr_board_warn_ready",
    "sr_goal_done", "sr_common_done", "sr_common_doneOthers" }
-- messages of the roles (ServerRulesRoles.showNotification uses the same fitting and "Short" texts)
local roles = { "buyDenied", "buyWarn", "freeDenied", "hiddenDenied", "levelBusy", "levelDone", "levelFailed", "levelNoBuilding", "levelNoFloor",
    "levelNoUndo", "levelNothing", "levelOff", "levelPartly", "levelStarted", "levelUndoPartly", "levelUndone", "levelVehicles", "loanLimited",
    "loanWarn", "missionDenied", "notAdmin", "reloadFailed", "reloaded", "roleSet", "sellDenied", "saved", "saveBusy", "saveFailed", "saveInvalid",
    "memFounded", "memFoundedOther", "memHasFarm", "memMaxFarms", "memFoundOff", "memFoundFailed", "memJoinByHand", "noLevelArea" }
for _, lang in ipairs({ "de", "en" }) do
    local t = L10N[lang]
    g_i18n = { hasText = function(_, k) return t[k] ~= nil end, getText = function(_, k) return t[k] end }
    local worst, over = 0, {}
    local function measure(key)
        local n = shown ~= nil and B.textLength(shown) or 0
        worst = math.max(worst, n)
        if n > 95 then over[#over + 1] = key .. " " .. n end
        shown = nil
    end
    local function args(key)
        local out = {}
        for kind in string.gmatch(t[key] or "", "%%([sd])") do out[#out + 1] = kind == "d" and 99 or long end
        return out
    end
    for _, key in ipairs(keys) do
        toPost({ key, unpack(args(key)) }); measure(key)
    end
    for _, key in ipairs(roles) do
        local use = t["sr_" .. key .. "Short"] ~= nil and "sr_" .. key .. "Short" or "sr_" .. key
        if t[use] ~= nil then
            shown = B.fitNotice(function(a) local ok, r = pcall(string.format, t[use], unpack(a)) return ok and r or t[use] end, args(use))
            measure(key)
        end
    end
    for _, m in ipairs({ { "sr_goal_new_missions", "5", "10.000" }, { "sr_goal_new_sales", "400.000", "20.000" }, { "sr_goal_new_factories", "99", "10.000" },
        { "sr_common_new_sales", "9.999.000", "200.000" }, { "sr_common_new_missions", "99", "200.000" } }) do
        toPost(m); measure(m[1])
    end
    local kinds = { "sales", "missions", "factories" }
    for kind in pairs(G.SIDE) do kinds[#kinds + 1] = kind end
    for _, kind in ipairs(kinds) do
        toPost({ "sr_goal_newAll", kind .. ":400000" }); measure(kind)
        toPost({ "sr_goal_newAll", kind .. ":400000", "wood:5000", "winterwood:12000" }); measure(kind)
    end
    shown = string.format(t.sr_noticeFarms, 30, 30) .. " " .. t.sr_noticeMarked
    measure("noticeFarms")
    check(lang .. " notifications fit: " .. table.concat(over, ", "), worst > 40 and #over == 0)
    toPost({ "sr_goal_newAll", "sales:25000", "wood:5000", "forest:1" })
    check(lang .. " number of goals", shown:find("^3 ") ~= nil)
    toPost({ "sr_goal_newAll", "sales:25000", "winterwood:12000" })
    check(lang .. " special task named", shown == string.format(t.sr_goal_newManySpecial, "2"))
end
ServerRulesToday.reset()
g_i18n = old.i18n

-- animals bought and sold in the next month are no sale; only for one month
B.reset()
env.currentPeriod, env.currentYear = 3, 4
G.farms[1] = { month = 51, kind = "sales", target = 90000, progress = 0, sales = 0, wins = 0, streak = 0 }
G.onMoney({ farmId = 1 }, -8000, MoneyType.BUY)
env.currentPeriod = 4
local g = G.farms[1]
g.month, g.extraMonth, g.extra = 52, 52, { { kind = "animals", target = 5000, progress = 0, reward = 1000 } }
G.onMoney({ farmId = 1 }, 9000, MoneyType.ANIMALS)
check("next month: only the gain counts", g.sales == 1000 and g.progress == 1000 and g.extra[1].progress == 1000)
env.currentPeriod = 6
G.onMoney({ farmId = 1 }, -8000, MoneyType.BUY)
env.currentPeriod = 8
G.onMoney({ farmId = 1 }, 9000, MoneyType.ANIMALS)
check("two months later: full sale", g.sales == 9000 and g.boughtOld == 0 and g.stockOld == 0)

g_modIsLoaded, g_currentMission.getFarmId, g_currentMission.addIngameNotification, g_currentMission.addMoney = old.mods, old.farm, old.note, old.money
MoneyType, MissionFinishState, env.currentPeriod, env.currentYear = old.mt, old.mfs, old.period, old.year
B.reset()

-- counted by the game itself: contracts and sales from before this page (seen in the real savegame, 26.12.)
do
    local alt = g_farmManager.getFarmById
    local stats = { statistics = { missionCount = { session = 0, total = 5 } }, finances = { harvestIncome = 0 }, financesHistory = { { harvestIncome = 8690 } } }
    g_farmManager.getFarmById = function(_, id) return { farmId = id, stats = stats } end
    ServerRulesGuide.farms[1] = nil
    ServerRulesGuide.update(1, {})
    local flags = ServerRulesGuide.farms[1].flags
    check("contracts and sales of the first evening count", flags.j == true and flags.s == true)
    stats = { statistics = { missionCount = { session = 0, total = 0 } }, finances = {}, financesHistory = {} }
    ServerRulesGuide.farms[1] = nil
    ServerRulesGuide.update(1, {})
    flags = ServerRulesGuide.farms[1].flags
    check("nothing counted: still open", not flags.j and not flags.s)
    g_farmManager.getFarmById = alt
    ServerRulesGuide.farms[1] = nil
end

-- animals bought to keep must not eat the harvest of the next month (review 26.12.)
B.reset()
env.currentPeriod, env.currentYear = 3, 5
G.farms[1] = { month = 63, kind = "sales", target = 90000, progress = 0, sales = 0, wins = 0, streak = 0 }
G.onMoney({ farmId = 1 }, -40000, MoneyType.BUY)
env.currentPeriod = 4
G.farms[1].month = 64
G.onMoney({ farmId = 1 }, 30000, { statistic = "harvestIncome" })
check("harvest after buying animals counts in full", G.farms[1].sales == 30000 and G.farms[1].progress == 30000)

-- review: the help must not name goods a building does not take
do
    local de, en = L10N.de, L10N.en
    local function says(t, word) return string.find(t, word, 1, true) ~= nil end
    local ok = not says(de.sr_guide_nt_hofkueche, "Milch") and not says(en.sr_guide_nt_hofkueche, "milk")
        and not says(de.sr_guide_nt_reifekeller, "Milch") and not says(en.sr_guide_nt_reifekeller, "milk")
        and says(de.sr_guide_nt_hofbrauerei, "Hackschnitzel") and says(en.sr_guide_nt_hofbrauerei, "wood chips")
    if ok then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "guide: goods of the buildings") end
end
