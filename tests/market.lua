-- used offers fit their price, buying stations never cheaper than selling (0.18.1); runs after limits.lua
local function check(name, cond, info)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        io.write("FEHLER: " .. name .. (info ~= nil and (" [" .. tostring(info) .. "]") or "") .. "\n")
    end
end
local U = ServerRulesUsedMarket
local TRACTOR, PLOW = ITEMS[1], ITEMS[2]
local seed = 7
local function random() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end

-- the formulas of the game (Vehicle.lua, Wearable.lua)
Wearable = {calculateRepairPrice = function(price, damage) return price * damage ^ 1.5 * 0.09 end,
    calculateRepaintPrice = function(price, wear) return price * math.sqrt(wear / 100) * 2 end}
Vehicle = Vehicle or {}
Vehicle.calculateSellPrice = function(item, age, time, price, repair, repaint)
    local f = item.specs.power == nil and 1.3 or 1
    local hours = 1 - (time / 3600000) ^ f / (item.lifetime or 600)
    local years = age / 12
    local ageFactor = math.min(-0.1 * math.log(years) + 0.75, 0.85)
    return math.max(price * hours * ageFactor - repair - repaint, price * 0.03)
end

local cfg = U.getConfig()
check("Haendleraufschlag 15 %", cfg.margin == 0.15)
for _, item in ipairs({TRACTOR, PLOW}) do
    local lowest, highest, worst, cheapest, dearest = 9, 0, 0, 9, 0
    for _ = 1, 400 do
        local offer = {xmlFilename = item.xmlFilename, price = 1}
        U.applyCondition(offer, cfg, random)
        local ref = U.getReferencePrice(offer)
        local value = Vehicle.calculateSellPrice(item, offer.age, offer.operatingTime, ref, Wearable.calculateRepairPrice(ref, offer.damage), Wearable.calculateRepaintPrice(ref, offer.wear))
        local r = value / offer.price
        lowest, highest = math.min(lowest, r), math.max(highest, r)
        cheapest, dearest = math.min(cheapest, offer.price / ref), math.max(dearest, offer.price / ref)
        if offer.damage < 0 or offer.damage > 1 or offer.wear > 1 or offer.age < cfg.ageMinMonths then worst = worst + 1 end
    end
    local name = item == TRACTOR and "Traktor" or "Geraet"
    check(name .. ": Wert liegt nah am Preis", lowest > 0.75, lowest)
    check(name .. ": kein Gewinn durch Weiterverkauf", highest < 1, highest)
    check(name .. ": Werte im erlaubten Bereich", worst == 0)
    check(name .. ": weiter grosse Preisspanne", cheapest < 0.3 and dearest > 0.7, cheapest .. " bis " .. dearest)
end
local cheap, dear = {xmlFilename = TRACTOR.xmlFilename, price = 1}, {xmlFilename = TRACTOR.xmlFilename, price = 1}
local function fixed(first) local n = 0; return function() n = n + 1; return n == 1 and first or 0.5 end end
U.applyCondition(cheap, cfg, fixed(1)); U.applyCondition(dear, cfg, fixed(0))
check("billig = abgenutzt", cheap.price < dear.price and cheap.age > dear.age and cheap.operatingTime > dear.operatingTime and cheap.wear > dear.wear)
local old = Vehicle.calculateSellPrice
Vehicle.calculateSellPrice = nil
local plain = {xmlFilename = TRACTOR.xmlFilename, price = 1}
U.applyCondition(plain, cfg, fixed(0.5))
check("ohne Formel des Spiels wie bisher", plain.price > 1 and plain.damage ~= nil and plain.operatingTime > 0)
Vehicle.calculateSellPrice = old

-- buying stations
local B = ServerRulesBuying
local dir = ServerRules.getSettingsDirectory()
local function rules(body)
    writeFile(dir .. "serverRules-auto.xml", "<serverRules>" .. body .. "</serverRules>")
    ServerRules.reloadSettings(false)
    B.reset()
