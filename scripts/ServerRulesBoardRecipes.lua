-- FS25_ServerRules - "Unser Hof": which buildings have the new recipes (players' PCs only, display only).
-- Worked out only while the page is open and kept for a minute. Nothing is sent or saved.

ServerRulesBoardRecipes = { CACHE_MS = 60000 }
local N = ServerRulesBoardRecipes

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

local function lower(file) return string.lower((string.gsub(tostring(file or ""), "\\", "/"))) end

local function money(value)
    value = math.floor(value + 0.5)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        local ok, text = pcall(g_i18n.formatMoney, g_i18n, value, 0, true, true)
        if ok and type(text) == "string" then return text end
    end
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

---Buildings on the map: recipe file -> { name, owned, ids of own buildings }
local function placed(farmId)
    local found = {}
    local m = g_currentMission
    for _, placeable in pairs(m ~= nil and m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
        pcall(function()
            local recipes = ServerRulesRecipes.getForFile(placeable.configFileName)
            if #recipes == 0 then return end
            local owner = placeable.getOwnerFarmId ~= nil and placeable:getOwnerFarmId() or placeable.ownerFarmId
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
    return found
end

---Store items of the buildings: recipe file -> item
local function shopItems()
    local found = {}
    for _, item in ipairs(g_storeManager ~= nil and g_storeManager:getItems() or {}) do
        pcall(function()
            for _, recipe in ipairs(ServerRulesRecipes.getForFile(item.xmlFilename)) do
                found[recipe.file] = found[recipe.file] or item
            end
        end)
    end
    return found
end

local function forSale(item)
    if item == nil or item.showInStore == false then return false end
    return not (ServerRulesHidden ~= nil and ServerRulesHidden.isHidden(item))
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
    local german = (g_languageShort or g_languageShortName) == "de"
    local byFile, list = {}, {}
    for _, recipe in ipairs(ServerRulesRecipes.LIST or {}) do
        local file = recipe.file
        local here, item = onMap[file], items[file]
        local left = ServerRulesRecipes.skipped[recipe.id] ~= nil and ServerRulesRecipes.added[recipe.id] == nil
        local inputs, outputs = goods(recipe.inputs), goods(recipe.outputs)
        if not left and inputs ~= nil and outputs ~= nil and (here ~= nil or forSale(item)) then
            local e = byFile[file]
            if e == nil then
                local name = item ~= nil and item.name ~= nil and tostring(item.name) or here ~= nil and here.name or nil
                if name ~= nil then
                    e = { file = file, name = name, recipes = {}, ids = here ~= nil and here.ids or {},
                        rank = here == nil and 3 or here.owned and 1 or 2, price = item ~= nil and tonumber(item.price) or 0 }
                    byFile[file] = e
                    list[#list + 1] = e
                end
            end
            if e ~= nil then
                e.recipes[#e.recipes + 1] = { name = german and recipe.de or recipe.en, inputs = inputs, outputs = outputs }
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

---Where a product goes: buildings that need it for a new recipe, else the best buyer
local function saleRows(rows, out, several, users)
    local label = several and T("sr_recipe_sellOf", out.title) or T("sr_recipe_sell")
    if users[out.name] ~= nil then
        rows[#rows + 1] = { "row", several and T("sr_recipe_furtherOf", out.title) or T("sr_recipe_further"), table.concat(users[out.name], ", ") }
    elseif out.direct then
        rows[#rows + 1] = { "row", label, T("sr_recipe_direct") }
    else
        local name, price = N.bestBuyer(out.index)
        if name == false then
            rows[#rows + 1] = { "row", label, T("sr_recipe_nobody") }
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

local function entries(list)
    local users = {}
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
        local rows, names = {}, {}
        for _, r in ipairs(e.recipes) do
            names[#names + 1] = r.name
            rows[#rows + 1] = { "header", r.name, "", "" }
            rows[#rows + 1] = { "row", T("sr_recipe_in"), titles(r.inputs) }
            rows[#rows + 1] = { "row", T("sr_recipe_out"), titles(r.outputs) }
            for _, o in ipairs(r.outputs) do pcall(saleRows, rows, o, #r.outputs > 1, users) end
        end
        local status, c = T("sr_recipe_buy", money(e.price)), nil
        if e.rank == 1 then status, c = T("sr_recipe_owned"), "good"
        elseif e.rank == 2 then status = T("sr_recipe_onMap") end
        out[#out + 1] = { key = "rz:" .. e.file, title = e.name, status = status, color = c, rows = rows, ids = e.ids,
            recipeNames = table.concat(names, ", ") }
    end
    return out
end

---The entries of the group "new recipes" for a farm (empty on the dedicated server and on any error)
function N.entries(farmId)
    if g_dedicatedServer ~= nil or ServerRulesRecipes == nil or farmId == nil then return {} end
    local time, c = g_time, N.cache
    if c ~= nil and c.farmId == farmId and time ~= nil and time >= c.time and time - c.time < N.CACHE_MS then
        return c.list
    end
    local ok, list = pcall(function() return entries(build(farmId)) end)
    if not ok then
        if not N.warned then
            N.warned = true
            ServerRules.log("Unser Hof: Neue Rezepte: %s", tostring(list))
        end
        list = {}
    end
    N.cache = { farmId = farmId, time = time or 0, list = list }
    return list
end

---"A, B": the new recipes of the own building with this id, nil = none
function N.namesFor(list, id)
    for _, e in ipairs(list) do
        if e.ids[tostring(id)] then return e.recipeNames end
    end
    return nil
end
