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
    "HONEY", "WATER", "STONE", "OAT", "BARLEY", "SUPERMARKETCOIN", "APPLE", "MINERAL_FEED" }
local titles = { "Wolle", "Kleidung", "Weizen", "Mehl", "Eier", "Brot", "Milch", "K\195\164se", "Holz", "Bretter", "Hofkorb",
    "Honig", "Wasser", "Steine", "Hafer", "Gerste", "Taler", "\195\132pfel", "Mineralfutter" }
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
-- a production is { inputs, outputs, id = }; inputs and outputs are one name or a list
local function listOf(v) return type(v) == "table" and v or { v } end
XMLFile = { loadIfExists = function(_, path)
    local prods = files[string.match(path, "[^\\/]+$")]
    if prods == nil then return nil end
    reads = reads + 1
    return { iterate = function(_, key, fn)
            local p = tonumber(string.match(key, "production%((%d+)%)"))
            local side = string.find(key, "%.inputs%.input$") and 1 or string.find(key, "%.outputs%.output$") and 2 or nil
            if side == nil then for n = 1, #prods do fn(n, "production(" .. n .. ")") end
            else for n = 1, #listOf(prods[p][side]) do fn(n, (side == 1 and "i" or "o") .. p .. "_" .. n) end end
        end,
        getString = function(_, k)
            local p = string.match(k, "^production%((%d+)%)#id$")
            if p ~= nil then return prods[tonumber(p)].id end
            local kind, q, n = string.match(k, "^([io])(%d+)_(%d+)#")
            return listOf(prods[tonumber(q)][kind == "i" and 1 or 2])[tonumber(n)]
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
local function readAll()
    while N.step() do end
end
local function world(levels, pallets)
    g_currentMission.placeableSystem.placeables = { silo(levels) }
    g_currentMission.vehicleSystem.vehicles = pallets or {}
    N.reset()
    readAll()
end
g_time = 900000

-- in the background only a little per frame: with a budget it stops early but always gets on, and ends with the same list
do
    world({}, {})
    local whole, producers = #N.fileRecipes, #N.producers
    local real, clock = getTimeSec, 0
    getTimeSec = function() clock = clock + 0.0015; return clock end        -- every look at the clock costs 1.5 ms
    N.reset()
    local frames, most = 0, 0
    while true do
        local before = N.reading ~= nil and N.reading.at or 1
        local more = N.step(2)
        frames = frames + 1
        if N.reading ~= nil then most = math.max(most, N.reading.at - before) end
        if not more or frames > 5000 then break end
    end
    check("budget: at most two files per frame", most <= 2)
    check("budget: the same recipes in the end", #N.fileRecipes == whole and #N.producers == producers and frames < 5000)
    getTimeSec = real
end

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
check("search wool: what it becomes", wool ~= nil and wool.rows[1][1] == "header" and wool.rows[1][2] == "+ Kleidung" and wool.rows[1][4] == "")
check("search wool: building and price", wool ~= nil and row(wool, "Webstube") ~= nil and row(wool, "Webstube")[3]:find("40.000") ~= nil)
check("search entry on top with button", list[1].key == "wo:?" and list[1].buttons[1].id == "where" and list[1].status == "")
N.query = "hofkorb"
list = N.whereEntries(1)
local basket = find(list, "wo:get:HM_FARMBASKET")
check("search basket: how to get it", basket ~= nil and row(basket, "Packstube") ~= nil and basket.rows[1][2] == "+ Hofkorb"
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
N.reset()
reads = 0
readAll()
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
check("next step text", C.nextText(wheat) == "NEXT M\195\188hle (60.000 \226\130\172)")
g_currentMission.placeableSystem.placeables[2] = { configFileName = "C:\\mods\\m/mill.xml", getOwnerFarmId = function() return 1 end,
    getName = function() return "M\195\188hle" end }
N.uses = nil
ladders = C.build(N.allRecipes(1), N.stock(1), N.has(1, {}))
check("owned mill: the kitchen is next, with eggs", C.nextText(ladders[1]) == "NEXT Hofk\195\188che (45.000 \226\130\172) Eier")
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
check("the text line is left out when it only repeats the status", #three[1].rows == 0 and #three[2].rows == 0 and #three[3].rows == 0)
check("stable that needs something, with the place", three[2].status == "Kuhstall: sr_board_lacks" and three[2].x == 100 and three[2].z == 200)
check("no goal: take a contract together", three[3].status == "sr_next_offers")
local goal = U.model({ { "Z", "missions", "3", "1", "4500", "0", "0", "0" } })
check("goal of the farm together", C.nextLines(goal, 1)[3].status == "sr_goal_missions")
ServerRulesRecipes.LIST = {}
ServerRulesRecipes.OWN = {}
files = {}
world({})
local quiet = C.nextLines(U.model({ { "F", "1", "7", "1.00", "3", "grow", "100", "0", "2", "", "" } }), 1)
check("growing field: wait", quiet[1].status == "sr_next_wait" and quiet[2].status == "sr_next_animals")
-- page Today: only tips that no other line gives already
local function tips(m)
    local out = {}
    for _, r in ipairs(ServerRulesToday.rows(m)) do if r.key:find("hof:sr:next:", 1, true) == 1 then out[#out + 1] = r end end
    return out
end
check("work, needs and goals are not repeated as tips", #tips(model) == 0)
local first = tips(U.model({ { "Z", "missions", "3", "1", "4500", "0", "0", "0" } }))
check("farm without field and stable: two tips under the long run", #first == 2 and first[1].text == "sr_next_field" and first[2].text == "sr_next_animals" and first[1].block == "lang" and first[2].revier == "tiere")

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

-- "where is it" is short: one block per result, at most three buildings, no pass-through, nothing twice
ServerRulesRecipes.LIST, ServerRulesRecipes.OWN = {}, {}
local oldItems = {}
for i, it in ipairs(items) do oldItems[i] = it end
local function shop(list)
    for i = #items, 1, -1 do items[i] = nil end
    for i, it in ipairs(list) do items[i] = it end
    g_currentMission.placeableSystem.placeables = {}
    N.reset()
    readAll()
end
local function owns(path, name)
    local list = g_currentMission.placeableSystem.placeables
    list[#list + 1] = { configFileName = "C:\\mods\\" .. path, getOwnerFarmId = function() return 1 end, getName = function() return name end }
    N.uses, N.cache = nil, nil
end
g_i18n = { hasText = function(_, k) return k:find("^sr_where_") ~= nil end,
    getText = function(_, k) return L10N.de[k] end, formatMoney = function(_, v) return v .. " EUR" end }
local function dump(rows)
    local out = {}
    for _, r in ipairs(rows or {}) do
        if r[1] == "header" then out[#out + 1] = "# " .. r[2]
        elseif r[1] == "text" then out[#out + 1] = r[2]
        else out[#out + 1] = r[2] .. "|" .. r[3] end
    end
    return table.concat(out, "; ")
end
local function uses(name, how) return dump(N.usesRows(N.allRecipes(1), name, how)) end

files = {}
local mills = {}
for i, price in ipairs({ 50000, 36000, 25000, 288000, 90000, 70000, 60000, 80000 }) do
    mills[i] = item("g/mill" .. i .. ".xml", "M\195\188hle" .. i, price)
    files["mill" .. i .. ".xml"] = { { "WHEAT", "FLOUR" } }
end
files["mill2.xml"] = { { { "WHEAT", "WATER" }, "FLOUR" }, { { "WHEAT", "EGG" }, "FLOUR" }, { { "WHEAT", "MILK" }, "FLOUR" } }
mills[9] = item("fs25_hofmarke/placeables/hofkueche.xml", "Hofk\195\188che", 450000)
files["hofkueche.xml"] = { { "WHEAT", "FLOUR" } }
world({})
shop(mills)
owns("g/mill4.xml", "M\195\188hle4")
local make = uses("WHEAT", "make")
check("one block per result, three buildings: " .. make, make == "# Mehl; M\195\188hle4|habt ihr; Hofk\195\188che|450.000 \226\130\172; M\195\188hle3|25.000 \226\130\172; und 6 weitere Geb\195\164ude")
local get = uses("FLOUR", "get")
check("how to get it: six buildings by building: " .. get, get == "# Mehl; M\195\188hle4|habt ihr; Dazu braucht ihr|Weizen; "
    .. "Hofk\195\188che|450.000 \226\130\172; Dazu braucht ihr|Weizen; M\195\188hle3|25.000 \226\130\172; Dazu braucht ihr|Weizen; "
    .. "M\195\188hle2|36.000 \226\130\172; Dazu braucht ihr|Weizen, Wasser; oder stattdessen|Weizen, Eier; und 1 weiteres Rezept; M\195\188hle1|50.000 \226\130\172; Dazu braucht ihr|Weizen; "
    .. "M\195\188hle7|60.000 \226\130\172; Dazu braucht ihr|Weizen; und 3 weitere")
shop({ mills[2] })
make = uses("WHEAT", "make")
check("two ways per building at most: " .. make, make == "# Mehl; M\195\188hle2|36.000 \226\130\172; Dazu braucht ihr|Wasser; oder stattdessen|Eier; und 1 weiteres Rezept")
shop({ mills[1], mills[3], mills[5], mills[6] })
make = uses("WHEAT", "make")
check("one more building: said in the singular: " .. make, string.find(make, "und 1 weiteres Geb\195\164ude", 1, true) ~= nil)

-- pass-through
files = { ["dist.xml"] = { { "WHEAT", "WHEAT" }, { { "WHEAT", "OAT" }, "OAT" }, { { "WOOL", "EGG" }, { "EGG", "WOOL" } } },
    ["mill1.xml"] = { { "WHEAT", "FLOUR" } } }
local dist = item("g/dist.xml", "Verteiler", 100)
shop({ dist, mills[1] })
check("pass-through is no recipe", #N.allRecipes(1) == 1)
check("no block for the good itself", uses("WHEAT", "make") == "# Mehl; M\195\188hle1|50.000 \226\130\172")
check("no way to get it by passing it through", uses("OAT", "get") == "" and uses("WHEAT", "get") == "")
owns("g/dist.xml", "Verteiler")
local steps = C.build(N.allRecipes(1), {}, { WHEAT = true })
check("ladder without pass-through buildings", #steps == 1 and table.concat(steps[1].goods, ",") == "WHEAT,FLOUR")
world({ WHEAT = 900 })
shop({ dist })
check("only pass-through: nowhere", #N.whereEntries(1) == 1 and #C.entries(1, U.model({})) == 0)
ServerRulesRecipes.LIST = { recipe("srx_9", "g/dist.xml", "Durch", { "WHEAT" }, "WHEAT") }
N.uses, N.cache = nil, nil
check("also not among the new recipes", #N.entries(1) == 0 and #N.allRecipes(1) == 0)

-- nothing twice
ServerRulesRecipes.LIST = {}
ServerRulesRecipes.OWN = { recipe("srx_hm_a", "fs25_hofmarke/placeables/hofkueche.xml", "Kuchen", { "FLOUR", "EGG" }, "BREAD") }
files = { ["hofkueche.xml"] = { { { "FLOUR", "MILK" }, "BREAD", id = "srx_hm_a" }, { { "EGG", "FLOUR" }, "BREAD", id = "other" },
    { "OAT", "BREAD", id = "x" }, { "BARLEY", "BREAD", id = "x" }, { "APPLE", "BREAD" }, { "APPLE", "BREAD" } } }
world({})
shop({ mills[9], mills[9] })
local all = N.allRecipes(1)
check("same file and id, or same file and goods, once: " .. #all, #all == 3)
make = uses("FLOUR", "make")
check("the own recipe wins: " .. make, make == "# + Brot; Hofk\195\188che|450.000 \226\130\172; Dazu braucht ihr|Eier")

-- at most eight results: own first, then the cheapest building
ServerRulesRecipes.OWN = {}
local results = { "FLOUR", "BREAD", "MILK", "CHEESE", "WOOD", "PLANKS", "HONEY", "STONE", "OAT", "BARLEY" }
local many = {}
files = {}
for i, out in ipairs(results) do
    many[i] = item("g/r" .. i .. ".xml", "Haus" .. i, 1000 * (20 - i))
    files["r" .. i .. ".xml"] = { { "WOOL", out } }
end
ServerRulesRecipes.LIST = { recipe("srx_1", "g/r1.xml", "A", { "WOOL" }, "CLOTHES") }
world({})
shop(many)
local rows = N.usesRows(N.allRecipes(1), "WOOL", "make")
local heads = {}
for _, r in ipairs(rows) do if r[1] == "header" then heads[#heads + 1] = r[2] end end
check("eight results, own building first, then cheapest: " .. table.concat(heads, ","),
    table.concat(heads, ",") == "+ Kleidung,Gerste,Hafer,Steine,Honig,Bretter,Holz,K\195\164se")
check("the rest is counted", rows[#rows][1] == "text" and rows[#rows][2] == "und 3 weitere Waren")
N.query = "Wolle"
local one = find(N.whereEntries(1), "wo:make:WOOL")
check("entry: the good left, the status right", one.title == "Wolle" and one.status == L10N.de.sr_where_make)
for _, k in ipairs({ "sr_where_have", "sr_where_moreBuildingsOne", "sr_where_moreOne", "sr_where_moreGoodsOne", "sr_where_more" }) do
    check("text in both languages " .. k, L10N.de[k] ~= nil and L10N.en[k] ~= nil)
end
N.query, g_i18n = nil, nil

-- the ladder: our recipes first, fewest missing goods, then the cheapest building; animal feed last
local function ladderOf(listed, itemsList, has)
    ServerRulesRecipes.LIST, ServerRulesRecipes.OWN = listed, {}
    world({})
    shop(itemsList)
    local found = C.build(N.allRecipes(1), {}, has or { WHEAT = true })
    return found[1] and table.concat(found[1].goods, ",") or "-"
end
local a, b, c = item("g/a.xml", "A", 90000), item("g/b.xml", "B", 1000), item("g/c.xml", "C", 50000)
files = { ["b.xml"] = { { "WHEAT", "FLOUR" } } }
local got = ladderOf({ recipe("srx_f", "g/a.xml", "F", { "WHEAT" }, "MINERAL_FEED") }, { item("g/a.xml", "A", 500), b })
check("not animal feed when there is something else: " .. got, got == "WHEAT,FLOUR")
got = ladderOf({ recipe("srx_f", "g/a.xml", "F", { "WHEAT" }, "MINERAL_FEED") }, { a })
check("feed only if there is nothing else: " .. got, got == "WHEAT,MINERAL_FEED")
got = ladderOf({ recipe("srx_1", "g/a.xml", "Brot", { "WHEAT" }, "BREAD") }, { a, b })
check("our recipe before a cheaper other one: " .. got, got == "WHEAT,BREAD")
got = ladderOf({ recipe("srx_1", "g/a.xml", "Brot", { "WHEAT" }, "BREAD"), recipe("srx_2", "g/c.xml", "K", { "WHEAT", "MILK" }, "CHEESE") }, { a, c })
check("fewest missing goods before the price: " .. got, got == "WHEAT,BREAD")
got = ladderOf({ recipe("srx_1", "g/a.xml", "Brot", { "WHEAT" }, "BREAD"), recipe("srx_2", "g/c.xml", "K", { "WHEAT" }, "CHEESE") }, { a, c })
check("then the cheapest building: " .. got, got == "WHEAT,CHEESE")
files = {}
ServerRulesRecipes.LIST = { recipe("srx_f", "g/a.xml", "F", { "WHEAT" }, "MINERAL_FEED"), recipe("srx_1", "g/c.xml", "Brot", { "OAT" }, "BREAD") }
world({})
shop({ a, c })
local both = C.build(N.allRecipes(1), { WHEAT = 900, OAT = 60 }, { WHEAT = true, OAT = true })
check("a ladder that is not feed comes first", both[1].start == "OAT" and both[2].start == "WHEAT")
shop(oldItems)

g_fillTypeManager, g_storeManager, g_fruitTypeManager, g_dedicatedServer = old.fills, old.store, old.fruits, old.ded
g_currentMission.placeableSystem.placeables, g_currentMission.vehicleSystem.vehicles, g_currentMission.getFarmId = old.placeables, old.vehicles, old.farm
ServerRulesRecipes.LIST, ServerRulesRecipes.OWN, XMLFile, StoreSpecies, TextInputDialog = old.list, old.own, old.xml, old.species, old.dialog
g_time, g_languageShort, g_i18n, N.query = old.time, old.lang, old.i18n, nil
N.reset()
ServerRules.log = oldLog
