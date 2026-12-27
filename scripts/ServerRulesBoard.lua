-- FS25_ServerRules - "Unser Hof": shared task list, factory/stable overview, warnings.
-- The state lives on the server; every player gets short records of the own farm only.
-- Interface for ServerRulesMain: onMissionLoaded, update, onSave, sendState, delete, readSettings.

ServerRulesBoard = {
    FILE = "serverRules-board.xml",
    CYCLE_MS = 30000,
    MAX_OWN = 30,          -- own tasks per farm
    MAX_TEXT = 80,         -- characters per own task
    GRACE_MS = 60000,      -- no warnings right after loading
    WARN_MS = 20 * 60000,  -- per building
    WARN_MAX = 2,          -- single messages at once, more are summed up
}
local B = ServerRulesBoard

local function log(fmt, ...)
    if ServerRules ~= nil and ServerRules.log ~= nil then ServerRules.log(fmt, ...) else print(string.format(fmt, ...)) end
end

function B.reset()
    B.custom = {}       -- farmId -> list of { id, text, creator, creatorName }
    B.claims = {}       -- farmId -> taskId -> { uid, name }
    B.nextId = 1
    B.farms = {}        -- farmId -> snapshot of the last cycle
    B.queue = {}
    B.timer = B.CYCLE_MS - 5000
    B.clock = 0
    B.sent = {}         -- connection -> signature of the last state
    B.warned = {}       -- building key -> clock of the last warning
    B.running = {}      -- building key -> was fine at the last look
    B.fieldStates = {}  -- farmId -> field id -> state at the last look
    B.failed = false
    B.loaded = false
    B.blocked = false
    B.source = nil
    B.clientState = nil
    B.onClientState = nil
    B.claimMonth = nil
    if ServerRulesToday ~= nil then ServerRulesToday.reset() end
    if ServerRulesBoardGoal ~= nil then ServerRulesBoardGoal.reset() end
    if ServerRulesBoardCommon ~= nil then ServerRulesBoardCommon.reset() end
    if ServerRulesGuide ~= nil then ServerRulesGuide.reset() end
end
B.reset()

function B.settings()
    local s = ServerRules ~= nil and ServerRules.settings or nil
    return (s ~= nil and s.board) or { enabled = true, warnings = true }
end

function B.readSettings(xml, key)
    -- nil without the element, so that the auto file can still set it
    if not hasXMLProperty(xml, key) then return nil end
    local enabled, warnings, goals = getXMLBool(xml, key .. "#enabled"), getXMLBool(xml, key .. "#warnings"), getXMLBool(xml, key .. "#goals")
    return { enabled = enabled ~= false, warnings = warnings ~= false, goals = goals ~= false }
end

-- any error switches the board off with one log line, the game goes on
function B.guard(where, fn, ...)
    if B.failed then return false end
    local ok, result = pcall(fn, ...)
    if not ok then
        B.failed = true
        log("Unser Hof abgeschaltet (%s): %s", where, tostring(result))
        return false
    end
    return true, result
end

---------------------------------------------------------------------------------------------------
-- users

local function userKey(user)
    local uid = user.getUniqueUserId ~= nil and user:getUniqueUserId() or nil
    if uid == nil or uid == "" then uid = "id" .. tostring(user:getId()) end
    return tostring(uid)
end

---All players: { uid, name, farmId, connection (nil = the local player), admin, manager }
function B.users()
    local list = {}
    local m = g_currentMission
    if m == nil or m.userManager == nil or g_farmManager == nil then return list end
    local serverUserId = m.getServerUserId ~= nil and m:getServerUserId() or nil
    for _, user in pairs(m.userManager:getUsers()) do
        local id = user:getId()
        local isLocal = g_dedicatedServer == nil and g_client ~= nil and m.playerUserId ~= nil and id == m.playerUserId
        local connection = nil
        if not isLocal and user.getConnection ~= nil then connection = user:getConnection() end
        if isLocal or (connection ~= nil and id ~= serverUserId) then
            local farm = g_farmManager:getFarmByUserId(id)
            local manager = false
            if farm ~= nil and farm.isUserFarmManager ~= nil then
                local ok, r = pcall(farm.isUserFarmManager, farm, id)
                manager = ok and r == true
            end
            list[#list + 1] = {
                uid = userKey(user), name = tostring(user.getNickname ~= nil and user:getNickname() or "?"),
                farmId = farm ~= nil and farm.farmId or 0, connection = connection,
                admin = user.getIsMasterUser ~= nil and user:getIsMasterUser() == true, manager = manager,
            }
        end
    end
    return list
