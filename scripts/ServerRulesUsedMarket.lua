-- FS25_ServerRules - used vehicle market: condition matching the price
--
-- The game generates used offers with similar condition (damage/wear around 0.3-0.5) and no link
-- between condition and price. Alex (06.12.2026): more variety - sometimes an almost broken machine
-- very cheap, sometimes a well kept one with a small discount.
--
-- Server only, switch <usedMarket enabled="true"/> in serverRules.xml, default off.
-- Each NEW offer gets damage, wear, age and operating hours that fit its price (what the game would pay for
-- the machine + the dealer's margin, 0.18.1):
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
    maxDiscount = 0.80,
    damageMin = 0.00, damageMax = 0.80,
    wearMin = 0.00, wearMax = 0.85,
    ageMinMonths = 3, ageMaxMonths = 240,
    hoursMin = 10, hoursMax = 6000,
    margin = 0.15,           -- the dealer's margin: price = what the machine is worth on resale * 1.15
    spread = 0.15,           -- random spread of each value around the condition (0..1)
    monthlyOffers = 10,      -- offers after each month change (0 = no monthly change)
    minValue = 4000,         -- smallest new price of an offered item
    exclude = ""             -- words in the xml file name that are never offered, e.g. "lizard kinze"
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
    c.margin = clamp(c.margin, 0, 1)
    c.monthlyOffers = math.floor(clamp(c.monthlyOffers, 0, 50))
    c.minValue = math.max(0, c.minValue)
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
        spread = getXMLFloat(xml, key .. "#spread"),
        margin = getXMLFloat(xml, key .. "#margin"),
        monthlyOffers = getXMLInt(xml, key .. "#monthlyOffers"),
        minValue = getXMLInt(xml, key .. "#minValue"),
        exclude = getXMLString(xml, key .. "#exclude")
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

---Most operating hours that keep a sensible resale value: the game computes
-- value ~ 1 - hours^f / lifetime (f = 1 motorised, 1.3 others), so at most about 60 % of it is used up
function ServerRulesUsedMarket.getMaxHours(item)
    local storeItem = nil
    if g_storeManager ~= nil and item.xmlFilename ~= nil then
        storeItem = g_storeManager:getItemByXMLFilename(item.xmlFilename)
    end
    if storeItem == nil then
        return nil
    end
    if StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        pcall(StoreItemUtil.loadSpecsFromXML, storeItem)
    end
    local factor = (storeItem.specs ~= nil and storeItem.specs.power ~= nil) and 1 or 1.3
    local lifetime = tonumber(storeItem.lifetime) or 600
    return math.floor((0.6 * lifetime) ^ (1 / factor))
end

---What the game would pay for a machine in this state, as part of its new price (0.03 .. 1); nil if it cannot say
function ServerRulesUsedMarket.getResaleShare(storeItem, state)
    if Vehicle == nil or Vehicle.calculateSellPrice == nil then
        return nil
    end
    local ok, value = pcall(function()
        local ref = 100000
        local repair, repaint = 0, 0
        if Wearable ~= nil and Wearable.calculateRepairPrice ~= nil then
            repair = Wearable.calculateRepairPrice(ref, state.damage) or 0
        end
        if Wearable ~= nil and Wearable.calculateRepaintPrice ~= nil then
            repaint = Wearable.calculateRepaintPrice(ref, state.wear) or 0
        end
        return Vehicle.calculateSellPrice(storeItem, state.age, state.operatingTime, ref, repair, repaint) / ref
    end)
    if ok and type(value) == "number" and value == value and value >= 0 and value < math.huge then
        return value
    end
    return nil
end

---Gives one new offer its condition. The price decides (0.18.1): the machine gets the state in which the game would
-- pay its price less the dealer's margin. So a cheap machine is worn, and nobody loses half the money by buying.
function ServerRulesUsedMarket.applyCondition(item, cfg, random)
    random = random or math.random
    local t, source = ServerRulesUsedMarket.rollCondition(item, cfg, random)
    local function vary()
        return (random() * 2 - 1) * cfg.spread
    end
    local dDamage, dWear, dAge, dHours = vary(), vary(), vary(), vary()
    -- operating time of a sale item is kept in ms (shop shows operatingTime / 3600000 hours)
    local hoursMax = math.min(cfg.hoursMax, ServerRulesUsedMarket.getMaxHours(item) or cfg.hoursMax)
    local hoursMin = math.min(cfg.hoursMin, hoursMax)
    local function state(c)
        return {
            damage = round(lerp(cfg.damageMin, cfg.damageMax, clamp(c + dDamage, 0, 1)), 0.01),
            wear = round(lerp(cfg.wearMin, cfg.wearMax, clamp(c + dWear, 0, 1)), 0.01),
            age = math.floor(lerp(cfg.ageMinMonths, cfg.ageMaxMonths, clamp(c + dAge, 0, 1)) + 0.5),
            operatingTime = math.floor(lerp(hoursMin, hoursMax, clamp(c + dHours, 0, 1)) + 0.5) * 60 * 60 * 1000
        }
    end
    local ref = ServerRulesUsedMarket.getReferencePrice(item)
    local storeItem = g_storeManager ~= nil and item.xmlFilename ~= nil and g_storeManager:getItemByXMLFilename(item.xmlFilename) or nil
    local new = state(t)
    local share = storeItem ~= nil and ref ~= nil and item.price ~= nil and ServerRulesUsedMarket.getResaleShare(storeItem, new) or nil
    if share ~= nil then
        local wanted = item.price / ref / (1 + cfg.margin)
        local low, high = 0, 1
        if (ServerRulesUsedMarket.getResaleShare(storeItem, state(0)) or 0) <= wanted then
            high = 0
        end
        for _ = 1, 12 do
            local mid = (low + high) / 2
            if (ServerRulesUsedMarket.getResaleShare(storeItem, state(mid)) or 0) > wanted then
                low = mid
            else
                high = mid
            end
        end
        t = low
        new = state(t)
        share = ServerRulesUsedMarket.getResaleShare(storeItem, new) or share
        if source ~= "CustomUsedMarket" then
            -- as good as it gets and still not worth the price: the price goes down
            item.price = math.max(100, math.min(item.price, round(ref * share * (1 + cfg.margin), 100)))
        end
    end
    item.damage, item.wear, item.age, item.operatingTime = new.damage, new.wear, new.age, new.operatingTime
    ServerRulesUsedMarket.changed = ServerRulesUsedMarket.changed + 1
    ServerRules.log("Gebrauchtmarkt: %s - Zustand %d%% (%s), Preis %s, Wert %s, Schaden %d%%, Verschleiss %d%%, %d Monate, %d h",
        tostring(item.xmlFilename), math.floor((1 - t) * 100 + 0.5), source, tostring(item.price),
        share ~= nil and tostring(math.floor(ref * share + 0.5)) or "?",
        math.floor(item.damage * 100 + 0.5), math.floor(item.wear * 100 + 0.5), item.age, math.floor(item.operatingTime / 3600000 + 0.5))
end

-- ---------------------------------------------------------------------------------------------
-- Monthly change (Alex 06.12.2026): at every month change all generated offers go and
-- `monthlyOffers` new ones (default 10) come, from the whole store incl. mod vehicles. The game's
-- own generator makes them (so ids, configurations and the network work as usual); ServerRules
-- only switches it on for that moment, drops offers that are not buyable here and gives the rest
-- the condition above. Between month changes the game makes no further offers.
-- Offers from players (isGenerated == false) are never touched.
-- Not together with FS25_CustomUsedMarket (it steers the same thing) - then this part stays off.
-- ---------------------------------------------------------------------------------------------

ServerRulesUsedMarket.pendingChange = nil      -- "Monatswechsel" / "Start" when work is waiting
ServerRulesUsedMarket.subscribed = false
ServerRulesUsedMarket.nativeChance = nil       -- game value, restored when the feature is off
ServerRulesUsedMarket.cumWarned = false

local function isPlayerOffer(item)
    return item.isGenerated == false
end

local function countGenerated(sys)
    local n = 0
    for _, item in ipairs(sys.items) do
        if not isPlayerOffer(item) then
            n = n + 1
        end
    end
    return n
end

local function removeOffer(sys, item)
    if sys.removeSale ~= nil then
        sys:removeSale(item)
    else
        for i = #sys.items, 1, -1 do
            if sys.items[i] == item then
                table.remove(sys.items, i)
                break
            end
        end
    end
end

---Monthly change active? (switch on, offers > 0, no CustomUsedMarket)
function ServerRulesUsedMarket.isMonthlyActive(cfg)
    cfg = cfg or ServerRulesUsedMarket.getConfig()
    if not cfg.enabled or cfg.monthlyOffers <= 0 or g_server == nil then
        return false
    end
    if getCustomUsedMarket() ~= nil then
        if not ServerRulesUsedMarket.cumWarned then
            ServerRulesUsedMarket.cumWarned = true
            ServerRules.log("Gebrauchtmarkt: Monatswechsel AUS, weil FS25_CustomUsedMarket geladen ist (beide steuern dasselbe)")
        end
        return false
    end
    return true
end

-- shop categories and folder names of goods (pallets, big bags, bales, objects) - only vehicles and tools are offered
ServerRulesUsedMarket.GOODS_WORDS = {"pallet", "bigbag", "bale", "consumable"}
ServerRulesUsedMarket.GOODS_FOLDERS = {"/pallets/", "/bigbags/", "/bigbag/", "/bales/", "/objects/", "/consumables/"}

---Is this store item goods (pallet, big bag, ...) rather than a vehicle or tool?
function ServerRulesUsedMarket.isGoods(storeItem, xmlFilename)
    local cats = {}
    if storeItem.categoryNames ~= nil then
        for _, c in pairs(storeItem.categoryNames) do
            table.insert(cats, string.lower(tostring(c)))
        end
    end
    if storeItem.categoryName ~= nil then
        table.insert(cats, string.lower(tostring(storeItem.categoryName)))
    end
    for _, c in ipairs(cats) do
        for _, w in ipairs(ServerRulesUsedMarket.GOODS_WORDS) do
            if string.find(c, w, 1, true) ~= nil then
                return true
            end
        end
    end
    if storeItem.isPallet == true or storeItem.isBigBag == true then
        return true
    end
    local name = string.lower(tostring(xmlFilename or storeItem.xmlFilename or ""))
    for _, f in ipairs(ServerRulesUsedMarket.GOODS_FOLDERS) do
        if string.find(name, f, 1, true) ~= nil then
            return true
        end
    end
    return false
end

---May this offer stay on the market? (in the store, not goods, not excluded, buyable for a role, worth enough)
function ServerRulesUsedMarket.isAllowed(item, cfg)
    if g_storeManager == nil or item.xmlFilename == nil then
        return false, "unbekannt"
    end
    local storeItem = g_storeManager:getItemByXMLFilename(item.xmlFilename)
    if storeItem == nil then
        return false, "nicht im Shop"
    end
    if storeItem.showInStore == false then
        return false, "im Shop versteckt"
    end
    if ServerRulesUsedMarket.isGoods(storeItem, item.xmlFilename) then
        return false, "Palette/Ware"
    end
    local ref =ServerRulesUsedMarket.getReferencePrice(item) or storeItem.price or 0
    if ref < cfg.minValue then
        return false, "zu billig"
    end
    if cfg.exclude ~= nil and cfg.exclude ~= "" then
        local name = string.lower(item.xmlFilename)
        for word in string.gmatch(string.lower(cfg.exclude), "%S+") do
            if string.find(name, word, 1, true) ~= nil then
                return false, "ausgeschlossen (" .. word .. ")"
            end
        end
    end
    local roles = ServerRules.settings ~= nil and ServerRules.settings.roles or nil
    if roles ~= nil and #roles > 0 and ServerRulesRoles ~= nil and ServerRulesRoles.canBuy ~= nil then
        for _, role in ipairs(roles) do
            local ok, can = pcall(ServerRulesRoles.canBuy, role, storeItem)
            if not ok or can then
                return true
            end
        end
        return false, "fuer keine Rolle kaufbar"
    end
    return true
end

---Hours an offer must last: one month plus two days reserve (it is removed at the month change)
local function getLifetimeHours()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    local days = env ~= nil and tonumber(env.plannedDaysPerPeriod) or 1
    return math.max(1, days) * 24 + 48
end

---Lets the game generate offers until `target` generated offers exist. Returns count, rejected.
function ServerRulesUsedMarket.generate(sys, target, cfg)
    local hourly = sys.onHourChanged or sys.hourChanged
    if hourly == nil or VehicleSaleSystem == nil then
        ServerRules.log("Gebrauchtmarkt: FEHLER - Erzeugung des Spiels nicht gefunden")
        return countGenerated(sys), 0
    end
    local oldMax = VehicleSaleSystem.MAX_GENERATED_ITEMS
    local rejected, tries = 0, 0
    local reasons = {}
    local lifetime = getLifetimeHours()
    VehicleSaleSystem.GENERATED_HOURLY_CHANCE = 100
    ServerRulesUsedMarket.generating = true
    ServerRulesUsedMarket.lifetime = lifetime
    ServerRulesUsedMarket.hookReasons = reasons
    local hookStart = ServerRulesUsedMarket.rejectedInHook
    while countGenerated(sys) < target and tries < target * 8 do
        tries = tries + 1
        local before = {}
        for _, item in ipairs(sys.items) do
            before[item] = true
        end
        VehicleSaleSystem.MAX_GENERATED_ITEMS = countGenerated(sys) + 2
        hourly(sys)
        local fresh = {}
        for _, item in ipairs(sys.items) do
            if not before[item] then
                table.insert(fresh, item)
            end
        end
        for _, item in ipairs(fresh) do
            local ok, why = ServerRulesUsedMarket.isAllowed(item, cfg)
            if ok then
                item.timeLeft = lifetime
            else
                rejected = rejected + 1
                reasons[why or "?"] = (reasons[why or "?"] or 0) + 1
                removeOffer(sys, item)
            end
        end
        -- other offers aged one hour during this call: keep them alive
        for _, item in ipairs(sys.items) do
            if not isPlayerOffer(item) and before[item] and type(item.timeLeft) == "number" and item.timeLeft < lifetime then
                item.timeLeft = lifetime
            end
        end
    end
    -- never more than asked for (newest first out)
    while countGenerated(sys) > target do
        for i = #sys.items, 1, -1 do
            if not isPlayerOffer(sys.items[i]) then
                removeOffer(sys, sys.items[i])
                break
            end
        end
    end
    VehicleSaleSystem.GENERATED_HOURLY_CHANCE = 0
    VehicleSaleSystem.MAX_GENERATED_ITEMS = oldMax
    ServerRulesUsedMarket.generating = false
    ServerRulesUsedMarket.hookReasons = nil
    rejected = rejected + (ServerRulesUsedMarket.rejectedInHook - hookStart)
    local why = {}
    for k, v in pairs(reasons) do
        table.insert(why, k .. " " .. v)
    end
    if #why > 0 then
        ServerRules.log("Gebrauchtmarkt: %d Angebote verworfen (%s)", rejected, table.concat(why, ", "))
    end
    return countGenerated(sys), rejected
end

---Month change: all generated offers out, new ones in
function ServerRulesUsedMarket.runChange(sys, cfg, reason)
    local removed = 0
    if reason == "Monatswechsel" then
        for i = #sys.items, 1, -1 do
            local item = sys.items[i]
            if not isPlayerOffer(item) then
                removeOffer(sys, item)
                removed = removed + 1
            end
        end
    end
    local count, rejected = ServerRulesUsedMarket.generate(sys, cfg.monthlyOffers, cfg)
    ServerRules.log("Gebrauchtmarkt %s: %d alte Angebote entfernt, jetzt %d Angebote (Ziel %d, %d verworfen)",
        reason, removed, count, cfg.monthlyOffers, rejected)
end

function ServerRulesUsedMarket.onPeriodChanged()
    if g_server ~= nil then
        ServerRulesUsedMarket.pendingChange = "Monatswechsel"
    end
end

function ServerRulesUsedMarket.subscribe()
    if ServerRulesUsedMarket.subscribed or g_server == nil or g_messageCenter == nil or MessageType == nil or MessageType.PERIOD_CHANGED == nil then
        return
    end
    -- only mark it here; the work runs in the next update, outside the game's own period handling
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, ServerRulesUsedMarket.onPeriodChanged, ServerRulesUsedMarket)
    ServerRulesUsedMarket.subscribed = true
