-- storages of bought buildings on the players' games (0.21.1)
local function check(name, cond)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        io.write("FEHLER: " .. name .. "\n")
    end
end
local oldServer, oldClient, oldMission = g_server, g_client, g_currentMission
local function object(owner)
    local o = {ownerFarmId = owner, calls = 0}
    function o:getOwnerFarmId() return self.ownerFarmId end
    function o:setOwnerFarmId(id, noEvent) self.ownerFarmId = id; self.calls = self.calls + 1; self.noEvent = noEvent end
    return o
end
local function building(owner, specs)
    local p = object(owner)
    p.configFileName = "data/p/test.xml"
    for k, v in pairs(specs) do p[k] = v end
    return p
end
local function run(list, dt)
    g_currentMission = {placeableSystem = {placeables = list}}
    ServerRulesOwners.update(dt or 5000)
end
g_server, g_client = nil, {}
ServerRulesOwners.reset()

local a, b = object(15), object(15)
local silo = building(1, {spec_silo = {storages = {a, b}}})
local ext = building(1, {spec_siloExtension = {storage = object(15)}})
local heap = building(1, {spec_manureHeap = {manureHeap = object(0)}})
local perFarm = building(1, {spec_silo = {storagePerFarm = true, storages = {object(1), object(2)}}})
local other = building(2, {spec_silo = {storages = {object(2)}}})
local barn = building(1, {spec_husbandry = {storage = object(15)}})
local broken = building(1, {spec_silo = {storages = {{getOwnerFarmId = function() error("kaputt") end, setOwnerFarmId = function() end}}}})
run({broken, silo, ext, heap, perFarm, other, barn})
check("Silo: alle Lager beim neuen Besitzer", a.ownerFarmId == 1 and b.ownerFarmId == 1)
check("Silo: ohne Netz-Ereignis", a.noEvent == true)
check("Siloerweiterung angeglichen", ext.spec_siloExtension.storage.ownerFarmId == 1)
check("Misthaufen angeglichen", heap.spec_manureHeap.manureHeap.ownerFarmId == 1)
check("Lager je Hof bleibt", perFarm.spec_silo.storages[2].ownerFarmId == 2 and perFarm.spec_silo.storages[1].calls == 0)
check("fremdes Silo bleibt fremd", other.spec_silo.storages[1].ownerFarmId == 2 and other.spec_silo.storages[1].calls == 0)
check("Stall unberuehrt", barn.spec_husbandry.storage.calls == 0)
check("kaputtes Gebaeude haelt die anderen nicht auf", ServerRulesOwners.warned == true and ServerRulesOwners.fixed == 4)
run({silo, ext, heap})
check("zweiter Lauf aendert nichts", a.calls == 1 and ServerRulesOwners.fixed == 4)
silo.ownerFarmId = 15
run({silo}, 10)
check("wartet auf den Takt", a.ownerFarmId == 1)
run({silo}, 5000)
check("Land verkauft: Zugriff faellt weg", a.ownerFarmId == 15)
silo.ownerFarmId = 1
silo.isDeleted = true
run({silo}, 5000)
check("geloeschtes Gebaeude uebersprungen", a.ownerFarmId == 15)
silo.isDeleted = false
g_server = {}
run({silo}, 5000)
check("auf dem Server aus", a.ownerFarmId == 15)
g_server = nil

-- farmhouses that are free for everybody: server -> player
local function house(free, spec)
    local h = building(0, spec or {spec_farmhouse = {isFreeForAll = free}})
    return h
end
local objects, oldUtil = {}, NetworkUtil
NetworkUtil = {getObjectId = function(o) for id, x in pairs(objects) do if x == o then return id end end end, getObject = function(id) return objects[id] end}
local free, sold = house(true), house(false)
objects[70001], objects[70002] = free, sold
g_currentMission = {placeableSystem = {placeables = {free, sold, silo}}}
g_server = {}
local sent = {}
local player = {getIsServer = function() return false end, sendEvent = function(_, e) table.insert(sent, e) end}
local server = {getIsServer = function() return true end}
ServerRulesOwners.sendHouses(player)
check("Server meldet nur das freie Haus", #sent == 1 and #sent[1].ids == 1 and sent[1].ids[1] == 70001)
free.spec_farmhouse.isFreeForAll = false
ServerRulesOwners.sendHouses(player)
check("ohne freies Haus nichts senden", #sent == 1)
-- the player's game: the same objects without the mark
g_server = nil
local stream = {}
sent[1]:writeStream(stream)
local got = ServerRulesFreeHousesEvent.emptyNew()
got:readStream(stream, player)
check("nur vom Server annehmen", #ServerRulesOwners.houses == 0)
stream = {}
sent[1]:writeStream(stream)
ServerRulesFreeHousesEvent.emptyNew():readStream(stream, server)
check("Kennung kommt an", ServerRulesOwners.houses[1] == 70001)
objects[70001] = nil
ServerRulesOwners.update(5000)
check("Haus noch nicht da: spaeter noch einmal", #ServerRulesOwners.houses == 1)
objects[70001] = free
ServerRulesOwners.update(5000)
check("Haus frei fuer alle, das andere nicht", free.spec_farmhouse.isFreeForAll == true and sold.spec_farmhouse.isFreeForAll == false
    and #ServerRulesOwners.houses == 0)
local other2 = house(nil, {spec_silo = {storages = {}}})
objects[70003] = other2
ServerRulesOwners.houses = {70003}
ServerRulesOwners.update(5000)
check("anderes Gebaeude mit dieser Kennung bleibt unberuehrt", other2.spec_farmhouse == nil and #ServerRulesOwners.houses == 0)
ServerRulesOwners.houses = {1}
ServerRulesOwners.reset()
check("Verlassen raeumt auf", #ServerRulesOwners.houses == 0)
NetworkUtil = nil
g_server = {}
check("ohne NetworkUtil kein Fehler", #ServerRulesOwners.getFreeHouses() == 0)
g_server = nil
NetworkUtil = oldUtil

g_currentMission = nil
check("ohne Karte kein Fehler", pcall(ServerRulesOwners.update, 5000))
g_server, g_client, g_currentMission = oldServer, oldClient, oldMission
ServerRulesOwners.reset()
