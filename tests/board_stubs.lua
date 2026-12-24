-- extra stubs for the board tests
g_server = {}
g_client = nil
g_dedicatedServer = {}
g_time = 100000
FillType = {DIESEL = 1, WATER = 2, STRAW = 3}
MissionStatus = {RUNNING = 2, PREPARING = 3}
VehiclePropertyState = {MISSION = 9}
ProductionPoint = ProductionPoint or {}
ProductionPoint.PROD_STATUS = {INACTIVE = 0, RUNNING = 1, MISSING_INPUTS = 2, NO_OUTPUT_SPACE = 3}

local function conn(name)
    return {name = name, events = {}, sendEvent = function(self, e) table.insert(self.events, e) end, getIsServer = function() return false end}
end
CONN = {anna = conn("anna"), ben = conn("ben"), carl = conn("carl")}
local function user(id, nick, c, admin)
    return {getId = function() return id end, getUniqueUserId = function() return "u" .. id end, getNickname = function() return nick end,
        getConnection = function() return c end, getIsMasterUser = function() return admin == true end}
end
USERS = {user(2, "Anna", CONN.anna), user(3, "Ben", CONN.ben), user(4, "Carl", CONN.carl, false)}
local farmOf = {[2] = 1, [3] = 1, [4] = 2}
g_farmManager = {
    getFarmByUserId = function(_, id) return {farmId = farmOf[id], isUserFarmManager = function() return false end} end,
    getFarmById = function(_, id) return {farmId = id, name = "Hof " .. id} end,
}

local levels = {[10] = 0, [11] = 50}
PROD = {status = 2, cyclesPerMinute = 1, costsPerActiveMinute = 2, name = "Mehl",
    inputs = {{type = 10, amount = 1}}, outputs = {{type = 11, amount = 1}}}
PP = {productions = {PROD}, activeProductions = {PROD}, owningPlaceable = {uniqueId = "mill"},
    getName = function() return "Muehle" end, getOwnerFarmId = function() return 1 end,
    storage = {getFillLevel = function(_, ft) return levels[ft] or 0 end, getCapacity = function() return 1000 end}}
FOOD = {500}
STABLE = {uniqueId = "stall", spec_husbandryAnimals = {}, spec_husbandryWater = {fillType = 2}, getName = function() return "Kuhstall" end,
    getOwnerFarmId = function() return 1 end, getNumOfAnimals = function() return 5 end, getMaxNumOfAnimals = function() return 20 end,
    getTotalFood = function() return FOOD[1] end, getFoodCapacity = function() return 1000 end,
    getHusbandryFillLevel = function() return 100 end, getHusbandryCapacity = function() return 1000 end}
TRACTOR = {uniqueId = "t1", spec_motorized = {}, spec_drivable = {}, getOwnerFarmId = function() return 1 end,
    getConsumerFillUnitIndex = function(_, ft) return ft == 1 and 1 or nil end,
    getFillUnitFillLevelPercentage = function() return 0.05 end, getFullName = function() return "Fendt" end}
g_missionManager = {missions = {{farmId = 1, status = 2, uniqueId = "m1", getTitle = function() return "Dreschen" end,
    field = {farmland = {id = 7}}, completion = 0.5}}}
g_currentMission = {
    missionInfo = {savegameDirectory = TMP .. "/savegame1"},
    environment = {daysPerPeriod = 1},
    userManager = {getUsers = function() return USERS end},
    getServerUserId = function() return 1 end,
    productionChainManager = {productionPoints = {PP}},
    placeableSystem = {placeables = {STABLE}},
    vehicleSystem = {vehicles = {TRACTOR}},
}
createFolder(TMP .. "/savegame1")
createFolder(TMP .. "/tempsavegame")
