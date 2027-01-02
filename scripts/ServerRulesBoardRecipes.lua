-- FS25_ServerRules - "Unser Hof": which buildings have the new recipes and what can be made where (players' PCs,
-- display only). The recipes of the list and the own buildings of FS25_Hofmarke (ServerRulesRecipes.OWN) are shown,
-- the search also reads the productions of the buildings in the shop, a few files per frame (only on players' PCs).
-- Kept in memory, nothing is sent or saved.

ServerRulesBoardRecipes = {
    CACHE_MS = 60000,
    PER_FRAME = 25,     -- building files of the shop read in one frame
    BUDGET_MS = 2,      -- while nobody waits for them: stop for this frame after so long (25 files took up to 120 ms)
    START_MS = 10000,   -- reading starts this long after the start of the game, or when somebody asks before
    HAVE_MIN = 50,      -- litres of a good in store that count as "you have it"
    MAX_HAVE = 3,       -- buildings under "with what you have"
    MAX_WARES = 6,      -- goods of the own store shown under "where is it"
    MAX_HITS = 5,       -- goods a search shows per direction
    MAX_WAYS = 2,       -- different ingredient lists shown for one building
    MAX_RESULTS = 8,    -- results shown for "what can it become"
    MAX_MAKERS = 3,     -- buildings of one result
    MAX_GETTERS = 6,    -- buildings under "how do I get this"
}
local N = ServerRulesBoardRecipes

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

local function money(value)
    value = math.floor((tonumber(value) or 0) + 0.5)
    return ServerRulesBoardData.thousands(value) .. " \226\130\172"
end

---Good as the game knows it, nil = not on this map
local function good(name)
    local t = g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypeByName ~= nil and g_fillTypeManager:getFillTypeByName(name) or nil
    if t == nil then return nil end
    return { name = name, index = t.index, title = tostring(t.title or t.name or name) }
end

local function goods(list)
    local out = {}
    for _, entry in ipairs(list) do
        local g = good(entry[1])
        if g == nil then return nil end
        g.direct = entry[4] == "direct"
        out[#out + 1] = g
    end
    return out
end

local function cleanPath(file) return string.lower((string.gsub(file or "", "\\", "/"))) end

local function german() return (g_languageShort or g_languageShortName) == "de" end

---Recipes for a building file: the added ones and those of the own buildings
function N.recipesOf(fileName)
    local R = ServerRulesRecipes
    if R.getAllForFile ~= nil then return R.getAllForFile(fileName) end
    local list, name = R.getForFile(fileName), cleanPath(fileName)
    for _, recipe in ipairs(R.OWN or {}) do
        if string.sub(name, -#recipe.file) == recipe.file then list[#list + 1] = recipe end
    end
    return list
end

---All recipes of the mod: the added ones first, then those of the own buildings
function N.listed()
    local R, out = ServerRulesRecipes, {}
    for _, recipe in ipairs(R.LIST or {}) do out[#out + 1] = { recipe = recipe } end
    for _, recipe in ipairs(R.OWN or {}) do out[#out + 1] = { recipe = recipe, own = true } end
    return out
end

---A recipe that only passes goods on (nothing comes out that did not go in) is none: distributors, pallet spawners
function N.passesThrough(inputs, outputs)
    local goesIn = {}
    for _, name in ipairs(inputs) do goesIn[name] = true end
    for _, name in ipairs(outputs) do
        if not goesIn[name] then return false end
    end
    return #outputs > 0
end

local function firsts(list)
    local out = {}
    for _, entry in ipairs(list) do out[#out + 1] = entry[1] end
    return out
end

---Left out because it only passes goods on, or a building cannot do it (own buildings are never left out for that)
function N.isLeftOut(x)
    local R = ServerRulesRecipes
    if N.passesThrough(firsts(x.recipe.inputs), firsts(x.recipe.outputs)) then return true end
    if R.isLoaded ~= nil then return not R.isLoaded(x.recipe) end
    return not x.own and R.skipped[x.recipe.id] ~= nil and R.added[x.recipe.id] == nil
end

local function storeItems() return g_storeManager ~= nil and g_storeManager:getItems() or {} end

---Which recipes belong to a building file, worked out once per file (again when the lists change)
local function matches()
    local R, m = ServerRulesRecipes, N.matched
    local count = #(R.LIST or {}) + #(R.OWN or {})
    if m == nil or m.list ~= R.LIST or m.own ~= R.OWN or m.count ~= count then
        m = { list = R.LIST, own = R.OWN, count = count, files = {} }
        N.matched = m
    end
    return m
end

local function recipesAt(fileName)
    local files, key = matches().files, fileName or ""
    local found = files[key]
    if found == nil then
        found = N.recipesOf(fileName)
        files[key] = found
    end
    return found
end

local function isBuilding(item)
    return StoreSpecies == nil or item.species == nil or item.species == StoreSpecies.PLACEABLE
end

---Works out for every building of the shop which recipes belong to it, a little per frame: for all at once the first look
-- at the farm took 80 ms, in the middle of the game.
-- @return true when all were looked at
function N.warm(budget)
    local items, m, w = storeItems(), matches(), N.warming
    if w == nil or w.matched ~= m then
        w = { matched = m, at = 1 }
        N.warming = w
    end
    local from = getTimeSec ~= nil and getTimeSec() or nil
    while w.at <= #items do
        local item = items[w.at]
        w.at = w.at + 1
        if isBuilding(item) then pcall(recipesAt, item.xmlFilename) end
        if w.at % 16 == 0 and from ~= nil and (getTimeSec() - from) * 1000 >= budget then return false end
    end
    return true
end

---Buildings on the map: recipe file -> { name, owned, ids of own buildings }; second: the files the farm owns
local function placed(farmId)
    local found, ownedFiles = {}, {}
    local m = g_currentMission
    for _, placeable in pairs(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
        pcall(function()
            local owner = placeable.getOwnerFarmId ~= nil and placeable:getOwnerFarmId() or placeable.ownerFarmId
            if owner == farmId and farmId ~= 0 then ownedFiles[cleanPath(placeable.configFileName)] = true end
            local recipes = recipesAt(placeable.configFileName)
            if #recipes == 0 then return end
            local id = placeable.getUniqueId ~= nil and placeable:getUniqueId() or placeable.uniqueId
            for _, recipe in ipairs(recipes) do
                local e = found[recipe.file] or { ids = {} }
                found[recipe.file] = e
                if e.name == nil and placeable.getName ~= nil then e.name = tostring(placeable:getName()) end
                if owner == farmId and farmId ~= 0 then
                    e.owned = true
                    if id ~= nil then e.ids[tostring(id)] = true end
                end
            end
        end)
    end
    return found, ownedFiles
end

---Store items of the buildings: recipe file -> item. Worked out once, vehicles are skipped.
local function shopItems()
    local items, m, shop = storeItems(), matches(), N.shop
    if shop ~= nil and shop.items == items and shop.count == #items and shop.matched == m then return shop.found end
    local found = {}
    for _, item in ipairs(items) do
        if isBuilding(item) then
            pcall(function()
                for _, recipe in ipairs(recipesAt(item.xmlFilename)) do
                    found[recipe.file] = found[recipe.file] or item
                end
            end)
        end
    end
    N.shop = { items = items, count = #items, matched = m, found = found }
    return found
end

local function forSale(item)
    if item == nil or item.showInStore == false then return false end
    return not (ServerRulesHidden ~= nil and ServerRulesHidden.isHidden(item))
end

---Name of a store item without the mark "+Rezepte" of the build menu
local function itemName(item)
    local name = ServerRulesMarks ~= nil and ServerRulesMarks.originalName ~= nil and ServerRulesMarks.originalName(item) or item.name
    return tostring(name)
end

local function stationName(station)
    local name = station.getName ~= nil and station:getName() or nil
    if (name == nil or name == "") and station.owningPlaceable ~= nil then name = station.owningPlaceable:getName() end
    return name ~= nil and tostring(name) or nil
end

---Best buyer of a good on this map: name, price per litre; false = nobody; nil = cannot tell
function N.bestBuyer(fillTypeIndex)
    local ok, name, price = pcall(function()
        local system = g_currentMission.storageSystem
        if system == nil or SellingStation == nil or fillTypeIndex == nil then return nil end
        local bestName, bestPrice = false, nil
        for _, station in pairs(system:getUnloadingStations() or {}) do
            pcall(function()
                if station:isa(SellingStation) and not station.hideFromPricesMenu and station:getIsFillTypeSupported(fillTypeIndex) then
                    local p = station:getEffectiveFillTypePrice(fillTypeIndex)
                    local n = stationName(station)
                    if type(p) == "number" and p > 0 and n ~= nil and (bestPrice == nil or p > bestPrice) then
                        bestName, bestPrice = n, p
                    end
                end
            end)
        end
        return bestName, bestPrice
    end)
    if ok then return name, price end
    return nil
end

local function build(farmId)
    local onMap, items = placed(farmId), shopItems()
    local de = german()
    local byFile, list = {}, {}
    for _, x in ipairs(N.listed()) do
        local recipe = x.recipe
        local file = recipe.file
        local here, item = onMap[file], items[file]
        local inputs, outputs = goods(recipe.inputs), goods(recipe.outputs)
        if not N.isLeftOut(x) and inputs ~= nil and outputs ~= nil and (here ~= nil or forSale(item)) then
            local e = byFile[file]
            if e == nil then
                local name = item ~= nil and item.name ~= nil and itemName(item) or here ~= nil and here.name or nil
                if name ~= nil then
                    e = { file = file, name = name, recipes = {}, ids = here ~= nil and here.ids or {},
                        rank = here == nil and 3 or here.owned and 1 or 2, price = item ~= nil and tonumber(item.price) or 0 }
                    byFile[file] = e
                    list[#list + 1] = e
                end
            end
            if e ~= nil then
                e.recipes[#e.recipes + 1] = { name = de and recipe.de or recipe.en, inputs = inputs, outputs = outputs }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.price ~= b.price then return a.price < b.price end
        return a.name < b.name
    end)
    return list
end

---Buildings among all recipes that take a good in: name -> { names }, own ones first. Only asked for goods nobody buys.
local function allUsers(farmId)
    local found, owned = {}, {}
    for _, e in ipairs(N.allRecipes(farmId)) do
        local name = N.building(e)
        if name ~= "?" then
            owned[name] = owned[name] or e.owned == true
            for _, input in ipairs(e.inputs) do
                found[input] = found[input] or {}
                found[input][name] = true
            end
        end
    end
    local out = {}
    for input, names in pairs(found) do
        local list = {}
        for name in pairs(names) do list[#list + 1] = name end
        table.sort(list, function(a, b)
            if owned[a] ~= owned[b] then return owned[a] end
            return a < b
        end)
        local more = #list - N.MAX_MAKERS
        while #list > N.MAX_MAKERS do table.remove(list) end
        out[input] = table.concat(list, ", ")
        if more > 0 then out[input] = out[input] .. " " .. (more == 1 and T("sr_where_moreOne") or T("sr_where_more", more)) end
    end
    return out
end

---Where a product goes: buildings that need it for a new recipe, else the best buyer
local function saleRows(rows, out, several, users, others)
    local label = several and T("sr_recipe_sellOf", out.title) or T("sr_recipe_sell")
    local further = several and T("sr_recipe_furtherOf", out.title) or T("sr_recipe_further")
    if users[out.name] ~= nil then
        rows[#rows + 1] = { "row", further, table.concat(users[out.name], ", ") }
    else
        local name, price = N.bestBuyer(out.index)
        if name == false then
            local used = others()[out.name]
            if used ~= nil then
                rows[#rows + 1] = { "row", further, used }
            else
                rows[#rows + 1] = { "row", label, T("sr_recipe_nobody") }
            end
        elseif name ~= nil then
            rows[#rows + 1] = { "row", label, T("sr_recipe_price", name, money(price * 1000)) }
        end
    end
end

local function titles(list)
    local out = {}
    for _, g in ipairs(list) do out[#out + 1] = g.title end
    return table.concat(out, ", ")
end

local function entries(list, farmId)
    local users, all = {}, nil
    local function others()
        all = all or allUsers(farmId)
        return all
    end
    for _, e in ipairs(list) do
        for _, r in ipairs(e.recipes) do
            for _, input in ipairs(r.inputs) do
                local u = users[input.name] or {}
                users[input.name] = u
                if u[#u] ~= e.name then u[#u + 1] = e.name end
            end
        end
    end
    local out = {}
    for _, e in ipairs(list) do
        local rows, names, needs = {}, {}, {}
        for _, r in ipairs(e.recipes) do
            names[#names + 1] = r.name
            local need = {}
            for _, g in ipairs(r.inputs) do need[#need + 1] = g.name end
            needs[#needs + 1] = need
            rows[#rows + 1] = { "header", r.name, "", "" }
            rows[#rows + 1] = { "row", T("sr_recipe_in"), titles(r.inputs) }
            local wares, direct = {}, false
            for _, o in ipairs(r.outputs) do
                if o.direct then direct = true else wares[#wares + 1] = o end
            end
            if #wares > 0 then rows[#rows + 1] = { "row", T("sr_recipe_out"), titles(wares) } end
            if direct then rows[#rows + 1] = { "row", T("sr_recipe_gives"), T("sr_recipe_direct") } end
            for _, o in ipairs(wares) do pcall(saleRows, rows, o, #wares > 1, users, others) end
        end
        local status, c = T("sr_recipe_buy", money(e.price)), nil
        if e.rank == 1 then status, c = T("sr_recipe_owned"), "good"
        elseif e.rank == 2 then status = T("sr_recipe_onMap") end
        out[#out + 1] = { key = "rz:" .. e.file, title = e.name, status = status, color = c, rows = rows, ids = e.ids,
            recipeNames = table.concat(names, ", "), needs = needs }
    end
    return out
end

---The entries of the group "new recipes" for a farm (empty on the dedicated server and on any error)
function N.entries(farmId)
    if g_dedicatedServer ~= nil or ServerRulesRecipes == nil or farmId == nil then return {} end
    local time, c, read = g_time, N.cache, N.fileRecipes ~= nil
    if c ~= nil and c.farmId == farmId and c.read == read and time ~= nil and time >= c.time and time - c.time < N.CACHE_MS then
        return c.list
    end
    local ok, list = pcall(function() return entries(build(farmId), farmId) end)
    if not ok then
        if not N.warned then
            N.warned = true
            ServerRules.log("Unser Hof: Neue Rezepte: %s", tostring(list))
        end
        list = {}
    end
    N.cache = { farmId = farmId, time = time or 0, read = read, list = list }
    return list
end

---"A, B": the new recipes of the own building with this id, nil = none
function N.namesFor(list, id)
    for _, e in ipairs(list) do
        if e.ids[tostring(id)] then return e.recipeNames end
    end
    return nil
end

---------------------------------------------------------------------------------------------------
-- what the farm has

---Goods of the farm: name -> litres (silos, productions, stables and pallets)
function N.stock(farmId)
    local have, seen = {}, {}
    local m = g_currentMission
    local function add(index, level)
        local t = type(level) == "number" and level > 0 and g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeByIndex(index) or nil
        if t ~= nil and t.name ~= nil and t.name ~= "WATER" then have[t.name] = (have[t.name] or 0) + level end
    end
    local function store(storage)
        if type(storage) ~= "table" or seen[storage] then return end
        seen[storage] = true
        local levels = storage.fillLevels
        if levels == nil and storage.getFillLevels ~= nil then levels = storage:getFillLevels() end
        for index, level in pairs(levels or {}) do add(index, level) end
    end
    local function owner(o) return o.getOwnerFarmId ~= nil and o:getOwnerFarmId() or o.ownerFarmId end
    for _, p in pairs(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
        pcall(function()
            if owner(p) ~= farmId then return end
            for _, s in ipairs(p.spec_silo ~= nil and p.spec_silo.storages or {}) do store(s) end
            store(p.spec_siloExtension ~= nil and p.spec_siloExtension.storage or nil)
            local pp = p.spec_productionPoint ~= nil and p.spec_productionPoint.productionPoint or nil
            store(pp ~= nil and pp.storage or nil)
            store(p.spec_husbandry ~= nil and p.spec_husbandry.storage or nil)
        end)
    end
    for _, v in pairs(m ~= nil and m.vehicleSystem ~= nil and m.vehicleSystem.vehicles or {}) do
        pcall(function()
            if v.spec_pallet == nil or owner(v) ~= farmId then return end
            for _, unit in ipairs(v.spec_fillUnit ~= nil and v.spec_fillUnit.fillUnits or {}) do add(unit.fillType, unit.fillLevel) end
        end)
    end
    return have
end

---What the farm can use right now: goods in store, crops on its fields and water. name -> true
function N.has(farmId, fields)
    local has = { WATER = true }
    for name, level in pairs(N.stock(farmId)) do
        if level >= N.HAVE_MIN then has[name] = true end
    end
    for _, f in ipairs(fields or {}) do
        pcall(function()
            if (tonumber(f.fruit) or 0) <= 0 then return end
            local t = g_fruitTypeManager:getFillTypeByFruitTypeIndex(tonumber(f.fruit))
            if t ~= nil and t.name ~= nil then has[t.name] = true end
        end)
    end
    return has
end

---Splits the entries of the new recipes: those with a recipe whose goods are all there (at most MAX_HAVE), the rest
function N.splitHave(list, has)
    local ready, rest = {}, {}
    for _, e in ipairs(list) do
        local fits = false
        for _, need in ipairs(e.needs or {}) do
            local all = true
            for _, name in ipairs(need) do all = all and has[name] == true end
            fits = fits or all
        end
        local to = fits and #ready < N.MAX_HAVE and ready or rest
        to[#to + 1] = e
    end
    return ready, rest
end

---------------------------------------------------------------------------------------------------
-- where is it: all recipes, also those of the buildings of the game and other mods

---Productions of one building file of the shop as { inputs = {names}, outputs = {names} }
local function fromFile(item, out)
    local xml = XMLFile ~= nil and XMLFile.loadIfExists("srUses", item.xmlFilename) or nil
    if xml == nil then return end
    xml:iterate("placeable.productionPoint.productions.production", function(_, key)
        local e = { item = item, file = cleanPath(item.xmlFilename), id = xml:getString(key .. "#id"), inputs = {}, outputs = {} }
        xml:iterate(key .. ".inputs.input", function(_, k) e.inputs[#e.inputs + 1] = string.upper(xml:getString(k .. "#fillType") or "") end)
        xml:iterate(key .. ".outputs.output", function(_, k) e.outputs[#e.outputs + 1] = string.upper(xml:getString(k .. "#fillType") or "") end)
        if not N.passesThrough(e.inputs, e.outputs) then out[#out + 1] = e end
    end)
    xml:delete()
end

local function sorted(list)
    local out = {}
    for _, name in ipairs(list) do out[#out + 1] = name end
    table.sort(out)
    return table.concat(out, ",")
end

---Adds a recipe unless its building file has one with this id or with the same goods in and out
local function addOnce(out, seen, e)
    local file = e.item ~= nil and cleanPath(e.item.xmlFilename) or e.file
    local byGoods = file .. "|" .. sorted(e.inputs) .. ">" .. sorted(e.outputs)
    local byId = e.id ~= nil and e.id ~= "" and file .. "#" .. e.id or byGoods
    if seen[byGoods] or seen[byId] then return end
    seen[byGoods], seen[byId] = true, true
    out[#out + 1] = e
end

---------------------------------------------------------------------------------------------------
-- the building files of the shop, read once, a few per frame

---Forgets everything that was read or worked out
function N.reset()
    N.cache, N.uses, N.shop, N.matched = nil, nil, nil, nil
    N.reading, N.fileRecipes, N.producers, N.wanted, N.waited = nil, nil, nil, nil, nil
    N.warming, N.isWarm = nil, nil
end

---Reads the next files (at most PER_FRAME, with a budget at least one). Buildings without a production are never
-- looked at again.
-- @return true while files are left
function N.step(budget)
    if N.fileRecipes ~= nil then return false end
    local r = N.reading
    if r == nil then
        r = { items = {}, at = 1, recipes = {}, producers = {} }
        for _, item in ipairs(storeItems()) do
            if item.showInStore ~= false and isBuilding(item) then r.items[#r.items + 1] = item end
        end
        N.reading = r
    end
    local from = budget ~= nil and getTimeSec ~= nil and getTimeSec() or nil
    local last = math.min(#r.items, r.at + N.PER_FRAME - 1)
    while r.at <= last do
        local i, before = r.at, #r.recipes
        pcall(fromFile, r.items[i], r.recipes)
        if #r.recipes > before then r.producers[#r.producers + 1] = r.items[i] end
        r.at = i + 1
        if from ~= nil and (getTimeSec() - from) * 1000 >= budget then break end
    end
    if r.at <= #r.items then return true end
    N.fileRecipes, N.producers, N.reading = r.recipes, r.producers, nil
    return false
end

---Every frame of a player's game (never the dedicated server). Draws the page again if it was shown without the files.
function N.update(dt)
    if g_dedicatedServer ~= nil then return end
    if not N.isWarm then
        N.isWarm = N.warm(N.BUDGET_MS)
        return
    end
    if N.fileRecipes ~= nil then return end
    if not N.wanted then
        N.waited = (N.waited or 0) + (dt or 0)
        if N.waited < N.START_MS then return end
    end
    if not N.step(not N.wanted and N.BUDGET_MS or nil) and N.wanted and ServerRulesBoard.onClientState ~= nil then ServerRulesBoard.onClientState() end
end

---------------------------------------------------------------------------------------------------
-- all recipes

---Everything on the map and in the shop that can change the recipes, as one text
local function worldState(onMap, owned, items)
    local parts = {}
    for file, e in pairs(onMap) do parts[#parts + 1] = "m" .. file .. (e.owned and "+" or "-") .. tostring(e.name) end
    for file in pairs(owned) do parts[#parts + 1] = "o" .. file end
    for file, item in pairs(items) do parts[#parts + 1] = "s" .. file .. (forSale(item) and "+" or "-") end
    for i, item in ipairs(N.producers or {}) do
        if forSale(item) then parts[#parts + 1] = "p" .. i end
    end
    table.sort(parts)
    return table.concat(parts, "|")
end

local function gather(onMap, owned, items)
    local out, seen = {}, {}
    for _, x in ipairs(N.listed()) do
        local recipe = x.recipe
        local here, item = onMap[recipe.file], items[recipe.file]
        if item ~= nil and not forSale(item) and here == nil then item = nil end
        if not N.isLeftOut(x) and (item ~= nil or here ~= nil) then
            local e = { item = item, file = recipe.file, id = recipe.id, inputs = {}, outputs = {}, new = true,
                name = german() and recipe.de or recipe.en, building = here ~= nil and here.name or nil,
                owned = here ~= nil and here.owned == true }
            e.inputs, e.outputs = firsts(recipe.inputs), firsts(recipe.outputs)
            addOnce(out, seen, e)
        end
    end
    -- what the server hides now is not offered; its own buildings the farm still sees
    for _, e in ipairs(N.fileRecipes or {}) do
        e.owned = owned[e.file] == true
        if e.owned or forSale(e.item) then addOnce(out, seen, e) end
    end
    return out
end

---All recipes that can be built or stand on the map: { item?, name?, file, id?, inputs, outputs, new }
-- Until the files of the shop are read it holds only our own recipes. Looked at once a minute; the same list is returned
-- as long as nothing changed.
function N.allRecipes(farmId)
    local time, read = g_time or 0, N.fileRecipes ~= nil
    if not read and not N.quiet then N.wanted = true end        -- quiet: nobody looks, only the message after joining
    local c = N.uses
    if c ~= nil and (c.farmId ~= farmId or c.read ~= read) then c = nil end
    if c ~= nil and time >= c.time and time - c.time < N.CACHE_MS then return c.list end
    local onMap, owned = placed(farmId)
    local items = shopItems()
    local state = worldState(onMap, owned, items)
    if c ~= nil and c.state == state then
        c.time = time
        return c.list
    end
    local out = gather(onMap, owned, items)
    N.uses = { farmId = farmId, time = time, read = read, state = state, list = out }
    return out
end

---Name and price of the building of a recipe
function N.building(e)
    local name = e.item ~= nil and e.item.name ~= nil and itemName(e.item) or e.building or "?"
    return name, e.item ~= nil and tonumber(e.item.price) or 0
end

---Titles of goods; nil if the map does not know one of them
function N.titlesOf(names, without)
    local out = {}
    for _, name in ipairs(names) do
        if name ~= without then
            local g = good(name)
            if g == nil then return nil end
            out[#out + 1] = g.title
        end
    end
    return out
end

---The building lines of one recipe: name, price or "yours", what else it needs
function N.buildingRows(rows, e, others)
    local name, price = N.building(e)
    rows[#rows + 1] = { "row", name, e.owned and T("sr_recipe_owned") or price > 0 and money(price) or T("sr_recipe_onMap") }
    if #others > 0 then rows[#rows + 1] = { "row", T("sr_where_also"), table.concat(others, ", ") } end
end

---Is this one of the buildings of FS25_Hofmarke or one of our recipes?
function N.isOurs(e)
    return e.new == true or string.sub(tostring(e.id or ""), 1, 4) == "srx_" or string.find(e.file, "fs25_hofmarke/", 1, true) ~= nil
end

---"and %d more ...": one more has its own text
local function moreRow(rows, key, count)
    if count > 0 then rows[#rows + 1] = { "text", count == 1 and T(key .. "One") or T(key, count) } end
end

local function has(list, name)
    for _, n in ipairs(list) do
        if n == name then return true end
    end
    return false
end

---Puts one recipe into the block of a result. Buildings with the same name and price are one line.
local function addMaker(block, e, others, ours)
    local name, price = N.building(e)
    local key = name .. "|" .. price
    local b = block.buildings[key]
    if b == nil then
        b = { name = name, price = price, ways = {}, seen = {} }
        block.buildings[key], block.list[#block.list + 1] = b, b
    end
    b.owned = b.owned or e.owned
    b.ours = b.ours or ours
    block.new = block.new or e.new
    block.first = block.first or N.isOurs(e) or e.owned
    block.price = math.min(block.price, price > 0 and price or math.huge)
    local way = table.concat(others, ", ")
    if way == "" then
        b.alone = true
    elseif not b.seen[way] then
        b.seen[way] = true
        b.ways[#b.ways + 1] = { text = way, count = #others, nr = #b.ways }
    end
end

---The results of one good: "make" = what comes out of it, "get" = the good itself. A good that goes in is no result.
local function results(recipes, name, how)
    local blocks, byGood, ours = {}, {}, {}
    for _, e in ipairs(recipes) do
        if N.isOurs(e) then ours[e.file] = true end
    end
    for _, e in ipairs(recipes) do
        local made = {}
        if how == "make" then
            if has(e.inputs, name) then
                for _, out in ipairs(e.outputs) do
                    if not has(e.inputs, out) then made[#made + 1] = out end
                end
            end
        elseif has(e.outputs, name) and not has(e.inputs, name) then
            made[1] = name
        end
        local others = #made > 0 and N.titlesOf(e.inputs, how == "make" and name or nil) or nil
        for _, out in ipairs(others ~= nil and made or {}) do
            local g = good(out)
            if g ~= nil then
                local block = byGood[out]
                if block == nil then
                    block = { title = g.title, price = math.huge, buildings = {}, list = {} }
                    byGood[out], blocks[#blocks + 1] = block, block
                end
                addMaker(block, e, others, ours[e.file] == true)
            end
        end
    end
    return blocks
end

---Owned buildings first, then ours, then by price
local function byChoice(a, b)
    if (a.owned == true) ~= (b.owned == true) then return a.owned == true end
    if (a.ours == true) ~= (b.ours == true) then return a.ours == true end
    local x, y = a.price > 0 and a.price or math.huge, b.price > 0 and b.price or math.huge
    if x ~= y then return x < y end
    return a.name < b.name
end

---Results with our recipes or buildings (or one of the farm) first, then by the cheapest building
local function byResult(a, b)
    if (a.first == true) ~= (b.first == true) then return a.first == true end
    if a.price ~= b.price then return a.price < b.price end
    return a.title < b.title
end

local function blockRows(rows, block, most, moreKey)
    rows[#rows + 1] = { "header", (block.new and "+ " or "") .. block.title, "", "" }
    table.sort(block.list, byChoice)
    for i = 1, math.min(#block.list, most) do
        local b = block.list[i]
        rows[#rows + 1] = { "row", b.name, b.owned and T("sr_where_have") or b.price > 0 and money(b.price) or T("sr_recipe_onMap") }
        for w = 1, b.alone and 0 or math.min(#b.ways, N.MAX_WAYS) do
            if w == 1 then      -- the way with the fewest other goods first
                table.sort(b.ways, function(x, y) if x.count ~= y.count then return x.count < y.count end return x.nr < y.nr end)
            end
            rows[#rows + 1] = { "row", T(w == 1 and "sr_where_also" or "sr_where_or"), b.ways[w].text }
        end
        if not b.alone then moreRow(rows, "sr_where_moreWays", #b.ways - N.MAX_WAYS) end
    end
    moreRow(rows, moreKey, #block.list - most)
end

---Rows for one good, one block per result. how: "make" = what takes it, "get" = what gives it. nil = nothing
function N.usesRows(recipes, name, how)
    local blocks, rows = results(recipes, name, how), {}
    table.sort(blocks, byResult)
    for i = 1, math.min(#blocks, N.MAX_RESULTS) do
        if how == "make" then
            blockRows(rows, blocks[i], N.MAX_MAKERS, "sr_where_moreBuildings")
        else
            blockRows(rows, blocks[i], N.MAX_GETTERS, "sr_where_more")
        end
    end
    moreRow(rows, "sr_where_moreGoods", #blocks - N.MAX_RESULTS)
    return #rows > 0 and rows or nil
end

local FOLD = { ["\195\132"] = "\195\164", ["\195\150"] = "\195\182", ["\195\156"] = "\195\188" }

---Lower case, umlauts included. Only ASCII letters go through string.lower: it may break the bytes of umlauts
function N.fold(text)
    local ascii = string.gsub(tostring(text or ""), "[A-Z]", string.lower)
    return (string.gsub(ascii, "\195[\132\150\156]", FOLD))
end

---Goods the search text means: exact hits first, then by title; at most MAX_HITS
function N.hits(recipes, query, how)
    local q, found, list = N.fold(query), {}, {}
    for _, e in ipairs(recipes) do
        for _, name in ipairs(how == "make" and e.inputs or e.outputs) do
            if not found[name] then
                found[name] = true
                local g = good(name)
                if g ~= nil and string.find(N.fold(g.title), q, 1, true) ~= nil then
                    list[#list + 1] = { name = name, title = g.title, exact = N.fold(g.title) == q }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.exact ~= b.exact then return a.exact end
        return a.title < b.title
    end)
    while #list > N.MAX_HITS do table.remove(list) end
    return list
end

function N.search(text)
    text = string.match(text or "", "^%s*(.-)%s*$")
    N.query = text ~= "" and text or nil
    if ServerRulesBoard.onClientState ~= nil then ServerRulesBoard.onClientState() end
end

function N.ask()
    if TextInputDialog == nil then return end
    TextInputDialog.show(function(text, ok)
        if ok then N.search(text) end
    end, nil, "", T("sr_where_prompt"), T("sr_where_prompt"), 30, T("sr_where_button"))
end

local function whereList(farmId)
    local recipes = N.allRecipes(farmId)
    local search = { id = "where", text = T("sr_where_button"), run = N.ask }
    local out = { { key = "wo:?", title = T("sr_where_search"), status = "", rows = { { "text", T("sr_where_help") } }, buttons = { search } } }
    local done = {}
    local function add(name, how, title)
        local rows = not done[how .. name] and N.usesRows(recipes, name, how) or nil
        if rows == nil then return false end
        done[how .. name] = true
        out[#out + 1] = { key = "wo:" .. how .. ":" .. name, title = title, status = T("sr_where_" .. how), rows = rows, buttons = { search } }
        return true
    end
    if N.query ~= nil then
        local found = false
        for _, how in ipairs({ "make", "get" }) do
            for _, hit in ipairs(N.hits(recipes, N.query, how)) do found = add(hit.name, how, hit.title) or found end
        end
        if not found then out[1].status = T("sr_where_none") end
    end
    local have, stocked = N.stock(farmId), {}
    for name, level in pairs(have) do
        if level >= N.HAVE_MIN and good(name) ~= nil then stocked[#stocked + 1] = name end
    end
    table.sort(stocked, function(a, b) if have[a] ~= have[b] then return have[a] > have[b] end return a < b end)
    local shown = 0
    for _, name in ipairs(stocked) do
        if shown >= N.MAX_WARES then break end
        if add(name, "make", good(name).title) then shown = shown + 1 end
    end
    return out
end

---Entries of the group "where is it" (empty on the dedicated server, without a farm and on any error)
function N.whereEntries(farmId)
    if g_dedicatedServer ~= nil or ServerRulesRecipes == nil or farmId == nil or farmId == 0 then return {} end
    local ok, list = pcall(whereList, farmId)
    if ok then return list end
    if not N.warnedWhere then
        N.warnedWhere = true
        ServerRules.log("Unser Hof: Wo gibt es das: %s", tostring(list))
    end
    return {}
end
