-- minimal engine stubs for the offline tests
g_currentModName = "FS25_ServerRules"
g_currentModDirectory = "mod/"
g_time = 100000
LOG = {}
print = function(...) table.insert(LOG, tostring((...))) end

function Class(c, base)
    return {__index = c}
end
Event = {new = function(mt) return setmetatable({}, mt) end}
function InitEventClass() end
Utils = {
    prependedFunction = function(a, b)
        return function(...) b(...) if a ~= nil then return a(...) end end
    end,
    appendedFunction = function(a, b)
        return function(...) if a ~= nil then a(...) end return b(...) end
    end,
    overwrittenFunction = function(a, b)
        return function(self, ...) return b(self, a, ...) end
    end,
}
function addModEventListener(l) LISTENER = l end

-- network: a stream is a list, read in the order written
local function put(s, v) table.insert(s, v) end
local function get(s) return table.remove(s, 1) end
streamWriteString, streamWriteUInt8, streamWriteUInt16, streamWriteInt32, streamWriteFloat32 = put, put, put, put, put
streamReadString, streamReadUInt8, streamReadUInt16, streamReadInt32, streamReadFloat32 = get, get, get, get, get

CollisionFlag = {VEHICLE = 4, DYNAMIC_OBJECT = 8}
FarmManager = {SPECTATOR_FARM_ID = 0}
MoneyType = {LOAN = 1}

local items = {
    {xmlFilename = "data/vehicles/a/tractor.xml", price = 100000, dailyUpkeep = 50, name = "Traktor", lifetime = 600, specs = {power = 100}},
    {xmlFilename = "data/vehicles/a/plow.xml", price = 10000, dailyUpkeep = 5, name = "Pflug", lifetime = 600, specs = {}},
}
ITEMS = items
g_storeManager = {
    getItems = function() return items end,
    getItemByXMLFilename = function(_, f)
        for _, i in ipairs(items) do if i.xmlFilename == f then return i end end
    end,
}

FARMS = {
    {farmId = 1, name = "Hof 1"},
    {farmId = 14, name = ""},
    {farmId = 15, name = "Zuschauer", isSpectator = true},
}
g_farmManager = {
    getFarms = function() return FARMS end,
    getFarmById = function(_, id)
        for _, f in ipairs(FARMS) do if f.farmId == id then return f end end
    end,
}

SAVED, SENT = {}, {}
g_server = {broadcastEvent = function(_, e) table.insert(SENT, e) end}
g_currentMission = {
    missionInfo = {savegameDirectory = TMP .. "/savegame1"},
    vehicleSystem = {vehicles = {}},
    playerSystem = {players = {}},
    placeableSystem = {placeables = {}},
}
createFolder(TMP .. "/savegame1")
createFolder(TMP .. "/tempsavegame")

BOARD = {}
ServerRulesBoardStub = {
    readSettings = function(xml, key)
        local e = getXMLBool(xml, key .. "#enabled")
        if e == nil then return nil end
        return {enabled = e, warnings = getXMLBool(xml, key .. "#warnings") ~= false}
    end,
}
for _, n in ipairs({"onMissionLoaded", "update", "onSave", "sendState", "delete"}) do
    ServerRulesBoardStub[n] = function() BOARD[n] = (BOARD[n] or 0) + 1 end
end
