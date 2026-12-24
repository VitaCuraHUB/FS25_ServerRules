-- FS25_ServerRules - carry pallets, big bags and bales by hand (Alex, 06.12.2026)
--
-- Two things stop a player from lifting goods by hand (HandToolHands.getCanPickUpNode):
--   1. the object itself: a vehicle must have <supportsPickUp>true</supportsPickUp> in its xml.
--      No base game pallet or big bag has it, most mod pallets neither. Checked on the player's
--      game (hand icon) and on the server.
--   2. the weight: the server compares the mass with spec_hands.currentMaximumMass of the
--      player's hands (bales only have this check).
-- With the switch on, ServerRules sets supportsPickUp on every pallet / big bag (server and
-- players) and raises currentMaximumMass of every player's hands on the server to maxMass.
-- Nothing in other mods is changed; the values live only in the running game. Switching off
-- (reload of serverRules.xml) puts the original values back.
--
-- Switch: <handCarry enabled="true" maxMass="5"/> in serverRules.xml (maxMass in tonnes),
-- synced to the players. Default off.

ServerRulesHandCarry = {}
ServerRulesHandCarry.SCAN_INTERVAL = 1000
ServerRulesHandCarry.DEFAULT_MAX_MASS = 5      -- t
ServerRulesHandCarry.timer = 0
ServerRulesHandCarry.vehicles = nil            -- vehicles we switched on (weak keys)
ServerRulesHandCarry.hands = nil               -- hands spec -> original max mass (weak keys)
ServerRulesHandCarry.active = false
ServerRulesHandCarry.logged = false

local function hasSpec(vehicle, name)
    return vehicle["spec_" .. name] ~= nil
end

---Reads <handCarry .../> (called from ServerRulesSettings.load). nil if the element is missing.
function ServerRulesHandCarry.readSettings(xml, key)
    local enabled = getXMLBool(xml, key .. "#enabled")
    if enabled == nil then
        return nil
    end
    local maxMass = getXMLFloat(xml, key .. "#maxMass")
    if maxMass == nil or maxMass <= 0 then
        maxMass = ServerRulesHandCarry.DEFAULT_MAX_MASS
    end
    return {enabled = enabled, maxMass = math.min(maxMass, 100)}
end

---Pallets, big bags, sapling pallets - goods without own drive
function ServerRulesHandCarry.isGoods(vehicle)
    if hasSpec(vehicle, "motorized") or hasSpec(vehicle, "drivable") or hasSpec(vehicle, "enterable") then
        return false
    end
    if hasSpec(vehicle, "pallet") or hasSpec(vehicle, "bigBag") or hasSpec(vehicle, "treeSaplingPallet") then
        return true
    end
    -- implements (e.g. a pallet fork) carry "pallet" in their mod type name but are no goods
    if hasSpec(vehicle, "attachable") then
        return false
    end
    local t = string.lower(tostring(vehicle.typeName or (vehicle.type ~= nil and vehicle.type.name) or ""))
    return string.find(t, "pallet", 1, true) ~= nil or string.find(t, "bigbag", 1, true) ~= nil
end

---Settings in effect: server = own settings, player = synced rules
function ServerRulesHandCarry.getConfig()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    if rules == nil then
        return false, ServerRulesHandCarry.DEFAULT_MAX_MASS
    end
    if g_server ~= nil then
        local c = rules.handCarry
        if c == nil then
            return false, ServerRulesHandCarry.DEFAULT_MAX_MASS
        end
        return c.enabled == true, c.maxMass or ServerRulesHandCarry.DEFAULT_MAX_MASS
    end
    return rules.handCarry == true, ServerRulesHandCarry.DEFAULT_MAX_MASS
end

local function weak()
    return setmetatable({}, {__mode = "k"})
end

