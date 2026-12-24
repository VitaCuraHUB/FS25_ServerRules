-- FS25_ServerRules - buying stations: never cheaper than selling (0.18.1)
--
-- <buying minFactor="1.1"/>
--     A litre (or a pallet) of a good costs at a buying station at least minFactor times what the best selling
--     station of this map can pay for it. Without the rule many buying stations of mods are money machines:
--     buy at the basic price, sell at 1.8 times of it next door. With the rule they stay useful (feed, a
--     missing ingredient) and need not leave the shop. Off without the setting.
--
-- Only goods that a selling station on this map takes are touched, so lime, seeds or diesel keep their price
-- unless somebody builds a station that buys them. "Can pay" = the higher one of
--   * the price right now (season, great demand), and
--   * the price in the best month of the year (goods can be stored).
-- Server and players calculate the same way: selling prices are synchronized by the game.

ServerRulesBuying = {}
local B = ServerRulesBuying
B.CACHE_MS = 2000       -- a price is looked up often while filling

function B.reset()
    B.cache = {}
end
B.reset()

---@return number factor or nil (rule off)
function B.getFactor()
    local rules = ServerRules.getActiveRules()
    local f = rules ~= nil and tonumber(rules.minBuyFactor) or nil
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
                now = math.max(now or 0, price)
                scale = math.max(scale or 0, B.getScale(station, fillTypeIndex))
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
    return math.max(now, (fillType.pricePerLiter or 0) * difficulty * B.getPeak(fillType) * scale)
end

---Lowest buying price per litre; nil = no limit
function B.getMinPrice(fillTypeIndex)
    local factor = B.getFactor()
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

---Litres in a full pallet of this good
function B.getPalletLitres(fillTypeIndex)
    local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    local item = fillType ~= nil and fillType.palletFilename ~= nil and g_storeManager:getItemByXMLFilename(fillType.palletFilename) or nil
    if item == nil then
        return nil
    end
    if (item.specs == nil or item.specs.capacity == nil) and StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        pcall(StoreItemUtil.loadSpecsFromXML, item)
    end
    local best = nil
    local function look(v, depth)
        if type(v) == "table" and depth < 5 then
            if type(v.capacity) == "number" and v.capacity < math.huge then
                best = math.max(best or 0, v.capacity)
            end
            for _, w in pairs(v) do
                look(w, depth + 1)
            end
        end
    end
    look(item.specs ~= nil and item.specs.capacity or nil, 0)
    return best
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
    B.timer = B.timer + (dt or 0)
    if B.timer < 5000 then
        return
    end
    B.timer = 0
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    for _, placeable in ipairs(system ~= nil and system.placeables or {}) do
        B.updatePallets(placeable)
    end
end

B.install()
