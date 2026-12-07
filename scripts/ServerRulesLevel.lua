-- FS25_ServerRules - match the ground around a building to its floor slab (Alex, 07.12.2026, trial)
--
-- When a building is placed, the game levels the ground to the building's leveling areas - that is
-- the underside of the floor slab, so after placing there is a step (e.g. 20 cm) between the slab
-- and the ground. This function re-runs the game's own leveling of one building, but
--   1. lifted by the slab: the height comes from a raycast onto the building's floor (static
--      collision) inside its leveling areas, minus 2 cm,
--   2. with a gentle ramp outside: setOutsideAreaConstraints(rampWidth, atan(rampSlope %)).
-- It runs on the server through the game's terrain deformation queue (the same way as when a
-- building is placed). Vehicles/objects standing in the area are not protected by the deformation
-- (collision mask 0, otherwise the building itself blocks it), so the server refuses while a
-- vehicle stands in the area. Neighbouring buildings keep the game's protection (blocked area,
-- 10 cm).
--
-- Trigger: admin, Ctrl+R -> "Gelaende an Gebaeude angleichen", standing in or next to the building.
-- Switch: <build levelToBuilding="true" rampWidth="6" rampSlope="25"/> (server only). Default off.

ServerRulesLevel = {}
ServerRulesLevel.DEFAULT_RAMP_WIDTH = 6        -- m
ServerRulesLevel.DEFAULT_RAMP_SLOPE = 25       -- percent
ServerRulesLevel.SEARCH_RADIUS = 30            -- m from the building's root, if not standing inside
ServerRulesLevel.FLOOR_GAP = 0.02              -- terrain stays this much below the floor top
ServerRulesLevel.BUSY_TIMEOUT = 60000
ServerRulesLevel.busySince = nil

---Reads <build levelToBuilding="..." rampWidth="..." rampSlope="..."/>. nil if not set.
function ServerRulesLevel.readSettings(xml, key)
    local enabled = getXMLBool(xml, key .. "#levelToBuilding")
    if enabled == nil then
        return nil
    end
    local width = getXMLFloat(xml, key .. "#rampWidth") or ServerRulesLevel.DEFAULT_RAMP_WIDTH
    local slope = getXMLFloat(xml, key .. "#rampSlope") or ServerRulesLevel.DEFAULT_RAMP_SLOPE
    return {enabled = enabled, rampWidth = math.max(1, math.min(width, 30)), rampSlope = math.max(2, math.min(slope, 100))}
end

function ServerRulesLevel.getConfig()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    local c = rules ~= nil and rules.levelBuilding or nil
    if c == nil or c.enabled ~= true then
        return nil
    end
    return c
end

local function placeableName(placeable)
    if placeable.getName ~= nil then
        local ok, name = pcall(placeable.getName, placeable)
        if ok and name ~= nil and name ~= "" then
            return tostring(name)
        end
    end
    return tostring(placeable.configFileName or "?")
end

---true if x/z lies inside the parallelogram start/width/height (leveling area nodes)
function ServerRulesLevel.areaContains(area, x, z)
    if area == nil or area.start == nil or area.width == nil or area.height == nil then
        return false
    end
    local sx, _, sz = getWorldTranslation(area.start)
    local wx, _, wz = getWorldTranslation(area.width)
    local hx, _, hz = getWorldTranslation(area.height)
    local ux, uz = wx - sx, wz - sz
    local vx, vz = hx - sx, hz - sz
    local det = ux * vz - uz * vx
    if math.abs(det) < 0.0001 then
        return false
    end
    local dx, dz = x - sx, z - sz
    local a = (dx * vz - dz * vx) / det
    local b = (ux * dz - uz * dx) / det
    return a >= -0.05 and a <= 1.05 and b >= -0.05 and b <= 1.05
end

