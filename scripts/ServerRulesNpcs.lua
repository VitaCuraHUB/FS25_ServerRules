-- FS25_ServerRules - hide single NPCs of the map (Alex, 07.12.2026)
--
-- The map NPCs (GRANDPA "Walter", FARMER, ...) stand at a spot of the map (savegame npc.xml:
-- <npc name="GRANDPA" spotUniqueId="GRANDPA_FARMHOUSE"/>). NPC.setSpot places an NPC at its spot
-- (x/y/z of the NPC, map hotspot). ServerRules appends to NPC.setSpot: a hidden NPC is moved 10 m
-- below the ground (no figure, too far away for the "talk to" prompt) and its map icon is hidden.
-- The NPC itself stays (land, contracts, savegame unchanged); nothing of the base game is changed.
-- Removing a name from the list shows the NPC again after the next restart.
--
-- Switch: <npcs hide="GRANDPA"/> in serverRules.xml or serverRules-auto.xml (names as in
-- maps_npcs.xml, separated by space or comma), synced to the players. Default: none hidden.

ServerRulesNpcs = {}
ServerRulesNpcs.DROP = 10                                   -- m below the spot
ServerRulesNpcs.spots = setmetatable({}, {__mode = "k"})    -- npc -> last spot (setSpot argument)
ServerRulesNpcs.hidden = setmetatable({}, {__mode = "k"})   -- npc -> true once hidden
ServerRulesNpcs.logged = setmetatable({}, {__mode = "k"})   -- npc -> true once written to the log
ServerRulesNpcs.lastList = false        -- false = nothing logged yet (nil = no list)
ServerRulesNpcs.diagDone = false
ServerRulesNpcs.hookOk = false

---Reads <npcs hide="..."/> (called from ServerRulesSettings.load). nil if not set.
function ServerRulesNpcs.readSettings(xml, key)
    local text = getXMLString(xml, key .. "#hide")
    if text == nil then
        return nil
    end
    return ServerRulesNpcs.normalize(text)
end

---"grandpa, farmer" -> "GRANDPA FARMER"
function ServerRulesNpcs.normalize(text)
    local names = {}
    for name in string.gmatch(tostring(text or ""), "[^%s,;]+") do
        table.insert(names, string.upper(name))
    end
    return table.concat(names, " ")
end

local function toSet(text)
    local set = {}
    for name in string.gmatch(tostring(text or ""), "[^%s,;]+") do
        set[string.upper(name)] = true
    end
    return set
end

---List in effect: server = own settings (loaded early if needed), player = synced rules
function ServerRulesNpcs.getList()
    local rules = ServerRules.getActiveRules ~= nil and ServerRules.getActiveRules() or nil
    if rules == nil then
        return nil
    end
    return rules.hiddenNpcs
end

local function npcName(npc)
    return string.upper(tostring(npc ~= nil and npc.name or ""))
end

---Hides the map icon; returns true if there was one
local function hideHotspot(npc)
    local hs = npc.mapHotspot
    if hs == nil then
        return false
    end
    hs.isVisible = false
    if type(hs.setVisible) == "function" then
        pcall(hs.setVisible, hs, false)
    end
    return true
end

---After NPC.setSpot: move the NPC below the ground and hide its icon (only NPCs in the list)
function ServerRulesNpcs.afterSetSpot(npc, spot)
    if npc == nil then
        return
    end
    if spot ~= nil then
        ServerRulesNpcs.spots[npc] = spot
    end
    local set = toSet(ServerRulesNpcs.getList())
    if not set[npcName(npc)] then
        return
    end
    if type(npc.y) == "number" then
        npc.y = npc.y - ServerRulesNpcs.DROP
    end
    hideHotspot(npc)
    ServerRulesNpcs.hidden[npc] = true
end

function ServerRulesNpcs.installHooks()
    if NPC ~= nil and type(NPC.setSpot) == "function" then
        NPC.setSpot = Utils.appendedFunction(NPC.setSpot, function(npc, spot, ...)
            local ok, err = pcall(ServerRulesNpcs.afterSetSpot, npc, spot)
            if not ok and not ServerRulesNpcs.warned then
                ServerRulesNpcs.warned = true
                ServerRules.log("Warnung: NPC ausblenden: %s", tostring(err))
            end
        end)
        ServerRulesNpcs.hookOk = true
    else
        ServerRules.log("Warnung: NPC.setSpot fehlt - NPCs ausblenden nicht moeglich")
    end
end

