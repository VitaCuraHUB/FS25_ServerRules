-- FS25_ServerRules - match the ground around a building to its floor slab (Alex, 07.12.2026)
--
-- Version 0.12: built from scratch after the 0.11 trials (night test on the server, 07.12.2026).
--
-- What the game does: when a building is placed, it levels the ground to the building's leveling
-- areas. Those areas are often much larger than the floor slab (garage: 13 x 18 m area, 12 x 16 m
-- slab), and with free placement the ground can stay far below the slab (garage: 20-50 cm step).
-- Re-running the game's own leveling does not help: its area, blocked area map and collision limits
-- leave a strip next to the building unchanged and its outside smoothing makes waves.
--
-- What this does (server, admin):
--   1. Floor: raycasts onto the building's collision inside its leveling areas; the most common height
--      is the floor top. The slab outline is the set of raster points (0.5 m) that hit that floor.
--   2. Target for every terrain vertex around the slab (signed distance to the slab edge d):
--        under the slab (d <= 0, up to 1.5 m in): floor - 4 cm (hidden, supports the edge)
--        edge (0 < d <= apron, default 1 m):      floor - 1 cm (flush, drive in without a step)
--        ramp (apron < d <= apron + L):            blends smoothly (smoothstep) into the existing ground
--      L = ramp length from the largest height difference at the end of the default ramp and the
--      maximum slope (rampSlope %), at least rampWidth, at most 25 m. Raise and lower both work.
--   3. Kept as they are: vertices under other buildings, roads, fences and map objects (collision,
--      not the virtual leveling area), vertices under vehicles/pallets. The ramp runs out towards them.
--   4. Applied with own TerrainDeformation objects (one small flat area per vertex, no blocked area
--      map, no collision limits), through the game's deformation queue. That queue result is sent to
--      all players by the game (seen by Alex in the 0.11 test). Chunks of 300 vertices; a failed chunk
--      is split and retried.
--   5. Check: deviation at the edge, largest slope, points left out - logged and shown to the admin.
--      The previous heights are kept in memory: "rueckgaengig" restores them (until a server restart).
--
-- Trigger: admin, Ctrl+R -> "Gelaende an Gebaeude angleichen". The building is the one the admin
-- looks at (camera centre), otherwise the one he stands in or next to.
-- Switch: <build levelToBuilding="true" rampWidth="6" rampSlope="25" apron="1"/> (server only).

ServerRulesLevel = {}
ServerRulesLevel.DEFAULT_RAMP_WIDTH = 6        -- m, shortest ramp
ServerRulesLevel.DEFAULT_RAMP_SLOPE = 25       -- percent, steepest ramp
ServerRulesLevel.DEFAULT_APRON = 1             -- m, flat strip at floor height
ServerRulesLevel.MAX_RAMP = 25                 -- m
ServerRulesLevel.SEARCH_RADIUS = 30            -- m from the building's root, if not standing inside
ServerRulesLevel.EDGE_GAP = 0.01               -- terrain at the edge this much below the floor top
ServerRulesLevel.UNDER_GAP = 0.04              -- terrain under the slab this much below the floor top
ServerRulesLevel.INNER = 1.5                   -- m under the slab that are changed
ServerRulesLevel.RASTER = 0.5                  -- m, slab raster
ServerRulesLevel.PROTECT_BLEND = 2             -- m, ramp runs out over this distance towards kept points
ServerRulesLevel.CHUNK = 300
ServerRulesLevel.BUSY_TIMEOUT = 120000
ServerRulesLevel.busySince = nil
ServerRulesLevel.last = nil                    -- undo: {name, pts}

---Reads <build levelToBuilding="..." .../>. nil if not set.
function ServerRulesLevel.readSettings(xml, key)
    local enabled = getXMLBool(xml, key .. "#levelToBuilding")
    if enabled == nil then
        return nil
    end
    local width = getXMLFloat(xml, key .. "#rampWidth") or ServerRulesLevel.DEFAULT_RAMP_WIDTH
    local slope = getXMLFloat(xml, key .. "#rampSlope") or ServerRulesLevel.DEFAULT_RAMP_SLOPE
    local apron = getXMLFloat(xml, key .. "#apron") or ServerRulesLevel.DEFAULT_APRON
    return {enabled = enabled, rampWidth = math.max(1, math.min(width, ServerRulesLevel.MAX_RAMP)),
        rampSlope = math.max(2, math.min(slope, 100)), apron = math.max(0, math.min(apron, 5))}
