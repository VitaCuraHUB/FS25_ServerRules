-- FS25_ServerRules - items that are not for sale on this server (0.18.0)
--
-- <prices><rule item="FS25_X/creativeSilo.xml" hidden="true"/></prices>
--
-- Hidden items disappear from the shop, the search, the build menu, the used market and the
-- vehicle lists of contracts. The server refuses every purchase (buying, leasing, building).
-- What a farm already owns stays usable and can be sold.
--
-- The game fills its shop lists once while loading, but a player gets the rules only after
-- joining. So the lists are built again here (the pages keep the same tables).

ServerRulesHidden = {}
local H = ServerRulesHidden
H.items = {}        -- storeItem -> { shown = value of the game }
H.signature = ""

local function log(...) ServerRules.log(...) end

function H.isHidden(storeItem)
    return storeItem ~= nil and H.items[storeItem] ~= nil
end

function H.isHiddenFile(xmlFilename)
    if xmlFilename == nil or next(H.items) == nil or g_storeManager == nil then
        return false
    end
    return H.isHidden(g_storeManager:getItemByXMLFilename(xmlFilename))
end

local function restore()
    for storeItem, e in pairs(H.items) do
        storeItem.showInStore = e.shown
    end
    H.items = {}
end

---Server and clients: hides exactly the items of the list, everything else is back to the game's value.
-- @param table keys list of item keys (nil = nothing hidden)
-- @return number of hidden items, number of unknown keys
function H.apply(keys)
    restore()
    local wanted, unknown = {}, 0
    for _, key in ipairs(keys or {}) do
        wanted[key] = true
        unknown = unknown + 1
    end
    local found, n = {}, 0
    if unknown > 0 and g_storeManager ~= nil then
        for _, storeItem in ipairs(g_storeManager:getItems()) do
            local key = ServerRules.getItemKey(storeItem)
            if wanted[key] then
                H.items[storeItem] = {shown = storeItem.showInStore}
                storeItem.showInStore = false
                n = n + 1
                if not found[key] then
                    found[key] = true
                    unknown = unknown - 1
                end
            end
        end
    end
    local signature = table.concat(keys or {}, ";")
    if signature ~= H.signature then
        H.signature = signature
        log("Aus dem Shop genommen: %d Artikel (%d unbekannt)", n, unknown)
        H.protect("Shop neu aufbauen", H.refreshShop)
        H.protect("Auftragsfahrzeuge", H.refreshMissions)
        H.protect("Gebrauchtmarkt", H.cleanMarket)
    end
    return n, unknown
end

function H.reset()
    restore()
    H.signature = ""
end

