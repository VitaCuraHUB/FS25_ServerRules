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
    if farm == nil or farm.isSpectator or farm.name == nil or string.match(tostring(farm.name), "%S") == nil then
        return nil
    end
    return farm.name
end

---A farm is free if nobody owns it (a ghost farm without a name still owns its land)
local function isFree(owner)
    if owner == nil or owner == 0 then
        return true
    end
    local farm = g_farmManager ~= nil and g_farmManager:getFarmById(owner) or nil
    return farm ~= nil and farm.isSpectator == true
end

local function getOwner(farmlandId)
    if g_farmlandManager == nil then
        return 0
    end
    return g_farmlandManager:getFarmlandOwner(farmlandId) or 0
end

local function formatMoney(value)
    -- Waehrung und Schreibweise wie im Spiel (Spieler koennen Dollar oder Pfund eingestellt haben)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        local ok, text = pcall(g_i18n.formatMoney, g_i18n, math.floor((value or 0) / 1000 + 0.5) * 1000, 0, true, true)
        if ok and type(text) == "string" then return text end
    end
    local s = tostring(math.floor((value or 0) / 1000 + 0.5) * 1000)
    s = string.reverse(s):gsub("(%d%d%d)", "%1."):reverse()
    return (string.gsub(s, "^%.", "")) .. " \226\130\172"    -- euro sign (UTF-8)
end

local function buildLabel(farm)
    local owner = getOwner(farm.farmlandId)
    local name = getFarmName(owner)
    local de = isGerman()
    local head
    if name ~= nil then
        head = ServerRulesRoles.text("farmOwned", name, farm.farmlandId)
    elseif not isFree(owner) then
        head = ServerRulesRoles.text("farmTaken", farm.farmlandId)
    else
        head = ServerRulesRoles.text("farmForSale", farm.farmlandId, formatMoney(farm.price))
    end
    if farm.buildings ~= nil and farm.buildings ~= "" then
        head = head .. (de and ". Geb\195\164ude: " or ". Buildings: ") .. farm.buildings
    end
    return head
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
            -- the map entry may already hold the full path
            local filename = name
            if not (string.find(name, "^%a:") or string.sub(name, 1, 1) == "/") then
                filename = Utils.getFilename(name, base)
            end
            -- no fileExists check: files inside mod zips are readable but not always reported as existing
            local okX, xml = pcall(loadXMLFile, "serverRulesMapPlaceables", filename)
            if not okX then
                xml = nil
            end
            if xml ~= nil and xml ~= 0 then
                local list = {}
                local i = 0
                while true do
                    local key = string.format("placeables.placeable(%d)", i)
                    if not hasXMLProperty(xml, key) then
                        break
                    end
                    local pos = getXMLString(xml, key .. "#position")
                    if pos ~= nil then
                        local x, _, z = string.match(pos, "^%s*(%S+)%s+(%S+)%s+(%S+)")
                        x, z = tonumber(x), tonumber(z)
                        if x ~= nil and z ~= nil then
                            table.insert(list, {x, z})
                        end
                    end
                    i = i + 1
                end
                delete(xml)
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

---Is the placeable a building of the map itself (not built by a player)?
local function isMapPlaceable(placeable, defaults, x, z)
    -- buildings built into the map i3d ("preplaced") have a uniqueId "preplaced_..."
    local uid = placeable.uniqueId or (placeable.getUniqueId ~= nil and placeable:getUniqueId()) or ""
    if string.sub(tostring(uid), 1, 10) == "preplaced_" then
        return true
    end
    -- the others stand in the map's default placeables list
    for _, p in ipairs(defaults or {}) do
        if math.abs(p[1] - x) < 3 and math.abs(p[2] - z) < 3 then
            return true
        end
    end
    return false
end

local function getPlaceableName(placeable)
    if placeable.spec_fence ~= nil then
        return nil
    end
    local ok, name = pcall(function() return placeable:getName() end)
    if ok and type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

local function getTypeName(placeable)
    return string.lower(tostring(placeable.typeName or (placeable.type ~= nil and placeable.type.name) or ""))
end

-- farm buildings next to the house (stable, silo, shed, storage, greenhouse/production); a house
-- alone (holiday home, guest room) or with a selling point is no farm (BR-163 field 37, 29.11.2026)
local FARM_BUILDING_WORDS = {"husbandry", "barn", "silo", "shed", "storage", "greenhouse", "production", "workshop", "stable"}

