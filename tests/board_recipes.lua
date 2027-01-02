-- "Unser Hof": the group of the new recipes
local U, N = ServerRulesBoardMenu, ServerRulesBoardRecipes
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end
local old = { g_fillTypeManager = g_fillTypeManager, g_storeManager = g_storeManager, SellingStation = SellingStation, ded = g_dedicatedServer,
    placeables = g_currentMission.placeableSystem.placeables, storage = g_currentMission.storageSystem, farm = g_currentMission.getFarmId,
    list = ServerRulesRecipes.LIST, time = g_time, lang = g_languageShort }
g_dedicatedServer, g_languageShort = nil, "de"
g_currentMission.getFarmId = function() return 1 end
local ids = { STRAW = 1, BOARD = 2, WHEY = 3, TOFU = 4, COIN = 5 }
local titles = { "Stroh", "Pappe", "Molke", "Tofu", "Taler" }
g_fillTypeManager = { getFillTypeByName = function(_, n) return ids[n] and { index = ids[n], title = titles[ids[n]] } or nil end,
    getFillTypeByIndex = old.g_fillTypeManager and function(_, i) return { title = titles[i] } end }
local function recipe(id, file, de, i, o, how)
    return { id = id, file = file, de = de, en = de .. " en", inputs = { { i, 1, 1, "bulk" } }, outputs = { { o, 1, 1, how or "pallet" } } }
end
ServerRulesRecipes.LIST = { recipe("t1", "a/saw.xml", "Strohpappe", "STRAW", "BOARD"), recipe("t2", "b/dairy.xml", "Tofu", "STRAW", "WHEY"),
    recipe("t3", "c/pig.xml", "Futter", "WHEY", "TOFU"), recipe("t4", "d/gone.xml", "Weg", "STRAW", "BOARD"),
    recipe("t5", "e/hidden.xml", "Versteckt", "STRAW", "BOARD"), recipe("t6", "c/pig.xml", "Unbekannt", "NOPE", "BOARD") }
local function item(file, name, price, shown) return { xmlFilename = "C:\\mods\\" .. file, name = name, price = price, showInStore = shown } end
local items = { item("a/saw.xml", "Saegewerk", 5000), item("b/dairy.xml", "Molkerei", 90000), item("c/pig.xml", "Futterwerk", 40000),
    item("e/hidden.xml", "Kreativ", 1, false) }
g_storeManager = { getItems = function() return items end }
g_currentMission.placeableSystem.placeables = {
    { configFileName = "C:/mods/b/dairy.xml", uniqueId = "d1", getOwnerFarmId = function() return 1 end, getName = function() return "Molkerei" end },
}
SellingStation = {}
local function station(name, price, goodIndex)
    return { isa = function() return true end, getIsFillTypeSupported = function(_, i) return i == goodIndex end,
        getEffectiveFillTypePrice = function() return price end, getName = function() return name end }
end
g_currentMission.storageSystem = { getUnloadingStations = function() return { station("Hafen", 0.5, 2), station("Markt", 1.2, 2) } end }
g_time = 500000

local list = N.entries(1)
check("one entry per building, missing and hidden left out", #list == 3)
check("own first, then by price", list[1].title == "Molkerei" and list[2].title == "Saegewerk" and list[3].title == "Futterwerk")
check("status owned", list[1].status == "sr_recipe_owned" and list[1].color == "good")
check("status buy", list[2].status == "sr_recipe_buy" and list[2].color == nil)
check("unknown good left out", list[3].recipeNames == "Futter")
local function find(e, c2)
    for _, r in ipairs(e.rows) do if r[2] == c2 then return r[3] end end
end
check("goods with titles", find(list[2], "sr_recipe_in") == "Stroh" and find(list[2], "sr_recipe_out") == "Pappe")
check("best buyer", find(list[2], "sr_recipe_sell") == "sr_recipe_price" and N.bestBuyer(2) == "Markt")
check("processed further", find(list[1], "sr_recipe_further") == "Futterwerk")
check("nobody buys", find(list[3], "sr_recipe_sell") == "sr_recipe_nobody")
-- a good only a building of the shop takes in is no "nobody buys"
local oldFiles, oldUses = N.fileRecipes, N.uses
N.fileRecipes, N.cache, N.uses = { { item = items[1], file = "a/saw.xml", id = "z", inputs = { "TOFU" }, outputs = { "BOARD" } } }, nil, nil
local third = N.entries(1)[3]
check("used by a building of the shop", find(third, "sr_recipe_further") == "Saegewerk" and find(third, "sr_recipe_sell") == nil)
-- a building that sells itself: one line for the money
ServerRulesRecipes.LIST[1] = recipe("t1", "a/saw.xml", "Laden", "STRAW", "COIN", "direct")
N.cache, N.uses = nil, nil
local shop = N.entries(1)[2]
check("sells itself: one line", find(shop, "sr_recipe_gives") == "sr_recipe_direct" and find(shop, "sr_recipe_out") == nil and find(shop, "sr_recipe_sell") == nil)
ServerRulesRecipes.LIST[1] = recipe("t1", "a/saw.xml", "Strohpappe", "STRAW", "BOARD")
N.fileRecipes, N.uses, N.cache = oldFiles, oldUses, nil
list = N.entries(1)
local off = U.entries("factories", U.model({ { "P", "Molkerei", "off", "0", "d1" } }))
check("switched off: no running costs", off[1].rows[2][3] == "sr_board_noCosts")
check("own building line", N.namesFor(list, "d1") == "Tofu" and N.namesFor(list, "x") == nil)
check("kept for a minute", N.entries(1) == list)
g_time = g_time + 61000
check("worked out again", N.entries(1) ~= list)
g_currentMission.storageSystem, N.cache = nil, nil
check("no prices: line left out", find(N.entries(1)[2], "sr_recipe_sell") == nil and find(N.entries(1)[2], "sr_recipe_out") == "Pappe")

local model = U.model({ { "P", "Molkerei", "running", "0", "d1" } })
local entries, group, line = U.entries("factories", model), nil, nil
for i, e in ipairs(entries) do if e.header then group = i end end
for _, r in ipairs(entries[1].rows) do if r[2] == "sr_recipe_line" then line = true end end
local heads = {}
for _, e in ipairs(entries) do if e.header then heads[#heads + 1] = e.title end end
check("groups below the own buildings", entries[2].header and heads[#heads] == "sr_recipe_group" and entries[#entries - 2].title == "Molkerei")
check("line on the own building", line == true)
g_dedicatedServer, N.cache = {}, nil
check("dedicated server: nothing", #N.entries(1) == 0 and #U.entries("factories", model) == 1 and #N.whereEntries(1) == 0)

g_fillTypeManager, g_storeManager, SellingStation, g_dedicatedServer = old.g_fillTypeManager, old.g_storeManager, old.SellingStation, old.ded
g_currentMission.placeableSystem.placeables, g_currentMission.storageSystem, g_currentMission.getFarmId = old.placeables, old.storage, old.farm
ServerRulesRecipes.LIST, g_time, g_languageShort, N.cache = old.list, old.time, old.lang, nil
