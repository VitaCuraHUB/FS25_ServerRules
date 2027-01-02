RESULT_OK, RESULT_FAILED = 0, 0
local real = io.write
local function check(name, cond)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        real("FEHLER: " .. name .. "\n")
    end
end
local function logged(part)
    for _, l in ipairs(LOG) do if string.find(l, part, 1, true) then return true end end
    return false
end

-- the board script of the neighbour is replaced by a stub
ServerRulesBoard = ServerRulesBoardStub

local dir = ServerRules.getSettingsDirectory()
createFolder(dir)
local manual, auto = dir .. "serverRules.xml", dir .. "serverRules-auto.xml"
local function write(path, body) writeFile(path, "<serverRules>" .. body .. "</serverRules>") end

-- settings: read, merge, distribute
write(auto, '<prices><rule priceFactor="2"/></prices><board enabled="true" warnings="false"/>')
write(manual, '<general reloadInterval="60"/><prices><rule item="data/vehicles/a/plow.xml" price="5000"/></prices>')
ServerRules.reloadSettings(true)
check("Preis aus auto", ITEMS[1].price == 200000)
check("Hand-Datei gewinnt", ITEMS[2].price == 5000)
check("board verteilt", ServerRules.settings.board.enabled == true and ServerRules.settings.board.warnings == false)
local r = ServerRulesSettings.deserializeRules(ServerRules.rulesText)
check("board beim Client", r.board.enabled == true and r.board.warnings == false)
check("ohne debug keine Diagnosezeilen", not logged("Diagnose"))

-- reload without a change: nothing is sent again
local rev = ServerRules.revision
check("unveraendert ok", ServerRules.reloadSettings(false) == true)
check("unveraendert: gleicher Stand", ServerRules.revision == rev)

-- once a minute only a fingerprint is compared; the files are read again only after a change
do
    local reads, loadAll = 0, ServerRulesSettings.loadAll
    ServerRulesSettings.loadAll = function(...) reads = reads + 1; return loadAll(...) end
    ServerRules.fileSignature = nil
    local opened, lastPath, realLoad = 0, nil, loadXMLFile
    loadXMLFile = function(name, path)
        if name == "serverRulesSignature" then opened, lastPath = opened + 1, path end
        return realLoad(name, path)
    end
    saveXMLFileToMemory, getMD5 = nil, nil
    check("ohne die Funktionen des Spiels wird wie frueher gelesen", ServerRules.reloadIfChanged() == true and reads == 1)
    ServerRules.reloadIfChanged()
    check("und zwar jedes Mal", reads == 2)
    saveXMLFileToMemory = function() return readFile(lastPath) end
    getMD5 = function(text) return "#" .. #text .. text:sub(-60) end
    ServerRules.reloadIfChanged()
    reads = 0
    for _ = 1, 5 do ServerRules.reloadIfChanged() end
    check("unveraendert: fuenf Mal nachgesehen, nie gelesen", reads == 0 and opened >= 10)
    local stand = ServerRules.revision
    write(manual, '<general reloadInterval="60"/><prices><rule item="data/vehicles/a/plow.xml" price="5100"/></prices>')
    check("geaendert: gelesen und wirksam", ServerRules.reloadIfChanged() == true and reads == 1 and ITEMS[2].price == 5100
        and ServerRules.revision == stand + 1)
    write(manual, '<general reloadInterval="60"/><prices><rule item="data/vehicles/a/plow.xml" price="5000"/></prices>')
    ServerRules.reloadIfChanged()
    reads = 0
    writeFile(auto, "<serverRules><prices>")
    check("halb geschriebene Datei: die volle Pruefung entscheidet", ServerRules.reloadIfChanged() == false and reads == 1)
    write(auto, '<prices><rule priceFactor="2"/></prices><board enabled="true" warnings="false"/>')
    check("repariert: wieder gelesen", ServerRules.reloadIfChanged() == true and reads == 2)
    ServerRulesSettings.loadAll, loadXMLFile, saveXMLFileToMemory, getMD5 = loadAll, realLoad, nil, nil
    rev = ServerRules.revision
end

-- broken file: previous values stay
writeFile(auto, "<serverRules><prices>")
check("kaputt meldet false", ServerRules.reloadSettings(false) == false)
check("alte Werte bleiben", ITEMS[1].price == 200000 and ServerRules.revision == rev)
check("Fehler im Log", logged("nicht lesbar"))
ServerRules.settings = nil
ServerRules.reloadSettings(true)
check("Start mit kaputter Datei nimmt die lesbare", ITEMS[1].price == 100000 and ITEMS[2].price == 5000)