end

function ServerRulesLevel.getConfig()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    local c = rules ~= nil and rules.levelBuilding or nil
    if c == nil or c.enabled ~= true then
        return nil
    end
    c.apron = c.apron or ServerRulesLevel.DEFAULT_APRON
    return c
end

local function log(...)
    ServerRules.log(...)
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

local function smooth(t)
    if t <= 0 then
        return 0
    elseif t >= 1 then
        return 1
    end
    return t * t * (3 - 2 * t)
end

local function terrainHeight(x, z)
    return getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
end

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

local function raycastDown(x, y, z, dist, mask)
    local hitId, _, hy = RaycastUtil.raycastClosest(x, y, z, 0, -1, 0, dist, mask)
    if hitId ~= nil and hitId ~= 0 and type(hy) == "number" then
        return hitId, hy
    end
    return nil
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

---Building with leveling areas: one the position lies in, else the nearest root within radius
function ServerRulesLevel.findPlaceable(x, z, radius)
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if system == nil then
        return nil
    end
    radius = radius or ServerRulesLevel.SEARCH_RADIUS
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
            if (inside or dist <= radius) and dist < bestDist then
                best, bestDist = placeable, dist
            end
        end
    end
    return best
end

---Leveling areas of a placeable as the game passes them (getDeformationObjects, nothing applied).
-- Returns list of {x, y, z, ax, ay, az, bx, by, bz} (side vectors relative), without paint areas.
function ServerRulesLevel.getAreas(placeable)
    local TD = TerrainDeformation
    local areas, paint, saved = {}, {}, {}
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
        table.insert(areas, {object = self, x = x, y = y, z = z, ax = ax, ay = ay, az = az, bx = bx, by = by, bz = bz})
        return orig(self, x, y, z, ax, ay, az, bx, by, bz, ...)
    end)
    wrap("enablePaintingMode", function(orig, self, ...)
        paint[self] = true
        return orig(self, ...)
    end)
    local ok, objects = pcall(placeable.getDeformationObjects, placeable, g_terrainNode, false, false)
    for name, fn in pairs(saved) do
        TD[name] = fn
    end
    if ok then
        for _, object in ipairs(objects or {}) do
            pcall(function() object:delete() end)
        end
    end
    local list = {}
    for _, a in ipairs(areas) do
        if not paint[a.object] and type(a.ax) == "number" and type(a.bz) == "number" then
            table.insert(list, a)
        end
    end
    return list, (not ok) and tostring(objects) or nil
end

local function areaBounds(areas)
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, a in ipairs(areas) do
        for _, p in ipairs({{a.x, a.z}, {a.x + a.ax, a.z + a.az}, {a.x + a.bx, a.z + a.bz}, {a.x + a.ax + a.bx, a.z + a.az + a.bz}}) do
            minX, maxX = math.min(minX, p[1]), math.max(maxX, p[1])
            minZ, maxZ = math.min(minZ, p[2]), math.max(maxZ, p[2])
        end
    end
    return minX, maxX, minZ, maxZ
end

---Plane height of the leveling areas at x/z (nil if outside all)
function ServerRulesLevel.planeHeightAt(areas, x, z)
    for _, a in ipairs(areas) do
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
    return nil
end

---Floor top: most common raycast hit height (2 cm classes) between plane - 10 cm and plane + 1 m.
-- Returns floorTop, number of hits in that class, number of samples.
function ServerRulesLevel.measureFloor(areas)
    local mask = ServerRulesLevel.floorMask(false)
    if RaycastUtil == nil or RaycastUtil.raycastClosest == nil or mask == nil then
        return nil, 0, 0
    end
    local classes, samples = {}, 0
    for _, a in ipairs(areas) do
        for _, u in ipairs({0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9}) do
            for _, v in ipairs({0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9}) do
                local px, py, pz = a.x + u * a.ax + v * a.bx, a.y + u * a.ay + v * a.by, a.z + u * a.az + v * a.bz
                samples = samples + 1
                local _, hy = raycastDown(px, py + 1.2, pz, 2.4, mask)
                if hy ~= nil and hy - py > -0.1 and hy - py < 1.0 then
                    local key = math.floor((hy - py) / 0.02 + 0.5)
                    local c = classes[key] or {n = 0, sum = 0}
                    c.n, c.sum = c.n + 1, c.sum + (hy - py)
                    classes[key] = c
                end
            end
        end
    end
    local best = nil
    for _, c in pairs(classes) do
        if best == nil or c.n > best.n then
            best = c
        end
    end
    if best == nil then
        return nil, 0, samples
    end
    return best.sum / best.n, best.n, samples       -- offset over the plane
