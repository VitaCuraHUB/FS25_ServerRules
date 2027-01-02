-- load: 3000 buildings in the shop, 300 of them with a production. Counts files read per frame and work done again.
local U, N, C, H, B = ServerRulesBoardMenu, ServerRulesBoardRecipes, ServerRulesBoardChains, ServerRulesHeute, ServerRulesBoard
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "load: " .. name) end
end
local old = { fills = g_fillTypeManager, store = g_storeManager, fruits = g_fruitTypeManager, ded = g_dedicatedServer, time = g_time,
    lang = g_languageShort, placeables = g_currentMission.placeableSystem.placeables, vehicles = g_currentMission.vehicleSystem.vehicles,
    farm = g_currentMission.getFarmId, list = ServerRulesRecipes.LIST, own = ServerRulesRecipes.OWN, xml = XMLFile, species = StoreSpecies,
    i18n = g_i18n, hidden = ServerRulesHidden, state = B.clientState, redraw = B.onClientState }
g_dedicatedServer, g_languageShort, g_i18n, ServerRulesHidden = nil, "de", nil, nil
g_currentMission.getFarmId = function() return 1 end
local names = { "WHEAT", "FLOUR", "BREAD", "WOOL", "CLOTHES", "WATER" }
local ids = {}
for i, n in ipairs(names) do ids[n] = i end
g_fillTypeManager = { getFillTypeByName = function(_, n) return ids[n] and { index = ids[n], name = n, title = n } or nil end,
    getFillTypeByIndex = function(_, i) return names[i] and { index = i, name = names[i], title = names[i] } or nil end }
g_fruitTypeManager = { getFillTypeByFruitTypeIndex = function() return nil end, getFruitTypeByIndex = function() return nil end }
StoreSpecies = { PLACEABLE = 2, VEHICLE = 1 }
local items = {}
for i = 1, 3000 do items[i] = { xmlFilename = "C:\\mods\\x\\b" .. i .. ".xml", name = "Haus " .. i, price = 1000 + i, species = 2 } end
for i = 3001, 3500 do items[i] = { xmlFilename = "C:\\mods\\x\\car" .. i .. ".xml", name = "Auto", price = 1, species = 1 } end
g_storeManager = { getItems = function() return items end }
local reads, vehicleReads = 0, 0
XMLFile = { loadIfExists = function(_, path)
    reads = reads + 1
    if string.find(path, "car", 1, true) then vehicleReads = vehicleReads + 1 end
    local i = tonumber(string.match(path, "b(%d+)%.xml$")) or 1
    return { iterate = function(_, key, fn)
            if i % 10 == 0 then fn(1, string.find(key, "production$") and "p" or string.find(key, "inputs") and "i" or "o") end
        end,
        getString = function(_, k)
            if k == "p#id" then return nil end
            return string.sub(k, 1, 1) == "i" and "WHEAT" or "FLOUR"
        end,
        delete = function() end }
end }
ServerRulesRecipes.LIST = {}
ServerRulesRecipes.OWN = { { id = "srx_o", file = "x/b5.xml", de = "Brot", en = "Bread", inputs = { { "FLOUR", 1, 1, "bulk" } }, outputs = { { "BREAD", 1, 1, "pallet" } } } }
local silo = { spec_silo = { storages = { { fillLevels = { [1] = 900, [4] = 500 } } } }, getOwnerFarmId = function() return 1 end, configFileName = "C:/x/silo.xml" }
g_currentMission.placeableSystem.placeables = { silo }
g_currentMission.vehicleSystem.vehicles = {}
g_time = 2000000

-- work done again is counted at its sources
-- gathered = how many different recipe lists allRecipes has returned
local built, gathered, seen, oldBuild, oldAll = 0, 0, {}, C.build, N.allRecipes
C.build = function(...) built = built + 1; return oldBuild(...) end
N.allRecipes = function(farmId)
    local list = oldAll(farmId)
    if not seen[list] then seen[list], gathered = true, gathered + 1 end
    return list
end
local redraws = 0
B.onClientState = function() redraws = redraws + 1 end

