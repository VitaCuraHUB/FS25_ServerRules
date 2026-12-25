-- FS25_ServerRules - Mitspieler ohne Admin (0.20.0)
--
-- <members manager="true" rights="true" found="true" maxFarms="6"/>   serverRules.xml oder serverRules-auto.xml, Vorgabe aus
--   manager   ein Hof ohne gespeicherten Hofleiter bekommt einen: das am laengsten dabei seiende verbundene Mitglied
--   rights    wer einem Hof zum ersten Mal beitritt, bekommt alle Hof-Rechte ausser Hofleiter (einmalig)
--   found     wer keinen Hof hat, kann selbst einen gruenden (Fenster nach dem Laden, Knopf in "Unser Hof")
--   maxFarms  hoechstens so viele Hoefe (mit Namen), sonst kein Gruenden
--
-- Alles entscheidet der Server anhand der Verbindung. Vom Spieler-PC kommt nur "fragen" oder "gruenden",
-- nie eine Hofnummer, ein Name oder ein Recht.
--
-- FarmManager.lua und Farm.lua fehlen im Spielquelltext: Zugriffe sind mit pcall abgesichert und geloggt.
-- Gemessen (25.12.2026, Dedicated Server): createFarm legt direkt an; PlayerSetFarmEvent ohne Admin macht zum
-- Mitglied ohne Rechte; es gibt farm.players, farm.userIdToPlayer[userId].permissions / .isFarmManager und
-- farm:isUserFarmManager(userId).
-- Annahme (im Spiel pruefen): die Eintraege in farm.players tragen uniqueUserId und isFarmManager.
-- Spielquelltext: Farm:removeUser nimmt den Eintrag beim Hofwechsel ganz aus farm.players. Deshalb merkt die Mod
-- sich selbst, wer welche Rechte hatte (M.seen, "*" = Hofleiter).

ServerRulesMembers = {
    FILE = "serverRules-members.xml",
    CHECK_MS = 3000,          -- Pruefung der Hoefe
    AFTER_CHANGE_MS = 500,    -- nach einem Hofwechsel: erst die Ereignisse des Spiels
    JOIN_DELAY_MS = 2000,     -- nach dem Anlegen eines Hofs: erst das Netz, dann der Beitritt
    RETRY_MS = 30000,         -- derselbe Hofleiter-Fall fruehestens wieder
    ASK_DELAY_MS = 8000,      -- Spieler-PC: nach dem Ladebildschirm
    ASK_LIMIT_MS = 5000,      -- je Spieler zwischen zwei Anfragen
    FOUND_LIMIT_MS = 10000,
    DEFAULT_MAX_FARMS = 6,
    MAX_FARM_ID = 8,          -- falls FarmManager.MAX_NUM_FARMS fehlt
    NAME_CHARS = 24,          -- Zeichen des Spielernamens im Hofnamen
    CREATE_WAYS = {"direct", "event"},
    -- Womit jemand eine ANDERE Person aus dem Hof entfernt. Nur HIER stehen die Namen (welches davon laeuft,
    -- wird im Spiel gemessen: Befehl 709). ".run" = Netz-Ereignis mit self.userId, sonst Funktion mit userId.
    KICK_SOURCES = {"RemovePlayerFromFarmEvent.run", "KickBanEvent.run", "FarmManager.removeUserFromFarm"},
    hooked = {},              -- "Klasse.Funktion" -> Klasse, an der der Haken sitzt
}
local M = ServerRulesMembers

local function log(fmt, ...)
    ServerRules.log(fmt, ...)
end

function M.reset()
    M.seen = {}          -- farmId -> { uid = true | "recht,recht" }: erster Beitritt erledigt, zuletzt gesehene Rechte (gespeichert)
    M.pending = {}       -- angelegte Hoefe, deren Gruender gleich beitritt
    M.present = {}       -- farmId -> { uid = {record, had} }: war bei der letzten Pruefung da (nur diese Sitzung)
    M.founded = {}       -- uid -> farmId: selbst gegruendet (gespeichert)
    M.loaded = false
    M.brokenSource = nil
    M.clock = 0
    M.timer = 0
    M.due = nil
    M.tried = {}         -- "farm/uid" -> Zeit des letzten Versuchs
    M.logged = {}        -- je Fall einmal ins Log
    M.requests = {}      -- "uid/aktion" -> Zeit
    M.subscribed = false
    M.client = {waited = 0, asked = false, offer = false, done = false}
end
M.reset()

local function logOnce(key, fmt, ...)
    if not M.logged[key] then
        M.logged[key] = true
        log(fmt, ...)
    end
end

---------------------------------------------------------------------------------------------------
-- Einstellungen

---<members .../> (aus ServerRulesSettings.load). nil ohne das Element, damit die Auto-Datei gelten kann.
function M.readSettings(xml, key)
    if not hasXMLProperty(xml, key) then
        return nil
    end
    local function on(name)
        return getXMLBool(xml, key .. "#" .. name) == true
    end
    local maxFarms = getXMLInt(xml, key .. "#maxFarms") or M.DEFAULT_MAX_FARMS
    return {manager = on("manager"), rights = on("rights"), found = on("found"),
        maxFarms = math.max(1, math.min(maxFarms, 16))}
end

---Schalter in Kraft (Server: eigene Einstellungen, Spieler: uebertragene Regeln) oder nil
function M.getConfig()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    return rules ~= nil and rules.members or nil
end

---------------------------------------------------------------------------------------------------
-- Spieler, Hoefe, Mitglieder

local function isSpectatorId(farmId)
    return farmId == nil or farmId == 0 or (FarmManager ~= nil and farmId == FarmManager.SPECTATOR_FARM_ID)
end

local function isRealFarm(farm)
    return ServerRulesRoles.isVisibleFarm(farm)
end

local function isMaster(user)
    if user.getIsMasterUser == nil then
        return false
    end
    local ok, master = pcall(user.getIsMasterUser, user)
    return ok and master == true
end