end

---Slab outline: raster over the leveling areas (+2 m); signed distance field (chamfer) around it.
function ServerRulesLevel.buildSlab(areas, offset, reach)
    local s = ServerRulesLevel.RASTER
    local mask = ServerRulesLevel.floorMask(false)
    local minX, maxX, minZ, maxZ = areaBounds(areas)
    local rx0, rx1, rz0, rz1 = minX - 2, maxX + 2, minZ - 2, maxZ + 2
    local gx0, gz0 = rx0 - reach - 2, rz0 - reach - 2
    local nx = math.floor((rx1 + reach + 2 - gx0) / s) + 2
    local nz = math.floor((rz1 + reach + 2 - gz0) / s) + 2
    local inside, hits = {}, 0
    local bx0, bx1, bz0, bz1 = math.huge, -math.huge, math.huge, -math.huge
    for j = 1, nz do
        local z = gz0 + (j - 1) * s
        if z >= rz0 and z <= rz1 then
            for i = 1, nx do
                local x = gx0 + (i - 1) * s
                if x >= rx0 and x <= rx1 then
                    local plane = ServerRulesLevel.planeHeightAt(areas, x, z)
                    if plane ~= nil then
                        local floor = plane + offset
                        local _, hy = raycastDown(x, floor + 1.0, z, 1.6, mask)
                        if hy ~= nil and math.abs(hy - floor) < 0.05 then
                            inside[(j - 1) * nx + i] = true
                            hits = hits + 1
                            bx0, bx1, bz0, bz1 = math.min(bx0, x), math.max(bx1, x), math.min(bz0, z), math.max(bz1, z)
                        end
                    end
                end
            end
        end
    end
    if hits == 0 then
        return nil
    end
    local slab = {s = s, gx0 = gx0, gz0 = gz0, nx = nx, nz = nz, hits = hits, bx0 = bx0, bx1 = bx1, bz0 = bz0, bz1 = bz1, offset = offset}
    slab.dOut, slab.dIn = {}, {}
    for k = 1, nx * nz do
        if inside[k] then
            slab.dOut[k], slab.dIn[k] = 0, 1e9
        else
            slab.dOut[k], slab.dIn[k] = 1e9, 0
        end
    end
    ServerRulesLevel.chamferSlab(slab)
    return slab
end

---Distance transform (two-pass chamfer) of slab.dOut / slab.dIn in raster cells
function ServerRulesLevel.chamferSlab(slab)
    local nx, nz = slab.nx, slab.nz
    local function chamfer(d)
        local a, b = 1, 1.41421
        for j = 1, nz do
            for i = 1, nx do
                local k = (j - 1) * nx + i
                local v = d[k]
                if i > 1 then v = math.min(v, d[k - 1] + a) end
                if j > 1 then
                    v = math.min(v, d[k - nx] + a)
                    if i > 1 then v = math.min(v, d[k - nx - 1] + b) end
                    if i < nx then v = math.min(v, d[k - nx + 1] + b) end
                end
                d[k] = v
            end
        end
        for j = nz, 1, -1 do
            for i = nx, 1, -1 do
                local k = (j - 1) * nx + i
                local v = d[k]
                if i < nx then v = math.min(v, d[k + 1] + a) end
                if j < nz then
                    v = math.min(v, d[k + nx] + a)
                    if i < nx then v = math.min(v, d[k + nx + 1] + b) end
                    if i > 1 then v = math.min(v, d[k + nx - 1] + b) end
                end
                d[k] = v
            end
        end
    end
    chamfer(slab.dOut)
    chamfer(slab.dIn)
end

