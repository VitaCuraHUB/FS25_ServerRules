-- FS25_ServerRules - storages of bought buildings on the players' games (25.12.2026)
--
-- When a farm buys land with buildings on it while players are connected, the game passes the new owner of a silo on to
-- its storage only on the server (PlaceableSilo, PlaceableSiloExtension and PlaceableManureHeap: setOwnerFarmId has an
-- isServer guard and sends nothing). The players' games keep the old owner of the storage until they join again. A trailer
-- asks the player's game first, so it refused to unload into the farm's own silo ("no access"), while a combine, which is
-- started by the server, could unload there.
--
-- This runs on the players' games only: every 2 s the owner of these storages is compared with the owner of their
-- building and set to the same value. Nothing is sent, nothing changes on the server or in the savegame.
--
-- Same family: "everybody may sleep here" of a farmhouse on the map (isFreeForAll) is only read from the savegame, so only the
-- server knows it (PlaceableFarmhouse has no onReadStream). On the players' games such a house belongs to nobody, and as soon as
-- a player has a farm the sleep key is gone although the bed marker is there. The server tells the players which houses are free.

ServerRulesOwners = {}
ServerRulesOwners.SCAN_INTERVAL = 2000
ServerRulesOwners.MAX_LOG = 20
ServerRulesOwners.timer = 0
ServerRulesOwners.fixed = 0
ServerRulesOwners.logged = 0
ServerRulesOwners.warned = false
ServerRulesOwners.houses = {}           -- player's game: network ids of the farmhouses that are free for everybody

---------------------------------------------------------------------------------------------------
-- ServerRulesFreeHousesEvent  server -> client  network ids of the farmhouses in which everybody may sleep
ServerRulesFreeHousesEvent = {}
local ServerRulesFreeHousesEvent_mt = Class(ServerRulesFreeHousesEvent, Event)
InitEventClass(ServerRulesFreeHousesEvent, "ServerRulesFreeHousesEvent")

function ServerRulesFreeHousesEvent.emptyNew()
    return Event.new(ServerRulesFreeHousesEvent_mt)
end

function ServerRulesFreeHousesEvent.new(ids)
    local self = ServerRulesFreeHousesEvent.emptyNew()
    self.ids = ids
    return self
end