local function isFarmBuilding(placeable)
    local typeName = getTypeName(placeable)
    if string.find(typeName, "sell", 1, true) or string.find(typeName, "farmhouse", 1, true) then
        return false
    end
    for _, word in ipairs(FARM_BUILDING_WORDS) do
        if string.find(typeName, word, 1, true) then
            return true
        end
    end
    return placeable.spec_husbandry ~= nil or placeable.spec_silo ~= nil or placeable.spec_objectStorage ~= nil
        or placeable.spec_productionPoint ~= nil or placeable.spec_bunkerSilo ~= nil
end

---Map farmland ids excluded in serverRules.xml (<farms exclude="37 12"/>)
local function isExcluded(landId)
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    local list = rules ~= nil and rules.farmExclude or nil
    if list == nil then
        return false
    end
    for id in string.gmatch(list, "%d+") do
        if tonumber(id) == landId then
            return true
        end
    end
    return false
end

---Find all farms of the map (called once after loading)
function ServerRulesFarms.scan()
    local byLand = {}
    local list = {}
    if g_farmlandManager == nil then
        return list
    end
    local defaults, source = ServerRulesFarms.loadDefaultPositions()
    local all = {}
    local nHouses, nMap = 0, 0
    for _, placeable in pairs(getPlaceables()) do
        if type(placeable) == "table" and not placeable.isDeleted and placeable.rootNode ~= nil then
            local x, _, z = getWorldTranslation(placeable.rootNode)
            local fromMap = isMapPlaceable(placeable, defaults, x, z)
            local house = isFarmhouse(placeable)
            local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
            local landId = farmland ~= nil and farmland.id or 0
            table.insert(all, {placeable = placeable, fromMap = fromMap, landId = landId})
            if house then
                nHouses = nHouses + 1
                if fromMap then
                    nMap = nMap + 1
                end
            end
            -- a farm: a farmhouse of the map on a farmland (without a readable map list: every farmhouse)
            if house and (fromMap or defaults == nil) and landId > 0 then
                local entry = byLand[landId]
                if entry == nil then
                    entry = {farmlandId = landId, x = x, z = z, houses = 0, price = farmland.price, names = {}, nameOrder = {}, placeable = placeable}
                    byLand[landId] = entry
                    table.insert(list, entry)
                end
                entry.houses = entry.houses + 1
            end
        end
    end
    -- buildings of the map on each farm farmland (house first, then the others)
    for _, c in ipairs(all) do
        local entry = byLand[c.landId]
        if entry ~= nil and (c.fromMap or defaults == nil) then
            if isFarmBuilding(c.placeable) then
                entry.farmBuildings = (entry.farmBuildings or 0) + 1
            end
            local name = getPlaceableName(c.placeable)
            if name ~= nil then
                if entry.names[name] == nil then
                    entry.names[name] = 0
                    if isFarmhouse(c.placeable) then
                        table.insert(entry.nameOrder, 1, name)
                    else
                        table.insert(entry.nameOrder, name)
                    end
                end
                entry.names[name] = entry.names[name] + 1
            end
        end
    end
    -- keep only real farms: house plus at least one farm building, not excluded by the admin
    local kept = {}
    local dropped = {}
    for _, entry in ipairs(list) do
        if (entry.farmBuildings or 0) > 0 and not isExcluded(entry.farmlandId) then
            table.insert(kept, entry)
        else
            table.insert(dropped, tostring(entry.farmlandId))
        end
    end
    list = kept
    ServerRulesFarms.dropped = table.concat(dropped, ",")
    for _, entry in ipairs(list) do
        local parts = {}
        for i, name in ipairs(entry.nameOrder) do
            if i > 5 then
                table.insert(parts, string.format("+%d", #entry.nameOrder - 5))
                break
            end
            local n = entry.names[name]
            table.insert(parts, n > 1 and string.format("%dx %s", n, name) or name)
        end
        entry.buildings = table.concat(parts, ", ")
    end
    ServerRulesFarms.diagnosis = string.format("%d Bauernhaeuser, davon %d aus der Karte, ohne Hofgebaeude/ausgeschlossen: %s (Liste %s, %d Eintraege)", nHouses, nMap, tostring(ServerRulesFarms.dropped),
        tostring(source), defaults ~= nil and #defaults or -1)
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

---A point outside the farmhouse: its player spawn point (farmhouse spawnNode), otherwise 15 m in front
-- of the house, otherwise the house position
function ServerRulesFarms.getOutsidePoint(farm)
    local placeable = farm.placeable
    if placeable ~= nil then
        local spec = placeable.spec_farmhouse
        local node = spec ~= nil and (spec.spawnNode or spec.spawnPoint or spec.playerSpawnNode) or nil
        if node ~= nil and node ~= 0 and entityExists ~= nil and entityExists(node) then
            local x, _, z = getWorldTranslation(node)
            farm.outside = "Spawnpunkt"
            return x, z
        end
        if placeable.rootNode ~= nil then
            local x, _, z = localToWorld(placeable.rootNode, 0, 0, 15)
            farm.outside = "15 m vor dem Haus"
            return x, z
        end
    end
    return farm.x, farm.z
end

local function createHotspot(farm)
    if PlaceableHotspot == nil or g_currentMission == nil or g_currentMission.addMapHotspot == nil then
        return nil
    end
    local hotspot = PlaceableHotspot.new()
    -- like the game's own building markers: bound to the farmhouse (without a placeable the map
    -- drawing failed: PlaceableHotspot.lua:225 'width' of nil, 29.11.2026)
    if farm.placeable ~= nil and hotspot.setPlaceable ~= nil then
        hotspot:setPlaceable(farm.placeable)
    end
    if ServerRulesFarms.hotspotType ~= nil and hotspot.setPlaceableType ~= nil then
        hotspot:setPlaceableType(ServerRulesFarms.hotspotType)
    end
    -- marker and "visit" point OUTSIDE the house (teleporting to the house centre put players inside
    -- the building without a way out, BR-163 field 61, 29.11.2026); also keeps our symbol off the
    -- game's own building symbol
    local px, pz = ServerRulesFarms.getOutsidePoint(farm)
    hotspot:setWorldPosition(px, pz)
    if hotspot.setTeleportWorldPosition ~= nil and g_terrainNode ~= nil then
        local y = getTerrainHeightAtWorldPos(g_terrainNode, px, 0, pz)
        hotspot:setTeleportWorldPosition(px, y + 0.5, pz)
    end
    if hotspot.setOwnerFarmId ~= nil and AccessHandler ~= nil and AccessHandler.EVERYONE ~= nil then
        hotspot:setOwnerFarmId(AccessHandler.EVERYONE)
    end
    if hotspot.setVisible ~= nil then
        hotspot:setVisible(true)
    end
    -- safety net: a hotspot always needs a size and an icon
    if (hotspot.width == nil or hotspot.height == nil) and getNormalizedScreenValues ~= nil then
        hotspot.width, hotspot.height = getNormalizedScreenValues(40, 40)
    end
    if hotspot.icon == nil and g_overlayManager ~= nil and g_overlayManager.createOverlay ~= nil then
        hotspot.width, hotspot.height = getNormalizedScreenValues(40, 40)
        hotspot.icon = g_overlayManager:createOverlay("mapHotspots.other", 0, 0, hotspot.width, hotspot.height)
    end
    if hotspot.icon == nil then
        ServerRules.log("Warnung: Hof-Marker ohne Symbol - nicht gesetzt")
        return nil
    end
    -- safety net: if drawing this marker ever fails, take it off the map once instead of
    -- breaking the whole map with an error in every frame
    local originalDraw = hotspot.draw
    if type(originalDraw) == "function" then
        hotspot.draw = function(self, ...)
            local ok, err = pcall(originalDraw, self, ...)
            if not ok and not self.serverRulesBroken then
                self.serverRulesBroken = true
                ServerRules.log("FEHLER Hof-Marker beim Zeichnen, Marker entfernt: %s", tostring(err))
                if self.setVisible ~= nil then
                    pcall(self.setVisible, self, false)
                end
                ServerRulesFarms.pendingRemove = ServerRulesFarms.pendingRemove or {}
                table.insert(ServerRulesFarms.pendingRemove, self)
            end
        end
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
        ServerRules.debug("Diagnose Hof-Markierung: Typ %s, setName %s, Typen: %s", tostring(typeName),
            tostring(PlaceableHotspot.setName ~= nil or (MapHotspot ~= nil and MapHotspot.setName ~= nil)), table.concat(keys, ","))
    end
    local isPlayer = g_currentMission ~= nil and g_currentMission.getIsClient ~= nil and g_currentMission:getIsClient()
    if isPlayer and not ServerRulesFarms.isEnabled("farmMarkers") then
        isPlayer = false    -- markers switched off on the server (serverRules.xml <farms markers="false"/>)
    end
    local parts = {}
    for _, farm in ipairs(result) do
        farm.label = buildLabel(farm)
        ServerRulesFarms.getOutsidePoint(farm)
        table.insert(parts, string.format("Grundstueck %d (Besitzer %d, Besuchen: %s): %s", farm.farmlandId, getOwner(farm.farmlandId),
            tostring(farm.outside or "Hausmitte"), tostring(farm.buildings)))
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
    ServerRules.log("Hoefe auf der Karte: %d", #result)
    ServerRules.debug("Diagnose Hoefe: [%s] (%s)%s", tostring(ServerRulesFarms.diagnosis), table.concat(parts, "; "),
        isPlayer and string.format(", Markierung %s", tostring(typeName)) or "")
end

---Switch from the server's rules (default on)
function ServerRulesFarms.isEnabled(name)
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    return rules == nil or rules[name] ~= false
end

---Show the farm count once after joining
local function showNotice()
    local farms = ServerRulesFarms.farms
    if ServerRulesFarms.noticeShown or farms == nil or #farms == 0 or not ServerRulesFarms.isEnabled("farmNotice") then
        return
    end
    local m = g_currentMission
    if m == nil or m.getIsClient == nil or not m:getIsClient() or m.addIngameNotification == nil then
        return
    end
    ServerRulesFarms.noticeShown = true
    local free = 0
    for _, farm in ipairs(farms) do
        if isFree(getOwner(farm.farmlandId)) then
            free = free + 1
        end
    end
    local text = ServerRulesRoles.text("noticeFarms", #farms, free)
    if free > 0 and ServerRulesFarms.isEnabled("farmMarkers") then
        text = text .. " " .. ServerRulesRoles.text("noticeMarked")
    end
    local kind = FSBaseMission ~= nil and FSBaseMission.INGAME_NOTIFICATION_INFO or nil
    m:addIngameNotification(kind, text)
end

function ServerRulesFarms.update(dt)
    if ServerRulesFarms.farms == nil then
        -- normally built in onAllLoaded; fallback if that message did not come (e.g. on a client)
        ServerRulesFarms.waitTime = (ServerRulesFarms.waitTime or 0) + dt
        -- players: wait for the server's rules (switches), at most 30 s
        local rulesKnown = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() ~= nil
        if ServerRulesFarms.waitTime > 15000 or (g_server == nil and (rulesKnown or ServerRulesFarms.waitTime > 30000)) then
            ServerRulesFarms.init()
        end
        return
    end
    ServerRulesFarms.timer = ServerRulesFarms.timer + dt
    if ServerRulesFarms.timer < ServerRulesFarms.INTERVAL then
        return
    end
    ServerRulesFarms.timer = 0
    pcall(showNotice)
    -- markers that failed to draw are removed outside the drawing code
    if ServerRulesFarms.pendingRemove ~= nil then
        for _, hotspot in ipairs(ServerRulesFarms.pendingRemove) do
            if g_currentMission ~= nil and g_currentMission.removeMapHotspot ~= nil then
                pcall(g_currentMission.removeMapHotspot, g_currentMission, hotspot)
            end
            for _, farm in ipairs(ServerRulesFarms.farms) do
                if farm.hotspot == hotspot then
                    farm.hotspot = nil
                end
            end
        end
        ServerRulesFarms.pendingRemove = nil
    end
    -- names follow farmland purchases and farm renames
    for _, farm in ipairs(ServerRulesFarms.farms) do
        if farm.hotspot ~= nil then
            local label = buildLabel(farm)
            if label ~= farm.label then
                farm.label = label
                setHotspotName(farm.hotspot, label)
            end
            -- a bought farm needs no marker: the game shows its own building symbol (Alex, 29.11.2026)
            local visible = isFree(getOwner(farm.farmlandId))
            if visible ~= farm.visible and farm.hotspot.setVisible ~= nil then
                farm.visible = visible
                farm.hotspot:setVisible(visible)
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
    ServerRulesFarms.waitTime = 0
    ServerRulesFarms.noticeShown = false
    ServerRulesFarms.timer = 0
end
