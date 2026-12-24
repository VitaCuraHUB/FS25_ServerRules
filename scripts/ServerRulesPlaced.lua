-- FS25_ServerRules - placed buildings: storage limit and income per hour (0.18.0)
--
-- <silos><silo item="FS25_X/silo.xml" maxCapacity="500000"/></silos>
--     Upper limit of every storage of the building (silo, silo extension, manure heap, production, stable). The number is
--     what one good may take at most; several goods that share the room share the limit too.
-- <incomes><income item="FS25_X/solar.xml" factor="0.5"/></incomes>
--     Factor for the income per hour (fixed income, solar panels, wind turbines).
--
-- Goods are never lost: the limit is set after the fill levels are loaded, and as long as more is
-- stored than allowed, the amount in the storage is the limit. Nothing can be added until it is
-- below the rule again. Players calculate the same way from the levels the server sends; while
-- levels are read (savegame, network) the storage has its original size.
-- Original values are kept per storage, so applying the rules again never stacks.

ServerRulesPlaced = {}
local P = ServerRulesPlaced
P.CHECK_INTERVAL = 2000     -- ms between looks at the buildings (new ones, emptier storages)

function P.resetState()
    P.ready = false         -- fill levels are loaded
    P.timer = 0
    P.storages = setmetatable({}, {__mode = "k"})   -- storage -> original values
    P.incomes = setmetatable({}, {__mode = "k"})    -- specialization table -> original income per hour
    P.keys = setmetatable({}, {__mode = "k"})       -- building -> key
end
P.resetState()

local function better(rule, best)
    if best == nil then
        return true
    end
    if (rule.score or 0) ~= (best.score or 0) then
        return (rule.score or 0) > (best.score or 0)
    end
    return (rule.order or 0) > (best.order or 0)
end

---Best rule per building key
local function index(list)
    local map = {}
    for _, rule in ipairs(list or {}) do
        if rule.item ~= nil and better(rule, map[rule.item]) then
            map[rule.item] = rule
        end
    end
    return map
end

local function getRuleMaps()
    local rules = ServerRules.getActiveRules()
    if rules ~= P.indexedRules or P.siloMap == nil then
        P.indexedRules = rules
        P.siloMap = index(rules ~= nil and rules.siloRules or nil)
        P.incomeMap = index(rules ~= nil and rules.incomeRules or nil)
    end
    return P.siloMap, P.incomeMap
end

function P.getKey(placeable)
    if placeable.configFileName == nil then
        return nil
    end
    local key = P.keys[placeable]
    if key == nil then
        key = ServerRules.getFileKey(placeable.configFileName, placeable.customEnvironment, placeable.baseDirectory)
        P.keys[placeable] = key
    end
    return key
end

---------------------------------------------------------------------------------------------------
-- storages

---All storages of a building that the silo rule is for. A production's storage rule (<productions><storage>) is
-- applied first, the limit comes on top (see ServerRulesProductions.applyToPoint).
function P.getStorages(placeable)
    local list = {}
    local function add(storage)
        if type(storage) == "table" and type(storage.capacity) == "number" then
            table.insert(list, storage)
        end
    end
    if placeable.spec_silo ~= nil then
        for _, storage in ipairs(placeable.spec_silo.storages or {}) do
            add(storage)
        end
    end
    if placeable.spec_siloExtension ~= nil then
        add(placeable.spec_siloExtension.storage)
    end
    if placeable.spec_manureHeap ~= nil then
        add(placeable.spec_manureHeap.manureHeap)
    end
    if placeable.spec_husbandry ~= nil then
        add(placeable.spec_husbandry.storage)
    end
    local production = placeable.spec_productionPoint
    if production ~= nil and production.productionPoint ~= nil then
        add(production.productionPoint.storage)
    end
    return list
end

local function getLevels(storage)
    if type(storage.fillLevels) == "table" then
        return storage.fillLevels
    end
    if storage.fillTypeIndex ~= nil and storage.getFillLevel ~= nil then
        return {[storage.fillTypeIndex] = storage:getFillLevel(storage.fillTypeIndex) or 0}
    end
    return {}
