-- FS25_ServerRules - a new pasture fence replaces the old one and the old one is paid back (0.30.0)
--
-- The mod "Weidezaun Anpassen" (FS25_RebuildPastureFence) lets players draw the fence of a finished stable again. It marks the old
-- pieces as replaceable only in the game of the player who draws. The marks are neither sent nor saved, so a dedicated server that
-- loaded the stable from the savegame kept the old pieces next to the new ones, and nobody got the money of the old fence back.
--
-- This file marks the same pieces in every game as soon as the game announces the work (HusbandryFenceCustomizeStartEvent). When
-- the new fence is finished the server looks again: whatever is left of the old fence goes, and the farm gets back what those
-- pieces cost. Not paid back: the fence that came with the stable (it was part of its price) and fixed parts such as gates, which
-- stay where they are. Nothing happens if the player cancels or if no new piece exists: the game deletes a stable together with
-- its animals when the last piece of its fence goes. The animals themselves are never touched here, only counted.

ServerRulesFences = {
    MOD = "FS25_RebuildPastureFence",
    NEAR = 0.1,             -- metres: the same spot (positions in the savegame are rounded)
    FIRST_LOOK = 400,       -- ms after the end of the work
    NEXT_LOOK = 600,
    MAX_LOOKS = 8,
    open = {},              -- server: stable -> what stood there when the work began
    checks = {}             -- server: finished work that still has to be looked at
}
local F = ServerRulesFences

local function log(...)
    ServerRules.log(...)
end

