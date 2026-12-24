-- hidden items, storage limits, income per hour, Courseplay window (0.18.0); runs after scenarios.lua
local function check(name, cond)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        io.write("FEHLER: " .. name .. "\n")
    end
end
local dir = ServerRules.getSettingsDirectory()
local auto = dir .. "serverRules-auto.xml"
local function rules(body)
    writeFile(auto, "<serverRules>" .. body .. "</serverRules>")
    return ServerRules.reloadSettings(false)
end
writeFile(dir .. "serverRules.xml", '<serverRules><general reloadInterval="60" writeCheckFile="true"/></serverRules>')

local TRACTOR, PLOW = ITEMS[1], ITEMS[2]
local SILO = {xmlFilename = "data/p/silo.xml", price = 50000, dailyUpkeep = 0, name = "Silo", specs = {siloVolume = 900}}
local SOLAR = {xmlFilename = "data/p/solar.xml", price = 9000, dailyUpkeep = 0, name = "Solar", specs = {incomePerHour = {100, 20}}}
table.insert(ITEMS, SILO)
table.insert(ITEMS, SOLAR)
for _, item in ipairs(ITEMS) do item.showInStore = true end
local PLOW_KEY, SILO_KEY = "data/vehicles/a/plow.xml", "data/p/silo.xml"

local sent
local function player()
    sent = {}
    return {getIsServer = function() return false end, sendEvent = function(_, e) table.insert(sent, e) end}
end