---Signed distance to the slab edge (m, positive outside)
function ServerRulesLevel.slabDist(slab, x, z)
    local i = math.floor((x - slab.gx0) / slab.s + 0.5) + 1
    local j = math.floor((z - slab.gz0) / slab.s + 0.5) + 1
    if i < 1 or j < 1 or i > slab.nx or j > slab.nz then
        return math.huge
    end
    local k = (j - 1) * slab.nx + i
    if slab.dOut[k] > 0 then
        return slab.dOut[k] * slab.s - slab.s * 0.5
    end
    return -(slab.dIn[k] * slab.s - slab.s * 0.5)
end

---Fallback slab for buildings without floor collision: the leveling areas themselves
function ServerRulesLevel.areaSlab(areas, reach)
    local s = ServerRulesLevel.RASTER
    local minX, maxX, minZ, maxZ = areaBounds(areas)
    local slab = {s = s, gx0 = minX - reach - 2, gz0 = minZ - reach - 2, bx0 = minX, bx1 = maxX, bz0 = minZ, bz1 = maxZ, offset = 0, hits = 0}
    slab.nx = math.floor((maxX + reach + 2 - slab.gx0) / s) + 2
    slab.nz = math.floor((maxZ + reach + 2 - slab.gz0) / s) + 2
    slab.dOut, slab.dIn = {}, {}
    for j = 1, slab.nz do
        for i = 1, slab.nx do
            local k = (j - 1) * slab.nx + i
            local x, z = slab.gx0 + (i - 1) * s, slab.gz0 + (j - 1) * s
            local inside = ServerRulesLevel.planeHeightAt(areas, x, z) ~= nil
            slab.dOut[k], slab.dIn[k] = inside and 0 or 1e9, inside and 1e9 or 0
        end
    end
    return slab
end

---Node belongs to the placeable? (walks up the scene graph)
local function ownerOf(node, roots)
    local n = node
    for _ = 1, 80 do
        if n == nil or n == 0 then
            return nil
        end
        local p = roots[n]
        if p ~= nil then
            return p
        end
        n = getParent(n)
    end
    return nil
end

---Vehicles (incl. pallets, tools) as circles
local function vehicleCircles()
    local list = {}
    local system = g_currentMission.vehicleSystem
    for _, vehicle in pairs(system ~= nil and system.vehicles or {}) do
        if not vehicle.isDeleted and vehicle.rootNode ~= nil then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            local size = vehicle.size or {}
            local r = math.max(tonumber(size.length) or 3, tonumber(size.width) or 2) * 0.5 + 0.75
            table.insert(list, {x = x, z = z, r = r, vehicle = vehicle})
        end
    end
    return list
end

