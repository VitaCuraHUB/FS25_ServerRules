-- FS25_ServerRules - "Unser Hof": what is going on on a farm (server) and the texts (client).
-- Every access to a building, vehicle or contract is protected: one broken object is skipped.

ServerRulesBoardData = { LOW = 15, LOW_FUEL = 0.1, MAX_VEHICLES = 10, FULL = 80, DAMAGE = 0.6 }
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

---12345 -> "12.345"
function D.thousands(v)
    local text = tostring(round(v))
    while true do
        local new, n = string.gsub(text, "^(%-?%d+)(%d%d%d)", "%1.%2")
        if n == 0 then return text end
        text = new
    end
end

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

---Which building does a storage belong to: storage -> name (silos and silo extensions)
function D.storageNames()
    local names = {}
    local m = g_currentMission
    each(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}, function(placeable)
        local silo, extension = placeable.spec_silo, placeable.spec_siloExtension
        if silo == nil and extension == nil then return end
        local name = tostring(placeable:getName())
        for _, storage in ipairs(silo ~= nil and silo.storages or {}) do names[storage] = name end
        if extension ~= nil and extension.storage ~= nil then names[extension.storage] = name end
    end)
    return names
end

---Goods in silos next to a factory that it really uses: { name, level }.
-- The game connects silo extensions near a building that allows it. The factory counts what is in the storages of its
-- unloading station and takes it through its loading station (without one only from its own storage).
function D.connectedSilos(pp, ft, names)
    local list = {}
    local unloading, loading = pp.unloadingStation, pp.loadingStation
    if type(unloading) ~= "table" or type(unloading.targetStorages) ~= "table" or type(loading) ~= "table" or type(loading.sourceStorages) ~= "table" then return list end
    local farmId, sum = ownerOf(pp), 0
    for key, value in pairs(unloading.targetStorages) do
        local storage = type(key) == "table" and key or value
        local usable = false
        for a, b in pairs(loading.sourceStorages) do usable = usable or a == storage or b == storage end
        if type(storage) == "table" and storage ~= pp.storage and usable and (storage.getOwnerFarmId == nil or storage:getOwnerFarmId() == farmId) then
            local level = storage:getFillLevel(ft) or 0
            if level >= 1 then
                list[#list + 1] = { name = names ~= nil and names[storage] or "", level = round(level) }
                sum = sum + level
            end
        end
    end
    -- the factory's own count decides
    if sum > 0 and pp.getFillLevel ~= nil then
        local ok, all = pcall(pp.getFillLevel, pp, ft)
        local own = pp.storage ~= nil and pp.storage:getFillLevel(ft) or 0
        if ok and type(all) == "number" and all < own + sum - 2 then return {} end
    end
    table.sort(list, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.level > b.level end)
    return list
end

function D.production(pp, i, names)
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
            costs = costs + (production.costsPerActiveMinute or 0) * 60 / share * perMonth
            if st.MISSING_INPUTS ~= nil and production.status == st.MISSING_INPUTS then r.state, missing = "missing", true
            elseif st.NO_OUTPUT_SPACE ~= nil and production.status == st.NO_OUTPUT_SPACE then r.state, full = "full", true
            else r.state, running = "running", true end
        end
        for _, input in ipairs(production.inputs or {}) do
            local l = level(input.type)
            local need = (input.amount or 0) * perHour
            local okS, silos = pcall(D.connectedSilos, pp, input.type, names)
            if not okS then silos = {} end
            local total = l
            for _, s in ipairs(silos) do total = total + s.level end
            local p, all = percent(l, capacity(input.type)), percent(total, capacity(input.type))
            r.inputs[#r.inputs + 1] = { ft = input.type, level = round(l), percent = p, silos = silos, total = round(total),
                hours = need > 0 and round(total / need) or -1, empty = total < (input.amount or 0), low = all >= 0 and all < D.LOW }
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
    -- productivity and goods to collect (milk, eggs, wool, manure): the values of the game's animal page
    s.infos = {}
    local ok, infos = pcall(function() return placeable:getConditionInfos() end)
    for _, info in ipairs(ok and infos or {}) do
        if info.title ~= nil and (info.invertedBar == true or info.valueText ~= nil) then
            local out = info.invertedBar == true
            s.infos[#s.infos + 1] = { title = tostring(info.title), out = out, percent = round((info.ratio or 0) * 100),
                text = tostring(info.valueText or (D.thousands(info.value or 0) .. " l")) }
        end
    end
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

-- does this contract lapse with the next night? Contracts of the chain mod are reported by that mod itself.
function D.endsToday(m)
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    local today, over = env ~= nil and env.currentMonotonicDay or nil, m.endDate
    if today == nil or over == nil or over.endDay == nil then return false end
    local ask = g_currentMission.akIsContractMission
    if ask ~= nil then
        local ok, own = pcall(ask, m)
        if ok and own == true then return false end
    end
    return over.endDay <= today or over.endDay == today + 1 and (over.endDayTime or 0) <= 0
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
    local snap = { auto = {}, productions = {}, stables = {}, buildings = {}, fields = {}, silos = {} }
    local m = g_currentMission
    if m == nil then return snap end
    local pos = nil -- place of the object that is looked at
    local function task(id, key, name, ...)
        local args = { ... }
        for i = 1, #args do args[i] = tostring(args[i]) end
        snap.auto[#snap.auto + 1] = { id = id, key = key, args = args, name = name, pos = pos }
    end
    local names = D.storageNames()
    each(points(), function(pp, i)
        if pp.isDeleted or ownerOf(pp) ~= farmId then return end
        local p = D.production(pp, i, names)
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
        for _, info in ipairs(s.infos) do
            if info.out and info.percent >= D.FULL then task("a:st:" .. s.id .. ":o:" .. info.title, "pickup", info.title .. " (" .. s.name .. ")", info.title, s.name, info.percent) end
        end
        if s.count > 0 then
            snap.buildings[#snap.buildings + 1] = { key = "s" .. s.id, name = s.name, kind = "stable", ok = not s.empty }
        end
    end)
    -- goods in the farm's own silos: where a factory's material can be taken from
    each(m.placeableSystem ~= nil and m.placeableSystem.placeables or {}, function(placeable)
        local silo, extension = placeable.spec_silo, placeable.spec_siloExtension
        if silo == nil and extension == nil or ownerOf(placeable) ~= farmId then return end
        local sum = {}
        for _, storage in ipairs(silo ~= nil and silo.storages or { extension ~= nil and extension.storage or nil }) do
            local owner = storage.getOwnerFarmId ~= nil and storage:getOwnerFarmId() or farmId
            if owner == farmId then
                for ft, level in pairs(storage:getFillLevels()) do sum[ft] = (sum[ft] or 0) + level end
            end
        end
        local name = tostring(placeable:getName())
        for ft, level in pairs(sum) do
            if level >= 1 then snap.silos[#snap.silos + 1] = { name = name, ft = ft, level = round(level) } end
        end
    end)
    table.sort(snap.silos, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.ft < b.ft end)
    local nVehicles = 0
    each(m.vehicleSystem ~= nil and m.vehicleSystem.vehicles or {}, function(v, i)
        if nVehicles >= D.MAX_VEHICLES or ownerOf(v) ~= farmId then return end
        local own = VehiclePropertyState == nil or v.propertyState ~= VehiclePropertyState.MISSION
        local damage = own and v.getDamageAmount ~= nil and v:getDamageAmount() or 0
        if damage >= D.DAMAGE then
            nVehicles = nVehicles + 1
            pos = D.posOf(v)
            local name = tostring(v.getFullName ~= nil and v:getFullName() or v:getName())
            task("a:rep:" .. idOf(v, "v" .. tostring(i)), "repair", name, name, round(damage * 100))
        end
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
        local ask, chain = g_currentMission.akIsContractMission, false
        if ask ~= nil then
            local ok, own = pcall(ask, mission)
            chain = ok and own == true
        end
        task("a:m:" .. idOf(mission, i), "mission", title, title, field, done, D.endsToday(mission) and "1" or "0", chain and "1" or "0")
    end)
    -- the farm's own fields
    pos = nil
    snap.fields = ServerRulesBoardFields.collect(farmId)
    for _, f in ipairs(snap.fields) do
        if f.job ~= nil then
            local name = D.text("sr_board_task_field", f.name, ServerRulesBoardFields.jobText(f.job, f.fruit))
            task(ServerRulesBoardFields.taskId(f), "field", name, f.name, f.job, f.fruit, f.state)
        end
    end
    return snap
end
