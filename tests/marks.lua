-- Marks of the buildings with new recipes (ServerRulesMarks)
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local M, R, P = ServerRulesMarks, ServerRulesRecipes, ServerRulesPrices

local alt = {store = g_storeManager, brand = g_brandManager, i18n = g_i18n, ft = g_fillTypeManager, species = StoreSpecies,
    lang = g_languageShortName, list = R.LIST, own = R.OWN, added = R.added, skipped = R.skipped, screen = ConstructionScreen,
    gui = GuiUtils, server = g_server, dedi = g_dedicatedServer, installed = M.installed}

StoreSpecies = {VEHICLE = 1, PLACEABLE = 2, HANDTOOL = 3}
g_languageShortName = "de"
g_dedicatedServer = nil
local TEXTS = {sr_mark_line = "Neu hier: %s", sr_mark_more = "(und %d weitere)", sr_mark_tab = "Hofmarke", sr_mark_suffix = " +Rezepte"}
g_i18n = {getText = function(_, k) return TEXTS[k] or k end}
local BRANDS = {"LIZARD", "NONE", "FLIEGL", "HOFMARKE"}
g_brandManager = {nameToIndex = {LIZARD = 1, NONE = 2, FLIEGL = 3, HOFMARKE = 4},
    getBrandByIndex = function(_, i) return BRANDS[i] ~= nil and {name = BRANDS[i]} or nil end}
local UNKNOWN = {UNOBTAINIUM = true}
g_fillTypeManager = {getFillTypeByName = function(_, n) if not UNKNOWN[n] then return {name = n} end end}
GuiUtils = {getUVs = function(uvs) return uvs end}

local function recipe(id, file, de, good)
    return {id = id, file = file, de = de, en = "en " .. de, cycles = 1, costs = 1, inputs = {{good or "STRAW", 1, 10, "bulk"}}, outputs = {{"BOARDS", 1, 10, "pallet"}}}
end
R.LIST = {
    recipe("srx_m1", "base/sawmill.xml", "Bretter vom Hof"), recipe("srx_m2", "base/sawmill.xml", "Holzkohle vom Hof"),
    recipe("srx_m3", "base/sawmill.xml", "Pellets"), recipe("srx_m4", "fs25_x/carpenter.xml", "Tisch mit Steinplatte"),
    recipe("srx_m5", "base/nothing.xml", "Fehlt", "UNOBTAINIUM"),
    recipe("srx_m6", "base/oil.xml", "Ein sehr langer Rezeptname mit ganz vielen Zeichen Nummer eins"),
    recipe("srx_m7", "base/oil.xml", "Noch ein sehr langer Rezeptname mit ganz vielen Zeichen Nummer zwei"),
    recipe("srx_m8", "base/refused.xml", "Abgelehnt")
}
R.OWN = {recipe("srx_hm_x", "fs25_hofmarke/placeables/hofkueche.xml", "Mehl von der Handmühle")}
R.added, R.skipped = {}, {}

local function item(file, name, price, brand, species)
    return {xmlFilename = file, name = name, price = price, dailyUpkeep = 1, brandIndex = brand, species = species or 2, showInStore = true}
end
local saw = item("data/base/sawmill.xml", "Sägewerk", 100, 2)
local carp = item("C:\\mods\\FS25_X\\carpenter.xml", "Schreinerei", 80, 3)
local nothing = item("data/base/nothing.xml", "Leer", 90, 2)
local oil = item("data/base/oil.xml", "Ölmühle mit einem richtig langen Namen", 70, nil)
local refused = item("data/base/refused.xml", "Abgelehnt", 60, 2)
local kitchen = item("C:/mods/FS25_Hofmarke/placeables/hofkueche.xml", "Hofküche", 45, 2)
local shop = item("C:/mods/FS25_Hofmarke/placeables/hofladen.xml", "Hofladen", 60, 1)
local pallet = item("C:/mods/FS25_Hofmarke/pallets/flour.xml", "Palette", 1, 2, 1)
local plain = item("data/base/barn.xml", "Scheune", 50, 2)
local OLD_FUNCTIONS = {"Sägt Bretter."}
saw.functions = OLD_FUNCTIONS
local all = {saw, carp, nothing, oil, refused, kitchen, shop, pallet, plain}
local tabs = {}
local category = {index = 1, tabs = tabs}
local function tabByName(name)
    for _, t in ipairs(tabs) do if t.name == name then return t end end
