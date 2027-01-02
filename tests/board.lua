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
check("todo groups", todo[1].header == true and todo[1].title == "sr_today_muss")
for _, tab in ipairs({"factories", "stables", "server"}) do
    check("entries " .. tab, #ServerRulesBoardMenu.entries(tab, model) >= 1)
end
local first
for _, e in ipairs(todo) do
    if e.task ~= nil and e.task.key == "input" then first = e end
    check("no own tasks on the page", e.task == nil or not e.task.own)
end
local ids = {}
for _, b in ipairs(ServerRulesBoardMenu.buttons("todo", first, false, model)) do ids[b.id] = b end
check("buttons: take it on, map, go there; no own task", ids.claim == nil and ids.action ~= nil and ids.action.text == "sr_board_btn_claim"
    and ids.add == nil and ids.done == nil and ids.delete == nil)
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
    for _, b in ipairs(U.buttons("todo", {today = {key = "hof:x", blatt = {}, mehr = {}}, block = "dorf"}, false, m)) do check("row without a place: no map button", b.id ~= "map") end
    local near, far = {getWorldPosition = function() return 110, -40 end}, {getWorldPosition = function() return 170, -40 end}
    STABLE.spec_hotspots = {mapHotspots = {far, near}}
    g_currentMission.setMapTargetHotspot = function(self, h) self.currentMapTargetHotspot = h end
    -- "show on the map" opens the map page, moves it to the place and marks it
    local dialogs, center, zoom, selected, pinned = {}, nil, nil, nil, 0
    InfoDialog = {show = function(text) dialogs[#dialogs + 1] = text end}
    PlaceableHotspot = {}
    near.isa = function(_, class) return class == PlaceableHotspot end
    local page = {aiTargetMapHotspot = {setWorldPosition = function(self, x, z) self.x, self.z = x, z end},
        setMapSelectionItem = function(_, h) selected = h end,
        ingameMap = {zoom = function(_, _, z) zoom = z end, setCenterToWorldPosition = function(_, x, z) center = {x, z} end}}
    local menu = {pageMapOverview = page, currentPage = "board"}
    menu.goToPage = function(self, p) self.currentPage = p end
    g_inGameMenu = menu
    g_currentMission.addMapHotspot = function(_, h) pinned = pinned + 1 end
    g_currentMission.removeMapHotspot = function(_, h) end
    check("nothing marked: no remove button", ids.unmark == nil)
    ids.map.run()
    check("map page opens at the building", menu.currentPage == page and center[1] == 110 and center[2] == -40 and zoom == U.MAP_ZOOM)
    check("marks and selects the nearest symbol", g_currentMission.currentMapTargetHotspot == near and selected == near and #dialogs == 0 and pinned == 0)
    ids.map.run()
    check("second press shows it again", g_currentMission.currentMapTargetHotspot == near and #dialogs == 0)
    ids = {}
    for _, b in ipairs(U.buttons("todo", food, false, m)) do ids[b.id] = b end
    check("remove button while marked", ids.unmark ~= nil)
    ids.unmark.run()
    check("mark removed", g_currentMission.currentMapTargetHotspot == nil and not U.isMarked(food))
    -- a person of Hofwirtschaft with its own symbol is meant before the building behind it
    NPCHotspot = {}
    local person = {getWorldPosition = function() return 118, -44 end, isa = function(_, class) return class == NPCHotspot end}
    g_currentMission.hofSymbol = function() return person end
    menu.currentPage, selected = "board", nil
    U.showOnMap(food)
    check("own symbol of a person first", g_currentMission.currentMapTargetHotspot == person and selected == person and center[1] == 118)
    U.unmark(food)
    g_currentMission.hofSymbol = function() error("broken") end
    U.showOnMap(food)
    check("a broken neighbour does no harm", g_currentMission.currentMapTargetHotspot == near)
    U.unmark(food)
    g_currentMission.hofSymbol = function() return nil end
    U.showOnMap(food)
    check("no person there: the building", g_currentMission.currentMapTargetHotspot == near)
    U.unmark(food)
    g_currentMission.hofSymbol, NPCHotspot = nil, nil
    -- a place without a symbol: the page's own pin
    menu.currentPage, selected = "board", nil
    U.showOnMap({x = 5000, z = 4000, title = "x"})
    check("no symbol: centered with a pin", menu.currentPage == page and center[1] == 5000 and center[2] == 4000 and pinned == 1 and page.aiTargetMapHotspot.x == 5000
        and g_currentMission.currentMapTargetHotspot == nil and #dialogs == 0)
    -- the vehicle drove on since the server looked; a building next to the old place is not meant
    local function car(name, x) return {getFullName = function() return name end, getMapHotspot = function() return {getWorldPosition = function() return x, 0 end, car = name} end} end
    g_currentMission.vehicleSystem.vehicles = {car("Fendt", 400), car("Claas", 105)}
    U.showOnMap({x = 100, z = -50, title = "tanken", task = {id = "a:fuel:t1", key = "fuel", args = {"Fendt", "5"}}})
    check("vehicle is found by its name", center[1] == 400 and g_currentMission.currentMapTargetHotspot.car == "Fendt")
    g_currentMission.vehicleSystem.vehicles = {TRACTOR}
    -- older game without the centre function: the page's pan function gets the place
    page.ingameMap.setCenterToWorldPosition = nil
    page.ingameMap.panToHotspot = function(_, h) center = {h:getWorldPosition()} end
    U.showOnMap({x = 300, z = 200, title = "x"})
    check("fallback for the centre", center[1] == 300 and center[2] == 200)
    -- the page does not open: a dialog in front of the menu, not a notice behind it
    menu.goToPage, menu.currentPage = function() end, "board"
    U.showOnMap(food)
    check("page does not open: dialog", #dialogs == 1 and dialogs[1] == "sr_board_map_on")
    U.showOnMap({title = "x"})
    check("no place: dialog", #dialogs == 2 and dialogs[2] == "sr_board_map_none")
    -- fields
    local FF = ServerRulesBoardFields
    local realSet, realIs = FF.setMark, FF.isMarked
    FF.setMark = function() return {field = true}, 700, 800 end
    FF.isMarked = function() return true end
    menu.goToPage = function(self, p) self.currentPage = p end
    U.showOnMap({field = "7", title = "Feld 7"})
    check("field is shown", center[1] == 700 and center[2] == 800)
    FF.setMark, FF.isMarked = realSet, realIs
    g_inGameMenu, InfoDialog, PlaceableHotspot, g_currentMission.currentMapTargetHotspot, U.marked = nil, nil, nil, nil, nil
    STABLE.rootNode, PP.owningPlaceable.rootNode, STABLE.spec_hotspots = nil, nil, nil
    check("no place, no line", #U.model(B.records(1, {uid = "u2", farmId = 1})).stables == 1)
end

-- silos that a factory really takes from
do
    local U = ServerRulesBoardMenu
    local function store(level, farm) return {getFillLevel = function(_, ft) return ft == 10 and level or 0 end, getFillLevels = function() return {[10] = level} end,
        getOwnerFarmId = function() return farm or 1 end} end
    local silo, foreign, distant = store(300000), store(500, 2), store(7000)
    local function building(name, storage) return {spec_siloExtension = {storage = storage}, getName = function() return name end, getOwnerFarmId = function() return 1 end} end
    local oldPlaceables, oldFill = g_currentMission.placeableSystem.placeables, PP.getFillLevel
    g_currentMission.placeableSystem.placeables = {building("Rapssilo", silo), building("Weit weg", distant)}
    PP.activeProductions = {PROD}
    local function input()
        return D.production(PP, 1, D.storageNames()).recipes[1].inputs[1]
    end
    local i = input()
    check("silo without a connection is not shown", #i.silos == 0 and i.total == 0 and i.empty and i.low)
    PP.unloadingStation = {targetStorages = {[PP.storage] = PP.storage, [silo] = silo, [foreign] = foreign}}
    PP.loadingStation = {sourceStorages = {[PP.storage] = PP.storage}}
    check("counts but cannot be taken: not shown", #input().silos == 0)
    PP.loadingStation.sourceStorages[silo], PP.loadingStation.sourceStorages[foreign] = silo, foreign
    i = input()
    check("connected silo: name, amount, sum and reach", #i.silos == 1 and i.silos[1].name == "Rapssilo" and i.silos[1].level == 300000 and i.level == 0
        and i.total == 300000 and i.hours == 5000 and not i.empty and not i.low)
    PP.getFillLevel = function() return 0 end
    check("the factory's own count decides", #input().silos == 0)
    PP.getFillLevel = function() return 300000 end
    B.reset()
    B.farms[1] = D.collect(1)
    local inTask = false
    for _, t in ipairs(B.farms[1].auto) do inTask = inTask or t.key == "input" end
    check("no task while the silo has enough", not inTask)
    local m = U.model(B.records(1, {uid = "u2", farmId = 1}))
    local rows = U.entries("factories", m)[1].rows
    local at = nil
    for k, r in ipairs(rows) do if r[2] == "sr_board_in" then at = k end end
    check("rows: sum with reach, own storage, silo", at ~= nil and rows[at][3] == "300.000 l" and rows[at][4] == "sr_board_hours" and rows[at + 1][2] == "sr_board_inOwn"
        and rows[at + 1][3] == "0 l (0 %)" and rows[at + 2][2] == "sr_board_inSilo" and rows[at + 2][3] == "300.000 l" and rows[at + 3][2] ~= "sr_board_getFrom")
    PP.unloadingStation, PP.loadingStation, PP.getFillLevel = nil, nil, oldFill
    B.farms[1] = D.collect(1)
    rows = U.entries("factories", U.model(B.records(1, {uid = "u2", farmId = 1})))[1].rows
    local lines, hint = 0, false
    for _, r in ipairs(rows) do if r[2] == "sr_board_in" then lines = lines + 1 end; hint = hint or r[2] == "sr_board_getFrom" or r[2] == "sr_board_inSilo" end
    check("not connected: one line, silo only as a hint where to get it", lines == 1 and hint)
    g_currentMission.placeableSystem.placeables = oldPlaceables
    B.reset()
end
