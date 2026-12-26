-- "Unser Hof": search "where is it", ladders, "with what you have" and the three lines "what next"
local U, N, C = ServerRulesBoardMenu, ServerRulesBoardRecipes, ServerRulesBoardChains
ServerRules = ServerRules or {}
local oldLog = ServerRules.log
ServerRules.log = function(fmt, ...) table.insert(FAILS, "chains log: " .. string.format(fmt, ...)); RESULT_FAILED = RESULT_FAILED + 1 end
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "chains: " .. name) end
end
local old = { fills = g_fillTypeManager, store = g_storeManager, fruits = g_fruitTypeManager, ded = g_dedicatedServer, time = g_time,
    lang = g_languageShort, placeables = g_currentMission.placeableSystem.placeables, vehicles = g_currentMission.vehicleSystem.vehicles,
    farm = g_currentMission.getFarmId, list = ServerRulesRecipes.LIST, own = ServerRulesRecipes.OWN, xml = XMLFile, species = StoreSpecies,
    dialog = TextInputDialog, i18n = g_i18n }
g_dedicatedServer, g_languageShort, g_i18n = nil, "de", nil
g_currentMission.getFarmId = function() return 1 end

local names = { "WOOL", "CLOTHES", "WHEAT", "FLOUR", "EGG", "BREAD", "MILK", "CHEESE", "WOOD", "PLANKS", "HM_FARMBASKET",
    "HONEY", "WATER", "STONE", "OAT", "BARLEY", "SUPERMARKETCOIN", "APPLE" }
local titles = { "Wolle", "Kleidung", "Weizen", "Mehl", "Eier", "Brot", "Milch", "K\195\164se", "Holz", "Bretter", "Hofkorb",
    "Honig", "Wasser", "Steine", "Hafer", "Gerste", "Taler", "\195\132pfel" }
local ids = {}
for i, n in ipairs(names) do ids[n] = i end
g_fillTypeManager = {
    getFillTypeByName = function(_, n) return ids[n] and { index = ids[n], name = n, title = titles[ids[n]] } or nil end,
    getFillTypeByIndex = function(_, i) return names[i] and { index = i, name = names[i], title = titles[i] } or nil end,
    getFillTypeNameByIndex = function(_, i) return names[i] end,
}
g_fruitTypeManager = { getFillTypeByFruitTypeIndex = function(_, i) return i == 3 and { name = "WHEAT", title = "Weizen" } or nil end,
    getFruitTypeByIndex = function() return nil end }

local function item(file, name, price) return { xmlFilename = "C:\\mods\\" .. file, name = name, price = price, species = 2 } end
StoreSpecies = { PLACEABLE = 2, VEHICLE = 1 }
local items = { item("m/mill.xml", "M\195\188hle", 60000), item("fs25_hofmarke/placeables/hofkueche.xml", "Hofk\195\188che", 45000),
    item("w/web.xml", "Webstube", 40000), item("p/pack.xml", "Packstube", 30000), item("s/saw.xml", "S\195\164ge", 9000),
    { xmlFilename = "C:\\mods\\v/tractor.xml", name = "Traktor", price = 1, species = 1 } }
g_storeManager = { getItems = function() return items end }

-- XML of the buildings of the game: only the mill and the saw make something
local files = { ["mill.xml"] = { { "WHEAT", "FLOUR" } }, ["saw.xml"] = { { "WOOD", "PLANKS" } } }
local reads = 0
XMLFile = { loadIfExists = function(_, path)
    local prods = files[string.match(path, "[^\\/]+$")]
    if prods == nil then return nil end
    reads = reads + 1
    return { iterate = function(_, key, fn)
            local p = tonumber(string.match(key, "production%((%d+)%)")) or 0
            if string.find(key, "%.inputs%.input$") then fn(1, "i" .. p)
            elseif string.find(key, "%.outputs%.output$") then fn(1, "o" .. p)
            else for n = 1, #prods do fn(n, "production(" .. n .. ")") end end
        end,
        getString = function(_, k)
            local kind, n = string.match(k, "^([io])(%d+)#")
            return prods[tonumber(n)][kind == "i" and 1 or 2]
        end,
        delete = function() end }
end }

