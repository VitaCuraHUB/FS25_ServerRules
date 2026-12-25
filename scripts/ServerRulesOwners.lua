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

ServerRulesOwners = {}
ServerRulesOwners.SCAN_INTERVAL = 2000
ServerRulesOwners.MAX_LOG = 20
ServerRulesOwners.timer = 0
ServerRulesOwners.fixed = 0
ServerRulesOwners.logged = 0
ServerRulesOwners.warned = false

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
end