---Switches pick up on for goods. Returns the number of vehicles changed.
function ServerRulesHandCarry.applyVehicles()
    local n = 0
    for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles or {}) do
        if not vehicle.isDeleted and vehicle.supportsPickUp ~= true and ServerRulesHandCarry.vehicles[vehicle] == nil
            and ServerRulesHandCarry.isGoods(vehicle) then
            ServerRulesHandCarry.vehicles[vehicle] = vehicle.supportsPickUp == nil and "nil" or vehicle.supportsPickUp
            vehicle.supportsPickUp = true
            n = n + 1
        end
    end
    return n
end

---Server: raises the max mass of every player's hands. Returns the number of hands changed.
function ServerRulesHandCarry.applyHands(maxMass)
    local n = 0
    local ps = g_currentMission.playerSystem
    for _, player in pairs(ps ~= nil and ps.players or {}) do
        local hands = player.hands
        local spec = hands ~= nil and hands.spec_hands or nil
        if spec ~= nil and not spec.hasSuperStrength and type(spec.currentMaximumMass) == "number" then
            if ServerRulesHandCarry.hands[spec] == nil then
                ServerRulesHandCarry.hands[spec] = spec.currentMaximumMass
            end
            local target = math.max(maxMass, ServerRulesHandCarry.hands[spec])
            if spec.currentMaximumMass ~= target then
                spec.currentMaximumMass = target
                n = n + 1
            end
        end
    end
    return n
end

---Puts the original values back (switch turned off)
function ServerRulesHandCarry.revert()
    local nv, nh = 0, 0
    for vehicle, old in pairs(ServerRulesHandCarry.vehicles or {}) do
        if not vehicle.isDeleted then
            if old == "nil" then
                vehicle.supportsPickUp = nil
            else
                vehicle.supportsPickUp = old
            end
            nv = nv + 1
        end
    end
    for spec, old in pairs(ServerRulesHandCarry.hands or {}) do
        if not spec.hasSuperStrength then
            spec.currentMaximumMass = old
        end
        nh = nh + 1
    end
    ServerRulesHandCarry.vehicles = nil
    ServerRulesHandCarry.hands = nil
    return nv, nh
end

function ServerRulesHandCarry.update(dt)
    if g_currentMission == nil or g_currentMission.vehicleSystem == nil then
        return
    end
    ServerRulesHandCarry.timer = ServerRulesHandCarry.timer - (dt or 0)
    if ServerRulesHandCarry.timer > 0 then
        return
    end
    ServerRulesHandCarry.timer = ServerRulesHandCarry.SCAN_INTERVAL
    local enabled, maxMass = ServerRulesHandCarry.getConfig()
    if not enabled then
        if ServerRulesHandCarry.active then
            ServerRulesHandCarry.active = false
            local nv, nh = ServerRulesHandCarry.revert()
            ServerRules.log("Tragen von Hand: aus - %d Paletten/BigBags und %d Spieler zurueckgesetzt", nv, nh)
        end
        return
    end
    if ServerRulesHandCarry.vehicles == nil then
        ServerRulesHandCarry.vehicles = weak()
    end
    if ServerRulesHandCarry.hands == nil then
        ServerRulesHandCarry.hands = weak()
    end
    if not ServerRulesHandCarry.active then
        ServerRulesHandCarry.active = true
        if g_server ~= nil then
            ServerRules.log("Tragen von Hand: an - Paletten, BigBags und Ballen bis %.1f t", maxMass)
        else
            ServerRules.log("Tragen von Hand: an")
        end
    end
    local nv = ServerRulesHandCarry.applyVehicles()
    local nh = 0
    if g_server ~= nil then
        nh = ServerRulesHandCarry.applyHands(maxMass)
    end
    if (nv > 0 or nh > 0) and not ServerRulesHandCarry.logged then
        ServerRulesHandCarry.logged = true
        ServerRules.log("Tragen von Hand: %d Paletten/BigBags freigegeben, %d Spieler mit %.1f t Tragkraft", nv, nh, maxMass)
    end
end

function ServerRulesHandCarry.reset()
    ServerRulesHandCarry.vehicles = nil
    ServerRulesHandCarry.hands = nil
    ServerRulesHandCarry.active = false
    ServerRulesHandCarry.logged = false
    ServerRulesHandCarry.timer = 0
end