end
local WHEAT = {index = 901, name = "WHEAT", pricePerLiter = 0.5, economy = {factors = {1, 1.2, 0.8}}, palletFilename = "data/pallet.xml"}
local LIME = {index = 902, name = "LIME", pricePerLiter = 0.2}
local savedManager = g_fillTypeManager
g_fillTypeManager = {}
local savedStorage, savedItem = g_currentMission.storageSystem, g_storeManager.getItemByXMLFilename
g_fillTypeManager.getFillTypeByIndex = function(_, i) return i == 901 and WHEAT or i == 902 and LIME or nil end
g_storeManager.getItemByXMLFilename = function(m, f) if f == "data/pallet.xml" then return {specs = {capacity = {{{fillTypes = {}, capacity = 1000}}}}} end return savedItem(m, f) end
SellingStation = {}
EconomyManager = EconomyManager or {}
local savedMultiplier = EconomyManager.getPriceMultiplier
EconomyManager.getPriceMultiplier = function() return 1.8 end
local sellPrice = 0.9
local mill = {isa = function(_, c) return c == SellingStation end, getIsFillTypeSupported = function(_, i) return i == 901 end, getEffectiveFillTypePrice = function() return sellPrice end}
local silo = {isa = function() return false end}
g_currentMission.storageSystem = {getUnloadingStations = function() return {[mill] = mill, [silo] = silo} end}
local function price(ft, base) return B.getEffectiveFillTypePrice({}, function(_, i) return base end, ft) end
local function near(a, b) return math.abs(a - b) < 1e-6 end
rules('')
check("ohne Regel bleibt der Preis", price(901, 0.5) == 0.5)
rules('<buying minFactor="1.1"/>')
check("Ware: 1,1-fach des besten Monats", near(price(901, 0.5), 0.5 * 1.8 * 1.2 * 1.1), price(901, 0.5))
check("teurer bleibt teurer", price(901, 9) == 9)
check("was niemand kauft, bleibt", price(902, 0.2) == 0.2)
sellPrice = 2
check("Preis gilt kurz weiter", near(price(901, 0.5), 1.188))
g_time = (g_time or 0) + 5000
check("grosse Nachfrage zaehlt", near(price(901, 0.5), 2.2), price(901, 0.5))
sellPrice = 0.9
mill.originalFillTypePrices, mill.originalFillTypePricesUnscaled = {[901] = 0.6}, {[901] = 0.5}
g_time = g_time + 5000
check("Preisfaktor der Verkaufsstelle zaehlt", near(price(901, 0.5), 0.5 * 1.8 * 1.2 * 1.2 * 1.1), price(901, 0.5))
-- a farm shop pays 1.2 times its price list at the unloading point: buying and selling there must not earn money
mill.originalFillTypePrices, mill.originalFillTypePricesUnscaled = nil, nil
mill.owningPlaceable = {getOwnerFarmId = function() return OWNER end}
OWNER = 0
mill.unloadTriggers = {{extraAttributes = {priceScale = 1.2}, fillTypes = {[901] = true}}, {extraAttributes = {priceScale = 3}, fillTypes = {[902] = true}}, {}}
g_time = g_time + 5000
check("Aufschlag einer Stelle der Karte zaehlt nicht: Einkauf wie bisher", near(price(901, 0.5), 0.5 * 1.8 * 1.2 * 1.1), price(901, 0.5))
OWNER = 1
g_time = g_time + 5000
check("Aufschlag an der Abladestelle zaehlt, der einer anderen Ware nicht", near(price(901, 0.5), 0.5 * 1.8 * 1.2 * 1.2 * 1.1), price(901, 0.5))
sellPrice = 2
g_time = g_time + 5000
check("auch auf den Preis von heute", near(price(901, 0.5), 2 * 1.2 * 1.1), price(901, 0.5))
sellPrice, mill.unloadTriggers, mill.owningPlaceable = 0.9, nil, nil
-- market report of the contract book: field crops may be worth 15 % more in a good year
local savedFruits = g_fruitTypeManager
g_fruitTypeManager = {getFruitTypeIndexByFillTypeIndex = function(_, i) return i == 901 and 1 or nil end}
mill.originalFillTypePrices = nil
rules('<buying minFactor="1.1" marketMax="1.15"/>')
g_time = g_time + 5000
check("Feldfrucht: gutes Marktjahr zaehlt mit", near(price(901, 0.5), 0.5 * 1.8 * 1.2 * 1.15 * 1.1), price(901, 0.5))
check("andere Ware ohne Marktjahr", B.getMarketMax(902) == 1)
check("Spieler bekommen das Marktjahr", ServerRulesSettings.deserializeRules(ServerRulesSettings.serializeRules(ServerRules.settings)).marketMax == 1.15)
rules('<buying minFactor="1.1"/>')
check("ohne marketMax wie bisher", B.getMarketMax(901) == 1)
g_fruitTypeManager = savedFruits
mill.originalFillTypePrices, sellPrice = nil, 2
g_time = g_time + 5000
local text = ServerRulesSettings.serializeRules(ServerRules.settings)
check("Spieler bekommen die Regel", ServerRulesSettings.deserializeRules(text).minBuyFactor == 1.1)
-- own factor for one good (0.24.0): wins over the general one, also without a general rule
g_fillTypeManager.getFillTypeByName = function() return nil end
rules('<buying minFactor="1.1"><good fillType="wheat" minFactor="1.3"/></buying>')
g_time = g_time + 5000
check("Ware mit eigenem Faktor", near(price(901, 0.5), 2 * 1.3), price(901, 0.5))
check("Spieler bekommen den Warenfaktor", ServerRulesSettings.deserializeRules(ServerRulesSettings.serializeRules(ServerRules.settings)).minBuyGoods.WHEAT == 1.3)
rules('<buying><good fillType="WHEAT" minFactor="1.3"/></buying>')
g_time = g_time + 5000
check("Warenfaktor auch ohne allgemeine Regel", near(price(901, 0.5), 2.6) and price(902, 0.2) == 0.2, price(901, 0.5))
local only = ServerRulesSettings.deserializeRules(ServerRulesSettings.serializeRules(ServerRules.settings))
check("nur Warenfaktor uebertragen", only.minBuyFactor == nil and only.minBuyGoods.WHEAT == 1.3)
rules('<buying minFactor="1.1"><good fillType="WHEAT"/></buying>')
g_time = g_time + 5000
check("kaputte Zeile zaehlt nicht", near(price(901, 0.5), 2.2) and ServerRules.settings.minBuyGoods == nil, price(901, 0.5))
rules('<buying minFactor="1.1"/>')
local shop = {spec_palletBuyingStation = {pallets = {{price = 300, fillTypeIndex = 901}, {price = 50, fillTypeIndex = 902}}}}
B.updatePallets(shop)
check("Palette kostet den Inhalt", shop.spec_palletBuyingStation.pallets[1].price == 2200 and shop.spec_palletBuyingStation.pallets[2].price == 50)
rules('')
B.updatePallets(shop)
check("Palette ohne Regel wie vorher", shop.spec_palletBuyingStation.pallets[1].price == 300)
-- goods sold by the piece (0.18.2)
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return name == "WHEAT" and 901 or name == "LIME" and 902 or nil end
local function bag(price, names, capacity, conversion)
    return {price = price, dailyUpkeep = 0, name = "Sack", specs = {capacity = {{fillUnits = {{capacity = capacity, conversionFunc = conversion}}}}, fillTypes = {fillTypeNames = names}},
        configurations = {multipleItemPurchaseAmount = {{price = 0}, {price = price}, {price = 2 * price}}, color = {{price = 5}}}}
