-- FS25_ServerRules - which buildings have new recipes (0.24.0)
--
-- Marks them in the build menu: brand "Hofmarke" where the building has no maker of its own, " +Rezepte" behind the name,
-- a first line "Neu hier: ..." under the tile and an extra tab "Hofmarke" that shows all of them together.
--
-- Only the store items of the running game change, nothing is sent or saved: server and players build the marks from the same
-- recipe list. The changes are taken back before the prices of the server are applied again (ServerRulesPrices.resetAll).

ServerRulesMarks = {
    BRAND = "HOFMARKE",
    OWN = "fs25_hofmarke/placeables/",       -- our own buildings: brand only, name and text come from their XML
    CATEGORY = "production",
    TAB = "SRHOFMARKE",
    TAB_ICON = "gui/tabHofmarke.dds",
    NAME_MAX = 28,                           -- longer names only get " +"
    TEXT_MAX = 80,                           -- the line under the tile
    orig = {},                               -- store item -> {name, functions, brandIndex} before marking
    MOD_DIR = g_currentModDirectory
}
local M = ServerRulesMarks

-- characters of a UTF-8 text (umlauts count once)
local function length(text)
    local _, n = string.gsub(text, "[^\128-\191]", "")
    return n
end

local function german()
    return (g_languageShort or g_languageShortName) == "de"
end

function M.isOwn(item)
    local file = string.lower((string.gsub(item ~= nil and item.xmlFilename or "", "\\", "/")))
    return string.find(file, M.OWN, 1, true) ~= nil
end

