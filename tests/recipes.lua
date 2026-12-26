-- Extra recipes: what is written into the XML of a building, and what is left out
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local R = ServerRulesRecipes

-- small copy of XMLFile: keys with indices, only what the mod uses
local function newXml(values)
    local x = {v = values}
    function x:getString(k) return self.v[k] end
    function x:setString(k, s) assert(type(s) == "string", k); self.v[k] = s end
    function x:hasProperty(k)
        for key in pairs(self.v) do if string.sub(key, 1, #k) == k and string.find(string.sub(key, #k + 1, #k + 1), "^[%.#%(]?$") then return true end end
        return false
    end
    return x
end
local GOODS = {STRAW = true, WOODCHIPS = true, CARTONROLL = true, STONE = true, FORAGE = true, RESIN = true}
local realManager = g_fillTypeManager
g_fillTypeManager = {}
g_fillTypeManager.getFillTypeByName = function(_, name)
    return GOODS[name] and {name = name, isBulkType = false, isPalletType = false} or nil      -- the flags are not to be trusted
end
local K = "placeable.productionPoint"
local function building(more)
    local v = {
        [K .. ".productions.production(0)#id"] = "old", [K .. ".storage#fillLevelSyncThreshold"] = "50",
        [K .. ".storage.capacity(0)#fillType"] = "WOODCHIPS", [K .. ".storage.capacity(0)#capacity"] = "24000",
        [K .. ".sellingStation.unloadTrigger(0)#fillTypes"] = "WOODCHIPS stone", [K .. ".palletSpawner#node"] = "spawner"
    }
    for k, s in pairs(more or {}) do v[k] = s ~= "" and s or nil end
    return newXml(v)
end
local board = {id = "srx_t1", file = "x/a.xml", de = "Pappe", en = "Board", cycles = 1.5, costs = 5, inputs = {{"STRAW", 300, 50000, "bulk"}, {"WOODCHIPS", 150, 20000, "bulk"}},
    outputs = {{"CARTONROLL", 33.3, 6500, "pallet"}}}

local x = building()
check(R.add(x, K, board) == true, "recipe added")
check(x.v[K .. ".productions.production(1)#id"] == "srx_t1" and x.v[K .. ".productions.production(1).inputs.input(1)#fillType"] == "WOODCHIPS"
    and x.v[K .. ".productions.production(1).outputs.output(0)#amount"] == "33.3" and x.v[K .. ".productions.production(1)#cyclesPerHour"] == "1.5", "recipe complete")
check(x.v[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] == "WOODCHIPS stone STRAW", "straw can be unloaded, the old goods stay")
check(x.v[K .. ".storage.capacity(1)#fillType"] == "STRAW" and x.v[K .. ".storage.capacity(2)#fillType"] == "CARTONROLL" and x.v[K .. ".storage.capacity(0)#capacity"] == "24000", "storage for the new goods, the old one keeps its size")
local n = 0 for _ in pairs(x.v) do n = n + 1 end
check(R.add(x, K, board) == true, "twice is fine")
local m = 0 for _ in pairs(x.v) do m = m + 1 end
check(n == m, "the second building of a kind changes nothing")

local function untouched(values, recipe, what)
    local xml = building(values)
    local before = {} for k, s in pairs(xml.v) do before[k] = s end
    local done, why = R.add(xml, K, recipe)
    local same = true
    for k, s in pairs(xml.v) do same = same and before[k] == s end
    check(done == false and type(why) == "string" and same, what .. ": left out, nothing changed")
end
untouched({[K .. ".palletSpawner#node"] = ""}, board, "no place for pallets")
untouched({[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] = ""}, board, "no unloading point")
untouched(nil, {id = "srx_t2", inputs = {{"RESIN", 3, 2000, "pallet"}}, outputs = {{"CARTONROLL", 1, 2000, "pallet"}}}, "pallets only, but no pallet trigger")
untouched(nil, {id = "srx_t3", inputs = {{"STONE", 3, 2000, "bulk"}}, outputs = {{"FORAGE", 1, 2000, "bulk"}}}, "loose goods without a loading point")
untouched(nil, {id = "srx_t4", inputs = {{"UNOBTAINIUM", 3, 2000, "bulk"}}, outputs = {{"CARTONROLL", 1, 2000, "pallet"}}}, "unknown good")
check(R.add(building({[K .. ".loadingStation.loadTrigger(0)#fillTypes"] = "WOODCHIPS"}), K, {id = "srx_t5", de = "a", en = "b", cycles = 1, costs = 1, inputs = {{"STONE", 3, 2000, "bulk"}}, outputs = {{"FORAGE", 1, 2000, "bulk"}}}) == true, "loose goods with a loading point")

local places = building({[K .. ".palletSpawner.spawnPlaces.spawnPlace(0)#fillTypes"] = "BOARDS PLANKS", [K .. ".palletSpawner.spawnPlaces.spawnPlace(1)#fillTypes"] = "BEAM"})
check(R.add(places, K, board) == true and places.v[K .. ".palletSpawner.spawnPlaces.spawnPlace(0)#fillTypes"] == "BOARDS PLANKS CARTONROLL"
    and places.v[K .. ".palletSpawner.spawnPlaces.spawnPlace(1)#fillTypes"] == "BEAM CARTONROLL", "reserved pallet places take the new good")
places = building({[K .. ".palletSpawner.spawnPlaces.spawnPlace(0)#fillTypes"] = "BOARDS", [K .. ".palletSpawner.spawnPlaces.spawnPlace(1)#startNode"] = "x"})
check(R.add(places, K, board) == true and places.v[K .. ".palletSpawner.spawnPlaces.spawnPlace(0)#fillTypes"] == "BOARDS", "a free place is enough")

-- a place for water only is the last choice
local neck = building({[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] = "WATER", [K .. ".sellingStation.unloadTrigger(1)#fillTypes"] = "WOODCHIPS"})
check(R.add(neck, K, board) == true and neck.v[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] == "WATER"
    and neck.v[K .. ".sellingStation.unloadTrigger(1)#fillTypes"] == "WOODCHIPS STRAW", "straw goes to the pit, not to the filler neck for water")
neck = building({[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] = "WATER"})
check(R.add(neck, K, board) == true and neck.v[K .. ".sellingStation.unloadTrigger(0)#fillTypes"] == "WATER STRAW WOODCHIPS", "only a filler neck: better than nothing")

-- goods that a building only passes on are never sold directly
local P = ServerRulesProductions
local passing = {productions = {{inputs = {{type = 1}}, outputs = {{type = 1}}}, {inputs = {{type = 2}}, outputs = {{type = 3}}}, {inputs = {{type = 3}}, outputs = {{type = 4}}}}}
check(P.isPassedOn(passing, 1) and not P.isPassedOn(passing, 2) and not P.isPassedOn(passing, 3) and not P.isPassedOn(passing, 4), "passed on = in and out of the same recipe")
local savedModes, modes = ProductionPoint.OUTPUT_MODE, {}
ProductionPoint.OUTPUT_MODE = {KEEP = 0, DIRECT_SELL = 1, AUTO_DELIVER = 2}
passing.outputFillTypeIdsDirectSell = {[1] = true, [3] = true}
passing.setOutputDistributionMode = function(_, ft, mode) modes[ft] = mode end
P.stopPassedOnSales(passing)
check(modes[1] == 0 and modes[3] == nil, "old savegame: the passed on good goes back to the storage, real products stay on sale")
-- the button: keep, spread, keep (never stuck on keep because "sell directly" is refused)
if ProductionPoint.toggleOutputDistributionMode ~= nil then
    modes = {}
    local pp = setmetatable({productions = passing.productions, getOutputDistributionMode = function(_, ft) return modes[ft] or 0 end,
        setOutputDistributionMode = function(_, ft, mode) modes[ft] = mode end}, {__index = ProductionPoint})
    pp:toggleOutputDistributionMode(1)
    check(modes[1] == 2, "passed on good: the button goes from keep to spread")
    pp:toggleOutputDistributionMode(1)
    check(modes[1] == 0, "and back to keep")
    pp:toggleOutputDistributionMode(3)
    check(modes[3] == 1, "a real product still steps to sell directly")
else
    check(false, "test stub without toggleOutputDistributionMode")
end
ProductionPoint.OUTPUT_MODE = savedModes

-- the two lists that ship with the mod: LIST is built into the buildings, OWN is already in the XML of the Hofmarke buildings
local ids = {}
local function checkList(list, name)
    for _, r in ipairs(list) do
        check(ids[r.id] == nil and R.isExtra(r.id), name .. ": " .. r.id .. " is unique"); ids[r.id] = true
        check(r.file == string.lower(r.file) and string.sub(r.file, -4) == ".xml" and not string.find(r.file, "\\", 1, true), r.id .. ": file name")
        check(#r.inputs >= 1 and #r.inputs <= 4 and #r.outputs >= 1 and r.cycles > 0 and r.costs >= 0 and r.de ~= "" and r.en ~= "", r.id .. ": complete")
        for _, goods in ipairs({r.inputs, r.outputs}) do for _, g in ipairs(goods) do check(g[2] > 0 and g[3] >= g[2] * 2 and (g[4] == "bulk" or g[4] == "pallet" or g[4] == "direct"), r.id .. ": storage of " .. g[1]) end end
    end
end
checkList(R.LIST, "LIST")
checkList(R.OWN, "OWN")
check(#R.LIST >= 136, "recipes in the list: " .. #R.LIST)
check(#R.OWN >= 39, "recipes in the XML of the Hofmarke: " .. #R.OWN)
for _, r in ipairs(R.OWN) do
    check(string.sub(r.file, 1, 25) == "fs25_hofmarke/placeables/", r.id .. ": only Hofmarke buildings are OWN")
end
check(#R.getForFile("C:/x/mods/FS25_Hofmarke/placeables/hofkueche.xml") >= 1, "extra recipes reach a Hofmarke building")
for _, r in ipairs(R.getForFile("C:/x/mods/FS25_Hofmarke/placeables/hofkueche.xml")) do
    for _, own in ipairs(R.OWN) do check(own.id ~= r.id, r.id .. " is added only, never twice") end
end
check(#R.getForFile("C:/x/mods/FS25_AddableTriggers/factories/production_AllWood.xml") >= 0 and #R.getForFile("C:/x/mods/FS25_WoodchipsSawmill/xml/miniSawmill.xml") >= 2 and #R.getForFile("C:/y/production_AllWood.xml") == 0, "buildings are found by mod and file, upper or lower case")
g_fillTypeManager = realManager