N.reset()
for _ = 1, 9 do N.update(1000) end
check("nothing is read right after the start", reads == 0)
local first = N.allRecipes(1)
check("first opening: our own recipes at once, no file read", #first == 1 and first[1].id == "srx_o" and reads == 0)
local ladders = C.entries(1, U.model({}))
check("no step from the game's buildings yet", #ladders == 0)
local frames, most = 0, 0
while N.fileRecipes == nil and frames < 1000 do
    local before = reads
    N.update(16)
    frames, most = frames + 1, math.max(most, reads - before)
end
check("at most 25 files a frame: " .. most .. " in " .. frames, most == 25 and frames == 120)
check("every building once, no vehicle: " .. reads, reads == 3000 and vehicleReads == 0)
check("the page is drawn again once", redraws == 1)
for _ = 1, 50 do N.update(16) end
check("never read again", reads == 3000)

built, gathered, seen = 0, 0, {}
local all = N.allRecipes(1)
check("own and the 300 of the shop: " .. #all, #all == 301)
for _ = 1, 20 do
    U.entries("todo", U.model({ { "F", "1", "7", "1.00", "3", "grow", "100", "0", "2", "", "" } }))
    U.entries("factories", U.model({}))
end
check("opened often: recipes once, ladders once: " .. gathered .. "/" .. built, gathered == 1 and built == 1)
for _ = 1, 5 do
    g_time = g_time + 61000
    C.entries(1, U.model({}))
end
check("nothing changed: not worked out again: " .. gathered .. "/" .. built, gathered == 1 and built == 1 and N.allRecipes(1) == all)
silo.spec_silo.storages[1].fillLevels[1] = 800
g_time = g_time + 61000
C.entries(1, U.model({}))
check("more or less of the same goods: kept", built == 1)
silo.spec_silo.storages[1].fillLevels[1] = 100
C.entries(1, U.model({}))
check("a change is not looked at within the minute", built == 1)
g_time = g_time + 61000
C.entries(1, U.model({}))
check("another good in front: ladders again, recipes kept", built == 2 and gathered == 1)
g_currentMission.placeableSystem.placeables[2] = { configFileName = "C:\\mods\\x\\b10.xml", getOwnerFarmId = function() return 1 end }
g_time = g_time + 61000
C.entries(1, U.model({}))
check("a building bought: recipes and ladders again", built == 3 and gathered == 2)
ServerRulesHidden = { isHidden = function(it) return it == items[20] end }
g_time = g_time + 61000
check("a building hidden by the server: again", #N.allRecipes(1) == 300 and gathered == 3)
ServerRulesHidden = nil
check("files were read only that once", reads == 3000)

-- the list for other mods does not work out "what next"
N.reset()
reads, built, gathered = 0, 0, 0
B.clientState = { farmId = 1, records = { { "F", "1", "7", "1.00", "3", "ready", "100", "0", "2", "", "harvest" },
    { "T", "a:f:1:harvest", "field", "", "0", "0", "", "7", "harvest", "3" } } }
local rows = H.list(1)
check("list for other mods: the field, without ladders or files: " .. #rows, #rows == 1 and built == 0 and gathered == 0 and reads == 0 and not N.wanted)

-- started without anybody asking, after a while
N.reset()
reads, redraws = 0, 0
do
    -- first of all every building gets its recipes, a little per frame; afterwards nobody has to look for them again
    local R, asked, old, clock, now = ServerRulesRecipes, 0, ServerRulesRecipes.getAllForFile, getTimeSec, 0
    R.getAllForFile = function(...) asked = asked + 1; return old(...) end
    getTimeSec = function() now = now + 0.0015; return now end          -- every look at the clock: 1.5 ms later
    local frames = 0
    while not N.isWarm and frames < 10000 do N.update(1); frames = frames + 1 end
    check("recipes of the buildings: over several frames (" .. frames .. ")", frames > 10 and frames < 1000)
    getTimeSec = clock
    local before = asked
    check("every building was asked once (" .. asked .. ")", asked > 1000)
    N.allRecipes(1)
    check("the first page asks no building again (" .. asked - before .. ")", asked - before < 20)
    N.wanted = nil
    R.getAllForFile = old
end
N.waited = nil
for _ = 1, 10 do N.update(1000) end
check("reading starts shortly after the start", reads == 25)
while N.fileRecipes == nil do N.update(16) end
check("nobody waits: no redraw", redraws == 0)

-- the dedicated server reads nothing
g_dedicatedServer = {}
N.reset()
reads = 0
for _ = 1, 30 do N.update(1000) end
U.entries("todo", U.model({ { "F", "1", "7", "1.00", "3", "grow", "100", "0", "2", "", "" } }))
U.entries("factories", U.model({}))
check("dedicated server: no file read", reads == 0 and N.fileRecipes == nil and #N.entries(1) == 0 and #N.whereEntries(1) == 0)

C.build, N.allRecipes = oldBuild, oldAll
g_fillTypeManager, g_storeManager, g_fruitTypeManager, g_dedicatedServer = old.fills, old.store, old.fruits, old.ded
g_currentMission.placeableSystem.placeables, g_currentMission.vehicleSystem.vehicles, g_currentMission.getFarmId = old.placeables, old.vehicles, old.farm
ServerRulesRecipes.LIST, ServerRulesRecipes.OWN, XMLFile, StoreSpecies, ServerRulesHidden = old.list, old.own, old.xml, old.species, old.hidden
g_time, g_languageShort, g_i18n, B.clientState, B.onClientState = old.time, old.lang, old.i18n, old.state, old.redraw
N.reset()
