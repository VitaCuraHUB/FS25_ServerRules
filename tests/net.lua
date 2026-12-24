-- network bit by bit: round trip of every event, alignment, truncated and garbled data, order, 6 players, direction
local real = io and io.write or nil
local function check(name, cond)
    if cond then
        RESULT_OK = RESULT_OK + 1
    else
        RESULT_FAILED = RESULT_FAILED + 1
        NETFAIL[#NETFAIL + 1] = name
    end
end
NETFAIL = NETFAIL or {}

local saved = {}
for _, n in ipairs({ "streamWriteString", "streamReadString", "streamWriteUInt8", "streamReadUInt8", "streamWriteUInt16", "streamReadUInt16",
    "streamWriteInt32", "streamReadInt32", "streamWriteFloat32", "streamReadFloat32", "g_server", "g_client" }) do saved[n] = _G[n] end

local overrun
local function put(s, v, n) for _ = 1, n do s.bits[#s.bits + 1] = v % 2; v = math.floor(v / 2) end end
local function get(s, n)
    local v, m = 0, 1
    if s.pos > (s.limit or #s.bits) then overrun, s.pos = true, s.pos + n return 0 end      -- behind the end: only zeros
    for _ = 1, n do
        local b = s.pos <= (s.limit or math.huge) and s.bits[s.pos] or nil
        if b == nil then overrun = true; b = 0 end
        v, m, s.pos = v + b * m, m * 2, s.pos + 1
    end
    return v
end
local function uint(bits)
    return function(s, v)
        assert(v >= 0 and v < 2 ^ bits and v == math.floor(v), "out of range for " .. bits .. " bits: " .. tostring(v))
        put(s, v, bits)
    end, function(s) return get(s, bits) end
end
streamWriteUInt8, streamReadUInt8 = uint(8)
streamWriteUInt16, streamReadUInt16 = uint(16)
function streamWriteInt32(s, v) assert(v == math.floor(v) and v >= -2147483648 and v <= 2147483647, "Int32 " .. tostring(v)); put(s, v % 4294967296, 32) end
function streamReadInt32(s) local v = get(s, 32); if v >= 2147483648 then v = v - 4294967296 end return v end
function streamWriteFloat32(s, v)
    assert(type(v) == "number", "float " .. tostring(v))
    local sign = 0
    if v < 0 then sign, v = 1, -v end
    if v == 0 then put(s, 0, 32) return end
    local m, e = math.frexp(v)
    local mant = math.floor((m * 2 - 1) * 2 ^ 23 + 0.5)
    e = e - 1
    if mant >= 2 ^ 23 then mant, e = 0, e + 1 end
    put(s, sign * 2 ^ 31 + (e + 127) * 2 ^ 23 + mant, 32)
end
function streamReadFloat32(s)
    local x = get(s, 32)
    if x == 0 then return 0 end
    local sign = x >= 2 ^ 31 and -1 or 1
    x = x % 2 ^ 31
    local e, mant = math.floor(x / 2 ^ 23), x % 2 ^ 23
    return sign * (1 + mant / 2 ^ 23) * 2 ^ (e - 127)
end
function streamWriteString(s, v)
    assert(type(v) == "string", "not a string: " .. type(v))
    put(s, #v, 16)
    for i = 1, #v do put(s, string.byte(v, i), 8) end
end
function streamReadString(s)
    local n, t = get(s, 16), {}
    for i = 1, n do
        if s.pos > (s.limit or #s.bits) then overrun = true break end
        t[i] = string.char(get(s, 8))
    end
    return table.concat(t)
end

local function stream() return { bits = {}, pos = 1 } end
local FROM_SERVER = { getIsServer = function() return true end }
local function player()
    local c = { sent = {} }
    function c:getIsServer() return false end
    function c:sendEvent(e) self.sent[#self.sent + 1] = e end
    return c
end

local classes = { "ServerRulesSyncEvent", "ServerRulesRulesEvent", "ServerRulesRequestSyncEvent", "ServerRulesNotifyEvent",
    "ServerRulesRoleStateEvent", "ServerRulesAdminEvent", "ServerRulesBoardStateEvent", "ServerRulesBoardNoticeEvent",
    "ServerRulesBoardActionEvent" }
local originals, seen = {}, {}
for _, n in ipairs(classes) do
    originals[n] = _G[n].run
    _G[n].run = function(self) seen[#seen + 1] = self end
end

local entry = { key = "data/vehicles/a/tractor.xml", price = 123456, priceFactor = 1.5, upkeep = 0, upkeepFactor = 0.25,
    name = "Traktor \195\164", nameSuffix = "" }
local longText = string.rep("\195\182 rule;", 900)
local examples = {
    { "ServerRulesSyncEvent", ServerRulesSyncEvent.new(2147483647, 2, 3, { entry, entry }), function(e)
        local x = e.entries[2]
        return e.revision == 2147483647 and e.chunkIndex == 2 and e.chunkCount == 3 and #e.entries == 2 and x.price == 123456
            and x.priceFactor == 1.5 and x.upkeepFactor == 0.25 and x.name == "Traktor \195\164" and x.key == entry.key end },
    { "ServerRulesRulesEvent", ServerRulesRulesEvent.new(7, 1, 1, longText), function(e) return e.text == longText and e.revision == 7 end },
    { "ServerRulesRequestSyncEvent", ServerRulesRequestSyncEvent.new(), function() return true end },
    { "ServerRulesNotifyEvent", ServerRulesNotifyEvent.new("buyDenied", { "a", "\195\156" }), function(e) return e.key == "buyDenied" and e.args[2] == "\195\156" end },
    { "ServerRulesRoleStateEvent", ServerRulesRoleStateEvent.new({ { farmId = 1, roleId = "a" }, { farmId = 8, roleId = "" } }), function(e)
        return #e.list == 2 and e.list[2].farmId == 8 and e.list[2].roleId == "" end },
    { "ServerRulesAdminEvent", ServerRulesAdminEvent.new("setRole", 8, "bauer"), function(e) return e.action == "setRole" and e.farmId == 8 and e.roleId == "bauer" end },
    { "ServerRulesBoardStateEvent", ServerRulesBoardStateEvent.new(2, { { "T", "c:1", "k", "Ben", "1", "0", "" }, { "X" }, {} }), function(e)
        return e.farmId == 2 and #e.records == 3 and e.records[1][4] == "Ben" and #e.records[3] == 0 end },
    { "ServerRulesBoardNoticeEvent", ServerRulesBoardNoticeEvent.new({ "sr_board_note_claim", "Ben", "Zaun" }), function(e) return e.message[3] == "Zaun" end },
    { "ServerRulesBoardActionEvent", ServerRulesBoardActionEvent.new("add", "", "Z\195\164une"), function(e) return e.action == "add" and e.text == "Z\195\164une" end },
}
local all = stream()
for _, x in ipairs(examples) do
    local s = stream()
    x[2]:writeStream(s, FROM_SERVER)
    x[2]:writeStream(all, FROM_SERVER)
    seen, overrun = {}, false
    _G[x[1]].emptyNew():readStream(s, FROM_SERVER)
    check("round trip " .. x[1], seen[1] ~= nil and x[3](seen[1]) and s.pos == #s.bits + 1 and not overrun)
    -- truncated at every 5th bit: never a Lua error
    local err = nil
    for n = 0, #s.bits - 1, math.max(1, math.floor(#s.bits / 400)) do
        local cut = { bits = s.bits, pos = 1, limit = n }        -- the same bits, only shorter
        local ok, e = pcall(function() _G[x[1]].emptyNew():readStream(cut, FROM_SERVER) end)
        if not ok then err = err or e end
    end
    check("truncated " .. x[1] .. " " .. tostring(err or ""), err == nil)
end
seen = {}
for _, x in ipairs(examples) do _G[x[1]].emptyNew():readStream(all, FROM_SERVER) end
local aligned = #seen == #examples and all.pos == #all.bits + 1
for i, x in ipairs(examples) do aligned = aligned and seen[i] ~= nil and x[3](seen[i]) end
check("all events in one stream stay aligned", aligned)

-- over-long lists must not shift the next event
local function thenNext(event, class)
    local s = stream()
    event:writeStream(s, FROM_SERVER)
    ServerRulesNotifyEvent.new("next", {}):writeStream(s, FROM_SERVER)
    seen = {}
    class.emptyNew():readStream(s, FROM_SERVER)
    ServerRulesNotifyEvent.emptyNew():readStream(s, FROM_SERVER)
    return seen[2] ~= nil and seen[2].key == "next" and s.pos == #s.bits + 1
end
local args, list, fields, records = {}, {}, {}, {}
for i = 1, 20 do args[i] = "a" end
for i = 1, 300 do list[i] = { farmId = 1, roleId = "" }; fields[i] = "f" end
for i = 1, 4100 do records[i] = { "x" } end
check("too many notify args", thenNext(ServerRulesNotifyEvent.new("k", args), ServerRulesNotifyEvent))
check("too many roles", thenNext(ServerRulesRoleStateEvent.new(list), ServerRulesRoleStateEvent))
check("too many fields in a record", thenNext(ServerRulesBoardStateEvent.new(1, { fields }), ServerRulesBoardStateEvent))
check("too many records", thenNext(ServerRulesBoardStateEvent.new(1, records), ServerRulesBoardStateEvent))
for _, n in ipairs(classes) do _G[n].run = originals[n] end

-- garbage from a player PC: no error; things only the server may send have no effect on the server
local seed = 4711
local function random(n) seed = (seed * 16807) % 2147483647; return seed % n end
local calls = {}
local board = ServerRulesBoard
ServerRulesBoard = {}
local keep = { admin = ServerRulesRoles.runAdminAction, isAdmin = ServerRulesRoles.isAdminConnection, notify = ServerRulesRoles.notify,
    showNote = ServerRulesRoles.showNotification, sync = ServerRules.onSyncChunk, rules = ServerRules.onRulesChunk }
ServerRulesBoard.setClientState = function() calls.state = true end
ServerRulesBoard.showNotice = function() calls.notice = true end
ServerRulesBoard.handle = function(_, action) calls.handle = (calls.handle or 0) + 1 end
ServerRulesRoles.runAdminAction = function() calls.admin = true end
ServerRulesRoles.isAdminConnection = function() return false end
ServerRulesRoles.notify = function() end
ServerRulesRoles.showNotification = function() calls.note = true end
ServerRules.onSyncChunk = function() calls.sync = true end
ServerRules.onRulesChunk = function() calls.rules = true end
g_server = { broadcastEvent = function() end }
local sender = player()
for _, x in ipairs(examples) do
    if x[1] ~= "ServerRulesRequestSyncEvent" then
        local err = nil
        for i = 1, 200 do
            local s = stream()
            for k = 1, random(600) do s.bits[k] = random(2) end
            local ok, e = pcall(function() _G[x[1]].emptyNew():readStream(s, sender) end)
            if not ok then err = err or e end
        end
        check("garbage from a player " .. x[1] .. " " .. tostring(err or ""), err == nil)
    end
end
check("a player cannot push values, rules, roles, board or notices into the server",
    not (calls.state or calls.notice or calls.sync or calls.rules or calls.note))
check("a non-admin never runs an admin action", not calls.admin)
-- the client ignores what only a client may send
calls = {}
g_server = nil
ServerRulesAdminEvent.new("reload", 0, ""):run(FROM_SERVER)
ServerRulesBoardActionEvent.new("add", "", "x"):run(FROM_SERVER)
check("actions arriving at a client are ignored", not calls.admin and not calls.handle)
ServerRulesBoard = board
ServerRulesRoles.runAdminAction, ServerRulesRoles.isAdminConnection = keep.admin, keep.isAdmin
ServerRulesRoles.notify, ServerRulesRoles.showNotification = keep.notify, keep.showNote
ServerRules.onSyncChunk, ServerRules.onRulesChunk = keep.sync, keep.rules

-- order: chunks arriving reversed or twice, an older revision in between
local apply = ServerRulesPrices.applyOverrides
local got = {}
ServerRulesPrices.applyOverrides = function(l) got[#got + 1] = l return #l, 0 end
local oldClient = ServerRules.client
ServerRules.client = {}
local function e(n) return { key = "k" .. n } end
ServerRules.onSyncChunk(5, 3, 3, { e(3) })
ServerRules.onSyncChunk(5, 1, 3, { e(1) })
ServerRules.onSyncChunk(5, 1, 3, { e(1) })
ServerRules.onSyncChunk(4, 2, 3, { e(99) })
check("nothing applied while a chunk is missing", #got == 0)
ServerRules.onSyncChunk(5, 2, 3, { e(2) })
check("reversed and doubled chunks give the right order once", #got == 1 and #got[1] == 3 and got[1][1].key == "k1" and got[1][2].key == "k2"
    and got[1][3].key == "k3")
ServerRulesPrices.applyOverrides = apply
ServerRules.client = oldClient

for n, v in pairs(saved) do _G[n] = v end
g_server, g_client = saved.g_server, saved.g_client
