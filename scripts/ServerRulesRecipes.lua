-- FS25_ServerRules - extra recipes for buildings that already exist (0.19.0)
--
-- The game reads a production from the XML of its building. Before that happens this file adds recipes to the XML IN MEMORY: the
-- recipe itself, storage for new goods, and new goods at the unloading points the building already has. The game then builds
-- storage, triggers and menu on its own. No file of the game or of another mod is changed or copied.
--
-- The list (ServerRulesRecipeList.lua) is part of the mod and not a setting of the server: server and players must build the same
-- storage while the map loads, long before the settings arrive. Never delete an id that is in use: the game would drop its stock.
--
-- Everything a recipe needs is checked first. If the building cannot take or give out one of the goods, the recipe is left out
-- completely and the log says why.
--
-- How a good is moved ("bulk", "pallet", "direct" = sold at once by the building) stands in the list: the flags of the fill types
-- (isBulkType, isPalletType) are often wrong when a map or mod defines the good again (measured in the game: POTATO has none).

ServerRulesRecipes = {}
local R = ServerRulesRecipes
R.PREFIX = "srx_"
R.LIST = {}
R.added = {}        -- id -> number of buildings that got it
R.skipped = {}      -- id -> reason

local function split(s)
    local set, list = {}, {}
    for word in string.gmatch(s or "", "%S+") do
        set[string.upper(word)] = true
        table.insert(list, word)
    end
    return set, list
end