end
tabs[1] = {name = "FACTORIES", index = 1}
g_storeManager = {
    getItems = function() return all end,
    getConstructionCategoryByName = function(_, n) if string.upper(n) == "PRODUCTION" then return category end end,
    getConstructionTabByName = function(_, n) return tabByName(string.upper(n)) end,
    addConstructionTab = function(_, _, name, title, icon) tabs[#tabs + 1] = {name = string.upper(name), title = title, icon = icon, index = #tabs + 1} end
}
R.skipped.srx_m8 = "no storage"

check(#R.getForFile(kitchen.xmlFilename) == 0 and #R.getAllForFile(kitchen.xmlFilename) == 1, "OWN is only in getAllForFile")
check(#R.getAllForFile(saw.xmlFilename) == 3, "all recipes of a building")
check(R.isLoaded(R.OWN[1]) and R.isLoaded(R.LIST[1]) and not R.isLoaded(R.LIST[5]) and not R.isLoaded(R.LIST[8]), "loaded = own, or not refused and goods known")
R.added.srx_m8 = 1
check(R.isLoaded(R.LIST[8]), "a building that got it counts")
R.added.srx_m8 = nil

local function snapshot()
    local s = {}
    for i, it in ipairs(all) do s[i] = table.concat({it.name, tostring(it.brandIndex), tostring(it.functions), tostring(it.functions and #it.functions)}, "|") end
    return table.concat(s, "\n")
end
local before = snapshot()
M.apply()
check(saw.name == "Sägewerk +Rezepte" and saw.brandIndex == 4, "building without a maker: brand and suffix, " .. tostring(saw.name))
check(saw.functions[1] == "Neu hier: Bretter vom Hof, Holzkohle vom Hof (und 1 weitere)." and saw.functions[2] == "Sägt Bretter." and #OLD_FUNCTIONS == 1,
    "first line new, the game's table untouched: " .. tostring(saw.functions[1]))
check(carp.name == "Schreinerei +Rezepte" and carp.brandIndex == 3 and carp.functions[1] == "Neu hier: Tisch mit Steinplatte.", "the maker stays")
check(nothing.name == "Leer" and nothing.brandIndex == 2 and nothing.functions == nil, "goods of a missing mod: not marked")
check(refused.name == "Abgelehnt" and refused.functions == nil, "left out recipe: not marked")
check(oil.name == "Ölmühle mit einem richtig langen Namen +" and oil.brandIndex == 4, "long name only gets +: " .. oil.name)
check(oil.functions[1] == "Neu hier: Ein sehr langer Rezeptname mit ganz vielen Zeichen Nummer eins (und 1 weitere).", "too long for two names: " .. oil.functions[1])
check(kitchen.name == "Hofküche" and kitchen.brandIndex == 4 and kitchen.functions == nil, "own building: brand only")
check(shop.name == "Hofladen" and shop.brandIndex == 4, "own shop without recipes: brand")
check(pallet.brandIndex == 2 and plain.name == "Scheune" and plain.brandIndex == 2, "pallets and other buildings stay")
check(M.originalBrand(saw) == 2 and M.originalBrand(plain) == 2 and M.originalName(saw) == "Sägewerk" and M.originalName(plain) == "Scheune", "originals")
check(#M.recipesOf(saw) == 3 and #M.recipesOf(nothing) == 0 and #M.recipesOf(pallet) == 0, "recipesOf")
local marked = snapshot()
M.apply()
local again = snapshot()
check(again:gsub("table: %S-|", "|") == marked:gsub("table: %S-|", "|") and #saw.functions == 2, "apply twice: nothing stacks")
M.restore()
check(snapshot() == before and saw.functions == OLD_FUNCTIONS, "restore puts everything back")

local nameOf29, nameOf28 = string.rep("ü", 29), string.rep("ü", 28)
local u1, u2 = item("x/base/sawmill.xml", nameOf28, 1, 2), item("y/base/sawmill.xml", nameOf29, 1, 2)
all[#all + 1], all[#all + 2] = u1, u2
M.apply()
check(u1.name == nameOf28 .. " +Rezepte" and u2.name == nameOf29 .. " +", "umlauts count as one character")
M.restore()
all[#all], all[#all - 1] = nil, nil

-- price and purchase rules by brand still see the brand of the game
local rules = {priceRules = {
    {brand = "none", priceFactor = 2, score = 1, order = 1},
    {brand = "hofmarke", priceFactor = 9, score = 2, order = 2},
    {item = "data/base/sawmill.xml", nameSuffix = "(klein)", score = 3, order = 3}}}
M.apply()
check(P.getItemInfo(saw).brand == "none" and P.getItemInfo(carp).brand == "fliegl" and P.getItemInfo(kitchen).brand == "none", "rules see the real brand")
local list = P.computeOverrides(rules)
local byKey = {}
for _, e in ipairs(list) do byKey[e.key] = e end
local sawKey = ServerRules.getItemKey(saw)
check(byKey[sawKey] ~= nil and byKey[sawKey].price == 200, "brand rule hits the marked building")
rules.priceRules[3].item = sawKey
list = P.computeOverrides(rules)
P.applyOverrides(list)
check(saw.name == "Sägewerk (klein) +Rezepte" and saw.price == 200 and saw.brandIndex == 4, "rule name and mark together: " .. saw.name)
P.applyOverrides(list)
check(saw.name == "Sägewerk (klein) +Rezepte" and saw.price == 200 and #saw.functions == 2, "applied again: nothing stacks")
check(M.originalName(saw) == "Sägewerk (klein)", "name without the mark")
P.resetAll()
check(saw.name == "Sägewerk" and saw.price == 100 and saw.brandIndex == 2 and saw.functions == OLD_FUNCTIONS and kitchen.brandIndex == 2, "reset: all original")

-- without the brand in modDesc: names are marked, no brand changes
g_brandManager.nameToIndex.HOFMARKE = nil
M.apply()
check(saw.name == "Sägewerk +Rezepte" and saw.brandIndex == 2 and kitchen.brandIndex == 2 and shop.brandIndex == 1, "unknown brand: left alone")
M.restore()
g_brandManager.nameToIndex.HOFMARKE = 4

-- the extra tab: tiles stay where they were and appear a second time, cheapest first
M.installed = nil
local calls = 0
local function tiles()
    local t = {}
    for _, it in ipairs(all) do if it.species == 2 then t[#t + 1] = {storeItem = it} end end
    t[#t + 1] = {brush = "no store item"}
    return t
end
ConstructionScreen = {rebuildData = function(self) calls = calls + 1; self.items = {{tiles()}} end}
M.installBuildMenu()
M.installBuildMenu()
ServerRulesHidden.items[carp] = {shown = true}
M.apply()
local screen = setmetatable({}, {__index = ConstructionScreen})
screen:rebuildData()
screen:rebuildData()
ServerRulesHidden.items[carp] = nil
local tab = tabByName("SRHOFMARKE")
check(#tabs == 2 and tab ~= nil and tab.title == "Hofmarke" and tab.icon == "gui/tabHofmarke.dds", "one extra tab, however often the menu opens")
local got = {}
for _, t in ipairs(tab ~= nil and screen.items[1][tab.index] or {}) do got[#got + 1] = t.storeItem.name end
check(table.concat(got, ",") == "Hofküche,Hofladen,Ölmühle mit einem richtig langen Namen +,Sägewerk +Rezepte",
    "own and new, hidden ones not: " .. table.concat(got, ","))
check(calls == 2 and #screen.items[1][1] == 9, "the game's tabs are unchanged, installed once")

-- also without a price rule: after loading, players too
M.restore()
g_server = nil
ServerRules.onAllLoaded()
check(saw.name == "Sägewerk +Rezepte", "marked after loading")
M.restore()

g_storeManager, g_brandManager, g_i18n, g_fillTypeManager, StoreSpecies = alt.store, alt.brand, alt.i18n, alt.ft, alt.species
g_languageShortName, R.LIST, R.OWN, R.added, R.skipped = alt.lang, alt.list, alt.own, alt.added, alt.skipped
ConstructionScreen, GuiUtils, g_server, g_dedicatedServer, M.installed = alt.screen, alt.gui, alt.server, alt.dedi, alt.installed
M.count = nil

-- the recipes the game reads carry "+ " in their name
local xml = {v = {["p.storage#x"] = "1", ["p.productions.production(0)#id"] = "old", ["p.sellingStation.unloadTrigger(0)#fillTypes"] = "STRAW", ["p.palletSpawner#node"] = "n"}}
function xml:getString(k) return self.v[k] end
function xml:setString(k, s) self.v[k] = s end
function xml:hasProperty(k)
    for key in pairs(self.v) do if string.sub(key, 1, #k) == k and string.find(string.sub(key, #k + 1, #k + 1), "^[%.#%(]?$") then return true end end
    return false
end
local ftm = g_fillTypeManager
g_fillTypeManager = {getFillTypeByName = function(_, n) return {name = n} end}
g_languageShortName = "de"
R.add(xml, "p", recipe("srx_n", "x.xml", "Pappe"))
g_fillTypeManager, g_languageShortName = ftm, alt.lang
check(xml.v["p.productions.production(1)#name"] == "+ Pappe", "name in the production menu: " .. tostring(xml.v["p.productions.production(1)#name"]))
