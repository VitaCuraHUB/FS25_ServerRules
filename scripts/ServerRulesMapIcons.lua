-- FS25_ServerRules - map icons for every vehicle, tool and trailer of a farm (Alex, 06.12.2026)
--
-- The game gives every vehicle a map hotspot. Its type (icon) comes from <mapHotspot type="..."/>
-- in the vehicle xml; without that entry the type is OTHER (Vehicle.lua). Many mod vehicles have no
-- entry (Paket 5: about 265 xml files) and are then hard or impossible to find on the map.
-- This only changes the TYPE of the game's own hotspot to one that matches the vehicle (cutter,
-- trailer, tool ...). The hotspot itself stays the game's: clickable, owner, attach-hiding, all as
-- usual. Nothing is created from scratch, nothing is drawn by ServerRules (0.6.1/0.6.2 lesson).
--
-- Runs on each player's game (and a listen server), never on the dedicated server (no map there).
-- Switch: <mapIcons vehicles="true"/> in serverRules.xml, synced to the players. Default off.
-- Pallets, big bags and other goods are left alone. Vehicles whose xml switches the hotspot off
-- (mapHotspot available="false", e.g. train wagons) stay without icon.

ServerRulesMapIcons = {}
ServerRulesMapIcons.SCAN_INTERVAL = 2000
ServerRulesMapIcons.timer = 0
ServerRulesMapIcons.done = nil            -- vehicles already looked at (weak keys)
ServerRulesMapIcons.changed = 0
ServerRulesMapIcons.logged = 0
ServerRulesMapIcons.warned = false

local function hasSpec(vehicle, name)
    return vehicle["spec_" .. name] ~= nil
end

local function typeName(vehicle)
    return string.lower(tostring(vehicle.typeName or (vehicle.type ~= nil and vehicle.type.name) or ""))
end

---Goods (pallet, big bag, bale ...) - never touched
function ServerRulesMapIcons.isGoods(vehicle)
    if hasSpec(vehicle, "pallet") or hasSpec(vehicle, "bigBag") or hasSpec(vehicle, "bale") then
        return true
    end
    local t = typeName(vehicle)
    return string.find(t, "pallet", 1, true) ~= nil or string.find(t, "bigbag", 1, true) ~= nil
end

local function hasWheels(vehicle)
    local spec = vehicle.spec_wheels
    return spec ~= nil and spec.wheels ~= nil and #spec.wheels > 0
end

---Type name for a vehicle without its own hotspot type
function ServerRulesMapIcons.chooseType(vehicle)
    local t = typeName(vehicle)
    if hasSpec(vehicle, "cutter") or string.find(t, "cutter", 1, true) ~= nil then
        return "CUTTER"
    end
    if hasSpec(vehicle, "combine") and (hasSpec(vehicle, "drivable") or hasSpec(vehicle, "motorized")) then
        return "HARVESTER"
    end
    if hasSpec(vehicle, "motorized") or hasSpec(vehicle, "drivable") or hasSpec(vehicle, "enterable") then
        return "TRACTOR"
    end
    if hasSpec(vehicle, "trailer") or hasSpec(vehicle, "dynamicMountAttacher") or string.find(t, "trailer", 1, true) ~= nil then
        return "TRAILER"
    end
    if hasWheels(vehicle) then
        return "TOOL_TRAILED"
    end
    return "TOOL"
end

local function resolveType(name)
    local types = VehicleHotspot ~= nil and VehicleHotspot.TYPE or nil
    if types == nil then
        return nil
    end
    return types[name] or types.TOOL
end

