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
g_currentMission = nil
check("ohne Karte kein Fehler", pcall(ServerRulesOwners.update, 5000))
g_server, g_client, g_currentMission = oldServer, oldClient, oldMission
ServerRulesOwners.reset()
