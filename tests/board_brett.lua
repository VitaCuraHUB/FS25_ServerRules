-- the village board runs on the server (hofBrettAktiv): the goals of the month run out; the block of the board, the line
-- on top, the one message of a new month (hofMenu.monat) and the first step "a note finished"
local B, U, Y, G, C, D, H = ServerRulesBoard, ServerRulesBoardMenu, ServerRulesToday, ServerRulesBoardGoal, ServerRulesBoardCommon,
    ServerRulesBoardData, ServerRulesGuide
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "brett: " .. name) end
end
local env = g_currentMission.environment
local old = { state = B.clientState, redraw = B.onClientState, menu = g_currentMission.hofMenu, offen = g_currentMission.hofOffen,
    tun = g_currentMission.hofTun, farm = g_currentMission.getFarmId, note = g_currentMission.addIngameNotification, i18n = g_i18n,
    log = ServerRules.log, period = env.currentPeriod, year = env.currentYear, money = g_currentMission.addMoney, mt = MoneyType,
    mods = g_modIsLoaded }
local toasts, logs, paid = {}, {}, {}
g_currentMission.getFarmId = function() return 1 end
g_currentMission.addIngameNotification = function(_, _, text) toasts[#toasts + 1] = text end
g_currentMission.addMoney = function(_, amount, farmId) paid[#paid + 1] = { amount, farmId } end
MoneyType = { OTHER = {}, WHEAT = { statistic = "harvestIncome" } }
ServerRules.log = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end
g_currentMission.hofMenu, g_currentMission.hofOffen, g_currentMission.hofTun = nil, nil, nil
local t = L10N.de
g_i18n = { hasText = function(_, k) return t[k] ~= nil end, getText = function(_, k) return t[k] end }
g_modIsLoaded = {}
B.reset()

---------------------------------------------------------------------------------------------------
-- goals of the month run out
env.currentPeriod, env.currentYear = 4, 2
local snap = { fields = { { id = 1, area = 2 } }, stables = { { id = "s" } }, productions = {} }
G.update(1, snap)
local g = G.farms[1]
check("without the board a goal as before", g.kind ~= nil and #g.extra == 2)
g.kind, g.target, g.progress, g.reward, g.done = "sales", 30000, 0, 2500, false
g.extra = { { kind = "wood", target = 5000, reward = 1500, progress = 0, done = false },
    { kind = "stone", target = 5000, reward = 2000, progress = 0, done = false } }
g_currentMission.hofBrettAktiv = true
check("the board is running", G.phasingOut())
G.onMoney({ farmId = 1 }, 30000, MoneyType.WHEAT)
G.onSold(1, 0, 10)
paid = {}
G.update(1, snap)
check("a running goal is still counted and paid", g.done and #paid == 1 and paid[1][1] == 2500 and G.record(1) ~= nil)
g.extra[1].progress = 5000 -- reached just before the month ended
env.currentPeriod = 5
paid = {}
local out = G.update(1, snap)
check("paid once more for the old month", #paid == 1 and paid[1][1] == 1500 and out[1][1] == "sr_goal_done")
check("then off: no new goal, no new side goals", #out == 1 and G.record(1) == nil and #G.sideRecords(1) == 0 and (g.extra == nil or #g.extra == 0))
check("and it stays off", #G.update(1, snap) == 0 and #paid == 1 and G.record(1) == nil)
env.currentPeriod = 6
G.update(1, snap)
check("also in later months", #paid == 1 and G.record(1) == nil and #G.sideRecords(1) == 0)
check("a new farm gets none", #G.update(2, snap) == 0 and G.record(2) == nil)
-- common goal of all farms
C.reset()
env.currentPeriod = 4
C.seen[1], C.seen[2] = G.month(), G.month()
C.update({ 1, 2 })
check("no new goal of all farms", C.goal == nil)
g_currentMission.hofBrettAktiv = nil
C.update({ 1, 2 })
check("without the board there is one", C.goal ~= nil)
g_currentMission.hofBrettAktiv = true
C.add(1, "sales", 10000000); C.add(1, "missions", 100)
paid = {}
C.update({ 1, 2 })
check("the running one is still paid", #paid >= 1 and C.goal.done)
env.currentPeriod = 5
C.seen[1], C.seen[2] = G.month(), G.month()
C.update({ 1, 2 })
check("and no new one next month", C.goal == nil)
g_currentMission.hofBrettAktiv = nil
env.currentPeriod = 7
G.update(1, snap)
check("switched back off: goals again", G.record(1) ~= nil)

-- what a running goal says
local e = G.entry({ kind = "sales", target = 30000, progress = 0, reward = 2500, done = false, wins = 0, streak = 0 }, true)
local function has(rows, text)
    for _, r in ipairs(rows) do if r[2] == text then return true end end
    return false
end
check("the last goal says so", has(e.rows, t.sr_goal_last) and not has(e.rows, t.sr_goal_help))
e = G.entry({ kind = "sales", target = 30000, progress = 30000, reward = 2500, done = true, wins = 1, streak = 1 }, true)
check("a reached one too", has(e.rows, t.sr_goal_lastDone) and not has(e.rows, t.sr_goal_help_done))
e = C.entry({ kind = "sales", target = 30000, progress = 0, pot = 2000, share = 500, done = false, wins = 0, farms = {} }, true)
check("the goal of all farms too", has(e.rows, t.sr_goal_last) and not has(e.rows, t.sr_common_help))

---------------------------------------------------------------------------------------------------
-- the block of the village board
B.reset()
Y.reset()
env.currentPeriod, env.currentYear = 4, 2
g_currentMission.hofMenu = nil
Y.register()
local h = g_currentMission.hofMenu
check("table has monat", type(h.monat) == "table")
B.clientState = { farmId = 1, records = { { "Z", "sales", "30000", "0", "2500", "0", "0", "0" }, { "H", "", "1", "1" } } }
local board = {}
for i = 1, 4 do board[i] = { key = "hof:hw:brett:T0" .. i, block = "dorf", revier = "tiere", text = "Zettel " .. i } end
board[3].besonders = true
board.frei, board.kopf = 2, "Im Dorf: Maibaum \194\183 Nächsten Monat: Heu"
h.heute.hwBrett = function() return board end
local function page() return Y.page(1) end
local function dorf(list)
    local head, keys = nil, {}
    for i, x in ipairs(list) do
        if x.header and x.color == "blue" then head = x.title end
        if x.block == "dorf" then keys[#keys + 1] = x.key end
    end
    return head, table.concat(keys, " ")
end
local list = page()
local head, keys = dorf(list)
check("block title with the number: " .. tostring(head), head == string.format(t.sr_today_dorfFrei, 2))
check("special first, then the notes, then the running goals: " .. keys,
    keys == "hof:hw:brett:T03 hof:hw:brett:T01 hof:hw:brett:T02 hof:hw:brett:T04 hof:sr:ziel:1")
local special
for _, x in ipairs(list) do if x.key == "hof:hw:brett:T03" then special = x end end
check("marked as special: " .. special.title, special.title == string.format(t.sr_today_besonders, t.sr_today_revier_tiere .. " Zettel 3"))
check("line on top in two halves", list[1].key == "today:kopf" and list[1].title == "Im Dorf: Maibaum" and list[1].status == "Nächsten Monat: Heu" and list[1].intro)
check("not the chosen one when the page opens", U.firstChoice(list, 1) > 2 and not list[U.firstChoice(list, 1)].header)
check("two headers in a row are passed", U.firstChoice({ { header = true }, { header = true }, {} }, 1) == 3)
board[5] = { key = "hof:hw:brett:T05", block = "dorf", text = "Zettel 5" }
list = page()
local shown, more = 0, nil
for _, x in ipairs(list) do
    if x.block == "dorf" then shown = shown + 1 end
    if x.key == "today:more:dorf" then more = x end
end
check("at most five lines in the block", shown == 4 and more ~= nil and #more.rows == 2)
board.frei = 0
head = dorf(page())
check("nothing left to take: " .. tostring(head), head == t.sr_today_dorfVoll)
board.frei = nil
head = dorf(page())
check("no number: plain title", head == t.sr_today_dorf)

---------------------------------------------------------------------------------------------------
-- what a row says about itself right now (folge) is readable, not only in a message
local function note(id, folge, button)
    return { key = "hof:hwBrett:" .. id, block = "dorf", revier = "tiere", text = "Zettel " .. id, rechts = "900", folge = folge,
        blatt = { { "Stand", "3 von 3" }, { "Sonst", "Nichts passiert." } },
        aktion = button and { text = "Nicht", run = function() end } or nil }
end
local DONE, EMPTY = "Geschafft. Morgen früh kommt das Dankeschön.", "Ein Trog war leer."
board = { note("T01", DONE), note("T02", EMPTY), note("T03", "Katie macht das: 1 von 3", true), note("T04", "Nichts passiert.", true) }
local function entry(list, key) for _, x in ipairs(list) do if x.key == key then return x end end end
local function said(e, label, value)
    local n = 0
    for _, r in ipairs(e.rows) do if (label == nil or r[2] == label) and r[3] == value then n = n + 1 end end
    return n
end
list = page()
local done, empty, doing, twice = entry(list, "hof:hwBrett:T01"), entry(list, "hof:hwBrett:T02"), entry(list, "hof:hwBrett:T03"), entry(list, "hof:hwBrett:T04")
check("finished: the sentence is on the sheet", said(done, t.sr_today_now, DONE) == 1)
check("failed: too", said(empty, t.sr_today_now, EMPTY) == 1)
check("and both say it in the line", done.status == DONE and empty.status == EMPTY and done.right == "900")
check("who does it is on the sheet", said(doing, t.sr_today_now, "Katie macht das: 1 von 3") == 1)
check("a running one keeps its line", doing.status == "")
check("nothing twice on a sheet", said(twice, nil, "Nichts passiert.") == 1 and said(twice, t.sr_today_now, "Nichts passiert.") == 0)
board = { note("T01", "x", true), note("T02", "x", true), note("T03", "x", true), note("T04", "x", true), note("T05", DONE), note("T06", "x", true) }
local rest = entry(page(), "today:more:dorf")
local told = false
for _, r in ipairs(rest.rows) do told = told or r[1] == "text" and r[2] == DONE end
check("a finished one among the rest says so too", told)

---------------------------------------------------------------------------------------------------
-- one message for the new month with the lines of the mods
local function settle() Y.reset(); toasts = {}; Y.joined = true; Y.month = G.month() end
h.heute.hwBrett = function() return {} end
B.clientState = { farmId = 1, records = {} }
local thanks = nil
h.monat.hwBrett = function() return thanks end
h.monat.hw = function(farmId) return { "\226\130\172 2.416 abgebucht." } end
h.monat.kaputt = function() error("x") end
settle()
env.currentPeriod = 5
Y.update(16)
B.showNotice({ "sr_goal_done", "1.000" })
for _ = 1, 20 do Y.update(1000) end
check("waits for every mod", #toasts == 0)
thanks = { "Katie sagt Danke: \226\130\172 2.300." }
for _ = 1, 3 do Y.update(1000) end
check("one message: " .. tostring(toasts[1]), #toasts == 1
    and toasts[1] == "Juli: \226\130\172 2.416 abgebucht. Katie sagt Danke: \226\130\172 2.300. 1.000 \226\130\172 Prämie bekommen. (Hof, Heute)")
settle()
env.currentPeriod = 6
h.monat.hw = function() return { "\226\130\172 2.416 abgebucht" } end
thanks = { "Katie sagt Danke: \226\130\172 2.300", "Drei neue Zettel am Dorfbrett", "Und noch ein ziemlich langer Satz, der nicht mehr passt" }
for _ = 1, 40 do Y.update(1000) end
check("too long: the rest stays in the post: " .. tostring(toasts[1]), #toasts == 1 and B.textLength(toasts[1]) <= B.NOTICE_MAX
    and toasts[1]:find("abgebucht", 1, true) ~= nil and toasts[1]:find("ziemlich", 1, true) == nil
    and Y.post[1] ~= nil and Y.post[1].text:find("ziemlich", 1, true) ~= nil)
settle()
env.currentPeriod = 7
h.monat.hw = function() return nil end
for _ = 1, 45 do Y.update(1000) end
check("a mod that never answers: not before the end", #toasts == 0)
for _ = 1, 25 do Y.update(1000) end
check("but then it comes", #toasts == 1 and toasts[1]:find("Katie", 1, true) ~= nil)
h.monat.hw, h.monat.hwBrett, h.monat.kaputt = nil, nil, nil

---------------------------------------------------------------------------------------------------
-- first steps and help
B.reset()
H.farms[1] = nil
env.currentPeriod = 4
local oldServerFn = g_currentMission.hofZettelGeschafft
local oldClient, oldDed = g_client, g_dedicatedServer
g_currentMission.hofZettelGeschafft = nil
B.onMissionLoaded()
check("the server offers the call for the board", type(g_currentMission.hofZettelGeschafft) == "function")
g_currentMission.hofBrettAktiv = true
H.update(1, {})
local function help()
    local m = U.model(B.records(1, { uid = "u2" }))
    local steps, question
    local found = {}
    for _, x in ipairs(U.entries("help", m)) do
        if x.key == "guide:steps" then steps = x end
        if x.key ~= nil and x.key:find("^guide:q:") then found[x.key] = x end
    end
    return steps, found
end
local function step(e, title)
    for _, r in ipairs(e.rows) do if r[2] == title then return r end end
end
local steps, q = help()
check("note instead of goal of the month", step(steps, t.sr_guide_s_zettel) ~= nil and step(steps, t.sr_guide_s_goal) == nil and #steps.rows == 6
    and step(steps, t.sr_guide_s_zettel)[5] == nil)
check("help about the board", q["guide:q:board"] ~= nil and q["guide:q:todo"].rows[1][2] == t.sr_guide_a_todoBrett)
g_currentMission.hofZettelGeschafft(1)
H.update(1, {})
steps = help()
check("a finished note is ticked", step(steps, t.sr_guide_s_zettel)[5] == "good")
g_currentMission.hofBrettAktiv = nil
steps, q = help()
check("without the board as before", step(steps, t.sr_guide_s_goal) ~= nil and step(steps, t.sr_guide_s_zettel) == nil
    and q["guide:q:board"] == nil and q["guide:q:todo"].rows[1][2] == t.sr_guide_a_todo)

g_currentMission.hofZettelGeschafft, g_currentMission.hofBrettAktiv = oldServerFn, nil
g_client, g_dedicatedServer = oldClient, oldDed
B.reset(); Y.reset()
B.clientState, B.onClientState, g_currentMission.hofMenu, g_currentMission.hofOffen = old.state, old.redraw, old.menu, old.offen
g_currentMission.hofTun, g_currentMission.getFarmId, g_currentMission.addIngameNotification = old.tun, old.farm, old.note
g_i18n, ServerRules.log, env.currentPeriod, env.currentYear = old.i18n, old.log, old.period, old.year
g_currentMission.addMoney, MoneyType, g_modIsLoaded = old.money, old.mt, old.mods