-- a file that was broken from the start does not block the other one
write(manual, '<prices><rule item="data/vehicles/a/plow.xml" price="7000"/></prices>')
check("Heile Datei wirkt trotz von Anfang an kaputter", ServerRules.reloadSettings(false) == false and ITEMS[2].price == 7000)
-- both readable again, then one breaks: changes in the other wait
write(auto, '<prices><rule priceFactor="2"/></prices>')
ServerRules.reloadSettings(false)
writeFile(auto, "<serverRules><prices>")
write(manual, '<prices><rule item="data/vehicles/a/plow.xml" price="8000"/></prices>')
ServerRules.reloadSettings(false)
check("Kaputt gewordene Datei haelt alte Werte", ITEMS[2].price == 7000 and ITEMS[1].price == 200000)
check("Hinweis auf andere Datei", logged("auch Aenderungen an der anderen"))
write(manual, '<general reloadInterval="60"/><prices><rule item="data/vehicles/a/plow.xml" price="5000"/></prices>')

-- pallet move only: still applied
write(auto, '<prices><rule priceFactor="2"/></prices>')
ServerRules.reloadSettings(false)
rev = ServerRules.revision
write(auto, '<prices><rule priceFactor="2"/></prices><pallets><move building="barn.xml" x="5" z="1"/></pallets>')
ServerRules.reloadSettings(false)
check("Palettenverlegung zaehlt als Aenderung", ServerRules.revision == rev + 1)

-- debug switch
write(manual, '<general debug="true"/>')
ServerRules.reloadSettings(false)
ServerRules.debug("Diagnose Test")
check("debug an", logged("Diagnose Test"))

-- productions
local pp = {owningPlaceable = {configFileName = "data/p/bakery.xml"}, productions = {{id = "bread", cyclesPerMinute = 1,
    costsPerActiveMinute = 2, inputs = {{type = 1, amount = 10}}, outputs = {{type = 2, amount = 4}}}}}
ServerRulesProductions.applyToPoint(pp, {productionRules = {{item = "data/p/bakery.xml", cyclesFactor = 0.5, outputFactor = 2,
    inputs = {}, outputs = {}, score = 100, order = 0}}})
check("Produktion angepasst", pp.productions[1].cyclesPerMinute == 0.5 and pp.productions[1].outputs[1].amount == 8)
ServerRulesProductions.applyToPoint(pp, nil)
check("Produktion zurueck", pp.productions[1].cyclesPerMinute == 1 and pp.productions[1].outputs[1].amount == 4)

-- point rule: active recipes share the capacity of the building (balance: many parallel recipes)
write(auto, '<productions><point item="data/p/farm.xml" sharedThroughput="true"/></productions>')
write(manual, '')
ServerRules.reloadSettings(false)
local farm = {owningPlaceable = {configFileName = "data/p/farm.xml"}, sharedThroughputCapacity = false, productions = {}}
ServerRulesProductions.applyToPoint(farm, ServerRules.settings)
check("Fabrikregel: Rezepte teilen sich die Leistung", farm.sharedThroughputCapacity == true)
local sent = ServerRulesSettings.deserializeRules(ServerRules.rulesText)
farm.sharedThroughputCapacity = false
ServerRulesProductions.applyToPoint(farm, sent)
check("Fabrikregel kommt beim Mitspieler an", farm.sharedThroughputCapacity == true)
ServerRulesProductions.applyToPoint(farm, nil)
check("Fabrikregel zurueckgenommen: Original", farm.sharedThroughputCapacity == false)

-- texts
g_languageShortName = "de"
check("Umlaute", ServerRulesRoles.text("levelMenu"):find("Gel\195\164nde", 1, true) ~= nil)
g_i18n = {hasText = function(_, k) return k == "sr_saved" end, getText = function() return "aus l10n" end}
check("l10n gewinnt", ServerRulesRoles.text("saved") == "aus l10n" and ServerRulesRoles.text("noRole") == "keine Rolle")
g_i18n = nil
for k in pairs(ServerRulesRoles.TEXTS.de) do
    check("Englisch fehlt: " .. k, ServerRulesRoles.TEXTS.en[k] ~= nil)
end

-- ghost and spectator farms are never listed
check("nur echte Hoefe", ServerRulesRoles.isVisibleFarm(FARMS[1]) and not ServerRulesRoles.isVisibleFarm(FARMS[2])
    and not ServerRulesRoles.isVisibleFarm(FARMS[3]))
g_currentMission.getFarmId = function() return 14 end
local overview = ServerRulesMenu.getOverviewText()
check("Uebersicht ohne Geisterhof", not overview:find("Zuschauer", 1, true) and not overview:find("- :", 1, true))