end

function B.userOfConnection(connection)
    for _, u in ipairs(B.users()) do
        if u.connection == connection then return u end
    end
    return nil
end

local function isRealFarm(farmId)
    return farmId ~= nil and farmId ~= 0 and (FarmManager == nil or farmId ~= FarmManager.SPECTATOR_FARM_ID)
end
B.isRealFarm = isRealFarm

---------------------------------------------------------------------------------------------------
-- tasks

-- cut after MAX_TEXT characters without splitting an umlaut; control characters become blanks
function B.cleanText(text)
    text = tostring(text or ""):gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local n, i = 0, 1
    while i <= #text do
        local b = string.byte(text, i)
        local len = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
        if n >= B.MAX_TEXT then return text:sub(1, i - 1) end
        n, i = n + 1, i + len
    end
    return text
end

local function findOwn(farmId, id)
    for i, t in ipairs(B.custom[farmId] or {}) do
        if t.id == id then return t, i end
    end
    return nil
end

local function taskExists(farmId, id)
    if findOwn(farmId, id) ~= nil then return true end
    local snap = B.farms[farmId]
    for _, t in ipairs(snap ~= nil and snap.auto or {}) do
        if t.id == id then return true end
    end
    return false
end

-- rows of other mods on "Heute" (keys with "hof:"): taken on without a check, gone with the month
B.MAX_FOREIGN = 50
local function isForeign(id) return type(id) == "string" and id:sub(1, 4) == "hof:" end

function B.dropMonthClaims()
    local month = ServerRulesBoardGoal ~= nil and ServerRulesBoardGoal.month() or nil
    if month == nil then return end
    if B.claimMonth ~= nil and month ~= B.claimMonth then
        for _, claims in pairs(B.claims) do
            for id in pairs(claims) do
                if isForeign(id) then claims[id] = nil end
            end
        end
    end
    B.claimMonth = month
end

function B.mayEdit(user, task)
    return user.admin or user.manager or user.uid == task.creator
end

local function taskName(farmId, id)
    local own = findOwn(farmId, id)
    if own ~= nil then return own.text end
    local snap = B.farms[farmId]
    for _, t in ipairs(snap ~= nil and snap.auto or {}) do
        if t.id == id then return t.name or "" end
    end
    return ""
end

