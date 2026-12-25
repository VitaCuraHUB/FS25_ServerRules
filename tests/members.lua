-- Mitspieler ohne Admin (0.20.0): Hofleiter, erste Rechte, eigener Hof, Fenster, Speichern.
-- Das Hofsystem des Spiels ist nachgestellt wie gemessen (25.12.2026) und wie im Quelltext von PlayerSetFarmEvent.
local function check(name, cond)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        NETFAIL[#NETFAIL + 1] = "Mitglieder: " .. name
    end
end
local M = ServerRulesMembers

local globals = {"g_farmManager", "g_currentMission", "g_server", "g_client", "g_dedicatedServer", "g_time", "g_gui", "Farm", "FarmManager",
    "PlayerSetFarmEvent", "FarmCreateUpdateEvent", "PlayerPermissionsEvent", "RemovePlayerFromFarmEvent", "KickBanEvent", "YesNoDialog", "g_messageCenter", "MessageType"}
local saved = {}
for _, n in ipairs(globals) do saved[n] = _G[n] end
local oldSettings, oldQueue, oldDirAdmins, oldClientRules = ServerRules.settings, ServerRulesRoles.dialogQueue, ServerRulesSave.admins, ServerRules.client.rules

local RIGHTS = {"buyVehicle", "sellVehicle", "buyPlaceable", "sellPlaceable", "manageRights", "manageContracts", "hireAssistants", "tradeAnimals",
    "cutTrees", "createFields", "landscaping", "transferMoney", "updateFarm", "manageProductions", "farmManagement", "resetVehicle", "sleep"}
Farm = {PERMISSIONS = RIGHTS, COLORS = {1, 2, 3, 4, 5, 6, 7, 8}}
FarmManager = {SPECTATOR_FARM_ID = 0, MAX_NUM_FARMS = 8}
g_dedicatedServer, g_client, g_time = {}, nil, 500000
ServerRulesSave.admins = {}
ServerRulesRoles.dialogQueue = {}

local farms, USERS, SENT, players
local function makeFarm(id, name, color)
    local farm = {farmId = id, name = name, color = color, players = {}, userIdToPlayer = {}, isSpectator = id == 0}
    function farm:addUser(userId, uid, master)
        local record
        for _, p in ipairs(self.players) do if p.uniqueUserId == uid then record = p end end
        if record == nil then
            record = {uniqueUserId = uid, permissions = {}, isFarmManager = false}
            table.insert(self.players, record)
        end
        if master then
            record.isFarmManager = true
            for _, r in ipairs(RIGHTS) do record.permissions[r] = true end
        end
        self.userIdToPlayer[userId] = record
    end
    -- Spielquelltext (Farm:removeUser) und gemessen (Befehl 705): wer den Hof wechselt, faellt ganz aus farm.players
    function farm:removeUser(userId)
        local record = self.userIdToPlayer[userId]
        self.userIdToPlayer[userId] = nil
        for i, p in ipairs(self.players) do
            if p == record then table.remove(self.players, i) break end
        end
    end
    -- Verbindung getrennt (Farm:onUserQuitGame): der Eintrag bleibt
    function farm:quit(userId) self.userIdToPlayer[userId] = nil end
    function farm:isUserFarmManager(userId) return self.userIdToPlayer[userId] ~= nil and self.userIdToPlayer[userId].isFarmManager == true end
    farms[id] = farm
    return farm
end

local CREATE_DIRECT = true
g_farmManager = {
    getFarms = function() local list = {} for i = 0, 15 do if farms[i] ~= nil then list[#list + 1] = farms[i] end end return list end,
    getFarmById = function(_, id) return farms[id] end,
    getFarmByUserId = function(_, userId)
        for i = 1, 15 do if farms[i] ~= nil and farms[i].userIdToPlayer[userId] ~= nil then return farms[i] end end
        return farms[0]
    end,
    createFarm = function(_, name, color, password, farmId)
        if not CREATE_DIRECT then return nil, "geht nicht" end
        local farm = makeFarm(farmId, name, color)
        farm.password = password
        return farm
    end,
}

local function user(id, nick, master)
    local u = {id = id, uid = "uid" .. nick, nick = nick, master = master == true}
    u.connection = {events = {}, sendEvent = function(self, e) table.insert(self.events, e) end, getIsServer = function() return false end}
    u.getId = function() return u.id end
    u.getUniqueUserId = function() return u.uid end
    u.getNickname = function() return u.nick end
    u.getConnection = function() return u.connection end
    u.getIsMasterUser = function() return u.master end
    u.setFinancesVersionCounter = function() end
    return u
end

local userManager = {
    getUsers = function() return USERS end,
    getUserByConnection = function(_, c) for _, u in ipairs(USERS) do if u.connection == c then return u end end return nil end,
    getUserByUserId = function(_, id) for _, u in ipairs(USERS) do if u.id == id then return u end end return nil end,
}

FarmCreateUpdateEvent = {new = function(name, color, password, farmId)
    local e = {kind = "farm", name = name, color = color, password = password, farmId = farmId}
    e.run = function(self, connection)
        -- der Admin-Weg: ohne Admin passiert nichts
        local u = g_currentMission.userManager:getUserByConnection(connection)
        if u == nil or not u:getIsMasterUser() then return end
        local id = 1
        while farms[id] ~= nil do id = id + 1 end
        makeFarm(id, self.name, self.color)
        g_server:broadcastEvent(FarmCreateUpdateEvent.new(self.name, self.color, nil, id))
    end
    return e
end}
PlayerSetFarmEvent = {new = function(player, farmId, password)
    return {run = function(_, connection)
        assert(not connection:getIsServer())
        local farm = farms[farmId]
        local u = g_currentMission.userManager:getUserByUserId(player.userId)
        if farm == nil or not (u:getIsMasterUser() or farm.password == nil or farm.password == password) then return end
        local old = farms[player.farmId]
        old:removeUser(u.id)
        player.farmId = farmId
        farm:addUser(u.id, u.uid, u:getIsMasterUser())
        connection:sendEvent({kind = "answer", farmId = farmId})
        g_server:broadcastEvent({kind = "switched", farmId = farmId, userId = u.id})
    end}
end}
PlayerPermissionsEvent = {new = function(userId, permissions, manager)
    local copy = {}
    for k, v in pairs(permissions) do copy[k] = v end
    return setmetatable({kind = "perm", userId = userId, permissions = copy, manager = manager}, {__index = PlayerPermissionsEvent})
end}
-- wie im Spiel: der Server uebernimmt die Tabelle des Ereignisses, wenn die Person verwalten darf
function PlayerPermissionsEvent:run(connection)
    if connection:getIsServer() or self.refused then return end
    local record = g_farmManager:getFarmByUserId(self.userId).userIdToPlayer[self.userId]
    record.permissions = self.permissions
    if self.manager ~= nil then record.isFarmManager = self.manager end
end
-- Rauswurf, wie er im Spiel laufen kann (Messung 709): das Ereignis kommt mit der Verbindung der ausloesenden Person
local function removalClass()
    local class = {}
    function class:run(connection)
        if connection:getIsServer() or self.refused then return end
        local farm = g_farmManager:getFarmByUserId(self.userId)
        farm:removeUser(self.userId)
        g_currentMission.playerSystem:getPlayerByUserId(self.userId).farmId = 0
    end
    function class.new(userId) return setmetatable({userId = userId}, {__index = class}) end
    return class
end
RemovePlayerFromFarmEvent = removalClass()
KickBanEvent = nil
M.installHooks()
M.installHooks()    -- zweimal schadet nicht

local mission = {userManager = userManager, getServerUserId = function() return 1 end,
    playerSystem = {getPlayerByUserId = function(_, id) return players[id] end},
    missionInfo = {savegameDirectory = TMP .. "/savegame-members"}}
createFolder(TMP .. "/savegame-members")
createFolder(TMP .. "/savegame-members2")

local function world(cfg)
    farms, USERS, SENT, players = {}, {}, {}, {}
    makeFarm(0, "Zuschauer", 0)
    g_currentMission = mission
    mission.missionInfo.savegameDirectory = TMP .. "/savegame-members"
    removeFile(TMP .. "/savegame-members/serverRules-members.xml")
    g_server = {broadcastEvent = function(_, e) table.insert(SENT, e) end}
    ServerRules.settings = {members = cfg or {manager = true, rights = true, found = true, maxFarms = 6}}
    CREATE_DIRECT = true
    M.reset()
    M.load()
end
local function online(u, farmId)
    table.insert(USERS, u)
    players[u.id] = {userId = u.id, farmId = 0}
    if farmId ~= nil and farmId ~= 0 then
        players[u.id].farmId = farmId
        farms[farmId]:addUser(u.id, u.uid, u.master)
    end
    return u
end
local function move(u, farmId)
    local old = players[u.id].farmId
    farms[old]:removeUser(u.id)
    players[u.id].farmId = farmId
    if farmId ~= 0 then farms[farmId]:addUser(u.id, u.uid, u.master) end
end
local function leave(u)
    farms[players[u.id].farmId]:quit(u.id)
    for i, x in ipairs(USERS) do if x == u then table.remove(USERS, i) break end end
end
local function count(kind, list)
    local n = 0
    for _, e in ipairs(list or SENT) do if e.kind == kind then n = n + 1 end end
    return n
end
local function record(farmId, u)
    for _, p in ipairs(farms[farmId].players) do if p.uniqueUserId == u.uid then return p end end
    return nil
end
local function allRights(r)
    for _, right in ipairs(RIGHTS) do if r.permissions[right] ~= true then return false end end
    return true
end
local function noRights(r)
    for _, v in pairs(r.permissions) do if v == true then return false end end
    return true
end
local function step(ms) M.update(ms or M.CHECK_MS) end

-- Einstellungen -------------------------------------------------------------------------------------
do
    local dir = ServerRules.getSettingsDirectory()
    createFolder(TMP .. "/modSettings/")
    createFolder(dir)
    local path = TMP .. "/members-settings.xml"
    writeFile(path, "<serverRules version=\"1\"><members manager=\"true\" found=\"true\" maxFarms=\"4\"/></serverRules>")
    local s = ServerRulesSettings.load(path)
    check("Schalter gelesen", s.members.manager == true and s.members.found == true and s.members.rights == false and s.members.maxFarms == 4)
    writeFile(path, "<serverRules version=\"1\"><members rights=\"true\"/></serverRules>")
    local r = ServerRulesSettings.load(path)
    check("Vorgabe maxFarms 6, Rest aus", r.members.maxFarms == 6 and r.members.manager == false and r.members.found == false and r.members.rights == true)
    writeFile(path, "<serverRules version=\"1\"></serverRules>")
    check("ohne Element nichts", ServerRulesSettings.load(path).members == nil)
    local back = ServerRulesSettings.deserializeRules(ServerRulesSettings.serializeRules(s))
    check("uebertragen", back.members ~= nil and back.members.manager and back.members.found and not back.members.rights and back.members.maxFarms == 4)
    check("ohne Schalter nichts uebertragen", ServerRulesSettings.deserializeRules(ServerRulesSettings.serializeRules({})).members == nil)
    local auto, manual = dir .. ServerRulesSettings.AUTO_FILENAME, dir .. ServerRules.SETTINGS_FILENAME
    local oldAuto, oldManual = fileExists(auto), fileExists(manual)
    if not oldAuto and not oldManual then
        writeFile(auto, "<serverRules version=\"1\"><members manager=\"true\" rights=\"true\" found=\"true\"/></serverRules>")
        writeFile(manual, "<serverRules version=\"1\"></serverRules>")
        check("Auto-Datei gilt", ServerRulesSettings.loadAll(dir).members.found == true)
        writeFile(manual, "<serverRules version=\"1\"><members manager=\"true\"/></serverRules>")
        check("Handdatei gewinnt", ServerRulesSettings.loadAll(dir).members.found == false)
        removeFile(auto)
        removeFile(manual)
    end
end

-- Ereignis: nur ein Byte, kein Hof und kein Name
do
    for _, action in ipairs({"ask", "found", "offer"}) do
        local stream = {}
        ServerRulesMembersEvent.new(action):writeStream(stream, nil)
        check("Ereignis ein Wert " .. action, #stream == 1)
        local got = ServerRulesMembersEvent.emptyNew()
        got.run = function() end
        got:readStream(stream, nil)
        check("Ereignis " .. action, got.action == action)
    end
    local stream = {99}
    local got = ServerRulesMembersEvent.emptyNew()
    check("Unsinn wird nicht ausgefuehrt", pcall(got.readStream, got, stream, {getIsServer = function() return false end}) and got.action == nil)
end

-- R1 Hofleiter --------------------------------------------------------------------------------------
do
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local ben = online(user(11, "Ben"), 1)
    check("vorher kein Leiter, keine Rechte", not record(1, ben).isFarmManager and noRights(record(1, ben)))
    step()
    check("einziges Mitglied wird Hofleiter", record(1, ben).isFarmManager and allRights(record(1, ben)))
    local e = SENT[#SENT]
    local full = e ~= nil and e.kind == "perm" and e.userId == 11 and e.manager == true
    for _, right in ipairs(RIGHTS) do full = full and e.permissions[right] == true end
    check("Ereignis an alle, alle 17 Rechte", full)
    local n = #SENT
    step() step()
    check("nur einmal", #SENT == n)
    check("ohne Rechte-Schalter wird nur der Hofleiter gemerkt", M.seen[1][ben.uid]:sub(1, 1) == "*")

    world({manager = false, rights = false, found = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    check("Schalter aus: kein Leiter", not record(1, ben).isFarmManager and #SENT == 0)

    world()
    ServerRules.settings = {}
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    check("ohne Element passiert nichts", noRights(record(1, ben)) and #SENT == 0)

    -- mehrere ohne Leiter: wer am laengsten dabei ist und verbunden
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local alt = user(10, "Alt")
    farms[1]:addUser(10, alt.uid, false)    -- gespeichert, aber nicht da
    farms[1]:quit(10)
    local erst = online(user(12, "Erst"), 1)
    local dann = online(user(11, "Dann"), 1)
    step()
    check("am laengsten dabei und verbunden", record(1, erst).isFarmManager and not record(1, dann).isFarmManager and not record(1, alt).isFarmManager)

    -- ein Leiter, der gerade nicht da ist, bleibt der Leiter
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    farms[1]:addUser(10, "uidChef", false)
    farms[1].players[1].isFarmManager = true
    farms[1]:quit(10)
    local ben2 = online(user(11, "Ben"), 1)
    step()
    check("abwesender Leiter zaehlt", not record(1, ben2).isFarmManager)

    -- N3.1 (mitspieler-4): ein Leiter, auch ein Admin, hilft kurz auf einem anderen Hof: niemand wird nachgesetzt.
    -- Die fruehere Sonderregel "Admin ist woanders" ist gestrichen (jeder kann selbst gruenden).
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof Alex", 1)
    makeFarm(2, "Hof Neu", 2)
    local chef = online(user(20, "Chef", true), 1)
    local tom = online(user(21, "Tom"), 1)
    step()
    move(chef, 2)
    step() step()
    check("Admin kurz woanders: kein zweiter Hofleiter", not record(1, tom).isFarmManager)
    move(chef, 1)
    step()
    check("Admin zurueck: allein Hofleiter", record(1, chef).isFarmManager and not record(1, tom).isFarmManager)
    -- auch nach Speichern und Laden, und ein gewoehnlicher Leiter ebenso
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    makeFarm(2, "Hof B", 2)
    local lea = online(user(11, "Lea"), 1)
    step()
    tom = online(user(21, "Tom"), 1)
    step()
    move(lea, 2)
    M.save(); M.reset(); M.load()
    step()
    check("Leiter woanders, nach dem Laden: kein neuer", not record(1, tom).isFarmManager and record(2, lea).isFarmManager)
    -- er hat im Spiel das Amt abgegeben, waehrend er da war: dann gilt das auch fuer die Merkliste
    move(lea, 1)
    step()
    local all = {}
    for _, r in ipairs(RIGHTS) do all[r] = true end
    PlayerPermissionsEvent.new(lea.id, all, false):run({getIsServer = function() return false end})
    check("abgegebenes Amt sofort vergessen", M.seen[1][lea.uid]:sub(1, 1) ~= "*")
    step()
    check("abgegebenes Amt wird nachbesetzt", record(1, tom).isFarmManager and not record(1, lea).isFarmManager)

    -- alte Merkdatei mit Admin-Eintraegen laedt weiter
    world({manager = true, maxFarms = 6})
    writeFile(TMP .. "/savegame-members/serverRules-members.xml",
        "<serverRulesMembers><admin uid=\"uidX\" farmId=\"1\"/><founded uid=\"uidY\" farmId=\"1\"/></serverRulesMembers>")
    M.reset(); M.load()
    check("alte Datei mit Admins laedt", M.loaded and M.founded.uidY == 1 and M.admins == nil)

    -- der Admin ging auf seinem eigenen Hof offline: die neue Person wird nicht Leiter
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof Admin", 1)
    chef = online(user(20, "Chef", true), 1)
    step()
    leave(chef)
    nina = online(user(21, "Nina"), 1)
    step()
    check("Admin-Hof bleibt beim Admin", not record(1, nina).isFarmManager)

    -- zwei Admins als Mitglieder, keiner Leiter: auch ein Admin kann es werden
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local a = online(user(30, "Ada", true), 1)
    record(1, a).isFarmManager, record(1, a).permissions = false, {}
    step()
    check("nur ein Admin da: wird Leiter", record(1, a).isFarmManager)

    -- wer keine Rechte (mehr) hat, wird nie von selbst Hofleiter
    world({manager = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local leer = online(user(31, "Leer"), 1)
    M.remember(1, leer.uid, "")
    step()
    check("ohne Rechte kein Amt", not record(1, leer).isFarmManager)

    -- Hof ohne Namen und Zuschauer: nie
    world({manager = true, rights = true, maxFarms = 6})
    makeFarm(3, "", 3)
    local geist = online(user(40, "Geist"), 3)
    local gast = online(user(41, "Gast"), 0)
    farms[0]:addUser(41, gast.uid, false)
    step()
    check("kein Geisterhof", noRights(record(3, geist)) and noRights(farms[0].userIdToPlayer[41]) and #SENT == 0)
end

-- Hofwechsel: erst die Ereignisse des Spiels, dann die Rechte
do
    world()
    local handler
    g_messageCenter = {subscribe = function(_, _, fn) handler = fn end, unsubscribeAll = function() end}
    MessageType = {PLAYER_FARM_CHANGED = 7}
    M.subscribe()
    makeFarm(1, "Hof A", 1)
    local ben = online(user(11, "Ben"), 1)
    handler()
    check("nicht sofort", #SENT == 0)
    M.update(100)
    check("nach 100 ms noch nicht", #SENT == 0)
    M.update(M.AFTER_CHANGE_MS)
    check("kurz danach", record(1, ben).isFarmManager)
    M.unsubscribe()
end

-- R2 erste Rechte -----------------------------------------------------------------------------------
do
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local chef = online(user(20, "Chef", true), 1)
    local ben = online(user(11, "Ben"), 1)
    step()
    local r = record(1, ben)
    check("erster Beitritt: alle Rechte, nicht Leiter", allRights(r) and r.isFarmManager == false)
    check("Ereignis ohne Leiter", SENT[#SENT].kind == "perm" and SENT[#SENT].userId == 11 and SENT[#SENT].manager == false)
    check("Admin gemerkt ohne Ereignis", M.seen[1][chef.uid] ~= nil and count("perm") == 1)
    -- der Hofleiter nimmt Rechte weg
    r.permissions = {}
    step()
    move(ben, 0)
    move(ben, 1)
    step()
    check("weggenommen bleibt weg", noRights(record(1, ben)))
    -- ueber Speichern und Laden
    M.save()
    M.reset()
    M.load()
    step()
    check("auch nach dem Laden", noRights(record(1, ben)) and M.seen[1][ben.uid] ~= nil)

    -- schon eingestellte Rechte werden nicht ueberschrieben
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    record(1, ben).permissions = {sleep = true}
    step()
    check("vorhandene Einstellung bleibt", record(1, ben).permissions.buyVehicle == nil and #SENT == 0 and M.seen[1][ben.uid] == "sleep")

    -- je Hof einmal
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    makeFarm(2, "Hof B", 2)
    farms[2].password = "geheim"
    ben = online(user(11, "Ben"), 1)
    step()
    move(ben, 2)
    step()
    check("zweiter Hof (mit Passwort) ebenso", allRights(record(2, ben)) and count("perm") == 2)

    -- Hof geloescht: die Nummer faengt neu an
    move(ben, 0)
    farms[2] = nil
    step()
    check("geloeschter Hof vergessen", M.seen[2] == nil)

    -- wer den Hof wechselt und zurueckkommt, hat wieder genau die Rechte von vorher (das Spiel loescht sie beim Wechsel)
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    record(1, ben).permissions.sellVehicle = nil
    step()
    move(ben, 0)
    check("das Spiel nimmt beim Wechsel alles weg", noRights(record(1, ben) or {permissions = {}}))
    step()
    move(ben, 1)
    step()
    r = record(1, ben)
    check("zurueck: Rechte wieder da", r.permissions.buyVehicle == true and r.permissions.sleep == true)
    check("zurueck: weggenommenes bleibt weg", not r.permissions.sellVehicle and not r.isFarmManager)
    -- dasselbe ueber einen Neustart des Servers
    move(ben, 0)
    step()
    M.save(); M.reset(); M.load()
    move(ben, 1)
    step()
    r = record(1, ben)
    check("nach Neustart zurueck: Rechte wieder da", r.permissions.buyVehicle == true and not r.permissions.sellVehicle)

    -- unlesbare Merkdatei: keine ersten Rechte, Datei wird mitgenommen
    world({rights = true, maxFarms = 6})
    local path = TMP .. "/savegame-members/serverRules-members.xml"
    writeFile(path, "<kaputt")
    M.reset()
    M.load()
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    check("unlesbar: nichts vergeben", noRights(record(1, ben)) and not M.loaded)
    mission.missionInfo.savegameDirectory = TMP .. "/savegame-members2"
    M.save()
    check("unlesbare Datei mitgenommen", fileExists(TMP .. "/savegame-members2/serverRules-members.xml"))
    removeFile(TMP .. "/savegame-members2/serverRules-members.xml")
    removeFile(path)

    -- ohne eindeutige Kennung wird nichts gespeichert
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local anon = user(12, "Anon")
    anon.uid = ""
    online(anon, 1)
    step()
    M.save()
    check("Sitzungskennung nicht gespeichert", not fileExists(path))
end

-- R3 eigener Hof ------------------------------------------------------------------------------------
do
    world()
    makeFarm(1, "Hof Ben", 1)
    local ben = online(user(11, "Ben"), 1)
    local nina = online(user(21, "Nina"), 0)
    step()
    SENT = {}
    g_time = g_time + 100000
    M.handle(nina.connection, "ask")
    check("mit bestehendem Hof: Angebot mit Beitritt zuerst", nina.connection.events[1].action == "offerTogether")
    nina.connection.events = {}
    local members = farms[1].players
    farms[1].players = {}
    g_time = g_time + 100000
    M.handle(nina.connection, "ask")
    farms[1].players = members
    check("Zuschauer darf: Angebot", count("offer", nina.connection.events) == 0 and #nina.connection.events == 1 and nina.connection.events[1].action == "offer")
    M.handle(ben.connection, "ask")
    check("mit Hof kein Angebot", #ben.connection.events == 0)
    nina.connection.events = {}
    M.handle(nina.connection, "ask")
    check("Anfragen begrenzt", #nina.connection.events == 0)
    M.handle({getIsServer = function() return true end}, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    M.handle(nina.connection, "offer")
    check("nur Spieler duerfen anfragen", farms[2] == nil)

    M.handle(nina.connection, "found")
    check("erst nur der Hof, das Spiel verteilt ihn selbst", farms[2] ~= nil and record(2, nina) == nil and #SENT == 0)
    M.handle(nina.connection, "found")
    check("kein zweiter Hof in der Wartezeit", farms[3] == nil)
    M.clock = M.clock + M.JOIN_DELAY_MS
    M.updatePending()
    local farm = farms[2]
    check("Hof angelegt, freie Nummer und Farbe", farm ~= nil and farm.name == "Hof Nina" and farm.color == 2)
    check("Mitglied, Hofleiter, alle Rechte", farm ~= nil and record(2, nina) ~= nil and record(2, nina).isFarmManager and allRights(record(2, nina)))
    local order = {}
    for _, e in ipairs(SENT) do order[#order + 1] = e.kind end
    check("Reihenfolge Wechsel, Rechte: " .. table.concat(order, ","), order[1] == "switched" and order[2] == "perm")
    local function notified(u, key)
        for _, e in ipairs(u.connection.events) do if e.key == key then return true end end
        return false
    end
    check("Gruenderin und andere Bescheid", notified(nina, "memFounded") and notified(ben, "memFoundedOther") and not notified(nina, "memFoundedOther"))

    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("zweites Mal abgelehnt", farms[3] == nil and notified(nina, "memHasFarm"))
    -- Zuschauer, aber der eigene Hof besteht
    move(nina, 0)
    nina.connection.events = {}
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("eigener Hof besteht: kein zweiter", farms[3] == nil and notified(nina, "memHasFarm"))
    -- auch nach dem Laden
    M.save()
    M.reset()
    M.load()
    check("Gruendung gespeichert", M.founded[nina.uid] == 2)
    -- Hof geloescht: wieder moeglich
    farms[2] = nil
    step()
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("nach dem Loeschen wieder moeglich", farms[2] ~= nil and record(2, nina).isFarmManager)

    -- Hofleiter eines Hofs (ohne Gruendung) bekommt keinen zweiten
    world()
    makeFarm(1, "Hof Ben", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    move(ben, 0)
    g_time = g_time + 100000
    M.handle(ben.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("Leiter eines Hofs: kein zweiter", farms[2] == nil)

    -- Obergrenze
    world({found = true, maxFarms = 2})
    makeFarm(1, "A", 1)
    makeFarm(2, "B", 2)
    nina = online(user(21, "Nina"), 0)
    g_time = g_time + 100000
    M.handle(nina.connection, "ask")
    check("voll: kein Angebot", #nina.connection.events == 0)
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("voll: kein Hof", farms[3] == nil and nina.connection.events[1].key == "memMaxFarms")

    world({manager = true, rights = true, maxFarms = 6})
    nina = online(user(21, "Nina"), 0)
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("Schalter aus: kein Hof", farms[1] == nil and nina.connection.events[1].key == "memFoundOff")

    -- Name doppelt, Umlaute nicht zerschnitten
    world()
    makeFarm(1, "Hof Nina", 1)
    check("Name doppelt bekommt Zahl", M.farmName("Nina") == "Hof Nina 2")
    check("lange Namen ganz am Umlaut", M.farmName(string.rep("\195\164", 40)) == "Hof " .. string.rep("\195\164", M.NAME_CHARS))

    -- Weg 2, wenn das direkte Anlegen scheitert
    world()
    makeFarm(1, "Hof Ben", 1)
    nina = online(user(21, "Nina"), 0)
    CREATE_DIRECT = false
    local get = userManager.getUserByConnection
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("Rueckfall ueber das Admin-Ereignis", farms[2] ~= nil and farms[2].name == "Hof Nina" and record(2, nina) ~= nil and record(2, nina).isFarmManager)
    check("Benutzerverwaltung wieder wie vorher", userManager.getUserByConnection == get)
    check("Nina ist dadurch kein Admin", not nina:getIsMasterUser())

    -- beide Wege scheitern: nichts halbes
    world()
    nina = online(user(21, "Nina"), 0)
    CREATE_DIRECT = false
    local event = FarmCreateUpdateEvent
    FarmCreateUpdateEvent = nil
    g_time = g_time + 100000
    M.handle(nina.connection, "found"); M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    check("kein Weg: Meldung, kein Hof", farms[1] == nil and nina.connection.events[1].key == "memFoundFailed" and M.founded[nina.uid] == nil)
    FarmCreateUpdateEvent = event
end

-- N3.2 (mitspieler-6): der Gruender trennt in der Wartezeit -------------------------------------------
do
    world()
    local nina = online(user(21, "Nina"), 0)
    g_time = g_time + 100000
    M.handle(nina.connection, "found")
    leave(nina)
    M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    local tom = online(user(22, "Tom"), 1)
    step()
    check("Gruender noch nie da: kein anderer Hofleiter", not record(1, tom).isFarmManager and allRights(record(1, tom)))
    M.save(); M.reset(); M.load()
    step()
    check("auch nach dem Laden nicht", not record(1, tom).isFarmManager)
    online(nina, 1)
    step()
    check("Gruender tritt bei: Hofleiter", record(1, nina) ~= nil and record(1, nina).isFarmManager and allRights(record(1, nina)))

    -- auch wenn schon jemand leitet (Admin)
    world()
    nina = online(user(21, "Nina"), 0)
    g_time = g_time + 100000
    M.handle(nina.connection, "found")
    leave(nina)
    M.clock = M.clock + M.JOIN_DELAY_MS; M.updatePending()
    local chef = online(user(20, "Chef", true), 1)
    step()
    online(nina, 1)
    step()
    check("Gruender wird Leiter neben dem Admin", record(1, nina).isFarmManager and record(1, chef).isFarmManager)
    -- nur beim ersten Mal: nimmt man ihm das Amt, bleibt es weg
    record(1, nina).isFarmManager, record(1, nina).permissions = false, {}
    step()
    move(nina, 0); move(nina, 1)
    step()
    check("danach gilt, was eingestellt ist", not record(1, nina).isFarmManager and noRights(record(1, nina)))
end

-- N3.3 (mitspieler-3): Rechte entziehen und gleich gehen; schnelles Raus und Rein ---------------------
do
    local function manage(target, permissions, manager, refused)
        local e = PlayerPermissionsEvent.new(target.id, permissions, manager)
        e.refused = refused
        e:run({getIsServer = function() return false end})
    end
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local ben = online(user(11, "Ben"), 1)
    step()
    manage(ben, {}, false)
    check("sofort gemerkt", M.seen[1][ben.uid] == "")
    move(ben, 0)
    step()
    move(ben, 1)
    step()
    check("entzogen bleibt entzogen", noRights(record(1, ben)))
    manage(ben, {sleep = true}, false, true)
    check("abgelehnte Aenderung wird nicht gemerkt", M.seen[1][ben.uid] == "")

    -- geaendert, bevor die erste Pruefung lief: das gilt, keine ersten Rechte darueber
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    manage(ben, {}, false)
    step()
    check("vor der ersten Pruefung entzogen", noRights(record(1, ben)))

    -- raus und rein zwischen zwei Pruefungen
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    ben = online(user(11, "Ben"), 1)
    step()
    move(ben, 0)
    move(ben, 1)
    step()
    check("schnell zurueck: Rechte wieder da", allRights(record(1, ben)) and M.seen[1][ben.uid] ~= "")

    -- ueber die Meldung des Spiels (mit Ziel und Spielfigur)
    local handler
    g_messageCenter = {subscribe = function(_, _, fn, target) handler = function(p) fn(target, p) end end, unsubscribeAll = function() end}
    MessageType = {PLAYER_FARM_CHANGED = 7}
    M.subscribe()
    check("vorher als da gemerkt", M.present[1][ben.uid] ~= nil)
    handler(players[ben.id])
    check("Hofwechsel: nicht mehr durchgehend da", M.present[1][ben.uid] == nil and M.due ~= nil)
    M.unsubscribe()
end

-- N3.4 (mitspieler-2b): Rechte-Schalter aus, schon Gemerkte weiter aufzeichnen ------------------------
do
    world({rights = true, maxFarms = 6})
    makeFarm(1, "Hof A", 1)
    local ben = online(user(11, "Ben"), 1)
    step()
    ServerRules.settings = {members = {manager = true, rights = false, found = true, maxFarms = 6}}
    local neu = online(user(12, "Neu"), 1)
    step()
    check("aus: nichts vergeben, Neue nicht gemerkt", noRights(record(1, neu)) and M.memo(1, neu.uid) == nil)
    -- Hofwechsel und zurueck: das Loeschen durch das Spiel ist keine Entscheidung
    move(ben, 0); step(); move(ben, 1); step() step()
    check("aus: Merkstand bleibt trotz Hofwechsel", noRights(record(1, ben)) and M.seen[1][ben.uid] ~= "")
    -- der Hofleiter stellt etwas ein und nimmt es wieder weg (ohne Ereignis, nur an der Pruefung gesehen)
    record(1, ben).permissions = {sleep = true}
    step()
    check("aus: Aenderung aufgezeichnet", M.seen[1][ben.uid] == "sleep")
    record(1, ben).permissions = {}
    step()
    check("aus: alles entzogen aufgezeichnet", M.seen[1][ben.uid] == "")
    ServerRules.settings = {members = {manager = true, rights = true, found = true, maxFarms = 6}}
    M.save(); M.reset(); M.load()
    step()
    check("wieder an: entzogen bleibt entzogen", noRights(record(1, ben)) and allRights(record(1, neu)))
end

-- N3.5 (mitspieler-1): Rauswurf -----------------------------------------------------------------------
do
    local function kick(by, target, class, refused)
        local e = (class or RemovePlayerFromFarmEvent).new(target.id)
        e.refused = refused
        e:run(by.connection)
    end
    local function setup(cfg)
        world(cfg or {manager = true, rights = true, maxFarms = 6})
        makeFarm(1, "Hof A", 1)
        local lea = online(user(10, "Lea"), 1)
        step()
        local ben = online(user(11, "Ben"), 1)
        step()
        return lea, ben
    end
    local lea, ben = setup()
    check("Ausgang: Ben hat alles", allRights(record(1, ben)) and record(1, lea).isFarmManager)
    kick(lea, ben)
    check("rausgeworfen: Merkstand leer", M.seen[1][ben.uid] == "")
    step()
    move(ben, 1)
    step()
    check("wieder beigetreten: keine Rechte", noRights(record(1, ben)) and not record(1, ben).isFarmManager)
    M.save(); M.reset(); M.load()
    move(ben, 0); move(ben, 1)
    step()
    check("auch nach dem Laden keine", noRights(record(1, ben)))

    -- Rauswurf eines Hofleiters: er kommt nicht als Leiter zurueck
    lea, ben = setup()
    record(1, ben).isFarmManager = true
    step()
    kick(lea, ben)
    step()
    move(ben, 1)
    step()
    check("rausgeworfener Leiter bleibt ohne Amt", not record(1, ben).isFarmManager and noRights(record(1, ben)))

    -- selbst gehen ist kein Rauswurf (ueber das Ereignis und ueber den normalen Hofwechsel)
    lea, ben = setup()
    kick(ben, ben)
    step()
    move(ben, 1)
    step()
    check("selbst gegangen: Rechte wieder da", allRights(record(1, ben)))
    PlayerSetFarmEvent.new(players[ben.id], 0, nil):run(ben.connection)
    step()
    PlayerSetFarmEvent.new(players[ben.id], 1, nil):run(ben.connection)
    step()
    check("freiwilliger Wechsel: Rechte wieder da", allRights(record(1, ben)))

    -- abgelehnter Rauswurf aendert nichts
    lea, ben = setup()
    kick(lea, ben, nil, true)
    check("abgelehnt: Merkstand bleibt", M.seen[1][ben.uid] ~= "" and record(1, ben) ~= nil)

    -- weitere Namen aus der Liste: nur wenn es die Klasse gibt
    KickBanEvent = removalClass()
    FarmManager.removeUserFromFarm = function(_, userId) farms[1]:removeUser(userId); players[userId].farmId = 0 end
    M.installHooks()
    lea, ben = setup()
    kick(lea, ben, KickBanEvent)
    check("zweites Ereignis der Liste", M.seen[1][ben.uid] == "")
    lea, ben = setup()
    FarmManager.removeUserFromFarm(g_farmManager, ben.id)
    check("Funktion am Server-PC", M.seen[1][ben.uid] == "")
    KickBanEvent, FarmManager.removeUserFromFarm = nil, nil
    check("Liste nennt nur vorhandene", M.hooked["RemovePlayerFromFarmEvent.run"] ~= nil and #M.KICK_SOURCES == 3)
end

-- Spieler-PC: Fenster nach dem Laden ------------------------------------------------------------------
do
    local sent, dialogs, answer, visible, farmId = {}, {}, nil, true, 0
    g_server, g_dedicatedServer = nil, nil
    g_client = {getServerConnection = function() return {sendEvent = function(_, e) table.insert(sent, e) end} end}
    g_currentMission = {getFarmId = function() return farmId end}
    g_gui = {getIsGuiVisible = function() return visible end}
    YesNoDialog = {show = function(fn, _, text) table.insert(dialogs, text) answer = fn end}
    ServerRulesRoles.dialogQueue = {}
    ServerRules.client.rules = {members = {found = true}}
    M.reset()
    M.updateClient(M.ASK_DELAY_MS - 1)
    check("nicht sofort nach dem Laden", #sent == 0)
    M.updateClient(10)
    check("einmal gefragt", #sent == 1 and sent[1].action == "ask")
    M.updateClient(1000)
    check("nicht zweimal", #sent == 1 and #dialogs == 0)
    M.onOffer()
    M.updateClient(100)
    check("nie ueber einem Fenster", #dialogs == 0)
    visible = false
    M.updateClient(100)
    M.updateClient(100)
    check("ein Fenster", #dialogs == 1 and dialogs[1] == ServerRulesRoles.text("memAsk"))
    answer(false)
    check("Nein schickt nichts", #sent == 1)
    answer(true)
    check("Ja schickt das Ereignis", #sent == 2 and sent[2].action == "found")

    -- N3.6: es gibt schon einen Hof mit Mitgliedern: der Beitritt steht zuerst
    M.reset()
    local shown = #dialogs
    M.updateClient(M.ASK_DELAY_MS)
    local e = ServerRulesMembersEvent.new("offerTogether")
    local stream = {}
    e:writeStream(stream, nil)
    local got = ServerRulesMembersEvent.emptyNew()
    got:readStream(stream, {getIsServer = function() return true end})
    M.updateClient(100)
    check("Fenster mit Beitritt zuerst", #dialogs == shown + 1 and dialogs[#dialogs] == ServerRulesRoles.text("memAskTogether"))
    for _, lang in ipairs({"de", "en"}) do
        local t = ServerRulesRoles.TEXTS[lang]
        local join = lang == "de" and "sagt Nein" or "say No"
        check("Beitritt genannt " .. lang, t.memAsk:find(join, 1, true) ~= nil and t.memAskTogether:find(join, 1, true) ~= nil
            and t.memAskTogether:find(join, 1, true) < t.memAskTogether:find("?", 1, true)
            and t.memAsk:find(join, 1, true) > t.memAsk:find("?", 1, true))
    end
    sent = {sent[1], sent[2]}

    M.reset()
    farmId = 1
    M.updateClient(M.ASK_DELAY_MS)
    farmId = 0
    M.updateClient(M.ASK_DELAY_MS)
    check("mit Hof geladen: nie fragen", #sent == 2)
    M.reset()
    ServerRules.client.rules = {members = {manager = true, found = false}}
    M.updateClient(M.ASK_DELAY_MS)
    check("Schalter aus: nie fragen", #sent == 2 and not M.canOfferFound())
    M.reset()
    ServerRules.client.rules = nil
    M.updateClient(M.ASK_DELAY_MS * 2)
    check("ohne Regeln warten", M.client.waited == 0)

    -- Schalter fuer den Knopf auf der Seite "Unser Hof" (die Seite selbst: tests/board_members.lua)
    ServerRules.client.rules = {members = {found = true}}
    check("Hoflose duerfen den Knopf sehen", M.canOfferFound())
    farmId = 1
    check("mit Hof kein Knopf", not M.canOfferFound())
    farmId = 0
    local asked = #dialogs
    M.confirmFound()
    check("Knopf fragt nach", #dialogs == asked + 1 and dialogs[#dialogs] == ServerRulesRoles.text("memConfirm"))

    for _, key in ipairs({"memAsk", "memAskTogether", "memConfirm", "memFounded", "memFoundedOther", "memHasFarm", "memMaxFarms", "memFoundOff", "memFoundFailed", "memJoinByHand"}) do
        check("Text " .. key, ServerRulesRoles.TEXTS.de[key] ~= nil and ServerRulesRoles.TEXTS.en[key] ~= nil)
    end
end

for _, n in ipairs(globals) do _G[n] = saved[n] end
ServerRules.settings, ServerRulesRoles.dialogQueue, ServerRulesSave.admins, ServerRules.client.rules = oldSettings, oldQueue, oldDirAdmins, oldClientRules
M.reset()
