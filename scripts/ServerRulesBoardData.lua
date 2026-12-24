-- FS25_ServerRules - "Unser Hof": what is going on on a farm (server) and the texts (client).
-- Every access to a building, vehicle or contract is protected: one broken object is skipped.

ServerRulesBoardData = { LOW = 15, LOW_FUEL = 0.1, MAX_VEHICLES = 10 }
local D = ServerRulesBoardData

function D.text(key, ...)
    local text = key
    if g_i18n ~= nil and g_i18n.getText ~= nil and (g_i18n.hasText == nil or g_i18n:hasText(key)) then
        text = g_i18n:getText(key)
    end
    if select("#", ...) > 0 then
        local ok, s = pcall(string.format, text, ...)
        if ok then return s end
    end
    return text
end

function D.fillName(ft)
    local t = g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeByIndex(tonumber(ft) or -1) or nil
    return t ~= nil and tostring(t.title or t.name) or tostring(ft)
end

local function round(v) return math.floor((v or 0) + 0.5) end

local function percent(level, capacity)
    if level == nil or capacity == nil or capacity <= 0 then return -1 end
    return math.max(0, math.min(100, round(level / capacity * 100)))
end

local function idOf(object, fallback)
    local id = object ~= nil and (object.getUniqueId ~= nil and object:getUniqueId() or object.uniqueId) or nil
    return tostring(id or fallback)
end

local function ownerOf(object)
    return object.getOwnerFarmId ~= nil and object:getOwnerFarmId() or object.ownerFarmId
end

---world position of a building, vehicle or contract (its field): x, z in whole 10 m steps (fewer changes to send) or nil
function D.posOf(object)
    if object == nil then return nil end
    local x, z = nil, nil
    if object.field ~= nil and type(object.field.posX) == "number" then
        x, z = object.field.posX, object.field.posZ
    elseif object.rootNode ~= nil and getWorldTranslation ~= nil then
        local ok, wx, _, wz = pcall(getWorldTranslation, object.rootNode)
        if ok then x, z = wx, wz end
    end
    if type(x) ~= "number" or type(z) ~= "number" then return nil end
    return { x = math.floor(x / 10 + 0.5) * 10, z = math.floor(z / 10 + 0.5) * 10 }
end

local function each(list, fn)
    for i, object in pairs(list or {}) do pcall(fn, object, i) end
end

---------------------------------------------------------------------------------------------------
-- productions

local function points()
    local m = g_currentMission
    local chain = m ~= nil and m.productionChainManager or nil
    if chain ~= nil and chain.productionPoints ~= nil then return chain.productionPoints end
    return ServerRulesProductions ~= nil and ServerRulesProductions.points or {}
end