---------------------------------------------------------------------------------------------------
-- not for sale
SOLD = {}
rules('<prices><rule item="data/vehicles/a/plow.xml" hidden="true"/><rule item="data/p/silo.xml" price="1234" hidden="true"/></prices>')
check("versteckt: nicht im Shop", PLOW.showInStore == false and SILO.showInStore == false and TRACTOR.showInStore == true)
check("versteckt und Preis in einer Regel", SILO.price == 1234)
check("versteckt: keine ungenutzte Regel", #ServerRules.settings.hiddenKeys == 2)
BuyVehicleEvent.run({vehicleBuyData = {storeItem = PLOW}}, player())
check("Kauf abgelehnt", #SOLD == 0)
local notice, answer = nil, nil
for _, e in ipairs(sent) do
    if e.class == "vehicle" then answer = e else notice = e end
end
check("Kauf: Antwort und Hinweis an den Spieler", answer ~= nil and answer.state == 3 and notice ~= nil and notice.key == "hiddenDenied")
BuyVehicleEvent.run({vehicleBuyData = {storeItem = PLOW, leaseVehicle = true}}, player())
check("Leasing abgelehnt", #SOLD == 0)
BuyPlaceableEvent.run({placeableBuyData = {storeItem = SILO}}, player())
check("Bauen abgelehnt", #SOLD == 0)
BuyExistingPlaceableEvent.run({placeable = {configFileName = SILO.xmlFilename}, ownerFarmId = 1}, player())
check("Karten-Gebaeude abgelehnt, mit Antwort", #SOLD == 0 and #sent == 2)
BuyObjectEvent.run({filename = PLOW.xmlFilename}, player())
check("Objektkauf abgelehnt", #SOLD == 0 and #sent == 2)
PlaceableVehicleBuyingStationEvent.run({storeItemIndex = 1, placeable = {spec_vehicleBuyingStation = {storeItems = {{storeItem = PLOW}}}}}, player())
check("Kaufstation abgelehnt", #SOLD == 0)
BuyVehicleEvent.run({vehicleBuyData = {storeItem = TRACTOR}}, player())
check("anderes bleibt kaufbar", #SOLD == 1)

local screen = setmetatable({}, {__index = ConstructionScreen})
screen:rebuildData()
check("Bau-Menue ohne Verstecktes", #screen.items[1][1] == 2)
check("Suche ohne Verstecktes", #ShopController:getItemsByStoreItems({PLOW, TRACTOR}) == 1)
check("Eigene Fahrzeuge zeigen es weiter", ShopController:getItemsByCategoryOwnedOrLeased() == 4 and PLOW.showInStore == false)

-- used market
local market = {items = {{xmlFilename = PLOW.xmlFilename}, {xmlFilename = TRACTOR.xmlFilename}}}
function market:removeSale(item)
    for i, it in ipairs(self.items) do if it == item then table.remove(self.items, i) break end end
end
g_currentMission.vehicleSaleSystem = market
check("Gebrauchtmarkt geraeumt", ServerRulesHidden.cleanMarket() == 1 and #market.items == 1)
local added = 0
ServerRulesUsedMarket.addSale(market, function() added = added + 1 end, {xmlFilename = PLOW.xmlFilename})
check("Kein neues Angebot", added == 0)
g_currentMission.vehicleSaleSystem = nil

-- contracts
local good = {identifier = 1, vehicles = {{filename = TRACTOR.xmlFilename}}}
local mixed = {identifier = 2, vehicles = {{filename = TRACTOR.xmlFilename}, {filename = PLOW.xmlFilename}}}
local mm = setmetatable({missionVehicles = {plow = {small = {good, mixed}, big = {mixed}}}}, {__index = MissionManager})
local vehicles, id = mm:getRandomVehicleGroup("plow", "small")
check("Auftrag nimmt die Gruppe ohne Verstecktes", id == 1 and #vehicles == 1 and #mm.missionVehicles.plow.small == 2)
vehicles, id = mm:getRandomVehicleGroup("plow", "big")
check("Auftrag ohne gute Gruppe: nur das Erlaubte", id == 2 and #vehicles == 1 and #mixed.vehicles == 2)
check("Spieler sieht dieselbe Liste", #mm:getVehicleGroupFromIdentifier("plow", "big", 2) == 1)

-- the shop of a player is built before the rules arrive
local server = g_server
local sc = setmetatable({}, {__index = ShopController})
sc.displayBrands = {}
for _, item in ipairs(ITEMS) do item.showInStore = true end
sc:load()
for storeItem in pairs(ServerRulesHidden.items) do storeItem.showInStore = false end
local page = sc.displayBrands
g_shopController = sc
ServerRulesHidden.refreshShop()
check("Shop neu aufgebaut, gleiche Liste", sc.displayBrands == page and #page == 2 and sc.isInitialized == true)
ServerRulesHidden.refreshShop()
check("Shop neu aufgebaut: nichts doppelt", #page == 2)

-- taken back
rules('<prices><rule item="data/vehicles/a/plow.xml" hidden="true"/></prices>')
check("Regel weg: wieder im Shop", SILO.showInStore == true and PLOW.showInStore == false and SILO.price == 50000 and #page == 3)
rules('<prices><rule item="data/vehicles/a/plow.xml" hidden="true"/><rule category="x" hidden="false"/></prices>')
writeFile(dir .. "serverRules.xml", '<serverRules><general reloadInterval="60" writeCheckFile="true"/><prices><rule item="data/vehicles/a/plow.xml" hidden="false"/></prices></serverRules>')
ServerRules.reloadSettings(false)
check("Hand-Datei holt es zurueck", PLOW.showInStore == true)
BuyVehicleEvent.run({vehicleBuyData = {storeItem = PLOW}}, player())
check("wieder kaufbar", #SOLD == 2)
g_shopController = nil

---------------------------------------------------------------------------------------------------
-- storage limits: goods are never lost
local WHEAT, RAPE, MANURE = 1, 2, 3
local shared = Storage.create({[WHEAT] = 0, [RAPE] = 0}, 1000)
local perGood = Storage.create({[WHEAT] = 0, [RAPE] = 0}, 0, {[WHEAT] = 800, [RAPE] = 200})
local extension = Storage.create({[WHEAT] = 50}, 2000)
local other = Storage.create({[WHEAT] = 0}, 5000)
local silo = {configFileName = SILO.xmlFilename, spec_silo = {storages = {shared, perGood}}}
local ext = {configFileName = SILO.xmlFilename, spec_siloExtension = {storage = extension}}
local heap = Storage.create({[MANURE] = 100}, 10000)
local manure = {configFileName = SILO.xmlFilename, spec_manureHeap = {manureHeap = heap}}
g_currentMission.placeableSystem.placeables = {silo, ext, manure, {configFileName = "data/p/other.xml", spec_silo = {storages = {other}}}}

ServerRulesPlaced.reset()
rules('<silos><silo item="data/p/silo.xml" maxCapacity="300"/></silos><incomes><income item="data/p/solar.xml" factor="0.5"/></incomes>')
check("vor dem Laden der Fuellstaende: volle Groesse", shared.capacity == 1000)
shared:loadFromXMLFile({[WHEAT] = 600, [RAPE] = 100})
perGood:loadFromXMLFile({[WHEAT] = 500, [RAPE] = 150})
ServerRulesPlaced.rulesChanged(true)
check("Inhalt bleibt", shared:getFillLevel(WHEAT) == 600 and shared:getFillLevel(RAPE) == 100 and perGood:getFillLevel(WHEAT) == 500)
check("Obergrenze ist der Bestand", shared.capacity == 700 and shared:getFreeCapacity(WHEAT) == 0)
check("je Sorte begrenzt", perGood.capacities[WHEAT] == 500 and perGood.capacities[RAPE] == 200 and perGood.capacity == 0)
check("Erweiterung und Misthaufen begrenzt", extension.capacity == 300 and heap.capacity == 300)
check("anderes Lager unberuehrt", other.capacity == 5000)

shared:setFillLevel(100, WHEAT)
ServerRulesPlaced.update(5000)
check("Obergrenze sinkt mit dem Bestand", shared.capacity == 300 and shared:getFreeCapacity(WHEAT) == 100)
-- savegame reload or network: more than the limit comes in
shared:readUpdateStream({[WHEAT] = 650, [RAPE] = 0})
check("Netz: nichts abgeschnitten", shared:getFillLevel(WHEAT) == 650 and shared.capacity == 650)
shared:readStream({[WHEAT] = 20, [RAPE] = 0})
check("Netz: danach wieder begrenzt", shared.capacity == 300)

-- applied again and again: never stacks
for _ = 1, 3 do ServerRulesPlaced.rulesChanged() end
check("mehrfach anwenden stapelt nicht", shared.capacity == 300 and extension.capacity == 300)
rules('<silos><silo item="data/p/silo.xml" maxCapacity="600"/></silos>')
check("Regel geaendert: vom Original aus", shared.capacity == 600 and extension.capacity == 600)
rules('<silos><silo item="data/p/silo.xml" maxCapacity="9999999"/></silos>')
check("Regel vergroessert nie", shared.capacity == 1000 and perGood.capacities[WHEAT] == 800)
rules("")
check("ohne Regel: Original", shared.capacity == 1000 and perGood.capacities[RAPE] == 200 and heap.capacity == 10000 and next(ServerRulesPlaced.storages) == nil)

-- a building that is built later
rules('<silos><silo item="data/p/silo.xml" maxCapacity="300"/></silos>')
local new = Storage.create({[WHEAT] = 0}, 4000)
table.insert(g_currentMission.placeableSystem.placeables, {configFileName = SILO.xmlFilename, spec_silo = {storages = {new}}})
ServerRulesPlaced.update(5000)
check("Neues Silo begrenzt", new.capacity == 300)

-- a production: its own storage rule first, the limit on top, both from the original size
ProductionPoint = ProductionPoint or {}
local pStore = Storage.create({[WHEAT] = 700, [RAPE] = 0}, 0, {[WHEAT] = 1000, [RAPE] = 1000})
local mill = {configFileName = "data/p/mill.xml"}
local millPoint = {owningPlaceable = mill, storage = pStore, productions = {}}
mill.spec_productionPoint = {productionPoint = millPoint}
table.insert(g_currentMission.placeableSystem.placeables, mill)
table.insert(ServerRulesProductions.points, millPoint)
local MILL = '<silos><silo item="data/p/mill.xml" maxCapacity="300"/></silos>'
rules(MILL)
check("Produktionslager begrenzt, Inhalt bleibt", pStore:getFillLevel(WHEAT) == 700 and pStore.capacities[WHEAT] == 700 and pStore.capacities[RAPE] == 300)
rules(MILL .. '<productions><storage item="data/p/mill.xml" capacity="250"/></productions>')
check("Lagerregel der Produktion unter der Grenze", pStore.capacities[RAPE] == 250)
rules(MILL .. '<productions><storage item="data/p/mill.xml" capacityFactor="5"/></productions>')
check("Lagerregel der Produktion ueber der Grenze", pStore.capacities[RAPE] == 300 and pStore.capacities[WHEAT] == 700)
pStore:setFillLevel(10, WHEAT)
ServerRulesPlaced.update(5000)
check("Produktionslager: Grenze sinkt mit dem Verbrauch", pStore.capacities[WHEAT] == 300)
ServerRulesProductions.applyAll(ServerRules.settings)
check("Produktionslager: Grenze bleibt nach neuem Anwenden", pStore.capacities[WHEAT] == 300)
rules("")
check("Produktionslager zurueck", pStore.capacities[WHEAT] == 1000 and pStore.capacities[RAPE] == 1000)
table.remove(ServerRulesProductions.points)
table.remove(g_currentMission.placeableSystem.placeables)
rules('<silos><silo item="data/p/silo.xml" maxCapacity="300"/></silos>')

-- incomplete rules are reported and left out
local rx, list, warned = createXMLFile("r", TMP .. "/r.xml", "serverRules"), {}, {}
setXMLString(rx, "serverRules.silos.silo(0)#item", "a/b.xml")
setXMLString(rx, "serverRules.silos.silo(1)#maxCapacity", "5")
setXMLString(rx, "serverRules.silos.silo(2)#item", "A/C.xml")
setXMLString(rx, "serverRules.silos.silo(2)#maxCapacity", "7")
setXMLString(rx, "serverRules.incomes.income(0)#item", "a/b.xml")
ServerRulesSettings.loadPlacedRules(rx, list, warned)
check("Unvollstaendige Regeln gemeldet", #list.siloRules == 1 and list.siloRules[1].item == "a/c.xml" and #list.incomeRules == 0 and #warned == 3)

---------------------------------------------------------------------------------------------------
-- income per hour
local plant = {configFileName = SOLAR.xmlFilename, spec_solarPanels = {incomePerHour = 80}, spec_incomePerHour = {incomePerHour = 10}}
table.insert(g_currentMission.placeableSystem.placeables, plant)
rules('<incomes><income item="data/p/solar.xml" factor="0.5"/></incomes>')
check("Einnahme halbiert", plant.spec_solarPanels.incomePerHour == 40 and plant.spec_incomePerHour.incomePerHour == 5)
ServerRulesPlaced.update(5000)
ServerRulesPlaced.rulesChanged()
check("Einnahme stapelt nicht", plant.spec_solarPanels.incomePerHour == 40)
rules('<incomes><income item="data/p/solar.xml" factor="0.25"/></incomes>')
check("Einnahme: vom Original aus", plant.spec_solarPanels.incomePerHour == 20)
local fixed, variable = SPEC_TYPES.incomePerHour.getValueFunc(SOLAR)
check("Shop zeigt die Einnahme dieses Servers", fixed == 25 and variable == 5 and SOLAR.specs.incomePerHour[1] == 100)
rules("")
check("Einnahme zurueck", plant.spec_solarPanels.incomePerHour == 80)

-- shop value of the storage
rules('<silos><silo item="data/p/silo.xml" maxCapacity="300"/></silos><incomes><income item="data/p/solar.xml" factor="0.5"/></incomes>'
    .. '<prices><rule item="data/vehicles/a/tractor.xml" hidden="true"/></prices><courseplay moveInfoWindow="false"/>')
check("Shop zeigt das begrenzte Lager", SPEC_TYPES.siloVolume.getValueFunc(SILO) == 300 and SILO.specs.siloVolume == 900)

-- control file
local xml = loadXMLFile("check", dir .. "serverRules-check.xml")
check("Kontrolldatei: versteckt", getXMLString(xml, "serverRulesCheck.hidden.item(0)#key") == TRACTOR.xmlFilename and getXMLInt(xml, "serverRulesCheck.hidden#count") == 1)
check("Kontrolldatei: Lager", getXMLString(xml, "serverRulesCheck.silos.silo(0)#item") == SILO_KEY and getXMLFloat(xml, "serverRulesCheck.silos.silo(0)#maxCapacity") == 300
    and getXMLInt(xml, "serverRulesCheck.silos.silo(0)#storages") == 5 and getXMLFloat(xml, "serverRulesCheck.silos.silo(0).storage(0)#originalCapacity") == 1000)
check("Kontrolldatei: Einnahme", getXMLFloat(xml, "serverRulesCheck.incomes.income(0)#factor") == 0.5 and getXMLFloat(xml, "serverRulesCheck.incomes.income(0)#incomePerHour") == 45)

-- wrong rules are reported, not applied
local settings = ServerRulesSettings.loadAll(dir)
check("Regeln gelesen", #settings.siloRules == 1 and #settings.incomeRules == 1 and settings.moveCourseplayWindow == false)

---------------------------------------------------------------------------------------------------
-- a player gets the same values
local text = ServerRules.rulesText
rules("")
ServerRulesPlaced.reset()
shared:readStream({[WHEAT] = 640, [RAPE] = 0})
g_server = nil
ServerRules.onRulesChunk(1000, 1, 1, text)
check("Spieler: Regeln uebernommen", TRACTOR.showInStore == false and shared.capacity == 640 and extension.capacity == 300 and plant.spec_solarPanels.incomePerHour == 40)
shared:readUpdateStream({[WHEAT] = 700, [RAPE] = 0})
check("Spieler: Anzeige folgt dem Server", shared:getFillLevel(WHEAT) == 700 and shared.capacity == 700)
check("Spieler: Courseplay-Schalter", ServerRules.client.rules.moveCourseplayWindow == false and not ServerRulesCourseplay.isEnabled())
ServerRules.onRulesChunk(1001, 1, 1, ServerRulesSettings.serializeRules({}))
check("Spieler: Regeln wieder weg", TRACTOR.showInStore == true and shared.capacity == 1000 and plant.spec_solarPanels.incomePerHour == 80)

---------------------------------------------------------------------------------------------------
-- Courseplay window
getNormalizedScreenValues = function(x, y) return x / 1920, y / 1080 end
g_hudAnchorLeft, g_hudAnchorTop = 0.01, 0.98
local moves = 0
local function hud(x, y)
    return {x = x / 1920, y = y / 1080, moveToPosition = function(self, nx, ny) moves = moves + 1 self.x, self.y = nx, ny end}
end
local cp = {CpHudInfoTexts = {basePosition = {x = 1620, y = 980}}, g_Courseplay = {}}
ServerRulesCourseplay.reset()
ServerRulesCourseplay.update(5000)
check("ohne Courseplay: nichts", not ServerRulesCourseplay.done and moves == 0)
_G.FS25_Courseplay = cp
ServerRulesCourseplay.update(5000)
check("Fenster noch nicht da: warten", not ServerRulesCourseplay.done)
cp.g_Courseplay.infoTextsHud = hud(1620, 980)
ServerRulesCourseplay.update(5000)
ServerRulesCourseplay.update(5000)
check("Fenster einmal nach links verschoben", moves == 1 and ServerRulesCourseplay.result == "moved" and cp.g_Courseplay.infoTextsHud.x < 0.25)
ServerRulesCourseplay.reset()
ServerRulesCourseplay.update(5000)
check("eigener Platz des Spielers bleibt", moves == 1 and ServerRulesCourseplay.result == "player")
cp.g_Courseplay.infoTextsHud = hud(1620, 980)
ServerRules.client.rules.moveCourseplayWindow = false
ServerRulesCourseplay.reset()
ServerRulesCourseplay.update(5000)
check("abgeschaltet: bleibt", moves == 1 and ServerRulesCourseplay.result == "off")
_G.FS25_Courseplay = nil

g_server = server
g_currentMission.placeableSystem.placeables = {}
ServerRulesPlaced.reset()
ServerRulesHidden.reset()
check("nach dem Verlassen alles zurueck", shared.capacity == 1000 and PLOW.showInStore == true)
