-- FS25_ServerRules - find a building in the build menu (0.30.1)
--
-- The tiles of the build menu show a picture and a price, no name, and the factories alone fill dozens of rows. This adds
--   * the name on every tile,
--   * a button at the bottom and a key (Ctrl+F, "find building") that asks for a word and shows the hits in an extra tab. A hit is a building with that
--     name, with that price, one that makes or needs such goods, or one from a mod or maker of that name.
-- Without a search the tab lists all factories by name.
--
-- Players only. Nothing is sent, saved or changed in the shop: the tab holds the same tiles the game built for its own tabs.

ServerRulesFind = {
    CATEGORY = "production",
    FACTORIES = "factories",
    TAB = "SRSUCHE",
    TAB_ICON = "gui/tabSuche.dds",
    MAX_INPUT = 40,
    TEXT_SIZE = 0.88,       -- name on a tile, compared with the price
    query = nil,
    MOD_DIR = g_currentModDirectory
}
local S = ServerRulesFind

local function T(key, ...)
    local text = g_i18n:getText(key)
    return select("#", ...) > 0 and string.format(text, ...) or text
end

local function protect(...)
    return ServerRulesHidden.protect(...)
end

local function fold(text)
    return ServerRulesBoardRecipes.fold(text)
end

local function cleanPath(file)
    return string.lower((string.gsub(file or "", "\\", "/")))
end

---------------------------------------------------------------------------------------------------
-- what a search finds

---Name as the shop shows it ("Wollprodukte Produktion (mittel)"), without our mark "+Rezepte"
function S.nameOf(item)
    return tostring(ServerRulesMarks.originalName(item) or "?")
end

