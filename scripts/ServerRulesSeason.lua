-- FS25_ServerRules - seasonal prices for goods that have none (26.12.2026)
--
-- Many processed goods of the game and of other mods cost the same all year: their line in the price list is flat. The goods our
-- recipes make get a yearly curve here. The mean of every curve is 1, so nobody earns more or less over a whole year. Goods that
-- already have a curve are left alone. Runs on the server and on the players' games (both know the same list, nothing is sent).
--
-- The price list draws fillType.economy.history, and the savegame keeps that line. A new curve would only show up month by month,
-- so the stored line is put on the curve once everything is loaded (also for the goods of FS25_Hofmarke, which bring their own curve).

ServerRulesSeason = {}
local S = ServerRulesSeason

S.FLAT = 0.03           -- largest and smallest month differ by less: the good has no season
S.TOLERANCE = 0.03      -- a stored month may be this far off the curve (the game stores real prices)
S.OWN_PREFIX = "HM_"    -- goods of FS25_Hofmarke
S.originals = {}        -- fillType -> {factors, history} before our curve

-- march to february, mean 1
S.CURVES = {
    -- salads, sandwiches, barbecue: summer
    summer = {0.92, 0.97, 1.04, 1.10, 1.12, 1.09, 1.03, 0.97, 0.93, 0.95, 0.93, 0.95},
    -- soups and warm dishes: winter
    winter = {1.04, 0.99, 0.94, 0.90, 0.89, 0.91, 0.97, 1.03, 1.07, 1.10, 1.09, 1.07},
    -- milk products: like the milk of the game
    dairy = {1.05, 1.01, 0.96, 0.90, 0.95, 0.95, 1.03, 1.08, 0.98, 0.96, 1.07, 1.06},
    -- crisps: barbecue season and end of the year
    snacks = {0.93, 0.96, 1.00, 1.06, 1.08, 1.05, 0.99, 0.95, 0.97, 1.10, 0.97, 0.94},
    cereal = {1.10, 1.07, 0.95, 0.99, 0.94, 1.01, 0.91, 1.00, 0.96, 1.00, 1.02, 1.05},
    flour = {1.00, 1.04, 0.99, 0.96, 0.92, 0.90, 0.93, 0.99, 1.04, 1.07, 1.10, 1.06},
    oil = {1.05, 1.06, 1.03, 0.97, 0.90, 0.90, 0.94, 0.99, 1.02, 1.04, 1.05, 1.05},
    -- building goods: building season
    building = {0.94, 1.01, 1.07, 1.09, 1.08, 1.06, 1.04, 1.01, 0.97, 0.93, 0.90, 0.90},
    paper = {0.97, 0.98, 0.99, 0.98, 0.95, 0.96, 1.02, 1.04, 1.05, 1.07, 1.01, 0.98},
    -- barrels: harvest and wine
    harvest = {0.92, 0.94, 0.97, 1.00, 1.04, 1.10, 1.13, 1.08, 1.00, 0.96, 0.93, 0.93},
    -- berries are cheap when everybody has them
    berries = {1.10, 1.06, 1.00, 0.90, 0.84, 0.87, 0.95, 1.02, 1.05, 1.08, 1.07, 1.06},
    -- cakes and biscuits: end of the year
    bakery = {0.98, 0.97, 0.95, 0.93, 0.92, 0.93, 0.98, 1.04, 1.09, 1.16, 1.03, 1.02},
    -- tins and jars: dear before the harvest, cheap after it
    preserves = {1.07, 1.09, 1.07, 1.02, 0.95, 0.90, 0.89, 0.92, 0.97, 1.01, 1.04, 1.07},
    -- fruit and vegetables from greenhouses: dear in winter
    greenhouse = {1.08, 1.05, 0.98, 0.90, 0.86, 0.87, 0.94, 1.00, 1.05, 1.09, 1.10, 1.08},
    silage = {1.09, 1.07, 1.00, 0.93, 0.91, 0.90, 0.93, 0.97, 1.01, 1.05, 1.06, 1.08},
    -- seedlings: planting season
    seedlings = {1.12, 1.14, 1.08, 0.98, 0.94, 0.93, 0.93, 0.94, 0.95, 0.97, 0.99, 1.03}
}

-- Not here: things a farm buys (fertilizer, herbicide, diesel, salt, mineral feed, silage additive) and power, gas and coins
S.GOODS = {
    summer = "SALAD_2 SALAD_3 SALAD_4 SALAD_5 SALAD_6 SANDWICH_2 SANDWICH_3 SANDWICH_4 SANDWICH_5 SANDWICH_6 BAKERYFACTORY_6 CREAMERY_1 RASPBERRYJUICE_PALLET",
    winter = "TEA_WINTERFRUITS NOODLESOUP READYMEAL_2 READYMEAL_3 READYMEAL_4 READYMEAL_5 READYMEAL_6 SOUPCANSMIXED SOUPCANSBEETROOT SOUPCANSPARSNIP CREAMERY_2 FERMENTEDNAPACABBAGE SOUPCANSCARROTS SOUPCANSPOTATO COAL",
    dairy = "DAIRY_6 CREAMERY_4 CREAMERY_3 DAIRY_2 DAIRY_3 DAIRY_4 DAIRY_5",
    snacks = "POTATOCHIPS CRISPS_3 CRISPS_5 CRISPS_2 CRISPS_4 CRISPS_6",
    cereal = "CEREAL_4 CEREAL_2 CEREAL_3 CEREAL_5 CEREAL_6",
    flour = "GRAINFACTORY_1 GRAINFACTORY_2 GRAINFACTORY_3 OILFACTORY_3 RICE_BAGS RICE_BOXES RICEROLLS",
    oil = "OILFACTORY_1 OILFACTORY_2 OILFACTORY_4",
    building = "CEMENT CEMENTBRICKS PREFABWALL CHARPENTE BATHTUB PLANKS WOODBEAM STONE ROOFPLATES LIME",
    paper = "PAPERROLL CARTONROLL NONFOOD CO2",
    harvest = "BARREL BUCKET ROPE",
    berries = "RASPBERRY_PALLET",
    bakery = "BAKERYFACTORY_2 BAKERYFACTORY_3 BAKERYFACTORY_4 BAKERYFACTORY_5 BISCUIT_2 BISCUIT_3 BISCUIT_4 BISCUIT_5 BISCUIT_6",
    preserves = "CANNED_PEAS JARRED_GREENBEAN PRESERVEDBEETROOT PRESERVEDCARROTS PRESERVEDPARSNIP RASPBERRYJAM_PALLET SPINACH_BAGS",
    greenhouse = "SUPERGREENHOUSE_1 SUPERGREENHOUSE_2 SUPERGREENHOUSE_3 SUPERGREENHOUSE_4 SUPERGREENHOUSE_6 SUPERGREENHOUSE_7",
    silage = "SILAGE ALFALFA_FERMENTED GRASS_FERMENTED",
    seedlings = "RICESAPLINGS"
}

