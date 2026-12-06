-- FS25_ServerRules - used vehicle market: condition matching the price
--
-- The game generates used offers with similar condition (damage/wear around 0.3-0.5) and no link
-- between condition and price. Alex (06.12.2026): more variety - sometimes an almost broken machine
-- very cheap, sometimes a well kept one with a small discount.
--
-- Server only, switch <usedMarket enabled="true"/> in serverRules.xml, default off.
-- Each NEW offer gets damage, wear, age and operating hours from one random "condition":
--   * with the mod FS25_CustomUsedMarket: its discount stays as it is (its offer tracking keys on
--     the price), the condition is derived from that discount - big discount = poor condition
--   * without it: ServerRules rolls the discount itself and sets the price (rounded to 100)
-- Offers that already exist when the savegame loads are never changed. The game saves the
-- values with the offer (sales.xml), so they survive a restart.

ServerRulesUsedMarket = {}
ServerRulesUsedMarket.CHECK_INTERVAL = 1000   -- ms between looks at the offer list
ServerRulesUsedMarket.START_DELAY = 10000   -- ms after the first server update before the first look (savegame offers loaded)
ServerRulesUsedMarket.timer = ServerRulesUsedMarket.START_DELAY
ServerRulesUsedMarket.known = nil              -- offers seen already (weak keys)
ServerRulesUsedMarket.changed = 0

ServerRulesUsedMarket.DEFAULTS = {
    enabled = false,
    minDiscount = 0.05,     -- only used without CustomUsedMarket
    maxDiscount = 0.75,
    damageMin = 0.00, damageMax = 0.80,
    wearMin = 0.00, wearMax = 0.85,
    ageMinMonths = 3, ageMaxMonths = 240,
    hoursMin = 10, hoursMax = 6000,
    spread = 0.15            -- random spread of each value around the condition (0..1)
}

local function clamp(v, a, b)
    if v < a then return a end
    if v > b then return b end
    return v
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

local function round(v, step)
    return math.floor(v / step + 0.5) * step
end

---Settings from serverRules.xml merged with the defaults
function ServerRulesUsedMarket.getConfig()
    local s = ServerRules.settings
    local c = {}
    for k, v in pairs(ServerRulesUsedMarket.DEFAULTS) do
        c[k] = v
    end
    local u = s ~= nil and s.usedMarket or nil
    if u ~= nil then
        for k, v in pairs(u) do
            if v ~= nil then
                c[k] = v
            end
        end
    end
    c.minDiscount = clamp(c.minDiscount, 0, 0.95)
    c.maxDiscount = clamp(c.maxDiscount, c.minDiscount, 0.95)
    c.damageMin = clamp(c.damageMin, 0, 1); c.damageMax = clamp(c.damageMax, c.damageMin, 1)
    c.wearMin = clamp(c.wearMin, 0, 1); c.wearMax = clamp(c.wearMax, c.wearMin, 1)
    c.ageMinMonths = math.max(0, c.ageMinMonths); c.ageMaxMonths = math.max(c.ageMinMonths, c.ageMaxMonths)
    c.hoursMin = math.max(0, c.hoursMin); c.hoursMax = math.max(c.hoursMin, c.hoursMax)
    c.spread = clamp(c.spread, 0, 0.5)
    return c
end

---Reads <usedMarket .../> (called from ServerRulesSettings.load)
function ServerRulesUsedMarket.readSettings(xml, key)
    if not hasXMLProperty(xml, key) then
        return nil
    end
    return {
        enabled = getXMLBool(xml, key .. "#enabled"),
        minDiscount = getXMLFloat(xml, key .. "#minDiscount"),
        maxDiscount = getXMLFloat(xml, key .. "#maxDiscount"),
        damageMin = getXMLFloat(xml, key .. "#damageMin"),
        damageMax = getXMLFloat(xml, key .. "#damageMax"),
        wearMin = getXMLFloat(xml, key .. "#wearMin"),
        wearMax = getXMLFloat(xml, key .. "#wearMax"),
        ageMinMonths = getXMLInt(xml, key .. "#ageMinMonths"),
        ageMaxMonths = getXMLInt(xml, key .. "#ageMaxMonths"),
        hoursMin = getXMLInt(xml, key .. "#hoursMin"),
        hoursMax = getXMLInt(xml, key .. "#hoursMax"),
        spread = getXMLFloat(xml, key .. "#spread")
    }
end

local function getSystem()
    local m = g_currentMission
    return m ~= nil and m.vehicleSaleSystem or nil
end

local function getCustomUsedMarket()
    if CustomUsedMarket ~= nil and type(CustomUsedMarket.settings) == "table"
        and CustomUsedMarket.settings.MinDiscount ~= nil and CustomUsedMarket.settings.MaxDiscount ~= nil then
        return CustomUsedMarket
    end
    return nil
end

