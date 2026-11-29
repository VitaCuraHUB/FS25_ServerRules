-- FS25_ServerRules - mark the farms of the map on the map / PDA (I-35)
--
-- A "farm" is a farmland that carries a farmhouse placeable of the map (placeable type with
-- the farmhouse specialization). Works on every map without a list: the map itself says
-- which houses are farmhouses. One marker per farmland, numbered by farmland id:
--   "Hof 3 - zu kaufen (Grundstueck 12)"  or  "Hof 3 - <farm name> (Grundstueck 12)"
-- Each side builds its own markers (no network traffic). The server only writes the list
-- to the log. On joining, the player gets one short notice how many farms there are.

ServerRulesFarms = {}
ServerRulesFarms.farms = nil          -- list of {farmlandId, number, x, z, houses, hotspot, label}
ServerRulesFarms.timer = 0
ServerRulesFarms.INTERVAL = 5000
ServerRulesFarms.noticeShown = false
ServerRulesFarms.hotspotType = nil

local function isGerman()
    return g_languageShortName == nil or g_languageShortName == "de"
end

local function isFarmhouse(placeable)
    if placeable == nil or placeable.isDeleted then
        return false
    end
    if placeable.spec_farmhouse ~= nil then
        return true
    end
    local typeName = placeable.typeName or (placeable.type ~= nil and placeable.type.name) or ""
    return string.find(string.lower(tostring(typeName)), "farmhouse", 1, true) ~= nil
end

local function getPlaceables()
    local m = g_currentMission
    if m == nil then
        return {}
    end
    if m.placeableSystem ~= nil and m.placeableSystem.placeables ~= nil then
        return m.placeableSystem.placeables
    end
    return m.placeables or {}
end

local function getFarmName(farmId)
    if g_farmManager == nil or farmId == nil or farmId == 0 then
        return nil
    end
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm.isSpectator then
        return nil
    end
    return farm.name
end

local function getOwner(farmlandId)
    if g_farmlandManager == nil then
        return 0
    end
    return g_farmlandManager:getFarmlandOwner(farmlandId) or 0
end

local function buildLabel(farm)
    local owner = getOwner(farm.farmlandId)
    local name = getFarmName(owner)
    if isGerman() then
        if name ~= nil then
            return string.format("Hof %d - %s (Grundstueck %d)", farm.number, name, farm.farmlandId)
        end
        return string.format("Hof %d - zu kaufen (Grundstueck %d)", farm.number, farm.farmlandId)
    end
    if name ~= nil then
        return string.format("Farm %d - %s (farmland %d)", farm.number, name, farm.farmlandId)
    end
    return string.format("Farm %d - for sale (farmland %d)", farm.number, farm.farmlandId)
end

---Positions {x, z} of all placeables in the map's default list (modDesc map#defaultPlaceablesXMLFilename)
function ServerRulesFarms.loadDefaultPositions()
    local m = g_currentMission
    local info = m ~= nil and m.missionInfo or nil
    local map = nil
    if g_mapManager ~= nil and info ~= nil and info.mapId ~= nil then
        map = g_mapManager:getMapById(info.mapId)
    end
    local names = {}
    if info ~= nil then
        table.insert(names, info.defaultPlaceablesXMLFilename)
    end
    if map ~= nil then
        table.insert(names, map.defaultPlaceablesXMLFilename)
    end
    local base = (map ~= nil and map.baseDirectory) or (info ~= nil and info.baseDirectory) or ""
    for _, name in pairs(names) do
        if type(name) == "string" and name ~= "" then
            local filename = Utils.getFilename(name, base)
            local xml = XMLFile.loadIfExists("serverRulesMapPlaceables", filename)
            if xml ~= nil then
                local list = {}
                local i = 0
                while true do
                    local key = string.format("placeables.placeable(%d)", i)
                    if not xml:hasProperty(key) then
                        break
                    end
                    local pos = xml:getString(key .. "#position")
                    if pos ~= nil then
                        local x, _, z = string.match(pos, "^%s*(%S+)%s+(%S+)%s+(%S+)")
                        x, z = tonumber(x), tonumber(z)
                        if x ~= nil and z ~= nil then
                            table.insert(list, {x, z})
                        end
                    end
                    i = i + 1
                end
                xml:delete()
                return list, name
            end
        end
    end
    -- diagnosis: what the mission/map entries offer
    local keys = {}
    for _, t in ipairs({info or {}, map or {}}) do
        for k, v in pairs(t) do
            if type(k) == "string" and string.find(string.lower(k), "placeable", 1, true) then
                table.insert(keys, k .. "=" .. tostring(v))
            end
        end
    end
    return nil, "nicht gefunden (" .. table.concat(keys, ",") .. ")"
