-- FS25_ServerRules - Courseplay's info window (0.18.0, player's game only)
--
-- Courseplay shows its messages in a window at the top right. There it covers the messages of the
-- game (side notifications, new contracts, money). Once per game the window is moved next to the
-- help window at the top left - with Courseplay's own function, its files stay untouched.
-- Nothing happens without Courseplay, when the player has moved the window himself, or when the
-- server says <courseplay moveInfoWindow="false"/>.

ServerRulesCourseplay = {}
local C = ServerRulesCourseplay
C.MOD_NAME = "FS25_Courseplay"
C.INTERVAL = 1000           -- ms between two looks for the window
C.MAX_TRIES = 120           -- after that Courseplay is not there
C.EPSILON = 0.0005          -- part of the screen, "still at its default place"
C.OFFSET_X = 345            -- pixels at 1080p, right of the help window
C.OFFSET_Y = 75             -- pixels at 1080p, below the notice at the top

function C.reset()
    C.done = false
    C.timer = 0
    C.tries = 0
    C.result = nil
end
C.reset()

---Environment of the Courseplay mod (every mod has its own globals)
function C.getEnvironment()
    local env = _G[C.MOD_NAME]
    if env == nil and getfenv ~= nil then
        local ok, root = pcall(getfenv, 0)
        env = ok and type(root) == "table" and root[C.MOD_NAME] or nil
    end
    return type(env) == "table" and env or nil
end

function C.isEnabled()
    local rules = ServerRules.getActiveRules()
    return rules == nil or rules.moveCourseplayWindow ~= false
end

---Free place at the top left. @return x, y (top left corner of the window)
function C.getTarget()
    local scale = g_gameSettings ~= nil and g_gameSettings:getValue("uiScale") or 1
    local dx, dy = getNormalizedScreenValues(C.OFFSET_X * scale, C.OFFSET_Y * scale)
    return (g_hudAnchorLeft or 0) + dx, (g_hudAnchorTop or 1) - dy
end

---Moves the window if it is there. @return "moved" | "player" (moved by the player) | nil (not there yet)
function C.tryMove()
    local env = C.getEnvironment()
    local cp = env ~= nil and env.g_Courseplay or nil
    local hud = cp ~= nil and cp.infoTextsHud or nil
    if hud == nil or hud.moveToPosition == nil or type(hud.x) ~= "number" or type(hud.y) ~= "number" then
        return nil
    end
    local base = env.CpHudInfoTexts ~= nil and env.CpHudInfoTexts.basePosition or nil
    if base == nil then
        return nil
    end
    local x, y = getNormalizedScreenValues(base.x, base.y)
    if math.abs(hud.x - x) > C.EPSILON or math.abs(hud.y - y) > C.EPSILON then
        return "player"
    end
    hud:moveToPosition(C.getTarget())
    return "moved"
end

function C.update(dt)
    if C.done then
        return
    end
    C.timer = C.timer + (dt or 0)
    if C.timer < C.INTERVAL then
        return
    end
    C.timer = 0
    if g_dedicatedServer ~= nil then
        C.done, C.result = true, "server"
        return
    end
    -- a player's game waits for the rules: the server may have switched this off
    if g_server == nil and (ServerRules.client == nil or ServerRules.client.rules == nil) then
        return
    end
    if not C.isEnabled() then
        C.done, C.result = true, "off"
        return
    end
    C.tries = C.tries + 1
    local ok, result = pcall(C.tryMove)
    if not ok then
        C.done, C.result = true, "error"
        ServerRules.log("Warnung: Courseplay-Infofenster: %s", tostring(result))
    elseif result ~= nil then
        C.done, C.result = true, result
        if result == "moved" then
            ServerRules.log("Courseplay-Infofenster nach links oben verschoben (es verdeckte die Meldungen des Spiels)")
        end
    elseif C.tries >= C.MAX_TRIES then
        C.done, C.result = true, "none"
    end
end
