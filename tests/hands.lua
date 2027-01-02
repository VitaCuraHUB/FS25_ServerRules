-- Hand-Bug: das Spiel rechnet die Haende nach dem Aussteigen evtl. nie wieder. Sie werden angestossen, und was nicht mehr in
-- der Hand ist, wird losgelassen.
local function check(what, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local H = ServerRulesHands
local alt = {g_localPlayer, g_currentMission, g_server, g_inputBinding, entityExists, getWorldTranslation, g_i18n}
local nodes = {[11] = {1, 0, 0}}
entityExists = function(n) return nodes[n] ~= nil end
getWorldTranslation = function(n) return unpack(nodes[n]) end
local keys = {}
g_inputBinding = {events = {pick = {isActive = true}, throw = {isActive = true}},
    setActionEventActive = function(_, id, on) if g_inputBinding.events[id] ~= nil then g_inputBinding.events[id].isActive = on end end,
    setActionEventText = function(_, id, text) keys[id] = text end}
g_i18n = {getText = function(_, k) return k end}

local function newHands()
    local h = {isHeld = true, pushed = 0, dropped = 0, spec_hands = {pickUpActionEventId = "pick", throwActionEventId = "throw"}}
    function h:raiseActive() self.pushed = self.pushed + 1 end
    function h:getIsHoldingItem() return self.spec_hands.heldItemNode ~= nil end
    function h:dropHeldItem() self.dropped = self.dropped + 1; self.spec_hands.heldItemNode = nil end
    return h
end
local function newPlayer(hands)
    local p = {controlled = true, carriedHandTools = {{isHeld = false, raiseActive = function() error("nicht gehalten") end}, hands}}
    function p:getIsControlled() return self.controlled end
    function p:getCurrentVehicle() return self.vehicle end
    function p:getPosition() return 0, 0, 0 end
    return p
end

local hands = newHands()
local me = newPlayer(hands)
g_currentMission, g_server, g_localPlayer = {playerSystem = {players = {me}}}, nil, me
H.timer = 0
H.update(100); check("nicht jedes Bild", hands.pushed == 0)
H.update(200); check("Haende angestossen", hands.pushed == 1)
me.controlled = false
H.update(300); check("im Fahrzeug nicht", hands.pushed == 1)
me.controlled = true
H.update(300); check("nach dem Aussteigen wieder", hands.pushed == 2)

-- auf dem Server fuer alle Spieler
local other = newHands()
g_server, g_localPlayer = {}, nil
g_currentMission.playerSystem.players = {me, newPlayer(other)}
H.update(300); check("Server: alle Spieler", hands.pushed == 3 and other.pushed == 1 and other.dropped == 0)
g_server, g_localPlayer = nil, me

-- was ist noch in der Hand?
local function look(n) for _ = 1, n or 1 do H.update(300) end end
hands.spec_hands.heldItemNode = 11
look(6); check("nah dran: bleibt in der Hand", hands.dropped == 0)
me.vehicle = {}
look(); check("im Fahrzeug: abgestellt", hands.dropped == 1)
me.vehicle = nil
hands.spec_hands.heldItemNode = 99
look(); check("gibt es nicht mehr: losgelassen", hands.dropped == 2)
nodes[11] = {H.FAR + 5, 0, 0}
hands.spec_hands.heldItemNode = 11
look(H.FAR_LOOKS - 1); check("kurz weit weg: noch nicht", hands.dropped == 2)
nodes[11] = {1, 0, 0}; look(); nodes[11] = {H.FAR + 5, 0, 0}
look(H.FAR_LOOKS - 1); check("zwischendurch nah: zaehlt von vorn", hands.dropped == 2)
look(); check("laenger weit weg: losgelassen", hands.dropped == 3)
nodes[11] = {1, 0, 0}
hands.spec_hands.heldItemNode = 11
g_inputBinding.events.pick.isActive, g_inputBinding.events.throw.isActive = false, false
look(); check("Tasten zum Ablegen wieder an", g_inputBinding.events.pick.isActive and g_inputBinding.events.throw.isActive
    and keys.pick == "action_dropObject" and hands.dropped == 3)
hands.spec_hands.heldItemNode = nil
g_inputBinding.events.pick.isActive = false
look(); check("leere Haende: die Tasten macht das Spiel", g_inputBinding.events.pick.isActive == false)
me.carriedHandTools = nil
check("Spieler ohne Werkzeug: kein Fehler", pcall(look, 2))
g_localPlayer = nil
check("kein Spieler: kein Fehler", pcall(look, 2))

g_localPlayer, g_currentMission, g_server, g_inputBinding, entityExists, getWorldTranslation, g_i18n = unpack(alt, 1, 7)
