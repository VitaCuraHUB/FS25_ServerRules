-- engine stubs for hidden items, storage limits and income (0.18.0); loaded before the mod's scripts
math.clamp = math.clamp or function(v, lo, hi) return math.max(lo, math.min(hi, v)) end

---Storage of the game, cut down to what decides about goods (same rules as the original)
Storage = {}
function Storage.create(levels, capacity, capacities, multiple)
    local s = {fillLevels = {}, sorted = {}, capacity = capacity, capacities = capacities or {}, supportsMultipleFillTypes = multiple ~= false}
    for ft, level in pairs(levels) do
        s.fillLevels[ft] = level
        table.insert(s.sorted, ft)
    end
    table.sort(s.sorted)
    return setmetatable(s, {__index = Storage})
end
function Storage:setFillLevel(level, ft)
    self.fillLevels[ft] = math.clamp(level, 0, self.capacities[ft] or self.capacity)
end
function Storage:getFillLevel(ft) return self.fillLevels[ft] or 0 end
function Storage:getFreeCapacity(ft)
    if self.capacities[ft] ~= nil then
        return math.max(self.capacities[ft] - self.fillLevels[ft], 0)
    end
    local used = 0
    for _, level in pairs(self.fillLevels) do used = used + level end
    return math.max(self.capacity - used, 0)
end
local function read(self, levels)
    for _, ft in ipairs(self.sorted) do self:setFillLevel(levels[ft] or 0, ft) end
end
function Storage:readStream(levels) read(self, levels) end
function Storage:readUpdateStream(levels) read(self, levels) end
function Storage:loadFromXMLFile(levels) read(self, levels) return true end

-- purchases: run() on the server sells unless somebody stops it
SOLD = {}
local function buyEvent(name, states)
    local class = {}
    for k, v in pairs(states) do class[k] = v end
    class.newServerToClient = function(state, data, picked) return {class = name, state = state, data = data, picked = picked} end
    class.run = function() table.insert(SOLD, name) end
    return class
end
BuyVehicleEvent = buyEvent("vehicle", {STATE_SUCCESS = 0, STATE_NO_PERMISSION = 3})
BuyPlaceableEvent = buyEvent("placeable", {STATE_SUCCESS = 0, STATE_NO_PERMISSION = 3})
BuyHandToolEvent = buyEvent("handTool", {STATE_SUCCESS = 0, STATE_NO_PERMISSION = 3})
BuyExistingPlaceableEvent = buyEvent("existing", {STATE_SUCCESS = 0, STATE_NO_PERMISSION = 3})
BuyObjectEvent = buyEvent("object", {STATE_SUCCESS = 0, STATE_FAILED_TO_LOAD = 1})
PlaceableVehicleBuyingStationEvent = buyEvent("station", {})

-- build menu: collects its tiles new each time it opens
ConstructionScreen = {}
function ConstructionScreen:rebuildData()
    self.items = {{{}}}
    for _, item in ipairs(ITEMS) do table.insert(self.items[1][1], {storeItem = item}) end
end

-- shop: fills its lists once
ShopController = {}
function ShopController:load()
    if self.isInitialized then return end
    for _, item in ipairs(ITEMS) do
        if item.showInStore then table.insert(self.displayBrands, item.name) end
    end
    self.isInitialized = true
end
function ShopController:getBrandCategories() return self.displayBrands end
function ShopController:getDLCCategoryTypes() return {} end
function ShopController:getItemsByStoreItems(items) return items end
function ShopController:getItemsByCategoryOwnedOrLeased()
    local n = 0
    for _, item in ipairs(ITEMS) do if item.showInStore then n = n + 1 end end
    return n
end

-- machines that come with contracts
MissionStatus = {CREATED = 1, RUNNING = 2}
MissionManager = {startMission = function() end}
function MissionManager:getRandomVehicleGroup(missionType, size)
    local groups = self.missionVehicles[missionType][size]
    local group = groups[#groups]
    return group.vehicles, group.identifier
end
function MissionManager:getVehicleGroupFromIdentifier(missionType, size, identifier)
    for _, group in ipairs(self.missionVehicles[missionType][size]) do
        if group.identifier == identifier then return group.vehicles, 1, nil, group end
    end
end

-- values shown in the shop
SPEC_TYPES = {
    siloVolume = {name = "siloVolume", getValueFunc = function(item) return item.specs.siloVolume end},
    incomePerHour = {name = "incomePerHour", getValueFunc = function(item) return item.specs.incomePerHour[1], item.specs.incomePerHour[2] end},
}
g_storeManager.getSpecTypeByName = function(_, name) return SPEC_TYPES[name] end
g_storeManager.getCategoryTypes = function() return {} end

-- like the game (seen through another mod that wraps it): the button takes the next higher mode, then starts over
ProductionPoint = ProductionPoint or {}
function ProductionPoint:toggleOutputDistributionMode(fillTypeId)
    self:setOutputDistributionMode(fillTypeId, (self:getOutputDistributionMode(fillTypeId) + 1) % 3)
end
