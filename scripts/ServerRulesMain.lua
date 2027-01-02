-- FS25_ServerRules - start, sync and hooks

---------------------------------------------------------------------------------------------------
-- Server side
---------------------------------------------------------------------------------------------------

---Reads the settings file and applies it. Broadcasts to all clients if anything changed.
-- @param boolean isStart true at server start (always logs a summary)
-- @return boolean false if a settings file could not be read
---Once a minute and when a player joins: reload only if one of the files really changed.
function ServerRules.reloadIfChanged()
    local ok, sign = pcall(ServerRulesSettings.signature, ServerRules.getSettingsDirectory())
    sign = ok and sign or nil
    if sign ~= nil and sign == ServerRules.fileSignature then
        return true
    end
    ServerRules.fileSignature = sign
    return ServerRules.reloadSettings(false)
end

function ServerRules.reloadSettings(isStart)
    local path = ServerRules.getSettingsPath()
    if isStart and not fileExists(path) then
        if ServerRulesSettings.createDefault(path) then
            ServerRules.log("Leere Einstellungsdatei angelegt: %s", path)
        end
    end
    local dir = ServerRules.getSettingsDirectory()
    local settings, warnings, broken, files = ServerRulesSettings.loadAll(dir)
    -- a broken or half written file must not drop its rules while the game runs. A file that
    -- never was readable has no rules to lose: changes in the other file still apply.
    local keepOld = false
    if not isStart and ServerRules.settings ~= nil then
        for badPath in pairs(files.bad) do
            keepOld = keepOld or (ServerRules.goodFiles ~= nil and ServerRules.goodFiles[badPath] == true)
        end
    end
    if settings == nil or keepOld then
        local errorText = table.concat(warnings, " | ")
        if isStart or errorText ~= ServerRules.lastLoadError then
            for _, w in ipairs(warnings) do
                ServerRules.log("FEHLER: %s", w)
            end
            ServerRules.log("Es bleiben die bisherigen Werte (%s).", ServerRules.settings ~= nil and "letzte gueltige Datei" or "Spielstandard")
            if keepOld then
                ServerRules.log("Bis die Datei repariert ist, wirken auch Aenderungen an der anderen Einstellungsdatei nicht.")
            end
        end
        ServerRules.lastLoadError = errorText
        return false
    end
    if not broken then
        ServerRules.lastLoadError = nil
    else
        local errorText = table.concat(warnings, " | ")
        if not isStart and errorText ~= ServerRules.lastLoadError then
            for _, w in ipairs(warnings) do
                ServerRules.log("FEHLER: %s", w)
            end
            ServerRules.log("Die nicht lesbare Datei gilt erst, wenn sie repariert ist.")
        end
        ServerRules.lastLoadError = errorText
    end
    ServerRules.goodFiles = files.good

    local overrides, unused, hidden = ServerRulesPrices.computeOverrides(settings)
    settings.hiddenKeys = hidden
    local rulesText = ServerRulesSettings.serializeRules(settings)
    local moves = {}
    for _, m in ipairs(settings.palletMoves ~= nil and settings.palletMoves.moves or {}) do
        table.insert(moves, table.concat({tostring(m.building), tostring(m.nearX), tostring(m.nearZ), tostring(m.x), tostring(m.z), tostring(m.turn)}, ","))
    end
    local trees = settings.trees ~= nil and tostring(settings.trees.factor) .. "," .. tostring(settings.trees.minHours) or ""
    local fingerprint = ServerRulesPrices.getFingerprint(overrides) .. "#" .. rulesText .. "#" .. table.concat(moves, ";") .. "#" .. trees
    ServerRules.settings = settings
    ServerRules.flushDebug()
    if fingerprint == ServerRules.fingerprint and not isStart then
        return not broken
    end

    for _, w in ipairs(warnings) do
        ServerRules.log("Warnung: %s", w)
    end
    ServerRules.overrides = overrides
    ServerRules.rulesText = rulesText
    ServerRules.fingerprint = fingerprint
    ServerRules.revision = ServerRules.revision + 1
    local applied, unknown = ServerRulesPrices.applyOverrides(overrides)
    ServerRules.log("Werte geladen (Stand %d): %d Preisregeln, %d Artikel geaendert, %d Regeln ohne Treffer, %d unbekannt",
        ServerRules.revision, #settings.priceRules, applied, unused, unknown)
    ServerRulesHidden.apply(hidden)
    ServerRulesPlaced.rulesChanged()
    ServerRulesVehicles.rulesChanged()
    local points, productions, storage = ServerRulesProductions.applyAll(settings)
    local unknownFillTypes = ServerRulesProductions.setFillTypeFactors(settings)
    ServerRules.log("Produktionen: %d Regeln, %d Lagerregeln -> %d Gebaeude, %d Rezepte, %d Lagerplaetze geaendert (von %d Produktionsstaetten); Warenpreise: %d Regeln, %d unbekannt",
        #settings.productionRules, #settings.storageRules, points, productions, storage, #ServerRulesProductions.points, #settings.fillTypeRules, unknownFillTypes)

    if settings.writeCheckFile then
        ServerRules.writeCheckFile()
    end
    if not isStart then
        ServerRules.applyNpcs()
        ServerRules.applyPallets()
        ServerRules.applyTrees()
        ServerRules.broadcastSnapshot()
    end
    return not broken
end

---Calls a function of the board script if it exists
function ServerRules.board(name, ...)
    if ServerRulesBoard == nil or ServerRulesBoard[name] == nil then
        return
    end
    local ok, err = pcall(ServerRulesBoard[name], ...)
    if not ok then
        ServerRules.boardWarned = ServerRules.boardWarned or {}
        if not ServerRules.boardWarned[name] then
            ServerRules.boardWarned[name] = true
            ServerRules.log("Warnung: Tafel %s: %s", name, tostring(err))
        end
    end
end

---Move pallet places of buildings (server only)
function ServerRules.applyPallets()
    local ok, err = pcall(ServerRulesPallets.apply)
    if not ok then
        ServerRules.log("Warnung: Palettenplatz: %s", tostring(err))
    end
    ServerRulesPallets.loaded = true
end

---Planted trees grow faster (server only, after loading and after a changed file)
function ServerRules.applyTrees()
    local ok, err = pcall(ServerRulesTrees.apply)
    if not ok then
        ServerRules.log("Warnung: Baumwachstum: %s", tostring(err))
    end
end

---Hide the NPCs of the list (server: after loading and after a changed file; players: when the rules arrive)
function ServerRules.applyNpcs()
    local ok, err = pcall(ServerRulesNpcs.apply)
    if not ok then
        ServerRules.log("Warnung: NPC ausblenden: %s", tostring(err))
    end
end

-- ages (months) at which the animal curves are sampled for the balance report
local ANIMAL_AGES = {0, 3, 6, 12, 18, 24, 36, 60, 120}

local function writeCurve(xml, key, curve)
    if type(curve) ~= "table" or curve.get == nil then
        return
    end
    for j, age in ipairs(ANIMAL_AGES) do
        local ok, v = pcall(curve.get, curve, age)
        if ok and type(v) == "number" then
            setXMLFloat(xml, string.format("%s.value(%d)#age", key, j - 1), age)
            setXMLFloat(xml, string.format("%s.value(%d)#v", key, j - 1), v)
        end
    end
end

local function fillTypeName(index)
    if index == nil or g_fillTypeManager == nil then
        return ""
    end
    return tostring(g_fillTypeManager:getFillTypeNameByIndex(index))
end

---Balance data: per animal sub type the input/output curves per age (read only, for the report)
function ServerRules.writeAnimalData(xml, baseKey)
    local as = g_currentMission ~= nil and g_currentMission.animalSystem or nil
    if as == nil or as.getSubTypeByIndex == nil then
        return 0
    end
    local n = 0
    local index = 1
    while index < 1000 do
        local st = as:getSubTypeByIndex(index)
        if st == nil then
            break
        end
        local key = string.format("%s.subType(%d)", baseKey, n)
        setXMLString(xml, key .. "#name", tostring(st.name))
        local t = st.typeIndex ~= nil and as.getTypeByIndex ~= nil and as:getTypeByIndex(st.typeIndex) or nil
        setXMLString(xml, key .. "#type", t ~= nil and tostring(t.name) or "")
        if st.fillTypeIndex ~= nil then
            setXMLString(xml, key .. "#fillType", fillTypeName(st.fillTypeIndex))
        end
        writeCurve(xml, key .. ".buyPrice", st.buyPrice)
        writeCurve(xml, key .. ".sellPrice", st.sellPrice)
        if type(st.input) == "table" then
            for name, curve in pairs(st.input) do
                writeCurve(xml, string.format("%s.input.%s", key, tostring(name)), curve)
            end
        end
        if type(st.output) == "table" then
            for name, out in pairs(st.output) do
                local okey = string.format("%s.output.%s", key, tostring(name))
                if type(out) == "table" and out.curve ~= nil then
                    setXMLString(xml, okey .. "#fillType", fillTypeName(out.fillType))
                    writeCurve(xml, okey, out.curve)
                else
                    writeCurve(xml, okey, out)
                end
            end
        end
        if n == 0 then
            -- once: field names, so unknown structures can be found in the log
            local names = {}
            for k2, _ in pairs(st) do
                table.insert(names, tostring(k2))
            end
            table.sort(names)
            ServerRules.debug("Tier-Untertyp Felder: %s", table.concat(names, ","))
        end
        n = n + 1
        index = index + 1
    end
    setXMLInt(xml, baseKey .. "#count", n)
    ServerRules.log("Tierdaten geschrieben: %d Untertypen", n)
    return n
end

---Writes the values that are really in effect now (read back from the store items) to
-- modSettings/FS25_ServerRules/serverRules-check.xml, so the admin can verify them without a client.
function ServerRules.writeCheckFile()
    local path = ServerRules.getSettingsDirectory() .. "serverRules-check.xml"
    local xml = createXMLFile("ServerRulesCheck", path, "serverRulesCheck")
    if xml == nil or xml == 0 then
        ServerRules.log("Warnung: Kontrolldatei nicht schreibbar: %s", path)
        return
    end
    setXMLInt(xml, "serverRulesCheck#revision", ServerRules.revision)
    setXMLString(xml, "serverRulesCheck#version", ServerRules.VERSION)
    local i = 0
    for _, storeItem in ipairs(ServerRulesPrices.applied) do
        local o = ServerRulesPrices.originals[storeItem] or {}
        local key = string.format("serverRulesCheck.item(%d)", i)
        setXMLString(xml, key .. "#key", ServerRules.getItemKey(storeItem))
        setXMLString(xml, key .. "#name", tostring(ServerRulesMarks ~= nil and ServerRulesMarks.originalName(storeItem) or storeItem.name))
        setXMLFloat(xml, key .. "#price", storeItem.price or 0)
        setXMLFloat(xml, key .. "#originalPrice", o.price or 0)
        setXMLFloat(xml, key .. "#dailyUpkeep", storeItem.dailyUpkeep or 0)
        setXMLFloat(xml, key .. "#originalDailyUpkeep", o.dailyUpkeep or 0)
        if StoreItemUtil ~= nil and StoreItemUtil.getDefaultPrice ~= nil and storeItem.defaultConfigurationIds ~= nil then
            local ok, p = pcall(StoreItemUtil.getDefaultPrice, storeItem, storeItem.defaultConfigurationIds)
            if ok and p ~= nil then
                setXMLFloat(xml, key .. "#defaultConfigPrice", p)
            end
        end
        i = i + 1
    end
    -- not for sale, storage limits and income per hour (0.18.0)
    local h = 0
    for _, key in ipairs(ServerRules.settings ~= nil and ServerRules.settings.hiddenKeys or {}) do
        setXMLString(xml, string.format("serverRulesCheck.hidden.item(%d)#key", h), key)
        h = h + 1
    end
    setXMLInt(xml, "serverRulesCheck.hidden#count", h)
    local okP, errP = pcall(ServerRulesPlaced.writeCheck, xml, "serverRulesCheck")
    if not okP then
        ServerRules.log("Warnung: Lager und Einnahmen fehlen in der Kontrolldatei: %s", tostring(errP))
    end
    local n = ServerRulesProductions.writeCheck(xml, "serverRulesCheck.productions")
    -- selling prices: effective price (per 1000 l) at the first selling point that buys the good
    local stations = {}
    local em = g_currentMission ~= nil and g_currentMission.economyManager or nil
    if em ~= nil and em.sellingStations ~= nil then
        for _, entry in pairs(em.sellingStations) do
            local st = entry
            if type(entry) == "table" and entry.getEffectiveFillTypePrice == nil and entry.station ~= nil then
                st = entry.station
            end
            if type(st) == "table" and st.getEffectiveFillTypePrice ~= nil then
                table.insert(stations, st)
            end
        end
    end
    local k = 0
    for index, factor in pairs(ServerRulesProductions.fillTypeFactors) do
        local key = string.format("serverRulesCheck.sellPrices.fillType(%d)", k)
        setXMLString(xml, key .. "#name", tostring(g_fillTypeManager:getFillTypeNameByIndex(index)))
        setXMLFloat(xml, key .. "#factor", factor)
        for _, st in ipairs(stations) do
            -- only ask stations that take the good: the game writes a call stack into the log for all others
            local ok, price = false, nil
            if st.acceptedFillTypes == nil or st.acceptedFillTypes[index] then
                ok, price = pcall(st.getEffectiveFillTypePrice, st, index)
            end
            if ok and price ~= nil and price > 0 then
                setXMLFloat(xml, key .. "#pricePer1000", price * 1000)
                setXMLFloat(xml, key .. "#pricePer1000WithoutFactor", price * 1000 / factor)
                break
            end
        end
        k = k + 1
    end
    setXMLInt(xml, "serverRulesCheck.sellPrices#stations", #stations)
    local okA, nA = pcall(ServerRules.writeAnimalData, xml, "serverRulesCheck.animals")
    if not okA then
        ServerRules.log("Warnung: Tierdaten nicht lesbar: %s", tostring(nA))
    end
    saveXMLFile(xml)
    delete(xml)
    ServerRules.log("Kontrolldatei geschrieben: %s (%d Artikel, %d Produktionsgebaeude)", path, i, n)
end

---Server: rules in effect (loads the file early if production points load before the mission is ready).
-- Client: rules received from the server (nil until then).
function ServerRules.getActiveRules()
    if g_server ~= nil then
        if ServerRules.settings == nil and not ServerRules.triedEarlyLoad then
            ServerRules.triedEarlyLoad = true
            local settings = ServerRulesSettings.loadAll(ServerRules.getSettingsDirectory())
            if settings ~= nil then
                ServerRules.settings = settings
                ServerRules.log("Einstellungen frueh geladen (fuer Produktionen beim Laden des Spielstands)")
            end
        end
        return ServerRules.settings
    end
    return ServerRules.client.rules
end

local RULES_CHUNK_SIZE = 8000

local function buildRuleChunks()
    local text = ServerRules.rulesText or ""
    local chunks = {}
    local pos = 1
    repeat
        table.insert(chunks, string.sub(text, pos, pos + RULES_CHUNK_SIZE - 1))
        pos = pos + RULES_CHUNK_SIZE
    until pos > string.len(text)
    return chunks
end

local function buildChunks()
    local list = ServerRules.overrides or {}
    local size = ServerRules.SYNC_CHUNK_SIZE
    local count = math.max(1, math.ceil(#list / size))
    local chunks = {}
    for c = 1, count do
        local entries = {}
        for i = (c - 1) * size + 1, math.min(c * size, #list) do
            table.insert(entries, list[i])
        end
        table.insert(chunks, entries)
    end
    return chunks, count
end

function ServerRules.sendSnapshot(connection)
    local chunks, count = buildChunks()
    for i, entries in ipairs(chunks) do
        connection:sendEvent(ServerRulesSyncEvent.new(ServerRules.revision, i, count, entries))
    end
    local ruleChunks = buildRuleChunks()
    for i, text in ipairs(ruleChunks) do
        connection:sendEvent(ServerRulesRulesEvent.new(ServerRules.revision, i, #ruleChunks, text))
    end
    ServerRulesRoles.sendState(connection)
    ServerRules.board("sendState", connection)
    local okH, errH = pcall(ServerRulesOwners.sendHouses, connection)
    if not okH then
        ServerRules.log("Warnung: Schlafplaetze: %s", tostring(errH))
    end
end

function ServerRules.broadcastSnapshot()
    if g_server == nil then
        return
    end
    local chunks, count = buildChunks()
    for i, entries in ipairs(chunks) do
        g_server:broadcastEvent(ServerRulesSyncEvent.new(ServerRules.revision, i, count, entries), false)
    end
    local ruleChunks = buildRuleChunks()
    for i, text in ipairs(ruleChunks) do
        g_server:broadcastEvent(ServerRulesRulesEvent.new(ServerRules.revision, i, #ruleChunks, text), false)
    end
end

---Client: one chunk of the production/storage/fillType rules arrived
function ServerRules.onRulesChunk(revision, chunkIndex, chunkCount, text)
    if g_server ~= nil then
        return
    end
    local c = ServerRules.client
    if c.rulesPending == nil or c.rulesPending.revision ~= revision then
        if c.rulesPending ~= nil and revision < c.rulesPending.revision then
            return
        end
        c.rulesPending = {revision = revision, count = chunkCount, chunks = {}, received = 0}
    end
    if c.rulesPending.chunks[chunkIndex] == nil then
        c.rulesPending.chunks[chunkIndex] = text
        c.rulesPending.received = c.rulesPending.received + 1
    end
    if c.rulesPending.received >= c.rulesPending.count then
        local parts = {}
        for i = 1, c.rulesPending.count do
            table.insert(parts, c.rulesPending.chunks[i] or "")
        end
        c.rules = ServerRulesSettings.deserializeRules(table.concat(parts))
        c.rulesRevision = revision
        c.rulesPending = nil
        ServerRulesHidden.apply(c.rules.hiddenKeys)
        -- the levels of the buildings came before the rules
        ServerRulesPlaced.rulesChanged(true)
        ServerRulesVehicles.rulesChanged()
        ServerRules.applyNpcs()
        local points, productions, storage = ServerRulesProductions.applyAll(c.rules)
        ServerRules.log("Produktionsregeln vom Server uebernommen (Stand %d): %d Gebaeude, %d Rezepte, %d Lagerplaetze geaendert",
            revision, points, productions, storage)
        local names = {}
        for _, role in ipairs(c.rules.roles or {}) do
            table.insert(names, tostring(role.name))
        end
        ServerRules.log("Rollen vom Server: %d (%s), Sprache %s", #names, table.concat(names, ", "), tostring(g_languageShortName))
    end
end

---------------------------------------------------------------------------------------------------
-- Client side
---------------------------------------------------------------------------------------------------

function ServerRules.onSyncChunk(revision, chunkIndex, chunkCount, entries)
    if g_server ~= nil then
        return -- the server (also a hosting player) already has the values
    end
    local c = ServerRules.client
    if c.pending == nil or c.pending.revision ~= revision then
        if c.pending ~= nil and revision < c.pending.revision then
            return -- outdated chunk
        end
        c.pending = {revision = revision, count = chunkCount, chunks = {}, received = 0}
    end
    if c.pending.chunks[chunkIndex] == nil then
        c.pending.chunks[chunkIndex] = entries
        c.pending.received = c.pending.received + 1
    end
    if c.pending.received >= c.pending.count then
        local list = {}
        for i = 1, c.pending.count do
            for _, e in ipairs(c.pending.chunks[i] or {}) do
                table.insert(list, e)
            end
        end
        local applied, unknown = ServerRulesPrices.applyOverrides(list)
        c.revision = revision
        c.synced = true
        c.pending = nil
        ServerRules.log("Werte vom Server uebernommen (Stand %d): %d Artikel geaendert, %d unbekannt", revision, applied, unknown)
    end
end

function ServerRules.requestSync()
    if g_client ~= nil and g_client.getServerConnection ~= nil then
        local con = g_client:getServerConnection()
        if con ~= nil then
            con:sendEvent(ServerRulesRequestSyncEvent.new())
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Mod event listener
---------------------------------------------------------------------------------------------------

local listener = {}

function listener:loadMap(filename)
    ServerRules.log("Version %s geladen (%s)", ServerRules.VERSION, g_server ~= nil and "Server" or "Client")
    if g_messageCenter ~= nil and MessageType ~= nil and MessageType.CURRENT_MISSION_LOADED ~= nil then
        g_messageCenter:subscribeOneshot(MessageType.CURRENT_MISSION_LOADED, ServerRules.onAllLoaded, ServerRules)
    end
end

---Everything incl. the savegame placeables is loaded (production points load after loadMission00Finished)
function ServerRules.onAllLoaded()
    -- farm markers (I-35): server writes the list to the log, players get the map markers
    -- (players: only after the game really started, see ServerRules.isGameRunning)
    local okF, errF = true, nil
    if g_server ~= nil then
        okF, errF = pcall(ServerRulesFarms.init)
    end
    if not okF then
        ServerRules.log("Warnung: Hof-Markierung: %s", tostring(errF))
    end
    -- buildings with new recipes, also without any price rule (players too)
    if ServerRulesMarks ~= nil then
        ServerRulesHidden.protect("Kennzeichnung", ServerRulesMarks.apply)
    end
    -- the savegame has brought its old price lines (players too)
    ServerRulesHidden.protect("Saisonkurven", ServerRulesSeason.onAllLoaded)
    if g_server == nil then
        return
    end
    -- save when players leave (a paused empty server makes no autosave)
    pcall(ServerRulesSave.subscribe)
    -- hidden map NPCs (also when the settings file is broken: uses the early loaded settings)
    ServerRules.applyNpcs()
    -- moved pallet places
    ServerRules.applyPallets()
    ServerRules.applyTrees()
    -- the fill levels of the savegame are loaded: now the storages may get smaller
    ServerRulesPlaced.rulesChanged(true)
    ServerRulesHidden.protect("Gebrauchtmarkt", ServerRulesHidden.cleanMarket)
    ServerRulesHidden.protect("Auftragsfahrzeuge", ServerRulesHidden.refreshMissions)
    -- roles first: even with a broken settings file the assignment must not get lost
    local n = ServerRulesRoles.load()
    pcall(ServerRulesRoles.subscribe)
    -- farms without admin (I members): remembered first joins, founders, admins
    local okM, errM = pcall(function()
        ServerRulesMembers.load()
        ServerRulesMembers.subscribe()
        ServerRulesMembers.logDiagnostics()
    end)
    if not okM then
        ServerRules.log("Warnung: Mitspieler ohne Admin: %s", tostring(errM))
    end
    if ServerRules.settings == nil then
        ServerRules.log("Rollen: %d Hoefe mit Rolle (Einstellungen fehlen oder sind fehlerhaft)", n)
        return
    end
    local s = ServerRules.settings
    local points, productions, storage = ServerRulesProductions.applyAll(s)
    ServerRules.log("Spielstand geladen: %d Produktionsstaetten, davon %d Gebaeude angepasst (%d Rezepte, %d Lagerplaetze)",
        #ServerRulesProductions.points, points, productions, storage)
    ServerRules.log("Rollen: %d definiert (Modus %s), %d Hoefe mit Rolle", #(s.roles or {}), tostring(s.rolesMode), n)
    ServerRulesRoles.logDiagnostics()
    local okB, errB = pcall(ServerRulesBuild.logDiagnostics)
    if not okB then
        ServerRules.log("Warnung: Diagnose Bauen: %s", tostring(errB))
    end
    local okT, errT = pcall(ServerRulesBuild.runPlacementTest)
    if not okT then
        ServerRules.log("Warnung: Test-Platzierung: %s", tostring(errT))
    end
    -- run the production check once now (an empty dedicated server is paused and does not update)
    ServerRulesProductions.checkTimer = 10000
    ServerRulesProductions.update(0)
    if s.writeCheckFile then
        ServerRules.writeCheckFile()
    end
end

function listener:deleteMap()
    ServerRules.board("delete")
    ServerRules.lastLoadError = nil
    ServerRulesRoles.brokenSource = nil
    pcall(ServerRulesFarms.delete)
    pcall(ServerRulesSave.unsubscribe)
    pcall(ServerRulesMembers.unsubscribe)
    pcall(ServerRulesRoles.unsubscribe)
    pcall(ServerRulesMembers.reset)
    pcall(ServerRulesUsedMarket.reset)
    pcall(ServerRulesMapIcons.reset)
    pcall(ServerRulesOwners.reset)
    pcall(ServerRulesHandCarry.reset)
    pcall(ServerRulesNpcs.reset)
    if ServerRulesBoardRecipes ~= nil then pcall(ServerRulesBoardRecipes.reset) end
    pcall(ServerRulesPallets.reset)
    pcall(ServerRulesTrees.reset)
    pcall(ServerRulesHidden.reset)
    pcall(ServerRulesPlaced.reset)
    pcall(ServerRulesFences.reset)
    pcall(ServerRulesCourseplay.reset)
    pcall(ServerRulesBuying.reset)
    pcall(ServerRulesSeason.reset)
    ServerRules.gameStarted = false
    ServerRulesRoles.assignment = {}
    ServerRulesRoles.loaded = false
    ServerRulesPrices.resetAll()
    ServerRulesProductions.applyAll(nil)
    ServerRulesProductions.points = {}
    ServerRulesProductions.originals = {}
    ServerRulesProductions.fillTypeFactors = {}
    ServerRules.triedEarlyLoad = false
    ServerRules.rulesText = nil
    ServerRules.client.rules = nil
    ServerRules.client.rulesRevision = -1
    ServerRules.client.rulesPending = nil
    ServerRules.isInitialized = false
    ServerRules.settings = nil
    ServerRules.overrides = {}
    ServerRules.fingerprint = ""
    ServerRules.client.synced = false
    ServerRules.client.pending = nil
    ServerRules.client.revision = -1
end

function listener:update(dt)
    if not ServerRules.isInitialized then
        return
    end
    if g_client ~= nil then
        ServerRulesRoles.updateClient()
    end
    -- on a player's game nothing touches vehicles or the map while the loading screen is open
    if ServerRules.isGameRunning() then
        ServerRulesVehicles.update(dt)
        ServerRules.board("update", dt)
        if g_client ~= nil and ServerRulesBoardRecipes ~= nil then
            local okB, errB = pcall(ServerRulesBoardRecipes.update, dt)
            if not okB and not ServerRulesBoardRecipes.updateWarned then
                ServerRulesBoardRecipes.updateWarned = true
                ServerRules.log("Warnung: Rezepte lesen: %s", tostring(errB))
            end
        end
        -- the player's game: offer to found a farm (never while loading or over another window).
        -- gameStarted and not isGameRunning: a hosting player counts as "running" while still loading
        if g_client ~= nil and ServerRules.gameStarted then
            local okC, errC = pcall(ServerRulesMembers.updateClient, dt)
            if not okC and not ServerRulesMembers.clientWarned then
                ServerRulesMembers.clientWarned = true
                ServerRules.log("Warnung: Hof gruenden: %s", tostring(errC))
            end
        end
    end
    local okF, errF = true, nil
    if ServerRules.isGameRunning() then
        okF, errF = pcall(ServerRulesFarms.update, dt)
        local okG, errG = pcall(ServerRulesHands.update, dt)
        if not okG and not ServerRulesHands.warned then
            ServerRulesHands.warned = true
            ServerRules.log("Warnung: Haende wecken: %s", tostring(errG))
        end
        local okH, errH = pcall(ServerRulesHandCarry.update, dt)
        if not okH and not ServerRulesHandCarry.updateWarned then
            ServerRulesHandCarry.updateWarned = true
            ServerRules.log("Warnung: Tragen von Hand: %s", tostring(errH))
        end
        if g_server ~= nil then
            local okL, errL = pcall(ServerRulesLevel.update, dt)
            if not okL and not ServerRulesLevel.updateWarned then
                ServerRulesLevel.updateWarned = true
                ServerRules.log("Warnung: Gelaende angleichen: %s", tostring(errL))
            end
        end
        local okP, errP = pcall(ServerRulesPlaced.update, dt)
        if not okP and not ServerRulesPlaced.updateWarned then
            ServerRulesPlaced.updateWarned = true
            ServerRules.log("Warnung: Lager und Einnahmen: %s", tostring(errP))
        end
        ServerRulesCourseplay.update(dt)
        local okY, errY = pcall(ServerRulesBuying.update, dt)
        if not okY and not ServerRulesBuying.updateWarned then
            ServerRulesBuying.updateWarned = true
            ServerRules.log("Warnung: Einkaufspreise: %s", tostring(errY))
        end
        local okI, errI = pcall(ServerRulesMapIcons.update, dt)
        if not okI and not ServerRulesMapIcons.updateWarned then
            ServerRulesMapIcons.updateWarned = true
            ServerRules.log("Warnung: Kartensymbole: %s", tostring(errI))
        end
        pcall(ServerRulesOwners.update, dt)
    end
    if not okF and not ServerRulesFarms.warned then
        ServerRulesFarms.warned = true
        ServerRules.log("Warnung: Hof-Markierung: %s", tostring(errF))
    end
    if g_server ~= nil then
        ServerRulesRoles.update(dt)
        ServerRulesProductions.update(dt)
        ServerRulesBuild.update(dt)
        ServerRulesFences.update()
        pcall(ServerRulesSave.update, dt)
        local okM, errM = pcall(ServerRulesMembers.update, dt)
        if not okM and not ServerRulesMembers.warned then
            ServerRulesMembers.warned = true
            ServerRules.log("Warnung: Mitspieler ohne Admin: %s", tostring(errM))
        end
        local okU, errU = pcall(ServerRulesUsedMarket.update, dt)
        if not okU and not ServerRulesUsedMarket.warned then
            ServerRulesUsedMarket.warned = true
            ServerRules.log("Warnung: Gebrauchtmarkt: %s", tostring(errU))
        end
        local interval = ServerRules.settings ~= nil and ServerRules.settings.reloadInterval or 60
        if interval > 0 then
            ServerRules.reloadTimer = ServerRules.reloadTimer + dt
            if ServerRules.reloadTimer >= interval * 1000 then
                ServerRules.reloadTimer = 0
                ServerRules.reloadIfChanged()
            end
        end
    elseif g_client ~= nil and (not ServerRules.client.synced or ServerRules.client.rulesRevision ~= ServerRules.client.revision) then
        local now = g_time or 0
        if now - ServerRules.client.lastRequestTime > ServerRules.CLIENT_RESYNC_INTERVAL then
            ServerRules.client.lastRequestTime = now
            ServerRules.requestSync()
        end
    end
end

addModEventListener(listener)

---true on the server; on a player's game only after the loading screen closed (onStartMission)
function ServerRules.isGameRunning()
    if g_server ~= nil then
        return true
    end
    return ServerRules.gameStarted == true
end

if FSBaseMission ~= nil and FSBaseMission.onStartMission ~= nil then
    FSBaseMission.onStartMission = Utils.appendedFunction(FSBaseMission.onStartMission, function(mission, ...)
        ServerRules.gameStarted = true
        ServerRulesHidden.protect("Saisonkurven", ServerRulesSeason.onAllLoaded)
        ServerRulesFences.onStartMission()
    end)
else
    ServerRules.log("Warnung: FSBaseMission.onStartMission fehlt - Fahrzeugregeln und Hof-Marker beim Spieler aus")
end

---------------------------------------------------------------------------------------------------
-- Hooks
---------------------------------------------------------------------------------------------------

local function onMissionLoaded()
    if ServerRules.isInitialized then
        return
    end
    ServerRules.isInitialized = true
    ServerRulesHidden.protect("Saisonkurven", ServerRulesSeason.onMissionLoaded)
    if g_server ~= nil then
        ServerRules.reloadSettings(true)
        local ok, sign = pcall(ServerRulesSettings.signature, ServerRules.getSettingsDirectory())
        ServerRules.fileSignature = ok and sign or nil
    else
        -- the server sends the values when we finished loading; ask once more after a short while
        ServerRules.client.lastRequestTime = g_time or 0
    end
    ServerRules.board("onMissionLoaded")
end

if Mission00 ~= nil and Mission00.loadMission00Finished ~= nil then
    Mission00.loadMission00Finished = Utils.appendedFunction(Mission00.loadMission00Finished, function(mission, ...)
        onMissionLoaded()
    end)
else
    ServerRules.log("FEHLER: Mission00.loadMission00Finished fehlt - Mod inaktiv")
end

if FSBaseMission ~= nil and FSBaseMission.onConnectionFinishedLoading ~= nil then
    FSBaseMission.onConnectionFinishedLoading = Utils.appendedFunction(FSBaseMission.onConnectionFinishedLoading, function(mission, connection, ...)
        if g_server ~= nil and connection ~= nil and ServerRules.isInitialized then
            -- a dedicated server pauses while empty (no update), so check the file now
            ServerRules.reloadIfChanged()
            ServerRules.sendSnapshot(connection)
        end
    end)
else
    ServerRules.log("Warnung: FSBaseMission.onConnectionFinishedLoading fehlt - Clients fragen die Werte selbst an")
end

-- roles: purchase/contract/selling checks, saving the assignment with the savegame
ServerRulesRoles.installHooks()
-- building outside the own land (I-34)
ServerRulesBuild.installHooks()
-- hidden map NPCs: before the map places them
ServerRulesNpcs.installHooks()
ServerRulesPallets.installHooks()
-- items that are not for sale; limits of placed buildings
ServerRulesHidden.installHooks()
ServerRulesPlaced.installHooks()
-- a new pasture fence replaces the old one; search and names in the build menu (after the tab of ServerRulesMarks)
ServerRulesFences.installHooks()
ServerRulesHidden.protect("Suche im Baumenue", ServerRulesFind.installHooks)
-- members without admin: changed rights and removal from a farm
ServerRulesMembers.installHooks()

if FSCareerMissionInfo ~= nil and FSCareerMissionInfo.saveToXMLFile ~= nil then
    FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(FSCareerMissionInfo.saveToXMLFile, function(missionInfo, ...)
        if g_server ~= nil and ServerRules.isInitialized then
            local ok, err = pcall(ServerRulesRoles.save)
            if not ok then
                ServerRules.log("FEHLER beim Speichern der Rollen: %s", tostring(err))
            end
            local okM, errM = pcall(ServerRulesMembers.save)
            if not okM then
                ServerRules.log("FEHLER beim Speichern der Mitglieder: %s", tostring(errM))
            end
            ServerRules.board("onSave")
        end
    end)
else
    ServerRules.log("Warnung: FSCareerMissionInfo.saveToXMLFile fehlt - Rollen werden nur bei Aenderung gespeichert")
end