---Nearest building with leveling areas: one the position lies in, else the nearest root within SEARCH_RADIUS
function ServerRulesLevel.findPlaceable(x, z)
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if system == nil then
        return nil
    end
    local best, bestDist = nil, math.huge
    for _, placeable in pairs(system.placeables or {}) do
        local spec = placeable.spec_leveling
        if not placeable.isDeleted and spec ~= nil and spec.levelAreas ~= nil and #spec.levelAreas > 0
            and placeable.getDeformationObjects ~= nil and placeable.rootNode ~= nil then
            local inside = false
            for _, area in ipairs(spec.levelAreas) do
                if ServerRulesLevel.areaContains(area, x, z) then
                    inside = true
                    break
                end
            end
            local px, _, pz = getWorldTranslation(placeable.rootNode)
            local dist = math.sqrt((px - x) ^ 2 + (pz - z) ^ 2)
            if inside then
                dist = dist - 10000     -- inside always wins
            end
            if (inside or dist <= ServerRulesLevel.SEARCH_RADIUS) and dist < bestDist then
                best, bestDist = placeable, dist
            end
        end
    end
    return best
end

---Calls placeable:getDeformationObjects with TerrainDeformation methods temporarily wrapped.
-- capture.areas: {object, x, y, z, ax, ay, az, bx, by, bz}; capture.paint[object] = true for paint objects.
-- With lift ~= nil every area is lifted by lift and the outside constraints / collision mask are replaced.
function ServerRulesLevel.getObjects(placeable, lift, cfg)
    local TD = TerrainDeformation
    local capture = {areas = {}, paint = {}, outside = nil}
    local saved = {}
    local function wrap(name, fn)
        if type(TD[name]) == "function" then
            saved[name] = TD[name]
            local orig = TD[name]
            TD[name] = function(self, ...)
                return fn(orig, self, ...)
            end
        end
    end
    wrap("addArea", function(orig, self, x, y, z, ax, ay, az, bx, by, bz, ...)
        table.insert(capture.areas, {object = self, x = x, y = y, z = z, ax = ax, ay = ay, az = az, bx = bx, by = by, bz = bz})
        if lift ~= nil and type(y) == "number" then
            y = y + lift
        end
        return orig(self, x, y, z, ax, ay, az, bx, by, bz, ...)
    end)
    wrap("enablePaintingMode", function(orig, self, ...)
        capture.paint[self] = true
        return orig(self, ...)
    end)
    wrap("setOutsideAreaConstraints", function(orig, self, dist, slope, edge, ...)
        capture.outside = {dist, slope, edge}
        if lift ~= nil then
            return orig(self, cfg.rampWidth, math.atan(cfg.rampSlope / 100), edge, ...)
        end
        return orig(self, dist, slope, edge, ...)
    end)
    wrap("setDynamicObjectCollisionMask", function(orig, self, mask, ...)
        if lift ~= nil then
            return orig(self, 0, ...)
        end
        return orig(self, mask, ...)
    end)
    local ok, objects = pcall(placeable.getDeformationObjects, placeable, g_terrainNode, false, false)
    for name, fn in pairs(saved) do
        TD[name] = fn
    end
    if not ok then
        return nil, capture, tostring(objects)
    end
    return objects or {}, capture, nil
end

local function deleteObjects(objects)
    for _, object in ipairs(objects or {}) do
        pcall(function() object:delete() end)
    end
end

---Floor top above the leveling planes: median of (raycast hit - plane height). nil if nothing hit.
---Collision mask for floors: static objects, buildings, roads (no terrain, no vehicles/players)
function ServerRulesLevel.floorMask(withTerrain)
    if CollisionFlag == nil then
        return nil
    end
    local names = {"STATIC_OBJECT", "BUILDING", "ROAD", "STATIC_WORLD"}
    if withTerrain then
        table.insert(names, "TERRAIN")
    end
    local mask, seen = 0, {}
    for _, name in ipairs(names) do
        local v = CollisionFlag[name]
        if type(v) == "number" and v > 0 and not seen[v] then
            seen[v] = true
            mask = mask + v
        end
    end
    return mask > 0 and mask or nil