end

---Find all farms of the map (called once after loading)
function ServerRulesFarms.scan()
    local byLand = {}
    local list = {}
    if g_farmlandManager == nil then
        return list
    end
    -- farmhouses of the map itself (not built by players): their position is in the map's own
    -- default placeables list
    local defaults, source = ServerRulesFarms.loadDefaultPositions()
    local candidates = {}
    local nMap = 0
    for _, placeable in pairs(getPlaceables()) do
        if type(placeable) == "table" and isFarmhouse(placeable) and placeable.rootNode ~= nil then
            local x, _, z = getWorldTranslation(placeable.rootNode)
            -- buildings built into the map i3d itself ("preplaced") count as map buildings too
            local uid = placeable.uniqueId or (placeable.getUniqueId ~= nil and placeable:getUniqueId()) or ""
            local fromMap = string.sub(tostring(uid), 1, 10) == "preplaced_"
            for _, p in ipairs(fromMap and {} or defaults or {}) do
                if math.abs(p[1] - x) < 3 and math.abs(p[2] - z) < 3 then
                    fromMap = true
                    break
                end
            end
            if fromMap then
                nMap = nMap + 1
            end
            table.insert(candidates, {placeable = placeable, fromMap = fromMap, x = x, z = z})
        end
    end
    ServerRulesFarms.diagnosis = string.format("%d Bauernhaeuser, davon %d aus der Karte (Liste %s, %d Eintraege)", #candidates,
        nMap, tostring(source), defaults ~= nil and #defaults or -1)
    for _, c in ipairs(candidates) do
        local placeable = c.placeable
        -- without the map list (not readable) every farmhouse counts
        if c.fromMap or defaults == nil then
            local x, z = c.x, c.z
            local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
            if farmland ~= nil and farmland.id ~= nil and farmland.id > 0 then
                local entry = byLand[farmland.id]
                if entry == nil then
                    entry = {farmlandId = farmland.id, x = x, z = z, houses = 0, price = farmland.price}
                    byLand[farmland.id] = entry
                    table.insert(list, entry)
                end
                entry.houses = entry.houses + 1
            end
        end
    end
    table.sort(list, function(a, b) return a.farmlandId < b.farmlandId end)
    for i, farm in ipairs(list) do
        farm.number = i
    end
    return list
end

local function chooseHotspotType()
    if PlaceableHotspot == nil or PlaceableHotspot.TYPE == nil then
        return nil
    end
    for _, name in ipairs({"FARMHOUSE", "FARM_HOUSE", "FARM", "HOUSE", "EXCLAMATION_MARK"}) do
        if PlaceableHotspot.TYPE[name] ~= nil then
            return PlaceableHotspot.TYPE[name], name
        end
    end
    return nil
end

local function createHotspot(farm)
    if PlaceableHotspot == nil or g_currentMission == nil or g_currentMission.addMapHotspot == nil then
        return nil
    end
    local hotspot = PlaceableHotspot.new()
    if ServerRulesFarms.hotspotType ~= nil and hotspot.setPlaceableType ~= nil then
        hotspot:setPlaceableType(ServerRulesFarms.hotspotType)
    end
    hotspot:setWorldPosition(farm.x, farm.z)
    if hotspot.setTeleportWorldPosition ~= nil and g_terrainNode ~= nil then
        local y = getTerrainHeightAtWorldPos(g_terrainNode, farm.x, 0, farm.z)
        hotspot:setTeleportWorldPosition(farm.x, y + 0.5, farm.z)
    end
    if hotspot.setOwnerFarmId ~= nil and AccessHandler ~= nil and AccessHandler.EVERYONE ~= nil then
        hotspot:setOwnerFarmId(AccessHandler.EVERYONE)
    end
    if hotspot.setVisible ~= nil then
        hotspot:setVisible(true)
    end
    hotspot.isServerRulesFarm = true
    g_currentMission:addMapHotspot(hotspot)
    return hotspot
end

local function setHotspotName(hotspot, label)
    if hotspot == nil then
        return
    end
    if hotspot.setName ~= nil then
        hotspot:setName(label)
    else
        hotspot.name = label
    end
end

---Build the list and (on a player's game) the map markers
function ServerRulesFarms.init()
    if ServerRulesFarms.farms ~= nil then
        return
    end
    local ok, result = pcall(ServerRulesFarms.scan)
    if not ok then
        ServerRules.log("Warnung: Hoefe suchen: %s", tostring(result))
        ServerRulesFarms.farms = {}
        return
    end
    ServerRulesFarms.farms = result
    local typeName
    ServerRulesFarms.hotspotType, typeName = chooseHotspotType()
    if PlaceableHotspot ~= nil then
        local keys = {}
        for k, _ in pairs(PlaceableHotspot.TYPE or {}) do
            table.insert(keys, tostring(k))
        end
        table.sort(keys)
        ServerRules.log("Diagnose Hof-Markierung: Typ %s, setName %s, Typen: %s", tostring(typeName),
            tostring(PlaceableHotspot.setName ~= nil or (MapHotspot ~= nil and MapHotspot.setName ~= nil)), table.concat(keys, ","))
    end
    local isPlayer = g_currentMission ~= nil and g_currentMission.getIsClient ~= nil and g_currentMission:getIsClient()
    local parts = {}
    for _, farm in ipairs(result) do
        farm.label = buildLabel(farm)
        table.insert(parts, string.format("%d=Grundstueck %d (%d Haus/Haeuser, Besitzer %d)", farm.number, farm.farmlandId, farm.houses, getOwner(farm.farmlandId)))
        if isPlayer then
            local okH, hotspot = pcall(createHotspot, farm)
            if okH then
                farm.hotspot = hotspot
                setHotspotName(hotspot, farm.label)
            else
                ServerRules.log("Warnung: Hof-Markierung %d: %s", farm.number, tostring(hotspot))
            end
        end
    end
    ServerRules.log("Hoefe auf der Karte: %d [%s] (%s)%s", #result, tostring(ServerRulesFarms.diagnosis), table.concat(parts, "; "),
        isPlayer and string.format(", Markierung %s", tostring(typeName)) or "")
end

---Show the farm count once after joining
local function showNotice()
    local farms = ServerRulesFarms.farms
    if ServerRulesFarms.noticeShown or farms == nil or #farms == 0 then
        return
    end
    local m = g_currentMission
    if m == nil or m.getIsClient == nil or not m:getIsClient() or m.addIngameNotification == nil then
        return
    end
    ServerRulesFarms.noticeShown = true
    local free = 0
    for _, farm in ipairs(farms) do
        if getFarmName(getOwner(farm.farmlandId)) == nil then
            free = free + 1
        end
    end
    local text
    if isGerman() then
        text = string.format("Auf dieser Karte gibt es %d Hoefe (%d noch frei) - sie sind auf der Karte markiert.", #farms, free)
    else
        text = string.format("This map has %d farms (%d still for sale) - they are marked on the map.", #farms, free)
    end
    local kind = FSBaseMission ~= nil and FSBaseMission.INGAME_NOTIFICATION_INFO or nil
    m:addIngameNotification(kind, text)
end

function ServerRulesFarms.update(dt)
    if ServerRulesFarms.farms == nil then
        return    -- built in onAllLoaded, when all map placeables exist
    end
    ServerRulesFarms.timer = ServerRulesFarms.timer + dt
    if ServerRulesFarms.timer < ServerRulesFarms.INTERVAL then
        return
    end
    ServerRulesFarms.timer = 0
    pcall(showNotice)
    -- names follow farmland purchases and farm renames
    for _, farm in ipairs(ServerRulesFarms.farms) do
        if farm.hotspot ~= nil then
            local label = buildLabel(farm)
            if label ~= farm.label then
                farm.label = label
                setHotspotName(farm.hotspot, label)
            end
        end
    end
end

function ServerRulesFarms.delete()
    if ServerRulesFarms.farms ~= nil then
        for _, farm in ipairs(ServerRulesFarms.farms) do
            if farm.hotspot ~= nil then
                if g_currentMission ~= nil and g_currentMission.removeMapHotspot ~= nil then
                    pcall(g_currentMission.removeMapHotspot, g_currentMission, farm.hotspot)
                end
                if farm.hotspot.delete ~= nil then
                    pcall(farm.hotspot.delete, farm.hotspot)
                end
                farm.hotspot = nil
            end
        end
    end
    ServerRulesFarms.farms = nil
    ServerRulesFarms.noticeShown = false
    ServerRulesFarms.timer = 0
end
