local B, D = ServerRulesBoard, ServerRulesBoardData
RESULT_OK, RESULT_FAILED = 0, 0
FAILS = {}
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end

-- data
local snap = D.collect(1)
local keys = {}
for _, t in ipairs(snap.auto) do keys[t.key] = t end
check("input task", keys.input ~= nil and keys.input.args[1] == "10")
check("water task", keys.water ~= nil and keys.food == nil)
check("fuel task", keys.fuel ~= nil and keys.fuel.args[2] == "5")
check("mission task", keys.mission ~= nil and keys.mission.args[2] == "7" and keys.mission.args[3] == "50")
check("production state", snap.productions[1].state == "missing" and snap.productions[1].costs == 120)
check("output reach", snap.productions[1].recipes[1].inputs[1].hours == 0)
check("other farm empty", #D.collect(2).auto == 0)

-- rights
B.reset()
B.farms[1], B.farms[2] = D.collect(1), D.collect(2)
local anna, ben, carl = B.userOfConnection(CONN.anna), B.userOfConnection(CONN.ben), B.userOfConnection(CONN.carl)
check("users", anna.farmId == 1 and carl.farmId == 2)
check("add", B.runAction(anna, "add", "", "  Zaun flicken\n "))
check("cleaned", B.custom[1][1].text == "Zaun flicken")
local id = B.custom[1][1].id
check("foreign farm claim", not B.runAction(carl, "claim", id, ""))
check("foreign farm delete", not B.runAction(carl, "delete", id, ""))
check("claim", B.runAction(ben, "claim", id, ""))
check("notice only to others", #CONN.anna.events == 1 and #CONN.ben.events == 0 and #CONN.carl.events == 0)
check("claim taken", not B.runAction(anna, "claim", id, ""))
check("release not mine", not B.runAction(anna, "release", id, ""))
check("delete not creator", not B.runAction(ben, "delete", id, ""))
ben.admin = true
check("admin may delete", B.mayEdit(ben, B.custom[1][1]))
ben.admin = false
check("release", B.runAction(ben, "release", id, ""))
check("unknown", not B.runAction(anna, "hack", id, ""))
check("80 chars", #B.cleanText(string.rep("\195\164", 100)) == 160)
for i = 1, 40 do B.runAction(anna, "add", "", "x" .. i) end
check("max 30", #B.custom[1] == 30)
check("claim auto", B.runAction(ben, "claim", "a:fuel:t1", ""))
g_missionManager.missions[1].status = 9
B.runAction(anna, "claim", "a:m:m1", "")
B.refreshFarm(1)
check("claim of vanished task dropped", B.claims[1]["a:m:m1"] == nil and B.claims[1]["a:fuel:t1"] ~= nil)
B.dropAbsentClaims({anna})
check("claim of gone player dropped", B.claims[1]["a:fuel:t1"] == nil)

-- network: write = read, only changes are sent
B.sent = {}
CONN.anna.events = {}
B.sendFarm(1)
B.sendFarm(1)
check("send once", #CONN.anna.events == 1)
local ev = CONN.anna.events[1]
local stream = {}
ev:writeStream(stream, CONN.anna)
local back = ServerRulesBoardStateEvent.emptyNew()
back:readStream(stream, {getIsServer = function() return true end})
check("state roundtrip", #stream == 0 and back.farmId == 1 and B.signature(back.records) == B.signature(ev.records))
check("client state", B.clientState ~= nil and B.clientState.farmId == 1)
local act = ServerRulesBoardActionEvent.new("add", "", "Netz")
stream = {}
act:writeStream(stream)
B.custom[1] = {}
ServerRulesBoardActionEvent.emptyNew():readStream(stream, CONN.anna)
check("action over net", #stream == 0 and B.custom[1][1].text == "Netz")
stream = {}
ServerRulesBoardNoticeEvent.new({"k", "a"}):writeStream(stream)
local n = ServerRulesBoardNoticeEvent.emptyNew()
n:readStream(stream, {getIsServer = function() return false end})
check("notice roundtrip", #stream == 0 and n.message[2] == "a")

-- model and menu entries
local model = ServerRulesBoardMenu.model(back.records)
check("model", #model.productions == 1 and #model.stables == 1 and #model.tasks >= 3)
local todo = ServerRulesBoardMenu.entries("todo", model)
check("todo groups", todo[1].header == true and todo[2].task ~= nil)
for _, tab in ipairs({"factories", "stables", "server"}) do
    check("entries " .. tab, #ServerRulesBoardMenu.entries(tab, model) >= 1)
end
local own
for _, e in ipairs(todo) do if e.task ~= nil and e.task.own then own = e end end
local ids = {}
for _, b in ipairs(ServerRulesBoardMenu.buttons("todo", own, false, model)) do ids[b.id] = true end
check("buttons", ids.claim and ids.add and ids.done and ids.delete)
check("wrap", #ServerRulesBoardMenu.wrap({{"text", "aaa bbb ccc"}}, 7) == 2)

-- save / load
B.reset()
B.custom[1] = {{id = "c:3", text = "Kalk f\195\188r Feld 7", creator = "u2", creatorName = "Anna"}}
B.nextId = 4
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
check("save", B.save())
B.reset()
B.load()
check("load", B.custom[1] ~= nil and B.custom[1][1].text == "Kalk f\195\188r Feld 7" and B.nextId == 4)
writeFile(TMP .. "/savegame1/serverRules-board.xml", "kaputt")
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"
removeFile(TMP .. "/tempsavegame/serverRules-board.xml")
B.reset()
B.load()
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
B.save()
check("unreadable kept", B.blocked and fileExists(TMP .. "/tempsavegame/serverRules-board.xml"))

-- warnings
B.reset()
local function list(ok, count)
    local t = {}
    for i = 1, count do t[i] = {key = "p" .. i, name = "P" .. i, ok = ok, kind = "prod"} end
    return t
end
B.warnings(list(true, 1), 0)
check("grace", #B.warnings(list(false, 1), 1000) == 0)
B.warnings(list(true, 1), 61000)
check("warn", #B.warnings(list(false, 1), 70000) == 1)
B.warnings(list(true, 1), 80000)
check("throttle", #B.warnings(list(false, 1), 90000) == 0)
B.warnings(list(true, 1), 100000)
check("after 20 min", #B.warnings(list(false, 1), 70000 + 20 * 60000) == 1)
B.reset()
B.warnings(list(true, 4), 0)
local m = B.warnings(list(false, 4), 70000)
check("summed", #m == 1 and m[1][1] == "sr_board_warn_many")

-- cycle and failure switch
B.reset()
CONN.anna.events = {}
for i = 1, 10 do B.update(1000) end
check("cycle sends", #CONN.anna.events == 1)
B.reset()
local old = g_currentMission.userManager
g_currentMission.userManager = {getUsers = function() error("boom") end}
B.update(10000)
check("switches off", B.failed)
g_currentMission.userManager = old
B.reset()
local sx = createXMLFile("x", TMP .. "/s.xml", "serverRules")
check("settings absent", B.readSettings(sx, "serverRules.board") == nil)
setXMLBool(sx, "serverRules.board#warnings", false)
local st = B.readSettings(sx, "serverRules.board")
check("settings read", st ~= nil and st.warnings == false and st.enabled == true)

-- saving never depends on the failure switch
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
local file = TMP .. "/tempsavegame/serverRules-board.xml"
B.reset()
B.loaded = true
B.custom[1] = {{id = "c:1", text = "Bleibt", creator = "u2", creatorName = "Anna"}}
B.failed = true
removeFile(file)
B.onSave()
check("switched off still saves", fileExists(file))
-- save throws: the loaded file is taken over
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"
B.save()
B.reset()
B.load()
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
removeFile(file)
local oldSet = setXMLString
setXMLString = function() error("boom") end
B.onSave()
setXMLString = oldSet
check("save error keeps old file", fileExists(file))
-- load breaks off: blocked, the old file is taken over
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"
B.reset()
local oldGet = getXMLString
getXMLString = function() error("boom") end
B.onMissionLoaded()
getXMLString = oldGet
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
removeFile(file)
B.onSave()
check("load error keeps old file", B.failed and B.blocked and fileExists(file))

-- two buildings with the same name keep their own selection key
B.reset()
local twins = ServerRulesBoardMenu.model({
    {"S", "Kuhstall", "1", "5", "-1", "-1", "-1", "", "a"}, {"S", "Kuhstall", "2", "5", "-1", "-1", "-1", "", "b"},
    {"P", "Muehle", "off", "0", "m1"}, {"P", "Muehle", "off", "0", "m2"}})
local se = ServerRulesBoardMenu.entries("stables", twins)
local fe = ServerRulesBoardMenu.entries("factories", twins)
check("twin keys", ServerRulesBoardMenu.key(se[1]) ~= ServerRulesBoardMenu.key(se[2])
    and ServerRulesBoardMenu.key(fe[1]) ~= ServerRulesBoardMenu.key(fe[2]))

-- one of two recipes missing material is no stop
local second = {status = 1, cyclesPerMinute = 1, name = "Brot", inputs = {}, outputs = {}}
PP.productions, PP.activeProductions = {PROD, second}, {PROD, second}
local two = D.collect(1)
check("one recipe still runs", two.buildings[1].ok == true and two.productions[1].state == "missing")
second.status = 2
check("all recipes stopped", D.collect(1).buildings[1].ok == false)
PP.productions, PP.activeProductions = {PROD}, {PROD}

-- places, help, recipes of idle buildings and "show on the map"
do
    local U = ServerRulesBoardMenu
    getWorldTranslation = function(node) return node.x, 0, node.z end
    STABLE.rootNode = {x = 104, z = -47}
    PP.owningPlaceable.rootNode = {x = 996, z = 12}
    FOOD[1] = 0
    PP.activeProductions = {}
    B.reset()
    B.farms[1] = D.collect(1)
    local rec = B.records(1, {uid = "u2", farmId = 1})
    local m = U.model(rec)
    check("place of a stable", m.stables[1].x == 100 and m.stables[1].z == -50)
    check("place of a factory", m.productions[1].x == 1000 and m.productions[1].z == 10)
    local food = nil
    for _, e in ipairs(U.entries("todo", m)) do if e.task ~= nil and e.task.key == "food" then food = e end end
    check("task has the place of its building", food ~= nil and food.x == 100 and food.z == -50)
    local help = false
    for _, r in ipairs(food.rows) do if r[2] == "sr_board_help_food" then help = true end end
    check("task explains itself", help)
    local fac = U.entries("factories", m)[1]
    local head, row = false, false
    for _, r in ipairs(fac.rows) do head = head or (head == false and r[1] == "header" and r[2] == "sr_board_canMake"); row = row or (r[1] == "row" and r[3] ~= nil and string.find(r[3], "sr_board_from") ~= nil) end
    check("idle factory shows its recipes", head and row)
    local ids = {}
    for _, b in ipairs(U.buttons("todo", food, false, m)) do ids[b.id] = b end
    check("map button", ids.map ~= nil)
    for _, b in ipairs(U.buttons("todo", {task = {id = 1, own = true, edit = true, claimedBy = ""}}, false, m)) do check("own task without a place: no map button", b.id ~= "map") end
    local near, far = {getWorldPosition = function() return 110, -40 end}, {getWorldPosition = function() return 170, -40 end}
    STABLE.spec_hotspots = {mapHotspots = {far, near}}
    g_currentMission.setMapTargetHotspot = function(self, h) self.currentMapTargetHotspot = h end
    local notes = {}
    local oldNotice = B.showNotice
    B.showNotice = function(msg) check("notice is a message table", type(msg) == "table") notes[#notes + 1] = msg[1] end
    ids.map.run()
    check("marks the nearest symbol", g_currentMission.currentMapTargetHotspot == near)
    ids.map.run()
    check("second press removes the mark", g_currentMission.currentMapTargetHotspot == nil)
    U.showOnMap({x = 5000, z = 5000, title = "x"})
    check("no symbol: only a message", g_currentMission.currentMapTargetHotspot == nil and table.concat(notes, " ") == "sr_board_map_on sr_board_map_off sr_board_map_none")
    B.showNotice = oldNotice
    STABLE.rootNode, PP.owningPlaceable.rootNode, STABLE.spec_hotspots = nil, nil, nil
    check("no place, no line", #U.model(B.records(1, {uid = "u2", farmId = 1})).stables == 1)
end