end

local function setCapacity(storage, capacity, capacities)
    local changed = storage.capacity ~= capacity
    storage.capacity = capacity
    if type(storage.capacities) == "table" then
        for ft, value in pairs(capacities) do
            if storage.capacities[ft] ~= value then
                storage.capacities[ft] = value
                changed = true
            end
        end
    end
    return changed
end

---Sets the size of a storage from its original size, the rule and what is in it
local function refresh(storage, e)
    local levels = getLevels(storage)
    local total = 0
    for _, level in pairs(levels) do
        total = total + (level or 0)
    end
    local function limited(original, stored)
        if original <= e.max then
            return original
        end
        return math.min(original, math.max(e.max, stored))
    end
    local capacities = {}
    for ft, original in pairs(e.capacities) do
        capacities[ft] = limited(original, levels[ft] or 0)
    end
    if setCapacity(storage, limited(e.capacity, total), capacities) and storage.updateFillPlanes ~= nil then
        pcall(storage.updateFillPlanes, storage)
    end
end

---Limits one storage (max = nil: original size). @return boolean limited
function P.limitStorage(storage, max)
    local e = P.storages[storage]
    if e == nil then
        if max == nil then
            return false
        end
        e = {capacity = storage.capacity, capacities = {}, depth = 0}
        for ft, value in pairs(type(storage.capacities) == "table" and storage.capacities or {}) do
            e.capacities[ft] = value
        end
        P.storages[storage] = e
    end
    e.max = max
    if e.depth > 0 then
        return max ~= nil -- levels are being read, the size follows afterwards
    end
    if max == nil then
        setCapacity(storage, e.capacity, e.capacities)
        P.storages[storage] = nil
        return false
    end
    refresh(storage, e)
    return true
end

---Production storages: ServerRulesProductions sets their size new; before that the limit is taken off, afterwards put on again
function P.limitProduction(pp, isBefore)
    local storage = pp.storage
    if type(storage) ~= "table" or type(storage.capacity) ~= "number" then
        return
    end
    if isBefore then
        P.limitStorage(storage, nil)
    elseif P.ready and pp.owningPlaceable ~= nil then
        local rule = getRuleMaps()[P.getKey(pp.owningPlaceable) or ""]
        P.limitStorage(storage, rule ~= nil and rule.maxCapacity or nil)
    end
end

---While levels come from the savegame or the server, the storage has its original size: the game cuts what is above it
local function hookReading(class, name)
    if class == nil or class[name] == nil then
        return
    end
    class[name] = Utils.overwrittenFunction(class[name], function(self, superFunc, ...)
        local e = P.storages[self]
        if e == nil then
            return superFunc(self, ...)
        end
        e.depth = e.depth + 1
        setCapacity(self, e.capacity, e.capacities)
        local result = superFunc(self, ...)
        e.depth = e.depth - 1
        if e.depth == 0 then
            P.limitStorage(self, e.max)
        end
        return result
    end)
end

---------------------------------------------------------------------------------------------------
-- income per hour

local INCOME_SPECS = {"spec_incomePerHour", "spec_solarPanels", "spec_windTurbine"}

---Sets the income of a building to original x factor (nil = original). @return boolean changed
function P.scaleIncome(placeable, factor)
    local changed = false
    for _, name in ipairs(INCOME_SPECS) do
        local spec = placeable[name]
        if type(spec) == "table" and type(spec.incomePerHour) == "number" then
            local original = P.incomes[spec]
            if factor ~= nil and factor ~= 1 then
                if original == nil then
                    original = spec.incomePerHour
                    P.incomes[spec] = original
                end
                spec.incomePerHour = original * factor
                changed = changed or original ~= 0
            elseif original ~= nil then
                spec.incomePerHour = original
                P.incomes[spec] = nil
            end
        end
    end
    return changed
end

---------------------------------------------------------------------------------------------------