---Plan: target heights for all terrain vertices around the slab
function ServerRulesLevel.plan(placeable, slab, floorTop, cfg)
    local unit = getTerrainHeightmapUnitSize(g_terrainNode)
    local half = getTerrainSize(g_terrainNode) * 0.5
    local H = floorTop - ServerRulesLevel.EDGE_GAP
    local apron = cfg.apron
    local function snap(v)
        return math.floor((v + half) / unit + 0.5) * unit - half
    end
    local function eachVertex(r, fn)
        for x = snap(slab.bx0 - r), slab.bx1 + r + unit * 0.5, unit do
            for z = snap(slab.bz0 - r), slab.bz1 + r + unit * 0.5, unit do
                fn(x, z)
            end
        end
    end
    -- what must stay: other buildings/roads/fences/map objects (collision near the ground), vehicles
    local roots = {}
    for _, p in pairs(g_currentMission.placeableSystem.placeables or {}) do
        if p.rootNode ~= nil then
            roots[p.rootNode] = p
        end
    end
    local mask = ServerRulesLevel.floorMask(false)
    local vehicles = vehicleCircles()
    local reachMax = apron + ServerRulesLevel.MAX_RAMP
    local kept, keptVehicles, vehicleNames = {}, 0, {}
    local verts = {}
    eachVertex(reachMax, function(x, z)
        local d = ServerRulesLevel.slabDist(slab, x, z)
        if d > reachMax or d < -ServerRulesLevel.INNER then
            return
        end
        local c = terrainHeight(x, z)
        local v = {x = x, z = z, d = d, c = c}
        if d > 0 or slab.isAreaFallback then
            for _, vc in ipairs(vehicles) do
                if (vc.x - x) ^ 2 + (vc.z - z) ^ 2 <= vc.r * vc.r then
                    v.kept = "vehicle"
                    v.vehicle = vc.vehicle
                    break
                end
            end
            if v.kept == nil and d > 0 then
                local hitId, hy = raycastDown(x, c + 3, z, 3.6, mask)
                if hitId ~= nil then
                    if ownerOf(hitId, roots) ~= placeable then
                        v.kept = "object"           -- other building, road, fence, map object
                    elseif hy < floorTop - 0.06 or (hy > floorTop + 0.06 and hy < floorTop + 1.8) then
                        v.kept = "own"              -- low part of the building itself (pit, ramp, step)
                    end                             -- floor level = slab edge, higher = roof: ignored
                end
            end
        end
        if v.kept ~= nil then
            table.insert(kept, v)
        end
        table.insert(verts, v)
    end)
    -- ramp length from the height difference at the end of the shortest ramp
    -- (repeated: a longer ramp reaches further out, where the ground may differ more)
    local L, maxDiff = cfg.rampWidth, 0
    for _ = 1, 4 do
        local probe = apron + L
        for _, v in ipairs(verts) do
            if v.kept == nil and math.abs(v.d - probe) <= unit * 0.75 then
                maxDiff = math.max(maxDiff, math.abs(v.c - H))
            end
        end
        local newL = math.max(cfg.rampWidth, math.min(ServerRulesLevel.MAX_RAMP, maxDiff * 1.5 / (cfg.rampSlope / 100)))
        if newL <= L + 0.5 then
            L = math.max(L, newL)
            break
        end
        L = newL
    end
    local reach = apron + L
    -- distance to the nearest kept point (brute force over kept points nearby)
    local pts, nKept, vehiclesInReach = {}, 0, {}
    keptVehicles = 0
    for _, v in ipairs(verts) do
        if v.d <= reach then
            if v.kept ~= nil then
                nKept = nKept + 1
                if v.vehicle ~= nil and not vehiclesInReach[v.vehicle] then
                    vehiclesInReach[v.vehicle] = true
                    keptVehicles = keptVehicles + 1
                end
            else
                local t
                if v.d <= 0 then
                    -- under the slab (hidden): supports the edge, and nothing pokes through the floor
                    t = floorTop - ServerRulesLevel.UNDER_GAP
                elseif v.d <= apron then
                    t = H
                else
                    local w = smooth((v.d - apron) / L)
                    if #kept > 0 then
                        local best = math.huge
                        for _, k in ipairs(kept) do
                            local dd = (k.x - v.x) ^ 2 + (k.z - v.z) ^ 2
                            if dd < best then
                                best = dd
                            end
                        end
                        w = math.max(w, 1 - smooth(math.sqrt(best) / ServerRulesLevel.PROTECT_BLEND))
                    end
                    t = H + (v.c - H) * w
                end
                if t ~= nil and math.abs(t - v.c) > 0.003 then
                    v.t = t
                    table.insert(pts, v)
                end
            end
        end
    end
    return pts, {unit = unit, H = H, L = L, maxDiff = maxDiff, kept = nKept, keptVehicles = keptVehicles, reach = reach}
end

---One TerrainDeformation object: a small flat area at each vertex, no limits
local function makeObject(pts, i1, i2, unit, field)
    local object = TerrainDeformation.new(g_terrainNode)
    local h = unit * 0.45
    for i = i1, i2 do
        local p = pts[i]
        object:addArea(p.x - h, p[field], p.z - h, 2 * h, 0, 0, 0, 0, 2 * h, -1, false)
    end
    object:setOutsideAreaConstraints(0, 1.309, 1.309)
    object:setBlockedAreaMaxDisplacement(100)
    object:setDynamicObjectCollisionMask(0)
    object:setDynamicObjectMaxDisplacement(100)
    return object
end