---Recipes of this building that the game really has (none for items without a building file)
function M.recipesOf(item)
    local out, R = {}, ServerRulesRecipes
    if item == nil or StoreSpecies ~= nil and item.species ~= StoreSpecies.PLACEABLE then
        return out
    end
    for _, recipe in ipairs(R.getAllForFile(item.xmlFilename)) do
        if R.isLoaded(recipe) then
            out[#out + 1] = recipe
        end
    end
    return out
end

---The brand the game knows, not ours (price and purchase rules by brand)
function M.originalBrand(item)
    local o = M.orig[item]
    if o ~= nil then
        return o.brandIndex
    end
    return item.brandIndex
end

---The name without " +Rezepte"
function M.originalName(item)
    local o = M.orig[item]
    if o ~= nil then
        return o.name
    end
    return item.name
end

function M.restore()
    for item, o in pairs(M.orig) do
        item.name, item.functions, item.brandIndex = o.name, o.functions, o.brandIndex
    end
    M.orig = {}
end

-- index of a brand, nil if the game does not know it (getBrandIndexByName would answer "LIZARD" and warn)
local function brandIndex(name)
    if g_brandManager.nameToIndex ~= nil then
        return g_brandManager.nameToIndex[name]
    end
    local index = g_brandManager:getBrandIndexByName(name)
    local brand = index ~= nil and g_brandManager:getBrandByIndex(index) or nil
    return brand ~= nil and brand.name == name and index or nil
end

local function markText(recipes)
    local names, seen = {}, {}
    for _, recipe in ipairs(recipes) do
        local name = german() and recipe.de or recipe.en
        if not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    local function build(shown)
        local text = string.format(g_i18n:getText("sr_mark_line"), table.concat(names, ", ", 1, shown))
        if #names > shown then
            text = text .. " " .. string.format(g_i18n:getText("sr_mark_more"), #names - shown)
        end
        return text .. "."         -- the game writes the building's own text right behind it
    end
    local text = build(math.min(2, #names))
    if length(text) > M.TEXT_MAX then
        text = build(1)
    end
    return text
end

local function markItem(item, own, none)
    local isOwn = M.isOwn(item)
    local recipes = not isOwn and M.recipesOf(item) or {}
    if #recipes == 0 and not (isOwn and own ~= nil) then
        return false
    end
    local o = {name = item.name, functions = item.functions, brandIndex = item.brandIndex}
    if isOwn then
        -- the game may have read the building before the brand was known
        item.brandIndex = own
    else
        local functions = {markText(recipes)}       -- own table, the one of the game stays as it is
        for _, f in ipairs(o.functions or {}) do
            functions[#functions + 1] = f
        end
        local name = tostring(o.name)
        item.name = name .. (length(name) <= M.NAME_MAX and g_i18n:getText("sr_mark_suffix") or " +")
        item.functions = functions
        if own ~= nil and (o.brandIndex == nil or o.brandIndex == none) then
            item.brandIndex = own
        end
    end
    M.orig[item] = o
    return true
end

---Marks all buildings with new recipes. Calling it again never stacks. @return number of marked items
function M.apply()
    M.restore()
    if g_storeManager == nil or g_brandManager == nil then
        return 0
    end
    if g_dedicatedServer == nil then
        ServerRulesHidden.protect("Bau-Reiter", M.ensureTab)
    end
    local own, none = brandIndex(M.BRAND), brandIndex("NONE")
    local n, problem = 0, nil
    for _, item in ipairs(g_storeManager:getItems()) do
        local ok, result = pcall(markItem, item, own, none)
        if not ok then
            problem = problem or tostring(result)
        elseif result then
            n = n + 1
        end
    end
    if problem ~= nil then
        ServerRules.log("Warnung: Kennzeichnung: %s", problem)
    end
    if n ~= M.count then
        M.count = n
        ServerRules.log("Kennzeichnung: %d Gebaeude mit neuen Rezepten%s", n, own == nil and " (Marke HOFMARKE fehlt)" or "")
    end
    return n
end

---------------------------------------------------------------------------------------------------
-- build menu (players): an extra tab, the buildings stay where they were as well

function M.ensureTab()
    local sm = g_storeManager
    if sm == nil or sm.getConstructionCategoryByName == nil or sm:getConstructionCategoryByName(M.CATEGORY) == nil then
        return
    end
    if sm:getConstructionTabByName(M.TAB, M.CATEGORY) == nil then
        sm:addConstructionTab(M.CATEGORY, M.TAB, g_i18n:getText("sr_mark_tab"), M.TAB_ICON,
            GuiUtils.getUVs({0, 0, 512, 512}, {512, 512}), M.MOD_DIR)
    end
end

---Puts the tiles of our own buildings and of those with new recipes into the extra tab: our own first, then cheapest first
function M.fillTab(screen)
    local sm = g_storeManager
    if sm == nil or sm.getConstructionCategoryByName == nil then
        return
    end
    local category = sm:getConstructionCategoryByName(M.CATEGORY)
    local tab = sm:getConstructionTabByName(M.TAB, M.CATEGORY)
    local tiles = screen.items
    if category == nil or tab == nil or tiles == nil or tiles[category.index] == nil then
        return
    end
    local mine, seen = {}, {}
    for _, tabs in pairs(tiles) do
        for _, list in pairs(tabs) do
            for _, tile in ipairs(list) do
                local item = tile.storeItem
                if item ~= nil and not seen[item] then
                    seen[item] = true
                    local hidden = ServerRulesHidden ~= nil and ServerRulesHidden.isHidden(item)
                    if not hidden and (M.isOwn(item) or #M.recipesOf(item) > 0) then
                        mine[#mine + 1] = tile
                    end
                end
            end
        end
    end
    table.sort(mine, function(a, b)
        local oa, ob = M.isOwn(a.storeItem), M.isOwn(b.storeItem)
        if oa ~= ob then
            return oa
        end
        local pa, pb = a.storeItem.price or 0, b.storeItem.price or 0
        if pa ~= pb then
            return pa < pb
        end
        return tostring(a.storeItem.xmlFilename) < tostring(b.storeItem.xmlFilename)
    end)
    tiles[category.index][tab.index] = mine
end

function M.installBuildMenu()
    if M.installed or g_dedicatedServer ~= nil or ConstructionScreen == nil or ConstructionScreen.rebuildData == nil then
        return
    end
    M.installed = true
    ConstructionScreen.rebuildData = Utils.overwrittenFunction(ConstructionScreen.rebuildData, function(self, superFunc, ...)
        ServerRulesHidden.protect("Bau-Reiter", M.ensureTab)
        local result = superFunc(self, ...)
        ServerRulesHidden.protect("Bau-Reiter", M.fillTab, self)
        return result
    end)
end