local function protect(what, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return result
    end
    if F.warned ~= what then
        F.warned = what
        log("Warnung: Weidezaun (%s): %s", what, tostring(result))
    end
    return nil
end

local function fenceOf(placeable)
    return placeable ~= nil and placeable.getFence ~= nil and placeable:getFence() or nil
end

-- own copy: the list of the game shrinks while pieces are deleted
local function piecesOf(placeable)
    local fence, list = fenceOf(placeable), {}
    for _, segment in ipairs(fence ~= nil and fence:getSegments() or {}) do
        list[#list + 1] = segment
    end
    return list
end
F.piecesOf = piecesOf

local function near(x1, z1, x2, z2)
    return math.abs(x1 - x2) <= F.NEAR and math.abs(z1 - z2) <= F.NEAR
end

---The pieces the building file draws by itself: {x1, z1, x2, z2, fixed}
function F.builtIn(placeable)
    local spec, list = placeable.spec_husbandryFence, {}
    for _, section in ipairs(spec ~= nil and spec.fenceSegmentsData or {}) do
        local nodes = section.nodes or {}
        for i = 1, #nodes - 1 do
            local x1, _, z1 = getWorldTranslation(nodes[i])
            local x2, _, z2 = getWorldTranslation(nodes[i + 1])
            list[#list + 1] = {x1 = x1, z1 = z1, x2 = x2, z2 = z2, fixed = not section.isCustomizable}
        end
    end
    return list
end

---"fixed" (stays), "default" (came with the stable, no money back) or "own" (drawn and paid by a player)
function F.kindOf(segment, builtIn)
    local x1, _, z1 = segment:getStartPos()
    local x2, _, z2 = segment:getEndPos()
    for _, line in ipairs(builtIn) do
        if near(x1, z1, line.x1, line.z1) and near(x2, z2, line.x2, line.z2)
            or near(x1, z1, line.x2, line.z2) and near(x2, z2, line.x1, line.z1) then
            return line.fixed and "fixed" or "default"
        end
    end
    return segment.husbandryFenceIsDefaultSegment and "default" or "own"
end

---The old pieces as {segment, kind, price}
function F.look(placeable)
    local builtIn, list = F.builtIn(placeable), {}
    for _, segment in ipairs(piecesOf(placeable)) do
        local kind = F.kindOf(segment, builtIn)
        local price = 0
        if kind == "own" and segment.getPrice ~= nil then
            price = math.max(0, tonumber(segment:getPrice()) or 0)
        end
        list[#list + 1] = {segment = segment, kind = kind, price = price}
    end
    return list
end

local function animalsOf(placeable)
    return placeable.getNumOfAnimals ~= nil and tonumber(placeable:getNumOfAnimals()) or 0
end

---Every game: the work on a fence begins. Marks the old pieces so that the game itself hides and replaces them.
function F.onStart(placeable, isServer)
    if fenceOf(placeable) == nil then
        return
    end
    local old = F.look(placeable)
    for _, piece in ipairs(old) do
        piece.segment.husbandryFenceIsCustomizable = piece.kind ~= "fixed"
    end
    if isServer then
        F.open[placeable] = {placeable = placeable, old = old, animals = animalsOf(placeable)}
    end
end

---Server: the work is over
function F.onFinish(placeable, success)
    local work = F.open[placeable]
    F.open[placeable] = nil
    if work ~= nil and success then
        work.at, work.looks = (g_time or 0) + F.FIRST_LOOK, 0
        F.checks[#F.checks + 1] = work
    end
end

-- the same three steps as the game's own FenceRequestDeleteSegmentEvent
local function removePiece(placeable, segment)
    g_server:broadcastEvent(FenceDeleteSegmentEvent.new(placeable, segment.id))
    fenceOf(placeable):removeSegment(segment)
    segment:delete()
end

---Server: one look at a finished fence. @return true when done
function F.check(work)
    local placeable = work.placeable
    if placeable.isDeleted or fenceOf(placeable) == nil then
        return true
    end
    local there, old, new = {}, {}, 0
    for _, piece in ipairs(work.old) do
        old[piece.segment] = true
    end
    for _, segment in ipairs(piecesOf(placeable)) do
        there[segment] = true
        if not old[segment] then
            new = new + 1
        end
    end
    if new == 0 then
        work.looks = work.looks + 1
        if work.looks >= F.MAX_LOOKS then
            log("Weidezaun: kein neuer Zaun gefunden, der alte bleibt (%s)", tostring(placeable:getName()))
            return true
        end
        return false
    end
    local removed, gone, money = 0, 0, 0
    for _, piece in ipairs(work.old) do
        if piece.kind ~= "fixed" then
            if there[piece.segment] then
                removePiece(placeable, piece.segment)
                removed = removed + 1
            end
            gone = gone + 1
            money = money + piece.price
        end
    end
    if removed > 0 then
        protect("Weide", F.rebuildPasture, placeable)
    end
    money = math.floor(money + 0.5)
    local farmId = placeable:getOwnerFarmId()
    if money > 0 then
        g_currentMission:addMoney(money, farmId, MoneyType.SHOP_PROPERTY_SELL, true, true)
        ServerRulesRoles.notifyFarm(farmId, "fenceRefund", ServerRulesRoles.formatMoney(money))
    end
    log("Weidezaun: %s (Hof %s): %d neue Stuecke, %d alte weg (%d davon von uns), %d EUR zurueck, Tiere vorher %d, jetzt %d",
        tostring(placeable:getName()), tostring(farmId), new, gone, removed, money, work.animals, animalsOf(placeable))
    return true
end

---The area for the animals follows the fence that is left
function F.rebuildPasture(placeable)
    if placeable.deleteNavigationMesh ~= nil then
        placeable:deleteNavigationMesh()
    end
    if placeable.createNavigationMesh ~= nil then
        placeable:createNavigationMesh()
    end
    local spec = placeable.spec_husbandryAnimals
    if spec ~= nil then
        spec.updateVisuals = true
        placeable:raiseActive()
    end
end

---Server, every frame
function F.update()
    for i = #F.checks, 1, -1 do
        local work = F.checks[i]
        if (g_time or 0) >= work.at then
            work.at = (g_time or 0) + F.NEXT_LOOK
            local ok, done = pcall(F.check, work)
            if not ok then
                log("Warnung: Weidezaun: %s", tostring(done))
            end
            if not ok or done then
                table.remove(F.checks, i)
            end
        end
    end
end

---Player who draws: the mod marks every piece, fixed parts such as gates included. They are left out while it marks.
function F.protectFixed(mod)
    if mod == nil or mod.onCustomizeFenceStart == nil or F.modWrapped then
        return
    end
    F.modWrapped = true
    local start = mod.onCustomizeFenceStart
    mod.onCustomizeFenceStart = function(self, placeable, ...)
        local fence = fenceOf(placeable)
        if fence ~= nil then
            protect("feste Teile", function()
                local free = {}
                for _, piece in ipairs(F.look(placeable)) do
                    if piece.kind ~= "fixed" then
                        free[#free + 1] = piece.segment
                    end
                end
                if #free < #piecesOf(placeable) then
                    fence.getSegments = function()
                        fence.getSegments = nil         -- only for the first question, then the game's own function again
                        return free
                    end
                end
            end)
        end
        start(self, placeable, ...)
        if fence ~= nil then
            fence.getSegments = nil
        end
    end
end

function F.onStartMission()
    local env = _G[F.MOD]
    if g_dedicatedServer == nil and env ~= nil then
        protect("Mod", F.protectFixed, env.RebuildPastureFence)
    end
end

function F.installHooks()
    if F.installed or HusbandryFenceCustomizeStartEvent == nil or HusbandryFenceCustomizeFinishEvent == nil then
        if not F.installed then
            log("Warnung: Weidezaun: Ereignisse des Spiels fehlen, alte Zaeune bleiben stehen")
        end
        return
    end
    F.installed = true
    local function fromPlayer(connection)
        return g_server ~= nil and connection ~= nil and not connection:getIsServer()
    end
    HusbandryFenceCustomizeStartEvent.run = Utils.prependedFunction(HusbandryFenceCustomizeStartEvent.run, function(event, connection)
        protect("Beginn", F.onStart, event.placeable, fromPlayer(connection))
    end)
    HusbandryFenceCustomizeFinishEvent.run = Utils.appendedFunction(HusbandryFenceCustomizeFinishEvent.run, function(event, connection)
        if fromPlayer(connection) then
            protect("Ende", F.onFinish, event.placeable, event.success)
        end
    end)
end

function F.reset()
    F.open, F.checks, F.warned = {}, {}, nil
end
