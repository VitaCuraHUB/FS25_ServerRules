-- FS25_ServerRules - buying stations: never cheaper than selling (0.18.1)
--
-- <buying minFactor="1.1">
--     <good fillType="FLOUR" minFactor="1.3"/>      own factor for one good, e.g. for bought processed ingredients (0.24.0)
-- </buying>
--     A litre (or a pallet) of a good costs at a buying station at least minFactor times what the best selling
--     station of this map can pay for it. Without the rule many buying stations of mods are money machines:
--     buy at the basic price, sell at 1.8 times of it next door. With the rule they stay useful (feed, a
--     missing ingredient) and need not leave the shop. Off without the setting.
--
-- Only goods that a selling station on this map takes are touched, so lime, seeds or diesel keep their price
-- unless somebody builds a station that buys them. "Can pay" = the higher one of
--   * the price right now (season, great demand), and
--   * the price in the best month of the year (goods can be stored), for field crops times marketMax: the market report
--     of FS25_Auftragsketten makes a crop up to 15 % dearer in a good year, and its lots pay up to 20 % above the best month.
-- Both with what the unloading point of a shop owned by a farm adds: a farm shop pays 1.2 times its price list (0.24.0).
-- Server and players calculate the same way: selling prices are synchronized by the game.
--
-- Big bags, pallets and bales that the shop sells by the piece follow the same rule (0.18.2). The extra price for more
-- pieces follows the price of the first one; the game has fixed numbers there.

ServerRulesBuying = {}
local B = ServerRulesBuying
B.CACHE_MS = 2000       -- a price is looked up often while filling

B.wares = setmetatable({}, {__mode = "k"})     -- store item -> goods in it and prices, false = no goods

function B.reset()
    B.cache = {}
    B.isRead, B.readAt, B.toRead = nil, nil, nil       -- the shop of the next map is looked at anew
end
B.reset()

---@param fillTypeIndex number|nil a good with its own factor comes first
---@return number factor or nil (rule off)
function B.getFactor(fillTypeIndex)
    local rules = ServerRules.getActiveRules()
    local f = rules ~= nil and tonumber(rules.minBuyFactor) or nil
    if fillTypeIndex ~= nil and rules ~= nil and type(rules.minBuyGoods) == "table" and next(rules.minBuyGoods) ~= nil then
        local t = g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex) or nil
        f = t ~= nil and tonumber(rules.minBuyGoods[string.upper(tostring(t.name))]) or f
    end
    if f == nil or f <= 0 then
        return nil
    end
    return math.min(f, 10)
end

---Highest seasonal factor of a good (1 = without seasons)
function B.getPeak(fillType)
    local peak = 1
    local factors = type(fillType.economy) == "table" and fillType.economy.factors or nil
    if type(factors) == "table" then
        for _, f in pairs(factors) do
            if type(f) == "number" and f > peak then
                peak = f
            end
        end
    end
    return peak
end

---Price scale of one selling station for a good (1 = basic price)
function B.getScale(station, fillTypeIndex)
    local scaled = type(station.originalFillTypePrices) == "table" and station.originalFillTypePrices[fillTypeIndex] or nil
    local plain = type(station.originalFillTypePricesUnscaled) == "table" and station.originalFillTypePricesUnscaled[fillTypeIndex] or nil
    if type(scaled) == "number" and type(plain) == "number" and plain > 0 and scaled > 0 then
        return math.min(scaled / plain, 10)
    end
    return 1
end