function H.protect(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        log("Warnung: %s: %s", what, tostring(err))
    end
    return ok
end

---------------------------------------------------------------------------------------------------
-- shop menu (players)

local LISTS = {"displayBrands", "displayBrandNames", "displayBrandCategories", "shopCategories", "shopDLCCategories", "displayPacks", "displayDLCs"}

---Builds the brand, category and mod lists of the shop again. false = nothing to do here
function H.refreshShop()
    local sc = g_shopController
    if g_dedicatedServer ~= nil or sc == nil or sc.isInitialized ~= true or sc.load == nil then
        return false -- not built yet: the game reads the new values itself
    end
    local old = {}
    for _, name in ipairs(LISTS) do
        old[name] = sc[name]
        sc[name] = {}
    end
    sc.isInitialized = false
    local ok, err = pcall(sc.load, sc)
    sc.isInitialized = true
    for _, name in ipairs(LISTS) do
        local list = old[name]
        if list ~= nil then
            if ok then
                -- same table, new content: the pages of the shop hold on to the table
                for k in pairs(list) do
                    list[k] = nil
                end
                for k, v in pairs(sc[name]) do
                    list[k] = v
                end
            end
            sc[name] = list
        end
    end
    if not ok then
        error(err, 0)
    end
    local menu = g_shopMenu
    if menu ~= nil then
        local function types(page, list)
            if page == nil or type(page.categoryTypes) ~= "table" or type(page.categories) ~= "table" or list == nil then
                return
            end
            for i = #page.categoryTypes, 1, -1 do
                table.remove(page.categoryTypes, i)
            end
            for _, t in pairs(list) do
                if page.categories[t.name] ~= nil then
                    table.insert(page.categoryTypes, t)
                end
            end
            if menu.isOpen and page.categoryList ~= nil and page.categoryList.reloadData ~= nil then
                pcall(page.categoryList.reloadData, page.categoryList)
            end
        end
        types(menu.pageShopBrands, sc:getBrandCategories())
        types(menu.pageShopVehicles, g_storeManager:getCategoryTypes())
        types(menu.pageShopDLCs, sc:getDLCCategoryTypes())
        types(menu.pageShopDLCVehicles, g_storeManager:getCategoryTypes())
    end
    return true
end

-- the game's own list only looks at showInStore for goods of the shop; what the farm owns must stay in "own vehicles"
local function withOwned(superFunc, self, ...)
    for storeItem, e in pairs(H.items) do
        storeItem.showInStore = e.shown
    end
    local result = {pcall(superFunc, self, ...)}
    for storeItem in pairs(H.items) do
        storeItem.showInStore = false
    end
    if not result[1] then
        error(result[2], 0)
    end
    return result[2]
end

local function installShopHooks()
    local C = ShopController
    if C == nil then
        return
    end
    for _, name in ipairs({"getItemsByCategoryOwnedOrLeased", "getOwnedCategories", "getLeasedCategories"}) do
        if C[name] ~= nil then
            C[name] = Utils.overwrittenFunction(C[name], function(self, superFunc, ...)
                return withOwned(superFunc, self, ...)
            end)
        end
    end
    -- search
    if C.getItemsByStoreItems ~= nil then
        C.getItemsByStoreItems = Utils.overwrittenFunction(C.getItemsByStoreItems, function(self, superFunc, storeItems, ...)
            local list = {}
            for _, storeItem in ipairs(storeItems or {}) do
                if not H.isHidden(storeItem) then
                    table.insert(list, storeItem)
                end
            end
            return superFunc(self, list, ...)
        end)
    end
    -- "fits to": tools for a vehicle; offers of the used market
    for _, name in ipairs({"getItemsFromCombinations", "getSaleItems"}) do
        if C[name] ~= nil then
            C[name] = Utils.overwrittenFunction(C[name], function(self, superFunc, ...)
                local items = superFunc(self, ...)
                for i = #(items or {}), 1, -1 do
                    if H.isHidden(items[i].storeItem) then
                        table.remove(items, i)
                    end
                end
                return items
            end)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- build menu (players): the game collects its tiles again each time the menu opens

---Removes hidden items from the tiles (category -> tab -> list)
function H.filterTiles(tiles)
    local n = 0
    for _, tabs in pairs(type(tiles) == "table" and tiles or {}) do
        for _, list in pairs(type(tabs) == "table" and tabs or {}) do
            if type(list) == "table" then
                for i = #list, 1, -1 do
                    if type(list[i]) == "table" and H.isHidden(list[i].storeItem) then
                        table.remove(list, i)
                        n = n + 1
                    end
                end
            end
        end
    end
    return n
end

local function installBuildHook()
    if ConstructionScreen == nil or ConstructionScreen.rebuildData == nil then
        return
    end
    ConstructionScreen.rebuildData = Utils.appendedFunction(ConstructionScreen.rebuildData, function(self, ...)
        H.protect("Bau-Menue", H.filterTiles, self.items)
    end)
end

---------------------------------------------------------------------------------------------------
-- used market (server)

---Takes hidden items off the used market (also offers from the savegame)
function H.cleanMarket()
    local m = g_currentMission
    local sys = m ~= nil and m.vehicleSaleSystem or nil
    if g_server == nil or sys == nil or sys.items == nil or sys.removeSale == nil or next(H.items) == nil then
        return 0
    end
    local n = 0
    for i = #sys.items, 1, -1 do
        local item = sys.items[i]
        if item ~= nil and H.isHiddenFile(item.xmlFilename) then
            sys:removeSale(item)
            n = n + 1
        end
    end
    if n > 0 then
        log("Gebrauchtmarkt: %d Angebote entfernt, die es auf diesem Server nicht gibt", n)
    end
    return n
end

---------------------------------------------------------------------------------------------------
-- vehicles that come with a contract

local function hasHidden(vehicles)
    for _, v in ipairs(vehicles or {}) do
        if H.isHiddenFile(v.filename) then
            return true
        end
    end
    return false
end

local function without(vehicles)
    local list = {}
    for _, v in ipairs(vehicles) do
        if not H.isHiddenFile(v.filename) then
            table.insert(list, v)
        end
    end
    return list
end

---Groups of a contract type and size that contain nothing hidden (they keep their own number)
local function goodGroups(sized, variant)
    local list = {}
    for _, group in ipairs(sized) do
        if (variant == nil or group.variant == variant) and not hasHidden(group.vehicles) then
            table.insert(list, group)
        end
    end
    return list
end

function H.getRandomVehicleGroup(manager, superFunc, missionType, size, variant, ...)
    local bySize = next(H.items) ~= nil and manager.missionVehicles ~= nil and manager.missionVehicles[missionType] or nil
    local sized = bySize ~= nil and bySize[size] or nil
    if sized == nil then
        return superFunc(manager, missionType, size, variant, ...)
    end
    local good = goodGroups(sized, variant)
    if #good == #sized then
        return superFunc(manager, missionType, size, variant, ...)
    end
    if #good > 0 then
        bySize[size] = good
        local ok, vehicles, identifier = pcall(superFunc, manager, missionType, size, variant, ...)
        bySize[size] = sized
        if not ok then
            error(vehicles, 0)
        end
        return vehicles, identifier
    end
    -- every group has something hidden: the contract comes without these machines
    local vehicles, identifier = superFunc(manager, missionType, size, variant, ...)
    if vehicles ~= nil and hasHidden(vehicles) then
        H.warnedGroups = H.warnedGroups or {}
        local name = tostring(missionType) .. "/" .. tostring(size)
        if not H.warnedGroups[name] then
            H.warnedGroups[name] = true
            log("Hinweis: Alle Leihlisten fuer Auftrag %s enthalten Fahrzeuge, die es nicht zu kaufen gibt - sie fehlen dort", name)
        end
        vehicles = without(vehicles)
    end
    return vehicles, identifier
end

function H.getVehicleGroupFromIdentifier(manager, superFunc, missionType, size, identifier, ...)
    local vehicles, scale, message, group = superFunc(manager, missionType, size, identifier, ...)
    if type(vehicles) == "table" and next(H.items) ~= nil and hasHidden(vehicles) then
        local bySize = manager.missionVehicles ~= nil and manager.missionVehicles[missionType] or nil
        local sized = bySize ~= nil and bySize[size] or {}
        if #goodGroups(sized, type(group) == "table" and group.variant or nil) == 0 then
            vehicles = without(vehicles) -- same list as above, so that server and players agree
        end
    end
    return vehicles, scale, message, group
end

---Offered contracts that were made before the rules changed. Running contracts keep their machines.
function H.refreshMissions()
    if g_missionManager == nil or MissionStatus == nil or MissionStatus.CREATED == nil then
        return
    end
    for _, mission in ipairs(g_missionManager.missions or {}) do
        if mission.status == MissionStatus.CREATED and hasHidden(mission.vehiclesToLoad) then
            if g_server ~= nil and mission.getVehicleGroup ~= nil then
                local vehicles, identifier = mission:getVehicleGroup()
                if vehicles ~= nil then
                    mission.vehiclesToLoad, mission.vehicleGroupIdentifier = vehicles, identifier
                end
            elseif g_server == nil and mission.getVehicleGroupFromIdentifier ~= nil then
                local vehicles = mission:getVehicleGroupFromIdentifier(mission.vehicleGroupIdentifier)
                if vehicles ~= nil then
                    mission.vehiclesToLoad = vehicles
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- purchases that do not go through the three normal events (see ServerRulesRoles for those)

local function deny(connection, storeItem)
    log("Kauf abgelehnt (nicht im Angebot): %s", ServerRules.getItemKey(storeItem))
    if connection ~= nil then
        ServerRulesRoles.notify(connection, "hiddenDenied", tostring(storeItem.name))
    end
end
H.deny = deny

---Wraps the run function of a purchase event. find(event) returns the store item, answer(event) the reply for the player.
local function hookEvent(eventClass, find, answer)
    if eventClass == nil or eventClass.run == nil then
        return
    end
    eventClass.run = Utils.overwrittenFunction(eventClass.run, function(self, superFunc, connection, ...)
        if connection ~= nil and not connection:getIsServer() then
            local ok, storeItem = pcall(find, self)
            if ok and H.isHidden(storeItem) then
                deny(connection, storeItem)
                local okA, event = pcall(answer, self)
                if okA and event ~= nil then
                    pcall(connection.sendEvent, connection, event)
                end
                return
            end
        end
        return superFunc(self, connection, ...)
    end)
end

function H.installHooks()
    installShopHooks()
    installBuildHook()
    if ServerRulesMarks ~= nil then
        H.protect("Bau-Reiter", ServerRulesMarks.installBuildMenu)     -- after our filter: the extra tab
    end
    if MissionManager ~= nil then
        for _, name in ipairs({"getRandomVehicleGroup", "getVehicleGroupFromIdentifier"}) do
            if MissionManager[name] ~= nil then
                MissionManager[name] = Utils.overwrittenFunction(MissionManager[name], H[name])
            end
        end
    end
    hookEvent(BuyObjectEvent, function(e)
        return g_storeManager:getItemByXMLFilename(e.filename)
    end, function()
        return BuyObjectEvent.newServerToClient(BuyObjectEvent.STATE_FAILED_TO_LOAD, 0)
    end)
    hookEvent(PlaceableVehicleBuyingStationEvent, function(e)
        return e.placeable.spec_vehicleBuyingStation.storeItems[e.storeItemIndex].storeItem
    end, function()
        return PlaceableVehicleBuyingStationEvent.newServerToClient(BuyVehicleEvent.STATE_NO_PERMISSION)
    end)
    hookEvent(PalletFillerBuyPalletEvent, function(e)
        return e.object.spec_palletFiller.pallet.storeItem
    end, function() end)
    -- pallets from a buying station (seeds, fertilizer ...): the station reports how many came
    if PlaceablePalletBuyingStation ~= nil and PlaceablePalletBuyingStation.tryToSpawnPallets ~= nil then
        PlaceablePalletBuyingStation.tryToSpawnPallets = Utils.overwrittenFunction(PlaceablePalletBuyingStation.tryToSpawnPallets,
            function(self, superFunc, farmId, fillTypeIndex, quantity, callback, ...)
                local ok, storeItem = pcall(function()
                    return g_storeManager:getItemByXMLFilename(g_fillTypeManager:getFillTypeByIndex(fillTypeIndex).palletFilename)
                end)
                if ok and H.isHidden(storeItem) then
                    deny(nil, storeItem)
                    ServerRulesRoles.notifyFarm(farmId, "hiddenDenied", tostring(storeItem.name))
                    if callback ~= nil then
                        callback(PalletSpawner ~= nil and PalletSpawner.RESULT_ERROR_LOADING_PALLET or 4, 0)
                    end
                    return
                end
                return superFunc(self, farmId, fillTypeIndex, quantity, callback, ...)
            end)
    end
end