end
local bags = {bag(1000, "wheat", 1000), bag(450, "lime", 2000), bag(900, "wheat", 1, function(l) return l / 1000 end), bag(9000, "wheat", 1000), {price = 70, name = "Pflug"}}
local savedItems = g_storeManager.getItems
g_storeManager.getItems = function() return bags end
local function prices(b) local t = {b.price}; for _, a in ipairs(b.configurations.multipleItemPurchaseAmount) do t[#t + 1] = a.price end return table.concat(t, " ") end
rules('')
B.updateWares()
check("Sack ohne Regel wie vorher", prices(bags[1]) == "1000 0 1000 2000", prices(bags[1]))
rules('<buying minFactor="1.1"/>')
B.updateWares()
check("Sack kostet mehr, als der Inhalt bringt, jedes weitere Stueck auch", prices(bags[1]) == "2200 0 2200 4400", prices(bags[1]))
check("was niemand kauft, bleibt", prices(bags[2]) == "450 0 450 900", prices(bags[2]))
check("Kubikmeter werden Liter", bags[3].price == 2200, bags[3].price)
check("teurer Sack bleibt, andere Artikel auch", bags[4].price == 9000 and bags[5].price == 70)
B.updateWares()
check("zweimal aendert nichts", prices(bags[1]) == "2200 0 2200 4400")
bags[1].price = 3000     -- eine Preisregel hebt nur das erste Stueck
B.updateWares()
check("Preisregel gilt fuer jedes Stueck", prices(bags[1]) == "3000 0 3000 6000", prices(bags[1]))
bags[1].price = 1000
rules('')
B.updateWares()
check("Regel aus: Preise wie vorher", prices(bags[1]) == "1000 0 1000 2000" and prices(bags[3]) == "900 0 900 1800", prices(bags[1]) .. " / " .. prices(bags[3]))
-- the first look at the shop is spread over the frames, and ends with the same prices
do
    rules('<buying minFactor="1.1"/>')
    for i = 1, 5 do bags[i].price = ({1000, 450, 900, 9000, 70})[i] end
    B.wares = setmetatable({}, {__mode = "k"})
    B.isRead, B.readAt = nil, nil
    local clock, real = 0, getTimeSec
    getTimeSec = function() clock = clock + 0.0015; return clock end         -- every item costs 1.5 ms
    B.update(16)
    check("nicht alles in einem Bild", B.isRead == false and B.readAt <= 3, B.readAt)
    for _ = 1, 12 do B.update(16) end
    check("nach ein paar Bildern alles", B.isRead == true and bags[1].price == 2200 and bags[3].price == 2200 and bags[4].price == 9000)
    getTimeSec = real
    B.reset()
    check("neue Karte: von vorn", B.isRead == nil and B.readAt == nil)
    rules('')
    B.updateWares()
end
g_storeManager.getItems = savedItems
g_fillTypeManager, g_currentMission.storageSystem, g_storeManager.getItemByXMLFilename = savedManager, savedStorage, savedItem
EconomyManager.getPriceMultiplier = savedMultiplier
SellingStation = nil