---Verbundene Spieler: { id, uid, name, farm, farmId, admin, connection (nil = Spieler am Server-PC) }
function M.users()
    local list = {}
    local m = g_currentMission
    if m == nil or m.userManager == nil or g_farmManager == nil then
        return list
    end
    local serverUserId = m.getServerUserId ~= nil and m:getServerUserId() or nil
    for _, user in pairs(m.userManager:getUsers()) do
        local id = user:getId()
        local isLocal = g_dedicatedServer == nil and g_client ~= nil and m.playerUserId ~= nil and id == m.playerUserId
        local connection = nil
        if not isLocal and user.getConnection ~= nil then
            connection = user:getConnection()
        end
        if isLocal or (connection ~= nil and id ~= serverUserId) then
            local uid = user.getUniqueUserId ~= nil and user:getUniqueUserId() or nil
            if uid == nil or uid == "" then
                uid = "id" .. tostring(id)    -- gilt nur fuer diese Sitzung
            end
            uid = tostring(uid)
            local farm = g_farmManager:getFarmByUserId(id)
            local admin = isMaster(user)
            if not admin and ServerRulesSave ~= nil and ServerRulesSave.admins ~= nil then
                admin = ServerRulesSave.admins["uid:" .. uid] == true
            end
            list[#list + 1] = {
                id = id, uid = uid, name = tostring(user.getNickname ~= nil and user:getNickname() or "?"),
                farm = farm, farmId = farm ~= nil and farm.farmId or 0, admin = admin, connection = connection,
            }
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---Gespeicherte Mitglieder eines Hofs in ihrer Reihenfolge
function M.savedMembers(farm)
    local list = {}
    local players = farm ~= nil and farm.players or nil
    if type(players) ~= "table" then
        logOnce("players", "Warnung: farm.players fehlt - Hofleiter nur nach den verbundenen Spielern")
        return list
    end
    for _, p in ipairs(players) do
        list[#list + 1] = p
    end
    if #list == 0 and next(players) ~= nil then
        logOnce("playersKeyed", "Warnung: farm.players ist keine Liste - Reihenfolge unbekannt")
        for _, p in pairs(players) do
            list[#list + 1] = p
        end
    end
    return list
end

local function recordOf(farm, userId)
    local map = farm ~= nil and farm.userIdToPlayer or nil
    return type(map) == "table" and map[userId] or nil
end

---Spielerkennung eines gespeicherten Mitglieds; users hilft, wenn der Eintrag selbst keine traegt
local function recordUid(record, farm, users)
    if record.uniqueUserId ~= nil and record.uniqueUserId ~= "" then
        return tostring(record.uniqueUserId)
    end
    for _, u in ipairs(users or {}) do
        if recordOf(farm, u.id) == record then
            return u.uid
        end
    end
    return nil
end

local function isManager(farm, user)
    local record = recordOf(farm, user.id)
    if record ~= nil and record.isFarmManager == true then
        return true
    end
    if farm.isUserFarmManager ~= nil then
        local ok, result = pcall(farm.isUserFarmManager, farm, user.id)
        return ok and result == true
    end
    return false
end

---Namen aller Hof-Rechte (Farm.PERMISSIONS: Liste oder Tabelle)
function M.rights()
    local list = {}
    local all = Farm ~= nil and Farm.PERMISSIONS or nil
    if type(all) == "table" then
        for k, v in pairs(all) do
            if type(v) == "string" then
                list[#list + 1] = v
            elseif type(k) == "string" then
                list[#list + 1] = k
            end
        end
        table.sort(list)
    end
    if #list == 0 then
        logOnce("rights", "Warnung: Farm.PERMISSIONS fehlt - Hof-Rechte koennen nicht vergeben werden")
    end
    return list
end

local function hasAnyRight(record)
    for _, value in pairs(type(record.permissions) == "table" and record.permissions or {}) do
        if value == true then
            return true
        end
    end
    return false
end

---Rechte eines Mitglieds an alle Spieler schicken
function M.sendPermissions(userId, permissions, manager)
    local event = PlayerPermissionsEvent
    if event == nil then
        logOnce("permEvent", "FEHLER: PlayerPermissionsEvent fehlt - die Spieler sehen die Rechte erst nach neuem Beitritt")
        return false
    end
    local data = {}
    for _, right in ipairs(M.rights()) do
        data[right] = permissions[right] == true
    end
    local ok, err = false, "new fehlt"
    if event.new ~= nil then
        -- an alle: sendEvent des Spiels filtert nach Objekten, die hier nicht passen
        ok, err = pcall(function() g_server:broadcastEvent(event.new(userId, data, manager)) end)
    end
    if not ok and event.sendEvent ~= nil then
        ok, err = pcall(event.sendEvent, userId, data, manager)
    end
    if not ok then
        logOnce("permSend", "FEHLER: Rechte nicht an die Spieler verteilt: %s", tostring(err))
    end
    return ok
end

---Server: alle Rechte geben, auf Wunsch auch Hofleiter. Nur fuer den Hof, auf dem die Person gerade ist.
function M.setRights(farm, user, manager)
    local record = recordOf(farm, user.id)
    if record == nil then
        return false
    end
    local ok, err = pcall(function()
        if type(record.permissions) ~= "table" then
            record.permissions = {}
        end
        for _, right in ipairs(M.rights()) do
            record.permissions[right] = true
        end
        record.isFarmManager = manager == true or record.isFarmManager == true
        M.sendPermissions(user.id, record.permissions, record.isFarmManager)
    end)
    if not ok then
        logOnce("setRights", "FEHLER: Rechte nicht gesetzt: %s", tostring(err))
    end
    return ok
end

---------------------------------------------------------------------------------------------------
-- Hofleiter (manager) und erste Rechte (rights)

---Zuletzt gesehene Rechte eines Mitglieds als Text ("*" = Hofleiter)
local function rightsText(record)
    local list = {}
    if record.isFarmManager == true then
        list[1] = "*"
    end
    for _, right in ipairs(M.rights()) do
        if type(record.permissions) == "table" and record.permissions[right] == true then
            list[#list + 1] = right
        end
    end
    return table.concat(list, ",")
end

---Merkstand einer Person auf einem Hof: nil = war noch nie da
function M.memo(farmId, uid)
    return M.seen[farmId] ~= nil and M.seen[farmId][uid] or nil
end

function M.remember(farmId, uid, value)
    M.seen[farmId] = M.seen[farmId] or {}
    M.seen[farmId][uid] = value
end

local function isLeaderMemo(memo)
    return type(memo) == "string" and string.sub(memo, 1, 1) == "*"
end

---Der Gruender dieses Hofs war noch nie dort
local function founderMissing(farmId)
    for uid, id in pairs(M.founded) do
        if id == farmId and M.memo(farmId, uid) == nil then
            return true
        end
    end
    return false
end

---Hat der Hof gar keinen gespeicherten Hofleiter, wird einer bestimmt
function M.appoint(farm, here, users)
    local farmId = farm.farmId
    local saved = M.savedMembers(farm)
    local listed = {}
    for _, record in ipairs(saved) do
        if record.isFarmManager == true then
            return false
        end
        local uid = recordUid(record, farm, users)
        if uid ~= nil then
            listed[uid] = true
        end
    end
    -- ein Leiter, der gerade auf einem anderen Hof ist, steht nicht in farm.players: die Mod kennt ihn noch
    for uid, memo in pairs(M.seen[farmId] or {}) do
        if not listed[uid] and isLeaderMemo(memo) then
            return false
        end
    end
    for _, u in ipairs(here) do
        if isManager(farm, u) then
            return false
        end
    end
    if founderMissing(farmId) then
        return false
    end
    -- Reihenfolge in farm.players: wer am laengsten dabei ist
    local function position(u)
        local record = recordOf(farm, u.id)
        for i, p in ipairs(saved) do
            if p == record or recordUid(p, farm, users) == u.uid then
                return i
            end
        end
        return #saved + 1
    end
    -- frueherer Leiter zuerst, dann Nicht-Admins (das Spiel macht Admins von selbst zum Leiter)
    local function rank(u)
        return isLeaderMemo(M.memo(farmId, u.uid)) and 0 or (u.admin and 2 or 1)
    end
    local best = nil
    for _, u in ipairs(here) do
        -- "" = hat hier keine Rechte mehr (entzogen oder rausgeworfen): nie von selbst Leiter
        if M.memo(farmId, u.uid) ~= "" then
            if best == nil or rank(u) < rank(best) or (rank(u) == rank(best) and position(u) < position(best)) then
                best = u
            end
        end
    end
    if best == nil then
        return false
    end
    local case = farmId .. "/" .. best.uid
    if M.tried[case] ~= nil and M.clock - M.tried[case] < M.RETRY_MS then
        return false
    end
    M.tried[case] = M.clock
    if not M.setRights(farm, best, true) then
        return false
    end
    logOnce("leader/" .. case, "Hofleiter bestimmt: %s auf Hof %d (%s)", best.name, farmId, tostring(farm.name))
    if not isManager(farm, best) then
        logOnce("stick/" .. case, "FEHLER: Hof %d nimmt den Hofleiter nicht an (bitte melden)", farmId)
    end
    return true
end

---Erster Beitritt zu diesem Hof: alle Rechte ausser Hofleiter, nur dieses eine Mal
function M.firstJoin(farm, user)
    local record = recordOf(farm, user.id)
    local farmId = farm.farmId
    if record == nil then
        return
    end
    if record.isFarmManager ~= true then
        if hasAnyRight(record) then
            -- da hat schon jemand etwas eingestellt: nur merken
            logOnce("has/" .. farmId .. "/" .. user.uid, "Rechte auf Hof %d fuer %s schon eingestellt - bleiben", farmId, user.name)
        else
            if #M.rights() == 0 or not M.setRights(farm, user, false) then
                return
            end
            log("Neues Mitglied: %s hat auf Hof %d (%s) alle Rechte ausser Hofleiter", user.name, farmId, tostring(farm.name))
        end
    end
    M.remember(farmId, user.uid, true)
end

---Wer den Hof verlaesst, verliert im Spiel seine Rechte (gemessen 25.12.2026). Kommt die Person zurueck, gilt wieder,
---was der Hofleiter zuletzt eingestellt hatte - nicht mehr und nicht weniger.
function M.restore(farm, user, text)
    local record = recordOf(farm, user.id)
    if record == nil or text == "" or hasAnyRight(record) or record.isFarmManager == true then
        return false
    end
    local ok, err = pcall(function()
        if type(record.permissions) ~= "table" then
            record.permissions = {}
        end
        local known = {}
        for _, right in ipairs(M.rights()) do
            known[right] = true
        end
        for right in string.gmatch(text, "[^,]+") do
            if right == "*" then
                record.isFarmManager = true
            elseif known[right] then
                record.permissions[right] = true
            end
        end
        M.sendPermissions(user.id, record.permissions, record.isFarmManager == true)
    end)
    if not ok then
        logOnce("restore", "FEHLER: Rechte nicht wiederhergestellt: %s", tostring(err))
        return false
    end
    log("Wieder da: %s hat auf Hof %d (%s) die Rechte von vorher", user.name, farm.farmId, tostring(farm.name))
    return true
end

function M.checkFarm(farm, users, cfg)
    local farmId = farm.farmId
    local here = {}
    for _, u in ipairs(users) do
        if u.farmId == farmId and recordOf(farm, u.id) ~= nil then
            here[#here + 1] = u
        end
    end
    if #here == 0 then
        return
    end
    -- der Gruender wird beim ersten Beitritt Hofleiter, auch wenn schon jemand leitet
    for _, u in ipairs(here) do
        if M.founded[u.uid] == farmId and M.memo(farmId, u.uid) == nil and #M.rights() > 0 and M.setRights(farm, u, true) then
            M.remember(farmId, u.uid, true)
            log("Gruender da: %s ist Hofleiter von Hof %d (%s)", u.name, farmId, tostring(farm.name))
        end
    end
    local before = (M.presentBefore or {})[farmId] or {}
    -- derselbe Eintrag wie bei der letzten Pruefung: die Person war durchgehend da. Nach einem Hofwechsel legt das Spiel
    -- einen neuen an, auch wenn er schneller ging als die Pruefung.
    local function stayed(u)
        local was = before[u.uid]
        return was ~= nil and was.record == recordOf(farm, u.id) and was or nil
    end
    -- ohne lesbare Merkdatei weiss niemand, wer schon einmal dabei war
    if cfg.rights and M.loaded then
        for _, u in ipairs(here) do
            local memo = M.memo(farmId, u.uid)
            if type(memo) == "string" and stayed(u) == nil then
                M.restore(farm, u, memo)
            end
        end
    end
    if cfg.manager then
        M.appoint(farm, here, users)
    end
    if not M.loaded then
        return
    end
    M.present[farmId] = {}
    for _, u in ipairs(here) do
        if cfg.rights and M.memo(farmId, u.uid) == nil then
            M.firstJoin(farm, u)
        end
        local record = recordOf(farm, u.id)
        local text, memo, was = rightsText(record), M.memo(farmId, u.uid), stayed(u)
        if cfg.rights then
            if memo ~= nil then
                M.remember(farmId, u.uid, text)
            end
        elseif memo ~= nil then
            -- ohne Rechte-Schalter nur aufzeichnen. Leer nur, wenn die Rechte vor unseren Augen verschwunden sind,
            -- nicht weil das Spiel sie beim Hofwechsel geloescht hat.
            if text ~= "" or (was ~= nil and was.had) then
                M.remember(farmId, u.uid, text)
            end
        elseif record.isFarmManager == true then
            M.remember(farmId, u.uid, text)    -- der Hofleiter wird immer gemerkt (siehe appoint)
        end
        M.present[farmId][u.uid] = {record = record, had = text ~= ""}
    end
end

---Eintraege geloeschter Hoefe vergessen (ein neuer Hof mit derselben Nummer faengt neu an)
local function prune()
    if g_farmManager.getFarms == nil or next(g_farmManager:getFarms()) == nil then
        return
    end
    for farmId in pairs(M.seen) do
        if g_farmManager:getFarmById(farmId) == nil then
            M.seen[farmId] = nil
        end
    end
    for uid, farmId in pairs(M.founded) do
        if g_farmManager:getFarmById(farmId) == nil then
            M.founded[uid] = nil
        end
    end
end

---Server: alle Hoefe mit verbundenen Spielern pruefen
function M.check()
    if g_server == nil or g_farmManager == nil then
        return
    end
    local cfg = M.getConfig()
    if cfg == nil or not (cfg.manager or cfg.rights or cfg.found) then
        return
    end
    if not M.loaded and M.brokenSource == nil then
        M.load()
    end
    local users = M.users()
    prune()
    local done = {}
    M.presentBefore, M.present = M.present or {}, {}
    for _, u in ipairs(users) do
        if u.farm ~= nil and not done[u.farmId] and isRealFarm(u.farm) then
            done[u.farmId] = true
            M.checkFarm(u.farm, users, cfg)
        end
    end
end

---Hofwechsel: wer gewechselt hat, gilt nicht mehr als durchgehend da; Hoefe gleich nach den Ereignissen des Spiels pruefen
function M.onFarmChanged(player)
    if M.getConfig() == nil then
        return
    end
    if type(player) == "table" and player.userId ~= nil then
        for _, u in ipairs(M.users()) do
            if u.id == player.userId then
                for _, here in pairs(M.present) do
                    here[u.uid] = nil
                end
            end
        end
    end
    M.due = M.clock + M.AFTER_CHANGE_MS
end

function M.update(dt)
    if g_server == nil then
        return
    end
    M.clock = M.clock + (dt or 0)
    M.timer = M.timer + (dt or 0)
    M.updatePending()
    if M.timer < M.CHECK_MS and (M.due == nil or M.clock < M.due) then
        return
    end
    M.timer = 0
    M.due = nil
    M.check()
end

function M.subscribe()
    if M.subscribed or g_server == nil then
        return
    end
    if g_messageCenter ~= nil and MessageType ~= nil and MessageType.PLAYER_FARM_CHANGED ~= nil then
        g_messageCenter:subscribe(MessageType.PLAYER_FARM_CHANGED, function(first, second)
            -- mit Ziel ruft das Spiel (Ziel, Spielfigur)
            local ok, err = pcall(M.onFarmChanged, second or first)
            if not ok then
                logOnce("changed", "Warnung: Hofwechsel: %s", tostring(err))
            end
        end, M)
        M.subscribed = true
    end
end

function M.unsubscribe()
    if M.subscribed and g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(M)
    end
    M.subscribed = false
end

---------------------------------------------------------------------------------------------------
-- Haken: Rechte aendern, Rauswurf (nur der Server entscheidet)

---Die Verwaltung hat Rechte geaendert: sofort merken, nicht erst bei der naechsten Pruefung
function M.onPermissions(event, connection)
    if g_server == nil or connection == nil or connection:getIsServer() or not M.loaded then
        return
    end
    local cfg = M.getConfig()
    if cfg == nil or not (cfg.manager or cfg.rights or cfg.found) then
        return
    end
    for _, u in ipairs(M.users()) do
        if u.id == event.userId and u.farm ~= nil and isRealFarm(u.farm) then
            local record = recordOf(u.farm, u.id)
            -- abgelehnt (kein Recht dazu): dann hat das Spiel nichts uebernommen
            if record == nil or record.permissions ~= event.permissions then
                return
            end
            local text = rightsText(record)
            if cfg.rights or M.memo(u.farmId, u.uid) ~= nil or record.isFarmManager == true then
                M.remember(u.farmId, u.uid, text)
            end
            local here = (M.present[u.farmId] or {})[u.uid]
            if here ~= nil then
                here.had = text ~= ""
            end
        end
    end
end

---Vor einem moeglichen Rauswurf: wen trifft es, wo steht die Person? nil = kein Rauswurf (auch: sie geht selbst)
function M.beforeRemoval(source, object, argument)
    if g_server == nil or not M.loaded or M.getConfig() == nil then
        return nil
    end
    local userId, connection = argument, nil
    if string.sub(source, -4) == ".run" then
        userId, connection = object.userId, argument
        if connection == nil or connection:getIsServer() then
            return nil
        end
    end
    local target = nil
    for _, u in ipairs(M.users()) do
        if u.id == userId then
            target = u
        end
    end
    if target == nil or target.farm == nil or not isRealFarm(target.farm) then
        return nil
    end
    local record = recordOf(target.farm, userId)
    if record == nil then
        return nil
    end
    -- wer hat es ausgeloest? Ohne Verbindung: am Server-PC selbst
    local actor, name = g_currentMission.playerUserId, "Server"
    if connection ~= nil then
        if connection == target.connection then
            return nil
        end
        local user = g_currentMission.userManager:getUserByConnection(connection)
        if user ~= nil then
            actor, name = user:getId(), tostring(user.getNickname ~= nil and user:getNickname() or "?")
        else
            actor = nil
        end
    end
    if actor == userId then
        return nil
    end
    return {source = source, farm = target.farm, userId = userId, uid = target.uid, name = target.name, by = name, record = record}
end

---Nach dem Ereignis: nur wenn die Person wirklich nicht mehr auf dem Hof steht. Merkstand leer = keine Rechte,
---und auch kein erneuter erster Beitritt.
function M.afterRemoval(removal)
    if recordOf(removal.farm, removal.userId) == removal.record then
        return false
    end
    local farmId = removal.farm.farmId
    M.remember(farmId, removal.uid, "")
    if M.present[farmId] ~= nil then
        M.present[farmId][removal.uid] = nil
    end
    log("Rauswurf (%s): %s hat %s aus Hof %d entfernt - keine Rechte beim Wiederkommen", removal.source, removal.by,
        removal.name, farmId)
    return true
end

local function guard(fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then
        logOnce("hookRun", "Warnung: Mitglieder-Haken: %s", tostring(result))
        return nil
    end
    return result
end

---"Klasse.Funktion" einhaengen, nur wenn es sie gibt und nur einmal
local function hook(name, wrapper)
    local class, method = string.match(name, "^(%w+)%.(%w+)$")
    local owner = class ~= nil and _G[class] or nil
    if type(owner) ~= "table" or type(owner[method]) ~= "function" then
        return false
    end
    if M.hooked[name] ~= owner then
        owner[method] = Utils.overwrittenFunction(owner[method], wrapper)
        M.hooked[name] = owner
    end
    return true
end

function M.installHooks()
    local ok, err = pcall(function()
        hook("PlayerPermissionsEvent.run", function(self, superFunc, connection, ...)
            superFunc(self, connection, ...)
            guard(M.onPermissions, self, connection)
        end)
        for _, name in ipairs(M.KICK_SOURCES) do
            hook(name, function(self, superFunc, argument, ...)
                local removal = guard(M.beforeRemoval, name, self, argument)
                superFunc(self, argument, ...)
                if removal ~= nil then
                    guard(M.afterRemoval, removal)
                end
            end)
        end
    end)
    if not ok then
        log("Warnung: Mitglieder-Haken: %s", tostring(err))
    end
end

---------------------------------------------------------------------------------------------------
-- Gruenden (found)

local function visibleFarms()
    local list = {}
    for _, farm in pairs(g_farmManager:getFarms()) do
        if isRealFarm(farm) then
            list[#list + 1] = farm
        end
    end
    return list
end

local function maxFarmId()
    return (FarmManager ~= nil and FarmManager.MAX_NUM_FARMS) or M.MAX_FARM_ID
end

function M.freeFarmId()
    for id = 1, maxFarmId() do
        if g_farmManager:getFarmById(id) == nil then
            return id
        end
    end
    return nil
end

function M.freeColor()
    local used = {}
    for _, farm in pairs(g_farmManager:getFarms()) do
        if farm.color ~= nil then
            used[farm.color] = true
        end
    end
    local count = (Farm ~= nil and type(Farm.COLORS) == "table" and #Farm.COLORS) or M.MAX_FARM_ID
    for i = 1, math.max(1, count) do
        if not used[i] then
            return i
        end
    end
    return 1
end

---"Hof <Spielername>", Umlaute werden nicht zerschnitten; ein vorhandener Name bekommt eine Zahl
function M.farmName(nickname)
    local text = tostring(nickname or ""):gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local n, i = 0, 1
    while i <= #text and n < M.NAME_CHARS do
        local b = string.byte(text, i)
        local len = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
        n, i = n + 1, i + len
    end
    local base = "Hof " .. text:sub(1, i - 1)
    local taken = {}
    for _, farm in ipairs(visibleFarms()) do
        taken[tostring(farm.name)] = true
    end
    local name, k = base, 1
    while taken[name] do
        k = k + 1
        name = base .. " " .. k
    end
    return name
end

---Der eigene Hof einer Person: selbst gegruendet, dort Hofleiter oder das einzige Mitglied
function M.ownFarm(uid, users)
    for _, farm in ipairs(visibleFarms()) do
        -- "*" in der Merkliste: Leiter dort, auch wenn er gerade nicht auf dem Hof steht
        if M.founded[uid] == farm.farmId or isLeaderMemo(M.memo(farm.farmId, uid)) then
            return farm
        end
        local saved = M.savedMembers(farm)
        for _, record in ipairs(saved) do
            if (record.isFarmManager == true or #saved == 1) and recordUid(record, farm, users) == uid then
                return farm
            end
        end
    end
    return nil
end

---Gibt es schon einen Hof mit Mitgliedern? Dann nennt das Fenster zuerst den Beitritt.
function M.anyFarmWithMembers()
    for _, farm in ipairs(visibleFarms()) do
        if #M.savedMembers(farm) > 0 then
            return true
        end
    end
    return false
end

---nil = darf gruenden, sonst der Schluessel der Absage
function M.foundBlock(user, cfg)
    if cfg == nil or not cfg.found then
        return "memFoundOff"
    end
    if not isSpectatorId(user.farmId) and not (user.farm ~= nil and user.farm.isSpectator) then
        return "memHasFarm"
    end
    if M.ownFarm(user.uid, M.users()) ~= nil then
        return "memHasFarm"
    end
    if #visibleFarms() >= (cfg.maxFarms or M.DEFAULT_MAX_FARMS) or M.freeFarmId() == nil then
        return "memMaxFarms"
    end
    return nil
end

local function farmIds()
    local ids = {}
    for _, farm in pairs(g_farmManager:getFarms()) do
        ids[farm.farmId] = true
    end
    return ids
end

M.WAYS = {}

---Weg 1: direkt anlegen. Gemessen (Befehl 706, 25.12.2026): Farm ist ein Netz-Objekt, createFarm meldet es an, das Spiel verteilt
---den Hof selbst an alle. FarmCreateUpdateEvent mit Hofnummer waere eine AENDERUNG eines Hofs, den die Spieler-PCs noch nicht kennen.
function M.WAYS.direct(name, color, farmId)
    assert(g_farmManager.createFarm ~= nil, "createFarm fehlt")
    local farm, err = g_farmManager:createFarm(name, color, nil, farmId)
    if farm == nil then
        error("createFarm: " .. tostring(err))
    end
    return farm
end

---Weg 2: das Ereignis des Admin-Wegs auf dem Server ausfuehren, mit einer gedachten Admin-Verbindung
function M.WAYS.event(name, color, farmId)
    assert(FarmCreateUpdateEvent ~= nil and FarmCreateUpdateEvent.new ~= nil, "FarmCreateUpdateEvent fehlt")
    local m = g_currentMission
    local pseudo = {
        getIsServer = function() return false end,
        getIsLocal = function() return true end,
        sendEvent = function() end,
    }
    local master = {
        getId = function() return m.getServerUserId ~= nil and m:getServerUserId() or 1 end,
        getUniqueUserId = function() return "" end,
        getNickname = function() return "Server" end,
        getIsMasterUser = function() return true end,
    }
    local restore = {}
    local function answer(owner, key, value)
        if owner ~= nil and owner[key] ~= nil then
            local original, own = owner[key], rawget(owner, key)
            restore[#restore + 1] = function() owner[key] = own end
            owner[key] = function(o, connection, ...)
                if connection == pseudo then
                    return value
                end
                return original(o, connection, ...)
            end
        end
    end
    answer(m.userManager, "getUserByConnection", master)
    answer(m.userManager, "getIsConnectionMasterUser", true)
    local before = farmIds()
    local ok, err = pcall(function()
        for _, id in ipairs({false, farmId}) do
            FarmCreateUpdateEvent.new(name, color, nil, id or nil):run(pseudo)
            for newId in pairs(farmIds()) do
                if not before[newId] then
                    return
                end
            end
        end
    end)
    for _, undo in ipairs(restore) do
        undo()
    end
    for newId in pairs(farmIds()) do
        if not before[newId] then
            return g_farmManager:getFarmById(newId)
        end
    end
    error(ok and "Ereignis hat keinen Hof angelegt" or tostring(err))
end

---Legt einen Hof an; faellt auf den naechsten Weg zurueck. Die Wege stehen in M.CREATE_WAYS.
function M.createFarm(name, color, farmId)
    for _, way in ipairs(M.CREATE_WAYS) do
        local ok, farm = pcall(M.WAYS[way], name, color, farmId)
        if ok and farm ~= nil and farm.farmId ~= nil then
            log("Hof %d angelegt: %s (Weg %s)", farm.farmId, tostring(farm.name), way)
            return farm, way
        end
        log("Warnung: Hof anlegen (Weg %s): %s", way, tostring(farm))
    end
    return nil
end

local function tell(user, key, ...)
    ServerRulesRoles.notify(user.connection, key, ...)
end

---Spielfigur einer Person (ueber das Spielersystem, sonst ueber die Verbindung)
function M.playerOf(user)
    local m = g_currentMission
    local player = m.playerSystem ~= nil and m.playerSystem.getPlayerByUserId ~= nil and m.playerSystem:getPlayerByUserId(user.id) or nil
    if player == nil and user.connection ~= nil and m.connectionsToPlayer ~= nil then
        player = m.connectionsToPlayer[user.connection]
    end
    return player
end

---Server: eigenen Hof gruenden. Alles ausser "wer fragt" bestimmt der Server.
function M.found(user)
    local cfg = M.getConfig()
    local block = M.foundBlock(user, cfg)
    if block ~= nil then
        log("Gruenden abgelehnt fuer %s: %s", user.name, block)
        tell(user, block)
        return false, block
    end
    local player = M.playerOf(user)
    if player == nil or PlayerSetFarmEvent == nil or PlayerSetFarmEvent.new == nil then
        log("FEHLER: Gruenden: Spielfigur oder PlayerSetFarmEvent fehlt (%s)", user.name)
        tell(user, "memFoundFailed")
        return false, "memFoundFailed"
    end
    local farm = M.createFarm(M.farmName(user.name), M.freeColor(), M.freeFarmId())
    if farm == nil then
        tell(user, "memFoundFailed")
        return false, "memFoundFailed"
    end
    M.founded[user.uid] = farm.farmId
    M.seen[farm.farmId] = {}
    -- erst muessen alle Spieler-PCs den neuen Hof kennen (naechste Netz-Runden), dann folgt der Beitritt
    M.pending[#M.pending + 1] = {uid = user.uid, farmId = farm.farmId, at = M.clock + M.JOIN_DELAY_MS}
    return true
end

---Server: zweiter Teil des Gruendens, kurz nach dem Anlegen
function M.finishFound(p)
    local farm = g_farmManager:getFarmById(p.farmId)
    local user = nil
    for _, u in ipairs(M.users()) do
        if u.uid == p.uid then
            user = u
        end
    end
    if farm == nil or user == nil then
        log("Gruenden: %s, Hof %d bleibt ohne Mitglied", farm == nil and "Hof verschwunden" or "Person nicht mehr verbunden", p.farmId)
        return false
    end
    if not isSpectatorId(user.farmId) and not (user.farm ~= nil and user.farm.isSpectator) then
        log("Gruenden: %s ist inzwischen auf Hof %s", user.name, tostring(user.farmId))
        return false
    end
    local player = M.playerOf(user)
    -- derselbe Weg wie "Hof beitreten" im Spiel, mit der echten Verbindung der Person
    local connection = user.connection or {getIsServer = function() return false end, sendEvent = function() end}
    local ok, err = pcall(function()
        PlayerSetFarmEvent.new(player, farm.farmId, farm.password):run(connection)
    end)
    if not ok or recordOf(farm, user.id) == nil then
        log("FEHLER: %s nicht in Hof %d aufgenommen: %s", user.name, farm.farmId, tostring(err))
        tell(user, "memJoinByHand")
        return false, "memJoinByHand"
    end
    if M.setRights(farm, user, true) then
        M.remember(farm.farmId, user.uid, rightsText(recordOf(farm, user.id)))
    end
    log("Hof gegruendet: %s ist Hofleiter von Hof %d (%s)", user.name, farm.farmId, tostring(farm.name))
    tell(user, "memFounded", farm.name)
    for _, other in ipairs(M.users()) do
        if other.id ~= user.id then
            ServerRulesRoles.notify(other.connection, "memFoundedOther", user.name, farm.name)
        end
    end
    if user.connection ~= nil then
        ServerRules.board("sendState", user.connection)
    end
    return true
end

function M.updatePending()
    for i = #M.pending, 1, -1 do
        local p = M.pending[i]
        if M.clock >= p.at then
            table.remove(M.pending, i)
            local ok, err = pcall(M.finishFound, p)
            if not ok then
                log("FEHLER: Gruenden abschliessen: %s", tostring(err))
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Anfragen vom Spieler-PC

function M.userOfConnection(connection)
    for _, u in ipairs(M.users()) do
        if u.connection == connection then
            return u
        end
    end
    return nil
end

local function limited(user, action)
    local key = user.uid .. "/" .. action
    local now = g_time or 0
    local wait = action == "found" and M.FOUND_LIMIT_MS or M.ASK_LIMIT_MS
    if M.requests[key] ~= nil and now - M.requests[key] < wait then
        return true
    end
    M.requests[key] = now
    return false
end

---Server: "ask" (darf ich gruenden?) oder "found" (gruenden); connection nil = Spieler am Server-PC
function M.handle(connection, action)
    if g_server == nil or (connection ~= nil and connection:getIsServer()) then
        return
    end
    if action ~= "ask" and action ~= "found" then
        return
    end
    local user = M.userOfConnection(connection)
    if user == nil or limited(user, action) then
        return
    end
    if action == "found" then
        M.found(user)
    elseif M.foundBlock(user, M.getConfig()) == nil then
        local together = M.anyFarmWithMembers()
        if connection == nil then
            M.onOffer(together)
        else
            connection:sendEvent(ServerRulesMembersEvent.new(together and "offerTogether" or "offer"))
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Spieler-PC

function M.send(action)
    if g_server ~= nil then
        M.handle(nil, action)
    elseif g_client ~= nil then
        g_client:getServerConnection():sendEvent(ServerRulesMembersEvent.new(action))
    end
end

function M.isHofless()
    local m = g_currentMission
    if m == nil or m.getFarmId == nil then
        return false
    end
    local farmId = m:getFarmId()
    return farmId ~= nil and isSpectatorId(farmId)
end

---Knopf "Hof gruenden" auf der Seite "Unser Hof"
function M.canOfferFound()
    local cfg = M.getConfig()
    return cfg ~= nil and cfg.found == true and M.isHofless()
end

local function ask(key)
    YesNoDialog.show(function(yes)
        if yes then
            M.send("found")
        end
    end, nil, ServerRulesRoles.text(key))
end

function M.confirmFound()
    if YesNoDialog ~= nil then
        ask("memConfirm")
    end
end

function M.onOffer(together)
    M.client.offer = true
    M.client.together = together == true
end

---Nach dem Laden: einmal fragen, ob ein eigener Hof gegruendet werden soll. Nie ueber einem anderen Fenster.
function M.updateClient(dt)
    local c = M.client
    if c.done or g_client == nil or g_dedicatedServer ~= nil then
        return
    end
    local cfg = M.getConfig()
    if cfg == nil or g_currentMission == nil or g_currentMission.getFarmId == nil then
        return
    end
    c.waited = c.waited + (dt or 0)
    if c.waited < M.ASK_DELAY_MS then
        return
    end
    if not c.asked then
        if not cfg.found or not M.isHofless() then
            c.done = true
            return
        end
        c.asked = true
        M.send("ask")
    end
    if not c.offer then
        return
    end
    if not M.isHofless() then
        c.done = true
    elseif YesNoDialog ~= nil and g_gui ~= nil and g_gui.getIsGuiVisible ~= nil and not g_gui:getIsGuiVisible()
        and #ServerRulesRoles.dialogQueue == 0 then
        c.done = true
        ask(c.together and "memAskTogether" or "memAsk")
    end
end

---------------------------------------------------------------------------------------------------
-- Speichern mit dem Spielstand

function M.getSavePath()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    if info == nil or info.savegameDirectory == nil then
        return nil
    end
    return info.savegameDirectory .. "/" .. M.FILE
end

function M.load()
    M.seen, M.founded = {}, {}
    M.loaded, M.brokenSource = false, nil
    local path = M.getSavePath()
    if path == nil or not fileExists(path) then
        M.loaded = true    -- neuer oder alter Spielstand ohne die Datei
        return
    end
    local xml = loadXMLFile("ServerRulesMembers", path)
    if xml == nil or xml == 0 then
        log("FEHLER: Mitglieder-Datei nicht lesbar: %s (wird nicht ueberschrieben, keine ersten Rechte)", path)
        M.brokenSource = path
        return
    end
    local function each(name, fn)
        local i = 0
        while true do
            local key = string.format("serverRulesMembers.%s(%d)", name, i)
            if not hasXMLProperty(xml, key) then
                break
            end
            fn(key, getXMLString(xml, key .. "#uid"), getXMLInt(xml, key .. "#farmId"))
            i = i + 1
        end
    end
    each("member", function(key, uid, farmId)
        if uid ~= nil and farmId ~= nil then
            M.seen[farmId] = M.seen[farmId] or {}
            M.seen[farmId][uid] = getXMLString(xml, key .. "#rights") or true
        end
    end)
    each("founded", function(_, uid, farmId)
        if uid ~= nil and farmId ~= nil then
            M.founded[uid] = farmId
        end
    end)
    delete(xml)
    M.loaded = true
end

---Die Kennung "id<n>" gilt nur fuer die laufende Sitzung und wird nicht gespeichert
local function lasting(uid)
    return string.match(uid, "^id%d+$") == nil
end

function M.save()
    if g_server == nil then
        return
    end
    local path = M.getSavePath()
    if path == nil then
        return
    end
    if not M.loaded then
        -- das Spiel schreibt in einen neuen Ordner: eine unlesbare Datei unveraendert mitnehmen
        if M.brokenSource ~= nil and M.brokenSource ~= path and copyFile ~= nil and fileExists(M.brokenSource) then
            copyFile(M.brokenSource, path, true)
        end
        return
    end
    local entries = {}
    for farmId, uids in pairs(M.seen) do
        for uid, memo in pairs(uids) do
            entries[#entries + 1] = {"member", uid, farmId, type(memo) == "string" and memo or nil}
        end
    end
    for uid, farmId in pairs(M.founded) do
        entries[#entries + 1] = {"founded", uid, farmId}
    end
    local xml = nil
    local count = {}
    for _, e in ipairs(entries) do
        if lasting(e[2]) then
            if xml == nil then
                xml = createXMLFile("ServerRulesMembers", path, "serverRulesMembers")
                if xml == nil or xml == 0 then
                    log("FEHLER: Mitglieder-Datei nicht schreibbar: %s", path)
                    return
                end
            end
            count[e[1]] = count[e[1]] or 0
            local key = string.format("serverRulesMembers.%s(%d)", e[1], count[e[1]])
            setXMLString(xml, key .. "#uid", e[2])
            setXMLInt(xml, key .. "#farmId", e[3])
            if e[4] ~= nil then
                setXMLString(xml, key .. "#rights", e[4])
            end
            count[e[1]] = count[e[1]] + 1
        end
    end
    if xml ~= nil then
        saveXMLFile(xml)
        delete(xml)
    end
end

---Eine Zeile nach dem Laden: was an ist und welche Bausteine des Spiels da sind
function M.logDiagnostics()
    local cfg = M.getConfig()
    if cfg == nil then
        return
    end
    log("Mitspieler ohne Admin: Hofleiter %s, Rechte %s, Gruenden %s (bis %d Hoefe)", cfg.manager and "an" or "aus",
        cfg.rights and "an" or "aus", cfg.found and "an" or "aus", cfg.maxFarms or M.DEFAULT_MAX_FARMS)
    local function has(t, k) return tostring(t ~= nil and t[k] ~= nil) end
    log("Mitspieler ohne Admin: createFarm=%s FarmCreateUpdateEvent=%s PlayerSetFarmEvent=%s PlayerPermissionsEvent=%s Hof-Rechte=%d",
        has(g_farmManager, "createFarm"), has(FarmCreateUpdateEvent, "new"), has(PlayerSetFarmEvent, "new"),
        has(PlayerPermissionsEvent, "new"), #M.rights())
    local hooks = {}
    local names = {"PlayerPermissionsEvent.run"}
    for _, name in ipairs(M.KICK_SOURCES) do
        names[#names + 1] = name
    end
    for _, name in ipairs(names) do
        hooks[#hooks + 1] = name .. "=" .. tostring(M.hooked[name] ~= nil)
    end
    log("Mitspieler ohne Admin: Haken %s", table.concat(hooks, " "))
end

---------------------------------------------------------------------------------------------------
-- Ereignis: Spieler -> Server "ask" / "found", Server -> Spieler "offer" / "offerTogether". Sonst nichts.

local CODES = {"ask", "found", "offer", "offerTogether"}

ServerRulesMembersEvent = {}
local ServerRulesMembersEvent_mt = Class(ServerRulesMembersEvent, Event)
InitEventClass(ServerRulesMembersEvent, "ServerRulesMembersEvent")

function ServerRulesMembersEvent.emptyNew()
    return Event.new(ServerRulesMembersEvent_mt)
end

function ServerRulesMembersEvent.new(action)
    local self = ServerRulesMembersEvent.emptyNew()
    self.action = action
    return self
end

function ServerRulesMembersEvent:writeStream(streamId, connection)
    local code = 0
    for i, action in ipairs(CODES) do
        if action == self.action then
            code = i
        end
    end
    streamWriteUInt8(streamId, code)
end

function ServerRulesMembersEvent:readStream(streamId, connection)
    self.action = CODES[streamReadUInt8(streamId)]
    self:run(connection)
end

function ServerRulesMembersEvent:run(connection)
    if connection == nil or self.action == nil then
        return
    end
    local ok, err = pcall(function()
        if connection:getIsServer() then
            if self.action == "offer" or self.action == "offerTogether" then
                M.onOffer(self.action == "offerTogether")
            end
        else
            M.handle(connection, self.action)
        end
    end)
    if not ok then
        logOnce("event", "FEHLER: Anfrage %s: %s", tostring(self.action), tostring(err))
    end
end
