-- FS25_ServerRules - move the pallet places of a building (Alex, 13.12.2026)
--
-- Some buildings spawn their pallets (wool, eggs, ...) at a fixed place next to them. When another
-- building stands there (sheep barn next to the open garage), the pallets end up inside it.
-- ServerRules moves the spawn places of such a building after loading - on the server, where pallets
-- are spawned. The mod files and the savegame stay unchanged; removing the entry restores the
-- original place after the next restart.
--
-- How: the spawn places (PalletSpawner.spawnPlaces / fillTypeToSpawnPlaces) are nodes of the building.
-- If they share one parent (e.g. "palletAreas" with both rows and the pallet trigger), that parent is
-- moved, so the trigger moves along; otherwise each start node is moved. The places are then put on
-- the ground (highest point of terrain or static floor under the rows + 2 cm) and the cached world values of each place
-- are recalculated (startX/Y/Z, rotX/Y/Z, dirX/Y/Z, dirPerpX/Y/Z - same as the game computes them).
--
-- Switch (serverRules.xml or serverRules-auto.xml), coordinates in the building's own system
-- (x to the side, z to the front/back, metres; turn = extra rotation of the rows in degrees):
--   <pallets>
--     <move building="sheepGoatBarn.xml" near="-209.86 7.83" x="8" z="-15.3" turn="90"/>
--   </pallets>
-- building: end of the building's xml file name; near (optional): world x z of the building, only the
-- building within 3 m is moved. x/z: new centre of all pallet rows.

ServerRulesPallets = {}
ServerRulesPallets.NEAR_RADIUS = 3
ServerRulesPallets.GROUND_OFFSET = 0.02
ServerRulesPallets.original = {}        -- node -> {tx,ty,tz, rx,ry,rz} before the first move
ServerRulesPallets.moved = setmetatable({}, {__mode = "k"})   -- placeable -> signature of the applied move
ServerRulesPallets.diagDone = false
ServerRulesPallets.loaded = false      -- true after the savegame is loaded (then: new buildings)

local function num(v)
    return tonumber(v)
end