---What the unloading points of a shop that belongs to a farm pay on top of its price list: a farm shop pays 1.2 times the
-- list. Stations of the map do not count here, so buying costs the same as before until somebody builds such a shop.
function B.getTriggerScale(station, fillTypeIndex)
    local owner = station.owningPlaceable
    local farmId = owner ~= nil and owner.getOwnerFarmId ~= nil and owner:getOwnerFarmId() or 0
    if g_farmManager == nil or farmId < 1 or g_farmManager:getFarmById(farmId) == nil then
        return 1
    end
    local best = 1
    for _, trigger in pairs(type(station.unloadTriggers) == "table" and station.unloadTriggers or {}) do
        local extra = type(trigger) == "table" and trigger.extraAttributes or nil
        local scale = type(extra) == "table" and tonumber(extra.priceScale) or nil
        if scale ~= nil and scale > best and (type(trigger.fillTypes) ~= "table" or trigger.fillTypes[fillTypeIndex]) then
            best = scale
        end
    end
    return math.min(best, 10)
end

---A good year may lift the price of a field crop above its season (marketMax); 1 for all other goods and without the setting
function B.getMarketMax(fillTypeIndex)
    local rules = ServerRules.getActiveRules()
    local max = rules ~= nil and tonumber(rules.marketMax) or nil
    if max == nil or max <= 1 or g_fruitTypeManager == nil or g_fruitTypeManager.getFruitTypeIndexByFillTypeIndex == nil
        or g_fruitTypeManager:getFruitTypeIndexByFillTypeIndex(fillTypeIndex) == nil then
        return 1
    end
    return math.min(max, 3)
end

---Factor of the server for the selling price of a good (rules, <fillTypes priceFactor>), 1 = as in the game
function B.getSellFactor(fillType)
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    local name = string.upper(tostring(fillType.name))
    for _, r in ipairs(rules ~= nil and rules.fillTypeRules or {}) do
        if string.upper(tostring(r.name)) == name then
            return tonumber(r.priceFactor) or 1
        end
    end
    return 1
end

---What the best selling station can pay per litre; nil if nobody takes the good
function B.getSellPeak(fillTypeIndex)
    local storageSystem = g_currentMission ~= nil and g_currentMission.storageSystem or nil
    local fillType = g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex) or nil
    if storageSystem == nil or fillType == nil or SellingStation == nil then
        return nil
    end
    local now, scale = nil, nil
    for _, station in pairs(storageSystem:getUnloadingStations() or {}) do
        if station.isa ~= nil and station:isa(SellingStation) and not station.hideFromPricesMenu
            and station.getIsFillTypeSupported ~= nil and station:getIsFillTypeSupported(fillTypeIndex) then
            local price = station:getEffectiveFillTypePrice(fillTypeIndex)
            if type(price) == "number" and price > 0 then
                local extra = B.getTriggerScale(station, fillTypeIndex)
                now = math.max(now or 0, price * extra)
                scale = math.max(scale or 0, B.getScale(station, fillTypeIndex) * extra)
            end
        end
    end
    if now == nil then
        return nil
    end
    local difficulty = 1
    if EconomyManager ~= nil and EconomyManager.getPriceMultiplier ~= nil then
        local ok, m = pcall(EconomyManager.getPriceMultiplier, fillTypeIndex)
        if ok and type(m) == "number" and m > 0 then
            difficulty = m
        end
    end
    return math.max(now, (fillType.pricePerLiter or 0) * difficulty * B.getPeak(fillType) * scale * B.getMarketMax(fillTypeIndex)
        * B.getSellFactor(fillType))
end

---Lowest buying price per litre; nil = no limit
function B.getMinPrice(fillTypeIndex)
    local factor = B.getFactor(fillTypeIndex)
    if factor == nil or fillTypeIndex == nil then
        return nil
    end
    local time = g_time or 0
    local e = B.cache[fillTypeIndex]
    if e == nil or time < e.time or time - e.time > B.CACHE_MS then
        local ok, peak = pcall(B.getSellPeak, fillTypeIndex)
        e = {time = time, peak = ok and peak or nil}
        B.cache[fillTypeIndex] = e
        if not ok and not B.warned then
            B.warned = true
            ServerRules.log("Warnung: Einkaufspreise: %s", tostring(peak))
        end
    end
    return e.peak ~= nil and e.peak * factor or nil