---All keys base(0), base(1), ...
local function getNodes(xmlFile, base)
    local list = {}
    while xmlFile:hasProperty(string.format("%s(%d)", base, #list)) do
        table.insert(list, string.format("%s(%d)", base, #list))
    end
    return list
end

---Unloading or loading triggers that name their goods one by one. Returns the first one that takes the good, else the first one that
-- could, else nil. A place for water only is the last choice: it is often a small filler neck.
local function findTrigger(xmlFile, base, fillType)
    local free, freeIsWater = nil, false
    for _, node in ipairs(getNodes(xmlFile, base)) do
        local names = xmlFile:getString(node .. "#fillTypes")
        if names ~= nil then
            local set, words = split(names)
            if set[fillType] then
                return node, true
            end
            local isWater = #words == 1 and set.WATER == true
            if free == nil or freeIsWater and not isWater then
                free, freeIsWater = node, isWater
            end
        end
    end
    return free, false
end

---Some buildings reserve every place for pallets for certain goods: then the new good may use all of these places too
local function planPallets(xmlFile, key, fillType, plan)
    local places = {}
    for _, node in ipairs(getNodes(xmlFile, key .. ".palletSpawner.spawnPlaces.spawnPlace")) do
        local names = xmlFile:getString(node .. "#fillTypes")
        if names == nil or split(names)[fillType] then
            return
        end
        table.insert(places, {node = node, fillType = fillType})
    end
    for _, place in ipairs(places) do
        table.insert(plan, place)
    end
end

---What has to change at the triggers: list {node, fillType}; nil and a reason if the building cannot do it
local function planTriggers(xmlFile, key, recipe)
    local plan = {}
    local function use(base, fillType)
        local node, isThere = findTrigger(xmlFile, base, fillType)
        if node ~= nil and not isThere then
            table.insert(plan, {node = node, fillType = fillType})
        end
        return node ~= nil
    end
    for _, input in ipairs(recipe.inputs) do
        if g_fillTypeManager:getFillTypeByName(input[1]) == nil then
            return nil, "good is unknown: " .. input[1]
        end
        local station = key .. ".sellingStation"
        local found = use(station .. (input[4] == "pallet" and ".palletTrigger" or ".unloadTrigger"), input[1])
        if input[1] == "STRAW" then
            found = use(station .. ".baleTrigger", input[1]) or found       -- as bales, where the building has a place for them
        end
        if not found then
            return nil, "no unloading point for " .. input[1]
        end
    end
    for _, output in ipairs(recipe.outputs) do
        if g_fillTypeManager:getFillTypeByName(output[1]) == nil then
            return nil, "good is unknown: " .. output[1]
        end
        local canGet = output[4] == "direct" or output[4] == "pallet" and xmlFile:hasProperty(key .. ".palletSpawner")
            or output[4] == "bulk" and use(key .. ".loadingStation.loadTrigger", output[1])
        if not canGet then
            return nil, "no way to pick up " .. output[1]
        end
        if output[4] == "pallet" then
            planPallets(xmlFile, key, output[1], plan)
        end
    end
    return plan
end

local function addStorage(xmlFile, key, goods)
    local base = key .. ".storage.capacity"
    for _, entry in ipairs(goods) do
        local nodes, isThere = getNodes(xmlFile, base), false
        for _, node in ipairs(nodes) do
            isThere = isThere or string.upper(xmlFile:getString(node .. "#fillType") or "") == entry[1]
        end
        if not isThere then
            local node = string.format("%s(%d)", base, #nodes)
            xmlFile:setString(node .. "#fillType", entry[1])
            xmlFile:setString(node .. "#capacity", tostring(entry[3]))
        end
    end
end

local function addGoods(xmlFile, base, goods)
    for i, entry in ipairs(goods) do
        local node = string.format("%s(%d)", base, i - 1)
        xmlFile:setString(node .. "#fillType", entry[1])
        xmlFile:setString(node .. "#amount", tostring(entry[2]))
    end
end

---Adds one recipe to the XML of a production point. Returns true, or false and a reason; then nothing was changed.
function R.add(xmlFile, key, recipe)
    if not xmlFile:hasProperty(key .. ".storage") or not xmlFile:hasProperty(key .. ".productions") then
        return false, "no storage or recipes of its own"
    end
    local base = key .. ".productions.production"
    local nodes = getNodes(xmlFile, base)
    for _, node in ipairs(nodes) do
        if xmlFile:getString(node .. "#id") == recipe.id then
            return true         -- the XML was already used for another building of this kind
        end
    end
    local plan, reason = planTriggers(xmlFile, key, recipe)
    if plan == nil then
        return false, reason
    end
    for _, p in ipairs(plan) do
        local set, words = split(xmlFile:getString(p.node .. "#fillTypes"))
        if not set[p.fillType] then
            table.insert(words, p.fillType)
            xmlFile:setString(p.node .. "#fillTypes", table.concat(words, " "))
        end
    end
    addStorage(xmlFile, key, recipe.inputs)
    addStorage(xmlFile, key, recipe.outputs)
    local node = string.format("%s(%d)", base, #nodes)
    xmlFile:setString(node .. "#id", recipe.id)
    xmlFile:setString(node .. "#name", "+ " .. ((g_languageShort or g_languageShortName) == "de" and recipe.de or recipe.en))     -- "+ " = one of ours
    xmlFile:setString(node .. "#cyclesPerHour", tostring(recipe.cycles))
    xmlFile:setString(node .. "#costsPerActiveHour", tostring(recipe.costs))
    addGoods(xmlFile, node .. ".inputs.input", recipe.inputs)
    addGoods(xmlFile, node .. ".outputs.output", recipe.outputs)
    return true
end

-- every list by the last part of its file names: more than a thousand building files are asked about after the start, and
-- comparing each with every recipe took 70 ms at once
local byName = setmetatable({}, {__mode = "k"})
local function candidates(list, name)
    local index = byName[list]
    if index == nil or index.count ~= #list then
        index = {count = #list, at = {}, loose = false}
        for _, recipe in ipairs(list) do
            local short = string.match(recipe.file, "/([^/]+)$")
            if short == nil then
                index.loose = true          -- without a folder it may be the end of any name: then all are compared
            else
                index.at[short] = index.at[short] or {}
                table.insert(index.at[short], recipe)
            end
        end
        byName[list] = index
    end
    if index.loose then
        return list
    end
    return index.at[string.match(name, "([^/]+)$") or name] or {}
end

-- appends the recipes of a list that belong to a building file
local function addMatching(out, list, fileName)
    local name = string.lower((string.gsub(fileName or "", "\\", "/")))
    for _, recipe in ipairs(candidates(list, name)) do
        if string.sub(name, -#recipe.file) == recipe.file then
            table.insert(out, recipe)
        end
    end
    return out
end

---All recipes this file adds to a building file
function R.getForFile(fileName)
    return addMatching({}, R.LIST, fileName)
end

---Also the recipes that stand in the XML of our own buildings (R.OWN). Only for showing them, never for R.add.
function R.getAllForFile(fileName)
    return addMatching(R.getForFile(fileName), R.OWN or {}, fileName)
end

local function goodsKnown(recipe)
    for _, list in ipairs({recipe.inputs, recipe.outputs}) do
        for _, entry in ipairs(list) do
            if g_fillTypeManager:getFillTypeByName(entry[1]) == nil then
                return false
            end
        end
    end
    return true
end

---Does the game have this recipe? Own ones always; the others if a building got them, or else if no building has refused them
-- and all their goods exist (a building that was never built has not been asked yet)
function R.isLoaded(recipe)
    for _, own in ipairs(R.OWN or {}) do
        if own == recipe then
            return true
        end
    end
    if R.added[recipe.id] ~= nil then
        return true
    end
    return R.skipped[recipe.id] == nil and goodsKnown(recipe)
end

---Is this one of our recipes? General rules of the server (without a recipe id) do not touch them.
function R.isExtra(id)
    return string.sub(tostring(id), 1, #R.PREFIX) == R.PREFIX
end

---Before ProductionPoint.load reads the XML (hook in ServerRulesProductions.lua)
function R.beforeLoad(productionPoint, xmlFile, key)
    local placeable = productionPoint.owningPlaceable
    if placeable == nil or xmlFile == nil or key == nil then
        return
    end
    for _, recipe in ipairs(R.getForFile(placeable.configFileName)) do
        local ok, isAdded, reason = pcall(R.add, xmlFile, key, recipe)
        if ok and isAdded then
            R.added[recipe.id] = (R.added[recipe.id] or 0) + 1
        elseif R.skipped[recipe.id] == nil then
            R.skipped[recipe.id] = tostring(ok and reason or isAdded)
            ServerRules.log("Extra recipe %s left out: %s", recipe.id, R.skipped[recipe.id])
        end
    end
end