---Reads <pallets><move .../></pallets>. nil if no entry.
function ServerRulesPallets.readSettings(xml, key)
    local list = {}
    local i = 0
    while true do
        local k = string.format("%s.move(%d)", key, i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local entry = {
            building = getXMLString(xml, k .. "#building"),
            x = getXMLFloat(xml, k .. "#x"),
            z = getXMLFloat(xml, k .. "#z"),
            turn = getXMLFloat(xml, k .. "#turn") or 0,
        }
        local near = getXMLString(xml, k .. "#near")
        if near ~= nil then
            local a, b = string.match(near, "^%s*([-%d%.]+)[%s,;]+([-%d%.]+)%s*$")
            entry.nearX, entry.nearZ = num(a), num(b)
        end
        if entry.building ~= nil and entry.building ~= "" and entry.x ~= nil and entry.z ~= nil then
            table.insert(list, entry)
        end
        i = i + 1
    end
    if #list == 0 then
        return nil
    end
    return {moves = list}
end

local function getSettings()
    local s = ServerRules.settings
    if s == nil and ServerRules.getActiveRules ~= nil then
        s = ServerRules.getActiveRules()
    end
    return s ~= nil and s.palletMoves or nil
end

local function nameOf(placeable)
    local ok, name = pcall(function() return placeable:getName() end)
    if ok and name ~= nil then
        return tostring(name)
    end
    return tostring(placeable.configFileName)
end

local function fileMatches(placeable, building)
    local file = string.lower(tostring(placeable.configFileName or ""))
    local want = string.lower(tostring(building or ""))
    if want == "" then
        return false
    end
    return file:sub(-#want) == want
end

---All PalletSpawner instances of a placeable (husbandry: one per fill type; production; beehive; buying station)
function ServerRulesPallets.getSpawners(placeable)
    local out, seen = {}, {}
    local function add(sp)
        if type(sp) == "table" and not seen[sp] and (type(sp.spawnPlaces) == "table" or type(sp.fillTypeToSpawnPlaces) == "table") then
            seen[sp] = true
            table.insert(out, sp)
        end
    end
    local function addMap(m)
        if type(m) == "table" then
            for _, sp in pairs(m) do
                add(sp)
                if type(sp) == "table" and sp.palletSpawner ~= nil then
                    add(sp.palletSpawner)
                end
            end
        end
    end
    local hp = placeable.spec_husbandryPallets
    if hp ~= nil then
        addMap(hp.fillTypeIndexToPalletSpawner)
        add(hp.palletSpawner)
        addMap(hp.palletSpawner)
    end
    local pp = placeable.spec_productionPoint
    if pp ~= nil and pp.productionPoint ~= nil then
        add(pp.productionPoint.palletSpawner)
    end
    local bh = placeable.spec_beehivePalletSpawner
    if bh ~= nil then
        add(bh.palletSpawner)
        addMap(bh.fillTypeIndexToPalletSpawner)
    end
    local pb = placeable.spec_palletBuyingStation
    if pb ~= nil then
        add(pb.palletSpawner)
    end
    return out
end

---Unique spawn places of the spawners
function ServerRulesPallets.getPlaces(spawners)
    local out, seen = {}, {}
    local function addList(list)
        if type(list) ~= "table" then
            return
        end
        for _, place in ipairs(list) do
            if type(place) == "table" and not seen[place] and place.startNode ~= nil then
                seen[place] = true
                table.insert(out, place)
            end
        end
    end
    for _, sp in ipairs(spawners) do
        addList(sp.spawnPlaces)
        if type(sp.fillTypeToSpawnPlaces) == "table" then
            for _, list in pairs(sp.fillTypeToSpawnPlaces) do
                addList(list)
            end
        end
    end
    return out
end

local function nodeOk(node)
    return type(node) == "number" and node ~= 0 and entityExists(node)
end

---Recalculate the cached world values of a place from its start node (as the game does when loading)
function ServerRulesPallets.updatePlace(place)
    local node = place.startNode
    if not nodeOk(node) then
        return
    end
    local isInverted = false
    if place.dirX ~= nil and place.dirPerpX ~= nil then
        isInverted = (place.dirZ * place.dirPerpX - place.dirX * place.dirPerpZ) > 0
    end
    place.startX, place.startY, place.startZ = getWorldTranslation(node)
    place.rotX, place.rotY, place.rotZ = getWorldRotation(node)
    if isInverted then
        place.rotY = place.rotY + math.pi
    end
    place.dirX, place.dirY, place.dirZ = localDirectionToWorld(node, 1, 0, 0)
    place.dirPerpX, place.dirPerpY, place.dirPerpZ = localDirectionToWorld(node, 0, 0, isInverted and -1 or 1)
end

---Start and end of a place in world coordinates (end = start + direction * width)
local function placeEnds(place)
    local sx, sy, sz = getWorldTranslation(place.startNode)
    local dx, _, dz = localDirectionToWorld(place.startNode, 1, 0, 0)
    local w = tonumber(place.width) or 0
    return sx, sy, sz, sx + dx * w, sz + dz * w
end

---Centre of all places in the building's own system
local function centreLocal(root, places)
    local cx, cz, n = 0, 0, 0
    for _, place in ipairs(places) do
        local sx, sy, sz, ex, ez = placeEnds(place)
        local lx, _, lz = worldToLocal(root, sx, sy, sz)
        local mx, _, mz = worldToLocal(root, ex, sy, ez)
        cx, cz, n = cx + lx + mx, cz + lz + mz, n + 2
    end
    if n == 0 then
        return 0, 0
    end
    return cx / n, cz / n
end

local function centreWorld(places)
    local cx, cz, n = 0, 0, 0
    for _, place in ipairs(places) do
        local sx, _, sz, ex, ez = placeEnds(place)
        cx, cz, n = cx + sx + ex, cz + sz + ez, n + 2
    end
    if n == 0 then
        return 0, 0
    end
    return cx / n, cz / n
end

---The nodes to move: the common parent of all start nodes (if it is not the building itself), else each start node
local function nodesToMove(placeable, places)
    local parent
    for _, place in ipairs(places) do
        local p = getParent(place.startNode)
        if parent == nil then
            parent = p
        elseif parent ~= p then
            parent = false
            break
        end
    end
    if parent and nodeOk(parent) and parent ~= placeable.rootNode and getParent(parent) ~= 0 then
        return {parent}, true
    end
    local list = {}
    for _, place in ipairs(places) do
        table.insert(list, place.startNode)
    end
    return list, false
end

local function restoreOriginal(node)
    local o = ServerRulesPallets.original[node]
    if o ~= nil and nodeOk(node) then
        setTranslation(node, o[1], o[2], o[3])
        setRotation(node, o[4], o[5], o[6])
    end
end

local function rememberOriginal(node)
    if ServerRulesPallets.original[node] == nil then
        local tx, ty, tz = getTranslation(node)
        local rx, ry, rz = getRotation(node)
        ServerRulesPallets.original[node] = {tx, ty, tz, rx, ry, rz}
    end
end

---Move one node: position L (building system) -> T + R(turn) * (L - C), direction turned as well
local function moveNode(root, node, cx, cz, tx, tz, turn)
    local c, s = math.cos(turn), math.sin(turn)
    local wx, wy, wz = getWorldTranslation(node)
    local lx, ly, lz = worldToLocal(root, wx, wy, wz)
    local ox, oz = lx - cx, lz - cz
    local nx, nz = tx + ox * c + oz * s, tz - ox * s + oz * c
    local nwx, nwy, nwz = localToWorld(root, nx, ly, nz)
    -- direction and up vector of the node, turned in the building system
    local fx, fy, fz = worldDirectionToLocal(root, localDirectionToWorld(node, 0, 0, 1))
    local ux, uy, uz = worldDirectionToLocal(root, localDirectionToWorld(node, 0, 1, 0))
    local nfx, nfz = fx * c + fz * s, -fx * s + fz * c
    local nux, nuz = ux * c + uz * s, -ux * s + uz * c
    local wfx, wfy, wfz = localDirectionToWorld(root, nfx, fy, nfz)
    local wux, wuy, wuz = localDirectionToWorld(root, nux, uy, nuz)
    local parent = getParent(node)
    setTranslation(node, worldToLocal(parent, nwx, nwy, nwz))
    local pfx, pfy, pfz = worldDirectionToLocal(parent, wfx, wfy, wfz)
    local pux, puy, puz = worldDirectionToLocal(parent, wux, wuy, wuz)
    setDirection(node, pfx, pfy, pfz, pux, puy, puz)
end

local function shiftNodeY(node, dy)
    local wx, wy, wz = getWorldTranslation(node)
    setTranslation(node, worldToLocal(getParent(node), wx, wy + dy, wz))
end

local function terrainHeight(x, z)
    if g_terrainNode == nil or g_terrainNode == 0 then
        return nil
    end
    return getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
end

local floorMaskValue
local function floorMask()
    if floorMaskValue == nil then
        local m, seen = 0, {}
        for _, name in ipairs({"STATIC_OBJECT", "BUILDING", "ROAD", "STATIC_WORLD"}) do
            local v = CollisionFlag ~= nil and CollisionFlag[name] or nil
            if type(v) == "number" and v > 0 and not seen[v] then
                seen[v] = true
                m = m + v
            end
        end
        floorMaskValue = m
    end
    return floorMaskValue
end

---Ground under x/z: terrain or a static floor (concrete apron) up to 0.6 m above the terrain
function ServerRulesPallets.floorHeight(x, z)
    local h = terrainHeight(x, z)
    if h == nil then
        return nil, false
    end
    if RaycastUtil ~= nil and RaycastUtil.raycastClosest ~= nil and floorMask() > 0 then
        local ok, hitId, _, hy = pcall(RaycastUtil.raycastClosest, x, h + 0.6, z, 0, -1, 0, 0.8, floorMask())
        if ok and hitId ~= nil and hitId ~= 0 and type(hy) == "number" and hy > h + 0.005 then
            return hy, true, hitId
        end
    end
    return h, false
end

---Move the nodes to the new centre and put the rows on the ground. Returns the height change.
function ServerRulesPallets.moveNodes(root, nodes, places, cx, cz, entry, turn)
    for _, node in ipairs(nodes) do
        moveNode(root, node, cx, cz, entry.x, entry.z, turn)
    end
    -- on the ground: highest terrain point under start, middle and end of every row
    local hMax, yMin
    for _, place in ipairs(places) do
        local sx, sy, sz, ex, ez = placeEnds(place)
        for _, f in ipairs({0, 0.5, 1}) do
            local h = ServerRulesPallets.floorHeight(sx + (ex - sx) * f, sz + (ez - sz) * f)
            if h ~= nil and (hMax == nil or h > hMax) then
                hMax = h
            end
        end
        if yMin == nil or sy < yMin then
            yMin = sy
        end
    end
    local dy = 0
    if hMax ~= nil and yMin ~= nil then
        dy = hMax + ServerRulesPallets.GROUND_OFFSET - yMin
        for _, node in ipairs(nodes) do
            shiftNodeY(node, dy)
        end
    end
    return dy
end

---Apply one entry to one placeable. Returns a log text.
function ServerRulesPallets.applyTo(placeable, entry)
    local spawners = ServerRulesPallets.getSpawners(placeable)
    local places = ServerRulesPallets.getPlaces(spawners)
    if #places == 0 then
        return string.format("%s: keine Palettenplaetze gefunden (%d Spawner)", nameOf(placeable), #spawners)
    end
    local root = placeable.rootNode
    local nodes, isGroup = nodesToMove(placeable, places)
    if isGroup then
        for _, node in ipairs(nodes) do
            pcall(removeFromPhysics, node)
        end
    end
    for _, node in ipairs(nodes) do
        rememberOriginal(node)
        restoreOriginal(node)
    end
    for _, place in ipairs(places) do
        ServerRulesPallets.updatePlace(place)
    end
    local oldX, oldZ = centreWorld(places)
    local cx, cz = centreLocal(root, places)
    local turn = math.rad(entry.turn or 0)
    local okMove, dy = pcall(ServerRulesPallets.moveNodes, root, nodes, places, cx, cz, entry, turn)
    -- physics back in any case (also after an error)
    if isGroup then
        for _, node in ipairs(nodes) do
            pcall(addToPhysics, node)
        end
    end
    if not okMove then
        for _, node in ipairs(nodes) do
            restoreOriginal(node)
        end
        for _, place in ipairs(places) do
            ServerRulesPallets.updatePlace(place)
        end
        error("zurueckgesetzt: " .. tostring(dy))
    end
    for _, place in ipairs(places) do
        ServerRulesPallets.updatePlace(place)
    end
    local newX, newZ = centreWorld(places)
    local bx, _, bz = getWorldTranslation(root)
    return string.format("%s (Hof %s) bei (%.1f | %.1f): %d Plaetze, Mitte alt (%.1f | %.1f) -> neu (%.1f | %.1f), im Gebaeude x %.1f z %.1f, Drehung %.0f Grad, Hoehe %+.2f m, %s",
        nameOf(placeable), tostring(placeable.ownerFarmId), bx, bz, #places, oldX, oldZ, newX, newZ, entry.x, entry.z, entry.turn or 0, dy,
        isGroup and "Gruppe samt Trigger verlegt" or "nur Startpunkte verlegt (Trigger bleibt)")
end

local function placeablesList()
    local list = {}
    local ps = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if ps ~= nil and type(ps.placeables) == "table" then
        for _, p in ipairs(ps.placeables) do
            table.insert(list, p)
        end
    end
    return list
end

local function entryMatches(placeable, entry)
    if not fileMatches(placeable, entry.building) then
        return false
    end
    if entry.nearX ~= nil and entry.nearZ ~= nil and placeable.rootNode ~= nil then
        local x, _, z = getWorldTranslation(placeable.rootNode)
        if math.abs(x - entry.nearX) > ServerRulesPallets.NEAR_RADIUS or math.abs(z - entry.nearZ) > ServerRulesPallets.NEAR_RADIUS then
            return false
        end
    end
    return true
end

---Apply all entries (server). Also called for a newly placed building.
function ServerRulesPallets.apply(onlyPlaceable)
    if g_server == nil then
        return
    end
    local cfg = getSettings()
    if cfg == nil then
        return
    end
    local list = onlyPlaceable ~= nil and {onlyPlaceable} or placeablesList()
    local done = 0
    for _, entry in ipairs(cfg.moves) do
        local found = 0
        for _, p in ipairs(list) do
            if p.rootNode ~= nil and entryMatches(p, entry) then
                found = found + 1
                local sig = string.format("%s|%s|%s|%s", tostring(entry.building), tostring(entry.x), tostring(entry.z), tostring(entry.turn))
                if ServerRulesPallets.moved[p] ~= sig then
                    local ok, text = pcall(ServerRulesPallets.applyTo, p, entry)
                    ServerRules.log("Palettenplatz verlegt: %s", ok and text or ("FEHLER " .. tostring(text)))
                    if ok then
                        ServerRulesPallets.moved[p] = sig
                        done = done + 1
                        if not ServerRulesPallets.diagDone then
                            ServerRulesPallets.diagDone = true
                            pcall(ServerRulesPallets.logDiagnostics, p)
                        end
                    end
                end
            end
        end
        if found == 0 and onlyPlaceable == nil then
            ServerRules.log("Palettenplatz: kein Gebaeude '%s'%s gefunden", tostring(entry.building),
                entry.nearX ~= nil and string.format(" bei (%.1f | %.1f)", entry.nearX, entry.nearZ) or "")
        end
    end
    return done
end

local function keysOf(t)
    local keys = {}
    if type(t) == "table" then
        for k, v in pairs(t) do
            table.insert(keys, tostring(k) .. "=" .. type(v))
        end
    end
    table.sort(keys)
    return table.concat(keys, ",")
end

function ServerRulesPallets.logDiagnostics(placeable)
    local hp = placeable.spec_husbandryPallets
    ServerRules.debug("Diagnose Paletten: spec_husbandryPallets = %s", keysOf(hp))
    local spawners = ServerRulesPallets.getSpawners(placeable)
    if spawners[1] ~= nil then
        ServerRules.debug("Diagnose Paletten: PalletSpawner = %s", keysOf(spawners[1]))
        local places = ServerRulesPallets.getPlaces(spawners)
        if places[1] ~= nil then
            ServerRules.debug("Diagnose Paletten: Platz = %s", keysOf(places[1]))
        end
    end
end

---A building placed later: apply its entry once placement is finished
function ServerRulesPallets.installHooks()
    if Placeable ~= nil and Placeable.finalizePlacement ~= nil then
        Placeable.finalizePlacement = Utils.appendedFunction(Placeable.finalizePlacement, function(self)
            if g_server ~= nil and ServerRulesPallets.loaded then
                pcall(ServerRulesPallets.apply, self)
            end
        end)
    end
end

function ServerRulesPallets.reset()
    ServerRulesPallets.original = {}
    ServerRulesPallets.moved = setmetatable({}, {__mode = "k"})
    ServerRulesPallets.diagDone = false
    end