---Applies pts (height in field "t" or "c") in chunks; failed chunks are split and retried.
function ServerRulesLevel.apply(pts, unit, field, onDone)
    local job = {queue = {}, ok = 0, failed = 0, failedPoints = 0}
    local function nextChunk()
        local c = table.remove(job.queue, 1)
        if c == nil then
            onDone(job)
            return
        end
        job.cur = {object = makeObject(pts, c[1], c[2], unit, field), i1 = c[1], i2 = c[2]}
        g_terrainDeformationQueue:queueJob(job.cur.object, false, "callback", job)
    end
    function job.callback(self, errorCode, volume, blockedName)
        local cur = self.cur
        pcall(function() cur.object:delete() end)
        if errorCode == TerrainDeformation.STATE_SUCCESS then
            self.ok = self.ok + 1
        else
            local n = cur.i2 - cur.i1 + 1
            log("Gelaende angleichen: Teil %d-%d Status %s (Volumen %s, blockiert %s)%s", cur.i1, cur.i2, tostring(errorCode),
                tostring(volume), tostring(blockedName), n > 8 and " - wird geteilt" or " - aufgegeben")
            if n > 8 then
                local m = math.floor((cur.i1 + cur.i2) / 2)
                table.insert(self.queue, 1, {m + 1, cur.i2})
                table.insert(self.queue, 1, {cur.i1, m})
            else
                self.failed = self.failed + 1
                self.failedPoints = self.failedPoints + n
            end
        end
        nextChunk()
    end
    -- chunks of CHUNK points
    job.queue = {}
    for i = 1, #pts, ServerRulesLevel.CHUNK do
        table.insert(job.queue, {i, math.min(#pts, i + ServerRulesLevel.CHUNK - 1)})
    end
    nextChunk()
end

---Result check: deviation at the edge, largest slope of the ramp
function ServerRulesLevel.check(pts, info)
    local unit = info.unit
    local edge, err, off, index = 0, 0, 0, {}
    for _, p in ipairs(pts) do
        p.h = terrainHeight(p.x, p.z)
        err = math.max(err, math.abs(p.h - p.t))
        if math.abs(p.h - p.t) > 0.03 then
            off = off + 1
        end
        if p.d > 0 and p.d <= 1 then
            edge = math.max(edge, math.abs(p.h - info.H))
        end
        index[string.format("%d,%d", math.floor(p.x / unit + 0.5), math.floor(p.z / unit + 0.5))] = p
    end
    local slope = 0
    for _, p in ipairs(pts) do
        if p.d > 0 then
            local ix, iz = math.floor(p.x / unit + 0.5), math.floor(p.z / unit + 0.5)
            for _, nb in ipairs({{1, 0}, {0, 1}}) do
                local q = index[string.format("%d,%d", ix + nb[1], iz + nb[2])]
                if q ~= nil and q.d > 0 then
                    slope = math.max(slope, math.abs(p.h - q.h) / unit)
                end
            end
        end
    end
    return edge, err, off, slope
end

---Height profile in 8 directions from the slab (log only)
function ServerRulesLevel.profile(slab, floorTop, label)
    local cx, cz = (slab.bx0 + slab.bx1) / 2, (slab.bz0 + slab.bz1) / 2
    local lines = {}
    for k = 0, 7 do
        local ang = k * math.pi / 4
        local dx, dz = math.cos(ang), math.sin(ang)
        local r = 0
        while r < 60 and ServerRulesLevel.slabDist(slab, cx + dx * r, cz + dz * r) <= 0 do
            r = r + 0.25
        end
        local parts = {}
        for _, d in ipairs({0, 0.5, 1, 2, 3, 4, 6, 8, 10}) do
            local h = terrainHeight(cx + dx * (r + d), cz + dz * (r + d))
            table.insert(parts, string.format("%+.0f", (h - floorTop) * 100))
        end
        table.insert(lines, string.format("%d: %s", k * 45, table.concat(parts, " ")))
    end
    ServerRules.debug("Gelaende angleichen: Profil %s (cm zur Platte bei 0/0.5/1/2/3/4/6/8/10 m) %s", label, table.concat(lines, " | "))
end

local function lookAndPosition(connection, posText)
    local f = {}
    -- centimetres as integers (a decimal comma in some locales would break floats)
    for v in string.gmatch(tostring(posText or "") .. ";", "([^;]*);") do
        local n = tonumber(v)
        table.insert(f, n ~= nil and n / 100 or false)
    end
    for i = 1, 5 do
        if f[i] == false then f[i] = nil end
    end
    local x, z, y = nil, nil, nil
    if connection ~= nil and g_currentMission.getPlayerByConnection ~= nil then
        local ok, player = pcall(g_currentMission.getPlayerByConnection, g_currentMission, connection)
        if ok and player ~= nil and player.getPosition ~= nil then
            x, y, z = player:getPosition()
        end
    end
    if type(x) ~= "number" and f[1] ~= nil and f[2] ~= nil then
        x, z, y = f[1], f[2], f[3]
    end
    if type(x) ~= "number" and connection == nil and g_dedicatedServer == nil and g_localPlayer ~= nil and g_localPlayer.getPosition ~= nil then
        x, y, z = g_localPlayer:getPosition()
    end
    return x, z, y, f[4], f[5]
end

local function notify(connection, key, ...)
    ServerRulesRoles.notify(connection, key, ...)
end

---Server: admin action "levelBuilding" (posText = "x;z;y;lookX;lookZ" from the admin's game)
function ServerRulesLevel.run(connection, posText)
    local ok, err = pcall(ServerRulesLevel.runUnsafe, connection, posText)
    if not ok then
        ServerRulesLevel.busySince = nil
        log("FEHLER Gelaende angleichen: %s", tostring(err))
        notify(connection, "levelFailed", "?", tostring(err))
    end
end

local function startCheck(connection)
    local cfg = ServerRulesLevel.getConfig()
    if cfg == nil then
        notify(connection, "levelOff")
        return nil
    end
    local now = getTimeSec ~= nil and getTimeSec() * 1000 or (g_time or 0)
    if ServerRulesLevel.busySince ~= nil and now - ServerRulesLevel.busySince < ServerRulesLevel.BUSY_TIMEOUT then
        notify(connection, "levelBusy")
        return nil
    end
    if TerrainDeformation == nil or g_terrainDeformationQueue == nil or g_terrainNode == nil or RaycastUtil == nil then
        notify(connection, "levelFailed", "?", "TerrainDeformation/RaycastUtil fehlt")
        return nil
    end
    return cfg, now
end

function ServerRulesLevel.runUnsafe(connection, posText)
    local cfg, now = startCheck(connection)
    if cfg == nil then
        return
    end
    local x, z, y, lx, lz = lookAndPosition(connection, posText)
    local placeable = nil
    if lx ~= nil and lz ~= nil then
        placeable = ServerRulesLevel.findPlaceable(lx, lz, 15)
    end
    if placeable == nil and x ~= nil then
        placeable = ServerRulesLevel.findPlaceable(x, z)
    end
    if placeable == nil then
        log("Gelaende angleichen: kein Gebaeude bei %s / %s (Blick %s / %s)", tostring(x), tostring(z), tostring(lx), tostring(lz))
        notify(connection, "levelNoBuilding")
        return
    end
    local name = placeableName(placeable)
    local areas, err = ServerRulesLevel.getAreas(placeable)
    if #areas == 0 then
        notify(connection, "levelFailed", name, err or ServerRulesRoles.text("noLevelArea"))
        return
    end

    -- floor top
    local offset, hits, samples = ServerRulesLevel.measureFloor(areas)
    local source = "Gebaeudeboden"
    if offset == nil and type(y) == "number" and x ~= nil then
        local plane = ServerRulesLevel.planeHeightAt(areas, x, z)
        if plane ~= nil and y - plane > -0.05 and y - plane < 1.0 then
            offset, source = y - plane, "Spielerhoehe"
        end
    end
    local reachMax = cfg.apron + ServerRulesLevel.MAX_RAMP
    local slab = nil
    if offset ~= nil and source == "Gebaeudeboden" then
        if hits < math.max(4, samples * 0.2) then
            log("Gelaende angleichen: %s - Boden unsicher (%d von %d Messpunkten), nehme die Planierflaeche", name, hits, samples)
            offset, source = nil, nil
        else
            slab = ServerRulesLevel.buildSlab(areas, offset, reachMax)
            if slab ~= nil and slab.hits < 8 then
                log("Gelaende angleichen: %s - Bodenplatte zu klein (%d Rasterpunkte), nehme die Planierflaeche", name, slab.hits)
                slab, offset, source = nil, nil, nil
            end
        end
    end
    if slab == nil then
        -- no floor collision: the leveling areas are the floor (offset from the player or 0)
        if source ~= "Spielerhoehe" then
            offset, source = 0, "Planierflaeche"
        end
        slab = ServerRulesLevel.areaSlab(areas, reachMax)
        slab.isAreaFallback = true      -- the whole area counts as floor: protect vehicles inside too
        ServerRulesLevel.chamferSlab(slab)
    end
    local planeY = areas[1].y + (areas[1].ay + areas[1].by) * 0.5
    local floorTop = (ServerRulesLevel.planeHeightAt(areas, (slab.bx0 + slab.bx1) / 2, (slab.bz0 + slab.bz1) / 2) or planeY) + offset

    local pts, info = ServerRulesLevel.plan(placeable, slab, floorTop, cfg)
    log("Gelaende angleichen: %s (%s), Boden %.3f aus %s (%s von %s Messpunkten), Platte %d Rasterpunkte, Rand %.1f m, Rampe %.1f m (Unterschied bis %.2f m), %d Punkte zu aendern, %d bleiben (davon bei %d Fahrzeugen)",
        name, tostring(placeable.configFileName), floorTop, source, tostring(hits), tostring(samples), slab.hits or 0, cfg.apron, info.L,
        info.maxDiff, #pts, info.kept, info.keptVehicles)
    ServerRulesLevel.profile(slab, floorTop, "vorher")
    if #pts == 0 then
        notify(connection, "levelNothing", name)
        return
    end

    ServerRulesLevel.busySince = now
    notify(connection, "levelStarted", name, #pts, string.format("%.0f", info.L))
    local t0 = getTimeSec ~= nil and getTimeSec() or 0
    ServerRulesLevel.apply(pts, info.unit, "t", function(job)
        ServerRulesLevel.busySince = nil
        local edge, errMax, off, slope = ServerRulesLevel.check(pts, info)
        ServerRulesLevel.last = {name = name, pts = pts, unit = info.unit}
        local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
        for _, p in ipairs(pts) do
            minX, maxX, minZ, maxZ = math.min(minX, p.x), math.max(maxX, p.x), math.min(minZ, p.z), math.max(maxZ, p.z)
        end
        pcall(function()
            if g_currentMission.aiSystem ~= nil then
                g_currentMission.aiSystem:setAreaDirty(minX, maxX, minZ, maxZ)
            end
        end)
        log("Gelaende angleichen: %s fertig in %.1f s - %d Teile ok, %d Teile (%d Punkte) nicht moeglich; Rand max %.1f cm neben der Platte, Ziel max %.1f cm daneben (%d Punkte > 3 cm), steilste Stelle %.0f %%",
            name, (getTimeSec ~= nil and getTimeSec() or 0) - t0, job.ok, job.failed, job.failedPoints, edge * 100, errMax * 100, off, slope * 100)
        ServerRulesLevel.profile(slab, floorTop, "nachher")
        if job.failedPoints > 0 then
            notify(connection, "levelPartly", name, job.failedPoints, #pts)
        else
            notify(connection, "levelDone", name, string.format("%.0f", edge * 100), string.format("%.0f", slope * 100), info.kept)
        end
    end)
end

---Server: admin action "levelUndo" - restores the heights before the last run
function ServerRulesLevel.undo(connection)
    local ok, err = pcall(function()
        local cfg, now = startCheck(connection)
        if cfg == nil then
            return
        end
        local last = ServerRulesLevel.last
        if last == nil then
            notify(connection, "levelNoUndo")
            return
        end
        ServerRulesLevel.busySince = now
        ServerRulesLevel.apply(last.pts, last.unit, "c", function(job)
            ServerRulesLevel.busySince = nil
            log("Gelaende angleichen: %s rueckgaengig gemacht (%d Teile ok, %d Punkte nicht moeglich)", last.name, job.ok, job.failedPoints)
            if job.failedPoints > 0 then
                notify(connection, "levelUndoPartly", last.name, job.failedPoints)     -- keep it for a second try
            else
                ServerRulesLevel.last = nil
                notify(connection, "levelUndone", last.name)
            end
        end)
    end)
    if not ok then
        ServerRulesLevel.busySince = nil
        log("FEHLER Gelaende angleichen rueckgaengig: %s", tostring(err))
        notify(connection, "levelFailed", "?", tostring(err))
    end
end

function ServerRulesLevel.update(dt)
end