end

---Server update: monthly change when due, then give every new offer its condition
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
    local cfg = ServerRulesUsedMarket.getConfig()
    local monthly = not first and ServerRulesUsedMarket.isMonthlyActive(cfg)

    -- the game makes no offers of its own while the monthly change is on
    if monthly then
        if ServerRulesUsedMarket.nativeChance == nil and VehicleSaleSystem ~= nil then
            ServerRulesUsedMarket.nativeChance = VehicleSaleSystem.GENERATED_HOURLY_CHANCE
        end
        if VehicleSaleSystem ~= nil then
            VehicleSaleSystem.GENERATED_HOURLY_CHANCE = 0
        end
        if ServerRulesUsedMarket.pendingChange ~= nil then
            local reason = ServerRulesUsedMarket.pendingChange
            ServerRulesUsedMarket.pendingChange = nil
            local ok, err = pcall(ServerRulesUsedMarket.runChange, sys, cfg, reason)
            ServerRulesUsedMarket.generating = false
            if not ok then
                if VehicleSaleSystem ~= nil then
                    VehicleSaleSystem.GENERATED_HOURLY_CHANCE = 0
                end
                ServerRules.log("FEHLER Gebrauchtmarkt %s: %s", reason, tostring(err))
            end
        end
    else
        ServerRulesUsedMarket.pendingChange = nil
        if ServerRulesUsedMarket.nativeChance ~= nil and VehicleSaleSystem ~= nil then
            VehicleSaleSystem.GENERATED_HOURLY_CHANCE = ServerRulesUsedMarket.nativeChance
            ServerRulesUsedMarket.nativeChance = nil
        end
    end

    if first then
        ServerRulesUsedMarket.known = setmetatable({}, {__mode = "k"})
        ServerRulesUsedMarket.subscribe()
    end
    ServerRulesHidden.cleanMarket()
    for _, item in ipairs(sys.items) do
        if not ServerRulesUsedMarket.known[item] then
            ServerRulesUsedMarket.known[item] = true
            -- offers from the savegame (first look), from players and those made while the switch was off stay as they are
            if not first and cfg.enabled and not isPlayerOffer(item) then
                local ok, err = pcall(ServerRulesUsedMarket.applyCondition, item, cfg)
                if not ok then
                    ServerRules.log("FEHLER Gebrauchtmarkt: %s", tostring(err))
                end
            end
        end
    end
    if first then
        local active = ServerRulesUsedMarket.isMonthlyActive(cfg)
        ServerRules.log("Gebrauchtmarkt: %s, Monatswechsel %s, %d Angebote vorhanden (bleiben unveraendert)%s",
            cfg.enabled and "Zustand passend zum Preis AN" or "aus",
            active and ("AN (" .. cfg.monthlyOffers .. " Angebote)") or "aus", #sys.items,
            getCustomUsedMarket() ~= nil and ", Preise von CustomUsedMarket" or "")
        -- start: fill up once when the market is almost empty (e.g. right after switching it on)
        if active and countGenerated(sys) < cfg.monthlyOffers / 2 then
            ServerRulesUsedMarket.pendingChange = "Start"
        end
    end