-- Goods whose own curve makes no sense: this tea is worth nothing in eleven months of the year. They get our curve although they have one
S.FORCED = {TEA_WINTERFRUITS = true}

-- goods somebody buys, but the game or their mod keeps them out of the price list
S.SHOW = "PIGFOOD CHAFF ORGANICWASTE COMPOST_BOXED OILFACTORY_2 TEASEED CO2"
S.shown = {}            -- fill types we have put into the price list

local function copy(list)
    local new = {}
    for i = 1, 12 do
        new[i] = list[i]
    end
    return new
end

---Has this good the twelve monthly values we know?
local function isUsable(fillType)
    local e = type(fillType) == "table" and fillType.economy or nil
    if type(e) ~= "table" or type(e.factors) ~= "table" or type(e.history) ~= "table" or (fillType.pricePerLiter or 0) <= 0 then
        return false
    end
    for i = 1, 12 do
        if type(e.factors[i]) ~= "number" or type(e.history[i]) ~= "number" then
            return false
        end
    end
    return true
end

local function isFlat(factors)
    local low, high = math.huge, -math.huge
    for i = 1, 12 do
        low, high = math.min(low, factors[i]), math.max(high, factors[i])
    end
    return high - low < S.FLAT
end

---Gives the listed goods their curve. Returns the number of goods changed
function S.apply()
    local changed = 0
    if g_fillTypeManager == nil then
        return changed
    end
    for curve, names in pairs(S.GOODS) do
        for name in string.gmatch(names, "%S+") do
            local fillType = g_fillTypeManager:getFillTypeByName(name)
            if S.originals[fillType or name] == nil and isUsable(fillType)
                and (S.FORCED[name] or isFlat(fillType.economy.factors)) then
                local e = fillType.economy
                S.originals[fillType] = {factors = copy(e.factors), history = copy(e.history)}
                for i = 1, 12 do
                    e.factors[i] = S.CURVES[curve][i]
                    e.history[i] = S.CURVES[curve][i] * fillType.pricePerLiter
                end
                changed = changed + 1
            end
        end
    end
    return changed
end

---Puts hidden goods that can be sold into the price list. Returns their number
function S.show()
    local n = 0
    for name in string.gmatch(S.SHOW, "%S+") do
        local fillType = g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeByName(name) or nil
        if fillType ~= nil and not fillType.showOnPriceTable then
            fillType.showOnPriceTable = true
            S.shown[fillType] = true
            n = n + 1
        end
    end
    return n
end

---Puts the stored lines of our goods on their curve (the savegame may still hold the old flat line). Returns the number of goods
function S.repair()
    local repaired = 0
    local function check(fillType)
        if not isUsable(fillType) then
            return
        end
        local e, off = fillType.economy, false
        for i = 1, 12 do
            local target = e.factors[i] * fillType.pricePerLiter
            if math.abs(e.history[i] - target) > S.TOLERANCE * fillType.pricePerLiter then
                e.history[i] = target
                off = true
            end
        end
        repaired = repaired + (off and 1 or 0)
    end
    for fillType in pairs(S.originals) do
        check(fillType)
    end
    if g_fillTypeManager ~= nil and type(g_fillTypeManager.getFillTypes) == "function" then
        for _, fillType in pairs(g_fillTypeManager:getFillTypes() or {}) do
            if type(fillType.name) == "string" and string.sub(fillType.name, 1, #S.OWN_PREFIX) == S.OWN_PREFIX then
                check(fillType)
            end
        end
    end
    return repaired
end

function S.onMissionLoaded()
    local curves, shown = S.apply(), S.show()
    ServerRules.log("Saisonkurven: %d Waren, %d Waren neu in der Preisliste", curves, shown)
end

function S.onAllLoaded()
    local n = S.repair()
    if n > 0 then
        ServerRules.log("Saisonkurven: Preislinie von %d Waren richtiggestellt", n)
    end
end

function S.reset()
    for fillType, original in pairs(S.originals) do
        for i = 1, 12 do
            fillType.economy.factors[i], fillType.economy.history[i] = original.factors[i], original.history[i]
        end
    end
    S.originals = {}
    for fillType in pairs(S.shown) do
        fillType.showOnPriceTable = false
    end
    S.shown = {}
end