end

function B.getEffectiveFillTypePrice(station, superFunc, fillTypeIndex, ...)
    local price = superFunc(station, fillTypeIndex, ...)
    if type(price) ~= "number" then
        return price
    end
    local min = B.getMinPrice(fillTypeIndex)
    return min ~= nil and math.max(price, min) or price
end

---------------------------------------------------------------------------------------------------
-- pallets

---Biggest capacity in a nested table of the shop
function B.findCapacity(data)
    local best = nil
    local function look(v, depth)
        if type(v) == "table" and depth < 5 then
            if type(v.capacity) == "number" and v.capacity < math.huge then
                best = math.max(best or 0, B.toLitres(v))
            end
            for _, w in pairs(v) do
                look(w, depth + 1)
            end
        end
    end
    look(data, 0)
    return best
end

---The shop shows some capacities in another unit (cubic metres, tons of water ...)
function B.toLitres(unit)
    local one = nil
    if type(unit.conversionFunc) == "function" then
        local ok, value = pcall(unit.conversionFunc, 1)
        one = ok and type(value) == "number" and value > 0 and value or nil
    end
    return unit.capacity / (one or 1)
end

---Biggest capacity in the shop data of an item, nil = none
function B.getItemLitres(item)
    if (item.specs == nil or item.specs.capacity == nil) and StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        pcall(StoreItemUtil.loadSpecsFromXML, item)
    end
    return B.findCapacity(item.specs ~= nil and item.specs.capacity or nil)
end

---Litres in a full pallet of this good
function B.getPalletLitres(fillTypeIndex)
    local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    local item = fillType ~= nil and fillType.palletFilename ~= nil and g_storeManager:getItemByXMLFilename(fillType.palletFilename) or nil
    return item ~= nil and B.getItemLitres(item) or nil
end

---Sets the prices of a pallet buying station (list of the window and the amount the server books are the same table)
function B.updatePallets(placeable)
    local spec = placeable.spec_palletBuyingStation
    if spec == nil then
        return
    end
    for _, pallet in ipairs(spec.pallets or {}) do
        if type(pallet.price) == "number" and pallet.fillTypeIndex ~= nil then
            pallet.serverRulesPrice = pallet.serverRulesPrice or pallet.price
            local min = B.getMinPrice(pallet.fillTypeIndex)
            local litres = min ~= nil and B.getPalletLitres(pallet.fillTypeIndex) or nil
            pallet.price = litres ~= nil and math.max(pallet.serverRulesPrice, math.ceil(min * litres)) or pallet.serverRulesPrice
        end
    end
end

---------------------------------------------------------------------------------------------------
-- goods the shop sells by the piece: big bags, pallets, bales

B.AMOUNTS = "multipleItemPurchaseAmount"        -- the game's configuration "how many pieces"

local function getAmounts(item)
    local list = type(item.configurations) == "table" and item.configurations[B.AMOUNTS] or nil
    return type(list) == "table" and list or nil
end

---Goods in one piece: {fillTypes = {index, ...}, litres}, nil = not such an item
local function readWare(item)
    if getAmounts(item) == nil then
        return nil
    end
    local litres = B.getItemLitres(item)
    local names = item.specs ~= nil and type(item.specs.fillTypes) == "table" and item.specs.fillTypes.fillTypeNames or nil
    local fillTypes = {}
    for name in string.gmatch(type(names) == "string" and names or "", "%S+") do
        local index = g_fillTypeManager:getFillTypeIndexByName(string.upper(name))
        if index ~= nil then
            table.insert(fillTypes, index)
        end
    end
    if litres == nil or litres <= 0 or #fillTypes == 0 then
        return nil
    end
    return {fillTypes = fillTypes, litres = litres, base = {}, set = {}}
end

