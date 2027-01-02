-- the shared list "Heute" (g_currentMission.hofMenu, api 1): providers, blocks, claims, post and the two messages
local B, U, Y, G, D = ServerRulesBoard, ServerRulesBoardMenu, ServerRulesToday, ServerRulesBoardGoal, ServerRulesBoardData
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "hofMenu: " .. name) end
end
local env = g_currentMission.environment
local old = { state = B.clientState, redraw = B.onClientState, menu = g_currentMission.hofMenu, offen = g_currentMission.hofOffen,
    tun = g_currentMission.hofTun, farm = g_currentMission.getFarmId, note = g_currentMission.addIngameNotification, i18n = g_i18n,
    log = ServerRules.log, period = env.currentPeriod, year = env.currentYear, ask = g_currentMission.akIsContractMission }
local farm, logs, toasts = 1, {}, {}
g_currentMission.getFarmId = function() return farm end
g_currentMission.addIngameNotification = function(_, kind, text) toasts[#toasts + 1] = text end
ServerRules.log = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end
g_currentMission.hofMenu, g_currentMission.hofOffen, g_currentMission.hofTun = nil, nil, nil
env.currentPeriod, env.currentYear = 4, 2
local t = L10N.de
g_i18n = { hasText = function(_, k) return t[k] ~= nil end, getText = function(_, k) return t[k] end }
B.reset()

local function page() return Y.page(1) end
local function find(list, key)
    for _, e in ipairs(list) do if e.key == key then return e end end
end
local function keys(list, block)
    local out = {}
    for _, e in ipairs(list) do if e.today ~= nil and e.block == block then out[#out + 1] = e.key end end
    return table.concat(out, " ")
end
local function row(key, block, extra)
    local r = { key = key, block = block, text = key }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
local function provide(id, rows)
    g_currentMission.hofMenu.heute[id] = function() return rows end
end

Y.register()
local h = g_currentMission.hofMenu
check("table of api 1", h.api == 1 and h.heute.sr == Y.provider and type(h.neu) == "function" and #h.hoerer == 1
    and type(h.ziel.srFields) == "function" and h.wirt == nil)
Y.register()
check("registered once", #h.hoerer == 1)

-- not ready yet: never "nothing open"
B.clientState = nil
check("no state of the server: loading, not nothing", find(page(), "today:loading") ~= nil and find(page(), "today:nothing") == nil)
B.clientState = { farmId = 1, records = {} }
check("all ready and empty: nothing open", find(page(), "today:nothing").title == t.sr_today_nothing and find(page(), "today:loading") == nil)
provide("ak", nil)
check("another mod not ready: loading", find(page(), "today:loading") ~= nil and find(page(), "today:nothing") == nil)
h.heute.ak = function() error("kaputt") end
page(); page()
local errors = 0
for _, l in ipairs(logs) do if l:find("kaputt", 1, true) then errors = errors + 1 end end
check("broken provider: loading and one log line", find(page(), "today:loading") ~= nil and find(page(), "today:nothing") == nil and errors == 1)
h.heute.ak = function() return "Unsinn" end
check("nonsense is not a list", find(page(), "today:loading") ~= nil)

-- blocks, sorting, one key once, unknown block
provide("ak", { row("hof:ak:b", "lohnt"), row("hof:ak:a", "lohnt"), row("hof:ak:m", "muss", { revier = "feld", rechts = "heute" }),
    row("hof:ak:n", "neu_erfunden", { aktion = { text = "x" }, blatt = "nein" }), row("hof:ak:l", "lang"), { block = "muss" } })
provide("hw", { row("hof:ak:a", "muss"), row("hof:hw:d", "dorf") })
local list = page()
check("the order of the mod stays, unknown block counts as lohnt, a key only once: " .. keys(list, "lohnt"), keys(list, "lohnt") == "hof:ak:b hof:ak:a hof:ak:n")
check("must, bonus, long run", keys(list, "muss") == "hof:ak:m" and keys(list, "dorf") == "hof:hw:d" and keys(list, "lang") == "hof:ak:l")
local heads = {}
for _, e in ipairs(list) do if e.header then heads[#heads + 1] = e.title end end
check("headers in order: " .. table.concat(heads, "|"), table.concat(heads, "|") == table.concat({ t.sr_today_muss, t.sr_today_lohnt, t.sr_today_bonus, t.sr_today_lang }, "|"))
local m = find(list, "hof:ak:m")
check("side in front, when on the right, colour of the block", m.title == t.sr_today_revier_feld .. " hof:ak:m" and m.right == "heute" and m.color == "warn")
check("no leer sentence next to a must", find(list, "today:nothing") == nil and find(list, "today:loading") == nil)
h.heute.hwBrett = function() return {} end
local head
for _, e in ipairs(page()) do if e.header and e.color == "blue" then head = e.title end end
check("with the village board the block is called so", head == t.sr_today_dorf)
h.heute.hwBrett = nil

-- caps: nothing is lost
local many = {}
for i = 1, 9 do many[#many + 1] = row("hof:ak:l" .. i, "lohnt") end
for i = 1, 5 do many[#many + 1] = row("hof:ak:d" .. i, "dorf") end
provide("ak", many)
provide("hw", {})
list = page()
local more, moreBonus = find(list, "today:more:lohnt"), find(list, "today:more:dorf")
check("at most six lines that pay", keys(list, "lohnt"):find("hof:ak:l5", 1, true) ~= nil and keys(list, "lohnt"):find("hof:ak:l6", 1, true) == nil
    and more ~= nil and #more.rows == 4 and more.title == string.format(t.sr_today_more, 4))
check("five bonus lines all fit", keys(list, "dorf") == "hof:ak:d1 hof:ak:d2 hof:ak:d3 hof:ak:d4 hof:ak:d5" and moreBonus == nil)

-- old lists of mods without hofMenu
provide("ak", nil); h.heute.ak, h.heute.hw = nil, nil
g_currentMission.hofOffen = { auftragsketten = function() return { { text = "Stroh pressen", folge = "sonst verfällt er", ort = "Auftragsbuch" } } end,
    serverRules = function() return { { text = "doppelt" } } end }
g_currentMission.hofTun = { fremd = function() return { { text = "Angeln", stand = "2 von 3", ort = "See" } } end,
    serverRules = function() return { { text = "doppelt" } } end }
list = page()
local oldRow = find(list, "hof:alt:auftragsketten:Stroh pressen")
check("old deadlines are musts, old offers are worth it", oldRow ~= nil and oldRow.block == "muss" and find(list, "hof:alt:fremd:Angeln").block == "lohnt"
    and find(list, "hof:alt:fremd:Angeln").right == "2 von 3" and find(list, "today:nothing") == nil)
check("the label says else already: " .. tostring(oldRow.rows[2][3]), oldRow.rows[2][2] == t.sr_today_else and oldRow.rows[2][3] == "verfällt er")
check("own old lists are not read twice", find(list, "hof:alt:serverRules:doppelt") == nil)
provide("ak", {})
check("a mod with hofMenu: its old list is left alone", find(page(), "hof:alt:auftragsketten:Stroh pressen") == nil)
g_currentMission.hofOffen, g_currentMission.hofTun, h.heute.ak = nil, nil, nil

-- buttons with fixed keys
local ran, went = 0, 0
h.ziel.hwBuero = function() went = went + 1 end
provide("hw", { row("hof:hw:a", "lohnt", { x = 10, z = 20, ziel = "hwBuero", aktion = { text = "Mach ich", run = function() ran = ran + 1 end } }),
    row("hof:hw:b", "dorf", { ziel = "gibtsNicht" }) })
list = page()
local ids = {}
for _, b in ipairs(U.buttons("todo", find(list, "hof:hw:a"), false, U.model({}))) do ids[b.id] = b end
check("map, action of the row, go there", ids.map.input == "MENU_EXTRA_2" and ids.action.input == "MENU_EXTRA_1" and ids.action.text == "Mach ich"
    and ids.go.input == "MENU_ACTIVATE" and ids.claim == nil)
ids.action.run(); ids.go.run()
check("both run", ran == 1 and went == 1)
check("no unknown target, no claim on a bonus", #U.buttons("todo", find(list, "hof:hw:b"), false, U.model({})) == 0)

-- "I take it" for rows of other mods: the server keeps it until the month changes
provide("hw", { row("hof:hw:c", "lohnt") })
B.farms[1] = nil
local user = { uid = "u2", farmId = 1, name = "Anna" }
B.dropMonthClaims()
check("claim of a foreign key", B.runAction(user, "claim", "hof:hw:c", "Wolle verkaufen"))
check("only once", not B.runAction(user, "claim", "hof:hw:c", ""))
check("other keys are still checked", not B.runAction(user, "claim", "gibt:es:nicht", ""))
B.refreshFarm(1)
check("survives the next look at the farm", B.claims[1]["hof:hw:c"] ~= nil)
local model = U.model(B.records(1, user))
check("sent to the players", model.claims["hof:hw:c"] ~= nil and model.claims["hof:hw:c"].name == "Anna" and model.claims["hof:hw:c"].mine)
B.clientState = { farmId = 1, records = B.records(1, user) }
local taken = find(page(), "hof:hw:c")
ids = {}
for _, b in ipairs(U.buttons("todo", taken, false, model)) do ids[b.id] = b end
check("the row says who does it", taken.status == string.format(t.sr_board_does, "Anna") and ids.release ~= nil and ids.claim == nil)
env.currentPeriod = 5
B.dropMonthClaims()
check("gone with the month", B.claims[1]["hof:hw:c"] == nil)

-- the rows of this mod
h.heute.hw = nil
env.currentPeriod = 4
B.clientState = { farmId = 1, records = {
    { "S", "Schafstall", "5", "20", "0", "-1", "-1", "food", "s1" },
    { "T", "a:st:s1:food", "food", "", "0", "0", "", "Schafstall", "0" },
    { "T", "a:f:1:harvest", "field", "", "0", "0", "", "7", "harvest", "1", "ready" },
    { "T", "a:f:2:lime", "field", "", "0", "0", "", "8", "lime", "1", "cut" },
    { "T", "a:f:3:weed", "field", "", "0", "0", "", "9", "weed", "1", "grow" },
    { "T", "a:m:1", "mission", "", "0", "0", "", "[Vertrag] Pressen", "7", "0", "0", "1" },
    { "T", "a:m:2", "mission", "", "0", "0", "", "Dreschen", "7", "50", "1", "0" },
    { "T", "a:rep:1", "repair", "", "0", "0", "", "Traktor", "70" },
} }
list = page()
check("lacking stable and contract ending today are musts", keys(list, "muss"):find("hof:sr:a:m:2", 1, true) ~= nil
    and keys(list, "muss"):find("hof:sr:stall:s1", 1, true) ~= nil)
check("ripe field and repair pay " .. keys(list, "lohnt") .. " / " .. keys(list, "muss"), keys(list, "lohnt") == "hof:sr:a:f:1:harvest hof:sr:a:m:1 hof:sr:a:rep:1")
check("field care as one grey line", keys(list, "lang") == "hof:sr:hinweis:felder" and find(list, "hof:sr:hinweis:felder").title:find(string.format(t.sr_today_hints, 2), 1, true) ~= nil)
check("without the order book its contracts stay here", find(list, "hof:sr:a:m:1") ~= nil)
provide("ak", {})
check("with it they are its business", find(page(), "hof:sr:a:m:1") == nil and find(page(), "hof:sr:a:m:2") ~= nil)
h.heute.ak = nil
local labels = {}
for _, r in ipairs(find(page(), "hof:sr:stall:s1:Schafstall").rows) do if r[1] == "row" then labels[#labels + 1] = r[2] end end
for _, e in ipairs(page()) do
    for _, r in ipairs(e.rows or {}) do
        if r[2] == t.sr_today_else then check("no doubled word: " .. tostring(r[3]), string.sub(tostring(r[3]), 1, 6) ~= "sonst ") end
    end
end
check("sheet: what, until, or else, where: " .. table.concat(labels, ","), table.concat(labels, ",") == table.concat({ t.sr_today_what, t.sr_today_until, t.sr_today_else, t.sr_today_where }, ","))

-- the server marks contracts of the chain mod
g_currentMission.akIsContractMission = function() return true end
local marked
for _, task in ipairs(D.collect(1).auto) do if task.key == "mission" then marked = task.args[5] end end
check("chain contract marked", marked == "1")
g_currentMission.akIsContractMission = old.ask

-- own tasks: gone from the page, still in the savegame
B.reset()
B.custom[1] = { { id = "c:1", text = "Zaun", creator = "u2", creatorName = "Anna" } }
for _, r in ipairs(B.records(1, user)) do check("own tasks are not sent", r[3] ~= "own") end
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
check("save", B.save())
B.reset(); B.load()
check("old tasks are read again", B.custom[1] ~= nil and B.custom[1][1].text == "Zaun")
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"

-- a field gets lines of other mods
h.feld.hw = function(farmId, nr) return farmId == 1 and nr == 7 and { { "Letzte Ernten", "Weizen" } } or {} end
h.feld.kaputt = function() error("x") end
local fields = U.entries("fields", U.model({ { "F", "1", "7", "1.00", "3", "grow", "100", "0", "2", "", "" } }))
local last = fields[1].rows[#fields[1].rows]
check("lines of another mod under the field", last[2] == "Letzte Ernten" and last[3] == "Weizen")
h.feld.hw, h.feld.kaputt = nil, nil

-- news: every listener draws again
local drawn, heard = 0, {}
B.onClientState = function() drawn = drawn + 1 end
h.hoerer[#h.hoerer + 1] = function(id) heard[#heard + 1] = id; h.neu(id) end
h.neu("hw")
check("listeners hear it, the open page draws", drawn == 1 and #heard == 1 and heard[1] == "hw")
B.setClientState(1, {})
check("own news draw once", drawn == 2 and heard[2] == "sr")
B.onClientState = nil
h.hoerer[#h.hoerer] = nil

-- post
Y.reset(); toasts = {}
B.showNotice({ "sr_board_note_claim", "Ben", "Wolle" })
B.showNotice({ "sr_board_warn_ready", "7" })
B.showNotice({ "sr_board_warn_stable", "Schafstall" })
check("only the stable is shown, everything is in the post", #toasts == 1 and toasts[1]:find("Schafstall", 1, true) ~= nil and #Y.post == 3)
provide("hw", { { key = "hof:hw:post", block = "post", text = "Post", neu = 2, blatt = { { "Die Bank", "schreibt" } } } })
local post = find(page(), "today:post")
check("post: the list of another mod and this one's, new counted", post.title == string.format(t.sr_today_postNew, 5) and #post.rows == 4)
Y.markRead()
check("read", find(page(), "today:post").title == string.format(t.sr_today_postNew, 2))
for i = 1, 70 do Y.addPost("m" .. i) end
check("sixty are kept", #Y.post == 60 and Y.post[1].text == "m70")
h.heute.hw = nil

-- one message after joining, only when every mod is ready
Y.reset(); toasts = {}
local ready = false
h.heute.ak = function() if ready then return { row("hof:ak:x", "lohnt"), row("hof:ak:y", "lohnt") } end end
B.clientState = { farmId = 1, records = { { "S", "Schafstall", "5", "20", "0", "-1", "-1", "food", "s1" } } }
farm = 0
Y.update(70000)
check("without a farm no message", #toasts == 0 and not Y.joined)
farm = 1
Y.update(9000); Y.update(1000)
check("waits for the other mods", #toasts == 0)
ready = true
Y.update(1000)
check("then one message: " .. tostring(toasts[1]), #toasts == 1 and toasts[1] == "Heute: 1 muss sein, 2 lohnen sich. (Hof, Heute)")
Y.update(70000)
check("only once", #toasts == 1)
Y.reset(); toasts, ready = {}, false
for _ = 1, 70 do Y.update(1000) end
check("after a minute it comes anyway", #toasts == 1 and toasts[1] == "Heute: 1 muss sein. (Hof, Heute)")
check("fits on one line", B.textLength(toasts[1]) <= B.NOTICE_MAX)

-- one message for the new month; the single goal messages go into it
ready = true
Y.update(16)
toasts = {}
env.currentPeriod = 5
Y.update(16)
B.showNotice({ "sr_goal_done", "2.000" })
B.showNotice({ "sr_goal_newAll", "sales:25000", "wood:5000", "forest:1" })
check("no single messages", #toasts == 0 and #Y.post == 2)
Y.update(6000)
check("one for the month: " .. tostring(toasts[1]), #toasts == 1 and toasts[1] == "Juli: 2.000 € Prämie bekommen. 3 neue Monatsziele. (Hof, Heute)"
    and B.textLength(toasts[1]) <= B.NOTICE_MAX)
toasts = {}
B.showNotice({ "sr_goal_done", "1.500" })
check("in the middle of the month the money is shown at once", #toasts == 1)
toasts = {}
env.currentPeriod = 6
Y.markRead()
Y.update(16); Y.update(Y.MONTH_WAIT_MS)
check("a quiet month: " .. tostring(toasts[1]) .. " " .. #toasts, #toasts == 1 and toasts[1] == "August: 1 muss sein, 2 lohnen sich. (Hof, Heute)")

-- the places for lines are shared between the mods, collective lines come last
h.heute.ak = function() return { row("hof:ak:angebote", "lohnt"), row("hof:ak:c2", "lohnt"), row("hof:ak:c10", "lohnt"),
    row("hof:ak:c3", "lohnt"), row("hof:ak:c4", "lohnt") } end
h.heute.hw = function() return { row("hof:hw:f1", "lohnt"), row("hof:hw:f2", "lohnt") } end
B.clientState = { farmId = 1, records = { { "T", "a:f:1:harvest", "field", "", "0", "0", "", "7", "harvest", "1", "ready" },
    { "T", "a:rep:1", "repair", "", "0", "0", "", "Traktor", "70" } } }
list = page()
check("eight lines of three mods: " .. keys(list, "lohnt"),
    keys(list, "lohnt") == "hof:sr:a:f:1:harvest hof:ak:c2 hof:hw:f1 hof:sr:a:rep:1 hof:ak:c10")
local restRows = find(list, "today:more:lohnt").rows
check("the offers are the last of the rest", #restRows == 4 and restRows[4][2] == "hof:ak:angebote")
h.heute.ak, h.heute.hw = nil, nil

-- "I take it" stays when the player leaves and over a restart, until the month changes
B.reset()
env.currentPeriod = 4
B.dropMonthClaims()
B.runAction(user, "claim", "hof:ak:c1", "")
B.dropAbsentClaims({})
check("claim stays while the player is away", B.claims[1]["hof:ak:c1"] ~= nil)
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.loaded, B.blocked, B.source = true, false, nil
check("save with claim", B.save())
B.reset(); B.load(); B.dropMonthClaims()
local kept = (B.claims[1] or {})["hof:ak:c1"]
check("claim is read again", kept ~= nil and kept.uid == "u2" and kept.name == "Anna")
env.currentPeriod = 5
B.reset(); B.load(); B.dropMonthClaims()
check("a claim of last month is gone", (B.claims[1] or {})["hof:ak:c1"] == nil)
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"
B.runAction(user, "claim", "hof:ak:c2", "")
B.dropAbsentClaims({ { uid = "u2", farmId = 2, name = "Anna" } })
check("another farm: the claim ends", B.claims[1]["hof:ak:c2"] == nil)

-- places are named like the tabs that exist
for _, lang in ipairs({ "de", "en" }) do
    local bad = {}
    for k, v in pairs(L10N[lang]) do
        if k:find("^sr_") and (v:find("Menü Aufträge") or v:find("Contracts menu") or v:find("Auftragsbuch, ") or v:find("Contract Book, ")
                or v:find("Auftragsbuch unter") or v:find("Contract Book under")) then bad[#bad + 1] = k end
    end
    table.sort(bad)
    check(lang .. ": old place names " .. table.concat(bad, " "), #bad == 0)
end
check("one word for rules", t.sr_guide_w_rules:find("Regel") ~= nil and t.sr_guide_t_rules:find("Vorschrift") == nil)
B.clientState = { farmId = 1, records = { { "T", "a:m:1", "mission", "", "0", "0", "", "Pressen", "7", "0", "0", "1" },
    { "T", "a:m:2", "mission", "", "0", "0", "", "Dreschen", "7", "50", "0", "0" } } }
list = page()
check("chain contract and contract of the game have their own place",
    find(list, "hof:sr:a:m:1").today.ort == t.sr_today_ortRunningAk and find(list, "hof:sr:a:m:2").today.ort == t.sr_board_offen_ort_missions
    and t.sr_board_offen_ort_missions ~= "Aufträge")

-- "wirt" is set when the page stands, on player PCs only
local oldClient, oldServer, oldDed, oldInstall = g_client, g_server, g_dedicatedServer, U.install
g_server, g_client, g_currentMission.hofMenu = nil, {}, nil
U.install = function() return false end
g_dedicatedServer = nil
B.onMissionLoaded()
check("page missing: no wirt", g_currentMission.hofMenu.wirt == nil)
U.install = function() return true end
B.onMissionLoaded()
check("page there: wirt 1", g_currentMission.hofMenu.wirt == 1)
g_client, g_server, g_dedicatedServer, U.install = oldClient, oldServer, oldDed, oldInstall

B.reset()
B.clientState, B.onClientState, g_currentMission.hofMenu, g_currentMission.hofOffen = old.state, old.redraw, old.menu, old.offen
g_currentMission.hofTun, g_currentMission.getFarmId, g_currentMission.addIngameNotification = old.tun, old.farm, old.note
g_i18n, ServerRules.log, env.currentPeriod, env.currentYear = old.i18n, old.log, old.period, old.year
