-- FS25_ServerRules - save the game when players leave (and on admin request)
--
-- A dedicated server pauses when nobody is online and then makes no autosave. Everything since the
-- last autosave was lost when the server was stopped afterwards (BR-163, 29.11.2026). So the server
-- saves right away when the last player leaves, and at most once per minute when another player
-- leaves. Admins can save from the Ctrl+R window.

ServerRulesSave = {}
ServerRulesSave.MIN_INTERVAL = 60000     -- ms between saves for "a player left" (not for the last one)
ServerRulesSave.lastSaveTime = -1000000
ServerRulesSave.pending = nil            -- reason of a save that could not run yet
ServerRulesSave.subscribed = false
ServerRulesSave.admins = {}              -- users seen as admin this session (by user id and unique id)
ServerRulesSave.adminScanTimer = 0
ServerRulesSave.ADMIN_SCAN_INTERVAL = 2000

local function now()
    return g_time or 0
end

---Number of players on the server (without the dedicated server itself)
function ServerRulesSave.countPlayers()
    local m = g_currentMission
    if m == nil or m.userManager == nil or m.userManager.getUsers == nil then
        return -1
    end
    local serverUserId = nil
    if m.getServerUserId ~= nil then
        serverUserId = m:getServerUserId()
    end
    local n = 0
    for _, user in pairs(m.userManager:getUsers()) do
        local id = user.getId ~= nil and user:getId() or nil
        if id ~= nil and id ~= serverUserId then
            n = n + 1
        end
    end
    return n
end

local function isSaving()
    local m = g_currentMission
    if m == nil then
        return false
    end
    local c = m.savegameController
    if c ~= nil and c.getIsSaving ~= nil then
        local ok, saving = pcall(c.getIsSaving, c)
        if ok and saving then
            return true
        end
    end
    return m.isSaving == true
end

---Saves the savegame now. Returns true, or false and a reason.
function ServerRulesSave.saveNow(reason)
    local m = g_currentMission
    if g_server == nil or m == nil or m.saveSavegame == nil then
        return false, "kein Server"
    end
    if m.missionInfo ~= nil and m.missionInfo.isValid == false then
        return false, "kein gueltiger Spielstand"
    end
    if isSaving() then
        ServerRulesSave.pending = reason
        ServerRules.log("Speichern (%s) verschoben: es wird gerade gespeichert", tostring(reason))
        return false, "es wird gerade gespeichert"
    end
    local ok, err = pcall(m.saveSavegame, m, true)
    if not ok then
        ServerRules.log("FEHLER beim Speichern (%s): %s", tostring(reason), tostring(err))
        return false, tostring(err)
    end
    ServerRulesSave.lastSaveTime = now()
    ServerRulesSave.pending = nil
    ServerRules.log("Gespeichert: %s", tostring(reason))
    return true
end

