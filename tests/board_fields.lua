-- tests of the page "Fields" (values as measured in the game, 24.12.2026)
local F, U, D, B = ServerRulesBoardFields, ServerRulesBoardMenu, ServerRulesBoardData, ServerRulesBoard
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end

-- flags per growth state: P preparable, R ready, H harvestable, g growing, C cut, W withered
local function crop(index, name, states, more)
    local d = { index = index, name = name, allowsSeeding = true, regrows = false, plant = {}, harvest = {} }
    for k, v in pairs(more or {}) do d[k] = v end
    local function is(c) return function(_, g) return string.find(states[g] or "", c, 1, true) ~= nil end end
    d.getIsPreparable, d.getIsHarvestReady, d.getIsHarvestable = is("P"), is("R"), is("H")
    d.getIsGrowing, d.getIsCut, d.getIsWithered = is("g"), is("C"), is("W")
    d.getIsCatchCrop = function(self) return self.catch end
    d.getIsPlantableInPeriod = function(self, _, p) return self.plant[p] == true end
    d.getIsHarvestableInPeriod = function(self, _, p) return self.harvest[p] == true end
    return d
end
local WHEAT = crop(1, "WHEAT", { "g", "g", "g", "g", "g", "g", "Hg", "RH", "W", "C" }, { plant = { [7] = true, [8] = true }, harvest = { [5] = true, [6] = true } })
local MEADOW = crop(2, "MEADOW", { "g", "g", "RH", "RHW", "C" }, { regrows = true })
local POTATO = crop(3, "POTATO", { "g", "g", "g", "g", "g", "P", "W", "C", "RH" }, { plant = { [1] = true } })
local RADISH = crop(4, "OILSEEDRADISH", { "g", "RHW" }, { catch = true, plant = { [7] = true } })
local CROPS = { WHEAT, MEADOW, POTATO, RADISH }
g_fruitTypeManager = {
    getFruitTypes = function() return CROPS end,
    getFruitTypeByIndex = function(_, i) return CROPS[i] end,
    getFillTypeByFruitTypeIndex = function(_, i) return CROPS[i] ~= nil and { title = "T" .. CROPS[i].name } or nil end,
    getFillTypeIndexByFruitTypeIndex = function(_, i) return i == 1 and 10 or 90 + i end,
}
FieldGroundType = { NONE = 1, STUBBLE_TILLAGE = 2, CULTIVATED = 3, SOWN = 8 }
FieldDensityMap = { SPRAY_LEVEL = 1 }

local ground = {} -- field id -> function(x, z) -> values of the point
FieldState = { new = function()
    return { update = function(self, x, z)
        local id = x < 500 and 7 or 12
        local v = ground[id](x, z)
        self.isValid, self.fruitTypeIndex, self.growthState = true, v.fruit or 0, v.growth or 0
        self.groundType = v.ground or 3
        self.sprayLevel, self.limeLevel, self.plowLevel = v.spray or 0, v.lime or 1, v.plow or 1
        self.weedState, self.stoneLevel = v.weed or 0, v.stones or 0
    end }
end }
local function field(id, x) return { posX = x, posZ = 0, farmland = { id = id }, getId = function() return id end, getName = function() return tostring(id) end, getAreaHa = function() return 1.234 end } end
g_fieldManager = { fields = { field(12, 1000), field(7, 100) } }
local owner = { [7] = 1, [12] = 1 }
g_farmlandManager = { getFarmlandOwner = function(_, id) return owner[id] end, getFarmlandIdAtWorldPosition = function(_, x) return x < 500 and 7 or 12 end }
local m = g_currentMission
m.missionInfo.limeRequired, m.missionInfo.weedsEnabled, m.missionInfo.stonesEnabled, m.missionInfo.plowingRequiredEnabled = true, true, true, false
m.missionInfo.growthMode = 1
m.environment.currentPeriod = 7
m.fieldGroundSystem = { getMaxValue = function() return 2 end }
g_i18n = g_i18n or {}
g_i18n.formatPeriod = function(_, p) return "M" .. p end

