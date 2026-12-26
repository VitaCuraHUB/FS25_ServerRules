-- FS25_ServerRules - goods that a building makes and uses itself (flour in a kitchen with a hand mill, malt in a brewery).
-- The game turns every good a building can make into pallets, delivered ones too: flour brought to such a kitchen would
-- stand in front of the door again before the first bread is baked. Rule here: such a good leaves the building only while
-- a recipe that makes it is on and no recipe that needs it. Server only; only buildings with extra recipes.

ServerRulesHouseGoods = {}
local H = ServerRulesHouseGoods

---Goods that one recipe of this building makes and another one needs: set {fillTypeId = true}, nil if there are none
function H.find(pp)
    local makes, needs, hasExtra = {}, {}, false
    for _, production in ipairs(pp.productions or {}) do
        hasExtra = hasExtra or ServerRulesRecipes.isExtra(production.id)
        for _, output in ipairs(production.outputs or {}) do
            if output.type ~= nil and not output.sellDirectly then
                makes[output.type] = true
            end
        end
        for _, input in ipairs(production.inputs or {}) do
            if input.type ~= nil then
                needs[input.type] = true
            end
        end
    end
    local goods = nil
    for fillTypeId in pairs(makes) do
        if hasExtra and needs[fillTypeId] then
            goods = goods or {}
            goods[fillTypeId] = true
        end
    end
    return goods
end

---May the building put this good in front of the door right now?
function H.mayLeave(pp, fillTypeId)
    local isMade = false
    for _, production in ipairs(pp.activeProductions or {}) do
        for _, input in ipairs(production.inputs or {}) do
            if input.type == fillTypeId then
                return false
            end
        end
        for _, output in ipairs(production.outputs or {}) do
            isMade = isMade or output.type == fillTypeId
        end
    end
    return isMade
end

---Takes the pallets of held back goods out of the list the game works through, and puts them back
function H.update(pp)
    local pallets = pp.outputFillTypeIdsToPallets
    if not pp.isServer or type(pallets) ~= "table" then
        return
    end
    if pp.srHouseGoods == nil then
        pp.srHouseGoods = {goods = H.find(pp), pallets = {}}
    end
    local house = pp.srHouseGoods
    for fillTypeId in pairs(house.goods or {}) do
        if H.mayLeave(pp, fillTypeId) then
            if pallets[fillTypeId] == nil then
                pallets[fillTypeId] = house.pallets[fillTypeId]
            end
        elseif pallets[fillTypeId] ~= nil then
            house.pallets[fillTypeId] = pallets[fillTypeId]
            pallets[fillTypeId] = nil
        end
    end
end

local function safeUpdate(pp)
    local ok, err = pcall(H.update, pp)
    if not ok and not H.hasFailed then
        H.hasFailed = true
        ServerRules.log("Zwischenware: %s", tostring(err))
    end
end

if ProductionPoint ~= nil and ProductionPoint.load ~= nil and ProductionPoint.setProductionState ~= nil then
    ProductionPoint.load = Utils.overwrittenFunction(ProductionPoint.load, function(self, superFunc, ...)
        local result = superFunc(self, ...)
        if result ~= false then
            safeUpdate(self)
        end
        return result
    end)
    ProductionPoint.setProductionState = Utils.overwrittenFunction(ProductionPoint.setProductionState, function(self, superFunc, ...)
        local result = superFunc(self, ...)
        safeUpdate(self)
        return result
    end)
end