local function recipe(id, file, de, inputs, out)
    local i = {}
    for _, n in ipairs(inputs) do i[#i + 1] = { n, 1, 1, "bulk" } end
    return { id = id, file = file, de = de, en = de, inputs = i, outputs = { { out, 1, 1, "pallet" } } }
end
ServerRulesRecipes.LIST = { recipe("srx_1", "w/web.xml", "Decken", { "WOOL" }, "CLOTHES") }
ServerRulesRecipes.OWN = { recipe("srx_2", "fs25_hofmarke/placeables/hofkueche.xml", "Brot aus der Hofk\195\188che", { "FLOUR", "EGG" }, "BREAD"),
    recipe("srx_3", "p/pack.xml", "Hofkorb", { "BREAD", "HONEY" }, "HM_FARMBASKET") }

local function silo(levels)
    local fill = {}
    for n, l in pairs(levels) do fill[ids[n]] = l end
    return { spec_silo = { storages = { { fillLevels = fill } } }, getOwnerFarmId = function() return 1 end, configFileName = "C:/x/silo.xml" }
end
local function world(levels, pallets)
    g_currentMission.placeableSystem.placeables = { silo(levels) }
    g_currentMission.vehicleSystem.vehicles = pallets or {}
    N.uses, N.fileRecipes = nil, nil
end
g_time = 900000

-- goods of the farm
world({ WOOL = 500, FLOUR = 30, WATER = 100 }, { { spec_pallet = {}, getOwnerFarmId = function() return 1 end,
    spec_fillUnit = { fillUnits = { { fillType = ids.EGG, fillLevel = 800 } } } },
    { spec_pallet = {}, getOwnerFarmId = function() return 2 end, spec_fillUnit = { fillUnits = { { fillType = ids.HONEY, fillLevel = 500 } } } } })
local stock = N.stock(1)
check("silos and own pallets, not water or other farms", stock.WOOL == 500 and stock.EGG == 800 and stock.FLOUR == 30 and stock.HONEY == nil and stock.WATER == nil)
local has = N.has(1, { { fruit = 3 }, { fruit = 0 } })
check("usable goods: enough in store, crops, water", has.WOOL and has.EGG and has.WHEAT and has.WATER and not has.FLOUR)

-- search
local function find(list, key)
    for _, e in ipairs(list) do if e.key == key then return e end end
    return nil
end
local function row(e, c2)
    for _, r in ipairs(e.rows) do if r[2] == c2 then return r end end
    return nil
end
local function umlauts() return N.fold("\195\132PFEL \195\150l \195\156ber") end
check("umlauts lower case", umlauts() == "\195\164pfel \195\182l \195\188ber")
N.query = "Wolle"
local list = N.whereEntries(1)
local wool = find(list, "wo:make:WOOL")
check("search wool: what it becomes", wool ~= nil and wool.rows[1][1] == "header" and wool.rows[1][2] == "Kleidung" and wool.rows[1][4] == "+")
check("search wool: building and price", wool ~= nil and row(wool, "Webstube") ~= nil and row(wool, "Webstube")[3]:find("40.000") ~= nil)
check("search entry on top with button", list[1].key == "wo:?" and list[1].buttons[1].id == "where" and list[1].status == "")
N.query = "hofkorb"
list = N.whereEntries(1)
local basket = find(list, "wo:get:HM_FARMBASKET")
check("search basket: how to get it", basket ~= nil and row(basket, "Packstube") ~= nil and basket.rows[1][2] == "Hofkorb"
    and row(basket, "sr_where_also")[3] == "Brot, Honig" and basket.status == "sr_where_get")
N.query = "Weizen"
list = N.whereEntries(1)
check("recipes of the game's buildings are found", row(find(list, "wo:make:WHEAT"), "M\195\188hle") ~= nil and find(list, "wo:make:WHEAT").rows[1][4] == "")
local oldMarks = ServerRulesMarks
ServerRulesMarks = { originalName = function(it) return it.name == "M\195\188hle +Rezepte" and "M\195\188hle" or it.name end }
items[1].name = "M\195\188hle +Rezepte"
N.uses = nil
check("building names without the mark of the build menu", row(find(N.whereEntries(1), "wo:make:WHEAT"), "M\195\188hle") ~= nil)
items[1].name, ServerRulesMarks, N.uses = "M\195\188hle", oldMarks, nil
N.query = "Zitrone"
list = N.whereEntries(1)
check("nothing found: said so", list[1].status == "sr_where_none")
N.query = nil

-- goods of the own store: 0, 2, 6 and more
world({})
check("empty store: only the search", #N.whereEntries(1) == 1)
world({ WOOL = 500, WHEAT = 900 })
list = N.whereEntries(1)
check("two goods, most first", #list == 3 and list[2].key == "wo:make:WHEAT" and list[3].key == "wo:make:WOOL")
world({ WOOL = 1, WHEAT = 900 })
check("too little does not count", #N.whereEntries(1) == 2)
ServerRulesRecipes.LIST = { recipe("srx_1", "w/web.xml", "A", { "WOOL" }, "CLOTHES") }
for _, n in ipairs({ "WHEAT", "MILK", "OAT", "BARLEY", "APPLE", "WOOD", "STONE" }) do
    ServerRulesRecipes.LIST[#ServerRulesRecipes.LIST + 1] = recipe("srx_" .. n, "w/web.xml", n, { n }, "CLOTHES")
end
world({ WOOL = 500, WHEAT = 500, MILK = 500, OAT = 500, BARLEY = 500, APPLE = 500, WOOD = 500, STONE = 500 })
check("at most six goods", #N.whereEntries(1) == 1 + 6)
check("no farm: nothing", #N.whereEntries(0) == 0)

-- files of the shop are read once
ServerRulesRecipes.LIST = { recipe("srx_1", "w/web.xml", "Decken", { "WOOL" }, "CLOTHES") }
world({ WHEAT = 900 })
reads = 0
N.whereEntries(1); N.whereEntries(1); g_time = g_time + 120000; N.whereEntries(1)
check("shop files read once", reads == 2)

-- ladders
world({ WHEAT = 900, WOOL = 500, EGG = 800, WOOD = 700 })
local recipes = N.allRecipes(1)
local ladders = C.build(recipes, N.stock(1), N.has(1, {}))
check("three ladders, one per side", #ladders == 3 and ladders[1].area == "acker" and ladders[2].area == "stall" and ladders[3].area == "wald")
local wheat = ladders[1]
check("wheat goes to flour, bread and the basket", wheat.start == "WHEAT" and table.concat(wheat.goods, ",") == "WHEAT,FLOUR,BREAD,HM_FARMBASKET")
local every = true
for _, ladder in ipairs(C.build(recipes, N.stock(1), { WHEAT = true, WOOL = true, EGG = true, WOOD = true, FLOUR = true, BREAD = true })) do
    for i, e in ipairs(ladder.steps) do
        local takes, gives = false, false
        for _, n in ipairs(e.inputs) do takes = takes or n == ladder.goods[i] end
        for _, n in ipairs(e.outputs) do gives = gives or n == ladder.goods[i + 1] end
        every = every and takes and gives
    end
end
check("every arrow is one recipe", every)
check("next step: the first building not owned", C.nextText(wheat) == "sr_chain_nextOnly")
g_i18n = { hasText = function(_, k) return k:find("^sr_") ~= nil end,
    getText = function(_, k) return ({ sr_chain_next = "NEXT %s (%s) %s", sr_chain_nextOnly = "NEXT %s (%s)", sr_chain_have = "HAVE %s",
        sr_recipe_owned = "OWN", sr_next_wait = "WAIT" })[k] or k end,
    formatMoney = function(_, v) return v .. " EUR" end }
check("next step text", C.nextText(wheat) == "NEXT M\195\188hle (60000 EUR)")
g_currentMission.placeableSystem.placeables[2] = { configFileName = "C:\\mods\\m/mill.xml", getOwnerFarmId = function() return 1 end,
    getName = function() return "M\195\188hle" end }
N.uses = nil
ladders = C.build(N.allRecipes(1), N.stock(1), N.has(1, {}))
check("owned mill: the kitchen is next, with eggs", C.nextText(ladders[1]) == "NEXT Hofk\195\188che (45000 EUR) Eier")
local entries = C.entries(1, U.model({}))
check("ladder entry", #entries == 3 and entries[1].title == "Weizen > Mehl" and entries[1].rows[1][2] == "HAVE Weizen > Mehl > Brot > Hofkorb")
g_i18n = nil
check("no farm, no ladders", #C.entries(0, U.model({})) == 0)

-- "with what you have"
local function e(title, ...) return { key = title, title = title, needs = { ... } } end
local ready, rest = N.splitHave({ e("a", { "COTTON" }) }, has)
check("nothing fits", #ready == 0 and #rest == 1)
ready, rest = N.splitHave({ e("a", { "WOOL" }), e("b", { "COTTON" }), e("c", { "EGG", "WHEAT" }) }, has)
check("two fit", #ready == 2 and #rest == 1 and ready[2].title == "c")
ready, rest = N.splitHave({ e("1", { "WOOL" }), e("2", { "WOOL" }), e("3", { "WOOL" }), e("4", { "WOOL" }), e("5", { "WOOL" }) }, has)
check("at most three", #ready == 3 and #rest == 2)

-- the groups on the page "factories"
ServerRulesRecipes.LIST = { recipe("srx_1", "w/web.xml", "Decken", { "WOOL" }, "CLOTHES") }
world({ WOOL = 500 })
N.cache = nil
local page = U.entries("factories", U.model({}))
local heads = {}
for _, x in ipairs(page) do if x.header then heads[#heads + 1] = x.title end end
check("groups: steps, search, what you have, the rest: " .. table.concat(heads, ","),
    table.concat(heads, ",") == "sr_chain_group,sr_where_group,sr_have_group,sr_have_more")
local search
for _, x in ipairs(page) do if x.key == "wo:?" then search = x end end
local buttons = U.buttons("factories", search, false, U.model({}))
check("search button on the page", #buttons >= 1 and buttons[#buttons].id == "where")
local asked
TextInputDialog = { show = function(fn) asked = fn end }
buttons[#buttons].run()
asked("Wolle", true)
check("dialog sets the search", N.query == "Wolle")
asked("", true)
check("empty search clears it", N.query == nil)

-- the three lines
local function lines(records) return C.nextLines(U.model(records), 1) end
check("farm without anything: no lines", #lines({}) == 0)
local model = U.model({
    { "F", "1", "7", "1.00", "3", "ready", "100", "0", "2", "", "harvest" },
    { "T", "a:f:1:harvest", "field", "", "0", "0", "", "7", "harvest", "3" },
    { "S", "Kuhstall", "3", "20", "0", "100", "100", "food", "s1" }, { "W", "100", "200" },
})
local three = C.nextLines(model, 1)
check("three lines: field, animals, together", #three == 3 and three[1].key == "next:acker" and three[2].key == "next:stall" and three[3].key == "next:both")
check("field work first, with the map", three[1].status == "sr_board_fieldName: sr_board_job_harvest" and three[1].field == "7")
check("stable that needs something, with the place", three[2].status == "Kuhstall: sr_board_lacks" and three[2].x == 100 and three[2].z == 200)
check("no goal: take a contract together", three[3].status == "sr_next_offers")
local goal = U.model({ { "Z", "missions", "3", "1", "4500", "0", "0", "0" } })
check("goal of the farm together", C.nextLines(goal, 1)[3].status == "sr_goal_missions")
world({})
ServerRulesRecipes.LIST = {}
ServerRulesRecipes.OWN = {}
files = {}
local quiet = C.nextLines(U.model({ { "F", "1", "7", "1.00", "3", "grow", "100", "0", "2", "", "" } }), 1)
check("growing field: wait", quiet[1].status == "sr_next_wait" and quiet[2].status == "sr_next_animals")
local top = U.entries("todo", model)
check("lines on top of to do", top[1].title == "sr_next_group" and top[2].key == "next:acker" and top[4].key == "next:both")
local map = false
for _, b in ipairs(U.buttons("todo", top[2], false, model)) do map = map or b.id == "map" end
check("line can be shown on the map", map)

-- review: blanks around the search word, several ways to the same good, buildings the server hides
g_dedicatedServer = nil
files = {}
ServerRulesRecipes.OWN = {}
ServerRulesRecipes.LIST = { recipe("srx_1", "w/web.xml", "A", { "WHEAT", "EGG" }, "BREAD"),
    recipe("srx_2", "w/web.xml", "B", { "WHEAT", "MILK" }, "BREAD"), recipe("srx_3", "w/web.xml", "C", { "WHEAT", "EGG" }, "BREAD") }
world({})
TextInputDialog = { show = function() end }
N.search("  Weizen ")
check("search word without the blanks around it", N.query == "Weizen")
N.search("   ")
check("only blanks: no search", N.query == nil)
local bread = N.usesRows(N.allRecipes(1), "WHEAT", "make")
local ways = {}
for _, r in ipairs(bread or {}) do
    if r[2] == "sr_where_also" or r[2] == "sr_where_or" then ways[#ways + 1] = r[2] .. "=" .. r[3] end
end
check("every way to the same good is shown once: " .. table.concat(ways, ";"), table.concat(ways, ";") == "sr_where_also=Eier;sr_where_or=Milch")
ServerRulesRecipes.LIST[4] = recipe("srx_4", "w/web.xml", "D", { "WHEAT" }, "BREAD")
N.uses = nil
local free = false
for _, r in ipairs(N.usesRows(N.allRecipes(1), "WHEAT", "make")) do free = free or r[2] == "sr_where_also" or r[2] == "sr_where_or" end
check("a way without anything else: nothing else is needed", not free)
ServerRulesRecipes.LIST = {}
files = { ["mill.xml"] = { { "WHEAT", "FLOUR" } } }
local oldHidden, shut = ServerRulesHidden, true
ServerRulesHidden = { isHidden = function(it) return shut and it == items[1] end }
world({})
local function mill() return N.usesRows(N.allRecipes(1), "WHEAT", "make") end
check("hidden building is not offered", mill() == nil)
shut, N.uses = false, nil
check("offered again when the server allows it, without reading anew", mill() ~= nil)
shut, N.uses = true, nil
g_currentMission.placeableSystem.placeables[2] = { configFileName = "C:\\mods\\m/mill.xml", getOwnerFarmId = function() return 1 end }
check("hidden building the farm owns is shown", mill() ~= nil)
ServerRulesHidden = oldHidden

g_fillTypeManager, g_storeManager, g_fruitTypeManager, g_dedicatedServer = old.fills, old.store, old.fruits, old.ded
g_currentMission.placeableSystem.placeables, g_currentMission.vehicleSystem.vehicles, g_currentMission.getFarmId = old.placeables, old.vehicles, old.farm
ServerRulesRecipes.LIST, ServerRulesRecipes.OWN, XMLFile, StoreSpecies, TextInputDialog = old.list, old.own, old.xml, old.species, old.dialog
g_time, g_languageShort, g_i18n, N.query, N.cache, N.uses, N.fileRecipes = old.time, old.lang, old.i18n, nil, nil, nil, nil
ServerRules.log = oldLog