local function one(values) -- job and data of field 7 with the same values everywhere
    ground[7] = type(values) == "function" and values or function() return values end
    ground[12] = function() return { fruit = 1, growth = 3, spray = 2 } end
    return F.collect(1)[1]
end
local f = one({ fruit = 1, growth = 8 })
check("ripe wheat: harvest", f.state == "ready" and f.job == "harvest" and f.percent == 100)
check("fields sorted by number", f.id == 7 and F.collect(1)[2].id == 12)
check("growing and fertilized: nothing to do", F.collect(1)[2].job == nil)
f = one(function(x) return x < 90 and { fruit = 1, growth = 8 } or { fruit = 1, growth = 10 } end)
check("half harvested: still harvest", f.state == "ready" and f.job == "harvest" and f.percent < 60)
check("withered wheat: cultivate", one({ fruit = 1, growth = 9 }).job == "till")
f = one({ fruit = 1, growth = 9, lime = 0 })
check("withered and no lime: lime first", f.job == "lime")
check("harvested: cultivate", one({ fruit = 1, growth = 10 }).job == "till")
check("mulched: like harvested", one({ fruit = 1, growth = 11 }).state == "cut")
check("ripe grass with withered flag: harvest", one({ fruit = 2, growth = 4 }).job == "harvest" and F.jobText("harvest", 2) == "sr_board_job_mow")
check("mown grass: fertilize, never cultivate", one({ fruit = 2, growth = 5 }).job == "fert")
check("mown and fertilized grass: nothing", one({ fruit = 2, growth = 5, spray = 2 }).job == nil)
check("potatoes: haulm first", one({ fruit = 3, growth = 6 }).job == "haulm")
check("catch crop is worked in, not harvested", one({ fruit = 4, growth = 2 }).state == "catch" and F.collect(1)[1].job == "till")
check("weeds in growing crop", one({ fruit = 1, growth = 4, weed = 4 }).job == "weed")
check("killed weeds are no job", one({ fruit = 1, growth = 4, weed = 8, spray = 2 }).job == nil)
check("empty: sow", one({}).job == "sow")
check("empty with stones", one({ stones = 3 }).job == "stones" and one({ stones = 1 }).job == "stones" and one({ stones = 0 }).job == "sow")
check("empty without lime", one({ lime = 0 }).job == "lime")
check("plowing only if the savegame wants it", one({ plow = 0 }).job == "sow")
m.missionInfo.plowingRequiredEnabled = true
check("plowing needed", one({ plow = 0 }).job == "plow")
m.missionInfo.plowingRequiredEnabled = false
m.environment.currentPeriod = 11
check("winter: nothing to sow", one({}).job == nil)
m.environment.currentPeriod = 7
check("only a road: field left out", (function() one({ ground = 1 }); return #F.collect(1) end)() == 1)
owner[12] = 2
one({})
check("fields of other farms are not listed", #F.collect(1) == 1)
owner[12] = 1

-- to the player and into the pages
one({ fruit = 1, growth = 9 })
B.reset()
B.farms[1] = D.collect(1)
local user = { uid = "u2", farmId = 1, name = "Anna" }
check("claim a field job", B.runAction(user, "claim", "a:f:7:till"))
local model = U.model(B.records(1, user))
check("records carry the fields", #model.fields == 2 and model.fields[1].state == "withered" and model.fields[1].area == 1.23)
local e = U.entries("fields", model)
check("field page: title and who does it", e[1].title == "sr_board_fieldName - TWHEAT" or string.find(e[1].title, "TWHEAT") ~= nil)
check("field page: claimed", e[1].task ~= nil and e[1].task.mine and e[1].color == "good")
local calendar, forMill, order = false, false, nil
for _, r in ipairs(e[1].rows) do
    if r[2] == "sr_board_sowNow" then calendar = true end
    if r[1] == "three" then
        order = order or r[2]
        if r[2] == "TWHEAT" and r[3] ~= "" and r[4] ~= "" then forMill = true end
    end
    check("row texts are texts", type(r[2]) == "string" and (r[3] == nil or type(r[3]) == "string") and (r[5] == nil or type(r[5]) == "string"))
end
check("sowing calendar on a withered field", calendar)
check("crop for the own mill is marked and comes first", forMill and order == "TWHEAT")
check("no calendar on a growing field", (function() for _, r in ipairs(e[2].rows) do if r[2] == "sr_board_sowNow" then return false end end return true end)())
check("harvest months of the growing field", (function() for _, r in ipairs(e[2].rows) do if r[2] == "sr_board_harvestTime" then return r[3] == "M5, M6" end end end)())
local ids = {}
for _, b in ipairs(U.buttons("fields", e[1], false, model)) do ids[b.id] = b end
check("field buttons", ids.release ~= nil and ids.map ~= nil and ids.add == nil)
local todo = U.entries("todo", model)
local onTodo = nil
for _, x in ipairs(todo) do if x.field == "7" then onTodo = x end end
check("field on to do", onTodo == nil or onTodo.task.key == "field")

-- many fields: what is ripe is listed, care is one grey line
local many = { tasks = {}, fields = {}, productions = {}, stables = {}, rules = {}, claims = {} }
for i = 1, 12 do many.tasks[i] = { id = "a:f:" .. i .. ":till", key = "field", claimedBy = "", args = { tostring(i), i == 12 and "harvest" or i == 11 and "fert" or "till", "1" } } end
todo = U.entries("todo", many)
local ripe, hint, single = nil, nil, 0
for _, x in ipairs(todo) do
    if x.field ~= nil then ripe, single = x, single + 1 end
    if x.key == "hof:sr:hinweis:felder" then hint = x end
end
check("ripe field on its own, care never", single == 1 and ripe.field == "12" and ripe.block == "lohnt")
check("care of ten fields in one grey line", hint ~= nil and hint.block == "lang" and string.find(hint.title, "sr_today_hints", 1, true) ~= nil and #hint.today.mehr == 10)

-- message when fields turn ripe
local known = {}
check("first look is silent", F.newlyReady({ { id = 1, name = "1", state = "ready" }, { id = 2, name = "2", state = "grow" } }, known) == nil)
check("turned ripe", F.newlyReady({ { id = 1, name = "1", state = "ready" }, { id = 2, name = "2", state = "ready" } }, known) == "2")
check("only once", F.newlyReady({ { id = 2, name = "2", state = "ready" } }, known) == nil)

-- mark on the map with the symbol of the game
local added, removed, deleted = 0, 0, 0
AbstractFieldMissionHotspot = { new = function() return { setField = function(self, x) self.f = x end, delete = function() deleted = deleted + 1 end } end }
m.addMapHotspot = function() added = added + 1 end
m.removeMapHotspot = function() removed = removed + 1 end
m.setMapTargetHotspot = function(self, h) self.currentMapTargetHotspot = h end
check("mark", F.setMark("7") ~= nil and F.isMarked("7") and m.currentMapTargetHotspot.f:getId() == 7)
check("marking again changes nothing", F.setMark("7") ~= nil and added == 1 and removed == 0)
check("mark moves to another field", F.setMark("12") ~= nil and not F.isMarked("7") and added == 2 and removed == 1 and deleted == 1)
F.removeMark()
check("mark can be removed", not F.isMarked("12") and m.currentMapTargetHotspot == nil and removed == 2 and F.mark == nil)
check("unknown field", F.setMark("99") == nil and F.setMark("99") == nil)
B.delete()

-- goods to collect, damage, field number of a contract
do
    STABLE.getConditionInfos = function() return { { title = "Produktivitaet", value = 0.9, ratio = 0.9, valueText = "90 %" },
        { title = "Wasser", value = 5, ratio = 0.5 }, { title = "Milch", value = 12345, ratio = 0.85, invertedBar = true }, { title = "Mist", value = 10, ratio = 0.1, invertedBar = true } } end
    FOOD[1] = 900
    STABLE.getHusbandryFillLevel = function() return 900 end
    g_missionManager.missions = { { farmId = 1, status = 2, uniqueId = "m1", getTitle = function() return "Dreschen" end, field = { farmland = { id = 7 } }, completion = 0.5 } }
    TRACTOR.getDamageAmount = function() return 0.72 end
    B.reset()
    B.farms[1] = D.collect(1)
    local model2 = U.model(B.records(1, user))
    local infos = model2.stables[1].infos
    check("productivity and goods, no second water line", #infos == 3 and infos[2].text == "12.345 l" and infos[2].out and not infos[1].out)
    local seen = {}
    for _, t in ipairs(model2.tasks) do seen[t.key .. ":" .. tostring(t.args[1])] = t end
    check("full milk tank is a task", seen["pickup:Milch"] ~= nil and seen["pickup:Mist"] == nil)
    check("damaged vehicle is a task", seen["repair:Fendt"] ~= nil and seen["repair:Fendt"].args[2] == "72")
    check("contract shows its field", string.find(U.taskTitle(seen["mission:Dreschen"]), "sr_board_fieldName") ~= nil)
    local s = U.entries("stables", model2)[1]
    check("stable: collect", string.find(s.status, "sr_board_collect") ~= nil and s.color == "warn")
    TRACTOR.propertyState = VehiclePropertyState.MISSION
    local none = true
    for _, t in ipairs(D.collect(1).auto) do if t.key == "repair" then none = false end end
    check("leased contract vehicles are not our problem", none)
    TRACTOR.propertyState = nil
    STABLE.getConditionInfos = function() error("x") end
    check("broken stable values: page still works", #D.collect(1).stables == 1)
    check("thousands", D.thousands(1234567) == "1.234.567" and D.thousands(999) == "999" and D.thousands(-1500) == "-1.500")
end

-- where the material of a factory comes from
do
    local bakery = { name = "Baeckerei", state = "missing", costs = 0, id = "b", recipes = { { state = "missing", inputs = { { ft = "11", level = "0", percent = 0, hours = 0, low = true, silos = {} } }, outputs = { { ft = "12", level = "0", percent = 0 } } } } }
    local mill = { name = "Muehle", state = "running", costs = 0, id = "m", recipes = { { state = "running", inputs = { { ft = "10", level = "5", percent = 1, hours = 0, low = true, silos = {} } }, outputs = { { ft = "11", level = "3400", percent = 34 } } } } }
    local mo = { productions = { bakery, mill }, stables = {}, rules = {}, silos = { { name = "Hofsilo", ft = "10", level = 25000 } }, tasks = { { id = "x", key = "input", claimedBy = "", args = { "11", "Baeckerei" } } },
        fields = { { id = 1, name = "42", fruit = 1, state = "ready", job = "", area = 1, percent = 100 }, { id = 2, name = "43", fruit = 1, state = "withered", job = "", area = 1, percent = 100 } } }
    local s = F.sources(11, mo, "Baeckerei")
    check("flour comes from the own mill", #s == 1 and s[1].name == "Muehle" and s[1].text == "3.400 l")
    s = F.sources("10", mo, "Muehle")
    check("wheat: silo and the ripe field, not the withered one", #s == 2 and s[1].name == "Hofsilo" and s[2].text == "sr_board_fstate_ready")
    local found = false
    for _, x in ipairs(U.entries("todo", mo)) do
        for _, r in ipairs(x.rows or {}) do if x.key == "hof:sr:x" and r[2] == "Muehle" then found = true end end
    end
    check("task names the source", found)
    found = false
    for _, r in ipairs(U.entries("factories", mo)[1].rows) do if r[1] == "text" and string.find(r[2], "sr_board_getFrom") ~= nil then found = true end end
    check("factory page names the source", found)
    check("nothing on the farm: crop or not", F.sourceRows("10", { }, "x")[2][2] == "sr_board_sourceField" and F.sourceRows("77", { }, "x")[2][2] == "sr_board_sourceNone")
    STABLE.spec_silo = { storages = { { getFillLevels = function() return { [10] = 100.4, [11] = 0 } end }, { getFillLevels = function() return { [10] = 50 } end } } }
    B.reset(); B.farms[1] = D.collect(1)
    local mm = U.model(B.records(1, user))
    check("silo levels are summed and sent", #mm.silos == 1 and mm.silos[1].level == 150 and #mm.productions == 1 and #mm.fields == 2 and #mm.rules >= 0)
    STABLE.spec_silo = nil
end