---All NPCs of the npc manager (list of npc objects)
local function allNpcs()
    local list = {}
    local mgr = g_npcManager
    if mgr == nil then
        return list
    end
    for _, field in ipairs({"npcs", "indexToNpc", "nameToNpc"}) do
        if type(mgr[field]) == "table" then
            for _, npc in pairs(mgr[field]) do
                if type(npc) == "table" and npc.name ~= nil then
                    local dup = false
                    for _, n in ipairs(list) do
                        if n == npc then
                            dup = true
                            break
                        end
                    end
                    if not dup then
                        table.insert(list, npc)
                    end
                end
            end
            if #list > 0 then
                return list
            end
        end
    end
    return list
end

local function findNpc(name)
    local mgr = g_npcManager
    if mgr ~= nil and type(mgr.getNPCByName) == "function" then
        local ok, npc = pcall(mgr.getNPCByName, mgr, name)
        if ok and npc ~= nil then
            return npc
        end
    end
    for _, npc in ipairs(allNpcs()) do
        if npcName(npc) == name then
            return npc
        end
    end
    return nil
end

---One log line about the NPC interface (field names of one NPC), once per game
local function logDiagnostics(sample)
    if ServerRulesNpcs.diagDone then
        return
    end
    ServerRulesNpcs.diagDone = true
    local names = {}
    for _, npc in ipairs(allNpcs()) do
        local spot = ServerRulesNpcs.spots[npc]
        table.insert(names, string.format("%s(%s)", npcName(npc), spot ~= nil and "Platz" or "-"))
    end
    local fields = {}
    if sample ~= nil then
        for k, v in pairs(sample) do
            local t = type(v)
            if t == "number" then
                table.insert(fields, string.format("%s=%.2f", tostring(k), v))
            elseif t ~= "function" then
                table.insert(fields, string.format("%s:%s", tostring(k), t))
            end
        end
        table.sort(fields)
    end
    ServerRules.debug("Diagnose NPC: Hook NPC.setSpot %s, g_npcManager %s, %d NPCs: %s | Felder %s: %s",
        ServerRulesNpcs.hookOk and "ok" or "FEHLT", g_npcManager ~= nil and "ok" or "fehlt", #names, table.concat(names, " "),
        sample ~= nil and npcName(sample) or "-", table.concat(fields, " "))
end

---Applies the list to NPCs that are already placed (server after loading, players when the rules arrive,
-- server after a changed settings file). Hiding again needs no undo; showing again needs a restart.
function ServerRulesNpcs.apply()
    local list = ServerRulesNpcs.getList()
    local set = toSet(list)
    local first = nil
    for name in pairs(set) do
        local npc = findNpc(name)
        first = first or npc
        if npc == nil then
            if ServerRulesNpcs.lastList ~= list then
                ServerRules.log("NPC ausblenden: %s nicht gefunden (Namen wie in maps_npcs.xml, z. B. GRANDPA)", name)
            end
        elseif not ServerRulesNpcs.logged[npc] then
            local how = "beim Laden"
            local spot = ServerRulesNpcs.spots[npc]
            if ServerRulesNpcs.hidden[npc] then
                -- already hidden while the map loaded (server: settings loaded early)
                hideHotspot(npc)
            elseif spot ~= nil then
                local oldHotspot = npc.mapHotspot
                NPC.setSpot(npc, spot)          -- our hook moves it down and hides the icon
                if oldHotspot ~= nil and oldHotspot ~= npc.mapHotspot then
                    -- setSpot made a new icon: the old one must not stay on the map
                    oldHotspot.isVisible = false
                    if g_currentMission ~= nil and type(g_currentMission.removeMapHotspot) == "function" then
                        pcall(g_currentMission.removeMapHotspot, g_currentMission, oldHotspot)
                    end
                end
                how = "neu platziert"
            else
                ServerRulesNpcs.afterSetSpot(npc, nil)
                how = "ohne Platz"
            end
            local y = type(npc.y) == "number" and string.format("%.1f", npc.y) or "?"
            ServerRules.log("NPC ausgeblendet: %s (%s), Figur %d m unter dem Boden (Hoehe %s), Kartensymbol %s",
                name, how, ServerRulesNpcs.DROP, y, npc.mapHotspot ~= nil and "aus" or "keins")
            ServerRulesNpcs.logged[npc] = true
        end
    end
    if ServerRulesNpcs.lastList ~= list then
        ServerRulesNpcs.lastList = list
        if next(set) == nil then
            ServerRules.log("NPC ausblenden: keiner (Schalter <npcs hide=\"...\"/> nicht gesetzt)")
        end
    end
    logDiagnostics(first)
end

function ServerRulesNpcs.reset()
    ServerRulesNpcs.spots = setmetatable({}, {__mode = "k"})
    ServerRulesNpcs.hidden = setmetatable({}, {__mode = "k"})
    ServerRulesNpcs.logged = setmetatable({}, {__mode = "k"})
    ServerRulesNpcs.lastList = false        -- false = nothing logged yet (nil = no list)
    ServerRulesNpcs.diagDone = false
end