---Goods of every building file: path -> {makes = text, needs = text}, folded
function S.goodsByFile(farmId)
    local out = {}
    local ok, recipes = pcall(ServerRulesBoardRecipes.allRecipes, farmId)
    if not ok then
        return out
    end
    local function titles(list)
        local names = {}
        for _, name in ipairs(list or {}) do
            local ft = g_fillTypeManager:getFillTypeByName(name)
            if ft ~= nil and ft.title ~= nil then
                names[#names + 1] = fold(ft.title)
            end
        end
        return table.concat(names, "|")
    end
    for _, recipe in ipairs(recipes) do
        local file = cleanPath(recipe.item ~= nil and recipe.item.xmlFilename or recipe.file)
        local e = out[file] or {makes = "", needs = ""}
        out[file] = e
        e.makes = e.makes .. "|" .. titles(recipe.outputs) .. "|" .. fold(recipe.name or "")
        e.needs = e.needs .. "|" .. titles(recipe.inputs)
    end
    return out
end

-- name of the mod and of the maker
local function originOf(item)
    local parts = {}
    local brand = g_brandManager ~= nil and g_brandManager:getBrandByIndex(item.brandIndex or -1) or nil
    if brand ~= nil and brand.title ~= nil and brand.name ~= "NONE" and brand.name ~= "LIZARD" then
        parts[#parts + 1] = fold(brand.title)
    end
    local mod = item.customEnvironment ~= nil and g_modManager ~= nil and g_modManager:getModByName(item.customEnvironment) or nil
    if mod ~= nil and mod.title ~= nil then
        parts[#parts + 1] = fold(mod.title)
    end
    return table.concat(parts, "|")
end

local function has(text, word)
    return string.find(text, word, 1, true) ~= nil
end

---How well a building fits: 1 is best, nil = not at all
function S.rank(item, words, whole, price, goods)
    if price ~= nil and math.floor((item.price or 0) + 0.5) == price then
        return 1
    end
    local name = fold(S.nameOf(item))
    if has(name, whole) then
        return name == whole and 1 or 2
    end
    local texts = {name, goods ~= nil and goods.makes or "", goods ~= nil and goods.needs or "", originOf(item)}
    local worst = 0
    for _, word in ipairs(words) do
        local found
        for i, text in ipairs(texts) do
            if has(text, word) then
                found = i
                break
            end
        end
        if found == nil then
            return nil
        end
        worst = math.max(worst, found)
    end
    return worst + 2
end

-- every tile of a building once; our own extra tabs hold copies
local function allTiles(tiles)
    local list, seen = {}, {}
    for _, tabs in pairs(tiles or {}) do
        for _, tab in pairs(tabs) do
            for _, tile in ipairs(tab) do
                local item = tile.storeItem
                if item ~= nil and not seen[item] and not ServerRulesHidden.isHidden(item) then
                    seen[item] = true
                    list[#list + 1] = tile
                end
            end
        end
    end
    return list
end

---The number in "78.000", "78000 EUR" or "78 000"; nil if the text is no price
function S.priceIn(text)
    local digits = string.gsub(string.gsub(text, "[%. ']", ""), "\226\130\172", "")
    digits = string.match(string.lower(digits), "^(%d+)e?u?r?o?$")
    return digits ~= nil and #digits >= 3 and tonumber(digits) or nil
end

---Tiles that fit the text, best first
function S.search(tiles, text, farmId)
    local whole = string.match(fold(text), "^%s*(.-)%s*$")
    local words = {}
    for word in string.gmatch(whole, "%S+") do
        words[#words + 1] = word
    end
    if #words == 0 then
        return {}
    end
    local price, goods, hits = S.priceIn(whole), S.goodsByFile(farmId), {}
    for _, tile in ipairs(allTiles(tiles)) do
        local item = tile.storeItem
        local rank = S.rank(item, words, whole, price, goods[cleanPath(item.xmlFilename)])
        if rank ~= nil then
            hits[#hits + 1] = {tile = tile, rank = rank, name = fold(S.nameOf(item))}
        end
    end
    table.sort(hits, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return tostring(a.tile.storeItem.xmlFilename) < tostring(b.tile.storeItem.xmlFilename)
    end)
    local out = {}
    for i, hit in ipairs(hits) do
        out[i] = hit.tile
    end
    return out
end

---------------------------------------------------------------------------------------------------
-- the extra tab

local function places()
    local sm = g_storeManager
    if sm == nil or sm.getConstructionCategoryByName == nil then
        return nil
    end
    return sm:getConstructionCategoryByName(S.CATEGORY), sm:getConstructionTabByName(S.TAB, S.CATEGORY),
        sm:getConstructionTabByName(S.FACTORIES, S.CATEGORY)
end

function S.ensureTab()
    local category, tab = places()
    if category ~= nil and tab == nil then
        g_storeManager:addConstructionTab(S.CATEGORY, S.TAB, T("sr_find_tab"), S.TAB_ICON,
            GuiUtils.getUVs({0, 0, 512, 512}, {512, 512}), S.MOD_DIR)
    end
end

function S.fillTab(screen)
    local category, tab, factories = places()
    local tabs = category ~= nil and screen.items ~= nil and screen.items[category.index] or nil
    if tabs == nil or tab == nil then
        return
    end
    tabs[tab.index] = {}        -- the last result is no source
    if S.query ~= nil then
        tabs[tab.index] = S.search(screen.items, S.query, g_currentMission:getFarmId())
        if #tabs[tab.index] > 0 then
            return
        end
        S.query = nil
    end
    local list = {}
    for _, tile in ipairs(factories ~= nil and tabs[factories.index] or {}) do
        if tile.storeItem ~= nil then
            list[#list + 1] = tile
        end
    end
    table.sort(list, function(a, b)
        local na, nb = fold(S.nameOf(a.storeItem)), fold(S.nameOf(b.storeItem))
        if na ~= nb then
            return na < nb
        end
        return tostring(a.storeItem.xmlFilename) < tostring(b.storeItem.xmlFilename)
    end)
    tabs[tab.index] = list
end

---Shows the hits for this text (without one all factories), or says that there are none
function S.show(screen, text)
    text = string.match(text or "", "^%s*(.-)%s*$")
    S.query = text ~= "" and text or nil            -- nothing typed: back to the list of all factories
    S.fillTab(screen)
    if text ~= "" and S.query == nil then
        if screen.itemList ~= nil then
            screen.itemList:reloadData()
        end
        InfoDialog.show(T("sr_find_none", text))
        return
    end
    local category, tab = places()
    if screen.currentCategory == category.index and screen.currentTab ~= tab.index then
        -- the game ignores the tab as long as the category stays the same
        screen:setCurrentCategory(category.index == 1 and 2 or 1, 1)
    end
    screen:setCurrentCategory(category.index, tab.index)
    if screen.itemList ~= nil then
        screen.itemList:reloadData()
        screen.itemList:setSelectedIndex(1)
    end
end

function S.ask()
    local screen = S.screen
    if screen == nil or screen.isOpen ~= true or TextInputDialog == nil then
        return
    end
    TextInputDialog.show(function(text, ok)
        if ok and screen.isOpen == true then
            protect("Suche", S.show, screen, text)
        end
    end, nil, "", T("sr_find_prompt"), T("sr_find_prompt"), S.MAX_INPUT, T("sr_find_button"))
end

---------------------------------------------------------------------------------------------------
-- names on the tiles

-- text line of a tile, made once per tile from the price line of the game
local function nameLine(cell)
    if cell.srNameLine == nil then
        local price = cell.getAttribute ~= nil and cell:getAttribute("price") or nil
        if price == nil or price.clone == nil or price.setText == nil then
            return nil
        end
        cell.srNameLine = S.makeLine(cell, price)
    end
    return cell.srNameLine
end

---Top of the tile, above the picture: small, up to three lines, the game cuts the rest. Colours of a selected tile as the price
function S.makeLine(cell, price)
    local line = price:clone(cell, false, true)
    line.name = "srName"
    line.thinLineProtection = false
    line.textBold = false
    line.defaultTextSize = price.defaultTextSize * S.TEXT_SIZE
    line.textMinSize = 0
    line.textMaxNumLines = 3
    line.textLineHeightScale = 1
    line.textAutoWidth = false
    line.textLayoutMode = TextElement.LAYOUT_MODE.TRUNCATE
    line.textVerticalAlignment = TextElement.VERTICAL_ALIGNMENT.TOP
    line.textColor = {0.85, 0.85, 0.85, 1}
    line.textHighlightedColor = {1, 1, 1, 1}
    line.anchors = {0.5, 0.5, 1, 1}
    line.pivot = {0.5, 1}
    line:setSize(cell.absSize[1] * 0.88, line.defaultTextSize * 3.3)
    line:setPosition(price.position[1], -cell.absSize[2] * 0.03)
    return line
end

function S.writeName(screen, list, _, index, cell)
    if list ~= screen.itemList or cell == nil then
        return
    end
    local tabs = screen.items[screen.currentCategory]
    local tab = tabs ~= nil and tabs[screen.currentTab] or nil
    local tile = tab ~= nil and tab[index] or nil
    local line = nameLine(cell)
    if line ~= nil then
        line:setText(tile ~= nil and tile.storeItem ~= nil and S.nameOf(tile.storeItem) or "")
    end
end

---------------------------------------------------------------------------------------------------

---The button row at the bottom: a copy of "back" with our text and key, so the mouse reaches the search as well
function S.addButton(screen)
    local back = screen.buttonBack
    if screen.srFindButton ~= nil or back == nil or back.parent == nil or back.clone == nil then
        return
    end
    local button = back:clone(back.parent)
    screen.srFindButton = button
    button.name, button.id = "srFindButton", nil
    button.inputActionName = InputAction.SERVERRULES_FIND ~= nil and "SERVERRULES_FIND" or nil    -- never the key of "back"
    button.onClickCallback = function()
        protect("Suche im Baumenue", S.ask)
    end
    button:setText(T("input_SERVERRULES_FIND"))
    button:setDisabled(false)
    button:setVisible(true)
    if back.parent.invalidateLayout ~= nil then
        back.parent:invalidateLayout()
    end
end

---Key and button. The game keeps onOpen and onClose of its screens from before the mods are loaded (GuiElement:addCallback), hooks
---on them never run. rebuildData runs on every opening, after the screen has set its own key context; a closed screen is left alone.
function S.onBuilt(screen)
    if screen.isOpen ~= true then
        return
    end
    S.screen = screen
    protect("Suche im Baumenue, Knopf", S.addButton, screen)
    if InputAction.SERVERRULES_FIND == nil then
        return
    end
    if S.event ~= nil then
        g_inputBinding:removeActionEvent(S.event)
        S.event = nil
    end
    local _, id = g_inputBinding:registerActionEvent(InputAction.SERVERRULES_FIND, S, S.ask, false, true, false, true)
    if id ~= nil and id ~= "" then
        S.event = id
        g_inputBinding:setActionEventText(id, T("input_SERVERRULES_FIND"))
        g_inputBinding:setActionEventTextPriority(id, GS_PRIO_VERY_HIGH)
        g_inputBinding:setActionEventTextVisibility(id, true)
    end
end

function S.installHooks()
    if g_dedicatedServer == nil then
        S.hook()
    end
end

function S.hook()
    local C = ConstructionScreen
    if S.installed or C == nil or C.rebuildData == nil then
        return
    end
    S.installed = true
    C.rebuildData = Utils.overwrittenFunction(C.rebuildData, function(screen, superFunc, ...)
        protect("Suche im Baumenue", S.ensureTab)
        local result = superFunc(screen, ...)
        protect("Suche im Baumenue", S.fillTab, screen)
        protect("Suche im Baumenue, Taste", S.onBuilt, screen)
        return result
    end)
    if C.populateCellForItemInSection ~= nil then
        C.populateCellForItemInSection = Utils.appendedFunction(C.populateCellForItemInSection, function(...)
            protect("Namen im Baumenue", S.writeName, ...)
        end)
    end
end