local function userKeys(user)
    local keys = {}
    if user ~= nil then
        if user.getId ~= nil then
            local ok, id = pcall(user.getId, user)
            if ok and id ~= nil then keys[#keys + 1] = "id:" .. tostring(id) end
        end
        if user.getUniqueUserId ~= nil then
            local ok, uid = pcall(user.getUniqueUserId, user)
            if ok and uid ~= nil and uid ~= "" then keys[#keys + 1] = "uid:" .. tostring(uid) end
        end
    end
    return keys
end

local function isMasterNow(user)
    if user ~= nil and user.getIsMasterUser ~= nil then
        local ok, master = pcall(user.getIsMasterUser, user)
        return ok and master == true
    end
    return false
end

---Remembers who is admin. When USER_REMOVED arrives the game has apparently already dropped the
-- admin flag of the leaving user (0.6.5: Alex left as admin, no save), so the flag is cached here.
function ServerRulesSave.scanAdmins()
    local m = g_currentMission
    if m == nil or m.userManager == nil or m.userManager.getUsers == nil then
        return
    end
    for _, user in pairs(m.userManager:getUsers()) do
        if isMasterNow(user) then
            for _, k in ipairs(userKeys(user)) do
                ServerRulesSave.admins[k] = true
            end
        end
    end
end

local function wasAdmin(user)
    if isMasterNow(user) then
        return true, "ja"
    end
    for _, k in ipairs(userKeys(user)) do
        if ServerRulesSave.admins[k] then
            return true, "ja (gemerkt)"
        end
    end
    return false, "nein"
end

local function forgetUser(user)
    for _, k in ipairs(userKeys(user)) do
        ServerRulesSave.admins[k] = nil
    end
end

---A player left: save if it was the last one (always) or an admin (at most once per minute,
-- otherwise caught up later); other players leaving do not trigger a save (Alex, 29.11.2026)
function ServerRulesSave.onUserRemoved(user)
    if g_server == nil then
        return
    end
    local players = ServerRulesSave.countPlayers()
    local name = user ~= nil and user.getNickname ~= nil and user:getNickname() or "?"
    local isAdmin, how = wasAdmin(user)
    forgetUser(user)
    ServerRules.log("Spieler gegangen: %s (Admin: %s, noch online: %d)", tostring(name), how, players)
    if players == 0 then
        ServerRulesSave.saveNow("letzter Spieler gegangen (" .. tostring(name) .. ")")
    elseif isAdmin then
        if now() - ServerRulesSave.lastSaveTime >= ServerRulesSave.MIN_INTERVAL then
            ServerRulesSave.saveNow("Admin gegangen (" .. tostring(name) .. ", noch " .. tostring(players) .. " online)")
        else
            ServerRulesSave.pending = "Admin gegangen (" .. tostring(name) .. ", nachgeholt)"
        end
    end
end

---Server update: catch up a save that had to wait
function ServerRulesSave.update(dt)
    ServerRulesSave.adminScanTimer = ServerRulesSave.adminScanTimer - (dt or 0)
    if ServerRulesSave.adminScanTimer <= 0 then
        ServerRulesSave.adminScanTimer = ServerRulesSave.ADMIN_SCAN_INTERVAL
        ServerRulesSave.scanAdmins()
    end
    if ServerRulesSave.pending ~= nil and now() - ServerRulesSave.lastSaveTime >= ServerRulesSave.MIN_INTERVAL and not isSaving() then
        ServerRulesSave.saveNow(ServerRulesSave.pending)
    end
end

function ServerRulesSave.subscribe()
    if ServerRulesSave.subscribed or g_server == nil then
        return
    end
    if g_messageCenter ~= nil and MessageType ~= nil and MessageType.USER_REMOVED ~= nil then
        g_messageCenter:subscribe(MessageType.USER_REMOVED, function(_, user)
            local ok, err = pcall(ServerRulesSave.onUserRemoved, user)
            if not ok then
                ServerRules.log("FEHLER Speichern beim Verlassen: %s", tostring(err))
            end
        end, ServerRulesSave)
        ServerRulesSave.subscribed = true
        ServerRules.log("Speichern beim Verlassen aktiv (Spieler online: %d)", ServerRulesSave.countPlayers())
        -- test of saving on the dedicated server without players: file modSettings/FS25_ServerRules/test-speichern.txt
        if ServerRules.getSettingsDirectory ~= nil and fileExists ~= nil and fileExists(ServerRules.getSettingsDirectory() .. "test-speichern.txt") then
            ServerRulesSave.saveNow("Test (Datei test-speichern.txt)")
        end
    else
        ServerRules.log("Warnung: MessageType.USER_REMOVED fehlt - kein Speichern beim Verlassen")
    end
end

function ServerRulesSave.unsubscribe()
    if ServerRulesSave.subscribed and g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(ServerRulesSave)
    end
    ServerRulesSave.subscribed = false
    ServerRulesSave.pending = nil
    ServerRulesSave.admins = {}
end
