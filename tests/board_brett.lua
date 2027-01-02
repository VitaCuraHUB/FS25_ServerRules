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
check("line on top: its sheet explains the board instead of repeating the title", #list[1].rows == 1 and list[1].rows[1][2] == L10N.de.sr_today_kopf)
check("not the chosen one when the page opens", U.firstChoice(list, 1) > 2 and not list[U.firstChoice(list, 1)].header)
check("two headers in a row are passed", U.firstChoice({ { header = true }, { header = true }, {} }, 1) == 3)
board[5] = { key = "hof:hw:brett:T05", block = "dorf", text = "Zettel 5" }
list = page()
local shown, more = 0, nil
for _, x in ipairs(list) do
    if x.block == "dorf" then shown = shown + 1 end
    if x.key == "today:more:dorf" then more = x end
end
check("the board is never cut", shown == 6 and more == nil)
board.frei = 0
head = dorf(page())
check("nothing left to take: " .. tostring(head), head == t.sr_today_dorfVoll)
-- "no more" only while nothing on the board can still be taken: the special note goes on top of the others
local function offer(id, wer, disabled, special)
    return { key = "hof:hwBrett:" .. id, block = "dorf", text = id, besonders = special, wer = wer,
        aktion = { text = "x", disabled = disabled, run = function() end } }
end
local plain = board
board = { offer("B", nil, false, true), offer("N1", "Kim"), offer("N2", "Kim"), frei = 0 }
head = dorf(page())
check("the special one still hangs: " .. tostring(head), head == t.sr_today_dorf)
board = { offer("B", "Kim", false, true), offer("N1", "Kim"), offer("N2", nil, true), frei = 0 }
head = dorf(page())
check("taken and locked ones only: " .. tostring(head), head == t.sr_today_dorfVoll)
board = plain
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
check("an offered one keeps its line free", doing.status == "")
check("nothing twice on a sheet", said(twice, nil, "Nichts passiert.") == 1 and said(twice, t.sr_today_now, "Nichts passiert.") == 0)
board = { note("T01", "x", true), note("T02", "x", true), note("T03", "x", true), note("T04", "x", true), note("T05", DONE), note("T06", "x", true) }
list = page()
check("a finished one further down says so in its line", entry(list, "hof:hwBrett:T05").status == DONE
    and entry(list, "today:more:dorf") == nil)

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
local function screen() return table.concat(toasts, " | ") end
check("too long for one line: two, none longer than the screen: " .. screen(), #toasts == 2
    and B.textLength(toasts[1]) <= B.NOTICE_MAX and B.textLength(toasts[2]) <= B.NOTICE_MAX
    and toasts[1]:find("August", 1, true) ~= nil and toasts[1]:find("abgebucht", 1, true) ~= nil
    and toasts[1]:find("(Hof, Heute)", 1, true) == nil and toasts[2]:find("(Hof, Heute)", 1, true) ~= nil)
check("all three things are on the screen", screen():find("abgebucht", 1, true) ~= nil
    and screen():find("Danke", 1, true) ~= nil and screen():find("neue Zettel", 1, true) ~= nil)
settle()
env.currentPeriod = 4
thanks = { "Katie sagt Danke: \226\130\172 2.300", "Drei neue Zettel am Dorfbrett", "Ein ziemlich langer Satz, der hier gar nichts verloren hat",
    "Und noch einer, der ebenfalls nirgends mehr auf den Bildschirm passen kann" }
for _ = 1, 40 do Y.update(1000) end
check("never more than two, the rest stays in the post: " .. screen(), #toasts == 2
    and screen():find("ebenfalls", 1, true) == nil and Y.post[1] ~= nil and Y.post[1].text:find("ebenfalls", 1, true) ~= nil)
settle()
env.currentPeriod = 7
h.monat.hw = function() return nil end
for _ = 1, 45 do Y.update(1000) end
check("a mod that never answers: not before the end", #toasts == 0)
for _ = 1, 25 do Y.update(1000) end
check("but then it comes", #toasts >= 1 and screen():find("Katie", 1, true) ~= nil)
h.monat.hw, h.monat.hwBrett, h.monat.kaputt = nil, nil, nil

---------------------------------------------------------------------------------------------------
-- a special note, three new ones and two taken ones of last month: every one with its button, the special one first
local function full(id, extra)
    local r = note(id, "Ihr könnt noch 2 annehmen.", true)
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
board = { full("B1", { besonders = true }), full("N1"), full("N2"), full("N3"),
    full("V1", { wer = "euer Hof", folge = "400 von 600 l Ziegenmilch an Bäckerei" }),
    full("V2", { wer = "Kim", folge = "Kim macht das: 2 von 3 Maschinen repariert", kurz = "2 von 3" }) }
board.frei = 2
h.heute.hwBrett = function() return board end
B.clientState = { farmId = 1, records = {} }
list = page()
local order, buttons = {}, 0
for _, x in ipairs(list) do
    if x.block == "dorf" then
        order[#order + 1] = x.key
        if x.today ~= nil and x.today.aktion ~= nil then buttons = buttons + 1 end
    end
end
check("six notes, six buttons, special first: " .. table.concat(order, " "), #order == 6 and buttons == 6
    and order[1] == "hof:hwBrett:B1" and entry(list, "today:more:dorf") == nil)
check("how far a taken one is, in its line", entry(list, "hof:hwBrett:V1").status == "400 von 600 l Ziegenmilch an Bäckerei")
check("the short form of the provider goes first", entry(list, "hof:hwBrett:V2").status == "2 von 3")
check("an offered one says nothing there", entry(list, "hof:hwBrett:N1").status == "" and entry(list, "hof:hwBrett:B1").status == "")
-- after joining: what has to be done, what pays, new mail and new notes
Y.reset(); toasts = {}
h.heute.hw = function() return { { key = "hof:hw:a", block = "muss", text = "A" }, { key = "hof:hw:b", block = "lohnt", text = "B" },
    { key = "hof:hw:post", block = "lang", text = "Post", neu = 2, blatt = { { "", "x" } } } } end
Y.joinMessage(1)
check("the message after joining: " .. tostring(toasts[1]), toasts[1] == "Heute: 1 muss sein, 1 lohnt sich, 2 neue Post, 4 neue Zettel. (Hof, Heute)")
h.heute.hw = nil

---------------------------------------------------------------------------------------------------
-- old places are gone from every text, the help knows the three pages
for _, lang in ipairs({ "de", "en" }) do
    local bad = {}
    for key, value in pairs(L10N[lang]) do
        for _, old in ipairs({ "Hofwirtschaft,", "bei Hofwirtschaft", "Seite Förderung", "Hofmanagement", "Seite Richtlinien",
            "Farm Economy,", "under Hofwirtschaft", "Page Funding", "page Funding", "Farm management", "Page Policies" }) do
            if value:find(old, 1, true) ~= nil then bad[#bad + 1] = key end
        end
    end
    check("no old place (" .. lang .. "): " .. table.concat(bad, " "), #bad == 0)
end
for key, place in pairs({ soon = "Büro, Geld", machine = "Büro, Förderung", build = "Büro, Förderung", culture = "Büro, Förderung",
    credit = "Büro, Jahr", promise = "Büro, Startpaket", change = "Büro, Amt" }) do
    check("help names " .. place, t["sr_guide_a_" .. key]:find(place, 1, true) ~= nil)
end
check("the office is under Büro", t.sr_guide_t_paper:find("Büro, Amt", 1, true) ~= nil)
g_modIsLoaded = { FS25_Hofwirtschaft = true, FS25_Auftragsketten = true }
local pages
for _, x in ipairs(H.entries({})) do if x.key == "guide:q:pages" then pages = x end end
check("where is what: three pages", pages ~= nil and #pages.rows == 3 and pages.rows[1][2] == t.sr_guide_a_pagesHof
    and pages.rows[3][2] == t.sr_guide_a_pagesHw)
g_modIsLoaded = {}

---------------------------------------------------------------------------------------------------
-- Hof, Auftraege, Buero side by side
local oldMenu, oldGui, oldDedicated = g_inGameMenu, g_gui, g_dedicatedServer
local sr, ak, hw, fo, map, set = { "sr" }, { "ak" }, { "hw" }, { "fo" }, { "map" }, { "set" }
local rebuilt, mapped = 0, 0
local function menuWith(order)
    local m = { srBoardFrame = sr, akbBookFrame = ak, hwMenuFrame = hw, hwFoerderFrame = fo, pageFrames = {},
        pagingElement = { elements = {}, pages = {}, currentPageIndex = 1, updateAbsolutePosition = function() end,
            updatePageMapping = function() mapped = mapped + 1 end },
        rebuildTabList = function() rebuilt = rebuilt + 1 end,
        updatePages = function() error("never while the menu is closed") end }
    for i, f in ipairs(order) do
        m.pageFrames[i], m.pagingElement.elements[i], m.pagingElement.pages[i] = f, f, { element = f }
    end
    return m
end
local function names(m)
    local a, b, c = {}, {}, {}
    for i, f in ipairs(m.pageFrames) do
        a[i], b[i], c[i] = f[1], m.pagingElement.elements[i][1], m.pagingElement.pages[i].element[1]
    end
    a = table.concat(a, " ")
    return a == table.concat(b, " ") and a == table.concat(c, " ") and a or "lists differ"
end
g_dedicatedServer = nil
g_inGameMenu = menuWith({ map, ak, fo, hw, sr, set })
g_gui = { currentGui = {} }
check("never while a screen is open", not U.orderPages() and names(g_inGameMenu) == "map ak fo hw sr set" and rebuilt == 0)
g_gui = {}
g_inGameMenu.pagingElement.currentPageIndex = 2
check("moved", U.orderPages() and rebuilt == 1 and mapped == 1)
check("side by side: " .. names(g_inGameMenu), names(g_inGameMenu) == "map sr ak hw fo set")
check("the open page stays", g_inGameMenu.pagingElement.pages[g_inGameMenu.pagingElement.currentPageIndex].element == ak)
check("once is enough", not U.orderPages() and rebuilt == 1)
g_inGameMenu = menuWith({ sr, map, hw, set })
g_inGameMenu.akbBookFrame, g_inGameMenu.hwFoerderFrame = nil, nil
check("without the contract book", U.orderPages() and names(g_inGameMenu) == "sr hw map set")
g_inGameMenu, g_gui, g_dedicatedServer = oldMenu, oldGui, oldDedicated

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
check("the animals only with their mod", q["guide:q:pets"] == nil)
local oldHw = g_modIsLoaded.FS25_Hofwirtschaft
g_modIsLoaded.FS25_Hofkatzen, g_modIsLoaded.FS25_Hofwirtschaft = true, true
local _, both = help()
local pets, how = both["guide:q:pets"], both["guide:q:how"]
g_modIsLoaded.FS25_Hofkatzen, g_modIsLoaded.FS25_Hofwirtschaft = nil, oldHw
check("how a task works: note and big project", how ~= nil and #how.rows == 2 and how.rows[1][2] == t.sr_guide_a_how)
check("where the animals are", pets ~= nil and pets.rows[1][2] == t.sr_guide_a_pets and pets.rows[2][2] == t.sr_guide_a_petsPlace)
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