---The price somebody else gave (game or price rule); what this file set itself does not count
local function getBase(ware, key, price)
    if ware.set[key] == nil or price ~= ware.set[key] then
        ware.base[key] = price
    end
    return ware.base[key]
end

---Sets the shop price of one item of goods. @return boolean raised by the rule
function B.updateWare(item)
    local ware = B.wares[item]
    if ware == nil then
        local ok, result = pcall(readWare, item)
        ware = ok and result or false
        if ware and ServerRulesPrices ~= nil then
            ServerRulesPrices.captureOriginal(item)     -- before the first change
        end
        B.wares[item] = ware
    end
    if not ware or type(item.price) ~= "number" then
        return false
    end
    local min = nil
    for _, fillTypeIndex in ipairs(ware.fillTypes) do
        local price = B.getMinPrice(fillTypeIndex)
        if price ~= nil then
            min = math.max(min or 0, math.ceil(price * ware.litres / 10) * 10)
        end
    end
    local base = getBase(ware, 0, item.price)
    local isRaised = min ~= nil and min > base
    item.price = isRaised and min or base
    ware.set[0] = item.price
    for i, amount in ipairs(getAmounts(item)) do
        if type(amount.price) == "number" then
            local extra = getBase(ware, i, amount.price)
            amount.price = (min ~= nil or B.getFactor() ~= nil) and math.max(extra, (i - 1) * item.price) or extra
            ware.set[i] = amount.price
        end
    end
    return isRaised
end

---First look at the items of the shop and at the pallets of the buying stations: reading the file of one costs a
-- millisecond or more, all at once took 100 ms shortly after the start. So only a little per frame.
-- @return true when all were looked at
function B.readWares(budget)
    if B.toRead == nil then
        B.toRead, B.readAt = {}, 1
        for _, item in ipairs(g_storeManager ~= nil and g_storeManager:getItems() or {}) do
            table.insert(B.toRead, item)
        end
        for _, fillType in ipairs(g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypes ~= nil and g_fillTypeManager:getFillTypes() or {}) do
            if fillType.palletFilename ~= nil then
                table.insert(B.toRead, fillType)
            end
        end
    end
    local from = getTimeSec ~= nil and getTimeSec() or nil
    while B.readAt <= #B.toRead do
        local entry, looked = B.toRead[B.readAt], false
        B.readAt = B.readAt + 1
        if entry.palletFilename ~= nil then
            local item = g_storeManager:getItemByXMLFilename(entry.palletFilename)
            if item ~= nil then
                pcall(B.getItemLitres, item)
                looked = true
            end
        elseif B.wares[entry] == nil then
            B.updateWare(entry)
            looked = true
        end
        if looked and from ~= nil and (getTimeSec() - from) * 1000 >= budget then
            return false
        end
    end
    B.toRead = nil
    return true
end

function B.updateWares()
    for _, item in ipairs(g_storeManager ~= nil and g_storeManager:getItems() or {}) do
        if B.wares[item] ~= false then
            B.updateWare(item)
        end
    end
end

---------------------------------------------------------------------------------------------------

function B.install()
    if B.installed or Utils == nil or Utils.overwrittenFunction == nil then
        return
    end
    B.installed = true
    if BuyingStation ~= nil and BuyingStation.getEffectiveFillTypePrice ~= nil then
        BuyingStation.getEffectiveFillTypePrice = Utils.overwrittenFunction(BuyingStation.getEffectiveFillTypePrice, B.getEffectiveFillTypePrice)
    end
end

---Pallet prices change with the month: looked at now and then
B.timer = 0
function B.update(dt)
    if not B.isRead then
        B.isRead = B.readWares(2)
        return
    end
    B.timer = B.timer + (dt or 0)
    if B.timer < 5000 then
        return
    end
    B.timer = 0
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    for _, placeable in ipairs(system ~= nil and system.placeables or {}) do
        B.updatePallets(placeable)
    end
    B.updateWares()
end

B.install()