---New price of the store item (same reference as CustomUsedMarket: economy buy price)
function ServerRulesUsedMarket.getReferencePrice(item)
    if g_storeManager == nil or item.xmlFilename == nil then
        return nil
    end
    local storeItem = g_storeManager:getItemByXMLFilename(item.xmlFilename)
    if storeItem == nil or storeItem.price == nil or storeItem.price <= 0 then
        return nil
    end
    local price = storeItem.price
    local em = g_currentMission ~= nil and g_currentMission.economyManager or nil
    if em ~= nil and em.getBuyPrice ~= nil then
        local ok, p = pcall(em.getBuyPrice, em, storeItem, item.configurations or {}, nil)
        if ok and type(p) == "number" and p > 0 then
            price = p
        end
    end
    return price
end

---Condition 0 (like new) .. 1 (almost broken) for an offer; sets the price when no other mod does
-- @return number condition, string source
function ServerRulesUsedMarket.rollCondition(item, cfg, random)
    random = random or math.random
    local ref = ServerRulesUsedMarket.getReferencePrice(item)
    local cum = getCustomUsedMarket()
    if cum ~= nil then
        local minD, maxD = cum.settings.MinDiscount, cum.settings.MaxDiscount
        if ref == nil or item.price == nil or maxD - minD < 0.01 then
            return random(), "Zufall"
        end
        local d = 1 - item.price / ref
        return clamp((d - minD) / (maxD - minD), 0, 1), "CustomUsedMarket"
    end
    local t = random()
    if ref ~= nil then
        local d = lerp(cfg.minDiscount, cfg.maxDiscount, t)
        item.price = math.max(100, round(ref * (1 - d), 100))
    end
    return t, "ServerRules"
end

---Gives one new offer its condition
function ServerRulesUsedMarket.applyCondition(item, cfg, random)
    random = random or math.random
    local t, source = ServerRulesUsedMarket.rollCondition(item, cfg, random)
    local function vary()
        return clamp(t + (random() * 2 - 1) * cfg.spread, 0, 1)
    end
    item.damage = round(lerp(cfg.damageMin, cfg.damageMax, vary()), 0.01)
    item.wear = round(lerp(cfg.wearMin, cfg.wearMax, vary()), 0.01)
    item.age = math.floor(lerp(cfg.ageMinMonths, cfg.ageMaxMonths, vary()) + 0.5)
    -- operating time of a sale item is kept in ms (shop shows operatingTime / 3600000 hours)
    local hours = math.floor(lerp(cfg.hoursMin, cfg.hoursMax, vary()) + 0.5)
    item.operatingTime = hours * 60 * 60 * 1000
    ServerRulesUsedMarket.changed = ServerRulesUsedMarket.changed + 1
    ServerRules.log("Gebrauchtmarkt: %s - Zustand %d%% (%s), Preis %s, Schaden %d%%, Verschleiss %d%%, %d Monate, %d h",
        tostring(item.xmlFilename), math.floor((1 - t) * 100 + 0.5), source, tostring(item.price),
        math.floor(item.damage * 100 + 0.5), math.floor(item.wear * 100 + 0.5), item.age, hours)
end

---Server update: give every offer that appeared since the last look its condition
function ServerRulesUsedMarket.update(dt)
    local sys = getSystem()
    if sys == nil or sys.items == nil then
        return
    end
    ServerRulesUsedMarket.timer = ServerRulesUsedMarket.timer - (dt or 0)
    if ServerRulesUsedMarket.timer > 0 then
        return
    end
    ServerRulesUsedMarket.timer = ServerRulesUsedMarket.CHECK_INTERVAL

    local first = ServerRulesUsedMarket.known == nil
    if first then
        ServerRulesUsedMarket.known = setmetatable({}, {__mode = "k"})
    end
    local cfg = ServerRulesUsedMarket.getConfig()
    for _, item in ipairs(sys.items) do
        if not ServerRulesUsedMarket.known[item] then
            ServerRulesUsedMarket.known[item] = true
            -- offers from the savegame (first look) and offers made while the switch was off stay as they are
            if not first and cfg.enabled then
                local ok, err = pcall(ServerRulesUsedMarket.applyCondition, item, cfg)
                if not ok then
                    ServerRules.log("FEHLER Gebrauchtmarkt: %s", tostring(err))
                end
            end
        end
    end
    if first then
        ServerRules.log("Gebrauchtmarkt: %s, %d Angebote vorhanden (bleiben unveraendert)%s",
            cfg.enabled and "Zustand passend zum Preis AN" or "aus", #sys.items,
            getCustomUsedMarket() ~= nil and ", Preise von CustomUsedMarket" or "")
    end
end

function ServerRulesUsedMarket.reset()
    ServerRulesUsedMarket.known = nil
    ServerRulesUsedMarket.timer = ServerRulesUsedMarket.START_DELAY
    ServerRulesUsedMarket.changed = 0
end