---Server: a player's action. Rights are checked here with the farm of the connection.
function B.runAction(user, action, id, text)
    if user == nil or not isRealFarm(user.farmId) or not B.settings().enabled then return false, "rights" end
    local farmId = user.farmId
    local claims = B.claims[farmId] or {}
    B.claims[farmId] = claims
    local notice = nil
    if action == "add" then
        text = B.cleanText(text)
        local own = B.custom[farmId] or {}
        if text == "" then return false, "empty" end
        if #own >= B.MAX_OWN then return false, "full" end
        own[#own + 1] = { id = "c:" .. B.nextId, text = text, creator = user.uid, creatorName = user.name }
        B.nextId = B.nextId + 1
        B.custom[farmId] = own
    elseif action == "claim" and isForeign(id) then
        B.dropMonthClaims()
        local n = 0
        for other in pairs(claims) do
            if isForeign(other) then n = n + 1 end
        end
        if claims[id] ~= nil or #id > 200 or n >= B.MAX_FOREIGN then return false, "taken" end
        claims[id] = { uid = user.uid, name = user.name }
        text = B.cleanText(text) -- the title as the player reads it
        if text ~= "" then notice = { "sr_board_note_claim", user.name, text } end
    elseif action == "claim" then
        if not taskExists(farmId, id) or claims[id] ~= nil then return false, "taken" end
        claims[id] = { uid = user.uid, name = user.name }
        notice = { "sr_board_note_claim", user.name, taskName(farmId, id) }
    elseif action == "release" then
        local c = claims[id]
        if c == nil or c.uid ~= user.uid then return false, "rights" end
        claims[id] = nil
    elseif action == "done" or action == "delete" then
        local task, i = findOwn(farmId, id)
        if task == nil then return false, "gone" end
        if not B.mayEdit(user, task) then return false, "rights" end
        if action == "done" then notice = { "sr_board_note_done", user.name, task.text } end
        table.remove(B.custom[farmId], i)
        claims[id] = nil
    else
        return false, "unknown"
    end
    if notice ~= nil then B.notifyFarm(farmId, notice, user.uid) end
    return true
end

---------------------------------------------------------------------------------------------------
-- state -> records (lists of strings), personal flags per user

function B.records(farmId, user)
    local rec = {}
    if not B.settings().enabled then return { { "X" } } end
    local snap = B.farms[farmId] or {}
    local claims = B.claims[farmId] or {}
    local function add(...)
        local r = { ... }
        for i = 1, #r do r[i] = tostring(r[i]) end
        rec[#rec + 1] = r
    end
    local function task(id, key, args, creatorName, edit)
        local c = claims[id]
        add("T", id, key, c ~= nil and c.name or "", (c ~= nil and c.uid == user.uid) and "1" or "0",
            edit and "1" or "0", creatorName or "", unpack(args))
    end
    -- place of the line before (for "show on the map")
    local function place(pos)
        if pos ~= nil then add("W", pos.x, pos.z) end
    end
    if ServerRulesBoardGoal.record(farmId) ~= nil then add(ServerRulesBoardGoal.record(farmId)) end
    for _, side in ipairs(ServerRulesBoardGoal.sideRecords(farmId)) do add(unpack(side)) end
    local common = ServerRulesBoardCommon.record(farmId)
    if common ~= nil then add(unpack(common)) end
    add(ServerRulesGuide.record(farmId))
    local foreign = {}
    for id in pairs(claims) do
        if isForeign(id) then foreign[#foreign + 1] = id end
    end
    table.sort(foreign)
    for _, id in ipairs(foreign) do add("A", id, claims[id].name, claims[id].uid == user.uid and "1" or "0") end
    for _, t in ipairs(snap.auto or {}) do
        task(t.id, t.key, t.args, "", false)
        place(t.pos)
    end
    for _, s in ipairs(snap.stables or {}) do
        add("S", s.name, s.count, s.max, s.food, s.water, s.straw, s.missing, s.id)
        for _, info in ipairs(s.infos or {}) do add("C", info.title, info.text, info.percent, info.out and "1" or "0") end
        place(s.pos)
    end
    for _, f in ipairs(snap.fields or {}) do
        local flags = (f.lime and "l" or "") .. (f.plow and "p" or "") .. (f.weed and "w" or "") .. (f.stones and "s" or "") .. (f.forage and "g" or "")
        add("F", f.id, f.name, string.format("%.2f", f.area), f.fruit, f.state, f.percent, f.spray, f.sprayMax, flags, f.job or "")
    end
    for _, g in ipairs(snap.silos or {}) do add("G", g.name, g.ft, g.level) end
    for _, line in ipairs(B.serverRuleLines()) do add("L", unpack(line)) end
    -- last: the long lists of the factories (the event has an upper limit)
    for _, p in ipairs(snap.productions or {}) do
        add("P", p.name, p.state, p.costs, p.id)
        place(p.pos)
        for _, r in ipairs(p.recipes) do
            add("R", r.state, r.outputName)
            for _, f in ipairs(r.inputs) do
                add("I", f.ft, f.level, f.percent, f.hours, f.total, f.low and "1" or "0")
                for _, s in ipairs(f.silos) do add("J", s.name, s.level) end
            end
            for _, f in ipairs(r.outputs) do add("O", f.ft, f.level, f.percent) end
        end
    end
    return rec
end

---What the server changes, as { key, args... }
function B.serverRuleLines()
    local s = ServerRules ~= nil and ServerRules.settings or nil
    local lines = {}
    if s == nil then return lines end
    local function add(cond, key, ...)
        if cond then lines[#lines + 1] = { key, ... } end
    end
    local nPrices = ServerRules.overrides ~= nil and #ServerRules.overrides or 0
    add(nPrices > 0, "sr_board_rule_prices", nPrices)
    add(s.productionRules ~= nil and next(s.productionRules) ~= nil, "sr_board_rule_productions")
    local goods = false
    for _, r in pairs(s.fillTypeRules or {}) do goods = goods or (type(r) == "table" and r.priceFactor ~= nil and r.priceFactor ~= 1) end
    add(goods, "sr_board_rule_goods")
    add(s.roles ~= nil and #s.roles > 0, "sr_board_rule_roles")
    -- one sentence about what counts for members (m = farm manager, r = rights, f = found a farm)
    local mem = s.members
    local flags = mem == nil and "" or (mem.manager and "m" or "") .. (mem.rights and "r" or "") .. (mem.found and "f" or "")
    add(flags ~= "", "sr_board_rule_members_" .. flags)
    add(s.usedMarket ~= nil and s.usedMarket.enabled ~= false, "sr_board_rule_used")
    add(s.handCarry == true or (type(s.handCarry) == "table" and s.handCarry.enabled ~= false), "sr_board_rule_carry",
        type(s.handCarry) == "table" and s.handCarry.maxMass or ServerRulesHandCarry.DEFAULT_MAX_MASS)
    add(s.build ~= nil and s.build.landscapeBuildingAreas == true or s.landscapeBuildingAreas == true, "sr_board_rule_build")
    add(s.farmMarkers == true, "sr_board_rule_markers")
    add(s.vehicleIcons == true, "sr_board_rule_icons")
    add(true, "sr_board_rule_save")
    return lines
end

function B.signature(records)
    local parts = {}
    for i, r in ipairs(records) do parts[i] = table.concat(r, "\1") end
    return table.concat(parts, "\2")
end

function B.sendTo(user, force)
    if user == nil then return end
    local records = B.records(user.farmId, user)
    local key = user.connection or "local"
    local sig = user.farmId .. "\3" .. B.signature(records)
    if not force and B.sent[key] == sig then return end
    B.sent[key] = sig
    if user.connection == nil then
        B.setClientState(user.farmId, records)
    else
        user.connection:sendEvent(ServerRulesBoardStateEvent.new(user.farmId, records))
    end
end

function B.sendFarm(farmId, users)
    for _, u in ipairs(users or B.users()) do
        if u.farmId == farmId then B.sendTo(u) end
    end
end

function B.setClientState(farmId, records)
    B.clientState = { farmId = farmId, records = records }
    if B.onClientState ~= nil then pcall(B.onClientState) end
    if ServerRulesToday ~= nil then pcall(ServerRulesToday.neu, "sr") end
end

-- message = { key, args... }
function B.notifyFarm(farmId, message, exceptUid)
    for _, u in ipairs(B.users()) do
        if u.farmId == farmId and u.uid ~= exceptUid then
            if u.connection == nil then B.showNotice(message)
            else u.connection:sendEvent(ServerRulesBoardNoticeEvent.new(message)) end
        end
    end
end

-- the game shows a notification as one line without a break
B.NOTICE_MAX = 95

function B.textLength(s)
    return #(tostring(s):gsub("[\128-\191]", ""))
end

local function cut(s, n)
    local out, count = {}, 0
    for char in string.gmatch(s, "[%z\1-\127\194-\244][\128-\191]*") do
        if count >= n then break end
        count = count + 1
        out[count] = char
    end
    return table.concat(out) .. "..."
end

---make(args) builds the text; too long: the longest names are shortened
function B.fitNotice(make, args)
    local parts = {}
    for i = 1, #args do parts[i] = args[i] end
    local text = make(parts)
    for _ = 1, 8 do
        local over = B.textLength(text) - B.NOTICE_MAX
        if over <= 0 then break end
        local long, size = nil, 6
        for i, a in ipairs(parts) do
            if type(a) == "string" and B.textLength(a) > size then long, size = i, B.textLength(a) end
        end
        if long == nil then break end
        parts[long] = cut(parts[long], math.max(3, size - over - 3))
        text = make(parts)
    end
    return text
end

function B.showNotice(message)
    if g_currentMission == nil or g_currentMission.addIngameNotification == nil then return end
    local args = {}
    for i = 2, #message do args[#args + 1] = message[i] end
    local key = message[1]
    -- a shorter text of the same message for the screen, if there is one
    if g_i18n ~= nil and g_i18n.hasText ~= nil and g_i18n:hasText(key .. "Short") then key = key .. "Short" end
    local text = key == "sr_goal_newAll" and ServerRulesBoardGoal.newText(message)
        or B.fitNotice(function(a) return ServerRulesBoardData.text(key, unpack(a)) end, args)
    local kind = FSBaseMission ~= nil and FSBaseMission.INGAME_NOTIFICATION_INFO or 1
    -- everything goes to the post; only some of it is shown right away
    if ServerRulesToday ~= nil then
        if not ServerRulesToday.notice(message, text) then return end
        if message[1] == "sr_board_warn_stable" then kind = FSBaseMission ~= nil and FSBaseMission.INGAME_NOTIFICATION_CRITICAL or 1 end
    end
    g_currentMission:addIngameNotification(kind, text)
end

---------------------------------------------------------------------------------------------------
-- warnings

-- buildings = { { key, name, ok, kind = "prod"|"stable" } }; returns the messages to show
function B.warnings(buildings, now)
    local hit = {}
    for _, b in ipairs(buildings) do
        local before = B.running[b.key]
        B.running[b.key] = b.ok
        if before == true and not b.ok and now >= B.GRACE_MS
            and (B.warned[b.key] == nil or now - B.warned[b.key] >= B.WARN_MS) then
            B.warned[b.key] = now
            hit[#hit + 1] = b
        end
    end
    local out = {}
    if #hit > B.WARN_MAX then
        out[1] = { "sr_board_warn_many", tostring(#hit) }
    else
        for _, b in ipairs(hit) do
            out[#out + 1] = { b.kind == "stable" and "sr_board_warn_stable" or "sr_board_warn_prod", b.name }
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------
-- server cycle

function B.refreshFarm(farmId, users)
    local snap = ServerRulesBoardData.collect(farmId)
    B.farms[farmId] = snap
    -- claims of vanished automatic tasks
    for id in pairs(B.claims[farmId] or {}) do
        if not isForeign(id) and not taskExists(farmId, id) then B.claims[farmId][id] = nil end
    end
    local messages = B.warnings(snap.buildings, B.clock)
    B.fieldStates[farmId] = B.fieldStates[farmId] or {}
    local ready = ServerRulesBoardFields.newlyReady(snap.fields or {}, B.fieldStates[farmId])
    if ready ~= nil and B.clock >= B.GRACE_MS then messages[#messages + 1] = { "sr_board_warn_ready", ready } end
    if B.settings().warnings then
        for _, msg in ipairs(messages) do B.notifyFarm(farmId, msg) end
    end
    for _, msg in ipairs(ServerRulesBoardGoal.update(farmId, snap)) do B.notifyFarm(farmId, msg) end
    ServerRulesGuide.update(farmId, snap)
    B.sendFarm(farmId, users)
end

-- claims of players who left the farm or the game; on rows of other mods ("hof:") only who went to another farm
function B.dropAbsentClaims(users)
    local online, there = {}, {}
    for _, u in ipairs(users) do online[u.farmId .. "/" .. u.uid], there[u.uid] = true, true end
    for farmId, claims in pairs(B.claims) do
        for id, c in pairs(claims) do
            if not online[farmId .. "/" .. c.uid] and (not isForeign(id) or there[c.uid]) then claims[id] = nil end
        end
    end
end

local function step(dt)
    B.clock = B.clock + dt
    B.timer = B.timer + dt
    B.dropMonthClaims()
    if #B.queue > 0 then
        local farmId = table.remove(B.queue)
        B.refreshFarm(farmId)
        return
    end
    if B.timer < B.CYCLE_MS then return end
    B.timer = 0
    local users, seen = B.users(), {}
    B.dropAbsentClaims(users)
    local alive = {}
    for _, u in ipairs(users) do
        alive[u.connection or "local"] = true
        if isRealFarm(u.farmId) and not seen[u.farmId] then
            seen[u.farmId] = true
            B.queue[#B.queue + 1] = u.farmId
        end
    end
    for key in pairs(B.sent) do
        if not alive[key] then B.sent[key] = nil end
    end
    -- the farms' own goals follow with each farm; this one belongs to all of them
    for _, note in ipairs(ServerRulesBoardCommon.update(B.queue)) do B.notifyFarm(note[1], note[2]) end
end

function B.update(dt)
    if g_dedicatedServer == nil and ServerRulesToday ~= nil then
        local ok, err = pcall(ServerRulesToday.update, dt or 0)
        if not ok and not B.todayWarned then
            B.todayWarned = true
            log("Unser Hof: Meldungen: %s", tostring(err))
        end
    end
    if g_server == nil or B.failed or not B.settings().enabled then return end
    B.guard("update", step, dt or 0)
end

function B.sendState(connection)
    if g_server == nil then return end
    B.guard("sendState", function()
        local u = B.userOfConnection(connection)
        if u ~= nil then
            if B.farms[u.farmId] == nil and isRealFarm(u.farmId) then B.farms[u.farmId] = ServerRulesBoardData.collect(u.farmId) end
            B.sendTo(u, true)
        end
    end)
end

---Server: action or request ("open") from a connection (nil = local player)
function B.handle(connection, action, id, text)
    B.guard("action", function()
        local user = B.userOfConnection(connection)
        if user == nil then return end
        if action == "open" then
            if isRealFarm(user.farmId) then B.farms[user.farmId] = ServerRulesBoardData.collect(user.farmId) end
            B.sendTo(user, true)
        elseif B.runAction(user, action, id, text) then
            B.sendFarm(user.farmId)
        else
            B.sendTo(user, true)
        end
    end)
end

---Client: send an action to the server
function B.send(action, id, text)
    if g_server ~= nil then
        B.handle(nil, action, id or "", text or "")
    elseif g_client ~= nil then
        g_client:getServerConnection():sendEvent(ServerRulesBoardActionEvent.new(action, id, text))
    end
end

---------------------------------------------------------------------------------------------------
-- save / load (own tasks, and "I take it" on rows of other mods: that lasts until the month changes)

local function savegameDir()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    if info == nil then return nil end
    local dir = info.savegameDirectory
    if dir == nil and info.savegameIndex ~= nil and getUserProfileAppPath ~= nil then
        dir = string.format("%ssavegame%d", getUserProfileAppPath(), info.savegameIndex)
    end
    return dir ~= nil and dir .. "/" or nil
end

-- the game saves into a new folder that replaces the savegame: what is not written there is lost
local function keepOld(dir)
    if B.source ~= nil and B.source ~= dir .. B.FILE and fileExists(B.source) and copyFile ~= nil then
        pcall(copyFile, B.source, dir .. B.FILE, true)
    end
end

function B.save()
    local dir = savegameDir()
    if dir == nil then return false end
    if B.blocked then keepOld(dir) return false end
    local xml = createXMLFile("SRBoardSave", dir .. B.FILE, "serverRulesBoard")
    if xml == nil or xml == 0 then keepOld(dir) return false end
    setXMLInt(xml, "serverRulesBoard#version", 1)
    setXMLInt(xml, "serverRulesBoard#nextId", B.nextId)
    local n = 0
    for farmId, tasks in pairs(B.custom) do
        for _, t in ipairs(tasks) do
            local key = string.format("serverRulesBoard.task(%d)", n)
            setXMLInt(xml, key .. "#farmId", farmId)
            setXMLString(xml, key .. "#id", t.id)
            setXMLString(xml, key .. "#text", t.text)
            setXMLString(xml, key .. "#creator", t.creator)
            setXMLString(xml, key .. "#creatorName", t.creatorName)
            n = n + 1
        end
    end
    if B.claimMonth ~= nil then setXMLInt(xml, "serverRulesBoard#claimMonth", B.claimMonth) end
    local c = 0
    for farmId, claims in pairs(B.claims) do
        for id, claim in pairs(claims) do
            if isForeign(id) then
                local key = string.format("serverRulesBoard.claim(%d)", c)
                setXMLInt(xml, key .. "#farmId", farmId)
                setXMLString(xml, key .. "#id", id)
                setXMLString(xml, key .. "#uid", tostring(claim.uid))
                setXMLString(xml, key .. "#name", tostring(claim.name))
                c = c + 1
            end
        end
    end
    ServerRulesBoardGoal.save(xml, "serverRulesBoard")
    ServerRulesBoardCommon.save(xml, "serverRulesBoard")
    ServerRulesGuide.save(xml, "serverRulesBoard")
    local saved = saveXMLFile(xml)
    delete(xml)
    if saved == false then keepOld(dir) return false end
    return true
end

function B.load()
    local dir = savegameDir()
    B.loaded = true
    if dir == nil or not fileExists(dir .. B.FILE) then return end
    B.source = dir .. B.FILE
    B.blocked = true -- stays set if reading breaks off: the old file is kept
    local xml = loadXMLFile("SRBoardSave", dir .. B.FILE)
    if xml == nil or xml == 0 or getXMLInt(xml, "serverRulesBoard#version") ~= 1 then
        if xml ~= nil and xml ~= 0 then delete(xml) end
        log("Unser Hof: %s unlesbar, bleibt unangetastet", B.FILE)
        return
    end
    B.nextId = getXMLInt(xml, "serverRulesBoard#nextId") or 1
    local n = 0
    while true do
        local key = string.format("serverRulesBoard.task(%d)", n)
        if not hasXMLProperty(xml, key) then break end
        local farmId, id = getXMLInt(xml, key .. "#farmId"), getXMLString(xml, key .. "#id")
        local text = getXMLString(xml, key .. "#text")
        if farmId ~= nil and id ~= nil and text ~= nil then
            B.custom[farmId] = B.custom[farmId] or {}
            table.insert(B.custom[farmId], { id = id, text = text, creator = getXMLString(xml, key .. "#creator") or "",
                creatorName = getXMLString(xml, key .. "#creatorName") or "" })
        end
        n = n + 1
    end
    B.claimMonth = getXMLInt(xml, "serverRulesBoard#claimMonth")
    local c = 0
    while true do
        local key = string.format("serverRulesBoard.claim(%d)", c)
        if not hasXMLProperty(xml, key) then break end
        local farmId, id = getXMLInt(xml, key .. "#farmId"), getXMLString(xml, key .. "#id")
        local uid = getXMLString(xml, key .. "#uid")
        if farmId ~= nil and id ~= nil and isForeign(id) and uid ~= nil then
            B.claims[farmId] = B.claims[farmId] or {}
            B.claims[farmId][id] = { uid = uid, name = getXMLString(xml, key .. "#name") or "" }
        end
        c = c + 1
    end
    ServerRulesBoardGoal.load(xml, "serverRulesBoard")
    ServerRulesBoardCommon.load(xml, "serverRulesBoard")
    ServerRulesGuide.load(xml, "serverRulesBoard")
    delete(xml)
    B.blocked = false
end

function B.onSave()
    if g_server == nil or not B.loaded then return end
    -- not guarded by B.failed: a switched off board must not lose the tasks
    local ok, err = pcall(B.save)
    if not ok then
        log("Unser Hof: Speichern fehlgeschlagen, alte Datei bleibt: %s", tostring(err))
        local okDir, dir = pcall(savegameDir)
        if okDir and dir ~= nil then pcall(keepOld, dir) end
    end
end

function B.onMissionLoaded()
    if g_server ~= nil then
        B.guard("laden", B.load)
        pcall(ServerRulesBoardGoal.install)
        -- the engine of the village board calls this when a farm has finished a note
        if ServerRulesGuide ~= nil then g_currentMission.hofZettelGeschafft = ServerRulesGuide.noteDone end
    end
    if g_client ~= nil and g_dedicatedServer == nil and ServerRulesBoardMenu ~= nil then
        if ServerRulesToday ~= nil then ServerRulesToday.register() end
        local ok, err = pcall(ServerRulesBoardMenu.install)
        if not ok then log("Unser Hof: Menueseite fehlt: %s", tostring(err)) end
        -- tells the other mods that the page "Heute" is there
        if ok and err and ServerRulesToday ~= nil then ServerRulesToday.menu().wirt = 1 end
        g_currentMission.hofOffen = g_currentMission.hofOffen or {}
        g_currentMission.hofOffen.serverRules = ServerRulesBoardMenu.offen
        if ServerRulesHeute ~= nil then
            g_currentMission.hofTun = g_currentMission.hofTun or {}
            g_currentMission.hofTun.serverRules = ServerRulesHeute.list
        end
    end
end

function B.delete()
    pcall(ServerRulesBoardFields.removeMark)
    pcall(ServerRulesBoardGoal.uninstall)
    B.reset()
end