---Gives one vehicle a fitting icon if it has the default type. Returns true if changed.
function ServerRulesMapIcons.fix(vehicle)
    if vehicle == nil or vehicle.isDeleted or ServerRulesMapIcons.isGoods(vehicle) then
        return false
    end
    if VehiclePropertyState ~= nil and vehicle.propertyState == VehiclePropertyState.SHOP_CONFIG then
        return false
    end
    local other = VehicleHotspot.TYPE.OTHER
    if vehicle.mapHotspotType ~= nil and vehicle.mapHotspotType ~= other then
        return false        -- the vehicle xml chose its own icon
    end
    local hotspot = vehicle.mapHotspot
    if hotspot == nil or hotspot.setVehicleType == nil then
        return false        -- switched off in the xml (available="false") or not created by the game
    end
    local name = ServerRulesMapIcons.chooseType(vehicle)
    local newType = resolveType(name)
    if newType == nil or newType == other then
        return false
    end
    hotspot:setVehicleType(newType)
    vehicle.mapHotspotType = newType
    ServerRulesMapIcons.changed = ServerRulesMapIcons.changed + 1
    if ServerRulesMapIcons.logged < 10 then
        ServerRulesMapIcons.logged = ServerRulesMapIcons.logged + 1
        ServerRules.log("Kartensymbol: %s -> %s", tostring(vehicle.configFileName or vehicle.typeName), name)
    end
    return true
end

local function isEnabled()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    return rules ~= nil and rules.vehicleIcons == true
end

---Player's game: look at new vehicles every 2 s
function ServerRulesMapIcons.update(dt)
    if g_client == nil or g_currentMission == nil or g_currentMission.vehicleSystem == nil then
        return
    end
    if g_dedicatedServer ~= nil then
        return
    end
    ServerRulesMapIcons.timer = ServerRulesMapIcons.timer - (dt or 0)
    if ServerRulesMapIcons.timer > 0 then
        return
    end
    ServerRulesMapIcons.timer = ServerRulesMapIcons.SCAN_INTERVAL
    if not isEnabled() then
        return
    end
    if VehicleHotspot == nil or VehicleHotspot.TYPE == nil or VehicleHotspot.TYPE.OTHER == nil then
        if not ServerRulesMapIcons.warned then
            ServerRulesMapIcons.warned = true
            ServerRules.log("Kartensymbole: VehicleHotspot.TYPE fehlt - Funktion aus")
        end
        return
    end
    if ServerRulesMapIcons.done == nil then
        ServerRulesMapIcons.done = setmetatable({}, {__mode = "k"})
    end
    local before = ServerRulesMapIcons.changed
    for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles or {}) do
        if not ServerRulesMapIcons.done[vehicle] and vehicle.mapHotspot ~= nil then
            ServerRulesMapIcons.done[vehicle] = true
            local ok, err = pcall(ServerRulesMapIcons.fix, vehicle)
            if not ok and not ServerRulesMapIcons.fixWarned then
                ServerRulesMapIcons.fixWarned = true
                ServerRules.log("Warnung: Kartensymbol: %s", tostring(err))
            end
        end
    end
    -- diagnosis once: vehicles that have no hotspot at all although the xml allows one
    if not ServerRulesMapIcons.diagDone then
        ServerRulesMapIcons.diagDone = true
        local n, example = 0, nil
        for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles or {}) do
            if vehicle.mapHotspot == nil and vehicle.mapHotspotAvailable ~= false and not ServerRulesMapIcons.isGoods(vehicle) then
                n = n + 1
                example = example or tostring(vehicle.configFileName)
            end
        end
        ServerRules.debug("Kartensymbole: Diagnose - %d Fahrzeuge ohne Kartensymbol des Spiels%s", n,
            example ~= nil and (" (z. B. " .. example .. ")") or "")
    end
    if ServerRulesMapIcons.changed > before then
        ServerRules.log("Kartensymbole: %d Fahrzeuge/Geraete mit eigenem Symbol versehen (gesamt %d)",
            ServerRulesMapIcons.changed - before, ServerRulesMapIcons.changed)
    end
end

function ServerRulesMapIcons.reset()
    ServerRulesMapIcons.done = nil
    ServerRulesMapIcons.timer = 0
    ServerRulesMapIcons.changed = 0
    ServerRulesMapIcons.logged = 0
    ServerRulesMapIcons.diagDone = false
end
