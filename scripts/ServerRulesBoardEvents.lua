-- FS25_ServerRules - "Unser Hof": network. Records are lists of strings, written and read alike.

local MAX_RECORDS = 4000

local function writeList(streamId, list)
    streamWriteUInt8(streamId, math.min(#list, 255))
    for i = 1, math.min(#list, 255) do streamWriteString(streamId, tostring(list[i])) end
end

local function readList(streamId)
    local list = {}
    for i = 1, streamReadUInt8(streamId) do list[i] = streamReadString(streamId) end
    return list
end

ServerRulesBoardStateEvent = {}
local State_mt = Class(ServerRulesBoardStateEvent, Event)
InitEventClass(ServerRulesBoardStateEvent, "ServerRulesBoardStateEvent")

function ServerRulesBoardStateEvent.emptyNew() return Event.new(State_mt) end

function ServerRulesBoardStateEvent.new(farmId, records)
    local self = ServerRulesBoardStateEvent.emptyNew()
    self.farmId, self.records = farmId, records
    return self
end

function ServerRulesBoardStateEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.farmId)
    local n = math.min(#self.records, MAX_RECORDS)
    streamWriteInt32(streamId, n)
    for i = 1, n do writeList(streamId, self.records[i]) end
end

function ServerRulesBoardStateEvent:readStream(streamId, connection)
    self.farmId = streamReadUInt8(streamId)
    self.records = {}
    local n = streamReadInt32(streamId)
    for i = 1, math.max(0, math.min(n, MAX_RECORDS)) do self.records[i] = readList(streamId) end
    self:run(connection)
end

function ServerRulesBoardStateEvent:run(connection)
    -- only the server sends states
    if connection:getIsServer() then ServerRulesBoard.setClientState(self.farmId, self.records) end
end

ServerRulesBoardNoticeEvent = {}
local Notice_mt = Class(ServerRulesBoardNoticeEvent, Event)
InitEventClass(ServerRulesBoardNoticeEvent, "ServerRulesBoardNoticeEvent")

function ServerRulesBoardNoticeEvent.emptyNew() return Event.new(Notice_mt) end

function ServerRulesBoardNoticeEvent.new(message)
    local self = ServerRulesBoardNoticeEvent.emptyNew()
    self.message = message
    return self
end

function ServerRulesBoardNoticeEvent:writeStream(streamId, connection)
    writeList(streamId, self.message)
end

function ServerRulesBoardNoticeEvent:readStream(streamId, connection)
    self.message = readList(streamId)
    self:run(connection)
end

function ServerRulesBoardNoticeEvent:run(connection)
    if connection:getIsServer() and self.message[1] ~= nil then pcall(ServerRulesBoard.showNotice, self.message) end
end

ServerRulesBoardActionEvent = {}
local Action_mt = Class(ServerRulesBoardActionEvent, Event)
InitEventClass(ServerRulesBoardActionEvent, "ServerRulesBoardActionEvent")

function ServerRulesBoardActionEvent.emptyNew() return Event.new(Action_mt) end

function ServerRulesBoardActionEvent.new(action, id, text)
    local self = ServerRulesBoardActionEvent.emptyNew()
    self.action, self.id, self.text = action or "", id or "", text or ""
    return self
end

function ServerRulesBoardActionEvent:writeStream(streamId, connection)
    streamWriteString(streamId, self.action)
    streamWriteString(streamId, self.id)
    streamWriteString(streamId, self.text)
end

function ServerRulesBoardActionEvent:readStream(streamId, connection)
    self.action = streamReadString(streamId)
    self.id = streamReadString(streamId)
    self.text = streamReadString(streamId)
    self:run(connection)
end

function ServerRulesBoardActionEvent:run(connection)
    -- only from a player; farm and rights come from the connection, never from the message
    if not connection:getIsServer() then ServerRulesBoard.handle(connection, self.action, self.id, self.text) end
end
