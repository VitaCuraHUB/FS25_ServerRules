-- FS25_ServerRules - building outside the own land (I-34) and placement self test (I-33)
--
-- Setting (serverRules.xml):  <build anywhere="off|admin|roles|all"/>
--   off   = game default (only on own land)
--   admin = only the server admin
--   roles = admin + farms whose role has <build anywhere="true"/>
--   all   = everyone
-- Only the "is the land owned by the farm" answer is changed, and only while one of these runs
-- for an allowed player (all other checks stay):
--   client: ConstructionBrush.verifyAccess, ConstructionBrushPlaceable.verifyPlacement
--   both:   Landscaping.isModificationAreaOnOwnedLand (terraforming / leveling)
--   server: BuyPlaceableEvent.run, LandscapingSculptEvent.run (the connection decides who is asking)

ServerRulesBuild = {}
ServerRulesBuild.context = nil      -- connection of the event that is running right now (server)
ServerRulesBuild.testPlaceables = {}
ServerRulesBuild.testDeleteTimer = nil

local function getMode()
    local rules = ServerRules.getActiveRules()
    return (rules ~= nil and rules.buildAnywhere) or "off"
end

local function roleAllows(farmId)
    local role = ServerRulesRoles.getRoleOfFarm(farmId)
    return role ~= nil and role.buildAnywhere == true
end

---Server: may the user of this connection build outside the own land?
function ServerRulesBuild.isAllowedConnection(connection)
    local mode = getMode()
    if mode == "off" or connection == nil then
        return false
    end
    if mode == "all" then
        return true
    end
    if ServerRulesRoles.isAdminConnection(connection) then
        return true
    end
    if mode == "roles" then
        return roleAllows(ServerRulesRoles.getFarmIdOfConnection(connection))
    end
    return false
end

---Client: may the local player build outside the own land?
function ServerRulesBuild.isAllowedLocal()
    local mode = getMode()
    if mode == "off" or g_currentMission == nil then
        return false
    end
    if mode == "all" then
        return true
    end
    if g_currentMission.isMasterUser then
        return true
    end
    if mode == "roles" then
        return roleAllows(g_currentMission:getFarmId())
    end
    return false
end

local function isAllowedHere()
    if g_server ~= nil and ServerRulesBuild.context ~= nil then
        return ServerRulesBuild.isAllowedConnection(ServerRulesBuild.context)
    end
    if g_client ~= nil and g_server == nil then
        return ServerRulesBuild.isAllowedLocal()
    end
    return false
end

local function listFunctions(name, class)
    if type(class) ~= "table" then
        ServerRules.debug("Diagnose Bauen: %s fehlt", name)
        return
    end
    local names = {}
    for k, v in pairs(class) do
        if type(v) == "function" then
            table.insert(names, tostring(k))
        end
    end
    table.sort(names)
    ServerRules.debug("Diagnose Bauen: %s = %s", name, table.concat(names, ","))
end