end

function ServerRulesUsedMarket.reset()
    if ServerRulesUsedMarket.subscribed and g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(ServerRulesUsedMarket)
    end
    ServerRulesUsedMarket.subscribed = false
    ServerRulesUsedMarket.pendingChange = nil
    ServerRulesUsedMarket.nativeChance = nil
    ServerRulesUsedMarket.cumWarned = false
    ServerRulesUsedMarket.known = nil
    ServerRulesUsedMarket.timer = ServerRulesUsedMarket.START_DELAY
    ServerRulesUsedMarket.changed = 0
end

-- ---------------------------------------------------------------------------------------------
-- The game sends every field of a new offer to the players inside addSale (VehicleSaleAddEvent).
-- So condition and price must be set BEFORE that, otherwise players already online see the game's
-- own values until they join again (0.8.0: condition was set one update later). Offers that may
-- not be on the market are not added at all while ServerRules generates (no needless events).
-- With FS25_CustomUsedMarket the price comes after addSale, so the condition stays in update().
-- ---------------------------------------------------------------------------------------------
ServerRulesUsedMarket.generating = false
ServerRulesUsedMarket.rejectedInHook = 0

function ServerRulesUsedMarket.addSale(sys, superFunc, item, ...)
    -- not for sale on this server: neither from the game nor from a player (he has his money already)
    if g_server ~= nil and type(item) == "table" and not ServerRulesUsedMarket.generating and ServerRulesHidden.isHiddenFile(item.xmlFilename) then
        return nil
    end
    if g_server ~= nil and type(item) == "table" and not isPlayerOffer(item) and ServerRulesUsedMarket.known ~= nil then
        local ok, err = pcall(function()
            local cfg = ServerRulesUsedMarket.getConfig()
            if ServerRulesUsedMarket.generating then
                local allowed, why = ServerRulesUsedMarket.isAllowed(item, cfg)
                if not allowed then
                    ServerRulesUsedMarket.rejectedInHook = ServerRulesUsedMarket.rejectedInHook + 1
                    local r = ServerRulesUsedMarket.hookReasons
                    if r ~= nil then
                        r[why or "?"] = (r[why or "?"] or 0) + 1
                    end
                    item.srRejected = true
                    return
                end
                item.timeLeft = ServerRulesUsedMarket.lifetime or item.timeLeft
            end
            if cfg.enabled and getCustomUsedMarket() == nil then
                ServerRulesUsedMarket.applyCondition(item, cfg)
                ServerRulesUsedMarket.known[item] = true
            end
        end)
        if not ok then
            ServerRules.log("FEHLER Gebrauchtmarkt (addSale): %s", tostring(err))
        elseif item.srRejected then
            item.srRejected = nil
            return nil
        end
    end
    return superFunc(sys, item, ...)
end

if VehicleSaleSystem ~= nil and VehicleSaleSystem.addSale ~= nil and Utils ~= nil and Utils.overwrittenFunction ~= nil then
    VehicleSaleSystem.addSale = Utils.overwrittenFunction(VehicleSaleSystem.addSale, ServerRulesUsedMarket.addSale)
end