---Applies the rules to all placed buildings. @return limited storages, buildings with changed income
function P.applyAll()
    if not P.ready then
        return 0, 0
    end
    local silos, incomes = getRuleMaps()
    if next(silos) == nil and next(incomes) == nil and next(P.storages) == nil and next(P.incomes) == nil then
        return 0, 0
    end
    local m = g_currentMission
    local nSilos, nIncomes = 0, 0
    for _, placeable in pairs(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
        local hasStorage = placeable.spec_silo ~= nil or placeable.spec_siloExtension ~= nil or placeable.spec_manureHeap ~= nil or placeable.spec_husbandry ~= nil
            or placeable.spec_productionPoint ~= nil
        local hasIncome = placeable.spec_incomePerHour ~= nil or placeable.spec_solarPanels ~= nil or placeable.spec_windTurbine ~= nil
        if hasStorage or hasIncome then
            local key = P.getKey(placeable)
            if hasStorage then
                local rule = silos[key]
                for _, storage in ipairs(P.getStorages(placeable)) do
                    if P.limitStorage(storage, rule ~= nil and rule.maxCapacity or nil) then
                        nSilos = nSilos + 1
                    end
                end
            end
            if hasIncome then
                local rule = incomes[key]
                if P.scaleIncome(placeable, rule ~= nil and rule.factor or nil) then
                    nIncomes = nIncomes + 1
                end
            end
        end
    end
    return nSilos, nIncomes
end

---The rules are new or the fill levels are loaded now
function P.rulesChanged(isLoaded)
    P.ready = P.ready or isLoaded == true
    if not P.ready then
        return
    end
    P.timer = 0
    P.hookSpecs()
    local ok, nSilos, nIncomes = pcall(P.applyAll)
    if not ok then
        ServerRules.log("Warnung: Lager und Einnahmen: %s", tostring(nSilos))
        return
    end
    local text = nSilos .. "/" .. nIncomes
    if text ~= P.lastText and (P.lastText ~= nil or nSilos + nIncomes > 0) then
        ServerRules.log("Gebaeude: %d Lager begrenzt, %d Gebaeude mit angepasster Einnahme", nSilos, nIncomes)
    end
    P.lastText = text
end

function P.update(dt)
    if not P.ready then
        return
    end
    P.timer = P.timer + (dt or 0)
    if P.timer < P.CHECK_INTERVAL then
        return
    end
    P.timer = 0
    P.applyAll()
end

function P.reset()
    for storage, e in pairs(P.storages) do
        setCapacity(storage, e.capacity, e.capacities)
    end
    for spec, original in pairs(P.incomes) do
        spec.incomePerHour = original
    end
    P.resetState()
    P.indexedRules, P.siloMap, P.incomeMap, P.lastText = nil, nil, nil, nil
end

---------------------------------------------------------------------------------------------------
-- shop: show the values of this server

local function limitVolume(value, storeItem)
    local rule = getRuleMaps()[ServerRules.getItemKey(storeItem)]
    if rule ~= nil and type(value) == "number" and value > rule.maxCapacity then
        return rule.maxCapacity
    end
    return value
end

local function scaleShopIncome(value, storeItem)
    local _, incomes = getRuleMaps()
    local rule = incomes[ServerRules.getItemKey(storeItem)]
    if rule == nil or type(value) ~= "table" then
        return value
    end
    local scaled = {}
    for i, v in pairs(value) do
        scaled[i] = type(v) == "number" and v * rule.factor or v
    end
    return scaled
end

local SPECS = {siloVolume = limitVolume, siloExtensionVolume = limitVolume, manureHeapCapacity = limitVolume, incomePerHour = scaleShopIncome}

---The shop reads the value from the item's data; it is exchanged only while the game makes the text
function P.hookSpecs()
    if g_storeManager == nil or g_storeManager.getSpecTypeByName == nil then
        return
    end
    for name, change in pairs(SPECS) do
        local desc = g_storeManager:getSpecTypeByName(name)
        if desc ~= nil and desc.getValueFunc ~= nil and desc.serverRulesWrapped ~= P then
            desc.serverRulesWrapped = P
            local original = desc.getValueFunc
            desc.getValueFunc = function(storeItem, ...)
                local specs = storeItem ~= nil and storeItem.specs or nil
                local value = specs ~= nil and specs[name] or nil
                local ok, new = pcall(change, value, storeItem)
                if value == nil or not ok or new == value then
                    return original(storeItem, ...)
                end
                specs[name] = new
                local result = {pcall(original, storeItem, ...)}
                specs[name] = value
                if not result[1] then
                    error(result[2], 0)
                end
                return result[2], result[3]
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- control file

---Writes every rule with the buildings it is in effect for. @return number of rules
function P.writeCheck(xml, rootKey)
    local silos, incomes = getRuleMaps()
    local placed = {}
    local m = g_currentMission
    for _, placeable in pairs(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
        local key = P.getKey(placeable)
        if key ~= nil and (silos[key] ~= nil or incomes[key] ~= nil) then
            placed[key] = placed[key] or {}
            table.insert(placed[key], placeable)
        end
    end
    local known = {}
    if g_storeManager ~= nil then
        for _, storeItem in ipairs(g_storeManager:getItems()) do
            known[ServerRules.getItemKey(storeItem)] = true
        end
    end
    local function sorted(map)
        local keys = {}
        for key in pairs(map) do
            table.insert(keys, key)
        end
        table.sort(keys)
        return keys
    end
    local n = 0
    for i, item in ipairs(sorted(silos)) do
        local key = string.format("%s.silos.silo(%d)", rootKey, i - 1)
        setXMLString(xml, key .. "#item", item)
        setXMLFloat(xml, key .. "#maxCapacity", silos[item].maxCapacity)
        setXMLBool(xml, key .. "#inShop", known[item] == true)
        local s = 0
        for _, placeable in ipairs(placed[item] or {}) do
            for _, storage in ipairs(P.getStorages(placeable)) do
                local e = P.storages[storage]
                local sKey = string.format("%s.storage(%d)", key, s)
                local total = 0
                for _, level in pairs(getLevels(storage)) do
                    total = total + (level or 0)
                end
                setXMLFloat(xml, sKey .. "#capacity", storage.capacity)
                setXMLFloat(xml, sKey .. "#originalCapacity", e ~= nil and e.capacity or storage.capacity)
                setXMLFloat(xml, sKey .. "#fillLevel", total)
                s = s + 1
            end
        end
        setXMLInt(xml, key .. "#storages", s)
        n = n + 1
    end
    for i, item in ipairs(sorted(incomes)) do
        local key = string.format("%s.incomes.income(%d)", rootKey, i - 1)
        setXMLString(xml, key .. "#item", item)
        setXMLFloat(xml, key .. "#factor", incomes[item].factor)
        setXMLBool(xml, key .. "#inShop", known[item] == true)
        setXMLInt(xml, key .. "#buildings", #(placed[item] or {}))
        local placeable = (placed[item] or {})[1]
        if placeable ~= nil then
            local now, before = 0, 0
            for _, name in ipairs(INCOME_SPECS) do
                local spec = placeable[name]
                if type(spec) == "table" and type(spec.incomePerHour) == "number" then
                    now = now + spec.incomePerHour
                    before = before + (P.incomes[spec] or spec.incomePerHour)
                end
            end
            setXMLFloat(xml, key .. "#incomePerHour", now)
            setXMLFloat(xml, key .. "#originalIncomePerHour", before)
        end
        n = n + 1
    end
    return n
end

function P.installHooks()
    for _, class in ipairs({Storage or false, ManureHeap or false}) do
        if class then
            for _, name in ipairs({"loadFromXMLFile", "readStream", "readUpdateStream"}) do
                hookReading(class, name)
            end
        end
    end
    if Storage == nil or Storage.readUpdateStream == nil then
        ServerRules.log("Warnung: Storage.readUpdateStream fehlt - bei begrenzten Lagern kann die Anzeige der Mitspieler abweichen")
    end
end