-- roles: rules, save, load, broken file
write(manual, '<roles><role id="Lohn" name="Lohnbetrieb"><buy default="allow"><rule action="deny" item="data/vehicles/a/plow.xml"/></buy></role></roles>')
ServerRules.reloadSettings(false)
local role = ServerRules.settings.rolesById.lohn
check("Rolle gelesen", role ~= nil)
check("Kaufsperre", ServerRulesRoles.canBuy(role, ITEMS[1]) and not ServerRulesRoles.canBuy(role, ITEMS[2]))
ServerRulesRoles.load()
ServerRulesRoles.setRole(1, "lohn")
ServerRulesRoles.load()
check("Rollen gespeichert und geladen", ServerRulesRoles.assignment[1] == "lohn")
local rolesFile = TMP .. "/savegame1/serverRules-roles.xml"
writeFile(rolesFile, "<serverRulesRoles><farm")
ServerRulesRoles.loaded = false
ServerRulesRoles.load()
g_currentMission.missionInfo.savegameDirectory = TMP .. "/tempsavegame"
ServerRulesRoles.save()
check("defekte Rollen-Datei bleibt erhalten", fileExists(TMP .. "/tempsavegame/serverRules-roles.xml"))
g_currentMission.missionInfo.savegameDirectory = TMP .. "/savegame1"

-- used market: hours fit the lifetime
check("Stunden Traktor", ServerRulesUsedMarket.getMaxHours(ITEMS[1]) == 360)
check("Stunden Geraet", ServerRulesUsedMarket.getMaxHours(ITEMS[2]) < 100)
local offer = {xmlFilename = ITEMS[1].xmlFilename, price = 50000}
ServerRulesUsedMarket.applyCondition(offer, ServerRulesUsedMarket.getConfig(), function() return 1 end)
check("Angebot hoechstens 360 h", offer.operatingTime <= 360 * 3600000)

-- hand carry
check("Palette ist Ware", ServerRulesHandCarry.isGoods({spec_pallet = {}, spec_attachable = {}}))
check("Palettengabel ist keine Ware", not ServerRulesHandCarry.isGoods({spec_attachable = {}, typeName = "X.dynamicMountAttacherForks_pallet"}))
check("Mod-Palettentyp ist Ware", ServerRulesHandCarry.isGoods({typeName = "X.pallet"}))
local v = {spec_pallet = {}}
g_currentMission.vehicleSystem.vehicles = {v}
write(manual, '<handCarry enabled="true" maxMass="3"/>')
ServerRules.reloadSettings(false)
ServerRulesHandCarry.reset()
ServerRulesHandCarry.update(2000)
check("Tragen an", v.supportsPickUp == true)
write(manual, '<handCarry enabled="false"/>')
ServerRules.reloadSettings(false)
ServerRulesHandCarry.update(2000)
check("Tragen aus", v.supportsPickUp == nil)

-- board calls
ServerRules.sendSnapshot({sendEvent = function() end, getIsServer = function() return false end})
check("sendState an Tafel", BOARD.sendState == 1)
LISTENER:deleteMap()
check("delete an Tafel", BOARD.delete == 1)
ServerRulesBoard = nil
ServerRules.board("update", 1)
check("ohne Tafel kein Fehler", true)

-- Hof-Marker: Kaufpreis in der Waehrung und Schreibweise des Spiels (englische Spieler, andere Waehrung)
do
    local alt = { g_currentMission, g_farmlandManager, g_i18n, getWorldTranslation, ServerRulesRoles.text, ServerRulesFarms.farms, localToWorld }
    localToWorld = function() return 0, 0, 0 end
    local house = { rootNode = 1, spec_farmhouse = {}, getName = function() return "House" end }
    local shed = { rootNode = 1, typeName = "shed", getName = function() return "Shed" end }
    getWorldTranslation = function() return 0, 0, 0 end
    g_currentMission = { placeableSystem = { placeables = { house, shed } } }
    g_farmlandManager = { getFarmlandAtWorldPosition = function() return { id = 7, price = 1234000 } end, getFarmlandOwner = function() return 0 end }
    ServerRulesRoles.text = function(_, _, preis) return "Farm " .. tostring(preis) end
    local function preisText()
        ServerRulesFarms.farms = nil
        ServerRulesFarms.init()
        local f = ServerRulesFarms.farms and ServerRulesFarms.farms[1]
        return f ~= nil and f.label or ""
    end
    g_i18n = { formatMoney = function(_, v) return "$" .. v end }
    check("Hof-Marker: Euro hinten, auch mit Spielfunktion", string.find(preisText(), "Farm 1.234.000 \226\130\172", 1, true) ~= nil)
    g_i18n = nil
    check("Hof-Marker: ohne Spielfunktion wie bisher", string.find(preisText(), "Farm 1.234.000 \226\130\172", 1, true) ~= nil)
    g_currentMission, g_farmlandManager, g_i18n, getWorldTranslation, ServerRulesRoles.text, ServerRulesFarms.farms = unpack(alt, 1, 6)
    localToWorld = alt[7]
end