function ServerRulesFreeHousesEvent:writeStream(streamId, connection)
    local n = math.min(#self.ids, 255)
    streamWriteUInt8(streamId, n)
    for i = 1, n do
        streamWriteInt32(streamId, self.ids[i])
    end
end

function ServerRulesFreeHousesEvent:readStream(streamId, connection)
    self.ids = {}
    for _ = 1, streamReadUInt8(streamId) do
        table.insert(self.ids, streamReadInt32(streamId))
    end
    self:run(connection)
end

function ServerRulesFreeHousesEvent:run(connection)
    -- only accept it from the server
    if connection ~= nil and connection:getIsServer() then
        ServerRulesOwners.houses = self.ids
        ServerRulesOwners.timer = 0
    end
end

---Server: network ids of all farmhouses that are free for everybody
function ServerRulesOwners.getFreeHouses()
    local ids = {}
    if g_currentMission == nil or g_currentMission.placeableSystem == nil or NetworkUtil == nil or NetworkUtil.getObjectId == nil then
        return ids
    end
    for _, placeable in pairs(g_currentMission.placeableSystem.placeables or {}) do
        if placeable.spec_farmhouse ~= nil and placeable.spec_farmhouse.isFreeForAll == true then
            local id = NetworkUtil.getObjectId(placeable)
            if type(id) == "number" then
                table.insert(ids, id)
            end
        end
    end
    return ids
end

---Server: tell one player which houses are free (nothing to tell on most maps)
function ServerRulesOwners.sendHouses(connection)
    local ids = ServerRulesOwners.getFreeHouses()
    if #ids > 0 then
        connection:sendEvent(ServerRulesFreeHousesEvent.new(ids))
    end
end

---Player's game: mark the houses. A house that is not there yet is tried again at the next run.
function ServerRulesOwners.freeHouses()
    for i = #ServerRulesOwners.houses, 1, -1 do
        local house = NetworkUtil.getObject(ServerRulesOwners.houses[i])
        if house ~= nil then
            table.remove(ServerRulesOwners.houses, i)
            if house.spec_farmhouse ~= nil and house.spec_farmhouse.isFreeForAll ~= true then
                house.spec_farmhouse.isFreeForAll = true
                ServerRules.log("Schlafen frei fuer alle: %s", tostring(house.configFileName or house.typeName))
            end
        end
    end
end

---Storages of a building whose owner the game only updates on the server
function ServerRulesOwners.getStorages(placeable)
    local list = {}
    local silo = placeable.spec_silo
    if silo ~= nil and not silo.storagePerFarm then
        for _, storage in ipairs(silo.storages or {}) do
            table.insert(list, storage)
        end
    end
    local extension = placeable.spec_siloExtension
    if extension ~= nil and extension.storage ~= nil then
        table.insert(list, extension.storage)
    end
    local heap = placeable.spec_manureHeap
    if heap ~= nil and heap.manureHeap ~= nil then
        table.insert(list, heap.manureHeap)
    end
    return list
end

---Gives the storages of one building the owner of the building. Returns the number of changed storages.
function ServerRulesOwners.fix(placeable)
    if placeable == nil or placeable.isDeleted or placeable.isDeleting or placeable.getOwnerFarmId == nil then
        return 0
    end
    local owner = placeable:getOwnerFarmId()
    if type(owner) ~= "number" then
        return 0
    end
    local count = 0
    for _, storage in ipairs(ServerRulesOwners.getStorages(placeable)) do
        if storage.getOwnerFarmId ~= nil and storage.setOwnerFarmId ~= nil then
            local old = storage:getOwnerFarmId()
            if old ~= owner then
                storage:setOwnerFarmId(owner, true)     -- true: no network event
                count = count + 1
                if ServerRulesOwners.logged < ServerRulesOwners.MAX_LOG then
                    ServerRulesOwners.logged = ServerRulesOwners.logged + 1
                    ServerRules.log("Lager angeglichen: %s, Besitzer Hof %s -> %s",
                        tostring(placeable.configFileName or placeable.typeName), tostring(old), tostring(owner))
                end
            end
        end
    end
    ServerRulesOwners.fixed = ServerRulesOwners.fixed + count
    return count
end

---Player's game only (the server and a listen server have the right owner already)
function ServerRulesOwners.update(dt)
    if g_client == nil or g_server ~= nil or g_currentMission == nil or g_currentMission.placeableSystem == nil then
        return
    end
    ServerRulesOwners.timer = ServerRulesOwners.timer - (dt or 0)
    if ServerRulesOwners.timer > 0 then
        return
    end
    ServerRulesOwners.timer = ServerRulesOwners.SCAN_INTERVAL
    if #ServerRulesOwners.houses > 0 then
        ServerRulesOwners.freeHouses()
    end
    for _, placeable in pairs(g_currentMission.placeableSystem.placeables or {}) do
        if placeable.spec_silo ~= nil or placeable.spec_siloExtension ~= nil or placeable.spec_manureHeap ~= nil then
            local ok, err = pcall(ServerRulesOwners.fix, placeable)
            if not ok and not ServerRulesOwners.warned then
                ServerRulesOwners.warned = true
                ServerRules.log("Warnung: Lager angleichen: %s", tostring(err))
            end
        end
    end
end

function ServerRulesOwners.reset()
    ServerRulesOwners.timer = 0
    ServerRulesOwners.fixed = 0
    ServerRulesOwners.logged = 0
    ServerRulesOwners.warned = false
    ServerRulesOwners.houses = {}
end
