-- New pasture fence: the old pieces go, what players paid comes back, the animals stay (ServerRulesFences)
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local F = ServerRulesFences
local alt = {server = g_server, mission = g_currentMission, time = g_time, money = MoneyType, world = getWorldTranslation, del = FenceDeleteSegmentEvent,
    notify = ServerRulesRoles.notifyFarm, dedi = g_dedicatedServer, utils = Utils, log = ServerRules.log, farms = g_farmManager}
local logs = {}
ServerRules.log = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end
local NODES = {a = {0, 0}, b = {10, 0}, c = {10, 10}, d = {0, 10}, g1 = {-3, 0}, g2 = {0, 0}}
getWorldTranslation = function(n) return NODES[n][1], 0, NODES[n][2] end
MoneyType = {SHOP_PROPERTY_SELL = "sell"}
local paid, sent, told = {}, {}, {}
g_currentMission = {addMoney = function(_, v, farm, kind) paid[#paid + 1] = {v, farm, kind} end}
g_server = {broadcastEvent = function(_, e) sent[#sent + 1] = e end}
FenceDeleteSegmentEvent = {new = function(p, id) return {p, id} end}
ServerRulesRoles.notifyFarm = function(farm, key, a) told[#told + 1] = key .. farm .. a end

local nextId = 0
local function piece(x1, z1, x2, z2)
    nextId = nextId + 1
    local s = {id = nextId}
    s.getStartPos = function() return x1, 0, z1 end
    s.getEndPos = function() return x2, 0, z2 end
    s.getPrice = function() return 100 * math.sqrt((x2 - x1) ^ 2 + (z2 - z1) ^ 2) end
    s.delete = function(self) self.deleted = true end
    return s
end
local function stable(pieces, gate)
    local p = {animals = 105, meshes = 0}
    local fence = {list = pieces}
    local class = {getSegments = function(self) return self.list end,
        removeSegment = function(self, s) for i, x in ipairs(self.list) do if x == s then table.remove(self.list, i) end end end}
    p.fence = setmetatable(fence, {__index = class})
    p.getFence = function() return p.fence end
    p.getName = function() return "Schafstall" end
    p.getOwnerFarmId = function() return 1 end
    p.getNumOfAnimals = function() return p.animals end
    p.deleteNavigationMesh = function() p.meshes = p.meshes - 1 end
    p.createNavigationMesh = function() p.meshes = p.meshes + 1; p.rebuilt = true end
    p.raiseActive = function() end
    p.spec_husbandryAnimals = {}
    p.spec_husbandryFence = {fenceSegmentsData = {{nodes = {"a", "b", "c", "d"}, isCustomizable = true}}}
    if gate then table.insert(p.spec_husbandryFence.fenceSegmentsData, 1, {nodes = {"g1", "g2"}}) end
    return p
end
local function work(p, success, add)
    F.onStart(p, true)
    for _, s in ipairs(add or {}) do p.fence.list[#p.fence.list + 1] = s end
    F.onFinish(p, success)
    for _ = 1, 12 do g_time = g_time + 700; F.update() end
end
g_time = 1000
F.reset()

-- drawn fence, loaded from the savegame: no marks on the server, the game leaves the old pieces
local o1, o2 = piece(0, 0, 50, 0), piece(50, 0, 50, 60)
local n1, n2 = piece(0, 0, 80, 0), piece(80, 0, 80, 60)
local p = stable({o1, o2})
work(p, true, {n1, n2})
check(#p.fence.list == 2 and p.fence.list[1] == n1 and p.fence.list[2] == n2 and o1.deleted and o2.deleted, "only the new pieces are left")
check(#sent == 2 and sent[1][2] == o1.id and sent[2][1] == p, "the players are told which pieces go")
check(#paid == 1 and paid[1][1] == 11000 and paid[1][2] == 1 and paid[1][3] == "sell", "the price of the old fence comes back once")
check(#told == 1 and string.find(told[1], "^fenceRefund1") ~= nil, "message to the farm")
check(p.animals == 105 and p.rebuilt and p.meshes == 0, "animals stay, pasture follows the new fence")
check(o1.husbandryFenceIsCustomizable == true, "marked for the game")
check(string.find(logs[#logs], "Tiere vorher 105, jetzt 105", 1, true) ~= nil, "log line")

-- the game itself took the old pieces away: still paid back, nothing deleted twice
paid, sent, told = {}, {}, {}
p = stable({piece(0, 0, 50, 0)})
F.onStart(p, true)
p.fence.list = {piece(0, 0, 20, 0)}
F.onFinish(p, true)
for _ = 1, 3 do g_time = g_time + 700; F.update() end
check(#sent == 0 and #paid == 1 and paid[1][1] == 5000 and not p.rebuilt and #F.checks == 0, "done by the game: only the money")

-- the fence that came with the stable: goes, but was part of the price (positions rounded as in the savegame)
paid, sent, told = {}, {}, {}
p = stable({piece(0.001, 0, 10, 0.004), piece(10, 0, 10, 10), piece(0, 10, 10, 10)})
work(p, true, {piece(0, 0, 30, 0)})
check(#p.fence.list == 1 and #sent == 3 and #paid == 0 and #told == 0, "first fence: no money back")

-- a fixed gate stays
paid, sent = {}, {}
local gate = piece(-3, 0, 0, 0)
p = stable({gate, piece(0, 0, 40, 0)}, true)
work(p, true, {piece(0, 0, 30, 0)})
check(#p.fence.list == 2 and p.fence.list[1] == gate and gate.husbandryFenceIsCustomizable == false and paid[1][1] == 4000, "gate stays")

-- cancelled, or no new piece: everything stays (the game deletes a stable without fence together with its animals)
paid, sent = {}, {}
p = stable({piece(0, 0, 50, 0)})
work(p, false)
check(#p.fence.list == 1 and #paid == 0 and #sent == 0 and F.open[p] == nil, "cancelled: nothing happens")
work(p, true)
check(#p.fence.list == 1 and #paid == 0 and #sent == 0 and #F.checks == 0, "no new piece: nothing happens")
work(p, true, {piece(0, 0, 50, 5)})
check(#p.fence.list == 1 and #paid == 1, "later it works again")

-- player's game: marks, no money, no list
p = stable({piece(0, 0, 50, 0)})
F.onStart(p, false)
check(p.fence.list[1].husbandryFenceIsCustomizable and F.open[p] == nil, "player: only marks")
F.onStart(nil, true); F.onStart({getFence = function() end}, true)
check(next(F.open) == nil, "no stable, no fence: nothing")

-- stable sold in the meantime
p = stable({piece(0, 0, 50, 0)})
F.onStart(p, true); F.onFinish(p, true); p.isDeleted = true
g_time = g_time + 5000; F.update()
check(#F.checks == 0 and #paid == 1, "sold: forgotten")

-- the mod marks everything it is given: fixed pieces are left out once, later questions see all
local seen, later
local mod = {onCustomizeFenceStart = function(_, x) seen = #x:getFence():getSegments(); later = #x:getFence():getSegments() end}
F.modWrapped = nil
F.protectFixed(mod); F.protectFixed(mod)
p = stable({piece(-3, 0, 0, 0), piece(0, 0, 40, 0), piece(40, 0, 40, 9)}, true)
mod:onCustomizeFenceStart(p)
check(seen == 2 and later == 3 and rawget(p.fence, "getSegments") == nil, "mod: gate left out while it marks")
p = stable({piece(0, 0, 40, 0)})
mod:onCustomizeFenceStart(p)
check(seen == 1 and later == 1, "mod: nothing fixed, nothing changed")

-- hooks: money work only for events of players on the server
HusbandryFenceCustomizeStartEvent = {run = function(e) e.ran = (e.ran or 0) + 1 end}
HusbandryFenceCustomizeFinishEvent = {run = function(e) e.ran = (e.ran or 0) + 1 end}
local installed = F.installed
F.installed = nil
F.installHooks(); F.installHooks()
p = stable({piece(0, 0, 50, 0)})
local player, server = {getIsServer = function() return false end}, {getIsServer = function() return true end}
local e = {placeable = p, success = true}
HusbandryFenceCustomizeStartEvent.run(e, server)
check(F.open[p] == nil and e.ran == 1 and p.fence.list[1].husbandryFenceIsCustomizable, "event from the server")
HusbandryFenceCustomizeStartEvent.run(e, player)
HusbandryFenceCustomizeFinishEvent.run(e, player)
check(e.ran == 3 and #F.checks == 1, "event from a player")
F.reset()
HusbandryFenceCustomizeStartEvent, HusbandryFenceCustomizeFinishEvent, F.installed, F.modWrapped = nil, nil, installed, nil

g_server, g_currentMission, g_time, MoneyType, getWorldTranslation, FenceDeleteSegmentEvent = alt.server, alt.mission, alt.time, alt.money, alt.world, alt.del
ServerRulesRoles.notifyFarm, g_dedicatedServer, ServerRules.log = alt.notify, alt.dedi, alt.log