function ServerRulesBuild.logDiagnostics()
    listFunctions("ConstructionBrush", ConstructionBrush)
    listFunctions("ConstructionBrushPlaceable", ConstructionBrushPlaceable)
    listFunctions("Landscaping", Landscaping)
    listFunctions("LandscapingSculptEvent", LandscapingSculptEvent)
    listFunctions("BuyPlaceableEvent", BuyPlaceableEvent)
    listFunctions("TerrainDeformation", TerrainDeformation)
    for _, cname in ipairs({"Landscaping", "TerrainDeformation", "LandscapingSculptEvent"}) do
        local cls = _G[cname]
        if type(cls) == "table" then
            local consts = {}
            for k, v in pairs(cls) do
                if type(v) == "number" or type(v) == "boolean" then
                    table.insert(consts, tostring(k) .. "=" .. tostring(v))
                elseif type(v) == "table" and type(k) == "string" and string.upper(k) == k then
                    for k2, v2 in pairs(v) do
                        if type(v2) == "number" then
                            table.insert(consts, k .. "." .. tostring(k2) .. "=" .. tostring(v2))
                        end
                    end
                end
            end
            table.sort(consts)
            ServerRules.debug("Diagnose Bauen: %s Konstanten = %s", cname, #consts > 0 and table.concat(consts, ",") or "-")
        end
    end
    if ConstructionBrush ~= nil and type(ConstructionBrush.ERROR) == "table" then
        local names = {}
        for k, v in pairs(ConstructionBrush.ERROR) do
            table.insert(names, tostring(k) .. "=" .. tostring(v))
        end
        table.sort(names)
        ServerRules.debug("Diagnose Bauen: ConstructionBrush.ERROR = %s", table.concat(names, ","))
    end
    for _, s in ipairs(ServerRulesBuild.SCAN or {}) do
        ServerRulesBuild.scanFunction(s[1], ServerRulesBuild.originals[s[1]])
    end
    ServerRules.debug("Diagnose Bauen: Modus build#anywhere = %s, %s Haken gesetzt (erwartet 19)", getMode(), tostring(ServerRulesBuild.hookCount))
end

-- While ignoreLand > 0 every "is this land owned by the farm" question answers yes.
-- It is only raised around the building checks of an allowed player, so all other checks stay as they are.
ServerRulesBuild.ignoreLand = 0

local function withLand(allowed, func, ...)
    if not allowed then
        return func(...)
    end
    ServerRulesBuild.ignoreLand = ServerRulesBuild.ignoreLand + 1
    local ok, a, b, c = pcall(func, ...)
    ServerRulesBuild.ignoreLand = ServerRulesBuild.ignoreLand - 1
    if not ok then
        error(a)
    end
    return a, b, c
end

local function hookLand(name)
    if FarmlandManager ~= nil and FarmlandManager[name] ~= nil then
        FarmlandManager[name] = Utils.overwrittenFunction(FarmlandManager[name], function(self, superFunc, ...)
            if ServerRulesBuild.ignoreLand > 0 then
                ServerRulesBuild.noteCheck(name, true, true)
                return true
            end
            local result = superFunc(self, ...)
            ServerRulesBuild.noteCheck(name, result, false)
            return result
        end)
        return true
    end
    return false
end

-- original functions (before our hooks), for the diagnosis below
ServerRulesBuild.originals = {}
local SCAN = {
    {"ConstructionBrush.verifyAccess (Kontrolle)", function() return ConstructionBrush and ConstructionBrush.verifyAccess end},
    {"ConstructionBrushPlaceable.verifyPlacement", function() return ConstructionBrushPlaceable and ConstructionBrushPlaceable.verifyPlacement end},
    {"BuyPlaceableEvent.run", function() return BuyPlaceableEvent and BuyPlaceableEvent.run end},
    {"BuyPlaceableEvent.onPlaceableBoughtCallback", function() return BuyPlaceableEvent and BuyPlaceableEvent.onPlaceableBoughtCallback end},
    {"BuyPlaceableData.buy", function() return BuyPlaceableData and BuyPlaceableData.buy end},
    {"LandscapingSculptEvent.run", function() return LandscapingSculptEvent and LandscapingSculptEvent.run end},
    {"Landscaping.sculpt", function() return Landscaping and Landscaping.sculpt end},
    {"Landscaping.onSculptingValidated", function() return Landscaping and Landscaping.onSculptingValidated end},
    {"Landscaping.isModificationAreaOnOwnedLand", function() return Landscaping and Landscaping.isModificationAreaOnOwnedLand end}
}
local KEYWORDS = {"Owned", "OwnedBy", "farmland", "Farmland", "verifyAccess", "verifyPlacement", "hasPlayerPermission",
    "isModificationAreaOnOwnedLand", "canFarmAccess", "getCanAccessLand", "NO_PERMISSION", "LAND_UNOWNED", "sculpt", "Landscaping"}

---Which ownership related names does a game function use? (string constants of the compiled function)
function ServerRulesBuild.scanFunction(name, fn)
    if type(fn) ~= "function" then
        ServerRules.debug("Diagnose Besitz: %s fehlt", name)
        return
    end
    if string.dump == nil then
        ServerRules.debug("Diagnose Besitz: string.dump nicht verfuegbar")
        return
    end
    local ok, code = pcall(string.dump, fn)
    if not ok or type(code) ~= "string" then
        ServerRules.debug("Diagnose Besitz: %s nicht lesbar (%s)", name, tostring(code))
        return
    end
    local found = {}
    for _, k in ipairs(KEYWORDS) do
        if string.find(code, k, 1, true) ~= nil then
            table.insert(found, k)
        end
    end
    ServerRules.debug("Diagnose Besitz: %s (%d Bytes) nutzt: %s", name, string.len(code), #found > 0 and table.concat(found, ",") or "-")
end

ServerRulesBuild.SCAN = SCAN
-- captured when this file is loaded: before any hook of this mod (roles hooks come later from Main)
for _, s in ipairs(SCAN) do
    local ok, fn = pcall(s[2])
    ServerRulesBuild.originals[s[1]] = ok and fn or nil
end

---Switch <build landscapeBuildingAreas="true"/> (server: own settings, player: synced rules)
function ServerRulesBuild.isBuildingAreaFree()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    return rules ~= nil and rules.landscapeBuildingAreas == true
end

-- Diagnosis lines are counted and written as one summary every DIAG_INTERVAL ms (sculpting sends
-- many events per second; 0.10.0 wrote two log lines per event).
ServerRulesBuild.DIAG_INTERVAL = 10000
ServerRulesBuild.diag = {}
ServerRulesBuild.diagTimer = 0

function ServerRulesBuild.count(key)
    if g_server == nil or not ServerRules.isDebug() then
        return
    end
    ServerRulesBuild.diag[key] = (ServerRulesBuild.diag[key] or 0) + 1
end

---Short text of all values (numbers, booleans, strings; tables only as "table")
function ServerRulesBuild.argText(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, math.min(n, 6) do
        local v = select(i, ...)
        if type(v) == "number" then
            table.insert(parts, string.format("%.4g", v))
        elseif type(v) == "table" then
            table.insert(parts, "table")
        else
            table.insert(parts, tostring(v))
        end
    end
    return "(" .. table.concat(parts, ", ") .. ")"
end

function ServerRulesBuild.flushDiag()
    local lines = {}
    for k, v in pairs(ServerRulesBuild.diag) do
        table.insert(lines, string.format("%d x %s", v, k))
    end
    table.sort(lines)
    for i = 1, math.min(#lines, 40) do
        ServerRules.debug("Diagnose Landschaftsbau (%d s): %s", ServerRulesBuild.DIAG_INTERVAL / 1000, lines[i])
    end
    ServerRulesBuild.diag = {}
end

---Server: counts the results of one landscaping check (which one says no?). Values are not changed.
-- Checks: only the result is counted (coordinates would make every call unique).
-- Callbacks (on...): their arguments are the result (e.g. an error code).
local function packValues(...)
    return {n = select("#", ...), ...}
end

local function watchLandscaping(name)
    if Landscaping == nil or type(Landscaping[name]) ~= "function" then
        return false
    end
    local isCallback = string.sub(name, 1, 2) == "on"
    Landscaping[name] = Utils.overwrittenFunction(Landscaping[name], function(self, superFunc, ...)
        if isCallback and g_server ~= nil then
            ServerRulesBuild.count(string.format("Landscaping.%s%s", name, ServerRulesBuild.argText((...))))
        end
        local r = packValues(superFunc(self, ...))
        if not isCallback and g_server ~= nil and name ~= "getCost" then
            ServerRulesBuild.count(string.format("Landscaping.%s -> %s", name, ServerRulesBuild.argText(unpack(r, 1, r.n))))
        end
        return unpack(r, 1, r.n)
    end)
    return true
end

-- diagnosis (server): does the server ask for land ownership while a player event runs?
ServerRulesBuild.contextName = nil
ServerRulesBuild.contextChecks = nil
function ServerRulesBuild.noteCheck(name, result, relaxed)
    if g_server ~= nil and ServerRulesBuild.contextName ~= nil and ServerRulesBuild.contextChecks ~= nil then
        local c = ServerRulesBuild.contextChecks
        c[name] = string.format("%s%s", tostring(result), relaxed and " (gelockert)" or "")
    end
end

ServerRulesBuild.inSculpt = 0
ServerRulesBuild.traced = {}
ServerRulesBuild.ENGINE = {"setTerrainDeformationBlockedAreaMap", "setTerrainDeformationBlockedAreaMaxDisplacement",
    "writeTerrainDeformationBlockedAreas", "setTerrainDeformationOutsideAreaConstraints"}
-- 0.10.4: the 0.10.3 test showed that Landscaping does not call the engine functions directly but the
-- methods of the Lua class TerrainDeformation (same names without "TerrainDeformation").
ServerRulesBuild.METHODS = {"setBlockedAreaMap", "setBlockedAreaMaxDisplacement", "setOutsideAreaConstraints",
    "setDynamicObjectCollisionMask", "setDynamicObjectMaxDisplacement"}

-- 0.10.6: the 0.10.5 log showed that sculpting passes no blocked area map at all, but limits the change
-- near objects of the landscaping collision mask (buildings, vehicles) to 3 cm (setDynamicObjectMaxDisplacement
-- 0.03) and in blocked areas to 1 cm. With the switch: mask 0, limits large - like CollisionMask.LANDSCAPING = 0
-- in FS25_paintAndTerraformAnywhere, but only while a player sculpts and only with the switch.
ServerRulesBuild.SCULPT_OVERRIDE = {
    setDynamicObjectCollisionMask = 0,
    setDynamicObjectMaxDisplacement = 50,
    setBlockedAreaMaxDisplacement = 50,
}

function ServerRulesBuild.getVehicleMask()
    if CollisionFlag == nil or CollisionFlag.VEHICLE == nil or CollisionFlag.DYNAMIC_OBJECT == nil then
        return 0
    end
    return CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT
end

local function wrapCall(tbl, name, label, isMap, skipFirst)
    local orig = tbl[name]
    if type(orig) ~= "function" then
        return false
    end
    local override = skipFirst == 2 and tbl == TerrainDeformation and ServerRulesBuild.SCULPT_OVERRIDE[name] or nil
    tbl[name] = function(...)
        local inSculpt = ServerRulesBuild.inSculpt > 0
        if isMap and inSculpt and ServerRulesBuild.isBuildingAreaFree() then
            ServerRulesBuild.count("Engine: Sperrkarte der Gebaeude beim Planieren weggelassen (" .. label .. ", Schalter landscapeBuildingAreas)")
            return
        end
        if override ~= nil and inSculpt and ServerRulesBuild.isBuildingAreaFree() then
            local vehicleMask = ServerRulesBuild.getVehicleMask()
            local value = override
            if name == "setDynamicObjectCollisionMask" then
                value = vehicleMask
            elseif name == "setDynamicObjectMaxDisplacement" and vehicleMask ~= 0 then
                return orig(...)        -- keep the game's small limit near vehicles
            end
            ServerRulesBuild.count(string.format("Engine: %s beim Planieren %s -> %s (Schalter landscapeBuildingAreas)", label,
                ServerRulesBuild.argText(select(2, ...)), tostring(value)))
            return orig((...), value)
        end
        if ServerRules.isDebug() then
            ServerRulesBuild.count(string.format("Engine: %s%s %s", label, inSculpt and " beim Planieren" or "",
                ServerRulesBuild.argText(select(skipFirst, ...))))
        end
        local key = label .. (inSculpt and "+" or "-")
        if isMap and g_server ~= nil and ServerRules.isDebug() and not ServerRulesBuild.traced[key] and debug ~= nil and debug.traceback ~= nil then
            ServerRulesBuild.traced[key] = true
            ServerRules.debug("Diagnose Landschaftsbau: %s%s aufgerufen von: %s", label, inSculpt and " (beim Planieren)" or "",
                string.gsub(tostring(debug.traceback("", 2)), "%s+", " "))
        end
        return orig(...)
    end
    return true
end

---Wraps the terrain deformation: engine functions (global table of the game, getfenv(0)) and the methods
-- of the class TerrainDeformation. Counted for the diagnosis; the blocked area map is left out while a
-- player sculpts if the switch is on.
function ServerRulesBuild.hookEngine()
    local G = getfenv ~= nil and getfenv(0) or _G
    local n, total = 0, #ServerRulesBuild.ENGINE + #ServerRulesBuild.METHODS
    for _, name in ipairs(ServerRulesBuild.ENGINE) do
        if wrapCall(G, name, name, name == "setTerrainDeformationBlockedAreaMap", 2) then
            n = n + 1
        end
    end
    if type(TerrainDeformation) == "table" then
        for _, name in ipairs(ServerRulesBuild.METHODS) do
            if wrapCall(TerrainDeformation, name, "TerrainDeformation." .. name, name == "setBlockedAreaMap", 2) then
                n = n + 1
            end
        end
    end
    ServerRules.debug("Diagnose Landschaftsbau: Engine-Funktionen ueberwacht: %d von %d", n, total)
    return n
end

function ServerRulesBuild.installHooks()
    local n = 0
    for _, name in ipairs({"getIsOwnedByFarmAlongLine", "getIsOwnedByFarmAtWorldPosition", "getCanAccessLandAtWorldPosition"}) do
        if hookLand(name) then
            n = n + 1
        end
    end
    -- client: construction brush (all brushes) and placeable placement
    if ConstructionBrush ~= nil and ConstructionBrush.verifyAccess ~= nil then
        ConstructionBrush.verifyAccess = Utils.overwrittenFunction(ConstructionBrush.verifyAccess, function(self, superFunc, ...)
            return withLand(ServerRulesBuild.isAllowedLocal(), superFunc, self, ...)
        end)
        n = n + 1
    end
    if ConstructionBrushPlaceable ~= nil and ConstructionBrushPlaceable.verifyPlacement ~= nil then
        ConstructionBrushPlaceable.verifyPlacement = Utils.overwrittenFunction(ConstructionBrushPlaceable.verifyPlacement, function(self, superFunc, ...)
            return withLand(ServerRulesBuild.isAllowedLocal(), superFunc, self, ...)
        end)
        n = n + 1
    end
    -- terraforming / leveling (client check and server check)
    if Landscaping ~= nil and Landscaping.isModificationAreaOnOwnedLand ~= nil then
        Landscaping.isModificationAreaOnOwnedLand = Utils.overwrittenFunction(Landscaping.isModificationAreaOnOwnedLand, function(self, superFunc, ...)
            return withLand(isAllowedHere(), superFunc, self, ...)
        end)
        n = n + 1
    end
    -- server: the events run with the connection of the player as context
    for _, cls in ipairs({LandscapingSculptEvent, BuyPlaceableEvent}) do
        if cls ~= nil and cls.run ~= nil then
            cls.run = Utils.overwrittenFunction(cls.run, function(self, superFunc, connection, ...)
                local old = ServerRulesBuild.context
                local oldName, oldChecks = ServerRulesBuild.contextName, ServerRulesBuild.contextChecks
                ServerRulesBuild.context = connection
                ServerRulesBuild.contextName = cls == BuyPlaceableEvent and "Kauf/Platzieren" or "Planieren"
                ServerRulesBuild.contextChecks = {}
                local allowed = g_server ~= nil and connection ~= nil and not connection:getIsServer() and ServerRulesBuild.isAllowedConnection(connection)
                local sculpting = cls == LandscapingSculptEvent and 1 or 0
                ServerRulesBuild.inSculpt = ServerRulesBuild.inSculpt + sculpting
                -- with the switch: hide the placement collision map of the buildings while the server sculpts
                local hm, pcm = nil, nil
                if sculpting == 1 and ServerRulesBuild.isBuildingAreaFree() and g_densityMapHeightManager ~= nil
                    and g_densityMapHeightManager.placementCollisionMap ~= nil then
                    hm = g_densityMapHeightManager
                    pcm = hm.placementCollisionMap
                    hm.placementCollisionMap = nil
                    ServerRulesBuild.count("Platzierungs-Sperrkarte beim Planieren ausgeblendet (Schalter landscapeBuildingAreas)")
                end
                local ok, a, b, c = pcall(withLand, allowed, superFunc, self, connection, ...)
                if hm ~= nil then
                    hm.placementCollisionMap = pcm
                end
                ServerRulesBuild.inSculpt = ServerRulesBuild.inSculpt - sculpting
                if g_server ~= nil and connection ~= nil and not connection:getIsServer() then
                    local parts = {}
                    for k, v in pairs(ServerRulesBuild.contextChecks or {}) do
                        table.insert(parts, k .. "=" .. v)
                    end
                    table.sort(parts)
                    ServerRulesBuild.count(string.format("Server-Event %s von Hof %s (erlaubt=%s): Besitz-Abfragen: %s", ServerRulesBuild.contextName,
                        tostring(ServerRulesRoles.getFarmIdOfConnection(connection)), tostring(allowed), #parts > 0 and table.concat(parts, ", ") or "keine"))
                end
                ServerRulesBuild.context = old
                ServerRulesBuild.contextName, ServerRulesBuild.contextChecks = oldName, oldChecks
                if not ok then
                    error(a)
                end
                return a, b, c
            end)
            n = n + 1
        end
    end
    for _, cls in ipairs({BuyPlaceableEvent, LandscapingSculptEvent}) do
        if cls ~= nil and cls.newServerToClient ~= nil then
            local orig = cls.newServerToClient
            local label = cls == BuyPlaceableEvent and "Kauf/Platzieren" or "Planieren"
            cls.newServerToClient = function(state, ...)
                if g_server ~= nil then
                    ServerRulesBuild.count(string.format("Antwort %s an Spieler: %s", label, ServerRulesBuild.argText(state, (...))))
                end
                return orig(state, ...)
            end
        end
    end
    -- <build landscapeBuildingAreas="true"/>: the placement area of a building (larger than its floor) blocks
    -- terraforming and painting; with the switch the area counts as free (server and players)
    if Landscaping ~= nil and Landscaping.isModificationAreaPlacementBlocked ~= nil then
        Landscaping.isModificationAreaPlacementBlocked = Utils.overwrittenFunction(Landscaping.isModificationAreaPlacementBlocked, function(self, superFunc, ...)
            local result = superFunc(self, ...)
            if result and ServerRulesBuild.isBuildingAreaFree() then
                ServerRulesBuild.count("Gebaeudeflaeche gesperrt -> freigegeben (Schalter landscapeBuildingAreas)")
                return false
            end
            return result
        end)
        n = n + 1
    end
    -- 0.10.3: the 0.10.2 test showed every check saying yes and the server answering "success", but the
    -- ground in a strip around the building did not move. Buildings write their area into the blocked
    -- area map of the terrain engine (writeTerrainDeformationBlockedAreas); every sculpt passes that map
    -- to the engine, which then leaves those pixels alone. With the switch the map is not passed while a
    -- player sculpts (placing buildings is not affected).
    if Landscaping ~= nil and type(Landscaping.sculpt) == "function" then
        Landscaping.sculpt = Utils.overwrittenFunction(Landscaping.sculpt, function(self, superFunc, ...)
            ServerRulesBuild.inSculpt = ServerRulesBuild.inSculpt + 1
            local r = packValues(pcall(superFunc, self, ...))
            ServerRulesBuild.inSculpt = ServerRulesBuild.inSculpt - 1
            if not r[1] then
                error(r[2])
            end
            return unpack(r, 2, r.n)
        end)
        n = n + 1
    end
    n = n + ServerRulesBuild.hookEngine()
    -- server diagnosis: results of the landscaping checks (counted, not changed)
    local watched = {}
    for _, name in ipairs({"isModificationAreaOnOwnedLand", "isModificationAreaPlacementBlocked", "hasObjectOverlapInModificationArea",
        "getCost", "onSculptingValidated", "onSculptingApplied"}) do
        if watchLandscaping(name) then
            table.insert(watched, name)
        end
    end
    ServerRules.debug("Diagnose Landschaftsbau: beobachtet %s", #watched > 0 and table.concat(watched, ",") or "-")
    ServerRulesBuild.hookCount = n
end
---------------------------------------------------------------------------------------------------
-- Self test (server): load placeables listed in serverRules.xml once, log the result, remove them.
--   <test><placeable xml="fs25_serverrules_gebaeude/placeables/x.xml" x="0" z="0"/></test>

function ServerRulesBuild.runPlacementTest()
    if g_server == nil or g_storeManager == nil or PlaceableLoadingData == nil then
        return
    end
    local path = ServerRules.getSettingsDirectory() .. ServerRules.SETTINGS_FILENAME
    if not fileExists(path) then
        return
    end
    local xml = loadXMLFile("ServerRulesTest", path)
    if xml == nil or xml == 0 then
        return
    end
    local i = 0
    while i < 20 do
        local key = string.format("serverRules.test.placeable(%d)", i)
        if not hasXMLProperty(xml, key) then
            break
        end
        local want = string.lower(getXMLString(xml, key .. "#xml") or "")
        local x = getXMLFloat(xml, key .. "#x") or 0
        local z = getXMLFloat(xml, key .. "#z") or 0
        local farm = getXMLInt(xml, key .. "#farm") or 0
        local storeItem = nil
        for _, si in ipairs(g_storeManager:getItems()) do
            if want ~= "" and si.xmlFilenameLower ~= nil and string.find(si.xmlFilenameLower, want, 1, true) ~= nil then
                storeItem = si
                break
            end
        end
        if storeItem == nil then
            ServerRules.log("Test: Artikel '%s' nicht im Shop", want)
        else
            ServerRules.log("Test: Artikel im Shop: '%s' Preis %s, Datei %s, Bild %s", tostring(storeItem.name),
                tostring(storeItem.price), tostring(storeItem.xmlFilename), tostring(storeItem.imageFilename))
            local y = getTerrainHeightAtWorldPos(g_currentMission.terrainRootNode, x, 0, z)
            local data = PlaceableLoadingData.new()
            data:setStoreItem(storeItem)
            data:setOwnerFarmId(farm)
            local landOwner = g_farmlandManager ~= nil and g_farmlandManager:getOwnerIdAtWorldPosition(x, z) or "?"
            ServerRules.log("Test: Platz %.0f/%.0f, Land gehoert Hof %s, Gebaeude fuer Hof %d", x, z, tostring(landOwner), farm)
            data:setPosition(x, y, z)
            data:setRotation(0, 0, 0)
            if data.setIsSaved ~= nil then
                data:setIsSaved(false)
            end
            local ok, err = pcall(data.load, data, ServerRulesBuild.onTestLoaded, ServerRulesBuild, {name = tostring(storeItem.name)})
            if not ok then
                ServerRules.log("Test: Laden fehlgeschlagen: %s", tostring(err))
            end
        end
        i = i + 1
    end
    delete(xml)
end

function ServerRulesBuild.onTestLoaded(target, placeable, loadingState, args)
    local name = type(args) == "table" and args.name or "?"
    if type(placeable) == "table" and placeable[1] ~= nil and placeable.rootNode == nil then
        placeable = placeable[1]
    end
    local okState = PlaceableLoadingState ~= nil and loadingState == PlaceableLoadingState.OK
    if type(placeable) == "table" and placeable.rootNode ~= nil then
        ServerRules.log("Test: '%s' geladen (Status %s, ok=%s), i3d %s, Besitzer %s", name, tostring(loadingState), tostring(okState),
            tostring(placeable.i3dFilename), tostring(placeable.getOwnerFarmId ~= nil and placeable:getOwnerFarmId() or "?"))
        table.insert(ServerRulesBuild.testPlaceables, placeable)
        ServerRulesBuild.testDeleteTimer = 5000
    else
        ServerRules.log("Test: '%s' NICHT geladen (Status %s)", name, tostring(loadingState))
    end
end

---------------------------------------------------------------------------------------------------
-- 0.10.5: free the blocked area of the farms' buildings (server). Every building writes its area into the
-- blocked area map of the terrain; selling it clears that with getDeformationObjects(terrain, true, false)
-- queued in g_terrainDeformationQueue (same call as FS25_RecentConstructionRefund before deleting).
-- With <build landscapeBuildingAreas="true"/> ServerRules runs that clearing for every building of a farm
-- (owner not 0) once it stands for UNBLOCK_DELAY ms; the building itself stays. The map is saved with the
-- savegame, so switching off does not block the areas again (placing a building again blocks its area).
-- 0.13.1: NO LONGER CALLED. Those jobs also smooth the ground around the building (outside area
-- constraints 5/10/1 m, 75 deg) and undid hand-made or levelled ground after every restart (Alex,
-- 07.12.2026). Since 0.10.6 the blocked-area limits are lifted while landscaping (installHooks), which
-- is all that is needed. The functions stay only for reference.
ServerRulesBuild.UNBLOCK_INTERVAL = 5000
ServerRulesBuild.UNBLOCK_DELAY = 30000
ServerRulesBuild.unblockTimer = 0
ServerRulesBuild.unblockLoggedDone = 0
ServerRulesBuild.unblockSeen = nil       -- placeable -> first seen (g_time) or true when done (weak keys)
ServerRulesBuild.unblockStats = {queued = 0, done = 0, none = 0, failed = 0}

local function terrainNode()
    if g_terrainNode ~= nil and g_terrainNode ~= 0 then
        return g_terrainNode
    end
    local m = g_currentMission
    if m ~= nil and m.terrainRootNode ~= nil and m.terrainRootNode ~= 0 then
        return m.terrainRootNode
    end
    return nil
end

---Queues the clearing of the blocked area of one placeable. Returns the number of jobs queued.
function ServerRulesBuild.unblockPlaceable(placeable)
    local terrain = terrainNode()
    if terrain == nil or g_terrainDeformationQueue == nil or placeable.getDeformationObjects == nil then
        return 0
    end
    local ok, objects = pcall(placeable.getDeformationObjects, placeable, terrain, true, false)
    if not ok or type(objects) ~= "table" then
        return 0
    end
    local n = 0
    for _, object in ipairs(objects) do
        local target = {object = object}
        target.callback = function(t)
            pcall(function() t.object:delete() end)
            ServerRulesBuild.unblockStats.done = ServerRulesBuild.unblockStats.done + 1
        end
        local queued = pcall(function() g_terrainDeformationQueue:queueJob(object, false, "callback", target) end)
        if queued then
            n = n + 1
        else
            ServerRulesBuild.unblockStats.failed = ServerRulesBuild.unblockStats.failed + 1
            pcall(function() object:delete() end)
        end
    end
    return n
end

function ServerRulesBuild.updateUnblock(dt)
    ServerRulesBuild.unblockTimer = ServerRulesBuild.unblockTimer - (dt or 0)
    if ServerRulesBuild.unblockTimer > 0 then
        return
    end
    ServerRulesBuild.unblockTimer = ServerRulesBuild.UNBLOCK_INTERVAL
    if not ServerRulesBuild.isBuildingAreaFree() then
        return
    end
    local ps = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if ps == nil or ps.placeables == nil then
        return
    end
    if ServerRulesBuild.unblockSeen == nil then
        ServerRulesBuild.unblockSeen = setmetatable({}, {__mode = "k"})
    end
    local now = g_time or 0
    local before = ServerRulesBuild.unblockStats.queued
    local buildings = 0
    for _, placeable in pairs(ps.placeables) do
        local seen = ServerRulesBuild.unblockSeen[placeable]
        local owner = placeable.getOwnerFarmId ~= nil and placeable:getOwnerFarmId() or placeable.ownerFarmId
        if seen ~= true and not placeable.isDeleted and owner ~= nil and owner ~= 0
            and (FarmManager == nil or owner ~= FarmManager.SPECTATOR_FARM_ID) then
            if seen == nil then
                ServerRulesBuild.unblockSeen[placeable] = now
            elseif now - seen >= ServerRulesBuild.UNBLOCK_DELAY then
                ServerRulesBuild.unblockSeen[placeable] = true
                local n = ServerRulesBuild.unblockPlaceable(placeable)
                if n > 0 then
                    ServerRulesBuild.unblockStats.queued = ServerRulesBuild.unblockStats.queued + n
                    buildings = buildings + 1
                else
                    ServerRulesBuild.unblockStats.none = ServerRulesBuild.unblockStats.none + 1
                end
            end
        end
    end
    local st = ServerRulesBuild.unblockStats
    if st.queued > before then
        ServerRules.log("Gebaeudeflaechen fuer Landschaftsbau freigegeben: %d Gebaeude, %d Auftraege (gesamt %d, fertig %d, ohne Sperrflaeche %d, Fehler %d)",
            buildings, st.queued - before, st.queued, st.done, st.none, st.failed)
    elseif st.done ~= ServerRulesBuild.unblockLoggedDone then
        ServerRulesBuild.unblockLoggedDone = st.done
        ServerRules.log("Gebaeudeflaechen: %d von %d Freigaben fertig", st.done, st.queued)
    end
end

function ServerRulesBuild.update(dt)
    ServerRulesBuild.diagTimer = ServerRulesBuild.diagTimer + (dt or 0)
    if ServerRulesBuild.diagTimer >= ServerRulesBuild.DIAG_INTERVAL then
        ServerRulesBuild.diagTimer = 0
        ServerRulesBuild.flushDiag()
    end
    if ServerRulesBuild.testDeleteTimer ~= nil then
        ServerRulesBuild.testDeleteTimer = ServerRulesBuild.testDeleteTimer - dt
        if ServerRulesBuild.testDeleteTimer <= 0 then
            ServerRulesBuild.testDeleteTimer = nil
            for _, p in ipairs(ServerRulesBuild.testPlaceables) do
                local ok, err = pcall(p.delete, p)
                ServerRules.log("Test: Gebaeude wieder entfernt (ok=%s %s)", tostring(ok), ok and "" or tostring(err))
            end
            ServerRulesBuild.testPlaceables = {}
        end
    end
end