end

---Plane height of the leveling areas at x/z (nil if outside all)
function ServerRulesLevel.planeHeightAt(capture, x, z)
    for _, a in ipairs(capture.areas) do
        if not capture.paint[a.object] and type(a.ax) == "number" and type(a.bz) == "number" then
            local det = a.ax * a.bz - a.az * a.bx
            if math.abs(det) > 0.0001 then
                local dx, dz = x - a.x, z - a.z
                local u = (dx * a.bz - dz * a.bx) / det
                local v = (a.ax * dz - a.az * dx) / det
                if u >= -0.05 and u <= 1.05 and v >= -0.05 and v <= 1.05 then
                    return a.y + u * a.ay + v * a.by
                end
            end
        end
    end
    return nil
end

function ServerRulesLevel.measureLift(capture)
    local mask = ServerRulesLevel.floorMask(false)
    if RaycastUtil == nil or RaycastUtil.raycastClosest == nil or mask == nil then
        return nil, 0, "RaycastUtil/CollisionFlag fehlt"
    end
    local diffs = {}
    local samples = 0
    for _, a in ipairs(capture.areas) do
        if not capture.paint[a.object] and type(a.ax) == "number" and type(a.bz) == "number" then
            for _, u in ipairs({0.2, 0.5, 0.8}) do
                for _, v in ipairs({0.2, 0.5, 0.8}) do
                    local px = a.x + u * a.ax + v * a.bx
                    local py = a.y + u * a.ay + v * a.by
                    local pz = a.z + u * a.az + v * a.bz
                    samples = samples + 1
                    local hitId, _, hy = RaycastUtil.raycastClosest(px, py + 1.2, pz, 0, -1, 0, 2.4, mask)
                    if hitId ~= nil and hitId ~= 0 and type(hy) == "number" then
                        local d = hy - py
                        if d > -0.05 and d < 1.0 then
                            table.insert(diffs, d)
                        end
                    end
                end
            end
        end
    end
    if #diffs == 0 then
        return nil, samples, nil
    end
    table.sort(diffs)
    return diffs[math.floor((#diffs + 1) / 2)], samples, #diffs
end

---Bounding box (x/z) of the leveling areas
local function areaBounds(capture)
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, a in ipairs(capture.areas) do
        if not capture.paint[a.object] and type(a.ax) == "number" then
            for _, p in ipairs({{a.x, a.z}, {a.x + a.ax, a.z + a.az}, {a.x + a.bx, a.z + a.bz}, {a.x + a.ax + a.bx, a.z + a.az + a.bz}}) do
                minX, maxX = math.min(minX, p[1]), math.max(maxX, p[1])
                minZ, maxZ = math.min(minZ, p[2]), math.max(maxZ, p[2])
            end
        end
    end
    if minX == math.huge then
        return nil
    end
    return minX, maxX, minZ, maxZ
end

---Vehicles (incl. pallets, tools) standing in the box
function ServerRulesLevel.vehiclesIn(minX, maxX, minZ, maxZ)
    local n, example = 0, nil
    local system = g_currentMission.vehicleSystem
    for _, vehicle in pairs(system ~= nil and system.vehicles or {}) do
        if not vehicle.isDeleted and vehicle.rootNode ~= nil then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            if x >= minX and x <= maxX and z >= minZ and z <= maxZ then
                n = n + 1
                if example == nil then
                    local ok, name = pcall(function() return vehicle:getName() end)
                    example = ok and name or tostring(vehicle.configFileName)
                end
            end
        end
    end
    return n, example
end

local function playerPosition(connection, posText)
    if connection ~= nil and g_currentMission.getPlayerByConnection ~= nil then
        local ok, player = pcall(g_currentMission.getPlayerByConnection, g_currentMission, connection)
        if ok and player ~= nil and player.getPosition ~= nil then
            local x, y, z = player:getPosition()
            if type(x) == "number" then
                return x, z, y
            end
        end
    end
    if connection == nil and g_localPlayer ~= nil and g_localPlayer.getPosition ~= nil then
        local x, y, z = g_localPlayer:getPosition()
        if type(x) == "number" then
            return x, z, y
        end
    end
    local x, z, y = string.match(tostring(posText or ""), "^(%-?[%d%.]+);(%-?[%d%.]+);?(%-?[%d%.]*)$")
    if x ~= nil then
        return tonumber(x), tonumber(z), tonumber(y)
    end
    return nil
end

local function notify(connection, key, ...)
    ServerRulesRoles.notify(connection, key, ...)
end

---Server: admin action "levelBuilding" (posText = "x;z" of the player as fallback)
function ServerRulesLevel.run(connection, posText)
    local ok, err = pcall(ServerRulesLevel.runUnsafe, connection, posText)
    if not ok then
        ServerRulesLevel.busySince = nil
        ServerRules.log("FEHLER Gelaende angleichen: %s", tostring(err))
        notify(connection, "levelFailed", "?", tostring(err))
    end
end

function ServerRulesLevel.runUnsafe(connection, posText)
    local cfg = ServerRulesLevel.getConfig()
    if cfg == nil then
        notify(connection, "levelOff")
        return
    end
    local now = g_time or 0
    if ServerRulesLevel.busySince ~= nil and now - ServerRulesLevel.busySince < ServerRulesLevel.BUSY_TIMEOUT then
        notify(connection, "levelBusy")
        return
    end
    if TerrainDeformation == nil or g_terrainDeformationQueue == nil or g_terrainNode == nil then
        notify(connection, "levelFailed", "?", "TerrainDeformation fehlt")
        return
    end
    local x, z, y = playerPosition(connection, posText)
    if x == nil then
        notify(connection, "levelNoBuilding")
        return
    end
    local placeable = ServerRulesLevel.findPlaceable(x, z)
    if placeable == nil then
        ServerRules.log("Gelaende angleichen: kein Gebaeude bei %.1f / %.1f", x, z)
        notify(connection, "levelNoBuilding")
        return
    end
    local name = placeableName(placeable)

    -- pass 1: only look (areas, outside constraints), then measure the floor
    local objects, capture, err = ServerRulesLevel.getObjects(placeable, nil, cfg)
    deleteObjects(objects)
    if objects == nil then
        notify(connection, "levelFailed", name, tostring(err))
        return
    end
    local lift, samples, hits = ServerRulesLevel.measureLift(capture)
    local source = "Messpunkte"
    local plane = ServerRulesLevel.planeHeightAt(capture, x, z)
    local underPlayer, playerY = nil, y
    if lift == nil and plane ~= nil and type(y) == "number" then
        -- fallback 1: the floor right under the admin (he stands on the slab)
        local mask = ServerRulesLevel.floorMask(true)
        if RaycastUtil ~= nil and RaycastUtil.raycastClosest ~= nil and mask ~= nil then
            local hitId, _, hy = RaycastUtil.raycastClosest(x, y + 0.5, z, 0, -1, 0, 3, mask)
            if hitId ~= nil and hitId ~= 0 and type(hy) == "number" then
                underPlayer = hy
                local d = hy - plane
                if d > 0.03 and d < 1.0 then
                    lift, source = d, "unter dem Spieler"
                end
            end
        end
        -- fallback 2: the admin's own height (feet)
        if lift == nil then
            local d = y - plane
            if d > -0.05 and d < 1.0 then
                lift, source = d, "Spielerhoehe"
            end
        end
    end
    local o = capture.outside or {}
    ServerRules.log("Gelaende angleichen: %s (%s), %d Flaechen, Rand (%s, %s, %s), Boden %s von %d Messpunkten, Ebene %s, Spieler %s, unter Spieler %s, Anhebung %s (%s)",
        name, tostring(placeable.configFileName), #capture.areas, tostring(o[1]), tostring(o[2]), tostring(o[3]),
        tostring(hits), samples or 0, plane ~= nil and string.format("%.3f", plane) or "-",
        type(playerY) == "number" and string.format("%.3f", playerY) or "-",
        underPlayer ~= nil and string.format("%.3f", underPlayer) or "-",
        lift ~= nil and string.format("%.3f m", lift) or "-", source)
    if lift == nil then
        notify(connection, "levelNoFloor", name)
        return
    end
    lift = math.max(0, lift - ServerRulesLevel.FLOOR_GAP)

    local minX, maxX, minZ, maxZ = areaBounds(capture)
    if minX == nil then
        notify(connection, "levelNoFloor", name)
        return
    end
    local m = cfg.rampWidth
    local nVehicles, example = ServerRulesLevel.vehiclesIn(minX - m, maxX + m, minZ - m, maxZ + m)
    if nVehicles > 0 then
        ServerRules.log("Gelaende angleichen: %s abgelehnt - %d Fahrzeuge im Bereich (z. B. %s)", name, nVehicles, tostring(example))
        notify(connection, "levelVehicles", name, nVehicles, tostring(example))
        return
    end

    -- pass 2: the real objects, lifted, with ramp and without collision mask
    local objects2, capture2, err2 = ServerRulesLevel.getObjects(placeable, lift, cfg)
    if objects2 == nil then
        notify(connection, "levelFailed", name, tostring(err2))
        return
    end
    local jobs = {}
    for _, object in ipairs(objects2) do
        if capture2.paint[object] then
            pcall(function() object:delete() end)
        else
            table.insert(jobs, object)
        end
    end
    if #jobs == 0 then
        notify(connection, "levelFailed", name, "keine Planierflaeche")
        return
    end
    ServerRulesLevel.busySince = now
    local job = {index = 1, objects = jobs, name = name, connection = connection,
        bounds = {minX - m, maxX + m, minZ - m, maxZ + m}, lift = lift}
    function job.callback(self, errorCode, displacedVolume, blockedObjectName)
        local object = self.objects[self.index]
        pcall(function() object:delete() end)
        local success = TerrainDeformation.STATE_SUCCESS == nil or errorCode == TerrainDeformation.STATE_SUCCESS
        ServerRules.log("Gelaende angleichen: %s Teil %d/%d -> Status %s, Volumen %s, blockiert von %s", self.name, self.index,
            #self.objects, tostring(errorCode), tostring(displacedVolume), tostring(blockedObjectName))
        if not success then
            ServerRulesLevel.busySince = nil
            notify(self.connection, "levelFailed", self.name, "Status " .. tostring(errorCode))
            for i = self.index + 1, #self.objects do
                pcall(function() self.objects[i]:delete() end)
            end
            return
        end
        self.index = self.index + 1
        if self.objects[self.index] ~= nil then
            g_terrainDeformationQueue:queueJob(self.objects[self.index], false, "callback", self)
            return
        end
        ServerRulesLevel.busySince = nil
        local b = self.bounds
        pcall(function()
            if g_currentMission.aiSystem ~= nil then
                g_currentMission.aiSystem:setAreaDirty(b[1], b[2], b[3], b[4])
            end
        end)
        ServerRules.log("Gelaende angleichen: %s fertig (Anhebung %.2f m)", self.name, self.lift)
        notify(self.connection, "levelDone", self.name)
    end
    ServerRules.log("Gelaende angleichen: %s - Anhebung %.2f m, Rampe %.1f m mit %.0f %%, %d Teil(e)", name, lift, cfg.rampWidth, cfg.rampSlope, #jobs)
    notify(connection, "levelStarted", name, math.floor(lift * 100 + 0.5), cfg.rampWidth)
    g_terrainDeformationQueue:queueJob(jobs[1], false, "callback", job)
end