function D.production(pp, i)
    local env = g_currentMission.environment
    local perMonth = 1 / math.max(1, env ~= nil and env.daysPerPeriod or 1)
    local active = {}
    local nActive = 0
    for _, p in pairs(pp.activeProductions or {}) do
        active[p] = true
        nActive = nActive + 1
    end
    local share = (pp.sharedThroughputCapacity ~= false and nActive > 1) and nActive or 1
    local st = ProductionPoint ~= nil and ProductionPoint.PROD_STATUS or {}
    local storage = pp.storage
    local function level(ft) return storage ~= nil and storage:getFillLevel(ft) or 0 end
    local function capacity(ft) return storage ~= nil and storage:getCapacity(ft) or 0 end
    local name = pp.getName ~= nil and pp:getName() or (pp.owningPlaceable ~= nil and pp.owningPlaceable:getName()) or "?"
    local out = { name = tostring(name), id = idOf(pp.owningPlaceable, "pp" .. tostring(i)), state = "off", costs = 0, recipes = {} }
    local costs, missing, full, running = 0, false, false, false
    for _, production in ipairs(pp.productions or {}) do
        local r = { state = "off", inputs = {}, outputs = {}, outputName = tostring(production.name or "") }
        local on = active[production] == true
        local perHour = (production.cyclesPerMinute or 0) * 60 / share * perMonth
        if on then
            costs = costs + (production.costsPerActiveMinute or 0) * 60 * perMonth
            if st.MISSING_INPUTS ~= nil and production.status == st.MISSING_INPUTS then r.state, missing = "missing", true
            elseif st.NO_OUTPUT_SPACE ~= nil and production.status == st.NO_OUTPUT_SPACE then r.state, full = "full", true
            else r.state, running = "running", true end
        end
        for _, input in ipairs(production.inputs or {}) do
            local l = level(input.type)
            local need = (input.amount or 0) * perHour
            r.inputs[#r.inputs + 1] = { ft = input.type, level = round(l), percent = percent(l, capacity(input.type)),
                hours = need > 0 and round(l / need) or -1, empty = l < (input.amount or 0) }
        end
        for _, output in ipairs(production.outputs or {}) do
            local l = level(output.type)
            r.outputs[#r.outputs + 1] = { ft = output.type, level = round(l), percent = percent(l, capacity(output.type)) }
        end
        out.recipes[#out.recipes + 1] = r
    end
    out.state = missing and "missing" or full and "full" or running and "running" or "off"
    out.costs = round(costs)
    out.anyRunning = running -- warnings only when no recipe runs any more
    return out
end

---------------------------------------------------------------------------------------------------
-- stables

function D.stable(placeable, i)
    local count = placeable:getNumOfAnimals()
    local max = placeable.getMaxNumOfAnimals ~= nil and placeable:getMaxNumOfAnimals() or 0
    local s = { name = tostring(placeable:getName()), id = idOf(placeable, "st" .. tostring(i)), count = count, max = max,
        food = -1, water = -1, straw = -1, lacking = {} }
    if placeable.getTotalFood ~= nil and placeable.getFoodCapacity ~= nil then
        s.food = percent(placeable:getTotalFood(), placeable:getFoodCapacity())
    end
    local function level(ft)
        return percent(placeable:getHusbandryFillLevel(ft), placeable:getHusbandryCapacity(ft))
    end
    local water = placeable.spec_husbandryWater
    if water ~= nil and not water.automaticWaterSupply then s.water = level(water.fillType or FillType.WATER) end
    local straw = placeable.spec_husbandryStraw
    if straw ~= nil then s.straw = level(straw.inputFillType or FillType.STRAW) end
    if count > 0 then
        for _, what in ipairs({ "food", "water", "straw" }) do
            if s[what] >= 0 and s[what] < D.LOW then s.lacking[#s.lacking + 1] = what end
        end
    end
    s.missing = table.concat(s.lacking, ",")
    s.empty = count > 0 and (s.food == 0 or s.water == 0)
    return s
end

---------------------------------------------------------------------------------------------------
-- vehicles and contracts

function D.fuel(v)
    if v.spec_motorized == nil or v.spec_drivable == nil or v.getConsumerFillUnitIndex == nil then return nil end
    if VehiclePropertyState ~= nil and v.propertyState == VehiclePropertyState.MISSION then return nil end
    for _, name in ipairs({ "DIESEL", "ELECTRICCHARGE", "METHANE" }) do
        local ft = FillType[name]
        local unit = ft ~= nil and v:getConsumerFillUnitIndex(ft) or nil
        if unit ~= nil then return v:getFillUnitFillLevelPercentage(unit) end
    end
    return nil
end

function D.mission(m)
    local title = (m.getTitle ~= nil and m:getTitle()) or m.title or (m.type ~= nil and m.type.name) or "?"
    local field = ""
    local f = m.field
    if f ~= nil then
        if f.getName ~= nil then field = tostring(f:getName())
        elseif f.farmland ~= nil then field = tostring(f.farmland.id) end
    end
    local done = (m.getCompletion ~= nil and m:getCompletion()) or m.completion or 0
    return tostring(title), field, round(done * 100)
end

---------------------------------------------------------------------------------------------------

-- snapshot of one farm: { auto = tasks, productions, stables, buildings (for warnings) }
function D.collect(farmId)
    local snap = { auto = {}, productions = {}, stables = {}, buildings = {} }
    local m = g_currentMission
    if m == nil then return snap end
    local pos = nil -- place of the object that is looked at
    local function task(id, key, name, ...)
        local args = { ... }
        for i = 1, #args do args[i] = tostring(args[i]) end
        snap.auto[#snap.auto + 1] = { id = id, key = key, args = args, name = name, pos = pos }
    end
    each(points(), function(pp, i)
        if pp.isDeleted or ownerOf(pp) ~= farmId then return end
        local p = D.production(pp, i)
        pos = D.posOf(pp.owningPlaceable)
        p.pos = pos
        snap.productions[#snap.productions + 1] = p
        local seen = {}
        for _, r in ipairs(p.recipes) do
            if r.state == "missing" then
                for _, input in ipairs(r.inputs) do
                    if input.empty and not seen[input.ft] then
                        seen[input.ft] = true
                        task("a:in:" .. p.id .. ":" .. tostring(input.ft), "input", p.name, input.ft, p.name)
                    end
                end
            elseif r.state == "full" and not seen.full then
                seen.full = true
                task("a:full:" .. p.id, "full", p.name, p.name)
            end
        end
        if p.state ~= "off" then
            snap.buildings[#snap.buildings + 1] = { key = "p" .. p.id, name = p.name, kind = "prod", ok = p.anyRunning }
        end
    end)
    each(m.placeableSystem ~= nil and m.placeableSystem.placeables or {}, function(placeable, i)
        if placeable.spec_husbandryAnimals == nil or ownerOf(placeable) ~= farmId then return end
        local s = D.stable(placeable, i)
        pos = D.posOf(placeable)
        s.pos = pos
        snap.stables[#snap.stables + 1] = s
        for _, what in ipairs(s.lacking) do
            task("a:st:" .. s.id .. ":" .. what, what, s.name, s.name, s[what])
        end
        if s.count > 0 then
            snap.buildings[#snap.buildings + 1] = { key = "s" .. s.id, name = s.name, kind = "stable", ok = not s.empty }
        end
    end)
    local nVehicles = 0
    each(m.vehicleSystem ~= nil and m.vehicleSystem.vehicles or {}, function(v, i)
        if nVehicles >= D.MAX_VEHICLES or ownerOf(v) ~= farmId then return end
        local fuel = D.fuel(v)
        if fuel ~= nil and fuel < D.LOW_FUEL then
            nVehicles = nVehicles + 1
            pos = D.posOf(v)
            local name = tostring(v.getFullName ~= nil and v:getFullName() or v:getName())
            task("a:fuel:" .. idOf(v, "v" .. tostring(i)), "fuel", name, name, round(fuel * 100))
        end
    end)
    each(g_missionManager ~= nil and g_missionManager.missions or {}, function(mission, i)
        if mission.farmId ~= farmId or MissionStatus == nil then return end
        if mission.status ~= MissionStatus.RUNNING and mission.status ~= MissionStatus.PREPARING then return end
        local title, field, done = D.mission(mission)
        pos = D.posOf(mission)
        task("a:m:" .. idOf(mission, i), "mission", title, title, field, done)
    end)
    return snap
end
