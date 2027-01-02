-- The hands of the player: cure for a bug of the game itself ("Hand-Bug").
--
-- HandTool:update keeps a tool running only while its player counts as controlled. Getting out of a vehicle that is not
-- the case for a moment (in multiplayer the server has to confirm it first). One update in that moment is enough: the
-- game never updates the hands again, the picture of the hand stays, its key is dead, and only reconnecting helps.
-- Seen in the game on 2027-01-02: one single raiseActive() brings them back. So everybody's tools in hand are pushed
-- again and again, which costs nothing while they run.
--
-- And: changing into a vehicle with Tab while carrying something does not put it down. It hangs in the air and stays "in the
-- hand" although the player drives away. Here it is put down a moment later.

ServerRulesHands = {
    INTERVAL = 250,         -- ms between two looks
    FAR = 12,               -- m: what is further away than this is not in the hand any more
    FAR_LOOKS = 4,          -- and only after so many looks in a row
    timer = 0,
    far = 0
}

local H = ServerRulesHands

local function toolsOf(player)
    return player ~= nil and player.carriedHandTools or nil
end

---The bare hands of a player or nil
function H.handsOf(player)
    for _, tool in ipairs(toolsOf(player) or {}) do
        if tool.spec_hands ~= nil then
            return tool
        end
    end
    return nil
end

---Keeps the tool in hand of one player running
function H.wake(player)
    if player == nil or player.getIsControlled == nil or not player:getIsControlled() then
        return 0
    end
    local n = 0
    for _, tool in ipairs(toolsOf(player) or {}) do
        if tool.isHeld == true and tool.isDeleted ~= true and tool.raiseActive ~= nil then
            tool:raiseActive()
            n = n + 1
        end
    end
    return n
end

local function distanceTo(player, node)
    local x, _, z = getWorldTranslation(node)
    local px, _, pz = player:getPosition()
    return math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
end

---The local player only: what the hands still believe to hold is gone or far away, its player sits in a vehicle, or the
-- keys for it are switched off
function H.checkHeld(player)
    local hands = H.handsOf(player)
    if hands == nil or hands.getIsHoldingItem == nil or not hands:getIsHoldingItem() then
        H.far = 0
        return
    end
    local spec = hands.spec_hands
    local node = spec.heldItemNode
    local gone = not entityExists(node) or player.getCurrentVehicle ~= nil and player:getCurrentVehicle() ~= nil
    if not gone and distanceTo(player, node) > H.FAR then
        H.far = H.far + 1
        gone = H.far >= H.FAR_LOOKS
    elseif not gone then
        H.far = 0
    end
    if gone then
        H.far = 0
        hands:dropHeldItem()
        return
    end
    -- after getting out the keys are registered anew and switched off, and the game only switches them on for empty hands
    local event = g_inputBinding ~= nil and g_inputBinding.events ~= nil and g_inputBinding.events[spec.pickUpActionEventId or ""] or nil
    if event ~= nil and event.isActive == false and player:getIsControlled() then
        g_inputBinding:setActionEventActive(spec.pickUpActionEventId, true)
        g_inputBinding:setActionEventText(spec.pickUpActionEventId, g_i18n:getText("action_dropObject"))
        g_inputBinding:setActionEventActive(spec.throwActionEventId, true)
    end
end

---On the server for everybody (the hands there move the object), in a player's game for the own player
function H.update(dt)
    H.timer = H.timer + (dt or 0)
    if H.timer < H.INTERVAL then
        return
    end
    H.timer = 0
    if g_server ~= nil and g_currentMission ~= nil and g_currentMission.playerSystem ~= nil then
        for _, player in pairs(g_currentMission.playerSystem.players or {}) do
            H.wake(player)
        end
    end
    if g_localPlayer ~= nil then
        H.wake(g_localPlayer)
        H.checkHeld(g_localPlayer)
    end
end
